// -----------------------------------------------------------------------------
// dvi_mon1.v
// DVI_Mon1: monochrome 80 x 60 text monitor with a DVI (TMDS) transmitter.
//
//   APB slave (clk_i)  ->  character engine  ->  80x60 byte frame buffer (EBR)
//   frame buffer (clk_pix_i) -> 8x8 font ROM -> green on black -> TMDS encoders
//   -> 10:1 DDR serialisers (clk_ser_i = 5 x clk_pix_i) -> pseudo-differential pins
//
// Video mode 640 x 480 @ 60 Hz, pixel clock 25.2 MHz, serial clock 126 MHz
// (both from the same PLL). The TMDS pin pairs are LVCMOS33 pseudo-differential
// outputs, as in the MachXO4C_CSI_DVI project (CSI connector J7 to the HSTX-to-DVI adapter).
// See register map in dvi_mon1_core.v and doc/introduction.html.
// -----------------------------------------------------------------------------
module dvi_mon1 #(
    parameter HIRES       = 0,             // 1 = 720 x 480 @ 60 Hz, 90 x 60 characters (pixel clock 27 MHz, serial clock 135 MHz)
    parameter PIX_DOUBLE = 0,             // 0 = 80 x 60 characters, 1 = 40 x 30 characters (double pixels)
    parameter BORDER     = 0,             // 1 = 70 x 50 characters in a 560 x 400 window, 40 pixel passive border (640 x 480 video)
    parameter FONT_C64   = 0,             // 0 = standard font, 1 = C64 style font
    parameter [15:0] FG565 = 16'h07E0,    // character colour, RGB565 (default green)
    parameter [15:0] BG565 = 16'h0000,    // background colour, RGB565 (default black)
    parameter [15:0] BORD565 = 16'h0000   // border colour, RGB565 (BORDER = 1 only, default black)
) (
    input  wire        clk_i,          // APB / CPU clock
    input  wire        rst_n_i,        // active low reset, clk_i domain

    input  wire        PSEL,
    input  wire        PENABLE,
    input  wire [7:0]  PADDR,
    input  wire        PWRITE,
    input  wire [31:0] PWDATA,
    output wire [31:0] PRDATA,
    output wire        PREADY,
    output wire        PSLVERR,

    input  wire        clk_pix_i,      // pixel clock (25.2 MHz, 27 MHz for 720x480)
    input  wire        clk_ser_i,      // serial clock, 5 x pixel clock (126 / 135 MHz)
    input  wire        pll_lock_i,     // lock of the PLL that makes clk_pix_i and clk_ser_i

    output wire        tmds_clk_p_o,
    output wire        tmds_clk_n_o,
    output wire [2:0]  tmds_d_p_o,
    output wire [2:0]  tmds_d_n_o
);

    // ------------------------------------------------------------- resets
    // video domains: reset asserted asynchronously, released synchronously
    wire rst_async_n = pll_lock_i & rst_n_i;
    reg [3:0] rst_pix_sr = 4'hF;
    reg [3:0] rst_ser_sr = 4'hF;

    always @(posedge clk_pix_i or negedge rst_async_n) begin
        if (!rst_async_n) rst_pix_sr <= 4'hF;
        else              rst_pix_sr <= {rst_pix_sr[2:0], 1'b0};
    end
    always @(posedge clk_ser_i or negedge rst_async_n) begin
        if (!rst_async_n) rst_ser_sr <= 4'hF;
        else              rst_ser_sr <= {rst_ser_sr[2:0], 1'b0};
    end
    wire rst_pix = rst_pix_sr[3];
    wire rst_ser = rst_ser_sr[3];

    // ------------------------------------------------- status into clk_i
    wire vblank_pix;
    reg [1:0] vb_s, lk_s;
    always @(posedge clk_i) begin
        vb_s <= {vb_s[0], vblank_pix};
        lk_s <= {lk_s[0], pll_lock_i};
    end

    // ---------------------------------------------- register block + engine
    wire        fb_we;
    wire [13:0] fb_waddr;
    wire [7:0]  fb_wdata;
    wire        disp_en, cur_en, cur_blink;
    wire [6:0]  cur_x;
    wire [6:0]  cur_y, top;
    wire [31:0] color;
    wire [15:0] border_c;

    dvi_mon1_core #(.HIRES(HIRES), .PIX_DOUBLE(PIX_DOUBLE), .BORDER(BORDER), .FONT_C64(FONT_C64), .FG565(FG565), .BG565(BG565), .BORD565(BORD565)) u_core (
        .clk_i      (clk_i),
        .rst_n_i    (rst_n_i),
        .PSEL       (PSEL),
        .PENABLE    (PENABLE),
        .PADDR      (PADDR),
        .PWRITE     (PWRITE),
        .PWDATA     (PWDATA),
        .PRDATA     (PRDATA),
        .PREADY     (PREADY),
        .PSLVERR    (PSLVERR),
        .vblank_i   (vb_s[1]),
        .lock_i     (lk_s[1]),
        .fb_we_o    (fb_we),
        .fb_waddr_o (fb_waddr),
        .fb_wdata_o (fb_wdata),
        .disp_en_o  (disp_en),
        .cur_en_o   (cur_en),
        .cur_blink_o(cur_blink),
        .cur_x_o    (cur_x),
        .cur_y_o    (cur_y),
        .top_o      (top),
        .color_o    (color),
        .border_o   (border_c)
    );

    // ------------------------------------------------------- frame buffer
    wire [13:0] fb_raddr;
    wire [7:0]  fb_rdata;

    dvi_mon1_fb #(.DEPTH(HIRES ? 5400 : (BORDER ? 3500 : (PIX_DOUBLE ? 1200 : 4800)))) u_fb (
        .wclk  (clk_i),
        .we    (fb_we),
        .waddr (fb_waddr),
        .wdata (fb_wdata),
        .rclk  (clk_pix_i),
        .raddr (fb_raddr),
        .rdata (fb_rdata)
    );

    // ------------------------------------------------------ video pipeline
    wire       de, hs_n, vs_n;
    wire [7:0] r, g, b;

    dvi_mon1_vid #(.HIRES(HIRES), .PIX_DOUBLE(PIX_DOUBLE), .BORDER(BORDER), .FONT_C64(FONT_C64), .FG565(FG565), .BG565(BG565), .BORD565(BORD565)) u_vid (
        .clk_pix_i   (clk_pix_i),
        .rst_pix_i   (rst_pix),
        .disp_en_i   (disp_en),
        .cur_en_i    (cur_en),
        .cur_blink_i (cur_blink),
        .cur_x_i     (cur_x),
        .cur_y_i     (cur_y),
        .top_i       (top),
        .color_i     (color),
        .border_i    (border_c),
        .fb_raddr_o  (fb_raddr),
        .fb_rdata_i  (fb_rdata),
        .de_o        (de),
        .hs_n_o      (hs_n),
        .vs_n_o      (vs_n),
        .r_o         (r),
        .g_o         (g),
        .b_o         (b),
        .vblank_o    (vblank_pix)
    );

    // ------------------------------------------------------ TMDS encoders
    // ch0 = blue + HSYNC/VSYNC, ch1 = green, ch2 = red (DVI 1.0).
    wire [9:0] sym0, sym1, sym2;

    dvi_mon1_tmds_enc u_enc0 (.clk(clk_pix_i), .rst(rst_pix), .de(de), .d(b),
                              .c0(hs_n), .c1(vs_n), .q(sym0));
    dvi_mon1_tmds_enc u_enc1 (.clk(clk_pix_i), .rst(rst_pix), .de(de), .d(g),
                              .c0(1'b0), .c1(1'b0), .q(sym1));
    dvi_mon1_tmds_enc u_enc2 (.clk(clk_pix_i), .rst(rst_pix), .de(de), .d(r),
                              .c0(1'b0), .c1(1'b0), .q(sym2));

    // ------------------------------------------------------- serialisers
    reg [2:0] phase;
    always @(posedge clk_ser_i) begin
        if (rst_ser)            phase <= 3'd0;
        else if (phase == 3'd4) phase <= 3'd0;
        else                    phase <= phase + 3'd1;
    end
    wire load = (phase == 3'd0);

    localparam [9:0] TMDS_CLK_SYM = 10'b00000_11111;

    dvi_mon1_tmds_ser u_ser_clk (.clk_ser(clk_ser_i), .rst_ser(rst_ser), .load(load),
                                 .sym(TMDS_CLK_SYM), .q_p(tmds_clk_p_o), .q_n(tmds_clk_n_o));
    dvi_mon1_tmds_ser u_ser_d0  (.clk_ser(clk_ser_i), .rst_ser(rst_ser), .load(load),
                                 .sym(sym0), .q_p(tmds_d_p_o[0]), .q_n(tmds_d_n_o[0]));
    dvi_mon1_tmds_ser u_ser_d1  (.clk_ser(clk_ser_i), .rst_ser(rst_ser), .load(load),
                                 .sym(sym1), .q_p(tmds_d_p_o[1]), .q_n(tmds_d_n_o[1]));
    dvi_mon1_tmds_ser u_ser_d2  (.clk_ser(clk_ser_i), .rst_ser(rst_ser), .load(load),
                                 .sym(sym2), .q_p(tmds_d_p_o[2]), .q_n(tmds_d_n_o[2]));

endmodule

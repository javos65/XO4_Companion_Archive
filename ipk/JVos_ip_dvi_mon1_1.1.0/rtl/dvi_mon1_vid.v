// -----------------------------------------------------------------------------
// dvi_mon1_vid.v
// Pixel pipeline of the DVI_Mon1 text monitor, clock domain clk_pix_i (25.2 MHz).
//
//   timing (x, y)            t0
//   column / row sum         t1   row + top (scroll offset)
//   physical row             t2   modulo 60, cursor compare
//   frame buffer address     t3   prow * 80 + column
//   frame buffer data        t4   character code (1 clock read latency)
//   font address             t5   {ascii - 0x20, pixel row}
//   font data                t6   8 pixels of the row
//   pixel                    t7   text colours, cursor inverts the cell, border colour outside the text window
//
// Option BORDER = 1: 70 x 50 characters in a 560 x 400 pixel window of the 640 x 480 picture,
// surrounded by a passive 40 pixel (5 character) border in the border colour. Text, cursor and
// scrolling stay inside the window.
//
// The scroll offset and cursor position come from the clk_i domain. They are
// captured only during vertical blanking, and only when two consecutive samples agree,
// so the picture never changes in the middle of a frame.
// -----------------------------------------------------------------------------
module dvi_mon1_vid #(
    parameter HIRES       = 0,             // 1 = 720 x 480 @ 60 Hz (CEA-861 480p), 90 x 60 characters (pixel clock 27 MHz)
    parameter PIX_DOUBLE = 0,             // 1 = every font pixel is 2 x 2 screen pixels (40 x 30 characters)
    parameter BORDER     = 0,             // 1 = 70 x 50 characters inside a 40 pixel passive border (640 x 480 video)
    parameter FONT_C64   = 0,             // 1 = C64 style font
    parameter [15:0] FG565 = 16'h07E0,
    parameter [15:0] BG565 = 16'h0000,
    parameter [15:0] BORD565 = 16'h0000   // border colour (BORDER = 1 only)
) (
    input  wire        clk_pix_i,
    input  wire        rst_pix_i,

    // from the register block (clk_i domain, quasi static)
    input  wire        disp_en_i,
    input  wire        cur_en_i,
    input  wire        cur_blink_i,
    input  wire [6:0]  cur_x_i,
    input  wire [6:0]  cur_y_i,
    input  wire [6:0]  top_i,
    input  wire [31:0] color_i,      // [15:0] foreground RGB565, [31:16] background RGB565
    input  wire [15:0] border_i,     // border colour RGB565 (BORDER = 1 only)

    // frame buffer read port (clk_pix_i)
    output reg  [13:0] fb_raddr_o,
    input  wire [7:0]  fb_rdata_i,

    // video out, registered
    output reg         de_o,
    output reg         hs_n_o,
    output reg         vs_n_o,
    output reg  [7:0]  r_o,
    output reg  [7:0]  g_o,
    output reg  [7:0]  b_o,
    output wire        vblank_o
);

    // ---------------------------------------------------------------- timing
    wire [10:0] x0, y0;
    wire       de0, hs0, vs0, fstart0;

    dvi_mon1_timing #(
        .H_ACTIVE(HIRES ? 720 : 640), .H_FP(HIRES ? 16 : 16), .H_SYNC(HIRES ? 62 : 96), .H_BP(HIRES ? 60 : 48),
        .V_ACTIVE(480), .V_FP(HIRES ? 9 : 10), .V_SYNC(HIRES ? 6 : 2), .V_BP(HIRES ? 30 : 33),
        .HSYNC_POS(0), .VSYNC_POS(0)
    ) u_timing (
        .clk         (clk_pix_i),
        .rst         (rst_pix_i),
        .x           (x0),
        .y           (y0),
        .de          (de0),
        .hsync_n     (hs0),
        .vsync_n     (vs0),
        .frame_start (fstart0)
    );

    localparam integer COLS = HIRES ? 90 : (BORDER ? 70 : (PIX_DOUBLE ? 40 : 80));
    localparam integer ROWS = HIRES ? 60 : (BORDER ? 50 : (PIX_DOUBLE ? 30 : 60));
    localparam integer SH   = PIX_DOUBLE ? 4 : 3;      // character cell size is 2**SH screen pixels
    localparam integer BM   = BORDER ? 40 : 0;         // border width in screen pixels (5 characters)
    localparam integer TW   = COLS * (1 << SH);        // text window width in pixels (560 with border)
    localparam integer TH   = ROWS * (1 << SH);        // text window height in pixels (400 with border)

    wire in_vblank = (y0 >= 11'd480);
    assign vblank_o = in_vblank;

    // ----------------------------------------------- configuration capture
    // 2-FF synchronisers for the static bits
    reg [2:0] en_s1, en_s2;
    always @(posedge clk_pix_i) begin
        en_s1 <= {cur_blink_i, cur_en_i, disp_en_i};
        en_s2 <= en_s1;
    end
    wire disp_en  = en_s2[0];
    wire cur_en   = en_s2[1];
    wire cur_blnk = en_s2[2];

    // 69 bit word (border colour, colours, top, row, column), accepted when two consecutive samples agree
    wire [68:0] cfg_raw = {border_i, color_i, top_i, cur_y_i, cur_x_i};
    reg  [68:0] cfg_a, cfg_live;
    always @(posedge clk_pix_i) begin
        if (rst_pix_i) begin
            cfg_a    <= 69'd0;
            cfg_live <= {BORD565, BG565, FG565, 21'd0};   // option colours until the first frame is captured
        end else if (in_vblank) begin
            cfg_a <= cfg_raw;
            if (cfg_a == cfg_raw) cfg_live <= cfg_raw;
        end
    end
    wire [6:0] cx_l  = cfg_live[6:0];
    wire [6:0] cy_l  = cfg_live[13:7];
    wire [6:0] top_l = cfg_live[20:14];
    wire [15:0] fg565 = cfg_live[36:21];
    wire [15:0] bg565 = cfg_live[52:37];
    wire [15:0] bord565 = cfg_live[68:53];

    // RGB565 to 8 bit per channel, the top bits are replicated so that 0x1F / 0x3F give 0xFF
    function [23:0] rgb565_to_888(input [15:0] c);
        begin
            rgb565_to_888 = {c[15:11], c[15:13], c[10:5], c[10:9], c[4:0], c[4:2]};
        end
    endfunction
    wire [23:0] fg888 = rgb565_to_888(fg565);
    wire [23:0] bg888 = rgb565_to_888(bg565);

    // blink: toggles every 32 frames
    reg [5:0] frame_cnt;
    always @(posedge clk_pix_i) begin
        if (rst_pix_i)       frame_cnt <= 6'd0;
        else if (fstart0)    frame_cnt <= frame_cnt + 6'd1;
    end
    wire blink_on  = frame_cnt[5];
    wire cur_vis   = cur_en & (~cur_blnk | blink_on);

    // ------------------------------------------------------------- stage t1
    // text window coordinates: the screen position minus the border (BM = 0 without border)
    wire [10:0] xt0 = x0 - BM;
    wire [10:0] yt0 = y0 - BM;
    wire        bd0 = (BORDER != 0) && ((x0 < BM) || (x0 >= BM + TW) || (y0 < BM) || (y0 >= BM + TH));

    reg [6:0] col1, row1;
    reg [7:0] rsum1;
    reg [2:0] sx1, sy1;
    reg       de1, hs1, vs1, vl1, bd1;
    always @(posedge clk_pix_i) begin
        col1  <= xt0[10:SH];
        row1  <= yt0[10:SH];
        rsum1 <= {1'b0, yt0[10:SH]} + {1'b0, top_l};
        sx1   <= xt0[SH-1:SH-3];
        sy1   <= yt0[SH-1:SH-3];
        bd1   <= bd0;
        de1   <= de0;
        vl1   <= (yt0[10:SH] < ROWS);         // 0 below the text window
        hs1   <= hs0;
        vs1   <= vs0;
    end

    // ------------------------------------------------------------- stage t2
    reg [6:0] prow2;
    reg [6:0] col2;
    reg [2:0] sx2, sy2;
    reg       de2, hs2, vs2, hit2, vl2, bd2;
    always @(posedge clk_pix_i) begin
        prow2 <= (rsum1 >= ROWS) ? (rsum1[6:0] - ROWS) : rsum1[6:0];
        bd2   <= bd1;
        col2  <= col1;
        sx2   <= sx1;
        sy2   <= sy1;
        de2   <= de1;
        vl2   <= vl1;
        hs2   <= hs1;
        vs2   <= vs1;
        hit2  <= (col1 == cx_l) && (row1[6:0] == cy_l) && cur_vis;
    end

    // ------------------------------------------------------------- stage t3
    reg [2:0] sx3, sy3;
    reg       de3, hs3, vs3, hit3, vl3, bd3;
    always @(posedge clk_pix_i) begin
        fb_raddr_o <= (de2 & ~bd2) ? (prow2 * COLS + col2) : 14'd0;   // no read in the border
        bd3  <= bd2;
        sx3  <= sx2;
        sy3  <= sy2;
        de3  <= de2;
        vl3  <= vl2;
        hs3  <= hs2;
        vs3  <= vs2;
        hit3 <= hit2;
    end

    // ------------------------------------------------------------- stage t4
    // fb_rdata_i is valid in this stage (registered inside the frame buffer)
    reg [2:0] sx4, sy4;
    reg       de4, hs4, vs4, hit4, vl4, bd4;
    always @(posedge clk_pix_i) begin
        bd4  <= bd3;
        sx4  <= sx3;
        sy4  <= sy3;
        de4  <= de3;
        vl4  <= vl3;
        hs4  <= hs3;
        vs4  <= vs3;
        hit4 <= hit3;
    end

    // ------------------------------------------------------------- stage t5
    wire       ch_ok = vl4 && (fb_rdata_i >= 8'h20) && (fb_rdata_i <= 8'h7E);
    wire [6:0] gidx  = ch_ok ? (fb_rdata_i[6:0] - 7'h20) : 7'd0;
    reg  [9:0] faddr5;
    reg  [2:0] sx5;
    reg        de5, hs5, vs5, hit5, bd5;
    always @(posedge clk_pix_i) begin
        bd5    <= bd4;
        faddr5 <= {gidx, sy4};
        sx5    <= sx4;
        de5    <= de4;
        hs5    <= hs4;
        vs5    <= vs4;
        hit5   <= hit4;
    end

    // ------------------------------------------------------------- stage t6
    wire [7:0] font_q;
    generate if (FONT_C64 != 0) begin : g_c64
        dvi_mon1_font_c64 u_font (.clk(clk_pix_i), .addr(faddr5), .q(font_q));
    end else begin : g_std
        dvi_mon1_font     u_font (.clk(clk_pix_i), .addr(faddr5), .q(font_q));
    end endgenerate

    reg [2:0] sx6;
    reg       de6, hs6, vs6, hit6, bd6;
    always @(posedge clk_pix_i) begin
        bd6  <= bd5;
        sx6  <= sx5;
        de6  <= de5;
        hs6  <= hs5;
        vs6  <= vs5;
        hit6 <= hit5;
    end

    // ------------------------------------------------------------- stage t7
    wire pix6 = font_q[3'd7 - sx6];
    wire on6  = (pix6 ^ hit6);
    wire [23:0] bord888 = rgb565_to_888(bord565);
    wire [23:0] px6 = bd6 ? bord888 : (on6 ? fg888 : bg888);   // the border is passive (colour from the BORDER register)

    always @(posedge clk_pix_i) begin
        de_o   <= de6;
        hs_n_o <= hs6;
        vs_n_o <= vs6;
        // display off or outside the active area: black
        r_o    <= (de6 & disp_en) ? px6[23:16] : 8'h00;
        g_o    <= (de6 & disp_en) ? px6[15:8]  : 8'h00;
        b_o    <= (de6 & disp_en) ? px6[7:0]   : 8'h00;
    end

endmodule

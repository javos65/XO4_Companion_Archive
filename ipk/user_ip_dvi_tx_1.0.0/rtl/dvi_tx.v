// -----------------------------------------------------------------------------
// dvi_tx.v  -  DVI (TMDS) transmitter soft IP for MachXO4
//
// Input interface (INPUT_IF):
//   "AXI4-Stream" : s_axis_* video stream on its own clock s_axis_aclk_i.
//                   tdata = {R, G, B} (3 x RGB_W bits), tuser = start of
//                   frame, tlast = end of line. An asynchronous FIFO
//                   (2^FIFO_AW words) crosses to clk_pix_i and an internal
//                   timing generator produces the selected VIDEO_MODE. The
//                   output locks on the first tuser at the start of a frame
//                   and re-synchronises automatically after an underflow or a
//                   tuser/tlast position error (video_locked_o = 0 meanwhile,
//                   black is sent).
//   "Parallel"    : r/g/b[RGB_W-1:0] + de/hsync/vsync on clk_pix_i. The
//                   source supplies the complete video timing.
//
// Pixel format (PIXEL_FMT): "RGB888" (RGB_W = 8) or "RGB666" (RGB_W = 6).
//   6-bit colours are widened to 8 bit by MSB replication ({c6, c6[5:4]}),
//   so 0 stays 0 and full scale becomes 255.
//
// Video mode (VIDEO_MODE):
//   "640x480p60"  : 800x525 total, negative syncs, clk_pix 25.2 MHz,
//                   clk_ser 126 MHz, 252 Mbps per lane.
//   "1280x720p30" : 1650x750 total (CEA 720p at half rate), positive syncs,
//                   clk_pix 37.125 MHz, clk_ser 185.625 MHz, 371.25 Mbps per
//                   lane. EXCEEDS the 300 Mbps DDRX1 limit of MachXO4 generic
//                   I/O (FPGA-DS-02125); works on the reference board but is
//                   out of specification.
//   For "Parallel" the timing comes from the source; VIDEO_MODE then only
//   documents the clocks the source and the PLL must provide.
//
// Output: four pseudo-differential TMDS lanes (clock, D0 = blue + syncs,
// D1 = green, D2 = red); each P/N pin is driven by its own ODDRXE (N = inverted
// data). Use LVCMOS33 pins; place every pair in one bank.
//
// Clocks: clk_ser_i = 5 x clk_pix_i, both from the SAME PLL (e.g. CLKOP and
// CLKOS of one PLL from the same VCO) so the edges are aligned and the
// symbol hand-over is a timed synchronous crossing.
//
// Reset: rst_n_i (and s_axis_aresetn_i for AXI4-Stream) are asynchronous,
// active low; they are released synchronously inside every clock domain.
// -----------------------------------------------------------------------------
module dvi_tx #(
    parameter INPUT_IF   = "AXI4-Stream",  // "AXI4-Stream" | "Parallel"
    parameter PIXEL_FMT  = "RGB888",       // "RGB888" | "RGB666" (informative)
    parameter VIDEO_MODE = "640x480p60",   // "640x480p60" | "1280x720p30"
    parameter RGB_W      = 8,              // 8 for RGB888, 6 for RGB666
    parameter FIFO_AW    = 9               // AXI4-Stream FIFO depth = 2^FIFO_AW
) (
    // clocks and reset
    input  wire             clk_pix_i,
    input  wire             clk_ser_i,
    input  wire             rst_n_i,

    // parallel RGB interface, clk_pix_i domain
    input  wire [RGB_W-1:0] r_i,
    input  wire [RGB_W-1:0] g_i,
    input  wire [RGB_W-1:0] b_i,
    input  wire             de_i,
    input  wire             hsync_i,
    input  wire             vsync_i,

    // AXI4-Stream video interface, s_axis_aclk_i domain
    input  wire               s_axis_aclk_i,
    input  wire               s_axis_aresetn_i,
    input  wire [3*RGB_W-1:0] s_axis_tdata_i,   // {R, G, B}
    input  wire             s_axis_tvalid_i,
    output wire             s_axis_tready_o,
    input  wire             s_axis_tuser_i,
    input  wire             s_axis_tlast_i,
    output wire             video_locked_o,

    // TMDS outputs
    output wire             tmds_clk_p_o,
    output wire             tmds_clk_n_o,
    output wire [2:0]       tmds_d_p_o,     // [0] blue + syncs, [1] green, [2] red
    output wire [2:0]       tmds_d_n_o
);

    localparam IS_AXI = (INPUT_IF == "AXI4-Stream");
    localparam IS_720 = (VIDEO_MODE == "1280x720p30");

    // ------------------------------------------------------------- resets
    wire rst_all_n = IS_AXI ? (rst_n_i & s_axis_aresetn_i) : rst_n_i;

    reg [3:0] rst_pix_sr = 4'hF;
    reg [3:0] rst_ser_sr = 4'hF;

    always @(posedge clk_pix_i or negedge rst_all_n) begin
        if (!rst_all_n) rst_pix_sr <= 4'hF;
        else            rst_pix_sr <= {rst_pix_sr[2:0], 1'b0};
    end

    always @(posedge clk_ser_i or negedge rst_all_n) begin
        if (!rst_all_n) rst_ser_sr <= 4'hF;
        else            rst_ser_sr <= {rst_ser_sr[2:0], 1'b0};
    end

    wire rst_pix = rst_pix_sr[3];
    wire rst_ser = rst_ser_sr[3];

    // ------------------------------------------------------------- formats
    // Widen one RGB_W-bit colour to 8 bit (MSB replication).
    function [7:0] widen;
        input [7:0] c;      // colour in the low RGB_W bits
        begin
            if (RGB_W >= 8) widen = c;
            else            widen = (c << (8 - RGB_W)) | (c >> (2 * RGB_W - 8));
        end
    endfunction

    // ------------------------------------------------------------- video bus
    wire [7:0] vr, vg, vb;
    wire       vde, vhs, vvs;

    generate
        if (IS_AXI) begin : g_axis
            // ---- timing for the selected mode
            localparam H_ACTIVE = IS_720 ? 1280 : 640;
            localparam H_FP     = IS_720 ? 110  : 16;
            localparam H_SYNC   = IS_720 ? 40   : 96;
            localparam H_BP     = IS_720 ? 220  : 48;
            localparam V_ACTIVE = IS_720 ? 720  : 480;
            localparam V_FP     = IS_720 ? 5    : 10;
            localparam V_SYNC   = IS_720 ? 5    : 2;
            localparam V_BP     = IS_720 ? 20   : 33;
            localparam POL      = IS_720 ? 1    : 0;

            wire [10:0] x_t, y_t;
            wire        de_t, hs_t, vs_t, fs_t;

            dvi_tx_timing #(
                .H_ACTIVE (H_ACTIVE), .H_FP (H_FP), .H_SYNC (H_SYNC), .H_BP (H_BP),
                .V_ACTIVE (V_ACTIVE), .V_FP (V_FP), .V_SYNC (V_SYNC), .V_BP (V_BP),
                .H_POL    (POL),      .V_POL (POL)
            ) u_timing (
                .clk (clk_pix_i), .rst (rst_pix),
                .x (x_t), .y (y_t), .de (de_t), .hsync (hs_t), .vsync (vs_t),
                .frame_start (fs_t)
            );

            // ---- asynchronous FIFO: {tuser, tlast, tdata}
            localparam DW    = 26;
            localparam DEPTH = 1 << FIFO_AW;

            reg [DW-1:0] mem [0:DEPTH-1];

            // write side (s_axis_aclk_i)
            reg [3:0] rst_a_sr = 4'hF;
            always @(posedge s_axis_aclk_i or negedge rst_all_n) begin
                if (!rst_all_n) rst_a_sr <= 4'hF;
                else            rst_a_sr <= {rst_a_sr[2:0], 1'b0};
            end
            wire rst_a = rst_a_sr[3];

            reg  [FIFO_AW:0] wbin, wgray;
            reg  [FIFO_AW:0] rgray_a1, rgray_a2;
            wire [FIFO_AW:0] rgray;                     // from the read side
            wire full = (wgray == {~rgray_a2[FIFO_AW:FIFO_AW-1], rgray_a2[FIFO_AW-2:0]});
            wire wr   = s_axis_tvalid_i && !full && !rst_a;
            wire [FIFO_AW:0] wbin_n = wbin + 1'b1;

            // stored as 8-bit RGB after widening
            wire [23:0] ax_rgb = {widen(s_axis_tdata_i[3*RGB_W-1:2*RGB_W]),
                                  widen(s_axis_tdata_i[2*RGB_W-1:RGB_W]),
                                  widen(s_axis_tdata_i[RGB_W-1:0])};

            always @(posedge s_axis_aclk_i) begin
                if (wr) mem[wbin[FIFO_AW-1:0]] <= {s_axis_tuser_i, s_axis_tlast_i, ax_rgb};
            end

            always @(posedge s_axis_aclk_i) begin
                if (rst_a) begin
                    wbin <= 0; wgray <= 0; rgray_a1 <= 0; rgray_a2 <= 0;
                end else begin
                    rgray_a1 <= rgray;
                    rgray_a2 <= rgray_a1;
                    if (wr) begin
                        wbin  <= wbin_n;
                        wgray <= wbin_n ^ (wbin_n >> 1);
                    end
                end
            end

            assign s_axis_tready_o = !full && !rst_a;

            // read side (clk_pix_i), first-word-fall-through head register
            reg  [FIFO_AW:0] rbin, rgray_r;
            reg  [FIFO_AW:0] wgray_p1, wgray_p2;
            wire ram_empty = (rgray_r == wgray_p2);
            assign rgray = rgray_r;

            reg  [DW-1:0] head;
            reg           head_valid;
            wire          head_user = head[25];
            wire          head_last = head[24];

            reg           locked;
            wire          last_x = (x_t == H_ACTIVE - 1);
            wire          ok     = head_valid && (head_user == fs_t) && (head_last == last_x);
            wire          pop    = head_valid && (locked ? (de_t && ok)
                                                         : (!head_user || (fs_t && ok)));
            wire          ram_rd = !ram_empty && (!head_valid || pop);
            wire [FIFO_AW:0] rbin_n = rbin + 1'b1;

            always @(posedge clk_pix_i) begin
                if (ram_rd) head <= mem[rbin[FIFO_AW-1:0]];
            end

            always @(posedge clk_pix_i) begin
                if (rst_pix) begin
                    rbin <= 0; rgray_r <= 0; wgray_p1 <= 0; wgray_p2 <= 0;
                    head_valid <= 1'b0;
                end else begin
                    wgray_p1 <= wgray;
                    wgray_p2 <= wgray_p1;
                    if (ram_rd) begin
                        rbin       <= rbin_n;
                        rgray_r    <= rbin_n ^ (rbin_n >> 1);
                        head_valid <= 1'b1;
                    end else if (pop) begin
                        head_valid <= 1'b0;
                    end
                end
            end

            // ---- pixel output stage (one clock, timing delayed to match)
            reg [23:0] pix;
            reg        de_q, hs_q, vs_q;

            always @(posedge clk_pix_i) begin
                if (rst_pix) begin
                    locked <= 1'b0;
                    pix    <= 24'd0;
                    de_q   <= 1'b0;
                    hs_q   <= ~POL[0];
                    vs_q   <= ~POL[0];
                end else begin
                    de_q <= de_t;
                    hs_q <= hs_t;
                    vs_q <= vs_t;
                    pix  <= 24'd0;
                    if (!locked) begin
                        if (fs_t && ok) begin
                            locked <= 1'b1;
                            pix    <= head[23:0];
                        end
                    end else if (de_t) begin
                        if (ok) pix    <= head[23:0];
                        else    locked <= 1'b0;      // underflow or misaligned: resync
                    end
                end
            end

            assign vr  = pix[23:16];
            assign vg  = pix[15:8];
            assign vb  = pix[7:0];
            assign vde = de_q;
            assign vhs = hs_q;
            assign vvs = vs_q;
            assign video_locked_o = locked;

        end else begin : g_par
            assign vr  = widen(r_i);
            assign vg  = widen(g_i);
            assign vb  = widen(b_i);
            assign vde = de_i;
            assign vhs = hsync_i;
            assign vvs = vsync_i;
            assign s_axis_tready_o = 1'b0;
            assign video_locked_o  = 1'b1;
        end
    endgenerate

    // ------------------------------------------------------------- encoders
    wire [9:0] sym0, sym1, sym2;

    dvi_tx_tmds_enc u_enc0 (.clk(clk_pix_i), .rst(rst_pix), .de(vde), .d(vb),
                            .c0(vhs), .c1(vvs), .q(sym0));
    dvi_tx_tmds_enc u_enc1 (.clk(clk_pix_i), .rst(rst_pix), .de(vde), .d(vg),
                            .c0(1'b0), .c1(1'b0), .q(sym1));
    dvi_tx_tmds_enc u_enc2 (.clk(clk_pix_i), .rst(rst_pix), .de(vde), .d(vr),
                            .c0(1'b0), .c1(1'b0), .q(sym2));

    // ------------------------------------------------------------- serializers
    reg [2:0] phase;
    always @(posedge clk_ser_i) begin
        if (rst_ser)            phase <= 3'd0;
        else if (phase == 3'd4) phase <= 3'd0;
        else                    phase <= phase + 3'd1;
    end
    wire load = (phase == 3'd0);

    localparam [9:0] TMDS_CLK_SYM = 10'b00000_11111;

    dvi_tx_ser u_ser_clk (.clk_ser(clk_ser_i), .rst_ser(rst_ser), .load(load),
                          .sym(TMDS_CLK_SYM), .q_p(tmds_clk_p_o), .q_n(tmds_clk_n_o));
    dvi_tx_ser u_ser_d0  (.clk_ser(clk_ser_i), .rst_ser(rst_ser), .load(load),
                          .sym(sym0), .q_p(tmds_d_p_o[0]), .q_n(tmds_d_n_o[0]));
    dvi_tx_ser u_ser_d1  (.clk_ser(clk_ser_i), .rst_ser(rst_ser), .load(load),
                          .sym(sym1), .q_p(tmds_d_p_o[1]), .q_n(tmds_d_n_o[1]));
    dvi_tx_ser u_ser_d2  (.clk_ser(clk_ser_i), .rst_ser(rst_ser), .load(load),
                          .sym(sym2), .q_p(tmds_d_p_o[2]), .q_n(tmds_d_n_o[2]));

endmodule

// -----------------------------------------------------------------------------
// Video timing generator (AXI4-Stream mode). hsync/vsync are the levels to
// transmit (equal to H_POL/V_POL during the pulse); all outputs registered.
// -----------------------------------------------------------------------------
module dvi_tx_timing #(
    parameter H_ACTIVE = 640, parameter H_FP = 16, parameter H_SYNC = 96, parameter H_BP = 48,
    parameter V_ACTIVE = 480, parameter V_FP = 10, parameter V_SYNC = 2,  parameter V_BP = 33,
    parameter H_POL    = 0,   parameter V_POL = 0
) (
    input  wire        clk,
    input  wire        rst,
    output reg  [10:0] x,
    output reg  [10:0] y,
    output reg         de,
    output reg         hsync,
    output reg         vsync,
    output reg         frame_start
);
    localparam H_TOTAL = H_ACTIVE + H_FP + H_SYNC + H_BP;
    localparam V_TOTAL = V_ACTIVE + V_FP + V_SYNC + V_BP;

    reg [10:0] h_cnt, v_cnt;

    always @(posedge clk) begin
        if (rst) begin
            h_cnt <= 11'd0;
            v_cnt <= 11'd0;
        end else if (h_cnt == H_TOTAL - 1) begin
            h_cnt <= 11'd0;
            v_cnt <= (v_cnt == V_TOTAL - 1) ? 11'd0 : v_cnt + 11'd1;
        end else begin
            h_cnt <= h_cnt + 11'd1;
        end
    end

    wire h_in_sync = (h_cnt >= H_ACTIVE + H_FP) && (h_cnt < H_ACTIVE + H_FP + H_SYNC);
    wire v_in_sync = (v_cnt >= V_ACTIVE + V_FP) && (v_cnt < V_ACTIVE + V_FP + V_SYNC);

    always @(posedge clk) begin
        if (rst) begin
            x <= 11'd0; y <= 11'd0; de <= 1'b0;
            hsync <= ~H_POL[0]; vsync <= ~V_POL[0]; frame_start <= 1'b0;
        end else begin
            x           <= h_cnt;
            y           <= v_cnt;
            de          <= (h_cnt < H_ACTIVE) && (v_cnt < V_ACTIVE);
            hsync       <= h_in_sync ? H_POL[0] : ~H_POL[0];
            vsync       <= v_in_sync ? V_POL[0] : ~V_POL[0];
            frame_start <= (h_cnt == 11'd0) && (v_cnt == 11'd0);
        end
    end
endmodule

// -----------------------------------------------------------------------------
// DVI 1.0 TMDS 8b/10b encoder, one registered stage, bit 0 transmitted first.
// -----------------------------------------------------------------------------
module dvi_tx_tmds_enc (
    input  wire       clk,
    input  wire       rst,
    input  wire       de,
    input  wire [7:0] d,
    input  wire       c0,
    input  wire       c1,
    output reg  [9:0] q
);
    function [3:0] ones8;
        input [7:0] v;
        integer i;
        begin
            ones8 = 4'd0;
            for (i = 0; i < 8; i = i + 1)
                ones8 = ones8 + {3'd0, v[i]};
        end
    endfunction

    wire [3:0] n1_d     = ones8(d);
    wire       use_xnor = (n1_d > 4'd4) || ((n1_d == 4'd4) && (d[0] == 1'b0));

    reg [8:0] q_m;
    integer k;
    always @(*) begin
        q_m[0] = d[0];
        for (k = 1; k < 8; k = k + 1)
            q_m[k] = use_xnor ? ~(q_m[k-1] ^ d[k]) : (q_m[k-1] ^ d[k]);
        q_m[8] = ~use_xnor;
    end

    wire [3:0]        n1_qm = ones8(q_m[7:0]);
    wire [3:0]        n0_qm = 4'd8 - n1_qm;
    wire signed [5:0] diff  = $signed({2'b00, n1_qm}) - $signed({2'b00, n0_qm});
    reg  signed [5:0] cnt;

    always @(posedge clk) begin
        if (rst) begin
            q   <= 10'b1101010100;
            cnt <= 6'sd0;
        end else if (!de) begin
            case ({c1, c0})
                2'b00:   q <= 10'b1101010100;
                2'b01:   q <= 10'b0010101011;
                2'b10:   q <= 10'b0101010100;
                default: q <= 10'b1010101011;
            endcase
            cnt <= 6'sd0;
        end else if ((cnt == 6'sd0) || (n1_qm == n0_qm)) begin
            q[9]   <= ~q_m[8];
            q[8]   <=  q_m[8];
            q[7:0] <=  q_m[8] ? q_m[7:0] : ~q_m[7:0];
            if (q_m[8] == 1'b0) cnt <= cnt - diff;
            else                cnt <= cnt + diff;
        end else if (((cnt > 6'sd0) && (n1_qm > n0_qm)) ||
                     ((cnt < 6'sd0) && (n0_qm > n1_qm))) begin
            q[9]   <= 1'b1;
            q[8]   <= q_m[8];
            q[7:0] <= ~q_m[7:0];
            cnt    <= cnt + (q_m[8] ? 6'sd2 : 6'sd0) - diff;
        end else begin
            q[9]   <= 1'b0;
            q[8]   <= q_m[8];
            q[7:0] <= q_m[7:0];
            cnt    <= cnt - (q_m[8] ? 6'sd0 : 6'sd2) + diff;
        end
    end
endmodule

// -----------------------------------------------------------------------------
// 10:1 serializer for one lane: 2 bits per clk_ser cycle through ODDRXE,
// pseudo-differential (N = inverted data). load = one-in-five strobe.
// -----------------------------------------------------------------------------
module dvi_tx_ser (
    input  wire       clk_ser,
    input  wire       rst_ser,
    input  wire       load,
    input  wire [9:0] sym,
    output wire       q_p,
    output wire       q_n
);
    reg [9:0] sh;

    always @(posedge clk_ser) begin
        if (rst_ser)   sh <= 10'd0;
        else if (load) sh <= sym;
        else           sh <= {2'b00, sh[9:2]};
    end

    ODDRXE u_oddr_p (.D0(sh[0]),  .D1(sh[1]),  .SCLK(clk_ser), .RST(rst_ser), .Q(q_p));
    ODDRXE u_oddr_n (.D0(~sh[0]), .D1(~sh[1]), .SCLK(clk_ser), .RST(rst_ser), .Q(q_n));
endmodule

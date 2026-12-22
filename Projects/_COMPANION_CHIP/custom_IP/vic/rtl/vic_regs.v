// -----------------------------------------------------------------------------
// vic_regs.v
// Register block of the VIC IP 2.0 (design version 0x27, VICVER 0x07). It holds the
// VIC registers ($D000-$D03F) and the bus side of the CLUTs ($D400-$D4FF, inside
// vic_video). It is reached over the register bus from the mkr_spi IP (SPI DMA or
// CPU); the video RAMs are no longer in this IP (Propel RAM_DP_True blocks, port A
// read by vic_video, port B written by mkr_spi).
//
// Register bus: t_req_i is one clock wide with t_addr_i / t_we_i / t_wd_i / t_cpu_i.
// The answer is a one-clock t_ack_o, read data in t_rd_o: one clock after the request
// for a VIC register, a few clocks for a CLUT read.
// t_cons_i / t_cons_addr_i: a DMA read byte of t_cons_addr_i was shifted out to the
// MKR (clear on read of $D01E / $D01F). A CPU read (t_cpu_i = 1) clears at once.
// -----------------------------------------------------------------------------
module vic_regs #(
    parameter [7:0] VICVER = 8'h07
) (
    input  wire        clk_i,
    input  wire        rst_n_i,

    // register bus (from mkr_spi)
    input  wire        t_req_i,
    input  wire        t_we_i,
    input  wire [15:0] t_addr_i,
    input  wire [7:0]  t_wd_i,
    input  wire        t_cpu_i,
    output reg         t_ack_o,
    output reg  [7:0]  t_rd_o,
    input  wire        t_cons_i,
    input  wire [15:0] t_cons_addr_i,
    output wire        irq_o,             // VIC IRQ: a latched $D019 bit is enabled in $D01A

    // video
    output wire [375:0] sregs_o,          // $D000-$D02E for the sprite unit
    input  wire [7:0]  coll_mm_i,         // sprite-sprite collision mask (per clock)
    input  wire [7:0]  coll_md_i,         // sprite-foreground collision mask (per clock)
    output wire        ovl_o,
    output wire        font10_o,
    output wire        cellbg_o,
    output wire        hires_o,
    output wire        txtfix_o,          // $D02F bit 5: text layer not scrolled
    output wire [9:0]  offx_o,
    output wire [8:0]  offy_o,
    output wire [2:0]  xscroll_o,
    output wire [2:0]  yscroll_o,
    output wire [3:0]  b1c_o,
    output wire        bmm_o,
    output wire        den_o,
    output wire        rsel_o,
    output wire        csel_o,
    output wire [3:0]  ec_o,
    output wire [3:0]  b0c_o,
    output wire        clut_swap_o,
    output reg         clut_we_o,
    output reg  [7:0]  clut_addr_o,
    output reg  [7:0]  clut_wd_o,
    output wire [7:0]  clutsel_o,
    output wire [15:0] sprclut_o,
    output wire [7:0]  sprrel_o,
    output reg         clut_rd_req_o,
    input  wire        clut_rd_valid_i,
    input  wire [7:0]  clut_rd_i,
    input  wire        vbl_i,
    input  wire [7:0]  raster_i
);

    // --------------------------------------------------------- VIC registers
    reg [7:0] vr [0:63];
    integer k;
    initial for (k = 0; k < 64; k = k + 1) vr[k] = 8'h00;

    reg [3:0] irq_lat;                    // $D019 [1] MBC [2] MMC [3] VBL ([0] unused)
    reg [7:0] coll_mm, coll_md;           // $D01E / $D01F, cleared on read
    reg [7:0] snap_mm, snap_md;           // value given to a DMA read, cleared once it is shifted out
    reg [7:0] frame;

    genvar gi;
    generate
        for (gi = 0; gi < 47; gi = gi + 1) begin : g_sregs
            assign sregs_o[8 * gi +: 8] = vr[gi];
        end
    endgenerate

    wire       is_vic  = (t_addr_i[15:6] == 10'b1101_0000_00);  // D000-D03F
    wire       is_clut = (t_addr_i[15:8] == 8'hD4);             // D400-D4FF
    wire [5:0] vra     = t_addr_i[5:0];
    wire       rd_mm   = t_req_i && !t_we_i && is_vic && (vra == 6'h1E);
    wire       rd_md   = t_req_i && !t_we_i && is_vic && (vra == 6'h1F);
    wire       cons_mm = t_cons_i && (t_cons_addr_i == 16'hD01E);
    wire       cons_md = t_cons_i && (t_cons_addr_i == 16'hD01F);

    assign bmm_o       = vr[17][5];
    assign den_o       = vr[17][4];
    assign rsel_o      = vr[17][3];
    assign csel_o      = vr[22][3];
    assign ec_o        = vr[32][3:0];
    assign b0c_o       = vr[33][3:0];
    assign clut_swap_o = vr[47][0];       // $D02F CR3 [0] CLUT swap
    assign ovl_o       = vr[47][1];       //           [1] text over bitmap
    assign font10_o    = vr[47][2];       //           [2] 10-line font (40 x 20)
    assign cellbg_o    = vr[47][3];       //           [3] per-cell background (colour RAM [7:4])
    assign hires_o     = vr[47][4];       //           [4] 640 x 400 mono bitmap (with BMM)
    assign txtfix_o    = vr[47][5];       //           [5] text layer fixed (ignores the scroll)
    assign b1c_o       = vr[34][3:0];     // $D022: hires pixel 1 colour
    assign xscroll_o   = vr[22][2:0];     // $D016 XSCROLL
    assign yscroll_o   = vr[17][2:0];     // $D011 YSCROLL (3 = no shift)
    assign offx_o      = {vr[50][1:0], vr[49]};   // $D031 OFFSETXL, $D032 OFFSETXH
    assign offy_o      = {vr[52][0], vr[51]};     // $D033 OFFSETYL, $D034 OFFSETYH
    assign clutsel_o   = vr[55];          // $D037 [1:0] graphics [3:2] text [5:4] border CLUT
    assign sprclut_o   = {vr[57], vr[56]};// $D038 / $D039 sprite 0-7 CLUT, 2 bits each (reset 0x55)
    assign sprrel_o    = vr[58];          // $D03A sprite 0-7 position relative to the scroll

    // auto-scroll ($D035 AUTOSCROLLX, $D036 AUTOSCROLLY): [3] direction (1 = offset down),
    // [2:0] speed 0 off, 1 = 1 pixel every 8 frames, 2 = every 4, 3 = every 2, 4 = 1 pixel per
    // frame, 5 = 2, 6 = 4, 7 = 8. Applied at the frame step; the offsets wrap at 320 x 200
    // (640 x 400 in hires).
    function [3:0] as_step(input [2:0] s, input [2:0] f);
        case (s)
            3'd1:    as_step = (f == 3'd0)      ? 4'd1 : 4'd0;
            3'd2:    as_step = (f[1:0] == 2'd0) ? 4'd1 : 4'd0;
            3'd3:    as_step = (f[0] == 1'b0)   ? 4'd1 : 4'd0;
            3'd4:    as_step = 4'd1;
            3'd5:    as_step = 4'd2;
            3'd6:    as_step = 4'd4;
            3'd7:    as_step = 4'd8;
            default: as_step = 4'd0;
        endcase
    endfunction
    wire [10:0] as_w  = hires_o ? 11'd640 : 11'd320;
    wire [10:0] as_h  = hires_o ? 11'd400 : 11'd200;
    wire [3:0]  as_sx = as_step(vr[53][2:0], frame[2:0]);
    wire [3:0]  as_sy = as_step(vr[54][2:0], frame[2:0]);
    wire [10:0] as_ox = {1'b0, offx_o};
    wire [10:0] as_oy = {2'b0, offy_o};
    wire [10:0] as_xp = as_ox + {7'd0, as_sx};
    wire [10:0] as_yp = as_oy + {7'd0, as_sy};
    wire [10:0] as_xn = vr[53][3] ? ((as_ox >= {7'd0, as_sx}) ? as_ox - {7'd0, as_sx} : as_ox + as_w - {7'd0, as_sx})
                                  : ((as_xp >= as_w) ? as_xp - as_w : as_xp);
    wire [10:0] as_yn = vr[54][3] ? ((as_oy >= {7'd0, as_sy}) ? as_oy - {7'd0, as_sy} : as_oy + as_h - {7'd0, as_sy})
                                  : ((as_yp >= as_h) ? as_yp - as_h : as_yp);
    wire   [3:0] irq_en = vr[26][3:0];
    wire   vic_irq = |(irq_lat & irq_en);
    assign irq_o   = vic_irq;

    reg [7:0] vic_rd;
    always @(*) begin
        case (vra)
            6'h12: vic_rd = raster_i;
            6'h13, 6'h14, 6'h18: vic_rd = 8'hFF;
            6'h16: vic_rd = {2'b11, vr[22][5:0]};
            6'h19: vic_rd = {vic_irq, 3'b111, irq_lat};
            6'h1A: vic_rd = {4'hF, vr[26][3:0]};
            6'h1E: vic_rd = coll_mm;
            6'h1F: vic_rd = coll_md;
            6'h20, 6'h21, 6'h22, 6'h23, 6'h24, 6'h25, 6'h26,
            6'h27, 6'h28, 6'h29, 6'h2A, 6'h2B, 6'h2C, 6'h2D, 6'h2E:
                   vic_rd = {4'hF, vr[vra][3:0]};
            6'h30: vic_rd = frame;
            6'h32: vic_rd = {6'd0, vr[50][1:0]};
            6'h34: vic_rd = {7'd0, vr[52][0]};
            6'h35, 6'h36: vic_rd = {4'd0, vr[vra][3:0]};
            6'h3B, 6'h3C, 6'h3D, 6'h3E: vic_rd = 8'hFF;
            6'h3F: vic_rd = VICVER;
            default: vic_rd = vr[vra];
        endcase
    end

    // ---------------------------------------------------------- main logic
    reg clut_rd_wait;

    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            irq_lat <= 4'd0; coll_mm <= 8'd0; coll_md <= 8'd0; snap_mm <= 8'd0; snap_md <= 8'd0; frame <= 8'd0;
            t_ack_o <= 1'b0; t_rd_o <= 8'hFF;
            clut_we_o <= 1'b0; clut_addr_o <= 8'h00; clut_wd_o <= 8'h00; clut_rd_req_o <= 1'b0; clut_rd_wait <= 1'b0;
            for (k = 0; k < 64; k = k + 1) vr[k] <= 8'h00;
            vr[56] <= 8'h55; vr[57] <= 8'h55;  // sprites on CLUT1 (as before the 4 CLUTs)
        end else begin
            t_ack_o       <= 1'b0;
            clut_we_o     <= 1'b0;
            clut_rd_req_o <= 1'b0;

            // collisions: OR in the masks, clear on read; only the first collision of an
            // empty register raises the interrupt (VIC-II)
            // CPU read: clear at once. DMA read: the DMA reads one byte ahead, so the bits it read
            // are cleared only when that byte has been shifted out to the MKR.
            coll_mm <= ((rd_mm && t_cpu_i) ? 8'd0 : cons_mm ? (coll_mm & ~snap_mm) : coll_mm) | coll_mm_i;
            coll_md <= ((rd_md && t_cpu_i) ? 8'd0 : cons_md ? (coll_md & ~snap_md) : coll_md) | coll_md_i;
            if (rd_mm && !t_cpu_i) snap_mm <= coll_mm;
            if (rd_md && !t_cpu_i) snap_md <= coll_md;
            if (coll_mm == 8'd0 && coll_mm_i != 8'd0) irq_lat[2] <= 1'b1;
            if (coll_md == 8'd0 && coll_md_i != 8'd0) irq_lat[1] <= 1'b1;

            if (vbl_i) begin
                irq_lat[3] <= 1'b1;
                frame      <= frame + 8'd1;
                // auto-scroll (a bus write in the same clock, below, has priority)
                if (as_sx != 4'd0) begin vr[49] <= as_xn[7:0]; vr[50] <= {6'd0, as_xn[9:8]}; end
                if (as_sy != 4'd0) begin vr[51] <= as_yn[7:0]; vr[52] <= {7'd0, as_yn[8]};  end
            end

            // register bus access
            if (t_req_i) begin
                if (is_clut) begin
                    clut_addr_o <= t_addr_i[7:0];
                    clut_wd_o   <= t_wd_i;
                    if (t_we_i) begin
                        clut_we_o <= 1'b1;
                        t_ack_o   <= 1'b1;
                    end else begin
                        clut_rd_req_o <= 1'b1;
                        clut_rd_wait  <= 1'b1;
                    end
                end else begin
                    t_ack_o <= 1'b1;
                    t_rd_o  <= is_vic ? vic_rd : 8'hFF;
                    if (is_vic && t_we_i) begin
                        case (vra)
                            6'h19: irq_lat <= irq_lat & ~t_wd_i[3:0];
                            6'h1E, 6'h1F, 6'h30, 6'h3B, 6'h3C, 6'h3D, 6'h3E, 6'h3F: ;
                            default: vr[vra] <= t_wd_i;
                        endcase
                    end
                end
            end

            if (clut_rd_wait && clut_rd_valid_i) begin
                clut_rd_wait <= 1'b0;
                t_ack_o      <= 1'b1;
                t_rd_o       <= clut_rd_i;
            end
        end
    end

endmodule

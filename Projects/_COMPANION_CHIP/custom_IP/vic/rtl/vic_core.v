// -----------------------------------------------------------------------------
// vic_core.v
// Internal 16-bit bus of the VIC IP with two masters: the SPI DMA engine (first
// priority) and the APB port of the RISC-V CPU. It holds the bitmap RAM, the VIC
// registers ($D000-$D03F), the system registers ($D080-$D0BF) and the bus side of
// the CLUTs ($D400-$D4FF, inside vic_video).
//
// One bus access at a time. A DMA request that arrives while an APB access is
// running is held (DMA requests come at most once per 8 SCK periods).
//
// Address map (see doc/VIC_Plan.md section 4):
//   0x0000-0x7FFF bitmap (32,000 bytes used, 160 bytes per line, high nibble left)
//   0x8000-0x83FF screen RAM (character codes, 40 x 25 = 1,000 used)
//   0x8800-0x8FFF font (128 characters x 16-byte slot, line 0 at the top, bit 7 left)
//   0xD000-0xD03F VIC registers        0xD080-0xD0BF system registers
//   0xD400-0xD4FF CLUT0-CLUT3 at D400 / D440 / D480 / D4C0 (R, G, B, unused per entry)
//   0xD800-0xDBFF colour RAM ([3:0] foreground, [7:4] cell background)
//   0x9000-0x97FF sprite RAM (sprite n at n x 256, 21 lines x 12 bytes)
//   other addresses: read 0xFF, writes ignored
//
// APB: one byte per 32-bit word, bus address = PADDR[17:2], data in bits [7:0].
// -----------------------------------------------------------------------------
module vic_core #(
    parameter [7:0] VERSION = 8'h26,
    parameter [7:0] VICVER  = 8'h07
) (
    input  wire        clk_i,
    input  wire        rst_n_i,

    // APB target (CPU)
    input  wire        PSEL,
    input  wire        PENABLE,
    input  wire [17:0] PADDR,
    input  wire        PWRITE,
    input  wire [31:0] PWDATA,
    output reg  [31:0] PRDATA,
    output reg         PREADY,
    output wire        PSLVERR,
    output reg         int_o,

    // DMA master
    input  wire        dma_req_i,
    input  wire        dma_we_i,
    input  wire [15:0] dma_addr_i,
    input  wire [7:0]  dma_wd_i,
    output reg         dma_rd_valid_o,
    output reg  [7:0]  dma_rd_o,
    input  wire        dma_err_opc_i,
    input  wire        dma_cons_i,        // a DMA read byte was shifted out (for clear on read)
    input  wire [15:0] dma_cons_addr_i,
    input  wire [31:0] dma_cnt_wr_i,
    input  wire [31:0] dma_cnt_rd_i,
    input  wire [31:0] dma_cnt_trans_i,

    // video
    input  wire [14:0] bm_vaddr_i,
    output reg  [7:0]  bm_vq_o,
    input  wire [9:0]  txt_vaddr_i,
    output reg  [7:0]  scr_vq_o,
    output reg  [7:0]  col_vq_o,
    input  wire [10:0] fnt_vaddr_i,
    output reg  [7:0]  fnt_vq_o,
    input  wire [10:0] spr_vaddr_i,
    output reg  [7:0]  spr_vq_o,
    output wire [375:0] sregs_o,          // $D000-$D02E for the sprite unit
    input  wire [7:0]  coll_mm_i,         // sprite-sprite collision mask (per clock)
    input  wire [7:0]  coll_md_i,         // sprite-foreground collision mask (per clock)
    output wire        ovl_o,
    output wire        font10_o,
    output wire        cellbg_o,
    output wire        hires_o,
    output wire        txtfix_o,          // $D02F bit 5: text layer not scrolled
    output wire [9:0]  offx_o,           // OFFSETX ( /  [1:0])
    output wire [8:0]  offy_o,            // OFFSETY ( /  [0])
    output wire [2:0]  xscroll_o,         //  [2:0]
    output wire [2:0]  yscroll_o,         //  [2:0]
    output wire [3:0]  b1c_o,
    output wire        bmm_o,
    output wire        den_o,
    output wire        rsel_o,
    output wire        csel_o,
    output wire [3:0]  ec_o,
    output wire [3:0]  b0c_o,
    output wire        clut_swap_o,
    output wire        clut_we_o,
    output wire [7:0]  clut_addr_o,
    output wire [7:0]  clutsel_o,         // $D037 CLUTSEL
    output wire [15:0] sprclut_o,         // $D038 / $D039 SPRCLUTA / SPRCLUTB
    output wire [7:0]  sprrel_o,          // $D03A SPRREL
    output wire [7:0]  clut_wd_o,
    output wire        clut_rd_req_o,
    input  wire        clut_rd_valid_i,
    input  wire [7:0]  clut_rd_i,
    input  wire        vbl_i,
    input  wire        vblank_i,
    input  wire [7:0]  raster_i,

    // reset controller
    output wire        rstc_wr_o,
    output wire [2:0]  rstc_wdata_o,
    input  wire [4:0]  rstc_stat_i,

    // MKR and board
    output wire [7:0]  spi_status_o,
    output reg         mkr_irq_n_o,
    input  wire [1:0]  dip_i,
    output wire [3:0]  led_o
);

    assign PSLVERR = 1'b0;

    // ------------------------------------------------------------------ bus
    localparam [2:0] RG_NONE = 3'd0, RG_BM = 3'd1, RG_REG = 3'd2, RG_CLUT = 3'd3,
                     RG_SCR  = 3'd4, RG_FNT = 3'd5, RG_COL = 3'd6, RG_SPR = 3'd7;

    reg        hq_v, hq_we;               // held DMA request
    reg [15:0] hq_a;
    reg [7:0]  hq_d;

    reg        busy;                      // an access is running
    reg        b_m;                       // master of the running access: 0 DMA, 1 CPU
    reg        b_we;
    reg [15:0] b_a;
    reg [7:0]  b_d;
    reg [2:0]  b_rg;
    reg [1:0]  b_cnt;
    reg        apb_issued;

    wire apb_acc  = PSEL & PENABLE & ~PREADY;
    wire dma_pend = dma_req_i | hq_v;
    wire [15:0] n_a  = dma_req_i ? dma_addr_i : hq_v ? hq_a : PADDR[17:2];
    wire        n_we = dma_req_i ? dma_we_i   : hq_v ? hq_we : PWRITE;
    wire [7:0]  n_d  = dma_req_i ? dma_wd_i   : hq_v ? hq_d  : PWDATA[7:0];
    wire        n_m  = ~dma_pend;
    wire        start = ~busy & (dma_pend | (apb_acc & ~apb_issued));

    function [2:0] region(input [15:0] a);
        begin
            if (a[15] == 1'b0)                              region = RG_BM;
            else if (a[15:10] == 6'b1000_00)                region = RG_SCR;   // 8000-83FF
            else if (a[15:11] == 5'b1000_1)                 region = RG_FNT;   // 8800-8FFF
            else if (a[15:11] == 5'b1001_0)                 region = RG_SPR;   // 9000-97FF
            else if (a[15:8] == 8'hD0 && a[7:6] != 2'b01 &&
                     a[7:6] != 2'b11)                        region = RG_REG;   // D000-D03F, D080-D0BF
            else if (a[15:8] == 8'hD4)                      region = RG_CLUT;  // D400-D4FF
            else if (a[15:10] == 6'b1101_10)                region = RG_COL;   // D800-DBFF
            else                                            region = RG_NONE;
        end
    endfunction

    // the access is performed in the first clock after it is started
    wire acc   = busy & (b_cnt == 2'd0);
    wire acc_w = acc &  b_we;
    wire acc_r = acc & ~b_we;
    wire rd_mm = acc_r && (b_rg == 3'd2) && (b_a[15:6] == 10'b1101_0000_00) && (b_a[5:0] == 6'h1E);
    wire rd_md = acc_r && (b_rg == 3'd2) && (b_a[15:6] == 10'b1101_0000_00) && (b_a[5:0] == 6'h1F);

    // ------------------------------------------------------------ bitmap RAM
    // true dual port: port A video read, port B bus read / write (32 EBR)
    reg [7:0] bm [0:32767] /* synthesis syn_ramstyle = "block_ram" */;
    reg [7:0] bm_bq;
    always @(posedge clk_i) begin
        bm_vq_o <= bm[bm_vaddr_i];
    end
    always @(posedge clk_i) begin
        if (acc && b_rg == RG_BM) begin
            if (b_we) bm[b_a[14:0]] <= b_d;
            bm_bq <= bm[b_a[14:0]];
        end
    end

    // ------------------------------------------------- screen, colour, font RAM
    // true dual port each: port A video read, port B bus read / write (1 + 1 + 2 EBR)
    reg [7:0] scr [0:1023] /* synthesis syn_ramstyle = "block_ram" */;
    reg [7:0] col [0:1023] /* synthesis syn_ramstyle = "block_ram" */;
    reg [7:0] fnt [0:2047] /* synthesis syn_ramstyle = "block_ram" */;
    reg [7:0] scr_bq, col_bq, fnt_bq;
    always @(posedge clk_i) begin
        scr_vq_o <= scr[txt_vaddr_i];
        col_vq_o <= col[txt_vaddr_i];
        fnt_vq_o <= fnt[fnt_vaddr_i];
    end
    always @(posedge clk_i) begin
        if (acc && b_rg == RG_SCR) begin
            if (b_we) scr[b_a[9:0]] <= b_d;
            scr_bq <= scr[b_a[9:0]];
        end
    end
    always @(posedge clk_i) begin
        if (acc && b_rg == RG_COL) begin
            if (b_we) col[b_a[9:0]] <= b_d;
            col_bq <= col[b_a[9:0]];
        end
    end
    always @(posedge clk_i) begin
        if (acc && b_rg == RG_FNT) begin
            if (b_we) fnt[b_a[10:0]] <= b_d;
            fnt_bq <= fnt[b_a[10:0]];
        end
    end

    // ------------------------------------------------------------ sprite RAM
    // true dual port: port A sprite fetch, port B bus read / write (2 EBR)
    reg [7:0] spr [0:2047] /* synthesis syn_ramstyle = "block_ram" */;
    reg [7:0] spr_bq;
    always @(posedge clk_i) begin
        spr_vq_o <= spr[spr_vaddr_i];
    end
    always @(posedge clk_i) begin
        if (acc && b_rg == RG_SPR) begin
            if (b_we) spr[b_a[10:0]] <= b_d;
            spr_bq <= spr[b_a[10:0]];
        end
    end

    // --------------------------------------------------------- VIC registers
    reg [7:0] vr [0:63];
    integer k;
    initial for (k = 0; k < 64; k = k + 1) vr[k] = 8'h00;

    reg [3:0] irq_lat;                    // $D019 [1] MBC [2] MMC [3] VBL ([0] unused)
    reg [7:0] coll_mm, coll_md;           // $D01E / $D01F, cleared on read
    reg [7:0] snap_mm, snap_md;           // value given to a DMA read, cleared once it is shifted out
    wire      cons_mm = dma_cons_i && (dma_cons_addr_i == 16'hD01E);
    wire      cons_md = dma_cons_i && (dma_cons_addr_i == 16'hD01F);

    genvar gi;
    generate
        for (gi = 0; gi < 47; gi = gi + 1) begin : g_sregs
            assign sregs_o[8 * gi +: 8] = vr[gi];
        end
    endgenerate
    reg [7:0] frame;

    wire [5:0] vra = b_a[5:0];
    wire       is_vic = (b_a[15:6] == 10'b1101_0000_00);   // D000-D03F
    wire       is_sys = (b_a[15:6] == 10'b1101_0000_10);   // D080-D0BF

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

    // ------------------------------------------------------ system registers
    //   0x80-0x83 ID "XO4C"  0x84 VERSION  0x85 CAPS  0x87 SCRATCH
    //   0x88 STATUS [7] error [6] vblank [5] CPU ready [4] VIC IRQ
    //   0x89 SYS_IRQ [2] mailbox from the CPU (W1C)   0x8A SYS_IRQ_EN
    //   0x92 ERR [2] bad opcode (W1C)
    //   0x94-0x97 MBOX_IN (MKR -> CPU; a write of 0x97 by the MKR interrupts the CPU)
    //   0x98-0x9B MBOX_OUT (CPU -> MKR; a write of 0x9B by the CPU interrupts the MKR)
    //   0x9C LED  0x9D DIP
    //   CPU only: 0xA0 CPU_CTRL [0] ready  0xA1 MKR_RST W: [0] hold [1] pulse [2] boot,
    //             R: controller status  0xA4-0xA7 SPI write bytes  0xA8-0xAB SPI read bytes
    //             0xAC-0xAF SPI transactions  0xB0 CPU_IRQ [0] mailbox in (W1C) [1] VIC IRQ
    //             0xB1 CPU_IRQ_EN
    reg [7:0]  scratch, sys_irq_en, cpu_ctrl, cpu_irq_en;
    reg [3:0]  led;
    reg        mbo_evt, mbi_evt, err_opc;
    reg [31:0] mbox_in, mbox_out;
    reg [1:0]  dip_s1, dip_s2;
    always @(posedge clk_i) begin dip_s1 <= dip_i; dip_s2 <= dip_s1; end

    wire [7:0] status_now = {err_opc, vblank_i, cpu_ctrl[0], vic_irq, 4'd0};
    assign spi_status_o = status_now;

    reg [7:0] sys_rd;
    always @(*) begin
        case (b_a[5:0])
            6'h00: sys_rd = 8'h58;  6'h01: sys_rd = 8'h4F;  6'h02: sys_rd = 8'h34;  6'h03: sys_rd = 8'h43;
            6'h04: sys_rd = VERSION;
            6'h05: sys_rd = 8'hFF;                           // CAPS: [0] bitmap [1] text [2] 640x400 mono [3] sprites [4] scroll [5] 4 CLUTs [6] relative sprites [7] fixed text
            6'h07: sys_rd = scratch;
            6'h08: sys_rd = status_now;
            6'h09: sys_rd = {5'd0, mbo_evt, 2'd0};
            6'h0A: sys_rd = sys_irq_en;
            6'h12: sys_rd = {5'd0, err_opc, 2'd0};
            6'h14: sys_rd = mbox_in[7:0];   6'h15: sys_rd = mbox_in[15:8];
            6'h16: sys_rd = mbox_in[23:16]; 6'h17: sys_rd = mbox_in[31:24];
            6'h18: sys_rd = mbox_out[7:0];  6'h19: sys_rd = mbox_out[15:8];
            6'h1A: sys_rd = mbox_out[23:16]; 6'h1B: sys_rd = mbox_out[31:24];
            6'h1C: sys_rd = {4'd0, led};
            6'h1D: sys_rd = {6'd0, dip_s2};
            6'h20: sys_rd = cpu_ctrl;
            6'h21: sys_rd = {3'd0, rstc_stat_i};
            6'h24: sys_rd = dma_cnt_wr_i[7:0];    6'h25: sys_rd = dma_cnt_wr_i[15:8];
            6'h26: sys_rd = dma_cnt_wr_i[23:16];  6'h27: sys_rd = dma_cnt_wr_i[31:24];
            6'h28: sys_rd = dma_cnt_rd_i[7:0];    6'h29: sys_rd = dma_cnt_rd_i[15:8];
            6'h2A: sys_rd = dma_cnt_rd_i[23:16];  6'h2B: sys_rd = dma_cnt_rd_i[31:24];
            6'h2C: sys_rd = dma_cnt_trans_i[7:0]; 6'h2D: sys_rd = dma_cnt_trans_i[15:8];
            6'h2E: sys_rd = dma_cnt_trans_i[23:16]; 6'h2F: sys_rd = dma_cnt_trans_i[31:24];
            6'h30: sys_rd = {6'd0, vic_irq, mbi_evt};
            6'h31: sys_rd = cpu_irq_en;
            default: sys_rd = 8'h00;
        endcase
    end

    assign rstc_wr_o    = acc_w && is_sys && (b_a[5:0] == 6'h21) && b_m;
    assign rstc_wdata_o = b_d[2:0];
    assign led_o        = led;

    // ---------------------------------------------------------- CLUT access
    assign clut_we_o     = acc_w && (b_rg == RG_CLUT);
    assign clut_rd_req_o = acc_r && (b_rg == RG_CLUT);
    assign clut_addr_o   = b_a[7:0];
    assign clut_wd_o     = b_d;

    // ---------------------------------------------------------- main logic
    reg [7:0] reg_q;
    reg       done;
    reg [7:0] done_d;

    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            hq_v <= 1'b0; hq_we <= 1'b0; hq_a <= 16'h0; hq_d <= 8'h0;
            busy <= 1'b0; b_m <= 1'b0; b_we <= 1'b0; b_a <= 16'h0; b_d <= 8'h0; b_rg <= RG_NONE; b_cnt <= 2'd0;
            apb_issued <= 1'b0; PREADY <= 1'b0; PRDATA <= 32'd0;
            dma_rd_valid_o <= 1'b0; dma_rd_o <= 8'h00;
            irq_lat <= 4'd0; coll_mm <= 8'd0; coll_md <= 8'd0; snap_mm <= 8'd0; snap_md <= 8'd0; frame <= 8'd0;
            scratch <= 8'd0; sys_irq_en <= 8'd0; cpu_ctrl <= 8'd0; cpu_irq_en <= 8'd0; led <= 4'd0;
            mbo_evt <= 1'b0; mbi_evt <= 1'b0; err_opc <= 1'b0; mbox_in <= 32'd0; mbox_out <= 32'd0;
            reg_q <= 8'h00; done <= 1'b0; done_d <= 8'h00;
            mkr_irq_n_o <= 1'b1; int_o <= 1'b0;
            for (k = 0; k < 64; k = k + 1) vr[k] <= 8'h00;
            vr[56] <= 8'h55; vr[57] <= 8'h55;  // sprites on CLUT1 (as before the 4 CLUTs)
        end else begin
            dma_rd_valid_o <= 1'b0;
            PREADY         <= 1'b0;
            done           <= 1'b0;

            // collisions: OR in the masks, clear on read; only the first collision of an
            // empty register raises the interrupt (VIC-II)
            // CPU read: clear at once. DMA read: the DMA reads one byte ahead, so the bits it read
            // are cleared only when that byte has been shifted out to the MKR.
            coll_mm <= ((rd_mm && b_m) ? 8'd0 : cons_mm ? (coll_mm & ~snap_mm) : coll_mm) | coll_mm_i;
            coll_md <= ((rd_md && b_m) ? 8'd0 : cons_md ? (coll_md & ~snap_md) : coll_md) | coll_md_i;
            if (rd_mm && !b_m) snap_mm <= coll_mm;
            if (rd_md && !b_m) snap_md <= coll_md;
            if (coll_mm == 8'd0 && coll_mm_i != 8'd0) irq_lat[2] <= 1'b1;
            if (coll_md == 8'd0 && coll_md_i != 8'd0) irq_lat[1] <= 1'b1;

            if (vbl_i) begin
                irq_lat[3] <= 1'b1;
                frame      <= frame + 8'd1;
                // auto-scroll (a bus write in the same clock, below, has priority)
                if (as_sx != 4'd0) begin vr[49] <= as_xn[7:0]; vr[50] <= {6'd0, as_xn[9:8]}; end
                if (as_sy != 4'd0) begin vr[51] <= as_yn[7:0]; vr[52] <= {7'd0, as_yn[8]};  end
            end
            if (dma_err_opc_i) err_opc <= 1'b1;

            mkr_irq_n_o <= ~(vic_irq | (mbo_evt & sys_irq_en[2]));
            int_o       <= |({vic_irq, mbi_evt} & cpu_irq_en[1:0]);

            // hold a DMA request that cannot start now
            if (dma_req_i && busy) begin
                hq_v <= 1'b1; hq_we <= dma_we_i; hq_a <= dma_addr_i; hq_d <= dma_wd_i;
            end

            // start an access
            if (start) begin
                busy  <= 1'b1;
                b_m   <= n_m;
                b_we  <= n_we;
                b_a   <= n_a;
                b_d   <= n_d;
                b_rg  <= region(n_a);
                b_cnt <= 2'd0;
                if (!dma_req_i && hq_v) hq_v <= 1'b0;
                if (n_m) apb_issued <= 1'b1;
            end

            // perform the access
            if (acc) begin
                b_cnt <= 2'd1;
                reg_q <= 8'hFF;
                if (b_rg == RG_REG) begin
                    if (is_vic) begin
                        reg_q <= vic_rd;
                        if (b_we) begin
                            case (vra)
                                6'h19: irq_lat <= irq_lat & ~b_d[3:0];
                                6'h1E, 6'h1F, 6'h30, 6'h3B, 6'h3C, 6'h3D, 6'h3E, 6'h3F: ;
                                default: vr[vra] <= b_d;
                            endcase
                        end
                    end else begin
                        reg_q <= sys_rd;
                        if (b_we) begin
                            case (b_a[5:0])
                                6'h07: scratch <= b_d;
                                6'h09: if (b_d[2]) mbo_evt <= 1'b0;
                                6'h0A: sys_irq_en <= b_d;
                                6'h12: if (b_d[2]) err_opc <= 1'b0;
                                6'h14: mbox_in[7:0]   <= b_d;
                                6'h15: mbox_in[15:8]  <= b_d;
                                6'h16: mbox_in[23:16] <= b_d;
                                6'h17: begin mbox_in[31:24] <= b_d; if (!b_m) mbi_evt <= 1'b1; end
                                6'h18: mbox_out[7:0]   <= b_d;
                                6'h19: mbox_out[15:8]  <= b_d;
                                6'h1A: mbox_out[23:16] <= b_d;
                                6'h1B: begin mbox_out[31:24] <= b_d; if (b_m) mbo_evt <= 1'b1; end
                                6'h1C: led <= b_d[3:0];
                                6'h20: if (b_m) cpu_ctrl <= b_d;
                                6'h30: if (b_m && b_d[0]) mbi_evt <= 1'b0;
                                6'h31: if (b_m) cpu_irq_en <= b_d;
                                default: ;
                            endcase
                        end
                    end
                end
            end

            // complete the access
            if (busy && b_cnt == 2'd1) begin
                if (b_rg == RG_CLUT && !b_we) begin
                    if (clut_rd_valid_i) begin
                        busy <= 1'b0; done <= 1'b1; done_d <= clut_rd_i;
                    end
                end else begin
                    busy <= 1'b0; done <= 1'b1;
                    case (b_rg)
                        RG_BM:   done_d <= bm_bq;
                        RG_SCR:  done_d <= scr_bq;
                        RG_COL:  done_d <= col_bq;
                        RG_FNT:  done_d <= fnt_bq;
                        RG_SPR:  done_d <= spr_bq;
                        default: done_d <= reg_q;
                    endcase
                end
            end

            if (done) begin
                if (!b_m) begin
                    dma_rd_valid_o <= ~b_we;
                    dma_rd_o       <= done_d;
                end else begin
                    PREADY     <= 1'b1;
                    PRDATA     <= {24'd0, done_d};
                    apb_issued <= 1'b0;
                end
            end
        end
    end

endmodule

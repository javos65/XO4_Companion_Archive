// -----------------------------------------------------------------------------
// vic.v  (VIC IP 2.1, design version 0x2B, VICVER 0x07)
// VIC: VIC-II style video controller with 4-bit colour and HDMI output (720x480p, 48 kHz
// audio from aud_i in data islands, vic_hdmi); HDMI = 0 gives plain DVI as in VIC 2.0.
//
//   mkr_spi IP --register bus--> vic_regs: VIC registers $D000-$D03F, CLUT $D400-$D4FF
//   Propel RAM_DP_True x 5 (bitmap, screen, colour, font, sprites): port A read here
//   (memif masters, read only), port B written by mkr_spi
//   vic_video: CEA 720x480p @ 59.94 Hz (858 x 525, 640-clock picture + 40-pixel side
//   borders), 320x200 window, border, CLUT --> vic_hdmi (HDMI = 1, audio data islands)
//   or DVI (HDMI = 0) --> TMDS. HIRES_EN = 0 removes the 640x400 mono mode (0x2B).
//
// In VIC 1.0 the SPI target, the SPI DMA, the system registers, the MKR reset
// controller and the video RAMs were inside this IP; from 2.0 they are in the mkr_spi
// IP and in Propel RAM blocks, so that a second block (the SID, target 1) shares the SPI link.
//
// clk_i is the pixel clock (27 MHz) and also the system clock of the SoC.
// clk_ser_i = 5 x clk_i (135 MHz) from the same PLL.
// The RAM read ports must have 1 clock of read latency (RAM_DP_True REGMODE off).
// -----------------------------------------------------------------------------
module vic #(
    parameter VICVER = 7,                  // VIC register-set version, read at $D03F
    parameter HDMI   = 1,                  // 1: HDMI with audio data islands, 0: DVI
    parameter HIRES_EN = 0,                // 1: 640x400 mono mode ($D02F bit 4); 0: removed
                                           // (design 0x2B: logic freed for the sidplayer IP)
    parameter BOOT_ROM = "C:/lscc/workspace/MachXO4C_ARD_COMPANION/VICII/soc/init/boot_rom.mem"
                                           // boot screen written after every reset (see below)
) (
    input  wire        clk_i,
    input  wire        clk_ser_i,
    input  wire        pll_lock_i,
    input  wire        rst_n_i,

    // register bus from mkr_spi
    input  wire        t_req_i,
    input  wire        t_we_i,
    input  wire [15:0] t_addr_i,
    input  wire [7:0]  t_wd_i,
    input  wire        t_cpu_i,
    output wire        t_ack_o,
    output wire [7:0]  t_rd_o,
    input  wire        t_cons_i,
    input  wire [15:0] t_cons_addr_i,
    output wire        irq_o,             // VIC IRQ (level)
    output wire        vblank_o,          // 1 outside the display window

    // audio for HDMI (from the SID: 16-bit signed samples, one strobe per sample at 48 kHz)
    input  wire [15:0] aud_i,
    input  wire        aud_stb_i,

    // video RAM read ports (memif masters to RAM_DP_True port A)
    output wire        vbm_ce_o,
    output wire [14:0] vbm_addr_o,
    output wire [7:0]  vbm_wd_o,
    output wire        vbm_we_o,
    input  wire [7:0]  vbm_rd_i,
    output wire        vscr_ce_o,
    output wire [9:0]  vscr_addr_o,
    output wire [7:0]  vscr_wd_o,
    output wire        vscr_we_o,
    input  wire [7:0]  vscr_rd_i,
    output wire        vcol_ce_o,
    output wire [9:0]  vcol_addr_o,
    output wire [7:0]  vcol_wd_o,
    output wire        vcol_we_o,
    input  wire [7:0]  vcol_rd_i,
    output wire        vfnt_ce_o,
    output wire [10:0] vfnt_addr_o,
    output wire [7:0]  vfnt_wd_o,
    output wire        vfnt_we_o,
    input  wire [7:0]  vfnt_rd_i,
    output wire        vspr_ce_o,
    output wire [10:0] vspr_addr_o,
    output wire [7:0]  vspr_wd_o,
    output wire        vspr_we_o,
    input  wire [7:0]  vspr_rd_i,

    output wire        tmds_clk_p_o,
    output wire        tmds_clk_n_o,
    output wire [2:0]  tmds_d_p_o,
    output wire [2:0]  tmds_d_n_o
);

    // ------------------------------------------------------------- resets
    wire rst_async_n = pll_lock_i & rst_n_i;
    reg [3:0] rst_pix_sr = 4'hF;
    reg [3:0] rst_ser_sr = 4'hF;
    always @(posedge clk_i or negedge rst_async_n)
        if (!rst_async_n) rst_pix_sr <= 4'hF; else rst_pix_sr <= {rst_pix_sr[2:0], 1'b0};
    always @(posedge clk_ser_i or negedge rst_async_n)
        if (!rst_async_n) rst_ser_sr <= 4'hF; else rst_ser_sr <= {rst_ser_sr[2:0], 1'b0};
    wire rst_pix = rst_pix_sr[3];
    wire rst_ser = rst_ser_sr[3];

    // ------------------------------------------------------------- boot screen restore
    // The RAM init files (boot_screen.py) load only at configuration. After every reset (also the
    // soft reset by the button, which does not reload the FPGA) this sequencer writes the boot
    // screen again through port A: 1024 clocks (38 us), screen RAM = spaces with the banner on
    // rows 1 and 3, colour RAM = $0B with $08 under the row 1 banner. Keep in step with
    // custom_IP\vic\tools\boot_screen.py (VICII\soc\init\boot_scr.mem / boot_col.mem).
    // The boot text is a ROM in one EBR (the logic version did not fit: 4703 of 4700 slices), so
    // the write runs one clock behind the counter: bwe / ba / brom_q.
    reg  [10:0] bclr = 11'd0;             // [10] = done; also runs after configuration (same data)
    wire        bclr_on = ~bclr[10];
    reg         bwe = 1'b0;
    reg  [9:0]  ba = 10'd0;
    always @(posedge clk_i) begin
        if (rst_pix) begin bclr <= 11'd0; bwe <= 1'b0; end
        else begin
            if (bclr_on) bclr <= bclr + 11'd1;
            bwe <= bclr_on;
        end
        ba     <= bclr[9:0];
    end
    // the ROM: 1024 x 9 in one EBR, filled from BOOT_ROM (same pattern as the cpu6510 memory),
    // data one clock after the address. [8] = 1 where the colour RAM gets $08 (row 1 banner),
    // else $0B; [7:0] = screen code. boot_rom.mem is made from boot_scr.mem and boot_col.mem.
    reg [8:0] brom [0:1023];
    reg [8:0] brom_q;
    initial $readmemh(BOOT_ROM, brom);
    always @(posedge clk_i) brom_q <= brom[bclr[9:0]];

    // ------------------------------------------------------------- RAM ports
    wire [9:0] txt_vaddr;
    assign vbm_ce_o  = 1'b1;  assign vbm_wd_o  = 8'h00;  assign vbm_we_o  = 1'b0;
    assign vscr_ce_o = 1'b1;  assign vscr_wd_o = brom_q[7:0];  assign vscr_we_o = bwe;
    assign vcol_ce_o = 1'b1;  assign vcol_we_o = bwe;
    assign vcol_wd_o = brom_q[8] ? 8'h08 : 8'h0B;
    assign vfnt_ce_o = 1'b1;  assign vfnt_wd_o = 8'h00;  assign vfnt_we_o = 1'b0;
    assign vspr_ce_o = 1'b1;  assign vspr_wd_o = 8'h00;  assign vspr_we_o = 1'b0;
    wire [9:0] txt_a = bwe ? ba : txt_vaddr;
    assign vscr_addr_o = txt_a;           // screen and colour RAM share the text address
    assign vcol_addr_o = txt_a;

    // ------------------------------------------------------------- registers
    wire        ovl, font10, cellbg, hires_r, txtfix;
    wire        hires = (HIRES_EN != 0) & hires_r;   // tied to 0: synthesis removes the hires logic
    wire [3:0]  b1c;
    wire [7:0]  coll_mm, coll_md;
    wire [375:0] sregs;
    wire [9:0]  offx;
    wire [8:0]  offy;
    wire [2:0]  xscroll, yscroll;
    wire        bmm, den, rsel, csel, clut_swap, clut_we, clut_rd_req, clut_rd_valid;
    wire [3:0]  ec, b0c;
    wire [7:0]  clut_addr, clutsel, sprrel;
    wire [15:0] sprclut;
    wire [7:0]  clut_wd, clut_rd, raster;
    wire        vbl;

    vic_regs #(.VICVER(VICVER)) u_regs (
        .clk_i(clk_i), .rst_n_i(rst_n_i),
        .t_req_i(t_req_i), .t_we_i(t_we_i), .t_addr_i(t_addr_i), .t_wd_i(t_wd_i), .t_cpu_i(t_cpu_i),
        .t_ack_o(t_ack_o), .t_rd_o(t_rd_o), .t_cons_i(t_cons_i), .t_cons_addr_i(t_cons_addr_i), .irq_o(irq_o),
        .sregs_o(sregs), .coll_mm_i(coll_mm), .coll_md_i(coll_md),
        .ovl_o(ovl), .font10_o(font10), .cellbg_o(cellbg), .hires_o(hires_r), .txtfix_o(txtfix),
        .offx_o(offx), .offy_o(offy), .xscroll_o(xscroll), .yscroll_o(yscroll), .b1c_o(b1c),
        .bmm_o(bmm), .den_o(den), .rsel_o(rsel), .csel_o(csel), .ec_o(ec), .b0c_o(b0c),
        .clut_swap_o(clut_swap), .clut_we_o(clut_we), .clut_addr_o(clut_addr), .clut_wd_o(clut_wd),
        .clutsel_o(clutsel), .sprclut_o(sprclut), .sprrel_o(sprrel),
        .clut_rd_req_o(clut_rd_req), .clut_rd_valid_i(clut_rd_valid), .clut_rd_i(clut_rd),
        .vbl_i(vbl), .raster_i(raster)
    );

    // ------------------------------------------------------------- video
    wire       de, hs_n, vs_n;
    wire [7:0] r, g, b;
    wire [9:0] vh, vv;

    vic_video u_video (
        .clk_i(clk_i), .rst_i(rst_pix),
        .bmm_i(bmm), .den_i(den), .rsel_i(rsel), .csel_i(csel), .ec_i(ec), .b0c_i(b0c),
        .clut_swap_i(clut_swap), .clutsel_i(clutsel), .sprclut_i(sprclut), .sprrel_i(sprrel), .ovl_i(ovl), .font10_i(font10), .cellbg_i(cellbg), .hires_i(hires), .txtfix_i(txtfix), .b1c_i(b1c),
        .sregs_i(sregs), .offx_i(offx), .offy_i(offy), .xscroll_i(xscroll), .yscroll_i(yscroll),
        .spr_addr_o(vspr_addr_o), .spr_q_i(vspr_rd_i), .coll_mm_o(coll_mm), .coll_md_o(coll_md),
        .bm_addr_o(vbm_addr_o), .bm_q_i(vbm_rd_i),
        .txt_addr_o(txt_vaddr), .scr_q_i(vscr_rd_i), .col_q_i(vcol_rd_i),
        .fnt_addr_o(vfnt_addr_o), .fnt_q_i(vfnt_rd_i),
        .clut_we_i(clut_we), .clut_addr_i(clut_addr), .clut_wd_i(clut_wd),
        .clut_rd_req_i(clut_rd_req), .clut_rd_valid_o(clut_rd_valid), .clut_rd_o(clut_rd),
        .de_o(de), .hs_n_o(hs_n), .vs_n_o(vs_n), .r_o(r), .g_o(g), .b_o(b), .h_o(vh), .v_o(vv),
        .vbl_o(vbl), .vblank_o(vblank_o), .raster_o(raster)
    );

    // ------------------------------------------------------------- HDMI data islands (audio)
    wire [2:0] hbyp;
    wire [9:0] hsym0, hsym1, hsym2;
    wire       c1c0, c2c0;
    vic_hdmi #(.HDMI(HDMI)) u_hdmi (
        .clk_i(clk_i), .rst_i(rst_pix), .h_i(vh), .v_i(vv), .hs_n_i(hs_n), .vs_n_i(vs_n),
        .aud_i(aud_i), .aud_stb_i(aud_stb_i),
        .byp_o(hbyp), .sym0_o(hsym0), .sym1_o(hsym1), .sym2_o(hsym2), .c1_c0_o(c1c0), .c2_c0_o(c2c0)
    );

    // ------------------------------------------------------------- TMDS
    // ch0 = blue + HSYNC/VSYNC, ch1 = green, ch2 = red (DVI 1.0); HDMI preambles on ch1 / ch2
    wire [9:0] sym0, sym1, sym2;
    vic_tmds_enc u_enc0 (.clk(clk_i), .rst(rst_pix), .de(de), .d(b), .c0(hs_n), .c1(vs_n),
                         .byp(hbyp[0]), .sym(hsym0), .q(sym0));
    vic_tmds_enc u_enc1 (.clk(clk_i), .rst(rst_pix), .de(de), .d(g), .c0(c1c0), .c1(1'b0),
                         .byp(hbyp[1]), .sym(hsym1), .q(sym1));
    vic_tmds_enc u_enc2 (.clk(clk_i), .rst(rst_pix), .de(de), .d(r), .c0(c2c0), .c1(1'b0),
                         .byp(hbyp[2]), .sym(hsym2), .q(sym2));

    reg [2:0] phase;
    always @(posedge clk_ser_i)
        if (rst_ser) phase <= 3'd0;
        else         phase <= (phase == 3'd4) ? 3'd0 : phase + 3'd1;
    wire load = (phase == 3'd0);

    localparam [9:0] TMDS_CLK_SYM = 10'b00000_11111;
    vic_tmds_ser u_ser_clk (.clk_ser(clk_ser_i), .rst_ser(rst_ser), .load(load), .sym(TMDS_CLK_SYM),
                            .q_p(tmds_clk_p_o), .q_n(tmds_clk_n_o));
    vic_tmds_ser u_ser_d0  (.clk_ser(clk_ser_i), .rst_ser(rst_ser), .load(load), .sym(sym0),
                            .q_p(tmds_d_p_o[0]), .q_n(tmds_d_n_o[0]));
    vic_tmds_ser u_ser_d1  (.clk_ser(clk_ser_i), .rst_ser(rst_ser), .load(load), .sym(sym1),
                            .q_p(tmds_d_p_o[1]), .q_n(tmds_d_n_o[1]));
    vic_tmds_ser u_ser_d2  (.clk_ser(clk_ser_i), .rst_ser(rst_ser), .load(load), .sym(sym2),
                            .q_p(tmds_d_p_o[2]), .q_n(tmds_d_n_o[2]));

endmodule

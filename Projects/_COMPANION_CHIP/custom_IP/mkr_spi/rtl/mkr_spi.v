// -----------------------------------------------------------------------------
// mkr_spi.v
// MKR SPI interface of the MKR XO4 Companion (version 0x2B): the SPI target for the
// Arduino MKR1000, the SPI DMA engine, the bus hub with the system registers, and the
// MKR reset controller. Split out of the VIC IP so that a second block (a SID sound
// block, later) can be reached over the same SPI link.
//
//   MKR1000 --SPI mode 0, 12 MHz--> mkr_spi_target (SCK domain) --> mkr_spi_dma (clk_i)
//   mkr_spi_dma / APB (CPU) --> mkr_spi_hub --> memory port B of the 5 VIC RAMs (memif)
//                                           --> register bus t0 (VIC) / t1 (second block)
//   mkr_spi_rstctl: holds the MKR in reset until released (open drain, never high)
//
// All logic except the SPI shift registers runs on clk_i (27 MHz system clock).
// See doc/VIC_Plan.md and the VIC-II specification for the address map.
// -----------------------------------------------------------------------------
module mkr_spi #(
    parameter integer CLK_HZ           = 27000000,
    parameter integer HOLD_AT_RESET    = 1,
    parameter integer AUTO_MS          = 500,
    parameter integer DIP_BYPASS_LEVEL = 0,
    parameter integer T1_EN            = 0
) (
    input  wire        clk_i,
    input  wire        rst_n_i,

    // APB target (CPU)
    input  wire        PSEL,
    input  wire        PENABLE,
    input  wire [17:0] PADDR,
    input  wire        PWRITE,
    input  wire [31:0] PWDATA,
    output wire [31:0] PRDATA,
    output wire        PREADY,
    output wire        PSLVERR,
    output wire        int_o,

    // MKR1000
    input  wire        mkr_sck_i,
    input  wire        mkr_cs_n_i,
    input  wire        mkr_mosi_i,
    output wire        mkr_miso_o,
    output wire        mkr_irq_n_o,
    output wire        mkr_rst_n_o,

    // board
    input  wire [1:0]  dip_i,
    output wire [3:0]  led_o,

    // memory port B of the VIC RAMs (memif masters; read data one clock after the address)
    output wire        mbm_ce_o,
    output wire [14:0] mbm_addr_o,
    output wire [7:0]  mbm_wd_o,
    output wire        mbm_we_o,
    input  wire [7:0]  mbm_rd_i,
    output wire        mscr_ce_o,
    output wire [9:0]  mscr_addr_o,
    output wire [7:0]  mscr_wd_o,
    output wire        mscr_we_o,
    input  wire [7:0]  mscr_rd_i,
    output wire        mcol_ce_o,
    output wire [9:0]  mcol_addr_o,
    output wire [7:0]  mcol_wd_o,
    output wire        mcol_we_o,
    input  wire [7:0]  mcol_rd_i,
    output wire        mfnt_ce_o,
    output wire [10:0] mfnt_addr_o,
    output wire [7:0]  mfnt_wd_o,
    output wire        mfnt_we_o,
    input  wire [7:0]  mfnt_rd_i,
    output wire        mspr_ce_o,
    output wire [10:0] mspr_addr_o,
    output wire [7:0]  mspr_wd_o,
    output wire        mspr_we_o,
    input  wire [7:0]  mspr_rd_i,

    // register bus, target 0 (VIC)
    output wire        t0_req_o,
    output wire        t0_we_o,
    output wire [15:0] t0_addr_o,
    output wire [7:0]  t0_wd_o,
    output wire        t0_cpu_o,
    input  wire        t0_ack_i,
    input  wire [7:0]  t0_rd_i,
    output wire        t0_cons_o,
    output wire [15:0] t0_cons_addr_o,
    input  wire        t0_irq_i,
    input  wire        t0_vblank_i,

    // register bus, target 1 (second block; inputs may be tied to 0 when T1_EN = 0)
    output wire        t1_req_o,
    output wire        t1_we_o,
    output wire [15:0] t1_addr_o,
    output wire [7:0]  t1_wd_o,
    output wire        t1_cpu_o,
    input  wire        t1_ack_i,
    input  wire [7:0]  t1_rd_i,
    output wire        t1_cons_o,
    output wire [15:0] t1_cons_addr_o,
    input  wire        t1_irq_i
);

    // ------------------------------------------------------------- SPI + DMA
    wire [7:0]  spi_status, spi_tx_next, rx_byte;
    wire        rx_first, rx_tgl, miso, miso_oe;

    mkr_spi_target u_spi (
        .sck_i(mkr_sck_i), .cs_n_i(mkr_cs_n_i), .mosi_i(mkr_mosi_i),
        .miso_o(miso), .miso_oe_o(miso_oe),
        .status_i(spi_status), .tx_next_i(spi_tx_next),
        .rx_byte_o(rx_byte), .rx_first_o(rx_first), .rx_tgl_o(rx_tgl)
    );
    assign mkr_miso_o = miso_oe ? miso : 1'bz;

    wire        dma_req, dma_we, dma_rd_valid, dma_err_opc, dma_cons;
    wire [2:0]  dma_tgt;
    wire [15:0] dma_cons_addr, dma_addr;
    wire [7:0]  dma_wd, dma_rd;
    wire [31:0] cnt_wr, cnt_rd, cnt_trans;

    mkr_spi_dma #(.NTGT(2)) u_dma (
        .clk_i(clk_i), .rst_n_i(rst_n_i),
        .spi_rx_byte_i(rx_byte), .spi_rx_first_i(rx_first), .spi_rx_tgl_i(rx_tgl),
        .spi_cs_n_i(mkr_cs_n_i), .spi_tx_next_o(spi_tx_next), .status_i(spi_status),
        .req_o(dma_req), .we_o(dma_we), .tgt_o(dma_tgt), .addr_o(dma_addr), .wd_o(dma_wd),
        .rd_valid_i(dma_rd_valid), .rd_data_i(dma_rd),
        .cnt_wr_o(cnt_wr), .cnt_rd_o(cnt_rd), .cnt_trans_o(cnt_trans), .err_opc_o(dma_err_opc),
        .cons_o(dma_cons), .cons_addr_o(dma_cons_addr)
    );

    // ------------------------------------------------------------- hub
    wire        rstc_wr;
    wire [2:0]  rstc_wdata;
    wire [4:0]  rstc_stat;
    wire [7:0]  m_wd;

    mkr_spi_hub #(.VERSION(8'h2B), .CAPS(8'hFB), .T1_EN(T1_EN)) u_hub (
        .clk_i(clk_i), .rst_n_i(rst_n_i),
        .PSEL(PSEL), .PENABLE(PENABLE), .PADDR(PADDR), .PWRITE(PWRITE), .PWDATA(PWDATA),
        .PRDATA(PRDATA), .PREADY(PREADY), .PSLVERR(PSLVERR), .int_o(int_o),
        .dma_req_i(dma_req), .dma_we_i(dma_we), .dma_tgt_i(dma_tgt), .dma_addr_i(dma_addr), .dma_wd_i(dma_wd),
        .dma_rd_valid_o(dma_rd_valid), .dma_rd_o(dma_rd), .dma_err_opc_i(dma_err_opc),
        .dma_cons_i(dma_cons), .dma_cons_addr_i(dma_cons_addr),
        .dma_cnt_wr_i(cnt_wr), .dma_cnt_rd_i(cnt_rd), .dma_cnt_trans_i(cnt_trans),
        .mbm_addr_o(mbm_addr_o),   .mbm_we_o(mbm_we_o),   .mbm_rd_i(mbm_rd_i),
        .mscr_addr_o(mscr_addr_o), .mscr_we_o(mscr_we_o), .mscr_rd_i(mscr_rd_i),
        .mcol_addr_o(mcol_addr_o), .mcol_we_o(mcol_we_o), .mcol_rd_i(mcol_rd_i),
        .mfnt_addr_o(mfnt_addr_o), .mfnt_we_o(mfnt_we_o), .mfnt_rd_i(mfnt_rd_i),
        .mspr_addr_o(mspr_addr_o), .mspr_we_o(mspr_we_o), .mspr_rd_i(mspr_rd_i),
        .m_wd_o(m_wd),
        .t0_req_o(t0_req_o), .t0_we_o(t0_we_o), .t0_addr_o(t0_addr_o), .t0_wd_o(t0_wd_o), .t0_cpu_o(t0_cpu_o),
        .t0_ack_i(t0_ack_i), .t0_rd_i(t0_rd_i), .t0_cons_o(t0_cons_o), .t0_cons_addr_o(t0_cons_addr_o),
        .t0_irq_i(t0_irq_i), .t0_vblank_i(t0_vblank_i),
        .t1_req_o(t1_req_o), .t1_we_o(t1_we_o), .t1_addr_o(t1_addr_o), .t1_wd_o(t1_wd_o), .t1_cpu_o(t1_cpu_o),
        .t1_ack_i(t1_ack_i), .t1_rd_i(t1_rd_i), .t1_cons_o(t1_cons_o), .t1_cons_addr_o(t1_cons_addr_o),
        .t1_irq_i(t1_irq_i),
        .rstc_wr_o(rstc_wr), .rstc_wdata_o(rstc_wdata), .rstc_stat_i(rstc_stat),
        .spi_status_o(spi_status), .mkr_irq_n_o(mkr_irq_n_o), .dip_i(dip_i), .led_o(led_o)
    );

    // memory ports: always enabled, common write data
    assign mbm_ce_o  = 1'b1;  assign mbm_wd_o  = m_wd;
    assign mscr_ce_o = 1'b1;  assign mscr_wd_o = m_wd;
    assign mcol_ce_o = 1'b1;  assign mcol_wd_o = m_wd;
    assign mfnt_ce_o = 1'b1;  assign mfnt_wd_o = m_wd;
    assign mspr_ce_o = 1'b1;  assign mspr_wd_o = m_wd;

    // ------------------------------------------------------------- reset controller
    reg [1:0] byp_s;
    always @(posedge clk_i) byp_s <= {byp_s[0], ((DIP_BYPASS_LEVEL != 0) ? dip_i[0] : ~dip_i[0])};

    wire rst_assert;
    mkr_spi_rstctl #(.CLK_HZ(CLK_HZ), .HOLD_AT_RESET(HOLD_AT_RESET), .AUTO_MS(AUTO_MS)) u_rst (
        .clk_i(clk_i), .rst_n_i(rst_n_i), .wr_i(rstc_wr), .wdata_i(rstc_wdata),
        .bypass_i(byp_s[1]), .rst_o(rst_assert), .stat_o(rstc_stat)
    );
    assign mkr_rst_n_o = rst_assert ? 1'b0 : 1'bz;

endmodule

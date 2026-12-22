// -----------------------------------------------------------------------------
// mkr_spi_hub.v
// Bus hub of the mkr_spi IP (version 0x27). Two masters: the SPI DMA engine (first
// priority) and the APB port of the RISC-V CPU. One access at a time. A DMA request
// that arrives while an access is running is held (DMA requests come at most once
// per 8 SCK periods).
//
// Target 0 (VIC), 16-bit address map (unchanged from VIC version 0x26):
//   0x0000-0x7FFF bitmap RAM      -> memory port B (MEM_BM),  32 KB
//   0x8000-0x83FF screen RAM      -> memory port B (MEM_SCR), 1 KB
//   0x8800-0x8FFF font RAM        -> memory port B (MEM_FNT), 2 KB
//   0x9000-0x97FF sprite RAM      -> memory port B (MEM_SPR), 2 KB
//   0xD800-0xDBFF colour RAM      -> memory port B (MEM_COL), 1 KB
//   0xD000-0xD03F VIC registers   -> register bus t0 (to the VIC)
//   0xD400-0xD4FF CLUT0-CLUT3     -> register bus t0 (to the VIC)
//   0xD080-0xD0BF system registers (in this hub)
//   other addresses: read 0xFF, writes ignored
// Target 1 (second block, SID later): every address goes to register bus t1, when
// T1_EN = 1; otherwise reads return 0xFF and writes are ignored.
// The CPU reaches target 0 only: bus address = PADDR[17:2], data in bits [7:0].
//
// Memory ports (Propel RAM_DP_True, REGMODE off): the address and write enable are
// driven in the access clock, the read data is taken one clock later.
// Register bus: tN_req_o is one clock wide with tN_addr_o / tN_we_o / tN_wd_o /
// tN_cpu_o; the target answers with a one-clock tN_ack_i, read data in tN_rd_i.
// -----------------------------------------------------------------------------
module mkr_spi_hub #(
    parameter [7:0] VERSION = 8'h27,
    parameter [7:0] CAPS    = 8'hFF,
    parameter integer T1_EN = 0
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
    input  wire [2:0]  dma_tgt_i,
    input  wire [15:0] dma_addr_i,
    input  wire [7:0]  dma_wd_i,
    output reg         dma_rd_valid_o,
    output reg  [7:0]  dma_rd_o,
    input  wire        dma_err_opc_i,
    input  wire        dma_cons_i,
    input  wire [15:0] dma_cons_addr_i,
    input  wire [31:0] dma_cnt_wr_i,
    input  wire [31:0] dma_cnt_rd_i,
    input  wire [31:0] dma_cnt_trans_i,

    // memory port B of the VIC RAMs
    output wire [14:0] mbm_addr_o,
    output wire        mbm_we_o,
    input  wire [7:0]  mbm_rd_i,
    output wire [9:0]  mscr_addr_o,
    output wire        mscr_we_o,
    input  wire [7:0]  mscr_rd_i,
    output wire [9:0]  mcol_addr_o,
    output wire        mcol_we_o,
    input  wire [7:0]  mcol_rd_i,
    output wire [10:0] mfnt_addr_o,
    output wire        mfnt_we_o,
    input  wire [7:0]  mfnt_rd_i,
    output wire [10:0] mspr_addr_o,
    output wire        mspr_we_o,
    input  wire [7:0]  mspr_rd_i,
    output wire [7:0]  m_wd_o,            // write data, common to all memory ports

    // register bus, target 0 (VIC)
    output wire        t0_req_o,
    output wire        t0_we_o,
    output wire [15:0] t0_addr_o,
    output wire [7:0]  t0_wd_o,
    output wire        t0_cpu_o,          // 1 = CPU access (a CPU read clears at once)
    input  wire        t0_ack_i,
    input  wire [7:0]  t0_rd_i,
    output wire        t0_cons_o,         // a DMA read byte was shifted out (clear on read)
    output wire [15:0] t0_cons_addr_o,
    input  wire        t0_irq_i,
    input  wire        t0_vblank_i,

    // register bus, target 1 (second block)
    output wire        t1_req_o,
    output wire        t1_we_o,
    output wire [15:0] t1_addr_o,
    output wire [7:0]  t1_wd_o,
    output wire        t1_cpu_o,
    input  wire        t1_ack_i,
    input  wire [7:0]  t1_rd_i,
    output wire        t1_cons_o,
    output wire [15:0] t1_cons_addr_o,
    input  wire        t1_irq_i,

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

    // ------------------------------------------------------------------ regions
    localparam [3:0] RG_NONE = 4'd0, RG_BM = 4'd1, RG_SCR = 4'd2, RG_COL = 4'd3, RG_FNT = 4'd4,
                     RG_SPR  = 4'd5, RG_SYS = 4'd6, RG_T0 = 4'd7, RG_T1 = 4'd8;

    function [3:0] region(input [2:0] t, input [15:0] a);
        begin
            if (t == 3'd1)                                  region = (T1_EN != 0) ? RG_T1 : RG_NONE;
            else if (t != 3'd0)                             region = RG_NONE;
            else if (a[15] == 1'b0)                         region = RG_BM;    // 0000-7FFF
            else if (a[15:10] == 6'b1000_00)                region = RG_SCR;   // 8000-83FF
            else if (a[15:11] == 5'b1000_1)                 region = RG_FNT;   // 8800-8FFF
            else if (a[15:11] == 5'b1001_0)                 region = RG_SPR;   // 9000-97FF
            else if (a[15:6] == 10'b1101_0000_00)           region = RG_T0;    // D000-D03F
            else if (a[15:6] == 10'b1101_0000_10)           region = RG_SYS;   // D080-D0BF
            else if (a[15:8] == 8'hD4)                      region = RG_T0;    // D400-D4FF
            else if (a[15:10] == 6'b1101_10)                region = RG_COL;   // D800-DBFF
            else                                            region = RG_NONE;
        end
    endfunction

    // ------------------------------------------------------------------ arbiter
    reg        hq_v, hq_we;               // held DMA request
    reg [2:0]  hq_t;
    reg [15:0] hq_a;
    reg [7:0]  hq_d;

    reg        busy;                      // an access is running
    reg        b_m;                       // master of the running access: 0 DMA, 1 CPU
    reg        b_we;
    reg [15:0] b_a;
    reg [7:0]  b_d;
    reg [3:0]  b_rg;
    reg        b_cnt;                     // 0 = access clock, 1 = completion
    reg        apb_issued;

    wire apb_acc  = PSEL & PENABLE & ~PREADY;
    wire dma_pend = dma_req_i | hq_v;
    wire [15:0] n_a  = dma_req_i ? dma_addr_i : hq_v ? hq_a  : PADDR[17:2];
    wire        n_we = dma_req_i ? dma_we_i   : hq_v ? hq_we : PWRITE;
    wire [7:0]  n_d  = dma_req_i ? dma_wd_i   : hq_v ? hq_d  : PWDATA[7:0];
    wire [2:0]  n_t  = dma_req_i ? dma_tgt_i  : hq_v ? hq_t  : 3'd0;
    wire        n_m  = ~dma_pend;
    wire        start = ~busy & (dma_pend | (apb_acc & ~apb_issued));

    wire acc   = busy & ~b_cnt;           // the access clock
    wire acc_w = acc &  b_we;
    wire acc_r = acc & ~b_we;

    // ------------------------------------------------------------------ memory ports
    assign mbm_addr_o  = b_a[14:0];
    assign mscr_addr_o = b_a[9:0];
    assign mcol_addr_o = b_a[9:0];
    assign mfnt_addr_o = b_a[10:0];
    assign mspr_addr_o = b_a[10:0];
    assign m_wd_o      = b_d;
    assign mbm_we_o    = acc_w && (b_rg == RG_BM);
    assign mscr_we_o   = acc_w && (b_rg == RG_SCR);
    assign mcol_we_o   = acc_w && (b_rg == RG_COL);
    assign mfnt_we_o   = acc_w && (b_rg == RG_FNT);
    assign mspr_we_o   = acc_w && (b_rg == RG_SPR);

    // ------------------------------------------------------------------ register buses
    assign t0_req_o  = acc && (b_rg == RG_T0);
    assign t0_we_o   = b_we;
    assign t0_addr_o = b_a;
    assign t0_wd_o   = b_d;
    assign t0_cpu_o  = b_m;
    assign t1_req_o  = acc && (b_rg == RG_T1);
    assign t1_we_o   = b_we;
    assign t1_addr_o = b_a;
    assign t1_wd_o   = b_d;
    assign t1_cpu_o  = b_m;

    // clear-on-read report: the DMA transaction's target gets it
    assign t0_cons_o      = dma_cons_i && (dma_tgt_i == 3'd0);
    assign t0_cons_addr_o = dma_cons_addr_i;
    assign t1_cons_o      = dma_cons_i && (dma_tgt_i == 3'd1) && (T1_EN != 0);
    assign t1_cons_addr_o = dma_cons_addr_i;

    wire t1_irq = (T1_EN != 0) & t1_irq_i;

    // ------------------------------------------------------ system registers
    //   0x80-0x83 ID "XO4C"  0x84 VERSION  0x85 CAPS  0x87 SCRATCH
    //   0x88 STATUS [7] error [6] vblank [5] CPU ready [4] VIC IRQ [3] target 1 IRQ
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

    wire [7:0] status_now = {err_opc, t0_vblank_i, cpu_ctrl[0], t0_irq_i, t1_irq, 3'd0};
    assign spi_status_o = status_now;

    reg [7:0] sys_rd;
    always @(*) begin
        case (b_a[5:0])
            6'h00: sys_rd = 8'h58;  6'h01: sys_rd = 8'h4F;  6'h02: sys_rd = 8'h34;  6'h03: sys_rd = 8'h43;
            6'h04: sys_rd = VERSION;
            6'h05: sys_rd = CAPS;   // [0] bitmap [1] text [2] 640x400 mono [3] sprites [4] scroll [5] 4 CLUTs [6] relative sprites [7] fixed text
            6'h07: sys_rd = scratch;
            6'h08: sys_rd = status_now;
            6'h09: sys_rd = {5'd0, mbo_evt, 2'd0};
            6'h0A: sys_rd = sys_irq_en;
            6'h12: sys_rd = {5'd0, err_opc, 2'd0};
            6'h14: sys_rd = mbox_in[7:0];    6'h15: sys_rd = mbox_in[15:8];
            6'h16: sys_rd = mbox_in[23:16];  6'h17: sys_rd = mbox_in[31:24];
            6'h18: sys_rd = mbox_out[7:0];   6'h19: sys_rd = mbox_out[15:8];
            6'h1A: sys_rd = mbox_out[23:16]; 6'h1B: sys_rd = mbox_out[31:24];
            6'h1C: sys_rd = {4'd0, led};
            6'h1D: sys_rd = {6'd0, dip_s2};
            6'h20: sys_rd = cpu_ctrl;
            6'h21: sys_rd = {3'd0, rstc_stat_i};
            6'h24: sys_rd = dma_cnt_wr_i[7:0];      6'h25: sys_rd = dma_cnt_wr_i[15:8];
            6'h26: sys_rd = dma_cnt_wr_i[23:16];    6'h27: sys_rd = dma_cnt_wr_i[31:24];
            6'h28: sys_rd = dma_cnt_rd_i[7:0];      6'h29: sys_rd = dma_cnt_rd_i[15:8];
            6'h2A: sys_rd = dma_cnt_rd_i[23:16];    6'h2B: sys_rd = dma_cnt_rd_i[31:24];
            6'h2C: sys_rd = dma_cnt_trans_i[7:0];   6'h2D: sys_rd = dma_cnt_trans_i[15:8];
            6'h2E: sys_rd = dma_cnt_trans_i[23:16]; 6'h2F: sys_rd = dma_cnt_trans_i[31:24];
            6'h30: sys_rd = {6'd0, t0_irq_i, mbi_evt};
            6'h31: sys_rd = cpu_irq_en;
            default: sys_rd = 8'h00;
        endcase
    end

    assign rstc_wr_o    = acc_w && (b_rg == RG_SYS) && (b_a[5:0] == 6'h21) && b_m;
    assign rstc_wdata_o = b_d[2:0];
    assign led_o        = led;

    // ---------------------------------------------------------- main logic
    reg [7:0] reg_q;
    reg       done;
    reg [7:0] done_d;

    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            hq_v <= 1'b0; hq_we <= 1'b0; hq_t <= 3'd0; hq_a <= 16'h0; hq_d <= 8'h0;
            busy <= 1'b0; b_m <= 1'b0; b_we <= 1'b0; b_a <= 16'h0; b_d <= 8'h0; b_rg <= RG_NONE; b_cnt <= 1'b0;
            apb_issued <= 1'b0; PREADY <= 1'b0; PRDATA <= 32'd0;
            dma_rd_valid_o <= 1'b0; dma_rd_o <= 8'h00;
            scratch <= 8'd0; sys_irq_en <= 8'd0; cpu_ctrl <= 8'd0; cpu_irq_en <= 8'd0; led <= 4'd0;
            mbo_evt <= 1'b0; mbi_evt <= 1'b0; err_opc <= 1'b0; mbox_in <= 32'd0; mbox_out <= 32'd0;
            reg_q <= 8'h00; done <= 1'b0; done_d <= 8'h00;
            mkr_irq_n_o <= 1'b1; int_o <= 1'b0;
        end else begin
            dma_rd_valid_o <= 1'b0;
            PREADY         <= 1'b0;
            done           <= 1'b0;

            if (dma_err_opc_i) err_opc <= 1'b1;

            mkr_irq_n_o <= ~(t0_irq_i | t1_irq | (mbo_evt & sys_irq_en[2]));
            int_o       <= |({t0_irq_i, mbi_evt} & cpu_irq_en[1:0]);

            // hold a DMA request that cannot start now
            if (dma_req_i && busy) begin
                hq_v <= 1'b1; hq_we <= dma_we_i; hq_t <= dma_tgt_i; hq_a <= dma_addr_i; hq_d <= dma_wd_i;
            end

            // start an access
            if (start) begin
                busy  <= 1'b1;
                b_m   <= n_m;
                b_we  <= n_we;
                b_a   <= n_a;
                b_d   <= n_d;
                b_rg  <= region(n_t, n_a);
                b_cnt <= 1'b0;
                if (!dma_req_i && hq_v) hq_v <= 1'b0;
                if (n_m) apb_issued <= 1'b1;
            end

            // access clock: memories and register buses get their strobes (combinational
            // above); the system registers are read and written here
            if (acc) begin
                b_cnt <= 1'b1;
                reg_q <= 8'hFF;
                if (b_rg == RG_SYS) begin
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

            // completion: memory data one clock after the access clock; register buses
            // complete on their acknowledge
            if (busy && b_cnt) begin
                case (b_rg)
                    RG_T0: if (t0_ack_i) begin busy <= 1'b0; done <= 1'b1; done_d <= t0_rd_i; end
                    RG_T1: if (t1_ack_i) begin busy <= 1'b0; done <= 1'b1; done_d <= t1_rd_i; end
                    RG_BM:  begin busy <= 1'b0; done <= 1'b1; done_d <= mbm_rd_i;  end
                    RG_SCR: begin busy <= 1'b0; done <= 1'b1; done_d <= mscr_rd_i; end
                    RG_COL: begin busy <= 1'b0; done <= 1'b1; done_d <= mcol_rd_i; end
                    RG_FNT: begin busy <= 1'b0; done <= 1'b1; done_d <= mfnt_rd_i; end
                    RG_SPR: begin busy <= 1'b0; done <= 1'b1; done_d <= mspr_rd_i; end
                    default: begin busy <= 1'b0; done <= 1'b1; done_d <= reg_q; end
                endcase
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

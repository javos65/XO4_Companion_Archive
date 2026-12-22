// -----------------------------------------------------------------------------
// mkr_spi_dma.v
// SPI DMA engine of the mkr_spi IP (moved out of the VIC IP, version 0x27). It
// decodes the SPI byte stream from mkr_spi_target and turns every data byte into
// one access on the hub (mkr_spi_hub), with auto increment. The RISC-V CPU is not
// in this path.
//
// Opcode: bit 7 = 0, bits [6:4] = target, bits [3:0] = function.
//   target 0 = VIC (and the system registers), target 1 = second block (SID, later)
//   function 0x2 WR8  : op, A8, D0, D1 ...              address 0xD000 + A8
//            0x3 RD8  : op, A8, dummy, D0, D1 ...
//            0xA WR16 : op, AH, AL, D0, D1 ...          address AH:AL
//            0xB RD16 : op, AH, AL, dummy, D0, D1 ...
//   0x05 STAT: 0x05, dummy ...                         MISO returns the status byte
// So the VIC opcodes are unchanged (0x02, 0x03, 0x0A, 0x0B, 0x05); target 1 uses
// 0x12, 0x13, 0x1A, 0x1B. An opcode with an unknown function, or a target number of
// NTGT or more, sets the opcode error and is ignored.
// MISO returns the status byte on every byte that carries no read data.
//
// Read data is prepared one byte ahead: the read issued at the event of byte j is
// shifted out as byte j+2. The hub answers within a few clocks, far inside the 8 SCK
// periods (about 18 clocks at 12 MHz / 27 MHz).
// Note: the last prefetched byte of a read burst is read but not shifted out.
// For registers that clear on read (VIC $D01E/$D01F) the DMA reports with cons_o
// when a read byte has really been shifted out (at the event of byte j+2); the VIC
// clears those registers only then.
// -----------------------------------------------------------------------------
module mkr_spi_dma #(
    parameter integer NTGT = 2                // number of targets (opcode bits [6:4] < NTGT)
) (
    input  wire        clk_i,
    input  wire        rst_n_i,

    // from mkr_spi_target (SCK domain, synchronised here)
    input  wire [7:0]  spi_rx_byte_i,
    input  wire        spi_rx_first_i,
    input  wire        spi_rx_tgl_i,
    input  wire        spi_cs_n_i,
    output reg  [7:0]  spi_tx_next_o,

    input  wire [7:0]  status_i,          // status byte for MISO

    // hub request (one clock pulse, highest priority on the hub)
    output reg         req_o,
    output reg         we_o,
    output reg  [2:0]  tgt_o,             // target of the running transaction
    output reg  [15:0] addr_o,
    output reg  [7:0]  wd_o,
    input  wire        rd_valid_i,        // read data for the DMA is valid
    input  wire [7:0]  rd_data_i,

    // statistics and errors
    output reg  [31:0] cnt_wr_o,
    output reg  [31:0] cnt_rd_o,
    output reg  [31:0] cnt_trans_o,
    output reg         err_opc_o,         // pulse: unknown opcode
    output reg         cons_o,            // pulse: the read of cons_addr_o was shifted out
    output reg  [15:0] cons_addr_o
);

    localparam [3:0] F_WR8 = 4'h2, F_RD8 = 4'h3, F_WR16 = 4'hA, F_RD16 = 4'hB;
    localparam [7:0] OP_ST = 8'h05;
    localparam [2:0] PH_IDLE = 3'd0, PH_A8 = 3'd1, PH_AH = 3'd2, PH_AL = 3'd3, PH_DATA = 3'd4, PH_IGN = 3'd5;

    // ------------------------------------------------------- synchronisers
    reg [2:0] tg_s = 3'b000;
    reg [2:0] cs_s = 3'b111;
    always @(posedge clk_i) begin
        tg_s <= {tg_s[1:0], spi_rx_tgl_i};
        cs_s <= {cs_s[1:0], spi_cs_n_i};
    end
    wire ev      = tg_s[2] ^ tg_s[1];
    wire cs_rise = cs_s[1] & ~cs_s[2];
    wire [7:0] rxb = spi_rx_byte_i;     // stable for 8 SCK periods after the toggle

    reg [2:0]  phase;
    reg [3:0]  fn;
    reg [15:0] aptr;
    reg        rd_active;
    reg        rv1, rv2;                  // reads issued at the last two byte events
    reg [15:0] ra1, ra2;
    wire       is_rd = (fn == F_RD8) || (fn == F_RD16);

    // opcode decode of the first byte
    wire       op_tgt_ok = (rxb[7] == 1'b0) && ({1'b0, rxb[6:4]} < NTGT);
    wire       op_8      = op_tgt_ok && ((rxb[3:0] == F_WR8)  || (rxb[3:0] == F_RD8));
    wire       op_16     = op_tgt_ok && ((rxb[3:0] == F_WR16) || (rxb[3:0] == F_RD16));

    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            phase <= PH_IDLE; fn <= 4'h0; aptr <= 16'h0000; rd_active <= 1'b0;
            req_o <= 1'b0; we_o <= 1'b0; tgt_o <= 3'd0; addr_o <= 16'h0000; wd_o <= 8'h00;
            spi_tx_next_o <= 8'h00;
            rv1 <= 1'b0; rv2 <= 1'b0; ra1 <= 16'h0000; ra2 <= 16'h0000;
            cons_o <= 1'b0; cons_addr_o <= 16'h0000;
            cnt_wr_o <= 32'd0; cnt_rd_o <= 32'd0; cnt_trans_o <= 32'd0; err_opc_o <= 1'b0;
        end else begin
            req_o     <= 1'b0;
            err_opc_o <= 1'b0;
            cons_o    <= 1'b0;

            if (rd_valid_i)
                spi_tx_next_o <= rd_data_i;
            else if (!rd_active)
                spi_tx_next_o <= status_i;

            if (ev) begin
                if (spi_rx_first_i) begin
                    rv1 <= 1'b0; rv2 <= 1'b0;
                    fn          <= rxb[3:0];
                    tgt_o       <= rxb[6:4];
                    rd_active   <= 1'b0;
                    cnt_trans_o <= cnt_trans_o + 32'd1;
                    if (op_8)              phase <= PH_A8;
                    else if (op_16)        phase <= PH_AH;
                    else if (rxb == OP_ST) phase <= PH_IGN;
                    else begin             phase <= PH_IGN; err_opc_o <= 1'b1; end
                end else begin
                    // the byte that ends here was read at the event two bytes ago
                    cons_o      <= rv2;
                    cons_addr_o <= ra2;
                    rv2 <= rv1; ra2 <= ra1;
                    rv1 <= 1'b0;
                    case (phase)
                        PH_A8: begin
                            phase <= PH_DATA;
                            if (is_rd) begin
                                rd_active <= 1'b1;
                                req_o <= 1'b1; we_o <= 1'b0; addr_o <= {8'hD0, rxb};
                                rv1 <= 1'b1; ra1 <= {8'hD0, rxb};
                                aptr  <= {8'hD0, rxb} + 16'd1;
                            end else begin
                                aptr  <= {8'hD0, rxb};
                            end
                        end
                        PH_AH: begin
                            phase <= PH_AL;
                            aptr[15:8] <= rxb;
                        end
                        PH_AL: begin
                            phase <= PH_DATA;
                            if (is_rd) begin
                                rd_active <= 1'b1;
                                req_o <= 1'b1; we_o <= 1'b0; addr_o <= {aptr[15:8], rxb};
                                rv1 <= 1'b1; ra1 <= {aptr[15:8], rxb};
                                aptr  <= {aptr[15:8], rxb} + 16'd1;
                            end else begin
                                aptr  <= {aptr[15:8], rxb};
                            end
                        end
                        PH_DATA: begin
                            req_o  <= 1'b1;
                            addr_o <= aptr;
                            aptr   <= aptr + 16'd1;
                            if (is_rd) begin
                                we_o     <= 1'b0;
                                cnt_rd_o <= cnt_rd_o + 32'd1;
                                rv1 <= 1'b1; ra1 <= aptr;
                            end else begin
                                we_o     <= 1'b1;
                                wd_o     <= rxb;
                                cnt_wr_o <= cnt_wr_o + 32'd1;
                            end
                        end
                        default: ;
                    endcase
                end
            end

            if (cs_rise) begin
                phase     <= PH_IDLE;
                rd_active <= 1'b0;
                rv1 <= 1'b0; rv2 <= 1'b0;
            end
        end
    end

endmodule

// -----------------------------------------------------------------------------
// mkr_spi_target.v
// SPI target front end of the mkr_spi IP (moved out of the VIC IP, version 0x27), SPI mode 0 (CPOL 0, CPHA 0), MSB first.
// Clocked by the SPI clock itself; CS high resets the bit counter asynchronously.
//
//   posedge SCK : MOSI is shifted in. After 8 bits the byte is stored in rx_byte_o
//                 together with rx_first_o (1 = first byte after CS fell) and
//                 rx_tgl_o toggles. rx_byte_o / rx_first_o stay stable for at
//                 least 8 SCK periods, so the system clock side samples them after
//                 synchronising rx_tgl_o.
//   negedge SCK : MISO shift register. At the start of every byte after the first
//                 it loads tx_next_i (prepared by the system clock side one byte in
//                 advance). During the first byte MISO returns status_i.
//
// status_i and tx_next_i come from the system clock domain. tx_next_i is stable when
// it is loaded (see mkr_spi_dma.v); status_i is a quasi-static status byte.
// -----------------------------------------------------------------------------
module mkr_spi_target (
    input  wire       sck_i,
    input  wire       cs_n_i,
    input  wire       mosi_i,
    output wire       miso_o,
    output wire       miso_oe_o,

    input  wire [7:0] status_i,
    input  wire [7:0] tx_next_i,

    output reg  [7:0] rx_byte_o,
    output reg        rx_first_o,
    output reg        rx_tgl_o
);

    // --------------------------------------------------------------- receive
    reg [2:0] bitcnt;          // number of bits of the current byte received
    reg       first_pend;      // 1 until the first byte of the transaction is complete
    reg [6:0] sh;

    always @(posedge sck_i or posedge cs_n_i) begin
        if (cs_n_i) begin
            bitcnt     <= 3'd0;
            first_pend <= 1'b1;
        end else begin
            bitcnt <= bitcnt + 3'd1;
            if (bitcnt == 3'd7)
                first_pend <= 1'b0;
        end
    end

    initial begin
        rx_byte_o  = 8'h00;
        rx_first_o = 1'b0;
        rx_tgl_o   = 1'b0;
    end

    always @(posedge sck_i) begin
        sh <= {sh[5:0], mosi_i};
        if (bitcnt == 3'd7) begin
            rx_byte_o  <= {sh, mosi_i};
            rx_first_o <= first_pend;
            rx_tgl_o   <= ~rx_tgl_o;
        end
    end

    // -------------------------------------------------------------- transmit
    reg       neg_seen;        // a falling SCK edge has occurred in this transaction
    reg [7:0] txsh;

    always @(negedge sck_i or posedge cs_n_i) begin
        if (cs_n_i) neg_seen <= 1'b0;
        else        neg_seen <= 1'b1;
    end

    always @(negedge sck_i) begin
        if (bitcnt == 3'd0)
            txsh <= tx_next_i;                     // a new byte starts (byte 1 and later)
        else if (!neg_seen)
            txsh <= {status_i[6:0], 1'b0};         // first falling edge of byte 0
        else
            txsh <= {txsh[6:0], 1'b0};
    end

    // before the first falling edge MISO shows bit 7 of the status byte
    assign miso_o    = neg_seen ? txsh[7] : status_i[7];
    assign miso_oe_o = ~cs_n_i;

endmodule

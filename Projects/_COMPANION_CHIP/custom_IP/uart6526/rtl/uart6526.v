// -----------------------------------------------------------------------------
// uart6526.v
// UART block for the cpu6510: the 6526 CIA register layout, with only the UART function (8N1) built in.
// Memory mapped at $E000-$E00F in the 6510 address space.
//
//   reg  6526 name  here
//   $0-3 PRA..DDRB  not built in, reads 0
//   $4   TA LO      baud divisor, clocks per bit, low byte  (reset CLK_HZ/BAUD: 234 = 115200 at 27 MHz)
//   $5   TA HI      baud divisor, high byte
//   $6-B TB, TOD    not built in, reads 0
//   $C   SDR        W: send a byte (ignored while the transmitter is busy)   R: last received byte
//   $D   ICR        R: [7] IR, [3] SP = byte received, [0] TA = byte sent; reading clears all flags
//                   W: [7] 1 = set, 0 = clear the mask bits written as 1; mask bits [3] SP, [0] TA
//   $E   CRA        R: [0] START = 1 while the transmitter is busy; writes ignored
//   $F   CRB        not built in, reads 0
//
// Differences from the 6526: the serial port is an asynchronous UART (full duplex, start and stop
// bit) instead of the synchronous shift register, Timer A holds the bit time instead of counting,
// and the ICR TA flag means "byte sent".
// -----------------------------------------------------------------------------
module uart6526 #(
    parameter CLK_HZ = 27000000,
    parameter BAUD   = 115200
) (
    input  wire       clk_i,
    input  wire       rst_n_i,            // synchronous, active low (cpu6510 sys_rst_n_o)
    // I/O bus from cpu6510 (io_*_o ports)
    input  wire [7:0] io_addr_i,          // only bits [3:0] are decoded
    input  wire [7:0] io_wd_i,
    input  wire       io_wr_i,            // one clock: write register
    input  wire       io_rd_i,            // one clock: read side effects (ICR clear)
    output reg  [7:0] io_rd_o,            // combinational
    output wire       irq_o,              // active high, to cpu6510 io_irq_i
    input  wire       rx_i,
    output reg        tx_o
);
    wire       rst_i  = ~rst_n_i;
    wire [3:0] addr_i = io_addr_i[3:0];
    wire [7:0] wd_i   = io_wd_i;
    wire       wr_i   = io_wr_i;
    wire       rd_i   = io_rd_i;
    localparam [15:0] DIV0 = CLK_HZ / BAUD;

    reg [15:0] div;                       // Timer A latch
    reg        flg_sp, flg_ta, msk_sp, msk_ta;

    // ---------------------------------------------------------------- transmitter
    reg [8:0]  tx_sh;                     // data bits + stop bit, LSB first
    reg [3:0]  tx_n;                      // bits left (0 = idle)
    reg [15:0] tx_cnt;
    wire       tx_busy = (tx_n != 4'd0);

    // ---------------------------------------------------------------- receiver
    reg [2:0]  rx_s;
    reg [15:0] rx_cnt;
    reg [3:0]  rx_n;                      // 0 = idle, 1 = start bit, 2..9 = data, 10 = stop
    reg [7:0]  rx_sh, sdr;
    wire       rxd = rx_s[2];

    assign irq_o = (flg_sp & msk_sp) | (flg_ta & msk_ta);

    always @* begin
        case (addr_i)
            4'h4:    io_rd_o = div[7:0];
            4'h5:    io_rd_o = div[15:8];
            4'hC:    io_rd_o = sdr;
            4'hD:    io_rd_o = {irq_o, 3'd0, flg_sp, 2'd0, flg_ta};
            4'hE:    io_rd_o = {7'd0, tx_busy};
            default: io_rd_o = 8'h00;
        endcase
    end

    wire tx_start = wr_i && addr_i == 4'hC && !tx_busy;

    always @(posedge clk_i) begin
        if (rst_i) begin
            div <= DIV0; flg_sp <= 1'b0; flg_ta <= 1'b0; msk_sp <= 1'b0; msk_ta <= 1'b0;
            tx_o <= 1'b1; tx_n <= 4'd0; tx_cnt <= 16'd0; tx_sh <= 9'h1FF;
            rx_s <= 3'b111; rx_n <= 4'd0; rx_cnt <= 16'd0; rx_sh <= 8'd0; sdr <= 8'd0;
        end else begin
            // register writes
            if (wr_i)
                case (addr_i)
                    4'h4: div[7:0]  <= wd_i;
                    4'h5: div[15:8] <= wd_i;
                    4'hD: begin
                              if (wd_i[3]) msk_sp <= wd_i[7];
                              if (wd_i[0]) msk_ta <= wd_i[7];
                          end
                    default: ;
                endcase
            // reading ICR clears the flags (an event in the same clock wins, below)
            if (rd_i && addr_i == 4'hD) begin flg_sp <= 1'b0; flg_ta <= 1'b0; end
            // transmitter: start bit, 8 data bits, stop bit
            if (tx_start) begin
                tx_o <= 1'b0; tx_sh <= {1'b1, wd_i}; tx_n <= 4'd10; tx_cnt <= div - 16'd1;
            end else if (tx_busy) begin
                if (tx_cnt != 16'd0) tx_cnt <= tx_cnt - 16'd1;
                else begin
                    tx_cnt <= div - 16'd1;
                    tx_n   <= tx_n - 4'd1;
                    if (tx_n != 4'd1) begin tx_o <= tx_sh[0]; tx_sh <= {1'b1, tx_sh[8:1]}; end
                    else begin tx_o <= 1'b1; flg_ta <= 1'b1; end   // stop bit done: byte sent
                end
            end
            // receiver: sample in the middle of every bit
            rx_s <= {rx_s[1:0], rx_i};
            if (rx_n == 4'd0) begin
                if (!rxd) begin rx_n <= 4'd1; rx_cnt <= {1'b0, div[15:1]}; end
            end else if (rx_cnt != 16'd0)
                rx_cnt <= rx_cnt - 16'd1;
            else begin
                rx_cnt <= div - 16'd1;
                if (rx_n == 4'd1) begin
                    if (rxd) rx_n <= 4'd0;                       // not a start bit after all
                    else     rx_n <= 4'd2;
                end else if (rx_n <= 4'd9) begin
                    rx_sh <= {rxd, rx_sh[7:1]}; rx_n <= rx_n + 4'd1;
                end else begin                                   // stop bit
                    rx_n <= 4'd0;
                    if (rxd) begin sdr <= rx_sh; flg_sp <= 1'b1; end
                end
            end
        end
    end
endmodule

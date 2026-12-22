// -----------------------------------------------------------------------------
// mkr_spi_rstctl.v (moved out of the VIC IP, version 0x27)
// Reset controller for the Arduino MKR1000 (RESET# pin, open drain on the board).
//
//   rst_o = 1 means "pull MKR RESET# low"; the top level drives the pin low or
//   leaves it high impedance (the MKR has its own 10 kOhm pull-up). The pin is
//   never driven high.
//
//   * After the system reset the MKR is held in reset when HOLD_AT_RESET = 1.
//   * The CPU releases it by writing hold = 0. If the CPU does not write the control
//     register within AUTO_MS milliseconds, the hold is released automatically.
//   * bypass_i = 1 (DIP switch) keeps the line released at all times, for example
//     while sketches are uploaded with the MKR plugged into the Companion board.
//   * Reset pulse: PULSE_MS low. Bootloader request: two pulses BOOT_GAP_MS apart
//     (the SAMD21 double-tap). After every release COOL_MS must pass before a new
//     requested pulse starts, so that two single pulses never form a double tap.
// -----------------------------------------------------------------------------
module mkr_spi_rstctl #(
    parameter integer CLK_HZ        = 24000000,
    parameter integer HOLD_AT_RESET = 1,
    parameter integer AUTO_MS       = 500,
    parameter integer PULSE_MS      = 10,
    parameter integer BOOT_GAP_MS   = 100,
    parameter integer COOL_MS       = 1000
) (
    input  wire       clk_i,
    input  wire       rst_n_i,       // synchronous, active low

    input  wire       wr_i,          // CPU write strobe of the control register
    input  wire [2:0] wdata_i,       // [0] hold, [1] pulse request, [2] bootloader request
    input  wire       bypass_i,      // 1 = never assert the MKR reset

    output reg        rst_o,         // 1 = drive MKR RESET# low
    output wire [4:0] stat_o         // [0] hold, [1] sequence busy, [2] bypass, [3] auto released, [4] pin asserted
);

    localparam integer MS_DIV = CLK_HZ / 1000;

    // millisecond tick
    reg [23:0] div;
    reg        tick;
    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            div  <= 24'd0;
            tick <= 1'b0;
        end else if (div == MS_DIV - 1) begin
            div  <= 24'd0;
            tick <= 1'b1;
        end else begin
            div  <= div + 24'd1;
            tick <= 1'b0;
        end
    end

    localparam [2:0] S_IDLE = 3'd0, S_P1 = 3'd1, S_GAP = 3'd2, S_P2 = 3'd3;

    reg        hold;
    reg        touched;          // the CPU has written the control register
    reg        auto_rel;
    reg [11:0] auto_cnt;
    reg [2:0]  state;
    reg [11:0] tmr;
    reg [11:0] cool;             // milliseconds since the last release (saturating)
    reg        pulse_pend, boot_pend, boot_seq;

    wire seq_on   = (state == S_P1) || (state == S_P2);
    wire want     = (hold | seq_on) & ~bypass_i;
    wire cool_ok  = (cool >= COOL_MS);

    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            hold       <= (HOLD_AT_RESET != 0);
            touched    <= 1'b0;
            auto_rel   <= 1'b0;
            auto_cnt   <= 12'd0;
            state      <= S_IDLE;
            tmr        <= 12'd0;
            cool       <= 12'd0;
            pulse_pend <= 1'b0;
            boot_pend  <= 1'b0;
            boot_seq   <= 1'b0;
            rst_o      <= (HOLD_AT_RESET != 0);
        end else begin
            rst_o <= want;

            // CPU control
            if (wr_i) begin
                touched <= 1'b1;
                hold    <= wdata_i[0];
                if (wdata_i[1]) pulse_pend <= 1'b1;
                if (wdata_i[2]) boot_pend  <= 1'b1;
            end

            // automatic release if the CPU never takes control
            if (tick && !touched && hold) begin
                if (auto_cnt >= AUTO_MS - 1) begin
                    hold     <= 1'b0;
                    auto_rel <= 1'b1;
                end else begin
                    auto_cnt <= auto_cnt + 12'd1;
                end
            end

            // time since the last release of the pin
            if (rst_o)
                cool <= 12'd0;
            else if (tick && !cool_ok)
                cool <= cool + 12'd1;

            // pulse sequencer
            case (state)
                S_IDLE: begin
                    if (!hold && !bypass_i && cool_ok && (boot_pend || pulse_pend)) begin
                        boot_seq   <= boot_pend;
                        boot_pend  <= 1'b0;
                        pulse_pend <= 1'b0;
                        tmr        <= 12'd0;
                        state      <= S_P1;
                    end
                end
                S_P1: if (tick) begin
                    if (tmr >= PULSE_MS - 1) begin
                        tmr   <= 12'd0;
                        state <= boot_seq ? S_GAP : S_IDLE;
                    end else tmr <= tmr + 12'd1;
                end
                S_GAP: if (tick) begin
                    if (tmr >= BOOT_GAP_MS - 1) begin
                        tmr   <= 12'd0;
                        state <= S_P2;
                    end else tmr <= tmr + 12'd1;
                end
                S_P2: if (tick) begin
                    if (tmr >= PULSE_MS - 1) begin
                        tmr   <= 12'd0;
                        state <= S_IDLE;
                    end else tmr <= tmr + 12'd1;
                end
                default: state <= S_IDLE;
            endcase
        end
    end

    assign stat_o = {rst_o, auto_rel, bypass_i, (state != S_IDLE) | pulse_pend | boot_pend, hold};

endmodule

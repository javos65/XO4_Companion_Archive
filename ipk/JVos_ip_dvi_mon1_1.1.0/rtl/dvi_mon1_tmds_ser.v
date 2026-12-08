// -----------------------------------------------------------------------------
// dvi_mon1_tmds_ser.v (copied from MachXO4C_CSI_DVI tmds_serializer.v)
// 10:1 TMDS serializer for one lane, built like the RP2350 HSTX:
//   - clk_ser = 5 x pixel clock (126 MHz for 25.2 MHz pixel clock)
//   - 2 bits per clk_ser cycle through an ODDRXE (2:1 DDR output) => 252 Mbps
//   - pseudo-differential: the N pin is a second ODDRXE fed the inverted bits,
//     so P and N switch on the same clock edge (LVCMOS33 outputs, the adapter's
//     220 ohm series resistors and the sink's 50 ohm termination to 3.3 V form
//     the TMDS current-mode swing).
//
// load is a one-in-five strobe from the shared phase counter in the top level,
// so every lane (and the clock lane) loads a new symbol on the same cycle.
// sym is captured from the pixel-clock domain. clk_pix and clk_ser come from
// the same PLL VCO (CLKOS = VCO/20, CLKOP = VCO/4), so the crossing is
// synchronous and is timed by static timing analysis.
// -----------------------------------------------------------------------------
module dvi_mon1_tmds_ser (
    input  wire       clk_ser,
    input  wire       rst_ser,
    input  wire       load,
    input  wire [9:0] sym,      // bit 0 is transmitted first
    output wire       q_p,
    output wire       q_n
);

    reg [9:0] sh;

    always @(posedge clk_ser) begin
        if (rst_ser)
            sh <= 10'd0;
        else if (load)
            sh <= sym;
        else
            sh <= {2'b00, sh[9:2]};
    end

    // D0 is sent first (first half of the clk_ser period), D1 second.
    ODDRXE u_oddr_p (
        .D0   (sh[0]),
        .D1   (sh[1]),
        .SCLK (clk_ser),
        .RST  (rst_ser),
        .Q    (q_p)
    );

    ODDRXE u_oddr_n (
        .D0   (~sh[0]),
        .D1   (~sh[1]),
        .SCLK (clk_ser),
        .RST  (rst_ser),
        .Q    (q_n)
    );

endmodule

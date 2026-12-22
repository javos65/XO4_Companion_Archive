// vic_tmds.v: TMDS encoder and serializer, copied from the dvi0 IP (dvi_mon1).
// -----------------------------------------------------------------------------
// dvi_mon1_tmds_enc.v (copied from MachXO4C_CSI_DVI tmds_encoder.v)
// DVI 1.0 TMDS 8b/10b encoder (transition minimisation + DC balancing).
// One registered stage: q is valid one clock after d / de / c.
// Output bit 0 is transmitted first.
//
// Control-period tokens (DVI 1.0, section 3.2.2), {c1,c0}:
//   00 -> 10'b1101010100
//   01 -> 10'b0010101011
//   10 -> 10'b0101010100
//   11 -> 10'b1010101011
// -----------------------------------------------------------------------------
module vic_tmds_enc (
    input wire clk, 
    input wire rst, 
    input wire de, 
    input wire [7:0] d, 
    input wire c0, 
    input wire c1,
    input wire byp,                       // HDMI: send sym (TERC4 / guard band) instead
    input wire [9:0] sym,
    output reg [9:0] q) ;
    // Number of ones in an 8-bit value.
    function [3:0] ones8 ; 
        input [7:0] v ; 
        integer i ; 
        begin
            ones8 = 4'd0 ;
            for (i = 0 ; (i < 8) ; i = (i + 1))
                ones8 = (ones8 + {3'd0,
                        v[i]}) ;
        end
    endfunction
    // ---- Stage A: transition-minimised 9-bit word q_m ----
    wire [3:0] n1_d = ones8(d) ; 
    wire use_xnor = ((n1_d > 4'd4) || ((n1_d == 4'd4) && (d[0] == 1'b0))) ; 
    reg [8:0] q_m ; 
    integer k ; 
    always
        @(*)
        begin
            q_m[0] = d[0] ;
            for (k = 1 ; (k < 8) ; k = (k + 1))
                q_m[k] = (use_xnor ? (~(q_m[(k - 1)] ^ d[k])) : (q_m[(k - 1)] ^ d[k])) ;
            q_m[8] = (~use_xnor) ;
        end
    // ---- Stage B: DC balancing ----
    wire [3:0] n1_qm = ones8(q_m[7:0]) ; 
    wire [3:0] n0_qm = (4'd8 - n1_qm) ; 
    // Signed difference (#1s - #0s) of q_m[7:0]: range -8 .. +8.
    wire signed [5:0] diff = ($signed({2'b00,
                    n1_qm}) - $signed({2'b00,
                    n0_qm})) ; 
    // Running disparity counter. Bounded to about +/-10, so 6 bits is enough.
    reg signed [5:0] cnt ; 
    always
        @(posedge clk)
        begin
            if (rst) 
                begin
                    q <=  10'b1101010100 ;
                    cnt <=  6'sd0 ;
                end
            else
                if (byp)
                    begin
                        q <=  sym ;
                        cnt <=  6'sd0 ;
                    end
                else
                if ((!de))
                    begin
                        case ({c1,
                                c0})
                        2'b00 : 
                            q <=  10'b1101010100 ;
                        2'b01 : 
                            q <=  10'b0010101011 ;
                        2'b10 : 
                            q <=  10'b0101010100 ;
                        default : 
                            q <=  10'b1010101011 ;
                        endcase 
                        cnt <=  6'sd0 ;
                    end
                else
                    if (((cnt == 6'sd0) || (n1_qm == n0_qm))) 
                        begin
                            q[9] <=  (~q_m[8]) ;
                            q[8] <=  q_m[8] ;
                            q[7:0] <=  (q_m[8] ? q_m[7:0] : (~q_m[7:0])) ;
                            if ((q_m[8] == 1'b0)) // cnt + (n1 - n0)
                                cnt <=  (cnt - diff) ;
                            else
                                // cnt + (n0 - n1)
                                cnt <=  (cnt + diff) ;
                        end
                    else
                        if ((((cnt > 6'sd0) && (n1_qm > n0_qm)) || ((cnt < 6'sd0) && (n0_qm > n1_qm)))) 
                            begin
                                q[9] <=  1'b1 ;
                                q[8] <=  q_m[8] ;
                                q[7:0] <=  (~q_m[7:0]) ;
                                cnt <=  ((cnt + (q_m[8] ? 6'sd2 : 6'sd0)) - diff) ;// + 2*q_m[8] + (n0 - n1)
                            end
                        else
                            begin
                                q[9] <=  1'b0 ;
                                q[8] <=  q_m[8] ;
                                q[7:0] <=  q_m[7:0] ;
                                cnt <=  ((cnt - (q_m[8] ? 6'sd0 : 6'sd2)) + diff) ;// - 2*~q_m[8] + (n1 - n0)
                            end
        end
endmodule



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
module vic_tmds_ser (
    input wire clk_ser, 
    input wire rst_ser, 
    input wire load, 
    input wire [9:0] sym,  // bit 0 is transmitted first
    output wire q_p, 
    output wire q_n) ;
    reg [9:0] sh ; 
    always
        @(posedge clk_ser)
        begin
            if (rst_ser) 
                sh <=  10'd0 ;
            else
                if (load) 
                    sh <=  sym ;
                else
                    sh <=  {2'b00,
                            sh[9:2]} ;
        end
    // D0 is sent first (first half of the clk_ser period), D1 second.
    ODDRXE u_oddr_p (.D0(sh[0]), 
                .D1(sh[1]), 
                .SCLK(clk_ser), 
                .RST(rst_ser), 
                .Q(q_p)) ; 
    ODDRXE u_oddr_n (.D0((~sh[0])), 
                .D1((~sh[1])), 
                .SCLK(clk_ser), 
                .RST(rst_ser), 
                .Q(q_n)) ; 
endmodule


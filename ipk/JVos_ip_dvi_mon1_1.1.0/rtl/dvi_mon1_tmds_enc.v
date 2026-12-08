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
module dvi_mon1_tmds_enc (
    input  wire       clk,
    input  wire       rst,
    input  wire       de,
    input  wire [7:0] d,
    input  wire       c0,
    input  wire       c1,
    output reg  [9:0] q
);

    // Number of ones in an 8-bit value.
    function [3:0] ones8;
        input [7:0] v;
        integer i;
        begin
            ones8 = 4'd0;
            for (i = 0; i < 8; i = i + 1)
                ones8 = ones8 + {3'd0, v[i]};
        end
    endfunction

    // ---- Stage A: transition-minimised 9-bit word q_m ----
    wire [3:0] n1_d    = ones8(d);
    wire       use_xnor = (n1_d > 4'd4) || ((n1_d == 4'd4) && (d[0] == 1'b0));

    reg [8:0] q_m;
    integer k;
    always @(*) begin
        q_m[0] = d[0];
        for (k = 1; k < 8; k = k + 1)
            q_m[k] = use_xnor ? ~(q_m[k-1] ^ d[k]) : (q_m[k-1] ^ d[k]);
        q_m[8] = ~use_xnor;
    end

    // ---- Stage B: DC balancing ----
    wire [3:0]       n1_qm = ones8(q_m[7:0]);
    wire [3:0]       n0_qm = 4'd8 - n1_qm;
    // Signed difference (#1s - #0s) of q_m[7:0]: range -8 .. +8.
    wire signed [5:0] diff = $signed({2'b00, n1_qm}) - $signed({2'b00, n0_qm});

    // Running disparity counter. Bounded to about +/-10, so 6 bits is enough.
    reg  signed [5:0] cnt;

    always @(posedge clk) begin
        if (rst) begin
            q   <= 10'b1101010100;
            cnt <= 6'sd0;
        end else if (!de) begin
            case ({c1, c0})
                2'b00:   q <= 10'b1101010100;
                2'b01:   q <= 10'b0010101011;
                2'b10:   q <= 10'b0101010100;
                default: q <= 10'b1010101011;
            endcase
            cnt <= 6'sd0;
        end else if ((cnt == 6'sd0) || (n1_qm == n0_qm)) begin
            q[9]   <= ~q_m[8];
            q[8]   <=  q_m[8];
            q[7:0] <=  q_m[8] ? q_m[7:0] : ~q_m[7:0];
            if (q_m[8] == 1'b0)
                cnt <= cnt - diff;          // cnt + (n0 - n1)
            else
                cnt <= cnt + diff;          // cnt + (n1 - n0)
        end else if (((cnt > 6'sd0) && (n1_qm > n0_qm)) ||
                     ((cnt < 6'sd0) && (n0_qm > n1_qm))) begin
            q[9]   <= 1'b1;
            q[8]   <= q_m[8];
            q[7:0] <= ~q_m[7:0];
            cnt    <= cnt + (q_m[8] ? 6'sd2 : 6'sd0) - diff;  // + 2*q_m[8] + (n0 - n1)
        end else begin
            q[9]   <= 1'b0;
            q[8]   <= q_m[8];
            q[7:0] <= q_m[7:0];
            cnt    <= cnt - (q_m[8] ? 6'sd0 : 6'sd2) + diff;  // - 2*~q_m[8] + (n1 - n0)
        end
    end

endmodule

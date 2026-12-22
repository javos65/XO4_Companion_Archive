// -----------------------------------------------------------------------------
// vic_hdmi.v  (VIC IP 2.1, design version 0x2A)
// HDMI audio for the VIC: data islands in the horizontal blanking of the 720x480p output.
// The video stays a normal DVI/HDMI video data period; around it this block drives the TMDS
// encoders (vic_tmds_enc) with the HDMI preambles, guard bands and TERC4 data islands.
//
// Positions on every line (h_i: counter of the pixel at the encoder input, see vic_video):
//   680..683  control                     (active video ends at 680)
//   684..691  data island preamble        CTL0..3 = 1,0,1,0 (ch1 c0 = 1, ch2 c0 = 1)
//   692..693  data island leading guard
//   694..725  packet A: audio sample packet (up to 4 samples) or null packet
//   726..757  packet B: ACR, AVI InfoFrame, ACR, Audio InfoFrame (one per line, in turn)
//   758..759  data island trailing guard
//   760..807  control                     (HSYNC 696..757 is carried in channel 0 bits 1:0)
//   808..815  video preamble              CTL0..3 = 1,0,0,0 (ch1 c0 = 1), only before active lines
//   816..817  video guard band
//   818       active video                (40 border + 640 picture + 40 border pixels)
//
// Audio: 16-bit mono samples at 48 kHz (aud_stb_i, exact 48000 Hz from the same 27 MHz clock)
// go to left and right of an IEC 60958 2-channel L-PCM stream, layout 0. About 1.5 samples
// arrive per line; each line sends the samples collected since the last packet.
//   ACR: N = 6144, CTS = 27000 (48 kHz at 27 MHz, exact)
//   AVI InfoFrame: RGB, 4:3, VIC 2 (720x480p59.94)
//   Audio InfoFrame: 2 channels, coding / rate / size from the stream
//   channel status: consumer, L-PCM, 48 kHz (bit 25), 16 bit (bit 33), 192-frame blocks
//
// Packet bits: 24 header bits + 8 BCH parity bits on channel 0 bit 2 (one per clock), four
// subpackets of 56 bits + 8 parity bits on channels 1 / 2 bits 0..3 (two bits per clock).
// Parity: BCH(32,24) / BCH(64,56), G(x) = 1 + x^6 + x^7 + x^8, computed serially LSB first.
// Channel 0 bit 3 is 0 on the first clock of the data island, 1 otherwise.
//
// HDMI = 0 leaves the output plain DVI (no preambles, guard bands or data islands).
// -----------------------------------------------------------------------------
module vic_hdmi #(
    parameter HDMI = 1
) (
    input  wire        clk_i,
    input  wire        rst_i,             // synchronous, active high
    input  wire [9:0]  h_i,               // counters of the pixel at the encoder input
    input  wire [9:0]  v_i,
    input  wire        hs_n_i,
    input  wire        vs_n_i,
    input  wire [15:0] aud_i,             // signed 16-bit sample
    input  wire        aud_stb_i,         // one clock per sample (48 kHz)
    // encoder controls
    output wire [2:0]  byp_o,             // 1: send sym of that channel
    output wire [9:0]  sym0_o,
    output wire [9:0]  sym1_o,
    output wire [9:0]  sym2_o,
    output wire        c1_c0_o,           // channel 1 control bit c0 (preambles)
    output wire        c2_c0_o            // channel 2 control bit c0 (data island preamble)
);

    // ------------------------------------------------------------- positions
    localparam [9:0] P_IPRE = 10'd684, P_IGD0 = 10'd692, P_PKA = 10'd694, P_PKB = 10'd726,
                     P_IGD1 = 10'd758, P_VPRE = 10'd808, P_VGD = 10'd816, P_LATCH = 10'd690,
                     P_NEXT = 10'd760;

    wire       nxt_act = (v_i == 10'd524) || (v_i < 10'd479);      // next output line active
    wire       i_pre   = (h_i >= P_IPRE) && (h_i < P_IGD0);
    wire       i_gd    = (h_i == P_IGD0) || (h_i == P_IGD0 + 10'd1) ||
                         (h_i == P_IGD1) || (h_i == P_IGD1 + 10'd1);
    wire       i_dat   = (h_i >= P_PKA) && (h_i < P_IGD1);
    wire       v_pre   = nxt_act && (h_i >= P_VPRE) && (h_i < P_VGD);
    wire       v_gd    = nxt_act && ((h_i == P_VGD) || (h_i == P_VGD + 10'd1));
    wire [9:0] hoff    = h_i - P_PKA;
    wire [4:0] k       = hoff[4:0];                                  // clock in the packet
    wire       pk_b    = hoff[5];                                    // 0: packet A, 1: packet B

    // ------------------------------------------------------------- audio collection
    reg [15:0] ab0, ab1, ab2, ab3;        // samples collected for the next packet
    reg [2:0]  acnt;
    reg [15:0] pa0, pa1, pa2, pa3;        // samples of packet A
    reg [3:0]  pa_pres, pa_c, pa_b;       // present, channel-status bit, block start
    reg [7:0]  fcnt;                      // IEC 60958 frame number of the next sample (0..191)
    reg [1:0]  btype;                     // packet B: 0 ACR, 1 AVI, 2 ACR, 3 audio InfoFrame

    wire       latch = (h_i == P_LATCH);
    function [7:0] fadd;                  // (f + n) mod 192
        input [7:0] f;
        input [2:0] n;
        reg   [8:0] s;
        begin
            s = {1'b0, f} + {6'd0, n};
            fadd = (s >= 9'd192) ? (s - 9'd192) : s[7:0];
        end
    endfunction
    wire [7:0] fi0 = fcnt;
    wire [7:0] fi1 = fadd(fcnt, 3'd1);
    wire [7:0] fi2 = fadd(fcnt, 3'd2);
    wire [7:0] fi3 = fadd(fcnt, 3'd3);
    function cbit;                        // channel status: 48 kHz (bit 25), 16 bit (bit 33)
        input [7:0] f;
        cbit = (f == 8'd25) || (f == 8'd33);
    endfunction

    always @(posedge clk_i) begin
        if (rst_i) begin
            acnt <= 3'd0; fcnt <= 8'd0; btype <= 2'd0;
            pa_pres <= 4'd0; pa_c <= 4'd0; pa_b <= 4'd0;
            ab0 <= 16'd0; ab1 <= 16'd0; ab2 <= 16'd0; ab3 <= 16'd0;
            pa0 <= 16'd0; pa1 <= 16'd0; pa2 <= 16'd0; pa3 <= 16'd0;
        end else begin
            if (latch) begin
                pa0 <= ab0; pa1 <= ab1; pa2 <= ab2; pa3 <= ab3;
                pa_pres <= (acnt >= 3'd4) ? 4'b1111 : (acnt == 3'd3) ? 4'b0111 :
                           (acnt == 3'd2) ? 4'b0011 : (acnt == 3'd1) ? 4'b0001 : 4'b0000;
                pa_c <= {cbit(fi3), cbit(fi2), cbit(fi1), cbit(fi0)};
                pa_b <= {fi3 == 8'd0, fi2 == 8'd0, fi1 == 8'd0, fi0 == 8'd0};
                fcnt <= fadd(fcnt, (acnt >= 3'd4) ? 3'd4 : acnt);
                if (aud_stb_i) begin ab0 <= aud_i; acnt <= 3'd1; end
                else           acnt <= 3'd0;
            end else if (aud_stb_i && acnt < 3'd4) begin
                case (acnt[1:0])
                    2'd0: ab0 <= aud_i;
                    2'd1: ab1 <= aud_i;
                    2'd2: ab2 <= aud_i;
                    default: ab3 <= aud_i;
                endcase
                acnt <= acnt + 3'd1;
            end
            if (h_i == P_NEXT) btype <= btype + 2'd1;
        end
    end

    // ------------------------------------------------------------- packet contents
    // audio sample subpacket: SB0..2 left, SB3..5 right (24 bit, sample in the upper 16 bits),
    // SB6 = {Pr Cr Ur Vr Pl Cl Ul Vl}; P = even parity over the 24 sample bits and V U C
    function [55:0] asub;
        input [15:0] s;
        input        c;
        input        pres;
        reg          p;
        begin
            p = (^s) ^ c;
            asub = pres ? {p, c, 2'b00, p, c, 2'b00, s, 8'h00, s, 8'h00} : 56'd0;
        end
    endfunction

    wire [23:0] hdr_a = (pa_pres == 4'd0) ? 24'd0 : {pa_b & pa_pres, 4'd0, 4'd0, pa_pres, 8'h02};
    wire [55:0] sa0 = asub(pa0, pa_c[0], pa_pres[0]);
    wire [55:0] sa1 = asub(pa1, pa_c[1], pa_pres[1]);
    wire [55:0] sa2 = asub(pa2, pa_c[2], pa_pres[2]);
    wire [55:0] sa3 = asub(pa3, pa_c[3], pa_pres[3]);

    // packet B: ACR (N 6144 = 0x001800, CTS 27000 = 0x006978), AVI and audio InfoFrames
    localparam [23:0] H_ACR = 24'h000001, H_AVI = 24'h0D0282, H_AIF = 24'h0A0184;
    localparam [55:0] S_ACR = 56'h00_18_00_78_69_00_00;      // SB6..SB0
    localparam [55:0] S_AVI = 56'h00_00_02_00_18_00_55;      // PB6..PB0: VIC 2, 4:3, checksum 55
    localparam [55:0] S_AIF = 56'h00_00_00_00_00_01_70;      // PB6..PB0: 2 ch, checksum 70
    wire        b_acr = !btype[0];
    wire [23:0] hdr_b = b_acr ? H_ACR : btype[1] ? H_AIF : H_AVI;
    wire [55:0] sb0 = b_acr ? S_ACR : btype[1] ? S_AIF : S_AVI;
    wire [55:0] sb1 = b_acr ? S_ACR : 56'd0;
    wire [55:0] sb2 = sb1;
    wire [55:0] sb3 = sb1;

    wire [23:0] hdr = pk_b ? hdr_b : hdr_a;
    wire [55:0] s0  = pk_b ? sb0 : sa0;
    wire [55:0] s1  = pk_b ? sb1 : sa1;
    wire [55:0] s2  = pk_b ? sb2 : sa2;
    wire [55:0] s3  = pk_b ? sb3 : sa3;

    // ------------------------------------------------------------- BCH parity (serial)
    function [7:0] necc;
        input [7:0] e;
        input       b;
        necc = (e >> 1) ^ ((e[0] ^ b) ? 8'b1000_0011 : 8'd0);
    endfunction

    reg  [7:0] eh, e0, e1, e2, e3;
    wire       hdat = (k < 5'd24);
    wire       sdat = (k < 5'd28);
    wire [5:0] sb   = {k, 1'b0};                                  // even bit of the clock
    wire [2:0] pb   = k[2:0] - 3'd4;                              // parity pair 0..3 (k 28..31)
    wire       hbit = hdat ? hdr[k] : eh[k[2:0]];
    wire [3:0] ev = sdat ? {s3[sb], s2[sb], s1[sb], s0[sb]}
                         : {e3[{pb[1:0], 1'b0}], e2[{pb[1:0], 1'b0}], e1[{pb[1:0], 1'b0}], e0[{pb[1:0], 1'b0}]};
    wire [3:0] od = sdat ? {s3[sb + 6'd1], s2[sb + 6'd1], s1[sb + 6'd1], s0[sb + 6'd1]}
                         : {e3[{pb[1:0], 1'b1}], e2[{pb[1:0], 1'b1}], e1[{pb[1:0], 1'b1}], e0[{pb[1:0], 1'b1}]};

    always @(posedge clk_i) begin
        if (rst_i || !i_dat || k == 5'd31) begin
            eh <= 8'd0; e0 <= 8'd0; e1 <= 8'd0; e2 <= 8'd0; e3 <= 8'd0;
        end else begin
            if (hdat) eh <= necc(eh, hbit);
            if (sdat) begin
                e0 <= necc(necc(e0, ev[0]), od[0]);
                e1 <= necc(necc(e1, ev[1]), od[1]);
                e2 <= necc(necc(e2, ev[2]), od[2]);
                e3 <= necc(necc(e3, ev[3]), od[3]);
            end
        end
    end

    // ------------------------------------------------------------- TERC4 and guard bands
    function [9:0] terc4;
        input [3:0] d;
        case (d)
            4'h0: terc4 = 10'b1010011100;  4'h1: terc4 = 10'b1001100011;
            4'h2: terc4 = 10'b1011100100;  4'h3: terc4 = 10'b1011100010;
            4'h4: terc4 = 10'b0101110001;  4'h5: terc4 = 10'b0100011110;
            4'h6: terc4 = 10'b0110001110;  4'h7: terc4 = 10'b0100111100;
            4'h8: terc4 = 10'b1011001100;  4'h9: terc4 = 10'b0100111001;
            4'hA: terc4 = 10'b0110011100;  4'hB: terc4 = 10'b1011000110;
            4'hC: terc4 = 10'b1010001110;  4'hD: terc4 = 10'b1001110001;
            4'hE: terc4 = 10'b0101100011;  default: terc4 = 10'b1011000011;
        endcase
    endfunction
    localparam [9:0] GD_VID02 = 10'b1011001100, GD_ONE = 10'b0100110011;

    wire       first = (h_i == P_PKA);
    wire [3:0] d0    = i_gd ? {2'b11, vs_n_i, hs_n_i} : {~first, hbit, vs_n_i, hs_n_i};
    wire [9:0] t0    = terc4(d0);

    wire en = (HDMI != 0);
    assign byp_o   = (en && (i_gd || i_dat || v_gd)) ? 3'b111 : 3'b000;
    assign sym0_o  = v_gd ? GD_VID02 : t0;
    assign sym1_o  = (v_gd || i_gd) ? GD_ONE : terc4(ev);
    assign sym2_o  = v_gd ? GD_VID02 : i_gd ? GD_ONE : terc4(od);
    assign c1_c0_o = en && (i_pre || v_pre);
    assign c2_c0_o = en && i_pre;

endmodule

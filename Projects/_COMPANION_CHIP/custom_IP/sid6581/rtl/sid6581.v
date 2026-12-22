// sid6581.v - MOS 6581 (SID) compatible sound generator for the mkr_spi target-1 bus.
//
// Registers $00-$1C as on the 6581 (address bits [4:0] decoded):
//   $00-$06 voice 1, $07-$0D voice 2, $0E-$14 voice 3 (FREQ lo/hi, PW lo/hi, CONTROL, AD, SR)
//   $15 FC lo [2:0], $16 FC hi, $17 RES[7:4] / FILT[3:0], $18 3OFF HP BP LP / VOL[3:0]
//   $19/$1A (POT X/Y) read $FF, $1B OSC3, $1C ENV3, all write registers read $FF.
//
// Signal path (one SID clock = 985248 Hz, PAL C64, from a fractional divider of CLK_HZ):
//   voice  v = (wave - $380) * env + $7F800       (6581 waveform zero and voice DC)
//   filter Chamberlin state-variable filter (LP/BP/HP), 6581 cutoff curve table, 4-bit resonance
//   mixer  (selected filter outputs + unfiltered voices + mixer DC) * VOL; the DC makes
//          volume-register sample playback ("digis") audible, as on the 6581
//   output C64 audio output stage: a low-pass of about 16 kHz (here two first-order stages of
//          17 kHz, the second one against aliasing at 48 kHz) and a high-pass of about 16 Hz
//          (the coupling capacitor), 16-bit sample;
//          audio_o: noise-shaped PWM, 512 clocks per period (52.7 kHz at 27 MHz), 50 % duty
//          in sound; after 100 ms of silence faded to 0 % (pin low) in 0.25 s, back in 10 ms
//          (AUDIO_MODE = 1, FADE = 1), or the 2nd-order sigma-delta at CLK_HZ (AUDIO_MODE = 0);
//          sample_o / sample_stb_o: the sample at exactly AUD_HZ (48 kHz) for HDMI audio
//
// One shared multiplier (28 x 10 bit, signed) is time-multiplexed by a 19-step sequencer that
// runs once per SID clock; CLK_HZ must be at least 20 x 985248 Hz (27 MHz gives 27.4 clocks).
//
// Bus (mkr_spi target port): req_i is one clock wide with addr_i/we_i/wd_i; ack_o answers one
// clock later with rd_o.
module sid6581 #(
    parameter integer CLK_HZ = 27000000,
    parameter integer SID_HZ = 985248,
    parameter integer AUD_HZ = 48000,      // sample_o rate (HDMI audio)
    parameter integer AUDIO_MODE = 1,     // audio_o: 1 = noise-shaped PWM, 0 = 2nd-order sigma-delta
    parameter integer FADE = 1,           // PWM: 1 = fade the pin to 0 % duty in silence
    parameter integer FADE_IDLE_MS = 100, // silence (sample exactly 0) before the fade starts
    parameter integer FADE_DN_MS = 256,   // fade out time (50 % -> 0 %)
    parameter integer FADE_UP_MS = 10,    // fade in time on the first non-zero sample
    parameter integer DITHER = 1,       // 1: dither the sigma-delta quantizer (AUDIO_MODE 0 only)
    parameter integer DITHER_SH = 1        // sigma-delta dither amplitude = feedback level >> DITHER_SH
) (
    input  wire        clk_i,
    input  wire        rst_n_i,
    // mkr_spi target bus
    input  wire        req_i,
    input  wire        we_i,
    input  wire [15:0] addr_i,
    input  wire [7:0]  wd_i,
    input  wire        cpu_i,
    output reg         ack_o,
    output reg  [7:0]  rd_o,
    output wire        irq_o,
    // audio
    output reg         audio_o,
    output reg  [15:0] sample_o,
    output reg         sample_stb_o
);
    assign irq_o = 1'b0;

    // ---------------- SID clock ----------------
    reg  [25:0] tacc;
    reg         tick;
    wire [26:0] tsum = {1'b0, tacc} + SID_HZ;
    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            tacc <= 26'd0; tick <= 1'b0;
        end else if (tsum >= CLK_HZ) begin
            tacc <= tsum - CLK_HZ; tick <= 1'b1;
        end else begin
            tacc <= tsum[25:0]; tick <= 1'b0;
        end
    end

    // ---------------- audio sample clock (AUD_HZ, exact) ----------------
    reg  [25:0] aacc;
    reg         astb;
    wire [26:0] asum = {1'b0, aacc} + AUD_HZ;
    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            aacc <= 26'd0; astb <= 1'b0;
        end else if (asum >= CLK_HZ) begin
            aacc <= asum - CLK_HZ; astb <= 1'b1;
        end else begin
            aacc <= asum[25:0]; astb <= 1'b0;
        end
    end

    // ---------------- register decode ----------------
    wire [4:0] a   = addr_i[4:0];
    wire       wr  = req_i & we_i;
    wire       wr0 = wr & (a <= 5'd6);
    wire       wr1 = wr & (a >= 5'd7)  & (a <= 5'd13);
    wire       wr2 = wr & (a >= 5'd14) & (a <= 5'd20);
    wire [4:0] a1  = a - 5'd7;
    wire [4:0] a2  = a - 5'd14;

    reg [7:0] fc_hi, res_filt, mode_vol;
    reg [2:0] fc_lo;

    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            fc_lo <= 3'd0; fc_hi <= 8'd0; res_filt <= 8'd0; mode_vol <= 8'd0;
        end else if (wr) begin
            case (a)
                5'd21: fc_lo    <= wd_i[2:0];
                5'd22: fc_hi    <= wd_i;
                5'd23: res_filt <= wd_i;
                5'd24: mode_vol <= wd_i;
                default: ;
            endcase
        end
    end

    // ---------------- voices ----------------
    wire        m1, m2, m3, r1, r2, r3;
    wire [11:0] w1, w2, w3;
    wire [7:0]  e1, e2, e3;

    sid6581_voice u_v1 (.clk_i(clk_i), .rst_n_i(rst_n_i), .tick_i(tick), .wr_i(wr0), .reg_i(a[2:0]),
        .wd_i(wd_i), .src_msb_i(m3), .src_rise_i(r3), .msb_o(m1), .rise_o(r1), .wave_o(w1), .env_o(e1));
    sid6581_voice u_v2 (.clk_i(clk_i), .rst_n_i(rst_n_i), .tick_i(tick), .wr_i(wr1), .reg_i(a1[2:0]),
        .wd_i(wd_i), .src_msb_i(m1), .src_rise_i(r1), .msb_o(m2), .rise_o(r2), .wave_o(w2), .env_o(e2));
    sid6581_voice u_v3 (.clk_i(clk_i), .rst_n_i(rst_n_i), .tick_i(tick), .wr_i(wr2), .reg_i(a2[2:0]),
        .wd_i(wd_i), .src_msb_i(m2), .src_rise_i(r2), .msb_o(m3), .rise_o(r3), .wave_o(w3), .env_o(e3));

    // ---------------- bus read / ack ----------------
    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            ack_o <= 1'b0; rd_o <= 8'hFF;
        end else begin
            ack_o <= req_i;
            if (req_i && !we_i)
                rd_o <= (a == 5'd27) ? w3[11:4] : (a == 5'd28) ? e3 : 8'hFF;
        end
    end

    // ---------------- filter coefficients ----------------
    wire [15:0] f_q;                                  // 2*sin(pi*fc/fs), Q16
    sid6581_fc_rom u_fc (.clk_i(clk_i), .addr_i({fc_hi, fc_lo[2]}), .f_o(f_q));

    reg [10:0] q10;                                   // 1024 / Q, Q = 0.707 + res/15
    always @(*) begin
        case (res_filt[7:4])
            4'd0:  q10 = 11'd1448;  4'd1:  q10 = 11'd1324;  4'd2:  q10 = 11'd1219;  4'd3:  q10 = 11'd1129;
            4'd4:  q10 = 11'd1052;  4'd5:  q10 = 11'd984;   4'd6:  q10 = 11'd925;   4'd7:  q10 = 11'd872;
            4'd8:  q10 = 11'd826;   4'd9:  q10 = 11'd783;   4'd10: q10 = 11'd745;   4'd11: q10 = 11'd711;
            4'd12: q10 = 11'd679;   4'd13: q10 = 11'd651;   4'd14: q10 = 11'd624;   default: q10 = 11'd600;
        endcase
    end

    // ---------------- sequencer + shared multiplier ----------------
    localparam signed [27:0] VOICE_DC = 28'sd522240;   // 0x800 * 0xFF
    localparam signed [27:0] MIX_DC   = -28'sd58012;   // -0xFFF * 0xFF / 18
    localparam signed [47:0] SMAX     = 48'sd134217727;
    localparam signed [47:0] SMIN     = -48'sd134217728;

    function signed [27:0] sat28;
        input signed [47:0] x;
        begin
            if (x > SMAX)      sat28 = SMAX[27:0];
            else if (x < SMIN) sat28 = SMIN[27:0];
            else               sat28 = x[27:0];
        end
    endfunction

    reg  [4:0]         step;
    reg  signed [27:0] v1, v2, v3, vi, vnf, lp, bp, hp, mix;
    reg  signed [45:0] t;
    reg  signed [37:0] pr;
    reg  signed [31:0] outv;
    reg  signed [26:0] lo1, lo2;                      // output-stage low-pass states
    reg  signed [39:0] dc_full;
    reg  [15:0]        samp;                          // 16-bit sample at the SID clock

    reg  signed [27:0] ma;
    reg  [8:0]         mb;
    wire signed [12:0] d1 = $signed({1'b0, w1}) - 13'sd896;
    wire signed [12:0] d2 = $signed({1'b0, w2}) - 13'sd896;
    wire signed [12:0] d3 = $signed({1'b0, w3}) - 13'sd896;
    always @(*) begin
        case (step)
            5'd1:  begin ma = d1;  mb = {1'b0, e1}; end
            5'd2:  begin ma = d2;  mb = {1'b0, e2}; end
            5'd3:  begin ma = d3;  mb = {1'b0, e3}; end
            5'd5:  begin ma = bp;  mb = {1'b0, f_q[15:8]}; end
            5'd6:  begin ma = bp;  mb = {1'b0, f_q[7:0]}; end
            5'd8:  begin ma = bp;  mb = {6'd0, q10[10:8]}; end
            5'd9:  begin ma = bp;  mb = {1'b0, q10[7:0]}; end
            5'd11: begin ma = hp;  mb = {1'b0, f_q[15:8]}; end
            5'd12: begin ma = hp;  mb = {1'b0, f_q[7:0]}; end
            5'd15: begin ma = mix; mb = {5'd0, mode_vol[3:0]}; end
            default: begin ma = 28'sd0; mb = 9'd0; end
        endcase
    end
    wire signed [37:0] prod  = ma * $signed({1'b0, mb});

    wire signed [47:0] tp    = t + pr;
    wire signed [47:0] tp16  = tp >>> 16;
    wire signed [47:0] tp10  = tp >>> 10;
    wire signed [47:0] lp_s  = lp + tp16;
    wire signed [47:0] hp_s  = vi - lp - tp10;
    wire signed [47:0] bp_s  = bp + tp16;
    wire signed [47:0] mix_s = (mode_vol[4] ? lp : 28'sd0) + (mode_vol[5] ? bp : 28'sd0) +
                               (mode_vol[6] ? hp : 28'sd0) + vnf + MIX_DC;
    // C64 output stage, once per SID clock (steps 17-19):
    //   17: lo1 += (x - lo1) * k      x = outv / 64
    //   18: lo2 += (lo1 - lo2) * k    k = 1/8 - 1/64 = 0.109 -> 17 kHz at 985 kHz
    //   19: high-pass y = lo2 - dc / 8192 (16-19 Hz), dc += y; sample = y / 32
    wire signed [25:0] xo    = outv[31:6];
    wire signed [26:0] fe    = (step == 5'd17) ? (xo - lo1) : (lo1 - lo2);
    wire signed [26:0] finc  = (fe >>> 3) - (fe >>> 6);
    wire signed [26:0] fsum  = ((step == 5'd17) ? lo1 : lo2) + finc;
    wire signed [39:0] ydc   = lo2 - (dc_full >>> 13);
    wire signed [39:0] ysh   = (ydc + 40'sd16) >>> 5;           // rounded: silence is exactly 0
    wire signed [27:0] vdc1  = pr + VOICE_DC;

    wire [3:0] filt = res_filt[3:0];
    wire       off3 = mode_vol[7];

    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            step <= 5'd0; pr <= 38'sd0; t <= 46'sd0;
            v1 <= 28'sd0; v2 <= 28'sd0; v3 <= 28'sd0; vi <= 28'sd0; vnf <= 28'sd0;
            lp <= 28'sd0; bp <= 28'sd0; hp <= 28'sd0; mix <= 28'sd0;
            outv <= 32'sd0; lo1 <= 27'sd0; lo2 <= 27'sd0; dc_full <= 40'sd0;
            samp <= 16'd0; sample_o <= 16'd0; sample_stb_o <= 1'b0;
        end else begin
            pr <= prod;
            sample_stb_o <= astb;                      // AUD_HZ: latest sample
            if (astb) sample_o <= samp;
            if (tick)                          step <= 5'd1;
            else if (step == 5'd19)            step <= 5'd0;
            else if (step != 5'd0)             step <= step + 5'd1;

            case (step)
                5'd2:  v1 <= vdc1;
                5'd3:  v2 <= vdc1;
                5'd4:  v3 <= vdc1;
                5'd5:  begin
                    vi  <= (filt[0] ? v1 : 28'sd0) + (filt[1] ? v2 : 28'sd0) + (filt[2] ? v3 : 28'sd0);
                    vnf <= (filt[0] ? 28'sd0 : v1) + (filt[1] ? 28'sd0 : v2) +
                           ((filt[2] || off3) ? 28'sd0 : v3);
                end
                5'd6:  t  <= pr <<< 8;
                5'd7:  lp <= sat28(lp_s);
                5'd9:  t  <= pr <<< 8;
                5'd10: hp <= sat28(hp_s);
                5'd12: t  <= pr <<< 8;
                5'd13: bp <= sat28(bp_s);
                5'd14: mix <= sat28(mix_s);
                5'd16: outv <= pr[31:0];
                5'd17: lo1 <= fsum;
                5'd18: lo2 <= fsum;
                5'd19: begin
                    dc_full <= dc_full + ydc;
                    samp <= (ysh > 40'sd32767)  ? 16'h7FFF :
                            (ysh < -40'sd32768) ? 16'h8000 : ysh[15:0];
                end
                default: ;
            endcase
        end
    end

    // ---------------- quantizer dither ----------------
    // A 32-bit Galois LFSR (x^32 + x^22 + x^2 + x + 1) advanced 16 steps per clock gives a new
    // 16-bit value every clock. Added at the quantizer input it is noise-shaped like the
    // quantization error, so it lands far above the audio band, and it breaks up the idle
    // tones that an undithered loop makes for small or slowly changing input (end of a note).
    function [31:0] lfsr16;
        input [31:0] s;
        integer k;
        reg [31:0] r;
        begin
            r = s;
            for (k = 0; k < 16; k = k + 1)
                r = r[0] ? ((r >> 1) ^ 32'h80200003) : (r >> 1);
            lfsr16 = r;
        end
    endfunction
    reg  [31:0] dl;
    always @(posedge clk_i) begin
        if (!rst_n_i) dl <= 32'h1D872B41;
        else          dl <= lfsr16(dl);
    end
    // uniform +-DITHER_AMP, at most the feedback level
    wire signed [23:0] dith = (DITHER != 0) ? ($signed({{8{dl[15]}}, dl[15:0]}) >>> DITHER_SH) : 24'sd0;

    generate if (AUDIO_MODE != 0) begin : g_pwm
    // ---------------- noise-shaped PWM DAC ----------------
    // Fixed carrier CLK_HZ / 512 (52.7 kHz at 27 MHz), 9-bit duty, first-order error feedback
    // of the 7 dropped bits, no dither. duty = 256 + samp / 128, so silence (samp = 0) is an
    // exact 50 % square at the carrier: nothing in the audio band, no idle tone.
    // Silence fade (FADE = 1): once the sample has been exactly 0 for FADE_IDLE_MS, the 50 %
    // midpoint (ped, in sample units, 32768 = 50 %) ramps down to 0 in about FADE_DN_MS, so the
    // pin then stays low (no carrier at all). The first non-zero sample ramps it back up in about
    // FADE_UP_MS. ped moves a little every PWM period and goes through the error feedback, so
    // the ramp has no audible steps.
    localparam integer PWM_HZ = CLK_HZ / 512;
    localparam integer IDLE_P = (PWM_HZ * FADE_IDLE_MS) / 1000;               // periods of silence
    localparam integer DN_S0  = 32768000 / (PWM_HZ * FADE_DN_MS);             // ped step down
    localparam integer UP_S0  = 32768000 / (PWM_HZ * FADE_UP_MS);             // ped step up
    localparam [15:0]  DN_S   = (DN_S0 < 1) ? 16'd1 : DN_S0;
    localparam [15:0]  UP_S   = (UP_S0 < 1) ? 16'd1 : UP_S0;
    reg  [8:0]         pc;                          // PWM counter
    reg  [8:0]         duty;
    reg  signed [9:0]  pe;                          // error feedback (dropped bits)
    reg  [15:0]        ped;                         // duty midpoint, 32768 = 50 %
    reg  [15:0]        idle;                        // PWM periods with samp == 0
    wire               quiet = (FADE != 0) && (idle >= IDLE_P);
    wire signed [19:0] px  = $signed({{4{samp[15]}}, samp}) + $signed({4'd0, ped}) + pe;
    // during a fade only: +-0.5 LSB LFSR dither, breaks up the buzz of the ramp's fraction
    wire               fading = (ped != 16'd0) && (ped != 16'd32768);
    wire signed [19:0] pdd = fading ? ($signed({13'd0, dl[22:16]}) - 20'sd64) : 20'sd0;
    wire signed [19:0] pxd = px + pdd;
    wire signed [12:0] pq  = pxd[19:7];                                       // floor(pxd / 128)
    wire        [8:0]  pdn = (pq < 0) ? 9'd0 : (pq > 13'sd511) ? 9'd511 : pq[8:0];
    wire signed [19:0] pen = px - $signed({11'd0, pdn, 7'd0});
    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            pc <= 9'd0; duty <= 9'd0; pe <= 10'sd0; audio_o <= 1'b0;
            ped  <= (FADE != 0) ? 16'd0 : 16'd32768;
            idle <= (FADE != 0) ? IDLE_P[15:0] : 16'd0;
        end else begin
            pc <= pc + 9'd1;
            if (pc == 9'd511) begin
                duty <= pdn;
                pe   <= (ped == 16'd0 && samp == 16'd0) ? 10'sd0 :
                        (pen > 20'sd255) ? 10'sd255 : (pen < -20'sd256) ? -10'sd256 : pen[9:0];
                if (samp != 16'd0)       idle <= 16'd0;
                else if (!quiet)         idle <= idle + 16'd1;
                // fade the midpoint: down when quiet, up otherwise
                if (quiet)
                    ped <= (ped > DN_S) ? ped - DN_S : 16'd0;
                else
                    ped <= (ped < 16'd32768 - UP_S) ? ped + UP_S : 16'd32768;
            end
            audio_o <= (pc < duty);
        end
    end
    end else begin : g_sd
    // ---------------- 2nd-order sigma-delta DAC ----------------
    // NTF = (1 - z^-1)^2, 1-bit quantizer, input scaled to half of the feedback level.
    localparam signed [23:0] FB   = 24'sd32768;
    localparam signed [23:0] IMAX = 24'sd4194303;
    reg  signed [23:0] i1, i2;
    wire signed [23:0] xin = {{9{samp[15]}}, samp[15:1]};
    wire signed [23:0] fb  = audio_o ? FB : -FB;
    wire signed [24:0] i1s = i1 + xin - fb;
    wire signed [23:0] i1n = (i1s > IMAX) ? IMAX : (i1s < -IMAX) ? -IMAX : i1s[23:0];
    wire signed [24:0] i2s = i2 + i1n - fb;
    wire signed [23:0] i2n = (i2s > IMAX) ? IMAX : (i2s < -IMAX) ? -IMAX : i2s[23:0];
    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            i1 <= 24'sd0; i2 <= 24'sd0; audio_o <= 1'b0;
        end else begin
            i1 <= i1n; i2 <= i2n; audio_o <= ((i2n + dith) >= 0);
        end
    end
    end endgenerate
endmodule

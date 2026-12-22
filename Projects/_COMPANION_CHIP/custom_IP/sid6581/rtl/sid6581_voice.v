// sid6581_voice.v - one 6581 voice: 24-bit oscillator, waveform generator and ADSR envelope.
//
// Behaviour follows the 6581 (MOS 6581 SID) as documented and as measured by reSID:
//   - oscillator: 24-bit phase accumulator + FREQ every SID clock (tick_i), TEST holds it at 0
//   - hard sync:  accumulator cleared when the source voice MSB rises (V1<-V3, V2<-V1, V3<-V2)
//   - triangle:   MSB folded, ring modulation XORs the source voice MSB into the fold
//   - sawtooth, pulse (acc[23:12] >= PW), noise (23-bit LFSR, taps 22/17, clocked by acc bit 19)
//   - combined waveforms: bitwise AND of the selected waveforms
//   - ADSR: 15-bit rate counter with the 6581 rate periods (equality compare, so the ADSR delay
//           bug happens as on the real chip), exponential decay periods at 93/54/26/14/6, hold at zero
//
// Register offsets (reg_i): 0 FREQ lo, 1 FREQ hi, 2 PW lo, 3 PW hi[3:0], 4 CONTROL, 5 AD, 6 SR
module sid6581_voice (
    input  wire        clk_i,
    input  wire        rst_n_i,
    input  wire        tick_i,          // one SID clock (985248 Hz)
    input  wire        wr_i,
    input  wire [2:0]  reg_i,
    input  wire [7:0]  wd_i,
    input  wire        src_msb_i,       // MSB of the sync/ring source voice
    input  wire        src_rise_i,      // source voice MSB rises on this tick
    output wire        msb_o,
    output wire        rise_o,
    output wire [11:0] wave_o,
    output reg  [7:0]  env_o
);
    localparam [1:0] S_ATK = 2'd0, S_DS = 2'd1, S_REL = 2'd2;

    reg [15:0] freq;
    reg [11:0] pw;
    reg [7:0]  ctrl;
    reg [3:0]  atk, dcy, sus, rel;
    reg [23:0] acc;
    reg [22:0] lfsr;
    reg [1:0]  st;
    reg [14:0] rc;
    reg [4:0]  ec;
    reg        hold0;

    wire test = ctrl[3];
    wire ring = ctrl[2];
    wire sync = ctrl[1];

    // ---------------- oscillator ----------------
    wire [23:0] acc_n = acc + {8'd0, freq};
    assign msb_o  = acc[23];
    assign rise_o = ~test & ~acc[23] & acc_n[23];
    wire   nclk   = ~acc[19] & acc_n[19];

    // ---------------- waveforms ----------------
    wire        tmsb  = ring ? (acc[23] ^ src_msb_i) : acc[23];
    wire [11:0] w_tri = {(tmsb ? ~acc[22:12] : acc[22:12]), 1'b0};
    wire [11:0] w_saw = acc[23:12];
    wire [11:0] w_pul = (test || (acc[23:12] >= pw)) ? 12'hFFF : 12'h000;
    wire [11:0] w_noi = {lfsr[20], lfsr[18], lfsr[14], lfsr[11], lfsr[9], lfsr[5], lfsr[2], lfsr[0], 4'b0000};
    wire [11:0] w_and = (ctrl[4] ? w_tri : 12'hFFF) & (ctrl[5] ? w_saw : 12'hFFF) &
                        (ctrl[6] ? w_pul : 12'hFFF) & (ctrl[7] ? w_noi : 12'hFFF);
    assign wave_o = (ctrl[7:4] == 4'd0) ? 12'h000 : w_and;

    // ---------------- envelope ----------------
    wire [3:0] rnib = (st == S_ATK) ? atk : (st == S_DS) ? dcy : rel;
    reg  [14:0] period;
    always @(*) begin
        case (rnib)
            4'd0:  period = 15'd9;
            4'd1:  period = 15'd32;
            4'd2:  period = 15'd63;
            4'd3:  period = 15'd95;
            4'd4:  period = 15'd149;
            4'd5:  period = 15'd220;
            4'd6:  period = 15'd267;
            4'd7:  period = 15'd313;
            4'd8:  period = 15'd392;
            4'd9:  period = 15'd977;
            4'd10: period = 15'd1954;
            4'd11: period = 15'd3126;
            4'd12: period = 15'd3907;
            4'd13: period = 15'd11720;
            4'd14: period = 15'd19532;
            default: period = 15'd31251;
        endcase
    end
    wire [4:0] exp_per = (env_o > 8'd93) ? 5'd1  : (env_o > 8'd54) ? 5'd2  :
                         (env_o > 8'd26) ? 5'd4  : (env_o > 8'd14) ? 5'd8  :
                         (env_o > 8'd6)  ? 5'd16 : (env_o != 8'd0) ? 5'd30 : 5'd1;
    wire [14:0] rc_inc = rc + 15'd1;
    wire [4:0]  ec_inc = ec + 5'd1;
    wire [7:0]  env_dn = env_o - 8'd1;

    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            freq <= 16'd0; pw <= 12'd0; ctrl <= 8'd0;
            atk <= 4'd0; dcy <= 4'd0; sus <= 4'd0; rel <= 4'd0;
            acc <= 24'd0; lfsr <= 23'h7FFFF8;
            st <= S_REL; env_o <= 8'd0; rc <= 15'd0; ec <= 5'd0; hold0 <= 1'b1;
        end else begin
            // oscillator and noise
            if (tick_i) begin
                if (test) begin
                    acc  <= 24'd0;
                    lfsr <= 23'h7FFFF8;
                end else begin
                    acc <= (sync && src_rise_i) ? 24'd0 : acc_n;
                    if (nclk) lfsr <= {lfsr[21:0], lfsr[22] ^ lfsr[17]};
                end
            end

            // envelope step on the SID clock
            if (tick_i) begin
                if (rc_inc != period) begin
                    rc <= rc_inc;
                end else begin
                    rc <= 15'd0;
                    if (st == S_ATK || ec_inc == exp_per) begin
                        ec <= 5'd0;
                        if (!hold0) begin
                            case (st)
                                S_ATK: begin
                                    env_o <= env_o + 8'd1;
                                    if (env_o == 8'hFE) st <= S_DS;
                                end
                                S_DS: if (env_o != {sus, sus}) begin
                                    env_o <= env_dn;
                                    if (env_dn == 8'd0) hold0 <= 1'b1;
                                end
                                default: begin
                                    env_o <= env_dn;
                                    if (env_dn == 8'd0) hold0 <= 1'b1;
                                end
                            endcase
                        end
                    end else begin
                        ec <= ec_inc;
                    end
                end
            end

            // register writes (gate edges take effect immediately, after the tick update)
            if (wr_i) begin
                case (reg_i)
                    3'd0: freq[7:0]  <= wd_i;
                    3'd1: freq[15:8] <= wd_i;
                    3'd2: pw[7:0]    <= wd_i;
                    3'd3: pw[11:8]   <= wd_i[3:0];
                    3'd4: begin
                        ctrl <= wd_i;
                        if (wd_i[0] && !ctrl[0]) begin
                            st <= S_ATK; hold0 <= 1'b0;
                        end else if (!wd_i[0] && ctrl[0]) begin
                            st <= S_REL;
                        end
                    end
                    3'd5: begin atk <= wd_i[7:4]; dcy <= wd_i[3:0]; end
                    3'd6: begin sus <= wd_i[7:4]; rel <= wd_i[3:0]; end
                    default: ;
                endcase
            end
        end
    end
endmodule

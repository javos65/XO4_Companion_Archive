// -----------------------------------------------------------------------------
// sidplayer.v - SIDLoop player for the sid6581 IP (MachXO4 Companion, design 0x2B)
//
// Sits between mkr_spi target 1 and the (unchanged) sid6581. The MKR loads a set of
// sounds ("SIDLoops") into a 4 KB loop RAM once; one register write then starts a sound in
// one of 8 play slots, and the player writes the SID registers by itself every frame.
// Direct SID register access over SPI keeps working (pass-through).
//
// Target-1 address map (16-bit bus addresses):
//   $D000-$D01F  SID registers, passed through to sid6581 (all other $Dxxx too)
//   $D020-$D03F  player registers:
//     +0 STATUS  R: bit n = slot n playing        W: 1 = stop slot n
//     +1 END     R: bit n = slot n has finished   W: 1 = clear
//     +2 IEN     END interrupt enable (irq_o = |(END & IEN))
//     +3 CTRL    bit 0 player on (reset 1), bit 1 voice lock (reset 0),
//                bit 2 drop slot writes to $15-$18 (reset 0)
//     +4/+5 TICK frame period in microseconds, low/high (reset TICK_US)
//     +6 VERSION R: 0x10
//     +8..+15 START slot 0..7  W: [3:0] entry, [5:4] voice (0 = as stored, 1-3 = voice 1-3)
//                              R: 0 (write only)
//   $0000-$0FFF  loop RAM (byte access, auto increment with the 0x1A / 0x1B bursts)
// Loop RAM layout: 16 x {u16 start, u16 loop} directory at $000 (start 0 = empty entry,
// loop $FFFF = play once), streams after it. Stream bytes:
//   $00-$18 reg, value   write SID register
//   $80+n                end of frame, then wait n more frames
//   $7E                  jump to the entry's loop address ($FFFF: end)
//   $7F (and others)     end
// The loop RAM is all zero after configuration, so every entry is empty until the MKR
// loads a set.
//
// Voice lock: while a slot plays on a forced voice (START voice 1-3), MKR writes to that
// voice's registers ($00-$06 + 7 * (voice-1)) are acknowledged but dropped, so a sound
// effect has priority over music played over SPI. STOP of such a slot writes $00 to the
// voice's control register (gate off, waveform off).
//
// Bus (same as sid6581): req is one clock wide with addr/we/wd; the answer is ack with rd,
// any number of clocks later (mkr_spi waits for it).
// -----------------------------------------------------------------------------
module sidplayer #(
    parameter integer CLK_HZ  = 27000000,
    parameter integer TICK_US = 16714          // default frame period (59.83 Hz)
) (
    input  wire        clk_i,
    input  wire        rst_n_i,
    // slave port (from mkr_spi target 1)
    input  wire        s_req_i,
    input  wire        s_we_i,
    input  wire [15:0] s_addr_i,
    input  wire [7:0]  s_wd_i,
    input  wire        s_cpu_i,
    output reg         s_ack_o,
    output reg  [7:0]  s_rd_o,
    output wire        s_irq_o,
    // master port (to sid6581)
    output reg         m_req_o,
    output reg         m_we_o,
    output wire [15:0] m_addr_o,
    output reg  [7:0]  m_wd_o,
    output reg         m_cpu_o,
    input  wire        m_ack_i,
    input  wire [7:0]  m_rd_i
);
    localparam integer AW = 12;                // 4 KB loop RAM
    localparam integer US_DIV = CLK_HZ / 1000000;

    // ------------------------------------------------------------------ loop RAM
    // one write port (MKR) and one read port (shared: MKR read-back first, then player)
    (* syn_ramstyle = "block_ram" *) reg [7:0] mem [0:(1 << AW) - 1];
    integer k;
    initial for (k = 0; k < (1 << AW); k = k + 1) mem[k] = 8'h00;

    reg  [7:0]    rdata;
    reg           mrd_pend;                    // MKR read in progress (uses the read port)
    reg  [AW-1:0] mrd_addr;
    reg           mrd_d1;
    wire          e_rd;                        // player read request (this clock)
    wire [AW-1:0] e_ra;
    wire          e_gnt = e_rd & ~mrd_pend;
    wire [AW-1:0] raddr = mrd_pend ? mrd_addr : e_ra;

    wire s_ram = (s_addr_i[15:AW] == 0);
    wire s_reg = (s_addr_i[15:5] == 11'b1101_0000_001);    // $D020-$D03F
    wire s_sid = ~s_ram & ~s_reg;
    wire ram_we = s_req_i & s_we_i & s_ram;

    always @(posedge clk_i) begin
        if (ram_we) mem[s_addr_i[AW-1:0]] <= s_wd_i;
        rdata <= mem[raddr];
    end

    // ------------------------------------------------------------------ registers
    reg  [7:0] act, endf, ien, start_req, stop_req;
    reg  [2:0] ctrl;
    reg [15:0] tick_us;
    reg  [1:0] start_vo [0:7];                 // START [5:4]: voice (0 = as stored)
    reg  [3:0] start_e  [0:7];                 // START [3:0]: entry (distributed RAM, no reset)
    wire       w_start = s_req_i & s_we_i & (s_addr_i[15:3] == 13'b1101_0000_0010_1);   // $D028-$D02F
    always @(posedge clk_i) if (w_start) start_e[s_addr_i[2:0]] <= s_wd_i[3:0];
    assign s_irq_o = |(endf & ien);

    // locked voices: playing slots with a forced voice. A new START of a playing slot takes
    // effect at the next frame; until then the new voice is already locked (harmless).
    reg [2:0] vlock;
    integer i;
    always @* begin
        vlock = 3'b000;
        for (i = 0; i < 8; i = i + 1)
            if (act[i] && start_vo[i] != 2'd0) vlock[start_vo[i] - 2'd1] = 1'b1;
    end

    // voice of a SID register: 0-2 = voice 1-3, 3 = global ($15-$1F)
    function [1:0] vox(input [4:0] r);
        vox = (r < 5'd7) ? 2'd0 : (r < 5'd14) ? 2'd1 : (r < 5'd21) ? 2'd2 : 2'd3;
    endfunction

    // MKR SID write to a locked voice?
    wire [1:0] svo = vox(s_addr_i[4:0]);
    wire s_locked = ctrl[1] && s_we_i && (s_addr_i[15:5] == 11'b1101_0000_000) && svo != 2'd3 && vlock[svo];

    // player-side signals into the register block
    reg        e_start_clr, e_stop_clr, e_set_act, e_clr_act, e_end;
    reg  [2:0] e_slot;

    reg [7:0] reg_rd;
    always @* begin
        case (s_addr_i[3:0])
            4'h0: reg_rd = act;
            4'h1: reg_rd = endf;
            4'h2: reg_rd = ien;
            4'h3: reg_rd = {5'd0, ctrl};
            4'h4: reg_rd = tick_us[7:0];
            4'h5: reg_rd = tick_us[15:8];
            4'h6: reg_rd = 8'h10;
            default: reg_rd = 8'h00;           // START is write only
        endcase
        if (s_addr_i[4]) reg_rd = 8'h00;
    end

    // a START / STOP register write in the same clock as the player clears the request
    wire s_regw       = s_req_i & s_reg & s_we_i;
    wire w_start_same = s_regw && (s_addr_i[4:3] == 2'b01) && (s_addr_i[2:0] == e_slot);
    wire w_stop_any   = s_regw && (s_addr_i[4:0] == 5'd0);

    // pass-through request held for the master port (the SID decodes only address [4:0])
    reg        p_sid, p_we, p_cpu;
    reg  [4:0] p_addr;
    reg  [7:0] p_wd;
    reg        m_busy, m_own, e_wdone;
    wire       e_wreq;                         // player SID write request
    wire [4:0] e_wreg;
    wire [7:0] e_wval;
    // master port: req is a registered pulse; address and data come straight from the owner
    // (p_* or the player's wreg/wval), which hold them until the SID's ack.
    assign m_addr_o = {11'b1101_0000_000, m_own ? e_wreg : p_addr};
    always @* begin
        m_we_o  = m_own | p_we;
        m_wd_o  = m_own ? e_wval : p_wd;
        m_cpu_o = ~m_own & p_cpu;
    end
    wire       e_take = ~m_busy & ~p_sid & e_wreq;

    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            act <= 8'd0; endf <= 8'd0; ien <= 8'd0; start_req <= 8'd0; stop_req <= 8'd0;
            ctrl <= 3'b001; tick_us <= TICK_US;
            s_ack_o <= 1'b0; s_rd_o <= 8'hFF;
            mrd_pend <= 1'b0; mrd_d1 <= 1'b0; mrd_addr <= {AW{1'b0}};
            p_sid <= 1'b0; p_we <= 1'b0; p_cpu <= 1'b0; p_addr <= 5'd0; p_wd <= 8'd0;
            m_req_o <= 1'b0;
            m_busy <= 1'b0; m_own <= 1'b0; e_wdone <= 1'b0;
            for (i = 0; i < 8; i = i + 1) start_vo[i] <= 2'd0;
        end else begin
            s_ack_o <= 1'b0;
            m_req_o <= 1'b0;
            e_wdone <= 1'b0;

            // ---------------- slave accesses
            if (s_req_i) begin
                if (s_ram) begin
                    if (s_we_i) s_ack_o <= 1'b1;
                    else begin mrd_pend <= 1'b1; mrd_addr <= s_addr_i[AW-1:0]; end
                end else if (s_reg) begin
                    s_ack_o <= 1'b1;
                    s_rd_o  <= reg_rd;
                    if (s_we_i) begin
                        if (s_addr_i[4:3] == 2'b01) begin
                            start_vo[s_addr_i[2:0]] <= s_wd_i[5:4];
                            start_req[s_addr_i[2:0]] <= 1'b1;
                            stop_req[s_addr_i[2:0]]  <= 1'b0;
                        end else case (s_addr_i[3:0])
                            4'h0: stop_req <= stop_req | (s_wd_i & act);
                            4'h1: endf     <= endf & ~s_wd_i;
                            4'h2: ien      <= s_wd_i;
                            4'h3: ctrl     <= s_wd_i[2:0];
                            4'h4: tick_us[7:0]  <= s_wd_i;
                            4'h5: tick_us[15:8] <= s_wd_i;
                            default: ;
                        endcase
                    end
                end else if (s_locked) begin
                    s_ack_o <= 1'b1;                       // dropped: voice owned by a slot
                end else begin
                    p_sid <= 1'b1; p_we <= s_we_i; p_cpu <= s_cpu_i; p_addr <= s_addr_i[4:0]; p_wd <= s_wd_i;
                end
            end

            // MKR loop RAM read: address on the read port this clock, data the next
            if (mrd_pend) begin mrd_pend <= 1'b0; mrd_d1 <= 1'b1; end
            if (mrd_d1)   begin mrd_d1 <= 1'b0; s_ack_o <= 1'b1; s_rd_o <= rdata; end

            // ---------------- master port to the SID (MKR first)
            if (!m_busy) begin
                if (p_sid) begin
                    m_req_o <= 1'b1; m_busy <= 1'b1; m_own <= 1'b0; p_sid <= 1'b0;
                end else if (e_wreq) begin
                    m_req_o <= 1'b1; m_busy <= 1'b1; m_own <= 1'b1;
                end
            end else if (m_ack_i) begin
                m_busy <= 1'b0;
                if (m_own) e_wdone <= 1'b1;
                else begin s_ack_o <= 1'b1; s_rd_o <= m_rd_i; end
            end

            // ---------------- player updates
            if (e_start_clr && !w_start_same) start_req[e_slot] <= 1'b0;   // keep a START written this clock
            if (e_stop_clr && !w_stop_any) stop_req[e_slot] <= 1'b0;
            if (e_set_act)  act[e_slot] <= 1'b1;
            if (e_clr_act)  act[e_slot] <= 1'b0;
            if (e_end)      endf[e_slot] <= 1'b1;
        end
    end

    // ------------------------------------------------------------------ frame tick
    reg  [5:0]  pre;
    reg  [15:0] tcnt;
    reg         tick_pend, tick_take;
    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            pre <= 6'd0; tcnt <= TICK_US; tick_pend <= 1'b0;
        end else begin
            if (tick_take) tick_pend <= 1'b0;
            if (pre == US_DIV - 1) begin                       // down counter: a tick every tick_us us
                pre <= 6'd0;
                if (tcnt <= 16'd1) begin tcnt <= tick_us; tick_pend <= 1'b1; end
                else tcnt <= tcnt - 16'd1;
            end else pre <= pre + 6'd1;
        end
    end

    // ------------------------------------------------------------------ player engine
    localparam [4:0] S_IDLE = 5'd0,  S_LOAD = 5'd1,  S_DSL = 5'd2,  S_DSH = 5'd3,  S_DSE = 5'd4,
                     S_FETCH = 5'd5, S_GOT = 5'd6,   S_VAL = 5'd7,  S_GOTV = 5'd8, S_SIDW = 5'd9,
                     S_WACK = 5'd10, S_LLO = 5'd11,  S_LHI = 5'd12, S_LGO = 5'd13, S_FIN = 5'd14,
                     S_SAVE = 5'd15, S_NEXT = 5'd16, S_DSLC = 5'd17, S_LLOC = 5'd18;
    reg  [4:0]    st;
    reg  [2:0]    sl;                          // slot being served
    reg  [AW-1:0] pc;
    reg  [6:0]    wt;
    reg  [7:0]    cnt;                         // bytes this frame (runaway guard)
    reg  [3:0]    ent;
    reg  [1:0]    vo;
    reg  [4:0]    b;                           // register number of a write ($00-$18)
    reg  [7:0]    lo;
    reg  [4:0]    wreg;
    reg  [7:0]    wval;
    reg           w_then_next;                 // SID write of a STOP: go to NEXT afterwards

    // slot state: program counter and wait counter (8 entries, distributed RAM)
    reg  [AW-1:0] st_pc [0:7];
    reg  [6:0]    st_wt [0:7];
    reg           st_we;
    always @(posedge clk_i) if (st_we) begin st_pc[sl] <= pc; st_wt[sl] <= wt; end
    wire [AW-1:0] cur_pc = st_pc[sl];
    wire [6:0]    cur_wt = st_wt[sl];
    wire [1:0]    cur_v  = start_vo[sl];       // voice of the slot (0 = as stored)

    assign e_rd = (st == S_DSL) | (st == S_DSH) | (st == S_FETCH) | (st == S_VAL) |
                  (st == S_LLO) | (st == S_LHI);
    assign e_ra = (st == S_DSL) ? {{(AW-6){1'b0}}, ent, 2'b00} :
                  (st == S_DSH) ? {{(AW-6){1'b0}}, ent, 2'b01} :
                  (st == S_LLO) ? {{(AW-6){1'b0}}, ent, 2'b10} :
                  (st == S_LHI) ? {{(AW-6){1'b0}}, ent, 2'b11} : pc;

    // voice remap: register r < $15 of voice r/7 -> (r mod 7) + 7 * (vo - 1)
    wire [1:0] bv  = vox(b);                   // voice of the register (3 = global)
    reg  [2:0] boff;                           // register offset within the voice
    always @* case (bv) 2'd0: boff = b[2:0]; 2'd1: boff = b - 5'd7; default: boff = b - 5'd14; endcase
    wire [4:0] rmp = (vo == 2'd0 || bv == 2'd3) ? b :
                     {2'b00, boff} + ((vo == 2'd2) ? 5'd7 : (vo == 2'd3) ? 5'd14 : 5'd0);
    assign e_wreq = (st == S_SIDW);
    assign e_wreg = wreg;
    assign e_wval = wval;

    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            st <= S_IDLE; sl <= 3'd0; pc <= {AW{1'b0}}; wt <= 7'd0; cnt <= 8'd0; ent <= 4'd0;
            vo <= 2'd0; b <= 5'd0; lo <= 8'd0; wreg <= 5'd0; wval <= 8'd0; w_then_next <= 1'b0;
            st_we <= 1'b0; tick_take <= 1'b0;
            e_start_clr <= 1'b0; e_stop_clr <= 1'b0; e_set_act <= 1'b0; e_clr_act <= 1'b0; e_end <= 1'b0;
            e_slot <= 3'd0;
        end else begin
            st_we <= 1'b0; tick_take <= 1'b0;
            e_start_clr <= 1'b0; e_stop_clr <= 1'b0; e_set_act <= 1'b0; e_clr_act <= 1'b0; e_end <= 1'b0;
            e_slot <= sl;
            case (st)
                S_IDLE:
                    if (tick_pend && !tick_take) begin
                        tick_take <= 1'b1;
                        if (ctrl[0]) begin sl <= 3'd0; st <= S_LOAD; end
                    end
                S_LOAD: begin
                    vo <= cur_v;
                    if (stop_req[sl]) begin
                        e_stop_clr <= 1'b1; e_clr_act <= 1'b1;
                        if (cur_v != 2'd0) begin                   // gate off the forced voice
                            wreg <= (cur_v == 2'd2) ? 5'd11 : (cur_v == 2'd3) ? 5'd18 : 5'd4;
                            wval <= 8'h00; w_then_next <= 1'b1; st <= S_SIDW;
                        end else st <= S_NEXT;
                    end else if (start_req[sl]) begin
                        e_start_clr <= 1'b1;
                        ent <= start_e[sl];
                        st  <= S_DSL;
                    end else if (!act[sl]) st <= S_NEXT;
                    else if (cur_wt != 7'd0) begin
                        pc <= cur_pc; wt <= cur_wt - 7'd1; st <= S_SAVE;
                    end else begin
                        pc <= cur_pc; cnt <= 8'd0; st <= S_FETCH;
                    end
                end
                // every read: issue state (waits for the read port), then a capture state
                S_DSL: if (e_gnt) st <= S_DSLC;                    // directory start, low byte
                S_DSLC: begin lo <= rdata; st <= S_DSH; end
                S_DSH: if (e_gnt) st <= S_DSE;                     // high byte
                S_DSE: begin
                    pc <= {rdata, lo};
                    wt <= 7'd0; cnt <= 8'd0;
                    if ({rdata, lo} == 16'd0) begin                  // empty entry
                        e_clr_act <= 1'b1; e_end <= 1'b1; st <= S_NEXT;
                    end else begin
                        e_set_act <= 1'b1; st <= S_FETCH;
                    end
                end
                S_FETCH: if (e_gnt) st <= S_GOT;
                S_GOT: begin
                    b <= rdata[4:0]; pc <= pc + 1'b1; cnt <= cnt + 8'd1;
                    if (cnt == 8'hFF)            st <= S_FIN;      // runaway stream
                    else if (rdata < 8'h19)      st <= S_VAL;
                    else if (rdata[7])           begin wt <= rdata[6:0]; st <= S_SAVE; end
                    else if (rdata == 8'h7E)     st <= S_LLO;
                    else                         st <= S_FIN;
                end
                S_VAL: if (e_gnt) st <= S_GOTV;
                S_GOTV: begin
                    pc <= pc + 1'b1;
                    wval <= rdata; wreg <= rmp; w_then_next <= 1'b0;
                    if (ctrl[2] && bv == 2'd3) st <= S_FETCH;      // global register dropped
                    else st <= S_SIDW;
                end
                S_SIDW: if (e_take) st <= S_WACK;
                S_WACK: if (e_wdone) st <= w_then_next ? S_NEXT : S_FETCH;
                S_LLO: if (e_gnt) st <= S_LLOC;                    // loop address
                S_LLOC: begin lo <= rdata; st <= S_LHI; end
                S_LHI: if (e_gnt) st <= S_LGO;
                S_LGO: begin
                    if (rdata == 8'hFF && lo == 8'hFF) st <= S_FIN;
                    else begin pc <= {rdata, lo}; st <= S_FETCH; end
                end
                S_FIN: begin e_clr_act <= 1'b1; e_end <= 1'b1; st <= S_NEXT; end
                S_SAVE: begin st_we <= 1'b1; st <= S_NEXT; end
                S_NEXT: begin
                    if (sl == 3'd7) st <= S_IDLE;
                    else begin sl <= sl + 3'd1; st <= S_LOAD; end
                end
                default: st <= S_IDLE;
            endcase
        end
    end
endmodule

// -----------------------------------------------------------------------------
// cpu6502_core.v
// Own 6502 core for the cpu6510 IP (written for the VICII companion chip; the T65 core and the
// MOS 6510 data sheet were used as reference only, no code taken over).
//
// Instruction set: all 151 documented NMOS 6502 opcodes, decimal mode for ADC / SBC, IRQ (level),
// NMI (falling edge), BRK, RESET. Undocumented opcodes execute as a NOP (1 or 2 bytes, no side
// effects). The core is not cycle exact: every instruction is a short sequence of states with one
// memory access per state, which keeps the logic small.
//
// Bus: one CPU cycle per clock with ce = 1. addr_o / dout_o / we_o come from registers (valid for
// the whole cycle); din_i is sampled at the end of the cycle (the clock edge with ce = 1). Memory
// with a registered address (EBR) works when ce is high at most every second clock: the memory
// registers the address on the clock edge in between (see cpu6510.v).
// -----------------------------------------------------------------------------
module cpu6502_core (
    input  wire        clk_i,
    input  wire        rst_i,             // synchronous, active high: starts the reset sequence
    input  wire        ce_i,              // cycle enable
    output reg  [15:0] addr_o,
    input  wire [7:0]  din_i,
    output reg  [7:0]  dout_o,
    output reg         we_o,
    input  wire        irq_n_i,           // level, masked by I
    input  wire        nmi_n_i,           // falling edge
    output wire        sync_o             // opcode fetch cycle
);
    // ---------------------------------------------------------------- states
    localparam [4:0] S_FETCH = 5'd0,  S_OP1  = 5'd1,  S_ABSH = 5'd2,  S_IND0 = 5'd3,
                     S_IND1  = 5'd4,  S_DATA = 5'd5,  S_RMW  = 5'd6,  S_JI0  = 5'd7,
                     S_JI1   = 5'd8,  S_JSR0 = 5'd9,  S_JSR1 = 5'd10, S_JSR2 = 5'd11,
                     S_PUSH  = 5'd12, S_PULL = 5'd13, S_RTI  = 5'd14, S_RET0 = 5'd15,
                     S_RET1  = 5'd16, S_INT0 = 5'd17, S_INT1 = 5'd18, S_INT2 = 5'd19,
                     S_VEC0  = 5'd20, S_VEC1 = 5'd21;
    // vector select: address = FFF8 + 2 * vsel
    localparam [1:0] V_NMI = 2'd1, V_RES = 2'd2, V_IRQ = 2'd3;

    reg  [4:0]  st;
    reg  [7:0]  A, X, Y, S, IR, T;
    reg         N, V, D, I, Z, C;
    reg  [15:0] PC, AD;
    reg  [1:0]  vsel;
    reg         brk, nmi_pend, nmi_d;

    assign sync_o = (st == S_FETCH);

    // ---------------------------------------------------------------- decode (opcode aaabbbcc)
    wire [2:0] aaa = IR[7:5];
    wire [2:0] bbb = IR[4:2];
    wire       g0  = (IR[1:0] == 2'b00);
    wire       g1  = (IR[1:0] == 2'b01);
    wire       g2  = (IR[1:0] == 2'b10);

    localparam [2:0] AM_IMPL = 3'd0, AM_IMM = 3'd1, AM_ZP = 3'd2, AM_ZPI = 3'd3,
                     AM_ABS  = 3'd4, AM_ABI = 3'd5, AM_IZX = 3'd6, AM_IZY = 3'd7;
    reg [2:0] am;
    always @* begin
        am = AM_IMPL;
        if (g1)
            case (bbb)
                3'd0: am = AM_IZX;  3'd1: am = AM_ZP;   3'd2: am = AM_IMM;  3'd3: am = AM_ABS;
                3'd4: am = AM_IZY;  3'd5: am = AM_ZPI;  default: am = AM_ABI;
            endcase
        else if (g2 | g0)
            case (bbb)
                3'd0: am = (g2 | aaa[2]) ? AM_IMM : AM_IMPL;   // g0 aaa 0..3: BRK JSR RTI RTS
                3'd1: am = AM_ZP;
                3'd3: am = AM_ABS;
                3'd5: am = AM_ZPI;
                3'd7: am = AM_ABI;
                default: am = AM_IMPL;                          // 2, 4 (branches), 6
            endcase
    end

    wire is_brk  = (IR == 8'h00), is_jsr = (IR == 8'h20), is_rti = (IR == 8'h40), is_rts = (IR == 8'h60);
    wire is_php  = (IR == 8'h08), is_plp = (IR == 8'h28), is_pha = (IR == 8'h48), is_pla = (IR == 8'h68);
    wire is_jmp  = (IR == 8'h4C), is_jmpi = (IR == 8'h6C);
    wire is_br   = g0 & (bbb == 3'd4);
    wire memmode = bbb[0];                                       // zp, abs, zp idx, abs idx
    wire is_st   = (g1 & (aaa == 3'b100)) | ((g0 | g2) & (aaa == 3'b100) & memmode);
    wire is_rmw  = g2 & (aaa[2:1] != 2'b10) & memmode;
    wire use_y   = (g1 & (bbb == 3'd6)) | (g2 & (aaa[2:1] == 2'b10) & bbb[0] & bbb[2]);
    wire [7:0] idx = use_y ? Y : X;

    // ---------------------------------------------------------------- ALU (operand M = din_i)
    wire [7:0] M = din_i;
    // compare: CMP (A), CPY (Y), CPX (X)
    wire [7:0] cmp_r = g1 ? A : (aaa[0] ? X : Y);
    wire [8:0] cmp_s = {1'b0, cmp_r} + {1'b0, ~M} + 9'd1;
    // ADC / SBC, binary
    wire       sbc   = aaa[2];                                   // g1 aaa 011 = ADC, 111 = SBC
    wire [7:0] Mx    = sbc ? ~M : M;
    wire [8:0] bsum  = {1'b0, A} + {1'b0, Mx} + {8'd0, C};
    wire       bovf  = (A[7] == Mx[7]) & (bsum[7] != A[7]);
    // ADC decimal
    wire [4:0] dlo   = {1'b0, A[3:0]} + {1'b0, M[3:0]} + {4'd0, C};
    wire       dlc   = (dlo > 5'd9);
    wire [3:0] dloa  = dlc ? dlo[3:0] + 4'd6 : dlo[3:0];
    wire [4:0] dhi   = {1'b0, A[7:4]} + {1'b0, M[7:4]} + {4'd0, dlc};
    wire       dhc   = (dhi > 5'd9);
    wire [3:0] dhia  = dhc ? dhi[3:0] + 4'd6 : dhi[3:0];
    // SBC decimal
    wire [4:0] slo   = {1'b0, A[3:0]} - {1'b0, M[3:0]} - {4'd0, ~C};
    wire [3:0] sloa  = slo[4] ? slo[3:0] - 4'd6 : slo[3:0];
    wire [4:0] shi   = {1'b0, A[7:4]} - {1'b0, M[7:4]} - {4'd0, slo[4]};
    wire [3:0] shia  = shi[4] ? shi[3:0] - 4'd6 : shi[3:0];
    wire [7:0] arith = !D ? bsum[7:0] : sbc ? {shia, sloa} : {dhia, dloa};
    wire       arc   = (D & !sbc) ? dhc : bsum[8];
    wire       arn   = (D & !sbc) ? dhi[3] : bsum[7];
    wire       arv   = (D & !sbc) ? ((A[7] == M[7]) & (dhi[3] != A[7])) : bovf;

    // shifts and INC / DEC: accumulator (bbb 010) or the read value T
    wire [7:0] sv = (bbb == 3'd2) ? A : T;
    reg  [7:0] sres;
    reg        sc;
    always @* begin
        sc = C;
        case (aaa)
            3'b000:  begin sres = {sv[6:0], 1'b0}; sc = sv[7]; end   // ASL
            3'b001:  begin sres = {sv[6:0], C};    sc = sv[7]; end   // ROL
            3'b010:  begin sres = {1'b0, sv[7:1]}; sc = sv[0]; end   // LSR
            3'b011:  begin sres = {C, sv[7:1]};    sc = sv[0]; end   // ROR
            3'b110:  sres = sv - 8'd1;                               // DEC
            default: sres = sv + 8'd1;                               // INC
        endcase
    end

    // branch
    reg flag;
    always @*
        case (IR[7:6])
            2'b00: flag = N;  2'b01: flag = V;  2'b10: flag = C;  default: flag = Z;
        endcase
    wire        taken  = (flag == IR[5]);
    wire [15:0] pc1    = PC + 16'd1;
    wire [15:0] br_tgt = pc1 + {{8{M[7]}}, M};

    wire [7:0] pflags = {N, V, 1'b1, 1'b1, D, I, Z, C};          // PHP: B and bit 5 set

    // ---------------------------------------------------------------- bus outputs
    wire [7:0] s_inc = S + 8'd1;
    always @* begin
        we_o   = 1'b0;
        dout_o = 8'h00;
        case (st)
            S_FETCH, S_OP1, S_ABSH, S_JSR2: addr_o = PC;
            S_IND0, S_IND1:                 addr_o = {8'h00, T};
            S_DATA, S_RMW, S_JI0, S_JI1:    addr_o = AD;
            S_JSR0, S_JSR1, S_PUSH,
            S_INT0, S_INT1, S_INT2:         addr_o = {8'h01, S};
            S_PULL, S_RTI, S_RET0, S_RET1:  addr_o = {8'h01, s_inc};
            S_VEC0:                         addr_o = {13'h1FFF, vsel, 1'b0};
            default:                        addr_o = {13'h1FFF, vsel, 1'b1};   // S_VEC1
        endcase
        case (st)
            S_DATA:         if (is_st) begin we_o = 1'b1; dout_o = g1 ? A : g2 ? X : Y; end
            S_RMW:          begin we_o = 1'b1; dout_o = sres; end
            S_JSR0, S_INT0: begin we_o = 1'b1; dout_o = PC[15:8]; end
            S_JSR1, S_INT1: begin we_o = 1'b1; dout_o = PC[7:0]; end
            S_INT2:         begin we_o = 1'b1; dout_o = {N, V, 1'b1, brk, D, I, Z, C}; end
            S_PUSH:         begin we_o = 1'b1; dout_o = is_pha ? A : pflags; end
            default: ;
        endcase
    end

    // ---------------------------------------------------------------- execute
    // read / immediate operation with operand M
    task op_read;
        begin
            if (g1)
                case (aaa)
                    3'b000: begin A <= A | M; N <= (A | M) >> 7; Z <= ((A | M) == 8'd0); end
                    3'b001: begin A <= A & M; N <= (A & M) >> 7; Z <= ((A & M) == 8'd0); end
                    3'b010: begin A <= A ^ M; N <= (A ^ M) >> 7; Z <= ((A ^ M) == 8'd0); end
                    3'b101: begin A <= M;     N <= M[7];         Z <= (M == 8'd0); end
                    3'b110: begin C <= cmp_s[8]; N <= cmp_s[7]; Z <= (cmp_s[7:0] == 8'd0); end
                    3'b011, 3'b111: begin
                        A <= arith; C <= arc; N <= arn; V <= arv; Z <= (bsum[7:0] == 8'd0);
                    end
                    default: ;                                           // STA #
                endcase
            else if (g2) begin
                if (aaa == 3'b101) begin X <= M; N <= M[7]; Z <= (M == 8'd0); end   // LDX
            end else if (g0)
                case (aaa)
                    3'b001: begin Z <= ((A & M) == 8'd0); N <= M[7]; V <= M[6]; end // BIT
                    3'b101: begin Y <= M; N <= M[7]; Z <= (M == 8'd0); end           // LDY
                    3'b110, 3'b111: begin C <= cmp_s[8]; N <= cmp_s[7]; Z <= (cmp_s[7:0] == 8'd0); end
                    default: ;
                endcase
        end
    endtask

    task set_nz(input [7:0] v);
        begin N <= v[7]; Z <= (v == 8'd0); end
    endtask

    // implied (one byte) operations
    task op_impl;
        begin
            if (g2 & (bbb == 3'd2))
                case (aaa)
                    3'b100:  begin A <= X; set_nz(X); end                  // TXA
                    3'b101:  begin X <= A; set_nz(A); end                  // TAX
                    3'b110:  begin X <= X - 8'd1; set_nz(X - 8'd1); end    // DEX
                    3'b111:  ;                                             // NOP
                    default: begin A <= sres; C <= sc; set_nz(sres); end   // ASL ROL LSR ROR A
                endcase
            else if (g2 & (bbb == 3'd6)) begin
                if (aaa == 3'b100) S <= X;                                 // TXS
                if (aaa == 3'b101) begin X <= S; set_nz(S); end           // TSX
            end else if (g0 & (bbb == 3'd2))
                case (aaa)
                    3'b100:  begin Y <= Y - 8'd1; set_nz(Y - 8'd1); end    // DEY
                    3'b101:  begin Y <= A; set_nz(A); end                  // TAY
                    3'b110:  begin Y <= Y + 8'd1; set_nz(Y + 8'd1); end    // INY
                    3'b111:  begin X <= X + 8'd1; set_nz(X + 8'd1); end    // INX
                    default: ;
                endcase
            else if (g0 & (bbb == 3'd6))
                case (aaa)
                    3'b000: C <= 1'b0;  3'b001: C <= 1'b1;  3'b010: I <= 1'b0;  3'b011: I <= 1'b1;
                    3'b100: begin A <= Y; set_nz(Y); end                   // TYA
                    3'b101: V <= 1'b0;  3'b110: D <= 1'b0;  default: D <= 1'b1;
                endcase
        end
    endtask

    always @(posedge clk_i) begin
        if (rst_i) begin
            st <= S_VEC0; vsel <= V_RES; I <= 1'b1; D <= 1'b0; S <= 8'hFD;
            A <= 8'd0; X <= 8'd0; Y <= 8'd0; N <= 1'b0; V <= 1'b0; Z <= 1'b0; C <= 1'b0;
            IR <= 8'hEA; T <= 8'd0; PC <= 16'd0; AD <= 16'd0;
            brk <= 1'b0; nmi_pend <= 1'b0; nmi_d <= 1'b1;
        end else if (ce_i) begin
            nmi_d <= nmi_n_i;
            if (nmi_d & ~nmi_n_i) nmi_pend <= 1'b1;
            case (st)
                S_FETCH:
                    if (nmi_pend | (~irq_n_i & ~I)) begin
                        brk  <= 1'b0;
                        vsel <= nmi_pend ? V_NMI : V_IRQ;
                        if (nmi_pend) nmi_pend <= 1'b0;
                        st   <= S_INT0;
                    end else begin
                        IR <= din_i; PC <= pc1; st <= S_OP1;
                    end
                S_OP1:
                    if (is_brk) begin
                        PC <= pc1; brk <= 1'b1; vsel <= V_IRQ; st <= S_INT0;
                    end else if (is_jsr) begin
                        AD[7:0] <= M; PC <= pc1; st <= S_JSR0;
                    end else if (is_rti)            st <= S_RTI;
                    else if (is_rts)                st <= S_RET0;
                    else if (is_php | is_pha)       st <= S_PUSH;
                    else if (is_plp | is_pla)       st <= S_PULL;
                    else if (is_br) begin
                        PC <= taken ? br_tgt : pc1; st <= S_FETCH;
                    end else
                        case (am)
                            AM_IMPL: begin op_impl; st <= S_FETCH; end
                            AM_IMM:  begin op_read; PC <= pc1; st <= S_FETCH; end
                            AM_ZP:   begin AD <= {8'h00, M}; PC <= pc1; st <= S_DATA; end
                            AM_ZPI:  begin AD <= {8'h00, M + idx}; PC <= pc1; st <= S_DATA; end
                            AM_IZX:  begin T <= M + X; PC <= pc1; st <= S_IND0; end
                            AM_IZY:  begin T <= M; PC <= pc1; st <= S_IND0; end
                            default: begin AD[7:0] <= M; PC <= pc1; st <= S_ABSH; end   // ABS, ABI, JMP
                        endcase
                S_ABSH:
                    if (is_jmp) begin
                        PC <= {M, AD[7:0]}; st <= S_FETCH;
                    end else if (is_jmpi) begin
                        AD <= {M, AD[7:0]}; PC <= pc1; st <= S_JI0;
                    end else begin
                        AD <= {M, AD[7:0]} + ((am == AM_ABI) ? {8'd0, idx} : 16'd0);
                        PC <= pc1; st <= S_DATA;
                    end
                S_IND0: begin AD[7:0] <= M; T <= T + 8'd1; st <= S_IND1; end
                S_IND1: begin
                    AD <= {M, AD[7:0]} + ((am == AM_IZY) ? {8'd0, Y} : 16'd0);
                    st <= S_DATA;
                end
                S_DATA:
                    if (is_st)       st <= S_FETCH;
                    else if (is_rmw) begin T <= M; st <= S_RMW; end
                    else begin op_read; st <= S_FETCH; end
                S_RMW: begin
                    if (aaa[2:1] != 2'b11) C <= sc;                 // INC / DEC keep C
                    set_nz(sres); st <= S_FETCH;
                end
                S_JI0:  begin T <= M; AD[7:0] <= AD[7:0] + 8'd1; st <= S_JI1; end   // 6502 page wrap
                S_JI1:  begin PC <= {M, T}; st <= S_FETCH; end
                S_JSR0: begin S <= S - 8'd1; st <= S_JSR1; end
                S_JSR1: begin S <= S - 8'd1; st <= S_JSR2; end
                S_JSR2: begin PC <= {M, AD[7:0]}; st <= S_FETCH; end
                S_PUSH: begin S <= S - 8'd1; st <= S_FETCH; end
                S_PULL: begin
                    S <= s_inc;
                    if (is_pla) begin A <= M; set_nz(M); end
                    else begin N <= M[7]; V <= M[6]; D <= M[3]; I <= M[2]; Z <= M[1]; C <= M[0]; end
                    st <= S_FETCH;
                end
                S_RTI:  begin
                    S <= s_inc; N <= M[7]; V <= M[6]; D <= M[3]; I <= M[2]; Z <= M[1]; C <= M[0];
                    st <= S_RET0;
                end
                S_RET0: begin S <= s_inc; T <= M; st <= S_RET1; end
                S_RET1: begin
                    S <= s_inc; PC <= {M, T} + {15'd0, is_rts}; st <= S_FETCH;
                end
                S_INT0: begin S <= S - 8'd1; st <= S_INT1; end
                S_INT1: begin S <= S - 8'd1; st <= S_INT2; end
                S_INT2: begin S <= S - 8'd1; I <= 1'b1; st <= S_VEC0; end
                S_VEC0: begin T <= M; st <= S_VEC1; end
                default: begin PC <= {M, T}; brk <= 1'b0; st <= S_FETCH; end   // S_VEC1
            endcase
        end
    end
endmodule

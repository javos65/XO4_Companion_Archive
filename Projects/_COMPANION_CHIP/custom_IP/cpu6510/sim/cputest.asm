; -----------------------------------------------------------------------------
; cputest.asm - instruction test for the cpu6510 IP (simulation only)
; Runs every documented opcode in every addressing mode with many operand values. It does not
; check results itself: the testbench writes a trace (PC A X Y P S per instruction, the RAM and the
; APB writes at the end) that cmp_trace.py compares with the reference model sim6502.py.
; Test hooks: port_i = $3C, IRQ while the port data register holds $5A, end = JMP to itself.
; -----------------------------------------------------------------------------
I       = $70                   ; loop indices
J       = $71
M       = $60                   ; operand copy (zp)
MA      = $0660                 ; operand copy (abs)
IRQCNT  = $72
BRKCNT  = $73
TMP     = $74

        .org $FA00
reset:  sei
        cld
        ldx #$FF
        txs

; ---------------------------------------------------------------- loads and stores, all modes
        lda #$11
        sta $20
        ldx #$05
        sta $20,x
        ldy #$07
        stx $30
        stx $30,y
        sty $40
        sty $40,x
        sta $0634
        stx $0635
        sty $0636
        sta $0630,x
        sta $0630,y
        ldx #$F0
        lda #$22
        sta $20,x               ; zero page wrap: $10
        lda $20,x
        ldx $30
        ldy $40
        lda $20
        lda $0634
        ldx $0636
        ldy $0635
        ldy #$10
        lda $0627,y
        ldx $0627,y
        ldx #$03
        ldy $0633,x
        lda $0633,x
        ldy #$08
        ldx $28,y
        ldy $40,x
        lda #$34                ; pointer $50 -> $0634
        sta $50
        lda #$06
        sta $51
        ldx #$04
        lda #$77
        sta ($4C,x)
        lda #0
        lda ($4C,x)
        ldy #$03
        sta ($50),y
        lda ($50),y
        lda #$F8                ; pointer $52 -> $06F8, + Y crosses the page
        sta $52
        lda #$06
        sta $53
        ldy #$10
        lda #$5C
        sta ($52),y
        lda #0
        lda ($52),y
        ldx #$F8
        sta $0610,x             ; abs,X across the page
        lda $0610,x
        ldx #$54
        lda ($FE,x)             ; ($FE + $54) & $FF = $52
        lda #$06
        sta $FF
        ldy #$10
        lda ($FF),y             ; pointer high byte from $00 (= the I/O port DDR)
        ; immediate forms
        lda #$F3
        ora #$0C
        and #$F0
        eor #$FF
        clc
        adc #$7F
        sec
        sbc #$80
        cmp #$80
        ldx #$80
        cpx #$10
        ldy #$00
        cpy #$00
        cpy #$01

; ---------------------------------------------------------------- ALU: every pair of 16 values
        lda #0
        sta I
alu1:   lda #0
        sta J
alu2:   ldx I
        ldy J
        lda vals,y
        sta M
        sta MA
        sta M,x                 ; zp,X copy
        sta MA,x                ; abs,X copy
        lda vals,x
        clc
        adc vals,y
        lda vals,x
        sec
        adc M
        lda vals,x
        clc
        adc MA
        lda vals,x
        sec
        sbc vals,y
        lda vals,x
        clc
        sbc M
        lda vals,x
        sec
        sbc MA,x
        lda vals,x
        and vals,y
        lda vals,x
        ora M
        lda vals,x
        eor MA
        lda vals,x
        and M,x
        lda vals,x
        ora MA,x
        lda vals,x
        eor M,x
        lda vals,x
        adc M,x
        lda vals,x
        sbc M,x
        lda vals,x
        cmp vals,y
        lda vals,x
        cmp M
        lda vals,x
        cmp MA
        lda vals,x
        cmp M,x
        lda vals,x
        cmp MA,x
        lda vals,x
        bit M
        lda vals,x
        bit MA
        lda vals,x
        tax
        cpx M
        cpx MA
        tay
        cpy M
        cpy MA
        inc J
        lda J
        cmp #16
        beq alu4
        jmp alu2
alu4:   inc I
        lda I
        cmp #16
        beq alu3
        jmp alu1
alu3:

; ---------------------------------------------------------------- decimal mode, valid BCD pairs
        sed
        lda #0
        sta I
dec1:   lda #0
        sta J
dec2:   ldx I
        ldy J
        lda bcds,y
        sta M
        lda bcds,x
        clc
        adc M
        lda bcds,x
        sec
        adc M
        lda bcds,x
        sec
        sbc M
        lda bcds,x
        clc
        sbc M
        inc J
        lda J
        cmp #12
        bne dec2
        inc I
        lda I
        cmp #12
        bne dec1
        cld

; ---------------------------------------------------------------- shifts, rotates, INC, DEC
        ldx #0
sh1:    lda vals,x
        clc
        asl a
        lda vals,x
        sec
        rol a
        lda vals,x
        clc
        rol a
        lda vals,x
        sec
        lsr a
        lda vals,x
        sec
        ror a
        lda vals,x
        clc
        ror a
        lda vals,x
        sta M
        sta MA
        sta M,x
        sta MA,x
        sec
        asl M
        rol M
        ror M
        lsr M
        clc
        asl MA
        rol MA
        ror MA
        lsr MA
        sec
        asl M,x
        rol M,x
        ror M,x
        lsr M,x
        clc
        asl MA,x
        rol MA,x
        ror MA,x
        lsr MA,x
        inc M
        dec M
        dec M
        inc MA
        dec MA
        dec MA
        inc M,x
        dec M,x
        inc MA,x
        inc MA,x
        dec MA,x
        lda M
        lda MA
        lda M,x
        lda MA,x
        inx
        cpx #16
        beq sh2
        jmp sh1
sh2:

; ---------------------------------------------------------------- branches
        lda #$80
        bmi br1
        nop
br1:    bpl br1                 ; not taken
        lda #$00
        bne br1                 ; not taken
        beq br2
        nop
br2:    sec
        bcc br2                 ; not taken
        bcs br3
        nop
br3:    clc
        bcs br3                 ; not taken
        bcc br4
        nop
br4:    lda #$40
        sta M
        bit M                   ; V = 1
        bvc br4                 ; not taken
        bvs br5
        nop
br5:    clv
        bvs br5                 ; not taken
        bvc br6
        nop
br6:    ldx #3
br7:    dex
        bne br7                 ; taken backwards

; ---------------------------------------------------------------- transfers and stack
        lda #$81
        tax
        tay
        lda #0
        txa
        lda #0
        tya
        ldx #0
        tsx
        txa
        ldx #$C0
        txs
        tsx
        ldx #$FF
        txs
        iny
        dey
        dey
        inx
        dex
        dex
        lda #$C3
        pha
        lda #0
        pla
        lda #$FF
        pha
        plp                     ; all flags set (D too)
        php
        pla
        lda #$00
        pha
        plp
        php
        pla
        lda #$C3
        pha
        plp
        cld
        sei
        clv
        sed
        cld
        cli
        sei

; ---------------------------------------------------------------- JSR, RTS, JMP
        jsr sub1
        jmp jmp1
        nop
jmp1:   lda #<jmp2              ; JMP ($06FF): low byte at $06FF, high byte at $0600 (page wrap)
        sta $06FF
        lda #>jmp2
        sta $0600
        lda #$EE
        sta $0700
        jmp ($06FF)
        nop
jmp2:   lda #<jmp3
        sta $0680
        lda #>jmp3
        sta $0681
        jmp ($0680)
        nop
jmp3:

; ---------------------------------------------------------------- BRK and IRQ
        lda #0
        sta IRQCNT
        sta BRKCNT
        brk
        .byte $EA
        lda BRKCNT
        lda #$FF
        sta $00                 ; port all outputs
        lda #$5A
        sta $01                 ; IRQ line active, I = 1: not taken
        nop
        nop
        cli                     ; taken before the next instruction
        nop
        lda IRQCNT
        lda #$5A
        sta $01                 ; taken at once (I = 0)
        nop
        sei
        lda IRQCNT

; ---------------------------------------------------------------- 6510 I/O port
        lda #$F0
        sta $00
        lda #$A5
        sta $01
        lda $01                 ; ($F0 & $A5) | ($0F & $3C) = $AC
        lda $00
        lda #$00
        sta $00
        lda $01                 ; all inputs: $3C
        inc $01                 ; RMW on the port

; ---------------------------------------------------------------- APB window $D000-$DFFF
        ldx #0
apb1:   txa
        eor #$5A
        sta $D000,x
        inx
        bne apb1
        clc
        lda #0
apb2:   adc $D000,x
        inx
        bne apb2
        inc $D010
        asl $D011
        lsr $D012
        rol $D013
        ror $D014
        dec $D015
        lda $D010
        ldx $D011
        ldy $D012
        lda #$F0
        sta $54
        lda #$D7
        sta $55
        ldy #$20
        lda #$99
        sta ($54),y             ; $D810
        lda #0
        lda ($54),y
        lda $D3FF
        sta $DC00
        bit $D012
        cmp $D013
        ; unmapped space reads $FF
        lda #0
        sta $8000
        lda $8000
        ldx $E100
        lda #$12
        sta $0800               ; unmapped: ignored
        lda $0800

done:   jmp done

; ---------------------------------------------------------------- subroutines, interrupt
sub1:   ldx #$11
        jsr sub2
        inx
        rts
sub2:   ldy #$22
        tsx
        rts

irq:    pha
        txa
        pha
        tsx
        lda $0103,x             ; pushed P
        and #$10
        bne isbrk
        lda #0
        sta $01                 ; release the IRQ line
        inc IRQCNT
        jmp irqx
isbrk:  inc BRKCNT
irqx:   pla
        tax
        pla
        rti

vals:   .byte $00, $01, $02, $7F, $80, $81, $FE, $FF, $40, $3F, $C0, $55, $AA, $0F, $F0, $99
bcds:   .byte $00, $01, $09, $10, $19, $25, $49, $50, $58, $79, $90, $99

        .org $FFFA
        .word irq, reset, irq

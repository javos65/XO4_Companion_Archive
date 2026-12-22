; -----------------------------------------------------------------------------
; fw6510.asm - cpu6510 firmware 1.1 for the MKR XO4 Companion (VICII)
; 1.1: start-up screen (text mode, boot colours in CLUT3; text and font from RAM init files)
; Assemble: python -I ..\tools\asm6502.py fw6510.asm -o fw6510.mem -l fw6510.lst
;
; Same job as the RISC-V firmware 2.4 (passive): at start-up release the MKR reset, set CPU ready,
; check the VIC and print the status on the UART (115200 8N1). The MKR controls the VIC alone.
;
; UART console (test functions, only on request):
;   r = MKR reset pulse, b = MKR bootloader, h = hold/release MKR reset, s = status, ? = help
;   w AAAA DD = write bus byte, q AAAA = read bus byte (hex, $D000-$DFFF only)
; The display test keys of firmware 2.4 are not in this version (code space; any VIC register can
; still be set with w, e.g. w D011 38 = graphics mode). p k d m a also need the whole VIC bus.
;
; Memory: zero page $02-$3F variables, stack $0100-$01FF, code from $FA00 (the 2 KB memory is
; visible at $0000-$07FF and at $F800-$FFFF, so $F800-$F9FF is the zero page and the stack).
; -----------------------------------------------------------------------------

; ---------------------------------------------------------------- uart6526 ($E000)
U_TALO    = $E004
U_TAHI    = $E005
U_SDR     = $E00C
U_ICR     = $E00D
U_CRA     = $E00E
UART_DIV  = 234                 ; 27 MHz / 115200

; ---------------------------------------------------------------- VIC bus ($D000-$DFFF)
R_CR1     = $D011
R_CR2     = $D016
R_EC      = $D020
R_B0C     = $D021
R_CLUTSEL = $D037
CLUT3     = $D4C0
R_CR3     = $D02F
R_FRAME   = $D030
R_VER     = $D03F
S_ID0     = $D080               ; 'X'
S_ID3     = $D083               ; 'C'
S_VERSION = $D084
S_CAPS    = $D085
S_STATUS  = $D088
S_ERR     = $D092
S_LED     = $D09C
S_DIP     = $D09D
S_CPU_CTRL = $D0A0
S_MKR_RST = $D0A1
S_CNT_WR  = $D0A4
S_CNT_RD  = $D0A8
S_CNT_TR  = $D0AC

; ---------------------------------------------------------------- zero page
FRAMES    = $02                 ; 4 bytes
LASTF     = $06
HOLD      = $07
PTR       = $0A                 ; 2 bytes
ADDR      = $0C                 ; 2 bytes
VAL       = $0E                 ; 2 bytes
CNT       = $10
TMP       = $11
BUF       = $12                 ; 4 bytes, number to print
DIGS      = $16                 ; 10 bytes, decimal digits

        .org $FA00

; ---------------------------------------------------------------- start
reset:  sei
        cld
        ldx #$FF
        txs
        lda #0
        ldx #$02
clrzp:  sta $00,x
        inx
        cpx #$40
        bne clrzp
        lda #<UART_DIV
        sta U_TALO
        lda #>UART_DIV
        sta U_TAHI
        ; boot screen (1.1): the font, screen and colour RAMs are loaded by init files
        ; (custom_IP\vic\tools\boot_screen.py); here: boot colours in CLUT3 and text mode on
        lda #1
        sta S_MKR_RST           ; take control of the MKR reset (stops the 500 ms auto release)
        ldx #0
bscr1:  lda bootclut,x
        sta CLUT3+4*8,x         ; entries 8-11: R, G, B, unused
        inx
        cpx #16
        bne bscr1
        lda #$08                ; CSEL: 40 columns
        sta R_CR2
        lda #$1B                ; DEN, RSEL (25 rows), YSCROLL 3: text mode on
        sta R_CR1
        lda #9                  ; border dark olive brown
        sta R_EC
        lda #10                 ; background ochre
        sta R_B0C
        lda #$3C                ; text and border colours from CLUT3, graphics CLUT0
        sta R_CLUTSEL
        ldx #<t_banner
        ldy #>t_banner
        jsr puts
        ; show the boot screen for 0.5 s (30 frames), then release the MKR
        ldx #30
bwait:  lda R_FRAME
bwait1: cmp R_FRAME
        beq bwait1
        dex
        bne bwait
        lda #0
        sta S_MKR_RST
        lda #1
        sta S_CPU_CTRL
        lda S_ID0
        cmp #'X'
        bne novic
        lda S_ID3
        cmp #'C'
        bne novic
        ldx #<t_found
        ldy #>t_found
        jsr puts
        lda S_VERSION
        jsr puthex
        ldx #<t_caps
        ldy #>t_caps
        jsr puts
        lda S_CAPS
        jsr puthex
        ldx #<t_vicver
        ldy #>t_vicver
        jsr puts
        lda R_VER
        jsr puthex
        jsr newline
        jmp start2
novic:  ldx #<t_novic
        ldy #>t_novic
        jsr puts
start2: lda #1
        sta S_LED
        lda R_FRAME
        sta LASTF
        jsr status
        jsr help

main:   jsr tick
        jsr getc
        bcc main
        jsr dispatch
        jmp main

; ---------------------------------------------------------------- frame counter
tick:   lda R_FRAME
        tax
        sec
        sbc LASTF
        stx LASTF
        clc
        adc FRAMES
        sta FRAMES
        bcc tick1
        inc FRAMES+1
        bne tick1
        inc FRAMES+2
        bne tick1
        inc FRAMES+3
tick1:  rts

; ---------------------------------------------------------------- command dispatch
dispatch:
        ldx #0
disp1:  ldy cmds,x
        beq disp9               ; end of table: unknown key
        cmp cmds,x
        beq disp2
        inx
        inx
        inx
        bne disp1
disp2:  lda cmds+1,x
        sta PTR
        lda cmds+2,x
        sta PTR+1
        jmp (PTR)               ; the handler returns with rts to main
disp9:  rts

cmds:   .byte 'r'
        .word c_r
        .byte 'b'
        .word c_b
        .byte 'h'
        .word c_h
        .byte 's'
        .word status
        .byte '?'
        .word help
        .byte 'w'
        .word c_w
        .byte 'q'
        .word c_q
        .byte 0

; ---------------------------------------------------------------- MKR reset
c_r:    ldx #<t_pulse
        ldy #>t_pulse
        jsr puts
        lda #$02
        ora HOLD
        sta S_MKR_RST
        rts
c_b:    ldx #<t_boot
        ldy #>t_boot
        jsr puts
        lda #$04
        ora HOLD
        sta S_MKR_RST
        rts
c_h:    lda HOLD
        eor #1
        sta HOLD
        sta S_MKR_RST
        bne c_h1
        ldx #<t_released
        ldy #>t_released
        jsr puts
        jmp newline
c_h1:   ldx #<t_held
        ldy #>t_held
        jsr puts
        lda S_MKR_RST
        and #$04
        beq c_h2
        ldx #<t_bypass
        ldy #>t_bypass
        jsr puts
c_h2:   jmp newline

; ---------------------------------------------------------------- bus write / read
c_w:    lda #'w'
        jsr putc
        lda #' '
        jsr putc
        ldx #4
        jsr gethex
        bcs c_w9
        lda VAL
        sta ADDR
        lda VAL+1
        sta ADDR+1
        lda #' '
        jsr putc
        ldx #2
        jsr gethex
        bcs c_w9
        jsr range
        bcs c_w9
        ldy #0
        lda VAL
        sta (ADDR),y
        jmp newline
c_w9:   rts

c_q:    lda #'q'
        jsr putc
        lda #' '
        jsr putc
        ldx #4
        jsr gethex
        bcs c_q9
        lda VAL
        sta ADDR
        lda VAL+1
        sta ADDR+1
        jsr range
        bcs c_q9
        ldx #<t_eq
        ldy #>t_eq
        jsr puts
        ldy #0
        lda (ADDR),y
        jsr puthex
        jmp newline
c_q9:   rts

; C = 0 when ADDR is in $D000-$DFFF, else print a note and C = 1
range:  lda ADDR+1
        and #$F0
        cmp #$D0
        bne range1
        clc
        rts
range1: ldx #<t_range
        ldy #>t_range
        jsr puts
        sec
        rts

; ---------------------------------------------------------------- status
status: ldx #<t_frames
        ldy #>t_frames
        jsr puts
        ldx #3
stat1:  lda FRAMES,x
        sta BUF,x
        dex
        bpl stat1
        jsr putdec
        ldx #<t_status
        ldy #>t_status
        jsr puts
        lda S_STATUS
        jsr puthex
        ldx #<t_err
        ldy #>t_err
        jsr puts
        lda S_ERR
        jsr puthex
        ldx #<t_led
        ldy #>t_led
        jsr puts
        lda S_LED
        and #$0F
        jsr putnib
        ldx #<t_spiwr
        ldy #>t_spiwr
        jsr puts
        ldx #<S_CNT_WR
        jsr cnt32
        ldx #<t_rd
        ldy #>t_rd
        jsr puts
        ldx #<S_CNT_RD
        jsr cnt32
        ldx #<t_trans
        ldy #>t_trans
        jsr puts
        ldx #<S_CNT_TR
        jsr cnt32
        ldx #<t_mkrrst
        ldy #>t_mkrrst
        jsr puts
        lda S_MKR_RST
        sta TMP
        and #$10
        beq stat2
        ldx #<t_asserted
        ldy #>t_asserted
        jmp stat5
stat2:  lda TMP
        and #$04
        beq stat3
        ldx #<t_relbyp
        ldy #>t_relbyp
        jmp stat5
stat3:  lda TMP
        and #$02
        beq stat4
        ldx #<t_pbusy
        ldy #>t_pbusy
        jmp stat5
stat4:  ldx #<t_rel
        ldy #>t_rel
stat5:  jsr puts
        ldx #<t_hexo
        ldy #>t_hexo
        jsr puts
        lda TMP
        jsr puthex
        ldx #<t_dip1
        ldy #>t_dip1
        jsr puts
        lda S_DIP
        sta TMP
        and #1
        jsr onoff
        ldx #<t_dip2
        ldy #>t_dip2
        jsr puts
        lda TMP
        and #2
        jsr onoff
        jmp newline

; A = 0: print "ON" (switch closed), else "off"
onoff:  bne onoff1
        lda #'O'
        jsr putc
        lda #'N'
        jmp putc
onoff1: lda #'o'
        jsr putc
        lda #'f'
        jsr putc
        lda #'f'
        jmp putc

; read the 32-bit counter at $D0xx (X = low byte of its address) and print it in decimal
cnt32:  stx ADDR
        lda #$D0
        sta ADDR+1
        ldy #3
cnt1:   lda (ADDR),y
        sta BUF,y
        dey
        bpl cnt1
        jmp putdec

; ---------------------------------------------------------------- help
help:   ldx #<t_help
        ldy #>t_help
        jmp puts

; ---------------------------------------------------------------- UART
; putc: send A (A kept)
putc:   pha
putc1:  lda U_CRA               ; bit 0 START = 1 while the transmitter is busy
        lsr a
        bcs putc1
        pla
        sta U_SDR
        rts

; getc: C = 1 and A = byte when a byte was received, else C = 0
getc:   lda U_ICR               ; reading ICR clears the flags
        and #$08
        beq getc1
        lda U_SDR
        sec
        rts
getc1:  clc
        rts

newline:
        lda #13
        jsr putc
        lda #10
        jmp putc

; puts: zero-terminated string at X (low) / Y (high); "\n" (10) is sent as CR LF
puts:   stx PTR
        sty PTR+1
        ldy #0
puts1:  lda (PTR),y
        beq puts3
        cmp #10
        bne puts2
        lda #13
        jsr putc
        lda #10
puts2:  jsr putc
        iny
        bne puts1
        inc PTR+1
        jmp puts1
puts3:  rts

; puthex: A as two hex digits
puthex: pha
        lsr a
        lsr a
        lsr a
        lsr a
        jsr putnib
        pla
        and #$0F
putnib: tax
        lda hexd,x
        jmp putc

; putdec8: A in decimal
putdec8:
        sta BUF
        lda #0
        sta BUF+1
        sta BUF+2
        sta BUF+3
; putdec: the 32-bit number in BUF (destroyed) in decimal
putdec: ldy #0                  ; number of digits
pdec1:  lda #0                  ; BUF = BUF / 10, A = remainder
        ldx #32
pdec2:  asl BUF
        rol BUF+1
        rol BUF+2
        rol BUF+3
        rol a
        cmp #10
        bcc pdec3
        sbc #10
        inc BUF
pdec3:  dex
        bne pdec2
        sta DIGS,y
        iny
        lda BUF
        ora BUF+1
        ora BUF+2
        ora BUF+3
        bne pdec1
pdec4:  dey
        lda DIGS,y
        ora #'0'
        jsr putc
        cpy #0
        bne pdec4
        rts

; gethex: read X hex digits with echo (spaces skipped) into VAL; C = 1 on any other key
gethex: stx CNT
        lda #0
        sta VAL
        sta VAL+1
ghex1:  jsr getc
        bcc ghex1
        cmp #' '
        beq ghex1
        jsr hexval
        bcs ghex9
        sta TMP
        tax
        lda hexd,x
        jsr putc
        ldx #4
ghex2:  asl VAL
        rol VAL+1
        dex
        bne ghex2
        lda VAL
        ora TMP
        sta VAL
        dec CNT
        bne ghex1
        clc
        rts
ghex9:  ldx #<t_bad
        ldy #>t_bad
        jsr puts
        sec
        rts

; hexval: ASCII hex digit in A to 0-15, C = 1 when it is not a hex digit
hexval: cmp #'0'
        bcc hexv9
        cmp #'9'+1
        bcs hexv1
        sbc #'0'-1              ; C = 0 here: A - '0'
        clc
        rts
hexv1:  and #$DF                ; upper case
        cmp #'A'
        bcc hexv9
        cmp #'F'+1
        bcs hexv9
        sbc #'A'-11             ; C = 0 here: A - 'A' + 10
        clc
        rts
hexv9:  sec
        rts

nmi:
irq:    rti

; ---------------------------------------------------------------- texts
hexd:      .byte "0123456789ABCDEF"
; boot colours for CLUT3 entries 8-11 (R, G, B, unused): keep in step with boot_screen.py
bootclut:  .byte $B2, $88, $09, 0      ; 8  first text line
           .byte $4B, $3D, $11, 0      ; 9  border
           .byte $78, $5A, $00, 0      ; 10 screen background
           .byte $A5, $7F, $0B, 0      ; 11 second text line
t_banner:  .byte 10, "MKR XO4 Companion (VIC), 6510 firmware 1.1", 10, 0
t_found:   .byte "VIC found, version 0x", 0
t_caps:    .byte ", caps 0x", 0
t_vicver:  .byte ", VICVER 0x", 0
t_novic:   .byte "VIC NOT found", 10, 0
t_pulse:   .byte "MKR reset pulse", 10, 0
t_boot:    .byte "MKR bootloader", 10, 0
t_held:    .byte "MKR reset held", 0
t_released: .byte "MKR reset released", 0
t_bypass:  .byte " (DIP1 bypass)", 0
t_eq:      .byte " = ", 0
t_range:   .byte " ? ($D000-$DFFF only)", 10, 0
t_bad:     .byte " ?", 10, 0
t_frames:  .byte "frames ", 0
t_status:  .byte "  status 0x", 0
t_err:     .byte "  err 0x", 0
t_led:     .byte "  LED 0x", 0
t_spiwr:   .byte 10, "spi: wr ", 0
t_rd:      .byte "  rd ", 0
t_trans:   .byte "  trans ", 0
t_mkrrst:  .byte 10, "mkr reset: ", 0
t_asserted: .byte "ASSERTED", 0
t_relbyp:  .byte "released (DIP1 bypass)", 0
t_pbusy:   .byte "pulse busy", 0
t_rel:     .byte "released", 0
t_hexo:    .byte " (0x", 0
t_dip1:    .byte ")  DIP1 ", 0
t_dip2:    .byte "  DIP2 ", 0
t_help:    .byte "keys: r b h MKR reset/boot/hold, s status, w AAAA DD write, q AAAA read", 10, 0

; ---------------------------------------------------------------- vectors
        .org $FFFA
        .word nmi, reset, irq

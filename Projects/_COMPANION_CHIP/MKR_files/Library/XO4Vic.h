// XO4Vic.h - Arduino MKR1000 driver for the VIC video controller in the MachXO4 Companion chip
// (step 2: VIC-II style controller with 4-bit colour, DVI 640 x 480).
//
// Wiring (MKR header -> XO4 board): D8 MOSI, D9 SCK, D10 MISO (SERCOM1, the default SPI),
// D4 chip select (active low), D5 IRQ from the XO4 (active low).
//
// SPI mode 0, MSB first, 12 MHz. Every data byte is one access on the VIC bus (SPI DMA):
//   0x02 WR8   A8, D0, D1 ...              bus address 0xD000 + A8 (VIC and system registers)
//   0x03 RD8   A8, dummy, D0, D1 ...
//   0x0A WR16  AH, AL, D0, D1 ...          any bus address, auto increment
//   0x0B RD16  AH, AL, dummy, D0, D1 ...
//   0x05 STAT  dummy                       status byte
// The XO4 returns the status byte on MISO during every byte that carries no read data.
//
// Bus map (doc/VIC_Plan.md section 4):
//   0x0000 bitmap (32,000 B)   0x8000 screen RAM (40 x 25)   0x8800 font (128 x 16 B)
//   0x9000 sprites (8 x 256 B) 0xD000 VIC registers          0xD080 system registers
//   0xD400 CLUT0 / 0xD440 CLUT1 / 0xD480 CLUT2 / 0xD4C0 CLUT3 (R, G, B, -)   0xD800 colour RAM
//
// Text layer: the driver keeps a copy of the screen and colour RAM, so printing, scrolling and the
// cursor need no reads over SPI. Colour byte: [3:0] foreground, [7:4] cell background (used when
// cell background mode is on). Screen code bit 7 shows the character in reverse video.
#pragma once
#include <Arduino.h>
#include <SPI.h>

namespace vic {
// SPI opcodes
const uint8_t OP_WR8 = 0x02, OP_RD8 = 0x03, OP_WR16 = 0x0A, OP_RD16 = 0x0B, OP_STAT = 0x05;
// bus addresses
const uint16_t BITMAP = 0x0000, SCREEN = 0x8000, FONT = 0x8800, SPRITES = 0x9000,
               REGS = 0xD000, CLUT0 = 0xD400, CLUT1 = 0xD440, CLUT2 = 0xD480, CLUT3 = 0xD4C0,
               COLRAM = 0xD800;
// VIC registers (8-bit register number = $D000 + n)
const uint8_t R_MSIGX = 0x10, R_CR1 = 0x11, R_RASTER = 0x12, R_MXE = 0x15, R_CR2 = 0x16,
              R_IRQ = 0x19, R_IRQEN = 0x1A, R_MXMM = 0x1E, R_MXMD = 0x1F, R_EC = 0x20, R_B0C = 0x21,
              R_B1C = 0x22, R_CR3 = 0x2F, R_FRAME = 0x30, R_VICVER = 0x3F,
              // scrolling (VIC version 0x05): screen offsets (wrap at 320 x 200, 640 x 400 in hires)
              R_OFFSETXL = 0x31, R_OFFSETXH = 0x32, R_OFFSETYL = 0x33, R_OFFSETYH = 0x34,
              R_AUTOSCROLLX = 0x35, R_AUTOSCROLLY = 0x36,
              // VIC version 0x06: CLUT per layer and per sprite, sprites relative to the scroll
              R_CLUTSEL = 0x37, R_SPRCLUTA = 0x38, R_SPRCLUTB = 0x39, R_SPRREL = 0x3A;
// CLUTSEL layers (2 bits each): graphics [1:0], text [3:2], border [5:4]
enum Layer : uint8_t { L_GRAPHICS = 0, L_TEXT = 2, L_BORDER = 4 };
// AUTOSCROLLX / AUTOSCROLLY: [3] direction (AUTO_NEG = offset counts down), [2:0] speed:
// 0 off, 1 = 1 pixel every 8 frames, 2 = every 4, 3 = every 2, 4 = 1 pixel per frame, 5 = 2, 6 = 4, 7 = 8
const uint8_t AUTO_NEG = 0x08;
// CAPS bits
const uint8_t CAPS_SCROLL = 0x10, CAPS_CLUT4 = 0x20, CAPS_SPRREL = 0x40, CAPS_TEXTFIX = 0x80;
// system registers
const uint8_t S_ID = 0x80, S_VERSION = 0x84, S_CAPS = 0x85, S_STATUS = 0x88, S_ERR = 0x92, S_LED = 0x9C,
              S_DIP = 0x9D;
// CR1 ($D011) bits
const uint8_t CR1_BMM = 0x20, CR1_DEN = 0x10, CR1_RSEL = 0x08;
// CR2 ($D016) bits: CSEL = 40 columns (0 = 38 columns, border covers column 0 and 39)
const uint8_t CR2_CSEL = 0x08;
// CR3 ($D02F) bits
const uint8_t CR3_CLUT_SWAP = 0x01, CR3_OVERLAY = 0x02, CR3_FONT10 = 0x04, CR3_CELLBG = 0x08, CR3_HIRES = 0x10,
              CR3_TEXTFIX = 0x20;   // VIC 0x26: text layer fixed, not moved by OFFSET / fine scroll
// status byte
const uint8_t ST_VIC_IRQ = 0x10, ST_CPU_READY = 0x20, ST_VBLANK = 0x40, ST_ERR = 0x80;
// VIC-II colours
enum Colour : uint8_t { BLACK, WHITE, RED, CYAN, PURPLE, GREEN, BLUE, YELLOW, ORANGE, BROWN,
                        LIGHT_RED, DARK_GREY, GREY, LIGHT_GREEN, LIGHT_BLUE, LIGHT_GREY };
const uint8_t COLS = 40, ROWS = 25;
}

class XO4Vic : public Print {
public:
    enum Mode : uint8_t { TEXT, BITMAP, HIRES };

    XO4Vic(uint8_t csPin = 4, uint8_t irqPin = 5, uint32_t spiHz = 12000000UL);

    // Starts SPI and checks the ID "XO4C" and the text-mode capability. Returns true when found.
    bool     begin();

    // ---------------------------------------------------------------- low level (SPI DMA)
    uint8_t  status();                                       // status byte (opcode 0x05)
    void     writeReg(uint8_t reg, uint8_t v);               // $D000 + reg (0x80.. = system registers)
    uint8_t  readReg(uint8_t reg);
    void     writeMem(uint16_t addr, const uint8_t *buf, size_t n);
    void     readMem(uint16_t addr, uint8_t *buf, size_t n);
    void     fillMem(uint16_t addr, uint8_t value, size_t n);
    void     write8(uint16_t addr, uint8_t v)                { writeMem(addr, &v, 1); }
    uint8_t  read8(uint16_t addr)                            { uint8_t v; readMem(addr, &v, 1); return v; }

    // ---------------------------------------------------------------- information
    uint8_t  version()    { return readReg(vic::S_VERSION); }
    uint8_t  caps()       { return readReg(vic::S_CAPS); }
    uint8_t  vicVersion() { return readReg(vic::R_VICVER); }
    uint8_t  frame()      { return readReg(vic::R_FRAME); }
    bool     waitVBlank(uint32_t timeoutMs = 40);            // waits for the start of the next vertical blank

    // ---------------------------------------------------------------- display control
    void     setMode(Mode m);                                // also: fine scroll 0 / 3, offsets 0, auto-scroll off
    Mode     mode() const { return _mode; }
    void     setBorder(uint8_t c)       { writeReg(vic::R_EC, c & 15); }
    void     setBackground(uint8_t c)   { writeReg(vic::R_B0C, c & 15); }
    void     setDisplay(bool on);                            // DEN: off shows the border colour everywhere
    void     setFont10(bool on);                             // 10-line font, 40 x 20 cells
    void     setCellBackground(bool on);                     // background per cell from colour RAM [7:4]
    void     setOverlay(bool on);                            // text over the bitmap
    void     setClutSwap(bool on);
    void     setTextFixed(bool on);                          // text layer ignores the scroll (VIC 0x26)
    bool     font10() const { return _cr3 & vic::CR3_FONT10; }
    bool     cellBackground() const { return _cr3 & vic::CR3_CELLBG; }
    bool     overlay() const { return _cr3 & vic::CR3_OVERLAY; }
    bool     clutSwap() const { return _cr3 & vic::CR3_CLUT_SWAP; }
    bool     textFixed() const { return _cr3 & vic::CR3_TEXTFIX; }
    void     setPalette(uint8_t table, uint8_t index, uint32_t rgb);   // table 0-3, rgb = 0xRRGGBB
    // CLUT per layer (CLUTSEL) and per sprite (SPRCLUTA/B). CR3 bit 0 (clut swap) inverts bit 0 of
    // every table number. Reset: graphics, text and border on CLUT0, sprites on CLUT1.
    void     setLayerClut(vic::Layer l, uint8_t table) {
        writeReg(vic::R_CLUTSEL, (readReg(vic::R_CLUTSEL) & ~(3 << l)) | ((table & 3) << l));
    }
    void     setSpriteClut(uint8_t sprite, uint8_t table) {
        uint8_t r = (sprite & 4) ? vic::R_SPRCLUTB : vic::R_SPRCLUTA, sh = 2 * (sprite & 3);
        writeReg(r, (readReg(r) & ~(3 << sh)) | ((table & 3) << sh));
    }
    // SPRREL: sprites with their bit set have picture coordinates and move with the scroll
    void     setSpriteRelative(uint8_t mask)  { writeReg(vic::R_SPRREL, mask); }
    void     enableSprites(uint8_t mask)  { writeReg(vic::R_MXE, mask); }

    // ---------------------------------------------------------------- scrolling
    // OFFSETX / OFFSETY: the bitmap / text position shown at the top-left of the window; the
    // picture wraps at the edges. Taken over by the VIC once per frame, after the window.
    void     setOffset(uint16_t x, uint16_t y) {
        uint8_t b[4] = { (uint8_t)x, (uint8_t)(x >> 8), (uint8_t)y, (uint8_t)(y >> 8) };
        writeMem(vic::REGS + vic::R_OFFSETXL, b, 4);
    }
    uint16_t offsetX() { uint8_t b[2]; readMem(vic::REGS + vic::R_OFFSETXL, b, 2); return b[0] | (b[1] << 8); }
    uint16_t offsetY() { uint8_t b[2]; readMem(vic::REGS + vic::R_OFFSETYL, b, 2); return b[0] | (b[1] << 8); }
    void     setAutoScrollX(uint8_t v)  { writeReg(vic::R_AUTOSCROLLX, v & 15); }
    void     setAutoScrollY(uint8_t v)  { writeReg(vic::R_AUTOSCROLLY, v & 15); }
    // VIC-II fine scroll: XSCROLL ($D016 [2:0], 0 = no shift) and YSCROLL ($D011 [2:0], 3 = no shift)
    void     setFineScroll(uint8_t x, uint8_t y) {
        writeReg(vic::R_CR2, (readReg(vic::R_CR2) & 0x38) | (x & 7));
        writeReg(vic::R_CR1, (readReg(vic::R_CR1) & 0x78) | (y & 7));
    }
    void     loadPalette(uint8_t table, const uint32_t rgb[16]);        // all 16 entries of CLUT0-CLUT3
    void     defineChar(uint8_t code, const uint8_t rows[8]);           // 8 rows, bit 7 = left pixel
    void     loadFont(const uint8_t font[128][8]);                      // all 128 characters in one transfer

    // ---------------------------------------------------------------- sprites
    // 8 sprites of 24 x 21 pixels, 4 bits per pixel (0 = transparent; colours from the sprite's CLUT,
    // CLUT1 after reset, see setSpriteClut), sprite n at 0x9000 + n x 256 (21 lines x 12 bytes).
    // VIC-II coordinates: X 24 = left edge of the 320 x 200 window, Y 51 = its top line; X has 9 bits
    // (bit 8 in $D010). With setSpriteRelative the position is in picture coordinates.
    void     loadSprite(uint8_t n, const uint8_t data[252]) { writeMem(vic::SPRITES + 256 * (n & 7), data, 252); }
    void     setSpritePos(uint8_t n, int x, int y);
    void     resetSprites() { enableSprites(0); _msx = 0; writeReg(vic::R_MSIGX, 0); writeReg(0x1B, 0); writeReg(0x1C, 0); }
    void     setSpriteExpand(uint8_t xmask, uint8_t ymask)  { writeReg(0x1D, xmask); writeReg(0x17, ymask); }

    // ---------------------------------------------------------------- bitmap 320 x 200 x 4 bit (mode 1)
    // 2 pixels per byte, high nibble = left pixel, 160 bytes per line at 0x0000. Value 0 shows the
    // background colour $D021, values 1-15 the CLUT entry. All drawing is clipped to the screen.
    void     bmClear()                                       { fillMem(vic::BITMAP, 0x00, 32000); }
    void     bmPlot(int x, int y, uint8_t c);
    void     bmHLine(int x0, int x1, int y, uint8_t c);
    void     bmLine(int x0, int y0, int x1, int y1, uint8_t c);
    void     bmRect(int x, int y, int w, int h, uint8_t c);
    void     bmFillRect(int x, int y, int w, int h, uint8_t c);
    void     bmFillTriangle(int x0, int y0, int x1, int y1, int x2, int y2, uint8_t c);
    void     bmWriteRows(int x, int y, int w, int h, const uint8_t *data);   // packed rows, x and w even

    // ---------------------------------------------------------------- text layer
    uint8_t  rows() const { return font10() ? 20 : 25; }    // visible rows
    void     clear(uint8_t fg, uint8_t bg = 0);              // spaces in the given colours
    void     putChar(uint8_t x, uint8_t y, uint8_t code, uint8_t colour);   // colour = (bg << 4) | fg
    void     printAt(uint8_t x, uint8_t y, const char *s, uint8_t colour, bool reverse = false);
    void     fillRect(uint8_t x, uint8_t y, uint8_t w, uint8_t h, uint8_t code, uint8_t colour);
    void     colourRect(uint8_t x, uint8_t y, uint8_t w, uint8_t h, uint8_t colour);
    uint8_t  charAt(uint8_t x, uint8_t y) const { return _scr[y * vic::COLS + x]; }
    uint8_t  colourAt(uint8_t x, uint8_t y) const { return _col[y * vic::COLS + x]; }
    void     scrollUp(uint8_t top = 0);                      // rows top+1.. move up one row, last row blank
    void     redraw();                                       // writes the whole copy to the XO4

    // terminal: Print::print / println write at the cursor, with wrap and scroll
    void     setCursor(uint8_t x, uint8_t y);
    uint8_t  cursorX() const { return _cx; }
    uint8_t  cursorY() const { return _cy; }
    void     setTextColour(uint8_t fg, uint8_t bg = 0) { _tcol = (uint8_t)((bg << 4) | (fg & 15)); }
    uint8_t  textColour() const { return _tcol; }
    void     setReverse(bool on) { _rev = on; }
    bool     reverse() const { return _rev; }
    void     setScrollTop(uint8_t row) { _top = row; }      // rows above it do not scroll (title bar)
    void     setScrollBottom(uint8_t row) { _bot = row; }   // last row of the text area (rows below stay)
    uint8_t  lastRow() const { return _bot < rows() - 1 ? _bot : rows() - 1; }
    void     showCursor(bool on);                            // cursor = reverse video of the cell
    void     blinkCursor();                                  // call often; toggles every 400 ms
    void     backspace();
    size_t   write(uint8_t c) override;                      // Print interface
    using Print::write;

private:
    void     xferBegin(uint8_t op);
    void     xferEnd();
    void     setCr3Bit(uint8_t bit, bool on);
    void     cursorCell(bool inverted);
    void     newline();

    uint8_t  _cs, _irq;
    SPISettings _set;
    Mode     _mode = TEXT;
    uint8_t  _cr3 = 0;
    uint8_t  _scr[vic::COLS * vic::ROWS];
    uint8_t  _col[vic::COLS * vic::ROWS];
    uint8_t  _msx = 0;                                       // copy of $D010 (sprite X bit 8)
    uint8_t  _cx = 0, _cy = 0, _top = 0, _bot = 24;
    uint8_t  _tcol = vic::LIGHT_BLUE;
    bool     _rev = false;
    bool     _curOn = false, _curShown = false;
    uint32_t _curT = 0;
};

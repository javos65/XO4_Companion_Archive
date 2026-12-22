// XO4Vic.cpp - see XO4Vic.h
#include "XO4Vic.h"

using namespace vic;

// Data phase of a transaction. On the MKR1000 the bytes go straight through the SERCOM1 data
// register: SPI.transfer() is a function call per byte, which costs more than the byte itself.
#if defined(ARDUINO_SAMD_MKR1000)
static inline uint8_t xfer(uint8_t b)
{
    SERCOM1->SPI.DATA.reg = b;
    while (!SERCOM1->SPI.INTFLAG.bit.RXC) {}
    return (uint8_t)SERCOM1->SPI.DATA.reg;
}
#else
static inline uint8_t xfer(uint8_t b) { return SPI.transfer(b); }
#endif

XO4Vic::XO4Vic(uint8_t csPin, uint8_t irqPin, uint32_t spiHz)
    : _cs(csPin), _irq(irqPin), _set(spiHz, MSBFIRST, SPI_MODE0) {}

// ==================================================================== low level

void XO4Vic::xferBegin(uint8_t op)
{
    SPI.beginTransaction(_set);
    digitalWrite(_cs, LOW);
    xfer(op);
}

void XO4Vic::xferEnd()
{
    // CS high time: the XO4 samples CS with a 3-stage synchroniser at 27 MHz (about 110 ns);
    // digitalWrite and the next beginTransaction take longer than that.
    digitalWrite(_cs, HIGH);
    SPI.endTransaction();
}

uint8_t XO4Vic::status()
{
    xferBegin(OP_STAT);
    uint8_t s = xfer(0x00);
    xferEnd();
    return s;
}

void XO4Vic::writeReg(uint8_t reg, uint8_t v)
{
    xferBegin(OP_WR8);
    xfer(reg);
    xfer(v);
    xferEnd();
}

uint8_t XO4Vic::readReg(uint8_t reg)
{
    xferBegin(OP_RD8);
    xfer(reg);
    xfer(0x00);                                   // dummy byte: the XO4 fetches the data
    uint8_t v = xfer(0x00);
    xferEnd();
    return v;
}

void XO4Vic::writeMem(uint16_t addr, const uint8_t *buf, size_t n)
{
    if (!n) return;
    xferBegin(OP_WR16);
    xfer(addr >> 8);
    xfer(addr & 0xFF);
    for (size_t i = 0; i < n; i++) xfer(buf[i]);
    xferEnd();
}

void XO4Vic::readMem(uint16_t addr, uint8_t *buf, size_t n)
{
    if (!n) return;
    xferBegin(OP_RD16);
    xfer(addr >> 8);
    xfer(addr & 0xFF);
    xfer(0x00);                                   // dummy byte
    for (size_t i = 0; i < n; i++) buf[i] = xfer(0x00);
    xferEnd();
}

void XO4Vic::fillMem(uint16_t addr, uint8_t value, size_t n)
{
    if (!n) return;
    xferBegin(OP_WR16);
    xfer(addr >> 8);
    xfer(addr & 0xFF);
    for (size_t i = 0; i < n; i++) xfer(value);
    xferEnd();
}

// ==================================================================== start-up and information

bool XO4Vic::begin()
{
    pinMode(_cs, OUTPUT);
    digitalWrite(_cs, HIGH);
    pinMode(_irq, INPUT_PULLUP);
    SPI.begin();

    uint8_t id[4];
    readMem(REGS + S_ID, id, 4);
    if (id[0] != 'X' || id[1] != 'O' || id[2] != '4' || id[3] != 'C') return false;
    if (!(caps() & 0x02)) return false;           // CAPS bit 1: text mode

    // take over the current state, so the copy of the text layer matches the screen
    _cr3 = readReg(R_CR3);
    uint8_t cr1 = readReg(R_CR1);
    _mode = !(cr1 & CR1_BMM) ? TEXT : (_cr3 & CR3_HIRES) ? HIRES : BITMAP;
    readMem(SCREEN, _scr, sizeof(_scr));
    readMem(COLRAM, _col, sizeof(_col));
    return true;
}

bool XO4Vic::waitVBlank(uint32_t timeoutMs)
{
    uint32_t t0 = millis();
    while (status() & ST_VBLANK)                  // inside a blank: wait for the display window
        if (millis() - t0 > timeoutMs) return false;
    while (!(status() & ST_VBLANK))               // then for the next blank
        if (millis() - t0 > timeoutMs) return false;
    return true;
}

// ==================================================================== display control

void XO4Vic::setMode(Mode m)
{
    _cr3 = readReg(R_CR3);
    if (m == HIRES) _cr3 |= CR3_HIRES; else _cr3 &= ~CR3_HIRES;
    writeReg(R_CR3, _cr3);
    writeReg(R_CR2, CR2_CSEL);                    // 40 columns, X scroll 0 (resets to 0 = 38 columns)
    if (caps() & CAPS_SCROLL) {                   // VIC 0x05+: offsets 0, auto-scroll off
        static const uint8_t z[6] = { 0, 0, 0, 0, 0, 0 };
        writeMem(REGS + R_OFFSETXL, z, 6);        // OFFSETXL/XH, OFFSETYL/YH, AUTOSCROLLX/Y
    }
    writeReg(R_CR1, (uint8_t)(CR1_DEN | CR1_RSEL | 0x03 | (m == TEXT ? 0 : CR1_BMM)));
    _mode = m;
}

void XO4Vic::setDisplay(bool on)
{
    uint8_t cr1 = readReg(R_CR1);
    writeReg(R_CR1, on ? (cr1 | CR1_DEN) : (cr1 & ~CR1_DEN));
}

void XO4Vic::setCr3Bit(uint8_t bit, bool on)
{
    _cr3 = readReg(R_CR3);                        // the RISC-V console may have changed it
    if (on) _cr3 |= bit; else _cr3 &= ~bit;
    writeReg(R_CR3, _cr3);
}

void XO4Vic::setFont10(bool on)
{
    showCursor(false);
    setCr3Bit(CR3_FONT10, on);
    if (_cy >= rows()) _cy = rows() - 1;
}

void XO4Vic::setCellBackground(bool on) { setCr3Bit(CR3_CELLBG, on); }
void XO4Vic::setOverlay(bool on)        { setCr3Bit(CR3_OVERLAY, on); }
void XO4Vic::setClutSwap(bool on)       { setCr3Bit(CR3_CLUT_SWAP, on); }
void XO4Vic::setTextFixed(bool on)      { setCr3Bit(CR3_TEXTFIX, on); }

void XO4Vic::setPalette(uint8_t table, uint8_t index, uint32_t rgb)
{
    uint8_t b[3] = { (uint8_t)(rgb >> 16), (uint8_t)(rgb >> 8), (uint8_t)rgb };
    writeMem(CLUT0 + 0x40 * (table & 3) + 4 * (index & 15), b, 3);
}

void XO4Vic::loadPalette(uint8_t table, const uint32_t rgb[16])
{
    xferBegin(OP_WR16);                           // 16 entries x (R, G, B, unused) = 64 bytes
    uint16_t a = CLUT0 + 0x40 * (table & 3);
    xfer(a >> 8);
    xfer(a & 0xFF);
    for (uint8_t i = 0; i < 16; i++) {
        xfer((uint8_t)(rgb[i] >> 16));
        xfer((uint8_t)(rgb[i] >> 8));
        xfer((uint8_t)rgb[i]);
        xfer(0x00);
    }
    xferEnd();
}

void XO4Vic::defineChar(uint8_t code, const uint8_t rows[8])
{
    writeMem(FONT + 16 * (code & 0x7F), rows, 8);
}

void XO4Vic::loadFont(const uint8_t font[128][8])
{
    xferBegin(OP_WR16);                           // 128 slots x 16 bytes: 8 rows, then 8 zero bytes
    xfer(FONT >> 8);                              // (rows 8 and 9 are shown with the 10-line font)
    xfer(FONT & 0xFF);
    for (uint8_t c = 0; c < 128; c++) {
        for (uint8_t r = 0; r < 8; r++) xfer(font[c][r]);
        for (uint8_t r = 0; r < 8; r++) xfer(0x00);
    }
    xferEnd();
}

// ==================================================================== bitmap 320 x 200 x 4 bit

static const int BM_W = 320, BM_H = 200, BM_BPL = 160;

void XO4Vic::bmPlot(int x, int y, uint8_t c)
{
    if (x < 0 || x >= BM_W || y < 0 || y >= BM_H) return;
    uint16_t a = BITMAP + y * BM_BPL + (x >> 1);
    uint8_t b = read8(a);
    b = (x & 1) ? (uint8_t)((b & 0xF0) | (c & 15)) : (uint8_t)((b & 0x0F) | (c << 4));
    write8(a, b);
}

void XO4Vic::bmHLine(int x0, int x1, int y, uint8_t c)
{
    if (x0 > x1) { int t = x0; x0 = x1; x1 = t; }
    if (y < 0 || y >= BM_H || x1 < 0 || x0 >= BM_W) return;
    if (x0 < 0) x0 = 0;
    if (x1 >= BM_W) x1 = BM_W - 1;
    c &= 15;
    if (x0 & 1) { bmPlot(x0, y, c); x0++; }            // odd start: right nibble only
    if (x0 > x1) return;
    if (!(x1 & 1)) { bmPlot(x1, y, c); x1--; }         // even end: left nibble only
    if (x0 > x1) return;
    fillMem(BITMAP + y * BM_BPL + (x0 >> 1), (uint8_t)(c * 0x11), (size_t)((x1 - x0 + 1) >> 1));
}

void XO4Vic::bmLine(int x0, int y0, int x1, int y1, uint8_t c)
{
    if (y0 == y1) { bmHLine(x0, x1, y0, c); return; }
    int dx = abs(x1 - x0), sx = x0 < x1 ? 1 : -1;
    int dy = -abs(y1 - y0), sy = y0 < y1 ? 1 : -1;
    int err = dx + dy;
    for (;;) {
        bmPlot(x0, y0, c);
        if (x0 == x1 && y0 == y1) break;
        int e2 = 2 * err;
        if (e2 >= dy) { err += dy; x0 += sx; }
        if (e2 <= dx) { err += dx; y0 += sy; }
    }
}

void XO4Vic::bmRect(int x, int y, int w, int h, uint8_t c)
{
    if (w <= 0 || h <= 0) return;
    bmHLine(x, x + w - 1, y, c);
    bmHLine(x, x + w - 1, y + h - 1, c);
    bmLine(x, y, x, y + h - 1, c);
    bmLine(x + w - 1, y, x + w - 1, y + h - 1, c);
}

void XO4Vic::bmFillRect(int x, int y, int w, int h, uint8_t c)
{
    for (int r = 0; r < h; r++) bmHLine(x, x + w - 1, y + r, c);
}

void XO4Vic::bmFillTriangle(int x0, int y0, int x1, int y1, int x2, int y2, uint8_t c)
{
    // sort by y, then fill one horizontal span per line (edges by integer interpolation)
    int t;
    if (y0 > y1) { t = y0; y0 = y1; y1 = t; t = x0; x0 = x1; x1 = t; }
    if (y1 > y2) { t = y1; y1 = y2; y2 = t; t = x1; x1 = x2; x2 = t; }
    if (y0 > y1) { t = y0; y0 = y1; y1 = t; t = x0; x0 = x1; x1 = t; }
    if (y0 == y2) { bmHLine(min(x0, min(x1, x2)), max(x0, max(x1, x2)), y0, c); return; }
    for (int y = y0; y <= y2; y++) {
        int xa = x0 + (int)((long)(x2 - x0) * (y - y0) / (y2 - y0));      // long edge
        int xb;
        if (y < y1)       xb = x0 + (int)((long)(x1 - x0) * (y - y0) / (y1 - y0));
        else if (y2 > y1) xb = x1 + (int)((long)(x2 - x1) * (y - y1) / (y2 - y1));
        else              xb = x1;
        bmHLine(xa, xb, y, c);
    }
}

void XO4Vic::bmWriteRows(int x, int y, int w, int h, const uint8_t *data)
{
    int bpr = w >> 1;
    for (int r = 0; r < h; r++)
        if (y + r >= 0 && y + r < BM_H)
            writeMem(BITMAP + (y + r) * BM_BPL + (x >> 1), data + r * bpr, bpr);
}

// ==================================================================== sprites
void XO4Vic::setSpritePos(uint8_t n, int x, int y)
{
    n &= 7;
    uint8_t m = (x & 0x100) ? (uint8_t)(_msx | (1 << n)) : (uint8_t)(_msx & ~(1 << n));
    if (m != _msx) { _msx = m; writeReg(R_MSIGX, m); }
    uint8_t b[2] = { (uint8_t)x, (uint8_t)y };
    xferBegin(OP_WR8);                            // $D000 + 2n: X low, Y
    xfer(2 * n);
    xfer(b[0]);
    xfer(b[1]);
    xferEnd();
}

// ==================================================================== text layer

void XO4Vic::clear(uint8_t fg, uint8_t bg)
{
    bool cur = _curOn;
    showCursor(false);
    uint8_t c = (uint8_t)((bg << 4) | (fg & 15));
    memset(_scr, ' ', sizeof(_scr));
    memset(_col, c, sizeof(_col));
    fillMem(SCREEN, ' ', sizeof(_scr));
    fillMem(COLRAM, c, sizeof(_col));
    _cx = 0; _cy = _top;
    if (cur) showCursor(true);
}

void XO4Vic::putChar(uint8_t x, uint8_t y, uint8_t code, uint8_t colour)
{
    if (x >= COLS || y >= ROWS) return;
    uint16_t i = y * COLS + x;
    _scr[i] = code; _col[i] = colour;
    write8(SCREEN + i, code);
    write8(COLRAM + i, colour);
}

void XO4Vic::printAt(uint8_t x, uint8_t y, const char *s, uint8_t colour, bool reverse)
{
    if (x >= COLS || y >= ROWS) return;
    uint16_t i0 = y * COLS + x, i = i0;
    while (*s && i < COLS * ROWS) {
        _scr[i] = (uint8_t)((*s++ & 0x7F) | (reverse ? 0x80 : 0));
        _col[i++] = colour;
    }
    writeMem(SCREEN + i0, &_scr[i0], i - i0);
    writeMem(COLRAM + i0, &_col[i0], i - i0);
}

void XO4Vic::fillRect(uint8_t x, uint8_t y, uint8_t w, uint8_t h, uint8_t code, uint8_t colour)
{
    for (uint8_t r = y; r < y + h && r < ROWS; r++) {
        uint8_t n = (x + w > COLS) ? COLS - x : w;
        uint16_t i = r * COLS + x;
        memset(&_scr[i], code, n);
        memset(&_col[i], colour, n);
        fillMem(SCREEN + i, code, n);
        fillMem(COLRAM + i, colour, n);
    }
}

void XO4Vic::colourRect(uint8_t x, uint8_t y, uint8_t w, uint8_t h, uint8_t colour)
{
    for (uint8_t r = y; r < y + h && r < ROWS; r++) {
        uint8_t n = (x + w > COLS) ? COLS - x : w;
        uint16_t i = r * COLS + x;
        memset(&_col[i], colour, n);
        fillMem(COLRAM + i, colour, n);
    }
}

void XO4Vic::scrollUp(uint8_t top)
{
    uint8_t last = lastRow();
    if (top >= last) return;
    uint16_t a = top * COLS, n = (last - top) * COLS;
    memmove(&_scr[a], &_scr[a + COLS], n);
    memmove(&_col[a], &_col[a + COLS], n);
    memset(&_scr[last * COLS], ' ', COLS);
    memset(&_col[last * COLS], _tcol, COLS);
    waitVBlank();                                 // rewrite in the blank: no tearing
    writeMem(SCREEN + a, &_scr[a], n + COLS);
    writeMem(COLRAM + a, &_col[a], n + COLS);
}

void XO4Vic::redraw()
{
    writeMem(SCREEN, _scr, sizeof(_scr));
    writeMem(COLRAM, _col, sizeof(_col));
}

// ==================================================================== terminal

void XO4Vic::cursorCell(bool inverted)
{
    uint16_t i = _cy * COLS + _cx;
    write8(SCREEN + i, inverted ? (uint8_t)(_scr[i] ^ 0x80) : _scr[i]);
    _curShown = inverted;
    _curT = millis();
}

void XO4Vic::showCursor(bool on)
{
    if (!on && _curShown) cursorCell(false);
    _curOn = on;
    if (on && !_curShown) cursorCell(true);
}

void XO4Vic::blinkCursor()
{
    if (_curOn && millis() - _curT >= 400) cursorCell(!_curShown);
}

void XO4Vic::setCursor(uint8_t x, uint8_t y)
{
    bool cur = _curOn;
    showCursor(false);
    _cx = x < COLS ? x : COLS - 1;
    _cy = y <= lastRow() ? y : lastRow();
    if (cur) showCursor(true);
}

void XO4Vic::newline()
{
    _cx = 0;
    if (_cy + 1 > lastRow()) scrollUp(_top);
    else _cy++;
}

void XO4Vic::backspace()
{
    bool cur = _curOn;
    showCursor(false);
    if (_cx > 0) _cx--;
    else if (_cy > _top) { _cy--; _cx = COLS - 1; }
    uint16_t i = _cy * COLS + _cx;
    _scr[i] = ' '; _col[i] = _tcol;
    write8(SCREEN + i, ' ');
    write8(COLRAM + i, _tcol);
    if (cur) showCursor(true);
}

size_t XO4Vic::write(uint8_t c)
{
    bool cur = _curOn;
    if (_curShown) cursorCell(false);
    if (c == '\r') {
        _cx = 0;
    } else if (c == '\n') {
        newline();
    } else if (c == '\b') {
        _curOn = false; backspace(); _curOn = cur;
    } else if (c >= 0x20) {
        uint16_t i = _cy * COLS + _cx;
        _scr[i] = (uint8_t)((c & 0x7F) | (_rev ? 0x80 : 0));
        _col[i] = _tcol;
        write8(SCREEN + i, _scr[i]);
        write8(COLRAM + i, _tcol);
        if (++_cx >= COLS) newline();
    }
    if (cur) cursorCell(true);
    return 1;
}

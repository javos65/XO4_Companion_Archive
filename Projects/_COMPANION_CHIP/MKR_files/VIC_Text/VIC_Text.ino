// VIC_Text.ino - MKR1000 test of the VIC TEXT MODE (mode 0) in the MachXO4 Companion chip.
//
// Design 0x2B: the XO4 cpu6510 (fw6510 1.1) shows the boot screen (text and border on CLUT3) and
// then leaves the VIC alone. This sketch sets every register it relies on itself, over SPI, by
// register writes and memory writes only:
//   - text mode (CR1 = 0x1B, CR3 = 0), sprites off, border and background colour
//   - font: 128 characters into the font RAM at 0x8800
//   - 4 colour tables (VIC 0x25 and later), all made from the standard colours:
//       CLUT0 standard VIC-II colours (Pepto)   CLUT1 saturated colours
//       CLUT2 gold mono monitor                 CLUT3 grey scale
//     Command g selects the next table for the text, the background and the border (CLUTSEL).
// Then it draws a text test pattern, runs a scroll test, and takes commands on the USB serial port
// (115200 baud, any line ending). Command "t" starts the terminal: typed text goes to the screen.
//
// Files: XO4Vic.h / XO4Vic.cpp (SPI driver), font_c64.h (font), this sketch.
#include "XO4Vic.h"
#include "font_c64.h"

using namespace vic;

XO4Vic vicChip;                                   // CS D4, IRQ D5, 12 MHz

// CLUT0: VIC-II colours (Pepto)
static const uint32_t clut0[16] = {
    0x000000, 0xFFFFFF, 0x68372B, 0x70A4B2, 0x6F3D86, 0x588D43, 0x352879, 0xB8C76F,
    0x6F4F25, 0x433900, 0x9A6759, 0x444444, 0x6C6C6C, 0x9AD284, 0x6C5EB5, 0x959595
};
static uint32_t clutSat[16], clutGold[16], clutGrey[16];   // made in makeTables()
static const uint32_t *const cluts[4] = { clut0, clutSat, clutGold, clutGrey };
static const char *const clutName[4] = { "standard", "saturated", "gold", "grey scale" };
static uint8_t clutNow = 0;                       // table in use (command g)

static const char *const colourName[16] = {
    "black", "white", "red", "cyan", "purple", "green", "blue", "yellow",
    "orange", "brown", "light red", "dark grey", "grey", "light green", "light blue", "light grey"
};

// screen layout of the test pattern
const uint8_t ROW_TICKER = 13;                    // horizontal ticker during the scroll test
const uint8_t ROW_SCROLL = 14;                    // rows 14-24 scroll, the rows above stay

static const char ticker[] =
    "   VIC TEXT MODE TEST  *  40 X 25 CHARACTERS  *  16 COLOURS  *  "
    "G = NEXT COLOUR TABLE  *  T = TERMINAL  *  H1 = HELP ON THE SCREEN  *";

static bool terminalMode = false;
static char line[64];
static uint8_t lineLen = 0;
static bool lastCR = false;
static uint8_t termLineLen = 0;
static char termFirst = 0;

// ==================================================================== set-up of the VIC

static uint8_t clamp8(int v) { return v < 0 ? 0 : v > 255 ? 255 : (uint8_t)v; }

static void makeTables()
{
    // from the brightness of every standard colour (ITU-R BT.601):
    //   saturated: the colour distance from its grey doubled (greys stay)
    //   gold:      gold (255, 200, 60) at that brightness (a mono monitor)
    //   grey:      that brightness as a grey
    for (uint8_t i = 0; i < 16; i++) {
        int r = (clut0[i] >> 16) & 0xFF, g = (clut0[i] >> 8) & 0xFF, b = clut0[i] & 0xFF;
        int y = (299 * r + 587 * g + 114 * b) / 1000;               // 0..255
        clutSat[i]  = ((uint32_t)clamp8(y + 2 * (r - y)) << 16) | ((uint32_t)clamp8(y + 2 * (g - y)) << 8)
                    | clamp8(y + 2 * (b - y));
        clutGold[i] = ((uint32_t)y << 16) | ((uint32_t)(y * 200 / 255) << 8) | (uint32_t)(y * 60 / 255);
        clutGrey[i] = ((uint32_t)y << 16) | ((uint32_t)y << 8) | (uint32_t)y;
    }
}

// text, background and border on table n (CR3 bit 0 stays 0)
static void selectClut(uint8_t n)
{
    clutNow = n & 3;
    vicChip.setLayerClut(L_TEXT, clutNow);
    vicChip.setLayerClut(L_GRAPHICS, clutNow);
    vicChip.setLayerClut(L_BORDER, clutNow);
}

static void setupVic()
{
    vicChip.enableSprites(0x00);                  // sprites off
    vicChip.writeReg(R_CR3, 0x00);                // no swap, no overlay, 8-line font, no cell bg, not fixed
    vicChip.setMode(XO4Vic::TEXT);                // mode 0: CR1 = 0x1B
    vicChip.setBorder(LIGHT_BLUE);
    vicChip.setBackground(BLUE);
    vicChip.loadFont(font_c64);
    makeTables();
    for (uint8_t k = 0; k < 4; k++) vicChip.loadPalette(k, cluts[k]);
    selectClut(0);
}

// ==================================================================== test pattern

static void titleBar(const char *text)
{
    char buf[41];
    snprintf(buf, sizeof(buf), " %-39s", text);
    vicChip.printAt(0, 0, buf, LIGHT_BLUE, true);   // reverse video: light blue bar, blue letters
}

static void drawPattern()
{
    vicChip.showCursor(false);
    vicChip.setScrollTop(0);
    vicChip.setTextColour(LIGHT_BLUE);
    vicChip.setReverse(false);
    vicChip.clear(LIGHT_BLUE);
    titleBar("VIC TEXT - VIC TEXT MODE TEST");

    // 16 colours: 2-character blocks (reverse spaces) with the colour number below
    vicChip.printAt(0, 2, "COL", WHITE);
    for (uint8_t c = 0; c < 16; c++) {
        uint8_t x = 4 + 2 * c;
        vicChip.printAt(x, 2, "  ", c, true);
        char d[2] = { "0123456789ABCDEF"[c], 0 };
        vicChip.printAt(x, 3, d, c == BLUE ? WHITE : c);
    }

    // cell background row: the colour number in white or black on a cell of that colour
    // (visible with cell background on, command l)
    vicChip.printAt(0, 4, "BG", WHITE);
    for (uint8_t c = 0; c < 16; c++) {
        char d[3] = { ' ', "0123456789ABCDEF"[c], 0 };
        uint8_t fg = (c == WHITE || c == YELLOW || c == LIGHT_GREEN || c == CYAN || c == LIGHT_GREY) ? BLACK : WHITE;
        vicChip.printAt(4 + 2 * c, 4, d, (uint8_t)((c << 4) | fg));
    }

    // whole character set 0x00-0x7F in 4 rows of 32, every row in another colour
    vicChip.printAt(0, 6, "CHR", WHITE);
    static const uint8_t setColour[4] = { LIGHT_GREY, YELLOW, LIGHT_GREEN, CYAN };
    for (uint8_t i = 0; i < 128; i++)
        vicChip.putChar(4 + i % 32, 6 + i / 32, i, setColour[i / 32]);

    // rainbow text: every character in the next colour (blue skipped: same as the background)
    const char *rb = "EVERY LETTER IN ITS OWN COLOUR";
    for (uint8_t i = 0, c = 1; rb[i]; i++) {
        vicChip.putChar(5 + i, 10, rb[i], c);
        if (++c == BLUE) c++;
        if (c > 15) c = 1;
    }

    // reverse video and upper / lower case
    vicChip.printAt(0, 11, "REVERSE VIDEO", YELLOW, true);
    vicChip.printAt(14, 11, "Normal video, lower case", YELLOW);

    // frame line above the scroll region
    vicChip.fillRect(0, 12, 40, 1, '-', LIGHT_GREY);
    vicChip.fillRect(0, ROW_TICKER, 40, 1, ' ', WHITE);

    vicChip.setScrollTop(ROW_SCROLL);
    vicChip.setCursor(0, ROW_SCROLL);
}

static void showTicker(uint16_t pos)
{
    char buf[41];
    uint16_t n = sizeof(ticker) - 1;
    for (uint8_t i = 0; i < 40; i++) buf[i] = ticker[(pos + i) % n];
    buf[40] = 0;
    vicChip.printAt(0, ROW_TICKER, buf, WHITE);
}

// Scroll test: coloured lines scroll up in rows 14-24, while the ticker in row 13 moves one
// character per frame. Any serial input stops it.
static void scrollTest(uint16_t lines)
{
    vicChip.showCursor(false);
    if (vicChip.cursorY() < ROW_SCROLL) vicChip.setCursor(0, ROW_SCROLL);
    uint16_t pos = 0;
    for (uint16_t i = 1; i <= lines && !Serial.available(); i++) {
        uint8_t c = 1 + (i % 15);
        vicChip.setTextColour(c == BLUE ? WHITE : c);
        char buf[41];
        snprintf(buf, sizeof(buf), "LINE %4u  %-27s", i, colourName[c == BLUE ? WHITE : c]);
        vicChip.print(buf);                       // 40 characters: the cursor wraps to the next row
        for (uint8_t f = 0; f < 4; f++) {         // 4 ticker steps per line
            vicChip.waitVBlank();
            showTicker(pos++);
        }
    }
    vicChip.setTextColour(LIGHT_BLUE);
    vicChip.println(F("READY."));
    vicChip.showCursor(true);
}

// Whole screen scroll: the full screen (title bar included) scrolls up, line by line.
static void fullScroll(uint8_t lines)
{
    vicChip.showCursor(false);
    vicChip.setScrollTop(0);
    vicChip.setCursor(0, vicChip.rows() - 1);
    for (uint8_t i = 1; i <= lines && !Serial.available(); i++) {
        uint8_t c = 1 + (i % 15);
        vicChip.setTextColour(c == BLUE ? WHITE : c);
        vicChip.print(F("FULL SCREEN SCROLL "));
        vicChip.println(i);
        delay(60);
    }
    vicChip.setTextColour(LIGHT_BLUE);
    vicChip.showCursor(true);
}

static void colourCycle()
{
    // Diagonal rainbow over every character on the screen for 5 seconds: the whole colour RAM
    // (1000 bytes, about 1 ms over SPI) is rewritten in every vertical blank. The colours of the
    // text are restored at the end.
    Serial.println(F("colour cycle for 5 seconds"));
    static uint8_t buf[COLS * ROWS];
    uint8_t  fPrev = vicChip.frame();
    uint32_t frames = 0, steps = 0, t0 = millis();
    while (millis() - t0 < 5000) {
        vicChip.waitVBlank();
        for (uint8_t y = 0; y < ROWS; y++)
            for (uint8_t x = 0; x < COLS; x++) {
                uint8_t c = 1 + (x / 2 + y + steps) % 15;
                if (c == BLUE) c = WHITE;
                buf[y * COLS + x] = (uint8_t)((vicChip.colourAt(x, y) & 0xF0) | c);
            }
        vicChip.writeMem(COLRAM, buf, sizeof(buf));
        uint8_t f = vicChip.frame();
        frames += (uint8_t)(f - fPrev);
        fPrev = f;
        steps++;
    }
    for (uint16_t i = 0; i < COLS * ROWS; i++) buf[i] = vicChip.colourAt(i % COLS, i / COLS);
    vicChip.writeMem(COLRAM, buf, sizeof(buf));
    Serial.print(F("  steps: ")); Serial.print(steps);
    Serial.print(F(", frames: ")); Serial.println(frames);
}

// ==================================================================== serial commands

static const char *const helpLine[] = {
    "h, ?       this help (h1: on the screen)",
    "p          draw the test pattern again",
    "s [n]      scroll test, rows 14-24",
    "u [n]      full screen scroll",
    "t          terminal (ESC or . ends)",
    "w <text>   write a line at the cursor",
    "x <x> <y>  set the cursor (0-39, 0-24)",
    "c <fg> [bg] text colour 0-15",
    "b <n> background   e <n> border",
    "r          reverse video on/off",
    "k          clear the screen",
    "f          10-line font on/off",
    "l          cell background on/off",
    "g          next colour table (4)",
    "a          colour cycle (5 s)",
    "i          information",
};
const uint8_t HELP_LINES = sizeof(helpLine) / sizeof(helpLine[0]);

static void help()
{
    Serial.println(F("\nVIC_Text - VIC text mode test - commands (end each with Enter):"));
    for (uint8_t i = 0; i < HELP_LINES; i++) { Serial.print(F("  ")); Serial.println(helpLine[i]); }
    Serial.println(F("colours:"));
    for (uint8_t c = 0; c < 16; c++) {
        Serial.print(F("  ")); if (c < 10) Serial.print(' ');
        Serial.print(c); Serial.print(' '); Serial.print(colourName[c]);
        if (c % 4 == 3) Serial.println();
    }
}

static void titleBar(const char *text);
static const char *const shortName[16] = {   // fit 3 columns on the screen
    "black", "white", "red", "cyan", "purple", "green", "blue", "yellow",
    "orange", "brown", "lt red", "dk grey", "grey", "lt green", "lt blue", "lt grey"
};

// h1: the same help on the VIC screen (title, 16 commands, 16 colours in their own colour)
static void screenHelp()
{
    vicChip.showCursor(false);
    vicChip.setScrollTop(0);
    vicChip.setReverse(false);
    vicChip.clear(LIGHT_BLUE);
    titleBar("VIC TEXT - COMMANDS (END WITH ENTER)");
    for (uint8_t i = 0; i < HELP_LINES; i++) vicChip.printAt(0, 1 + i, helpLine[i], WHITE);
    uint8_t y = 1 + HELP_LINES;
    vicChip.printAt(0, y, "COLOURS:", LIGHT_BLUE);
    for (uint8_t c = 0; c < 16; c++) {
        char b[14];
        snprintf(b, sizeof(b), "%2u %s", c, shortName[c]);
        vicChip.printAt((c % 3) * 13, y + 1 + c / 3, b, c == BLUE ? WHITE : c);
    }
    vicChip.setCursor(0, vicChip.lastRow());
    vicChip.setTextColour(LIGHT_BLUE);
    vicChip.showCursor(true);
}

static void printHex6(uint32_t v)
{
    char b[8];
    snprintf(b, sizeof(b), "%06lX", (unsigned long)v);
    Serial.print(b);
}

static void info()
{
    uint8_t st = vicChip.status();
    Serial.print(F("VIC version 0x"));  Serial.print(vicChip.version(), HEX);
    Serial.print(F(", caps 0x"));       Serial.print(vicChip.caps(), HEX);
    Serial.print(F(", VICVER 0x"));     Serial.println(vicChip.vicVersion(), HEX);
    Serial.print(F("status 0x"));       Serial.print(st, HEX);
    Serial.println(st & ST_ERR ? F(" (SPI error)") : F(""));
    Serial.print(F("CR1 0x"));          Serial.print(vicChip.readReg(R_CR1), HEX);
    Serial.print(F(", CR2 0x"));        Serial.print(vicChip.readReg(R_CR2), HEX);
    Serial.print(F(", CR3 0x"));        Serial.print(vicChip.readReg(R_CR3), HEX);
    Serial.print(F(", sprites 0x"));    Serial.print(vicChip.readReg(R_MXE), HEX);
    Serial.print(F(", border "));       Serial.print(vicChip.readReg(R_EC) & 15);
    Serial.print(F(", background "));   Serial.println(vicChip.readReg(R_B0C) & 15);

    // read the colour tables back and compare them with what was written
    uint8_t t[64];
    for (uint8_t k = 0; k < 4; k++) {
        const uint32_t *ref = cluts[k];
        vicChip.readMem(CLUT0 + 0x40 * k, t, sizeof(t));
        uint8_t bad = 0;
        Serial.print(F("CLUT")); Serial.print(k); Serial.print(' '); Serial.print(clutName[k]);
        Serial.print(k == clutNow ? F(" (in use):") : F(":"));
        for (uint8_t i = 0; i < 16; i++) {
            uint32_t v = ((uint32_t)t[4 * i] << 16) | ((uint32_t)t[4 * i + 1] << 8) | t[4 * i + 2];
            if (v != ref[i]) bad++;
            if (i % 8 == 0) Serial.print(F("\n  "));
            Serial.print(' '); printHex6(v);
        }
        Serial.print(F("\n  ")); Serial.println(bad ? F("MISMATCH") : F("read back OK"));
    }

    // font check: character 'A'
    uint8_t f[8];
    vicChip.readMem(FONT + 16 * 'A', f, 8);
    Serial.println(memcmp(f, font_c64['A'], 8) ? F("font: MISMATCH") : F("font: read back OK"));

    uint8_t f0 = vicChip.frame();
    delay(1000);
    Serial.print(F("frame rate "));     Serial.print((uint8_t)(vicChip.frame() - f0));
    Serial.println(F(" Hz"));
    Serial.print(F("cursor "));         Serial.print(vicChip.cursorX());
    Serial.print(',');                  Serial.print(vicChip.cursorY());
    Serial.print(F(", text colour "));  Serial.println(colourName[vicChip.textColour() & 15]);
}

static void onOff(const __FlashStringHelper *name, bool on)
{
    Serial.print(name);
    Serial.println(on ? F(" on") : F(" off"));
}

static void startTerminal()
{
    terminalMode = true;
    termLineLen = 0; termFirst = 0;
    vicChip.showCursor(false);
    vicChip.setScrollTop(2);                      // the title bar stays
    titleBar("TERMINAL - ESC OR . ENDS");
    vicChip.fillRect(0, 1, 40, vicChip.rows() - 1, ' ', vicChip.textColour());
    vicChip.setCursor(0, 2);
    vicChip.showCursor(true);
    Serial.println(F("terminal mode: type text, Enter = new line, Backspace works."));
    Serial.println(F("End with ESC or with a line that holds only a dot."));
}

static void endTerminal()
{
    terminalMode = false;
    titleBar("VIC TEXT - VIC TEXT MODE TEST");
    Serial.println(F("\nback to the command menu (h = help, p = test pattern)"));
}

static void terminalChar(char ch)
{
    if (ch == 0x1B) { endTerminal(); return; }
    if (ch == '\n' && lastCR) { lastCR = false; return; }      // second half of CR LF
    lastCR = (ch == '\r');
    if (ch == '\r' || ch == '\n') {
        if (termLineLen == 1 && termFirst == '.') {             // a lone dot ends the terminal
            vicChip.backspace();
            endTerminal();
            return;
        }
        vicChip.write('\n');
        termLineLen = 0;
        return;
    }
    if (ch == 0x08 || ch == 0x7F) {
        vicChip.backspace();
        if (termLineLen) termLineLen--;
        return;
    }
    if (ch >= 0x20 && ch < 0x7F) {
        if (termLineLen == 0) termFirst = ch;
        termLineLen++;
        Serial.write(ch);                         // echo
        vicChip.write((uint8_t)ch);
    }
}

static int arg(const char *&p)
{
    while (*p == ' ') p++;
    if (!*p) return -1;
    return (int)strtol(p, (char **)&p, 0);
}

static void command(char *l)
{
    while (*l == ' ') l++;
    char c = (char)tolower(*l);
    const char *p = l + 1;
    int a, b;
    switch (c) {
    case 0: break;
    case 'h': case '?':
        if (arg(p) == 1) { screenHelp(); Serial.println(F("help shown on the screen (p = test pattern)")); }
        else help();
        break;
    case 'p': drawPattern(); vicChip.showCursor(true); Serial.println(F("test pattern drawn")); break;
    case 's':
        a = arg(p);
        if (vicChip.cursorY() < ROW_SCROLL || vicChip.charAt(0, 0) != (' ' | 0x80)) drawPattern();
        scrollTest(a > 0 ? (uint16_t)a : 40);
        Serial.println(F("scroll test done"));
        break;
    case 'u':
        a = arg(p);
        fullScroll(a > 0 ? (uint8_t)(a > 250 ? 250 : a) : 30);
        Serial.println(F("full screen scroll done"));
        break;
    case 't': startTerminal(); break;
    case 'w':
        if (*p == ' ') p++;
        vicChip.println(p);                       // the Enter that ends the command is the new line
        Serial.print(F("written: ")); Serial.println(p);
        break;
    case 'x':
        a = arg(p); b = arg(p);
        if (a < 0 || b < 0) { Serial.println(F("use: x <x> <y>")); break; }
        vicChip.setCursor((uint8_t)a, (uint8_t)b);
        Serial.print(F("cursor ")); Serial.print(vicChip.cursorX()); Serial.print(','); Serial.println(vicChip.cursorY());
        break;
    case 'c':
        a = arg(p); b = arg(p);
        if (a < 0 || a > 15) { Serial.println(F("use: c <fg 0-15> [bg 0-15]")); break; }
        vicChip.setTextColour((uint8_t)a, b < 0 ? 0 : (uint8_t)(b & 15));
        Serial.print(F("text colour ")); Serial.print(colourName[a]);
        if (b >= 0) { Serial.print(F(" on ")); Serial.print(colourName[b & 15]); }
        Serial.println();
        break;
    case 'b':
        a = arg(p);
        if (a < 0 || a > 15) { Serial.println(F("use: b <0-15>")); break; }
        vicChip.setBackground((uint8_t)a);
        Serial.print(F("background ")); Serial.println(colourName[a]);
        break;
    case 'e':
        a = arg(p);
        if (a < 0 || a > 15) { Serial.println(F("use: e <0-15>")); break; }
        vicChip.setBorder((uint8_t)a);
        Serial.print(F("border ")); Serial.println(colourName[a]);
        break;
    case 'r': vicChip.setReverse(!vicChip.reverse()); onOff(F("reverse video"), vicChip.reverse()); break;
    case 'k':
        vicChip.setScrollTop(0);
        vicChip.clear(vicChip.textColour() & 15, vicChip.textColour() >> 4);
        Serial.println(F("screen cleared"));
        break;
    case 'f': vicChip.setFont10(!vicChip.font10()); onOff(F("10-line font"), vicChip.font10()); break;
    case 'l': vicChip.setCellBackground(!vicChip.cellBackground()); onOff(F("cell background"), vicChip.cellBackground()); break;
    case 'g':
        selectClut(clutNow + 1);
        Serial.print(F("colour table ")); Serial.print(clutNow);
        Serial.print(F(": ")); Serial.println(clutName[clutNow]);
        break;
    case 'a': colourCycle(); break;
    case 'i': info(); break;
    default:
        Serial.print(F("unknown command '")); Serial.print(c); Serial.println(F("' (h = help)"));
        break;
    }
}

// ==================================================================== setup / loop

void setup()
{
    Serial.begin(115200);
    uint32_t t0 = millis();
    while (!Serial && millis() - t0 < 4000) {}    // wait for the serial monitor, at most 4 s

    Serial.println(F("\nMKR XO4 Companion - VIC_Text: VIC text mode test"));
    while (!vicChip.begin()) {
        Serial.println(F("VIC not found (ID XO4C / text mode), retry in 1 s"));
        delay(1000);
    }
    Serial.print(F("VIC found, version 0x")); Serial.print(vicChip.version(), HEX);
    Serial.print(F(", caps 0x"));             Serial.println(vicChip.caps(), HEX);

    setupVic();
    Serial.println(F("text mode set, font and 4 colour tables loaded (standard, saturated, gold, grey)"));
    drawPattern();
    Serial.println(F("test pattern drawn, scroll test running (any key stops it)"));
    scrollTest(40);
    help();
}

void loop()
{
    while (Serial.available()) {
        char ch = (char)Serial.read();
        if (terminalMode) { terminalChar(ch); continue; }
        if (ch == '\r' || ch == '\n') {
            line[lineLen] = 0;
            if (lineLen) command(line);
            lineLen = 0;
        } else if ((ch == 0x08 || ch == 0x7F) && lineLen) {
            lineLen--;
        } else if (ch >= 0x20 && lineLen < sizeof(line) - 1) {
            line[lineLen++] = ch;
        }
    }
    vicChip.blinkCursor();
}

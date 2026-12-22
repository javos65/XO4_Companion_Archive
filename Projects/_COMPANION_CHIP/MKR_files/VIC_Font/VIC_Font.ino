// VIC_Font.ino - MKR1000 font test of the VIC text mode in the MachXO4 Companion chip.
//
// Design 0x2B: the XO4 cpu6510 (fw6510 1.1) shows the boot screen and then leaves the VIC alone;
// this sketch sets every register it relies on itself, over SPI. At start-up it runs:
//   1. C64 font: text page and a scroll test
//   2. Standard font (IBM PC style) loaded over the same text, then a colour cycle
//   3. Picture font: a picture built from 64 characters (standard font with codes 0x00-0x1F and
//      0x60-0x7F replaced by picture tiles), with its own colour table in CLUT1 and cell background
//      mode (2 colours per character cell)
// After that it takes commands on the USB serial port (115200 baud, end with Enter, h = help).
//
// Files: XO4Vic.h / .cpp (SPI driver), font_c64.h, font_std.h, font_pic.h (made by mkpic.ps1).
#include "XO4Vic.h"
#include "font_c64.h"
#include "font_std.h"
#include "font_pic.h"

using namespace vic;

XO4Vic vicChip;                                   // CS D4, IRQ D5, 12 MHz

static const uint32_t clut0[16] = {               // VIC-II colours (Pepto)
    0x000000, 0xFFFFFF, 0x68372B, 0x70A4B2, 0x6F3D86, 0x588D43, 0x352879, 0xB8C76F,
    0x6F4F25, 0x433900, 0x9A6759, 0x444444, 0x6C6C6C, 0x9AD284, 0x6C5EB5, 0x959595
};

enum Font : uint8_t { F_C64, F_STD, F_PIC };
static Font curFont = F_C64;
static const char *const fontName[3] = { "C64", "STANDARD", "PICTURE" };
const uint8_t ROW_SCROLL = 15;                    // rows 15-24 scroll on the text page

static char line[64];
static uint8_t lineLen = 0;

// ==================================================================== set-up

static void loadFont(Font f)
{
    vicChip.loadFont(f == F_C64 ? font_c64 : f == F_STD ? font_std : font_pic);
    curFont = f;
}

static void textSetup()
{
    vicChip.enableSprites(0x00);
    vicChip.writeReg(R_CR3, 0x00);                // CLUT0, 8-line font, no cell background
    vicChip.writeReg(R_CLUTSEL, 0x00);            // all layers on CLUT0 (also after 'r' on the picture page)
    vicChip.setMode(XO4Vic::TEXT);                // CR1 0x1B, CR2 0x08 (40 columns)
    vicChip.loadPalette(0, clut0);
    vicChip.setBorder(LIGHT_BLUE);
    vicChip.setBackground(BLUE);
}

static void titleBar(const char *text)
{
    char buf[41];
    snprintf(buf, sizeof(buf), " %-39s", text);
    vicChip.printAt(0, 0, buf, LIGHT_BLUE, true);
}

// ==================================================================== 1. text page and scroll

static void textPage()
{
    vicChip.showCursor(false);
    vicChip.setScrollTop(0);
    vicChip.setTextColour(LIGHT_BLUE);
    vicChip.clear(LIGHT_BLUE);
    char t[41];
    snprintf(t, sizeof(t), "VIC FONT - FONT TEST (%s)", fontName[curFont]);
    titleBar(t);

    vicChip.printAt(0, 2, "CHARACTER SET 00-7F:", WHITE);
    static const uint8_t setColour[4] = { LIGHT_GREY, YELLOW, LIGHT_GREEN, CYAN };
    for (uint8_t i = 0; i < 128; i++)
        vicChip.putChar(4 + i % 32, 3 + i / 32, i, setColour[i / 32]);

    vicChip.printAt(0, 8, "THE QUICK BROWN FOX JUMPS OVER THE LAZY", WHITE);
    vicChip.printAt(0, 9, "DOG. the quick brown fox jumps over the", LIGHT_GREEN);
    vicChip.printAt(0, 10, "lazy dog. 0123456789 !\"#$%&'()*+,-./:;<", YELLOW);
    vicChip.printAt(0, 11, "=>?@[\\]^_`{|}~", ORANGE);
    vicChip.printAt(16, 11, "REVERSE VIDEO", CYAN, true);
    const char *rb = "EVERY LETTER IN ITS OWN COLOUR";
    for (uint8_t i = 0, c = 1; rb[i]; i++) {
        vicChip.putChar(5 + i, 13, rb[i], c);
        if (++c == BLUE) c++;
        if (c > 15) c = 1;
    }
    vicChip.fillRect(0, 14, 40, 1, '-', LIGHT_GREY);
    vicChip.setScrollTop(ROW_SCROLL);
    vicChip.setCursor(0, ROW_SCROLL);
}

static void scrollTest(uint16_t lines)
{
    vicChip.showCursor(false);
    if (vicChip.cursorY() < ROW_SCROLL) vicChip.setCursor(0, ROW_SCROLL);
    for (uint16_t i = 1; i <= lines && !Serial.available(); i++) {
        uint8_t c = 1 + (i % 15);
        if (c == BLUE) c = WHITE;
        vicChip.setTextColour(c);
        char buf[41];
        snprintf(buf, sizeof(buf), "%s LINE %3u: Scrolling text", fontName[curFont], i);
        vicChip.println(buf);
        delay(50);
    }
    vicChip.setTextColour(LIGHT_BLUE);
    vicChip.showCursor(true);
}

// ==================================================================== 2. standard font, colour cycle

static void colourCycle(uint16_t ms)
{
    // diagonal rainbow over the whole colour RAM in every vertical blank; colours restored after
    static uint8_t buf[COLS * ROWS];
    bool cur = vicChip.cursorY() < ROWS;
    vicChip.showCursor(false);
    uint32_t steps = 0, t0 = millis();
    while (millis() - t0 < ms && !Serial.available()) {
        vicChip.waitVBlank();
        for (uint8_t y = 0; y < ROWS; y++)
            for (uint8_t x = 0; x < COLS; x++) {
                uint8_t c = 1 + (x / 2 + y + steps) % 15;
                if (c == BLUE) c = WHITE;
                buf[y * COLS + x] = (uint8_t)((vicChip.colourAt(x, y) & 0xF0) | c);
            }
        vicChip.writeMem(COLRAM, buf, sizeof(buf));
        steps++;
    }
    for (uint16_t i = 0; i < COLS * ROWS; i++) buf[i] = vicChip.colourAt(i % COLS, i / COLS);
    vicChip.writeMem(COLRAM, buf, sizeof(buf));
    if (cur) vicChip.showCursor(true);
    Serial.print(F("colour cycle: ")); Serial.print(steps); Serial.println(F(" steps"));
}

static void switchFont(Font f)
{
    // only the font RAM changes: screen, colours and CLUT stay; the text is shown in the new font at once
    loadFont(f);
    Serial.print(F("font: ")); Serial.println(fontName[f]);
}

// ==================================================================== 3. picture font

static void picturePage()
{
    vicChip.showCursor(false);
    loadFont(F_PIC);
    vicChip.loadPalette(1, pic_clut);             // picture colours in CLUT1, CLUT0 stays
    vicChip.setClutSwap(true);
    vicChip.setCellBackground(true);              // 2 colours per cell: fg [3:0], bg [7:4]
    // border: black from CLUT0 (index 0), whatever the picture table holds. With the CLUT swap on,
    // table 1 in CLUTSEL becomes CLUT0.
    vicChip.setLayerClut(L_BORDER, 1);
    vicChip.setBorder(BLACK);
    vicChip.setBackground(PIC_BG);                // colour 0 of the picture table (dark grey)
    vicChip.setScrollTop(0);
    vicChip.clear(PIC_TEXT, PIC_BG);
    uint8_t tc = (uint8_t)((PIC_BG << 4) | PIC_TEXT);
    // upper case only: in the picture font the lower-case codes 0x60-0x7F hold picture tiles
    vicChip.printAt((COLS - 19) / 2, 1, "RAMIO MAN FONT DEMO", tc);
    vicChip.printAt(2, 3, "PICTURE FROM FONT CHARACTERS", tc);
    vicChip.printAt(2, 4, "15 COLOURS + BACKGROUND, 2 PER CELL", tc);

    // two copies of the picture in a row (large picture), PIC_W x PIC_H cells each, centred
    const uint8_t y0 = 6, gap = 6, n = 2;
    const uint8_t xs = (uint8_t)((COLS - (n * PIC_W + (n - 1) * gap)) / 2);
    for (uint8_t copy = 0; copy < n; copy++) {
        uint8_t x0 = xs + copy * (PIC_W + gap);
        for (uint8_t y = 0; y < PIC_H; y++)
            for (uint8_t x = 0; x < PIC_W; x++)
                vicChip.putChar(x0 + x, y0 + y, pic_scr[y * PIC_W + x], pic_col[y * PIC_W + x]);
    }
    vicChip.printAt(2, 21, "CODES 00-1F AND 60-7F: PICTURE", tc);
    vicChip.printAt(2, 22, "CODES 20-5F: TEXT (UPPER CASE)", tc);
    vicChip.setCursor(0, 24);
    Serial.println(F("picture drawn (font PICTURE, CLUT1, cell background on)"));
}

static void leavePicture()
{
    // back to the normal text set-up: CLUT0, no cell background, blue screen
    vicChip.setCellBackground(false);
    vicChip.setClutSwap(false);
    vicChip.setLayerClut(L_BORDER, 0);            // border back on CLUT0
    vicChip.setBorder(LIGHT_BLUE);
    vicChip.setBackground(BLUE);
}

// ==================================================================== sequence

static void runAll()
{
    textSetup();
    loadFont(F_C64);
    textPage();
    Serial.println(F("1. C64 font: text page, scroll test"));
    delay(1500);
    scrollTest(25);
    delay(1000);

    Serial.println(F("2. standard font, colour cycle"));
    switchFont(F_STD);
    titleBar("VIC FONT - FONT TEST (STANDARD)");
    delay(2000);
    colourCycle(5000);
    delay(500);

    Serial.println(F("3. picture font"));
    picturePage();
}

// ==================================================================== serial commands

static void help()
{
    Serial.println(F("\nVIC_Font - font test - commands (end each with Enter):"));
    Serial.println(F("  h, ?     this help"));
    Serial.println(F("  r        run the whole test again (C64 + scroll, standard + cycle, picture)"));
    Serial.println(F("  1        C64 font, text page"));
    Serial.println(F("  2        standard font, text page"));
    Serial.println(F("  3        picture page"));
    Serial.println(F("  f        next font: C64 -> standard -> picture (screen and CLUT unchanged)"));
    Serial.println(F("  s [n]    scroll test (n lines, default 25)"));
    Serial.println(F("  a        colour cycle (5 s)"));
    Serial.println(F("  i        information"));
}

static void info()
{
    Serial.print(F("VIC version 0x"));  Serial.print(vicChip.version(), HEX);
    Serial.print(F(", CR1 0x"));        Serial.print(vicChip.readReg(R_CR1), HEX);
    Serial.print(F(", CR2 0x"));        Serial.print(vicChip.readReg(R_CR2), HEX);
    Serial.print(F(", CR3 0x"));        Serial.println(vicChip.readReg(R_CR3), HEX);
    Serial.print(F("font "));           Serial.print(fontName[curFont]);
    const uint8_t (*f)[8] = curFont == F_C64 ? font_c64 : curFont == F_STD ? font_std : font_pic;
    uint8_t ok = 0;
    for (uint8_t c = 0; c < 128; c += 17) {       // spot check of 8 characters
        uint8_t r[8];
        vicChip.readMem(FONT + 16 * c, r, 8);
        if (!memcmp(r, f[c], 8)) ok++;
    }
    Serial.print(F(", font read back ")); Serial.print(ok); Serial.println(F(" of 8 OK"));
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
    int a;
    switch (c) {
    case 0: break;
    case 'h': case '?': help(); break;
    case 'r': runAll(); break;
    case '1': leavePicture(); loadFont(F_C64); textPage(); vicChip.showCursor(true); Serial.println(F("C64 font page")); break;
    case '2': leavePicture(); loadFont(F_STD); textPage(); vicChip.showCursor(true); Serial.println(F("standard font page")); break;
    case '3': picturePage(); break;
    case 'f': switchFont(curFont == F_C64 ? F_STD : curFont == F_STD ? F_PIC : F_C64); break;
    case 's':
        if (curFont == F_PIC) { leavePicture(); loadFont(F_C64); textPage(); }
        a = arg(p);
        scrollTest(a > 0 ? (uint16_t)a : 25);
        Serial.println(F("scroll test done"));
        break;
    case 'a': colourCycle(5000); break;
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
    while (!Serial && millis() - t0 < 4000) {}

    Serial.println(F("\nMKR XO4 Companion - VIC_Font: VIC font test"));
    while (!vicChip.begin()) {
        Serial.println(F("VIC not found (ID XO4C / text mode), retry in 1 s"));
        delay(1000);
    }
    runAll();
    help();
}

void loop()
{
    while (Serial.available()) {
        char ch = (char)Serial.read();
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

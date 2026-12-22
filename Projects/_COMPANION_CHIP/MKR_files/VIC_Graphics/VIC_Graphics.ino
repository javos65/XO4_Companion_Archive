// VIC_Graphics.ino - MKR1000 graphics test of the VIC bitmap mode 1 (320 x 200, 4 bits per pixel)
// in the MachXO4 Companion chip.
//
// Design 0x2B: the XO4 cpu6510 (fw6510 1.1) shows the boot screen (text and border on CLUT3) and
// then leaves the VIC alone; this sketch sets every register it relies on itself, over SPI.
// At start-up it runs:
//   1. mode 1 (bitmap), standard VIC-II colours in CLUT0, screen cleared with a white background,
//      then lines, squares and filled triangles
//   2. after 3 seconds: screen cleared with a black background, the colour table of the picture
//      loaded into CLUT0 and the picture (106 x 132, centred; converted by mkr/scripts/mkbmp.ps1
//      with -MaxH 132, about 66% of full screen height) uploaded; then it scrolls to the right by
//      itself (auto-scroll X, speed 3 = 1 pixel per 2 frames)
// After that it takes commands on the USB serial port (115200 baud, end with Enter, h = help),
// also for the hardware scrolling of the VIC (version 0x05): screen offset, auto-scroll and the
// VIC-II fine scroll.
//
// Bitmap value 0 shows the background colour ($D021), so "clear" writes 0 to the whole bitmap and
// the background register sets the colour of the empty screen.
//
// Files: XO4Vic.h / .cpp (SPI driver with bitmap functions), bmp_pic.h (picture and its CLUT).
#include "XO4Vic.h"
#include "bmp_pic.h"

using namespace vic;

XO4Vic vicChip;                                   // CS D4, IRQ D5, 12 MHz

static const uint32_t clut0[16] = {               // VIC-II colours (Pepto)
    0x000000, 0xFFFFFF, 0x68372B, 0x70A4B2, 0x6F3D86, 0x588D43, 0x352879, 0xB8C76F,
    0x6F4F25, 0x433900, 0x9A6759, 0x444444, 0x6C6C6C, 0x9AD284, 0x6C5EB5, 0x959595
};

static char line[64];
static uint8_t lineLen = 0;

// ==================================================================== 1. shapes on white

static void bitmapSetup()
{
    vicChip.enableSprites(0x00);
    vicChip.writeReg(R_CR3, 0x00);                // no CLUT swap, no overlay
    vicChip.writeReg(R_CLUTSEL, 0x00);            // graphics, text and border on CLUT0 (boot: CLUT3)
    vicChip.setMode(XO4Vic::BITMAP);              // mode 1: CR1 0x3B, CR2 0x08 (fine scroll 0)
    vicChip.setAutoScrollX(0);                    // no scrolling
    vicChip.setAutoScrollY(0);
    vicChip.setOffset(0, 0);
}

static void drawShapes()
{
    uint32_t t0 = millis();
    bitmapSetup();
    vicChip.loadPalette(0, clut0);
    vicChip.setBorder(LIGHT_GREY);
    vicChip.setBackground(WHITE);                 // white background
    vicChip.bmClear();                            // whole bitmap 0 = background colour

    // frame around the screen
    vicChip.bmRect(0, 0, 320, 200, DARK_GREY);

    // lines: a fan from the top left corner, every line in another colour
    static const uint8_t fan[] = { RED, ORANGE, YELLOW, GREEN, LIGHT_GREEN, CYAN, LIGHT_BLUE, BLUE,
                                   PURPLE, LIGHT_RED, BROWN, DARK_GREY };
    for (uint8_t i = 0; i < sizeof(fan); i++)
        vicChip.bmLine(4, 4, 4 + i * 14, 120, fan[i]);
    for (uint8_t i = 0; i < 6; i++)                 // and a few to the right
        vicChip.bmLine(4, 4, 170, 120 - i * 20, fan[(i + 4) % sizeof(fan)]);

    // squares: nested outlines, top right
    static const uint8_t sq[] = { BLUE, RED, GREEN, PURPLE, ORANGE };
    for (uint8_t i = 0; i < 5; i++)
        vicChip.bmRect(196 + i * 8, 8 + i * 8, 112 - i * 16, 112 - i * 16, sq[i]);
    vicChip.bmFillRect(244, 56, 16, 16, CYAN);

    // filled squares: a row at the bottom
    static const uint8_t fs[] = { RED, ORANGE, YELLOW, GREEN, CYAN, BLUE, PURPLE, BROWN };
    for (uint8_t i = 0; i < 8; i++)
        vicChip.bmFillRect(8 + i * 26, 168, 22, 22, fs[i]);

    // filled triangles
    vicChip.bmFillTriangle(20, 160, 60, 128, 100, 160, LIGHT_BLUE);
    vicChip.bmFillTriangle(110, 125, 175, 160, 120, 162, LIGHT_GREEN);
    vicChip.bmFillTriangle(225, 190, 312, 130, 312, 190, RED);
    vicChip.bmFillTriangle(230, 128, 300, 128, 265, 160, YELLOW);
    vicChip.bmLine(225, 190, 312, 130, DARK_GREY);  // edge line over the red triangle

    Serial.print(F("shapes drawn in ")); Serial.print(millis() - t0); Serial.println(F(" ms"));
}

// ==================================================================== 2. picture on black

static void showPicture()
{
    uint32_t t0 = millis();
    bitmapSetup();
    vicChip.setBorder(BLACK);
    vicChip.setBackground(0);                     // entry 0 = black in both colour tables
    vicChip.bmClear();
    vicChip.loadPalette(0, pic_clut);             // the colours of the picture
    int x0 = ((320 - PIC_W) / 2) & ~1, y0 = (200 - PIC_H) / 2;
    vicChip.bmWriteRows(x0, y0, PIC_W, PIC_H, &pic_bmp[0][0]);
    Serial.print(F("picture ")); Serial.print(PIC_W); Serial.print('x'); Serial.print(PIC_H);
    Serial.print(F(" uploaded in ")); Serial.print(millis() - t0); Serial.println(F(" ms"));
    // the picture moves to the right by itself: OFFSETX counts down, speed 3 (1 pixel per 2 frames)
    vicChip.setAutoScrollX(AUTO_NEG | 3);
    Serial.println(F("auto-scroll to the right, speed 3 (s = stop)"));
}

static void runAll()
{
    drawShapes();
    delay(3000);
    showPicture();
}

// ==================================================================== scrolling

// "a" speed argument: 0..15 as the register value, or -1..-7 for negative speed 1..7
static uint8_t autoValue(long v)
{
    if (v < 0) return (uint8_t)(AUTO_NEG | ((-v) & 7));
    return (uint8_t)(v & 15);
}

static void scrollInfo()
{
    Serial.print(F("OFFSETX ")); Serial.print(vicChip.offsetX());
    Serial.print(F(", OFFSETY ")); Serial.print(vicChip.offsetY());
    Serial.print(F(", AUTOSCROLLX 0x")); Serial.print(vicChip.readReg(R_AUTOSCROLLX), HEX);
    Serial.print(F(", AUTOSCROLLY 0x")); Serial.print(vicChip.readReg(R_AUTOSCROLLY), HEX);
    Serial.print(F(", XSCROLL ")); Serial.print(vicChip.readReg(R_CR2) & 7);
    Serial.print(F(", YSCROLL ")); Serial.println(vicChip.readReg(R_CR1) & 7);
}

// ==================================================================== serial commands

static void help()
{
    Serial.println(F("\nVIC_Graphics - graphics test - commands (end each with Enter):"));
    Serial.println(F("  h, ?   this help"));
    Serial.println(F("  r      run the test again (shapes, 3 s, picture)"));
    Serial.println(F("  1      shapes on white"));
    Serial.println(F("  2      picture on black (auto-scrolls to the right, speed 3)"));
    Serial.println(F("  i      information"));
    Serial.println(F("  o X Y  screen offset (OFFSETX 0-319, OFFSETY 0-199; the picture wraps)"));
    Serial.println(F("  a X Y  auto-scroll speed X and Y: 0 off, 1-7 positive, -1..-7 negative"));
    Serial.println(F("         (1 = 1 pixel per 8 frames ... 4 = 1 per frame ... 7 = 8 per frame)"));
    Serial.println(F("  f X Y  VIC-II fine scroll XSCROLL 0-7, YSCROLL 0-7 (3 = no shift)"));
    Serial.println(F("  s      stop: auto-scroll off, offset 0, fine scroll 0 / 3"));
    Serial.println(F("  p      show the scroll registers"));
}

static void info()
{
    Serial.print(F("VIC version 0x"));  Serial.print(vicChip.version(), HEX);
    Serial.print(F(", CR1 0x"));        Serial.print(vicChip.readReg(R_CR1), HEX);
    Serial.print(F(", CR2 0x"));        Serial.print(vicChip.readReg(R_CR2), HEX);
    Serial.print(F(", CR3 0x"));        Serial.print(vicChip.readReg(R_CR3), HEX);
    Serial.print(F(", border "));       Serial.print(vicChip.readReg(R_EC) & 15);
    Serial.print(F(", background "));   Serial.println(vicChip.readReg(R_B0C) & 15);
    Serial.print(F("VIC-II version 0x")); Serial.print(vicChip.vicVersion(), HEX);
    Serial.print(F(", CAPS 0x")); Serial.print(vicChip.caps(), HEX);
    Serial.println((vicChip.caps() & CAPS_SCROLL) ? F(" (hardware scrolling)") : F(" (no hardware scrolling: old VIC)"));
    scrollInfo();
    // read back the middle row of the picture area and compare
    int x0 = ((320 - PIC_W) / 2) & ~1, y0 = (200 - PIC_H) / 2;
    static uint8_t r[PIC_BPR];
    uint16_t a = BITMAP + (y0 + PIC_H / 2) * 160 + x0 / 2;
    vicChip.readMem(a, r, PIC_BPR);
    int bad = -1, nbad = 0;
    for (int i = 0; i < PIC_BPR; i++) if (r[i] != pic_bmp[PIC_H / 2][i]) { if (bad < 0) bad = i; nbad++; }
    if (bad < 0) { Serial.println(F("bitmap row: picture read back OK")); return; }
    Serial.print(F("bitmap row at 0x")); Serial.print(a, HEX); Serial.print(F(": ")); Serial.print(nbad);
    Serial.print(F(" of ")); Serial.print(PIC_BPR); Serial.print(F(" bytes differ, first at ")); Serial.println(bad);
    int s = bad > 4 ? bad - 4 : 0;
    Serial.print(F("  read:    "));
    for (int i = s; i < s + 16 && i < PIC_BPR; i++) { Serial.print(r[i] < 16 ? " 0" : " "); Serial.print(r[i], HEX); }
    Serial.print(F("\n  expected:"));
    for (int i = s; i < s + 16 && i < PIC_BPR; i++) { uint8_t e = pic_bmp[PIC_H / 2][i]; Serial.print(e < 16 ? " 0" : " "); Serial.print(e, HEX); }
    Serial.println();
}

static void command(char *l)
{
    while (*l == ' ') l++;
    char c = (char)tolower(*l);
    switch (c) {
    case 0: break;
    case 'h': case '?': help(); break;
    case 'r': runAll(); break;
    case '1': drawShapes(); break;
    case '2': showPicture(); break;
    case 'i': info(); break;
    case 'o': case 'a': case 'f': {
        char *p = l + 1;
        long x = strtol(p, &p, 10), y = strtol(p, &p, 10);
        if (c == 'o') vicChip.setOffset((uint16_t)x, (uint16_t)y);
        else if (c == 'a') { vicChip.setAutoScrollX(autoValue(x)); vicChip.setAutoScrollY(autoValue(y)); }
        else vicChip.setFineScroll((uint8_t)x, (uint8_t)y);
        scrollInfo();
        break;
    }
    case 's':
        vicChip.setAutoScrollX(0); vicChip.setAutoScrollY(0);
        vicChip.setOffset(0, 0); vicChip.setFineScroll(0, 3);
        scrollInfo();
        break;
    case 'p': scrollInfo(); break;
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

    Serial.println(F("\nMKR XO4 Companion - VIC_Graphics: VIC graphics test (mode 1, 320 x 200 x 4)"));
    while (!vicChip.begin()) {
        Serial.println(F("VIC not found (ID XO4C), retry in 1 s"));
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
}

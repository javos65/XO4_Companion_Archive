// VIC_Sprites.ino - the MARIO demo: MKR1000 sprite test of the VIC in the MachXO4 Companion chip.
//
// Design 0x2B: the XO4 cpu6510 (fw6510 1.1) shows the boot screen (text and border on CLUT3) and
// then leaves the VIC alone; this sketch sets every register it relies on itself, over SPI.
//   - text mode (mode 0) with text examples in the upper part; the bottom part stays open;
//     black border, dark blue background, golden text (CLUT0 = gold tones, entry 6 = dark blue)
//   - one sprite (slot 0, 24 x 21, 4 bits per pixel, 0 = transparent, colours in CLUT1) shows 6 poses:
//     standing left / right, walking left 1 / 2, walking right 1 / 2 (made by mkr/scripts/mkspr.ps1)
//   - the pose images stay in the MKR flash; when the pose changes the new image (252 bytes, about
//     0.36 ms over SPI) is uploaded into slot 0 just after the display window (no tearing);
//     X and Y expanded (48 x 42)
//   - at start-up the man walks in from the left border to the middle and stops
//   - keys [ and ] move him left / right (no Enter needed), one step per received key (com_term.ps1 sends them for the held left / right arrow keys): while walking the two walking sprites
//     alternate, when he stops the standing sprite of that direction is shown; he stops at the
//     left and right edge of the screen
//   - space: jump with walking pose 1 (legs wide) in the air; from standing straight up and down,
//     held arrow keys move and turn him in the air too, and he walks on after landing
//   - t: terminal mode, typed text goes to rows 2-13; ESC ends it
// Serial port: 115200 baud. In game mode every key acts at once (no Enter); the terminal script
// sends keys at once by default; in game mode the sketch switches on its game keys (held left / right arrow keys sent as [ ]
// every 30 ms) and switches them off in terminal mode.
//
// Files: XO4Vic.h / .cpp (SPI driver with sprite functions), font_c64.h, spr_man.h.
#include "XO4Vic.h"
#include "font_c64.h"
#include "spr_man.h"

using namespace vic;

XO4Vic vicChip;                                   // CS D4, IRQ D5, 12 MHz

static const uint32_t pepto[16] = {               // VIC-II colours (Pepto)
    0x000000, 0xFFFFFF, 0x68372B, 0x70A4B2, 0x6F3D86, 0x588D43, 0x352879, 0xB8C76F,
    0x6F4F25, 0x433900, 0x9A6759, 0x444444, 0x6C6C6C, 0x9AD284, 0x6C5EB5, 0x959595
};
const uint32_t DARK_BLUE_RGB = 0x0A0A50;          // screen background (CLUT0 entry 6)
static uint32_t clut0[16];                        // golden text colours, made in makeGold()

// CLUT0 for the text: every VIC-II colour becomes a gold tone of the same brightness (as the gold
// monitor of VIC_Text); entry 0 stays black (border) and entry 6 (blue) becomes dark blue
// (background), so only the text is golden
static void makeGold()
{
    for (uint8_t i = 0; i < 16; i++) {
        uint32_t r = (pepto[i] >> 16) & 0xFF, g = (pepto[i] >> 8) & 0xFF, b = pepto[i] & 0xFF;
        uint32_t y = (299 * r + 587 * g + 114 * b) / 1000;
        clut0[i] = (y << 16) | ((y * 200 / 255) << 8) | (y * 60 / 255);
    }
    clut0[BLUE] = DARK_BLUE_RGB;
}

// ---- the man
const int MAN_Y    = 251 - 42;                    // feet on the bottom line of the window (Y 51..250)
const int MAN_MINX = 24 - 2 * (SPR_BODY_X0 - 1);  // leftmost: figure at the left window edge
const int MAN_MAXX = 344 - 2 * (SPR_BODY_X1 + 1); // rightmost: figure at the right window edge
const int MAN_MID  = 24 + 160 - 24;               // middle of the screen
const int STEP     = 2;                           // X per frame of the walk-in
const uint8_t PHASE_FRAMES = 6;                   // frames per walking phase of the walk-in

static int  manX = 0;
static bool manRight = true;                      // facing right
// Real-time key walking: every [ or ] received changes the position at once by KEY_STEP, on the
// ground and in the air alike; nothing is queued and no timer moves him. The next video frame shows
// the new position. The walking legs change every PHASE_KEYS keys; with no key in the last frames
// he shows the standing sprite. The terminal script (com_term.ps1, game keys) sends [ or ] for as
// long as the key is held, also while space is pressed.
const int KEY_STEP = 2;                           // X per received key
const uint8_t PHASE_KEYS = 6;                     // keys per walking phase
const uint8_t IDLE_FRAMES = 4;                    // frames without a key before the standing sprite
static uint8_t keyCnt = 0;
static uint8_t idle = IDLE_FRAMES;                // frames since the last key
static uint8_t frameCnt = 0;
static bool phase2 = false;
static int8_t shown = -1;                         // pose in sprite slot 0 (-1: none yet)

// ---- jump (space): Y offset in 1/16 line, start speed 6.5 lines/frame, gravity 0.5 line/frame^2
//      -> about 42 lines high (one sprite height), 26 frames (0.4 s) in the air
const int JUMP_V0 = 104, GRAVITY = 8;
static bool jumping = false;
static int  jumpY = 0, jumpV = 0;

// game keys of the terminal script: on in game mode, off in terminal mode (not shown by the script)
static void gameKeys(bool on)
{
    Serial.print(on ? F("\x1B]GK1\x07") : F("\x1B]GK0\x07"));
}

// ---- text / terminal
const uint8_t TXT_TOP = 2, TXT_BOT = 13;          // terminal rows; rows 14-24 stay open for the man
static bool terminalMode = false;
static bool lastCR = false;

// ==================================================================== set-up and text

static void titleBar(const char *text)
{
    char buf[41];
    snprintf(buf, sizeof(buf), " %-39s", text);
    vicChip.printAt(0, 0, buf, YELLOW, true);    // reverse video: bright gold bar
}

static void textPage()
{
    vicChip.showCursor(false);
    vicChip.setScrollTop(0);
    vicChip.setScrollBottom(24);
    vicChip.setTextColour(LIGHT_BLUE);
    vicChip.clear(LIGHT_BLUE);
    titleBar("MARIO DEMO - SPRITES");
    vicChip.printAt(0, 2, "8 SPRITES OF 24 X 21 PIXELS, 16 COLOURS", WHITE);
    vicChip.printAt(0, 3, "FROM CLUT1, COLOUR 0 = TRANSPARENT.", WHITE);
    vicChip.printAt(0, 5, "THE MAN IS 1 SPRITE (X/Y EXPANDED),", LIGHT_GREEN);
    vicChip.printAt(2, 6, "6 POSES: STANDING, WALKING 1 + 2,", CYAN);
    vicChip.printAt(2, 7, "LEFT AND RIGHT. A NEW POSE IS SENT", CYAN);
    vicChip.printAt(2, 8, "OVER SPI ONLY WHEN IT CHANGES.", CYAN);
    vicChip.printAt(0, 10, "KEYS:  ARROW LEFT / RIGHT = WALK", YELLOW);
    vicChip.printAt(0, 11, "SPACE = JUMP,  T = TERMINAL", YELLOW);
    vicChip.printAt(0, 13, "READY.", LIGHT_BLUE);
}

static void vicSetup()
{
    vicChip.resetSprites();                       // all off, X bit 8 clear, in front, colour mode
    vicChip.writeReg(R_CR3, 0x00);
    vicChip.writeReg(R_CLUTSEL, 0x00);            // text, graphics and border on CLUT0 (boot: CLUT3)
    for (uint8_t n = 0; n < 8; n++) vicChip.setSpriteClut(n, 1);   // all sprites on CLUT1
    vicChip.setSpriteRelative(0x00);              // sprites in screen coordinates
    vicChip.setMode(XO4Vic::TEXT);
    vicChip.setBorder(BLACK);
    vicChip.setBackground(BLUE);                  // entry 6 = dark blue
    vicChip.loadFont(font_c64);
    makeGold();
    vicChip.loadPalette(0, clut0);                // golden text colours
    vicChip.loadPalette(1, spr_clut);             // sprite colours
    vicChip.setSpriteExpand(0x01, 0x01);         // the man: sprite 0, its image is sent per pose
}

// ==================================================================== the man

static void showMan(bool walkPose)
{
    int8_t s;
    if (jumping)       s = manRight ? SPR_WALK_R1 : SPR_WALK_L1;       // legs wide in the air
    else if (walkPose) s = manRight ? (phase2 ? SPR_WALK_R2 : SPR_WALK_R1) : (phase2 ? SPR_WALK_L2 : SPR_WALK_L1);
    else               s = manRight ? SPR_STAND_R : SPR_STAND_L;
    // called just after the display window (frame step): the image and position change in the
    // blank, so the next frame shows them complete
    bool first = shown < 0;
    if (s != shown) { vicChip.loadSprite(0, spr_data[s]); shown = s; }   // new pose: 252 bytes into slot 0
    vicChip.setSpritePos(0, manX, MAN_Y - (jumpY >> 4));
    if (first) vicChip.enableSprites(0x01);                    // on once image and position are set
}

// one video frame of the man: show the position the keys made, the jump arc
static void manTick()
{
    if (jumping) {
        jumpY += jumpV;
        jumpV -= GRAVITY;
        if (jumpY <= 0) { jumpY = 0; jumping = false; }
    }
    if (idle < IDLE_FRAMES) idle++;
    bool walkPose = idle < IDLE_FRAMES;                          // keys are coming in
    if (!walkPose) { keyCnt = 0; phase2 = false; }
    showMan(walkPose);
}

// [ or ]: moves him at once, also in the air; the opposite key turns him; blocked at the edges
static void walkKey(bool right)
{
    manRight = right;
    manX += right ? KEY_STEP : -KEY_STEP;
    if (manX < MAN_MINX) manX = MAN_MINX;
    if (manX > MAN_MAXX) manX = MAN_MAXX;
    if (++keyCnt >= PHASE_KEYS) { keyCnt = 0; phase2 = !phase2; }
    idle = 0;
}

static void jumpKey()
{
    if (jumping) return;
    jumping = true;
    jumpY = 0; jumpV = JUMP_V0;
}

static void walkIn()
{
    // enter from the left border (the window hides the part in the border) to the middle
    manX = 0; manRight = true; shown = -1;
    jumping = false; jumpY = 0; keyCnt = 0; idle = IDLE_FRAMES;
    while (manX < MAN_MID) {
        vicChip.waitVBlank();
        manX += STEP;
        if (manX > MAN_MID) manX = MAN_MID;
        if (++frameCnt >= PHASE_FRAMES) { frameCnt = 0; phase2 = !phase2; }
        showMan(true);
    }
    frameCnt = 0; phase2 = false;
    showMan(false);                                              // standing, facing right
}

// ==================================================================== terminal

static void startTerminal()
{
    terminalMode = true;
    lastCR = false;
    vicChip.fillRect(0, TXT_TOP, 40, TXT_BOT - TXT_TOP + 1, ' ', LIGHT_BLUE);
    titleBar("TERMINAL - ESC ENDS");
    vicChip.setScrollTop(TXT_TOP);
    vicChip.setScrollBottom(TXT_BOT);
    vicChip.setTextColour(WHITE);
    vicChip.setCursor(0, TXT_TOP);
    vicChip.showCursor(true);
    gameKeys(false);
    Serial.println(F("terminal mode: typed text goes to the screen (rows 2-13); ESC ends it"));
}

static void endTerminal()
{
    terminalMode = false;
    vicChip.showCursor(false);
    titleBar("MARIO DEMO - SPRITES");
    gameKeys(true);
    Serial.println(F("\nback to the walking man (arrow keys, h = help)"));
}

static void terminalChar(char ch)
{
    if (ch == 0x1B) { endTerminal(); return; }
    if (ch == '\n' && lastCR) { lastCR = false; return; }
    lastCR = (ch == '\r');
    if (ch == '\r' || ch == '\n') { vicChip.write('\n'); return; }
    if (ch == 0x08 || ch == 0x7F) { vicChip.backspace(); return; }
    if (ch >= 0x20 && ch < 0x7F) vicChip.write((uint8_t)ch);
}

// ==================================================================== serial commands

static void help()
{
    Serial.println(F("\nMARIO demo - keys (act at once, no Enter; terminal script in key mode):"));
    Serial.println(F("  arrow left / right  walk (sent as [ ] by com_term.ps1; hold to keep walking)"));
    Serial.println(F("  space  jump; the arrow keys also move and turn him in the air"));
    Serial.println(F("  [ ]    one step left / right per key (any terminal)"));
    Serial.println(F("  t      terminal mode (text in rows 2-13), ESC ends it"));
    Serial.println(F("  r      restart: text page, man walks in again"));
    Serial.println(F("  i      information"));
    Serial.println(F("  s      SPI speed of a sprite update"));
    Serial.println(F("  h, ?   this help"));
}

static void info()
{
    Serial.print(F("VIC version 0x")); Serial.print(vicChip.version(), HEX);
    Serial.print(F(", CR1 0x"));       Serial.print(vicChip.readReg(R_CR1), HEX);
    Serial.print(F(", sprites on 0x")); Serial.print(vicChip.readReg(0x15), HEX);
    Serial.print(F(", X exp 0x"));     Serial.print(vicChip.readReg(0x1D), HEX);
    Serial.print(F(", Y exp 0x"));     Serial.println(vicChip.readReg(0x17), HEX);
    Serial.print(F("man X ")); Serial.print(manX); Serial.print(F(" (")); Serial.print(MAN_MINX);
    Serial.print(F("..")); Serial.print(MAN_MAXX); Serial.print(F("), Y ")); Serial.print(MAN_Y);
    Serial.print(manRight ? F(", facing right") : F(", facing left"));
    Serial.print(F(", pose ")); Serial.println(shown);
    uint8_t r[12];
    vicChip.readMem(SPRITES + 12 * 10, r, 12);           // slot 0, line 10
    Serial.println(shown >= 0 && memcmp(r, &spr_data[shown][120], 12) ? F("sprite data: MISMATCH") : F("sprite data: read back OK"));
}

// s: SPI speed of a sprite update. Uploads a full sprite (252 bytes) 100 times into the unused slot 7
// (not shown, so the screen does not change) and writes a sprite position 100 times.
static void spriteSpeed()
{
    const int N = 100;
    uint32_t t0 = micros();
    for (int i = 0; i < N; i++) vicChip.loadSprite(7, spr_data[i % 6]);
    uint32_t tl = micros() - t0;
    t0 = micros();
    for (int i = 0; i < N; i++) vicChip.setSpritePos(7, 100 + (i & 1), 100);
    uint32_t tp = micros() - t0;
    uint32_t us = tl / N;                                       // per sprite upload
    Serial.print(F("sprite upload (252 bytes): ")); Serial.print(us); Serial.print(F(" us = "));
    Serial.print(252000UL / (us ? us : 1)); Serial.print(F(" kB/s, "));
    Serial.print(15385UL / (us ? us : 1)); Serial.println(F(" uploads per frame (65 Hz)"));
    Serial.print(F("sprite position write: ")); Serial.print(tp / N); Serial.println(F(" us"));
}

static void restart()
{
    vicSetup();
    textPage();
    walkIn();
    gameKeys(true);
}

static void command(char *l)
{
    while (*l == ' ') l++;
    char c = (char)tolower(*l);
    switch (c) {
    case 0: break;
    case 'h': case '?': help(); break;
    case 't': startTerminal(); break;
    case 'r': restart(); Serial.println(F("restarted")); break;
    case 'i': info(); break;
    case 's': spriteSpeed(); break;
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

    Serial.println(F("\nMKR XO4 Companion - VIC_Sprites: the MARIO demo (VIC sprites)"));
    while (!vicChip.begin()) {
        Serial.println(F("VIC not found (ID XO4C), retry in 1 s"));
        delay(1000);
    }
    restart();
    help();
}

void loop()
{
    while (Serial.available()) {
        char ch = (char)Serial.read();
        if (terminalMode) { terminalChar(ch); continue; }
        // game mode: every key acts at once, no Enter needed (CR / LF are ignored)
        if (ch == '[')      walkKey(false);
        else if (ch == ']') walkKey(true);
        else if (ch == ' ') jumpKey();
        else if (ch > ' ' && ch < 0x7F) { char l[2] = { ch, 0 }; command(l); }
    }
    // one step of the man per video frame (also in terminal mode he finishes his steps)
    static uint8_t fPrev = 0;
    uint8_t f = vicChip.frame();
    if (f != fPrev) { fPrev = f; manTick(); }
    if (terminalMode) vicChip.blinkCursor();
}

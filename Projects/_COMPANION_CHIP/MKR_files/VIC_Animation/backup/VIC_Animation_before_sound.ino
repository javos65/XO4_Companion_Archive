// VIC_Animation.ino - MKR1000: logo animation on the VIC (bitmap mode 1, 320 x 200 x 4) of the
// MachXO4 Companion chip.
//
// Design 0x2B: this sketch sets every VIC register and colour table it relies on itself, over SPI.
//
// The animation:
//   1. black screen and black border; 8 sprites (the 8 outer blocks of the 3 x 3 logo blocks) fly
//      in the pixel column of their place in the logo: the white blocks from the top down, the
//      yellow ones from the bottom up, wrapping around (the border hides them). Each block has its
//      own speed, so all 8 move separately: FAST_MS (3 s) fast (8-12 pixels per frame, they streak
//      over the screen), then in SLOW_MS (2 s) they slow down to END_SPEED and stop exactly on
//      their place, all 8 at the same moment
//   2. at once the blocks image (all 9 blocks) in the bitmap at exactly the same place, sprites off
//   3. after 0.5 s the name, after another 0.25 s the sub line ("SEMICONDUCTOR")
//   4. the complete logo stays HOLD_MS (20 s), then the animation starts again (repeating)
// The logo is 1:1 (not scaled) and centred on the screen. On the USB serial port (115200 baud):
// r starts the animation again at once.
//
// Files: XO4Vic.h / .cpp (SPI driver), logo.h (made by mkr/scripts/mklogo.py from
// mkr/scripts/images/lattice_logo.png: the three images, the two block sprites, the colour table
// and the place of each block).
#include "XO4Vic.h"
#include "logo.h"

using namespace vic;

XO4Vic vicChip;                                   // CS D4, IRQ D5, 12 MHz

const int FPS = 60;                               // VIC frames per second (640 x 480, 60 Hz)
const int FAST_FR = 3 * FPS;                      // FAST_MS: 3 s at full speed
const int SLOW_FR = 2 * FPS;                      // SLOW_MS: 2 s slowing down, then on their place
const float END_SPEED = 2.0f;                     // pixels per frame at the moment they stop
static const float fastSpeed[8] = { 12.0f, 9.0f, 11.0f, 8.0f, 10.5f, 12.5f, 9.5f, 11.5f };   // per block
const uint32_t NAME_MS = 500;                     // blocks complete -> name
const uint32_t SUB_MS = 250;                      // name -> sub line
const uint32_t HOLD_MS = 20000;                   // complete logo shown, then the animation again

// VIC-II sprite coordinates: X 24 / Y 51 = top-left of the 320 x 200 window. Sprites are only
// shown inside the window, so Y 30 (just above) to 251 (just below) is one loop.
const int SPR_X0 = 24, SPR_Y0 = 51;
const int Y_TOP = SPR_Y0 - 21, Y_LOOP = 200 + 21 + 1;   // Y_TOP .. Y_TOP + Y_LOOP - 1

struct Flyer {
    int x;                                        // VIC-II X (fixed: the block's column)
    int target;                                   // VIC-II Y of its place in the logo
    int8_t dir;                                   // +1 down (white), -1 up (yellow)
    float vf;                                     // fast speed, pixels per frame
};
static Flyer fly[8];

static int wrapY(long y)
{
    y = (y - Y_TOP) % Y_LOOP;
    if (y < 0) y += Y_LOOP;
    return (int)(y + Y_TOP);
}

// Distance still to go, rem frames before the stop: the last SLOW_FR frames the speed goes down
// linearly from vf to END_SPEED, before that it is vf. The position follows from the frame count,
// so a missed frame changes nothing and every block stops on its place at the same frame.
static float distLeft(const Flyer &s, int rem)
{
    if (rem <= SLOW_FR)
        return END_SPEED * rem + (s.vf - END_SPEED) * rem * rem / (2.0f * SLOW_FR);
    return END_SPEED * SLOW_FR + (s.vf - END_SPEED) * SLOW_FR / 2.0f + s.vf * (rem - SLOW_FR);
}

static int flyerY(const Flyer &s, int rem)
{
    return wrapY(s.target - s.dir * lroundf(distLeft(s, rem)));
}

// ==================================================================== screen set-up

static void screenSetup()
{
    vicChip.setDisplay(false);
    vicChip.resetSprites();                       // all off, X bit 8 clear, in front of the bitmap
    vicChip.setSpriteExpand(0, 0);
    vicChip.setSpriteRelative(0x00);              // screen coordinates
    vicChip.writeReg(R_CR3, 0x00);                // no CLUT swap, no overlay, no hires
    vicChip.writeReg(R_CLUTSEL, 0x00);            // graphics, text and border on CLUT0
    vicChip.writeReg(R_SPRCLUTA, 0x55);           // sprites 0-7 on CLUT1
    vicChip.writeReg(R_SPRCLUTB, 0x55);
    vicChip.setMode(XO4Vic::BITMAP);              // mode 1, offsets 0, auto-scroll off, fine scroll 0 / 3
    vicChip.setAutoScrollX(0);
    vicChip.setAutoScrollY(0);
    vicChip.setOffset(0, 0);
    vicChip.loadPalette(0, logo_clut);            // entry 0 = black
    vicChip.loadPalette(1, logo_clut);            // the same for the sprites (0 = transparent)
    vicChip.setBorder(0);
    vicChip.setBackground(0);
    vicChip.bmClear();                            // whole bitmap 0 = black
    vicChip.setDisplay(true);
}

static void drawImage(int x, int y, int w, int h, const uint8_t *data)
{
    vicChip.bmWriteRows(x, y, w, h, data);
}

// ==================================================================== animation

static void runAnimation()
{
    screenSetup();

    // the 8 outer blocks (all but the middle one) as sprites 0-7
    const int TOTAL_FR = FAST_FR + SLOW_FR;
    uint8_t n = 0;
    for (uint8_t b = 0; b < 9; b++) {
        const LogoBlock &lb = logo_blocks[b];
        if (lb.row == 1 && lb.col == 1) continue;
        fly[n].x = SPR_X0 + lb.x;
        fly[n].dir = lb.yellow ? -1 : 1;
        fly[n].target = SPR_Y0 + lb.y;
        fly[n].vf = fastSpeed[n];
        vicChip.loadSprite(n, lb.yellow ? spr_yellow : spr_white);
        vicChip.setSpritePos(n, fly[n].x, flyerY(fly[n], TOTAL_FR));
        n++;
    }
    vicChip.waitVBlank();
    vicChip.enableSprites(0xFF);
    Serial.println(F("blocks: 3 s fast, 2 s slowing down, then on their place"));

    int done = 0;                                 // frames since the start
    uint8_t fPrev = vicChip.frame();
    while (done < TOTAL_FR) {
        uint8_t f = vicChip.frame();
        if (f == fPrev) continue;
        done += (uint8_t)(f - fPrev);             // also counts a missed frame
        fPrev = f;
        int rem = TOTAL_FR - done;
        if (rem < 0) rem = 0;
        for (uint8_t i = 0; i < 8; i++) vicChip.setSpritePos(i, fly[i].x, flyerY(fly[i], rem));
    }

    // all 8 on their place: at once the 9 blocks in the bitmap (under the sprites), sprites off
    drawImage(LOGO_BLOCKS_X, LOGO_BLOCKS_Y, LOGO_BLOCKS_W, LOGO_BLOCKS_H, &logo_img_blocks[0][0]);
    vicChip.waitVBlank();
    vicChip.enableSprites(0x00);
    Serial.println(F("logo blocks"));

    delay(NAME_MS);
    drawImage(LOGO_NAME_X, LOGO_NAME_Y, LOGO_NAME_W, LOGO_NAME_H, &logo_img_name[0][0]);
    Serial.println(F("name"));

    delay(SUB_MS);
    drawImage(LOGO_SUB_X, LOGO_SUB_Y, LOGO_SUB_W, LOGO_SUB_H, &logo_img_sub[0][0]);
    Serial.println(F("sub line - logo complete, again in 20 s (r = now)"));
}

static uint32_t doneMs = 0;                       // time the logo was complete

// ==================================================================== setup / loop

void setup()
{
    Serial.begin(115200);
    uint32_t t0 = millis();
    while (!Serial && millis() - t0 < 2000) {}

    Serial.println(F("\nMKR XO4 Companion - VIC_Animation: logo animation (mode 1, 320 x 200 x 4)"));
    while (!vicChip.begin()) {
        Serial.println(F("VIC not found (ID XO4C), retry in 1 s"));
        delay(1000);
    }
    runAnimation();
    doneMs = millis();
}

void loop()
{
    bool again = millis() - doneMs >= HOLD_MS;    // the complete logo stays 20 s, then again
    while (Serial.available()) {
        char ch = (char)Serial.read();
        if (ch == 'r' || ch == 'R') again = true;
    }
    if (again) {
        runAnimation();
        doneMs = millis();
    }
}

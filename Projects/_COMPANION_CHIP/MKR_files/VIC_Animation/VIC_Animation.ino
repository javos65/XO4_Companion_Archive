// VIC_Animation.ino - MKR1000: logo animation on the VIC (bitmap mode 1, 320 x 200 x 4) of the
// MachXO4 Companion chip.
//
// Design 0x2B: this sketch sets every VIC register and colour table it relies on itself, over SPI.
//
// The animation:
//   1. black screen and black border; 8 sprites (the 8 outer blocks of the 3 x 3 logo blocks) fly
//      in the pixel column of their place in the logo: the white blocks from the top down, the
//      yellow ones from the bottom up, wrapping around (the border hides them). Each block has its
//      own speed (8-12.5 pixels per frame, they streak over the screen) and its own landing time:
//      1.2 s fast, then in 0.2 s all slow down a little (to 3/4 of their speed), and then they stick
//      on their place one by one, in a random order, every 0.1 s from 1.4 s to 2.1 s
//   2. 0.5 s after the last one is in place: the blocks image (all 9 blocks) in the bitmap at
//      exactly the same place, sprites off
//   3. after 0.5 s the name, after another 0.5 s the sub line ("SEMICONDUCTOR")
//   Sound (SID): a jet engine from high to lower pitch until the last block sticks, a noise burst for
//   every block that sticks; a short tone with an echo for the full logo (G#3), the name (C#3) and
//   the sub line (F#3)
//   4. 1 s later the Lattice Prompt logo below it, with thunder (crack, rolling rumble, echo; 3 s)
//   5. 0.5 s later, at the bottom, two centred dark grey lines: "XO4 PROMPT DEMONSTRATOR" and
//      "Vic-ii / Sid Companion chip for Arduino mkr" (drawn in the bitmap with a 6-pixel font)
//   6. the complete screen stays HOLD_MS (20 s), then the animation starts again (repeating)
// The logos are 1:1 (not scaled), centred horizontally; the Lattice logo 50 lines (25 % of the
// screen) above the centre, the Prompt logo 25 lines above the middle of the space below it.
// On the USB serial port (115200 baud): r starts the animation again at once.
//
// Files: XO4Vic.h / .cpp (SPI driver), XO4Sid.h / .cpp (SID driver), logo.h (made by mkr/scripts/mklogo.py from
// mkr/scripts/images/lattice_logo.png: the three images, the two block sprites, the colour table
// and the place of each block).
#include "XO4Vic.h"
#include "XO4Sid.h"
#include "logo.h"

using namespace vic;

struct Flyer;                                     // for the prototypes the Arduino IDE generates

XO4Vic vicChip;                                   // CS D4, IRQ D5, 12 MHz

const int FPS = 60;                               // VIC frames per second (640 x 480, 60 Hz)
const int FAST_FR = 72;                           // 1.2 s at full speed
const int SLOW_FR = 12;                           // then all slow down a little, in 0.2 s
const float SLOW_FACTOR = 0.75f;                  // to 3/4 of their speed (6-9.4 pixels per frame)
const int FIRST_FR = FAST_FR + SLOW_FR;           // the first block sticks on its place after 1.4 s
const int GAP_FR = FPS / 10;                      // then one every 0.1 s: the last after 2.1 s
static const float fastSpeed[8] = { 12.0f, 9.0f, 11.0f, 8.0f, 10.5f, 12.5f, 9.5f, 11.5f };   // per block
const uint32_t LOGO_MS = 500;                     // last block sticks -> full logo
const uint32_t NAME_MS = 500;                     // blocks complete -> name
const uint32_t SUB_MS = 500;                      // name -> sub line
const uint32_t PROMPT_MS = 1000;                  // sub line -> Prompt logo (with thunder)
const uint32_t TEXT_MS = 500;                     // Prompt logo -> the text lines at the bottom
const uint32_t HOLD_MS = 20000;                   // complete logo shown, then the animation again

// ==================================================================== sound (SID, direct writes)
// Jet engine while the blocks fly: voice 1 noise through the band / low pass filter (resonance) and
// voice 2 a triangle whine, both from high to lower pitch until the last block sticks (2.1 s;
// exponential sweep over a quarter of the original range in octaves), then gate off. Each block
// that sticks on its place: a short noise burst on voice 3. Then a short tone with an echo for each
// part of the logo: G#3 full logo, C#3 name, F#3 sub line, on voices 1 and 2 together (square +
// sawtooth on the same note: louder). Echo: the note again every ECHO_MS, each time with a lower
// master volume (the jet is quiet by then).
XO4Sid sndChip;                                   // same CS D4 and SPI bus (SPI target 1)
static bool sndOk = false;

const float JET_NOISE_HI = 0x5000, JET_NOISE_LO = 0x178D;   // noise FREQ register at start / at stop
const float JET_CUT_HI = 1800, JET_CUT_LO = 553;            // filter cut-off (11 bits)
const float JET_WHINE_HI = 2600, JET_WHINE_LO = 823;        // whine in Hz (end values twice 25 %
                                                            // lower: the sticks stand out)
const int JET_NOISE_SUS_END = 2;                  // jet noise sustain level at the end (of 15)
const uint16_t BURST_FREQ = 0x2800;               // noise burst: FREQ register
const uint8_t BURST_AD = 0x03, BURST_SR = 0x00;   // attack 2 ms, decay 72 ms to 0: a short burst
const float NOTE_CS3 = 138.59f, NOTE_FS3 = 185.00f, NOTE_GS3 = 207.65f;
const uint32_t ECHO_MS = 110;
static const uint8_t echoVol[] = { 15, 11, 8, 5, 3 };
const uint8_t TONE_AD = 0x06, TONE_SR = 0x03;     // attack 2 ms, decay 204 ms to 0, release 216 ms

static uint8_t  echoN = sizeof(echoVol);          // hits done
static uint32_t echoT = 0;
static bool     bangOn = false;                   // the bang sweep runs

static void burst()                               // a block sticks on its place
{
    if (!sndOk) return;
    sndChip.voice(2, BURST_FREQ, 0, BURST_AD, BURST_SR);
    sndChip.control(2, sid::NOISE);
    sndChip.control(2, sid::NOISE | sid::GATE);
}

static float sweep(float hi, float lo, float frac)    // frac 1 = start (high) .. 0 = stop (low)
{
    return lo * powf(hi / lo, frac);
}

static void jetStart()
{
    if (!sndOk) return;
    bangOn = false;
    sndChip.reset();
    sndChip.write(sid::R_RESFILT, 0xA1);          // resonance 10, voice 1 through the filter
    sndChip.volume(sid::BP | sid::LP | 15);
    sndChip.voice(0, (uint16_t)JET_NOISE_HI, 0, 0x60, 0xF3);   // noise: 0.2 s swell, full sustain
    sndChip.voice(1, sid::freq(JET_WHINE_HI), 0, 0x80, 0x73);  // whine: softer (sustain 7)
    sndChip.control(0, sid::NOISE | sid::GATE);
    sndChip.control(1, sid::TRIANGLE | sid::GATE);
}

static void jetFrame(float frac)
{
    if (!sndOk) return;
    uint16_t nf = (uint16_t)sweep(JET_NOISE_HI, JET_NOISE_LO, frac);
    uint16_t wf = sid::freq(sweep(JET_WHINE_HI, JET_WHINE_LO, frac));
    uint8_t r[9] = { (uint8_t)nf, (uint8_t)(nf >> 8) };        // voice 1 FREQ
    sndChip.writeRegs(0, r, 2);
    r[0] = (uint8_t)wf; r[1] = (uint8_t)(wf >> 8);
    sndChip.writeRegs(7, r, 2);                                // voice 2 FREQ
    sndChip.cutoff((uint16_t)sweep(JET_CUT_HI, JET_CUT_LO, frac));
    // the noise gets softer over the flight (sustain 15 -> JET_NOISE_SUS_END), so the bursts of the
    // blocks that stick stand out; the SID envelope follows a lower sustain level down (decay 0: 6 ms)
    uint8_t sus = (uint8_t)(JET_NOISE_SUS_END + lroundf((15 - JET_NOISE_SUS_END) * frac));
    sndChip.write(6, (uint8_t)((sus << 4) | 0x03));            // voice 1 SR
}

static void jetStop()
{
    if (!sndOk) return;
    sndChip.control(0, sid::NOISE);               // gate off: release (216 ms)
    sndChip.control(1, sid::TRIANGLE);
}

static void toneHit()
{
    sndChip.volume(sid::BP | sid::LP | echoVol[echoN]);
    sndChip.control(0, sid::PULSE);               // gate off / on: the envelopes start again
    sndChip.control(1, sid::SAWTOOTH);
    sndChip.control(0, sid::PULSE | sid::GATE);
    sndChip.control(1, sid::SAWTOOTH | sid::GATE);
    echoN++;
    echoT = millis();
}

static void tone(float hz)                        // voices 1 and 2 on the same note
{
    if (!sndOk) return;
    uint16_t f = sid::freq(hz);
    sndChip.write(sid::R_RESFILT, 0x00);          // no filter: the jet is over
    sndChip.voice(0, f, 0x800, TONE_AD, TONE_SR);   // square
    sndChip.voice(1, f, 0, TONE_AD, TONE_SR);       // sawtooth
    echoN = 0;
    toneHit();
}

// ---- thunder (the Prompt logo), about 3 s:
//   voice 3: the crack, bright noise (unfiltered), decay 0.2 s; echoes of it after 0.35, 0.7 and
//            1.05 s, then through the low pass filter: darker and softer, as from far away
//   voice 1: the rumble, low noise through the low pass filter, decay 3 s; every 25 ms the cut-off
//            and the noise pitch move at random around a falling middle (900 -> 150): it rolls
//   voice 2: a low triangle thump, 90 -> 30 Hz in 0.4 s, decay 0.75 s
const uint32_t THUNDER_MS = 3000;
static const uint16_t thunderEcho[] = { 350, 700, 1050 };   // ms after the crack
static uint32_t bangT = 0, bangStep = 0;
static uint8_t  bangEcho = 0;

static void crack(uint16_t freqReg, bool filtered)
{
    sndChip.write(sid::R_RESFILT, filtered ? 0x25 : 0x21);   // resonance 2, voice 1 (+ voice 3)
    sndChip.voice(2, freqReg, 0, 0x06, 0x00);
    sndChip.control(2, sid::NOISE);
    sndChip.control(2, sid::NOISE | sid::GATE);
}

static void bang()
{
    if (!sndOk) return;
    echoN = sizeof(echoVol);                      // no more tone echo hits
    sndChip.reset();
    sndChip.volume(sid::LP | 15);
    sndChip.cutoff(900);
    sndChip.voice(0, 0x0700, 0, 0x0C, 0x00);      // rumble: attack 2 ms, decay 3 s
    sndChip.voice(1, sid::freq(90), 0, 0x09, 0x00);   // thump: decay 0.75 s
    sndChip.control(0, sid::NOISE | sid::GATE);
    sndChip.control(1, sid::TRIANGLE | sid::GATE);
    crack(0xA000, false);
    bangOn = true;
    bangEcho = 0;
    bangT = bangStep = millis();
}

static void bangPoll()
{
    uint32_t now = millis(), t = now - bangT;
    if (t >= THUNDER_MS) {
        bangOn = false;
        sndChip.control(0, sid::NOISE);           // gate off: the rest fades out
        sndChip.control(1, sid::TRIANGLE);
        sndChip.control(2, sid::NOISE);
        return;
    }
    if (bangEcho < sizeof(thunderEcho) / sizeof(thunderEcho[0]) && t >= thunderEcho[bangEcho]) {
        crack(0x5000 - 0x1000 * bangEcho, true);  // each echo darker
        bangEcho++;
    }
    if (now - bangStep < 25) return;              // the roll: every 25 ms
    bangStep = now;
    float frac = 1.0f - (float)t / THUNDER_MS;    // 1 .. 0
    float mid = sweep(900, 150, frac);
    sndChip.cutoff((uint16_t)(mid * random(50, 151) / 100));
    uint16_t nf = (uint16_t)random(0x0400, 0x0A00);
    uint8_t r[2] = { (uint8_t)nf, (uint8_t)(nf >> 8) };
    sndChip.writeRegs(0, r, 2);                   // voice 1 FREQ (rumble)
    uint16_t tf = sid::freq(t < 400 ? sweep(90, 30, 1.0f - t / 400.0f) : 30);
    r[0] = (uint8_t)tf; r[1] = (uint8_t)(tf >> 8);
    sndChip.writeRegs(7, r, 2);                   // voice 2 FREQ (thump)
}

static void soundPoll()                           // the echo hits and the bang sweep
{
    if (!sndOk) return;
    if (echoN < sizeof(echoVol) && millis() - echoT >= ECHO_MS) toneHit();
    if (bangOn) bangPoll();
}

static void waitMs(uint32_t ms)                   // delay that keeps the echo going
{
    uint32_t t0 = millis();
    while (millis() - t0 < ms) soundPoll();
}

static void soundBegin()
{
    sndChip.begin();
    uint8_t v = sndChip.version();
    sndOk = v >= 0x29;
    if (!sndOk) { Serial.print(F("design 0x")); Serial.print(v, HEX); Serial.println(F(": no SID, no sound")); return; }
    if (v >= 0x2B) { sndChip.stopLoop(0xFF); sndChip.clearEnded(0xFF); }   // no SIDLoops play
    sndChip.reset();
}

// VIC-II sprite coordinates: X 24 / Y 51 = top-left of the 320 x 200 window. Sprites are only
// shown inside the window, so Y 30 (just above) to 251 (just below) is one loop.
// SPR_X0 is 25, not 24: on the XO4 VIC a sprite shows 1 pixel left of the bitmap pixel with the same
// coordinate (seen on screen 2026-12-22, sprite and bitmap data are equal), so 1 pixel to the right.
const int SPR_X0 = 25, SPR_Y0 = 51;
const int Y_TOP = SPR_Y0 - 21, Y_LOOP = 200 + 21 + 1;   // Y_TOP .. Y_TOP + Y_LOOP - 1

struct Flyer {
    int x;                                        // VIC-II X (fixed: the block's column)
    int target;                                   // VIC-II Y of its place in the logo
    int8_t dir;                                   // +1 down (white), -1 up (yellow)
    float vf;                                     // fast speed, pixels per frame
    int land;                                     // frame (from the start) it lands on its place
};
static Flyer fly[8];

static int wrapY(long y)
{
    y = (y - Y_TOP) % Y_LOOP;
    if (y < 0) y += Y_LOOP;
    return (int)(y + Y_TOP);
}

// Distance flown after t frames: speed vf until FAST_FR, then down linearly to vf * SLOW_FACTOR
// in SLOW_FR frames (all blocks together), then that speed until the block lands. The position
// follows from the frame count, so a missed frame changes nothing and every block stops exactly
// on its place at its own landing frame.
static float distAt(const Flyer &s, int t)
{
    float vs = s.vf * SLOW_FACTOR;
    if (t <= FAST_FR) return s.vf * t;
    if (t <= FAST_FR + SLOW_FR) {
        float u = t - FAST_FR;
        return s.vf * FAST_FR + s.vf * u - (s.vf - vs) * u * u / (2.0f * SLOW_FR);
    }
    return s.vf * FAST_FR + (s.vf + vs) * SLOW_FR / 2.0f + vs * (t - FAST_FR - SLOW_FR);
}

static int flyerY(const Flyer &s, int t)
{
    if (t >= s.land) return s.target;             // stuck on its place
    return wrapY(s.target - s.dir * lroundf(distAt(s, s.land) - distAt(s, t)));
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
    // landing order and speeds shuffled every run: block k of the order lands at FIRST_FR + k * GAP_FR
    uint8_t order[8], spd[8];
    for (uint8_t i = 0; i < 8; i++) { order[i] = i; spd[i] = i; }
    for (uint8_t i = 7; i > 0; i--) {
        uint8_t j = (uint8_t)random(0, i + 1), t = order[i]; order[i] = order[j]; order[j] = t;
        j = (uint8_t)random(0, i + 1); t = spd[i]; spd[i] = spd[j]; spd[j] = t;
    }
    const int TOTAL_FR = FIRST_FR + 7 * GAP_FR;   // the last one lands
    uint8_t n = 0;
    for (uint8_t b = 0; b < 9; b++) {
        const LogoBlock &lb = logo_blocks[b];
        if (lb.row == 1 && lb.col == 1) continue;
        fly[n].x = SPR_X0 + lb.x;
        fly[n].dir = lb.yellow ? -1 : 1;
        fly[n].target = SPR_Y0 + lb.y;
        fly[n].vf = fastSpeed[spd[n]];
        fly[n].land = FIRST_FR + order[n] * GAP_FR;
        vicChip.loadSprite(n, spr_block[b]);      // exact copy of this block
        vicChip.setSpritePos(n, fly[n].x, flyerY(fly[n], 0));
        n++;
    }
    vicChip.waitVBlank();
    vicChip.enableSprites(0xFF);
    jetStart();
    Serial.println(F("blocks: 1.2 s fast, 0.2 s slowing down together, then they stick one by one"));

    int done = 0;                                 // frames since the start
    uint8_t fPrev = vicChip.frame();
    while (done < TOTAL_FR) {
        uint8_t f = vicChip.frame();
        if (f == fPrev) continue;
        int before = done;
        done += (uint8_t)(f - fPrev);             // also counts a missed frame
        fPrev = f;
        bool stuck = false;
        for (uint8_t i = 0; i < 8; i++) {
            vicChip.setSpritePos(i, fly[i].x, flyerY(fly[i], done));
            if (before < fly[i].land && done >= fly[i].land) stuck = true;
        }
        if (stuck) burst();                       // a block sticks on its place: noise burst
        int rem = TOTAL_FR - done;
        jetFrame((float)(rem < 0 ? 0 : rem) / TOTAL_FR);   // high -> low pitch until the last one sticks
    }

    // all 8 on their place: at once the 9 blocks in the bitmap (under the sprites), sprites off
    jetStop();                                    // the last block sticks: the jet fades out
    waitMs(LOGO_MS);                              // the 8 blocks (sprites) alone for 0.5 s
    drawImage(LOGO_BLOCKS_X, LOGO_BLOCKS_Y, LOGO_BLOCKS_W, LOGO_BLOCKS_H, &logo_img_blocks[0][0]);
    tone(NOTE_GS3);
    vicChip.waitVBlank();
    vicChip.enableSprites(0x00);
    Serial.println(F("logo blocks"));

    waitMs(NAME_MS);
    drawImage(LOGO_NAME_X, LOGO_NAME_Y, LOGO_NAME_W, LOGO_NAME_H, &logo_img_name[0][0]);
    tone(NOTE_CS3);
    Serial.println(F("name"));

    waitMs(SUB_MS);
    drawImage(LOGO_SUB_X, LOGO_SUB_Y, LOGO_SUB_W, LOGO_SUB_H, &logo_img_sub[0][0]);
    tone(NOTE_FS3);
    Serial.println(F("sub line"));

    waitMs(PROMPT_MS);
    drawImage(LOGO_PROMPT_X, LOGO_PROMPT_Y, LOGO_PROMPT_W, LOGO_PROMPT_H, &logo_img_prompt[0][0]);
    bang();
    Serial.println(F("Prompt logo"));

    waitMs(TEXT_MS);                              // keeps the thunder going
    // the two dark grey text lines at the bottom (in the bitmap: 6-pixel font)
    drawImage(LOGO_TEXT_X, LOGO_TEXT_Y, LOGO_TEXT_W, LOGO_TEXT_H, &logo_img_text[0][0]);
    Serial.println(F("text - complete, again in 20 s (r = now)"));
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
    randomSeed(micros() ^ analogRead(A0));
    soundBegin();
    runAnimation();
    doneMs = millis();
}

void loop()
{
    soundPoll();                                  // echo of the last tone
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

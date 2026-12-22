// SID_Loops.ino - SIDLoops test for the MachXO4 Companion (design 0x2B, sidplayer IP).
//
// At start-up the loop RAM is empty. This sketch loads the mario_sfx set (8 sound effects,
// made by mkr\scripts\sidloop_pack.py) into the sidplayer loop RAM once and
// checks it. After that one register write plays an effect: the sidplayer writes the SID
// registers by itself every frame, the MKR only sends the START command.
// The RAM-IO tune is long music: it is NOT in the loop RAM, the MKR plays it over SPI
// (direct SID writes, pass-through), as SID_Play does. Effects and music can play together;
// with voice lock on, an effect on a forced voice has priority over the music on that voice.
// Third-party tunes: internal test use only.
//
// Serial (115200) keys:
//   1-8  play effect 1-8 (slot 0, or slot = effect with 'x')
//   m    music (RAM-IO tune over SPI) on / off
//   v    effect voice: 3, 1, 2, as stored (0)
//   k    voice lock on / off
//   x    one slot per effect (effects overlap) / all effects in slot 0
//   s    stop all          l  list
#include <SPI.h>
#include "XO4Sid.h"
#include "mario_sfx.h"
#include "ramio_tune.h"

XO4Sid snd;

static uint8_t fxVoice = 3;          // forced voice for the effects (0 = as stored = voice 1)
static bool    lock = true;
static bool    perSlot = false;
static uint8_t lastPlaying = 0;
static uint32_t pollMs = 0;

// music over SPI (same engine as SID_Play)
static bool     music = false;
static uint32_t pos, waitFr, periodUs, nextUs;

static void musicTick() {
  if (waitFr) { waitFr--; return; }
  const SidSong &s = RAMIO_TUNE_SONGS[0];
  for (;;) {
    if (pos >= s.len) { music = false; return; }
    uint8_t b = s.data[pos++];
    if (b <= 0x18) snd.write(b, s.data[pos++]);
    else if (b >= 0x80) { waitFr = b & 0x7F; return; }
    else if (b == 0x7E && s.loop >= 0) pos = s.loop;
    else { music = false; return; }
  }
}

static void musicOn(bool on) {
  music = on;
  if (on) {
    pos = 0; waitFr = 0;
    periodUs = 100000000UL / RAMIO_TUNE_SONGS[0].hz_x100;
    nextUs = micros();
    Serial.println(F("music on (RAM-IO tune over SPI)"));
  } else {
    for (uint8_t v = 0; v < 3; v++) snd.control(v, 0);   // gate off, effects keep playing
    snd.volume(0x0F);
    Serial.println(F("music off"));
  }
}

static void showSettings() {
  Serial.print(F("effect voice ")); Serial.print(fxVoice ? fxVoice : 1);
  Serial.print(fxVoice ? F(" (forced)") : F(" (as stored)"));
  Serial.print(F(", lock ")); Serial.print(lock ? F("on") : F("off"));
  Serial.print(F(", ")); Serial.println(perSlot ? F("one slot per effect") : F("slot 0 only"));
}

static void list() {
  Serial.println(F("\nSIDLoops in the loop RAM (mario_sfx):"));
  for (uint8_t i = 0; i < 8; i++) {
    Serial.print(F("  ")); Serial.print(i + 1); Serial.print(F("  ")); Serial.println(mario_sfx_NAMES[i]);
  }
  Serial.println(F("Keys: 1-8 effect, m music, v voice, k lock, x slots, s stop, l list"));
  showSettings();
}

static void playFx(uint8_t e) {
  uint8_t slot = perSlot ? e : 0;
  snd.playLoop(slot, e, fxVoice);
  Serial.print(F("play ")); Serial.print(mario_sfx_NAMES[e]);
  Serial.print(F(" in slot ")); Serial.println(slot);
}

void setup() {
  Serial.begin(115200);
  snd.begin();
  uint32_t t0 = millis();
  while (!Serial && millis() - t0 < 2000) {}
  uint8_t v = snd.version();
  Serial.print(F("SID_Loops, design version 0x")); Serial.println(v, HEX);
  if (v < 0x2B) Serial.println(F("This design has no sidplayer (0x2B or later needed)."));
  Serial.print(F("sidplayer version 0x")); Serial.println(snd.playerVersion(), HEX);
  snd.reset();
  snd.setTick(100000000UL / mario_sfx_HZ_X100);    // 59.83 Hz frames
  snd.lockVoices(lock);
  snd.volume(0x0F);                                 // the effects carry no volume writes
  uint32_t ms = millis();
  bool ok = snd.loadLoops(mario_sfx_IMAGE, sizeof mario_sfx_IMAGE);
  Serial.print(F("loaded ")); Serial.print(sizeof mario_sfx_IMAGE); Serial.print(F(" bytes in "));
  Serial.print(millis() - ms); Serial.println(ok ? F(" ms, verify ok") : F(" ms, VERIFY FAILED"));
  list();
}

void loop() {
  if (music && (int32_t)(micros() - nextUs) >= 0) {
    nextUs += periodUs;
    musicTick();
  }
  if (millis() - pollMs >= 50) {                    // report slots that finished
    pollMs = millis();
    uint8_t p = snd.loopsPlaying();
    uint8_t done = lastPlaying & ~p;
    if (done) {
      uint8_t end = snd.loopsEnded();
      snd.clearEnded(end);
      Serial.print(F("  done, slots 0x")); Serial.print(done, HEX);
      Serial.print(F(" (END 0x")); Serial.print(end, HEX); Serial.println(F(")"));
    }
    lastPlaying = p;
  }
  if (Serial.available()) {
    char c = Serial.read();
    if (c >= '1' && c <= '8') { playFx(c - '1'); return; }
    switch (c) {
      case 'm': musicOn(!music); break;
      case 'v': fxVoice = fxVoice == 3 ? 1 : fxVoice == 1 ? 2 : fxVoice == 2 ? 0 : 3; showSettings(); break;
      case 'k': lock = !lock; snd.lockVoices(lock); showSettings(); break;
      case 'x': perSlot = !perSlot; showSettings(); break;
      case 's': music = false; snd.stopLoop(0xFF); snd.reset(); snd.volume(0x0F); Serial.println(F("stopped")); break;
      case 'l': list(); break;
    }
  }
}

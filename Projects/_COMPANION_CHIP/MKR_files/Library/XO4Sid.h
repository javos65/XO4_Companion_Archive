// XO4Sid.h - Arduino MKR1000 driver for the SID 6581 sound block in the MachXO4 Companion chip
// (design version 0x29 and later). Sound only: it never writes the VIC or its memories.
//
// Wiring (MKR header -> XO4 board): D8 MOSI, D9 SCK, D10 MISO (SERCOM1, the default SPI),
// D4 chip select (active low). Audio: XO4 PMOD_4 (ball E16, PMOD top row "PIN 3") to a speaker amp.
//
// SPI mode 0, MSB first, 12 MHz. The SID is SPI target 1:
//   0x12 WR8   A8, D0, D1 ...         SID register A8, auto increment
//   0x13 RD8   A8, dummy, D0 ...
//   0x1A WR16  AH, AL, D0, D1 ...     bus address AH:AL, auto increment (loop RAM)
//   0x1B RD16  AH, AL, dummy, D0 ...
// The design version is read once through target 0 (0x03 RD8 of system register 0x84, read only).
// Registers as on the 6581; only address bits [4:0] are decoded.
//
// SIDLoops (design 0x2B and later, sidplayer IP between mkr_spi and the SID):
//   $D020 STATUS (R playing / W 1 = stop), $D021 END (W 1 = clear), $D022 IEN, $D023 CTRL,
//   $D024/25 TICK (us), $D026 player version, $D028+slot START ([3:0] entry, [5:4] voice).
//   Loop RAM $0000-$0FFF, empty after configuration: load a set with loadLoops().
#pragma once
#include <Arduino.h>
#include <SPI.h>

namespace sid {
const uint8_t OP_WR8 = 0x12, OP_RD8 = 0x13, OP_WR16 = 0x1A, OP_RD16 = 0x1B;
// sidplayer registers (A8 of WR8/RD8)
const uint8_t P_STATUS = 0x20, P_END = 0x21, P_IEN = 0x22, P_CTRL = 0x23,
              P_TICK = 0x24, P_VERSION = 0x26, P_START = 0x28, NSLOTS = 8;
const uint8_t CTRL_ON = 0x01, CTRL_LOCK = 0x02, CTRL_NOGLOBALS = 0x04;
const uint16_t LOOP_RAM = 4096;
// voice n (0..2) registers: base 7 * n + offset
const uint8_t V_FREQLO = 0, V_FREQHI = 1, V_PWLO = 2, V_PWHI = 3, V_CTRL = 4, V_AD = 5, V_SR = 6;
const uint8_t R_FCLO = 0x15, R_FCHI = 0x16, R_RESFILT = 0x17, R_MODEVOL = 0x18,
              R_POTX = 0x19, R_POTY = 0x1A, R_OSC3 = 0x1B, R_ENV3 = 0x1C, NREGS = 0x19;
// CONTROL bits
const uint8_t GATE = 0x01, SYNC = 0x02, RING = 0x04, TEST = 0x08,
              TRIANGLE = 0x10, SAWTOOTH = 0x20, PULSE = 0x40, NOISE = 0x80;
// MODE/VOL bits ([3:0] = volume)
const uint8_t LP = 0x10, BP = 0x20, HP = 0x40, OFF3 = 0x80;
// FREQ register value for a frequency in Hz (PAL SID clock 985248 Hz)
inline uint16_t freq(float hz) { float f = hz * 16777216.0f / 985248.0f + 0.5f; return f > 65535.0f ? 65535 : (uint16_t)f; }
}

class XO4Sid {
public:
    XO4Sid(uint8_t csPin = 4, uint32_t spiHz = 12000000UL);

    void     begin();                                       // SPI + chip select
    uint8_t  version();                                     // design version (0x29 or later has the SID)
    void     write(uint8_t reg, uint8_t v);                 // SID register $00-$18
    uint8_t  read(uint8_t reg);                             // $1B OSC3, $1C ENV3 (others read $FF)
    void     writeRegs(uint8_t reg, const uint8_t *buf, size_t n);   // burst, auto increment
    void     reset();                                       // all registers 0: silence
    void     voice(uint8_t v, uint16_t freq, uint16_t pw, uint8_t ad, uint8_t sr);  // v = 0..2, no CONTROL write
    void     control(uint8_t v, uint8_t ctrl) { write(7 * v + sid::V_CTRL, ctrl); }
    void     volume(uint8_t mode_vol)           { write(sid::R_MODEVOL, mode_vol); }
    void     cutoff(uint16_t fc)                { uint8_t b[2] = { (uint8_t)(fc & 7), (uint8_t)(fc >> 3) }; writeRegs(sid::R_FCLO, b, 2); }

    // SIDLoops (sidplayer, design 0x2B and later)
    bool     loadLoops(const uint8_t *img, size_t n);       // stop all slots, write the set at $0000, verify
    void     playLoop(uint8_t slot, uint8_t entry, uint8_t voice = 0);  // voice 0 = as stored, 1-3 = force
    void     stopLoop(uint8_t mask = 0xFF)      { write(sid::P_STATUS, mask); }
    uint8_t  loopsPlaying()                     { return read(sid::P_STATUS); }
    uint8_t  loopsEnded()                       { return read(sid::P_END); }
    void     clearEnded(uint8_t mask = 0xFF)    { write(sid::P_END, mask); }
    void     playerCtrl(uint8_t ctrl)           { write(sid::P_CTRL, ctrl); }   // CTRL_ON | CTRL_LOCK ...
    void     lockVoices(bool on)                { playerCtrl(sid::CTRL_ON | (on ? sid::CTRL_LOCK : 0)); }
    void     setTick(uint16_t us)               { uint8_t b[2] = { (uint8_t)us, (uint8_t)(us >> 8) }; writeRegs(sid::P_TICK, b, 2); }
    uint8_t  playerVersion()                    { return read(sid::P_VERSION); }  // 0x10
    void     writeMem(uint16_t addr, const uint8_t *buf, size_t n);  // 0x1A burst
    void     readMem(uint16_t addr, uint8_t *buf, size_t n);         // 0x1B burst

private:
    void     begin_(uint8_t op);
    void     end_();
    uint8_t  _cs;
    SPISettings _set;
};

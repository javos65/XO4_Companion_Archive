// XO4Sid.cpp - see XO4Sid.h
#include "XO4Sid.h"

XO4Sid::XO4Sid(uint8_t csPin, uint32_t spiHz) : _cs(csPin), _set(spiHz, MSBFIRST, SPI_MODE0) {}

void XO4Sid::begin()
{
    pinMode(_cs, OUTPUT);
    digitalWrite(_cs, HIGH);
    SPI.begin();
}

void XO4Sid::begin_(uint8_t op)
{
    SPI.beginTransaction(_set);
    digitalWrite(_cs, LOW);
    SPI.transfer(op);
}

void XO4Sid::end_()
{
    digitalWrite(_cs, HIGH);                      // CS high time is far longer than the XO4 needs (~110 ns)
    SPI.endTransaction();
}

uint8_t XO4Sid::version()
{
    begin_(0x03);                                 // target 0 RD8: system register 0x84 = design version
    SPI.transfer(0x84);
    SPI.transfer(0x00);                           // dummy byte: the XO4 fetches the data
    uint8_t v = SPI.transfer(0x00);
    end_();
    return v;
}

void XO4Sid::write(uint8_t reg, uint8_t v)
{
    begin_(sid::OP_WR8);
    SPI.transfer(reg);
    SPI.transfer(v);
    end_();
}

uint8_t XO4Sid::read(uint8_t reg)
{
    begin_(sid::OP_RD8);
    SPI.transfer(reg);
    SPI.transfer(0x00);
    uint8_t v = SPI.transfer(0x00);
    end_();
    return v;
}

void XO4Sid::writeRegs(uint8_t reg, const uint8_t *buf, size_t n)
{
    if (!n) return;
    begin_(sid::OP_WR8);
    SPI.transfer(reg);
    for (size_t i = 0; i < n; i++) SPI.transfer(buf[i]);
    end_();
}

void XO4Sid::reset()
{
    uint8_t z[sid::NREGS] = { 0 };
    writeRegs(0, z, sizeof z);
}

void XO4Sid::writeMem(uint16_t addr, const uint8_t *buf, size_t n)
{
    if (!n) return;
    begin_(sid::OP_WR16);
    SPI.transfer(addr >> 8);
    SPI.transfer(addr & 0xFF);
    for (size_t i = 0; i < n; i++) SPI.transfer(buf[i]);
    end_();
}

void XO4Sid::readMem(uint16_t addr, uint8_t *buf, size_t n)
{
    if (!n) return;
    begin_(sid::OP_RD16);
    SPI.transfer(addr >> 8);
    SPI.transfer(addr & 0xFF);
    SPI.transfer(0x00);                           // dummy byte
    for (size_t i = 0; i < n; i++) buf[i] = SPI.transfer(0x00);
    end_();
}

bool XO4Sid::loadLoops(const uint8_t *img, size_t n)
{
    if (n > sid::LOOP_RAM) return false;
    stopLoop(0xFF);
    clearEnded(0xFF);
    writeMem(0x0000, img, n);
    uint8_t b[64];                                // read back in chunks
    for (size_t a = 0; a < n; a += sizeof b) {
        size_t k = n - a < sizeof b ? n - a : sizeof b;
        readMem(a, b, k);
        if (memcmp(b, img + a, k)) return false;
    }
    return true;
}

void XO4Sid::playLoop(uint8_t slot, uint8_t entry, uint8_t voice)
{
    write(sid::P_START + (slot & 7), (entry & 0x0F) | ((voice & 3) << 4));
}

void XO4Sid::voice(uint8_t v, uint16_t freq, uint16_t pw, uint8_t ad, uint8_t sr)
{
    uint8_t b[4] = { (uint8_t)freq, (uint8_t)(freq >> 8), (uint8_t)pw, (uint8_t)((pw >> 8) & 0x0F) };
    writeRegs(7 * v, b, 4);
    uint8_t e[2] = { ad, sr };
    writeRegs(7 * v + sid::V_AD, e, 2);
}

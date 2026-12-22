#!/usr/bin/env python3
"""sid2loop.py - convert a PSID tune into a SID register-write stream (SIDLoop format).

The .sid file holds 6502 code. This tool runs it in a small 6502 emulator: init once per
song, then play once per frame (50 Hz PAL / 60 Hz NTSC VBI, or the CIA rate), and records
every write to $D400-$D418 in order. Writes that do not change a register are dropped.
The loop point is found exactly: when the whole 64 KB memory image before a play call is
equal to an earlier one, the tune repeats from that frame.

Stream format (also the planned sidplayer loop RAM format):
  0x00-0x18  reg, value     write SID register
  0x80-0xFF                  end of frame, then wait (b & 0x7F) extra frames
  0x7E                       jump to the loop offset
  0x7F                       end of song

Usage:  python -I sid2loop.py tune.sid out.h [--songs 1,2,..] [--seconds 300] [--no-clock-fix]
                                              [--bin dir]
"""
import argparse, hashlib, os, struct, sys

PAL_HZ, NTSC_HZ = 985248, 1022727


# --------------------------------------------------------------------------- 6502
class Stop(Exception):
    pass


class CPU6502:
    SENTINEL = 0xFFF0

    def __init__(self, mem, on_write, on_read):
        self.m, self.on_write, self.on_read = mem, on_write, on_read
        self.a = self.x = self.y = 0
        self.sp = 0xFF
        self.pc = 0
        self.c = self.z = self.i = self.d = self.v = self.n = 0
        self._build()

    # memory
    def rd(self, a):
        if 0xD000 <= a <= 0xDFFF:
            r = self.on_read(a)
            if r is not None:
                return r
        return self.m[a]

    def wr(self, a, v):
        self.m[a] = v
        if 0xD000 <= a <= 0xDFFF:
            self.on_write(a, v)

    def rd16(self, a):
        return self.rd(a) | (self.rd((a + 1) & 0xFFFF) << 8)

    def push(self, v):
        self.m[0x100 + self.sp] = v & 0xFF
        self.sp = (self.sp - 1) & 0xFF

    def pull(self):
        self.sp = (self.sp + 1) & 0xFF
        return self.m[0x100 + self.sp]

    def getp(self, b=1):
        return (self.n << 7) | (self.v << 6) | 0x20 | (b << 4) | (self.d << 3) | (self.i << 2) | (self.z << 1) | self.c

    def setp(self, p):
        self.n, self.v, self.d = (p >> 7) & 1, (p >> 6) & 1, (p >> 3) & 1
        self.i, self.z, self.c = (p >> 2) & 1, (p >> 1) & 1, p & 1

    def nz(self, v):
        v &= 0xFF
        self.z = int(v == 0)
        self.n = v >> 7
        return v

    # addressing: return effective address (None for imp/acc, 'imm' handled via address of operand)
    def ea(self, mode):
        pc = self.pc
        if mode == 'imm':
            self.pc = (pc + 1) & 0xFFFF
            return pc
        if mode == 'zp':
            self.pc = (pc + 1) & 0xFFFF
            return self.m[pc]
        if mode == 'zpx':
            self.pc = (pc + 1) & 0xFFFF
            return (self.m[pc] + self.x) & 0xFF
        if mode == 'zpy':
            self.pc = (pc + 1) & 0xFFFF
            return (self.m[pc] + self.y) & 0xFF
        if mode == 'abs':
            self.pc = (pc + 2) & 0xFFFF
            return self.m[pc] | (self.m[(pc + 1) & 0xFFFF] << 8)
        if mode == 'absx':
            self.pc = (pc + 2) & 0xFFFF
            return ((self.m[pc] | (self.m[(pc + 1) & 0xFFFF] << 8)) + self.x) & 0xFFFF
        if mode == 'absy':
            self.pc = (pc + 2) & 0xFFFF
            return ((self.m[pc] | (self.m[(pc + 1) & 0xFFFF] << 8)) + self.y) & 0xFFFF
        if mode == 'indx':
            self.pc = (pc + 1) & 0xFFFF
            z = (self.m[pc] + self.x) & 0xFF
            return self.m[z] | (self.m[(z + 1) & 0xFF] << 8)
        if mode == 'indy':
            self.pc = (pc + 1) & 0xFFFF
            z = self.m[pc]
            return ((self.m[z] | (self.m[(z + 1) & 0xFF] << 8)) + self.y) & 0xFFFF
        if mode == 'ind':  # JMP (a) with the page-wrap bug
            self.pc = (pc + 2) & 0xFFFF
            a = self.m[pc] | (self.m[(pc + 1) & 0xFFFF] << 8)
            return self.m[a] | (self.m[(a & 0xFF00) | ((a + 1) & 0xFF)] << 8)
        raise ValueError(mode)

    # ALU helpers
    def adc(self, v):
        a, c = self.a, self.c
        if self.d:
            lo = (a & 0xF) + (v & 0xF) + c
            hi = (a >> 4) + (v >> 4)
            if lo > 9:
                lo += 6
                hi += 1
            self.z = int(((a + v + c) & 0xFF) == 0)
            self.n = (hi >> 3) & 1
            self.v = int((((hi << 4) ^ a) & 0x80) != 0 and ((a ^ v) & 0x80) == 0)
            if hi > 9:
                hi += 6
            self.c = int(hi > 15)
            self.a = ((hi << 4) | (lo & 0xF)) & 0xFF
        else:
            r = a + v + c
            self.v = int(((a ^ r) & (v ^ r) & 0x80) != 0)
            self.c = int(r > 0xFF)
            self.a = self.nz(r)

    def sbc(self, v):
        a, b = self.a, 1 - self.c
        r = a - v - b
        self.v = int(((a ^ v) & (a ^ r) & 0x80) != 0)
        if self.d:
            lo = (a & 0xF) - (v & 0xF) - b
            hi = (a >> 4) - (v >> 4)
            if lo & 0x10:
                lo -= 6
                hi -= 1
            if hi & 0x10:
                hi -= 6
            self.c = int(r >= 0)
            self.nz(r)
            self.a = ((hi << 4) | (lo & 0xF)) & 0xFF
        else:
            self.c = int(r >= 0)
            self.a = self.nz(r)

    def cmp(self, r, v):
        t = r - v
        self.c = int(t >= 0)
        self.nz(t)

    # read-modify-write helpers return the new value
    def asl(self, v):
        self.c = v >> 7
        return self.nz(v << 1)

    def lsr(self, v):
        self.c = v & 1
        return self.nz(v >> 1)

    def rol(self, v):
        r = (v << 1) | self.c
        self.c = v >> 7
        return self.nz(r)

    def ror(self, v):
        r = (v >> 1) | (self.c << 7)
        self.c = v & 1
        return self.nz(r)

    def _build(self):
        t = {}
        alu = ['ORA', 'AND', 'EOR', 'ADC', 'STA', 'LDA', 'CMP', 'SBC']
        modes1 = ['indx', 'zp', 'imm', 'abs', 'indy', 'zpx', 'absy', 'absx']
        for aaa, op in enumerate(alu):
            for bbb, md in enumerate(modes1):
                code = (aaa << 5) | (bbb << 2) | 1
                if op == 'STA' and md == 'imm':
                    t[code] = ('NOP', 'imm')
                else:
                    t[code] = (op, md)
        # illegal cc=11 group (used by some players)
        ill = ['SLO', 'RLA', 'SRE', 'RRA', 'SAX', 'LAX', 'DCP', 'ISC']
        for aaa, op in enumerate(ill):
            for bbb, md in enumerate(modes1):
                code = (aaa << 5) | (bbb << 2) | 3
                if md == 'imm':
                    continue
                if op in ('SAX', 'LAX'):
                    md = {'zpx': 'zpy', 'absx': 'absy'}.get(md, md)
                    if op == 'SAX' and md == 'absy':
                        continue
                t[code] = (op, md)
        t[0xEB] = ('SBC', 'imm')
        t[0xAB] = ('LAX', 'imm')
        rmw = {'ASL': 0x00, 'ROL': 0x20, 'LSR': 0x40, 'ROR': 0x60}
        for op, b in rmw.items():
            t[b | 0x0A] = (op, 'acc')
            t[b | 0x06] = (op, 'zp')
            t[b | 0x16] = (op, 'zpx')
            t[b | 0x0E] = (op, 'abs')
            t[b | 0x1E] = (op, 'absx')
        for op, codes in {
            'DEC': [(0xC6, 'zp'), (0xD6, 'zpx'), (0xCE, 'abs'), (0xDE, 'absx')],
            'INC': [(0xE6, 'zp'), (0xF6, 'zpx'), (0xEE, 'abs'), (0xFE, 'absx')],
            'LDX': [(0xA2, 'imm'), (0xA6, 'zp'), (0xB6, 'zpy'), (0xAE, 'abs'), (0xBE, 'absy')],
            'LDY': [(0xA0, 'imm'), (0xA4, 'zp'), (0xB4, 'zpx'), (0xAC, 'abs'), (0xBC, 'absx')],
            'STX': [(0x86, 'zp'), (0x96, 'zpy'), (0x8E, 'abs')],
            'STY': [(0x84, 'zp'), (0x94, 'zpx'), (0x8C, 'abs')],
            'CPX': [(0xE0, 'imm'), (0xE4, 'zp'), (0xEC, 'abs')],
            'CPY': [(0xC0, 'imm'), (0xC4, 'zp'), (0xCC, 'abs')],
            'BIT': [(0x24, 'zp'), (0x2C, 'abs')],
            'JMP': [(0x4C, 'abs'), (0x6C, 'ind')],
            'JSR': [(0x20, 'abs')],
        }.items():
            for c, md in codes:
                t[c] = (op, md)
        for c, op in {0x10: 'BPL', 0x30: 'BMI', 0x50: 'BVC', 0x70: 'BVS',
                      0x90: 'BCC', 0xB0: 'BCS', 0xD0: 'BNE', 0xF0: 'BEQ'}.items():
            t[c] = (op, 'rel')
        for c, op in {0x00: 'BRK', 0x08: 'PHP', 0x18: 'CLC', 0x28: 'PLP', 0x38: 'SEC',
                      0x40: 'RTI', 0x48: 'PHA', 0x58: 'CLI', 0x60: 'RTS', 0x68: 'PLA',
                      0x78: 'SEI', 0x88: 'DEY', 0x8A: 'TXA', 0x98: 'TYA', 0x9A: 'TXS',
                      0xA8: 'TAY', 0xAA: 'TAX', 0xB8: 'CLV', 0xBA: 'TSX', 0xC8: 'INY',
                      0xCA: 'DEX', 0xD8: 'CLD', 0xE8: 'INX', 0xEA: 'NOP', 0xF8: 'SED'}.items():
            t[c] = (op, 'imp')
        for c in (0x1A, 0x3A, 0x5A, 0x7A, 0xDA, 0xFA):
            t[c] = ('NOP', 'imp')
        for c in (0x80, 0x82, 0x89, 0xC2, 0xE2):
            t[c] = ('NOP', 'imm')
        for c in (0x04, 0x44, 0x64):
            t[c] = ('NOP', 'zp')
        for c in (0x14, 0x34, 0x54, 0x74, 0xD4, 0xF4):
            t[c] = ('NOP', 'zpx')
        t[0x0C] = ('NOP', 'abs')
        for c in (0x1C, 0x3C, 0x5C, 0x7C, 0xDC, 0xFC):
            t[c] = ('NOP', 'absx')
        self.tab = t

    def call(self, addr, a=0, max_steps=2_000_000):
        """JSR addr and run until it returns. Returns the number of instructions."""
        self.a = a & 0xFF
        ret = self.SENTINEL - 1
        self.push(ret >> 8)
        self.push(ret & 0xFF)
        self.pc = addr
        steps = 0
        while self.pc != self.SENTINEL:
            self.step()
            steps += 1
            if steps > max_steps:
                raise Stop('no return after %d instructions (pc=$%04X)' % (steps, self.pc))
        return steps

    def step(self):
        pc = self.pc
        code = self.m[pc]
        try:
            op, md = self.tab[code]
        except KeyError:
            raise Stop('unknown opcode $%02X at $%04X' % (code, pc))
        self.pc = (pc + 1) & 0xFFFF
        if md == 'rel':
            off = self.m[self.pc]
            self.pc = (self.pc + 1) & 0xFFFF
            take = {'BPL': not self.n, 'BMI': self.n, 'BVC': not self.v, 'BVS': self.v,
                    'BCC': not self.c, 'BCS': self.c, 'BNE': not self.z, 'BEQ': self.z}[op]
            if take:
                self.pc = (self.pc + (off - 256 if off & 0x80 else off)) & 0xFFFF
            return
        if md in ('imp', 'acc'):
            ad = None
        else:
            ad = self.ea(md)
        if op == 'LDA':
            self.a = self.nz(self.rd(ad))
        elif op == 'LDX':
            self.x = self.nz(self.rd(ad))
        elif op == 'LDY':
            self.y = self.nz(self.rd(ad))
        elif op == 'STA':
            self.wr(ad, self.a)
        elif op == 'STX':
            self.wr(ad, self.x)
        elif op == 'STY':
            self.wr(ad, self.y)
        elif op == 'ORA':
            self.a = self.nz(self.a | self.rd(ad))
        elif op == 'AND':
            self.a = self.nz(self.a & self.rd(ad))
        elif op == 'EOR':
            self.a = self.nz(self.a ^ self.rd(ad))
        elif op == 'ADC':
            self.adc(self.rd(ad))
        elif op == 'SBC':
            self.sbc(self.rd(ad))
        elif op == 'CMP':
            self.cmp(self.a, self.rd(ad))
        elif op == 'CPX':
            self.cmp(self.x, self.rd(ad))
        elif op == 'CPY':
            self.cmp(self.y, self.rd(ad))
        elif op == 'BIT':
            v = self.rd(ad)
            self.z = int((self.a & v) == 0)
            self.n, self.v = v >> 7, (v >> 6) & 1
        elif op in ('ASL', 'LSR', 'ROL', 'ROR'):
            f = {'ASL': self.asl, 'LSR': self.lsr, 'ROL': self.rol, 'ROR': self.ror}[op]
            if ad is None:
                self.a = f(self.a)
            else:
                self.wr(ad, f(self.rd(ad)))
        elif op == 'INC':
            self.wr(ad, self.nz(self.rd(ad) + 1))
        elif op == 'DEC':
            self.wr(ad, self.nz(self.rd(ad) - 1))
        elif op == 'INX':
            self.x = self.nz(self.x + 1)
        elif op == 'INY':
            self.y = self.nz(self.y + 1)
        elif op == 'DEX':
            self.x = self.nz(self.x - 1)
        elif op == 'DEY':
            self.y = self.nz(self.y - 1)
        elif op == 'TAX':
            self.x = self.nz(self.a)
        elif op == 'TAY':
            self.y = self.nz(self.a)
        elif op == 'TXA':
            self.a = self.nz(self.x)
        elif op == 'TYA':
            self.a = self.nz(self.y)
        elif op == 'TSX':
            self.x = self.nz(self.sp)
        elif op == 'TXS':
            self.sp = self.x
        elif op == 'PHA':
            self.push(self.a)
        elif op == 'PLA':
            self.a = self.nz(self.pull())
        elif op == 'PHP':
            self.push(self.getp(1))
        elif op == 'PLP':
            self.setp(self.pull())
        elif op == 'JMP':
            self.pc = ad
        elif op == 'JSR':
            r = (self.pc - 1) & 0xFFFF
            self.push(r >> 8)
            self.push(r & 0xFF)
            self.pc = ad
        elif op == 'RTS':
            lo = self.pull()
            self.pc = ((self.pull() << 8) | lo) + 1 & 0xFFFF
        elif op == 'RTI':
            self.setp(self.pull())
            lo = self.pull()
            self.pc = (self.pull() << 8) | lo
        elif op == 'BRK':
            raise Stop('BRK at $%04X' % pc)
        elif op == 'CLC':
            self.c = 0
        elif op == 'SEC':
            self.c = 1
        elif op == 'CLI':
            self.i = 0
        elif op == 'SEI':
            self.i = 1
        elif op == 'CLD':
            self.d = 0
        elif op == 'SED':
            self.d = 1
        elif op == 'CLV':
            self.v = 0
        elif op == 'NOP':
            pass
        # illegal opcodes
        elif op == 'LAX':
            self.a = self.x = self.nz(self.rd(ad))
        elif op == 'SAX':
            self.wr(ad, self.a & self.x)
        elif op == 'DCP':
            v = (self.rd(ad) - 1) & 0xFF
            self.wr(ad, v)
            self.cmp(self.a, v)
        elif op == 'ISC':
            v = (self.rd(ad) + 1) & 0xFF
            self.wr(ad, v)
            self.sbc(v)
        elif op == 'SLO':
            v = self.asl(self.rd(ad))
            self.wr(ad, v)
            self.a = self.nz(self.a | v)
        elif op == 'RLA':
            v = self.rol(self.rd(ad))
            self.wr(ad, v)
            self.a = self.nz(self.a & v)
        elif op == 'SRE':
            v = self.lsr(self.rd(ad))
            self.wr(ad, v)
            self.a = self.nz(self.a ^ v)
        elif op == 'RRA':
            v = self.ror(self.rd(ad))
            self.wr(ad, v)
            self.adc(v)
        else:
            raise Stop('unhandled %s' % op)


# --------------------------------------------------------------------------- .sid
def parse_sid(data):
    if data[:4] not in (b'PSID', b'RSID'):
        raise SystemExit('not a SID file')
    magic = data[:4].decode()
    ver, off, load, init, play, songs, start, speed = struct.unpack('>HHHHHHHI', data[4:22])
    text = lambda a: data[a:a + 32].split(b'\0')[0].decode('latin-1')
    flags = struct.unpack('>H', data[0x76:0x78])[0] if ver >= 2 else 0
    body = data[off:]
    if load == 0:
        load = body[0] | (body[1] << 8)
        body = body[2:]
    clock = {1: 'PAL', 2: 'NTSC', 3: 'PAL/NTSC'}.get((flags >> 2) & 3, 'unknown')
    model = {1: '6581', 2: '8580', 3: '6581/8580'}.get((flags >> 4) & 3, 'unknown')
    return dict(magic=magic, version=ver, load=load, init=init, play=play, songs=songs,
                start=start, speed=speed, name=text(0x16), author=text(0x36),
                released=text(0x56), flags=flags, clock=clock, model=model, body=body)


def convert_song(sid, song, max_frames, clock_fix, noise_fhi=None, noise_sus=None):
    """Returns (stream bytes, loop offset or None, frames, statistics)."""
    mem = bytearray(65536)
    end = sid['load'] + len(sid['body'])
    if end > 0x10000:
        raise SystemExit('data does not fit in 64 KB')
    mem[sid['load']:end] = sid['body']
    mem[0x02A6] = 0 if sid['clock'] == 'NTSC' else 1
    mem[0x01] = 0x37

    writes = []
    raster = [0]

    def on_write(a, v):
        if 0xD400 <= a <= 0xD7FF:
            r = a & 0x1F
            if r <= 0x18:
                writes.append((r, v))

    def on_read(a):
        if a == 0xD012:      # raster line: count so wait loops end
            raster[0] = (raster[0] + 1) & 0xFF
            return raster[0]
        if a == 0xD011:
            return 0x1B
        if 0xD400 <= a <= 0xD7FF:
            return 0         # OSC3 / ENV3 / write-only registers read 0 (keeps the run deterministic)
        return None

    cpu = CPU6502(mem, on_write, on_read)
    cpu.call(sid['init'], song - 1)
    if sid['play'] == 0:
        raise SystemExit('play address 0 (own IRQ handler) is not supported')

    cia = (sid['speed'] >> min(song - 1, 31)) & 1
    ntsc = sid['clock'] == 'NTSC'
    cpu_hz = NTSC_HZ if ntsc else PAL_HZ
    if cia:
        t = mem[0xDC04] | (mem[0xDC05] << 8) or (0x4295 if ntsc else 0x4025)
        hz = cpu_hz / (t + 1)
    else:
        hz = 59.826 if ntsc else 50.125
    scale = PAL_HZ and (cpu_hz / PAL_HZ if clock_fix else 1.0)

    frames = [list(writes)]   # frame 0 = init writes
    writes.clear()
    seen = {}
    loop_frame = None
    for f in range(max_frames):
        h = hashlib.blake2b(bytes(mem), digest_size=16).digest()
        if h in seen:
            loop_frame = seen[h] + 1        # +1: frames[0] holds the init writes
            break
        seen[h] = f
        cpu.sp = 0xFF
        cpu.call(sid['play'], 0, 200_000)
        frames.append(list(writes))
        writes.clear()

    # emit: dedupe against the emitted SID state, clock-correct the voice frequencies
    orig = [0] * 25
    out_state = [None] * 25
    stream = bytearray()
    frame_off = []
    pending_wait = None
    nwrites = 0

    def flush_wait():
        nonlocal pending_wait
        if pending_wait is not None:
            stream.append(0x80 | pending_wait)
            pending_wait = None

    def emit(r, v):
        nonlocal nwrites
        if out_state[r] == v:
            return
        flush_wait()
        out_state[r] = v
        stream.extend((r, v))
        nwrites += 1

    def derive(v):
        """Emitted frequency and SR of voice v: clock correction, and noise taming while the
        voice plays noise (frequency capped = darker, sustain scaled = quieter)."""
        b = 7 * v
        g = min(0xFFFF, int((orig[b] | (orig[b + 1] << 8)) * scale + 0.5))
        sr = orig[b + 6]
        if orig[b + 4] & 0x80:
            if noise_fhi is not None:
                g = min(g, (noise_fhi << 8) | 0xFF)
            if noise_sus is not None:
                sr = (min(15, ((sr >> 4) * noise_sus + 50) // 100) << 4) | (sr & 0x0F)
        return g, sr

    # At the loop frame the whole memory (SID registers included) equals the state at the jump
    # back, so the emitted state needs no refresh there.
    loop_writes0 = None
    for fi, fw in enumerate(frames):
        if fi == loop_frame:
            flush_wait()
            loop_writes0 = nwrites
        frame_off.append(len(stream))
        for r, v in fw:
            orig[r] = v
            if r >= 21 or r % 7 not in (0, 1, 4, 6):
                emit(r, v)
                continue
            vv, k = r // 7, r % 7
            g, sr = derive(vv)
            if k == 4:              # control: derived frequency and SR first, then the control write
                emit(7 * vv, g & 0xFF)
                emit(7 * vv + 1, g >> 8)
                emit(7 * vv + 6, sr)
                emit(r, v)
            elif k == 6:
                emit(r, sr)
            else:
                emit(7 * vv, g & 0xFF)
                emit(7 * vv + 1, g >> 8)
        if pending_wait is None:
            pending_wait = 0
        elif pending_wait < 0x7F:
            pending_wait += 1
        else:
            flush_wait()
            pending_wait = 0

    loop_off = None
    if loop_frame is not None:
        # a loop that changes no SID register (no emitted writes) is the end of the song
        silent = nwrites == loop_writes0
        if silent:
            flush_wait()
            stream.append(0x7F)
        else:
            flush_wait()
            loop_off = frame_off[loop_frame]
            stream.append(0x7E)
    else:
        flush_wait()
        stream.append(0x7F)
    stats = dict(frames=len(frames) - 1, hz=hz, loop_frame=loop_frame, writes=nwrites,
                 seconds=(len(frames) - 1) / hz)
    return bytes(stream), loop_off, stats


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('sid')
    ap.add_argument('out_h')
    ap.add_argument('--songs', default='')
    ap.add_argument('--seconds', type=float, default=300)
    ap.add_argument('--no-clock-fix', action='store_true')
    ap.add_argument('--bin', default='')
    ap.add_argument('--noise-fhi', type=lambda x: int(x, 0), default=None,
                    help='cap the frequency high byte of a voice while it plays noise (darker)')
    ap.add_argument('--noise-sus', type=int, default=None,
                    help='sustain level in percent while a voice plays noise (quieter)')
    ap.add_argument('--name', default='', help='C identifier prefix')
    ap.add_argument('--title', default='')
    a = ap.parse_args()
    sid = parse_sid(open(a.sid, 'rb').read())
    print('%s v%d "%s" / %s / %s' % (sid['magic'], sid['version'], sid['name'], sid['author'], sid['released']))
    print('load $%04X-$%04X init $%04X play $%04X songs %d start %d clock %s model %s' % (
        sid['load'], sid['load'] + len(sid['body']) - 1, sid['init'], sid['play'],
        sid['songs'], sid['start'], sid['clock'], sid['model']))
    if sid['magic'] == 'RSID':
        raise SystemExit('RSID tunes need a full C64 environment: not supported')
    songs = [int(s) for s in a.songs.split(',')] if a.songs else list(range(1, sid['songs'] + 1))
    hz_guess = 60 if sid['clock'] == 'NTSC' else 50
    clock_fix = not a.no_clock_fix and sid['clock'] == 'NTSC'
    res = []
    for s in songs:
        try:
            st, loop, stats = convert_song(sid, s, int(a.seconds * hz_guess), clock_fix,
                                           a.noise_fhi, a.noise_sus)
        except Stop as e:
            print('song %2d: emulation stopped: %s' % (s, e))
            continue
        res.append((s, st, loop, stats))
        print('song %2d: %6.1f s %4d frames %5d writes %6d bytes  %s' % (
            s, stats['seconds'], stats['frames'], stats['writes'], len(st),
            'loop at %d (frame %d)' % (loop, stats['loop_frame']) if loop is not None else 'ends'))
        if a.bin:
            os.makedirs(a.bin, exist_ok=True)
            open(os.path.join(a.bin, 'song%02d.bin' % s), 'wb').write(st)
    tot = sum(len(r[1]) for r in res)
    print('total %d bytes' % tot)

    ident = a.name or ''.join(c if c.isalnum() else '_' for c in os.path.splitext(os.path.basename(a.sid))[0])
    with open(a.out_h, 'w', newline='\r\n') as f:
        f.write('// Generated by sid2loop.py from %s - do not edit\n' % os.path.basename(a.sid))
        f.write('// "%s" / %s / %s. Third-party tune: internal test use only.\n' % (sid['name'], sid['author'], sid['released']))
        f.write('// Clock %s%s. Stream: 00-18 reg,val | 80+n end frame, wait n more | 7E loop | 7F end\n' % (
            sid['clock'], ', frequencies corrected to the PAL SID clock' if clock_fix else ''))
        f.write('#pragma once\n#include <stdint.h>\n\n')
        f.write('#ifndef SIDSONG_DEFINED\n#define SIDSONG_DEFINED\n')
        f.write('struct SidSong { const uint8_t *data; uint16_t len; int16_t loop; uint16_t hz_x100; uint8_t number; };\n')
        f.write('#endif\n\n')
        for s, st, loop, stats in res:
            f.write('static const uint8_t %s_%d[%d] = {' % (ident, s, len(st)))
            for i, b in enumerate(st):
                f.write(('\n  ' if i % 24 == 0 else '') + '0x%02X,' % b)
            f.write('\n};\n')
        f.write('\nstatic const char %s_NAME[] = "%s";\nstatic const char %s_AUTHOR[] = "%s";\n' % (
            ident, a.title or sid['name'], ident, sid['author']))
        f.write('static const SidSong %s_SONGS[%d] = {\n' % (ident, len(res)))
        for s, st, loop, stats in res:
            f.write('  { %s_%d, %d, %d, %d, %d },\n' % (ident, s, len(st), -1 if loop is None else loop,
                                                    int(round(stats['hz'] * 100)), s))
        f.write('};\nstatic const uint8_t %s_COUNT = %d;\nstatic const uint8_t %s_START = %d;\n' % (
            ident, len(res), ident, sid['start']))
    print('wrote', a.out_h)


if __name__ == '__main__':
    main()

#!/usr/bin/env python3
"""sim6502.py - reference instruction set model for the cpu6510 IP (verification only).

Written independently of the RTL: table-driven, decoded from the assembler's opcode table. Models
the cpu6510 memory map and the behaviour the RTL promises (documented NMOS opcodes, NMOS decimal
mode, IRQ checked before every opcode fetch, no one-instruction delay after CLI / PLP).

Usage: python -I sim6502.py image.mem trace.txt [max_instructions]
Writes one line per executed instruction: PC A X Y P S (P with bits 5 and 4 masked), then
"RAM" and the 2 KB memory, then "APB" and the bytes written to the $D000-$DFFF window.
The testbench (tb_cpu6510.v, MODE 0) writes the same format; compare with cmp_trace.py.
Test hooks (same as the testbench): port_i = $3C; IRQ is active while the port data register
holds $5A; the run stops at a JMP to itself.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from asm6502 import OPS  # noqa: E402

DECODE = {}
for mn, modes in OPS.items():
    for mode, code in modes.items():
        DECODE[code] = (mn, mode)

PORT_IN = 0x3C


class CPU:
    def __init__(self, mem):
        self.ram = list(mem)
        self.apb = {}
        self.ddr = 0
        self.pdat = 0
        self.a = self.x = self.y = 0
        self.s = 0xFD
        self.n = self.v = self.d = self.z = self.c = 0
        self.i = 1
        self.pc = self.rd(0xFFFC) | (self.rd(0xFFFD) << 8)

    # ------------------------------------------------------------ memory map
    def rd(self, a):
        a &= 0xFFFF
        if a == 0:
            return self.ddr
        if a == 1:
            return (self.ddr & self.pdat) | (~self.ddr & PORT_IN & 0xFF)
        if a < 0x800 or a >= 0xF800:
            return self.ram[a & 0x7FF]
        if 0xD000 <= a < 0xE000:
            return self.apb.get(a, 0)
        if 0xE000 <= a < 0xE100:
            raise RuntimeError('UART access at $%04X (not modelled)' % a)
        return 0xFF

    def wr(self, a, v):
        a &= 0xFFFF
        v &= 0xFF
        if a < 0x800 or a >= 0xF800:
            self.ram[a & 0x7FF] = v
            if a == 0:
                self.ddr = v
            elif a == 1:
                self.pdat = v
        elif 0xD000 <= a < 0xE000:
            self.apb[a] = v
        elif 0xE000 <= a < 0xE100:
            raise RuntimeError('UART access at $%04X (not modelled)' % a)

    # ------------------------------------------------------------ helpers
    def p(self, b):
        return (self.n << 7) | (self.v << 6) | 0x20 | (b << 4) | (self.d << 3) | (self.i << 2) | (self.z << 1) | self.c

    def setp(self, v):
        self.n, self.v, self.d = (v >> 7) & 1, (v >> 6) & 1, (v >> 3) & 1
        self.i, self.z, self.c = (v >> 2) & 1, (v >> 1) & 1, v & 1

    def nz(self, v):
        v &= 0xFF
        self.n = v >> 7
        self.z = int(v == 0)
        return v

    def push(self, v):
        self.wr(0x100 | self.s, v)
        self.s = (self.s - 1) & 0xFF

    def pull(self):
        self.s = (self.s + 1) & 0xFF
        return self.rd(0x100 | self.s)

    def fetch(self):
        v = self.rd(self.pc)
        self.pc = (self.pc + 1) & 0xFFFF
        return v

    def irq_line(self):
        return self.pdat == 0x5A

    def interrupt(self, vec, b):
        self.push(self.pc >> 8)
        self.push(self.pc & 0xFF)
        self.push(self.p(b))
        self.i = 1
        self.pc = self.rd(vec) | (self.rd(vec + 1) << 8)

    # ------------------------------------------------------------ arithmetic
    def adc(self, m):
        a, c = self.a, self.c
        if not self.d:
            r = a + m + c
            self.v = int(((a ^ r) & (m ^ r) & 0x80) != 0)
            self.c = int(r > 0xFF)
            self.a = self.nz(r)
            return
        # NMOS decimal: Z from the binary sum, N and V from the intermediate result
        self.z = int(((a + m + c) & 0xFF) == 0)
        al = (a & 0x0F) + (m & 0x0F) + c
        if al >= 0x0A:
            al = ((al + 0x06) & 0x0F) + 0x10
        r = (a & 0xF0) + (m & 0xF0) + al
        sr = (a & 0xF0) - (0x100 if a & 0x80 else 0) + (m & 0xF0) - (0x100 if m & 0x80 else 0) + al
        self.n = (r >> 7) & 1
        self.v = int(sr < -128 or sr > 127)
        if r >= 0xA0:
            r += 0x60
        self.c = int(r >= 0x100)
        self.a = r & 0xFF

    def sbc(self, m):
        a, c = self.a, self.c
        r = a - m - (1 - c)
        self.v = int(((a ^ m) & (a ^ r) & 0x80) != 0)
        self.c = int(r >= 0)
        self.nz(r)
        if not self.d:
            self.a = r & 0xFF
            return
        al = (a & 0x0F) - (m & 0x0F) + c - 1
        if al < 0:
            al = ((al - 0x06) & 0x0F) - 0x10
        r = (a & 0xF0) - (m & 0xF0) + al
        if r < 0:
            r -= 0x60
        self.a = r & 0xFF

    def cmp(self, reg, m):
        r = reg - m
        self.c = int(r >= 0)
        self.nz(r)

    # ------------------------------------------------------------ one instruction
    def ea(self, mode):
        if mode == 'zp':
            return self.fetch()
        if mode == 'zpx':
            return (self.fetch() + self.x) & 0xFF
        if mode == 'zpy':
            return (self.fetch() + self.y) & 0xFF
        if mode in ('abs', 'abx', 'aby'):
            lo = self.fetch()
            a = lo | (self.fetch() << 8)
            if mode == 'abx':
                a += self.x
            elif mode == 'aby':
                a += self.y
            return a & 0xFFFF
        if mode == 'izx':
            z = (self.fetch() + self.x) & 0xFF
            return self.rd(z) | (self.rd((z + 1) & 0xFF) << 8)
        if mode == 'izy':
            z = self.fetch()
            return ((self.rd(z) | (self.rd((z + 1) & 0xFF) << 8)) + self.y) & 0xFFFF
        raise RuntimeError(mode)

    def step(self):
        """Execute one instruction. Returns False on a JMP to itself."""
        if self.irq_line() and not self.i:
            self.interrupt(0xFFFE, 0)
            return True
        pc0 = self.pc
        op = self.fetch()
        if op not in DECODE:                     # undocumented: NOP of 1 or 2 bytes (RTL behaviour)
            raise RuntimeError('undocumented opcode $%02X at $%04X' % (op, pc0))
        mn, mode = DECODE[op]
        if mode == 'imm':
            m = self.fetch()
        elif mode == 'rel':
            off = self.fetch()
            off -= 0x100 if off & 0x80 else 0
            flag = {'BPL': not self.n, 'BMI': self.n, 'BVC': not self.v, 'BVS': self.v,
                    'BCC': not self.c, 'BCS': self.c, 'BNE': not self.z, 'BEQ': self.z}[mn]
            if flag:
                self.pc = (self.pc + off) & 0xFFFF
            return True
        elif mode in ('imp', 'acc'):
            m = None
        elif mn == 'JMP':
            lo = self.fetch()
            a = lo | (self.fetch() << 8)
            if mode == 'ind':
                a = self.rd(a) | (self.rd((a & 0xFF00) | ((a + 1) & 0xFF)) << 8)
            self.pc = a
            return self.pc != pc0
        elif mn == 'JSR':
            lo = self.fetch()
            hi = self.rd(self.pc)                 # pc points at the high byte
            self.push(self.pc >> 8)
            self.push(self.pc & 0xFF)
            self.pc = lo | (hi << 8)
            return True
        else:
            addr = self.ea(mode)
            m = None
        # -------------------------------------------------------- execute
        if mn in ('STA', 'STX', 'STY'):
            self.wr(addr, {'STA': self.a, 'STX': self.x, 'STY': self.y}[mn])
            return True
        if mn in ('ASL', 'LSR', 'ROL', 'ROR', 'INC', 'DEC'):
            v = self.a if mode == 'acc' else self.rd(addr)
            if mn == 'ASL':
                self.c, v = v >> 7, v << 1
            elif mn == 'LSR':
                self.c, v = v & 1, v >> 1
            elif mn == 'ROL':
                self.c, v = v >> 7, (v << 1) | self.c
            elif mn == 'ROR':
                self.c, v = v & 1, (v >> 1) | (self.c << 7)
            elif mn == 'INC':
                v += 1
            else:
                v -= 1
            v = self.nz(v)
            if mode == 'acc':
                self.a = v
            else:
                self.wr(addr, v)
            return True
        if m is None and mode not in ('imp', 'acc'):
            m = self.rd(addr)
        if mn == 'LDA': self.a = self.nz(m)
        elif mn == 'LDX': self.x = self.nz(m)
        elif mn == 'LDY': self.y = self.nz(m)
        elif mn == 'AND': self.a = self.nz(self.a & m)
        elif mn == 'ORA': self.a = self.nz(self.a | m)
        elif mn == 'EOR': self.a = self.nz(self.a ^ m)
        elif mn == 'ADC': self.adc(m)
        elif mn == 'SBC': self.sbc(m)
        elif mn == 'CMP': self.cmp(self.a, m)
        elif mn == 'CPX': self.cmp(self.x, m)
        elif mn == 'CPY': self.cmp(self.y, m)
        elif mn == 'BIT':
            self.z = int((self.a & m) == 0)
            self.n, self.v = (m >> 7) & 1, (m >> 6) & 1
        elif mn == 'TAX': self.x = self.nz(self.a)
        elif mn == 'TAY': self.y = self.nz(self.a)
        elif mn == 'TXA': self.a = self.nz(self.x)
        elif mn == 'TYA': self.a = self.nz(self.y)
        elif mn == 'TSX': self.x = self.nz(self.s)
        elif mn == 'TXS': self.s = self.x
        elif mn == 'INX': self.x = self.nz(self.x + 1)
        elif mn == 'INY': self.y = self.nz(self.y + 1)
        elif mn == 'DEX': self.x = self.nz(self.x - 1)
        elif mn == 'DEY': self.y = self.nz(self.y - 1)
        elif mn == 'CLC': self.c = 0
        elif mn == 'SEC': self.c = 1
        elif mn == 'CLI': self.i = 0
        elif mn == 'SEI': self.i = 1
        elif mn == 'CLD': self.d = 0
        elif mn == 'SED': self.d = 1
        elif mn == 'CLV': self.v = 0
        elif mn == 'NOP': pass
        elif mn == 'PHA': self.push(self.a)
        elif mn == 'PHP': self.push(self.p(1))
        elif mn == 'PLA': self.a = self.nz(self.pull())
        elif mn == 'PLP': self.setp(self.pull())
        elif mn == 'RTS':
            lo = self.pull()
            self.pc = ((lo | (self.pull() << 8)) + 1) & 0xFFFF
        elif mn == 'RTI':
            self.setp(self.pull())
            lo = self.pull()
            self.pc = lo | (self.pull() << 8)
        elif mn == 'BRK':
            self.pc = (self.pc + 1) & 0xFFFF
            self.interrupt(0xFFFE, 1)
        else:
            raise RuntimeError('not modelled: ' + mn)
        return True


def main(argv):
    mem = [int(l, 16) for l in open(argv[1]) if l.strip()]
    limit = int(argv[3]) if len(argv) > 3 else 2000000
    cpu = CPU(mem)
    out = []
    n = 0
    while n < limit:
        if not (cpu.irq_line() and not cpu.i):
            out.append('%04X %02X %02X %02X %02X %02X' % (cpu.pc, cpu.a, cpu.x, cpu.y, cpu.p(0) & 0xCF, cpu.s))
            n += 1
        if not cpu.step():
            break
    with open(argv[2], 'w', newline='\n') as f:
        f.write('\n'.join(out) + '\nRAM\n')
        for i in range(0, 2048, 16):
            f.write(' '.join('%02X' % b for b in cpu.ram[i:i + 16]) + '\n')
        f.write('APB\n')
        for a in sorted(cpu.apb):
            f.write('%04X %02X\n' % (a, cpu.apb[a]))
    print('%d instructions, end PC $%04X' % (n, cpu.pc))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))

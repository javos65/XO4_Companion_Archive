#!/usr/bin/env python3
"""asm6502.py - small two-pass 6502 assembler for the cpu6510 IP.

Usage:  python -I asm6502.py source.asm [-o image.mem] [-l listing.lst] [-b image.bin]

Output: a 2048-line .mem file (one hex byte per line) for the cpu6510 2 KB memory. The memory is
visible at $0000-$07FF and again at $F800-$FFFF, so an address A is stored at offset A & $7FF.
$0000-$01FF (zero page and stack) and $F800-$F9FF are the same cells: put code at $FA00 or higher.

Syntax (one statement per line, ';' starts a comment):
    label:                    label (may be followed by a statement)
    NAME = expr               constant
    .org expr                 set the address
    .byte expr|"text", ...    bytes
    .word expr, ...           16-bit words, little endian
    .fill count [, value]     repeat a byte
    LDA #expr  LDA expr  LDA expr,X  LDA expr,Y  LDA (expr,X)  LDA (expr),Y  JMP (expr)  ASL A / ASL
Expressions: $hex %bin decimal 'c', labels, * (current address), + - * / & | ^ << >> ( ),
<expr low byte, >expr high byte. Zero page addressing is used when the value is known in pass 1
and below $100.
"""
import re
import sys

# ---------------------------------------------------------------- opcode table (documented NMOS)
# mode keys: imp acc imm zp zpx zpy abs abx aby ind izx izy rel
OPS = {
    'ADC': {'imm': 0x69, 'zp': 0x65, 'zpx': 0x75, 'abs': 0x6D, 'abx': 0x7D, 'aby': 0x79, 'izx': 0x61, 'izy': 0x71},
    'AND': {'imm': 0x29, 'zp': 0x25, 'zpx': 0x35, 'abs': 0x2D, 'abx': 0x3D, 'aby': 0x39, 'izx': 0x21, 'izy': 0x31},
    'ASL': {'acc': 0x0A, 'zp': 0x06, 'zpx': 0x16, 'abs': 0x0E, 'abx': 0x1E},
    'BCC': {'rel': 0x90}, 'BCS': {'rel': 0xB0}, 'BEQ': {'rel': 0xF0}, 'BMI': {'rel': 0x30},
    'BNE': {'rel': 0xD0}, 'BPL': {'rel': 0x10}, 'BVC': {'rel': 0x50}, 'BVS': {'rel': 0x70},
    'BIT': {'zp': 0x24, 'abs': 0x2C},
    'BRK': {'imp': 0x00},
    'CLC': {'imp': 0x18}, 'CLD': {'imp': 0xD8}, 'CLI': {'imp': 0x58}, 'CLV': {'imp': 0xB8},
    'CMP': {'imm': 0xC9, 'zp': 0xC5, 'zpx': 0xD5, 'abs': 0xCD, 'abx': 0xDD, 'aby': 0xD9, 'izx': 0xC1, 'izy': 0xD1},
    'CPX': {'imm': 0xE0, 'zp': 0xE4, 'abs': 0xEC},
    'CPY': {'imm': 0xC0, 'zp': 0xC4, 'abs': 0xCC},
    'DEC': {'zp': 0xC6, 'zpx': 0xD6, 'abs': 0xCE, 'abx': 0xDE},
    'DEX': {'imp': 0xCA}, 'DEY': {'imp': 0x88},
    'EOR': {'imm': 0x49, 'zp': 0x45, 'zpx': 0x55, 'abs': 0x4D, 'abx': 0x5D, 'aby': 0x59, 'izx': 0x41, 'izy': 0x51},
    'INC': {'zp': 0xE6, 'zpx': 0xF6, 'abs': 0xEE, 'abx': 0xFE},
    'INX': {'imp': 0xE8}, 'INY': {'imp': 0xC8},
    'JMP': {'abs': 0x4C, 'ind': 0x6C},
    'JSR': {'abs': 0x20},
    'LDA': {'imm': 0xA9, 'zp': 0xA5, 'zpx': 0xB5, 'abs': 0xAD, 'abx': 0xBD, 'aby': 0xB9, 'izx': 0xA1, 'izy': 0xB1},
    'LDX': {'imm': 0xA2, 'zp': 0xA6, 'zpy': 0xB6, 'abs': 0xAE, 'aby': 0xBE},
    'LDY': {'imm': 0xA0, 'zp': 0xA4, 'zpx': 0xB4, 'abs': 0xAC, 'abx': 0xBC},
    'LSR': {'acc': 0x4A, 'zp': 0x46, 'zpx': 0x56, 'abs': 0x4E, 'abx': 0x5E},
    'NOP': {'imp': 0xEA},
    'ORA': {'imm': 0x09, 'zp': 0x05, 'zpx': 0x15, 'abs': 0x0D, 'abx': 0x1D, 'aby': 0x19, 'izx': 0x01, 'izy': 0x11},
    'PHA': {'imp': 0x48}, 'PHP': {'imp': 0x08}, 'PLA': {'imp': 0x68}, 'PLP': {'imp': 0x28},
    'ROL': {'acc': 0x2A, 'zp': 0x26, 'zpx': 0x36, 'abs': 0x2E, 'abx': 0x3E},
    'ROR': {'acc': 0x6A, 'zp': 0x66, 'zpx': 0x76, 'abs': 0x6E, 'abx': 0x7E},
    'RTI': {'imp': 0x40}, 'RTS': {'imp': 0x60},
    'SBC': {'imm': 0xE9, 'zp': 0xE5, 'zpx': 0xF5, 'abs': 0xED, 'abx': 0xFD, 'aby': 0xF9, 'izx': 0xE1, 'izy': 0xF1},
    'SEC': {'imp': 0x38}, 'SED': {'imp': 0xF8}, 'SEI': {'imp': 0x78},
    'STA': {'zp': 0x85, 'zpx': 0x95, 'abs': 0x8D, 'abx': 0x9D, 'aby': 0x99, 'izx': 0x81, 'izy': 0x91},
    'STX': {'zp': 0x86, 'zpy': 0x96, 'abs': 0x8E},
    'STY': {'zp': 0x84, 'zpx': 0x94, 'abs': 0x8C},
    'TAX': {'imp': 0xAA}, 'TAY': {'imp': 0xA8}, 'TSX': {'imp': 0xBA}, 'TXA': {'imp': 0x8A},
    'TXS': {'imp': 0x9A}, 'TYA': {'imp': 0x98},
}
SIZE = {'imp': 1, 'acc': 1, 'imm': 2, 'zp': 2, 'zpx': 2, 'zpy': 2, 'rel': 2, 'izx': 2, 'izy': 2,
        'abs': 3, 'abx': 3, 'aby': 3, 'ind': 3}


class AsmError(Exception):
    pass


# ---------------------------------------------------------------- expressions
_TOK = re.compile(r"\s*(?:(\$[0-9A-Fa-f]+)|(%[01]+)|(\d+)|('.')|([A-Za-z_]\w*)|(<<|>>|[-+*/&|^~()<>]))")


def evaluate(expr, syms, pc):
    """Return the value, or None when a symbol is not (yet) defined."""
    toks = []
    pos = 0
    s = expr.strip()
    while pos < len(s):
        m = _TOK.match(s, pos)
        if not m or m.end() == pos:
            raise AsmError('bad expression: ' + expr)
        pos = m.end()
        h, b, d, c, n, o = m.groups()
        if h:   toks.append(('n', int(h[1:], 16)))
        elif b: toks.append(('n', int(b[1:], 2)))
        elif d: toks.append(('n', int(d)))
        elif c: toks.append(('n', ord(c[1])))
        elif n: toks.append(('s', n.upper()))
        else:   toks.append(('o', o))
    missing = []
    i = [0]

    def peek():
        return toks[i[0]] if i[0] < len(toks) else ('e', None)

    def take():
        t = peek()
        i[0] += 1
        return t

    def binary(level):
        ops = [('|',), ('^',), ('&',), ('<<', '>>'), ('+', '-'), ('*', '/')]
        if level == len(ops):
            return unary()
        v = binary(level + 1)
        while peek()[0] == 'o' and peek()[1] in ops[level]:
            o = take()[1]
            r = binary(level + 1)
            v = {'|': v | r, '^': v ^ r, '&': v & r, '<<': v << r, '>>': v >> r, '+': v + r,
                 '-': v - r, '*': v * r, '/': v // r if r else 0}[o]
        return v

    def unary():
        t = peek()
        if t == ('o', '-'):
            take(); return -unary()
        if t == ('o', '~'):
            take(); return ~unary()
        if t == ('o', '<'):                    # low byte of the rest of the expression
            take(); return binary(0) & 0xFF
        if t == ('o', '>'):                    # high byte of the rest of the expression
            take(); return (binary(0) >> 8) & 0xFF
        return primary()

    def primary():
        t = take()
        if t[0] == 'n':
            return t[1]
        if t[0] == 's':
            if t[1] in syms:
                return syms[t[1]]
            missing.append(t[1])
            return 0
        if t == ('o', '*'):
            return pc
        if t == ('o', '('):
            v = binary(0)
            if take() != ('o', ')'):
                raise AsmError('missing ) in ' + expr)
            return v
        raise AsmError('bad expression: ' + expr)

    v = binary(0)
    if i[0] != len(toks):
        raise AsmError('bad expression: ' + expr)
    return None if missing else v


def split_args(s):
    """Split on commas outside quotes."""
    out, cur, q, i = [], '', False, 0
    while i < len(s):
        ch = s[i]
        if not q and ch == "'" and i + 2 < len(s) and s[i + 2] == "'":
            cur += s[i:i + 3]
            i += 3
            continue
        if ch == '"':
            q = not q
        if ch == ',' and not q:
            out.append(cur)
            cur = ''
        else:
            cur += ch
        i += 1
    out.append(cur)
    return [a.strip() for a in out]


def strip_comment(line):
    q = False
    i = 0
    while i < len(line):
        ch = line[i]
        if ch == '"':
            q = not q
        elif not q and ch == "'" and i + 2 < len(line) and line[i + 2] == "'":
            i += 3                              # character literal, e.g. ';'
            continue
        elif ch == ';' and not q:
            return line[:i]
        i += 1
    return line


# ---------------------------------------------------------------- operand parsing
def parse_operand(op):
    """Return (kind, expr): kind in none acc imm ind izx izy x y plain."""
    op = op.strip()
    if op == '':
        return 'none', None
    if op.upper() == 'A':
        return 'acc', None
    if op.startswith('#'):
        return 'imm', op[1:]
    m = re.match(r'^\((.*),\s*[Xx]\s*\)$', op)
    if m:
        return 'izx', m.group(1)
    m = re.match(r'^\((.*)\)\s*,\s*[Yy]$', op)
    if m:
        return 'izy', m.group(1)
    m = re.match(r'^\((.*)\)$', op)
    if m:
        return 'ind', m.group(1)
    m = re.match(r'^(.*),\s*([XxYy])$', op)
    if m:
        return m.group(2).lower(), m.group(1)
    return 'plain', op


def choose_mode(mn, kind, val_known, val):
    modes = OPS[mn]
    small = val_known and 0 <= val < 0x100
    if kind == 'none':
        if 'imp' in modes:
            return 'imp'
        if 'acc' in modes:
            return 'acc'
    elif kind == 'acc':
        if 'acc' in modes:
            return 'acc'
    elif kind in ('imm', 'izx', 'izy', 'ind'):
        if kind in modes:
            return kind
    elif kind == 'plain':
        if 'rel' in modes:
            return 'rel'
        if small and 'zp' in modes:
            return 'zp'
        if 'abs' in modes:
            return 'abs'
    elif kind == 'x':
        if small and 'zpx' in modes:
            return 'zpx'
        if 'abx' in modes:
            return 'abx'
    elif kind == 'y':
        if small and 'zpy' in modes:
            return 'zpy'
        if 'aby' in modes:
            return 'aby'
    raise AsmError('addressing mode not available for ' + mn)


# ---------------------------------------------------------------- assembler
def assemble(lines):
    syms = {}
    modes = {}                     # line index -> mode chosen in pass 1
    image = {}                     # address -> byte
    listing = []
    for pas in (1, 2):
        pc = 0
        for ln, raw in enumerate(lines):
            text = strip_comment(raw).rstrip()
            out = []
            addr0 = pc
            try:
                s = text.strip()
                m = re.match(r'^([A-Za-z_][\w]*):\s*(.*)$', s)
                if m:
                    name = m.group(1).upper()
                    if pas == 1:
                        if name in syms:
                            raise AsmError('label defined twice: ' + name)
                        syms[name] = pc
                    s = m.group(2).strip()
                m = re.match(r'^([A-Za-z_][\w]*)\s*=\s*(.+)$', s)
                if m:
                    v = evaluate(m.group(2), syms, pc)
                    if v is None:
                        if pas == 2:
                            raise AsmError('undefined symbol in ' + m.group(2))
                    else:
                        syms[m.group(1).upper()] = v
                    s = ''
                if s:
                    parts = s.split(None, 1)
                    word = parts[0].upper()
                    rest = parts[1] if len(parts) > 1 else ''
                    if word == '.ORG':
                        v = evaluate(rest, syms, pc)
                        if v is None:
                            raise AsmError('.org needs a known value')
                        pc = addr0 = v
                    elif word == '.BYTE':
                        for a in split_args(rest):
                            if a.startswith('"') and a.endswith('"'):
                                out += [ord(c) for c in a[1:-1]]
                            else:
                                v = evaluate(a, syms, pc)
                                if v is None and pas == 2:
                                    raise AsmError('undefined symbol in ' + a)
                                out.append((v or 0) & 0xFF)
                    elif word == '.WORD':
                        for a in split_args(rest):
                            v = evaluate(a, syms, pc)
                            if v is None and pas == 2:
                                raise AsmError('undefined symbol in ' + a)
                            v = v or 0
                            out += [v & 0xFF, (v >> 8) & 0xFF]
                    elif word == '.FILL':
                        a = split_args(rest)
                        n = evaluate(a[0], syms, pc)
                        if n is None:
                            raise AsmError('.fill needs a known count')
                        f = evaluate(a[1], syms, pc) if len(a) > 1 else 0
                        out += [(f or 0) & 0xFF] * n
                    elif word in OPS:
                        kind, expr = parse_operand(rest)
                        val = evaluate(expr, syms, pc) if expr is not None else None
                        if pas == 1:
                            mode = choose_mode(word, kind, val is not None, val if val is not None else 0)
                            modes[ln] = mode
                        else:
                            mode = modes[ln]
                            if expr is not None and val is None:
                                raise AsmError('undefined symbol in ' + expr)
                        out.append(OPS[word][mode])
                        n = SIZE[mode]
                        v = val or 0
                        if mode == 'rel':
                            d = v - (pc + 2)
                            if pas == 2 and not -128 <= d <= 127:
                                raise AsmError('branch out of range (%d)' % d)
                            out.append(d & 0xFF)
                        elif n == 2:
                            if pas == 2 and not -128 <= v <= 255:
                                raise AsmError('value does not fit in a byte: ' + expr)
                            out.append(v & 0xFF)
                        elif n == 3:
                            out += [v & 0xFF, (v >> 8) & 0xFF]
                    else:
                        raise AsmError('unknown statement: ' + word)
            except AsmError as e:
                raise AsmError('line %d: %s\n    %s' % (ln + 1, e, raw.rstrip()))
            if pas == 2:
                for i, b in enumerate(out):
                    a = addr0 + i
                    if a in image:
                        raise AsmError('line %d: address $%04X written twice' % (ln + 1, a))
                    image[a] = b
                listing.append('%04X  %-12s %s' % (addr0, ' '.join('%02X' % b for b in out[:4]), raw.rstrip()))
            pc = addr0 + len(out)
    return image, syms, listing


def to_mem(image):
    mem = [0] * 2048
    owner = {}
    for a, b in image.items():
        if not (0 <= a < 0x800 or 0xF800 <= a <= 0xFFFF):
            raise AsmError('address $%04X is outside the 2 KB memory ($0000-$07FF, $F800-$FFFF)' % a)
        o = a & 0x7FF
        if o in owner and owner[o] != a:
            raise AsmError('$%04X and $%04X are the same memory cell' % (owner[o], a))
        owner[o] = a
        mem[o] = b
    return mem


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return 1
    src = argv[1]
    out_mem = src.rsplit('.', 1)[0] + '.mem'
    out_lst = None
    out_bin = None
    i = 2
    while i < len(argv):
        if argv[i] == '-o':
            out_mem = argv[i + 1]
        elif argv[i] == '-l':
            out_lst = argv[i + 1]
        elif argv[i] == '-b':
            out_bin = argv[i + 1]
        else:
            print('unknown option ' + argv[i])
            return 1
        i += 2
    with open(src, encoding='ascii') as f:
        lines = f.read().splitlines()
    try:
        image, syms, listing = assemble(lines)
        mem = to_mem(image)
    except AsmError as e:
        print('error: %s' % e)
        return 1
    with open(out_mem, 'w', newline='\n') as f:
        f.write(''.join('%02X\n' % b for b in mem))
    if out_lst:
        with open(out_lst, 'w', newline='\n') as f:
            f.write('\n'.join(listing) + '\n\nsymbols\n')
            for k in sorted(syms):
                f.write('%-16s $%04X\n' % (k, syms[k]))
    if out_bin:
        with open(out_bin, 'wb') as f:
            f.write(bytes(mem))
    code = [a for a in image if a >= 0xF800]
    print('%s: %d bytes, %d in $F800-$FFFF, written %s' % (src, len(image), len(code), out_mem))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))

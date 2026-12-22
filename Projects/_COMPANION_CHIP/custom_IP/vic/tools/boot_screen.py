"""boot_screen.py - init files for the start-up screen of the XO4 Companion chip (VICII).

Writes three Lattice "hex" memory files (one byte per line) for the Propel RAM_DP_True blocks:
  boot_fnt.mem  ram_fnt  2048 B  minimal C64 font: A-Z, 0-9, '*' (space = empty); 16-byte slot per code
  boot_scr.mem  ram_scr  1024 B  40 x 25 screen codes (ASCII): two centred lines, spaces elsewhere
  boot_col.mem  ram_col  1024 B  colour RAM: low nibble = text colour index
The 6510 firmware (fw6510.asm 1.1) switches the screen on and sets the boot colours in CLUT3.
The version text "Vxx" is read from the VERSION of custom_IP/mkr_spi/rtl/mkr_spi.v, so run this
script again (then rebuild) after every version change.

Run:  python -I boot_screen.py [--out DIR]
"""
import argparse
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..', '..'))
FONT_H = os.path.join(ROOT, 'VICII', 'XO4_SW', 'src', 'font_c64.h')
MKR_SPI = os.path.join(ROOT, 'custom_IP', 'mkr_spi', 'rtl', 'mkr_spi.v')
OUT = os.path.join(ROOT, 'VICII', 'soc', 'init')

COLS, ROWS = 40, 25
# colour indices (CLUT3, loaded by the firmware): keep in step with fw6510.asm
C_TEXT0, C_BORDER, C_SCREEN, C_TEXT1 = 8, 9, 10, 11
CHARS = set('ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789*')


def read_font(path):
    font = {}
    rx = re.compile(r'\{([^}]*)\},?\s*/\*\s*0x([0-9A-Fa-f]{2})')
    with open(path, encoding='utf-8') as f:
        for line in f:
            m = rx.search(line)
            if m:
                rows = [int(v, 16) for v in m.group(1).split(',')]
                assert len(rows) == 8, line
                font[int(m.group(2), 16)] = rows
    assert len(font) == 128, len(font)
    return font


def read_version(path):
    with open(path, encoding='utf-8') as f:
        m = re.search(r"mkr_spi_hub\s*#\(\s*\.VERSION\(8'h([0-9A-Fa-f]{2})\)", f.read())
    assert m, 'VERSION not found in ' + path
    return m.group(1).upper()


def write_mem(path, data):
    with open(path, 'w', newline='\n') as f:
        f.write(''.join('%02X\n' % b for b in data))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--out', default=OUT)
    a = ap.parse_args()
    font = read_font(FONT_H)
    ver = read_version(MKR_SPI)
    lines = [(1, '** XO4 COMPANION V' + ver + ' **', C_TEXT0),     # row 0 and 2 blank
             (3, 'VICII 6569  SID 6581', C_TEXT1)]

    fnt = bytearray(2048)
    for ch in CHARS:
        c = ord(ch)
        fnt[16 * c:16 * c + 8] = bytes(font[c])
    scr = bytearray(b' ' * 1024)
    col = bytearray([C_TEXT1] * 1024)
    for row, text, colour in lines:
        missing = set(text) - CHARS - {' '}
        assert not missing, 'not in the boot font: %r' % missing
        x0 = (COLS - len(text)) // 2
        for i, ch in enumerate(text):
            scr[row * COLS + x0 + i] = ord(ch)
            col[row * COLS + x0 + i] = colour

    os.makedirs(a.out, exist_ok=True)
    for name, data in (('boot_fnt.mem', fnt), ('boot_scr.mem', scr), ('boot_col.mem', col)):
        write_mem(os.path.join(a.out, name), data)
    for _, text, _ in lines:
        print('  |%s|' % text.center(COLS))
    print('version V%s, %d font characters, files in %s' % (ver, len(CHARS), a.out))


if __name__ == '__main__':
    main()

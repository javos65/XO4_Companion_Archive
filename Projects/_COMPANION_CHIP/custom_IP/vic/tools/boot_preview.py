"""boot_preview.py - render the start-up screen from the boot init files to a PNG (720 x 480).

Model of the VIC text mode: 40 border pixels left/right, 320 x 200 window with 2 x 2 pixels on
lines 40-439, 8-line font (bit 7 = left pixel), colours from CLUT3 entries 8-10 as set by fw6510 1.1.
Run:  python -I boot_preview.py   (after boot_screen.py)
"""
import os
import struct
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
INIT = os.path.normpath(os.path.join(HERE, '..', '..', '..', 'VICII', 'soc', 'init'))
CLUT = {8: (0xB2, 0x88, 0x09), 9: (0x4B, 0x3D, 0x11), 10: (0x78, 0x5A, 0x00), 11: (0xA5, 0x7F, 0x0B)}
BORDER, BG = 9, 10


def load(name):
    with open(os.path.join(INIT, name)) as f:
        return [int(l, 16) for l in f if l.strip()]


def main():
    fnt, scr, col = load('boot_fnt.mem'), load('boot_scr.mem'), load('boot_col.mem')
    W, H = 720, 480
    img = [[CLUT[BORDER]] * W for _ in range(H)]
    for y in range(200):
        for x in range(320):
            cell = (y // 8) * 40 + x // 8
            bits = fnt[16 * (scr[cell] & 0x7F) + y % 8]
            on = (bits >> (7 - x % 8)) & 1
            c = CLUT[col[cell] & 15] if on else CLUT[BG]
            for dy in (0, 1):
                for dx in (0, 1):
                    img[40 + 2 * y + dy][40 + 2 * x + dx] = c
    raw = b''.join(b'\x00' + bytes(v for p in row for v in p) for row in img)

    def chunk(t, d):
        return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xFFFFFFFF)

    png = (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', W, H, 8, 2, 0, 0, 0)) +
           chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b''))
    out = os.path.join(INIT, 'boot_preview.png')
    with open(out, 'wb') as f:
        f.write(png)
    print('written', out)


if __name__ == '__main__':
    main()

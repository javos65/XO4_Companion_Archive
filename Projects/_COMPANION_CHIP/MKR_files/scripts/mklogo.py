"""mklogo.py - the Lattice logo and the Lattice Prompt logo (1:1, transparent PNGs) for VIC_Animation.

Splits the Lattice logo into three bitmap images for the VIC bitmap mode 1 (320 x 200, 4 bits per
pixel):
  blocks  the 3 x 3 blocks
  name    the name
  sub     the 'SEMICONDUCTOR' line
and makes one 24 x 21 sprite per block (an exact copy of that block, so the sprites cover the bitmap
blocks pixel for pixel) plus the final screen position of each of the 9 blocks. The second logo
(Lattice Prompt) is one more bitmap image, 'prompt'.

The Lattice logo is not scaled; the Prompt logo is scaled to PROMPT_SCALE (80 %). Placement: the Lattice logo centred horizontally (to 1/2 pixel) and UP lines
(25 % of the screen height) above the vertical centre; the Prompt logo centred horizontally and
PROMPT_UP lines above the vertical middle of the space between the Lattice logo and the bottom of
the screen. The edge pixels
(partly transparent) are mixed with black.

Colour table (CLUT0 for the bitmap and CLUT1 for the sprites, the same): 0 black (background /
transparent in sprites), 1-5 white, 6-10 Lattice yellow (FEB600), 11-15 Prompt yellow (FFC222), each
in 5 steps.

Usage: python -I mklogo.py lattice_logo.png lattice_prompt.png out.h preview.png
"""
import sys
from PIL import Image

T = 16                      # alpha threshold: pixels below it are not part of the logo
STEPS = 5
WHITE = (254, 254, 254)
YELLOW = (254, 182, 0)      # Lattice logo
YELLOW2 = (255, 194, 34)    # Prompt logo
BASE_WHITE, BASE_Y1, BASE_Y2 = 1, 1 + STEPS, 1 + 2 * STEPS
SCR_W, SCR_H = 320, 200
UP = SCR_H // 4             # the Lattice logo 25 % of the screen height above the centre
PROMPT_UP = 25              # the Prompt logo this many lines above the middle of the space below
PROMPT_SCALE = 0.8          # the Prompt logo 20 % smaller (the Lattice logo stays 1:1)

src, src2, outh, outpv = sys.argv[1:5]


def load(path, ybase, scale=1.0):
    im = Image.open(path).convert('RGBA')
    if scale != 1.0:                                    # Pillow resizes RGBA with premultiplied alpha
        im = im.resize((round(im.width * scale), round(im.height * scale)), Image.LANCZOS)
    w, h = im.size
    px = im.load()

    def ci(x, y):
        r, g, b, a = px[x, y]
        if a < T:
            return 0
        lum = max(r, g, b) / 255.0                      # edge pixels may also be darker
        k = max(1, min(STEPS, round(a / 255 * lum * STEPS)))
        return (ybase if b < r // 2 else BASE_WHITE) + k - 1   # yellow: little blue
    return w, h, [[ci(x, y) for x in range(w)] for y in range(h)]


W, H, idx = load(src, BASE_Y1)
W2, H2, idx2 = load(src2, BASE_Y2, PROMPT_SCALE)
on = lambda x, y: idx[y][x] != 0
is_yellow = lambda v: v >= BASE_Y1

# ---- the 9 blocks: connected parts left of the name
allx = [x for x in range(W) if any(on(x, y) for y in range(H))]
ally = [y for y in range(H) if any(on(x, y) for x in range(W))]
LX0, LX1, LY0, LY1 = allx[0], allx[-1], ally[0], ally[-1]

# connected parts of the whole logo; the blocks are the 9 large parts that fit a sprite, at the left
# (the logo is slanted: the last block column and the first letter share pixel columns)
seen = set()
parts = []
for y0 in range(H):
    for x0 in range(W):
        if on(x0, y0) and (x0, y0) not in seen:
            stack, pts = [(x0, y0)], []
            seen.add((x0, y0))
            while stack:
                cx, cy = stack.pop()
                pts.append((cx, cy))
                for nx, ny in ((cx + 1, cy), (cx - 1, cy), (cx, cy + 1), (cx, cy - 1)):
                    if 0 <= nx < W and 0 <= ny < H and on(nx, ny) and (nx, ny) not in seen:
                        seen.add((nx, ny))
                        stack.append((nx, ny))
            xs = [p[0] for p in pts]
            ys = [p[1] for p in pts]
            yel = sum(1 for p in pts if is_yellow(idx[p[1]][p[0]])) * 2 > len(pts)
            parts.append(dict(x0=min(xs), x1=max(xs), y0=min(ys), y1=max(ys), yellow=yel, pts=pts))
blocks = [p for p in parts if len(p['pts']) > 100 and p['x1'] - p['x0'] < 24 and p['y1'] - p['y0'] < 21
          and p['x1'] < LX0 + 70]
assert len(blocks) == 9, 'expected 9 blocks, found %d' % len(blocks)
inblock = set(pt for b in blocks for pt in b['pts'])
BLK_X1 = max(b['x1'] for b in blocks)
blocks.sort(key=lambda b: (b['y0'] // 8, b['x0']))     # rows top-down, then left-right
for i, b in enumerate(blocks):
    b['row'], b['col'] = i // 3, i % 3

# ---- name and sub line: right of the blocks, split at the empty row between them
text = lambda x, y: on(x, y) and (x, y) not in inblock
rows_r = [y for y in range(H) if any(text(x, y) for x in range(W))]
split = next(y for y in range(rows_r[0], rows_r[-1]) if not any(text(x, y) for x in range(W)))
def bbox(ya, yb):
    xs = [x for x in range(W) if any(text(x, y) for y in range(ya, yb + 1))]
    ys = [y for y in range(ya, yb + 1) if any(text(x, y) for x in range(W))]
    return xs[0], xs[-1], ys[0], ys[-1]
NAME = bbox(0, split - 1)
SUB = bbox(split, H - 1)

# ---- screen offsets
DX = (SCR_W - (LX0 + LX1 + 1)) // 2
DY = (SCR_H - (LY0 + LY1 + 1)) // 2 - UP
p_on = [(x, y) for y in range(H2) for x in range(W2) if idx2[y][x]]
PX0, PX1 = min(p[0] for p in p_on), max(p[0] for p in p_on)
PY0, PY1 = min(p[1] for p in p_on), max(p[1] for p in p_on)
free0 = LY1 + DY + 1                                   # first line below the Lattice logo
DX2 = (SCR_W - (PX0 + PX1 + 1)) // 2
DY2 = free0 + (SCR_H - free0 - (PY1 - PY0 + 1)) // 2 - PY0 - PROMPT_UP


def image(name, src_idx, sw, dx, dy, x0, x1, y0, y1, keep):
    sx0 = (x0 + dx) & ~1
    sx1 = (x1 + dx) | 1
    w, h = sx1 - sx0 + 1, y1 - y0 + 1
    rows = []
    for y in range(y0, y1 + 1):
        r = []
        for sx in range(sx0, sx1 + 1, 2):
            v = []
            for s in (sx, sx + 1):
                lx = s - dx
                v.append(src_idx[y][lx] if 0 <= lx < sw and keep(lx, y) else 0)
            r.append((v[0] << 4) | v[1])
        rows.append(r)
    return dict(name=name, x=sx0, y=y0 + dy, w=w, h=h, rows=rows)


# The rectangles of the name and the sub line start over the last block column: they carry those
# block pixels too (the same values), so they must be written after the blocks.
bx0 = min(b['x0'] for b in blocks)
imgs = [
    image('blocks', idx, W, DX, DY, bx0, BLK_X1, LY0, LY1, lambda x, y: (x, y) in inblock),
    image('name', idx, W, DX, DY, NAME[0], NAME[1], NAME[2], NAME[3], lambda x, y: y < split),
    image('sub', idx, W, DX, DY, SUB[0], SUB[1], SUB[2], SUB[3], lambda x, y: y >= split),
    image('prompt', idx2, W2, DX2, DY2, PX0, PX1, PY0, PY1, lambda x, y: True),
]
assert imgs[1]['y'] + imgs[1]['h'] <= imgs[2]['y'], 'name and sub line overlap'

# ---- the two text lines at the bottom: own 5 x 7 font (8 rows with the descender), 6 pixels a
# character, colour TXT_COL (white step 2 = 0x666666, dark grey), each line centred
TXT_LINES = ['XO4 PROMPT DEMONSTRATOR', 'Vic-ii / Sid Companion chip for Arduino mkr']
TXT_COL = BASE_WHITE + 1
TXT_GAP = 2                 # empty lines between the two text lines
TXT_BOTTOM = 4              # empty lines below the text
FONT = {
    ' ': [],
    'A': ['.###.', '#...#', '#...#', '#####', '#...#', '#...#', '#...#'],
    'C': ['.###.', '#...#', '#....', '#....', '#....', '#...#', '.###.'],
    'D': ['####.', '#...#', '#...#', '#...#', '#...#', '#...#', '####.'],
    'E': ['#####', '#....', '#....', '####.', '#....', '#....', '#####'],
    'M': ['#...#', '##.##', '#.#.#', '#.#.#', '#...#', '#...#', '#...#'],
    'N': ['#...#', '##..#', '#.#.#', '#..##', '#...#', '#...#', '#...#'],
    'O': ['.###.', '#...#', '#...#', '#...#', '#...#', '#...#', '.###.'],
    'P': ['####.', '#...#', '#...#', '####.', '#....', '#....', '#....'],
    'R': ['####.', '#...#', '#...#', '####.', '#.#..', '#..#.', '#...#'],
    'S': ['.####', '#....', '#....', '.###.', '....#', '....#', '####.'],
    'T': ['#####', '..#..', '..#..', '..#..', '..#..', '..#..', '..#..'],
    'V': ['#...#', '#...#', '#...#', '#...#', '#...#', '.#.#.', '..#..'],
    'X': ['#...#', '#...#', '.#.#.', '..#..', '.#.#.', '#...#', '#...#'],
    '4': ['...#.', '..##.', '.#.#.', '#..#.', '#####', '...#.', '...#.'],
    '-': ['.....', '.....', '.....', '.###.', '.....', '.....', '.....'],
    '/': ['....#', '...#.', '...#.', '..#..', '.#...', '.#...', '#....'],
    'a': ['.....', '.....', '.###.', '....#', '.####', '#...#', '.####'],
    'c': ['.....', '.....', '.###.', '#....', '#....', '#...#', '.###.'],
    'd': ['....#', '....#', '.####', '#...#', '#...#', '#...#', '.####'],
    'f': ['..##.', '.#...', '####.', '.#...', '.#...', '.#...', '.#...'],
    'h': ['#....', '#....', '####.', '#...#', '#...#', '#...#', '#...#'],
    'i': ['..#..', '.....', '.##..', '..#..', '..#..', '..#..', '.###.'],
    'k': ['#....', '#....', '#..#.', '#.#..', '##...', '#.#..', '#..#.'],
    'm': ['.....', '.....', '##.#.', '#.#.#', '#.#.#', '#.#.#', '#.#.#'],
    'n': ['.....', '.....', '####.', '#...#', '#...#', '#...#', '#...#'],
    'o': ['.....', '.....', '.###.', '#...#', '#...#', '#...#', '.###.'],
    'p': ['.....', '.....', '####.', '#...#', '#...#', '#...#', '####.', '#....'],
    'r': ['.....', '.....', '#.##.', '##..#', '#....', '#....', '#....'],
    'u': ['.....', '.....', '#...#', '#...#', '#...#', '#..##', '.##.#'],
}
txt_h = 2 * 8 + TXT_GAP
txt = [[0] * SCR_W for _ in range(txt_h)]
for ln, s in enumerate(TXT_LINES):
    w = len(s) * 6 - 1
    assert w <= SCR_W, 'text line too long: ' + s
    x0 = (SCR_W - w) // 2
    for i, ch in enumerate(s):
        for r, row in enumerate(FONT[ch]):
            for c, bit in enumerate(row):
                if bit == '#':
                    txt[ln * (8 + TXT_GAP) + r][x0 + 6 * i + c] = TXT_COL
tx = [x for x in range(SCR_W) if any(txt[y][x] for y in range(txt_h))]
imgs.append(image('text', txt, SCR_W, 0, SCR_H - TXT_BOTTOM - txt_h, tx[0], tx[-1], 0, txt_h - 1,
                  lambda x, y: True))
assert imgs[3]['y'] + imgs[3]['h'] <= imgs[4]['y'], 'Prompt logo and text overlap'
assert imgs[3]['y'] >= LY1 + DY + 1 and imgs[3]['y'] + imgs[3]['h'] <= SCR_H, 'prompt logo placement'


def sprite(b):
    assert b['x1'] - b['x0'] < 24 and b['y1'] - b['y0'] < 21
    g = [[0] * 24 for _ in range(21)]
    for x, y in b['pts']:
        g[y - b['y0']][x - b['x0']] = idx[y][x]
    return [(g[r][2 * c] << 4) | g[r][2 * c + 1] for r in range(21) for c in range(12)]


# one sprite per block: an exact copy of that block (the blocks differ a little in their edge
# pixels and size, so one white and one yellow picture would not cover the bitmap blocks exactly)
spr_blocks = [sprite(b) for b in blocks]

clut = [0x000000]
for base in (WHITE, YELLOW, YELLOW2):
    for k in range(1, STEPS + 1):
        clut.append(sum((round(c * k / STEPS) << s) for c, s in zip(base, (16, 8, 0))))
assert len(clut) == 16

# ---- header
with open(outh, 'w', newline='\n') as f:
    f.write('/* logo.h - generated by mkr/scripts/mklogo.py from lattice_logo.png and lattice_prompt.png\n')
    f.write(' * (1:1, not scaled). Four bitmap images (4 bits per pixel, high nibble = left, packed rows;\n')
    f.write(' * x and w even) at their place on the 320 x 200 screen, one 24 x 21 sprite per block (an\n')
    f.write(' * exact copy of it; 0 = transparent) and the final place of the 9 blocks.\n')
    f.write(' * Colours: 0 black, 1-5 white, 6-10 Lattice yellow, 11-15 Prompt yellow (edges mixed with\n')
    f.write(' * black). */\n')
    f.write('#ifndef LOGO_H_\n#define LOGO_H_\n\n')
    f.write('static const uint32_t logo_clut[16] = {\n    ')
    f.write(', '.join('0x%06X' % c for c in clut))
    f.write('\n};\n\n')
    for im_ in imgs:
        n = im_['name'].upper()
        f.write('#define LOGO_%s_X %d\n#define LOGO_%s_Y %d\n#define LOGO_%s_W %d\n#define LOGO_%s_H %d\n'
                % (n, im_['x'], n, im_['y'], n, im_['w'], n, im_['h']))
        f.write('static const uint8_t logo_img_%s[%d][%d] = {\n' % (im_['name'], im_['h'], im_['w'] // 2))
        for r in im_['rows']:
            f.write('    {' + ','.join('0x%02X' % v for v in r) + '},\n')
        f.write('};\n\n')
    f.write('static const uint8_t spr_block[9][252] = {     // same order as logo_blocks\n')
    for b, d in zip(blocks, spr_blocks):
        f.write('  { // row %d, column %d, %s\n' % (b['row'], b['col'], 'yellow' if b['yellow'] else 'white'))
        for r in range(21):
            f.write('    ' + ','.join('0x%02X' % v for v in d[r * 12:(r + 1) * 12]) + ',\n')
        f.write('  },\n')
    f.write('};\n\n')
    f.write('struct LogoBlock { int16_t x, y; uint8_t yellow, row, col; };   // top-left on the screen\n')
    f.write('static const LogoBlock logo_blocks[9] = {     // rows top-down, left to right\n')
    for b in blocks:
        f.write('    { %3d, %3d, %d, %d, %d },\n' % (b['x0'] + DX, b['y0'] + DY, b['yellow'], b['row'], b['col']))
    f.write('};\n\n#endif\n')

# ---- preview: the screen, 3x
pv = Image.new('RGB', (SCR_W, SCR_H), (0, 0, 0))
pp = pv.load()
for im_ in imgs:
    for r, row in enumerate(im_['rows']):
        for c, v in enumerate(row):
            for k, n in enumerate((v >> 4, v & 15)):
                if n:
                    cc = clut[n]
                    pp[im_['x'] + 2 * c + k, im_['y'] + r] = (cc >> 16, (cc >> 8) & 255, cc & 255)
pv.resize((SCR_W * 3, SCR_H * 3), Image.NEAREST).save(outpv)

print('Lattice logo x %d-%d y %d-%d on the screen; Prompt logo x %d-%d y %d-%d' %
      (LX0 + DX, LX1 + DX, LY0 + DY, LY1 + DY, PX0 + DX2, PX1 + DX2, PY0 + DY2, PY1 + DY2))
for im_ in imgs:
    print('%-6s x %3d y %3d  %3d x %2d  %5d bytes' % (im_['name'], im_['x'], im_['y'], im_['w'], im_['h'],
                                                     im_['w'] // 2 * im_['h']))

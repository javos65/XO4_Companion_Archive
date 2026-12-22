"""mkspr5.py - RAMio sprites for RAMio_Game from the user's sprite sheet (internal test use only).

- finds the figures in the sheet (columns with opaque pixels); runs wider than one figure are
  split at the column with the fewest opaque pixels
- uses figure 1 (standing), 5, 6, 7 (walking), 3 (jump), 13 / 14 (flying, second jump) and 4 (sitting),
  facing right; mirrored for left
- reduces the colours of these figures to 15 (+ 0 = transparent): the pair of colours with the
  lowest cost (pixels x weighted RGB distance) is merged into the more frequent one, locked
  colours are never merged away, so the kept colours are exact sheet colours
- every figure goes into a 24 x 21 sprite, bottom aligned (last line = feet), centred
Output: C header (10 sprites x 252 bytes, 12 bytes per line, high nibble = left pixel, CLUT for
CLUT2) and a preview.

Usage: python mkspr5.py <sheet.png> <header.h> <preview.png>
"""
import sys

from PIL import Image

SW, SH = 24, 21
USE = [("STAND", 1), ("WALK1", 5), ("WALK2", 6), ("WALK3", 7), ("JUMP", 3),
       ("FLY1", 13), ("FLY2", 14), ("SIT", 4)]
LOCK = {0x212121, 0x5EB1B2, 0xFFD1C0, 0xFF3868, 0x7ADAC9, 0x1A2882, 0x824F12, 0xFFFFFF, 0xFFDA68, 0x46321C}

sheet = Image.open(sys.argv[1]).convert("RGBA")
W, H = sheet.size
px = sheet.load()
opaque = lambda x, y: px[x, y][3] >= 128
cover = [sum(opaque(x, y) for y in range(H)) for x in range(W)]

# ---- figures
runs, x = [], 0
while x < W:
    if cover[x]:
        s = x
        while x < W and cover[x]:
            x += 1
        runs.append([s, x - 1])
    else:
        x += 1
figs = []
for a, b in runs:
    if b - a + 1 > 24:                             # two touching figures: split at the thinnest column
        lo, hi = a + (b - a) // 3, b - (b - a) // 3
        cut = min(range(lo, hi + 1), key=lambda c: cover[c])
        figs += [(a, cut - 1), (cut, b)] if cover[cut] else [(a, cut - 1), (cut + 1, b)]
    else:
        figs.append((a, b))
print("figures:", len(figs), " ".join("%d:%d-%d" % (i + 1, a, b) for i, (a, b) in enumerate(figs)))


def crop(n):
    a, b = figs[n - 1]
    ys = [y for y in range(H) for x in range(a, b + 1) if opaque(x, y)]
    y0, y1 = min(ys), max(ys)
    f = [[(px[x, y][0] << 16 | px[x, y][1] << 8 | px[x, y][2]) if opaque(x, y) else -1
          for x in range(a, b + 1)] for y in range(y0, y1 + 1)]
    # drop loose pieces of 1-2 pixels (from a neighbouring figure at a split column)
    h, w, seen = len(f), len(f[0]), set()
    for sy in range(h):
        for sx in range(w):
            if f[sy][sx] < 0 or (sx, sy) in seen:
                continue
            comp, todo = [], [(sx, sy)]
            seen.add((sx, sy))
            while todo:
                cx, cy = todo.pop()
                comp.append((cx, cy))
                for dx in (-1, 0, 1):
                    for dy in (-1, 0, 1):
                        nx, ny = cx + dx, cy + dy
                        if 0 <= nx < w and 0 <= ny < h and f[ny][nx] >= 0 and (nx, ny) not in seen:
                            seen.add((nx, ny)); todo.append((nx, ny))
            if len(comp) <= 2:
                for cx, cy in comp:
                    f[cy][cx] = -1
    # trim empty columns / rows left by that
    while all(r[0] < 0 for r in f): f = [r[1:] for r in f]
    while all(r[-1] < 0 for r in f): f = [r[:-1] for r in f]
    while all(c < 0 for c in f[0]): f = f[1:]
    return f


frames = {name: crop(n) for name, n in USE}
for name, f in frames.items():
    if len(f[0]) > SW or len(f) > SH:
        sys.exit("%s is %d x %d, larger than a sprite" % (name, len(f[0]), len(f)))

# ---- colours: reduce to 15
cnt = {}
for f in frames.values():
    for row in f:
        for c in row:
            if c >= 0:
                cnt[c] = cnt.get(c, 0) + 1


def dist(a, b):
    dr = (a >> 16 & 255) - (b >> 16 & 255); dg = (a >> 8 & 255) - (b >> 8 & 255); db = (a & 255) - (b & 255)
    return 2 * dr * dr + 4 * dg * dg + 3 * db * db


cmap = {c: c for c in cnt}
while len(cnt) > 15:
    best = None
    for a in cnt:
        if a in LOCK:
            continue
        for b in cnt:
            if a == b or (b not in LOCK and cnt[b] < cnt[a]):
                continue
            cost = cnt[a] * dist(a, b)
            if best is None or cost < best[0]:
                best = (cost, a, b)
    _, a, b = best
    print("merge %06X (%d px) -> %06X" % (a, cnt[a], b))
    cnt[b] += cnt.pop(a)
    for k in cmap:
        if cmap[k] == a:
            cmap[k] = b
pal = sorted(cnt, key=lambda c: -cnt[c])
index = {c: i + 1 for i, c in enumerate(pal)}
clut = [0x000000] + pal + [0x000000] * (15 - len(pal))
# colour corrections (user, 2026-12-19): the reds were too pink, the overall blues too cyan.
# Pixels keep their entries; only the colour of the entry changes.
RECOLOUR = {
    0xFF3868: 0xE01818,                          # 2  red (cap, shirt)        was pink-red
    0xFF8CA9: 0xFF6A5A,                          # 7  red highlight           was pink
    0xAD2158: 0x98101A,                          # 10 dark red                was purple-red
    0x7ADAC9: 0x4A62E8,                          # 6  overall blue, light     was cyan
    0x5EB1B2: 0x3044C0,                          # 12 overall blue            was teal
    0x387A93: 0x22308E,                          # 14 overall blue, dark      was teal
    0x1A2882: 0x141C60,                          # 13 overall blue, darkest   (darker to keep the steps)
}
clut = [RECOLOUR.get(c, c) for c in clut]

# ---- sprites
def sprite(f, mirror):
    w, h = len(f[0]), len(f)
    x0, y0 = (SW - w) // 2, SH - h
    s = [[0] * SW for _ in range(SH)]
    for y in range(h):
        for x in range(w):
            c = f[y][w - 1 - x if mirror else x]
            if c >= 0:
                s[y0 + y][x0 + x] = index[cmap[c]]
    return s


names, sprites = [], []
for side, mirror in (("R", False), ("L", True)):
    for name, _ in USE:
        names.append("SPR_%s_%s" % (name, side))
        sprites.append(sprite(frames[name], mirror))
cols = [x for s in sprites for row in s for x in range(SW) if row[x]]
bx0, bx1 = min(cols), max(cols)

with open(sys.argv[2], "w", newline="\n") as f:
    f.write("/* spr_ramio.h - generated by mkr/scripts/mkspr5.py from a sprite sheet supplied by the user\n")
    f.write(" * (internal test use only). %d sprites of 24 x 21 pixels, 4 bits per pixel (high nibble = left),\n" % len(sprites))
    f.write(" * 12 bytes per line, bottom aligned; value 0 = transparent. Colours: spr_clut, for CLUT2.\n")
    f.write(" * Sheet figures: stand 1, walk 5 / 6 / 7, jump 3, fly 13 / 14, sit 4 (facing right; left = mirrored). */\n")
    f.write("#ifndef SPR_RAMIO_H_\n#define SPR_RAMIO_H_\n")
    f.write("enum { " + ", ".join(names) + " };\n")
    f.write("const uint8_t SPR_BODY_X0 = %d, SPR_BODY_X1 = %d;   // columns of the figure (all poses)\n" % (bx0, bx1))
    f.write("static const uint32_t spr_clut[16] = {\n    " + ", ".join("0x%06X" % c for c in clut) + " };\n")
    f.write("static const uint8_t spr_data[%d][252] = {\n" % len(sprites))
    for n, s in zip(names, sprites):
        f.write("  { // %s\n" % n)
        for row in s:
            f.write("    " + ",".join("0x%02X" % (row[x] << 4 | row[x + 1]) for x in range(0, SW, 2)) + ",\n")
        f.write("  },\n")
    f.write("};\n#endif\n")

Z = 6
pv = Image.new("RGB", (len(sprites) * (SW + 2) * Z, SH * Z), (0x6A, 0x9B, 0xF4))
for i, s in enumerate(sprites):
    for y in range(SH):
        for x in range(SW):
            if s[y][x]:
                c = clut[s[y][x]]
                for dy in range(Z):
                    for dx in range(Z):
                        pv.putpixel(((i * (SW + 2) + x) * Z + dx, y * Z + dy), (c >> 16, c >> 8 & 255, c & 255))
pv.save(sys.argv[3])
print("palette:", " ".join("%06X" % c for c in pal), "| body columns %d-%d" % (bx0, bx1))

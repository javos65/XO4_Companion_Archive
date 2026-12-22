"""mkspr_enemy.py - enemy sprites for RAMio_Game (Birdo and Bullet Bill) from the user's pictures
(internal test use only). Both share one colour table (CLUT3).

- Birdo picture: 3 figures (bird pose 1, bird pose 2, feathers); bird poses centred vertically
  with one placement, feathers centred
- Bullet Bill picture: 4 figures (walk 1, walk 2, change into a bullet, bullet); bottom aligned
  (they move on the ground)
- figures are runs of columns with opaque pixels; a run wider than a sprite is split at its
  thinnest column; loose pieces of 1-2 pixels are removed
- colours of both pictures are reduced to 15 (+ 0 = transparent): the pair with the lowest cost
  (pixels x weighted RGB distance) is merged into the more frequent one; kept colours are exact
  picture colours
Output: C header (enemy_clut for CLUT3, bird_data[3], bill_data[4]) and a preview.

Usage: python mkspr_enemy.py <birdo.png> <bill.png> <header.h> <preview.png>
"""
import sys

from PIL import Image

SW, SH = 24, 21
BIRD_NAMES = ["SPR_BIRD1", "SPR_BIRD2", "SPR_FEATHERS"]
BILL_NAMES = ["SPR_BILL_WALK1", "SPR_BILL_WALK2", "SPR_BILL_CHANGE", "SPR_BILL_BULLET"]


def figures(path, count):
    img = Image.open(path).convert("RGBA")
    W, H = img.size
    px = img.load()
    opaque = lambda x, y: px[x, y][3] >= 128
    cover = [sum(opaque(x, y) for y in range(H)) for x in range(W)]
    runs, x = [], 0
    while x < W:
        if cover[x]:
            s = x
            while x < W and cover[x]:
                x += 1
            runs.append((s, x - 1))
        else:
            x += 1
    figs = []

    def split(a, b):                               # touching figures: cut at the thinnest column
        if b - a + 1 <= SW:
            figs.append((a, b))
            return
        lo, hi = a + (b - a) // 3, b - (b - a) // 3
        cut = min(range(lo, hi + 1), key=lambda c: cover[c])
        split(a, cut - 1)
        split(cut if cover[cut] else cut + 1, b)

    for a, b in runs:
        split(a, b)
    if len(figs) != count:
        sys.exit("%s: expected %d figures, found %d: %s" % (path, count, len(figs), figs))
    out = []
    for a, b in figs:
        f = [[(px[x, y][0] << 16 | px[x, y][1] << 8 | px[x, y][2]) if opaque(x, y) else -1
              for x in range(a, b + 1)] for y in range(H)]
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
        while all(r[0] < 0 for r in f): f = [r[1:] for r in f]
        while all(r[-1] < 0 for r in f): f = [r[:-1] for r in f]
        top = 0
        while all(c < 0 for c in f[0]): f = f[1:]; top += 1
        while all(c < 0 for c in f[-1]): f = f[:-1]
        if len(f[0]) > SW or len(f) > SH:
            sys.exit("%s: figure %d x %d is larger than a sprite" % (path, len(f[0]), len(f)))
        out.append((top, f))
    return out


bird = figures(sys.argv[1], 3)
bill = figures(sys.argv[2], 4)

# ---- colours: reduce to 15
cnt = {}
for _, f in bird + bill:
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
        for b in cnt:
            if a == b or cnt[b] < cnt[a]:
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


def place(f, x0, y0):
    s = [[0] * SW for _ in range(SH)]
    for y in range(len(f)):
        for x in range(len(f[0])):
            if f[y][x] >= 0:
                s[y0 + y][x0 + x] = index[cmap[f[y][x]]]
    return s


# Birdo: the two poses keep their relative height, centred; feathers centred
btop = min(bird[0][0], bird[1][0])
bh = max(bird[i][0] + len(bird[i][1]) for i in (0, 1)) - btop
by0 = (SH - bh) // 2
bird_spr = [place(f, (SW - len(f[0])) // 2, by0 + top - btop if i < 2 else (SH - len(f)) // 2)
            for i, (top, f) in enumerate(bird)]
# Bullet Bill: bottom aligned, centred
bill_spr = [place(f, (SW - len(f[0])) // 2, SH - len(f)) for _, f in bill]


# Explosion (own drawing, not from the pictures): a burst with 8 rays in colours of the table,
# white core, yellow, red rim; frame 2 is larger with gaps. Centred on the bullet's middle line.
def nearest(rgb):
    return min(range(1, 16), key=lambda i: dist(clut[i], rgb) if i <= len(pal) else 1 << 30)


def boom(rmax, gaps):
    import math
    white, yellow, red, dark = nearest(0xFFFFFF), nearest(0xFBE82B), nearest(0xC60000), nearest(0x5A0000)
    cx, cy = 11.5, 13.5
    s = [[0] * SW for _ in range(SH)]
    for y in range(SH):
        for x in range(SW):
            dx, dy = x - cx, (y - cy) * 1.1
            r = math.hypot(dx, dy)
            a = math.atan2(dy, dx)
            ray = 0.55 + 0.45 * abs(math.cos(4 * a))          # 8 rays
            lim = rmax * ray
            if r > lim:
                continue
            if gaps and r > 0.45 * rmax and ((x * 7 + y * 13) % 5 == 0):
                continue                                        # torn edge
            t = r / lim
            s[y][x] = white if t < 0.3 else yellow if t < 0.6 else red if t < 0.85 else dark
    return s


boom_spr = [boom(7, False), boom(11, True)]


# Flat turtle (own drawing from the shell = change picture): squashed to FLAT_H lines by picking
# rows evenly (first and last row kept, so the outline stays closed), bottom aligned, 2 px wider.
FLAT_H = 6


def flat():
    src = bill_spr[2]
    r0, r1 = rows(src)
    pick = [r0 + round(i * (r1 - r0) / (FLAT_H - 1)) for i in range(FLAT_H)]
    s = [[0] * SW for _ in range(SH)]
    for i, r in enumerate(pick):
        row = src[r]
        line = []
        for x in range(SW):                       # widen: repeat the middle column
            line.append(row[x])
            if x == SW // 2:
                line.append(row[x])
        line = line[1:SW + 1]
        s[SH - FLAT_H + i] = line
    return s




def rows(s):
    r = [y for y in range(SH) if any(s[y])]
    return r[0], r[-1]


def cols(s):
    c = [x for x in range(SW) if any(s[y][x] for y in range(SH))]
    return c[0], c[-1]


flat_spr = flat()
by = [rows(s) for s in bird_spr[:2]]
bill_top = [rows(s)[0] for s in bill_spr]


def emit(f, name, names, sprites):
    f.write("static const uint8_t %s[%d][252] = {\n" % (name, len(sprites)))
    for n, s in zip(names, sprites):
        f.write("  { // %s\n" % n)
        for row in s:
            f.write("    " + ",".join("0x%02X" % (row[x] << 4 | row[x + 1]) for x in range(0, SW, 2)) + ",\n")
        f.write("  },\n")
    f.write("};\n")


with open(sys.argv[3], "w", newline="\n") as f:
    f.write("/* spr_enemy.h - generated by mkr/scripts/mkspr_enemy.py from pictures supplied by the user\n")
    f.write(" * (internal test use only). Sprites of 24 x 21 pixels, 4 bits per pixel (high nibble = left),\n")
    f.write(" * 12 bytes per line; value 0 = transparent. One colour table for both: enemy_clut, for CLUT3.\n")
    f.write(" * Birdo: pose 1, pose 2, feathers. Bullet Bill: walk 1, walk 2, change, bullet (bottom aligned).\n")
    f.write(" * Both face left. */\n")
    f.write("#ifndef SPR_ENEMY_H_\n#define SPR_ENEMY_H_\n")
    f.write("enum { " + ", ".join("%s = %d" % (n, i) for i, n in enumerate(BIRD_NAMES)) + " };\n")
    f.write("enum { " + ", ".join("%s = %d" % (n, i) for i, n in enumerate(BILL_NAMES)) + " };\n")
    f.write("const uint8_t BIRD_Y0 = %d, BIRD_Y1 = %d;   // first / last line of the bird in the sprite\n"
            % (min(r[0] for r in by), max(r[1] for r in by)))
    f.write("static const uint8_t bill_top[4] = { %s };   // first line of each Bullet Bill picture\n"
            % ", ".join(str(t) for t in bill_top))
    f.write("static const uint32_t enemy_clut[16] = {\n    " + ", ".join("0x%06X" % c for c in clut) + " };\n")
    emit(f, "bird_data", BIRD_NAMES, bird_spr)
    emit(f, "bill_data", BILL_NAMES, bill_spr)
    f.write("enum { SPR_BOOM1 = 0, SPR_BOOM2 = 1, SPR_FLAT = 2 };   // own drawings: explosion, flat turtle\n")
    emit(f, "fx_data", ["SPR_BOOM1", "SPR_BOOM2", "SPR_FLAT"], boom_spr + [flat_spr])
    f.write("#endif\n")

Z = 8
allspr = bird_spr + bill_spr + boom_spr + [flat_spr]
pv = Image.new("RGB", (len(allspr) * (SW + 2) * Z, SH * Z), (0x6A, 0x9B, 0xF4))
for i, s in enumerate(allspr):
    for y in range(SH):
        for x in range(SW):
            if s[y][x]:
                c = clut[s[y][x]]
                for dy in range(Z):
                    for dx in range(Z):
                        pv.putpixel(((i * (SW + 2) + x) * Z + dx, y * Z + dy), (c >> 16, c >> 8 & 255, c & 255))
pv.save(sys.argv[4])
print("palette (%d):" % len(pal), " ".join("%06X" % c for c in pal))
print("bird lines", by, "| bill top lines", bill_top, "| bill columns", [cols(s) for s in bill_spr])

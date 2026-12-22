"""mkspr_big.py - the three large RAMio pictures for RAMio_Game (user's pictures, internal test use only).

Each picture becomes one block of 6 sprites (24 x 21, 4 bits per pixel) that the game places seamlessly:
  jump 1 and jump 2: 2 sprites wide x 3 high (48 x 63 pixels); sitting: 3 wide x 2 high (72 x 42).
- The pictures have a white background and no alpha: white that is connected to the picture edge
  (flood fill, near-white) becomes transparent (0).
- All three pictures share one CLUT of 15 colours (+ 0 = transparent): the colours of the three
  pictures are merged together (pair with the lowest cost = pixels x weighted RGB distance).
- Each picture is centred in its block, bottom aligned (feet on the last line).
Output: C header big_ramio.h (big_clut[16], big_data[3][6][252], sprite order left-to-right,
top-to-bottom) and a preview.

Usage: python mkspr_big.py <jump1.png> <jump2.png> <sit.png> <header.h> <preview.png>
"""
import sys

from PIL import Image

SW, SH = 24, 21
NAMES = ["JUMP1", "JUMP2", "SIT"]
BLOCK = {"JUMP1": (2, 3), "JUMP2": (2, 3), "SIT": (3, 2)}    # sprites wide, high
NEAR_WHITE = 236            # background: all channels >= this, connected to the edge


def load(path):
    im = Image.open(path).convert("RGBA")
    W, H = im.size
    px = im.load()
    f = [[(px[x, y][0] << 16 | px[x, y][1] << 8 | px[x, y][2]) if px[x, y][3] >= 128 else -1
          for x in range(W)] for y in range(H)]
    white = lambda c: c >= 0 and all((c >> s & 255) >= NEAR_WHITE for s in (16, 8, 0))
    todo = [(x, y) for x in range(W) for y in (0, H - 1)] + [(x, y) for y in range(H) for x in (0, W - 1)]
    seen = set()
    while todo:
        x, y = todo.pop()
        if (x, y) in seen or not (0 <= x < W and 0 <= y < H):
            continue
        seen.add((x, y))
        if f[y][x] < 0 or white(f[y][x]):
            f[y][x] = -1
            todo += [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)]
    # 4 bits per channel before the merge (the pictures are smooth, with hundreds of colours)
    q = lambda v: min(255, round(v / 17) * 17)
    f = [[-1 if c < 0 else q(c >> 16 & 255) << 16 | q(c >> 8 & 255) << 8 | q(c & 255) for c in r] for r in f]
    # trim
    while all(r[0] < 0 for r in f): f = [r[1:] for r in f]
    while all(r[-1] < 0 for r in f): f = [r[:-1] for r in f]
    while all(c < 0 for c in f[0]): f = f[1:]
    while all(c < 0 for c in f[-1]): f = f[:-1]
    return f


figs = {n: load(p) for n, p in zip(NAMES, sys.argv[1:4])}
for n, f in figs.items():
    bw, bh = BLOCK[n]
    print("%s: %d x %d in %d x %d" % (n, len(f[0]), len(f), bw * SW, bh * SH))
    if len(f[0]) > bw * SW or len(f) > bh * SH:
        sys.exit("%s does not fit its block" % n)

# ---- one shared CLUT of 15 colours
cnt = {}
for f in figs.values():
    for row in f:
        for c in row:
            if c >= 0:
                cnt[c] = cnt.get(c, 0) + 1
print("colours:", len(cnt))


def dist(a, b):
    dr = (a >> 16 & 255) - (b >> 16 & 255); dg = (a >> 8 & 255) - (b >> 8 & 255); db = (a & 255) - (b & 255)
    return 2 * dr * dr + 4 * dg * dg + 3 * db * db


# merge clusters; each cluster keeps a pixel-weighted mean colour
cl = {c: [n, (c >> 16 & 255) * n, (c >> 8 & 255) * n, (c & 255) * n, [c]] for c, n in cnt.items()}
mean = lambda k: (round(cl[k][1] / cl[k][0]) << 16 | round(cl[k][2] / cl[k][0]) << 8 | round(cl[k][3] / cl[k][0]))
while len(cl) > 15:
    keys = list(cl)
    ms = {k: mean(k) for k in keys}
    best = None
    for i, a in enumerate(keys):
        for b in keys[i + 1:]:
            na, nb = cl[a][0], cl[b][0]
            cost = na * nb / (na + nb) * dist(ms[a], ms[b])
            if best is None or cost < best[0]:
                best = (cost, a, b)
    _, a, b = best
    A, B = cl[a], cl.pop(b)
    cl[a] = [A[0] + B[0], A[1] + B[1], A[2] + B[2], A[3] + B[3], A[4] + B[4]]
keys = sorted(cl, key=lambda k: -cl[k][0])
pal = [mean(k) for k in keys]
cmap = {c: i + 1 for i, k in enumerate(keys) for c in cl[k][4]}
clut = [0x000000] + pal + [0x000000] * (15 - len(pal))

# ---- edge clean-up (user 2026-12-22): light pixels left by the white background at the edges of the
# jeans and the shoes take the colour of the jeans / shoe around them. A light pixel (white / grey
# entry) whose 8 neighbours are mostly (>= 5 of 8 of the opaque ones, at least 3) blue, or mostly
# yellow, gets the most frequent of those neighbour colours; on the outline (touching transparent)
# 2 blue / yellow neighbours that are at least 2/3 of the non-light ones are enough. Three passes
# for 2-pixel seams. The shirt keeps its white edge (its neighbours are light).
def rgb(i):
    c = clut[i]
    return c >> 16 & 255, c >> 8 & 255, c & 255


def light(i):
    r, g, b = rgb(i)
    return min(r, g, b) >= 0x90 and max(r, g, b) - min(r, g, b) < 0x30


def muted(i):                                      # greyish brown (white mixed into the shoe colour)
    r, g, b = rgb(i)
    return min(r, g, b) >= 0x50 and max(r, g, b) - min(r, g, b) < 0x60 and not light(i)


def group(i):
    r, g, b = rgb(i)
    if b > r + 40 and b > g:
        return "blue"
    if r > 180 and g > 100 and b < 100 and r - b > 120:
        return "yellow"
    if r >= 0xD0 and r - g >= 30 and g - b >= 25 and b >= 0x40:
        return "skin"
    return None


# skin too, only for the sitting picture (user 2026-12-22: light pixels at the hands and the ear;
# the jumping pictures are approved as they are)
GROUPS = {"JUMP1": ("blue", "yellow"), "JUMP2": ("blue", "yellow"), "SIT": ("blue", "yellow", "skin")}


def clean(blk, groups):
    H, W = len(blk), len(blk[0])
    fixed = 0
    for _ in range(3):
        new = [row[:] for row in blk]
        for y in range(H):
            for x in range(W):
                v = blk[y][x]
                if not v or not (light(v) or muted(v)):
                    continue
                nb = [blk[y + dy][x + dx] for dy in (-1, 0, 1) for dx in (-1, 0, 1)
                      if (dx or dy) and 0 <= y + dy < H and 0 <= x + dx < W and blk[y + dy][x + dx]]
                edge = len(nb) < 8                # touches transparent (or the block edge)
                dark = [u for u in nb if not light(u)]
                for gname in groups:
                    if muted(v) and gname != "yellow":
                        continue                  # greyish brown: only next to the shoes
                    gn = [u for u in nb if group(u) == gname]
                    inner = len(gn) >= 3 and len(gn) >= 5 * len(nb) // 8
                    outline = edge and len(gn) >= 2 and 3 * len(gn) >= 2 * len(dark)
                    if inner or outline:
                        new[y][x] = max(set(gn), key=gn.count)
                        fixed += 1
                        break
        blk[:] = new
    return fixed


# ---- sprites
data = []
pv = []
for n in NAMES:
    f = figs[n]
    bw, bh = BLOCK[n]
    BW, BH = bw * SW, bh * SH
    w, h = len(f[0]), len(f)
    x0, y0 = (BW - w) // 2, BH - h
    blk = [[0] * BW for _ in range(BH)]
    for y in range(h):
        for x in range(w):
            if f[y][x] >= 0:
                blk[y0 + y][x0 + x] = cmap[f[y][x]]
    print("%s: %d light edge pixels recoloured" % (n, clean(blk, GROUPS[n])))
    pv.append(blk)
    sprs = []
    for sy in range(bh):
        for sx in range(bw):
            s = []
            for y in range(SH):
                row = blk[sy * SH + y][sx * SW:(sx + 1) * SW]
                s += [row[x] << 4 | row[x + 1] for x in range(0, SW, 2)]
            sprs.append(s)
    data.append(sprs)

# shoe colours a bit more yellow (user 2026-12-22): green 30 % closer to red, after the clean-up so the
# grouping above is unchanged. Only the CLUT changes, the pixel data stays the same.
for i in range(1, 16):
    r, g, b = rgb(i)
    if group(i) == "yellow" and g - b > 80:        # the gold shoe colours, not the skin shade DB6A44
        clut[i] = r << 16 | (g + (r - g) * 3 // 10) << 8 | b

with open(sys.argv[4], "w", newline="\n") as f:
    f.write("/* big_ramio.h - generated by mkr/scripts/mkspr_big.py from three pictures supplied by the user\n")
    f.write(" * (internal test use only). Three sprite blocks of 6 sprites (24 x 21, 4 bits per pixel, high\n")
    f.write(" * nibble = left, 12 bytes per line, 0 = transparent), placed seamlessly. Sprite order in a block:\n")
    f.write(" * left to right, top to bottom. JUMP1 / JUMP2: 2 wide x 3 high; SIT: 3 wide x 2 high.\n")
    f.write(" * One CLUT (big_clut) for all three. */\n")
    f.write("#ifndef BIG_RAMIO_H_\n#define BIG_RAMIO_H_\n")
    f.write("enum { BIG_JUMP1, BIG_JUMP2, BIG_SIT };\n")
    f.write("static const uint8_t big_cols[3] = { 2, 2, 3 };   // sprites wide (6 / cols high)\n")
    f.write("static const uint32_t big_clut[16] = {\n    " + ", ".join("0x%06X" % c for c in clut) + " };\n")
    f.write("static const uint8_t big_data[3][6][252] = {\n")
    for n, sprs in zip(NAMES, data):
        f.write("  { // BIG_%s\n" % n)
        for s in sprs:
            f.write("    {")
            for y in range(SH):
                f.write(("\n      " if y else "\n      ") + ",".join("0x%02X" % v for v in s[y * 12:(y + 1) * 12]) + ",")
            f.write("\n    },\n")
        f.write("  },\n")
    f.write("};\n#endif\n")

Z = 6
Wt = sum(len(b[0]) + 8 for b in pv)
img = Image.new("RGB", (Wt * Z, 63 * Z), (0, 0, 0))
ox = 0
for b in pv:
    oy = 63 - len(b)
    for y in range(len(b)):
        for x in range(len(b[0])):
            v = b[y][x]
            if v:
                c = clut[v]
                img.paste((c >> 16, c >> 8 & 255, c & 255), ((ox + x) * Z, (oy + y) * Z, (ox + x + 1) * Z, (oy + y + 1) * Z))
    ox += len(b[0]) + 8
img.save(sys.argv[5])
print("palette:", " ".join("%06X" % c for c in pal))

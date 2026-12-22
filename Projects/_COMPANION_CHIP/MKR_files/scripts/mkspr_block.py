"""mkspr_block.py - block sprites for RAMio_Game (own drawing): obstacles with the same colour
structure as the ground stones of mkworld.py, so they use CLUT1 (the world colours) unchanged.

Stones: dark outline (11), light top line / left column (12), stone colour (10), scattered small
grey grains (15) and dark spots (11); the outer corners of each stone are cut (transparent).
Three pictures of 24 x 21 (one sprite each):
  SPR_BLOCK1  one big stone
  SPR_BLOCK2  two stones side by side (11 + 13 px)
  SPR_BLOCK3  bricks: two stones on top, three below, shifted by half a stone
The pictures fill the whole sprite, so blocks stack without gaps (24 px wide, 21 lines high).
Output: C header (block_data[3]) and a preview with blocks stacked on the world's ground.

Usage: python mkspr_block.py <world.h> <header.h> <preview.png> [pcb]
  pcb: the blocks are pieces of the road's PCB (thin tracks with round pads), see pcb_block().
"""
import re
import sys

from PIL import Image

SW, SH = 24, 21
NAMES = ["SPR_BLOCK1", "SPR_BLOCK2", "SPR_BLOCK3"]
STONE, DARK, LIGHT, GRAIN = 10, 11, 12, 15


def block(stones, seed):
    s = [[0] * SW for _ in range(SH)]
    for x0, y0, w, h in stones:
        m = {(x, y) for x in range(x0, x0 + w) for y in range(y0, y0 + h)}
        for c in ((x0, y0), (x0 + w - 1, y0), (x0, y0 + h - 1), (x0 + w - 1, y0 + h - 1)):
            m.discard(c)
        for (x, y) in m:
            edge = any((x + dx, y + dy) not in m for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)))
            if edge:
                c = DARK
            elif y == y0 + 1 or x == x0 + 1:
                c = LIGHT
            else:
                h = (x * 73856093 ^ y * 19349663 ^ seed * 83492791) & 0xFFFFFFFF
                h = ((h ^ (h >> 13)) * 0x5BD1E995) & 0xFFFFFFFF
                hsh = (h ^ (h >> 15)) & 0xFFFF           # scattered, like the ground grains
                c = GRAIN if hsh % 23 == 0 else DARK if hsh % 29 == 0 else STONE
            s[y][x] = c
    return s


def pcb_block(paths):
    """PCB style (user 2026-12-21): a piece of the road's PCB. Outline 11, base 10, thin tracks 12
    (horizontal, vertical, 45 degrees) with a round pad at both ends (ring 12, hole 11); the outer
    corners are cut (transparent)."""
    s = [[10] * SW for _ in range(SH)]
    for y in range(SH):
        for x in range(SW):
            if x in (0, SW - 1) or y in (0, SH - 1):
                s[y][x] = DARK
    for x, y in ((0, 0), (SW - 1, 0), (0, SH - 1), (SW - 1, SH - 1)):
        s[y][x] = 0
    for pts in paths:
        for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
            n = max(abs(x1 - x0), abs(y1 - y0))
            sx, sy = (x1 > x0) - (x1 < x0), (y1 > y0) - (y1 < y0)
            for i in range(n + 1):
                s[y0 + sy * i][x0 + sx * i] = LIGHT
        for cx, cy in (pts[0], pts[-1]):
            for y in range(cy - 2, cy + 3):
                for x in range(cx - 2, cx + 3):
                    d2 = (x - cx) ** 2 + (y - cy) ** 2
                    if d2 <= 5:
                        s[y][x] = DARK if d2 == 0 else LIGHT
    return s


DIRS = [(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)]


def dense_block(seed, tries=4000):
    """PCB block with the density of the road (user 2026-12-21): outline 11, base 10, many 1-pixel
    tracks (12), mostly horizontal, 45-degree jogs, at least 1 pixel apart, each ending in a small
    3 x 3 pad with a hole (11). Grown by a random walk, as on the road in mkworld.py."""
    import random
    rnd = random.Random(seed)
    s = pcb_block([])
    occ = set()
    X0, X1, Y0, Y1 = 2, SW - 3, 2, SH - 3          # tracks and pads stay off the outline

    def clear(x, y, own, r=1):
        if not (X0 <= x <= X1 and Y0 <= y <= Y1):
            return False
        return all((x + dx, y + dy) in own or (x + dx, y + dy) not in occ
                   for dy in range(-r, r + 1) for dx in range(-r, r + 1))

    for _ in range(tries):
        x, y = rnd.randint(X0 + 1, X1 - 1), rnd.randint(Y0 + 1, Y1 - 1)
        if not clear(x, y, set(), 2):
            continue
        d = rnd.choice((0, 0, 4, 4, 2, 6))
        trail = [(x, y)]
        seg, limit = rnd.randint(2, 10), rnd.randint(6, 30)
        while len(trail) < limit:
            if seg == 0:
                d = (d + rnd.choice((1, -1))) % 8
                seg = rnd.randint(1, 4) if d % 2 else rnd.randint(2, 10)
            nx, ny = x + DIRS[d][0], y + DIRS[d][1]
            if not clear(nx, ny, set(trail[-3:])):
                break
            x, y = nx, ny
            trail.append((x, y))
            seg -= 1
        while len(trail) >= 5 and not (clear(*trail[-1], set(trail[-3:]), 2)
                                       and X0 + 1 <= trail[-1][0] <= X1 - 1 and Y0 + 1 <= trail[-1][1] <= Y1 - 1):
            trail.pop()
        while len(trail) >= 5 and not (clear(*trail[0], set(trail[:3]), 2)
                                       and X0 + 1 <= trail[0][0] <= X1 - 1 and Y0 + 1 <= trail[0][1] <= Y1 - 1):
            trail.pop(0)
        if len(trail) < 5:
            continue
        for (px, py) in trail:
            s[py][px] = LIGHT
            occ.add((px, py))
        for ex, ey in (trail[0], trail[-1]):
            for yy in range(ey - 1, ey + 2):
                for xx in range(ex - 1, ex + 2):
                    s[yy][xx] = LIGHT
                    occ.add((xx, yy))
            s[ey][ex] = DARK
    return s


if len(sys.argv) > 4 and sys.argv[4] == "pcb":
    blocks = [dense_block(1), dense_block(2), dense_block(3)]
else:
    blocks = [
        block([(0, 0, 24, 21)], 1),
        block([(0, 0, 11, 21), (11, 0, 13, 21)], 2),
        block([(0, 0, 12, 10), (12, 0, 12, 10), (0, 10, 6, 11), (6, 10, 12, 11), (18, 10, 6, 11)], 3),
    ]

# ---- world (for the preview)
t = open(sys.argv[1]).read()
clut = [int(v, 16) for v in re.findall(r"0x([0-9A-F]{6})", re.search(r"world\w*_clut\[16\] = \{(.*?)\}", t, re.S).group(1))]
bm = [int(v, 16) for v in re.findall(r"0x([0-9A-F]{2})", t[t.index("_bm["):])][:32000]   # world.h or world_b.h / world_c.h

with open(sys.argv[2], "w", newline="\n") as f:
    f.write("/* spr_block.h - generated by mkr/scripts/mkspr_block.py (own drawing): obstacle blocks with\n")
    f.write(" * the structure of the ground stones, colours of CLUT1 (world_clut). Sprites of 24 x 21 pixels,\n")
    f.write(" * 4 bits per pixel (high nibble = left), 12 bytes per line; value 0 = transparent (cut corners).\n")
    f.write(" * Each picture fills the sprite: blocks stack 24 px apart horizontally, 21 lines vertically. */\n")
    f.write("#ifndef SPR_BLOCK_H_\n#define SPR_BLOCK_H_\n")
    f.write("enum { " + ", ".join("%s = %d" % (n, i) for i, n in enumerate(NAMES)) + " };\n")
    f.write("static const uint8_t block_data[%d][252] = {\n" % len(blocks))
    for n, s in zip(NAMES, blocks):
        f.write("  { // %s\n" % n)
        for row in s:
            f.write("    " + ",".join("0x%02X" % (row[x] << 4 | row[x + 1]) for x in range(0, SW, 2)) + ",\n")
        f.write("  },\n")
    f.write("};\n#endif\n")

# ---- preview: world lines 100..199, x 0..199, with blocks on the ground (feet line 167)
Z, X0, Y0, PW, PH = 4, 0, 100, 200, 100
img = Image.new("RGB", (PW, PH))
for y in range(PH):
    for x in range(PW):
        b = bm[(Y0 + y) * 160 + (X0 + x) // 2]
        c = clut[(b >> 4) if x % 2 == 0 else (b & 15)]
        img.putpixel((x, y), (c >> 16, c >> 8 & 255, c & 255))
GY = 167 - Y0 + 1                                   # first line under the blocks
place = [(20, 0, 0), (44, 2, 0), (44, 1, 1),        # a step: two on the ground, one on top
         (110, 2, 0), (110, 0, 1), (110, 1, 2),     # a tower of three
         (160, 1, 0)]                               # a single block
for bx, k, level in place:
    for y in range(SH):
        for x in range(SW):
            v = blocks[k][y][x]
            if v:
                c = clut[v]
                img.putpixel((bx + x, GY - SH * (level + 1) + y), (c >> 16, c >> 8 & 255, c & 255))
row = Image.new("RGB", (3 * (SW + 4) + 4, SH + 8), (clut[0] >> 16, clut[0] >> 8 & 255, clut[0] & 255))
for i, s in enumerate(blocks):
    for y in range(SH):
        for x in range(SW):
            if s[y][x]:
                c = clut[s[y][x]]
                row.putpixel((4 + i * (SW + 4) + x, 4 + y), (c >> 16, c >> 8 & 255, c & 255))
out = Image.new("RGB", (PW * Z, (PH + row.height) * Z), (255, 255, 255))
out.paste(row.resize((row.width * Z, row.height * Z), Image.NEAREST), (0, 0))
out.paste(img.resize((PW * Z, PH * Z), Image.NEAREST), (0, row.height * Z))
out.save(sys.argv[3])
print("blocks written:", len(blocks))

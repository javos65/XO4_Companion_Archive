"""mkworld.py - draws the RAMio_Game 'happy world' background for the VIC 4-bit bitmap.

320 x 200 pixels, 16 colours (CLUT1). Everything repeats with a period of 320 pixels, so the
picture joins seamlessly at the left and right edge when the VIC scrolls it (the bitmap wraps):
  - hills, grass line and road edge are sums of sines with a whole number of periods in 320
  - clouds, trees, flowers and pebbles are drawn with x modulo 320
  - the dithering uses a 4 x 4 Bayer matrix (4 divides 320)
Output: a C header (bitmap rows, 160 bytes per line, high nibble = left pixel, and the CLUT) and
previews (2x, and two copies side by side to show the seam).

Usage: python mkworld.py <header.h> <preview.png> <seam_preview.png>
"""
import math
import random
import sys

from PIL import Image

W, H = 320, 200

PAL = [
    0x3D8BE0,  # 0  sky, top
    0x69AEF0,  # 1  sky, middle
    0xA6D6FA,  # 2  sky, near the horizon
    0xFFFFFF,  # 3  cloud
    0xD6E6F5,  # 4  cloud shade
    0x8CCB7A,  # 5  far hills
    0x236B2A,  # 6  tree, dark
    0x3E9B3A,  # 7  tree, middle
    0x79CF55,  # 8  tree, light
    0x7A4E2C,  # 9  trunk
    0x5DB83C,  # 10 grass
    0x3F8F2A,  # 11 grass, dark
    0xC9A06A,  # 12 road
    0x94703F,  # 13 road, dark
    0xE6CDA0,  # 14 pebble
    0xFFD93B,  # 15 flower
]
BAYER = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]

img = [[0] * W for _ in range(H)]


def put(x, y, c):
    if 0 <= y < H:
        img[y][x % W] = c


def wave(x, terms):
    # sum of sines; every term has a whole number of periods in W, so wave(x) == wave(x + W)
    return sum(a * math.sin(2 * math.pi * k * x / W + p) for a, k, p in terms)


def dither(x, y, frac):
    return frac * 16 > BAYER[y % 4][x % 4]


# ---- sky: gradient 0 -> 1 -> 2, dithered
SKY_END = 132
for y in range(SKY_END):
    v = 2.0 * y / (SKY_END - 1)
    base = min(int(v), 1)
    for x in range(W):
        img[y][x] = base + 1 if dither(x, y, v - base) else base

# ---- clouds: groups of puffs, lower part shaded
CLOUDS = [(30, 28, 1.0), (115, 52, 0.7), (190, 22, 1.2), (265, 60, 0.8), (305, 35, 0.6)]
PUFFS = [(-14, 4, 8), (-5, -2, 10), (7, -4, 11), (17, 3, 8), (0, 5, 9)]
for cx, cy, s in CLOUDS:
    for dx, dy, r in PUFFS:
        px, py, rr = cx + dx * s, cy + dy * s, r * s
        for y in range(int(py - rr) - 1, int(py + rr) + 2):
            for x in range(int(px - rr) - 1, int(px + rr) + 2):
                if (x - px) ** 2 + (y - py) ** 2 <= rr * rr:
                    put(x, y, 4 if y > cy + 4 * s else 3)

# ---- far hills
HILLS = [(10, 2, 0.0), (6, 3, 1.3), (3, 7, 0.4)]
for x in range(W):
    top = int(round(116 + wave(x, HILLS)))
    for y in range(top, 140):
        put(x, y, 5)

# ---- grass
GRASS = [(2, 4, 0.7), (1, 9, 2.0)]
ROAD = [(1.5, 5, 0.3), (0.8, 11, 1.1)]
road_top = [int(round(163 + wave(x, ROAD))) for x in range(W)]
for x in range(W):
    gtop = int(round(136 + wave(x, GRASS)))
    for y in range(gtop, road_top[x]):
        frac = (y - gtop) / max(1, road_top[x] - gtop) * 0.55   # a little darker towards the road
        put(x, y, 11 if dither(x, y, frac) else 10)

rnd = random.Random(5)
# grass tufts (dark blades) and flowers
for _ in range(70):
    x, y = rnd.randrange(W), rnd.randrange(142, 158)
    for k in range(rnd.choice((2, 3))):
        put(x, y - k, 11)
        put(x + (1 if k == 2 else 0), y - k, 11)
for _ in range(28):
    x, y = rnd.randrange(W), rnd.randrange(141, 159)
    c = rnd.choice((15, 15, 3))
    put(x, y, c); put(x - 1, y, c); put(x + 1, y, c); put(x, y - 1, c); put(x, y + 1, c)
    put(x, y, 13 if c == 3 else 9)   # flower centre

# ---- trees: trunk + crown of three circles, light from the top left
TREES = [(20, 154, 1.0), (78, 150, 0.75), (128, 156, 1.15), (176, 151, 0.8),
         (230, 155, 1.05), (283, 150, 0.7)]
for tx, base, s in TREES:
    crown_y = base - 30 * s
    tw = max(3, int(round(5 * s)))
    for y in range(int(crown_y), base + 1):
        for x in range(tx - tw // 2, tx - tw // 2 + tw):
            put(x, y, 9 if x < tx + tw // 2 - 1 else 13)
    circles = [(tx, crown_y - 6 * s, 14 * s), (tx - 9 * s, crown_y + 2 * s, 10 * s),
               (tx + 9 * s, crown_y + 2 * s, 10 * s)]
    x0, x1 = int(tx - 22 * s), int(tx + 22 * s)
    y0, y1 = int(crown_y - 22 * s), int(crown_y + 14 * s)
    for y in range(y0, y1 + 1):
        for x in range(x0, x1 + 1):
            inside = [(x - cx) ** 2 + (y - cy) ** 2 <= r * r for cx, cy, r in circles]
            if not any(inside):
                continue
            edge = all((x - cx) ** 2 + (y - cy) ** 2 > (r - 1.3) ** 2 for cx, cy, r in circles)
            lx, ly = (x - tx) / (16 * s), (y - (crown_y - 6 * s)) / (16 * s)
            light = lx + ly
            c = 6 if edge or light > 0.75 else 8 if light < -0.55 else 7
            if c == 7 and dither(x, y, max(0.0, min(1.0, light + 0.2)) * 0.35):
                c = 6
            put(x, y, c)

# ---- dirt road
for x in range(W):
    rt = road_top[x]
    put(x, rt, 13)
    for y in range(rt + 1, H):
        img[y][x] = 12
for y0 in (174, 188):            # wheel tracks, dithered
    for y in range(y0, y0 + 3):
        for x in range(W):
            if dither(x, y, 0.55 if y == y0 + 1 else 0.3):
                img[y][x] = 13
for _ in range(70):              # pebbles with a shadow
    x, y = rnd.randrange(W), rnd.randrange(166, 198)
    put(x, y, 14)
    if rnd.random() < 0.5:
        put(x + 1, y, 14)
    put(x, y + 1, 13)
for x in range(W):               # grass hanging over the road edge
    if rnd.random() < 0.3:
        put(x, road_top[x], 11)
        if rnd.random() < 0.4:
            put(x, road_top[x] + 1, 10)

# ---- output
hdr, pv, seam = sys.argv[1], sys.argv[2], sys.argv[3]
with open(hdr, "w", newline="\n") as f:
    f.write("/* world.h - generated by mkworld.py: 'happy world' background, 320 x 200 x 4 bit.\n")
    f.write(" * Seamless left-right (period 320), for horizontal scrolling. Colours for CLUT1. */\n")
    f.write("#ifndef WORLD_H_\n#define WORLD_H_\n")
    f.write("static const uint32_t world_clut[16] = {\n    " +
            ", ".join("0x%06X" % c for c in PAL) + " };\n")
    f.write("static const uint8_t world_bm[%d] = {\n" % (W * H // 2))
    for y in range(H):
        row = [(img[y][x] << 4) | img[y][x + 1] for x in range(0, W, 2)]
        for i in range(0, len(row), 20):
            f.write("    " + ", ".join("0x%02X" % b for b in row[i:i + 20]) + ",\n")
    f.write("};\n#endif\n")

rgb = Image.new("RGB", (W, H))
rgb.putdata([((PAL[c] >> 16) & 255, (PAL[c] >> 8) & 255, PAL[c] & 255) for row in img for c in row])
rgb.resize((W * 2, H * 2), Image.NEAREST).save(pv)
two = Image.new("RGB", (W * 2, H))
two.paste(rgb, (0, 0)); two.paste(rgb, (W, 0))
two.resize((W * 4, H * 2), Image.NEAREST).save(seam)

# seam check: colour change across the edge compared with inside the picture
def jumps(xa, xb):
    return sum(img[y][xa] != img[y][xb] for y in range(H))
print("colour changes across the seam (x 319 -> 0): %d of %d lines; average inside: %.1f"
      % (jumps(W - 1, 0), H, sum(jumps(x, x + 1) for x in range(W - 1)) / (W - 1)))

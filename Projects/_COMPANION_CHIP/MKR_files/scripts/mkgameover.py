"""mkgameover.py - converts the GAME OVER text graphic (user-supplied, third-party game art: internal
test use only) to the background colours of RAMio_Game (CLUT0 = world_clut, unchanged), for drawing
into the bitmap at game over. Only three entries: 13 red (letters), 2 white (outline), 3 light blue
(shadow). Index 0 (sky) is the transparent code: picture pixels never use it.

Writes gameover.h: GO_W, GO_H, GO_BPR, gameover_bm (4 bits per pixel, 2 pixels per byte, left pixel
in the high nibble, rows of (GO_W + 1) / 2 bytes).

Usage: python mkgameover.py <picture.png> <world.h> <out.h> <preview.png> [NAME [width [entries [shadow]]]]
  NAME     prefix of the names (default GO: GO_W, GO_H, GO_BPR, go_bm)
  width    scale the picture to this width first, keeping its shape (0: as it is)
  entries  CLUT0 entries to use, e.g. 2,13 (default 2,3,13)
  shadow   lines of light blue (entry 3) added under the outline, as in the GAME OVER picture (default 0)
Used for: GAME OVER (images/15_gameover_text.png -> gameover.h, GO) and the start screen
(images/16_title.png -> title.h, TITLE, width 160 = the GAME OVER letter height, entries 2,13, shadow 2).
(first version, the large picture with the figure: images/14_gameover.png, no longer used)
"""
import re
import sys

from PIL import Image

png, worldh, outh, prev = sys.argv[1:5]
NAME = sys.argv[5] if len(sys.argv) > 5 else "GO"
WIDTH = int(sys.argv[6]) if len(sys.argv) > 6 else 0
ALPHA_MIN = 128                                  # less: transparent (soft edges go)
USE = [int(v) for v in sys.argv[7].split(",")] if len(sys.argv) > 7 else [2, 3, 13]
SHADOW = int(sys.argv[8]) if len(sys.argv) > 8 else 0   # lines of light blue (entry 3) under the outline
# (default: white, light blue A8DAFF, red E83A3A)


def array(text, name, fmt):
    m = re.search(re.escape(name) + r"\[[^=]*=\s*\{(.*?)\n?\};", text, re.S)
    body = re.sub(r"/\*.*?\*/|//[^\n]*", "", m.group(1), flags=re.S)
    return [int(v, 16) for v in re.findall(r"0x([0-9A-Fa-f]{%s})\b" % fmt, body)]


clut = array(open(worldh).read(), "world_clut", "6")
pal = [((v >> 16) & 255, (v >> 8) & 255, v & 255) for v in clut]


def nearest(r, g, b):
    best, bi = None, 1
    for i in USE:                                # never 0: that is the transparent code
        pr, pg, pb = pal[i]
        rm = (r + pr) / 2                        # weighted RGB distance ("redmean")
        d = (2 + rm / 256) * (r - pr) ** 2 + 4 * (g - pg) ** 2 + (2 + (255 - rm) / 256) * (b - pb) ** 2
        if best is None or d < best:
            best, bi = d, i
    return bi


im = Image.open(png).convert("RGBA")
if WIDTH and WIDTH != im.size[0]:
    im = im.resize((WIDTH, round(im.size[1] * WIDTH / im.size[0])), Image.LANCZOS)
W, H = im.size
px = im.load()
idx = [[0] * W for _ in range(H)]
for y in range(H):
    for x in range(W):
        r, g, b, a = px[x, y]
        if a >= ALPHA_MIN:
            idx[y][x] = nearest(r, g, b)

# loose pieces of at most LOOSE pixels (stray marks in the source) are removed
LOOSE = 6
seen = [[False] * W for _ in range(H)]
for sy in range(H):
    for sx in range(W):
        if idx[sy][sx] and not seen[sy][sx]:
            comp, stack = [], [(sx, sy)]
            seen[sy][sx] = True
            while stack:
                x, y = stack.pop()
                comp.append((x, y))
                for nx, ny in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
                    if 0 <= nx < W and 0 <= ny < H and idx[ny][nx] and not seen[ny][nx]:
                        seen[ny][nx] = True
                        stack.append((nx, ny))
            if len(comp) <= LOOSE:
                for x, y in comp:
                    idx[y][x] = 0
                print("removed a loose piece of %d pixels at %d,%d" % (len(comp), sx, sy))

# shadow like the GAME OVER graphic: light blue in the SHADOW transparent lines under the outline
if SHADOW:
    H += SHADOW                                  # room for the shadow under the lowest line
    idx += [[0] * W for _ in range(SHADOW)]
    src = [row[:] for row in idx]
    for y in range(H):
        for x in range(W):
            if not src[y][x] and any(y - k >= 0 and src[y - k][x] for k in range(1, SHADOW + 1)):
                idx[y][x] = 3

use = {}
for row in idx:
    for v in row:
        if v:
            use[v] = use.get(v, 0) + 1

bw = (W + 1) // 2
data = []
for y in range(H):
    for x in range(0, W, 2):
        hi = idx[y][x]
        lo = idx[y][x + 1] if x + 1 < W else 0
        data.append(hi << 4 | lo)

with open(outh, "w") as f:
    import os
    f.write("// %s - overlay graphic for RAMio_Game, made by mkr/scripts/mkgameover.py\n" % os.path.basename(outh))
    f.write("// from a user-supplied picture (third-party game art: internal test use only).\n")
    f.write("// Colours: CLUT0 = world_clut, entries %s.\n" % ", ".join(str(u) for u in USE))
    f.write("// 4 bits per pixel, left pixel in the high nibble; 0 = transparent (the background stays).\n")
    f.write("#pragma once\n#include <stdint.h>\n\n")
    f.write("const int %s_W = %d, %s_H = %d, %s_BPR = %d;      // width, height, bytes per row\n\n"
            % (NAME, W, NAME, H, NAME, bw))
    f.write("const uint8_t %s_bm[%d] = {\n" % (NAME.lower(), len(data)))
    for i in range(0, len(data), 24):
        f.write("    " + ",".join("0x%02X" % v for v in data[i:i + 24]) + ",\n")
    f.write("};\n")

Z = 2
out = Image.new("RGB", (W * Z * 2 + 10, H * Z), (106, 155, 244))
for y in range(H):
    for x in range(W):
        r, g, b, a = px[x, y] if y < im.size[1] else (0, 0, 0, 0)   # shadow lines: below the picture
        bg = (106, 155, 244)
        o = tuple(int((c * a + s * (255 - a)) / 255) for c, s in zip((r, g, b), bg))
        c2 = pal[idx[y][x]] if idx[y][x] else bg
        for dy in range(Z):
            for dx in range(Z):
                out.putpixel((x * Z + dx, y * Z + dy), o)
                out.putpixel((W * Z + 10 + x * Z + dx, y * Z + dy), c2)
out.save(prev)
print("size %d x %d, %d bytes; entries used: %s" % (W, H, len(data),
      ", ".join("%d=%06X(%d)" % (k, clut[k], use[k]) for k in sorted(use))))

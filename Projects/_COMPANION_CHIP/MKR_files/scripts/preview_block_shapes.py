"""preview_block_shapes.py - draws every obstacle structure of RAMio_Game (the blkShapes table in
RAMio_Game.ino, normal and magnified blocks) on a strip of sky and ground, with RAMio standing next
to it for scale and lines for his single jump (54) and double jump (94) heights and the 84-line limit.

Usage: python preview_block_shapes.py <RAMio_Game folder> <out.png>
"""
import os
import re
import sys

from PIL import Image, ImageDraw

D = sys.argv[1]
Z = 2                                            # picture zoom


def src(name):
    return open(os.path.join(D, name)).read()


def array(text, name, fmt):
    m = re.search(re.escape(name) + r"\[[^=]*=\s*\{(.*?)\n?\};", text, re.S)
    if not m:
        sys.exit("array %s not found" % name)
    body = re.sub(r"/\*.*?\*/|//[^\n]*", "", m.group(1), flags=re.S)
    return [int(v, 16) for v in re.findall(r"0x([0-9A-Fa-f]{%s})\b" % fmt, body)]


def sprites(text, name):
    v = array(text, name, "2")
    out = []
    for k in range(len(v) // 252):
        b = v[k * 252:(k + 1) * 252]
        out.append([[(b[y * 12 + x // 2] >> 4) if x % 2 == 0 else (b[y * 12 + x // 2] & 15) for x in range(24)]
                    for y in range(21)])
    return out


ino = src("RAMio_Game.ino")
m = re.search(r"blkShapes\[\] = \{(.*?)\n\};", ino, re.S)
shapes = []
for line in m.group(1).splitlines():
    parts = re.findall(r"\{\s*(\d+),\s*(\d+),\s*(BXY|BX|BY|BN)\s*\}", line)
    if parts:
        name = line.split("//")[1].strip() if "//" in line else ""
        shapes.append(([(int(a), int(b), c) for a, b, c in parts], name))

world = src("world.h")
wclut = array(world, "world_clut", "6")
blocks = sprites(src("spr_block.h"), "block_data")
man = sprites(src("spr_ramio.h"), "spr_data")[0]
mclut = array(src("spr_ramio.h"), "spr_clut", "6")


def rgb(v):
    return ((v >> 16) & 255, (v >> 8) & 255, v & 255)


CW, CH = 150, 130                                # cell in picture pixels (ground line at CH - 10)
COLS = 6
rows = (len(shapes) + COLS - 1) // COLS
img = Image.new("RGB", (COLS * CW * Z, rows * CH * Z), (0, 0, 0))
dr = ImageDraw.Draw(img)
for k, (parts, name) in enumerate(shapes):
    ox, oy = (k % COLS) * CW, (k // COLS) * CH
    gy = oy + CH - 10                            # ground line (first line below the feet)
    dr.rectangle([ox * Z, oy * Z, (ox + CW) * Z - 1, gy * Z - 1], fill=rgb(wclut[0]))
    dr.rectangle([ox * Z, gy * Z, (ox + CW) * Z - 1, (oy + CH) * Z - 1], fill=rgb(wclut[11]))
    for h, col in ((54, (255, 255, 255)), (84, (255, 80, 80)), (94, (255, 255, 0))):
        dr.line([ox * Z, (gy - h) * Z, (ox + CW) * Z - 1, (gy - h) * Z], fill=col)
    bx = ox + 40
    for i, (dx, by, mag) in enumerate(parts):
        mx = 2 if "X" in mag[1:] else 1
        my = 2 if "Y" in mag[1:] else 1
        pic = blocks[i % len(blocks)]
        top = gy - by - 21 * my
        for y in range(21 * my):
            for x in range(24 * mx):
                c = pic[y // my][x // mx]
                if c:
                    px, py = bx + dx + x, top + y
                    dr.rectangle([px * Z, py * Z, px * Z + Z - 1, py * Z + Z - 1], fill=rgb(wclut[c]))
    for y in range(21):                          # RAMio at the left for scale
        for x in range(24):
            c = man[y][x]
            if c:
                px, py = ox + 6 + x, gy - 21 + y
                dr.rectangle([px * Z, py * Z, px * Z + Z - 1, py * Z + Z - 1], fill=rgb(mclut[c]))
    hmax = max(by + 21 * (2 if "Y" in mag[1:] else 1) for dx, by, mag in parts)
    dr.text((ox * Z + 4, oy * Z + 4), "%d %s (%d)" % (k, name.split(" ", 1)[1] if " " in name else name, hmax),
            fill=(255, 255, 255))
    dr.rectangle([ox * Z, oy * Z, (ox + CW) * Z - 1, (oy + CH) * Z - 1], outline=(90, 90, 90))
img.save(sys.argv[2])
print(len(shapes), "shapes")

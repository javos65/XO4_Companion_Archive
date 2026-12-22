"""mkworld_pcb.py - PROPOSAL: the 'electronics landscape' background for RAMio_Game screen 1 (L 1-a),
own design, same layout and rules as mkworld.py (320 x 200 x 4 bit, seamless with period 320, CLUT0).

  sky      -> light blue PCB with light (light-blue) traces, 45-degree bends and vias at the ends
  clouds   -> heavy white connectors with thick power pins (red + mark)
  hills    -> light grey chip packages (top view, metal pins on three sides), the lower part behind
              the horizon like a hill
  trees    -> dark grey 2-row pin-header connectors
  bushes   -> small SMD resistors / capacitors on the horizon; flowers -> small LEDs
  ground   -> brown PCB: copper tracks (bundles with 45-degree bends, ending in vias) and rows of
              metal solder balls (BGA)

Colour entries 2, 3, 13 (white, light blue, red) are unchanged: the overlays use them.
10, 11, 12, 15 are the road colours (brown PCB, dark brown, copper, solder-ball silver): the obstacle
blocks follow them, as before.

Usage: python mkworld_pcb.py <preview.png> <seam_preview.png> [header.h]
"""
import sys

from PIL import Image

W, H = 320, 200
GROUND = 168

PAL = [
    0x6EA6DA,  # 0  medium light blue PCB (sky)
    0x101010,  # 1  outline
    0xFFFFFF,  # 2  white (connectors)              - fixed, overlays
    0xA8DAFF,  # 3  light blue (light traces, shade) - fixed, overlays
    0x3A5AAE,  # 4  chip package, blue
    0x76767E,  # 5  grey (pin headers)
    0x6286D2,  # 6  package highlight, light blue
    0xE4E4EC,  # 7  metal pin, bright
    0x2A2A2E,  # 8  pin holes, very dark grey
    0x84848E,  # 9  metal pin, shade
    0x4A2A0C,  # 10 dark brown PCB (road, blocks)
    0x221204,  # 11 very dark brown (road, blocks)
    0xC06A1E,  # 12 copper track, dark orange (road, blocks)
    0xD00000,  # 13 deep red                         - fixed, overlays (same in every level)
    0x98C6EE,  # 14 light blue (traces on the sky PCB)
    0xA8B4CC,  # 15 solder ball silver (road, blocks)
]

img = [[0] * W for _ in range(H)]


def put(x, y, c):
    if 0 <= y < H:
        img[y][x % W] = c


def get(x, y):
    return img[y][x % W]


def rect(x0, y0, x1, y1, c):                       # inclusive
    for y in range(y0, y1 + 1):
        for x in range(x0, x1 + 1):
            put(x, y, c)


def line(x0, y0, x1, y1, c):                       # horizontal, vertical or 45 degrees
    n = max(abs(x1 - x0), abs(y1 - y0))
    sx = (x1 > x0) - (x1 < x0)
    sy = (y1 > y0) - (y1 < y0)
    for i in range(n + 1):
        put(x0 + sx * i, y0 + sy * i, c)


def path(pts, c):
    for (a, b), (cc, d) in zip(pts, pts[1:]):
        line(a, b, cc, d, c)


def via(cx, cy, ring, hole, r=2):
    for y in range(cy - r, cy + r + 1):
        for x in range(cx - r, cx + r + 1):
            d2 = (x - cx) ** 2 + (y - cy) ** 2
            if d2 <= r * r + 1:
                put(x, y, hole if d2 <= (r - 1.5) ** 2 + 0.5 else ring)


def bundle(start, steps, n, pitch, c, ring, hole, e1=True, e2=True, stag=6):
    """n parallel traces. start (x, y) of the first one; steps: list of (dx, dy) segments
    (dy = 0 horizontal, |dx| = |dy| diagonal); the traces lie below each other (pitch).
    The first and last segment of trace k are k * stag longer, so the vias at the ends are
    staggered and do not touch."""
    for k in range(n):
        sx = (steps[0][0] > 0) - (steps[0][0] < 0)
        ex = (steps[-1][0] > 0) - (steps[-1][0] < 0)
        x, y = start[0] - sx * k * stag * e1, start[1] + k * pitch
        pts = [(x, y)]
        for i, (dx, dy) in enumerate(steps):
            if i == 0:
                dx += sx * k * stag * e1
            if i == len(steps) - 1:
                dx += ex * k * stag * e2
            x, y = x + dx, y + dy
            pts.append((x, y))
        path(pts, c)
        if e1:
            via(pts[0][0], pts[0][1], ring, hole)
        if e2:
            via(pts[-1][0], pts[-1][1], ring, hole)


# ---- sky: light blue PCB with light traces (behind everything)
SKY_TRACES = [                                     # few and light: the sky stays calm
    ((8, 14), [(30, 0), (16, 16), (40, 0)], 2, 4),
    ((196, 52), [(20, 0), (14, 14), (50, 0)], 2, 4),
    ((90, 104), [(30, 0), (16, -16), (36, 0)], 2, 4),
]
for st, steps, n, p in SKY_TRACES:
    bundle(st, steps, n, p, 14, 14, 0)


# ---- chips (instead of the hills): top view, pins on top, left and right; bottom behind the ground
def chip(cx, hw, h, label=""):
    x0, x1 = cx - hw + 5, cx + hw - 5              # package, pins stick out 5 more
    top = GROUND - h + 5
    rect(x0, top, x1, GROUND - 1, 4)
    for y in range(top, GROUND):                   # outline and highlight
        put(x0, y, 1); put(x1, y, 1)
        put(x0 + 1, y, 6)
    for x in range(x0, x1 + 1):
        put(x, top, 1)
        put(x, top + 1, 6)
    # pins: 2 wide, pitch 5, 4 long
    for x in range(x0 + 5, x1 - 4, 5):
        rect(x, top - 4, x + 1, top - 1, 7)
        put(x + 1, top - 4, 9); put(x + 1, top - 3, 9)
    for y in range(top + 5, GROUND - 2, 5):
        rect(x0 - 4, y, x0 - 1, y + 1, 7)
        rect(x1 + 1, y, x1 + 4, y + 1, 7)
        put(x0 - 4, y + 1, 9); put(x1 + 4, y + 1, 9)
    # pin-1 dot and a lighter square marking
    dx, dy = x1 - 9, top + 8
    for y in range(dy - 2, dy + 3):
        for x in range(dx - 2, dx + 3):
            if (x - dx) ** 2 + (y - dy) ** 2 <= 5:
                put(x, y, 8)                       # pin-1 dot, very dark on the green package
    mx, my = x0 + (x1 - x0 + 1) // 2, top + (GROUND - top) // 2   # middle of the visible package
    if label:                                      # marking in a 3 x 5 pixel font instead of the square
        tw = len(label) * 4 - 1
        for i, ch in enumerate(label):
            for r, bits in enumerate(FONT35[ch]):
                for c in range(3):
                    if bits[c] == "1":
                        put(mx - tw // 2 + i * 4 + c, my - 2 + r, 7)
        return
    s = max(6, h // 4)
    lx, ly = mx - s // 2, my - s // 2
    for i in range(s):
        put(lx + i, ly, 6); put(lx + i, ly + s - 1, 6); put(lx, ly + i, 6); put(lx + s - 1, ly + i, 6)


FONT35 = {"E": ["111", "100", "110", "100", "111"], "C": ["111", "100", "100", "100", "111"],
          "P": ["110", "101", "110", "100", "100"], "5": ["111", "100", "111", "001", "111"]}

chip(50, 26, 34, "ECP5")                           # small, with room around them; the left one higher
chip(212, 22, 20)


# ---- 2-row pin headers (instead of the trees): dark grey body, two rows of holes, pins on top
def header(cx, h, cols, holes=True):
    w = cols * 5 + 3
    x0, x1 = cx - w // 2, cx - w // 2 + w - 1
    top = GROUND - h
    rect(x0, top, x1, GROUND - 1, 5)
    for y in range(top, GROUND):
        put(x0, y, 1); put(x1, y, 1)
    for x in range(x0, x1 + 1):
        put(x, top, 1)
    for i in range(cols):                          # pins on top: back row (shade), front row (bright)
        px = x0 + 3 + i * 5
        rect(px + 1, top - 7, px + 2, top - 1, 9)
        rect(px, top - 5, px + 1, top - 1, 7)
    for row in range(2 if holes else 0):           # two rows of square holes on the front
        hy = top + 4 + row * 6
        for i in range(cols):
            hx = x0 + 2 + i * 5
            rect(hx, hy, hx + 2, hy + 2, 8)
            put(hx + 1, hy + 1, 9)
    rect(x0 + 1, GROUND - 3, x1 - 1, GROUND - 1, 8)  # foot


header(150, 30, 5, holes=False)                    # the largest: plain front, no hole grid
header(262, 24, 4)
header(118, 18, 3)


# ---- heavy white connectors with power pins (instead of the clouds)
def connector(cx, cy, s, double=False):
    """double: a double-row socket connector, no pins on top, two rows of openings on the front."""
    w, hh = int(44 * s), int((22 if double else 16) * s)
    x0, y0 = cx - w // 2, cy - hh // 2
    x1, y1 = x0 + w - 1, y0 + hh - 1
    rect(x0, y0, x1, y1, 2)
    rect(x0 + 1, y1 - 2, x1 - 1, y1 - 1, 3)         # light blue underside
    for ex in (x0 - 4, x1 + 1):                    # mounting ears
        rect(ex, y0 + hh // 2 - 2, ex + 3, y1, 2)
        for y in range(y0 + hh // 2 - 2, y1 + 1):
            put(ex, y, 1); put(ex + 3, y, 1)
        for x in range(ex, ex + 4):
            put(x, y0 + hh // 2 - 2, 1); put(x, y1, 1)
        put(ex + 1, y0 + hh // 2 + 1, 8); put(ex + 2, y0 + hh // 2 + 1, 8)
    for y in range(y0, y1 + 1):
        put(x0, y, 1); put(x1, y, 1)
    for x in range(x0, x1 + 1):
        put(x, y0, 1); put(x, y1, 1)
    if double:                                     # two rows of square openings, light inner edge
        n = max(4, (w - 10) // 6)
        pitch = (w - 10) // n
        for row in range(2):
            oy = y0 + 3 + row * 6
            for i in range(n):
                ox = x0 + 5 + i * pitch + (pitch - 4) // 2
                rect(ox, oy, ox + 3, oy + 3, 8)
                put(ox + 1, oy + 1, 9); put(ox + 2, oy + 1, 9)
        mx, my = x0 + 3, y1 - 4
        put(mx, my - 1, 13); put(mx - 1, my, 13); put(mx, my, 13); put(mx + 1, my, 13); put(mx, my + 1, 13)
        return
    n = 3 if s < 0.9 else 4                       # power pins: thick, on top
    pitch = (w - 8) // n
    for i in range(n):
        px = x0 + 5 + i * pitch + pitch // 2 - 2
        rect(px, y0 - 6, px + 3, y0 - 1, 7)
        rect(px + 3, y0 - 6, px + 3, y0 - 1, 9)
        for y in range(y0 - 6, y0):
            put(px - 1, y, 1); put(px + 4, y, 1)
        for x in range(px - 1, px + 5):
            put(x, y0 - 7, 1)
        rect(px, y0 + 4, px + 3, y0 + 7, 8)        # socket opening below the pin
    # + mark (red) and - mark (dark) at the ends
    mx, my = x0 + 4, y1 - 5
    put(mx, my - 1, 13); put(mx - 1, my, 13); put(mx, my, 13); put(mx + 1, my, 13); put(mx, my + 1, 13)
    put(x1 - 5, my, 1); put(x1 - 4, my, 1); put(x1 - 3, my, 1)


for cx, cy, s, dbl in [(40, 32, 1.0, False), (150, 58, 0.9, True), (232, 24, 1.1, False), (300, 78, 0.8, True)]:
    connector(cx, cy, s, dbl)


# ---- SMD parts on the horizon (instead of the bushes): black resistors, brown capacitors
def smd(x, kind):
    body = 1 if kind == "R" else 10
    rect(x, GROUND - 5, x + 11, GROUND - 1, body)
    rect(x, GROUND - 5, x + 2, GROUND - 1, 7)
    rect(x + 9, GROUND - 5, x + 11, GROUND - 1, 7)
    put(x + 2, GROUND - 5, 9); put(x + 9, GROUND - 5, 9)
    if kind == "R":
        rect(x + 5, GROUND - 4, x + 6, GROUND - 3, 2)


for x, k in [(92, "R"), (106, "C"), (178, "R"), (300, "C"), (312, "R")]:
    smd(x, k)


# ---- small LEDs (instead of the flowers): dome on two legs
def led(x, c):
    put(x, GROUND - 6, c); put(x + 1, GROUND - 6, c)
    rect(x - 1, GROUND - 5, x + 2, GROUND - 4, c)
    put(x, GROUND - 6, 2)                          # shine
    put(x - 1, GROUND - 3, 9); put(x + 2, GROUND - 3, 9)
    put(x - 1, GROUND - 2, 9); put(x + 2, GROUND - 2, 9)
    put(x - 1, GROUND - 1, 9); put(x + 2, GROUND - 1, 9)


for x, c in [(10, 13), (172, 13), (286, 13)]:     # red only (14 is the light trace green now)
    if get(x, GROUND - 1) == 0 and get(x + 2, GROUND - 6) == 0:
        led(x, c)

# ---- ground: brown PCB
rect(0, GROUND, W - 1, H - 1, 10)
for x in range(W):
    put(x, GROUND, 11)
    put(x, GROUND + 1, 12)                        # copper edge (as the light road edge before)
    put(x, GROUND + 2, 11)


def ball(cx, cy):                                  # small solder ball, 5 pixels across
    for y in range(cy - 2, cy + 3):
        for x in range(cx - 2, cx + 3):
            d2 = (x - cx) ** 2 + (y - cy) ** 2
            if d2 <= 5:
                c = 11 if d2 == 5 else 15          # dark rim at the round corners
                if (x - cx, y - cy) == (-1, -1):
                    c = 2                          # highlight top left
                elif (x - cx, y - cy) == (1, 1):
                    c = 9                          # shade bottom right
                put(x, y, c)


# copper track bundles (1 px, pitch 3) with 45-degree bends; vias (copper ring, dark hole) at the ends
#   start, segments, traces, pitch, via at the start, via at the end
GROUND_TRACES = [
    ((256, 174), [(82, 0), (6, 6), (6, 0)], 3, 4, False, True),     # right side, over the seam to x 20
    ((160, 174), [(14, 0), (8, 8), (14, 0)], 3, 4, True, True),     # between the two ball fields
    ((150, 190), [(70, 0), (-6, -6)], 1, 4, False, True),
]
for st, steps, n, p, e1, e2 in GROUND_TRACES:
    bundle(st, steps, n, p, 12, 12, 11, e1, e2)
for x in range(W):                                 # long bundle along the bottom (partly under the text)
    for y in (193, 196, 199):
        put(x, y, 12)

# rows of metal solder balls (BGA fields), staggered rows; short copper stubs between the balls
FIELDS = [(177, 64, 136), (186, 69, 141), (177, 214, 246), (186, 219, 251)]
for y, x0, x1 in FIELDS:
    for x in range(x0, x1 + 1, 10):
        line(x + 2, y + 2, x + 4, y + 4, 12)     # stub down-right (dog-bone, as in the photograph)
for y, x0, x1 in FIELDS:
    for x in range(x0, x1 + 1, 10):
        ball(x, y)

# ---- output
pv, seam = sys.argv[1], sys.argv[2]
rgb = Image.new("RGB", (W, H))
rgb.putdata([((PAL[c] >> 16) & 255, (PAL[c] >> 8) & 255, PAL[c] & 255) for row in img for c in row])
rgb.resize((W * 3, H * 3), Image.NEAREST).save(pv)
two = Image.new("RGB", (W * 2, H))
two.paste(rgb, (0, 0)); two.paste(rgb, (W, 0))
two.resize((W * 4, H * 2), Image.NEAREST).save(seam)
if len(sys.argv) > 3:
    hdr = sys.argv[3]
    with open(hdr, "w", newline="\n") as f:
        f.write("/* world_pcb.h - generated by mkworld_pcb.py: electronics background, 320 x 200 x 4 bit.\n")
        f.write(" * Seamless left-right (period 320). Colours for CLUT0. */\n")
        f.write("#ifndef WORLD_PCB_H_\n#define WORLD_PCB_H_\n")
        f.write("static const uint32_t world_pcb_clut[16] = {\n    " + ", ".join("0x%06X" % c for c in PAL) + " };\n")
        f.write("static const uint8_t world_pcb_bm[%d] = {\n" % (W * H // 2))
        for y in range(H):
            row = [(img[y][x] << 4) | img[y][x + 1] for x in range(0, W, 2)]
            for i in range(0, len(row), 20):
                f.write("    " + ", ".join("0x%02X" % b for b in row[i:i + 20]) + ",\n")
        f.write("};\n#endif\n")
print("done")

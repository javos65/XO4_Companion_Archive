"""mkworld.py (v2) - draws the RAMio_Game 'happy world' background for the VIC 4-bit bitmap.

Retro platform-game style, own design: flat sky, outlined clouds, rounded hills, bushes and trees
with dark outlines, and a ground band of outlined stones at the bottom.
320 x 200 pixels, 16 colours (CLUT1). Everything repeats with a period of 320 pixels, so the
picture joins seamlessly at the left and right edge when the VIC scrolls it (the bitmap wraps):
objects are drawn with x modulo 320 and the ground tiles are 16 pixels wide (20 per line).
Output: a C header (bitmap rows, 160 bytes per line, high nibble = left pixel, and the CLUT) and
previews (2x, and two copies side by side to show the seam).

Usage: python mkworld.py <header.h> <preview.png> <seam_preview.png> [level] [pcb]
  pcb (style, user 2026-12-21, L 1-a first): the road becomes a brown PCB with copper tracks (mostly
  thin, some thick, 45-degree bends, parallel bundles; thin tracks end in a round pad with a hole,
  thick ones in a solid round end), the sky gets traces in a slightly lighter blue (entry 14; the
  LEVEL 1 "1" uses 14 only on L 1-c), the clouds become white connectors (fat single-row pins or
  small double-row pins). Hills, trees, bushes and flowers stay.
  level a (default): L 1-a, world_clut / world_bm (world.h)
  level b: L 1-b, darker blue sky, higher hills in darker green, darker brown road (world_b_*)
  level c: L 1-c, night: dark grey sky with stars, larger dark green hills, dark brown road (world_c_*)
  Entries 2, 3 and 13 (white, light blue, red) stay the same in every level: the overlay graphics
  (GAME OVER, SUPER RAM-IO) use them. The blocks use 10, 11, 12, 15 and follow the level's road.
"""
import random
import sys

from PIL import Image

W, H = 320, 200
GROUND = 168                       # first line of the ground band
LEVEL = sys.argv[4] if len(sys.argv) > 4 else "a"
PCB = len(sys.argv) > 5 and sys.argv[5] == "pcb"

PAL = [
    0x6A9BF4,  # 0  sky
    0x101010,  # 1  outline
    0xFFFFFF,  # 2  cloud
    0xA8DAFF,  # 3  cloud underside
    0x26A834,  # 4  green (hills, tree crowns)
    0x0F6A1C,  # 5  dark green
    0x63D35A,  # 6  green highlight
    0x96DC2E,  # 7  bush
    0x55A01A,  # 8  bush, dark
    0x8A4B1C,  # 9  trunk
    0xC8621C,  # 10 ground stone
    0x6E2E08,  # 11 ground, dark (joints)
    0xF4B47C,  # 12 ground, light edge
    0xD00000,  # 13 flower, deep red (also the overlay red: same in every level)
    0xF89820,  # 14 orange: only the "1" of the LEVEL 1 overlay uses it (was yellow F8D838, user 2026-12-21)
    0x9C9C9C,  # 15 small grey stones
]
if LEVEL == "b":                   # darker day
    PAL[0] = 0x3A5FB8              # sky, darker blue
    PAL[4:10] = [0x1A7A26, 0x0A4A14, 0x3E9E3A, 0x6AA020, 0x3A7012, 0x6A3A16]
    PAL[10:13] = [0x8E4414, 0x4A1E04, 0xB88050]   # road / blocks, darker brown
    PAL[15] = 0x7A7A7A
elif LEVEL == "c":                 # night
    PAL[0] = 0x26262C              # sky, dark grey
    PAL[4:10] = [0x0E5A1A, 0x06380E, 0x1E7A28, 0x3A7A1A, 0x225210, 0x4A2810]
    PAL[10:13] = [0x6A3410, 0x381604, 0x8E6040]   # road / blocks, dark brown
    # PAL[14] stays as in every level: the orange "1" of the LEVEL 1 overlay uses it
    PAL[15] = 0x606060
if PCB and LEVEL != "c":
    # 14 = the sky, a little lighter: the sky traces (the orange "1" only shows on L 1-c)
    PAL[14] = 0x73A3F5 if LEVEL == "a" else 0x4A6EC2   # just visible on the sky (was 7CABF6)
    if LEVEL == "a":
        # the three sky blues 10 % more saturated (HSV S x 1.1, user 2026-12-21):
        # sky 6A9BF4 -> 5C92F4, traces 73A3F5 -> 669BF5, light blue (connector underside,
        # also the overlays on L 1-a) A8DAFF -> 9FD6FF
        PAL[0], PAL[14], PAL[3] = 0x5C92F4, 0x669BF5, 0x9FD6FF
        PAL[12] = 0xDA7A3A         # road / block tracks: close to the PCB brown (10), was F4B47C
    else:                          # L 1-b: same steps from its own darker sky and road
        PAL[14] = 0x4368BB         # traces: just above the sky 3A5FB8 (as on L 1-a)
        # road / blocks less red, more orange-brown (user 2026-12-21): 10 8E4414 -> 8E5014,
        # 11 4A1E04 -> 4A2806; 12 = tracks close to the PCB brown and the orange of the LEDs
        # then more to the red (user): 8E5014 / 4A2806 / B4702E -> 8E3C16 / 4A1A06 / A8522E
        PAL[10], PAL[11], PAL[12] = 0x8E3C16, 0x4A1A06, 0xA8522E
        # dark red road with red tracks (user 2026-12-22); the blocks follow
        PAL[10], PAL[11], PAL[12] = 0x6A1010, 0x380606, 0xC02828
        # colours from the user's L 1-b mock-up (2026-12-22): teal sky and traces, sea-green chips,
        # road a little lighter red (was 6A1010 / 380606 / C02828)
        PAL[0], PAL[14] = 0x004956, 0x004A57
        PAL[4], PAL[5], PAL[6], PAL[7], PAL[8] = 0x207550, 0x0E4730, 0x3F9864, 0x349725, 0x166917
        PAL[10], PAL[11], PAL[12] = 0xAC1D1D, 0x6B1B1B, 0xFF2929
        # chips a little more to cyan (user 2026-12-22): hue +15 degrees
        # (207550 / 0E4730 / 3F9864 -> 207565 / 0E473E / 3F987A)
        PAL[4], PAL[5], PAL[6] = 0x207565, 0x0E473E, 0x3F987A
        # sky print visible again (user): 004A57 was nearly the sky; one step lighter, as on L 1-a
        PAL[14] = 0x0F606E         # between 0A5866 and 146775 (user: lighter, then closer to the sky)
if PCB and LEVEL == "c":
    # L 1-c (user 2026-12-21): the L 1-b layout; chips a darker, less saturated blue, dark-grey
    # sky with the print (traces in 1, just darker than the sky: 14 stays the orange "1"),
    # darker grey connectors, darker green road / blocks
    PAL[4:7] = [0x3A4E6E, 0x26344A, 0x50668A]
    # road lighter and more saturated (user 2026-12-21; was 1E4A24 / 0E2410 / 2E6A36)
    PAL[10:13] = [0x1C7A2A, 0x0A4414, 0x34A846]
    PAL[15] = 0x7E7E7E             # connectors lighter (was 4C4C4C, 5E5E5E, user 2026-12-21)
    # sky print, own entries (the elcos use the road greens on L 1-c): outlines 7 a little
    # lighter than the sky, tracks 8 a little darker
    PAL[7], PAL[8] = 0x36363E, 0x1A1A20
    PAL[9] = 0xE8C838              # yellow: the round pads of the sky print (stars); ribbons use 15
LB = LEVEL in ("b", "c")           # PCB layout of L 1-b (also used by L 1-c)
TRC = 1 if LEVEL == "c" else 14    # sky trace colour in the PCB style
HILLS = {"a": [(55, 50, 46), (205, 34, 24)],
         "b": [(55, 56, 64), (205, 40, 34)],          # about 1.4x higher
         "c": [(60, 66, 84), (210, 48, 52), (300, 30, 30)]}[LEVEL]   # larger
if PCB and LEVEL == "c":
    HILLS = [(55, 56, 64), (205, 40, 34)]          # the L 1-b chip positions

img = [[0] * W for _ in range(H)]


def put(x, y, c):
    if 0 <= y < H:
        img[y][x % W] = c


def shape(mask, colour, outline=1):
    """mask: set of (x, y) with unwrapped x. Edge pixels get the outline colour,
    the others colour(x, y)."""
    for (x, y) in mask:
        edge = any((x + dx, y + dy) not in mask for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)))
        put(x, y, outline if edge else colour(x, y))


def circles(cs, ymax=None):
    m = set()
    for cx, cy, r in cs:
        for y in range(int(cy - r) - 1, int(cy + r) + 2):
            if ymax is not None and y > ymax:
                continue
            for x in range(int(cx - r) - 1, int(cx + r) + 2):
                if (x - cx) ** 2 + (y - cy) ** 2 <= r * r:
                    m.add((x, y))
    return m


# ---- clouds: puffs, flat-ish bottom, light-blue underside
def cloud(cx, cy, s):
    puffs = [(-13, 3, 7), (-4, -3, 9), (7, -5, 10), (16, 2, 7), (2, 3, 8)]
    m = circles([(cx + dx * s, cy + dy * s, r * s) for dx, dy, r in puffs], ymax=int(cy + 8 * s))
    bottom = max(y for _, y in m)
    shape(m, lambda x, y: 3 if y >= bottom - 2 or (y >= bottom - 4 and (x + y) % 5 == 0) else 2)


def rect(x0, y0, x1, y1, c):                       # inclusive
    for y in range(y0, y1 + 1):
        for x in range(x0, x1 + 1):
            put(x, y, c)


def line(x0, y0, x1, y1, c, wide=False):           # horizontal, vertical or 45 degrees
    n = max(abs(x1 - x0), abs(y1 - y0))
    sx = (x1 > x0) - (x1 < x0)
    sy = (y1 > y0) - (y1 < y0)
    for i in range(n + 1):
        x, y = x0 + sx * i, y0 + sy * i
        put(x, y, c)
        if wide:                                   # 3 pixels thick
            if sy == 0:
                put(x, y - 1, c); put(x, y + 1, c)
            else:
                put(x - 1, y, c); put(x + 1, y, c)
                if sx:
                    put(x, y - 1, c); put(x, y + 1, c)


def pad(cx, cy, ring, hole, r=2):                  # round end of a track: ring with a hole
    for y in range(cy - r, cy + r + 1):
        for x in range(cx - r, cx + r + 1):
            d2 = (x - cx) ** 2 + (y - cy) ** 2
            if d2 <= r * r + 1:
                put(x, y, hole if d2 <= (r - 1.5) ** 2 + 0.5 else ring)


def bundle(start, steps, n, pitch, c, hole, stag=6, wide=False, r=2):
    """n parallel tracks; start (x, y) of the first one, steps: (dx, dy) segments (dy = 0
    horizontal, |dx| = |dy| 45 degrees). The tracks lie below each other (pitch); the first and
    last segment of track k are k * stag longer, so the round ends are staggered."""
    for k in range(n):
        sx = (steps[0][0] > 0) - (steps[0][0] < 0)
        ex = (steps[-1][0] > 0) - (steps[-1][0] < 0)
        x, y = start[0] - sx * k * stag, start[1] + k * pitch
        pts = [(x, y)]
        for i, (dx, dy) in enumerate(steps):
            if i == 0:
                dx += sx * k * stag
            if i == len(steps) - 1:
                dx += ex * k * stag
            x, y = x + dx, y + dy
            pts.append((x, y))
        for (a, b), (cc, d) in zip(pts, pts[1:]):
            line(a, b, cc, d, c, wide)
        pad(pts[0][0], pts[0][1], c, hole, r)
        pad(pts[-1][0], pts[-1][1], c, hole, r)


def notch(nx, y0, y1, top):
    """Small key notch (4 wide, 2 deep) cut into the top or bottom edge of a connector body."""
    ys = (y0, y0 + 1) if top else (y1, y1 - 1)
    inner = y0 + 2 if top else y1 - 2
    for y in ys:
        for x in range(nx, nx + 4):
            put(x, y, 0)                           # sky shows through
        put(nx - 1, y, 1); put(nx + 4, y, 1)
    for x in range(nx - 1, nx + 5):
        put(x, inner, 1)


def connector(cx, cy, s, double=False, notches="mid_top"):
    """White connector body seen from the top (outline, light-blue underside), no pins sticking
    out. Single row: large dark pin openings. Double row: two rows of small openings.
    notches: mid_top / mid_bottom (one in the middle) or two_top / two_bottom (two on one side)."""
    w, hh = int(44 * s), int(16 * s)
    x0, y0 = cx - w // 2, cy - hh // 2
    x1, y1 = x0 + w - 1, y0 + hh - 1
    if LB:                                         # L 1-b: grey body (15), white top highlight
        rect(x0, y0, x1, y1, 15)                   # (2 must stay white for the overlays)
        if LEVEL == "b":                           # L 1-c: darker, no highlight
            rect(x0 + 1, y0 + 1, x1 - 1, y0 + 1, 2)
    else:
        rect(x0, y0, x1, y1, 2)
        rect(x0 + 1, y1 - 3, x1 - 1, y1 - 1, 3)     # light blue underside
    for y in range(y0, y1 + 1):
        put(x0, y, 1); put(x1, y, 1)
    for x in range(x0, x1 + 1):
        put(x, y0, 1); put(x, y1, 1)
    if double:
        n = (w - 8) // 4
        sx = x0 + (w - (n * 4 - 2)) // 2
        for row in range(2):                        # two rows of small square openings
            for i in range(n):
                rect(sx + i * 4, cy - 3 + row * 4, sx + i * 4 + 1, cy - 2 + row * 4, 1)
    else:
        n = 3 if s < 0.9 else 4                     # large openings
        pitch = (w - 8) // n
        for i in range(n):
            px = x0 + 5 + i * pitch + pitch // 2 - 2
            rect(px, cy - 3, px + 3, cy, 1)
    kind, side = notches.split("_")
    top = side == "top"
    xs = [cx - 2] if kind == "mid" else [x0 + w // 4 - 2, x1 - w // 4 - 1]
    for nx in xs:
        notch(nx, y0, y1, top)


def conn_c(cx, cy, s, rnd_ends, notches):
    """L 1-c (user 2026-12-21): the big single-row connectors, same size, with 3 rows of small
    pins; rnd_ends: half-round left and right sides (stadium shape) instead of square ends."""
    w, hh = int(44 * s), int(16 * s)
    x0, y0 = cx - w // 2, cy - hh // 2
    x1, y1 = x0 + w - 1, y0 + hh - 1
    r = hh / 2.0
    m = set()
    for y in range(y0, y1 + 1):
        for x in range(x0, x1 + 1):
            if rnd_ends:
                px = min(max(x + 0.5, x0 + r), x1 + 1 - r)
                if (x + 0.5 - px) ** 2 + (y + 0.5 - (y0 + r)) ** 2 > r * r:
                    continue
            m.add((x, y))
    shape(m, lambda x, y: 15)
    n = (w - (int(2 * r) if rnd_ends else 8)) // 4  # small square openings, pitch 4
    sx = cx - (n * 4 - 2) // 2
    for row in range(3):
        for i in range(n):
            rect(sx + i * 4, cy - 5 + row * 4, sx + i * 4 + 1, cy - 4 + row * 4, 1)
    if not rnd_ends:
        kind, side = notches.split("_")
        for nx in ([cx - 2] if kind == "mid" else [x0 + w // 4 - 2, x1 - w // 4 - 1]):
            notch(nx, y0, y1, side == "top")


DIRS = [(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)]


def sky_circuit(seed=11, tries=2500, ymin=2, ymax=GROUND - 3, c=14, hole=0, pr=2, pc=None, block=()):
    """Dense circuit (sky: colour 14, holes 0; also used for the road): many 1-pixel tracks,
    mostly horizontal and vertical with 45-degree jogs, at least 1 pixel apart, each ending in a
    round pad. Tracks are grown one by one by a random walk that stops where it would touch
    another track; pixels already in colour c (tracks drawn before) count as taken. x wraps.
    pr: pad radius (2: round 5 x 5 pad; 1: small 3 x 3 pad, packs the tracks denser)."""
    # pc: pad ring colour (default c); block: more colours that count as taken
    rnd = random.Random(seed)
    pc = c if pc is None else pc
    taken = (c, pc) + tuple(block)
    occ = {(x, y) for y in range(max(0, ymin - 3), min(H, ymax + 4)) for x in range(W) if img[y][x] in taken}

    def clear(x, y, own, r=1):
        if not (ymin <= y <= ymax):
            return False
        return all(((x + dx) % W, y + dy) in own or ((x + dx) % W, y + dy) not in occ
                   for dy in range(-r, r + 1) for dx in range(-r, r + 1))

    def pad_ok(x, y, own):
        recent = set(own)
        return clear(x, y, recent, pr + 1)

    for _ in range(tries):
        x, y = rnd.randrange(W), rnd.randrange(ymin, ymax)
        if not clear(x, y, set(), pr + 1):
            continue
        d = rnd.choice((0, 0, 4, 4, 2, 6))         # mostly horizontal
        trail = [(x % W, y)]
        seg = rnd.randint(4, 30)
        limit = rnd.randint(16, 110)
        while len(trail) < limit:
            if seg == 0:                           # 45-degree jog, then straight again
                if d % 2 == 0:
                    d = (d + rnd.choice((1, -1))) % 8
                    seg = rnd.randint(2, 8)
                else:
                    d = (d + rnd.choice((1, -1))) % 8
                    seg = rnd.randint(4, 30)
            dx, dy = DIRS[d]
            nx, ny = x + dx, y + dy
            own = set(trail[-3:])
            if not clear(nx, ny, own):
                break
            x, y = nx, ny
            trail.append((x % W, y))
            seg -= 1
        # round pads at both ends: trim the end back until the pad fits
        while len(trail) >= 8 and not pad_ok(*trail[-1], trail[-4:]):
            trail.pop()
        while len(trail) >= 8 and not pad_ok(*trail[0], trail[:4]):
            trail.pop(0)
        if len(trail) < 8:
            continue
        for p in trail:
            occ.add(p)
            put(p[0], p[1], c)
        for ex, ey in (trail[0], trail[-1]):
            if pr == 1 and LEVEL == "c" and ymax < GROUND:   # L 1-c sky: 1-pixel yellow dot
                put(ex, ey, pc)
            elif pr == 1:                          # 3 x 3 ring, hole in the middle
                rect(ex - 1, ey - 1, ex + 1, ey + 1, pc); put(ex, ey, hole)
            else:
                pad(ex, ey, pc, hole)
            for yy in range(ey - pr, ey + pr + 1):
                for xx in range(ex - pr, ex + pr + 1):
                    occ.add((xx % W, yy))


def bus(start, steps, n, off, stag, c, hole, pc=None):
    """n parallel tracks (a bus): translated copies of one path, track k moved by k * off;
    off = (0, p) for buses along horizontal / 45-degree segments, (p, 0) along vertical / 45-degree
    ones. The first and last segment of track k are k * stag longer, so the round ends stagger."""
    def unit(dx, dy):
        return (dx > 0) - (dx < 0), (dy > 0) - (dy < 0)
    u0, u1 = unit(*steps[0]), unit(*steps[-1])
    for k in range(n):
        x = start[0] + k * off[0] - u0[0] * k * stag
        y = start[1] + k * off[1] - u0[1] * k * stag
        pts = [(x, y)]
        for i, (dx, dy) in enumerate(steps):
            if i == 0:
                dx, dy = dx + u0[0] * k * stag, dy + u0[1] * k * stag
            if i == len(steps) - 1:
                dx, dy = dx + u1[0] * k * stag, dy + u1[1] * k * stag
            x, y = x + dx, y + dy
            pts.append((x, y))
        for (a, b), (cc, d) in zip(pts, pts[1:]):
            line(a, b, cc, d, c)
        pc_ = c if pc is None else pc
        pad(pts[0][0], pts[0][1], pc_, hole)
        pad(pts[-1][0], pts[-1][1], pc_, hole)


def dip(x0, y0, n, c, hole, rows=18, pitch=6, fan=((-1, 0), (1, 0))):
    """IC footprint: two rows of n round pads (row distance 'rows'), each pad with a short track
    going outwards, ending in a pad (fan-out)."""
    for i in range(n):
        y = y0 + i * pitch
        for side, xx in ((-1, x0), (1, x0 + rows)):
            pad(xx, y, c, hole)
            ln = 6 + (i * 5 + (side > 0) * 3) % 9
            line(xx + side * 3, y, xx + side * (2 + ln), y, c)
            pad(xx + side * (2 + ln), y, c, hole)


def sky_b():
    """L 1-b sky (user 2026-12-21: more complex, like a real PCB layout): buses of parallel tracks
    with 45-degree bends, IC footprints with fan-out, then the generated tracks fill the rest."""
    c, h = TRC, 0
    bus((8, 14), [(40, 0), (18, 18), (44, 0)], 6, (0, 4), 5, c, h)
    bus((150, 6), [(0, 26), (18, 18), (0, 36)], 5, (4, 0), 5, c, h)
    bus((196, 70), [(30, 0), (16, -16), (70, 0)], 7, (0, 4), 5, c, h)
    bus((14, 112), [(26, 0), (12, 12), (36, 0), (12, -12), (30, 0)], 4, (0, 4), 5, c, h)
    bus((262, 104), [(0, 16), (-14, 14), (0, 14)], 4, (4, 0), 5, c, h)
    bus((214, 4), [(60, 0), (10, 10), (30, 0)], 3, (0, 4), 5, c, h)
    dip(70, 72, 5, c, h)
    dip(206, 112, 4, c, h)
    sky_circuit(seed=23, tries=700, c=TRC)


def box(x0, y0, x1, y1, c):                        # outline only
    for x in range(x0, x1 + 1):
        put(x, y0, c); put(x, y1, c)
    for y in range(y0, y1 + 1):
        put(x0, y, c); put(x1, y, c)


def sky_c():
    """L 1-c sky (user 2026-12-21: like a motherboard drawing, grey only, the round pads yellow
    like stars): component outlines (slots, socket, ICs, resistors, headers) in grey 15, tracks
    in 1 (just darker than the sky), round pads in yellow 9, then generated tracks fill the rest."""
    G_, T_, P_ = 7, 8, 9                           # outlines / tracks: greys close to the sky

    def pad(cx, cy, ring, hole, r=2):              # small yellow pad: a 3 x 3 plus (a star)
        put(cx, cy, ring)
        for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            put(cx + dx, cy + dy, ring)

    def slot_v(x, y0, y1):                         # memory slot, seen from the top
        box(x, y0, x + 4, y1, G_)
        for y in range(y0 + 3, y1 - 2, 2):
            put(x + 2, y, G_)                      # contact row
        rect(x + 1, y0 - 2, x + 3, y0 - 1, G_)     # latches
        rect(x + 1, y1 + 1, x + 3, y1 + 2, G_)

    def slot_h(x0, x1, y, key):                    # expansion slot with a key gap
        box(x0, y, x1, y + 4, G_)
        for x in range(x0 + 2, x1 - 1, 2):
            if abs(x - key) > 2:
                put(x, y + 1, G_); put(x, y + 3, G_)
        rect(key - 1, y + 1, key + 1, y + 3, 0)

    def resistor(x, y):                            # zigzag symbol with leads and pads
        line(x, y, x + 3, y, T_)
        zz = [(x + 3, y), (x + 4, y - 2), (x + 6, y + 2), (x + 8, y - 2), (x + 10, y + 2),
              (x + 11, y)]
        for (a, b), (cc, d) in zip(zz, zz[1:]):
            line(a, b, cc, d, G_)
        line(x + 11, y, x + 14, y, T_)
        pad(x - 2, y, P_, 0); pad(x + 16, y, P_, 0)

    def cap(x, y):                                 # capacitor symbol, vertical leads
        line(x, y - 6, x, y - 2, T_)
        line(x - 3, y - 1, x + 3, y - 1, G_)
        line(x - 3, y + 1, x + 3, y + 1, G_)
        line(x, y + 2, x, y + 6, T_)
        pad(x, y - 8, P_, 0); pad(x, y + 8, P_, 0)

    def soic(x0, y0, n, w=9):                      # small IC: body outline, pins on both sides
        y1 = y0 + n * 3 + 1
        box(x0, y0, x0 + w, y1, G_)
        put(x0 + 2, y0 + 2, G_)                    # pin-1 dot
        for i in range(n):
            y = y0 + 2 + i * 3
            line(x0 - 2, y, x0 - 1, y, G_); line(x0 + w + 1, y, x0 + w + 2, y, G_)

    def header(x0, y0, cols, rows):                # pin header: outline, square pins
        box(x0, y0, x0 + cols * 3, y0 + rows * 3, G_)
        for i in range(cols):
            for j in range(rows):
                put(x0 + 2 + i * 3, y0 + 2 + j * 3, P_)

    def socket(x0, y0, s):                         # CPU socket: frame, pin grid, die
        box(x0, y0, x0 + s, y0 + s, G_)
        box(x0 + 2, y0 + 2, x0 + s - 2, y0 + s - 2, G_)
        rect(x0 + s - 5, y0 + 4, x0 + s - 4, y0 + s - 4, G_)   # lever
        for y in range(y0 + 5, y0 + s - 4, 2):
            for x in range(x0 + 5, x0 + s - 7, 2):
                put(x, y, G_)
        m = s // 2 - 6
        rect(x0 + m, y0 + s // 2 - 5, x0 + m + 9, y0 + s // 2 + 4, 0)
        box(x0 + m, y0 + s // 2 - 5, x0 + m + 9, y0 + s // 2 + 4, G_)
        for y in (y0 + s // 2 - 2, y0 + s // 2 + 1):
            for x in (x0 + m + 3, x0 + m + 6):
                rect(x - 1, y - 1, x, y, G_)

    # memory slots (right), expansion slots (top band and left), CPU socket (middle)
    for k in range(4):
        slot_v(262 + k * 8, 24, 66)
    slot_h(66, 204, 4, 150)
    slot_h(24, 124, 100, 60)
    socket(178, 40, 40)
    # socket fan-out: left to the resistors, right to the memory slots, up to the top slot
    bus((176, 48), [(-14, 0), (-10, 10), (-18, 0)], 5, (0, 4), 3, T_, 0, G_)
    bus((220, 50), [(12, 0), (8, -8), (14, 0)], 4, (0, 4), 3, T_, 0, G_)
    for k in range(4):
        resistor(104, 76 + k * 6)
    for k, x in enumerate((92, 136, 148)):
        cap(x, 84 + 4 * (k % 2))
    soic(62, 58, 4)
    soic(272, 96, 5, w=11)
    header(22, 50, 8, 2)
    header(4, 76, 2, 5)
    bus((40, 60), [(0, 10), (10, 10), (30, 0)], 3, (4, 0), 3, T_, 0, G_)
    bus((258, 100), [(-14, 0), (-8, 8)], 3, (0, 4), 3, T_, 0, G_)
    # fill the rest with generated tracks, yellow round pads
    sky_circuit(seed=23, tries=600, c=T_, pc=P_, block=(G_,), pr=1)


def usb(cx, cy, w, h):
    """Micro-USB socket, front view (user 2026-12-21, L 1-b): dark-grey shell (15) 3 px thick with a
    black outline, rounded top corners and chamfered bottom corners, black opening (1), and a grey
    tongue with a row of contacts (12) a little below the middle."""
    x0, y0 = cx - w // 2, cy - h // 2
    ch = h // 3                                    # chamfer height at the bottom

    def mask(ins):
        m = set()
        for y in range(y0 + ins, y0 + h - ins):
            cut = max(0, y - (y0 + h - 1 - ch))    # bottom corners: 45 degrees
            for x in range(x0 + ins + cut, x0 + w - ins - cut):
                m.add((x, y))
        for c in ((x0 + ins, y0 + ins), (x0 + w - 1 - ins, y0 + ins)):
            m.discard(c)                           # rounded top corners
        return m
    shape(mask(0), lambda x, y: 15)
    for (x, y) in mask(3):
        put(x, y, 1)
    ty = y0 + h // 2 + 1                           # tongue: 3 lines, contacts in the middle line
    tw = w // 2
    tx0 = cx - tw // 2
    for x in range(tx0, tx0 + tw):
        put(x, ty - 1, 15); put(x, ty + 1, 15)
        put(x, ty, 12 if (x - tx0) % 4 in (1, 2) and 0 < x - tx0 <= tw - 2 else 15)
    put(tx0, ty - 1, 1); put(tx0 + tw - 1, ty - 1, 1)   # round the tongue ends
    put(tx0, ty + 1, 1); put(tx0 + tw - 1, ty + 1, 1)


def usbc(cx, cy, w, h):
    """USB-C socket, front view (user 2026-12-21, L 1-b): stadium-shaped grey shell (15) with a
    black outline, 2 px thick, black opening (1) with a tongue carrying two rows of contacts (12)."""
    r = h / 2.0

    def inside(x, y, ins):
        # stadium: a rectangle with half circles at both ends, shrunk by ins
        ax0, ax1 = cx - w / 2.0 + r, cx + w / 2.0 - r
        px = min(max(x + 0.5, ax0), ax1)
        return (x + 0.5 - px) ** 2 + (y + 0.5 - cy) ** 2 <= (r - ins) ** 2
    m = {(x, y) for y in range(int(cy - r) - 1, int(cy + r) + 2)
         for x in range(int(cx - w / 2) - 1, int(cx + w / 2) + 2) if inside(x, y, 0)}
    shape(m, lambda x, y: 15)
    for (x, y) in m:
        if inside(x, y, 3):
            put(x, y, 1)
    n = int(w - h) // 3                           # contacts: 2 rows, 2 px wide, pitch 3
    x0 = cx - (n * 3 - 1) // 2
    for i in range(n):
        for yy in (int(cy) - 2, int(cy) + 1):
            put(x0 + i * 3, yy, 12); put(x0 + i * 3 + 1, yy, 12)


if PCB:
    if LEVEL == "c":
        sky_c()
    elif LB:
        sky_b()
    else:
        sky_circuit()
    for cx, cy, s, dbl, nt in [(40, 34, 1.0, False, "mid_top"), (150, 60, 0.8, True, "two_bottom"),
                               (232, 26, 1.1, False, "two_top"), (302, 80, 0.75, True, "mid_bottom")]:
        if LB and cx == 150:
            usb(150, 60, 40, 15)                   # L 1-b: this one is a micro-USB socket
        elif LB and cx == 302:
            usbc(302, 80, 40, 13)                  # L 1-b: this one is a USB-C socket
        elif LEVEL == "c":                         # L 1-c: 3 rows of small pins, x 232 round ends
            conn_c(cx, cy, s, cx == 232, nt)
        else:
            connector(cx, cy, s, dbl, nt)
elif LEVEL != "c":
    for cx, cy, s in [(40, 32, 1.0), (150, 58, 0.75), (232, 24, 1.1), (300, 76, 0.65)]:
        cloud(cx, cy, s)
else:                              # night: single star pixels (white, some light blue), no clouds
    srnd = random.Random(42)
    for _ in range(70):
        put(srnd.randrange(W), srnd.randrange(4, 110), 2 if srnd.random() < 0.7 else 3)


# ---- hills: rounded, outlined, highlight on the left, small grass marks
def hill(cx, hw, h):
    m = set()
    for x in range(cx - hw, cx + hw + 1):
        t = abs(x - cx) / hw
        top = int(round(GROUND - h * (1 - t ** 1.7)))
        for y in range(top, GROUND):
            m.add((x, y))

    def col(x, y):
        tops = [yy for (xx, yy) in m if xx == x]
        if x < cx and y - min(tops) < 4:
            return 6
        if (x * 7 + y * 3) % 23 == 0 and y < GROUND - 4:
            return 5
        return 4
    shape(m, col)


FONT35 = {"E": ["111", "100", "110", "100", "111"], "C": ["111", "100", "100", "100", "111"],
          "P": ["110", "101", "110", "100", "100"], "5": ["111", "100", "111", "001", "111"],
          "X": ["101", "101", "010", "101", "101"], "O": ["111", "101", "101", "101", "111"],
          "I": ["111", "010", "010", "010", "111"], "N": ["101", "111", "111", "101", "101"],
          "L": ["100", "100", "100", "100", "111"], "A": ["010", "101", "111", "101", "101"],
          "V": ["101", "101", "101", "101", "010"]}


def marking(cx, cy, text, c=6):
    """Tiny chip marking in a 3 x 5 pixel font, centred on (cx, cy)."""
    tw = len(text) * 4 - 1
    for i, ch in enumerate(text):
        for r, bits in enumerate(FONT35[ch]):
            for k in range(3):
                if bits[k] == "1":
                    put(cx - tw // 2 + i * 4 + k, cy - 2 + r, c)


def chip_body(x0, y0, x1, y1, sides="lr", dot="tl", wide=False, pin=(2, 4), jlead=None, dither=None,
              reach=3, inner=None, jout=2):
    """Green chip (PCB style): body 4, bevel 2 px light (6) top/left and dark (5) bottom/right,
    outline 1, slightly rounded corners, grey pins (15, shade 1) on the given sides (l, r, t, b):
    gull-wing pins 'reach' px long, pin = (width incl. shade, pitch); or J-lead contacts that wrap
    over the package edge (2 px out, 2 px over): jlead = (width incl. shade, pitch).
    wide=True: the PLCC of L 1-a (J-leads 7 / 11 and the dither in the whole body).
    dither: None, "body" or "inner". inner = (ix0, iy0, ix1, iy1): an inner square with a sunken
    3D edge (dark top/left, light bottom/right); with dither "inner" the dither is only inside it.
    Marking dot: tl/tr/bl/br = round, br_small = 2 x 2 at lower right."""
    if wide:
        jlead, dither = (7, 11), "body"
    def pins(pw, pp, o0, o1):
        """pw: width incl. shade; pp: pitch; the pin spans o0..o1 relative to the edge
        (negative = outside the body)."""
        n = (y1 - y0 - 6 + pp - pw) // pp
        ys0 = y0 + 3 if not jlead else y0 + (y1 - y0 + 1 - (n * pp - (pp - pw))) // 2
        yend = min(ys0 + n * pp, GROUND + 1) if jlead else min(y1 - pw, GROUND + 1)
        for y in range(ys0, yend, pp):            # J-leads: exactly n per side, like top / bottom
            if "l" in sides:
                rect(x0 + o0, y, x0 + o1, y + pw - 2, 15); rect(x0 + o0, y + pw - 1, x0 + o1, y + pw - 1, 1)
            if "r" in sides:
                rect(x1 - o1, y, x1 - o0, y + pw - 2, 15); rect(x1 - o1, y + pw - 1, x1 - o0, y + pw - 1, 1)
        n = (x1 - x0 - 6 + pp - pw) // pp          # top / bottom pins: centred on the body
        xs0 = x0 + (x1 - x0 + 1 - (n * pp - (pp - pw))) // 2
        for x in range(xs0, xs0 + n * pp, pp):
            if "t" in sides:
                rect(x, y0 + o0, x + pw - 2, y0 + o1, 15); rect(x + pw - 1, y0 + o0, x + pw - 1, y0 + o1, 1)
            if "b" in sides:
                rect(x, y1 - o1, x + pw - 2, y1 - o0, 15); rect(x + pw - 1, y1 - o1, x + pw - 1, y1 - o0, 1)
    if not jlead:
        pins(pin[0], pin[1], -reach, -1)           # gull-wing pins next to the body (width, pitch)
    m = {(x, y) for x in range(x0, x1 + 1) for y in range(y0, y1 + 1)}
    for c in ((x0, y0), (x1, y0), (x0, y1), (x1, y1)):
        m.discard(c)

    def col(x, y):
        if x - x0 <= 2 or y - y0 <= 2:
            return 5 if (x1 - x <= 2 or y1 - y <= 2) and (x - x0) + (y - y0) > (x1 - x) + (y1 - y) else 6
        if x1 - x <= 2 or y1 - y <= 2:
            return 5
        if inner:
            ix0, iy0, ix1, iy1 = inner
            if ix0 <= x <= ix1 and iy0 <= y <= iy1:
                if x == ix1 or y == iy1:
                    return 5                       # raised edge: dark bottom / right
                if x == ix0 or y == iy0:
                    return 6                       # light top / left
                if dither == "inner" and (x * 7 + y * 3) % 23 == 0:
                    return 5
                return 4
        if dither == "body" and min(x - x0, x1 - x, y - y0) >= 6 and (x * 7 + y * 3) % 23 == 0:
            return 5                               # dither, as on the old hills
        return 4
    shape(m, col)
    if jlead:
        pins(jlead[0], jlead[1], -jout, 1)         # J-leads: jout px outside, wrap 2 px over the edge
    if dot == "none":
        return
    if dot == "br_small":
        rect(x1 - 6, y1 - 6, x1 - 5, y1 - 5, 5)    # 2 x 2: a 3 x 3 cross reads as a plus sign
        return
    dx = x0 + 6 if dot[1] == "l" else x1 - 6
    dy = y0 + 6 if dot[0] == "t" else y1 - 6
    for y in range(dy - 2, dy + 3):
        for x in range(dx - 2, dx + 3):
            if (x - dx) ** 2 + (y - dy) ** 2 <= 5:
                put(x, y, 5)


def chip_hill(cx, hw, h, dot, wide, label):
    """PCB style hill: a chip half behind the horizon (its lower half is hidden by the road),
    pins on the top, left and right side, and a tiny marking in the middle of the visible part.
    The small one has fewer, thicker pins (3 wide incl. shade, pitch 6)."""
    chip_body(cx - hw, GROUND - h, cx + hw, GROUND + h, "lrt", dot, wide, (3, 6))
    marking(cx, GROUND - h // 2, label)


def chip_hill_b(cx, hw, h, dot, big, label):
    """L 1-b hills (user 2026-12-21): the small chip (left) with the J-lead contacts of the L 1-a
    big chip; the big chip (right) with more small gull-wing pins reaching 1 px further out, and an
    inner square with a sunken 3D edge, dithered only inside. Marking in the middle of the visible
    part (big: in the inner square)."""
    x0, y0, x1, y1 = cx - hw, GROUND - h, cx + hw, GROUND + h
    if LEVEL == "c":
        # L 1-c (user 2026-12-21): both chips without pins, an inner square (raised 3D edge,
        # dither inside) and a ring of 3 x 3 balls (pitch 5) around it: 3 rows on the big chip,
        # 2 on the small one; the pin-1 mark is a triangle in the corner
        rows = 3 if big else 2
        fx0, fx1, fy0, fy1 = x0 + 3, x1 - 3, y0 + 3, GROUND - 1
        s = min(fx1 - fx0, fy1 - fy0) - (36 if big else 30)
        ix0 = fx0 + (fx1 - fx0 - s) // 2
        iy0 = fy0 + (fy1 - fy0 - s) // 2
        chip_body(x0, y0, x1, y1, "", "none", dither="inner", inner=(ix0, iy0, ix0 + s, iy0 + s))
        tx, sx = (x0 + 5, 1) if dot[1] == "l" else (x1 - 5, -1)
        tb = (min(tx, tx + 7 * sx), max(tx, tx + 7 * sx))   # triangle box (x), y0+5 .. y0+12
        ys = list(range(y0 + 5, GROUND - 3, 5))
        xs = list(range(x0 + 5, x1 - 5, 5))
        for by in ys:
            for bx in xs:
                ring = by in ys[:rows] or by in ys[-rows:] or bx in xs[:rows] or bx in xs[-rows:]
                if not ring or (bx <= tb[1] and bx + 2 >= tb[0] and by <= y0 + 12):
                    continue                       # the pin-1 corner holds the triangle
                put(bx + 1, by, 15)                # round-ish ball, shade lower right
                put(bx, by + 1, 15); put(bx + 1, by + 1, 15); put(bx + 2, by + 1, 5)
                put(bx + 1, by + 2, 5)
        for j in range(7):
            for i in range(7 - j):
                put(tx + sx * i, y0 + 5 + j, 5)
        marking(ix0 + s // 2, iy0 + s // 2, label)
    elif big:
        # inner square: centred on the flat face that shows (inside the 3 px bevel on the left,
        # top and right; the bottom is behind the horizon), 18 px in from it
        fx0, fx1, fy0, fy1 = x0 + 3, x1 - 3, y0 + 3, GROUND - 1
        s = min(fx1 - fx0, fy1 - fy0) - 36        # s + 1 pixels wide and high
        ix0 = fx0 + (fx1 - fx0 - s) // 2
        iy0 = fy0 + (fy1 - fy0 - s) // 2
        chip_body(x0, y0, x1, y1, "lrt", dot, pin=(2, 4), reach=4, dither="inner",
                  inner=(ix0, iy0, ix0 + s, iy0 + s))
        marking(ix0 + s // 2, iy0 + s // 2, label)
    else:
        chip_body(x0, y0, x1, y1, "lrt", dot, jlead=(7, 11))
        marking(cx, (y0 + GROUND) // 2, label)


# PCB hills: narrower and higher than the round hills; the large one has wide contacts
for (hc, hw, hh), hdot, phw, ph, wide, lbl in zip(HILLS, ("tl", "tr", "bl"), (34, 22, 30), (52, 36, 40),
                                                   (True, False, False), ("ECP5", "XO", "")):
    if PCB and LB:
        # L 1-b: big and small chip swapped, both 20 px higher above the horizon
        big = hc != HILLS[0][0]
        # both square above the horizon: big 77 x 77 (10 % bigger), small 57 x 57 (wider)
        sm = (32, 65) if LEVEL == "c" else (28, 57)   # L 1-c: small chip a bit bigger
        chip_hill_b(hc, 38 if big else sm[0], 77 if big else sm[1], "tr" if big else "tl", big,
                    ("LAV" if big else "XO5") if LEVEL == "c" else ("CNX" if big else "ICE"))
    elif PCB:
        chip_hill(hc, phw, ph, hdot, wide, lbl)
    else:
        hill(hc, hw, hh)


# ---- trees: outlined trunk and round crown (light top left, shade bottom right)
def tree(cx, h, r):
    trunk = {(x, y) for x in range(cx - 3, cx + 3) for y in range(GROUND - h, GROUND)}
    shape(trunk, lambda x, y: 9)
    cy = GROUND - h - r + 4
    m = circles([(cx, cy, r), (cx - r * 0.6, cy + r * 0.45, r * 0.7), (cx + r * 0.6, cy + r * 0.45, r * 0.7)])

    def col(x, y):
        d = (x - cx) + (y - cy)
        return 6 if d < -r * 0.8 else 5 if d > r * 0.7 else 4
    shape(m, col)


def chip_tree(cx, h, r, rw=6, dot_br=False):
    """PCB style tree: a brown ribbon cable as stem (ridges in 11, outline 1) and an almost square
    green chip as crown: body 4, bevel light (6) top/left and dark (5) bottom/right, outline 1,
    grey pins (15) on the left and right side, and a round pin-1 dot (5) in the top-left corner."""
    cy = GROUND - h - r + 4
    hw, hh = r, r - 1                              # half width / half height of the chip
    x0, x1, y0, y1 = cx - hw, cx + hw, cy - hh, cy + hh
    rl = cx - rw // 2                              # ribbon cable, rw wide
    for y in range(y1, GROUND):
        for x in range(rl, rl + rw):
            put(x, y, 1 if x in (rl, rl + rw - 1) else (11 if (x - cx) % 2 else
                                                         15 if LEVEL == "c" else 9))
    if LB:                                         # L 1-b: square, small J-leads (3 / pitch 4),
        y0 = y1 - 2 * hw                           # the same number on all four sides
        chip_body(x0, y0, x1, y1, "lrtb", "br_small" if dot_br else "tl", jlead=(3, 4), jout=1)
    else:
        chip_body(x0, y0, x1, y1, "lr", "br_small" if dot_br else "tl")


TREES = [(150, 22, 14), (262, 16, 11), (118, 12, 9)]
if PCB and LB:                                     # L 1-b: middle and right tree chip further
    TREES = [(140, 22, 14), (272, 16, 11), (112, 12, 9)]   # away from the big chip
    if LEVEL == "c":                               # L 1-c: biggest to the right, swapped
        TREES = [(278, 22, 14), (140, 16, 11), (112, 12, 9)]   # then a bit to the right
for k, args in enumerate(TREES):
    if PCB:
        chip_tree(*args, rw=10 if k == 0 else 6,   # the big one: wider ribbon
                  dot_br=k == 1)                   # the right one: small dot lower right
    else:
        tree(*args)


# ---- bushes: row of bumps on the ground, darker arcs inside
def bush(cx, n, r):
    cs = [(cx + (i - (n - 1) / 2) * r * 1.5, GROUND - r * 0.55, r) for i in range(n)]
    m = circles(cs, ymax=GROUND - 1)

    def col(x, y):
        for bx, by, br in cs:
            d2 = (x - bx) ** 2 + (y - by) ** 2
            if (br * 0.45) ** 2 <= d2 <= (br * 0.62) ** 2 and y < by - 1 and x > bx:
                return 8
        return 7
    shape(m, col)


def elco(cx, w, h, bh=3):
    """PCB style bush: SMD electrolytic capacitor, side view. Light-green can (7) with round
    shading (8 at both sides, white highlight stripe 2, polarity band 5 on the right), outline 1,
    rounded top corners, the rolled pinch near the bottom, on a black base plate with grey leads."""
    x0, x1 = cx - w // 2, cx - w // 2 + w - 1
    # last can line, above the base plate (bh high); with bh = 1 the can's own bottom outline
    # is the 1-pixel black line
    yb = GROUND - 1 - bh if bh > 1 else GROUND - 1
    yt = yb - h + 1
    yp = yb - 2                                    # pinch line
    bx = 1 if bh >= 3 else 0                       # the low base plate is not wider than the can
    rect(x0 - bx, GROUND - bh, x1 + bx, GROUND - 1, 1)   # base plate
    lh = min(2, bh)                                # leads, against the base plate, not higher
    rect(x0 - bx - 2, GROUND - lh, x0 - bx - 1, GROUND - 1, 15)
    rect(x1 + bx + 1, GROUND - lh, x1 + bx + 2, GROUND - 1, 15)
    m = {(x, y) for x in range(x0, x1 + 1) for y in range(yt, yb + 1)}
    for c in ((x0, yt), (x1, yt), (x0, yp), (x1, yp)):
        m.discard(c)                               # round top corners, pinch

    # L 1-c: the can uses the road greens (12 / 10), so 7 and 8 are free for the sky print
    e7, e8 = (6, 4) if LEVEL == "c" else (7, 8)    # L 1-c: blue can (user 2026-12-21)

    def col(x, y):
        if y == yp or y == yp + 1 and x in (x0 + 1, x1 - 1):
            return e8                              # the pinch groove
        t = (x - x0) / (w - 1)
        if t < 0.18 or t > 0.86:
            return e8
        if 0.26 <= t < 0.26 + 1.5 / w:
            return 2                               # highlight
        if 0.62 <= t:
            return 5                               # polarity band
        return e7
    shape(m, col)


if PCB and LEVEL == "c":                           # L 1-c: the big elco in front of the big chip's
    elco(24, 14, 17)                               # left part; the right ones more to the right
    elco(90, 10, 11, bh=1)
    elco(180, 16, 14)
    elco(308, 11, 10, bh=1)
elif PCB and LB:                                   # L 1-b: elcos in other places (user 2026-12-21)
    elco(24, 14, 17)                               # in front of the small chip's left edge
    elco(90, 10, 11, bh=1)
    elco(236, 16, 14)                              # in front of the big chip's right side
    elco(300, 11, 10, bh=1)
elif PCB:
    elco(88, 14, 17); elco(137, 10, 11, bh=1)      # instead of the 3-bump bush: one in front of
                                                   # the large chip's right edge, one by the small chip
    elco(315, 16, 14)
    elco(195, 11, 10, bh=1)                        # the two smallest: base plate only a 1-pixel line
else:
    bush(110, 3, 9)
    bush(315, 2, 8)
    bush(195, 1, 7)

# ---- flowers at the foot of the hills and bushes
rnd = random.Random(7)
LED = ["..RRR..",                                  # PCB style: small red LEDs instead of flowers
       ".RWRRR.",                                  # R red 13, W highlight 2, D flat side 1
       ".RWRRR.",                                  # G grey leads 15
       ".RRRRR.",
       "RRRRRRD",
       "..G.G..",
       "..G.G..",
       "..G.G.."]
LED_X = iter([14, 240, 251, 290] if not LB else [10, 100, 152, 258])   # free spots
LED_RED = {"b": 12, "c": 3}.get(LEVEL, 13)         # L 1-c: blue LEDs (light blue 3)
              # L 1-b: orange LEDs; its CLUT has no free entry,
                                                   # 12 (A05C32, road tracks) is the nearest orange
if PCB:
    # SMD ceramic capacitors (side view) instead of two LEDs: tan body 10 with a light top line
    # 12 and a dark bottom line 11, grey metal end caps 15 with a white top line, outline 1
    for sx in ((166, 274) if not LB else (125, 292) if LEVEL == "c" else (125, 284)):
        x0, x1, y0, y1 = sx - 7, sx + 6, GROUND - 8, GROUND - 1
        for y in range(y0, y1 + 1):
            for x in range(x0, x1 + 1):
                edge = y in (y0, y1) or x in (x0, x1)
                cap = x <= x0 + 3 or x >= x1 - 3
                put(x, y, 1 if edge else (2 if y == y0 + 1 else 15) if cap else
                    (12 if y == y0 + 1 else 11 if y == y1 - 1 else 10))
        put(x0, y0, 0); put(x1, y0, 0)             # round corners on the sky
for _ in range(14 if not PCB else 4):
    x = rnd.randrange(W) if not PCB else next(LED_X)
    if PCB:
        box = [img[GROUND - 1 - j][(x + i) % W] for j in range(len(LED) + 1) for i in range(-3, 4)]
        if all(c in ((0, TRC) if LEVEL != "c" else (0, 7, 8, 9)) for c in box):
            for j, row in enumerate(LED):
                for i, ch in enumerate(row):
                    if ch != ".":
                        put(x + i - 3, GROUND - len(LED) + j, {"R": LED_RED, "W": 2, "D": 1, "G": 15}[ch])
        continue
    if img[GROUND - 1][x] in (0,):
        c = rnd.choice((13, 14))
        if PCB and c == 14:                        # 14 is the sky-trace blue in the PCB style
            c = 2
        put(x, GROUND - 3, c); put(x - 1, GROUND - 3, c); put(x + 1, GROUND - 3, c); put(x, GROUND - 4, c)
        put(x, GROUND - 2, 5); put(x, GROUND - 1, 5)

# ---- ground: light edge, then two rows of outlined stones (16 px tiles, second row shifted)
for x in range(W):
    put(x, GROUND, 11)
    put(x, GROUND + 1, 12)
if PCB:
    # brown PCB: base 10, light tracks (12) with round ends (hole 11); mostly thin, some thick
    rect(0, GROUND + 2, W - 1, H - 1, 10)
    G = GROUND
    THIN = [((4, G + 6), [(30, 0), (8, 8), (36, 0)], 3),
            ((96, G + 24), [(22, 0), (10, -10), (34, 0)], 3),
            ((168, G + 8), [(18, 0), (6, 6), (30, 0), (6, -6), (20, 0)], 2),
            ((262, G + 14), [(16, 0), (8, 8), (30, 0)], 3),
            ((236, G + 6), [(24, 0)], 1),
            ((140, G + 27), [(14, 0), (4, -4), (10, 0)], 1),
            ((4, G + 28), [(26, 0)], 1),
            ((150, G + 16), [(10, 0), (6, 6), (20, 0)], 1),
            ((182, G + 26), [(24, 0)], 1),
            ((118, G + 6), [(18, 0)], 1),
            ((296, G + 6), [(14, 0)], 1)]
    for st, steps, n in THIN:
        bundle(st, steps, n, 4, 12, 11)
    THICK = [((70, G + 8), [(16, 0), (6, 6), (18, 0)], 1),
             ((214, G + 26), [(20, 0), (5, -5), (18, 0)], 1)]
    for st, steps, n in THICK:
        bundle(st, steps, n, 6, 12, 11, wide=True, r=3)
    # fill all the space left with thin generated tracks (same generator as the sky)
    sky_circuit(seed=5, tries=20000, ymin=GROUND + 4, ymax=H - 2, c=12, hole=11, pr=1)
    rows = []                                      # no stones
else:
    rows = [(GROUND + 2, 15, 0), (GROUND + 17, H - GROUND - 17, 8)]
for ry, rh, shift in rows:
    for i in range(W // 16):
        x0 = i * 16 + shift
        w = 16
        # stones: one big stone, or two smaller ones, chosen per tile (20 tiles per line)
        parts = [(0, w)] if (i * 5 + ry) % 3 else [(0, 7), (7, 9)]
        for px, pw in parts:
            m = {(x, y) for x in range(x0 + px, x0 + px + pw) for y in range(ry, ry + rh)}
            # round the corners
            for cx, cy in ((x0 + px, ry), (x0 + px + pw - 1, ry), (x0 + px, ry + rh - 1), (x0 + px + pw - 1, ry + rh - 1)):
                m.discard((cx, cy))

            def col(x, y, px=px, pw=pw):
                if y == ry + 1 or x == x0 + px + 1:
                    return 12                       # light top / left edge of the stone
                hsh = ((x % W) * 2654435761 + y * 40503 + 977) & 0xFFFF   # scattered, period W
                if hsh % 41 == 0:
                    return 15                       # small grey grain
                if hsh % 37 == 0:
                    return 11
                return 10
            shape(m, col, outline=11)

# ---- output
hdr, pv, seam = sys.argv[1], sys.argv[2], sys.argv[3]
NM = "world" if LEVEL == "a" else "world_" + LEVEL
with open(hdr, "w", newline="\n") as f:
    f.write("/* %s.h - generated by mkworld.py (v2, level %s): background, 320 x 200 x 4 bit.\n" % (NM, LEVEL))
    f.write(" * Seamless left-right (period 320), for horizontal scrolling. Colours for CLUT0. */\n")
    f.write("#ifndef %s_H_\n#define %s_H_\n" % (NM.upper(), NM.upper()))
    f.write("static const uint32_t %s_clut[16] = {\n    " % NM +
            ", ".join("0x%06X" % c for c in PAL) + " };\n")
    f.write("static const uint8_t %s_bm[%d] = {\n" % (NM, W * H // 2))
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


def jumps(xa, xb):
    return sum(img[y][xa] != img[y][xb] for y in range(H))


print("colour changes across the seam (x 319 -> 0): %d of %d lines; average inside: %.1f"
      % (jumps(W - 1, 0), H, sum(jumps(x, x + 1) for x in range(W - 1)) / (W - 1)))

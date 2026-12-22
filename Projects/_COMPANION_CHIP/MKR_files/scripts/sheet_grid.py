"""Recover the pixel grid of a resampled sprite sheet (about 3.62 image pixels per sprite pixel).
Usage: python sheet_grid.py <sheet.png> <out_grid.png> <preview.png>
out_grid.png: the sheet at 1 pixel per sprite pixel (RGBA, alpha 0 = transparent)."""
import sys
from PIL import Image

S = 3.62
im = Image.open(sys.argv[1]).convert("RGBA")
W, H = im.size
px = im.load()
bg = Image.new("RGBA", im.size, (106, 155, 244, 255))
bg.alpha_composite(im)
p = bg.convert("RGB").load()


def d(a, b):
    return sum(abs(a[i] - b[i]) for i in range(3))


ex = [sum(d(p[x, y], p[x - 1, y]) for y in range(H)) for x in range(1, W)]   # ex[i]: edge between i and i+1
ey = [sum(d(p[x, y], p[x, y - 1]) for x in range(W)) for y in range(1, H)]


def fit(e, lo, hi):
    best = None
    for ph10 in range(0, int(S * 10)):
        ph = ph10 / 10
        tot = n = 0
        k = 0
        while lo + ph + k * S < hi:
            i = int(round(lo + ph + k * S))
            if i < len(e):
                tot += e[i]; n += 1
            k += 1
        if n and (best is None or tot / n > best[0]):
            best = (tot / n, ph)
    return best[1]


phy = fit(ey, 0, H - 1)
# figure runs in the image
cover = [sum(px[x, y][3] >= 128 for y in range(H)) for x in range(W)]
runs, x = [], 0
while x < W:
    if cover[x]:
        s = x
        while x < W and cover[x]:
            x += 1
        runs.append((s, x - 1))
    else:
        x += 1


def cell(cx, cy):
    """median-ish sample of the inner part of a cell"""
    xs = [int(cx + dx) for dx in (-0.8, 0, 0.8)]
    ys = [int(cy + dy) for dy in (-0.8, 0, 0.8)]
    smp = [px[min(max(a, 0), W - 1), min(max(b, 0), H - 1)] for a in xs for b in ys]
    op = [s for s in smp if s[3] >= 128]
    if len(op) < 5:
        return (0, 0, 0, 0)
    c = px[min(max(int(cx), 0), W - 1), min(max(int(cy), 0), H - 1)]
    if c[3] < 128:
        c = op[len(op) // 2]
    return c


rows = int((H - (phy + 1)) / S + 1.5)
y0 = phy + 1 - S                      # top boundary of row 0
cols_out = []
for a, b in runs:
    phx = fit(ex, a - 2, b + 2)
    # boundaries at a-2+phx+1 + k*S; first cell starting at or before a
    x0 = a - 2 + phx + 1
    while x0 > a:
        x0 -= S
    k = 0
    while x0 + k * S <= b:
        cx = x0 + (k + 0.5) * S
        cols_out.append([cell(cx, y0 + (r + 0.5) * S) for r in range(rows)])
        k += 1
    cols_out.append([(0, 0, 0, 0)] * rows)      # gap between runs
g = Image.new("RGBA", (len(cols_out), rows))
for x, col in enumerate(cols_out):
    for y, c in enumerate(col):
        g.putpixel((x, y), c)
g.save(sys.argv[2])
Z = 6
pv = Image.new("RGBA", (g.width * Z, g.height * Z), (106, 155, 244, 255))
pv.alpha_composite(g.resize((g.width * Z, g.height * Z), Image.NEAREST))
pv.save(sys.argv[3])
print("grid", g.size, "phase y", phy, "runs", len(runs))

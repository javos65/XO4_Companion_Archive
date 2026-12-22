"""clut_overview.py - one picture of the four colour tables (CLUT0-3) of RAMio_Game and every graphic
element that uses each table, drawn from the sketch's own headers (so it always shows what the
sketch loads). Each table row: the 16 entries (index, RGB, which elements use the entry), then the
elements drawn with that table.

Usage: python clut_overview.py <RAMio_Game folder> <overview.png>
"""
import os
import re
import sys

from PIL import Image, ImageDraw, ImageFont

D = sys.argv[1]


def src(name):
    return open(os.path.join(D, name)).read()


def array(text, name, fmt):
    m = re.search(re.escape(name) + r"\[[^=]*=\s*\{(.*?)\n?\};", text, re.S)
    if not m:
        sys.exit("array %s not found" % name)
    body = re.sub(r"/\*.*?\*/|//[^\n]*", "", m.group(1), flags=re.S)   # no comments (font: /* 0x41 */)
    return [int(v, 16) for v in re.findall(r"0x([0-9A-Fa-f]{%s})\b" % fmt, body)]


def sprites(text, name):
    v = array(text, name, "2")
    out = []
    for k in range(len(v) // 252):
        b = v[k * 252:(k + 1) * 252]
        out.append([[(b[y * 12 + x // 2] >> 4) if x % 2 == 0 else (b[y * 12 + x // 2] & 15) for x in range(24)]
                    for y in range(21)])
    return out


enemy, ramio, plant, goomba, world = src("spr_enemy.h"), src("spr_ramio.h"), src("spr_plant.h"), src("spr_goomba.h"), src("world.h")
clut = [array(world, "world_clut", "6"), array(goomba, "goomba_clut0", "6"),
        array(ramio, "spr_clut", "6"), array(enemy, "enemy_clut", "6")]
font = array(src("font_c64.h"), "font_c64", "2")
wbm = array(world, "world_bm", "2")

S = {
    "RAMio": sprites(ramio, "spr_data"),
    "Birdo": sprites(enemy, "bird_data"),
    "black Birdo": sprites(src("spr_blackbird.h"), "blackbird_data"),
    "Bullet Bill": sprites(enemy, "bill_data"),
    "explosion, flat turtle": sprites(enemy, "fx_data"),
    "piranha plant": sprites(plant, "plant_data"),
    "Goomba": sprites(goomba, "goomba_data"),
    "blocks": sprites(src("spr_block.h"), "block_data"),
}

# text cells: (character pixels, text colour index, cell background index) in CLUT1
TEXT = [("100%", 15, 11), ("SCORE 300", 15, 11), (" GAME OVER ", 6, 1)]

# rows: table, title, elements (name, slot note)
ROWS = [
    (0, "CLUT0  background graphics + obstacle blocks  (world_clut)",
     [("world", "bitmap 320x200"), ("blocks", "sprites 5-7")]),
    (1, "CLUT1  text + border + piranha plant + Goomba  (goomba_clut0 = plant_clut0 + Goomba blues)",
     [("text", "overlay, fixed"), ("border", "black"), ("piranha plant", "sprite 3"), ("Goomba", "sprite 2")]),
    (2, "CLUT2  RAMio  (spr_clut)",
     [("RAMio", "sprite 0, 16 poses")]),
    (3, "CLUT3  Birdo + black Birdo + Bullet Bill + effects  (enemy_clut)",
     [("Birdo", "sprite 1"), ("black Birdo", "sprite 4"), ("Bullet Bill", "sprite 2"), ("explosion, flat turtle", "sprite 2")]),
]

# which entries each element uses
use = {t: {i: [] for i in range(16)} for t in range(4)}
for t, _, els in ROWS:
    for name, _ in els:
        idx = set()
        if name == "text":
            idx = {c for _, fg, bg in TEXT for c in (fg, bg)} | {0}
        elif name == "border":
            idx = {0}
        elif name == "world":
            idx = {b >> 4 for b in wbm} | {b & 15 for b in wbm}
        else:
            idx = {c for s in S[name] for row in s for c in row if c}
        short = {"explosion, flat turtle": "fx", "piranha plant": "plant", "black Birdo": "blackBirdo",
                 "Bullet Bill": "Bill"}.get(name, name)
        for i in idx:
            use[t][i].append(short)

Z = 3                                              # sprite / text zoom
F = ImageFont.load_default()
W = 1500
rows_h = []
for t, _, els in ROWS:
    h = 26 + 74
    if t == 1:                                     # text + plant + Goomba
        h += 3 * 8 * Z + 40 + 21 * Z + 30
    elif t == 0:                                   # world + blocks
        h += 100 + 21 * Z + 40
    else:
        n = sum(len(S[n]) for n, _ in els)
        per_line = (W - 20) // (24 * Z + 6)
        h += ((n + per_line - 1) // per_line) * (21 * Z + 22) + 30
    rows_h.append(h)
img = Image.new("RGB", (W, sum(rows_h) + 40), (32, 32, 32))
dr = ImageDraw.Draw(img)
dr.text((10, 10), "RAMio_Game - colour tables and the graphic elements that use them (index 0 = transparent in sprites)",
        fill=(255, 255, 255), font=F)


def rgb(c):
    return (c >> 16, c >> 8 & 255, c & 255)


def draw_sprite(s, table, x0, y0):
    dr.rectangle([x0 - 1, y0 - 1, x0 + 24 * Z, y0 + 21 * Z], outline=(90, 90, 90))
    for y in range(21):
        for x in range(24):
            if s[y][x]:
                dr.rectangle([x0 + x * Z, y0 + y * Z, x0 + x * Z + Z - 1, y0 + y * Z + Z - 1], fill=rgb(clut[table][s[y][x]]))


def draw_text(txt, fg, bg, x0, y0):
    for k, ch in enumerate(txt):
        sc = ord(ch) & 0x7F                                     # the VIC font is indexed by ASCII
        g = font[sc * 8:(sc + 1) * 8]
        for y in range(8):
            for x in range(8):
                on = g[y] >> (7 - x) & 1
                c = clut[1][fg if on else bg]               # text: CLUT1
                dr.rectangle([x0 + (k * 8 + x) * Z, y0 + y * Z, x0 + (k * 8 + x) * Z + Z - 1, y0 + y * Z + Z - 1], fill=rgb(c))


y = 34
for (t, title, els), h in zip(ROWS, rows_h):
    dr.rectangle([4, y, W - 5, y + h - 8], outline=(120, 120, 120))
    dr.text((12, y + 6), title, fill=(255, 255, 160), font=F)
    sy = y + 24
    for i in range(16):
        x0 = 12 + i * 92
        dr.rectangle([x0, sy, x0 + 86, sy + 30], fill=rgb(clut[t][i]), outline=(200, 200, 200))
        lum = (clut[t][i] >> 16) * 3 + (clut[t][i] >> 8 & 255) * 6 + (clut[t][i] & 255)
        dr.text((x0 + 3, sy + 3), "%d  %06X" % (i, clut[t][i]), fill=(0, 0, 0) if lum > 1000 else (255, 255, 255), font=F)
        users = use[t][i] or ["free"]
        dr.text((x0, sy + 33), ",".join(users)[:15], fill=(200, 200, 200), font=F)
        if len(",".join(users)) > 15:
            dr.text((x0, sy + 45), ",".join(users)[15:30], fill=(200, 200, 200), font=F)
    ey = sy + 66
    ex = 12
    for name, note in els:
        if name == "text":
            dr.text((ex, ey), "text (overlay, fixed): status row light grey on black, GAME OVER blue on white", fill=(255, 255, 255), font=F)
            for k, (txt, fg, bg) in enumerate(TEXT):
                draw_text(txt, fg, bg, ex + [0, 120, 420][k], ey + 16)
            ey += 8 * Z + 30
            continue
        if name == "border":
            continue
        if name == "world":
            thumb = Image.new("RGB", (320, 200))
            for yy in range(200):
                for xx in range(320):
                    b = wbm[yy * 160 + xx // 2]
                    thumb.putpixel((xx, yy), rgb(clut[0][(b >> 4) if xx % 2 == 0 else (b & 15)]))
            thumb = thumb.resize((160, 100))
            dr.text((ex, ey), "world bitmap (shown at 1/2)", fill=(255, 255, 255), font=F)
            img.paste(thumb, (ex, ey + 14))
            ex += 190
            continue
        dr.text((ex, ey), "%s - %s" % (name, note), fill=(255, 255, 255), font=F)
        for s in S[name]:
            if ex + 24 * Z > W - 10:
                ex = 12; ey += 21 * Z + 22
                dr.text((ex, ey), "%s (cont.)" % name, fill=(255, 255, 255), font=F)
            draw_sprite(s, t, ex, ey + 14)
            ex += 24 * Z + 6
        ex += 14
    y += h
img.save(sys.argv[2])
for t in range(4):
    print("CLUT%d:" % t, " ".join("%d=%s" % (i, "/".join(use[t][i]) or "free") for i in range(16)))

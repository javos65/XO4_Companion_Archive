"""sheet_patch_sit.py - RAMio set 2: give the sitting figure (4) the face of figure 1 (user, 2026-12-22).
Works on the grid image from sheet_grid.py (1 pixel per sprite pixel); run before mkspr6.py.
The head of figure 1 (rows 0-HEAD_Y1) replaces the head of figure 4, moved by (DX, DY); the hands of
figure 4 (HANDS boxes) stay in front of it.
Usage: python sheet_patch_sit.py <grid.png> <patched_grid.png> [DX DY]"""
import sys
from PIL import Image

F1_X0, F1_X1 = 0, 14          # figure 1 columns in the grid
F4_X0, F4_X1 = 52, 68         # figure 4 columns in the grid
HEAD_Y1 = 10                  # last head row of figure 1 (the shirt starts at row 11)
CLEAR_Y1 = 12                 # figure 4: head rows 0-12 are removed (the shirt starts at row 13)
DX = int(sys.argv[3]) if len(sys.argv) > 3 else 1
DY = int(sys.argv[4]) if len(sys.argv) > 4 else 2
HANDS = [(0, 4, 3, 9), (11, 4, 16, 9)]   # figure 4 local boxes x0, y0, x1, y1 (inclusive)

g = Image.open(sys.argv[1]).convert("RGBA")
px = g.load()
T = (0, 0, 0, 0)
inhand = lambda x, y: any(a <= x <= c and b <= y <= d for a, b, c, d in HANDS)
hands = {(x, y): px[F4_X0 + x, y] for x in range(F4_X1 - F4_X0 + 1) for y in range(CLEAR_Y1 + 1)
         if inhand(x, y) and px[F4_X0 + x, y][3] >= 128}
for x in range(F4_X1 - F4_X0 + 1):
    for y in range(CLEAR_Y1 + 1):
        px[F4_X0 + x, y] = T
for x in range(F1_X1 - F1_X0 + 1):
    for y in range(HEAD_Y1 + 1):
        p = px[F1_X0 + x, y]
        tx, ty = x + DX, y + DY
        if p[3] >= 128 and 0 <= tx <= F4_X1 - F4_X0 and ty <= CLEAR_Y1:
            px[F4_X0 + tx, ty] = p
for (x, y), p in hands.items():
    px[F4_X0 + x, y] = p
g.save(sys.argv[2])
print("figure 4 head replaced by figure 1 head, offset", DX, DY)

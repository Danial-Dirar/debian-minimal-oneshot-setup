#!/usr/bin/env python3
"""Build homebox/homebox-18x36.psf.gz, the dashboard's console font.

Letters are rasterised from DejaVu Sans Mono Bold (free licence). Block, box-drawing and braille
characters are drawn to the exact cell, so bars, borders and btop graphs join without gaps.
Needs Pillow. Usage: python3 assets/mkfont.py [path/to/DejaVuSansMono-Bold.ttf]
"""
import gzip, pathlib, struct, sys
from PIL import Image, ImageDraw, ImageFont

W, H = 18, 36
TTF = sys.argv[1] if len(sys.argv) > 1 else "/usr/share/fonts/TTF/DejaVuSansMono-Bold.ttf"
font = ImageFont.truetype(TTF, 29)
glyphs = {}


def blank():
    im = Image.new("1", (W, H))
    return im, ImageDraw.Draw(im)


def rect(*boxes):
    im, d = blank()
    for x0, y0, x1, y1 in boxes:
        if x1 > x0 and y1 > y0:
            d.rectangle((x0, y0, x1 - 1, y1 - 1), fill=1)
    return im


def letter(ch):
    im = Image.new("L", (W, H))
    ImageDraw.Draw(im).text((W / 2, 28), ch, font=font, fill=255, anchor="ms")
    return im.point(lambda v: 255 if v > 110 else 0).convert("1")


for c in [*range(0x20, 0x7F), *map(ord, "°·×±«»µ§¿é–—…•→←↑↓↲↵▲▼▶◀●○■□◆⁰¹²³⁴⁵⁶⁷⁸⁹✓✗")]:
    glyphs[c] = letter(chr(c))

# Lines: (up, down, left, right), 3 px thick.
cx0, cx1, cy0, cy1 = 8, 11, 17, 20
for ch, (u, d, l, r) in {"─": (0, 0, 1, 1), "│": (1, 1, 0, 0), "┌": (0, 1, 0, 1), "┐": (0, 1, 1, 0), "└": (1, 0, 0, 1),
                         "┘": (1, 0, 1, 0), "├": (1, 1, 0, 1), "┤": (1, 1, 1, 0), "┬": (0, 1, 1, 1), "┴": (1, 0, 1, 1),
                         "┼": (1, 1, 1, 1)}.items():
    glyphs[ord(ch)] = rect((cx0, 0, cx1, cy1) if u else (0,) * 4, (cx0, cy0, cx1, H) if d else (0,) * 4,
                           (0, cy0, cx1, cy1) if l else (0,) * 4, (cx0, cy0, W, cy1) if r else (0,) * 4)
R = 7
for ch, sx, sy in (("╭", 1, 1), ("╮", -1, 1), ("╰", 1, -1), ("╯", -1, -1)):
    im, d = blank()
    for x in range(W):
        for y in range(H):
            dx, dy = (x - 9) * sx, (y - 18) * sy          # distance from the cell centre, towards the open sides
            if dx <= R and dy <= R:
                on = abs(((dx - R) ** 2 + (dy - R) ** 2) ** .5 - R) < 1.6
            else:
                on = (dy > R and abs(dx) <= 1) or (dx > R and abs(dy) <= 1)
            if on:
                d.point((x, y), 1)
    glyphs[ord(ch)] = im

# Blocks: eighths, halves, shades, quadrants.
for i in range(1, 9):
    glyphs[0x2580 + i] = rect((0, H - round(H * i / 8), W, H))
    glyphs[0x2590 - i] = rect((0, 0, round(W * i / 8), H))
glyphs[0x2580] = rect((0, 0, W, H // 2))
glyphs[0x2590] = rect((W // 2, 0, W, H))
for c, test in ((0x2591, lambda x, y: x % 4 == 0 and (y + x // 2) % 4 == 0), (0x2592, lambda x, y: (x // 2 + y // 2) % 2 == 0),
                (0x2593, lambda x, y: not (x % 4 == 0 and (y + x // 2) % 4 == 0))):
    im, d = blank()
    d.point([(x, y) for x in range(W) for y in range(H) if test(x, y)], 1)
    glyphs[c] = im
Q = {1: (0, 0, 9, 18), 2: (9, 0, 18, 18), 4: (0, 18, 9, 36), 8: (9, 18, 18, 36)}
for c, bits in zip(range(0x2596, 0x25A0), (4, 8, 1, 13, 9, 7, 11, 2, 6, 14)):
    glyphs[c] = rect(*[b for k, b in Q.items() if bits & k])

# Braille: 2 x 4 dots, as btop uses them for graphs.
DOTS = {0: (0, 0), 1: (0, 1), 2: (0, 2), 3: (1, 0), 4: (1, 1), 5: (1, 2), 6: (0, 3), 7: (1, 3)}
for n in range(256):
    glyphs[0x2800 + n] = rect(*[(2 + 9 * x, 2 + 9 * y, 7 + 9 * x, 7 + 9 * y) for b, (x, y) in DOTS.items() if n >> b & 1])

# Private use: meter bars, 1/8 to 8/8 wide, with space above and below so stacked meters stay apart.
for i in range(1, 9):
    glyphs[0xE000 + i] = rect((0, 8, round(W * i / 8), 29))

assert len(glyphs) <= 512, len(glyphs)
# ASCII keeps its own index: the kernel clears the screen with glyph 32.
order = {c: c for c in glyphs if c < 0x80}
free = iter(i for i in range(512) if i not in order.values())
for c in glyphs:
    order.setdefault(c, None)
    if order[c] is None:
        order[c] = next(free)
slot = {i: c for c, i in order.items()}
row = (W + 7) // 8
data, table = b"", b""
for i in range(512):
    im = glyphs[slot[i]] if i in slot else blank()[0]
    data += im.tobytes()
    table += (chr(slot[i]).encode() if i in slot else b"") + b"\xff"
out = pathlib.Path(__file__).parent.parent / "homebox/homebox-18x36.psf.gz"
out.write_bytes(gzip.compress(struct.pack("<8I", 0x864AB572, 0, 32, 1, 512, row * H, H, W) + data + table, 9, mtime=0))
print(out, len(glyphs), "glyphs")

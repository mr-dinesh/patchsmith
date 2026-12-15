#!/usr/bin/env python3
"""Draw PatchSmith icon candidates with PIL and write PNG previews + multi-size .ico.

Usage:  python3 make_icon.py          -> writes patchsmith-a.ico/png, patchsmith-b.ico/png here
"""
import math
import os
import sys

from PIL import Image, ImageChops, ImageDraw, ImageFilter

S = 1024                      # drawing size (supersampled, then reduced)
OUT = os.path.dirname(os.path.abspath(__file__))
SIZES = [(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)]


def gradient(top, bottom):
    g = Image.linear_gradient('L').resize((S, S))          # black (top) -> white (bottom)
    a = Image.new('RGB', (S, S), top)
    b = Image.new('RGB', (S, S), bottom)
    return Image.composite(b, a, g)


def rounded_mask(radius):
    m = Image.new('L', (S, S), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, S - 1, S - 1), radius, fill=255)
    return m


def finish(img, mask):
    out = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    out.paste(img, (0, 0), mask)
    return out


def dashes(draw, p0, p1, color, width, dash, gap):
    """Dashed line with round caps (reads as a running stitch)."""
    (x0, y0), (x1, y1) = p0, p1
    length = math.hypot(x1 - x0, y1 - y0)
    ux, uy = (x1 - x0) / length, (y1 - y0) / length
    t = 0.0
    while t < length:
        e = min(t + dash, length)
        draw.line((x0 + ux * t, y0 + uy * t, x0 + ux * e, y0 + uy * e), fill=color, width=width)
        for k in (t, e):
            draw.ellipse((x0 + ux * k - width / 2, y0 + uy * k - width / 2,
                          x0 + ux * k + width / 2, y0 + uy * k + width / 2), fill=color)
        t += dash + gap


def star(draw, cx, cy, r, color):
    pts = []
    for i in range(8):
        ang = math.pi / 4 * i - math.pi / 2
        rr = r if i % 2 == 0 else r * 0.28
        pts.append((cx + rr * math.cos(ang), cy + rr * math.sin(ang)))
    draw.polygon(pts, fill=color)


def stitched_patch(d, box, border, width=26, dash=54, gap=36, fill=(252, 246, 232), radius=44, base=None):
    """Cream square patch with a running-stitch border."""
    x0, y0, x1, y1 = box
    d.rounded_rectangle(box, radius, fill=fill)
    m = 40
    pts = [(x0 + m, y0 + m), (x1 - m, y0 + m), (x1 - m, y1 - m), (x0 + m, y1 - m), (x0 + m, y0 + m)]
    for a, b in zip(pts, pts[1:]):
        dashes(d, a, b, border, width, dash, gap)


def sparks(d, pts, color):
    for (x, y, r) in pts:
        star(d, x, y, r, color)


def concept_a():
    """Anvil with a stitched patch being forged, sparks flying. Slate background."""
    bg = gradient((38, 52, 74), (17, 24, 39))
    d = ImageDraw.Draw(bg)

    # anvil body (steel): horn, face, waist, base
    steel_top, steel_dark = (214, 224, 238), (120, 134, 156)
    anvil = Image.new('L', (S, S), 0)
    ad = ImageDraw.Draw(anvil)
    ad.polygon([(110, 560), (330, 520), (330, 640), (150, 600)], fill=255)          # horn
    ad.rounded_rectangle((300, 500, 880, 640), 30, fill=255)                         # face
    ad.polygon([(400, 630), (780, 630), (720, 790), (460, 790)], fill=255)           # waist
    ad.rounded_rectangle((350, 770, 830, 860), 26, fill=255)                         # base
    bg.paste(gradient(steel_top, steel_dark), (0, 0), anvil)
    # face highlight
    d.rounded_rectangle((320, 506, 870, 540), 14, fill=(240, 246, 255))

    # patch sitting on the anvil, slightly tilted
    layer = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    ld = ImageDraw.Draw(layer)
    stitched_patch(ld, (330, 250, 740, 500), (233, 120, 78))
    ld.line([(430, 380), (500, 440), (640, 310)], fill=(35, 130, 120), width=44, joint='curve')
    for p in [(430, 380), (640, 310)]:
        ld.ellipse((p[0] - 22, p[1] - 22, p[0] + 22, p[1] + 22), fill=(35, 130, 120))
    layer = layer.rotate(-7, center=(535, 375), resample=Image.BICUBIC)
    bg.paste(layer, (0, 0), layer)

    d = ImageDraw.Draw(bg)
    sparks(d, [(860, 210, 64), (780, 130, 34), (900, 340, 30), (180, 330, 30)], (255, 190, 80))
    return finish(bg, rounded_mask(230))


def concept_b():
    """Hammer tapping a stitched patch. Warm forge-orange background."""
    bg = gradient((244, 140, 60), (196, 74, 38))
    d = ImageDraw.Draw(bg)
    stitched_patch(d, (170, 330, 770, 860), (196, 74, 38), width=30, dash=62, gap=40)
    d.line([(300, 620), (440, 750), (650, 470)], fill=(40, 52, 74), width=84, joint='curve')
    for p in [(300, 620), (650, 470)]:
        d.ellipse((p[0] - 42, p[1] - 42, p[0] + 42, p[1] + 42), fill=(40, 52, 74))

    # hammer: handle + head on its own layer, rotated
    layer = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    ld = ImageDraw.Draw(layer)
    ld.rounded_rectangle((470, 150, 560, 560), 34, fill=(86, 56, 40))                 # handle
    ld.rounded_rectangle((330, 110, 770, 270), 36, fill=(222, 230, 242))              # head
    ld.rounded_rectangle((330, 110, 770, 160), 24, fill=(246, 250, 255))              # head highlight
    layer = layer.rotate(32, center=(640, 330), resample=Image.BICUBIC)
    bg.paste(layer, (-40, 30), layer)

    d = ImageDraw.Draw(bg)
    sparks(d, [(820, 560, 60), (900, 700, 34), (760, 740, 30)], (255, 232, 160))
    return finish(bg, rounded_mask(230))


def concept_c():
    """Bold and simple: one big anvil, one big spark. Built to stay readable at 16 px."""
    bg = gradient((44, 62, 92), (20, 28, 46))
    anvil = Image.new('L', (S, S), 0)
    ad = ImageDraw.Draw(anvil)
    ad.polygon([(60, 400), (400, 400), (400, 560), (150, 560)], fill=255)            # horn
    ad.rounded_rectangle((330, 380, 964, 580), 40, fill=255)                          # face
    ad.polygon([(420, 570), (880, 570), (790, 760), (510, 760)], fill=255)           # waist
    ad.rounded_rectangle((300, 740, 1000, 900), 40, fill=255)                         # base
    bg.paste(gradient((250, 252, 255), (170, 186, 212)), (0, 0), anvil)
    d = ImageDraw.Draw(bg)
    # big four-point spark above the face
    cx, cy, r = 640, 225, 200
    pts = []
    for i in range(8):
        ang = math.pi / 4 * i - math.pi / 2
        rr = r if i % 2 == 0 else r * 0.30
        pts.append((cx + rr * math.cos(ang), cy + rr * math.sin(ang)))
    d.polygon(pts, fill=(255, 176, 48))
    return finish(bg, rounded_mask(210))


def save(name, img):
    big = img.resize((256, 256), Image.LANCZOS)
    big.save(os.path.join(OUT, f'{name}.png'))
    frames = [img.resize(sz, Image.LANCZOS) for sz in SIZES]
    frames[-1].save(os.path.join(OUT, f'{name}.ico'), format='ICO', sizes=SIZES,
                    append_images=frames[:-1])
    # small-size contact sheet to judge legibility at 16/32/48
    sheet = Image.new('RGBA', (330, 110), (240, 240, 240, 255))
    x = 10
    for sz in (16, 32, 48):
        im = img.resize((sz, sz), Image.LANCZOS)
        sheet.paste(im, (x, 10), im)
        x += sz + 14
    sheet = sheet.resize((sheet.width * 3, sheet.height * 3), Image.NEAREST)
    sheet.save(os.path.join(OUT, f'{name}-small.png'))


if __name__ == '__main__':
    save('patchsmith-a', concept_a())
    save('patchsmith-b', concept_b())
    save('patchsmith-c', concept_c())
    print('wrote', ', '.join(sorted(f for f in os.listdir(OUT) if f.startswith('patchsmith'))))

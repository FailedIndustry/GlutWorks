# Digit outlines of a font as triangles, written as a Lua data file for numberpatch.
# usage: glyphs.py font.ttf wght out.lua
import sys
import numpy as np
import mapbox_earcut
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont
from fontTools.pens.basePen import BasePen

path, wght, out = sys.argv[1], int(sys.argv[2]), sys.argv[3]
font = TTFont(path)
if 'fvar' in font:
    font = instantiateVariableFont(font, {'wght': wght})
glyphs = font.getGlyphSet()
cmap = font.getBestCmap()
cap = font['OS/2'].sCapHeight
STEPS = 6


class Flatten(BasePen):
    def __init__(self, gs):
        super().__init__(gs)
        self.contours, self.cur = [], []

    def _moveTo(self, p):
        self.cur = [p]

    def _lineTo(self, p):
        self.cur.append(p)

    def _qCurveToOne(self, p1, p2):
        p0 = self.cur[-1]
        for i in range(1, STEPS + 1):
            t = i / STEPS
            self.cur.append(((1 - t) ** 2 * p0[0] + 2 * (1 - t) * t * p1[0] + t * t * p2[0],
                             (1 - t) ** 2 * p0[1] + 2 * (1 - t) * t * p1[1] + t * t * p2[1]))

    def _curveToOne(self, p1, p2, p3):
        p0 = self.cur[-1]
        for i in range(1, STEPS + 1):
            t = i / STEPS
            a, b, c, d = (1 - t) ** 3, 3 * (1 - t) ** 2 * t, 3 * (1 - t) * t * t, t ** 3
            self.cur.append((a * p0[0] + b * p1[0] + c * p2[0] + d * p3[0], a * p0[1] + b * p1[1] + c * p2[1] + d * p3[1]))

    def _closePath(self):
        if len(self.cur) > 2:
            if self.cur[0] == self.cur[-1]:
                self.cur.pop()
            self.contours.append(np.array(self.cur, float))
        self.cur = []

    _endPath = _closePath


def area(c):
    x, y = c[:, 0], c[:, 1]
    return 0.5 * np.sum(x * np.roll(y, -1) - np.roll(x, -1) * y)


def inside(pt, poly):
    x, y = pt
    n, hit = len(poly), False
    for i in range(n):
        x1, y1 = poly[i]
        x2, y2 = poly[(i + 1) % n]
        if (y1 > y) != (y2 > y) and x < (x2 - x1) * (y - y1) / (y2 - y1) + x1:
            hit = not hit
    return hit


lines, total = [], 0
for ch in '0123456789':
    name = cmap[ord(ch)]
    pen = Flatten(glyphs)
    glyphs[name].draw(pen)
    contours = pen.contours
    outer_sign = np.sign(area(max(contours, key=lambda c: abs(area(c)))))
    outers = [c for c in contours if np.sign(area(c)) == outer_sign]
    holes = [c for c in contours if np.sign(area(c)) != outer_sign]
    tris = []
    for o in outers:
        mine = [h for h in holes if inside(h[0], o)]
        verts = np.vstack([o] + mine)
        ends = np.cumsum([len(o)] + [len(h) for h in mine]).astype(np.uint32)
        idx = mapbox_earcut.triangulate_float64(verts, ends)
        for i in range(0, len(idx), 3):
            corners = [(round(verts[k][0] / cap * 1000), round((cap - verts[k][1]) / cap * 1000)) for k in idx[i:i + 3]]
            (x1, y1), (x2, y2), (x3, y3) = corners
            if (x2 - x1) * (y3 - y1) - (x3 - x1) * (y2 - y1) < 0:
                corners.reverse()  # clockwise on screen (y down): surface.DrawPoly draws no other way
            for x, y in corners:
                tris += [x, y]
    total += len(tris) // 6
    adv = round(glyphs[name].width / cap * 1000)
    lines.append(f'\t["{ch}"] = {{advance = {adv}, tris = {{{", ".join(map(str, tris))}}}}},')

header = f'''-- The digits 0-9 of Roboto Condensed at weight {wght}, as triangles, for printing numbers without a
-- font file on the client. Copyright 2011 The Roboto Project Authors
-- (https://github.com/googlefonts/roboto-classic), licensed under the SIL Open Font License 1.1: see
-- OFL.txt beside this file. Generated from the variable font in google/fonts by flattening each
-- curve into {STEPS} lines and triangulating the outlines (holes included).
-- Units are thousandths of the digit height; x from the glyph origin, y down from the top of the
-- digits (the baseline is at 1000). `tris` lists x, y for three corners per triangle.
'''
with open(out, 'w') as f:
    f.write(header + '\nlocal PLUGIN = PLUGIN\n\nPLUGIN.glyphs = {\n' + '\n'.join(lines) + '\n}\n')
print(f'{total} triangles; {sum(len(l) for l in lines)} bytes of data; cap height {cap} units')

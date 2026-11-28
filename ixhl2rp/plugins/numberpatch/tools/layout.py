# The new patches: per suit texture and shirt, the map from body inches to texels for the chest
# patch and each back half (fitted to the torso mesh round the old patches), and the new patch
# rectangles in body inches. Writes the Lua table and a preview of the patches on the textures.
# usage: layout.py <zelpa models dir> <decoded textures dir> <out.lua> <preview.png>
# The models are Workshop 677129372's models/player/zelpa. The textures dir holds m_sheet_rgb.png and
# f_sheet_rgb.png: vtf2png.py of 677125227's citizen_sheet.vtf and female/citizen_sheet.vtf.
import os, sys
sys.path.insert(0, os.path.dirname(__file__))
import numpy as np
from PIL import Image, ImageDraw
from mdlmesh import load

models_dir, tex_dir, out_lua, out_png = sys.argv[1:5]
os.chdir(models_dir)

# sizes, inches
BACK_W, BACK_H, BACK_DIGIT, SPINE_GAP = 9.0, 3.0, 2.1, 0.3
CHEST_W, CHEST_H, CHEST_DIGIT = 4.6, 1.5, 1.05
ADVANCE = 0.719  # every digit's advance, in digit heights (cl_glyphs.lua)

old = {  # the suit's own patches, texels
    'male': {1: {'chest': (170, 354, 206, 362), 'backL': (437, 322, 461, 337), 'backR': (5, 324, 28, 338)},
             2: {'chest': (169, 757, 206, 766), 'backL': (438, 726, 461, 740), 'backR': (5, 728, 28, 741)}},
    'female': {1: {'chest': (185, 297, 220, 306), 'backL': (437, 268, 460, 284), 'backR': (44, 263, 63, 278)},
               2: {'chest': (185, 734, 221, 742), 'backL': (437, 704, 460, 719), 'backR': (44, 699, 63, 714)}},
}
sheets = {'male': 'models/bloo_ltcom_zel/citizens/citizen_sheet',
          'female': 'models/bloo_ltcom_zel/citizens/female/citizen_sheet'}


def torso(gender, n):
    texs, out = load(f'{gender}_01_extended')
    v = out[('torso', f'{gender}_base_torso_citizen_{n}.smd')][0][1]
    return (v['pos'].astype(float), np.stack([v['uv'][:, 0], v['uv'][:, 1] % 1.0], 1) * 1024, v['nrm'].astype(float))


def body(pos, piece):
    # s grows to the viewer's right, t downward; the back is seen from behind, the chest from the front
    return (pos[:, 0] if piece == 'chest' else -pos[:, 0]), -pos[:, 2]


def fit(pos, uv, nrm, piece, rect):
    c = np.array([(rect[0] + rect[2]) / 2, (rect[1] + rect[3]) / 2])
    x, y = pos[:, 0], pos[:, 1]
    if piece == 'chest':
        sel = (np.hypot(*(uv - c).T) < 40) & (y < 0) & (nrm[:, 1] < -0.6)
    else:
        side = (x > -0.01) if piece == 'backL' else (x < 0.01)
        sel = (np.hypot(*(uv - c).T) < 70) & (y > 0) & side & (nrm[:, 1] > 0.75)
    s, t = body(pos[sel], piece)
    M = np.stack([s, t, np.ones_like(s)], 1)
    A, *_ = np.linalg.lstsq(M, uv[sel], rcond=None)
    err = np.linalg.norm(M @ A - uv[sel], axis=1)
    return A, err.max()


def to_body(A, u, v):
    # inverse of [u v] = [s t 1] A
    m = np.array([[A[0, 0], A[1, 0]], [A[0, 1], A[1, 1]]])
    return np.linalg.solve(m, np.array([u - A[2, 0], v - A[2, 1]]))


def to_tex(A, s, t):
    return A[0, 0] * s + A[1, 0] * t + A[2, 0], A[0, 1] * s + A[1, 1] * t + A[2, 1]


fmt = lambda A: '{%.4f, %.4f, %.2f, %.4f, %.4f, %.2f}' % (A[0, 0], A[1, 0], A[2, 0], A[0, 1], A[1, 1], A[2, 1])
lua, previews = [], {}
for gender in ('male', 'female'):
    img = Image.open(os.path.join(tex_dir, ('m' if gender == 'male' else 'f') + '_sheet_rgb.png')).convert('RGB')
    d = ImageDraw.Draw(img)
    lua.append(f'\t["{sheets[gender]}"] = {{')
    for n in (1, 2):
        pos, uv, nrm = torso(gender, n)
        maps, worst = {}, {}
        for piece, rect in old[gender][n].items():
            maps[piece], worst[piece] = fit(pos, uv, nrm, piece, rect)
        # chest: the new patch centred where the old one was
        r = old[gender][n]['chest']
        cs, ct = to_body(maps['chest'], (r[0] + r[2]) / 2, (r[1] + r[3]) / 2)
        chest = (cs - CHEST_W / 2, ct - CHEST_H / 2, cs + CHEST_W / 2, ct + CHEST_H / 2)
        # back: top where the old patch's top was; centred on the number, whose gap is on the spine
        tops = [to_body(maps[p], (old[gender][n][p][0] + old[gender][n][p][2]) / 2, old[gender][n][p][1])[1]
                for p in ('backL', 'backR')]
        top = float(np.mean(tops))
        a = ADVANCE * BACK_DIGIT
        centre = (-SPINE_GAP / 2 - 2 * a + SPINE_GAP / 2 + 3 * a) / 2
        back = (centre - BACK_W / 2, top, centre + BACK_W / 2, top + BACK_H)
        lua.append(f'\t\t{{ -- shirt {n} (torso bodygroup "citizen_{n}"); fit within '
                   f'{worst["chest"]:.1f}, {worst["backL"]:.1f}, {worst["backR"]:.1f} texels')
        lua.append(f'\t\t\tchest = {{rect = {{%.2f, %.2f, %.2f, %.2f}}, map = {fmt(maps["chest"])}}},' % chest)
        lua.append(f'\t\t\tback = {{rect = {{%.2f, %.2f, %.2f, %.2f}}, halves = {{' % back)
        lua.append(f'\t\t\t\t{{map = {fmt(maps["backL"])}, to = 0}},')
        lua.append(f'\t\t\t\t{{map = {fmt(maps["backR"])}, from = 0}}')
        lua.append('\t\t\t}}')
        lua.append('\t\t},' if n == 1 else '\t\t}')
        # preview: new patches outlined on the texture, the old ones in red
        for piece, rect, A, clip in [('chest', chest, maps['chest'], None),
                                     ('backL', back, maps['backL'], (back[0], 0)),
                                     ('backR', back, maps['backR'], (0, back[2]))]:
            s0, t0, s1, t1 = rect
            if clip:
                s0, s1 = max(s0, clip[0]), min(s1, clip[1])
            poly = [to_tex(A, s, t) for s, t in [(s0, t0), (s1, t0), (s1, t1), (s0, t1)]]
            d.polygon(poly, outline=(255, 230, 0))
            o = old[gender][n][piece]
            d.rectangle(o, outline=(255, 40, 40))
    lua.append('\t},')
    previews[gender] = img
open(out_lua, 'w').write('PLUGIN.sheets = {\n' + '\n'.join(lua).rstrip(',') + '\n}\n')
W = previews['male'].width
sheet = Image.new('RGB', (W * 2, W))
sheet.paste(previews['male'], (0, 0))
sheet.paste(previews['female'], (W, 0))
sheet.save(out_png)
print(open(out_lua).read())

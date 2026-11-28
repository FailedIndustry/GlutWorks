# The maps for numberpatch's back halves: for each suit texture and shirt, each half's map from body
# inches to its texels, written as the `back` entries of PLUGIN.sheets.
# usage: fitmaps.py <dir of Workshop 677129372's models/player/zelpa>
#
# Body coordinates, seen from behind: s grows to the viewer's right from the spine (s = -x), t
# downward (t = -z). A map gives u = a s + b t + c, v = d s + e t + f. Each half is pinned to the
# spine: its t terms (b, c, e, f) are fitted to that half's own seam vertices round the patch's
# height, so both halves put a given height at the same place along the seam and the patch's edges
# and digits line up across it. Its s terms (a, d) are then fitted to the half's surface that faces
# backward round the old patch.
import os, sys
sys.path.insert(0, os.path.dirname(__file__))
import numpy as np
from mdlmesh import load

os.chdir(sys.argv[1])
# the suit's own back patch halves, texels: the half seen on the left from behind, then the right
old = {
    'male': {1: ((437, 322, 461, 337), (5, 324, 28, 338)), 2: ((438, 726, 461, 740), (5, 728, 28, 741))},
    'female': {1: ((437, 268, 460, 284), (44, 263, 63, 278)), 2: ((437, 704, 460, 719), (44, 699, 63, 714))},
}
sheets = {'male': 'models/bloo_ltcom_zel/citizens/citizen_sheet',
          'female': 'models/bloo_ltcom_zel/citizens/female/citizen_sheet'}
WINDOW = 3.5  # inches of seam above and below the patch's middle to pin to


def torso(gender, n):
    texs, out = load(f'{gender}_01_extended')
    v = out[('torso', f'{gender}_base_torso_citizen_{n}.smd')][0][1]
    return v['pos'].astype(float), np.stack([v['uv'][:, 0], v['uv'][:, 1] % 1.0], 1) * 1024, v['nrm'].astype(float)


def fit(pos, uv, nrm, rect, left):
    x, y, z = pos[:, 0], pos[:, 1], pos[:, 2]
    c = np.array([(rect[0] + rect[2]) / 2, (rect[1] + rect[3]) / 2])
    island = (uv[:, 0] > 300) if left else (uv[:, 0] < 200)
    near = (np.hypot(*(uv - c).T) < 70) & (y > 0) & (nrm[:, 1] > 0.75) & island
    near &= (x > -0.01) if left else (x < 0.01)
    # the patch's middle height, from the old patch's vertices' neighbourhood
    zc = np.average(z[near], weights=1 / (1 + np.hypot(*(uv[near] - c).T)))
    seam = (np.abs(x) < 0.02) & (y > 0) & island & (np.abs(z - zc) < WINDOW) & (np.hypot(*(uv - c).T) < 70)
    t = -z[seam]
    T = np.stack([t, np.ones_like(t)], 1)
    (b, cu), *_ = np.linalg.lstsq(T, uv[seam, 0], rcond=None)
    (e, fv), *_ = np.linalg.lstsq(T, uv[seam, 1], rcond=None)
    s, t = -x[near], -z[near]
    a = np.sum(s * (uv[near, 0] - b * t - cu)) / np.sum(s * s)
    d = np.sum(s * (uv[near, 1] - e * t - fv)) / np.sum(s * s)
    pred = np.stack([a * s + b * t + cu, d * s + e * t + fv], 1)
    err = np.linalg.norm(pred - uv[near], axis=1)
    seam_err = np.abs(np.stack([b * -z[seam] + cu, e * -z[seam] + fv], 1) - uv[seam]).max()
    return (a, b, cu, d, e, fv), seam.sum(), err.max(), seam_err


lines = []
for gender in ('male', 'female'):
    lines.append(f'\t["{sheets[gender]}"] = {{')
    for n in (1, 2):
        pos, uv, nrm = torso(gender, n)
        entries = []
        for i, rect in enumerate(old[gender][n]):
            m, seams, worst, seam_err = fit(pos, uv, nrm, rect, i == 0)
            side = 'to = 0' if i == 0 else 'from = 0'
            entries.append(f'\t\t\t{{rect = {{{", ".join(map(str, rect))}}}, map = {{%.4f, %.4f, %.2f, %.4f, %.4f, %.2f}}, {side}}}' % m)
            print(f'{gender} shirt {n} half {i + 1}: {seams} seam vertices, off by up to {seam_err:.2f} texels; '
                  f'surface within {worst:.2f}', file=sys.stderr)
        lines.append('\t\t{chest = CHEST, back = {\n' + ',\n'.join(entries) + '\n\t\t}},')
    lines[-1] = lines[-1].rstrip(',')
    lines.append('\t},')
lines[-1] = lines[-1].rstrip(',')
print('\n'.join(lines))

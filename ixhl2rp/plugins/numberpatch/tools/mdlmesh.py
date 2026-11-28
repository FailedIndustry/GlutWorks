# Reads a Source model's meshes: load('<dir>/male_01_extended') returns (texture names, meshes), where
# meshes maps (bodypart name, model name) to a list of (texture name, vertices), the vertices being a
# numpy array with fields w (bone weights), b, nb, pos, nrm and uv, read from the .mdl and .vvd.
# Assumes studio model version 48/49 headers and no vertex fixups (true of Enhanced Citizens v4).
import struct
import numpy as np

VT = np.dtype([('w', '<f4', 3), ('b', 'u1', 3), ('nb', 'u1'), ('pos', '<f4', 3), ('nrm', '<f4', 3), ('uv', '<f4', 2)])


def load(base):
    d = open(base + '.mdl', 'rb').read()
    vv = open(base + '.vvd', 'rb').read()
    i = lambda o: struct.unpack_from('<i', d, o)[0]
    s = lambda o: d[o:d.index(b'\0', o)].decode()
    tc, to = i(204), i(208)
    texs = [s(to + k * 64 + i(to + k * 64)) for k in range(tc)]
    vs, tsd = struct.unpack_from('<i', vv, 56)[0], struct.unpack_from('<i', vv, 60)[0]
    verts = np.frombuffer(vv[vs:tsd], VT)
    out = {}
    bpc, bpo = i(232), i(236)
    for b in range(bpc):
        o = bpo + b * 16
        bname, nm, mi = s(o + i(o)), i(o + 4), i(o + 12)
        for m in range(nm):
            mo = o + mi + m * 148
            mname = d[mo:mo + 64].split(b'\0')[0].decode()
            nmesh, meshi, vstart = i(mo + 72), i(mo + 76), i(mo + 84) // 48
            for k in range(nmesh):
                me = mo + meshi + k * 116
                mat, nv, voff = i(me), i(me + 8), i(me + 12)
                out.setdefault((bname, mname), []).append((texs[mat], verts[vstart + voff:vstart + voff + nv]))
    return texs, out

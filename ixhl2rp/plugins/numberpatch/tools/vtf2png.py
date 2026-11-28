# Decode the top mip of a single-frame VTF (DXT1/DXT5/BGRA8888/RGBA8888) to PNG.
import struct, sys, numpy as np
from PIL import Image

def c565(c):
    r = ((c >> 11) & 31) * 255 // 31; g = ((c >> 5) & 63) * 255 // 63; b = (c & 31) * 255 // 31
    return np.stack([r, g, b], -1).astype(np.int32)

def dxt_colors(blk, dxt1):
    c0 = blk[:, 0].astype(np.uint32) | (blk[:, 1].astype(np.uint32) << 8)
    c1 = blk[:, 2].astype(np.uint32) | (blk[:, 3].astype(np.uint32) << 8)
    p0, p1 = c565(c0), c565(c1)
    four = (c0 > c1)[:, None] | (not dxt1)
    p2 = np.where(four, (2 * p0 + p1) // 3, (p0 + p1) // 2)
    p3 = np.where(four, (p0 + 2 * p1) // 3, 0)
    pal = np.stack([p0, p1, p2, p3], 1)  # n,4,3
    bits = blk[:, 4:8].astype(np.uint32)
    idx = bits[:, 0] | (bits[:, 1] << 8) | (bits[:, 2] << 16) | (bits[:, 3] << 24)
    sel = np.stack([(idx >> (2 * i)) & 3 for i in range(16)], 1)  # n,16
    rgb = np.take_along_axis(pal, sel[:, :, None].repeat(3, 2), 1)
    alpha = np.full(sel.shape, 255, np.int32)
    if dxt1:
        alpha = np.where((sel == 3) & ~four, 0, 255)
    return rgb, alpha

def dxt5_alpha(blk):
    a0 = blk[:, 0].astype(np.int32); a1 = blk[:, 1].astype(np.int32)
    pal = [a0, a1]
    for i in range(1, 7):
        pal.append(np.where(a0 > a1, ((7 - i) * a0 + i * a1) // 7, 0))
    for i in range(1, 5):
        pal[1 + i] = np.where(a0 > a1, pal[1 + i], ((5 - i) * a0 + i * a1) // 5)
    pal[6] = np.where(a0 > a1, pal[6], 0); pal[7] = np.where(a0 > a1, pal[7], 255)
    pal = np.stack(pal, 1)
    bits = np.zeros(len(blk), np.uint64)
    for i in range(6):
        bits |= blk[:, 2 + i].astype(np.uint64) << np.uint64(8 * i)
    sel = np.stack([((bits >> np.uint64(3 * i)) & np.uint64(7)).astype(np.int64) for i in range(16)], 1)
    return np.take_along_axis(pal, sel, 1)

def decode(path):
    d = open(path, 'rb').read()
    w, h = struct.unpack('<HH', d[16:20]); fmt = struct.unpack('<i', d[52:56])[0]
    if fmt in (13, 15):
        bs = 8 if fmt == 13 else 16
        n = max(1, w // 4) * max(1, h // 4)
        blk = np.frombuffer(d[len(d) - n * bs:], np.uint8).reshape(n, bs)
        if fmt == 13:
            rgb, a = dxt_colors(blk, True)
        else:
            a = dxt5_alpha(blk[:, :8]); rgb, _ = dxt_colors(blk[:, 8:], False)
        px = np.concatenate([rgb, a[:, :, None]], 2).reshape(h // 4, w // 4, 4, 4, 4)
        img = px.transpose(0, 2, 1, 3, 4).reshape(h, w, 4).astype(np.uint8)
    elif fmt in (0, 12):
        img = np.frombuffer(d[len(d) - w * h * 4:], np.uint8).reshape(h, w, 4).copy()
        if fmt == 12: img = img[:, :, [2, 1, 0, 3]]
    else:
        raise SystemExit(f'{path}: format {fmt} not handled')
    return img

if __name__ == '__main__':
    for src, dst in zip(sys.argv[1::2], sys.argv[2::2]):
        img = decode(src)
        Image.fromarray(img, 'RGBA').save(dst)
        Image.fromarray(img[:, :, :3], 'RGB').save(dst.replace('.png', '_rgb.png'))
        print(dst, img.shape)

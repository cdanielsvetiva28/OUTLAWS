"""Writes assets/sky/hdri/<city>.hdr from the reference panoramas: sun turned to the centre column, exposure matched
to the fitted sky table, so the HDRI and the procedural sky are interchangeable.  python3 tools/sky/export_hdri.py"""
import json
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from match_sky import LUM, ROOT, blur, load, broken  # noqa


def write_hdr(path, a):
    h, w, _ = a.shape
    m = a.max(2)
    e = np.where(m > 1e-32, np.ceil(np.log2(np.maximum(m, 1e-32))+1e-6), 0)
    f = np.where(m > 1e-32, 256/np.exp2(e), 0)
    out = np.empty((h, w, 4), np.uint8)
    out[..., :3] = np.clip(a*f[..., None], 0, 255)
    out[..., 3] = np.where(m > 1e-32, e+128, 0)
    with open(path, 'wb') as o:
        o.write(b'#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n' + f'-Y {h} +X {w}\n'.encode())
        o.write(out.tobytes())


ref = json.load(open(os.path.join(ROOT, 'reference', 'map.json')))
os.makedirs(os.path.join(ROOT, 'hdri'), exist_ok=True)
for city, r in ref.items():
    a = load(os.path.join(ROOT, 'reference', r['photo']))
    h, w, _ = a.shape
    lum = a[:h//2] @ LUM
    g = blur(np.minimum(lum, np.percentile(lum, 99.7))[..., None], 3, 3)[..., 0]
    a = np.roll(a, w//2-np.unravel_index(g.argmax(), g.shape)[1], 1)
    t = json.load(open(os.path.join(ROOT, city+'.json')))
    tab = np.array(t['table']).reshape(-1, 3) @ LUM
    k = np.median(tab)/max(np.median(a[:h//2] @ LUM), 1e-5)
    a = np.minimum(a*k, 40.0)
    a[broken(a) & (a[..., 2] > 20)] = 40.0                # overflowed sun pixels: white, not blue
    write_hdr(os.path.join(ROOT, 'hdri', city+'.hdr'), a)
    print(f'{city:13s} gain {k:.2f}')

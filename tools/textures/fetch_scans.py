"""Replaces the generated surfaces with photo scans from Poly Haven (CC0).  python3 tools/textures/fetch_scans.py
Needs numpy, Pillow and access to dl.polyhaven.org. gen_pbr.py brings the generated ones back.

Colour and roughness are scaled to the averages the cities were lit for, so exposure and puddles keep their look."""
import io
import os
import urllib.request

import numpy as np
from PIL import Image

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'assets', 'textures')
URL = 'https://dl.polyhaven.org/file/ph-assets/Textures/jpg/1k/{0}/{0}_{1}_1k.jpg'
# set: (scan, average sRGB colour, average roughness)
SETS = {'asphalt': ('asphalt_04', (96, 96, 95), 219), 'paving': ('concrete_pavement', (143, 141, 138), 206),
        'concrete': ('concrete_wall_008', (157, 156, 153), 204)}


def get(scan, kind):
    req = urllib.request.Request(URL.format(scan, kind), headers={'User-Agent': 'asset-fetch/1.0'})
    with urllib.request.urlopen(req, timeout=60) as r:
        return np.asarray(Image.open(io.BytesIO(r.read())).convert('RGB')).astype(float)


def save(a, name):
    Image.fromarray(np.clip(np.round(a), 0, 255).astype(np.uint8)).save(os.path.join(OUT, name+'.png'), optimize=True)


if __name__ == '__main__':
    for name, (scan, colour, rough) in SETS.items():
        a = get(scan, 'diff')
        save(a*(np.array(colour)/a.mean((0, 1))), name+'_albedo')
        save(get(scan, 'nor_gl'), name+'_normal')
        m = get(scan, 'arm')
        m[..., 1] *= rough/m[..., 1].mean()
        m[..., 2] = 0
        save(m, name+'_orm')
        print(name, 'from', scan)

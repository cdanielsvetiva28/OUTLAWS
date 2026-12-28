"""Tiling 64^3 Perlin-Worley noise for the volumetric clouds, stored as an 8x8 slice atlas.

R = low frequency shape, G = erosion detail.  python3 tools/sky/gen_cloud_noise.py
"""
import os

import numpy as np
from PIL import Image

N = 64
rng = np.random.default_rng(11)


def worley(cells):
    p = (np.stack(np.meshgrid(*[np.arange(cells)]*3, indexing='ij'), -1)+rng.random((cells,)*3+(3,)))/cells
    g = np.stack(np.meshgrid(*[(np.arange(N)+.5)/N]*3, indexing='ij'), -1)
    c = np.floor(g*cells).astype(int)
    best = np.full((N,)*3, 9.)
    for o in np.ndindex(3, 3, 3):
        d = np.abs(g-p[tuple(((c+np.array(o)-1) % cells).transpose(3, 0, 1, 2))])
        d = np.minimum(d, 1-d)
        best = np.minimum(best, (d*d).sum(-1))
    return 1-np.clip(np.sqrt(best)*cells, 0, 1)


def fbm(lo, slope):
    f = np.fft.fftfreq(N, 1/N)
    r = np.sqrt(sum(a*a for a in np.meshgrid(f, f, f, indexing='ij')))
    s = np.where((r >= lo) & (r < N/3), np.maximum(r, 1)**-slope, 0)*np.exp(2j*np.pi*rng.random((N,)*3))
    x = np.fft.ifftn(s).real
    return x.argsort(axis=None).argsort().reshape(x.shape)/x.size      # flat histogram


def norm(x):
    return (x-x.min())/(x.max()-x.min())


w = worley(4)*.625+worley(8)*.25+worley(16)*.125
shape = norm(np.clip((fbm(1, 2.6)*.9+.1-(1-w)*.62)/(1-(1-w)*.62), 0, 1))
shape = shape.argsort(axis=None).argsort().reshape(shape.shape)/shape.size
detail = norm(worley(8)*.6+worley(16)*.4)
v = (np.stack([shape, detail, detail*0], -1)*255).astype(np.uint8)
atlas = v.reshape(8, 8, N, N, 3).transpose(0, 2, 1, 3, 4).reshape(8*N, 8*N, 3)
Image.fromarray(atlas).save(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'assets', 'sky', 'cloud_noise.png'))

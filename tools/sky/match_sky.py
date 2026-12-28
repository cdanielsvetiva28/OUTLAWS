"""Match a city's sky to a reference photo.

    python3 tools/sky/match_sky.py <city> <equirectangular photo: .exr .hdr .jpg .png> [--sun-elev DEG]
    python3 tools/sky/match_sky.py --all          (re-runs everything in reference/map.json)

Finds the sun, folds the upper hemisphere of the photo around it, rejects clouds, stars and skyline, and
writes assets/sky/<city>.json: a 24x16 HDR table (azimuth from sun x sqrt(elevation)) that
shaders/sky.gdshader samples as the clear-sky colour. Prints how far the fit is from the photo.
A normal (flat) phone photo is not enough: it must be a 2:1 panorama.
"""
import json
import os
import sys

import bpy
import numpy as np

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'assets', 'sky')
W, H = 24, 16
LUM = np.array([.2126, .7152, .0722])


def load(path):
    im = bpy.data.images.load(os.path.abspath(path), check_existing=False)
    w, h = im.size
    if abs(w/h-2) > .1:
        sys.exit(f'{path}: need a 2:1 equirectangular panorama, got {w}x{h}')
    a = np.empty(w*h*4, np.float32)
    im.pixels.foreach_get(a)
    a = a.reshape(h, w, 4)[::-1, :, :3].astype(float)
    if not im.is_float:                                   # 8-bit files arrive display-encoded
        a = np.where(a <= .04045, a/12.92, ((a+.055)/1.055)**2.4)
    return np.maximum(a, 0)


def blur(t, su, sv):
    def k(s):
        x = np.arange(-6, 7)
        g = np.exp(-x*x/(2*s*s))
        return g/g.sum()
    p = np.pad(t, ((6, 6), (6, 6), (0, 0)), 'edge')
    p = np.apply_along_axis(lambda m: np.convolve(m, k(su), 'same'), 1, p)
    p = np.apply_along_axis(lambda m: np.convolve(m, k(sv), 'same'), 0, p)
    return p[6:-6, 6:-6]


def broken(a):
    """Pixels whose blue is more than four times the stronger of red and green."""
    return a[..., 2] > 4*np.maximum(a[..., 0], a[..., 1])+1e-6


def match(city, path, sun_elev=None, overcast=False, night=False):
    a = load(path)
    h, w, _ = a.shape
    up = a[:h//2]
    lum = up @ LUM
    el = (0.5-(np.arange(h//2)+.5)/h)*180
    az = (np.arange(w)+.5)/w*360
    # the sun is the centroid of the glow, not the single hottest texel (which may be a lamp)
    g = blur(np.minimum(lum, np.percentile(lum, 99.7))[..., None], 3, 3)[..., 0]
    iy, ix = np.unravel_index(g.argmax(), g.shape)
    s_az, s_el = az[ix], float(el[iy])
    d = np.abs((az-s_az+180) % 360-180)/180
    U = np.tile(d, (h//2, 1))
    V = np.sqrt(np.tile(el[:, None], (1, w))/90)
    ui, vi = np.minimum((U*W).astype(int), W-1), np.minimum((V*H).astype(int), H-1)
    t = np.full((H, W, 3), np.nan)
    for j in range(H):
        for i in range(W):
            m = (ui == i) & (vi == j)
            if m.sum() < 3:
                continue
            px, l = up[m], lum[m]
            if overcast or night:
                q = np.percentile(l, 60)
            else:
                # skyline is darker than sky, cloud is brighter: trust the upper-middle near the horizon, the lower-middle above it
                q = np.percentile(l, 72 if j < 5 else 42)
            near = np.argsort(np.abs(l-q))[:max(3, len(l)//6)]
            t[j, i] = px[near].mean(0)
    for j in range(H):                                    # fill cells the panorama does not resolve
        if np.isnan(t[j]).all():
            t[j] = np.nan
        ok = ~np.isnan(t[j, :, 0])
        if ok.any():
            for c in range(3):
                t[j, :, c] = np.interp(np.arange(W), np.where(ok)[0], t[j, ok, c])
    good = [j for j in range(H) if not np.isnan(t[j]).any()]
    for j in range(H):
        if j not in good:
            t[j] = t[min(good, key=lambda q: abs(q-j))]
    cap = np.percentile(lum, 98.5)*1.6                    # the sun disc is drawn by the shader
    t *= np.minimum(1, cap/np.maximum(t @ LUM, 1e-9))[..., None]
    t = np.exp(blur(np.log(t+1e-5), 2.5 if overcast else 1.0, .8))
    # error against the photo, on pixels the fit accepts as clear sky
    fit = t[np.minimum((V*H).astype(int), H-1), ui]
    fl = fit @ LUM
    sel = (np.tile(el[:, None], (1, w)) > 12) & (lum < cap) & (lum > np.percentile(lum, 10))
    if not (overcast or night):
        sel &= lum < fl*1.35                              # above that is cloud
    ln = np.abs(np.log2((lum[sel]+1e-5)/(fl[sel]+1e-5)))
    cr = np.abs(up[sel]/(lum[sel][:, None]+1e-5)-fit[sel]/(fl[sel][:, None]+1e-5)).mean()
    # exposure-normalise: cosine weighted hemisphere luminance becomes 1
    cw = np.sin(np.radians(el))[:, None]*np.cos(np.radians(el))[:, None]*np.ones((1, w))
    norm = float((fl*cw).sum()/cw.sum())
    t /= norm
    halo = a[max(0, iy-6):iy+7, max(0, ix-6):ix+7].reshape(-1, 3)
    # overflowed sun pixels are stored with red and green at zero; no sun is that blue
    halo = halo[~broken(halo)]
    halo = halo[np.argsort(-(halo @ LUM))][:40].mean(0)
    sc = halo/halo.max()
    clear = lum[sel & (lum < fl*1.35)].size
    if overcast:
        sc = np.array([1, .97, .93])
    out = dict(source=os.path.basename(path), size=[W, H], sun_elevation=round(sun_elev if sun_elev is not None else max(s_el, 5.0), 2),
               photo_sun_elevation=round(s_el, 2), sun_color=[round(float(x), 4) for x in sc],
               fit=dict(median_stops=round(float(np.median(ln)), 3), p90_stops=round(float(np.percentile(ln, 90)), 3), chroma=round(float(cr), 3)),
               table=[round(float(x), 4) for x in t.reshape(-1)])
    json.dump(out, open(os.path.join(ROOT, city+'.json'), 'w'))
    print(f"{city:13s} {out['source']:14s} sun {s_el:5.1f} deg, error median {out['fit']['median_stops']:.2f} stops, p90 {out['fit']['p90_stops']:.2f}, chroma {cr:.3f}")


if __name__ == '__main__':
    if sys.argv[1:] == ['--all']:
        for c, kw in json.load(open(os.path.join(ROOT, 'reference', 'map.json'))).items():
            match(c, os.path.join(ROOT, 'reference', kw.pop('photo')), **kw)
    elif len(sys.argv) >= 3:
        e = float(sys.argv[sys.argv.index('--sun-elev')+1]) if '--sun-elev' in sys.argv else None
        match(sys.argv[1], sys.argv[2], e)
    else:
        sys.exit(__doc__)

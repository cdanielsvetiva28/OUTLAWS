#!/usr/bin/env python3
"""Generates the tiling PBR texture sets used by OUTLAWS (numpy + Pillow, deterministic).

  python3 tools/textures/gen_pbr.py [output_dir]

Every noise is built by filtering white noise in the frequency domain, or from cells
that wrap, so all maps tile exactly. Normal maps are OpenGL (+Y) and come from the same
height field as the AO.
"""
import os
import sys

import numpy as np
from PIL import Image

N = 1024
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "assets", "textures")


# ---------------------------------------------------------------- periodic noise
def _freq(n):
    return np.hypot(np.fft.fftfreq(n)[:, None] * n, np.fft.rfftfreq(n)[None, :] * n)


def noise(rng, lo, hi, beta=1.0, n=N):
    """Unit-variance periodic noise, 1/f^beta between lo and hi cycles per tile."""
    f = _freq(n)
    fs = np.maximum(f, 1e-6)
    amp = fs ** (-beta) * np.exp(-((f / hi) ** 2)) * (1.0 - np.exp(-((f / lo) ** 2)))
    amp[0, 0] = 0.0
    x = np.fft.irfft2(np.fft.rfft2(rng.standard_normal((n, n))) * amp, s=(n, n))
    return (x - x.mean()) / x.std()


def blur(x, sigma):
    """Periodic gaussian blur, sigma in pixels."""
    f = _freq(x.shape[0]) / x.shape[0]
    return np.fft.irfft2(np.fft.rfft2(x) * np.exp(-2.0 * (np.pi * sigma * f) ** 2), s=x.shape)


def equalise(x):
    """Rank transform: a perfectly flat 0..1 histogram."""
    r = np.empty(x.size)
    r[np.argsort(x, axis=None, kind="stable")] = np.linspace(0.0, 1.0, x.size)
    return r.reshape(x.shape)


def step(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def grid(n=N):
    v, u = np.mgrid[0:n, 0:n] / n
    return u, v


def worley(rng, cells, u, v, jitter=1.0):
    """Wrapping Worley noise. Returns F1, F2 (in cell units) and a random value per cell."""
    p = 0.5 + jitter * (rng.random((cells, cells, 2)) - 0.5)
    val = rng.random((cells, cells))
    x, y = u * cells, v * cells
    cx, cy = np.floor(x).astype(int), np.floor(y).astype(int)
    f1, f2 = np.full(u.shape, 9.0), np.full(u.shape, 9.0)
    cid = np.zeros(u.shape)
    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            i, j = (cy + dy) % cells, (cx + dx) % cells
            d = np.hypot(cx + dx + p[i, j, 0] - x, cy + dy + p[i, j, 1] - y)
            near = d < f1
            f2 = np.where(near, f1, np.minimum(f2, d))
            cid = np.where(near, val[i, j], cid)
            f1 = np.where(near, d, f1)
    return f1, f2, cid


# ---------------------------------------------------------------- output
def save(name, rgb):
    a = np.clip(np.rint(rgb * 255.0), 0, 255).astype(np.uint8)
    Image.fromarray(a, "RGB" if a.ndim == 3 else "L").save(os.path.join(OUT, name + ".png"), optimize=False)


def to_srgb(x):
    x = np.clip(x, 0.0, 1.0)
    return np.where(x <= 0.0031308, x * 12.92, 1.055 * x ** (1 / 2.4) - 0.055)


def normal_from_height(h, px):
    """h * px is the height in pixels. OpenGL +Y: green points up the image."""
    dx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * 0.5 * px
    dy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * 0.5 * px
    n = np.stack([-dx, dy, np.ones_like(h)], -1)
    return n / np.linalg.norm(n, axis=-1, keepdims=True) * 0.5 + 0.5


def cavity_ao(h, px, scales, strength):
    occ = sum(np.maximum(blur(h, s) - h, 0.0) * px / s for s in scales)
    return np.clip(1.0 - strength * occ, 0.0, 1.0)


def write_set(name, lum, tint, h, px, rough, ao):
    alb = lum[..., None] * np.asarray(tint)
    save(name + "_albedo", to_srgb(alb))
    save(name + "_normal", normal_from_height(h, px))
    save(name + "_orm", np.stack([ao, np.clip(rough, 0, 1), np.zeros_like(h)], -1))
    print("%-9s linear albedo p2/mean/p98 = %.3f %.3f %.3f" % (
        name, np.percentile(lum, 2), lum.mean(), np.percentile(lum, 98)))


# ---------------------------------------------------------------- materials
def asphalt():
    """About 3 m per tile: ~12 mm aggregate in a dark binder, worn areas, cracks, one repair."""
    rng = np.random.default_rng(1001)
    u, v = grid()
    wu = u + noise(rng, 20, 90, 0.5) * 0.0010
    wv = v + noise(rng, 20, 90, 0.5) * 0.0010

    f1, _, id1 = worley(rng, 190, wu, wv, 0.95)
    g1, _, id2 = worley(rng, 330, wu, wv, 0.95)
    big = np.sqrt(np.clip(1.0 - (f1 / (0.30 + 0.30 * id1)) ** 2, 0, 1)) * (id1 > 0.25)
    small = np.sqrt(np.clip(1.0 - (g1 / 0.55) ** 2, 0, 1))
    grit = noise(rng, 120, 500, 0.0)

    wear = step(-1.0, 1.4, noise(rng, 2, 14, 1.2))            # 1 = binder worn off the stones

    # repair with a ragged rectangular outline: finer, darker mix
    q = noise(rng, 6, 60, 1.0) * 0.0022
    du, dv = np.abs(u - 0.66 + q) - 0.17, np.abs(v - 0.36 + q) - 0.12
    sd = np.maximum(du, dv)
    patch = step(0.004, -0.004, sd)
    seam = np.exp(-((sd / 0.004) ** 2)) * step(-1.2, 0.2, noise(rng, 4, 30, 1.0))

    # cracks: warped cell borders, only where a mask lets them through
    ku = u + noise(rng, 3, 60, 1.3) * 0.011
    kv = v + noise(rng, 3, 60, 1.3) * 0.011
    a1, a2, _ = worley(rng, 4, ku, kv)
    b1, b2, _ = worley(rng, 13, ku, kv)
    m1 = step(0.0, 0.7, noise(rng, 2, 7, 1.0))
    m2 = step(1.3, 2.0, noise(rng, 2, 8, 1.0))
    width = 0.7 + 0.35 * noise(rng, 10, 80, 0.8)
    crack = np.maximum(step(0.011, 0.002, (a2 - a1) / np.maximum(width, 0.25)) * m1,
                       step(0.030, 0.006, (b2 - b1) / np.maximum(width, 0.25)) * m2)
    crack *= 1.0 - patch

    stone = np.maximum(big * (0.70 + 0.55 * wear) * (1 - 0.45 * patch), small * 0.55)
    h = stone + 0.10 * grit + 0.10 * noise(rng, 2, 20, 1.2) - 1.1 * crack + 0.25 * seam

    show = step(0.35, 0.9, big) * (0.40 + 0.60 * wear) * (1 - 0.45 * patch)
    lum = 0.094 + 0.018 * small + 0.012 * wear + 0.006 * grit
    lum += show * (0.010 + 0.085 * id1 ** 2.0)                 # a few pale stones
    lum += step(0.6, 0.95, small) * (id2 > 0.93) * 0.045
    lum *= 1.0 + 0.06 * noise(rng, 2, 30, 1.2)
    lum *= (1 - 0.09 * patch) * (1 - 0.30 * seam) * (1 - 0.72 * crack)
    lum = np.clip(lum, 0.018, 0.26)
    warm = np.stack([1.0 + 0.05 * (id1 - 0.4) * show, np.ones_like(u), 0.985 - 0.05 * (id1 - 0.4) * show], -1)

    ao = np.clip(cavity_ao(h, 1.0, (2, 6), 0.9) * (1 - 0.5 * crack), 0, 1)
    rough = 0.90 - 0.10 * show - 0.05 * wear + 0.02 * grit - 0.12 * seam + 0.06 * crack
    write_set("asphalt", lum, warm, h, 1.55, rough, ao)


def paving():
    """8 x 8 square slabs per tile."""
    rng = np.random.default_rng(2002)
    u, v = grid()
    k = 8
    warp = noise(rng, 8, 120, 1.0) * 0.004
    fu, fv = u * k, v * k
    iu, iv = np.floor(fu).astype(int) % k, np.floor(fv).astype(int) % k
    lu, lv = fu - np.floor(fu) - 0.5, fv - np.floor(fv) - 0.5
    # rounded-box distance to the slab edge, in slab units
    r = 0.03
    qx, qy = np.abs(lu) - (0.486 - r), np.abs(lv) - (0.486 - r)
    sd = np.hypot(np.maximum(qx, 0), np.maximum(qy, 0)) + np.minimum(np.maximum(qx, qy), 0) - r + warp
    slab = step(0.004, -0.018, sd)

    tone, tiltx, tilty, lift = (rng.standard_normal((k, k))[iv, iu] for _ in range(4))
    f1, _, idp = worley(rng, 150, u, v)
    pits = step(0.30, 0.12, f1) * (idp > 0.72) * slab
    grain = noise(rng, 90, 500, 0.0)
    soft = noise(rng, 3, 60, 1.2)
    # hairline break across a few slabs
    c1, c2, _ = worley(rng, 5, u + noise(rng, 4, 60, 1.2) * 0.007, v + noise(rng, 4, 60, 1.2) * 0.007)
    crack = step(0.012, 0.002, c2 - c1) * (rng.random((k, k)) < 0.14)[iv, iu] * slab

    h = slab * (3.2 + 0.35 * lift + 0.7 * (tiltx * lu + tilty * lv)) + 0.16 * grain + 0.22 * soft
    h += (1 - slab) * 0.35 * noise(rng, 100, 400, 0.0) - 0.9 * pits - 1.6 * crack

    e1, _, ide = worley(rng, 26, u + 0.5 * warp / k, v - 0.5 * warp / k)
    gum = step(0.17, 0.11, e1) * (ide > 0.90)
    lum = 0.300 * (1 + 0.085 * tone) * (1 + 0.05 * soft + 0.045 * grain)
    lum *= 1 - 0.22 * step(-0.10, 0.0, sd) * step(-0.6, 1.2, noise(rng, 3, 24, 1.1))   # dirt at the edges
    lum *= (1 - 0.35 * pits) * (1 - 0.6 * crack) * (1 - 0.28 * gum * slab)
    lum = lum * slab + (1 - slab) * 0.085 * (1 + 0.2 * grain)
    lum = np.clip(lum, 0.03, 0.5)
    ao = np.clip(cavity_ao(h, 1.0, (2, 7), 0.55) * (0.62 + 0.38 * slab), 0, 1)
    rough = 0.80 + 0.04 * grain * slab + 0.03 * soft + 0.12 * (1 - slab) - 0.15 * gum * slab
    write_set("paving", lum, (1.03, 1.0, 0.945), h, 0.9, rough, ao)


def concrete():
    """Cast concrete, no panel lines so it can be stretched over any building."""
    rng = np.random.default_rng(3003)
    u, v = grid()
    cloud = noise(rng, 2, 40, 1.35)
    mottle = noise(rng, 12, 160, 0.9)
    grain = noise(rng, 120, 500, 0.0)
    f1, _, idp = worley(rng, 70, u, v)
    rad = 0.06 + 0.24 * np.clip((idp - 0.62) / 0.38, 0, 1) ** 2
    hole = step(1.0, 0.55, f1 / rad) * (idp > 0.62)
    # faint vertical streaks: noise that is long in v (integer wave numbers, so it still wraps)
    fy, fx = np.fft.fftfreq(N)[:, None] * N, np.fft.rfftfreq(N)[None, :] * N
    amp = np.exp(-((fy / 3.0) ** 2) - (fx / 60.0) ** 2) * (fx > 3)
    streak = np.fft.irfft2(np.fft.rfft2(rng.standard_normal((N, N))) * amp, s=(N, N))
    streak /= streak.std()
    c1, c2, _ = worley(rng, 3, u + noise(rng, 3, 70, 1.3) * 0.013, v + noise(rng, 3, 70, 1.3) * 0.013)
    crack = step(0.0075, 0.001, c2 - c1) * step(0.3, 1.0, noise(rng, 2, 6, 1.0))

    h = 0.55 * cloud + 0.35 * mottle + 0.13 * grain - 2.6 * hole - 1.4 * crack
    lum = 0.335 * (1 + 0.075 * cloud + 0.045 * mottle + 0.03 * grain + 0.035 * streak)
    lum *= (1 - 0.45 * hole) * (1 - 0.5 * crack)
    lum = np.clip(lum, 0.05, 0.6)
    ao = np.clip(cavity_ao(h, 1.0, (2, 6), 0.6), 0, 1)
    rough = 0.80 + 0.03 * mottle + 0.03 * grain - 0.03 * cloud + 0.08 * hole
    write_set("concrete", lum, (1.015, 1.0, 0.965), h, 0.8, rough, ao)


def puddle_noise():
    """R: low-frequency puddle height, flat histogram. G: medium detail. B: fine detail."""
    rng = np.random.default_rng(4004)
    n = 512
    save("puddle_noise", np.stack([
        equalise(noise(rng, 3, 14, 1.5, n)),
        equalise(noise(rng, 8, 60, 1.0, n)),
        equalise(noise(rng, 40, 256, 0.4, n)),
    ], -1))


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    asphalt()
    paving()
    concrete()
    puddle_noise()
    print("written to", OUT)

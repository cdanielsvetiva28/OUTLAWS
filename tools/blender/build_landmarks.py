"""Stylised landmarks for the eight OUTLAWS cities, in metres.  python3 tools/blender/build_landmarks.py [name ...]

Materials named `Glow*` are treated as night lighting by scripts/city_builder.gd.
"""
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *            # noqa

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'assets', 'landmarks')
P = math.pi


def M():
    return dict(
        conc=mat('Concrete', (.52, .50, .47), .85), dark=mat('DarkConcrete', (.20, .20, .21), .8), stone=mat('Stone', (.62, .52, .36), .8),
        glass=mat('TowerGlass', (.10, .16, .22), .12, .6), steel=mat('Steel', (.55, .57, .60), .35, .9), white=mat('White', (.85, .85, .83), .6),
        red=mat('LacquerRed', (.42, .04, .025), .55), roof=mat('RoofTile', (.70, .40, .05), .45), blue=mat('RoofBlue', (.03, .10, .32), .4),
        orange=mat('TowerOrange', (.80, .13, .02), .5), pink=mat('PearlPink', (.62, .10, .22), .2, .5),
        gwarm=mat('GlowWarm', (1, .75, .4), .5, emit=(1, .62, .28), strength=2), gcool=mat('GlowCool', (.6, .8, 1), .5, emit=(.35, .65, 1), strength=2),
        gred=mat('GlowRed', (1, .1, .1), .5, emit=(1, .08, .05), strength=3))


def lattice(levels, m, r=.55, brace=True):
    """levels: [(z, half width)] four legged truss."""
    o = []
    c = [(1, 1), (-1, 1), (-1, -1), (1, -1)]
    for (z0, w0), (z1, w1) in zip(levels, levels[1:]):
        for i, (a, b) in enumerate(c):
            a2, b2 = c[(i+1) % 4]
            o.append(strut('l', (a*w0, b*w0, z0), (a*w1, b*w1, z1), r, m, 5))
            o.append(strut('h', (a*w1, b*w1, z1), (a2*w1, b2*w1, z1), r*.55, m, 4))
            if brace:
                o.append(strut('d', (a*w0, b*w0, z0), (a2*w1, b2*w1, z1), r*.5, m, 4))
                o.append(strut('d', (a2*w0, b2*w0, z0), (a*w1, b*w1, z1), r*.5, m, 4))
    return o


def ring_floors(prof, m, glow, step=12, seg=32, ry=1.0):
    """Lathe tower with thin light bands."""
    o = [lathe('t', prof, m, seg, ry=ry)]
    z0, z1 = prof[0][1], prof[-1][1]

    def rad(z):
        for (ra, za), (rb, zb) in zip(prof, prof[1:]):
            if za <= z <= zb and zb > za:
                return ra+(rb-ra)*(z-za)/(zb-za)
        return 0
    z = z0+step
    while z < z1-2:
        r = rad(z)
        if r > 1:
            o.append(lathe('b', [(r+.12, z), (r+.12, z+.5)], glow, seg, ry=ry))
        z += step
    return o


# ---- Lagos -----------------------------------------------------------------
def lekki_bridge(m):
    """Cable-stayed pylon after the Lekki-Ikoyi Link Bridge; spans the road (x) at z=0."""
    o = []
    for s in (1, -1):
        o += [strut('leg', (s*17, 0, 0), (s*10, 0, 46), 1.5, m['white'], 10), strut('leg', (s*10, 0, 46), (s*1.2, 0, 90), 1.3, m['white'], 10)]
        for i in range(1, 9):
            for d in (1, -1):
                o.append(strut('c', (s*(2.2+i*.6), 0, 86-i*4), (s*17, d*(14+i*11), 6), .13, m['steel'], 4))
        o.append(box('rail', (s*17, 0, 6), (.8, 210, .9), m['white']))
        o.append(box('g', (s*17, 0, 6.55), (.25, 210, .2), m['gcool']))
        for y in range(-100, 101, 25):
            o.append(box('post', (s*17, y, 2.8), (.7, .7, 5.6), m['conc']))
    o += [strut('x', (-10.4, 0, 44), (10.4, 0, 44), 1.1, m['white'], 8), lathe('tip', [(1.6, 88), (1.0, 96), (0, 97)], m['gcool'], 12)]
    return o


def lagos_towers(m):
    o = []
    for x, h in ((-22, 118), (22, 104)):
        o += [box('t', (x, 0, h/2), (30, 24, h), m['glass'], .5)]
        for i in range(-2, 3):
            o.append(box('f', (x+i*6.6, 0, h/2+2), (1.1, 25.6, h+4), m['white']))
        o.append(box('g', (x, 0, h+3), (26, 20, 1), m['gwarm']))
    o.append(box('pod', (0, 0, 7), (86, 38, 14), m['conc'], .4))
    return o


# ---- Johannesburg ----------------------------------------------------------
def hillbrow_tower(m):
    o = [lathe('s', [(9, 0), (7, 14), (6.4, 150), (6.4, 178), (3, 192), (2.2, 236), (.6, 238), (.4, 269), (0, 270)], m['conc'], 28)]
    for z, r in ((180, 11), (187, 12.5), (194, 12.5), (201, 11), (208, 9)):
        o += [lathe('p', [(6, z), (r, z+1.5), (r, z+5), (6, z+6)], m['dark'], 28), lathe('g', [(r+.1, z+2.4), (r+.1, z+3.6)], m['gwarm'], 28)]
    o.append(lathe('r', [(0, 270), (1.2, 270), (1.2, 272), (0, 272)], m['gred'], 8))
    return o


def ponte(m):
    o = [lathe('o', [(22, 0), (22, 165), (15, 165), (15, 0)], m['conc'], 40)]
    for i in range(20):
        a = 2*P*i/20
        o.append(box('rib', (22.2*math.cos(a), 22.2*math.sin(a), 82), (1.1, 1.5, 164), m['white'], rot=(0, 0, 0)))
    for z in range(10, 160, 7):
        o.append(lathe('w', [(22.15, z), (22.15, z+2.4)], m['glass'], 40))
    o += [lathe('sign', [(22.8, 166), (22.8, 177)], m['gred'], 40), lathe('sign2', [(22.0, 177), (22.0, 166)], m['dark'], 40)]
    return o


# ---- Tokyo -----------------------------------------------------------------
def tokyo_tower(m):
    lv = [(0, 40), (26, 27), (52, 19), (80, 14), (110, 10.5), (140, 8.2)]
    lv2 = [(158, 7), (185, 5.2), (212, 4), (240, 3)]
    o = lattice(lv, m['orange'], 1.0)+lattice([(140, 8.2), (158, 7)], m['orange'], .8)+lattice(lv2, m['white'], .6)+lattice([(258, 2.6), (285, 1.5), (305, .8)], m['orange'], .4)
    o += [box('d1', (0, 0, 149), (27, 27, 9), m['white'], .6), box('g1', (0, 0, 149), (27.3, 27.3, 3), m['gwarm']),
          lathe('d2', [(0, 246), (7, 246), (8, 250), (7, 255), (0, 256)], m['white'], 16), lathe('g2', [(8.1, 249), (8.1, 252)], m['gwarm'], 16),
          strut('a', (0, 0, 300), (0, 0, 333), .7, m['white'], 8)]
    for z, w in lv[1:]:
        o.append(box('g', (0, 0, z), (w*1.2, w*1.2, .5), m['gwarm']))
    return o


def shibuya_screens(m):
    o = [lathe('c', [(15, 0), (15, 72), (14, 76), (0, 76)], m['glass'], 32), box('b', (26, 6, 28), (24, 28, 56), m['dark'], .4)]
    for i, (z, g) in enumerate(((14, 'gcool'), (30, 'gred'), (46, 'gwarm'), (60, 'gcool'))):
        o.append(lathe('s', [(15.3, z), (15.3, z+(9 if i % 2 else 5))], m[g], 32))
    o += [box('v', (26, -8.3, 30), (17, .5, 26), m['gcool']), box('v', (13.8, 6, 34), (.5, 16, 30), m['gred'])]
    return o


# ---- Beijing ---------------------------------------------------------------
def cctv(m):
    """Leaning loop in the manner of the CCTV headquarters."""
    def prism(a, b, w, d, t):
        ax, ay, az = a
        bx, by, bz = b
        v = [(x+s*w/2, y+q*d/2, z) for (x, y, z) in ((ax, ay, az), (bx, by, bz)) for s, q in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
        f = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
        return obj_from('p', v, f, t, smooth=False)
    g = m['glass']
    o = [prism((-34, -34, 0), (-24, -24, 215), 44, 40, g), prism((34, 34, 0), (24, 24, 178), 44, 40, g),
         box('b1', (-10, 32, 20), (80, 40, 40), g), box('b2', (-34, 0, 20), (40, 60, 40), g),
         box('t1', (-2, -24, 195), (88, 40, 38), g), box('t2', (24, 0, 178), (44, 86, 38), g)]
    for i in range(9):
        z = 45+i*18
        for (cx, cy) in ((-34+10*z/215, -34+10*z/215), (34-10*z/178, 34-10*z/178)):
            if not (cx > 0 and z > 160):
                o.append(box('l', (cx, cy, z), (44.6, 40.6, .5), m['steel']))
    o += [box('g', (-2, -24, 214.6), (86, 38, .8), m['gcool']), box('g', (24, 0, 197.6), (42, 84, .8), m['gcool'])]
    return o


def gate(m):
    """Double-eaved imperial gatehouse."""
    def roof(z, w, d, h, t):
        o = []
        n = 7
        rows = []
        for j in range(n+1):
            u = j/n
            k = (1-u)**1.0
            lift = 1.8*max(0, (1-u)-.72)/.28
            rows.append((w/2*(.52+.48*k), d/2*(.03+.97*k), z+h*u**1.35+lift*.5))
        v = [(s*a, q*b, c) for a, b, c in rows for s, q in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
        f = [(4*j+i, 4*j+(i+1) % 4, 4*j+4+(i+1) % 4, 4*j+4+i) for j in range(n) for i in range(4)]+[(3, 2, 1, 0)]
        o.append(obj_from('r', v, f, t, smooth=False))
        o.append(box('ridge', (0, 0, z+h+.5), (w*.55, 1.2, 1.4), t, .1))
        return o
    o = [box('base', (0, 0, 7), (92, 34, 14), m['red'], .3, .97), box('para', (0, 0, 14.7), (90, 33, 1.4), m['white'])]
    for x in (-28, -14, 0, 14, 28):
        o += [box('arch', (x, 0, 3.6), (6, 35, 7.2), m['dark']), lathe('a', [(0, -17.6), (3, -17.6), (3, 17.6), (0, 17.6)], m['dark'], 20, (x, 0, 7.2), (P/2, 0, 0))]
    o += [box('hall', (0, 0, 20), (60, 18, 11), m['red']), box('hall2', (0, 0, 31), (50, 13, 6), m['red'])]
    o += roof(25, 74, 30, 5, m['roof'])+roof(33.5, 62, 24, 9, m['roof'])
    for i in range(-5, 6):
        for s in (1, -1):
            o += [lathe('col', [(0, 15), (.9, 15), (.9, 26), (0, 26)], m['red'], 10, (i*6.4, s*11.5, 0)),
                  lathe('lan', [(0, 0), (1.0, .4), (1.3, 1.3), (1.0, 2.2), (0, 2.6)], m['gred'], 10, (i*6.4+3.2, s*12.2, 20.5))]
    return o


# ---- Shanghai --------------------------------------------------------------
def pearl(m):
    o = []
    for i in range(3):
        a = 2*P*i/3+.3
        x, y = math.cos(a), math.sin(a)
        o += [lathe('c', [(0, 0), (4.4, 0), (4.4, 270), (0, 270)], m['conc'], 16, (x*9, y*9, 0)), strut('d', (x*44, y*44, 0), (x*12, y*12, 78), 3.4, m['conc'], 12)]

    def ball(z, r):
        p = [(r*math.sin(P*i/16), z-r*math.cos(P*i/16)) for i in range(17)]
        o.append(lathe('s', p, m['pink'], 32))
        for k in (-.35, 0, .35):
            q = r*math.cos(math.asin(k))
            o.append(lathe('g', [(q+.25, z+r*k-.5), (q+.25, z+r*k+.5)], m['gred' if k else 'gcool'], 32))
    ball(88, 25)
    ball(263, 22)
    for z in (125, 150, 175, 200, 225):
        ball(z, 6.5)
    ball(334, 8)
    o += [lathe('n', [(4, 280), (3, 330), (2, 350), (1, 400), (0, 468)], m['conc'], 12)]
    return o


def shanghai_tower(m):
    v, f = [], []
    n, k = 40, 24
    for j in range(n+1):
        u = j/n
        w = 42*(1-u*.55)
        tw = u*P*2/3
        for i in range(k):
            a = 2*P*i/k
            r = w*(1+.10*math.cos(3*a))*(1-.35*math.exp(-((a-P)**2)*18))*.8
            v.append((r*math.cos(a+tw), r*math.sin(a+tw), 600*u+(18*math.cos(a) if j == n else 0)))
    f = [(j*k+i, j*k+(i+1) % k, (j+1)*k+(i+1) % k, (j+1)*k+i) for j in range(n) for i in range(k)]
    mi = [1 if (j % 5 == 4) else 0 for j in range(n) for i in range(k)]
    a = obj_from('t', v, f, [m['glass'], m['gcool']], mi)
    # bottle-opener neighbour
    b = [box('w', (110, 0, 205), (56, 56, 410), m['glass'], 0, .96)]
    b += [box('p', (110-20, 0, 450), (12, 34, 84), m['glass']), box('p', (110+20, 0, 450), (12, 34, 84), m['glass']), box('p', (110, 0, 490), (52, 30, 9), m['steel']), box('g', (110, 0, 411), (30, 30, 1), m['gwarm'])]
    return [a]+b


# ---- London ----------------------------------------------------------------
def big_ben(m):
    s = m['stone']
    o = [box('t', (0, 0, 27), (13, 13, 54), s, .3), box('clock', (0, 0, 60), (15, 15, 13), s, .3), box('bel', (0, 0, 71), (13, 13, 9), s, .2),
         box('r1', (0, 0, 80), (14.5, 14.5, 9), m['dark'], 0, .55), box('l', (0, 0, 86.5), (7, 7, 4), m['gwarm']), box('r2', (0, 0, 92.5), (8.2, 8.2, 9), m['dark'], 0, .06)]
    for i in range(4):
        a = i*P/2
        for x in (-5.6, -3.4, -1.1, 1.1, 3.4, 5.6):
            b = box('rib', (x, 6.7, 27), (.5, .5, 54), s)
            bake(b, rot=(0, 0, a))
            o.append(b)
        c = lathe('face', [(0, 7.75), (4.3, 7.75), (4.3, 7.5)], m['gwarm'], 32, rot=(-P/2, 0, 0))
        bake(c, (0, 0, 60))
        d = lathe('rim', [(4.3, 7.5), (4.3, 7.95), (4.9, 7.95), (4.9, 7.5)], m['dark'], 32, rot=(-P/2, 0, 0))
        bake(d, (0, 0, 60))
        h1, h2 = box('h', (0, 7.95, 61.5), (.35, .1, 3.4), m['dark']), box('h', (1.0, 7.95, 60), (2.4, .1, .4), m['dark'])
        for e in (c, d, h1, h2):
            bake(e, rot=(0, 0, a))
            o.append(e)
        t = box('tur', (7, 7, 68), (1.8, 1.8, 14), s, 0, .7)
        bake(t, rot=(0, 0, a))
        o.append(t)
    o += [box('pal', (-62, 0, 14), (108, 22, 28), s, .3), box('palr', (-62, 0, 31), (106, 20, 6), m['dark'], 0, .75)]
    for x in range(-112, -10, 9):
        o += [box('b', (x, 11.4, 16), (1.6, 1.4, 34), s, 0, .8), box('w', (x+4.5, 11.1, 13), (3.4, .2, 17), m['gwarm'])]
    return o


def eye_shard(m):
    o = []
    R, z = 60, 68
    for r, t in ((R, .9), (R-4, .5)):
        n = 72
        for i in range(n):
            a, b = 2*P*i/n, 2*P*(i+1)/n
            for y in (-2, 2):
                o.append(strut('r', (r*math.cos(a), y, z+r*math.sin(a)), (r*math.cos(b), y, z+r*math.sin(b)), t, m['white'], 4))
    for i in range(32):
        a = 2*P*i/32
        o += [strut('s', (0, 0, z), (R*math.cos(a), 0, z+R*math.sin(a)), .12, m['steel'], 3),
              lathe('pod', [(0, -3.4), (1.7, -2.4), (2.0, 0), (1.7, 2.4), (0, 3.4)], m['gcool'], 10, ((R+3.4)*math.cos(a), 0, z+(R+3.4)*math.sin(a)), (P/2, 0, 0))]
    for s in (1, -1):
        o.append(strut('leg', (s*24, 24, 0), (0, 3, z), 1.8, m['white'], 10))
    v = [(118+x*26, y*26, 0) for x, y in ((-1, -1), (1, -1), (1, 1), (-1, 1))]+[(118+x*3, y*3, 300+x*6) for x, y in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
    o.append(obj_from('shard', v, [(0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7), (4, 5, 6, 7)], m['glass'], smooth=False))
    for h in range(15, 300, 15):
        w = 26+(3-26)*h/300
        o.append(box('g', (118, 0, h), (w*2+.4, w*2+.4, .4), m['steel']))
    o.append(box('tip', (118, 0, 292), (8, 8, 14), m['gcool'], 0, .7))
    return o


# ---- Dubai -----------------------------------------------------------------
def burj_khalifa(m):
    o = [lathe('core', [(15, 0), (15, 585), (9, 600), (7, 680), (3.4, 700), (2.4, 760), (.8, 800), (0, 828)], m['steel'], 18)]
    for w in range(3):
        a = 2*P*w/3+P/6
        for k in range(8):
            r = 58-k*6.2
            h = 120+k*62+w*21
            for q, wd in ((0, 17), (1, 12)):
                b = lathe('l', [(0, 0), (wd/2, 0), (wd/2, h-q*26), (0, h-q*26)], m['glass'], 14)
                bake(b, ((r+q*4)*math.cos(a), (r+q*4)*math.sin(a), 0))
                o.append(b)
            for z in range(40, int(h), 60):
                g = lathe('g', [(8.65, z), (8.65, z+1)], m['gwarm'], 14)
                bake(g, (r*math.cos(a), r*math.sin(a), 0))
                o.append(g)
            o.append(lathe('cap', [(0, 0), (6, 0), (6, 1.2), (0, 1.2)], m['gcool'], 14, (r*math.cos(a), r*math.sin(a), h)))
    o.append(lathe('b', [(0, 826), (1.6, 826), (1.6, 830), (0, 830)], m['gred'], 8))
    return o


def burj_arab(m):
    v, f = [], []
    n, k = 24, 12
    for j in range(n+1):
        u = j/n
        d = 62*math.sqrt(max(0, 1-u**1.9))+3
        for i in range(k+1):
            a = P*i/k
            v.append((26*math.cos(a)*(1-.75*u*u), d*math.sin(a)**.9, 210*u))
    q = k+1
    f = [(j*q+i, j*q+i+1, (j+1)*q+i+1, (j+1)*q+i) for j in range(n) for i in range(k)]+[((j+1)*q, j*q, j*q+k, (j+1)*q+k)[::-1] for j in range(n)]
    s = obj_from('sail', v, f, m['white'])
    recalc(s)
    smooth_angle(s, 40)
    o = [s, strut('mast', (0, -2, 0), (0, -2, 270), 1.6, m['steel'], 10), strut('m2', (0, 60, 0), (0, 0, 230), 1.2, m['steel'], 8),
         lathe('pad', [(0, 206), (11, 208), (12, 210), (0, 210.5)], m['steel'], 24, (0, 22, 0)), box('base', (0, 26, 3), (84, 96, 6), m['conc'], .5)]
    for i in range(1, 12):
        u = i/12
        o.append(box('g', (0, -.6, 210*u), (52*(1-.75*u*u), .8, .8), m['gcool']))
    return o


# ---- New York --------------------------------------------------------------
def empire(m):
    s = m['conc']
    o = [box('a', (0, 0, 12), (110, 58, 24), s, .3), box('b', (0, 0, 60), (76, 50, 96), s, .3), box('c', (0, 0, 170), (56, 42, 300), s, .3), box('d', (0, 0, 335), (42, 32, 30), s, .3),
         box('e', (0, 0, 358), (30, 24, 16), s, .2), lathe('m', [(6, 366), (5, 398), (3, 404), (1.4, 408), (.8, 443), (0, 444)], m['steel'], 16)]
    for z0, z1, hx, hy in ((24, 108, 38, 25), (108, 320, 28, 21)):
        for i in range(-6, 7):
            x = i*hx/6.8
            for q in (1, -1):
                o.append(box('w', (x, q*(hy+.05), (z0+z1)/2), (hx*.075, .3, z1-z0-4), m['glass']))
        for i in range(-4, 5):
            y = i*hy/4.8
            for q in (1, -1):
                o.append(box('w', (q*(hx+.05), y, (z0+z1)/2), (.3, hy*.10, z1-z0-4), m['glass']))
    o += [box('g', (0, 0, 351), (43, 33, 1.6), m['gwarm']), box('g', (0, 0, 322), (57, 43, 1.6), m['gcool']), lathe('g', [(6.2, 368), (5.4, 394)], m['gwarm'], 16)]
    return o


def brooklyn(m):
    """Gothic bridge tower that straddles the road (opening is 24 m wide)."""
    s = m['stone']
    o = [box('p', (x, 0, 34), (w, 12, 68), s, .4, .97) for x, w in ((-17, 9), (17, 9))]
    o += [box('cap', (0, 0, 73), (45, 13.5, 10), s, .4), box('cor', (0, 0, 79), (48, 15, 2.4), s, .3), box('mid', (0, 0, 60), (3.4, 11.5, 22), s, .3)]
    for x in (-7.3, 7.3):
        for i in range(8):
            a = P*(i+.5)/8
            o.append(box('v', (x+6.6*math.cos(a), 0, 60+8.5*math.sin(a)), (3.2, 11.6, 3.4), s, 0, 1, (0, -a+P/2, 0)))
    for sx in (-19, 19):
        for d in (1, -1):
            pts = [(sx, d*y, 78-70*(1-(1-y/130)**2)) for y in range(0, 131, 13)]
            for a, b in zip(pts, pts[1:]):
                o += [strut('c', a, b, .32, m['steel'], 6), strut('h', b, (b[0], b[1], 5), .08, m['steel'], 3)]
            for a in pts[1:-1]:
                o.append(box('gl', a, (.5, .5, .5), m['gwarm']))
            o.append(box('deck', (sx, d*66, 5), (1, 132, 1), m['dark']))
    return o


# ---- shared street props ---------------------------------------------------
def lamp(m):
    b = mat('PoleMetal', (.07, .075, .08), .4, .8)
    return [lathe('p', [(.20, 0), (.20, .5), (.10, .7), (.07, 8.2), (0, 8.2)], b, 10), strut('a', (0, 0, 8.0), (2.6, 0, 8.7), .055, b, 6),
            box('h', (2.9, 0, 8.72), (1.0, .32, .13), b, .03), box('g', (2.9, 0, 8.64), (.84, .24, .04), mat('GlowLamp', (1, .9, .7), .5, emit=(1, .78, .48), strength=8))]


def palm(m):
    t, g = mat('PalmTrunk', (.20, .14, .09), .95), mat('PalmLeaf', (.05, .13, .03), .7)
    pr = [(.24*(1-.45*i/14)+(.03 if i % 2 else 0), i*.55) for i in range(15)]
    o = [lathe('t', pr+[(0, 7.8)], t, 9)]
    for i in range(16):
        a = 2*P*i/16+(.2 if i % 2 else 0)
        L, up = (3.4, .75) if i % 2 else (3.0, .15)
        v, f = [], []
        for j in range(8):
            u = j/7
            x, z = L*u, up*math.sin(u*1.9)*1.6-1.9*u*u
            w = .42*math.sin(P*min(1, u*.92+.10))
            v += [(x, -w, z-.16*w*3), (x, 0, z), (x, w, z-.16*w*3)]
        for j in range(7):
            k = j*3
            f += [(k, k+3, k+4, k+1), (k+1, k+4, k+5, k+2)]
        q = obj_from('l', v, f, g)
        q.data.materials[0].use_backface_culling = False
        bake(q, (0, 0, 7.6), (0, 0, a))
        o.append(q)
    return o


def tree(m):
    """Trunk plus leaf cards whose normals point out of the crown, so it shades as one soft volume."""
    import random
    t, g = mat('Bark', (.10, .075, .055), .95), mat('Leaf', (.060, .125, .030), .85)
    o = [lathe('t', [(.20, 0), (.14, 1.6), (.11, 3.4), (0, 3.5)], t, 8)]
    rnd = random.Random(4)
    v, f, nrm = [], [], []
    mid = Vector((0, 0, 4.9))
    for i in range(9):
        a = 2*P*i/8
        c = Vector((0, 0, 5.9)) if i == 8 else Vector((1.35*math.cos(a), 1.35*math.sin(a), 4.2+rnd.random()*1.1))
        r = 1.15+rnd.random()*.35
        o.append(strut('b', (0, 0, 2.5), c, .045, t, 5))
        for _ in range(105):
            d = Vector((rnd.gauss(0, 1), rnd.gauss(0, 1), rnd.gauss(0, 1))).normalized()
            q = c+d*r*(.72+.34*rnd.random())
            x = d.cross(Vector((rnd.random()-.5, rnd.random()-.5, 1))).normalized()
            y = (d.cross(x)+d*(rnd.random()-.5)*1.2).normalized()
            w, h = .15+.13*rnd.random(), .24+.16*rnd.random()
            k = len(v)
            v += [q-y*h, q+x*w, q+y*h, q-x*w]
            f.append((k, k+1, k+2, k+3))
            nrm += [((q-mid).normalized()*.75+d*.45).normalized()]*4
    leaf = obj_from('leaf', v, f, g)
    leaf.data.normals_split_custom_set_from_vertices(nrm)
    g.use_backface_culling = False
    o.append(leaf)
    return o


def barrier(m):
    """3 m race barrier section, runs along Y."""
    c = mat('BarrierConcrete', (.45, .44, .42), .85)
    w, h = [(.30, 0), (.30, .08), (.14, .32), (.10, .90)], 1.48
    v = [(s*x, y, z) for y in (-h, h) for s, x, z in ([(1, *p) for p in w]+[(-1, *p) for p in w[::-1]])]
    n = 8
    f = [(i, (i+1) % n, n+(i+1) % n, n+i) for i in range(n)]+[tuple(range(n))[::-1], tuple(range(n, 2*n))]
    o = obj_from('b', v, f, c, smooth=False)
    recalc(o)
    return [o, box('stripe', (0, 0, .93), (.20, 2.9, .06), mat('BarrierStripe', (.75, .05, .03), .5), .01)]


def arch(m):
    """Start gantry over a 16 m road plus pavements."""
    b = mat('PoleMetal', (.07, .075, .08), .4, .8)
    o = []
    for s in (1, -1):
        o += [o2 for o2 in (box('p', (s*11, 0, 4), (.7, .9, 8), b, .05), box('f', (s*11, 0, .15), (1.8, 2.2, .3), b))]
    for z in (7.2, 9.4):
        for y in (-.45, .45):
            o.append(strut('t', (-11.2, y, z), (11.2, y, z), .09, b, 6))
    for i in range(16):
        x = -11.2+i*1.4
        for y in (-.45, .45):
            o.append(strut('d', (x, y, 7.2 if i % 2 else 9.4), (x+1.4, y, 9.4 if i % 2 else 7.2), .05, b, 4))
    o.append(box('board', (0, 0, 8.3), (15, .5, 1.7), mat('GantryBoard', (.02, .02, .022), .4), .03))
    for s in (1, -1):
        for z in (7.38, 9.22):
            o.append(box('gl', (0, s*.27, z), (15, .04, .08), mat('GlowGantry', (1, .5, .1), .5, emit=(1, .28, .02), strength=6)))
    return o


ALL = dict(lekki_bridge=lekki_bridge, lagos_towers=lagos_towers, hillbrow_tower=hillbrow_tower, ponte=ponte, tokyo_tower=tokyo_tower,
           shibuya_screens=shibuya_screens, cctv=cctv, gate=gate, pearl=pearl, shanghai_tower=shanghai_tower, big_ben=big_ben, eye_shard=eye_shard,
           burj_khalifa=burj_khalifa, burj_arab=burj_arab, empire=empire, brooklyn=brooklyn,
           lamp=lamp, palm=palm, tree=tree, barrier=barrier, arch=arch)

if __name__ == '__main__':
    os.makedirs(OUT, exist_ok=True)
    for n in sys.argv[1:] or ALL:
        reset()
        export(os.path.join(OUT, n+'.glb'), [join(ALL[n](M()), n)])

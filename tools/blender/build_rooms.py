"""Path-traces 12 rooms and 4 shops with Cycles into one emission map for the building facades.

python3 tools/blender/build_rooms.py  ->  assets/textures/rooms_emission.png (4x4 tiles, shops in the bottom row)
"""
import math
import os
import random
import sys
import tempfile

import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *            # noqa

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'assets', 'textures', 'rooms_emission.png')
T = 256


def col(rnd, s=.5, lo=.15, hi=.8):
    import colorsys
    return colorsys.hsv_to_rgb(rnd.random(), s*rnd.random(), lo+(hi-lo)*rnd.random())


def person(rnd, x, y, i):
    m, sk = mat(f'cloth{i}', col(rnd, .8, .05, .5), .9), mat(f'skin{i}', (.30+.4*rnd.random(), .22, .15), .6)
    lathe('b', [(0, 0), (.17, .02), (.15, .85), (.23, 1.35), (.10, 1.5), (0, 1.5)], m, 14, (x, y, 0), ry=.6)
    lathe('h', [(0, 1.5), (.09, 1.56), (.11, 1.66), (.07, 1.77), (0, 1.79)], sk, 12, (x, y, 0))


def shell(rnd, w, d, h, wall, floor):
    a, f, c = mat('wall', wall, .9), mat('floor', floor, .5), mat('ceil', (.8, .8, .78), .9)
    box('bk', (0, d, h/2), (w, .1, h), a), box('l', (-w/2, d/2, h/2), (.1, d, h), a), box('r', (w/2, d/2, h/2), (.1, d, h), a)
    box('f', (0, d/2, -.05), (w, d, .1), f), box('c', (0, d/2, h+.05), (w, d, .1), c)


def home(rnd, i):
    w, d, h = 3.2, 4.2, 2.6
    shell(rnd, w, d, h, col(rnd, .45, .45, .8), col(rnd, .5, .12, .4))
    wood = mat('wood', (.22+.2*rnd.random(), .12, .06), .5)
    lamp = mat('lamp', (1, .8, .5), .5, emit=(1, .66, .34), strength=26)
    lathe('pend', [(.02, 2.6), (.02, 2.1), (.20, 1.95), (0, 1.94)], lamp, 16, (rnd.uniform(-.5, .5), 1.8, 0))
    box('sofa', (rnd.uniform(-.7, .7), 3.3, .35), (1.7, .8, .5), mat('sofa', col(rnd, .8, .1, .6), .9), .08)
    box('sofab', (0, 3.75, .7), (1.7, .2, .6), mat('sofa', (.3, .2, .2), .9), .08)
    if rnd.random() < .6:
        x = rnd.choice((-1.2, 1.2))
        box('case', (x, 3.85, 1.1), (.75, .3, 2.2), wood)
        for z in (.4, .9, 1.4, 1.9):
            for k in range(5):
                box('book', (x-.26+k*.13, 3.68, z), (.09, .1, .28+.1*rnd.random()), mat(f'bk{i}{z}{k}', col(rnd, 1, .1, .7), .8))
    for k in range(rnd.randint(1, 3)):
        box('pic', (rnd.uniform(-1.1, 1.1), 3.93, rnd.uniform(1.4, 2.0)), (rnd.uniform(.3, .7), .03, rnd.uniform(.3, .6)), mat(f'pic{k}', col(rnd, 1, .1, .8), .5))
    box('table', (rnd.uniform(-.6, .6), 1.6, .72), (1.1, .7, .06), wood)
    if rnd.random() < .5:
        person(rnd, rnd.uniform(-.9, .9), 2.3, i)
    if rnd.random() < .45:
        box('tv', (rnd.choice((-1.0, .9)), 2.9, 1.1), (.9, .05, .5), mat('tv', (.2, .5, 1), .3, emit=(.25, .5, 1), strength=7))
    cur = mat('curt', col(rnd, .7, .3, .8), .95)
    reach = rnd.uniform(.12, .75)
    for s in (1, -1):
        for k in range(int(reach*9)):
            lathe('cu', [(.075, 0), (.075, 2.6)], cur, 8, (s*(1.55-k*.10), .12+.03*(k % 2), 0))


def office(rnd, i):
    w, d, h = 3.2, 6, 2.7
    shell(rnd, w, d, h, (.62, .64, .66), (.16, .17, .19))
    pan = mat('panel', (1, 1, 1), .5, emit=(.86, .94, 1), strength=11)
    for y in (1.0, 2.6, 4.2):
        for x in (-.8, .8):
            box('p', (x, y, 2.68), (.6, 1.1, .02), pan)
    for y in (1.4, 3.2, 4.8):
        for x in (-.85, .75):
            box('desk', (x, y, .73), (1.2, .7, .05), mat('desk', (.55, .5, .44), .5))
            box('mon', (x+rnd.uniform(-.2, .2), y+.15, 1.03), (.55, .04, .34), mat('mon', (.3, .5, .9), .3, emit=(.3, .55, 1), strength=2.5 if rnd.random() < .6 else 0.01))
            box('chair', (x, y-.5, .75), (.45, .08, .6), mat('chair', (.03, .03, .04), .7), .03)
    if rnd.random() < .6:
        person(rnd, rnd.uniform(-1, 1), 2.4, i)
    box('part', (rnd.uniform(-1, 1), 5.7, 1.2), (1.1, .06, 2.0), mat('board', (.75, .77, .8), .3))


def shop(rnd, i):
    w, d, h = 6.4, 5, 3.0
    shell(rnd, w, d, h, col(rnd, .3, .6, .85), (.45, .42, .38))
    warm = rnd.random() < .5
    e = (1, .80, .55) if warm else (.92, .97, 1)
    for x in (-2.2, 0, 2.2):
        box('p', (x, 2.0, 2.97), (.25, 3.4, .03), mat('strip', (1, 1, 1), .5, emit=e, strength=17))
    hue = col(rnd, 1, .4, .8)
    for y in (4.7, 3.0):
        for k in range(5 if y > 4 else 3):
            x = -2.5+k*1.25 if y > 4 else -1.9+k*1.9
            top = 2.1 if y > 4 else 1.25
            box('sh', (x, y, top/2), (1.1, .45, top), mat('shelf', (.7, .7, .7), .5))
            z = .28
            while z < top-.15:
                for q in range(9):
                    c = hue if rnd.random() < .35 else col(rnd, 1, .15, .85)
                    box('it', (x-.48+q*.12, y-.24, z), (.09, .12, .16+.12*rnd.random()), mat(f'it{rnd.randint(0, 40)}_{i}', c, .4))
                z += .42
    box('cnt', (2.1, 1.3, .5), (1.6, .6, 1.0), mat('cnt', hue, .4), .03)
    person(rnd, 2.2, 1.9, i), person(rnd, rnd.uniform(-2, .5), 1.9, i+50)


def render(fn, i, path):
    reset()
    fn(random.Random(100+i), i)
    s = bpy.context.scene
    s.render.engine = 'CYCLES'
    s.cycles.samples = 96
    s.cycles.use_denoising = True
    s.cycles.max_bounces = 6
    s.render.resolution_x = s.render.resolution_y = T
    c = bpy.data.objects.new('c', bpy.data.cameras.new('c'))
    s.collection.objects.link(c)
    s.camera = c
    shopw = fn is shop
    # the frame is the window opening: aim square on, fill width and height exactly
    ww, wh = (6.0, 2.9) if shopw else (2.9, 2.45)
    dist = 7.0 if shopw else 3.6
    c.location = (0, -dist, wh/2+.08)
    c.rotation_euler = (math.pi/2, 0, 0)
    c.data.sensor_fit = 'HORIZONTAL'
    c.data.sensor_width = 36
    c.data.lens = 36*dist/ww
    s.render.pixel_aspect_x, s.render.pixel_aspect_y = (ww/wh, 1) if ww > wh else (1, wh/ww)
    s.view_settings.view_transform = 'Standard'
    s.view_settings.exposure = -.2
    s.render.filepath = path
    bpy.ops.render.render(write_still=True)


if __name__ == '__main__':
    W = np.zeros((T*4, T*4, 3), np.uint8)
    jobs = [home]*7+[office]*5+[shop]*4
    with tempfile.TemporaryDirectory() as tmp:
        for i, f in enumerate(jobs):
            p = os.path.join(tmp, f'{i}.png')
            render(f, i, p)
            W[i//4*T:i//4*T+T, i % 4*T:i % 4*T+T] = np.asarray(Image.open(p).convert('RGB'))
    Image.fromarray(W).save(OUT)

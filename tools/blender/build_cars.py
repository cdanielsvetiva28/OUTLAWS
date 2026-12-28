"""Builds the OUTLAWS car roster as GLBs.  python3 tools/blender/build_cars.py [name ...]

Car space (Blender): X = width, +Y = forward, Z = up, ground at z=0. glTF export turns +Y into Godot -Z.
Each GLB holds two nodes, `Body` and `Wheel` (one wheel at the origin, outer face towards +X), so a
downloaded Sketchfab car can be dropped in by renaming its nodes the same way (docs/ASSETS.md).
"""
import json
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *            # noqa
from mathutils import Vector
from mathutils.bvhtree import BVHTree

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'assets', 'cars')

# station rows: (y, half width, underside z, waist z (widest), shoulder z, centre z)  front -> rear
CARS = {
    # long hood, fastback, square shoulders
    'shango': dict(
        body=[(2.36, .70, .34, .50, .62, .64), (2.30, .86, .22, .50, .72, .75), (2.05, .93, .17, .52, .80, .84),
              (1.42, .97, .17, .56, .86, .91), (0.75, .95, .17, .56, .89, .95), (0.0, .94, .17, .56, .90, .93),
              (-0.75, .96, .17, .58, .92, .94), (-1.40, 1.0, .18, .60, .95, .97), (-1.95, .97, .22, .60, .96, 1.0),
              (-2.26, .90, .30, .62, .95, .99), (-2.34, .80, .40, .62, .88, .90)],
        cabin=dict(cowl=.62, roof_f=-.10, roof_r=-.95, tail=-1.85, belt=.90, roof=1.34, w_belt=.80, w_roof=.56),
        axles=(1.42, -1.38), track=.82, r=.345, w=.27, rim='five', spoiler='duck', scoop=True,
        head='slot', tail='bars', grille=(.60, .44, .66)),
    # JDM coupe with a big wing
    'kaze': dict(
        body=[(2.20, .66, .30, .46, .56, .58), (2.14, .84, .17, .47, .66, .68), (1.85, .92, .13, .50, .74, .77),
              (1.28, .95, .13, .54, .80, .84), (0.70, .92, .13, .54, .84, .89), (0.0, .91, .13, .54, .86, .90),
              (-0.70, .93, .13, .56, .88, .91), (-1.28, .97, .14, .58, .91, .95), (-1.80, .94, .18, .58, .93, .98),
              (-2.10, .87, .27, .60, .92, .96), (-2.18, .76, .37, .60, .84, .87)],
        cabin=dict(cowl=.78, roof_f=.02, roof_r=-.72, tail=-1.58, belt=.86, roof=1.27, w_belt=.77, w_roof=.52),
        axles=(1.28, -1.26), track=.80, r=.325, w=.265, rim='ten', spoiler='wing', scoop=False,
        head='sweep', tail='rings', grille=(.52, .22, .42)),
    # mid-engined supercar, cab forward
    'mirage': dict(
        body=[(2.24, .62, .24, .36, .42, .44), (2.18, .86, .13, .38, .52, .54), (1.85, .98, .10, .46, .74, .66),
              (1.36, 1.02, .10, .52, .86, .74), (0.80, .98, .10, .52, .83, .79), (0.10, .95, .10, .50, .80, .84),
              (-0.60, .98, .10, .54, .84, .88), (-1.28, 1.03, .11, .58, .89, .90), (-1.80, 1.01, .16, .60, .90, .89),
              (-2.14, .95, .28, .62, .88, .87), (-2.22, .84, .40, .62, .82, .82)],
        cabin=dict(cowl=1.12, roof_f=.22, roof_r=-.42, tail=-1.75, belt=.80, roof=1.13, w_belt=.78, w_roof=.48),
        axles=(1.36, -1.28), track=.86, r=.345, w=.30, rim='blade', spoiler='low', scoop=False,
        head='sweep', tail='line', grille=(.55, .15, .30)),
    # wide-body hot hatch / rally
    'veld': dict(
        body=[(1.98, .70, .36, .54, .66, .69), (1.93, .84, .22, .54, .77, .80), (1.68, .91, .18, .56, .85, .89),
              (1.22, .95, .18, .60, .91, .96), (0.72, .91, .18, .60, .94, 1.0), (0.0, .90, .18, .60, .95, .98),
              (-0.65, .92, .18, .62, .97, .99), (-1.24, .96, .19, .64, .99, 1.01), (-1.66, .92, .24, .64, .99, 1.02),
              (-1.90, .87, .32, .66, .97, 1.0), (-1.96, .78, .42, .66, .90, .93)],
        cabin=dict(cowl=.84, roof_f=.16, roof_r=-1.30, tail=-1.84, belt=.95, roof=1.45, w_belt=.80, w_roof=.62),
        axles=(1.22, -1.24), track=.80, r=.335, w=.25, rim='ten', spoiler='roof', scoop=True,
        head='round', tail='bars', grille=(.62, .30, .56)),
}


def derive(base, dx=1., dy=1., dz=1., lift=0., **over):
    """A new body from an existing one: width, length and height scales plus swapped details."""
    c = {k: (dict(v) if isinstance(v, dict) else v) for k, v in CARS[base].items()}
    c['body'] = [(y*dy, w*dx, *[lift+z*dz for z in zz]) for y, w, *zz in c['body']]
    k = c['cabin']
    c['cabin'] = {n: v*dy if n in ('cowl', 'roof_f', 'roof_r', 'tail') else v*dx if n[0] == 'w' else lift+v*dz for n, v in k.items()}
    c['axles'] = tuple(round(a*dy, 3) for a in c['axles'])
    c['track'] = round(c['track']*dx, 3)
    g = c['grille']
    c['grille'] = (g[0]*dx, lift+g[1]*dz, lift+g[2]*dz)
    c['cabin'].update(over.pop('cab', {}))
    c.update(over)
    return c


CARS.update(
    sable=derive('kaze', .97, .98, 1.05, spoiler='none', rim='five', head='slot', tail='bars'),
    sable_sedan=derive('kaze', .97, 1.05, 1.10, spoiler='none', rim='ten', head='sweep', tail='bars', cab=dict(roof_r=-1.05, tail=-1.86)),
    kaze_wide=derive('kaze', 1.05, 1.02, .97, spoiler='wing', rim='blade', head='sweep', tail='line'),
    shango_long=derive('shango', 1.02, 1.05, .96, spoiler='duck', rim='ten', head='round', tail='line'),
    veld_city=derive('veld', .95, .95, 1.02, spoiler='none', rim='five', scoop=False, head='sweep', tail='rings'),
    mirage_spider=derive('mirage', 1.0, .97, .95, spoiler='none', rim='five', head='slot', tail='rings'),
    mirage_long=derive('mirage', 1.03, 1.06, .94, spoiler='low', rim='ten', head='sweep', tail='bars'),
    police=derive('shango'),
    police_suv=derive('veld', 1.08, 1.17, 1.16, .10, r=.41, w=.29, rim='five', spoiler='none', scoop=False, head='slot', tail='bars',
                      cab=dict(roof_r=-1.75, tail=-2.16)),
    police_tac=derive('mirage', 1.0, 1.04, 1.04, rim='blade', spoiler='low'),
)


def mats():
    return dict(
        paint=mat('Paint', (.6, .02, .02), .3, .4, coat=1.0), glass=mat('Glass', (.01, .012, .015), .04, 0),
        black=mat('Trim', (.012, .012, .014), .5), lamp=mat('Headlight', (.9, .95, 1), .1, emit=(.85, .93, 1), strength=4),
        tail=mat('Taillight', (.5, .0, .0), .2, emit=(1, .02, .01), strength=3), chrome=mat('Chrome', (.8, .8, .82), .12, 1),
        rubber=mat('Rubber', (.018, .018, .02), .85), rim=mat('Rim', (.32, .33, .36), .25, 1),
        disc=mat('Disc', (.4, .4, .42), .35, 1), caliper=mat('Caliper', (.8, .05, .02), .4), plate=mat('Plate', (.8, .8, .75), .5))


def loft_body(c, m):
    rows = []
    for y, w, zb, zm, zs, zc in c['body']:
        rows.append([(0, y, zb), (w*.55, y, zb), (w*.90, y, zb+.015), (w*.985, y, zb+(zm-zb)*.45), (w, y, zm),
                     (w*.975, y, zm+(zs-zm)*.55), (w*.90, y, zs), (w*.70, y, zs+(zc-zs)*.45), (w*.35, y, zs+(zc-zs)*.9), (0, y, zc)])
    n = len(rows[0])
    ring = [r + [(-p[0], p[1], p[2]) for p in r[-2:0:-1]] for r in rows]
    k = len(ring[0])
    v = [p for r in ring for p in r]
    f = [(j*k+i, j*k+(i+1) % k, (j+1)*k+(i+1) % k, (j+1)*k+i) for j in range(len(ring)-1) for i in range(k)]
    # caps as mirrored quad strips so subdivision stays clean
    for base in (0, (len(ring)-1)*k):
        for i in range(n-1):
            a, b = base+i, base+i+1
            a2, b2 = base+(k-i) % k, base+(k-i-1) % k
            f.append(tuple(dict.fromkeys((a, b, b2, a2))))
    o = obj_from('Body', v, f, m['paint'])
    recalc(o)
    apply_mod(o, 'SUBSURF', levels=4, render_levels=4)
    return o


def cut_wheels(o, c, m):
    o.data.materials.append(m['black'])
    for y in c['axles']:
        for s in (1, -1):
            r = c['r']*1.13
            cut = lathe('cut', [(0, 0), (r, 0), (r, .55), (0, .55)], m['black'], 40,
                        loc=(s*.56, y, c['r']+.015), rot=(0, s*math.pi/2, 0))
            apply_mod(o, 'BOOLEAN', object=cut, operation='DIFFERENCE', solver='EXACT', material_mode='TRANSFER')
            bpy.data.objects.remove(cut)
    smooth_angle(o, 40)


def cabin(c, m):
    k = c['cabin']
    b, t = k['belt']-.06, k['roof']
    wb, wr = k['w_belt'], k['w_roof']

    def row(y, u, yb=None):
        """u: 0 at the belt line, 1 at full roof height; bottom edge may sit at another y."""
        z = b+(t-b)*u
        w = wb+(wr-wb)*u
        yb = y if yb is None else yb
        return [(wb, yb, b), (wb+(w-wb)*.5+.012, (y+yb)/2, b+(z-b)*.5), (w+.012, y, z-.055*u), (w*.93, y, z-.012*u),
                (w*.5, y, z+.012*u), (0, y, z+.018*u)]
    y0, y1, y2, y3 = k['cowl'], k['roof_f'], k['roof_r'], k['tail']
    mid = (y1+y2)/2 - .05
    rows = [row(y0, .02), row(y0+(y1-y0)*.5, .56, y0+(y1-y0)*.42), row(y1+.05, .955, y1+(y0-y1)*.42), row(y1-.03, .99, y1+(y0-y1)*.30),
            row(mid+.05, 1.0), row(mid-.05, 1.0), row(y2+.04, .985, y2+(y3-y2)*.10), row(y2-.05, .95, y2+(y3-y2)*.24),
            row(y2+(y3-y2)*.5, .56, y2+(y3-y2)*.62), row(y3, .03)]
    ring = [r+[(-p[0], p[1], p[2]) for p in r[-2::-1]] for r in rows]
    n = len(ring[0])
    v = [p for r in ring for p in r]
    f, mi = [], []
    for j in range(len(ring)-1):
        for i in range(n-1):
            f.append((j*n+i, j*n+i+1, (j+1)*n+i+1, (j+1)*n+i))
            side = i in (0, 1, n-3, n-2)
            rail = i in (2, n-4)
            if j in (0, 1, 7, 8):                       # windscreen / backlight, sides are pillars
                idx = 0 if (side and j in (1, 7)) or rail else 1
                if side and j in (0, 8):
                    idx = 0 if j == 8 else 1
            elif j in (2, 4, 6):                        # A/B/C pillars
                idx = (2 if j == 4 else 0) if side else 0
            else:                                       # door glass / roof skin
                idx = 1 if side else 0
            mi.append(idx)
    o = obj_from('Cabin', v, f, [m['paint'], m['glass'], m['black']], mi)
    bm = bmesh.new()
    bm.from_mesh(o.data)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    if sum(f.normal.z for f in bm.faces) < 0:
        bmesh.ops.reverse_faces(bm, faces=bm.faces)
    cr = bm.edges.layers.float.new('crease_edge')
    for e in bm.edges:                                  # keep glass borders tight
        if len(e.link_faces) == 2 and e.link_faces[0].material_index != e.link_faces[1].material_index:
            e[cr] = .55
    bm.to_mesh(o.data)
    bm.free()
    apply_mod(o, 'SUBSURF', levels=3, render_levels=3)
    return o


class Skin:
    """Projects decal panels (lamps, grille, shut lines) onto the finished body."""

    def __init__(self, o):
        bm = bmesh.new()
        bm.from_mesh(o.data)
        self.t = BVHTree.FromBMesh(bm)
        bm.free()

    def quad(self, axis, sign, corners, m, nu=12, nv=4, off=.006, mirror=True):
        """corners: 4 (a,b) pairs in the plane perpendicular to `axis`, ordered around the panel."""
        out = []
        for s in ((1, -1) if mirror else (1,)):
            v, ok = [], True
            for j in range(nv+1):
                for i in range(nu+1):
                    u, w = i/nu, j/nv
                    a, b = [(corners[0][q]*(1-u)+corners[1][q]*u)*(1-w)+(corners[3][q]*(1-u)+corners[2][q]*u)*w for q in (0, 1)]
                    if axis == 'y':
                        p, d = Vector((a*s, sign*4, b)), Vector((0, -sign, 0))
                    elif axis == 'x':
                        p, d = Vector((s*4, a, b)), Vector((-s, 0, 0))
                    else:
                        p, d = Vector((a*s, b, 4)), Vector((0, 0, -1))
                    h, nrm, _, _ = self.t.ray_cast(p, d)
                    if h is None:
                        ok = False
                        break
                    v.append(h - d*off + (nrm if nrm.dot(d) < 0 else -nrm)*off*.4)
                if not ok:
                    break
            if not ok:
                print('  panel missed the body', corners)
                continue
            n = nu+1
            f = [(j*n+i, j*n+i+1, (j+1)*n+i+1, (j+1)*n+i) for j in range(nv) for i in range(nu)]
            o = obj_from('panel', v, f, m)
            want = Vector((0, sign, 0)) if axis == 'y' else Vector((s, 0, 0)) if axis == 'x' else Vector((0, 0, 1))
            if sum((p.normal.dot(want) for p in o.data.polygons)) < 0:
                o.data.flip_normals()
            out.append(o)
        return out

    def line(self, axis, sign, pts, m, w=.007, mirror=True):
        out = []
        for a, b in zip(pts, pts[1:]):
            d = Vector((b[0]-a[0], b[1]-a[1]))
            n = Vector((-d.y, d.x)).normalized()*w/2
            c = [(a[0]+n.x, a[1]+n.y), (b[0]+n.x, b[1]+n.y), (b[0]-n.x, b[1]-n.y), (a[0]-n.x, a[1]-n.y)]
            out += self.quad(axis, sign, c, m, nu=max(4, int(d.length/.018)), nv=1, off=.0052, mirror=mirror)
        return out


def details(c, m, skin):
    b, k = c['body'], c['cabin']
    zf, zr = b[1], b[-2]
    parts = []
    q, ln = skin.quad, skin.line
    top = zf[4]
    # front end
    gw, g0, g1 = c['grille']
    parts += q('y', 1, [(-gw, g0), (gw, g0), (gw*.92, g1), (-gw*.92, g1)], m['black'], 24, 5, mirror=False)
    for i in range(1, 5):
        z = g0+(g1-g0)*i/5
        parts += q('y', 1, [(-gw*.93, z-.004), (gw*.93, z-.004), (gw*.93, z+.004), (-gw*.93, z+.004)], m['chrome'], 24, 1, .012, False)
    if c['head'] == 'slot':
        parts += q('y', 1, [(.62, top-.22), (.80, top-.22), (.80, top-.07), (.62, top-.07)], m['black'], 6, 3)
        parts += q('y', 1, [(.64, top-.195), (.785, top-.195), (.785, top-.095), (.64, top-.095)], m['lamp'], 6, 2, .012)
    elif c['head'] == 'sweep':
        z = b[2][4]
        y0, y1 = b[2][0]+.16, b[2][0]-.32
        parts += q('z', 1, [(.52, y0), (.76, y0-.03), (.84, y1), (.74, y1+.06)], m['black'], 6, 8, .005)
        parts += q('z', 1, [(.57, y0-.03), (.73, y0-.055), (.79, y1+.12), (.735, y1+.15)], m['lamp'], 5, 7, .011)
    else:
        for x, r in ((.68, .085),):
            for s in (1, -1):
                h = skin.t.ray_cast(Vector((s*x, 4, top-.13)), Vector((0, -1, 0)))[0]
                parts.append(lathe('l', [(0, .03), (r*.8, .025), (r, .0), (r, -.10), (0, -.10)], m['lamp'], 24, loc=(h.x, h.y+.01, h.z), rot=(-math.pi/2, 0, 0)))
                parts.append(lathe('l', [(r, .012), (r*1.18, .012), (r*1.18, -.10)], m['black'], 24, loc=(h.x, h.y+.01, h.z), rot=(-math.pi/2, 0, 0)))
    # lower intake + splitter
    parts += q('y', 1, [(-.52, zf[2]+.06), (.52, zf[2]+.06), (.58, zf[2]+.14), (-.58, zf[2]+.14)], m['black'], 20, 3, mirror=False)
    parts.append(box('split', (0, b[1][0]-.12, zf[2]-.015), (zf[1]*1.62, .30, .022), m['black'], .006))
    # rear end
    z1 = zr[4]
    if c['tail'] == 'bars':
        parts += q('y', -1, [(.34, z1-.20), (.80, z1-.20), (.81, z1-.07), (.34, z1-.07)], m['black'], 10, 3)
        for i in range(3):
            x = .37+i*.145
            parts += q('y', -1, [(x, z1-.18), (x+.115, z1-.18), (x+.115, z1-.09), (x, z1-.09)], m['tail'], 4, 2, .012)
    elif c['tail'] == 'rings':
        for x, r in ((.42, .066), (.64, .066)):
            for s in (1, -1):
                h = skin.t.ray_cast(Vector((s*x, -4, z1-.16)), Vector((0, 1, 0)))[0]
                parts.append(lathe('t', [(r*.55, .0), (r*.6, .022), (r*.92, .022), (r, .0), (r, -.10)], m['tail'], 24, loc=(h.x, h.y-.002, h.z), rot=(math.pi/2, 0, 0)))
                parts.append(lathe('t', [(0, .004), (r*.56, .004), (r*.56, -.1)], m['black'], 24, loc=(h.x, h.y-.002, h.z), rot=(math.pi/2, 0, 0)))
    else:
        parts += q('y', -1, [(-.86, z1-.15), (.86, z1-.15), (.86, z1-.075), (-.86, z1-.075)], m['black'], 30, 3, mirror=False)
        parts += q('y', -1, [(-.83, z1-.125), (.83, z1-.125), (.83, z1-.10), (-.83, z1-.10)], m['tail'], 30, 1, .012, False)
    parts += q('y', -1, [(-.25, z1-.36), (.25, z1-.36), (.25, z1-.25), (-.25, z1-.25)], m['plate'], 6, 2, .012, False)
    parts += q('y', -1, [(-.62, zr[2]+.05), (.62, zr[2]+.05), (.66, zr[2]+.13), (-.66, zr[2]+.13)], m['black'], 20, 3, mirror=False)
    for i in range(-3, 4):
        parts.append(box('fin', (i*.13, b[-2][0]+.16, zr[2]+.0), (.012, .22, .09), m['black']))
    for s in (1, -1):
        xs = (.44, .56) if c['rim'] != 'blade' else (.10, .22)
        for x in xs:
            parts.append(lathe('ex', [(.034, -.2), (.040, -.2), (.040, .05), (.032, .05), (.030, -.12), (0, -.12)], m['chrome'], 18,
                               loc=(s*x, b[-1][0]+.02, zr[2]+.07), rot=(math.pi/2, 0, 0)))
    # sills, doors, handles
    ya, yb = c['axles'][0]-c['r']*1.2, c['axles'][1]+c['r']*1.2
    sz = b[5][2]
    for s in (1, -1):
        parts.append(box('sill', (s*b[5][1]*.955, (ya+yb)/2, sz+.03), (.10, (ya-yb)*.98, .06), m['black'], .012))
    zs, zl = b[5][4]-.05, sz+.12
    d0, d1 = k['cowl']-.13, (k['roof_f']+k['roof_r'])/2-.30
    parts += ln('x', 1, [(d0, zs), (d0-.02, .45), (d0-.10, zl), (d1+.12, zl), (d1, .50), (d1+.02, zs)], m['black'])
    parts += q('x', 1, [(d1+.10, zs-.095), (d1+.27, zs-.095), (d1+.27, zs-.07), (d1+.10, zs-.07)], m['black'], 6, 2, .014)
    parts += q('x', 1, [(ya-.02, .52), (ya-.16, .50), (ya-.18, .58), (ya-.02, .62)], m['black'], 4, 3, .004)
    # bumper joints, sill joint, crease, fuel door, tow eye
    fa, ra = c['axles'][0]+c['r']*1.16, c['axles'][1]-c['r']*1.16
    parts += ln('x', 1, [(fa, b[2][3]+.12), (b[2][0]-.02, b[2][3]+.17)], m['black'], .006)
    parts += ln('x', 1, [(ra, b[-3][3]+.12), (b[-3][0]-.10, b[-3][3]+.17)], m['black'], .006)
    parts += ln('x', 1, [(ya, sz+.085), (yb, sz+.085)], m['black'], .006)
    fy, fz = c['axles'][1]+.05, b[-4][4]-.13
    parts += ln('x', 1, [(fy-.07, fz-.06), (fy+.07, fz-.06), (fy+.07, fz+.06), (fy-.07, fz+.06), (fy-.07, fz-.06)], m['black'], .005, )[::2]
    parts += ln('y', -1, [(-.74, z1-.235), (.74, z1-.235)], m['black'], .006, False)
    parts += q('y', 1, [(.40, zf[2]+.20), (.45, zf[2]+.20), (.45, zf[2]+.25), (.40, zf[2]+.25)], m['black'], 2, 2, .006, False)
    # hood / boot shut lines
    hy = b[2][0]
    parts += ln('z', 1, [(.0, hy), (.62, hy-.02), (.72, hy-.35), (.70, k['cowl']+.10)], m['black'])
    if c['rim'] != 'blade':
        parts += ln('z', 1, [(.0, b[-2][0]+.09), (.66, b[-2][0]+.10), (.66, k['tail']+.06)], m['black'])
    if c['scoop']:
        y = k['cowl']+.55
        z = skin.t.ray_cast(Vector((0, y, 4)), Vector((0, 0, -1)))[0].z
        parts.append(box('scoop', (0, y, z+.025), (.52, .55, .08), m['paint'], .03, .86))
        parts.append(box('scoopm', (0, y+.262, z+.03), (.40, .03, .04), m['black'], .006))
    else:
        y = k['cowl']+.45
        for i in range(3):
            parts += q('z', 1, [(.22, y+i*.09), (.46, y+i*.09-.03), (.46, y+i*.09), (.22, y+i*.09+.03)], m['black'], 5, 1, .004)
    # mirrors
    for s in (1, -1):
        y = k['cowl']-.30
        parts.append(box('mir', (s*(k['w_belt']+.20), y, k['belt']+.10), (.20, .10, .12), m['paint'], .03))
        parts.append(box('mirg', (s*(k['w_belt']+.20), y-.052, k['belt']+.10), (.16, .008, .085), m['chrome'], .002))
        parts.append(strut('mirs', (s*(k['w_belt']-.02), y, k['belt']+.02), (s*(k['w_belt']+.14), y, k['belt']+.07), .014, m['black']))
    # calipers sit with the body so they do not spin
    for y in c['axles']:
        for s in (1, -1):
            rr = c['r']*.76
            parts.append(box('cal', (s*(c['track']+c['w']*.03), y-rr*.62, c['r']+rr*.1), (c['w']*.28, rr*.24, rr*.62), m['caliper'], .01))
    # aero
    yt = b[-2][0]
    if c['spoiler'] == 'wing':
        z = k['roof']-.02
        parts.append(box('wing', (0, yt+.10, z), (1.62, .26, .028), m['paint'], .010, rot=(math.radians(8), 0, 0)))
        for s in (1, -1):
            parts.append(box('end', (s*.815, yt+.10, z), (.016, .32, .15), m['black'], .004))
            parts.append(box('leg', (s*.46, yt+.14, (z+b[-3][4])/2), (.018, .12, z-b[-3][4]+.02), m['black']))
    elif c['spoiler'] == 'duck':
        parts.append(box('duck', (0, yt+.10, b[-2][5]+.025), (1.52, .26, .07), m['paint'], .022, .82, rot=(math.radians(-10), 0, 0)))
    elif c['spoiler'] == 'low':
        parts.append(box('low', (0, yt+.09, b[-2][5]+.13), (1.70, .24, .022), m['black'], .008, rot=(math.radians(9), 0, 0)))
        for s in (1, -1):
            parts.append(box('leg', (s*.55, yt+.11, b[-2][5]+.05), (.018, .10, .17), m['black']))
        for i in range(5):
            y = k['roof_r']-.42-i*.17
            z = k['roof']-.05-(k['roof_r']-y)*.26
            parts.append(box('louvre', (0, y, z+.03), (.74-i*.03, .11, .014), m['black'], .004, rot=(math.radians(16), 0, 0)))
    elif c['spoiler'] == 'roof':
        parts.append(box('roofsp', (0, k['roof_r']-.14, k['roof']-.035), (1.16, .34, .035), m['paint'], .014, rot=(math.radians(7), 0, 0)))
    return parts


def wheel(c, m):
    r, w = c['r'], c['w']
    h = w/2
    ax = dict(rot=(0, math.pi/2, 0))
    rr = r*.76
    p = [lathe('tyre', [(rr, -h*.86), (r*.86, -h), (r*.955, -h*.92), (r, -h*.70), (r, -h*.26), (r*.978, -h*.24), (r*.978, -h*.18), (r, -h*.16),
                        (r, h*.16), (r*.978, h*.18), (r*.978, h*.24), (r, h*.26), (r, h*.70), (r*.955, h*.92), (r*.86, h), (rr, h*.86)], m['rubber'], 48, **ax),
         lathe('barrel', [(rr*1.02, h*.88), (rr*.97, h*.90), (rr*.93, h*.72), (rr*.90, -h*.8), (rr*1.02, -h*.88)], m['rim'], 40, **ax),
         lathe('disc', [(0, -h*.10), (rr*.80, -h*.10), (rr*.80, h*.02), (0, h*.02)], m['disc'], 32, **ax),
         lathe('hub', [(rr*.24, h*.1), (rr*.24, h*.62), (rr*.18, h*.74), (0, h*.76)], m['rim'], 20, **ax),
         lathe('cap', [(rr*.10, h*.7), (rr*.10, h*.80), (0, h*.82)], m['chrome'], 16, **ax)]
    n, wid = {'five': (5, .25), 'ten': (10, .10), 'blade': (7, .13)}[c['rim']]
    for i in range(n):
        a = 2*math.pi*i/n
        s = box('sp', (0, 0, 0), (h*.30, rr*wid*2, rr*.80), m['rim'], .008, .74 if c['rim'] == 'five' else .9)
        bake(s, (h*.60, 0, rr*.55), (0, math.radians(7), 0))
        if c['rim'] == 'blade':
            bake(s, (0, 0, 0), (0, 0, math.radians(14)))
        bake(s, (0, 0, 0), (a, 0, 0))
        p.append(s)
    return join(p, 'Wheel')


def build(name):
    police = name.startswith('police')
    reset()
    c = CARS[name]
    m = mats()
    body = loft_body(c, m)
    skin = Skin(body)
    parts = details(c, m, skin)
    cut_wheels(body, c, m)
    cab = cabin(c, m)
    if police:
        k = c['cabin']
        y, z = (k['roof_f']+k['roof_r'])/2, k['roof']+.055
        parts.append(box('bar', (0, y, z-.03), (1.0, .20, .03), m['black'], .008))
        for s, n, col in ((1, 'PoliceRed', (1, .02, .02)), (-1, 'PoliceBlue', (.02, .1, 1))):
            parts.append(box('bar', (s*.27, y, z+.02), (.46, .17, .075), mat(n, col, .15, emit=col, strength=3), .015))
        parts += skin.quad('x', 1, [(.55, .40), (-.75, .40), (-.75, .74), (.55, .74)], mat('Livery', (.85, .86, .88), .35), 26, 8, .0015)
    b = join([body, cab]+parts, 'Body')
    os.makedirs(OUT, exist_ok=True)
    export(os.path.join(OUT, name+'.glb'), [b, wheel(c, m)])


def build_van():
    """Minibus traffic: painted as a Lagos danfo, a cab or a delivery van by the game."""
    reset()
    m = mats()
    P, B, G = m['paint'], m['black'], m['glass']
    p = [box('lo', (0, 0, .72), (1.78, 4.6, .92), P, .09), box('hi', (0, -.18, 1.58), (1.74, 4.1, .92), P, .10, .93),
         box('ws', (0, 1.815, 1.58), (1.50, .06, .62), G, .02, rot=(math.radians(4), 0, 0)), box('rs', (0, -2.18, 1.62), (1.40, .06, .50), G, .02, rot=(math.radians(-3), 0, 0)),
         box('bf', (0, 2.30, .42), (1.80, .12, .22), B, .03), box('br', (0, -2.30, .42), (1.80, .12, .22), B, .03),
         box('gr', (0, 2.305, .80), (.90, .02, .22), B), box('rack', (0, -.3, 2.09), (1.3, 2.6, .03), B)]
    for s in (1, -1):
        p += [box('l', (s*.68, 2.30, .82), (.26, .03, .20), m['lamp'], .008), box('t', (s*.76, -2.31, .95), (.16, .03, .34), m['tail'], .008),
              box('str', (s*.893, 0, .93), (.006, 4.3, .05), B), box('str', (s*.893, 0, .80), (.006, 4.3, .05), B)]
        for y, w in ((1.15, .80), (.20, .86), (-.75, .86), (-1.62, .66)):
            p.append(box('w', (s*.838, y, 1.62), (.04, w, .48), G, .01, rot=(0, -s*math.radians(3.5), 0)))
        for y in (1.45, -1.45):
            p.append(lathe('arch', [(0, 0), (.40, 0), (.40, .02), (0, .02)], B, 24, loc=(s*.875, y, .34), rot=(0, s*math.pi/2, 0)))
    export(os.path.join(OUT, 'van.glb'), [join(p, 'Body'), wheel(dict(r=.33, w=.2, rim='five'), m)])


def write_dims():
    """data/bodies.json: wheel positions for the physics, straight from the same tables."""
    d = {n: dict(wheelbase=round(c['axles'][0]-c['axles'][1], 3), axles=[-c['axles'][0], -c['axles'][1]], track=c['track'], radius=c['r'],
                 length=round(c['body'][0][0]-c['body'][-1][0], 2), height=round(c['cabin']['roof'], 2)) for n, c in CARS.items()}
    with open(os.path.join(OUT, '..', '..', 'data', 'bodies.json'), 'w') as f:
        f.write('{\n'+',\n'.join(f'  {json.dumps(k)}: {json.dumps(v)}' for k, v in d.items())+'\n}\n')


if __name__ == '__main__':
    write_dims()
    for n in sys.argv[1:] or list(CARS)+['van']:
        build_van() if n == 'van' else build(n) if n in CARS else None

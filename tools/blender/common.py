"""Shared bpy helpers for the OUTLAWS asset scripts (Blender 5.x, also `pip install bpy`)."""
import math
import bpy
import bmesh
from mathutils import Vector


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def mat(name, color=(0.5, 0.5, 0.5), rough=0.5, metal=0.0, emit=None, strength=1.0, coat=0.0, alpha=1.0):
    m = bpy.data.materials.get(name)
    if m:
        return m
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = next(n for n in m.node_tree.nodes if n.type == 'BSDF_PRINCIPLED')
    b.inputs['Base Color'].default_value = (*color, 1)
    b.inputs['Roughness'].default_value = rough
    b.inputs['Metallic'].default_value = metal
    b.inputs['Coat Weight'].default_value = coat
    b.inputs['Alpha'].default_value = alpha
    if emit:
        b.inputs['Emission Color'].default_value = (*emit, 1)
        b.inputs['Emission Strength'].default_value = strength
    m.use_backface_culling = True
    return m


def obj_from(name, verts, faces, mats, mat_idx=None, smooth=True):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in verts], [], faces)
    for m in (mats if isinstance(mats, (list, tuple)) else [mats]):
        me.materials.append(m)
    if mat_idx:
        for p, i in zip(me.polygons, mat_idx):
            p.material_index = i
    for p in me.polygons:
        p.use_smooth = smooth
    me.update()
    o = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(o)
    return o


def recalc(o):
    bm = bmesh.new()
    bm.from_mesh(o.data)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(o.data)
    bm.free()


def apply_mod(o, kind, **kw):
    m = o.modifiers.new(kind, kind)
    for k, v in kw.items():
        setattr(m, k, v)
    bpy.context.view_layer.objects.active = o
    with bpy.context.temp_override(object=o, active_object=o, selected_objects=[o]):
        bpy.ops.object.modifier_apply(modifier=m.name)


def smooth_angle(o, deg=35):
    for p in o.data.polygons:
        p.use_smooth = True
    o.data.set_sharp_from_angle(angle=math.radians(deg))


def box(name, c, s, m, bevel=0.0, taper=1.0, rot=(0, 0, 0)):
    """Box centred at c, full size s; `taper` scales the top face."""
    x, y, z = (v / 2 for v in s)
    t = taper
    v = [(-x, -y, -z), (x, -y, -z), (x, y, -z), (-x, y, -z), (-x*t, -y*t, z), (x*t, -y*t, z), (x*t, y*t, z), (-x*t, y*t, z)]
    f = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
    o = obj_from(name, v, f, m, smooth=False)
    if bevel:
        apply_mod(o, 'BEVEL', width=bevel, segments=2)
        smooth_angle(o)
    bake(o, c, rot)
    return o


def bake(o, loc=(0, 0, 0), rot=(0, 0, 0)):
    from mathutils import Euler, Matrix
    o.data.transform(Matrix.Translation(loc) @ Euler(rot).to_matrix().to_4x4())


def lathe(name, prof, m, seg=32, loc=(0, 0, 0), rot=(0, 0, 0), deg=35, ry=1.0):
    """Revolve [(radius, z), ...] around Z. Radius 0 makes a pole."""
    v, f = [], []
    for r, z in prof:
        for i in range(seg):
            a = 2*math.pi*i/seg
            v.append((r*math.cos(a), r*math.sin(a)*ry, z))
    for j in range(len(prof)-1):
        for i in range(seg):
            k = (i+1) % seg
            f.append((j*seg+i, j*seg+k, (j+1)*seg+k, (j+1)*seg+i))
    o = obj_from(name, v, f, m)
    bm = bmesh.new()
    bm.from_mesh(o.data)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
    bmesh.ops.dissolve_degenerate(bm, edges=bm.edges, dist=1e-6)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(o.data)
    bm.free()
    smooth_angle(o, deg)
    bake(o, loc, rot)
    return o


def strut(name, a, b, r, m, seg=6):
    a, b = Vector(a), Vector(b)
    d = b - a
    o = lathe(name, [(0, 0), (r, 0), (r, d.length), (0, d.length)], m, seg)
    q = d.to_track_quat('Z', 'Y').to_matrix().to_4x4()
    from mathutils import Matrix
    o.data.transform(Matrix.Translation(a) @ q)
    return o


def join(objs, name):
    objs = [o for o in objs if o]
    bpy.ops.object.select_all(action='DESELECT')
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    if len(objs) > 1:
        bpy.ops.object.join()
    o = bpy.context.view_layer.objects.active
    o.name = o.data.name = name
    return o


def export(path, objs):
    bpy.ops.object.select_all(action='DESELECT')
    for o in objs:
        o.select_set(True)
    bpy.ops.export_scene.gltf(filepath=path, export_format='GLB', use_selection=True, export_apply=True,
                              export_yup=True, export_tangents=False, export_animations=False)
    tris = sum(len(p.vertices)-2 for o in objs for p in o.data.polygons)
    print(f'{path}: {tris} tris')

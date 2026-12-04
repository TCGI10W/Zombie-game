"""Model + bake real attachment geometry for the weapon viewmodels.

    D:\\blender.exe -b --factory-startup -P tools/build_attachments.py -- [id,id,...]

Every attachment used to be assembled at runtime out of Godot primitives
(BoxMesh / CylinderMesh / SphereMesh) inside ``decorate_viewmodel`` in
``scripts/weapons/weapon_rig_builder.gd``.  This script models them properly in
Blender (bevelled edges, lathed lenses with hoods, knurled turrets, hex bolts,
rail clamps with cross bolts) and bakes a PBR atlas for each one with the same
CPU-only 1-sample Cycles data passes + numpy compositing that
``tools/bake_weapon_textures.py`` uses.

Outputs
    assets/models/attachments/<id>.gltf + .bin
    assets/models/attachments/textures/<id>_albedo.jpg / _normal.jpg / _orm.jpg
    assets/models/attachments/attachments.json   (manifest, merged per id)

Conventions
    Blender: +Y = muzzle direction, +Z = up, +X = right.
    glTF export (Y-up) maps that to Godot: X = X, Y = Z_blender, Z = -Y_blender.

    Every model's ORIGIN is the point the runtime used for the attachment's
    main primitive node, so ``decorate_viewmodel`` can drop the model exactly
    where the primitive stack used to go:
      optics      origin = top of the rail, x = 0, at the optic centre along
                  the barrel.  The sight line runs along -Z (Godot) through
                  the origin + (0, sight_height, 0).
      tac_laser   origin = centre of the old ``LaserPod`` box
      flashlight  origin = centre of the old ``FlashBody`` cylinder
      foregrip / quickdraw  origin = centre of the old ``ForegripBase`` box
      suppressor  origin = centre of the old ``Suppressor`` cylinder

    Parts that must keep the primitive's exact numbers (reticles, lenses, the
    laser emitter, the flashlight lens) are built from the Godot-space numbers
    of the old primitive code and converted, so nothing in the aim-down-sights
    alignment can drift.

Run one Blender process at a time; each attachment takes a few seconds to
model and roughly a minute to bake.
"""

import json
import math
import os
import sys
import time

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCAN_DIR = os.path.join(ROOT, "tools", "bake_scans")
OUT_DIR = os.path.join(ROOT, "assets", "models", "attachments")
TEX_DIR = os.path.join(OUT_DIR, "textures")
MANIFEST = os.path.join(OUT_DIR, "attachments.json")

# Blender (x, y, z) -> Godot (x, z, -y)
M_BG = Matrix(((1.0, 0.0, 0.0), (0.0, 0.0, 1.0), (0.0, -1.0, 0.0)))


def g2b(v):
    """Godot-space vector -> Blender space."""
    return Vector((v[0], -v[2], v[1]))


def g2b_size(s):
    """Godot-space box size -> Blender box size."""
    return (s[0], s[2], s[1])


def g2b_rot(rx=0.0, ry=0.0, rz=0.0):
    """Godot single-axis rotation -> Blender 3x3 matrix.

    Only one component is ever non-zero for the parts that have to match the
    primitive transforms exactly, so the Euler order does not matter here.
    """
    rg = Matrix.Identity(3)
    if rx:
        rg = Matrix.Rotation(rx, 3, "X")
    elif ry:
        rg = Matrix.Rotation(ry, 3, "Y")
    elif rz:
        rg = Matrix.Rotation(rz, 3, "Z")
    return M_BG.transposed() @ rg @ M_BG


# --------------------------------------------------------------- materials ---

ROLES = ["body", "steel", "poly", "rubber", "wrap", "red", "mark", "brass"]

# scan / scale / base / rough / metal / wear / wearcol / wrough / wmetal / dirt
ROLE_DEF = {
    "body": dict(scan="Metal046B", scale=11.0, base=(0.050, 0.052, 0.058), rough=0.50, metal=0.86,
                 wear=0.95, wearcol=(0.60, 0.61, 0.63), wrough=0.28, wmetal=1.0, dirt=0.9, disp=0.45, var=0.07),
    "steel": dict(scan="Metal032", scale=9.0, base=(0.150, 0.155, 0.165), rough=0.34, metal=0.93,
                  wear=0.70, wearcol=(0.70, 0.71, 0.73), wrough=0.20, wmetal=1.0, dirt=0.9, disp=0.30, var=0.05),
    "poly": dict(scan="Plastic010", scale=11.0, base=(0.042, 0.043, 0.047), rough=0.66, metal=0.0,
                 wear=0.55, wearcol=(0.19, 0.19, 0.20), wrough=0.80, wmetal=0.0, dirt=0.9, disp=0.40, var=0.07),
    "rubber": dict(scan="Rubber004", scale=18.0, base=(0.028, 0.028, 0.030), rough=0.90, metal=0.0,
                   wear=0.40, wearcol=(0.12, 0.12, 0.13), wrough=0.95, wmetal=0.0, dirt=0.9, disp=0.85, var=0.05),
    "wrap": dict(scan="Rubber004", scale=26.0, base=(0.088, 0.084, 0.076), rough=0.95, metal=0.0,
                 wear=0.25, wearcol=(0.20, 0.19, 0.17), wrough=0.98, wmetal=0.0, dirt=1.0, disp=0.95, var=0.09),
    "red": dict(scan="Plastic010", scale=11.0, base=(0.480, 0.045, 0.035), rough=0.42, metal=0.0,
                wear=0.55, wearcol=(0.66, 0.64, 0.62), wrough=0.56, wmetal=0.5, dirt=0.9, disp=0.30, var=0.06),
    "mark": dict(scan="Plastic010", scale=14.0, base=(0.800, 0.780, 0.720), rough=0.72, metal=0.0,
                 wear=0.25, wearcol=(0.90, 0.88, 0.82), wrough=0.82, wmetal=0.0, dirt=0.7, disp=0.10, var=0.03),
    "brass": dict(scan="Metal032", scale=9.0, base=(0.760, 0.540, 0.230), rough=0.30, metal=1.0,
                  wear=0.50, wearcol=(0.94, 0.80, 0.50), wrough=0.20, wmetal=1.0, dirt=0.9, disp=0.25, var=0.05),
}

ROLE_COLORS = {
    "body": (0.06, 0.06, 0.07, 1.0), "steel": (0.20, 0.21, 0.22, 1.0), "poly": (0.05, 0.05, 0.06, 1.0),
    "rubber": (0.03, 0.03, 0.03, 1.0), "wrap": (0.09, 0.09, 0.08, 1.0), "red": (0.50, 0.05, 0.04, 1.0),
    "mark": (0.80, 0.78, 0.72, 1.0), "brass": (0.78, 0.56, 0.22, 1.0),
}


def role_mat(role):
    name = "ATT_" + role
    m = bpy.data.materials.get(name)
    if m is None:
        m = bpy.data.materials.new(name)
        m.use_nodes = True
        b = m.node_tree.nodes.get("Principled BSDF")
        b.inputs["Base Color"].default_value = ROLE_COLORS[role]
        b.inputs["Metallic"].default_value = 1.0 if role in ("body", "steel", "brass") else 0.0
        b.inputs["Roughness"].default_value = 0.5
    return m


# ------------------------------------------------------------ bmesh helpers ---

PARTS = []  # (object, node_name)


def _ax(axis, u, v, t):
    if axis == "Y":
        return (u, t, v)
    if axis == "Z":
        return (u, v, t)
    return (t, u, v)


def lathe(profile, seg=32, axis="Y", off=(0.0, 0.0, 0.0), loop=False, direction=1.0):
    """Surface of revolution.  profile = [(radius, axial_position), ...]."""
    profile = [(r, t * direction) for r, t in profile]
    bm = bmesh.new()
    rings = []
    for r, t in profile:
        if r <= 1e-7:
            rings.append([bm.verts.new(_ax(axis, 0.0, 0.0, t))])
        else:
            rings.append([bm.verts.new(_ax(axis, r * math.cos(2.0 * math.pi * i / seg),
                                           r * math.sin(2.0 * math.pi * i / seg), t))
                          for i in range(seg)])
    pairs = list(zip(rings, rings[1:]))
    if loop:
        pairs.append((rings[-1], rings[0]))
    for a, b in pairs:
        if len(a) == 1 and len(b) == 1:
            continue
        for j in range(seg):
            k = (j + 1) % seg
            if len(a) == 1:
                bm.faces.new((a[0], b[k], b[j]))
            elif len(b) == 1:
                bm.faces.new((a[j], a[k], b[0]))
            else:
                bm.faces.new((a[j], a[k], b[k], b[j]))
    if not loop:
        if len(rings[0]) > 1:
            bm.faces.new(list(reversed(rings[0])))
        if len(rings[-1]) > 1:
            bm.faces.new(rings[-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    bmesh.ops.translate(bm, verts=bm.verts[:], vec=Vector(off))
    return bm


def tube(r_out, r_in, t0, t1, seg=32, axis="Y", off=(0.0, 0.0, 0.0), chamfer=0.0):
    """Hollow cylinder (closed solid) with optional end chamfers."""
    if chamfer > 0.0:
        prof = [(r_in, t0), (r_out - chamfer, t0), (r_out, t0 + chamfer),
                (r_out, t1 - chamfer), (r_out - chamfer, t1), (r_in, t1)]
    else:
        prof = [(r_in, t0), (r_out, t0), (r_out, t1), (r_in, t1)]
    return lathe(prof, seg=seg, axis=axis, off=off, loop=True)


def knurl(r, depth, teeth, t0, t1, axis="Y", off=(0.0, 0.0, 0.0), direction=1.0):
    """Solid cylinder with square knurl teeth around the circumference."""
    bm = bmesh.new()
    n = teeth * 4
    t0 *= direction
    t1 *= direction

    def ring(t):
        vs = []
        for i in range(n):
            a = 2.0 * math.pi * i / n
            rr = r - depth if (i % 4) in (2, 3) else r
            vs.append(bm.verts.new(_ax(axis, rr * math.cos(a), rr * math.sin(a), t)))
        return vs

    a0 = ring(t0)
    a1 = ring(t1)
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((a0[i], a0[j], a1[j], a1[i]))
    bm.faces.new(a0)
    bm.faces.new(list(reversed(a1)))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    bmesh.ops.translate(bm, verts=bm.verts[:], vec=Vector(off))
    return bm


def box(sx, sy, sz, cx=0.0, cy=0.0, cz=0.0):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    bmesh.ops.scale(bm, verts=bm.verts[:], vec=Vector((sx, sy, sz)))
    bmesh.ops.translate(bm, verts=bm.verts[:], vec=Vector((cx, cy, cz)))
    return bm


def gbox(size_g, pos_g, rot_g=(0.0, 0.0, 0.0)):
    """Box given in Godot space (size, position, single-axis rotation)."""
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    bmesh.ops.scale(bm, verts=bm.verts[:], vec=Vector(g2b_size(size_g)))
    if any(rot_g):
        bmesh.ops.rotate(bm, verts=bm.verts[:], cent=(0.0, 0.0, 0.0), matrix=g2b_rot(*rot_g))
    bmesh.ops.translate(bm, verts=bm.verts[:], vec=g2b(pos_g))
    return bm


def gsphere(radius, pos_g, seg=12):
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=seg, v_segments=max(6, seg // 2), radius=radius)
    bmesh.ops.translate(bm, verts=bm.verts[:], vec=g2b(pos_g))
    return bm


def prism(pts, a0, a1, plane="XZ"):
    """Extrude a closed 2D outline.  plane XZ -> along Y, YZ -> along X, XY -> along Z.

    The end caps are triangulated straight away: concave outlines (window
    frames, retainer rings) would otherwise survive the bevel modifier as a
    many-vertex n-gon that polyfill cannot tessellate without holes.
    """
    bm = bmesh.new()

    def mk(p, a):
        if plane == "XZ":
            return (p[0], a, p[1])
        if plane == "YZ":
            return (a, p[0], p[1])
        return (p[0], p[1], a)

    r0 = [bm.verts.new(mk(p, a0)) for p in pts]
    r1 = [bm.verts.new(mk(p, a1)) for p in pts]
    n = len(pts)
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((r0[i], r0[j], r1[j], r1[i]))
    caps = [bm.faces.new(r0), bm.faces.new(list(reversed(r1)))]
    bmesh.ops.triangulate(bm, faces=caps)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    return bm


def prism_multi(outline, pieces, a0, a1, plane="XZ"):
    """Extrude a closed outline whose caps are given as an explicit list of
    convex index polygons into ``outline``.

    A concave n-gon cap does not survive the bevel modifier: the modifier
    re-tessellates the cap and spills triangles across the notch (a visible
    backfacing wedge).  Emitting the caps as convex pieces that share the
    outline's vertices keeps the solid manifold and the bevel clean.
    """
    bm = bmesh.new()

    def mk(p, a):
        if plane == "XZ":
            return (p[0], a, p[1])
        if plane == "YZ":
            return (a, p[0], p[1])
        return (p[0], p[1], a)

    r0 = [bm.verts.new(mk(p, a0)) for p in outline]
    r1 = [bm.verts.new(mk(p, a1)) for p in outline]
    n = len(outline)
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((r0[i], r0[j], r1[j], r1[i]))
    for piece in pieces:
        bm.faces.new([r0[i] for i in piece])
        bm.faces.new([r1[i] for i in reversed(piece)])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    return bm


def u_frame(hw_out, hw_in, z_bot, z_top, z_top_in, r_out=0.0035, r_in=0.0025, n=5):
    """Inverted-U outline (x, z) of a hooded window frame plus the convex cap
    pieces that tile it.  Use with ``prism_multi``."""
    pts = [(-hw_out, z_bot)]
    cx, cz = -hw_out + r_out, z_top - r_out
    for k in range(n + 1):
        a = math.pi - (math.pi * 0.5) * k / n
        pts.append((cx + r_out * math.cos(a), cz + r_out * math.sin(a)))
    cx, cz = hw_out - r_out, z_top - r_out
    for k in range(n + 1):
        a = math.pi * 0.5 - (math.pi * 0.5) * k / n
        pts.append((cx + r_out * math.cos(a), cz + r_out * math.sin(a)))
    pts.append((hw_out, z_bot))
    pts.append((hw_in, z_bot))
    cx, cz = hw_in - r_in, z_top_in - r_in
    for k in range(n + 1):
        a = (math.pi * 0.5) * k / n
        pts.append((cx + r_in * math.cos(a), cz + r_in * math.sin(a)))
    cx, cz = -hw_in + r_in, z_top_in - r_in
    for k in range(n + 1):
        a = math.pi * 0.5 + (math.pi * 0.5) * k / n
        pts.append((cx + r_in * math.cos(a), cz + r_in * math.sin(a)))
    pts.append((-hw_in, z_bot))

    o_l, o_r = 1, n + 2            # outer left / right arc start indices
    i_r, i_l = 2 * n + 5, 3 * n + 6  # inner right / left arc start indices
    last = 4 * n + 7
    pieces = [
        [0, o_l, i_l + n, last],                    # left wall
        [2 * n + 3, 2 * n + 4, i_r, o_r + n],       # right wall
        [o_l + n, o_r, i_r + n, i_l],               # top plate
    ]
    for j in range(n):
        pieces.append([o_l + j, o_l + j + 1, i_l + (n - j - 1), i_l + (n - j)])
        pieces.append([o_r + j, o_r + j + 1, i_r + (n - j - 1), i_r + (n - j)])
    return pts, pieces


def rect_frame(hw_out, hz_out, hw_in, hz_in, n=3, r=0.0012):
    """Rectangular ring outline (x, z) centred on the origin."""
    def rounded(hw, hz):
        out = []
        for cx, cz, a0 in ((hw - r, hz - r, 0.0), (-hw + r, hz - r, math.pi * 0.5),
                           (-hw + r, -hz + r, math.pi), (hw - r, -hz + r, math.pi * 1.5)):
            for k in range(n + 1):
                a = a0 + (math.pi * 0.5) * k / n
                out.append((cx + r * math.cos(a), cz + r * math.sin(a)))
        return out
    return rounded(hw_out, hz_out) + list(reversed(rounded(hw_in, hz_in)))


def screw(r, h, axis="Z", off=(0.0, 0.0, 0.0), hexhead=False, recess=True, direction=1.0):
    """Bolt head with a chamfered rim and a recessed socket."""
    seg = 6 if hexhead else 14
    prof = [(r * 0.86, 0.0), (r, h * 0.18), (r, h * 0.82), (r * 0.86, h)]
    if recess:
        prof += [(r * 0.56, h), (r * 0.50, h * 0.45), (0.0, h * 0.45)]
    else:
        prof += [(0.0, h)]
    return lathe(prof, seg=seg, axis=axis, off=off, direction=direction)


def stud(r, h, surf, axis, direction=1.0, hexhead=False, recess=True, sink=0.0003):
    """Bolt head sitting on the surface point ``surf`` and pointing outwards."""
    o = list(surf)
    o["XYZ".index(axis)] -= direction * sink
    return screw(r, h, axis=axis, off=tuple(o), hexhead=hexhead, recess=recess, direction=direction)


def boss(profile, seg, surf, axis, direction=1.0, sink=0.0003):
    """Lathe part sitting on the surface point ``surf`` and pointing outwards."""
    o = list(surf)
    o["XYZ".index(axis)] -= direction * sink
    return lathe(profile, seg=seg, axis=axis, off=tuple(o), direction=direction)


def add(bm, node="Body", role="body", bevel=0.0004, seg=2, angle=35.0):
    if CHECK:
        bm.edges.ensure_lookup_table()
        open_e = [e for e in bm.edges if len(e.link_faces) != 2]
        if open_e:
            print("  RAWOPEN node=%s faces=%d open_edges=%d" % (node, len(bm.faces), len(open_e)))
    me = bpy.data.meshes.new(node + "_part")
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new(node + "_part", me)
    bpy.context.scene.collection.objects.link(ob)
    me.materials.append(role_mat(role))
    if bevel > 0.0:
        md = ob.modifiers.new("bev", "BEVEL")
        md.width = bevel
        md.segments = seg
        md.limit_method = "ANGLE"
        md.angle_limit = math.radians(angle)
        md.harden_normals = True
        md.miter_outer = "MITER_SHARP"
    for p in me.polygons:
        p.use_smooth = True
    wn = ob.modifiers.new("wn", "WEIGHTED_NORMAL")
    wn.keep_sharp = True
    PARTS.append((ob, node))
    return ob


# -------------------------------------------------------------- finalising ---

def bake_obj(ob):
    dg = bpy.context.evaluated_depsgraph_get()
    me = bpy.data.meshes.new_from_object(ob.evaluated_get(dg), preserve_all_data_layers=True, depsgraph=dg)
    me.transform(ob.matrix_world)
    return me


CHECK = os.environ.get("ATT_CHECK") == "1"


def _check_part(me, tag):
    """Debug: report inverted or open shells in one part (ATT_CHECK=1)."""
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    bm.faces.ensure_lookup_table()
    seen = set()
    bad = 0
    for f in bm.faces:
        if f.index in seen:
            continue
        stack = [f]
        comp = []
        seen.add(f.index)
        while stack:
            g = stack.pop()
            comp.append(g)
            for e in g.edges:
                for h in e.link_faces:
                    if h.index not in seen:
                        seen.add(h.index)
                        stack.append(h)
        vol = 0.0
        open_e = 0
        for g in comp:
            vs = [v.co for v in g.verts]
            for i in range(1, len(vs) - 1):
                vol += vs[0].dot(vs[i].cross(vs[i + 1]))
            for e in g.edges:
                if len(e.link_faces) != 2:
                    open_e += 1
        if vol < 0.0 or open_e:
            c = sum((g.calc_center_median() for g in comp), Vector()) / len(comp)
            print("  CHECK %s faces=%d vol=%.3e open=%d ctr=(%.4f %.4f %.4f)" % (
                tag, len(comp), vol / 6.0, open_e, c.x, c.y, c.z))
            bad += 1
    print("  CHECKED %s shells=%d bad=%d" % (tag, len(seen), bad))
    bm.free()
    return bad


def _check_joined(ob):
    """Debug: winding / hole report on a joined node mesh (ATT_CHECK=1)."""
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    bm.faces.ensure_lookup_table()
    bad = 0
    for e in bm.edges:
        lf = e.link_faces
        if len(lf) != 2:
            continue
        d = []
        for f in lf:
            for l in f.loops:
                if l.edge == e:
                    d.append(l.vert.index)
                    break
        if len(d) == 2 and d[0] == d[1]:
            bad += 1
            c = (lf[0].calc_center_median() + lf[1].calc_center_median()) * 0.5
            print("  WIND %s at (%.4f %.4f %.4f)" % (ob.name, c.x, c.y, c.z))
    holes = [e for e in bm.edges if len(e.link_faces) == 1]
    print("  JOINED %s tris=%d bad_winding=%d hole_edges=%d" % (
        ob.name, len(bm.faces), bad, len(holes)))
    for e in holes[:20]:
        c = (e.verts[0].co + e.verts[1].co) * 0.5
        print("    HOLE at (%.4f %.4f %.4f) len=%.4f" % (c.x, c.y, c.z, e.calc_length()))
    bm.free()


def join_node(name, objs):
    bm = bmesh.new()
    mats = []
    for ob in objs:
        me = bake_obj(ob)
        if CHECK:
            _check_part(me, ob.name)
        remap = {}
        for i, m in enumerate(me.materials):
            if m is None:
                m = role_mat("body")
            if m.name not in [x.name for x in mats]:
                mats.append(m)
            remap[i] = [x.name for x in mats].index(m.name)
        for p in me.polygons:
            p.material_index = remap.get(p.material_index, 0)
        bm.from_mesh(me)
        bpy.data.meshes.remove(me)
    ngons = [f for f in bm.faces if len(f.verts) > 4]
    if ngons:
        bmesh.ops.triangulate(bm, faces=ngons)
    out = bpy.data.meshes.new(name)
    bm.to_mesh(out)
    bm.free()
    for m in mats:
        out.materials.append(m)
    ob = bpy.data.objects.new(name, out)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def finalize():
    """Join every part into its node object.  Returns {node_name: object}."""
    groups = {}
    for ob, node in PARTS:
        groups.setdefault(node, []).append(ob)
    made = {}
    for node, objs in groups.items():
        made[node] = join_node(node, objs)
    for ob, _n in PARTS:
        bpy.data.objects.remove(ob, do_unlink=True)
    PARTS.clear()
    return made


def unwrap(objs):
    meshes = [o for o in objs if o.type == "MESH"]
    if not meshes:
        return
    bpy.ops.object.select_all(action="DESELECT")
    for o in meshes:
        o.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(66.0), island_margin=0.004, area_weight=0.0)
    bpy.ops.uv.select_all(action="SELECT")
    bpy.ops.uv.pack_islands(margin=0.004)
    bpy.ops.object.mode_set(mode="OBJECT")
    for o in meshes:
        o.select_set(False)


def bounds(objs):
    lo = Vector((1e9, 1e9, 1e9))
    hi = Vector((-1e9, -1e9, -1e9))
    for o in objs:
        for c in o.bound_box:
            w = o.matrix_world @ Vector(c)
            lo = Vector((min(lo.x, w.x), min(lo.y, w.y), min(lo.z, w.z)))
            hi = Vector((max(hi.x, w.x), max(hi.y, w.y), max(hi.z, w.z)))
    return lo, hi


def tri_count(objs):
    return sum(sum(len(p.vertices) - 2 for p in o.data.polygons) for o in objs if o.type == "MESH")


# ------------------------------------------------------------------ baking ---

_scan_cache = {}


def load_scan(name):
    if name in _scan_cache:
        return _scan_cache[name]
    out = []
    for fn in ("color.jpg", "rough.jpg", "disp.jpg"):
        path = os.path.join(SCAN_DIR, name, fn)
        img = bpy.data.images.load(path)
        img.colorspace_settings.name = "Non-Color"
        w, h = img.size
        buf = np.empty(w * h * 4, dtype=np.float32)
        img.pixels.foreach_get(buf)
        out.append(blur3(buf.reshape(h, w, 4)[:, :, :3].copy()))
        bpy.data.images.remove(img)
    color, rough, disp = out
    mean = np.maximum(color.reshape(-1, 3).mean(axis=0), 1e-4)
    _scan_cache[name] = (color / mean, np.clip(rough, 0.0, 1.0), disp)
    return _scan_cache[name]


def blur3(a):
    a = (np.roll(a, 1, 0) + a + np.roll(a, -1, 0)) / 3.0
    a = (np.roll(a, 1, 1) + a + np.roll(a, -1, 1)) / 3.0
    return a


def box_blur(a, r, passes=2):
    for _ in range(passes):
        for ax in (0, 1):
            acc = np.zeros_like(a)
            for k in range(-r, r + 1):
                acc += np.roll(a, k, ax)
            a = acc / float(2 * r + 1)
    return a


def sample(tex, u, v):
    t = tex.shape[0]
    x = u * t
    y = v * t
    x0 = np.floor(x).astype(np.int64)
    y0 = np.floor(y).astype(np.int64)
    fx = (x - x0).astype(np.float32)[:, None]
    fy = (y - y0).astype(np.float32)[:, None]
    x0 %= t
    y0 %= t
    x1 = (x0 + 1) % t
    y1 = (y0 + 1) % t
    return (tex[y0, x0] * (1.0 - fx) + tex[y0, x1] * fx) * (1.0 - fy) + \
           (tex[y1, x0] * (1.0 - fx) + tex[y1, x1] * fx) * fy


def triplanar(tex, pos, nrm, scale, sharp=4.0):
    w = np.abs(nrm) ** sharp
    w /= np.maximum(w.sum(axis=1, keepdims=True), 1e-6)
    px = pos[:, 0] * scale
    py = pos[:, 1] * scale
    pz = pos[:, 2] * scale
    return (sample(tex, py, pz) * w[:, 0:1] + sample(tex, px, pz) * w[:, 1:2] +
            sample(tex, px, py) * w[:, 2:3])


def _hash3(ix, iy, iz, seed):
    n = (ix * 374761393 + iy * 668265263 + iz * 2147483647 + seed * 1274126177) & 0xFFFFFFFF
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    n = n ^ (n >> 16)
    return (n & 0xFFFF).astype(np.float32) / 65535.0


def vnoise(pos, freq, seed=0):
    p = pos * freq
    i = np.floor(p).astype(np.int64)
    f = (p - i).astype(np.float32)
    f = f * f * (3.0 - 2.0 * f)
    ix, iy, iz = i[:, 0], i[:, 1], i[:, 2]
    out = np.zeros(pos.shape[0], dtype=np.float32)
    for dx in (0, 1):
        for dy in (0, 1):
            for dz in (0, 1):
                wx = f[:, 0] if dx else 1.0 - f[:, 0]
                wy = f[:, 1] if dy else 1.0 - f[:, 1]
                wz = f[:, 2] if dz else 1.0 - f[:, 2]
                out += wx * wy * wz * _hash3(ix + dx, iy + dy, iz + dz, seed)
    return out


def fbm(pos, freq, seed=0, octaves=4):
    out = np.zeros(pos.shape[0], dtype=np.float32)
    amp = 0.5
    tot = 0.0
    for o in range(octaves):
        out += amp * vnoise(pos, freq * (2.0 ** o), seed + o * 17)
        tot += amp
        amp *= 0.5
    return out / tot


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / max(e1 - e0, 1e-9), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def srgb_encode(x):
    x = np.clip(x, 0.0, 1.0)
    return np.where(x <= 0.0031308, x * 12.92, 1.055 * np.power(x, 1.0 / 2.4) - 0.055)


def read_pixels(img):
    w, h = img.size
    buf = np.empty(w * h * 4, dtype=np.float32)
    img.pixels.foreach_get(buf)
    return buf.reshape(h, w, 4)


def new_image(name, size):
    return bpy.data.images.new(name, size, size, alpha=False, float_buffer=True, is_data=True)


def setup_material(mat, role_idx, img):
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    emi = nt.nodes.new("ShaderNodeEmission")
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    rgb = nt.nodes.new("ShaderNodeRGB")
    rgb.outputs[0].default_value = ((role_idx + 1) / 16.0, 1.0, 0.0, 1.0)
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = img
    nt.links.new(emi.outputs[0], out.inputs[0])
    nt.nodes.active = tex
    for n in nt.nodes:
        n.select = False
    tex.select = True
    return dict(nt=nt, emi=emi, geo=geo, rgb=rgb, tex=tex)


def set_pass(mats, img, mode):
    for m in mats:
        nt = m["nt"]
        for l in list(m["emi"].inputs[0].links):
            nt.links.remove(l)
        src = m["geo"].outputs["Position"] if mode == "pos" else m["rgb"].outputs[0]
        nt.links.new(src, m["emi"].inputs[0])
        m["tex"].image = img
        nt.nodes.active = m["tex"]


def grad(a, valid):
    r = np.roll(a, -1, 1)
    l = np.roll(a, 1, 1)
    ok = valid & np.roll(valid, -1, 1) & np.roll(valid, 1, 1)
    du = np.where(ok[..., None], (r - l) * 0.5, 0.0)
    u = np.roll(a, -1, 0)
    d = np.roll(a, 1, 0)
    ok = valid & np.roll(valid, -1, 0) & np.roll(valid, 1, 0)
    dv = np.where(ok[..., None], (u - d) * 0.5, 0.0)
    return du, dv


def bake_textures(aid, objs, size=1024, orm_size=512, samples=24):
    """CPU-only Cycles data passes composited into albedo / normal / ORM."""
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 1
    scene.cycles.use_denoising = False
    scene.cycles.use_adaptive_sampling = False
    if scene.world is None:
        scene.world = bpy.data.worlds.new("BakeWorld")
    scene.world.light_settings.distance = 0.05

    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]

    mats = []
    seen = set()
    for ob in objs:
        for slot in ob.material_slots:
            mat = slot.material
            if mat is None or mat.name in seen:
                continue
            seen.add(mat.name)
            role = mat.name[4:] if mat.name.startswith("ATT_") else "body"
            if role not in ROLES:
                role = "body"
            mats.append(setup_material(mat, ROLES.index(role), None))

    bk = scene.render.bake
    bk.use_selected_to_active = False
    bk.use_clear = False
    bk.margin = 3
    bk.margin_type = "EXTEND"
    bk.target = "IMAGE_TEXTURES"

    def run(kind, name, mode=None):
        img = new_image(name, size)
        if mode:
            set_pass(mats, img, mode)
        else:
            for m in mats:
                m["tex"].image = img
                m["nt"].nodes.active = m["tex"]
        bpy.ops.object.bake(type=kind)
        arr = read_pixels(img)[:, :, :3].copy()
        bpy.data.images.remove(img)
        return arr

    pos = run("EMIT", "bk_pos", "pos")
    role = run("EMIT", "bk_role", "role")
    scene.world.light_settings.distance = 0.010
    bk.normal_space = "OBJECT"
    nrm = run("NORMAL", "bk_nrm") * 2.0 - 1.0
    ln = np.linalg.norm(nrm, axis=2, keepdims=True)
    nrm = np.where(ln > 1e-4, nrm / np.maximum(ln, 1e-6), np.array([0.0, 0.0, 1.0], dtype=np.float32))
    scene.cycles.samples = samples
    ao_fine = run("AO", "bk_ao_fine")
    scene.world.light_settings.distance = 0.05
    ao_wide = run("AO", "bk_ao_wide")
    scene.cycles.samples = 1
    ao = np.clip(0.60 * ao_fine[:, :, 0] + 0.40 * ao_wide[:, :, 0], 0.0, 1.0)

    valid = role[:, :, 1] > 0.5
    role_idx = np.clip(np.rint(role[:, :, 0] * 16.0).astype(np.int64) - 1, 0, len(ROLES) - 1)

    pdu, pdv = grad(pos, valid)
    ndu, ndv = grad(nrm, valid)
    lu = np.maximum((pdu * pdu).sum(axis=2), 1e-12)
    lv = np.maximum((pdv * pdv).sum(axis=2), 1e-12)
    curv = (ndu * pdu).sum(axis=2) / lu + (ndv * pdv).sum(axis=2) / lv
    curv = box_blur(np.where(valid, curv, 0.0), 1, 1)
    texel = np.sqrt(0.5 * (lu + lv))
    texel = np.where(valid, texel, float(np.median(texel[valid])) if valid.any() else 1e-3)

    ys, xs = np.where(valid)
    flat_pos = pos[ys, xs]
    flat_nrm = nrm[ys, xs]
    flat_role = role_idx[ys, xs]
    flat_ao = ao[ys, xs]
    flat_curv = curv[ys, xs]

    cav = smoothstep(30.0, 260.0, -flat_curv)
    occl = smoothstep(0.38, 0.96, 1.0 - flat_ao)
    grime_n = fbm(flat_pos, 120.0, 7, 3)
    wear_n = fbm(flat_pos, 200.0, 3, 4)
    patch_n = fbm(flat_pos, 30.0, 11, 3)
    dirt = np.clip((cav * 0.70 + occl * 0.85) * (0.40 + 0.90 * grime_n), 0.0, 1.0)
    edge = smoothstep(60.0, 420.0, flat_curv)
    wear = np.clip(edge * (0.35 + 1.1 * wear_n) * (0.55 + 0.9 * patch_n), 0.0, 1.0)

    alb = np.zeros((ys.size, 3), dtype=np.float32)
    rgh = np.zeros(ys.size, dtype=np.float32)
    mtl = np.zeros(ys.size, dtype=np.float32)
    hgt = np.zeros(ys.size, dtype=np.float32)

    for ri, rname in enumerate(ROLES):
        sel = np.where(flat_role == ri)[0]
        if sel.size == 0:
            continue
        d = ROLE_DEF[rname]
        p = flat_pos[sel]
        n = flat_nrm[sel]
        color, srough, sdisp = load_scan(d["scan"])
        det = np.clip(triplanar(color, p, n, d["scale"]), 0.30, 1.85)
        r_scan = triplanar(srough, p, n, d["scale"])[:, 0]
        h_scan = triplanar(sdisp, p, n, d["scale"])[:, 0]
        w = wear[sel] * d["wear"]
        g = dirt[sel] * d["dirt"]
        var = 1.0 + (fbm(p, 20.0, 23 + ri, 3) - 0.5) * 2.0 * d["var"]
        base = np.array(d["base"], dtype=np.float32)[None, :] * det * var[:, None]
        wcol = np.array(d["wearcol"], dtype=np.float32)[None, :]
        a = base * (1.0 - w[:, None]) + wcol * w[:, None]
        grime_col = np.array([0.030, 0.026, 0.022], dtype=np.float32)[None, :]
        a = a * (1.0 - 0.50 * g[:, None]) + grime_col * (0.50 * g[:, None])
        r = d["rough"] * (0.72 + 0.56 * r_scan)
        r = r * (1.0 - w) + d["wrough"] * w
        r = np.clip(r + 0.30 * g, 0.04, 1.0)
        m = np.full(sel.size, d["metal"], dtype=np.float32)
        m = m * (1.0 - w) + d["wmetal"] * w
        m = np.clip(m * (1.0 - 0.60 * g), 0.0, 1.0)
        h = h_scan * d["disp"] - w * 0.55 + g * 0.18
        h += (fbm(p, 900.0, 41 + ri, 3) - 0.5) * 0.22
        h += (fbm(p, 320.0, 61 + ri, 2) - 0.5) * 0.12
        alb[sel] = a
        rgh[sel] = r
        mtl[sel] = m
        hgt[sel] = h

    def to_img(flat, fill):
        arr = np.full((size, size, 3), fill, dtype=np.float32)
        arr[ys, xs] = flat
        return arr

    alb_img = to_img(alb, np.array([0.06, 0.06, 0.07], dtype=np.float32))
    rgh_img = to_img(np.repeat(rgh[:, None], 3, axis=1), 0.6)
    mtl_img = to_img(np.repeat(mtl[:, None], 3, axis=1), 0.0)
    ao_img = to_img(np.repeat(flat_ao[:, None], 3, axis=1), 1.0)
    hgt_img = to_img(np.repeat(hgt[:, None], 3, axis=1), 0.0)

    gdu, gdv = grad(hgt_img, valid.copy())
    slope_u = gdu[:, :, 0] / np.maximum(texel, 1e-5)
    slope_v = gdv[:, :, 0] / np.maximum(texel, 1e-5)
    mag = np.abs(slope_u[valid]) + np.abs(slope_v[valid])
    ref = float(np.percentile(mag, 92.0)) if mag.size else 1.0
    k = 0.95 / max(ref, 1e-9)
    nx = -slope_u * k
    ny = -slope_v * k
    il = 1.0 / np.sqrt(nx * nx + ny * ny + 1.0)
    nmap = np.stack([nx * il * 0.5 + 0.5, ny * il * 0.5 + 0.5, il * 0.5 + 0.5], axis=2)
    nmap[~valid] = (0.5, 0.5, 1.0)

    os.makedirs(TEX_DIR, exist_ok=True)

    def save(arr, suffix, res, quality):
        if res != size:
            step = size // res
            arr = arr[::step, ::step]
        img = bpy.data.images.new("out_%s_%s" % (aid, suffix), res, res, alpha=False,
                                  float_buffer=False, is_data=True)
        rgba = np.ones((res, res, 4), dtype=np.float32)
        rgba[:, :, :3] = np.clip(arr, 0.0, 1.0)
        img.pixels.foreach_set(rgba.reshape(-1))
        img.file_format = "JPEG"
        img.save(filepath=os.path.join(TEX_DIR, "%s_%s.jpg" % (aid, suffix)), quality=quality)
        bpy.data.images.remove(img)

    save(srgb_encode(alb_img), "albedo", size, 90)
    save(nmap, "normal", size, 93)
    save(np.stack([ao_img[:, :, 0], rgh_img[:, :, 0], mtl_img[:, :, 0]], axis=2), "orm", orm_size, 88)


# ------------------------------------------------------------- shared parts ---

def rail_clamp(y0, y1, half_w, z_top, z_bot=-0.001, bolts=2, jaw=True, thumb=True):
    """Picatinny clamp: base bar, side jaw, cross bolts and a knurled thumb screw."""
    add(box(half_w * 2.0, y1 - y0, z_top - z_bot, 0.0, (y0 + y1) * 0.5, (z_top + z_bot) * 0.5),
        role="body", bevel=0.0005)
    jaw_x = -half_w
    if jaw:
        add(box(0.0030, (y1 - y0) * 0.86, 0.0060, -half_w - 0.0005, (y0 + y1) * 0.5, 0.0),
            role="body", bevel=0.0004)
        jaw_x = -half_w - 0.0020
    n = max(1, bolts)
    for i in range(n):
        y = y0 + (y1 - y0) * (i + 0.5) / n
        add(stud(0.0026, 0.0016, (jaw_x, y, 0.0), "X", -1.0, hexhead=True), role="steel", bevel=0.0)
        add(stud(0.0024, 0.0012, (half_w, y, 0.0), "X", 1.0, hexhead=True), role="steel", bevel=0.0)
    if thumb:
        ty = (y0 + y1) * 0.5
        add(boss([(0.0016, 0.0), (0.0016, 0.0030), (0.0, 0.0030)], 12, (jaw_x, ty, 0.0), "X", -1.0),
            role="steel", bevel=0.0)
        add(boss([(0.0042, 0.0), (0.0042, 0.0034), (0.0036, 0.0040), (0.0, 0.0040)], 18,
                 (jaw_x, ty, 0.0), "X", -1.0, sink=0.0), role="steel", bevel=0.0)


def retainer(hw_out, hz_out, hw_in, hz_in, y0, y1, zc, ov=0.0002):
    """Seat ring that holds the glass pane inside the window frame.

    Built from four convex bars that overlap at the corners: a ring outline is
    concave and its caps cannot be bevelled without spilling triangles.
    """
    bars = [
        [(-hw_out, zc + hz_in), (hw_out, zc + hz_in), (hw_out, zc + hz_out), (-hw_out, zc + hz_out)],
        [(-hw_out, zc - hz_out), (hw_out, zc - hz_out), (hw_out, zc - hz_in), (-hw_out, zc - hz_in)],
        [(-hw_out, zc - hz_in - ov), (-hw_in, zc - hz_in - ov),
         (-hw_in, zc + hz_in + ov), (-hw_out, zc + hz_in + ov)],
        [(hw_in, zc - hz_in - ov), (hw_out, zc - hz_in - ov),
         (hw_out, zc + hz_in + ov), (hw_in, zc + hz_in + ov)],
    ]
    for b in bars:
        add(prism(b, y0, y1, "XZ"), role="body", bevel=0.0003)


# ------------------------------------------------------------------- optics ---

def build_optic_red_dot():
    """Open reflex sight.  Primitives: riser 25x7x48, two 3.4x24x40 walls at
    x=+-12.8 mm, hood 29x3.6x40, pane 21x20x2 at z=-13 mm, dot r=1.5 mm at
    z=-2 mm, sight line 18 mm above the rail."""
    rail_clamp(-0.024, 0.024, 0.0125, 0.0055)
    # emitter deck behind the window (stays below the pane's lower edge)
    add(box(0.0222, 0.018, 0.0020, 0.0, -0.011, 0.0065), role="body", bevel=0.0004)
    add(boss([(0.0020, 0.0), (0.0020, 0.0010), (0.0012, 0.0010), (0.0012, 0.0003), (0.0, 0.0003)],
             14, (0.0, -0.006, 0.0075), "Z", 1.0), role="steel", bevel=0.0)
    # hooded window frame (inverted U) + lens retainer + sunshade lip
    add(prism_multi(*u_frame(0.0145, 0.0111, 0.0050, 0.0333, 0.0297), -0.020, 0.020, "XZ"),
        role="body", bevel=0.0002)
    retainer(0.0112, 0.0122, 0.0102, 0.0097, 0.0115, 0.0145, 0.0180)
    add(box(0.029, 0.004, 0.0030, 0.0, 0.0215, 0.0320), role="body", bevel=0.0004)
    # brightness buttons on the left wall, battery cap + windage screw on the right
    for y in (-0.009, 0.009):
        add(boss([(0.0021, 0.0), (0.0021, 0.0008), (0.0017, 0.0012), (0.0, 0.0012)], 14,
                 (-0.0145, y, 0.0165), "X", -1.0), role="rubber", bevel=0.0)
    add(boss([(0.0046, 0.0), (0.0046, 0.0014), (0.0040, 0.0020), (0.0026, 0.0020),
              (0.0022, 0.0012), (0.0, 0.0012)], 18, (0.0145, 0.006, 0.0130), "X", 1.0),
        role="steel", bevel=0.0)
    add(stud(0.0026, 0.0014, (0.0145, -0.008, 0.0190), "X", 1.0), role="steel", bevel=0.0)
    add(stud(0.0026, 0.0012, (0.0, -0.008, 0.0333), "Z", 1.0), role="steel", bevel=0.0)
    # glass + reticle at the primitive's exact numbers
    add(gbox((0.021, 0.020, 0.002), (0.0, 0.018, -0.013)), node="Glass", role="mark", bevel=0.0)
    add(gsphere(0.0015, (0.0, 0.018, -0.002)), node="Reticle", role="red", bevel=0.0)


def build_optic_holo():
    """Holographic sight (EOTech style).  Primitives: riser 30x8x54, walls
    4.2x28x48 at x=+-15.5 mm, hood 35x4.2x48, pane 26x22x2 at z=-15 mm,
    dot r=1.3 mm + four ticks at z=-2 mm, sight line 20 mm above the rail."""
    rail_clamp(-0.027, 0.027, 0.0150, 0.0070)
    # battery cap on the rear face
    add(boss([(0.0048, 0.0), (0.0048, 0.0030), (0.0040, 0.0036), (0.0030, 0.0036),
              (0.0026, 0.0028), (0.0, 0.0028)], 18, (0.0075, -0.027, 0.0030), "Y", -1.0),
        role="steel", bevel=0.0)
    # rear control buttons
    for x in (-0.0075, -0.0025):
        add(boss([(0.0021, 0.0), (0.0021, 0.0008), (0.0017, 0.0012), (0.0, 0.0012)], 14,
                 (x, -0.027, 0.0030), "Y", -1.0), role="rubber", bevel=0.0)
    # emitter deck (below the pane's lower edge)
    add(box(0.0268, 0.020, 0.0018, 0.0, -0.013, 0.0078), role="body", bevel=0.0004)
    # hooded window frame + lens retainer + sunshade lip
    add(prism_multi(*u_frame(0.0175, 0.0134, 0.0055, 0.0376, 0.0334), -0.024, 0.024, "XZ"),
        role="body", bevel=0.0002)
    retainer(0.0135, 0.0134, 0.0126, 0.0106, 0.0135, 0.0165, 0.0200)
    add(box(0.035, 0.004, 0.0032, 0.0, 0.0255, 0.0360), role="body", bevel=0.0004)
    # side ribs + adjusters
    for y in (-0.014, -0.004, 0.006):
        add(box(0.0012, 0.0050, 0.0180, 0.0178, y, 0.0200), role="body", bevel=0.0003)
        add(box(0.0012, 0.0050, 0.0180, -0.0178, y, 0.0200), role="body", bevel=0.0003)
    add(stud(0.0026, 0.0014, (0.0175, -0.018, 0.0125), "X", 1.0), role="steel", bevel=0.0)
    add(stud(0.0026, 0.0014, (0.0, -0.018, 0.0376), "Z", 1.0), role="steel", bevel=0.0)
    # glass + reticle (dot + four ticks)
    add(gbox((0.026, 0.022, 0.002), (0.0, 0.020, -0.015)), node="Glass", role="mark", bevel=0.0)
    add(gsphere(0.0013, (0.0, 0.020, -0.002)), node="Reticle", role="red", bevel=0.0)
    for tx, ty in ((0.0, 0.0068), (0.0, -0.0068), (0.0068, 0.0), (-0.0068, 0.0)):
        sz = (0.0012, 0.0036, 0.0008) if abs(tx) < 0.001 else (0.0036, 0.0012, 0.0008)
        add(gbox(sz, (tx, 0.020 + ty, -0.002)), node="Reticle", role="red", bevel=0.0)


def build_optic_volt_holo():
    """Volt arch holo.  Primitives: base 24x6x44, two 3.6x26x36 posts at
    x=+-14 mm tilted 0.12 rad, arch 28x3.6x36, pane 22x20x2 at z=-12 mm,
    dot r=1.5 mm + wings at z=0, sight line 17 mm above the rail."""
    rail_clamp(-0.022, 0.022, 0.0120, 0.0050)
    add(box(0.0200, 0.016, 0.0018, 0.0, -0.012, 0.0058), role="body", bevel=0.0004)
    for sx in (-1.0, 1.0):
        add(gbox((0.0036, 0.026, 0.036), (sx * 0.014, 0.016, 0.0), (0.0, 0.0, -sx * 0.12)),
            role="body", bevel=0.0005)
        # cyan emitter strip on the inner edge of each post
        add(gbox((0.0010, 0.022, 0.006), (sx * 0.0122, 0.016, 0.0), (0.0, 0.0, -sx * 0.12)),
            node="Glow", role="mark", bevel=0.0)
    add(box(0.028, 0.036, 0.0036, 0.0, 0.0, 0.0310), role="body", bevel=0.0006)
    add(box(0.030, 0.010, 0.0026, 0.0, -0.012, 0.0338), role="body", bevel=0.0005)
    add(stud(0.0022, 0.0012, (0.0, 0.008, 0.0328), "Z", 1.0), role="steel", bevel=0.0)
    add(gbox((0.022, 0.020, 0.002), (0.0, 0.017, -0.012)), node="Glass", role="mark", bevel=0.0)
    add(gsphere(0.0015, (0.0, 0.017, 0.0)), node="Reticle", role="mark", bevel=0.0)
    for sx in (-1.0, 1.0):
        add(gbox((0.0045, 0.0008, 0.0008), (sx * 0.0055, 0.017, 0.0)), node="Reticle", role="mark", bevel=0.0)


def build_optic_acog():
    """4x prism scope with a fibre-optic collector.  Primitives: hollow tube of
    radius 17.5 mm and length 115 mm centred on the sight line 24 mm above the
    rail, two 22x10x16 clamp blocks at z=+-26 mm, front lens r=15.5 mm at
    z=-52.9 mm, chevron + 3 BDC ticks at z=-4 mm."""
    zc = 0.0240
    r_in = 0.0158
    # main body: eyepiece -> waist -> objective bell, bored right through
    prof = [
        (r_in, -0.0575), (0.0172, -0.0575), (0.0186, -0.0560), (0.0196, -0.0520),
        (0.0196, -0.0440), (0.0184, -0.0400), (0.0180, -0.0340), (0.0180, 0.0220),
        (0.0186, 0.0300), (0.0200, 0.0400), (0.0200, 0.0550), (0.0194, 0.0575),
        (0.0176, 0.0575), (0.0176, 0.0548), (r_in, 0.0548),
    ]
    add(lathe(prof, seg=36, axis="Y", off=(0.0, 0.0, zc), loop=True), role="body", bevel=0.0005)
    # rubber eyecup + objective hood ring
    add(tube(0.0206, 0.0166, -0.0600, -0.0500, seg=36, axis="Y", off=(0.0, 0.0, zc), chamfer=0.0008),
        role="rubber", bevel=0.0)
    add(tube(0.0206, 0.0178, 0.0540, 0.0590, seg=36, axis="Y", off=(0.0, 0.0, zc), chamfer=0.0006),
        role="body", bevel=0.0)
    # elevation turret (top, rear) and windage turret (right, rear)
    for axis, surf in (("Z", (0.0, -0.024, zc + 0.0170)), ("X", (0.0170, -0.024, zc))):
        add(boss([(0.0070, 0.0), (0.0070, 0.0020), (0.0058, 0.0024)], 20, surf, axis, 1.0, sink=0.0),
            role="body", bevel=0.0)
        add(boss([(0.0062, 0.0), (0.0062, 0.0060), (0.0050, 0.0066), (0.0, 0.0066)], 20,
                 surf, axis, 1.0, sink=-0.0020), role="steel", bevel=0.0)
    # fibre-optic collector on the top front, with its housing and glowing tip
    add(box(0.0090, 0.012, 0.0070, 0.0, -0.004, zc + 0.0205), role="body", bevel=0.0006)
    add(lathe([(0.0030, 0.0), (0.0030, 0.0520), (0.0024, 0.0530), (0.0, 0.0530)], seg=16,
              axis="Y", off=(0.0, -0.002, zc + 0.0215)), role="mark", bevel=0.0)
    add(lathe([(0.0036, 0.0), (0.0036, 0.0060), (0.0, 0.0060)], seg=16, axis="Y",
              off=(0.0, 0.046, zc + 0.0215)), role="steel", bevel=0.0)
    add(lathe([(0.0031, 0.0), (0.0031, 0.0030), (0.0, 0.0030)], seg=16, axis="Y",
              off=(0.0, 0.0520, zc + 0.0215)), node="Glow", role="red", bevel=0.0)
    # mount: continuous base bar plus the two clamp blocks of the primitive
    add(box(0.0220, 0.072, 0.0075, 0.0, 0.0, 0.00275), role="body", bevel=0.0005)
    add(box(0.0030, 0.070, 0.0060, -0.0125, 0.0, 0.0), role="body", bevel=0.0004)
    for y in (-0.026, 0.026):
        add(box(0.0250, 0.016, 0.0110, 0.0, y, 0.0025), role="body", bevel=0.0006)
        add(boss([(0.0018, 0.0), (0.0018, 0.0026), (0.0, 0.0026)], 12, (-0.0140, y, 0.0020), "X", -1.0),
            role="steel", bevel=0.0)
        add(boss([(0.0048, 0.0), (0.0048, 0.0034), (0.0042, 0.0040), (0.0, 0.0040)], 18,
                 (-0.0140, y, 0.0020), "X", -1.0, sink=0.0), role="steel", bevel=0.0)
        add(stud(0.0026, 0.0014, (0.0125, y, 0.0020), "X", 1.0, hexhead=True), role="steel", bevel=0.0)
    # front lens + chevron reticle at the primitive's exact numbers
    add(lathe([(0.0155, -0.00125), (0.0155, 0.00125), (0.0, 0.00125)], seg=28, axis="Y",
              off=(0.0, 0.0529, zc)), node="Glass", role="mark", bevel=0.0)
    for side in (-1.0, 1.0):
        add(gbox((0.0008, 0.0040, 0.0008), (side * 0.0012, zc - 0.0012, -0.004),
                 (0.0, 0.0, -side * 0.62)), node="Reticle", role="red", bevel=0.0)
    add(gsphere(0.0008, (0.0, zc, -0.004)), node="Reticle", role="red", bevel=0.0)
    for bi in range(3):
        add(gbox((0.0024 - bi * 0.0004, 0.0006, 0.0006),
                 (0.0, zc - 0.0032 - bi * 0.0024, -0.004)), node="Reticle", role="red", bevel=0.0)


# --------------------------------------------------------------- laser/light --

def build_att_tac_laser():
    """AN/PEQ-15 style laser box.  Primitives: LaserPod box 22x18x58 and a
    LaserLens emitter cylinder r=5.2 mm x 10 mm at (+4, +2, -30) mm."""
    add(box(0.022, 0.058, 0.018, 0.0, 0.0, 0.0), role="poly", bevel=0.0009, seg=3)
    # recessed top deck + raised battery hump at the rear
    add(box(0.0190, 0.030, 0.0020, 0.0, 0.010, 0.0092), role="poly", bevel=0.0006)
    add(box(0.0200, 0.020, 0.0040, 0.0, -0.017, 0.0100), role="poly", bevel=0.0009)
    add(boss([(0.0034, 0.0), (0.0034, 0.0012), (0.0028, 0.0018), (0.0, 0.0018)], 16,
             (0.0, -0.017, 0.0120), "Z", 1.0), role="rubber", bevel=0.0)
    # battery cap on the rear face
    add(boss([(0.0056, 0.0), (0.0056, 0.0034), (0.0046, 0.0040), (0.0036, 0.0040),
              (0.0032, 0.0030), (0.0, 0.0030)], 18, (-0.004, -0.029, 0.0), "Y", -1.0),
        role="steel", bevel=0.0)
    # emitter barrels on the front face (visible laser + IR illuminator)
    add(tube(0.0064, 0.0046, 0.0250, 0.0356, seg=20, axis="Y", off=(0.004, 0.0, 0.002), chamfer=0.0005),
        role="steel", bevel=0.0)
    add(tube(0.0050, 0.0034, 0.0250, 0.0330, seg=18, axis="Y", off=(-0.0052, 0.0, 0.0030), chamfer=0.0004),
        role="steel", bevel=0.0)
    # windage / elevation dials
    add(boss([(0.0030, 0.0), (0.0030, 0.0022), (0.0024, 0.0026), (0.0, 0.0026)], 14,
             (0.0110, 0.018, 0.0), "X", 1.0), role="steel", bevel=0.0)
    add(boss([(0.0030, 0.0), (0.0030, 0.0022), (0.0024, 0.0026), (0.0, 0.0026)], 14,
             (0.0, 0.020, 0.0090), "Z", 1.0), role="steel", bevel=0.0)
    # rail clamp under the box
    add(box(0.0240, 0.046, 0.0050, 0.0, 0.0, -0.0105), role="body", bevel=0.0006)
    add(box(0.0030, 0.042, 0.0050, -0.0125, 0.0, -0.0125), role="body", bevel=0.0004)
    for y in (-0.013, 0.013):
        add(stud(0.0026, 0.0016, (-0.0140, y, -0.0110), "X", -1.0, hexhead=True), role="steel", bevel=0.0)
        add(stud(0.0024, 0.0012, (0.0120, y, -0.0110), "X", 1.0, hexhead=True), role="steel", bevel=0.0)
    for sx in (-1.0, 1.0):
        for sy in (-1.0, 1.0):
            add(stud(0.0014, 0.0008, (sx * 0.0085, sy * 0.026, 0.0090), "Z", 1.0), role="steel", bevel=0.0)
    # emitter lens, modelled around its own node origin (0.004, 0.030, 0.002)
    add(lathe([(0.0052, -0.0050), (0.0052, 0.0050), (0.0, 0.0050)], seg=18, axis="Y"),
        node="LaserLens", role="brass", bevel=0.0)


def build_att_flashlight():
    """Tactical weapon light.  Primitives (scale 1): FlashBody r=9/8.5 mm x
    68 mm, FlashBezel r=11.5/9.5 mm x 20 mm at z=-42 mm, FlashLens r=9.5 mm x
    4 mm at z=-52.5 mm, FlashMount 14x12x24 at (-6, 0, +10) mm."""
    prof = [
        (0.0, -0.0340), (0.0060, -0.0340), (0.0085, -0.0325), (0.0085, -0.0230),
        (0.0090, -0.0225), (0.0090, 0.0200), (0.0086, 0.0205), (0.0086, 0.0320),
        (0.0095, 0.0325), (0.0115, 0.0420), (0.0115, 0.0520), (0.0104, 0.0530),
        (0.0100, 0.0530), (0.0100, 0.0500), (0.0, 0.0500),
    ]
    add(lathe(prof, seg=28, axis="Y"), role="body", bevel=0.0004)
    # knurled grip band + cooling fins under the head
    for i in range(5):
        y = -0.0200 + i * 0.0038
        add(knurl(0.0094, 0.0006, 24, 0.0, 0.0026, axis="Y", off=(0.0, y, 0.0)), role="body", bevel=0.0)
    for i in range(4):
        y = 0.0222 + i * 0.0026
        add(tube(0.0094, 0.0086, y, y + 0.0012, seg=28, axis="Y"), role="steel", bevel=0.0)
    # crenellated strike bezel
    add(tube(0.0119, 0.0098, 0.0500, 0.0545, seg=28, axis="Y", chamfer=0.0004), role="steel", bevel=0.0)
    for i in range(6):
        a = 2.0 * math.pi * i / 6.0
        add(box(0.0026, 0.0018, 0.0020, 0.0108 * math.cos(a), 0.0550, 0.0108 * math.sin(a)),
            role="steel", bevel=0.0003)
    # tail cap + rubber switch
    add(knurl(0.0092, 0.0005, 20, 0.0, 0.0050, axis="Y", off=(0.0, -0.0340, 0.0), direction=-1.0),
        role="steel", bevel=0.0)
    add(boss([(0.0052, 0.0), (0.0052, 0.0016), (0.0040, 0.0024), (0.0, 0.0024)], 16,
             (0.0, -0.0390, 0.0), "Y", -1.0), role="rubber", bevel=0.0)
    # rail clamp ring + cross bolt
    add(tube(0.0108, 0.0088, -0.0150, -0.0050, seg=24, axis="Y", chamfer=0.0005), role="body", bevel=0.0)
    add(stud(0.0028, 0.0016, (-0.0108, -0.0100, 0.0), "X", -1.0, hexhead=True), role="steel", bevel=0.0)
    add(stud(0.0026, 0.0012, (0.0108, -0.0100, 0.0), "X", 1.0, hexhead=True), role="steel", bevel=0.0)
    # the mount block is its own node so the runtime can re-centre it on pistols
    add(box(0.014, 0.024, 0.012, 0.0, 0.0, 0.0), node="FlashMount", role="body", bevel=0.0006)
    # lens, modelled around its own node origin (0, 0.0525, 0)
    add(lathe([(0.0095, -0.0020), (0.0095, 0.0008), (0.0070, 0.0018), (0.0, 0.0020)], seg=24,
              axis="Y"), node="FlashLens", role="mark", bevel=0.0)


# -------------------------------------------------------------------- grips --

def _grip_body(tilt=0.0):
    """Ribbed polymer grip.  tilt = Godot rotation.x of the old Foregrip
    cylinder (-0.24 for the quickdraw variant)."""
    rot = g2b_rot(tilt, 0.0, 0.0) if tilt else Matrix.Identity(3)
    ctr = g2b((0.0, -0.036, -0.006))
    parts = []
    prof = [
        (0.0, -0.0390), (0.0100, -0.0390), (0.0112, -0.0375), (0.0112, -0.0350),
        (0.0108, -0.0340), (0.0116, -0.0200), (0.0124, -0.0060), (0.0130, 0.0100),
        (0.0130, 0.0300), (0.0128, 0.0390), (0.0, 0.0390),
    ]
    parts.append(lathe(prof, seg=24, axis="Z"))
    for i in range(6):
        z = -0.0300 + i * 0.0085
        r = 0.0112 + (z + 0.0300) * 0.0300
        parts.append(tube(r + 0.0012, r - 0.0004, z, z + 0.0030, seg=24, axis="Z", chamfer=0.0005))
    for bm in parts:
        bmesh.ops.rotate(bm, verts=bm.verts[:], cent=(0.0, 0.0, 0.0), matrix=rot)
        bmesh.ops.translate(bm, verts=bm.verts[:], vec=ctr)
    return parts


def _grip_base():
    add(box(0.024, 0.040, 0.014, 0.0, 0.0, 0.0), role="body", bevel=0.0008, seg=3)
    add(box(0.0030, 0.036, 0.0080, -0.0130, 0.0, -0.0030), role="body", bevel=0.0004)
    for y in (-0.011, 0.011):
        add(stud(0.0026, 0.0016, (-0.0145, y, -0.0020), "X", -1.0, hexhead=True), role="steel", bevel=0.0)
        add(stud(0.0024, 0.0012, (0.0120, y, -0.0020), "X", 1.0, hexhead=True), role="steel", bevel=0.0)


def build_att_foregrip():
    """Vertical foregrip.  Primitives: ForegripBase box 24x14x40 and a
    Foregrip cylinder r=13/11 mm x 78 mm centred at (0, -36, -6) mm."""
    _grip_base()
    for bm in _grip_body(0.0):
        add(bm, role="poly", bevel=0.0005)


def build_att_quickdraw():
    """Angled quickdraw grip: the same base with the grip cylinder tilted
    -0.24 rad about X (Godot) around its own centre."""
    _grip_base()
    for bm in _grip_body(-0.24):
        add(bm, role="poly", bevel=0.0005)
    # angled fairing that fills the wedge between the base and the tilted grip
    wedge = [(0.0100, -0.0070), (0.0260, -0.0070), (0.0240, -0.0300), (0.0160, -0.0340),
             (0.0080, -0.0220)]
    add(prism(wedge, -0.0085, 0.0085, "YZ"), role="poly", bevel=0.0006)


# --------------------------------------------------------------- suppressor --

def build_att_suppressor():
    """Monolithic suppressor (rifle size).  Primitives: Suppressor r=18.5 mm x
    175 mm, SuppCollar r=14.4 mm x 22 mm at z=+69 mm, SuppWrap r=19.7 mm x
    115.5 mm at z=+5 mm, SuppCap r=19.5 mm x 12 mm at z=-80.5 mm."""
    prof = [
        (0.0, -0.0875), (0.0150, -0.0875), (0.0185, -0.0850), (0.0185, 0.0800),
        (0.0185, 0.0850), (0.0170, 0.0875), (0.0075, 0.0875), (0.0075, 0.0640), (0.0, 0.0640),
    ]
    add(lathe(prof, seg=36, axis="Y"), role="body", bevel=0.0005)
    # rear collar with wrench flats
    add(knurl(0.01443, 0.0012, 6, -0.0800, -0.0580, axis="Y"), role="steel", bevel=0.0)
    add(tube(0.0165, 0.0130, -0.0875, -0.0800, seg=36, axis="Y", chamfer=0.0005), role="steel", bevel=0.0)
    # heat wrap sleeve with steel bands
    add(tube(0.0197, 0.0180, -0.0627, 0.0527, seg=36, axis="Y", chamfer=0.0008), role="wrap", bevel=0.0)
    for y in (-0.0560, -0.0200, 0.0160, 0.0470):
        add(tube(0.0202, 0.0190, y, y + 0.0030, seg=36, axis="Y", chamfer=0.0004), role="steel", bevel=0.0)
    # front cap with a recessed bore and spanner holes
    add(tube(0.0195, 0.0075, 0.0745, 0.0865, seg=36, axis="Y", chamfer=0.0006), role="steel", bevel=0.0)
    for i in range(6):
        a = 2.0 * math.pi * i / 6.0
        add(boss([(0.0018, 0.0), (0.0018, 0.0010), (0.0, 0.0010)], 10,
                 (0.0130 * math.cos(a), 0.0865, 0.0130 * math.sin(a)), "Y", -1.0, sink=0.0),
            role="body", bevel=0.0)


# ----------------------------------------------------------------- registry ---

# Primitive numbers of the code being replaced, in Godot axes relative to the
# model's mount origin.  Kept next to the model so the manifest can state both.
PRIM = {
    "optic_acog": dict(
        sight_height=0.024, optic_centre_z=0.0, lens=dict(centre=[0.0, 0.024, -0.0529], radius=0.0155, thickness=0.0025),
        reticle=dict(z=-0.004, chevron_apex=[0.0, 0.024, -0.004], chevron_legs=[[0.0012, 0.0228, -0.004], [-0.0012, 0.0228, -0.004]],
                     leg_size=[0.0008, 0.0040, 0.0008], leg_rot_z=0.62, bdc_y=[0.0208, 0.0184, 0.0160], bdc_w=[0.0024, 0.0020, 0.0016]),
        mount=dict(clamp_z=[-0.026, 0.026], clamp_size=[0.022, 0.010, 0.016], clamp_y=0.004),
        tube=dict(radius=0.0175, length=0.115, wall=0.0032), socket=[0.0, 0.036, 0.0]),
    "optic_holo": dict(
        sight_height=0.020, optic_centre_z=0.0, lens=dict(centre=[0.0, 0.020, -0.015], size=[0.026, 0.022, 0.002]),
        reticle=dict(z=-0.002, dot_radius=0.0013, ticks=[[0.0, 0.0068], [0.0, -0.0068], [0.0068, 0.0], [-0.0068, 0.0]]),
        frame=dict(outer_half_width=0.0175, inner_half_width=0.0134, top=0.0376, inner_top=0.0334, length=0.048),
        riser=dict(size=[0.030, 0.008, 0.054], centre=[0.0, 0.003, 0.0]), socket=[0.0, 0.034, 0.0]),
    "optic_red_dot": dict(
        sight_height=0.018, optic_centre_z=0.0, lens=dict(centre=[0.0, 0.018, -0.013], size=[0.021, 0.020, 0.002]),
        reticle=dict(z=-0.002, dot_radius=0.0015),
        frame=dict(outer_half_width=0.0145, inner_half_width=0.0111, top=0.0333, inner_top=0.0297, length=0.040),
        riser=dict(size=[0.025, 0.007, 0.048], centre=[0.0, 0.002, 0.0]), socket=[0.0, 0.031, 0.0]),
    "optic_volt_holo": dict(
        sight_height=0.017, optic_centre_z=0.0, lens=dict(centre=[0.0, 0.017, -0.012], size=[0.022, 0.020, 0.002]),
        reticle=dict(z=0.0, dot_radius=0.0015, wings=[[0.0055, 0.017], [-0.0055, 0.017]], wing_size=[0.0045, 0.0008, 0.0008]),
        frame=dict(post_x=0.014, post_size=[0.0036, 0.026, 0.036], post_tilt=0.12, arch_size=[0.028, 0.0036, 0.036], arch_y=0.031),
        base=dict(size=[0.024, 0.006, 0.044], centre=[0.0, 0.002, 0.0]), socket=[0.0, 0.031, 0.0]),
    "att_tac_laser": dict(box_size=[0.022, 0.018, 0.058], box_centre=[0.0, 0.0, 0.0],
                          emitter=dict(node="LaserLens", centre=[0.004, 0.002, -0.030], radius=0.0052, length=0.010)),
    "att_flashlight": dict(body=dict(radius_top=0.009, radius_bottom=0.0085, length=0.068),
                           bezel=dict(radius=0.0115, length=0.020, centre_z=-0.042),
                           lens=dict(node="FlashLens", radius=0.0095, thickness=0.004, centre_z=-0.0525),
                           mount=dict(node="FlashMount", size=[0.014, 0.012, 0.024], centre=[-0.006, 0.0, 0.010])),
    "att_foregrip": dict(base=dict(size=[0.024, 0.014, 0.040], centre=[0.0, 0.0, 0.0]),
                         grip=dict(radius_top=0.013, radius_bottom=0.011, length=0.078, centre=[0.0, -0.036, -0.006], rot_x=0.0)),
    "att_quickdraw": dict(base=dict(size=[0.024, 0.014, 0.040], centre=[0.0, 0.0, 0.0]),
                          grip=dict(radius_top=0.013, radius_bottom=0.011, length=0.078, centre=[0.0, -0.036, -0.006], rot_x=-0.24)),
    "att_suppressor": dict(length=0.175, radius=0.0185, collar=dict(radius=0.01443, length=0.022, centre_z=0.069),
                           wrap=dict(radius=0.0197, length=0.1155, centre_z=0.005),
                           cap=dict(radius=0.0195, length=0.012, centre_z=-0.0805),
                           pistol=dict(length=0.155, radius=0.0150)),
}

MOUNT = {
    "optic_acog": "origin = top of the rail (x = 0) at the optic centre along the barrel; sight line runs along -Z through origin + (0, sight_height, 0)",
    "optic_holo": "origin = top of the rail (x = 0) at the optic centre along the barrel; sight line runs along -Z through origin + (0, sight_height, 0)",
    "optic_red_dot": "origin = top of the rail (x = 0) at the optic centre along the barrel; sight line runs along -Z through origin + (0, sight_height, 0)",
    "optic_volt_holo": "origin = top of the rail (x = 0) at the optic centre along the barrel; sight line runs along -Z through origin + (0, sight_height, 0)",
    "att_tac_laser": "origin = centre of the old LaserPod box; the emitter node LaserLens sits at origin + (0.004, 0.002, -0.030)",
    "att_flashlight": "origin = centre of the old FlashBody cylinder; the beam points along -Z; the FlashMount node is re-centred by the runtime when the light sits under the bore",
    "att_foregrip": "origin = centre of the old ForegripBase box; the grip hangs along -Y",
    "att_quickdraw": "origin = centre of the old ForegripBase box; the grip hangs along -Y tilted -0.24 rad about X",
    "att_suppressor": "origin = centre of the old Suppressor cylinder; the muzzle end points along -Z",
}

SPECIAL = {
    "optic_acog": {"glass": "Glass", "reticle": "Reticle", "glow": "Glow"},
    "optic_holo": {"glass": "Glass", "reticle": "Reticle"},
    "optic_red_dot": {"glass": "Glass", "reticle": "Reticle"},
    "optic_volt_holo": {"glass": "Glass", "reticle": "Reticle", "glow": "Glow"},
    "att_tac_laser": {"emitter": "LaserLens"},
    "att_flashlight": {"lens": "FlashLens", "mount": "FlashMount"},
    "att_foregrip": {},
    "att_quickdraw": {},
    "att_suppressor": {},
}

BUILDERS = {
    "optic_acog": build_optic_acog,
    "optic_holo": build_optic_holo,
    "optic_red_dot": build_optic_red_dot,
    "optic_volt_holo": build_optic_volt_holo,
    "att_tac_laser": build_att_tac_laser,
    "att_flashlight": build_att_flashlight,
    "att_foregrip": build_att_foregrip,
    "att_quickdraw": build_att_quickdraw,
    "att_suppressor": build_att_suppressor,
}

BAKE_NODES = {"Body"}

# Node origins (Blender space) for the parts whose position other code reads
# or moves at runtime.  Their geometry is modelled around the node origin.
NODE_ORIGIN = {
    "att_tac_laser": {"LaserLens": (0.004, 0.030, 0.002)},
    "att_flashlight": {"FlashLens": (0.0, 0.0525, 0.0), "FlashMount": (-0.006, -0.010, 0.0)},
}


def build(aid):
    t0 = time.time()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    PARTS.clear()
    BUILDERS[aid]()

    root = bpy.data.objects.new("Attachment_" + aid, None)
    bpy.context.scene.collection.objects.link(root)
    made = finalize()
    if CHECK:
        for nm, ob in made.items():
            _check_joined(ob)
    for nm, ob in made.items():
        if nm in NODE_ORIGIN.get(aid, {}):
            ob.location = Vector(NODE_ORIGIN[aid][nm])
        ob.parent = root
    bpy.context.view_layer.update()

    bake_objs = [ob for nm, ob in made.items() if nm in BAKE_NODES]
    for nm, ob in made.items():
        if nm not in BAKE_NODES:
            ob.hide_render = True
    unwrap(bake_objs)
    bake_textures(aid, bake_objs)

    # one plain material on the baked node so the glTF carries a single surface
    final = bpy.data.materials.new("ATT_" + aid)
    final.use_nodes = True
    for ob in bake_objs:
        ob.data.materials.clear()
        ob.data.materials.append(final)
        for p in ob.data.polygons:
            p.material_index = 0
    for nm, ob in made.items():
        if nm not in BAKE_NODES:
            m = bpy.data.materials.new("ATT_%s_%s" % (aid, nm))
            m.use_nodes = True
            ob.data.materials.clear()
            ob.data.materials.append(m)
            for p in ob.data.polygons:
                p.material_index = 0
        ob.hide_render = False

    bpy.ops.object.select_all(action="DESELECT")
    for ob in bpy.context.scene.objects:
        ob.select_set(True)
    os.makedirs(OUT_DIR, exist_ok=True)
    out = os.path.join(OUT_DIR, "%s.gltf" % aid)
    bpy.ops.export_scene.gltf(
        filepath=out, export_format="GLTF_SEPARATE", export_texture_dir="textures",
        use_selection=True, export_apply=True, export_yup=True, export_normals=True,
        export_texcoords=True, export_tangents=True, export_materials="EXPORT",
        export_extras=False, export_cameras=False, export_lights=False,
        export_animations=False, export_image_format="AUTO")

    lo, hi = bounds(list(made.values()))
    size_g = [round(hi.x - lo.x, 5), round(hi.z - lo.z, 5), round(hi.y - lo.y, 5)]
    entry = {
        "file": "res://assets/models/attachments/%s.gltf" % aid,
        "textures": "res://assets/models/attachments/textures/%s_{albedo,normal,orm}.jpg" % aid,
        "bbox_min": [round(lo.x, 5), round(lo.z, 5), round(-hi.y, 5)],
        "bbox_size": size_g,
        "mount_origin": MOUNT[aid],
        "nodes": sorted(made.keys()),
        "special_nodes": SPECIAL[aid],
        "tris": tri_count(list(made.values())),
        "replaces_primitives": PRIM[aid],
    }
    if "sight_height" in PRIM[aid]:
        entry["sight_height"] = PRIM[aid]["sight_height"]
        entry["sight_line"] = [0.0, PRIM[aid]["sight_height"], 0.0]
        entry["lens_centre"] = PRIM[aid]["lens"]["centre"]
    print("BUILT %s tris=%d size=%s  %.1fs" % (aid, entry["tris"], size_g, time.time() - t0))
    return entry


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    ids = []
    for a in argv:
        if not a.startswith("--"):
            ids.extend([x for x in a.split(",") if x])
    if not ids:
        ids = list(BUILDERS.keys())
    manifest = {}
    if os.path.exists(MANIFEST):
        try:
            manifest = json.load(open(MANIFEST))
        except Exception:
            manifest = {}
    done = []
    for aid in ids:
        if aid not in BUILDERS:
            print("UNKNOWN %s" % aid)
            continue
        try:
            manifest[aid] = build(aid)
            done.append(aid)
        except Exception as exc:
            import traceback
            traceback.print_exc()
            print("FAILED %s: %s" % (aid, exc))
        os.makedirs(OUT_DIR, exist_ok=True)
        with open(MANIFEST, "w", encoding="utf-8") as f:
            json.dump(manifest, f, indent=1, sort_keys=True)
    print("DONE %d/%d attachments" % (len(done), len(ids)))


main()

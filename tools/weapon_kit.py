"""Parametric hard-surface weapon kit for Dead Protocol (Blender 5.x, bpy).

Original designs only, but built like machined parts instead of extruded slabs:

* side profiles get **filleted corners** (arcs, not polygons) and a real
  bevel modifier with hardened normals,
* receivers / slides / handguards take **boolean cuts** (ejection ports, mag
  wells, lightening slots, vent holes, slide serrations, trigger-guard
  openings) instead of painted-on dark plates,
* picatinny rails are a real **dovetail section with separate cross teeth**,
* pins, screws and hex bolts are lathed geometry with recessed sockets,
* grips get **diamond checkering** as real pyramids,
* barrels are crowned with a recessed bore, muzzle devices have real ports.

Coordinates (Blender): +Y = muzzle direction, +Z = up, +X = right.
glTF export maps this to Godot (-Z forward, +Y up).

Materials are *role slots* named ``WPN_<role>``.  ``build_weapon_models.py``
bakes a per-weapon PBR atlas from them (see ``tools/bake_weapon_textures.py``);
Godot's ``WeaponRigBuilder`` swaps each slot for that baked material and falls
back to the shared triplanar PBR set for legacy models.
"""

import math

import bmesh
import bpy
from mathutils import Matrix, Vector

# Global quality knobs (raised from the first-generation kit: the viewmodel is
# now 15k-40k triangles, so silhouettes and edge highlights read as machined).
Q = {
    "round_n": 5,       # segments per filleted profile corner
    "round_r": 0.0022,  # default fillet radius (m)
    "bevel_seg": 4,     # bevel modifier segments
    "lathe_seg": 36,    # default segments for surfaces of revolution
    "cyl_seg": 20,      # default segments for cross pins / small cylinders
}

ROLE_COLORS = {
    "primary": (0.20, 0.21, 0.23, 1.0),
    "accent": (0.13, 0.13, 0.14, 1.0),
    "barrel": (0.30, 0.32, 0.35, 1.0),
    "dark": (0.07, 0.07, 0.08, 1.0),
    "grip": (0.10, 0.10, 0.10, 1.0),
    "wood": (0.42, 0.24, 0.12, 1.0),
    "brass": (0.80, 0.60, 0.22, 1.0),
    "glow": (0.25, 0.85, 1.0, 1.0),
    "red": (0.70, 0.12, 0.10, 1.0),
    "mark": (0.82, 0.80, 0.74, 1.0),
}
ROLE_PBR = {  # metallic, roughness
    "primary": (0.6, 0.45), "accent": (0.2, 0.6), "barrel": (0.9, 0.3),
    "dark": (0.5, 0.55), "grip": (0.0, 0.85), "wood": (0.0, 0.6),
    "brass": (0.9, 0.3), "glow": (0.0, 0.2), "red": (0.3, 0.4), "mark": (0.0, 0.7),
}

_PARTS = []  # (obj, group) built for the current weapon
_CUTTERS = []


def role_mat(role):
    name = "WPN_" + role
    m = bpy.data.materials.get(name)
    if m is None:
        m = bpy.data.materials.new(name)
        m.use_nodes = True
        b = m.node_tree.nodes.get("Principled BSDF")
        b.inputs["Base Color"].default_value = ROLE_COLORS[role]
        b.inputs["Metallic"].default_value = ROLE_PBR[role][0]
        b.inputs["Roughness"].default_value = ROLE_PBR[role][1]
        if role == "glow":
            b.inputs["Emission Color"].default_value = ROLE_COLORS[role]
            b.inputs["Emission Strength"].default_value = 3.0
    return m


def reset():
    _PARTS.clear()


def parts():
    return list(_PARTS)


def last():
    """Most recently created part object."""
    return _PARTS[-1][0]


# ---------------------------------------------------------------- 2D helpers

def round_pts(pts, r=None, n=None):
    """Fillet every corner of a closed 2D outline with a quadratic arc."""
    if r is None:
        r = Q["round_r"]
    if n is None:
        n = Q["round_n"]
    if r <= 0.0 or n < 1:
        return [(float(p[0]), float(p[1])) for p in pts]
    out = []
    m = len(pts)
    for i in range(m):
        p = Vector((pts[i][0], pts[i][1]))
        a = Vector((pts[i - 1][0], pts[i - 1][1]))
        b = Vector((pts[(i + 1) % m][0], pts[(i + 1) % m][1]))
        v1, v2 = a - p, b - p
        l1, l2 = v1.length, v2.length
        if l1 < 1e-6 or l2 < 1e-6:
            out.append((p.x, p.y))
            continue
        v1 /= l1
        v2 /= l2
        ang = math.acos(max(-1.0, min(1.0, v1.dot(v2))))
        if ang > math.radians(174) or ang < math.radians(6):
            out.append((p.x, p.y))
            continue
        d = min(r / max(1e-6, math.tan(ang * 0.5)), l1 * 0.42, l2 * 0.42)
        p1 = p + v1 * d
        p2 = p + v2 * d
        for k in range(n + 1):
            t = k / n
            out.append(((1 - t) ** 2 * p1.x + 2 * (1 - t) * t * p.x + t * t * p2.x,
                        (1 - t) ** 2 * p1.y + 2 * (1 - t) * t * p.y + t * t * p2.y))
    return out


def _point_in_poly(x, y, poly):
    inside = False
    j = len(poly) - 1
    for i in range(len(poly)):
        xi, yi = poly[i]
        xj, yj = poly[j]
        if ((yi > y) != (yj > y)) and (x < (xj - xi) * (y - yi) / (yj - yi + 1e-12) + xi):
            inside = not inside
        j = i
    return inside


# ---------------------------------------------------------------- object plumbing

def _new_obj(name, bm, role, group, bevel=0.0, seg=None, angle=40.0, smooth=True):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    me.materials.append(role_mat(role))
    if bevel > 0.0:
        md = ob.modifiers.new("bev", "BEVEL")
        md.width = bevel
        md.segments = seg if seg is not None else Q["bevel_seg"]
        md.limit_method = "ANGLE"
        md.angle_limit = math.radians(angle)
        md.harden_normals = True
        md.miter_outer = "MITER_ARC"
    if smooth:
        for p in me.polygons:
            p.use_smooth = True
        wn = ob.modifiers.new("wn", "WEIGHTED_NORMAL")
        wn.keep_sharp = True
    _PARTS.append((ob, group))
    return ob


def _cutter(bm, name="cut"):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    ob.hide_render = True
    ob.hide_viewport = True
    _CUTTERS.append(ob)
    return ob


def _add_bool(target, cutter, op, pre, solver):
    md = target.modifiers.new("bool", "BOOLEAN")
    md.operation = op
    md.solver = solver
    md.object = cutter
    if pre:
        target.modifiers.move(len(target.modifiers) - 1, 0)
    else:
        idx = len(target.modifiers) - 1
        for i, m in enumerate(target.modifiers):
            if m.type == "WEIGHTED_NORMAL":
                idx = i
                break
        target.modifiers.move(len(target.modifiers) - 1, idx)
    return md


def _boolean_intact(target):
    """True when the evaluated stack still covers the raw mesh's bounding box.

    A slot / port / chamfer cut never shrinks a part's outer box, so a big
    shrink (or an empty mesh) means the boolean solver returned garbage.
    """
    bpy.context.view_layer.update()
    dg = bpy.context.evaluated_depsgraph_get()
    me = bpy.data.meshes.new_from_object(target.evaluated_get(dg), preserve_all_data_layers=True, depsgraph=dg)
    n = len(me.polygons)
    if n == 0:
        bpy.data.meshes.remove(me)
        return False
    for axis in range(3):
        raw = [v.co[axis] for v in target.data.vertices]
        got = [v.co[axis] for v in me.vertices]
        if not raw or not got:
            bpy.data.meshes.remove(me)
            return False
        span = max(raw) - min(raw)
        if span > 1e-4 and (max(got) - min(got)) < span * 0.75:
            bpy.data.meshes.remove(me)
            return False
    bpy.data.meshes.remove(me)
    return True


def _boolean(target, cutter, op="DIFFERENCE", pre=False):
    """Add a boolean modifier.

    ``pre`` puts it *before* the bevel (used for the chamfered cross-section,
    whose edges should still be bevelled).  Normal cuts go *after* the bevel so
    the bevel width can never collapse a thin slot or port, and they still land
    before the weighted-normal modifier so shading stays correct.

    Blender's EXACT solver silently returns garbage (a single cutter box, or an
    empty mesh) when the input is a bevelled boolean result, which used to
    delete whole parts -- the smg shroud, both pistol frames and the
    double-barrel forend.  So the result is verified and retried on the other
    solvers, and the cut is dropped entirely if none of them survive: an uncut
    part always beats a hole.
    """
    for solver in ("EXACT", "MANIFOLD", "FLOAT"):
        md = _add_bool(target, cutter, op, pre, solver)
        if _boolean_intact(target):
            return md
        target.modifiers.remove(md)
    print("BOOL FALLBACK: %s left uncut (all solvers collapsed it)" % target.name)
    return None


def _box_bm(size, center, rot=None):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    bmesh.ops.scale(bm, vec=Vector(size), verts=bm.verts)
    if rot is not None:
        bmesh.ops.rotate(bm, matrix=Matrix.Rotation(rot[0], 3, rot[1]), verts=bm.verts)
    bmesh.ops.translate(bm, vec=Vector(center), verts=bm.verts)
    return bm


# ---------------------------------------------------------------- boolean cuts

def cut_box(target, size, center, rot=None):
    """Boolean-subtract a box from ``target``."""
    return _boolean(target, _cutter(_box_bm(size, center, rot)))


def cut_cyl_y(target, r, y0, y1, x=0.0, z=0.0, seg=20):
    """Boolean-subtract a cylinder that runs along the barrel axis."""
    bm = bmesh.new()
    a = [bm.verts.new((x + math.cos(i / seg * math.tau) * r, y0, z + math.sin(i / seg * math.tau) * r)) for i in range(seg)]
    b = [bm.verts.new((x + math.cos(i / seg * math.tau) * r, y1, z + math.sin(i / seg * math.tau) * r)) for i in range(seg)]
    for i in range(seg):
        j = (i + 1) % seg
        bm.faces.new((a[i], a[j], b[j], b[i]))
    bm.faces.new(list(reversed(a)))
    bm.faces.new(b)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return _boolean(target, _cutter(bm))


def cut_cyl_x(target, r, x0, x1, y, z, seg=16):
    """Boolean-subtract a cross-drilled hole (pins, vent holes, lightening)."""
    bm = bmesh.new()
    a = [bm.verts.new((x0, y + math.cos(i / seg * math.tau) * r, z + math.sin(i / seg * math.tau) * r)) for i in range(seg)]
    b = [bm.verts.new((x1, y + math.cos(i / seg * math.tau) * r, z + math.sin(i / seg * math.tau) * r)) for i in range(seg)]
    for i in range(seg):
        j = (i + 1) % seg
        bm.faces.new((a[i], a[j], b[j], b[i]))
    bm.faces.new(list(reversed(a)))
    bm.faces.new(b)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return _boolean(target, _cutter(bm))


def cut_slot(target, length, height, center, depth=0.2, axis="X", rot=None, seg=6):
    """Boolean-subtract a stadium-ended slot (lightening cut / ejection port).

    axis="X": slot runs along Y, cut through X.  axis="Z": slot runs along Y,
    cut through Z.  axis="Y": slot runs along X, cut through Y.
    """
    r = height * 0.5
    half = max(0.0, length * 0.5 - r)
    prof2 = []
    for k in range(seg + 1):
        a = -math.pi * 0.5 + math.pi * k / seg
        prof2.append((half + math.cos(a) * r, math.sin(a) * r))
    for k in range(seg + 1):
        a = math.pi * 0.5 + math.pi * k / seg
        prof2.append((-half + math.cos(a) * r, math.sin(a) * r))
    bm = bmesh.new()
    d = depth * 0.5
    if axis == "X":
        lo = [bm.verts.new((-d, u, v)) for (u, v) in prof2]
        hi = [bm.verts.new((d, u, v)) for (u, v) in prof2]
    elif axis == "Z":
        lo = [bm.verts.new((v, u, -d)) for (u, v) in prof2]
        hi = [bm.verts.new((v, u, d)) for (u, v) in prof2]
    else:
        lo = [bm.verts.new((u, -d, v)) for (u, v) in prof2]
        hi = [bm.verts.new((u, d, v)) for (u, v) in prof2]
    n = len(prof2)
    bm.faces.new(list(reversed(lo)))
    bm.faces.new(hi)
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((lo[i], lo[j], hi[j], hi[i]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    if rot is not None:
        bmesh.ops.rotate(bm, matrix=Matrix.Rotation(rot[0], 3, rot[1]), verts=bm.verts)
    bmesh.ops.translate(bm, vec=Vector(center), verts=bm.verts)
    return _boolean(target, _cutter(bm))


def cut_prof(target, pts, width, x=0.0):
    """Boolean-subtract an extruded side profile from ``target``."""
    bm = bmesh.new()
    hw = width * 0.5
    left = [bm.verts.new((x - hw, y, z)) for (y, z) in pts]
    right = [bm.verts.new((x + hw, y, z)) for (y, z) in pts]
    n = len(pts)
    bm.faces.new(list(reversed(left)))
    bm.faces.new(right)
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((left[i], left[j], right[j], right[i]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return _boolean(target, _cutter(bm))


# ---------------------------------------------------------------- primitives

def prof(name, pts, width, role="primary", x=0.0, bevel=0.0015, group="body", seg=None, chamfer=0.0, chamfer_bot=None, rnd=None):
    """Extrude a side profile [(y, z), ...] to +-width/2 on X.

    Corners are filleted (``rnd`` radius, ``Q["round_n"]`` segments) and the
    prism gets a real bevel modifier, so no edge is a razor-sharp extrusion.

    chamfer > 0 intersects the prism with a chamfered cross-section (top edges
    cut by ``chamfer``, bottom edges by ``chamfer_bot``), giving slides,
    receivers and stocks a real 3D section instead of a flat slab.
    """
    if rnd is None:
        rnd = Q["round_r"]
    ob = _prof_raw(name, round_pts(pts, rnd), width, role, x, bevel, group, seg)
    if chamfer > 0.0:
        cb = chamfer * 0.5 if chamfer_bot is None else chamfer_bot
        ys = [p[0] for p in pts]
        zs = [p[1] for p in pts]
        z0, z1 = min(zs) - 0.0005, max(zs) + 0.0005
        hw = width * 0.5 + 0.0002
        sec = [(x - hw, z0 + cb), (x - hw + cb, z0), (x + hw - cb, z0), (x + hw, z0 + cb),
               (x + hw, z1 - chamfer), (x + hw - chamfer, z1), (x - hw + chamfer, z1), (x - hw, z1 - chamfer)]
        bm = bmesh.new()
        ya, yb = min(ys) - 0.01, max(ys) + 0.01
        f = [bm.verts.new((sx, ya, sz)) for (sx, sz) in sec]
        r = [bm.verts.new((sx, yb, sz)) for (sx, sz) in sec]
        bm.faces.new(list(reversed(f)))
        bm.faces.new(r)
        for i in range(len(sec)):
            j = (i + 1) % len(sec)
            bm.faces.new((f[i], f[j], r[j], r[i]))
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        _boolean(ob, _cutter(bm, "sec"), "INTERSECT", pre=True)
    return ob


def _prof_raw(name, pts, width, role="primary", x=0.0, bevel=0.0015, group="body", seg=None):
    bm = bmesh.new()
    hw = width * 0.5
    left = [bm.verts.new((x - hw, y, z)) for (y, z) in pts]
    right = [bm.verts.new((x + hw, y, z)) for (y, z) in pts]
    n = len(pts)
    bm.faces.new(list(reversed(left)))
    bm.faces.new(right)
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((left[i], left[j], right[j], right[i]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return _new_obj(name, bm, role, group, bevel, seg)


def top_prof(name, pts_xy, z0, z1, role="primary", bevel=0.0012, group="body", rnd=None):
    """Extrude a top-view outline [(x, y), ...] between heights z0..z1."""
    pts_xy = round_pts(pts_xy, Q["round_r"] if rnd is None else rnd)
    bm = bmesh.new()
    lo = [bm.verts.new((x, y, z0)) for (x, y) in pts_xy]
    hi = [bm.verts.new((x, y, z1)) for (x, y) in pts_xy]
    n = len(pts_xy)
    bm.faces.new(list(reversed(lo)))
    bm.faces.new(hi)
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((lo[i], lo[j], hi[j], hi[i]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return _new_obj(name, bm, role, group, bevel)


def section_y(name, sec_xz, y0, y1, role="dark", bevel=0.0005, group="body"):
    """Extrude a cross-section [(x, z), ...] along the barrel axis."""
    bm = bmesh.new()
    a = [bm.verts.new((x, y0, z)) for (x, z) in sec_xz]
    b = [bm.verts.new((x, y1, z)) for (x, z) in sec_xz]
    n = len(sec_xz)
    bm.faces.new(list(reversed(a)))
    bm.faces.new(b)
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((a[i], a[j], b[j], b[i]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return _new_obj(name, bm, role, group, bevel)


def box(name, size, center, role="primary", bevel=0.001, group="body", rot=None):
    return _new_obj(name, _box_bm(size, center, rot), role, group, bevel, 2)


def lathe(name, rings, role="barrel", seg=None, x=0.0, z=0.0, group="body", axis="Y", cap=True, sharp=False, cap_end=None):
    """Surface of revolution along +Y. rings = [(y, radius), ...].

    ``cap_end=False`` leaves the +Y end open (used for recessed bores).
    """
    if seg is None:
        seg = Q["lathe_seg"]
    bm = bmesh.new()
    loops = []
    for (y, r) in rings:
        loop = []
        for i in range(seg):
            a = (i / seg) * math.tau
            loop.append(bm.verts.new((x + math.cos(a) * r, y, z + math.sin(a) * r)))
        loops.append(loop)
    for k in range(len(loops) - 1):
        a, b = loops[k], loops[k + 1]
        for i in range(seg):
            j = (i + 1) % seg
            bm.faces.new((a[i], a[j], b[j], b[i]))
    if cap:
        bm.faces.new(list(reversed(loops[0])))
        if cap_end is None or cap_end:
            bm.faces.new(loops[-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    if axis == "X":
        bmesh.ops.rotate(bm, cent=(x, rings[0][0], z), matrix=Matrix.Rotation(math.radians(90), 3, "Z"), verts=bm.verts)
    elif axis == "Z":
        bmesh.ops.rotate(bm, cent=(x, rings[0][0], z), matrix=Matrix.Rotation(math.radians(-90), 3, "X"), verts=bm.verts)
    ob = _new_obj(name, bm, role, group, 0.0, smooth=True)
    if sharp:
        for p in ob.data.polygons:
            p.use_smooth = False
    return ob


def tube(name, r, y0, y1, role="barrel", seg=None, x=0.0, z=0.0, group="body", bore=0.0):
    """Barrel / tube with a chamfered muzzle and (optionally) a recessed bore."""
    if bore > 0.0:
        rings = [(y0, r), (y1 - 0.0012, r), (y1, r - 0.0012), (y1, bore), (y1 - 0.012, bore * 0.94), (y1 - 0.012, bore * 0.5)]
        return lathe(name, rings, role, seg, x, z, group, cap=True, cap_end=True)
    return lathe(name, [(y0, r), (y1 - 0.0008, r), (y1, r - 0.0008)], role, seg, x, z, group)


def cyl_x(name, r, x0, x1, y, z, role="dark", seg=None, group="body", chamfer=0.0006):
    """Cylinder along X (pins, cams, drum axes) with chamfered ends."""
    if seg is None:
        seg = Q["cyl_seg"]
    c = min(chamfer, r * 0.4, abs(x1 - x0) * 0.4)
    s = 1.0 if x1 > x0 else -1.0
    rings = [(x0, r - c), (x0 + s * c, r), (x1 - s * c, r), (x1, r - c)]
    bm = bmesh.new()
    loops = []
    for (xx, rr) in rings:
        loops.append([bm.verts.new((xx, y + math.cos(i / seg * math.tau) * rr, z + math.sin(i / seg * math.tau) * rr)) for i in range(seg)])
    for k in range(len(loops) - 1):
        a, b = loops[k], loops[k + 1]
        for i in range(seg):
            j = (i + 1) % seg
            bm.faces.new((a[i], a[j], b[j], b[i]))
    bm.faces.new(list(reversed(loops[0])))
    bm.faces.new(loops[-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return _new_obj(name, bm, role, group, 0.0, smooth=True)


def cyl_z(name, r, z0, z1, x, y, role="dark", seg=None, group="body", chamfer=0.0006):
    """Cylinder along Z (turret caps, top screws, monopods)."""
    if seg is None:
        seg = Q["cyl_seg"]
    c = min(chamfer, r * 0.4, abs(z1 - z0) * 0.4)
    s = 1.0 if z1 > z0 else -1.0
    rings = [(z0, r - c), (z0 + s * c, r), (z1 - s * c, r), (z1, r - c)]
    bm = bmesh.new()
    loops = []
    for (zz, rr) in rings:
        loops.append([bm.verts.new((x + math.cos(i / seg * math.tau) * rr, y + math.sin(i / seg * math.tau) * rr, zz)) for i in range(seg)])
    for k in range(len(loops) - 1):
        a, b = loops[k], loops[k + 1]
        for i in range(seg):
            j = (i + 1) % seg
            bm.faces.new((a[i], a[j], b[j], b[i]))
    bm.faces.new(list(reversed(loops[0])))
    bm.faces.new(loops[-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return _new_obj(name, bm, role, group, 0.0, smooth=True)


def screw(name, pos, r=0.0026, h=0.0011, axis="X", side=1, role="barrel", group="body", seg=12):
    """Button-head screw with a recessed socket, sitting on a surface."""
    rings = [(0.0, r), (h * 0.55, r), (h, r * 0.82), (h, r * 0.50), (h * 0.30, r * 0.42), (h * 0.30, 0.0001)]
    bm = bmesh.new()
    loops = []
    for (t, rr) in rings:
        loops.append([bm.verts.new((math.cos(i / seg * math.tau) * rr, t, math.sin(i / seg * math.tau) * rr)) for i in range(seg)])
    for k in range(len(loops) - 1):
        a, b = loops[k], loops[k + 1]
        for i in range(seg):
            j = (i + 1) % seg
            bm.faces.new((a[i], a[j], b[j], b[i]))
    bm.faces.new(list(reversed(loops[0])))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    if axis == "X":
        bmesh.ops.rotate(bm, matrix=Matrix.Rotation(math.radians(90.0 * side), 3, "Z"), verts=bm.verts)
    elif axis == "Z":
        bmesh.ops.rotate(bm, matrix=Matrix.Rotation(math.radians(-90.0), 3, "X"), verts=bm.verts)
    elif axis == "Y":
        bmesh.ops.rotate(bm, matrix=Matrix.Rotation(math.radians(90.0 * side), 3, "X"), verts=bm.verts)
    bmesh.ops.translate(bm, vec=Vector(pos), verts=bm.verts)
    return _new_obj(name, bm, role, group, 0.0, smooth=True)


def pin(name, y, z, x, r=0.0022, role="barrel", group="body", proud=0.0008, seg=14):
    """Cross pin through the receiver, standing slightly proud on both sides."""
    return cyl_x(name, r, -x - proud, x + proud, y, z, role, seg, group, chamfer=proud * 0.6)


# ---------------------------------------------------------------- compound parts

# Picatinny cross-section, measured from the rail top (z = 0 is the tooth top).
_RAIL_BASE = [(-0.0078, -0.0085), (0.0078, -0.0085), (0.0078, -0.0052), (0.0106, -0.0026),
              (-0.0106, -0.0026), (-0.0078, -0.0052)]
_RAIL_TOOTH = [(-0.0106, -0.0030), (0.0106, -0.0030), (0.0106, -0.0006), (0.0088, 0.0),
               (-0.0088, 0.0), (-0.0106, -0.0006)]


def rail(name, y0, y1, z, width=0.021, x=0.0, role="dark", group="body", pitch=0.0105):
    """Picatinny rail: dovetail base + individually chamfered cross teeth."""
    s = width / 0.0212
    L = y1 - y0
    top = z + 0.0085
    base = [(x + px * s, top + pz) for (px, pz) in _RAIL_BASE]
    section_y(name, base, y0, y1, role, 0.0004, group)
    n = max(2, int(L / pitch))
    tooth = [(x + px * s, top + pz) for (px, pz) in _RAIL_TOOTH]
    t = section_y(name + "_t", tooth, y0 + pitch * 0.18, y0 + pitch * 0.18 + pitch * 0.52, role, 0.0005, group)
    arr = t.modifiers.new("arr", "ARRAY")
    arr.count = n
    arr.use_relative_offset = False
    arr.use_constant_offset = True
    arr.constant_offset_displace = (0.0, (L - pitch) / max(1, n - 1), 0.0)
    t.modifiers.move(len(t.modifiers) - 1, 0)
    return t


def slots(target, y0, y1, z, n, size=(0.03, 0.022, 0.008), x=0.0):
    """Boolean-cut a row of M-LOK style slots through ``target``."""
    bm = bmesh.new()
    step = (y1 - y0) / max(1, n)
    for i in range(n):
        yc = y0 + step * (i + 0.5)
        r = bmesh.ops.create_cube(bm, size=1.0)
        vs = r["verts"]
        bmesh.ops.scale(bm, vec=Vector(size), verts=vs)
        bmesh.ops.translate(bm, vec=Vector((x, yc, z)), verts=vs)
    _boolean(target, _cutter(bm))


def vent_holes(target, y0, y1, z, n, r=0.003, x=0.0, axis="X", depth=0.2, seg=12):
    """Boolean-cut a row of round vent holes (through X by default)."""
    step = (y1 - y0) / max(1, n)
    for i in range(n):
        yc = y0 + step * (i + 0.5)
        if axis == "X":
            cut_cyl_x(target, r, x - depth * 0.5, x + depth * 0.5, yc, z, seg)
        else:
            cut_cyl_y(target, r, yc - r, yc + r, x, z, seg)


def serrations(target, y0, y1, z0, z1, x, n=8, depth=0.0011, angle=0.0, group="body"):
    """Real cocking serrations: boolean-cut angled grooves into both sides."""
    step = (y1 - y0) / n
    bm = bmesh.new()
    for i in range(n):
        yc = y0 + step * (i + 0.5)
        for side in (-1, 1):
            r = bmesh.ops.create_cube(bm, size=1.0)
            vs = r["verts"]
            bmesh.ops.scale(bm, vec=Vector((depth * 2.0, step * 0.42, (z1 - z0) * 1.15)), verts=vs)
            if angle:
                bmesh.ops.rotate(bm, matrix=Matrix.Rotation(math.radians(angle), 3, "X"), verts=vs)
            bmesh.ops.translate(bm, vec=Vector((side * x, yc, (z0 + z1) * 0.5)), verts=vs)
    _boolean(target, _cutter(bm))


def port(target, y, z, length, height, x, depth=0.004, group="body", round_ends=True):
    """Real ejection port / window cut into ``target`` (plus a dark liner)."""
    if round_ends:
        cut_slot(target, length, height, (x, y, z), depth=depth * 2.0, axis="X")
    else:
        cut_box(target, (depth * 2.0, length, height), (x, y, z))
    box(target.name + "_liner", (0.0008, length * 0.96, height * 0.94), (x - math.copysign(depth * 0.55, x), y, z), "dark", 0.0, group)


def curved_mag(name, top_y, top_z, length, depth, width=0.024, curve=18.0, role="dark", lip=True, group="mag", rib=True, tilt=0.0):
    """Curved box magazine hanging from (top_y, top_z), curving forward."""
    segs = 10
    bm = bmesh.new()
    rings = []
    for i in range(segs + 1):
        t = i / segs
        ang = math.radians(curve) * t + math.radians(tilt)
        cy = top_y + math.sin(math.radians(curve) * t) * length * 0.35 * t - math.sin(math.radians(tilt)) * length * t
        cz = top_z - length * t
        hw = width * 0.5
        hd = depth * 0.5
        ca, sa = math.cos(ang), math.sin(ang)
        ring = []
        for (dx, dy) in ((-hw, -hd), (hw, -hd), (hw, hd), (-hw, hd)):
            ring.append(bm.verts.new((dx, cy + dy * ca, cz + dy * sa)))
        rings.append(ring)
    for k in range(segs):
        a, b = rings[k], rings[k + 1]
        for i in range(4):
            j = (i + 1) % 4
            bm.faces.new((a[i], a[j], b[j], b[i]))
    bm.faces.new(list(reversed(rings[0])))
    bm.faces.new(rings[-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    ob = _new_obj(name, bm, role, group, 0.0025, 2, 30)
    ang = math.radians(curve) + math.radians(tilt)
    cy = top_y + math.sin(math.radians(curve)) * length * 0.35 - math.sin(math.radians(tilt)) * length
    cz = top_z - length
    box(name + "_plate", (width + 0.004, depth + 0.008, 0.008), (0, cy + 0.002, cz - 0.002), "accent", 0.0015, group, rot=(ang, "X"))
    # floor-plate latch + front/rear spine ribs
    box(name + "_latch", (width * 0.5, 0.004, 0.004), (0, cy + 0.002 + (depth * 0.5 + 0.004) * math.cos(ang), cz - 0.004 + (depth * 0.5 + 0.004) * math.sin(ang)), "barrel", 0.0008, group, rot=(ang, "X"))
    if rib:
        for side in (-1, 1):
            for k in (-0.25, 0.25):
                box("%s_rib%d_%d" % (name, side, int(k * 100)), (0.0018, depth * 0.22, length * 0.62),
                    (side * (width * 0.5 + 0.0004),
                     top_y + math.sin(math.radians(curve) * 0.5) * length * 0.1 - math.sin(math.radians(tilt)) * length * 0.45 + k * depth,
                     top_z - length * 0.45), role, 0.0006, group,
                    rot=(math.radians(curve) * 0.45 + math.radians(tilt), "X"))
        # witness holes down the back spine
        for k in range(3):
            t = 0.35 + k * 0.2
            a2 = math.radians(curve) * t + math.radians(tilt)
            wy = top_y + math.sin(math.radians(curve) * t) * length * 0.35 * t - math.sin(math.radians(tilt)) * length * t
            wz = top_z - length * t
            cyl_x("%s_wit%d" % (name, k), 0.0018, -width * 0.5 - 0.0005, width * 0.5 + 0.0005,
                  wy - (depth * 0.5 + 0.0002) * math.cos(a2), wz - (depth * 0.5 + 0.0002) * math.sin(a2), "barrel", 8, group)
    return ob


def straight_mag(name, top_y, top_z, length, depth, width=0.024, role="dark", tilt=0.0, group="mag", window=False):
    return curved_mag(name, top_y, top_z, length, depth, width, 0.0, role, True, group, rib=True, tilt=tilt)


def drum(name, cy, cz, r, thick, role="dark", group="mag", x=0.0):
    cyl_x(name, r, x - thick * 0.5, x + thick * 0.5, cy, cz, role, 36, group)
    cyl_x(name + "_cap", r * 0.45, x - thick * 0.5 - 0.003, x + thick * 0.5 + 0.003, cy, cz, "barrel", 24, group)
    cyl_x(name + "_rim", r * 1.03, x - thick * 0.18, x + thick * 0.18, cy, cz, "accent", 36, group)
    for i in range(8):
        a = i * math.tau / 8
        screw("%s_s%d" % (name, i), (x + thick * 0.5, cy + math.cos(a) * r * 0.72, cz + math.sin(a) * r * 0.72), 0.0022, 0.0009, "X", 1, "barrel", group)


def checker(name, poly, x, pitch=0.0042, height=0.0009, role="grip", group="body", margin=0.006, both=True):
    """Diamond checkering: real pyramids inside a 2D outline, on the side faces."""
    ys = [p[0] for p in poly]
    zs = [p[1] for p in poly]
    y0, y1, z0, z1 = min(ys) + margin, max(ys) - margin, min(zs) + margin, max(zs) - margin
    if y1 <= y0 or z1 <= z0:
        return None
    bm = bmesh.new()
    n = 0
    rows = int((z1 - z0) / (pitch * 0.5)) + 1
    cols = int((y1 - y0) / (pitch * 0.5)) + 1
    for r in range(rows):
        for c in range(cols):
            cy = y0 + c * pitch * 0.5
            cz = z0 + r * pitch * 0.5
            if (r + c) % 2:
                continue
            h = pitch * 0.5
            if not all(_point_in_poly(cy + dy, cz + dz, poly) for (dy, dz) in ((h, h), (-h, h), (h, -h), (-h, -h))):
                continue
            for side in ((-1, 1) if both else (1,)):
                sx = side * x
                v = [bm.verts.new((sx, cy + dy, cz + dz)) for (dy, dz) in ((h, 0), (0, h), (-h, 0), (0, -h))]
                apex = bm.verts.new((sx + side * height, cy, cz))
                for i in range(4):
                    j = (i + 1) % 4
                    if side > 0:
                        bm.faces.new((v[i], v[j], apex))
                    else:
                        bm.faces.new((v[j], v[i], apex))
                n += 1
    if n == 0:
        bm.free()
        return None
    ob = _new_obj(name, bm, role, group, 0.0, smooth=False)
    return ob


def pistol_grip(name, top_y, top_z, height=0.095, depth=0.034, width=0.028, rake=18.0, role="grip", group="body", fingers=True, checker_pitch=0.0042):
    """Ergonomic pistol grip with front strap finger grooves, raked back."""
    r = math.radians(rake)
    pts = []
    n = 8
    for i in range(n + 1):
        t = i / n
        bulge = 0.0035 * math.sin(t * math.pi * 3.0) if fingers else 0.0
        pts.append((depth * 0.5 + bulge, -height * t))
    pts.append((depth * 0.45, -height - 0.006))
    pts.append((-depth * 0.55, -height - 0.008))
    pts.append((-depth * 0.62, -height * 0.55))
    pts.append((-depth * 0.5, 0.0))
    rp = []
    for (y, z) in pts:
        yy = y * math.cos(r) + z * math.sin(r)
        zz = z * math.cos(r) - y * math.sin(r)
        rp.append((top_y + yy, top_z + zz))
    rp.reverse()
    ob = prof(name, rp, width, role, bevel=0.004, group=group, seg=3, rnd=0.003)
    # side panels: diamond checkering + a moulded border frame
    inset = [(top_y + (y - top_y) * 0.92 - 0.0005, top_z + (z - top_z) * 0.86 - 0.004) for (y, z) in rp]
    checker(name + "_chk", inset, width * 0.5 - 0.0002, checker_pitch, 0.0009, role, group, margin=0.004)
    return ob


def trigger_group(top_y, top_z, group="body", role="dark"):
    """Trigger guard loop (with a real opening) + curved trigger blade."""
    gy, gz = top_y, top_z
    prof("TriggerGuard", [(gy + 0.052, gz), (gy + 0.050, gz - 0.026), (gy + 0.038, gz - 0.032), (gy - 0.004, gz - 0.032),
                          (gy - 0.004, gz - 0.027), (gy + 0.036, gz - 0.027), (gy + 0.045, gz - 0.022), (gy + 0.047, gz)],
         0.010, role, bevel=0.0012, group=group, rnd=0.0025)
    prof("Trigger", [(gy + 0.022, gz + 0.004), (gy + 0.0265, gz - 0.008), (gy + 0.0255, gz - 0.017), (gy + 0.0215, gz - 0.0215),
                     (gy + 0.0195, gz - 0.019), (gy + 0.0215, gz - 0.010), (gy + 0.0185, gz + 0.004)],
         0.005, "barrel", bevel=0.0008, group=group, rnd=0.0012)


def stock_fixed(name, y_front, z_top, length=0.24, h_front=0.05, h_back=0.11, drop=0.025, role="accent", width=0.036, group="body", thumbhole=False):
    yb = y_front - length
    pts = [(y_front, z_top), (y_front, z_top - h_front), (yb + 0.05, z_top - drop - h_back + 0.012),
           (yb, z_top - drop - h_back), (yb, z_top - drop + 0.004), (yb + 0.02, z_top - drop + 0.008)]
    ob = prof(name, list(reversed(pts)), width, role, bevel=0.004, group=group, seg=3, chamfer=0.009, chamfer_bot=0.009, rnd=0.006)
    box(name + "_pad", (width + 0.004, 0.014, h_back + 0.006), (0, yb - 0.006, z_top - drop - h_back * 0.5 + 0.002), "grip", 0.003, group)
    # recoil-pad grooves
    for i in range(5):
        zz = z_top - drop - h_back + 0.012 + i * (h_back - 0.024) / 4.0
        box("%s_pgr%d" % (name, i), (width + 0.005, 0.004, 0.004), (0, yb - 0.012, zz), "dark", 0.0008, group)
    # sling slot + grip cap screws
    cut_slot(ob, 0.03, 0.008, (0, yb + 0.03, z_top - drop - h_back * 0.55), depth=width + 0.02, axis="X")
    screw(name + "_s0", (width * 0.5, y_front - 0.03, z_top - h_front * 0.5), 0.003, 0.001, "X", 1, "barrel", group)
    screw(name + "_s1", (-width * 0.5, y_front - 0.03, z_top - h_front * 0.5), 0.003, 0.001, "X", -1, "barrel", group)
    return ob


def stock_skeleton(name, y_front, z_top, length=0.22, height=0.10, role="dark", group="body", tube_r=0.0075):
    """Folding/skeletal stock: two struts + butt plate."""
    yb = y_front - length
    zt, zb = z_top - 0.006, z_top - height
    tube(name + "_top", tube_r, yb, y_front, role, 16, 0, zt, group)
    bm_len = math.hypot(length, zb - (z_top - 0.05))
    ang = math.atan2((z_top - 0.05) - zb, length)
    box(name + "_low", (0.010, bm_len, 0.012), (0, (yb + y_front) * 0.5, (zb + z_top - 0.05) * 0.5), role, 0.002, group, rot=(ang, "X"))
    box(name + "_butt", (0.034, 0.016, height + 0.012), (0, yb, (zt + zb) * 0.5), "grip", 0.004, group)
    box(name + "_hinge", (0.026, 0.02, 0.05), (0, y_front + 0.004, z_top - 0.03), "dark", 0.002, group)
    pin(name + "_pin", y_front + 0.004, z_top - 0.03, 0.013, 0.003, "barrel", group)


def stock_buffer(name, y_front, z_top, length=0.21, role="accent", group="body"):
    """Collapsible carbine stock on buffer tube."""
    tube(name + "_tube", 0.0145, y_front - length + 0.02, y_front, "dark", 24, 0, z_top - 0.022, group)
    yb = y_front - length
    pts = [(yb + 0.11, z_top - 0.002), (yb + 0.11, z_top - 0.044), (yb + 0.05, z_top - 0.105),
           (yb, z_top - 0.112), (yb, z_top + 0.004), (yb + 0.03, z_top + 0.008)]
    ob = prof(name, list(reversed(pts)), 0.034, role, bevel=0.004, group=group, seg=3, chamfer=0.007, chamfer_bot=0.007, rnd=0.005)
    box(name + "_pad", (0.038, 0.012, 0.118), (0, yb - 0.004, z_top - 0.052), "grip", 0.003, group)
    # castle nut + end plate + adjustment lever + QD socket
    lathe(name + "_nut", [(y_front - 0.012, 0.0185), (y_front - 0.011, 0.0195), (y_front - 0.003, 0.0195), (y_front - 0.002, 0.0185)],
          "barrel", 16, 0, z_top - 0.022, group)
    box(name + "_lever", (0.010, 0.045, 0.008), (0, yb + 0.08, z_top - 0.046), "dark", 0.002, group)
    cut_cyl_x(ob, 0.006, -0.03, 0.03, yb + 0.03, z_top - 0.08, 14)
    for i in range(4):
        cut_slot(ob, 0.022, 0.006, (0, yb + 0.02 + i * 0.0, z_top - 0.02 - i * 0.012), depth=0.06, axis="X", seg=4)
    return ob


def muzzle_brake(name, y, z, r=0.012, length=0.05, role="dark", ports=3, group="body"):
    """Ported muzzle brake with real baffle cuts."""
    rings = [(y, r * 0.8), (y + 0.004, r), (y + 0.003 + length * 0.12, r), (y + length - 0.004, r), (y + length, r * 0.85),
             (y + length, r * 0.42), (y + length - 0.02, r * 0.42)]
    ob = lathe(name, rings, role, 20, 0, z, group, cap_end=True)
    step = (length * 0.78) / max(1, ports)
    for i in range(ports):
        yy = y + length * 0.16 + step * (i + 0.5)
        cut_slot(ob, step * 0.55, r * 1.25, (0, yy, z), depth=r * 4.0, axis="X", seg=4)
    lathe(name + "_bore", [(y + length - 0.021, r * 0.40), (y + length - 0.020, r * 0.40)], "dark", 12, 0, z, group)
    return ob


def flash_hider(name, y, z, r=0.0105, length=0.045, group="body"):
    """Birdcage flash hider with real slots and a recessed bore."""
    rings = [(y, r * 0.75), (y + 0.006, r), (y + 0.008, r), (y + 0.010, r * 0.92), (y + length, r * 0.92),
             (y + length + 0.002, r * 0.82), (y + length + 0.002, r * 0.46), (y + length - 0.014, r * 0.46)]
    ob = lathe(name, rings, "dark", 20, 0, z, group, cap_end=True)
    for i in range(6):
        a = i * math.tau / 6 + math.tau / 12
        bm = bmesh.new()
        seg = 10
        r0, r1 = r * 0.55, r * 1.3
        yc0, yc1 = y + 0.014, y + length - 0.004
        w = 0.22
        a0, a1 = a - w, a + w
        pts = []
        for k in range(seg + 1):
            aa = a0 + (a1 - a0) * k / seg
            pts.append((math.cos(aa), math.sin(aa)))
        lo = [bm.verts.new((cx * r0, yc0, z + cz * r0)) for (cx, cz) in pts]
        hi = [bm.verts.new((cx * r1, yc0, z + cz * r1)) for (cx, cz) in pts]
        lo2 = [bm.verts.new((cx * r0, yc1, z + cz * r0)) for (cx, cz) in pts]
        hi2 = [bm.verts.new((cx * r1, yc1, z + cz * r1)) for (cx, cz) in pts]
        n = len(pts)
        bm.faces.new(list(reversed(lo)))
        bm.faces.new(hi)
        bm.faces.new(lo2)
        bm.faces.new(list(reversed(hi2)))
        for i2 in range(n):
            j = (i2 + 1) % n
            bm.faces.new((lo[i2], lo[j], hi[j], hi[i2]))
            bm.faces.new((lo2[i2], lo2[j], hi2[j], hi2[i2]))
        bm.faces.new((lo[0], hi[0], hi2[0], lo2[0]))
        bm.faces.new((hi[n - 1], lo[n - 1], lo2[n - 1], hi2[n - 1]))
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        _boolean(ob, _cutter(bm))
    lathe(name + "_bore", [(y + length - 0.015, r * 0.44), (y + length - 0.014, r * 0.44)], "dark", 12, 0, z, group)
    return ob


def suppressor(name, y, z, r=0.019, length=0.17, role="dark", group="body"):
    """Monolithic suppressor with knurled collar, end cap and recessed bore."""
    rings = [(y, r * 0.55), (y + 0.008, r * 0.62), (y + 0.012, r * 0.92), (y + 0.016, r), (y + 0.022, r * 0.97),
             (y + length - 0.02, r * 0.97), (y + length - 0.016, r), (y + length - 0.006, r), (y + length, r * 0.94),
             (y + length, r * 0.40), (y + length - 0.02, r * 0.40)]
    ob = lathe(name, rings, role, 28, 0, z, group, cap_end=True)
    for k in range(3):
        yy = y + 0.03 + k * (length - 0.06) / 2
        lathe(name + "_band%d" % k, [(yy, r + 0.0008), (yy + 0.001, r + 0.0012), (yy + 0.005, r + 0.0012), (yy + 0.006, r + 0.0008)],
              "accent", 28, 0, z, group, cap=False)
    # wrench flats on the mount collar
    for i in range(6):
        a = i * math.tau / 6
        cut_box(ob, (r * 0.5, 0.010, r * 0.5), (math.cos(a) * r * 0.75, y + 0.010, z + math.sin(a) * r * 0.75), rot=(a, "Y"))
    return ob


def front_sight_post(y, z_base, z_top, x=0.0, group="body", hooded=True):
    box("FrontPost", (0.0025, 0.004, z_top - z_base), (x, y, (z_base + z_top) * 0.5), "dark", 0.0003, group)
    if hooded:
        prof("FrontSight", [(y - 0.006, z_base), (y + 0.006, z_base), (y + 0.004, z_top + 0.003), (y - 0.004, z_top + 0.003),
                            (y - 0.004, z_top + 0.0015), (y + 0.003, z_top + 0.0015), (y + 0.004, z_base + 0.002), (y - 0.005, z_base + 0.002)],
             0.016, "dark", bevel=0.0006, group=group, rnd=0.0008)


def rear_aperture(y, z_base, z_center, x=0.0, group="body", ring=0.0045):
    """Ghost-ring rear sight (square aperture frame). Aperture centre at z_center."""
    t = 0.0022
    o = ring + t * 0.5
    box("RearSight", (o * 2 + t, 0.004, t), (x, y, z_center + o), "dark", 0.0003, group)
    box("RearSight.001", (o * 2 + t, 0.004, t), (x, y, z_center - o), "dark", 0.0003, group)
    for side in (-1, 1):
        box("RearEar" + (".001" if side > 0 else ""), (t, 0.004, z_center + o - z_base + t), (x + side * o, y, (z_base + z_center + o) * 0.5), "dark", 0.0003, group)
    box("RearBase", (0.022, 0.016, 0.006), (x, y, z_base + 0.003), "dark", 0.0008, group)
    for side in (-1, 1):
        cyl_x("RearKnob%d" % side, 0.0035, x + side * 0.011, x + side * 0.016, y, z_base + 0.004, "barrel", 10, group)


def text_mark(name, text, loc, size=0.006, face="R", role="mark", group="body", depth=0.0003):
    """Engraved/printed marking as real geometry (no decals -> no z-fighting)."""
    cu = bpy.data.curves.new(name, "FONT")
    cu.body = text
    cu.size = size
    cu.extrude = depth
    cu.resolution_u = 2
    cu.align_x = "CENTER"
    cu.align_y = "CENTER"
    ob = bpy.data.objects.new(name, cu)
    bpy.context.scene.collection.objects.link(ob)
    if face == "R":
        ob.rotation_euler = (math.radians(90), 0, math.radians(90))
    else:
        ob.rotation_euler = (math.radians(90), 0, math.radians(-90))
    ob.location = loc
    dg = bpy.context.evaluated_depsgraph_get()
    me = bpy.data.meshes.new_from_object(ob.evaluated_get(dg))
    mw = ob.matrix_world.copy()
    bpy.data.objects.remove(ob)
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    ob.matrix_world = mw
    ob.data.materials.clear()
    ob.data.materials.append(role_mat(role))
    _PARTS.append((ob, group))
    return ob


def rivets(prefix, pts, x, r=0.0022, role="barrel", group="body"):
    for i, (y, z) in enumerate(pts):
        for side in (-1, 1):
            screw("%s_%d_%d" % (prefix, i, side), (side * x, y, z), r, 0.0010, "X", side, role, group)


# ---------------------------------------------------------------- extra assemblies

def knurl_ring(name, y, z, r, length=0.008, teeth=24, role="barrel", group="body", x=0.0):
    """Knurled adjustment ring: a ring with radial ridges."""
    bm = bmesh.new()
    n = teeth * 2
    lo, hi = [], []
    for i in range(n):
        a = i / n * math.tau
        rr = r + (0.0007 if i % 2 == 0 else 0.0)
        lo.append(bm.verts.new((x + math.cos(a) * rr, y, z + math.sin(a) * rr)))
        hi.append(bm.verts.new((x + math.cos(a) * rr, y + length, z + math.sin(a) * rr)))
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((lo[i], lo[j], hi[j], hi[i]))
    bm.faces.new(list(reversed(lo)))
    bm.faces.new(hi)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return _new_obj(name, bm, role, group, 0.0, smooth=False)


def serrations_legacy(prefix, y0, y1, z0, z1, x, n=8, role="dark", group="body"):
    """Raised cocking serrations (kept for designs that still ask for them)."""
    step = (y1 - y0) / n
    for i in range(n):
        for side in (-1, 1):
            box("%s_%d_%d" % (prefix, i, side), (0.0012, step * 0.45, z1 - z0), (side * x, y0 + step * (i + 0.5), (z0 + z1) * 0.5), role, 0.0, group)


def port_plate(name, y, z, length, height, x, role="dark", group="body"):
    """Legacy dark inset plate standing 0.4 mm proud of the side."""
    box(name, (0.0012, length, height), (x + 0.0002, y, z), role, 0.0003, group)


def vgrip(name, y, z_top, length=0.075, r=0.0125, role="grip", group="body", angle=0.0, ribs=5):
    rings = [(0.0, r * 0.9), (0.006, r), (length - 0.012, r * 0.92), (length, r * 0.82)]
    bm = bmesh.new()
    loops = []
    for (h, rr) in rings:
        loop = [bm.verts.new((math.cos(i / 20 * math.tau) * rr, y + math.sin(i / 20 * math.tau) * rr, z_top - h)) for i in range(20)]
        loops.append(loop)
    for k in range(len(loops) - 1):
        a, b = loops[k], loops[k + 1]
        for i in range(20):
            j = (i + 1) % 20
            bm.faces.new((a[i], a[j], b[j], b[i]))
    bm.faces.new(list(reversed(loops[0])))
    bm.faces.new(loops[-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    if angle:
        bmesh.ops.rotate(bm, cent=(0, y, z_top), matrix=Matrix.Rotation(math.radians(angle), 3, "X"), verts=bm.verts)
    o = _new_obj(name, bm, role, group)
    box(name + "_clamp", (0.022, 0.03, 0.01), (0, y, z_top + 0.003), "dark", 0.0015, group)
    for i in range(ribs):
        h = length * (0.22 + 0.6 * i / max(1, ribs - 1))
        knurl_ring("%s_rib%d" % (name, i), y - 0.0025, z_top - h, r * 0.97, 0.005, 18, role, group)
    return o


def scope(name, y0, y1, z, r_tube=0.0127, r_obj=0.022, r_eye=0.019, role="dark", group="body", turrets=True):
    L = y1 - y0
    rings = [(y0, r_eye * 0.8), (y0 + 0.004, r_eye), (y0 + 0.018, r_eye), (y0 + 0.022, r_eye * 0.94), (y0 + 0.05, r_eye * 0.94),
             (y0 + 0.07, r_tube), (y1 - 0.075, r_tube), (y1 - 0.045, r_obj), (y1 - 0.008, r_obj), (y1 - 0.004, r_obj * 0.96),
             (y1, r_obj * 0.96), (y1, r_obj * 0.86), (y1 - 0.010, r_obj * 0.84)]
    lathe(name, rings, role, 28, 0, z, group, cap_end=True)
    lathe(name + "_lensF", [(y1 - 0.011, r_obj * 0.85), (y1 - 0.010, r_obj * 0.85)], "glow", 24, 0, z, group)
    lathe(name + "_lensR", [(y0 + 0.003, r_eye * 0.78), (y0 + 0.004, r_eye * 0.78)], "glow", 24, 0, z, group)
    knurl_ring(name + "_mag", y0 + 0.020, z, r_eye * 0.99, 0.016, 28, role, group)
    knurl_ring(name + "_zoom", y1 - 0.052, z, r_obj * 0.99, 0.014, 28, role, group)
    if turrets:
        mid = y0 + L * 0.5
        cyl_x(name + "_turR", 0.0105, r_tube - 0.002, r_tube + 0.016, mid, z, role, 20, group)
        knurl_ring(name + "_turRk", mid - 0.006, z, 0.0112, 0.012, 20, role, group, x=r_tube + 0.012)
        cyl_z(name + "_turT", 0.0105, z + r_tube - 0.002, z + r_tube + 0.017, 0, mid, role, 20, group)
        knurl_ring(name + "_turTk", mid - 0.006, z + r_tube + 0.012, 0.0112, 0.012, 20, role, group)
        box(name + "_saddle", (0.03, 0.05, 0.016), (0, mid, z), role, 0.003, group)
        screw(name + "_s0", (0.015, mid - 0.015, z), 0.002, 0.0008, "X", 1, "barrel", group)
        screw(name + "_s1", (0.015, mid + 0.015, z), 0.002, 0.0008, "X", 1, "barrel", group)


def scope_rings(y_list, z_rail, z_scope, r=0.0135, group="body"):
    for i, y in enumerate(y_list):
        box("Ring%d_base" % i, (0.024, 0.016, z_scope - z_rail), (0, y, (z_rail + z_scope) * 0.5), "dark", 0.002, group)
        lathe("Ring%d" % i, [(y - 0.008, r + 0.003), (y - 0.007, r + 0.0036), (y + 0.007, r + 0.0036), (y + 0.008, r + 0.003)],
              "dark", 24, 0, z_scope, group)
        for side in (-1, 1):
            screw("Ring%d_s%d" % (i, side), (side * (r + 0.0036), y, z_scope + 0.004), 0.0018, 0.0008, "X", side, "barrel", group)
            screw("Ring%d_t%d" % (i, side), (side * 0.012, y, z_rail + 0.004), 0.0018, 0.0008, "X", side, "barrel", group)


def bipod(y, z, length=0.17, folded=True, group="body"):
    box("BipodMount", (0.03, 0.03, 0.02), (0, y, z - 0.01), "dark", 0.002, group)
    for side in (-1, 1):
        if folded:
            tube("BipodLeg%d" % side, 0.0045, y, y + length, "dark", 12, side * 0.013, z - 0.016, group)
            lathe("BipodExt%d" % side, [(y + length * 0.45, 0.0055), (y + length * 0.5, 0.0055)], "barrel", 12, side * 0.013, z - 0.016, group)
            box("BipodFoot%d" % side, (0.012, 0.012, 0.008), (side * 0.013, y + length, z - 0.016), "grip", 0.002, group)
            screw("BipodPivot%d" % side, (side * 0.015, y + 0.004, z - 0.012), 0.0022, 0.0009, "X", side, "barrel", group)


def carry_handle(y0, y1, z, h=0.03, group="body", role="primary"):
    prof("CarryHandle", [(y0, z), (y1, z), (y1 - 0.01, z + h), (y0 + 0.012, z + h)], 0.016, role, bevel=0.003, group=group, rnd=0.004)


def sling_loop(y, z, x=0.0, group="body"):
    box("Sling_%d" % int(y * 1000), (0.004, 0.016, 0.01), (x, y, z), "barrel", 0.001, group)


def cheek_riser(y0, y1, z, h=0.012, w=0.03, group="body", role="grip"):
    box("Cheek", (w, y1 - y0, h), (0, (y0 + y1) * 0.5, z + h * 0.5), role, 0.004, group)
    for yy in (y0 + 0.012, y1 - 0.012):
        screw("CheekS_%d" % int(yy * 1000), (w * 0.5, yy, z + h * 0.4), 0.002, 0.0008, "X", 1, "barrel", group)
        screw("CheekS2_%d" % int(yy * 1000), (-w * 0.5, yy, z + h * 0.4), 0.002, 0.0008, "X", -1, "barrel", group)


def heat_shield(name, y0, y1, z, r, holes=6, role="dark", group="body"):
    """Perforated barrel shroud: lathed shell with real vent holes."""
    rings = [(y0, r * 0.9), (y0 + 0.004, r), (y1 - 0.004, r), (y1, r * 0.9)]
    ob = lathe(name, rings, role, 24, 0, z, group, cap=False)
    step = (y1 - y0) / (holes + 1)
    for i in range(holes):
        yy = y0 + step * (i + 1)
        cut_slot(ob, step * 0.5, r * 0.42, (0, yy, z + r * 0.45), depth=r * 4.0, axis="Z", seg=5)
        for side in (-1, 1):
            cut_slot(ob, step * 0.5, r * 0.42, (side * r * 0.45, yy, z), depth=r * 4.0, axis="X", seg=5)
    # inner liner so the holes show a dark barrel instead of see-through
    tube(name + "_liner", r * 0.80, y0 + 0.004, y1 - 0.004, "barrel", 20, 0, z, group)
    for yy in (y0 + 0.006, y1 - 0.012):
        lathe("%s_band%d" % (name, int(yy * 1000)), [(yy, r + 0.0006), (yy + 0.006, r + 0.0006)], "accent", 24, 0, z, group, cap=False)
    return ob


def barrel(name, y0, y1, z, r, role="barrel", group="body", seg=None, bore=None, crown=True):
    """Barrel with a stepped profile and a recessed bore at the muzzle."""
    if bore is None:
        bore = r * 0.58
    rings = [(y0, r), (y1 - 0.0016, r), (y1 - 0.0008, r - 0.0008), (y1, r - 0.0016),
             (y1, bore + 0.0006), (y1 - 0.0012, bore), (y1 - 0.014, bore * 0.96), (y1 - 0.014, bore * 0.5)]
    return lathe(name, rings, role, seg, 0, z, group, cap_end=True)


def gas_block(name, y, z, bore_z, size=(0.02, 0.03, 0.036), role="dark", group="body"):
    box(name, size, (0, y, z), role, 0.002, group)
    pin(name + "_pin", y, z, size[0] * 0.5, 0.0018, "barrel", group)
    return last()


def selector_lever(name, x, y, z, side=1, role="dark", group="body", length=0.016):
    """Fire-selector lever with a pivot screw."""
    cyl_x(name + "_piv", 0.0042, side * x, side * (x + 0.0022), y, z, role, 14, group)
    box(name, (0.0026, length, 0.0046), (side * (x + 0.0018), y + length * 0.35, z), role, 0.0009, group, rot=(math.radians(-18 * side), "X"))
    screw(name + "_s", (side * (x + 0.0022), y, z), 0.0018, 0.0007, "X", side, "barrel", group)
    return last()


def charging_handle(name, x, y, z, size=(0.014, 0.012, 0.01), role="barrel", group="bolt", side=1):
    """Charging handle with a knurled latch pad and a stem."""
    box(name, size, (x, y, z), role, 0.002, group)
    knurl_ring(name + "_kn", y - size[1] * 0.5, z, size[2] * 0.62, size[1], 14, role, group, x=x)
    return last()


def mag_well(target, y0, y1, z_top, z_bot, depth, x=0.0, group="body"):
    """Cut a real magazine well into a receiver and add a flared lip."""
    cut_box(target, (depth, y1 - y0, (z_top - z_bot) + 0.02), (x, (y0 + y1) * 0.5, z_bot - 0.01))
    box(target.name + "_lip", (depth + 0.004, (y1 - y0) + 0.004, 0.003), (x, (y0 + y1) * 0.5, z_bot + 0.0015), "accent", 0.001, group)
    return last()


def trigger_guard_cut(target, pts, width, x=0.0):
    """Cut the trigger-guard opening out of a solid lower receiver."""
    return cut_prof(target, round_pts(pts, 0.004), width, x)

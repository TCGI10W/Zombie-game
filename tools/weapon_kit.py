"""Parametric hard-surface weapon kit for Dead Protocol (Blender 5.x, bpy).

Original designs only. Every part is built from bevelled extruded side
profiles, lathed tubes and boxes, so silhouettes read at viewmodel distance
while staying inside a small triangle budget.

Coordinates (Blender): +Y = muzzle direction, +Z = up, +X = right.
glTF export maps this to Godot (-Z forward, +Y up).

Materials are *role slots* named ``WPN_<role>`` with no textures. Godot's
``WeaponRigBuilder`` swaps each slot for a shared triplanar PBR material
(primary / accent / barrel / dark / grip / wood / brass / glow), so the whole
armory shares one texture set and every camo works on every gun.
"""

import math

import bmesh
import bpy
from mathutils import Matrix, Vector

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


def _new_obj(name, bm, role, group, bevel=0.0, seg=2, angle=40.0, smooth=True):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    me.materials.append(role_mat(role))
    if bevel > 0.0:
        md = ob.modifiers.new("bev", "BEVEL")
        md.width = bevel
        md.segments = seg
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


# ---------------------------------------------------------------- primitives

def prof(name, pts, width, role="primary", x=0.0, bevel=0.0015, group="body", seg=2, chamfer=0.0, chamfer_bot=None):
    """Extrude a side profile [(y, z), ...] to +-width/2 on X.

    chamfer > 0 intersects the prism with a chamfered cross-section (top edges
    cut by ``chamfer``, bottom edges by ``chamfer_bot``), giving slides,
    receivers and stocks a real 3D section instead of a flat slab."""
    ob = _prof_raw(name, pts, width, role, x, bevel, group, seg)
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
        me = bpy.data.meshes.new("sec")
        bm.to_mesh(me)
        bm.free()
        cut = bpy.data.objects.new("sec", me)
        bpy.context.scene.collection.objects.link(cut)
        cut.hide_render = True
        cut.hide_viewport = True
        md = ob.modifiers.new("section", "BOOLEAN")
        md.operation = "INTERSECT"
        md.solver = "EXACT"
        md.object = cut
        ob.modifiers.move(len(ob.modifiers) - 1, 0)
        _CUTTERS.append(cut)
    return ob


def _prof_raw(name, pts, width, role="primary", x=0.0, bevel=0.0015, group="body", seg=2):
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


def top_prof(name, pts_xy, z0, z1, role="primary", bevel=0.0012, group="body"):
    """Extrude a top-view outline [(x, y), ...] between heights z0..z1."""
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


def box(name, size, center, role="primary", bevel=0.001, group="body", rot=None):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    bmesh.ops.scale(bm, vec=Vector(size), verts=bm.verts)
    if rot is not None:
        bmesh.ops.rotate(bm, matrix=Matrix.Rotation(rot[0], 3, rot[1]), verts=bm.verts)
    bmesh.ops.translate(bm, vec=Vector(center), verts=bm.verts)
    return _new_obj(name, bm, role, group, bevel, 2)


def lathe(name, rings, role="barrel", seg=20, x=0.0, z=0.0, group="body", axis="Y", cap=True, sharp=False):
    """Surface of revolution along +Y. rings = [(y, radius), ...]."""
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
        bm.faces.new(loops[-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    if axis == "X":
        bmesh.ops.rotate(bm, cent=(x, rings[0][0], z), matrix=Matrix.Rotation(math.radians(90), 3, "Z"), verts=bm.verts)
    ob = _new_obj(name, bm, role, group, 0.0, smooth=True)
    if sharp:
        for p in ob.data.polygons:
            p.use_smooth = False
    return ob


def tube(name, r, y0, y1, role="barrel", seg=20, x=0.0, z=0.0, group="body"):
    return lathe(name, [(y0, r), (y1, r)], role, seg, x, z, group)


def cyl_x(name, r, x0, x1, y, z, role="dark", seg=16, group="body"):
    """Cylinder along X (pins, cams, drum axes)."""
    bm = bmesh.new()
    a_loop, b_loop = [], []
    for i in range(seg):
        a = (i / seg) * math.tau
        a_loop.append(bm.verts.new((x0, y + math.cos(a) * r, z + math.sin(a) * r)))
        b_loop.append(bm.verts.new((x1, y + math.cos(a) * r, z + math.sin(a) * r)))
    for i in range(seg):
        j = (i + 1) % seg
        bm.faces.new((a_loop[i], a_loop[j], b_loop[j], b_loop[i]))
    bm.faces.new(list(reversed(a_loop)))
    bm.faces.new(b_loop)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return _new_obj(name, bm, role, group, 0.0008, 1, 50)


# ---------------------------------------------------------------- compound parts

def rail(name, y0, y1, z, width=0.021, x=0.0, role="dark", group="body", pitch=0.0105):
    """Picatinny-style rail: base + cross teeth (array)."""
    L = y1 - y0
    box(name, (width, L, 0.005), (x, (y0 + y1) * 0.5, z + 0.0025), role, 0.0006, group)
    n = max(2, int(L / pitch))
    t = box(name + "_t", (width, pitch * 0.55, 0.0035), (x, y0 + pitch * 0.5, z + 0.0065), role, 0.0005, group)
    arr = t.modifiers.new("arr", "ARRAY")
    arr.count = n
    arr.use_relative_offset = False
    arr.use_constant_offset = True
    arr.constant_offset_displace = (0.0, (L - pitch) / max(1, n - 1), 0.0)
    t.modifiers.move(len(t.modifiers) - 1, 0)
    return t


def slots(target, y0, y1, z, n, size=(0.03, 0.022, 0.008), x=0.0):
    """Boolean-cut a row of slots (M-LOK style) through ``target``."""
    bm = bmesh.new()
    step = (y1 - y0) / max(1, n)
    for i in range(n):
        yc = y0 + step * (i + 0.5)
        r = bmesh.ops.create_cube(bm, size=1.0)
        vs = r["verts"]
        bmesh.ops.scale(bm, vec=Vector(size), verts=vs)
        bmesh.ops.translate(bm, vec=Vector((x, yc, z)), verts=vs)
    me = bpy.data.meshes.new("cut")
    bm.to_mesh(me)
    bm.free()
    cut = bpy.data.objects.new("cut", me)
    bpy.context.scene.collection.objects.link(cut)
    cut.hide_render = True
    cut.hide_viewport = True
    md = target.modifiers.new("slots", "BOOLEAN")
    md.operation = "DIFFERENCE"
    md.solver = "EXACT"
    md.object = cut
    target.modifiers.move(len(target.modifiers) - 1, 0)
    _CUTTERS.append(cut)


_CUTTERS = []


def curved_mag(name, top_y, top_z, length, depth, width=0.024, curve=18.0, role="dark", lip=True, group="mag", rib=True, tilt=0.0):
    """Curved box magazine hanging from (top_y, top_z), curving forward."""
    segs = 8
    bm = bmesh.new()
    rings = []
    for i in range(segs + 1):
        t = i / segs
        ang = math.radians(curve) * t + math.radians(tilt)
        # path: start at top, going down, bending forward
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
    # base plate
    last_t = 1.0
    ang = math.radians(curve) + math.radians(tilt)
    cy = top_y + math.sin(math.radians(curve)) * length * 0.35 - math.sin(math.radians(tilt)) * length
    cz = top_z - length
    box(name + "_plate", (width + 0.004, depth + 0.008, 0.008), (0, cy + 0.002, cz - 0.002), "accent", 0.0015, group, rot=(ang, "X"))
    if rib:
        for side in (-1, 1):
            box(name + "_rib%d" % side, (0.002, depth * 0.35, length * 0.55), (side * (width * 0.5 + 0.0006), top_y + math.sin(math.radians(curve) * 0.5) * length * 0.1 - math.sin(math.radians(tilt)) * length * 0.45, top_z - length * 0.45), role, 0.0006, group, rot=(math.radians(curve) * 0.45 + math.radians(tilt), "X"))
    return ob


def straight_mag(name, top_y, top_z, length, depth, width=0.024, role="dark", tilt=0.0, group="mag", window=False):
    return curved_mag(name, top_y, top_z, length, depth, width, 0.0, role, True, group, rib=True, tilt=tilt)


def drum(name, cy, cz, r, thick, role="dark", group="mag", x=0.0):
    cyl_x(name, r, x - thick * 0.5, x + thick * 0.5, cy, cz, role, 32, group)
    cyl_x(name + "_cap", r * 0.45, x - thick * 0.5 - 0.003, x + thick * 0.5 + 0.003, cy, cz, "barrel", 20, group)
    cyl_x(name + "_rim", r * 1.03, x - thick * 0.18, x + thick * 0.18, cy, cz, "accent", 32, group)


def pistol_grip(name, top_y, top_z, height=0.095, depth=0.034, width=0.028, rake=18.0, role="grip", group="body", fingers=True):
    """Ergonomic pistol grip with front strap finger grooves, raked back."""
    r = math.radians(rake)
    pts = []
    # front strap (y = front), from top going down with grooves
    n = 6
    for i in range(n + 1):
        t = i / n
        bulge = 0.0035 * math.sin(t * math.pi * 3.0) if fingers else 0.0
        pts.append((depth * 0.5 + bulge, -height * t))
    pts.append((depth * 0.45, -height - 0.006))
    pts.append((-depth * 0.55, -height - 0.008))
    pts.append((-depth * 0.62, -height * 0.55))
    pts.append((-depth * 0.5, 0.0))
    # rotate by rake (top stays, bottom moves back = -y)
    rp = []
    for (y, z) in pts:
        yy = y * math.cos(r) + z * math.sin(r)
        zz = z * math.cos(r) - y * math.sin(r)
        rp.append((top_y + yy, top_z + zz))
    rp.reverse()
    return prof(name, rp, width, role, bevel=0.004, group=group, seg=3)


def trigger_group(top_y, top_z, group="body"):
    """Trigger guard loop + blade."""
    gy, gz = top_y, top_z
    prof("TriggerGuard", [(gy + 0.052, gz), (gy + 0.050, gz - 0.026), (gy + 0.038, gz - 0.032), (gy - 0.004, gz - 0.032),
                          (gy - 0.004, gz - 0.027), (gy + 0.036, gz - 0.027), (gy + 0.045, gz - 0.022), (gy + 0.047, gz)], 0.010, "dark", bevel=0.0012, group=group)
    prof("Trigger", [(gy + 0.022, gz), (gy + 0.026, gz - 0.010), (gy + 0.024, gz - 0.020), (gy + 0.020, gz - 0.020),
                     (gy + 0.021, gz - 0.010), (gy + 0.018, gz)], 0.005, "barrel", bevel=0.0008, group=group)


def stock_fixed(name, y_front, z_top, length=0.24, h_front=0.05, h_back=0.11, drop=0.025, role="accent", width=0.036, group="body", thumbhole=False):
    yb = y_front - length
    pts = [(y_front, z_top), (y_front, z_top - h_front), (yb + 0.05, z_top - drop - h_back + 0.012),
           (yb, z_top - drop - h_back), (yb, z_top - drop + 0.004), (yb + 0.02, z_top - drop + 0.008)]
    ob = prof(name, list(reversed(pts)), width, role, bevel=0.004, group=group, seg=3, chamfer=0.009, chamfer_bot=0.009)
    box(name + "_pad", (width + 0.004, 0.014, h_back + 0.006), (0, yb - 0.006, z_top - drop - h_back * 0.5 + 0.002), "grip", 0.003, group)
    return ob


def stock_skeleton(name, y_front, z_top, length=0.22, height=0.10, role="dark", group="body", tube_r=0.0075):
    """Folding/skeletal stock: two struts + butt plate."""
    yb = y_front - length
    zt, zb = z_top - 0.006, z_top - height
    tube(name + "_top", tube_r, yb, y_front, role, 12, 0, zt, group)
    # lower strut angled
    bm_len = math.hypot(length, zb - (z_top - 0.05))
    ang = math.atan2((z_top - 0.05) - zb, length)
    box(name + "_low", (0.010, bm_len, 0.012), (0, (yb + y_front) * 0.5, (zb + z_top - 0.05) * 0.5), role, 0.002, group, rot=(ang, "X"))
    box(name + "_butt", (0.034, 0.016, height + 0.012), (0, yb, (zt + zb) * 0.5), "grip", 0.004, group)
    box(name + "_hinge", (0.026, 0.02, 0.05), (0, y_front + 0.004, z_top - 0.03), "dark", 0.002, group)


def stock_buffer(name, y_front, z_top, length=0.21, role="accent", group="body"):
    """Collapsible carbine stock on buffer tube."""
    tube(name + "_tube", 0.0145, y_front - length + 0.02, y_front, "dark", 20, 0, z_top - 0.022, group)
    yb = y_front - length
    pts = [(yb + 0.11, z_top - 0.002), (yb + 0.11, z_top - 0.044), (yb + 0.05, z_top - 0.105),
           (yb, z_top - 0.112), (yb, z_top + 0.004), (yb + 0.03, z_top + 0.008)]
    prof(name, list(reversed(pts)), 0.034, role, bevel=0.004, group=group, seg=3, chamfer=0.007, chamfer_bot=0.007)
    box(name + "_pad", (0.038, 0.012, 0.118), (0, yb - 0.004, z_top - 0.052), "grip", 0.003, group)


def muzzle_brake(name, y, z, r=0.012, length=0.05, role="dark", ports=3, group="body"):
    rings = [(y, r * 0.8), (y + 0.004, r), (y + length - 0.004, r), (y + length, r * 0.85)]
    lathe(name, rings, role, 16, 0, z, group)
    for i in range(ports):
        yy = y + length * (0.25 + 0.22 * i)
        for side in (-1, 1):
            box(name + "_p%d%d" % (i, side), (0.004, 0.006, r * 1.1), (side * r * 0.98, yy, z), "dark", 0.0005, group)


def flash_hider(name, y, z, r=0.0105, length=0.045, group="body"):
    lathe(name, [(y, r * 0.75), (y + 0.006, r), (y + length, r), (y + length + 0.002, r * 0.9)], "dark", 16, 0, z, group)
    for i in range(4):
        a = i * math.pi * 0.5 + math.pi * 0.25
        box(name + "_s%d" % i, (0.003, length * 0.6, 0.003), (math.cos(a) * r, y + length * 0.6, z + math.sin(a) * r), "dark", 0.0, group)


def suppressor(name, y, z, r=0.019, length=0.17, role="dark", group="body"):
    lathe(name, [(y, r * 0.55), (y + 0.01, r * 0.95), (y + 0.014, r), (y + length - 0.012, r), (y + length - 0.004, r * 0.92), (y + length, r * 0.5)], role, 24, 0, z, group)
    for k in range(3):
        yy = y + 0.03 + k * (length - 0.06) / 2
        lathe(name + "_band%d" % k, [(yy, r + 0.0008), (yy + 0.006, r + 0.0008)], "accent", 24, 0, z, group, cap=False)


def front_sight_post(y, z_base, z_top, x=0.0, group="body", hooded=True):
    box("FrontPost", (0.0025, 0.004, z_top - z_base), (x, y, (z_base + z_top) * 0.5), "dark", 0.0003, group)
    if hooded:
        prof("FrontSight", [(y - 0.006, z_base), (y + 0.006, z_base), (y + 0.004, z_top + 0.003), (y - 0.004, z_top + 0.003),
                            (y - 0.004, z_top + 0.0015), (y + 0.003, z_top + 0.0015), (y + 0.004, z_base + 0.002), (y - 0.005, z_base + 0.002)],
             0.016, "dark", bevel=0.0006, group=group)


def rear_aperture(y, z_base, z_center, x=0.0, group="body", ring=0.0045):
    """Ghost-ring rear sight (square aperture frame). Aperture centre at z_center."""
    t = 0.0022
    o = ring + t * 0.5
    box("RearSight", (o * 2 + t, 0.004, t), (x, y, z_center + o), "dark", 0.0003, group)
    box("RearSight.001", (o * 2 + t, 0.004, t), (x, y, z_center - o), "dark", 0.0003, group)
    for side in (-1, 1):
        box("RearEar" + (".001" if side > 0 else ""), (t, 0.004, z_center + o - z_base + t), (x + side * o, y, (z_base + z_center + o) * 0.5), "dark", 0.0003, group)
    box("RearBase", (0.022, 0.016, 0.006), (x, y, z_base + 0.003), "dark", 0.0008, group)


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
        for side in ((-1, 1) if x != 0 else (1,)):
            cyl_x("%s_%d_%d" % (prefix, i, side), r, side * x - 0.0006 if side > 0 else -x - 0.0012, side * x + 0.0012 if side > 0 else -x + 0.0006, y, z, role, 8, group)


# ---------------------------------------------------------------- extra assemblies

def serrations(prefix, y0, y1, z0, z1, x, n=8, role="dark", group="body"):
    """Slide / cocking serrations on both sides at +-x."""
    step = (y1 - y0) / n
    for i in range(n):
        for side in (-1, 1):
            box("%s_%d_%d" % (prefix, i, side), (0.0012, step * 0.45, z1 - z0), (side * x, y0 + step * (i + 0.5), (z0 + z1) * 0.5), role, 0.0, group)


def port(name, y, z, length, height, x, role="dark", group="body"):
    """Ejection port / window: dark inset plate standing 0.4 mm proud of the side."""
    box(name, (0.0012, length, height), (x + 0.0002, y, z), role, 0.0003, group)


def vgrip(name, y, z_top, length=0.075, r=0.0125, role="grip", group="body", angle=0.0):
    rings = [(0.0, r * 0.9), (0.006, r), (length - 0.012, r * 0.92), (length, r * 0.82)]
    bm = bmesh.new()
    loops = []
    for (h, rr) in rings:
        loop = [bm.verts.new((math.cos(i / 16 * math.tau) * rr, y + math.sin(i / 16 * math.tau) * rr, z_top - h)) for i in range(16)]
        loops.append(loop)
    for k in range(len(loops) - 1):
        a, b = loops[k], loops[k + 1]
        for i in range(16):
            j = (i + 1) % 16
            bm.faces.new((a[i], a[j], b[j], b[i]))
    bm.faces.new(list(reversed(loops[0])))
    bm.faces.new(loops[-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    if angle:
        bmesh.ops.rotate(bm, cent=(0, y, z_top), matrix=Matrix.Rotation(math.radians(angle), 3, "X"), verts=bm.verts)
    o = _new_obj(name, bm, role, group)
    box(name + "_clamp", (0.022, 0.03, 0.01), (0, y, z_top + 0.003), "dark", 0.0015, group)
    return o


def scope(name, y0, y1, z, r_tube=0.0127, r_obj=0.022, r_eye=0.019, role="dark", group="body", turrets=True):
    L = y1 - y0
    rings = [(y0, r_eye * 0.8), (y0 + 0.004, r_eye), (y0 + 0.05, r_eye), (y0 + 0.07, r_tube), (y1 - 0.075, r_tube),
             (y1 - 0.045, r_obj), (y1 - 0.003, r_obj), (y1, r_obj * 0.9)]
    lathe(name, rings, role, 24, 0, z, group)
    # lenses (glass) recessed
    lathe(name + "_lensF", [(y1 - 0.004, r_obj * 0.85), (y1 - 0.0035, r_obj * 0.85)], "glow", 20, 0, z, group)
    lathe(name + "_lensR", [(y0 + 0.003, r_eye * 0.78), (y0 + 0.0035, r_eye * 0.78)], "glow", 20, 0, z, group)
    if turrets:
        mid = y0 + L * 0.5
        cyl_x(name + "_turR", 0.0105, r_tube - 0.002, r_tube + 0.016, mid, z, role, 16, group)
        # top turret = vertical cylinder
        bm = bmesh.new()
        r = 0.0105
        lo = [bm.verts.new((math.cos(i / 16 * math.tau) * r, mid + math.sin(i / 16 * math.tau) * r, z + r_tube - 0.002)) for i in range(16)]
        hi = [bm.verts.new((math.cos(i / 16 * math.tau) * r, mid + math.sin(i / 16 * math.tau) * r, z + r_tube + 0.017)) for i in range(16)]
        for i in range(16):
            j = (i + 1) % 16
            bm.faces.new((lo[i], lo[j], hi[j], hi[i]))
        bm.faces.new(list(reversed(lo)))
        bm.faces.new(hi)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        _new_obj(name + "_turT", bm, role, group, 0.001, 1)
        box(name + "_saddle", (0.03, 0.05, 0.016), (0, mid, z), role, 0.003, group)


def scope_rings(y_list, z_rail, z_scope, r=0.0135, group="body"):
    for i, y in enumerate(y_list):
        box("Ring%d_base" % i, (0.024, 0.016, z_scope - z_rail), (0, y, (z_rail + z_scope) * 0.5), "dark", 0.002, group)
        lathe("Ring%d" % i, [(y - 0.008, r + 0.003), (y + 0.008, r + 0.003)], "dark", 20, 0, z_scope, group)


def bipod(y, z, length=0.17, folded=True, group="body"):
    box("BipodMount", (0.03, 0.03, 0.02), (0, y, z - 0.01), "dark", 0.002, group)
    for side in (-1, 1):
        if folded:
            tube("BipodLeg%d" % side, 0.0045, y, y + length, "dark", 10, side * 0.013, z - 0.016, group)
            box("BipodFoot%d" % side, (0.012, 0.012, 0.008), (side * 0.013, y + length, z - 0.016), "grip", 0.002, group)


def carry_handle(y0, y1, z, h=0.03, group="body", role="primary"):
    prof("CarryHandle", [(y0, z), (y1, z), (y1 - 0.01, z + h), (y0 + 0.012, z + h)], 0.016, role, bevel=0.003, group=group)


def sling_loop(y, z, x=0.0, group="body"):
    box("Sling_%d" % int(y * 1000), (0.004, 0.016, 0.01), (x, y, z), "barrel", 0.001, group)


def cheek_riser(y0, y1, z, h=0.012, w=0.03, group="body", role="grip"):
    box("Cheek", (w, y1 - y0, h), (0, (y0 + y1) * 0.5, z + h * 0.5), role, 0.004, group)


def heat_shield(name, y0, y1, z, r, holes=6, role="dark", group="body"):
    lathe(name, [(y0, r * 0.9), (y0 + 0.004, r), (y1 - 0.004, r), (y1, r * 0.9)], role, 20, 0, z, group)
    step = (y1 - y0) / (holes + 1)
    for i in range(holes):
        for side in (-1, 1):
            cyl_x(name + "_h%d%d" % (i, side), 0.004, side * r - 0.001, side * r + 0.001, y0 + step * (i + 1), z, "dark", 10, group)

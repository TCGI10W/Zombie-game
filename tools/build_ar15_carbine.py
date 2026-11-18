"""
Dead Protocol - Gunsmith pipeline
===============================================================================
WEAPON      : AR-15 Patrol Carbine  (weapon_id: ar15_carbine)
ROLE        : 5.56x45 mm gas-operated carbine, free-float M-LOK handguard,
              fluted heavy barrel with ported brake, collapsible stock.
TARGET      : Godot 4  (.glb, Y-up, 1 Blender unit = 1 m)

ORIENTATION : barrel points -Y (forward) | +Z up | +X right
ORIGIN      : (0, 0, 0) = trigger / grip pivot

PARTS       : Receiver, Handguard, Barrel_And_Muzzle, Pistol_Grip, Stock,
              Magazine, Bolt_Carrier, Iron_Sights  (all parented to Weapon_Root)
SOCKETS     : Socket_Optic, Socket_Muzzle, Socket_Barrel, Socket_Underbarrel,
              Socket_Magazine, Socket_Stock      (6 x PLAIN_AXES empties)
MATERIALS   : MAT_Gunmetal_Receiver, MAT_Chrome_Bolt, MAT_Tactical_Polymer

USAGE       : blender --background --python tools/build_ar15_carbine.py
              (or open in Blender 4.x Text Editor and press Run Script)
OUTPUT      : //godot_weapons/ar15_carbine.glb

NOTE        : static single-weapon build.  tools/build_weapon_arsenal.py is
              the current pipeline: it rebuilds this carbine plus a service
              pistol and a compact SMG, each with 5 object animation clips.
===============================================================================
"""

import math
import os

import bmesh
import bpy
from mathutils import Matrix, Vector

# =============================================================================
# 0. CONFIGURATION
# =============================================================================
WEAPON_ID = "ar15_carbine"
WEAPON_NAME = "AR-15 Patrol Carbine"
EXPORT_SUBDIR = "godot_weapons"
SAVE_BLEND = True       # write <weapon_id>.blend next to the project root
BLEND_NAME = WEAPON_ID + ".blend"

# --- master dimensions (metres) ---------------------------------------------
BORE_Z = 0.068          # barrel / buffer-tube centreline height above origin
RECV_REAR = 0.118       # rear face of upper receiver
RECV_FRONT = -0.085     # front face of upper receiver
RECV_TOP = 0.098        # top deck of upper receiver
RAIL_BASE_Z = 0.0990    # rail base plate centre
RAIL_TOP = 0.1050       # top of the picatinny teeth
HG_FRONT = -0.355       # muzzle end of the handguard
MW_CY = -0.045          # magazine-well centre line (Y)

# =============================================================================
# 1. SCENE HELPERS
# =============================================================================
def clear_scene():
    """Remove every object (mesh + empty + light + camera) and purge orphans."""
    ctx = bpy.context
    if ctx.object is not None and ctx.object.mode != 'OBJECT':
        bpy.ops.object.mode_set(mode='OBJECT')
    bpy.ops.object.select_all(action='DESELECT')
    for ob in list(bpy.data.objects):
        bpy.data.objects.remove(ob, do_unlink=True)
    for coll in list(bpy.data.collections):
        bpy.data.collections.remove(coll)
    for block in (bpy.data.meshes, bpy.data.materials, bpy.data.curves,
                  bpy.data.armatures, bpy.data.lights, bpy.data.cameras):
        for item in list(block):
            if item.users == 0:
                block.remove(item)


def make_material(name, base_color, metallic, roughness):
    """Principled BSDF PBR material (glTF-safe: no procedural textures used)."""
    mat = bpy.data.materials.get(name)
    if mat is None:
        mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new('ShaderNodeOutputMaterial')
    out.location = (320.0, 0.0)
    bsdf = nt.nodes.new('ShaderNodeBsdfPrincipled')
    bsdf.location = (0.0, 0.0)
    bsdf.inputs['Base Color'].default_value = (base_color[0], base_color[1],
                                               base_color[2], 1.0)
    bsdf.inputs['Metallic'].default_value = metallic
    bsdf.inputs['Roughness'].default_value = roughness
    nt.links.new(bsdf.outputs['BSDF'], out.inputs['Surface'])
    mat.diffuse_color = (base_color[0], base_color[1], base_color[2], 1.0)
    return mat


# =============================================================================
# 2. LOW-LEVEL GEOMETRY
# =============================================================================
# right-handed frames: u x v == w
_AXES = {
    'X': (Vector((0.0, 1.0, 0.0)), Vector((0.0, 0.0, 1.0)), Vector((1.0, 0.0, 0.0))),
    'Y': (Vector((1.0, 0.0, 0.0)), Vector((0.0, 0.0, -1.0)), Vector((0.0, 1.0, 0.0))),
    'Z': (Vector((1.0, 0.0, 0.0)), Vector((0.0, 1.0, 0.0)), Vector((0.0, 0.0, 1.0))),
}


def rect2d(hw, hh, chamfer):
    """Chamfered rectangle -> 8 points (x, z). Used by every hard-surface loft."""
    c = max(0.0, min(chamfer, hw * 0.62, hh * 0.62))
    return [
        (hw - c,  hh), (-hw + c,  hh),
        (-hw,  hh - c), (-hw, -hh + c),
        (-hw + c, -hh), (hw - c, -hh),
        (hw, -hh + c), (hw,  hh - c),
    ]


def sec_xz(y, pts2d, cx=0.0, cz=0.0):
    """Profile in the XZ plane placed at depth y (loft along the barrel axis)."""
    return [Vector((cx + x, y, cz + z)) for (x, z) in pts2d]


def sec_xy(z, pts2d, cx=0.0, cy=0.0):
    """Profile in the XY plane placed at height z (vertical lofts)."""
    return [Vector((cx + x, cy + y, z)) for (x, y) in pts2d]


def add_loft(bm, sections, cap_start=True, cap_end=True):
    """Bridge a list of equally sized rings into a closed, manifold tube."""
    rings = [[bm.verts.new(p) for p in sec] for sec in sections]
    n = len(rings[0])
    for a, b in zip(rings, rings[1:]):
        for i in range(n):
            j = (i + 1) % n
            bm.faces.new((a[i], a[j], b[j], b[i]))
    if cap_start:
        bm.faces.new(list(reversed(rings[0])))
    if cap_end:
        bm.faces.new(list(rings[-1]))
    return rings


def add_box(bm, center, size, chamfer=0.0, segments=1, rot=None):
    """Axis-aligned (optionally rotated) box with a real chamfer on every edge."""
    sx, sy, sz = size[0] * 0.5, size[1] * 0.5, size[2] * 0.5
    co = [(-sx, -sy, -sz), (sx, -sy, -sz), (sx, sy, -sz), (-sx, sy, -sz),
          (-sx, -sy,  sz), (sx, -sy,  sz), (sx, sy,  sz), (-sx, sy,  sz)]
    verts = [bm.verts.new(c) for c in co]
    for idx in ((0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4),
                (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)):
        bm.faces.new([verts[i] for i in idx])
    m = Matrix.Translation(Vector(center))
    if rot is not None:
        m = m @ rot
    bmesh.ops.transform(bm, matrix=m, verts=verts)
    if chamfer > 0.0:
        edges = list({e for v in verts for e in v.link_edges if e.is_valid})
        if edges:
            bmesh.ops.bevel(bm, geom=edges, offset=chamfer, segments=segments,
                            profile=0.5, affect='EDGES', clamp_overlap=True)
    return verts


def add_cyl(bm, center, radius, depth, segments=24, axis='Y', chamfer=0.0,
            radius2=None, phase=0.0):
    """Capped cylinder / cone along an axis with chamfered rims."""
    u, v, w = _AXES[axis]
    c = Vector(center)
    r2 = radius if radius2 is None else radius2
    h = depth * 0.5
    ch = max(0.0, min(chamfer, depth * 0.45, min(radius, r2) * 0.45))
    if ch > 1e-6:
        steps = [(-h, radius - ch), (-h + ch, radius),
                 (h - ch, r2), (h, r2 - ch)]
    else:
        steps = [(-h, radius), (h, r2)]
    sections = []
    for (hh, rr) in steps:
        rr = max(rr, 1e-5)
        ring = []
        for i in range(segments):
            a = phase + 2.0 * math.pi * i / segments
            ring.append(c + u * (math.cos(a) * rr) + v * (math.sin(a) * rr) + w * hh)
        sections.append(ring)
    add_loft(bm, sections)


def add_torus(bm, center, major_r, minor_r, major_seg=24, minor_seg=8, axis='Y'):
    u, v, w = _AXES[axis]
    c = Vector(center)
    rings = []
    for i in range(major_seg):
        a = 2.0 * math.pi * i / major_seg
        radial = u * math.cos(a) + v * math.sin(a)
        rc = c + radial * major_r
        rings.append([rc + radial * (minor_r * math.cos(b)) + w * (minor_r * math.sin(b))
                      for b in (2.0 * math.pi * j / minor_seg for j in range(minor_seg))])
    vr = [[bm.verts.new(p) for p in ring] for ring in rings]
    for i in range(major_seg):
        a, b = vr[i], vr[(i + 1) % major_seg]
        for j in range(minor_seg):
            k = (j + 1) % minor_seg
            bm.faces.new((a[j], a[k], b[k], b[j]))


def sweep_rect(bm, centers, sizes, chamfer=0.0, offset=(0.0, 0.0),
               cap_start=True, cap_end=True):
    """Sweep a chamfered rectangular bar along a poly-line (grip, guard, mag)."""
    n = len(centers)
    side = Vector((1.0, 0.0, 0.0))
    sections = []
    for i, c in enumerate(centers):
        if n == 1:
            t = Vector((0.0, 0.0, -1.0))
        elif i == 0:
            t = centers[1] - centers[0]
        elif i == n - 1:
            t = centers[-1] - centers[-2]
        else:
            t = centers[i + 1] - centers[i - 1]
        if t.length < 1e-9:
            t = Vector((0.0, 0.0, -1.0))
        t.normalize()
        nrm = side.cross(t)
        if nrm.length < 1e-6:
            nrm = Vector((0.0, 1.0, 0.0))
        nrm.normalize()
        hw, hd = sizes[i]
        ox, oz = offset
        sections.append([c + side * (x + ox) + nrm * (z + oz)
                         for (x, z) in rect2d(hw, hd, chamfer)])
    add_loft(bm, sections, cap_start, cap_end)

# =============================================================================
# 3. PART BUILDER
# =============================================================================
class Part(object):
    """Accumulates primitives per material slot, then emits one clean mesh."""

    def __init__(self, name, materials):
        self.name = name
        self.materials = materials
        self.bms = {}

    def bm(self, slot=0):
        if slot not in self.bms:
            self.bms[slot] = bmesh.new()
        return self.bms[slot]

    def cut_solid(self, slot, builder, cutters):
        """Boolean-cut ONE closed shell, then merge the result into the part.

        Blender's exact solver needs a manifold, non-self-intersecting operand;
        running it on a kit-bashed pile of overlapping shells corrupts the mesh.
        """
        shell = bmesh.new()
        builder(shell)
        bmesh.ops.recalc_face_normals(shell, faces=shell.faces)
        mesh = bpy.data.meshes.new("_solid_%s" % self.name)
        shell.to_mesh(mesh)
        shell.free()
        obj = bpy.data.objects.new("_solid_%s" % self.name, mesh)
        bpy.context.scene.collection.objects.link(obj)
        for index, cutter in enumerate(cutters):
            run_boolean(obj, cutter, "%s_s%d" % (self.name, index))
        self.bm(slot).from_mesh(obj.data)
        dead = obj.data
        bpy.data.objects.remove(obj, do_unlink=True)
        bpy.data.meshes.remove(dead)
        return self

    def build(self, collection):
        merged = bmesh.new()
        for slot in sorted(self.bms):
            src = self.bms[slot]
            tmp = bpy.data.meshes.new("_tmp_%s_%d" % (self.name, slot))
            src.to_mesh(tmp)
            src.free()
            for poly in tmp.polygons:
                poly.material_index = slot
            merged.from_mesh(tmp)
            bpy.data.meshes.remove(tmp)
        self.bms = {}
        bmesh.ops.remove_doubles(merged, verts=merged.verts, dist=1e-5)
        bmesh.ops.recalc_face_normals(merged, faces=merged.faces)
        mark_sharp(merged, math.radians(34.0))
        mesh = bpy.data.meshes.new(self.name)
        merged.to_mesh(mesh)
        merged.free()
        for m in self.materials:
            mesh.materials.append(m)
        obj = bpy.data.objects.new(self.name, mesh)
        collection.objects.link(obj)
        return obj


def mark_sharp(bm, angle_limit):
    """4.x sharp-edge workflow: explicit sharp edges instead of auto-smooth."""
    for e in bm.edges:
        if len(e.link_faces) == 2:
            e.smooth = e.calc_face_angle(math.pi) <= angle_limit
        else:
            e.smooth = False


def run_boolean(obj, cutter_bm, tag):
    """Apply one EXACT boolean difference, then drop the cutter object."""
    bmesh.ops.recalc_face_normals(cutter_bm, faces=cutter_bm.faces)
    cut_mesh = bpy.data.meshes.new("_cut_%s" % tag)
    cutter_bm.to_mesh(cut_mesh)
    cutter_bm.free()
    cutter = bpy.data.objects.new("_cutter_%s" % tag, cut_mesh)
    bpy.context.scene.collection.objects.link(cutter)

    mod = obj.modifiers.new("_bool_%s" % tag, 'BOOLEAN')
    mod.operation = 'DIFFERENCE'
    mod.solver = 'EXACT'
    mod.object = cutter

    dg = bpy.context.evaluated_depsgraph_get()
    dg.update()
    new_mesh = bpy.data.meshes.new_from_object(
        obj.evaluated_get(dg), preserve_all_data_layers=True, depsgraph=dg)
    old_mesh = obj.data
    obj.data = new_mesh
    obj.modifiers.clear()
    new_mesh.name = obj.name
    bpy.data.objects.remove(cutter, do_unlink=True)
    bpy.data.meshes.remove(cut_mesh)
    if old_mesh.users == 0:
        bpy.data.meshes.remove(old_mesh)
    if len(new_mesh.polygons) == 0:                      # failure guard
        raise RuntimeError("Boolean '%s' destroyed object '%s'" % (tag, obj.name))


def finalize_shading(obj):
    """Smooth shading + Bevel(1.8 mm) + Weighted Normal (sharp aware)."""
    bpy.ops.object.select_all(action='DESELECT')
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.shade_smooth()

    bev = obj.modifiers.new("Bevel", 'BEVEL')
    bev.width = 0.0018
    bev.segments = 2
    bev.limit_method = 'ANGLE'
    bev.angle_limit = math.radians(30.0)
    bev.miter_outer = 'MITER_ARC'
    bev.use_clamp_overlap = True

    wn = obj.modifiers.new("WeightedNormal", 'WEIGHTED_NORMAL')
    wn.keep_sharp = True
    wn.weight = 50
    wn.mode = 'FACE_AREA'
    return obj


def unwrap(obj):
    """Smart UV Project every mesh part (UDIM-free, 0..1 space)."""
    if not obj.data.uv_layers:
        obj.data.uv_layers.new(name="UVMap")
    bpy.ops.object.select_all(action='DESELECT')
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_all(action='SELECT')
    try:
        bpy.ops.uv.smart_project(angle_limit=math.radians(66.0),
                                 island_margin=0.02,
                                 correct_aspect=True,
                                 scale_to_bounds=False)
    except RuntimeError:
        bpy.ops.uv.cube_project(cube_size=0.25)
    bpy.ops.object.mode_set(mode='OBJECT')
    obj.select_set(False)


def add_rail_teeth(bm, y_start, y_end, z_center, pitch=0.010, width=0.0212,
                   thick=0.0053, height=0.0035, chamfer=0.0012):
    """Picatinny cross-teeth: one chamfered block every `pitch` metres."""
    span = abs(y_start - y_end)
    count = int(round(span / pitch)) + 1
    step = -pitch if y_end < y_start else pitch
    for i in range(count):
        add_box(bm, (0.0, y_start + step * i, z_center),
                (width, thick, height), chamfer=chamfer)

# =============================================================================
# 4. RECEIVER
# =============================================================================
def build_receiver(part):
    # ---- upper receiver: one closed shell, ejection port cut, then detailed
    zc = 0.069
    upper = [
        (0.118, 0.0122, 0.0258, 0.0060),
        (0.112, 0.0136, 0.0286, 0.0075),
        (0.055, 0.0136, 0.0292, 0.0075),
        (-0.045, 0.0136, 0.0292, 0.0075),
        (-0.074, 0.0132, 0.0282, 0.0070),
        (-0.085, 0.0118, 0.0262, 0.0060),
    ]

    def upper_shell(bm):
        add_loft(bm, [sec_xz(y, rect2d(hw, hh, c), cz=zc)
                      for (y, hw, hh, c) in upper])

    port = bmesh.new()
    add_box(port, (0.011, -0.0235, 0.0710), (0.038, 0.0630, 0.0240))
    part.cut_solid(0, upper_shell, [port])

    g = part.bm(0)

    # ---- lower receiver body
    lower = [
        (0.058, 0.0102, 0.0150, 0.0040),
        (0.046, 0.0122, 0.0175, 0.0050),
        (-0.004, 0.0132, 0.0180, 0.0055),
        (-0.070, 0.0130, 0.0172, 0.0050),
        (-0.082, 0.0118, 0.0150, 0.0045),
    ]
    add_loft(g, [sec_xz(y, rect2d(hw, hh, c), cz=0.028) for (y, hw, hh, c) in lower])

    # ---- magazine well with beveled flare lip
    well = [
        (0.024, 0.0130, 0.0350, 0.0050),
        (0.000, 0.0131, 0.0362, 0.0050),
        (-0.008, 0.0133, 0.0366, 0.0055),
        (-0.012, 0.0145, 0.0394, 0.0068),
        (-0.017, 0.0145, 0.0394, 0.0068),
    ]
    add_loft(g, [sec_xy(z, rect2d(hx, hy, c), cy=MW_CY) for (z, hx, hy, c) in well])

    # ---- ejection-port pocket cut is applied to the upper shell above
    # ---- brass deflector bump behind the port
    add_box(g, (0.0128, 0.0210, 0.0700), (0.0082, 0.0185, 0.0185),
            chamfer=0.0035, rot=Matrix.Rotation(math.radians(-16.0), 4, 'Y'))

    # ---- forward assist (machined, 12-sided knurl cap)
    add_cyl(g, (0.0185, 0.0800, 0.0835), 0.0074, 0.0140,
            segments=12, axis='X', chamfer=0.0012)
    add_cyl(g, (0.0245, 0.0800, 0.0835), 0.0058, 0.0030,
            segments=12, axis='X', chamfer=0.0008)

    # ---- charging handle + left latch
    add_box(g, (0.0, 0.1080, 0.0900), (0.0290, 0.0220, 0.0110), chamfer=0.0028)
    add_box(g, (-0.0155, 0.1035, 0.0880), (0.0090, 0.0250, 0.0095), chamfer=0.0022)

    # ---- ambidextrous fire selector (both sides)
    for sx in (-1.0, 1.0):
        add_cyl(g, (sx * 0.0165, 0.0090, 0.0305), 0.0058, 0.0070,
                segments=16, axis='X', chamfer=0.0008)
        add_box(g, (sx * 0.0172, -0.0065, 0.0238), (0.0030, 0.0280, 0.0072),
                chamfer=0.0014, rot=Matrix.Rotation(math.radians(35.0), 4, 'X'))
        add_box(g, (sx * 0.0172, 0.0150, 0.0340), (0.0030, 0.0130, 0.0062),
                chamfer=0.0012, rot=Matrix.Rotation(math.radians(-20.0), 4, 'X'))

    # ---- bolt catch (left) + mag release button (right)
    add_box(g, (-0.0168, 0.0040, 0.0320), (0.0050, 0.0240, 0.0110), chamfer=0.0018)
    add_cyl(g, (0.0155, -0.0135, 0.0150), 0.0058, 0.0070,
            segments=16, axis='X', chamfer=0.0008)

    # ---- takedown / pivot pins
    for py in (-0.0790, 0.0490):
        add_cyl(g, (0.0, py, 0.0295), 0.0054, 0.0300,
                segments=16, axis='X', chamfer=0.0008)

    # ---- receiver end-plate / buffer tower collar
    add_box(g, (0.0, 0.1190, 0.0680), (0.0300, 0.0080, 0.0300), chamfer=0.0030)
    return part


# =============================================================================
# 5. HANDGUARD + FULL-LENGTH PICATINNY RAIL
# =============================================================================
def build_handguard(part):
    # ---- free-float octagonal tube (tapers slightly toward the muzzle)
    ys = [-0.085, -0.092, -0.150, -0.230, -0.300, -0.348, HG_FRONT]
    prof = [(0.0262, 0.0302), (0.0262, 0.0302), (0.0258, 0.0298),
            (0.0252, 0.0292), (0.0246, 0.0286), (0.0240, 0.0280),
            (0.0232, 0.0272)]

    def tube(bm):
        add_loft(bm, [sec_xz(y, rect2d(hw, hh, 0.0105), cz=BORE_Z)
                      for y, (hw, hh) in zip(ys, prof)])

    # ---- inner bore (makes the cooling slots read as real cut-outs)
    cutters = [bmesh.new()]
    add_cyl(cutters[0], (0.0, -0.2260, BORE_Z), 0.0196, 0.2700,
            segments=24, axis='Y')

    # ---- M-LOK style ventilation slot pairs down both flanks
    for i in range(6):
        slot = bmesh.new()
        add_box(slot, (0.0, -0.1180 - i * 0.0380, BORE_Z), (0.0900, 0.0230, 0.0086))
        cutters.append(slot)
    part.cut_solid(0, tube, cutters)

    g = part.bm(0)

    # ---- threaded barrel-nut collar at the receiver junction
    add_cyl(g, (0.0, -0.0860, BORE_Z), 0.0240, 0.0140,
            segments=12, axis='Y', chamfer=0.0015, radius2=0.0225)

    # ---- top picatinny rail: base plate + teeth every 10 mm
    add_box(g, (0.0, (0.0980 + HG_FRONT) * 0.5, RAIL_BASE_Z),
            (0.0212, 0.0980 - HG_FRONT, 0.0050), chamfer=0.0012)
    add_rail_teeth(g, 0.0900, -0.3470, RAIL_TOP - 0.00175)

    # ---- 6 o'clock accessory rail for the underbarrel socket
    add_box(g, (0.0, -0.2250, BORE_Z - 0.0302), (0.0212, 0.1500, 0.0046),
            chamfer=0.0012)
    add_rail_teeth(g, -0.1550, -0.2950, BORE_Z - 0.0345, height=0.0034)

    # ---- handguard end cap / anti-rotation tabs
    add_box(g, (0.0, HG_FRONT - 0.0035, BORE_Z), (0.0460, 0.0080, 0.0540),
            chamfer=0.0040)
    return part

# =============================================================================
# 6. BARREL, GAS SYSTEM, MUZZLE BRAKE
# =============================================================================
def build_barrel(part):
    ch = part.bm(0)   # chrome / stainless
    gm = part.bm(1)   # gunmetal

    # ---- barrel nut collar inside the receiver
    add_cyl(gm, (0.0, -0.0790, BORE_Z), 0.0150, 0.0170,
            segments=24, axis='Y', chamfer=0.0012)

    # ---- heavy fluted barrel (32 radial segments, 6 scalloped flutes)
    ys = [-0.055, -0.090, -0.140, -0.220, -0.300, -0.355, -0.382, -0.410, -0.442]
    radii = [0.0134, 0.0128, 0.0120, 0.0114, 0.0108, 0.0102, 0.0096, 0.0092, 0.0088]
    flutes = [0.0, 0.0012, 0.0022, 0.0022, 0.0022, 0.0018, 0.0, 0.0, 0.0]
    seg = 32
    sections = []
    for y, r, fd in zip(ys, radii, flutes):
        ring = []
        for i in range(seg):
            a = 2.0 * math.pi * i / seg
            groove = (0.5 + 0.5 * math.cos(6.0 * a)) ** 3.0
            rr = r - fd * groove
            ring.append(Vector((math.cos(a) * rr, y, BORE_Z + math.sin(a) * rr)))
        sections.append(ring)
    add_loft(ch, sections)

    # ---- muzzle device: single manifold shell (collar + ported body + lip)
    device = [(-0.4405, 0.0096), (-0.4445, 0.0120), (-0.4520, 0.0122),
              (-0.4555, 0.0146), (-0.4955, 0.0146), (-0.4980, 0.0152),
              (-0.5030, 0.0152), (-0.5048, 0.0136)]

    def muzzle_shell(bm):
        rings = []
        for y, r in device:
            rings.append([Vector((math.cos(2.0 * math.pi * i / seg) * r, y,
                                  BORE_Z + math.sin(2.0 * math.pi * i / seg) * r))
                          for i in range(seg)])
        add_loft(bm, rings)

    # ---- brake ports + bore (one boolean pass per cutter)
    cutters = []
    for py in (-0.4620, -0.4760, -0.4900):
        c = bmesh.new()
        add_box(c, (0.0, py, BORE_Z + 0.0035), (0.0600, 0.0105, 0.0150))
        cutters.append(c)
    for py in (-0.4690, -0.4830):
        c = bmesh.new()
        add_box(c, (0.0, py, BORE_Z + 0.0175), (0.0150, 0.0090, 0.0220))
        cutters.append(c)
    bore_cut = bmesh.new()
    add_cyl(bore_cut, (0.0, -0.4900, BORE_Z), 0.0064, 0.0320,
            segments=16, axis='Y')
    cutters.append(bore_cut)
    part.cut_solid(0, muzzle_shell, cutters)

    # ---- low-profile gas block, clamp bolts and gas tube
    add_box(gm, (0.0, -0.3840, BORE_Z), (0.0280, 0.0260, 0.0320), chamfer=0.0035)
    add_box(gm, (0.0, -0.3840, BORE_Z + 0.0185), (0.0170, 0.0220, 0.0055),
            chamfer=0.0014)
    for py in (-0.3750, -0.3930):
        add_cyl(gm, (0.0, py, BORE_Z - 0.0125), 0.0046, 0.0330,
                segments=12, axis='X', chamfer=0.0008)
    add_cyl(gm, (0.0, -0.2320, BORE_Z + 0.0126), 0.0032, 0.3040,
            segments=12, axis='Y', chamfer=0.0004)

    # ---- front sling swivel / QD cup tucked under the gas block
    add_cyl(gm, (0.0, -0.3960, BORE_Z - 0.0180), 0.0050, 0.0090,
            segments=12, axis='Y', chamfer=0.0008)
    return part


# =============================================================================
# 7. PISTOL GRIP + TRIGGER GUARD + TRIGGER
# =============================================================================
def build_grip(part):
    poly = part.bm(0)
    chrome = part.bm(1)

    ang = math.radians(18.0)
    d = Vector((0.0, math.sin(ang), -math.cos(ang)))      # down-and-back axis
    n = Vector((0.0, math.cos(ang), math.sin(ang)))       # backstrap normal
    top = Vector((0.0, 0.0300, 0.0120))
    length = 0.1180

    # ---- 18 degree rear-angled grip, contoured palm swell
    ts = [0.00, 0.10, 0.22, 0.36, 0.50, 0.64, 0.78, 0.90, 1.00, 1.035, 1.070]
    sizes = [(0.0142, 0.0225), (0.0150, 0.0232), (0.0153, 0.0226),
             (0.0147, 0.0212), (0.0142, 0.0204), (0.0147, 0.0202),
             (0.0153, 0.0208), (0.0150, 0.0202), (0.0142, 0.0190),
             (0.0150, 0.0198), (0.0138, 0.0182)]
    centers = [top + d * (length * t) for t in ts]
    sweep_rect(poly, centers, sizes, chamfer=0.0055)

    # ---- raised rubber backstrap pad
    bts = [0.10, 0.28, 0.46, 0.64, 0.82, 0.94]
    b_centers = [top + d * (length * t) for t in bts]
    b_sizes = [(0.0110, 0.0030)] * len(bts)
    sweep_rect(poly, b_centers, b_sizes, chamfer=0.0018, offset=(0.0, 0.0208))

    # ---- beavertail / tang, blends grip into the lower receiver
    add_box(poly, (0.0, 0.0505, 0.0140), (0.0245, 0.0300, 0.0130),
            chamfer=0.0045, rot=Matrix.Rotation(ang, 4, 'X'))

    # ---- three finger grooves on the front strap
    grooves = [(0.30, 0.0216), (0.48, 0.0206), (0.66, 0.0203)]
    for t, hd in grooves:
        p = top + d * (length * t) - n * (hd - 0.0022)
        add_box(poly, p, (0.0285, 0.0090, 0.0075), chamfer=0.0022,
                rot=Matrix.Rotation(ang, 4, 'X'))

    # ---- grip base plug / lanyard hole
    add_cyl(poly, (0.0, 0.0662, -0.1005), 0.0042, 0.0300,
            segments=12, axis='X', chamfer=0.0008)

    # ---- trigger guard loop (swept chamfered bar)
    guard = [Vector((0.0, y, z)) for (y, z) in
             [(-0.0740, -0.0080), (-0.0765, -0.0200), (-0.0700, -0.0320),
              (-0.0540, -0.0392), (-0.0340, -0.0420), (-0.0140, -0.0400),
              (0.0000, -0.0320), (0.0080, -0.0200), (0.0100, -0.0060)]]
    guard_sizes = [(0.0046, 0.0044)] * len(guard)
    sweep_rect(poly, guard, guard_sizes, chamfer=0.0016)

    # ---- curved trigger blade (stainless)
    trig = [Vector((0.0, y, z)) for (y, z) in
            [(-0.0030, 0.0100), (-0.0055, 0.0030), (-0.0060, -0.0040),
             (-0.0035, -0.0120), (0.0005, -0.0190), (0.0040, -0.0230)]]
    trig_sizes = [(0.0028, 0.0032), (0.0026, 0.0030), (0.0026, 0.0030),
                  (0.0028, 0.0032), (0.0030, 0.0036), (0.0028, 0.0032)]
    sweep_rect(chrome, trig, trig_sizes, chamfer=0.0008)
    add_cyl(chrome, (0.0, -0.0020, 0.0105), 0.0034, 0.0080,
            segments=12, axis='X', chamfer=0.0006)
    return part

# =============================================================================
# 8. ADJUSTABLE TACTICAL STOCK
# =============================================================================
def build_stock(part):
    poly = part.bm(0)
    gm = part.bm(1)

    # ---- buffer tube, castle nut, receiver end plate
    add_cyl(gm, (0.0, 0.2050, BORE_Z), 0.0155, 0.1900,
            segments=28, axis='Y', chamfer=0.0012)
    add_cyl(gm, (0.0, 0.1235, BORE_Z), 0.0172, 0.0120,
            segments=12, axis='Y', chamfer=0.0010)
    for i in range(6):                                    # position notches
        add_box(gm, (0.0, 0.1420 + i * 0.0260, BORE_Z - 0.0135),
                (0.0210, 0.0100, 0.0075), chamfer=0.0014)

    # ---- stock shell (tapers into the buffer tube, widens to the butt)
    body = [
        (0.1980, 0.0168, 0.0705, 0.0225, 0.0060),
        (0.2160, 0.0198, 0.0705, 0.0288, 0.0080),
        (0.2700, 0.0214, 0.0715, 0.0330, 0.0092),
        (0.3200, 0.0220, 0.0715, 0.0342, 0.0096),
        (0.3480, 0.0212, 0.0715, 0.0322, 0.0090),
    ]
    add_loft(poly, [sec_xz(y, rect2d(hw, hh, c), cz=cz)
                    for (y, hw, cz, hh, c) in body])

    # ---- cheek rest pad
    add_box(poly, (0.0, 0.2900, 0.1065), (0.0360, 0.1150, 0.0110), chamfer=0.0040)
    add_box(poly, (0.0, 0.2380, 0.1030), (0.0330, 0.0400, 0.0090), chamfer=0.0035)

    # ---- length-of-pull adjustment lever + pivot
    add_box(poly, (0.0, 0.2320, 0.0395), (0.0210, 0.0420, 0.0105), chamfer=0.0028)
    add_cyl(gm, (0.0, 0.2160, 0.0410), 0.0032, 0.0240,
            segments=12, axis='X', chamfer=0.0006)

    # ---- ribbed rubber buttpad (6 stacked ribs on a backing plate)
    add_box(poly, (0.0, 0.3520, 0.0700), (0.0430, 0.0090, 0.0680), chamfer=0.0040)
    for i in range(6):
        add_box(poly, (0.0, 0.3585, 0.0405 + i * 0.0122),
                (0.0445, 0.0120, 0.0104), chamfer=0.0036)

    # ---- QD sling socket on the right flank
    add_cyl(gm, (0.0225, 0.2680, 0.0600), 0.0062, 0.0090,
            segments=14, axis='X', chamfer=0.0008)
    return part


# =============================================================================
# 9. DETACHABLE MAGAZINE
# =============================================================================
def build_magazine(part):
    poly = part.bm(0)

    # curved 30-round body: circular arc swinging forward (-Y) as it drops
    r_arc = 0.4200
    top = Vector((0.0, MW_CY, 0.0100))
    theta_max = 0.4500
    ts = [0.0, 0.14, 0.30, 0.46, 0.62, 0.78, 0.92, 1.0, 1.035, 1.06]
    centers, sizes = [], []
    for t in ts:
        th = theta_max * t
        centers.append(Vector((0.0,
                               top.y - r_arc * (1.0 - math.cos(th)),
                               top.z - r_arc * math.sin(th))))
        if t <= 1.0:
            hd = 0.0330 - 0.0022 * t
            hw = 0.0126 - 0.0004 * t
        else:                                              # flared baseplate
            hd = 0.0348
            hw = 0.0138
        sizes.append((hw, hd))
    sweep_rect(poly, centers, sizes, chamfer=0.0048)

    # ---- stamped reinforcing ribs (two per side, following the curve)
    rib_ts = [0.06, 0.22, 0.38, 0.54, 0.70, 0.86]
    for side in (-1.0, 1.0):
        for zoff in (-0.0150, 0.0150):
            rc, rs = [], []
            for t in rib_ts:
                th = theta_max * t
                rc.append(Vector((0.0,
                                  top.y - r_arc * (1.0 - math.cos(th)),
                                  top.z - r_arc * math.sin(th))))
                rs.append((0.0016, 0.0038))
            sweep_rect(poly, rc, rs, chamfer=0.0008,
                       offset=(side * 0.0122, zoff))

    # ---- stamped spine rib across the front wall
    fr, fs = [], []
    for t in (0.08, 0.30, 0.52, 0.74, 0.94):
        th = theta_max * t
        fr.append(Vector((0.0,
                          top.y - r_arc * (1.0 - math.cos(th)),
                          top.z - r_arc * math.sin(th))))
        fs.append((0.0090, 0.0018))
    sweep_rect(poly, fr, fs, chamfer=0.0008, offset=(0.0, -0.0322))

    # ---- feed-lip collar at the top
    add_box(poly, (0.0, MW_CY, 0.0080), (0.0270, 0.0700, 0.0060), chamfer=0.0018)
    return part


# =============================================================================
# 10. BOLT CARRIER (visible through the ejection port)
# =============================================================================
def build_bolt(part):
    ch = part.bm(0)

    ys = [-0.0540, -0.0400, 0.0000, 0.0400, 0.0750, 0.0980]
    rs = [0.0090, 0.0095, 0.0096, 0.0094, 0.0088, 0.0078]
    sections = []
    for y, r in zip(ys, rs):
        ring = []
        for i in range(16):
            a = 2.0 * math.pi * i / 16 + math.pi / 16.0
            rr = r * (0.86 if i % 2 else 1.0)              # machined flats
            ring.append(Vector((math.cos(a) * rr, y, 0.0715 + math.sin(a) * rr)))
        sections.append(ring)
    add_loft(ch, sections)

    # ---- bolt head / lugs
    add_cyl(ch, (0.0, -0.0570, 0.0715), 0.0102, 0.0080,
            segments=16, axis='Y', chamfer=0.0008)
    # ---- extractor claw
    add_box(ch, (0.0088, -0.0500, 0.0760), (0.0055, 0.0130, 0.0040), chamfer=0.0008)
    # ---- gas key on top of the carrier
    add_box(ch, (0.0, 0.0100, 0.0805), (0.0110, 0.0250, 0.0090), chamfer=0.0016)
    # ---- cam pin
    add_cyl(ch, (0.0, 0.0300, 0.0810), 0.0030, 0.0230,
            segments=10, axis='X', chamfer=0.0006)
    return part


# =============================================================================
# 11. FLIP-UP IRON SIGHTS
# =============================================================================
def build_sights(part):
    g = part.bm(0)
    rail_z = RAIL_TOP

    # ---------------- front post assembly ---------------------------------
    fy = -0.2950
    add_box(g, (0.0, fy, rail_z + 0.0040), (0.0270, 0.0190, 0.0080), chamfer=0.0020)
    add_cyl(g, (0.0, fy, rail_z + 0.0092), 0.0032, 0.0290,
            segments=12, axis='X', chamfer=0.0006)
    add_box(g, (0.0, fy, rail_z + 0.0240), (0.0036, 0.0036, 0.0300), chamfer=0.0008)
    for sx in (-1.0, 1.0):                                # protective wings
        add_box(g, (sx * 0.0088, fy + 0.0005, rail_z + 0.0235),
                (0.0034, 0.0062, 0.0250), chamfer=0.0008,
                rot=Matrix.Rotation(math.radians(-7.0) * sx, 4, 'Y'))
    add_cyl(g, (0.0, fy, rail_z + 0.0392), 0.0018, 0.0045,
            segments=8, axis='Z', chamfer=0.0004)

    # ---------------- rear aperture assembly ------------------------------
    ry = 0.0550
    add_box(g, (0.0, ry, rail_z + 0.0040), (0.0270, 0.0210, 0.0080), chamfer=0.0020)
    add_cyl(g, (0.0, ry, rail_z + 0.0094), 0.0028, 0.0260,
            segments=12, axis='X', chamfer=0.0006)
    add_box(g, (0.0, ry, rail_z + 0.0190), (0.0062, 0.0044, 0.0190), chamfer=0.0010)
    add_torus(g, (0.0, ry, rail_z + 0.0300), 0.0086, 0.0022,
              major_seg=24, minor_seg=8, axis='Y')
    for sx in (-1.0, 1.0):                                # protective ears
        add_box(g, (sx * 0.0112, ry, rail_z + 0.0185),
                (0.0036, 0.0072, 0.0195), chamfer=0.0008)
    # ---- elevation drum
    add_cyl(g, (0.0, ry + 0.0125, rail_z + 0.0125), 0.0060, 0.0070,
            segments=14, axis='Y', chamfer=0.0008)
    return part

# =============================================================================
# 12. GODOT 4 ATTACHMENT SOCKETS
# =============================================================================
SOCKETS = [
    ("Socket_Optic",       (0.0000,  0.0100, RAIL_TOP + 0.0010)),
    ("Socket_Muzzle",      (0.0000, -0.5055, BORE_Z)),
    ("Socket_Barrel",      (0.0000, -0.0880, BORE_Z)),
    ("Socket_Underbarrel", (0.0000, -0.2250, 0.0295)),
    ("Socket_Magazine",    (0.0000, MW_CY,   -0.0190)),
    ("Socket_Stock",       (0.0000,  0.1200, BORE_Z)),
]


def create_sockets(collection, root):
    made = []
    for name, loc in SOCKETS:
        empty = bpy.data.objects.new(name, None)
        empty.empty_display_type = 'PLAIN_AXES'
        empty.empty_display_size = 0.04
        empty.location = loc
        empty.parent = root
        empty.matrix_parent_inverse = Matrix.Identity(4)
        collection.objects.link(empty)
        made.append(empty)
    return made


# =============================================================================
# 13. EXPORT
# =============================================================================
def resolve_export_dir():
    base = bpy.path.abspath("//")
    if not base:
        # unsaved .blend -> Blender's "//" means the current working directory
        base = os.getcwd()
    out_dir = os.path.join(base, EXPORT_SUBDIR)
    if not os.path.isdir(out_dir):
        os.makedirs(out_dir)
    return out_dir


def save_blend():
    """Write the working .blend so the model can be re-opened / re-exported."""
    if not SAVE_BLEND:
        return None
    if bpy.data.filepath:
        bpy.ops.wm.save_mainfile()
        return bpy.data.filepath
    path = os.path.join(os.getcwd(), BLEND_NAME)
    bpy.ops.wm.save_as_mainfile(filepath=path, compress=True)
    backup = path + "1"                       # Blender writes .blend1 on re-save
    if os.path.exists(backup):
        os.remove(backup)
    return bpy.data.filepath


def add_studio():
    """Camera + 3-point area rig so the saved .blend renders out of the box."""
    studio = bpy.data.collections.new("STUDIO")
    bpy.context.scene.collection.children.link(studio)
    target = Vector((0.0, -0.10, 0.030))

    cam_data = bpy.data.cameras.new("Preview_Cam")
    cam_data.lens = 48.0
    cam = bpy.data.objects.new("Preview_Cam", cam_data)
    cam.location = Vector((0.92, -1.02, 0.46))
    cam.rotation_euler = (target - cam.location).to_track_quat('-Z', 'Y').to_euler()
    studio.objects.link(cam)
    bpy.context.scene.camera = cam

    rig = [("Key", (0.85, -0.55, 0.75), 105.0, 0.90),
           ("Fill", (-0.95, -0.25, 0.35), 26.0, 1.20),
           ("Rim", (-0.25, 0.95, 0.65), 55.0, 0.80)]
    for name, loc, energy, size in rig:
        ld = bpy.data.lights.new(name, 'AREA')
        ld.energy = energy
        ld.size = size
        lo = bpy.data.objects.new(name, ld)
        lo.location = Vector(loc)
        lo.rotation_euler = (target - lo.location).to_track_quat('-Z', 'Y').to_euler()
        studio.objects.link(lo)

    world = bpy.context.scene.world
    if world is None:
        world = bpy.data.worlds.new("World")
        bpy.context.scene.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    if bg is not None:
        bg.inputs[0].default_value = (0.035, 0.037, 0.042, 1.0)
        bg.inputs[1].default_value = 1.0
    return studio


def export_glb(root, collection):
    out_dir = resolve_export_dir()
    path = os.path.join(out_dir, WEAPON_ID + ".glb")
    bpy.ops.object.select_all(action='DESELECT')
    for ob in collection.objects:
        ob.select_set(True)
    root.select_set(True)
    bpy.context.view_layer.objects.active = root
    bpy.ops.export_scene.gltf(
        filepath=path.replace("\\", "/"),
        export_format='GLB',
        use_selection=True,
        export_apply=True,
        export_yup=True,
        export_cameras=False,
        export_lights=False,
        export_extras=True,
    )
    return path


# =============================================================================
# 14. MAIN
# =============================================================================
def main():
    clear_scene()
    scene = bpy.context.scene
    scene.unit_settings.system = 'METRIC'
    scene.unit_settings.scale_length = 1.0
    scene.unit_settings.length_unit = 'METERS'

    coll = bpy.data.collections.new("WPN_" + WEAPON_ID)
    scene.collection.children.link(coll)

    gunmetal = make_material("MAT_Gunmetal_Receiver", (0.045, 0.048, 0.055), 0.88, 0.36)
    chrome = make_material("MAT_Chrome_Bolt", (0.420, 0.440, 0.470), 0.95, 0.22)
    polymer = make_material("MAT_Tactical_Polymer", (0.025, 0.027, 0.030), 0.0, 0.62)

    root = bpy.data.objects.new("Weapon_Root", None)
    root.empty_display_type = 'PLAIN_AXES'
    root.empty_display_size = 0.08
    coll.objects.link(root)

    recipes = [
        ("Receiver", [gunmetal], build_receiver),
        ("Handguard", [gunmetal], build_handguard),
        ("Barrel_And_Muzzle", [chrome, gunmetal], build_barrel),
        ("Pistol_Grip", [polymer, chrome], build_grip),
        ("Stock", [polymer, gunmetal], build_stock),
        ("Magazine", [polymer], build_magazine),
        ("Bolt_Carrier", [chrome], build_bolt),
        ("Iron_Sights", [gunmetal], build_sights),
    ]

    meshes = []
    for name, mats, builder in recipes:
        part = Part(name, mats)
        builder(part)
        obj = part.build(coll)
        finalize_shading(obj)
        unwrap(obj)
        obj.parent = root
        obj.matrix_parent_inverse = Matrix.Identity(4)
        meshes.append(obj)

    sockets = create_sockets(coll, root)
    add_studio()
    blend_path = save_blend()
    path = export_glb(root, coll)

    tris = 0
    verts = 0
    for obj in meshes:
        obj.data.calc_loop_triangles()
        tris += len(obj.data.loop_triangles)
        verts += len(obj.data.vertices)
    print("=" * 70)
    print("%s  ->  %s" % (WEAPON_NAME, path))
    if blend_path:
        print("blend  ->  %s" % blend_path)
    print("parts: %d   sockets: %d   verts: %d   tris: %d"
          % (len(meshes), len(sockets), verts, tris))
    for obj in meshes:
        print("  - %-18s verts %6d  mats %d"
              % (obj.name, len(obj.data.vertices), len(obj.data.materials)))
    print("=" * 70)


main()


"""
Dead Protocol - Gunsmith pipeline: three-weapon arsenal + object animations
===============================================================================
WEAPONS     : AR-15 Patrol Carbine   (weapon_id: ar15_carbine)
              P320 Service Pistol    (weapon_id: service_pistol)
              KURZ-9 Compact SMG     (weapon_id: compact_smg)
TARGET      : Godot 4  (.glb, Y-up, 1 Blender unit = 1 m, 24 fps clips)

ORIENTATION : barrel points -Y (forward) | +Z up | +X right
ORIGIN      : (0, 0, 0) = trigger / grip pivot

PARTS       : every moving assembly is its own mesh parented to Weapon_Root
              (AR: Receiver, Handguard, Barrel_And_Muzzle, Pistol_Grip, Stock,
               Magazine, Bolt_Carrier, Iron_Sights)
SOCKETS     : Socket_Optic, Socket_Muzzle, Socket_Barrel, Socket_Underbarrel,
              Socket_Magazine, Socket_Stock      (6 x PLAIN_AXES empties)
MATERIALS   : MAT_Gunmetal_Receiver, MAT_Chrome_Bolt, MAT_Tactical_Polymer

ANIMATION   : object-level clips (one NLA track per clip, identical names on
              every animated part) exported with export_animation_mode=
              'NLA_TRACKS'.  Geometry is re-pivoted so parts rotate/slide
              about their real mechanical axis (mag well, bolt raceway,
              slide rails, buffer tube).
              5 clips per weapon: Fire / Reload_Tactical / Reload_Empty /
              Inspect_Chamber / Stock_Adjust (pistol: Press_Check instead of
              stock adjustment).

USAGE       : blender --background --python tools/build_weapon_arsenal.py
              (or open in Blender 4.x Text Editor and press Run Script)
OUTPUT      : //godot_weapons/<weapon_id>.glb  +  <weapon_id>.blend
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
    for act in list(bpy.data.actions):
        bpy.data.actions.remove(act)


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
AR_SOCKETS = [
    ("Socket_Optic",       (0.0000,  0.0100, RAIL_TOP + 0.0010)),
    ("Socket_Muzzle",      (0.0000, -0.5055, BORE_Z)),
    ("Socket_Barrel",      (0.0000, -0.0880, BORE_Z)),
    ("Socket_Underbarrel", (0.0000, -0.2250, 0.0295)),
    ("Socket_Magazine",    (0.0000, MW_CY,   -0.0190)),
    ("Socket_Stock",       (0.0000,  0.1200, BORE_Z)),
]


def create_sockets(collection, root, socket_list):
    made = []
    for name, loc in socket_list:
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
# 13. OUTPUT / PRESENTATION
# =============================================================================
def resolve_export_dir():
    base = bpy.path.abspath("//")
    if not base:
        base = os.getcwd()
    out_dir = os.path.join(base, EXPORT_SUBDIR)
    if not os.path.isdir(out_dir):
        os.makedirs(out_dir)
    return out_dir


def save_blend(weapon_id):
    path = os.path.join(os.getcwd(), weapon_id + ".blend")
    bpy.ops.wm.save_as_mainfile(filepath=path, compress=True)
    backup = path + "1"
    if os.path.exists(backup):
        os.remove(backup)
    return bpy.data.filepath


def add_studio(scale=1.0, focus=(0.0, -0.10, 0.030)):
    """Camera + 3-point area rig, scaled to the weapon's size."""
    studio = bpy.data.collections.new("STUDIO")
    bpy.context.scene.collection.children.link(studio)
    target = Vector(focus)

    cam_data = bpy.data.cameras.new("Preview_Cam")
    cam_data.lens = 50.0
    cam = bpy.data.objects.new("Preview_Cam", cam_data)
    cam.location = target + Vector((0.92, -1.02, 0.46)) * scale
    cam.rotation_euler = (target - cam.location).to_track_quat('-Z', 'Y').to_euler()
    studio.objects.link(cam)
    bpy.context.scene.camera = cam

    rig = [("Key", (0.85, -0.55, 0.75), 105.0, 0.90),
           ("Fill", (-0.95, -0.25, 0.35), 26.0, 1.20),
           ("Rim", (-0.25, 0.95, 0.65), 55.0, 0.80)]
    for name, loc, energy, size in rig:
        ld = bpy.data.lights.new(name, 'AREA')
        ld.energy = energy * scale * scale
        ld.size = size * scale
        lo = bpy.data.objects.new(name, ld)
        lo.location = target + Vector(loc) * scale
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


def export_glb(root, collection, weapon_id):
    path = os.path.join(resolve_export_dir(), weapon_id + ".glb")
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
        export_animations=True,
        export_animation_mode='NLA_TRACKS',
        export_anim_slide_to_zero=True,
        export_optimize_animation_size=False,
    )
    return path


# =============================================================================
# 14. P320 SERVICE PISTOL  (9 mm, striker-fired, bore axis 44 mm)
# =============================================================================
PB = 0.0440
P_REAR = 0.0780
P_FRONT = -0.1120


def build_pistol_slide(part):
    g = part.bm(0)
    prof = [
        (P_REAR,         0.0120, 0.0132),
        (P_REAR - 0.006, 0.0129, 0.0145),
        (0.0280,         0.0129, 0.0145),
        (-0.0450,        0.0129, 0.0145),
        (-0.0840,        0.0126, 0.0140),
        (-0.1030,        0.0118, 0.0124),
        (P_FRONT,        0.0102, 0.0102),
    ]

    def shell(bm):
        add_loft(bm, [sec_xz(y, rect2d(hw, hh, 0.0024), cz=PB)
                      for (y, hw, hh) in prof])

    cavity = bmesh.new()
    add_box(cavity, (0.0, 0.0060, 0.0330), (0.0208, 0.1560, 0.0300))
    port = bmesh.new()
    add_box(port, (0.0125, -0.0400, 0.0505), (0.0150, 0.0420, 0.0155))
    bore = bmesh.new()
    add_cyl(bore, (0.0, -0.1110, PB), 0.0068, 0.0340, segments=20, axis='Y')
    part.cut_solid(0, shell, [cavity, port, bore])

    g = part.bm(0)

    # ---- cocking serrations (rear + front, both flanks)
    for sx in (-1.0, 1.0):
        for i in range(6):
            add_box(g, (sx * 0.0131, 0.0180 + i * 0.0078, PB),
                    (0.0018, 0.0030, 0.0190), chamfer=0.0005)
        for i in range(4):
            add_box(g, (sx * 0.0131, -0.0770 - i * 0.0078, PB),
                    (0.0018, 0.0030, 0.0170), chamfer=0.0005)

    # ---- extractor, backplate, striker indicator
    add_box(g, (0.0130, 0.0060, 0.0520), (0.0022, 0.0260, 0.0070), chamfer=0.0006)
    add_box(g, (0.0, 0.0795, PB), (0.0238, 0.0035, 0.0235), chamfer=0.0012)
    add_cyl(g, (0.0, 0.0812, PB + 0.0060), 0.0026, 0.0020,
            segments=12, axis='Y', chamfer=0.0004)

    # ---- optic cut / rear dovetail plate
    add_box(g, (0.0, 0.0580, PB + 0.0152), (0.0190, 0.0160, 0.0026),
            chamfer=0.0006)
    add_box(g, (0.0, 0.0782, PB + 0.0020), (0.0200, 0.0022, 0.0080),
            chamfer=0.0005)
    return part


def build_pistol_frame(part):
    poly = part.bm(0)
    gm = part.bm(1)

    body = [
        (0.0740, 0.0108, 0.0116, 0.0030),
        (0.0640, 0.0122, 0.0130, 0.0040),
        (0.0200, 0.0126, 0.0138, 0.0045),
        (-0.0240, 0.0124, 0.0128, 0.0040),
        (-0.0560, 0.0116, 0.0112, 0.0032),
        (-0.0700, 0.0104, 0.0098, 0.0026),
    ]
    add_loft(poly, [sec_xz(y, rect2d(hw, hh, c), cz=0.0240)
                    for (y, hw, hh, c) in body])

    # ---- dust cover over the barrel + accessory rail
    add_box(poly, (0.0, -0.0790, 0.0250), (0.0242, 0.0400, 0.0230),
            chamfer=0.0042)
    add_rail_teeth(poly, -0.0610, -0.0960, 0.0142, pitch=0.0100,
                   width=0.0180, thick=0.0058, height=0.0058, chamfer=0.0010)

    # ---- trigger guard loop
    guard = [Vector((0.0, y, z)) for (y, z) in
             [(-0.0480, 0.0160), (-0.0505, 0.0040), (-0.0440, -0.0085),
              (-0.0320, -0.0155), (-0.0160, -0.0175), (-0.0020, -0.0140),
              (0.0070, -0.0060), (0.0090, 0.0040), (0.0090, 0.0160)]]
    sweep_rect(poly, guard, [(0.0042, 0.0040)] * len(guard), chamfer=0.0014)

    # ---- frame rails (steel inserts) and beavertail seat
    for sx in (-1.0, 1.0):
        add_box(gm, (sx * 0.0114, 0.0380, 0.0318), (0.0028, 0.0540, 0.0032),
                chamfer=0.0005)

    # ---- takedown lever, slide stop, magazine release
    add_cyl(gm, (0.0158, 0.0060, 0.0225), 0.0056, 0.0070,
            segments=16, axis='X', chamfer=0.0008)
    add_box(gm, (0.0178, -0.0010, 0.0190), (0.0034, 0.0190, 0.0060),
            chamfer=0.0012)
    add_box(gm, (-0.0158, 0.0120, 0.0310), (0.0040, 0.0300, 0.0075),
            chamfer=0.0012)
    add_cyl(gm, (0.0148, 0.0340, 0.0120), 0.0050, 0.0060,
            segments=14, axis='X', chamfer=0.0007)

    # ---- front frame nose / recoil spring plug
    add_box(poly, (0.0, -0.0620, 0.0140), (0.0228, 0.0140, 0.0130),
            chamfer=0.0030)
    return part


def build_pistol_barrel(part):
    ch = part.bm(0)
    gm = part.bm(1)

    # ---- barrel tube + chamber hood
    add_cyl(ch, (0.0, -0.0300, PB), 0.0092, 0.1750,
            segments=32, axis='Y', chamfer=0.0008)
    add_box(ch, (0.0, 0.0120, PB), (0.0195, 0.0300, 0.0210), chamfer=0.0018)
    add_box(ch, (0.0, 0.0200, PB - 0.0070), (0.0170, 0.0130, 0.0090),
            chamfer=0.0012)

    # ---- crown collar + recessed muzzle
    add_cyl(gm, (0.0, -0.1120, PB), 0.0102, 0.0080,
            segments=28, axis='Y', chamfer=0.0012)
    add_cyl(gm, (0.0, -0.1168, PB), 0.0072, 0.0024,
            segments=20, axis='Y')
    return part


def build_pistol_grip(part):
    poly = part.bm(0)

    ang = math.radians(16.0)
    d = Vector((0.0, math.sin(ang), -math.cos(ang)))
    n = Vector((0.0, math.cos(ang), math.sin(ang)))
    top = Vector((0.0, 0.0340, 0.0100))
    length = 0.0960

    ts = [0.00, 0.08, 0.20, 0.36, 0.52, 0.68, 0.84, 1.00, 1.035]
    sizes = [(0.0150, 0.0260), (0.0156, 0.0272), (0.0158, 0.0270),
             (0.0154, 0.0258), (0.0150, 0.0248), (0.0154, 0.0246),
             (0.0158, 0.0250), (0.0152, 0.0240), (0.0146, 0.0228)]
    sweep_rect(poly, [top + d * (length * t) for t in ts], sizes,
               chamfer=0.0060)

    # ---- beavertail / tang
    add_box(poly, (0.0, 0.0510, 0.0135), (0.0270, 0.0440, 0.0190),
            chamfer=0.0050, rot=Matrix.Rotation(ang, 4, 'X'))

    # ---- backstrap pad + finger grooves
    bts = [0.14, 0.30, 0.46, 0.62, 0.78, 0.92]
    sweep_rect(poly, [top + d * (length * t) for t in bts],
               [(0.0115, 0.0028)] * len(bts), chamfer=0.0016,
               offset=(0.0, 0.0238))
    for t, hd in ((0.28, 0.0238), (0.46, 0.0226), (0.64, 0.0222)):
        p = top + d * (length * t) - n * (hd - 0.0022)
        add_box(poly, p, (0.0300, 0.0090, 0.0060), chamfer=0.0020,
                rot=Matrix.Rotation(ang, 4, 'X'))

    # ---- stippling panels (raised pyramids, both flanks)
    for sx in (-1.0, 1.0):
        for i in range(6):
            for j in range(3):
                t = 0.16 + i * 0.130
                p = top + d * (length * t) + n * ((j - 1.0) * 0.0110)
                add_box(poly, (sx * 0.0154, p.y, p.z),
                        (0.0009, 0.0026, 0.0026), chamfer=0.0003)

    # ---- magazine well flare / grip base
    base = top + d * (length * 1.035)
    add_box(poly, (0.0, base.y, base.z), (0.0310, 0.0500, 0.0060),
            chamfer=0.0028, rot=Matrix.Rotation(ang, 4, 'X'))
    return part


def build_pistol_magazine(part):
    poly = part.bm(0)
    gm = part.bm(1)

    ang = math.radians(16.0)
    d = Vector((0.0, math.sin(ang), -math.cos(ang)))
    top = Vector((0.0, 0.0350, 0.0080))
    length = 0.1040

    ts = [0.00, 0.12, 0.30, 0.50, 0.70, 0.90, 1.00]
    sizes = [(0.0118, 0.0172)] * len(ts)
    sweep_rect(poly, [top + d * (length * t) for t in ts], sizes,
               chamfer=0.0032)

    # ---- round-count witness holes (cross pins read as holes in the dark)
    for k in range(4):
        c = top + d * (length * (0.20 + 0.18 * k))
        add_cyl(gm, (0.0, c.y, c.z), 0.0022, 0.0242,
                segments=10, axis='X', chamfer=0.0003)

    # ---- baseplate + feed lips
    base = top + d * (length * 1.0)
    add_box(poly, (0.0, base.y, base.z), (0.0272, 0.0400, 0.0080),
            chamfer=0.0025, rot=Matrix.Rotation(ang, 4, 'X'))
    add_box(poly, (0.0, top.y, top.z + 0.0020), (0.0250, 0.0350, 0.0040),
            chamfer=0.0014)
    return part


def build_pistol_sights(part):
    g = part.bm(0)
    ch = part.bm(1)

    # ---- front post
    add_box(g, (0.0, -0.0940, 0.0600), (0.0040, 0.0052, 0.0070),
            chamfer=0.0008)
    add_box(g, (0.0, -0.0940, 0.0638), (0.0026, 0.0030, 0.0034),
            chamfer=0.0006)

    # ---- rear notch with tritium dots
    add_box(g, (0.0, 0.0580, 0.0610), (0.0195, 0.0080, 0.0060),
            chamfer=0.0012)
    for sx in (-1.0, 1.0):
        add_box(g, (sx * 0.0062, 0.0580, 0.0648), (0.0068, 0.0072, 0.0072),
                chamfer=0.0010)
        add_cyl(ch, (sx * 0.0062, 0.0538, 0.0648), 0.0012, 0.0018,
                segments=10, axis='Y')
    return part


def build_pistol_trigger(part):
    ch = part.bm(0)
    blade = [Vector((0.0, y, z)) for (y, z) in
             [(-0.0020, 0.0100), (-0.0040, 0.0040), (-0.0045, -0.0020),
              (-0.0020, -0.0080), (0.0020, -0.0120), (0.0050, -0.0140)]]
    sweep_rect(ch, blade, [(0.0032, 0.0028)] * len(blade), chamfer=0.0008)
    add_box(ch, (0.0, 0.0000, 0.0020), (0.0060, 0.0130, 0.0050),
            chamfer=0.0008)
    return part


# =============================================================================
# 15. KURZ-9 COMPACT SMG  (9 mm, closed bolt, folding PDW stock)
# =============================================================================
SB = 0.0620


def build_smg_receiver(part):
    prof = [
        (0.1080, 0.0208, 0.0230, 0.0040),
        (0.1000, 0.0222, 0.0248, 0.0050),
        (-0.0200, 0.0225, 0.0252, 0.0055),
        (-0.0800, 0.0222, 0.0248, 0.0050),
        (-0.0980, 0.0205, 0.0222, 0.0040),
    ]

    def shell(bm):
        add_loft(bm, [sec_xz(y, rect2d(hw, hh, c), cz=SB)
                      for (y, hw, hh, c) in prof])

    cavity = bmesh.new()
    add_box(cavity, (0.0, 0.0040, SB), (0.0350, 0.1900, 0.0330))
    port = bmesh.new()
    add_box(port, (0.0200, -0.0200, SB + 0.0080), (0.0140, 0.0560, 0.0210))
    well = bmesh.new()
    add_box(well, (0.0, -0.0180, 0.0420), (0.0300, 0.0430, 0.0250))
    part.cut_solid(0, shell, [cavity, port, well])

    g = part.bm(0)

    # ---- top rail
    add_box(g, (0.0, 0.0050, SB + 0.0245), (0.0220, 0.1920, 0.0050),
            chamfer=0.0012)
    add_rail_teeth(g, 0.0980, -0.0900, SB + 0.0285)

    # ---- end caps / trunnion
    add_box(g, (0.0, 0.1090, SB), (0.0430, 0.0080, 0.0500), chamfer=0.0040)
    add_box(g, (0.0, -0.0995, SB), (0.0450, 0.0090, 0.0500), chamfer=0.0040)

    # ---- selector, mag release, pins
    for sx in (-1.0, 1.0):
        add_cyl(g, (sx * 0.0230, 0.0300, 0.0420), 0.0062, 0.0060,
                segments=16, axis='X', chamfer=0.0008)
        add_box(g, (sx * 0.0235, 0.0180, 0.0380), (0.0030, 0.0250, 0.0060),
                chamfer=0.0012, rot=Matrix.Rotation(math.radians(30.0), 4, 'X'))
    add_cyl(g, (0.0, -0.0700, 0.0380), 0.0050, 0.0460,
            segments=16, axis='X', chamfer=0.0008)
    add_cyl(g, (0.0, 0.0620, 0.0380), 0.0046, 0.0460,
            segments=16, axis='X', chamfer=0.0008)

    # ---- qd sling cup, left rear
    add_cyl(g, (-0.0230, 0.0880, 0.0500), 0.0056, 0.0080,
            segments=14, axis='X', chamfer=0.0008)
    return part


def build_smg_handguard(part):
    ys = [-0.0960, -0.1100, -0.1600, -0.2200, -0.2450]
    prof = [(0.0242, 0.0268), (0.0252, 0.0280), (0.0248, 0.0276),
            (0.0240, 0.0268), (0.0225, 0.0250)]

    def tube(bm):
        add_loft(bm, [sec_xz(y, rect2d(hw, hh, 0.0085), cz=SB)
                      for y, (hw, hh) in zip(ys, prof)])

    cutters = [bmesh.new()]
    add_cyl(cutters[0], (0.0, -0.1700, SB), 0.0168, 0.1600,
            segments=20, axis='Y')
    for i in range(3):
        slot = bmesh.new()
        add_box(slot, (0.0, -0.1300 - i * 0.0400, SB),
                (0.0800, 0.0200, 0.0072))
        cutters.append(slot)
    part.cut_solid(0, tube, cutters)

    g = part.bm(0)
    add_box(g, (0.0, -0.1700, SB + 0.0272), (0.0212, 0.1560, 0.0050),
            chamfer=0.0012)
    add_rail_teeth(g, -0.1000, -0.2420, SB + 0.0312)
    add_box(g, (0.0, -0.2500, SB), (0.0420, 0.0080, 0.0480), chamfer=0.0038)
    for sx in (-1.0, 1.0):
        add_cyl(g, (sx * 0.0252, -0.2080, SB - 0.0160), 0.0052, 0.0080,
                segments=12, axis='X', chamfer=0.0007)
    return part


def build_smg_barrel(part):
    ch = part.bm(0)
    gm = part.bm(1)

    add_cyl(gm, (0.0, -0.0900, SB), 0.0160, 0.0160,
            segments=20, axis='Y', chamfer=0.0010)
    add_cyl(ch, (0.0, -0.1850, SB), 0.0096, 0.1900,
            segments=28, axis='Y', chamfer=0.0008)
    add_cyl(gm, (0.0, -0.2760, SB), 0.0132, 0.0100,
            segments=24, axis='Y', chamfer=0.0010)
    add_cyl(ch, (0.0, -0.2920, SB), 0.0124, 0.0320,
            segments=24, axis='Y', chamfer=0.0012)
    for py in (-0.2820, -0.2900, -0.2980):
        add_cyl(gm, (0.0, py, SB), 0.0130, 0.0032,
                segments=24, axis='Y', chamfer=0.0004)
    add_cyl(gm, (0.0, -0.3090, SB), 0.0108, 0.0030,
            segments=20, axis='Y', chamfer=0.0004)
    add_cyl(gm, (0.0, -0.3105, SB), 0.0060, 0.0020, segments=16, axis='Y')
    return part


def build_smg_grip(part):
    poly = part.bm(0)
    gm = part.bm(1)

    ang = math.radians(12.0)
    d = Vector((0.0, math.sin(ang), -math.cos(ang)))
    n = Vector((0.0, math.cos(ang), math.sin(ang)))
    top = Vector((0.0, 0.0300, 0.0400))
    length = 0.1080

    ts = [0.00, 0.10, 0.24, 0.40, 0.58, 0.76, 0.92, 1.00, 1.035]
    sizes = [(0.0148, 0.0232), (0.0154, 0.0240), (0.0158, 0.0236),
             (0.0153, 0.0226), (0.0148, 0.0218), (0.0152, 0.0216),
             (0.0156, 0.0220), (0.0150, 0.0212), (0.0140, 0.0196)]
    sweep_rect(poly, [top + d * (length * t) for t in ts], sizes,
               chamfer=0.0055)

    add_box(poly, (0.0, 0.0460, 0.0450), (0.0260, 0.0260, 0.0140),
            chamfer=0.0040, rot=Matrix.Rotation(ang, 4, 'X'))
    for t, hd in ((0.28, 0.0212), (0.46, 0.0202), (0.64, 0.0198)):
        p = top + d * (length * t) - n * (hd - 0.0020)
        add_box(poly, p, (0.0290, 0.0085, 0.0055), chamfer=0.0018,
                rot=Matrix.Rotation(ang, 4, 'X'))
    base = top + d * (length * 1.035)
    add_box(poly, (0.0, base.y, base.z), (0.0290, 0.0440, 0.0055),
            chamfer=0.0024, rot=Matrix.Rotation(ang, 4, 'X'))

    # ---- trigger guard (integral polymer) + trigger blade
    guard = [Vector((0.0, y, z)) for (y, z) in
             [(-0.0290, 0.0410), (-0.0325, 0.0280), (-0.0280, 0.0140),
              (-0.0160, 0.0060), (-0.0020, 0.0050), (0.0090, 0.0110),
              (0.0150, 0.0250), (0.0150, 0.0410)]]
    sweep_rect(poly, guard, [(0.0040, 0.0038)] * len(guard), chamfer=0.0014)
    blade = [Vector((0.0, y, z)) for (y, z) in
             [(-0.0180, 0.0360), (-0.0200, 0.0300), (-0.0200, 0.0240),
              (-0.0170, 0.0180), (-0.0120, 0.0140), (-0.0080, 0.0120)]]
    sweep_rect(gm, blade, [(0.0030, 0.0030)] * len(blade), chamfer=0.0006)
    return part


def build_smg_magazine(part):
    poly = part.bm(0)
    gm = part.bm(1)

    top = Vector((0.0, -0.0180, 0.0520))
    length = 0.1500
    ts = [0.00, 0.12, 0.28, 0.46, 0.64, 0.82, 0.94, 1.00]
    centers = []
    for t in ts:
        centers.append(Vector((0.0,
                               top.y - 0.0140 * t * t,
                               top.z - length * t)))
    sizes = [(0.0114, 0.0150)] * 7 + [(0.0126, 0.0168)]
    sweep_rect(poly, centers, sizes, chamfer=0.0030)

    # ---- stamped side ribs
    for sx in (-1.0, 1.0):
        rc = [Vector((0.0, top.y - 0.0140 * (t * t), top.z - length * t))
              for t in (0.10, 0.34, 0.58, 0.82)]
        sweep_rect(poly, rc, [(0.0014, 0.0032)] * 4, chamfer=0.0006,
                   offset=(sx * 0.0112, 0.0))
    # ---- front spine rib
    fc = [Vector((0.0, top.y - 0.0140 * (t * t), top.z - length * t))
          for t in (0.08, 0.40, 0.72, 0.94)]
    sweep_rect(poly, fc, [(0.0090, 0.0016)] * 4, chamfer=0.0006,
               offset=(0.0, -0.0152))

    # ---- baseplate + feed lips
    base = centers[-1]
    add_box(poly, (0.0, base.y, base.z), (0.0270, 0.0380, 0.0080),
            chamfer=0.0024)
    add_box(poly, (0.0, top.y, top.z + 0.0010), (0.0250, 0.0340, 0.0040),
            chamfer=0.0014)
    add_cyl(gm, (0.0, top.y - 0.0020, top.z - 0.0040), 0.0026, 0.0250,
            segments=10, axis='X', chamfer=0.0003)
    return part


def build_smg_bolt(part):
    ch = part.bm(0)

    ys = [-0.0720, -0.0500, 0.0000, 0.0500, 0.0840]
    rs = [0.0100, 0.0110, 0.0112, 0.0108, 0.0098]
    sections = []
    for y, r in zip(ys, rs):
        ring = []
        for i in range(16):
            a = 2.0 * math.pi * i / 16.0 + math.pi / 16.0
            rr = r * (0.90 if i % 2 else 1.0)
            ring.append(Vector((math.cos(a) * rr, y,
                                SB + 0.0020 + math.sin(a) * rr)))
        sections.append(ring)
    add_loft(ch, sections)
    add_cyl(ch, (0.0, -0.0750, SB + 0.0020), 0.0118, 0.0080,
            segments=16, axis='Y', chamfer=0.0008)

    # ---- charging handle on the left flank
    add_box(ch, (-0.0260, 0.0520, SB + 0.0190), (0.0220, 0.0240, 0.0130),
            chamfer=0.0025)
    add_cyl(ch, (-0.0400, 0.0520, SB + 0.0190), 0.0078, 0.0130,
            segments=14, axis='X', chamfer=0.0012)
    add_cyl(ch, (0.0, 0.0400, SB + 0.0020), 0.0032, 0.0230,
            segments=10, axis='X', chamfer=0.0006)
    return part


def build_smg_stock(part):
    poly = part.bm(0)
    gm = part.bm(1)

    for sx in (-1.0, 1.0):
        add_cyl(gm, (sx * 0.0130, 0.1950, SB + 0.0020), 0.0048, 0.1800,
                segments=12, axis='Y', chamfer=0.0006)
    add_box(poly, (0.0, 0.2900, SB - 0.0040), (0.0480, 0.0140, 0.0720),
            chamfer=0.0050)
    add_box(poly, (0.0, 0.3000, SB + 0.0080), (0.0420, 0.0080, 0.0520),
            chamfer=0.0030)
    add_box(poly, (0.0, 0.2550, SB + 0.0380), (0.0240, 0.0800, 0.0120),
            chamfer=0.0030)
    for sx in (-1.0, 1.0):
        add_box(poly, (sx * 0.0090, 0.2580, SB + 0.0180),
                (0.0060, 0.0140, 0.0400), chamfer=0.0015)
    add_box(poly, (0.0, 0.1180, SB - 0.0200), (0.0260, 0.0200, 0.0100),
            chamfer=0.0020)
    add_cyl(gm, (0.0, 0.2120, SB + 0.0020), 0.0038, 0.0200,
            segments=12, axis='X', chamfer=0.0006)
    return part


def build_smg_sights(part):
    g = part.bm(0)

    # ---- rear drum
    add_box(g, (0.0, 0.0700, SB + 0.0330), (0.0270, 0.0200, 0.0100),
            chamfer=0.0020)
    add_torus(g, (0.0, 0.0700, SB + 0.0470), 0.0090, 0.0026,
              major_seg=24, minor_seg=8, axis='Y')
    add_cyl(g, (0.0, 0.0800, SB + 0.0350), 0.0080, 0.0080,
            segments=14, axis='Y', chamfer=0.0008)
    for sx in (-1.0, 1.0):
        add_box(g, (sx * 0.0120, 0.0700, SB + 0.0420),
                (0.0036, 0.0070, 0.0180), chamfer=0.0008)

    # ---- front post + wings
    add_box(g, (0.0, -0.2150, SB + 0.0340), (0.0260, 0.0160, 0.0080),
            chamfer=0.0018)
    add_box(g, (0.0, -0.2150, SB + 0.0500), (0.0034, 0.0034, 0.0260),
            chamfer=0.0008)
    for sx in (-1.0, 1.0):
        add_box(g, (sx * 0.0090, -0.2150, SB + 0.0480),
                (0.0032, 0.0060, 0.0220), chamfer=0.0008)
    return part


# =============================================================================
# 16. RECIPES / PIVOTS / SOCKETS
# =============================================================================
AR_PIVOTS = {
    "Receiver": (0.0, 0.0300, 0.0295),
    "Handguard": (0.0, -0.0850, BORE_Z),
    "Barrel_And_Muzzle": (0.0, -0.0790, BORE_Z),
    "Pistol_Grip": (0.0, 0.0300, 0.0120),
    "Stock": (0.0, 0.2050, BORE_Z),
    "Magazine": (0.0, MW_CY, 0.0100),
    "Bolt_Carrier": (0.0, 0.0300, 0.0715),
    "Iron_Sights": (0.0, 0.0550, RAIL_TOP),
}

PISTOL_PIVOTS = {
    "Slide": (0.0, 0.0300, PB),
    "Frame": (0.0, 0.0000, 0.0240),
    "Barrel_And_Muzzle": (0.0, -0.0550, PB),
    "Pistol_Grip": (0.0, 0.0340, 0.0100),
    "Magazine": (0.0, 0.0350, 0.0040),
    "Iron_Sights": (0.0, 0.0300, 0.0590),
    "Trigger": (0.0, 0.0020, 0.0120),
}

SMG_PIVOTS = {
    "Receiver": (0.0, 0.0300, SB),
    "Handguard": (0.0, -0.0980, SB),
    "Barrel_And_Muzzle": (0.0, -0.0900, SB),
    "Pistol_Grip": (0.0, 0.0300, 0.0400),
    "Stock": (0.0, 0.1100, SB),
    "Magazine": (0.0, -0.0180, 0.0520),
    "Bolt_Carrier": (0.0, 0.0300, SB + 0.0020),
    "Iron_Sights": (0.0, 0.0700, SB + 0.0330),
}

PISTOL_SOCKETS = [
    ("Socket_Optic",       (0.0000,  0.0520, 0.0605)),
    ("Socket_Muzzle",      (0.0000, -0.1180, PB)),
    ("Socket_Barrel",      (0.0000, -0.0200, PB)),
    ("Socket_Underbarrel", (0.0000, -0.0700, 0.0100)),
    ("Socket_Magazine",    (0.0000,  0.0350, -0.0020)),
    ("Socket_Stock",       (0.0000,  0.0800, PB)),
]

SMG_SOCKETS = [
    ("Socket_Optic",       (0.0000,  0.0500, SB + 0.0365)),
    ("Socket_Muzzle",      (0.0000, -0.3120, SB)),
    ("Socket_Barrel",      (0.0000, -0.0980, SB)),
    ("Socket_Underbarrel", (0.0000, -0.1800, SB - 0.0300)),
    ("Socket_Magazine",    (0.0000, -0.0180, 0.0400)),
    ("Socket_Stock",       (0.0000,  0.1080, SB)),
]

# =============================================================================
# 17. ANIMATION - OBJECT-LEVEL CLIPS (NLA TRACKS)
# =============================================================================
Z3 = (0.0, 0.0, 0.0)


def K(frame, loc=Z3, rot=Z3):
    """One key: frame, translation delta (m), rotation delta (degrees)."""
    return (frame, loc, rot)


def author_clip(obj, clip_name, length, keys):
    base_loc = tuple(obj.location)
    base_rot = tuple(obj.rotation_euler)
    ad = obj.animation_data_create()
    act = bpy.data.actions.new("%s|%s" % (clip_name, obj.name))
    ad.action = act
    for (frame, dloc, drot) in keys:
        obj.location = (base_loc[0] + dloc[0], base_loc[1] + dloc[1],
                        base_loc[2] + dloc[2])
        obj.rotation_euler = (base_rot[0] + math.radians(drot[0]),
                              base_rot[1] + math.radians(drot[1]),
                              base_rot[2] + math.radians(drot[2]))
        obj.keyframe_insert("location", frame=frame, group=obj.name)
        obj.keyframe_insert("rotation_euler", frame=frame, group=obj.name)
    for fc in act.fcurves:
        for kp in fc.keyframe_points:
            kp.interpolation = 'BEZIER'
            kp.handle_left_type = 'AUTO_CLAMPED'
            kp.handle_right_type = 'AUTO_CLAMPED'
    ad.action = None
    track = ad.nla_tracks.new()
    track.name = clip_name
    track.mute = True
    strip = track.strips.new(clip_name, 1, act)
    strip.name = clip_name
    strip.frame_end = float(length)
    obj.location = base_loc
    obj.rotation_euler = base_rot


def _norm(keys, length):
    keys = sorted(keys, key=lambda k: k[0])
    if keys[0][0] > 1:
        keys.insert(0, K(1))
    if keys[-1][0] < length:
        keys.append(K(length))
    return keys


def apply_clips(root, meshes, clips):
    by_name = {o.name: o for o in meshes}
    by_name[root.name] = root
    longest = 1
    for (name, length, tracks) in clips:
        longest = max(longest, length)
        for part, keys in tracks.items():
            obj = by_name.get(part)
            if obj is None:
                raise KeyError("clip %s references unknown part %s"
                               % (name, part))
            author_clip(obj, name, length, _norm(keys, length))
    for obj in by_name.values():
        if obj.animation_data:
            for track in obj.animation_data.nla_tracks:
                track.mute = False
    scene = bpy.context.scene
    scene.render.fps = 24
    scene.frame_start = 1
    scene.frame_end = longest


# ---------------------------------------------------------------------------
# AR-15 clips  (bolt travel 56 mm, mag well at y = -45 mm)
# ---------------------------------------------------------------------------
AR_CLIPS = [
    ("Fire_Single", 20, {
        "Weapon_Root": [K(1), K(2, (0, 0.0045, 0.0008), (-1.4, 0.25, 0)),
                        K(4, (0, 0.0090, 0.0016), (-2.6, 0.45, 0)),
                        K(9, (0, 0.0030, 0.0004), (-0.9, 0.15, 0)), K(20)],
        "Bolt_Carrier": [K(1), K(3, (0, 0.0560, 0)), K(5, (0, 0.0560, 0)),
                         K(7, (0, 0.0090, 0)), K(8), K(20)],
        "Magazine": [K(1), K(4, (0, 0, -0.0008)), K(8), K(20)],
    }),
    ("Reload_Tactical", 56, {
        "Weapon_Root": [K(1), K(8, (0, 0.0030, -0.0020), (1.2, -2.6, 0.6)),
                        K(20, (0, 0.0060, -0.0040), (1.8, -3.4, 0.8)),
                        K(38, (0, 0.0035, -0.0020), (1.0, -2.0, 0.4)),
                        K(56)],
        "Magazine": [K(1), K(8, (0, 0, -0.0030)),
                     K(12, (0, -0.0120, -0.0700), (-7.0, 3.0, 0.0)),
                     K(20, (0, -0.0300, -0.1750), (-13.0, 8.0, 0.0)),
                     K(30, (0, -0.0300, -0.1750), (-13.0, 8.0, 0.0)),
                     K(35, (0, -0.0120, -0.0700), (-7.0, 3.0, 0.0)),
                     K(40, (0, 0, -0.0040), (0.0, 0.0, 0.0)),
                     K(42, (0, 0, 0.0030), (0.0, 0.0, 0.0)), K(44), K(56)],
    }),
    ("Reload_Empty", 78, {
        "Weapon_Root": [K(1), K(10, (0, 0.0035, -0.0025), (1.4, -2.8, 0.6)),
                        K(28, (0, 0.0070, -0.0050), (2.0, -3.6, 0.8)),
                        K(58, (0, 0.0035, -0.0020), (1.0, -1.8, 0.3)),
                        K(78)],
        "Bolt_Carrier": [K(1), K(3, (0, 0.0580, 0)), K(7, (0, 0.0580, 0)),
                         K(62, (0, 0.0580, 0)), K(65), K(78)],
        "Magazine": [K(1), K(12, (0, 0, -0.0030)),
                     K(16, (0, -0.0120, -0.0700), (-7.0, 3.0, 0.0)),
                     K(24, (0, -0.0300, -0.1750), (-13.0, 8.0, 0.0)),
                     K(32, (0, -0.0300, -0.1750), (-13.0, 8.0, 0.0)),
                     K(37, (0, -0.0120, -0.0700), (-7.0, 3.0, 0.0)),
                     K(42, (0, 0, -0.0040)), K(44, (0, 0, 0.0030)),
                     K(46), K(78)],
    }),
    ("Inspect_Chamber", 60, {
        "Weapon_Root": [K(1), K(10, (0, 0.0040, -0.0020), (0.6, -4.5, 0)),
                        K(22, (0, 0.0055, -0.0030), (0.8, -6.0, 0)),
                        K(38, (0, 0.0040, -0.0020), (0.6, -4.5, 0)),
                        K(60)],
        "Bolt_Carrier": [K(1), K(18, (0, 0.0180, 0)), K(20, (0, 0.0540, 0)),
                         K(35, (0, 0.0540, 0)), K(38, (0, 0.0120, 0)),
                         K(40), K(60)],
        "Magazine": [K(1), K(24, (0, 0, -0.0010)), K(30), K(60)],
    }),
    ("Stock_Adjust", 46, {
        "Weapon_Root": [K(1), K(10, (0, 0.0015, 0), (0.4, 0.6, 0)),
                        K(30, (0, 0.0015, 0), (0.4, 0.6, 0)), K(46)],
        "Stock": [K(1), K(8, (0, 0.0200, 0), (0.0, 0.0, 0.0)),
                  K(12, (0, 0.0200, 0), (0.0, 0.0, 0.0)),
                  K(20, (0, 0.0420, 0), (0.0, 0.0, 0.0)),
                  K(24, (0, 0.0420, 0), (0.0, 0.0, 0.0)),
                  K(34, (0, 0.0200, 0), (0.0, 0.0, 0.0)),
                  K(38, (0, 0.0200, 0), (0.0, 0.0, 0.0)), K(46)],
    }),
]

# ---------------------------------------------------------------------------
# P320 clips  (slide travel 43 mm, barrel tilts on unlock)
# ---------------------------------------------------------------------------
PISTOL_CLIPS = [
    ("Fire_Single", 22, {
        "Weapon_Root": [K(1), K(2, (0, 0.0020, -0.0008), (-2.6, 0.4, 0)),
                        K(5, (0, 0.0042, -0.0018), (-4.4, 0.7, 0)),
                        K(10, (0, 0.0012, 0), (-1.2, 0.2, 0)), K(22)],
        "Slide": [K(1), K(2, (0, 0.0090, 0)), K(4, (0, 0.0430, 0)),
                  K(5, (0, 0.0430, 0)), K(7, (0, 0.0070, 0)),
                  K(8, (0, 0, 0)), K(22)],
        "Iron_Sights": [K(1), K(2, (0, 0.0090, 0)), K(4, (0, 0.0430, 0)),
                        K(5, (0, 0.0430, 0)), K(7, (0, 0.0070, 0)),
                        K(8, (0, 0, 0)), K(22)],
        "Barrel_And_Muzzle": [K(1), K(4, rot=(-6.0, 0, 0)),
                              K(6, rot=(-3.0, 0, 0)), K(8), K(22)],
        "Trigger": [K(1), K(6, rot=(13.0, 0, 0)), K(9, rot=(13.0, 0, 0)),
                    K(13), K(22)],
        "Magazine": [K(1), K(4, (0, 0, -0.0006)), K(8), K(22)],
    }),
    ("Reload_Tactical", 48, {
        "Weapon_Root": [K(1), K(8, (0, 0.0025, -0.0015), (1.4, -3.0, 0.8)),
                        K(18, (0, 0.0050, -0.0030), (2.0, -4.2, 1.2)),
                        K(34, (0, 0.0025, -0.0015), (1.0, -2.2, 0.6)),
                        K(48)],
        "Magazine": [K(1), K(5, (0, 0, -0.0025)),
                     K(9, (0, -0.0060, -0.0500), (-9.0, 4.0, 0.0)),
                     K(17, (0, -0.0180, -0.1350), (-16.0, 8.0, 0.0)),
                     K(25, (0, -0.0180, -0.1350), (-16.0, 8.0, 0.0)),
                     K(30, (0, -0.0060, -0.0500), (-9.0, 4.0, 0.0)),
                     K(35, (0, 0, -0.0030)), K(37, (0, 0, 0.0025)),
                     K(39), K(48)],
    }),
    ("Reload_Empty", 64, {
        "Weapon_Root": [K(1), K(10, (0, 0.0030, -0.0020), (1.6, -3.2, 0.7)),
                        K(26, (0, 0.0060, -0.0040), (2.2, -4.4, 1.0)),
                        K(50, (0, 0.0025, -0.0015), (1.0, -2.0, 0.4)),
                        K(64)],
        "Slide": [K(1), K(4, (0, 0.0430, 0)), K(7, (0, 0.0430, 0)),
                  K(50, (0, 0.0430, 0)), K(53, (0, 0.0050, 0)),
                  K(55, (0, 0, 0)), K(64)],
        "Iron_Sights": [K(1), K(4, (0, 0.0430, 0)), K(7, (0, 0.0430, 0)),
                        K(50, (0, 0.0430, 0)), K(53, (0, 0.0050, 0)),
                        K(55, (0, 0, 0)), K(64)],
        "Barrel_And_Muzzle": [K(1), K(4, rot=(-6.0, 0, 0)),
                              K(52, rot=(-6.0, 0, 0)), K(55), K(64)],
        "Magazine": [K(1), K(10, (0, 0, -0.0025)),
                     K(14, (0, -0.0060, -0.0500), (-9.0, 4.0, 0.0)),
                     K(22, (0, -0.0180, -0.1350), (-16.0, 8.0, 0.0)),
                     K(30, (0, -0.0180, -0.1350), (-16.0, 8.0, 0.0)),
                     K(36, (0, -0.0060, -0.0500), (-9.0, 4.0, 0.0)),
                     K(41, (0, 0, -0.0030)), K(43, (0, 0, 0.0025)),
                     K(45), K(64)],
    }),
    ("Press_Check", 56, {
        "Weapon_Root": [K(1), K(10, (0, 0.0030, -0.0015), (0.8, -5.0, 0)),
                        K(24, (0, 0.0040, -0.0020), (1.0, -6.5, 0)),
                        K(38, (0, 0.0030, -0.0015), (0.8, -5.0, 0)),
                        K(56)],
        "Slide": [K(1), K(14, (0, 0.0040, 0)), K(17, (0, 0.0140, 0)),
                  K(30, (0, 0.0140, 0)), K(33, (0, 0.0030, 0)),
                  K(35, (0, 0, 0)), K(56)],
        "Iron_Sights": [K(1), K(14, (0, 0.0040, 0)), K(17, (0, 0.0140, 0)),
                        K(30, (0, 0.0140, 0)), K(33, (0, 0.0030, 0)),
                        K(35, (0, 0, 0)), K(56)],
        "Barrel_And_Muzzle": [K(1), K(17, rot=(-2.0, 0, 0)),
                              K(30, rot=(-2.0, 0, 0)), K(35), K(56)],
    }),
    ("Malfunction_Clear", 54, {
        "Weapon_Root": [K(1), K(6, (0, 0.0010, -0.0010), (0.8, -2.0, 0.5)),
                        K(16, (0, 0.0035, -0.0025), (1.5, -4.0, 1.0)),
                        K(30, (0, 0.0020, -0.0015), (1.0, -2.6, 0.6)),
                        K(42, (0, 0.0010, 0), (0.4, -1.0, 0.2)), K(54)],
        "Magazine": [K(1), K(5, (0, 0, 0.0060)), K(8, (0, 0, -0.0020)),
                     K(11), K(54)],
        "Slide": [K(1), K(14, (0, 0.0100, 0)), K(17, (0, 0.0430, 0)),
                  K(27, (0, 0.0430, 0)), K(30, (0, 0.0060, 0)),
                  K(32, (0, 0, 0)), K(54)],
        "Iron_Sights": [K(1), K(14, (0, 0.0100, 0)), K(17, (0, 0.0430, 0)),
                        K(27, (0, 0.0430, 0)), K(30, (0, 0.0060, 0)),
                        K(32, (0, 0, 0)), K(54)],
        "Barrel_And_Muzzle": [K(1), K(17, rot=(-6.0, 0, 0)),
                              K(30, rot=(-6.0, 0, 0)), K(32), K(54)],
        "Trigger": [K(1), K(12, rot=(13.0, 0, 0)), K(15, rot=(13.0, 0, 0)),
                    K(20), K(54)],
    }),
]

# ---------------------------------------------------------------------------
# KURZ-9 clips  (bolt travel 48 mm, straight mag, sliding stock)
# ---------------------------------------------------------------------------
SMG_CLIPS = [
    ("Fire_Burst", 24, {
        "Weapon_Root": [K(1), K(2, (0, 0.0030, -0.0010), (-1.8, 0.3, 0)),
                        K(3, (0, 0.0050, -0.0018), (-2.6, 0.5, 0)),
                        K(8, (0, 0.0060, -0.0022), (-3.0, 0.6, 0)),
                        K(14, (0, 0.0060, -0.0022), (-3.0, 0.6, 0)),
                        K(20, (0, 0.0020, -0.0008), (-1.0, 0.2, 0)), K(24)],
        "Bolt_Carrier": [K(1), K(3, (0, 0.0480, 0)), K(4, (0, 0.0480, 0)),
                         K(6, (0, 0, 0)), K(9, (0, 0.0480, 0)),
                         K(10, (0, 0.0480, 0)), K(12, (0, 0, 0)),
                         K(15, (0, 0.0480, 0)), K(16, (0, 0.0480, 0)),
                         K(18, (0, 0, 0)), K(24)],
        "Magazine": [K(1), K(9, (0, 0, -0.0008)), K(15), K(24)],
    }),
    ("Reload_Tactical", 52, {
        "Weapon_Root": [K(1), K(8, (0, 0.0025, -0.0018), (1.2, -2.8, 0.7)),
                        K(18, (0, 0.0055, -0.0035), (1.8, -4.0, 1.0)),
                        K(36, (0, 0.0025, -0.0018), (0.9, -2.0, 0.5)),
                        K(52)],
        "Magazine": [K(1), K(5, (0, 0, -0.0028)),
                     K(9, (0, -0.0080, -0.0600), (-7.0, 3.0, 0.0)),
                     K(18, (0, -0.0220, -0.1900), (-13.0, 7.0, 0.0)),
                     K(28, (0, -0.0220, -0.1900), (-13.0, 7.0, 0.0)),
                     K(34, (0, -0.0080, -0.0600), (-7.0, 3.0, 0.0)),
                     K(39, (0, 0, -0.0030)), K(41, (0, 0, 0.0035)),
                     K(43), K(52)],
        "Bolt_Carrier": [K(1), K(44, (0, 0.0160, 0)), K(46, (0, 0.0480, 0)),
                         K(48), K(52)],
    }),
    ("Reload_Empty", 76, {
        "Weapon_Root": [K(1), K(10, (0, 0.0030, -0.0020), (1.4, -3.0, 0.7)),
                        K(28, (0, 0.0065, -0.0045), (2.0, -4.2, 1.0)),
                        K(56, (0, 0.0030, -0.0018), (1.0, -2.0, 0.5)),
                        K(76)],
        "Bolt_Carrier": [K(1), K(4, (0, 0.0480, 0)), K(10, (0, 0.0480, 0)),
                         K(58, (0, 0.0480, 0)), K(61, (0, 0.0060, 0)),
                         K(63), K(76)],
        "Magazine": [K(1), K(12, (0, 0, -0.0028)),
                     K(16, (0, -0.0080, -0.0600), (-7.0, 3.0, 0.0)),
                     K(25, (0, -0.0220, -0.1900), (-13.0, 7.0, 0.0)),
                     K(33, (0, -0.0220, -0.1900), (-13.0, 7.0, 0.0)),
                     K(40, (0, -0.0080, -0.0600), (-7.0, 3.0, 0.0)),
                     K(45, (0, 0, -0.0030)), K(47, (0, 0, 0.0035)),
                     K(49), K(76)],
    }),
    ("Inspect_Chamber", 56, {
        "Weapon_Root": [K(1), K(10, (0, 0.0035, -0.0020), (0.6, -4.6, 0)),
                        K(24, (0, 0.0045, -0.0028), (0.8, -6.0, 0)),
                        K(38, (0, 0.0035, -0.0020), (0.6, -4.6, 0)),
                        K(56)],
        "Bolt_Carrier": [K(1), K(16, (0, 0.0160, 0)), K(18, (0, 0.0480, 0)),
                         K(32, (0, 0.0480, 0)), K(35, (0, 0.0080, 0)),
                         K(37), K(56)],
    }),
    ("Stock_Adjust", 44, {
        "Weapon_Root": [K(1), K(10, (0, 0.0010, 0), (0.3, 0.5, 0)),
                        K(28, (0, 0.0010, 0), (0.3, 0.5, 0)), K(44)],
        "Stock": [K(1), K(7, (0, 0.0240, 0)), K(11, (0, 0.0240, 0)),
                  K(19, (0, 0.0520, 0)), K(23, (0, 0.0520, 0)),
                  K(31, (0, 0.0180, 0)), K(35, (0, 0.0180, 0)), K(44)],
    }),
]


# =============================================================================
# 18. ASSEMBLY
# =============================================================================
def _pivots(obj, pivots):
    """Re-origin a mesh on its mechanical pivot (identity world transform)."""
    p = Vector(pivots.get(obj.name, (0.0, 0.0, 0.0)))
    obj.data.transform(Matrix.Translation(-p))
    obj.location = p
    obj.rotation_mode = 'XYZ'


def build_weapon(spec):
    clear_scene()
    scene = bpy.context.scene
    scene.unit_settings.system = 'METRIC'
    scene.unit_settings.scale_length = 1.0
    scene.unit_settings.length_unit = 'METERS'

    weapon_id = spec["id"]
    coll = bpy.data.collections.new("WPN_" + weapon_id)
    scene.collection.children.link(coll)

    gunmetal = make_material("MAT_Gunmetal_Receiver",
                             (0.045, 0.048, 0.055), 0.88, 0.36)
    chrome = make_material("MAT_Chrome_Bolt",
                           (0.420, 0.440, 0.470), 0.95, 0.22)
    polymer = make_material("MAT_Tactical_Polymer",
                            (0.025, 0.027, 0.030), 0.0, 0.62)

    root = bpy.data.objects.new("Weapon_Root", None)
    root.empty_display_type = 'PLAIN_AXES'
    root.empty_display_size = 0.08
    coll.objects.link(root)

    meshes = []
    for name, mats, builder in spec["recipes"](gunmetal, chrome, polymer):
        part = Part(name, mats)
        builder(part)
        obj = part.build(coll)
        finalize_shading(obj)
        unwrap(obj)
        _pivots(obj, spec["pivots"])
        obj.parent = root
        obj.matrix_parent_inverse = Matrix.Identity(4)
        meshes.append(obj)

    sockets = create_sockets(coll, root, spec["sockets"])
    apply_clips(root, meshes, spec["clips"])
    add_studio(spec["scale"], spec["focus"])

    blend_path = save_blend(weapon_id)
    glb_path = export_glb(root, coll, weapon_id)

    tris = 0
    verts = 0
    for obj in meshes:
        obj.data.calc_loop_triangles()
        tris += len(obj.data.loop_triangles)
        verts += len(obj.data.vertices)
    print("=" * 74)
    print("%s  ->  %s" % (spec["name"], glb_path))
    print("blend  ->  %s" % blend_path)
    print("parts: %d  sockets: %d  verts: %d  tris: %d  clips: %d"
          % (len(meshes), len(sockets), verts, tris, len(spec["clips"])))
    for obj in meshes:
        print("  - %-18s verts %6d  mats %d"
              % (obj.name, len(obj.data.vertices), len(obj.data.materials)))
    print("=" * 74)
    return glb_path


def ar_recipes(gunmetal, chrome, polymer):
    return [
        ("Receiver", [gunmetal], build_receiver),
        ("Handguard", [gunmetal], build_handguard),
        ("Barrel_And_Muzzle", [chrome, gunmetal], build_barrel),
        ("Pistol_Grip", [polymer, chrome], build_grip),
        ("Stock", [polymer, gunmetal], build_stock),
        ("Magazine", [polymer], build_magazine),
        ("Bolt_Carrier", [chrome], build_bolt),
        ("Iron_Sights", [gunmetal], build_sights),
    ]


def pistol_recipes(gunmetal, chrome, polymer):
    return [
        ("Slide", [gunmetal], build_pistol_slide),
        ("Frame", [polymer, gunmetal], build_pistol_frame),
        ("Barrel_And_Muzzle", [chrome, gunmetal], build_pistol_barrel),
        ("Pistol_Grip", [polymer], build_pistol_grip),
        ("Magazine", [polymer, gunmetal], build_pistol_magazine),
        ("Iron_Sights", [gunmetal, chrome], build_pistol_sights),
        ("Trigger", [chrome], build_pistol_trigger),
    ]


def smg_recipes(gunmetal, chrome, polymer):
    return [
        ("Receiver", [gunmetal], build_smg_receiver),
        ("Handguard", [gunmetal], build_smg_handguard),
        ("Barrel_And_Muzzle", [chrome, gunmetal], build_smg_barrel),
        ("Pistol_Grip", [polymer, gunmetal], build_smg_grip),
        ("Stock", [polymer, gunmetal], build_smg_stock),
        ("Magazine", [polymer, gunmetal], build_smg_magazine),
        ("Bolt_Carrier", [chrome], build_smg_bolt),
        ("Iron_Sights", [gunmetal], build_smg_sights),
    ]


WEAPONS = [
    dict(id="ar15_carbine", name="AR-15 Patrol Carbine",
         recipes=ar_recipes, clips=AR_CLIPS, sockets=AR_SOCKETS,
         pivots=AR_PIVOTS, scale=1.00, focus=(0.0, -0.10, 0.030)),
    dict(id="service_pistol", name="P320 Service Pistol",
         recipes=pistol_recipes, clips=PISTOL_CLIPS, sockets=PISTOL_SOCKETS,
         pivots=PISTOL_PIVOTS, scale=0.62, focus=(0.0, -0.02, 0.020)),
    dict(id="compact_smg", name="KURZ-9 Compact SMG",
         recipes=smg_recipes, clips=SMG_CLIPS, sockets=SMG_SOCKETS,
         pivots=SMG_PIVOTS, scale=0.82, focus=(0.0, -0.08, 0.030)),
]


def main():
    for spec in WEAPONS:
        build_weapon(spec)
    print("Arsenal complete: %d weapons" % len(WEAPONS))


main()

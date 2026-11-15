"""Build the WARDEN operator (v2, realistic pass) for Dead Protocol (Godot 4.7).
v1 (fully procedural, fab549c) is kept as tools/build_warden_operator_v1.py ->
godot_characters/operator_warden_v1.glb.

  * body: the CC0 realistic male sculpt from Blender's "Human Base Meshes"
    bundle (tools/scans/_humanbase, git-ignored; see HBM_URL), scaled to
    1.79 m and swung into the rig's 39 deg A-pose. It is not exported: it is
    the cloth collider, the skin-weight source and the form for the
    balaclava and the gloves (the sculpt's own hands; finger joints are
    measured on them);
  * combat shirt + pants cut from the body and draped with a Blender cloth
    sim (pinned collar/hem/cuffs/boot tops, extra fabric at elbows, knees and
    boot blousing), decimated to the game mesh and baked high->low (normal,
    AO, colour) into the "Cloth" atlas;
  * materials use CC0 photo scans from Poly Haven (tools/scans/<asset>,
    git-ignored; credits in assets/textures/CREDITS_CC0.md) box-projected at
    real-world size, layered with camo, stitching, edge wear and grime;
  * layered gear: plate carrier with MOLLE rows, triple mag shingle, admin
    pouch, radio + antenna, belt rig with drop holster, knee pads, boots,
    helmet with rails, NVG shroud and headset;
  * no face: a closed knit balaclava plus the project's own
    assets/models/masks/mask_ballistic_visor.glb as a smoked ballistic
    visor ("Face_Mask", hidden when the player picks another mask);
  * the 53-bone Godot SkeletonProfileHumanoid ``Op_Armature`` (same names and
    hierarchy as tools/build_mw_operators.py), A-pose, -Y forward;
  * head pieces are separate meshes named head/helmet/face so the bodycam
    layer hides them in first person.

Usage (from the project folder):
    "D:\\blender.exe" -b --factory-startup -P tools/build_warden_operator.py
    options after "--":  --tex 2048  --samples 16  --no-bake  --previews
                         --geo-test (quick Workbench turnaround, no bake/export)
                         --cloth-frames 60  --base-level 1
"""
import math
import os
import sys

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Quaternion, Vector

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
OUT_GLB = os.path.join(REPO, "godot_characters", "operator_warden.glb")
TEX_DIR = os.path.join(os.environ.get("TEMP", "/tmp"), "warden_bake")
PREVIEW_DIR = os.path.join(REPO, "docs", "warden_previews")
SCAN_DIR = os.path.join(REPO, "tools", "scans")      # CC0 photo scans + base sculpt (git-ignored)

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def _arg(name, default):
    if name in ARGS:
        i = ARGS.index(name)
        return type(default)(ARGS[i + 1])
    return default


TEX = _arg("--tex", 2048)
SAMPLES = _arg("--samples", 16)
DO_BAKE = "--no-bake" not in ARGS
DO_PREVIEWS = "--previews" in ARGS
ONLY_PREVIEW = "--preview-only" in ARGS

# ----------------------------------------------------------------------------
# Skeleton (Blender world: -Y forward, +Z up, +X anatomical left)
# ----------------------------------------------------------------------------
HUMANOID_BONES = [
    "Root", "Hips", "Spine", "Chest", "UpperChest", "Neck", "Head",
    "LeftShoulder", "LeftUpperArm", "LeftLowerArm", "LeftHand",
    "LeftThumbMetacarpal", "LeftThumbProximal", "LeftThumbDistal",
    "LeftIndexProximal", "LeftIndexIntermediate", "LeftIndexDistal",
    "LeftMiddleProximal", "LeftMiddleIntermediate", "LeftMiddleDistal",
    "LeftRingProximal", "LeftRingIntermediate", "LeftRingDistal",
    "LeftLittleProximal", "LeftLittleIntermediate", "LeftLittleDistal",
    "RightShoulder", "RightUpperArm", "RightLowerArm", "RightHand",
    "RightThumbMetacarpal", "RightThumbProximal", "RightThumbDistal",
    "RightIndexProximal", "RightIndexIntermediate", "RightIndexDistal",
    "RightMiddleProximal", "RightMiddleIntermediate", "RightMiddleDistal",
    "RightRingProximal", "RightRingIntermediate", "RightRingDistal",
    "RightLittleProximal", "RightLittleIntermediate", "RightLittleDistal",
    "LeftUpperLeg", "LeftLowerLeg", "LeftFoot", "LeftToes",
    "RightUpperLeg", "RightLowerLeg", "RightFoot", "RightToes",
]

BONE_PARENTS = {"Root": None, "Hips": "Root", "Spine": "Hips", "Chest": "Spine",
                "UpperChest": "Chest", "Neck": "UpperChest", "Head": "Neck"}
for _s in ("Left", "Right"):
    BONE_PARENTS.update({
        f"{_s}Shoulder": "UpperChest", f"{_s}UpperArm": f"{_s}Shoulder",
        f"{_s}LowerArm": f"{_s}UpperArm", f"{_s}Hand": f"{_s}LowerArm",
        f"{_s}ThumbMetacarpal": f"{_s}Hand", f"{_s}ThumbProximal": f"{_s}ThumbMetacarpal",
        f"{_s}ThumbDistal": f"{_s}ThumbProximal",
        f"{_s}UpperLeg": "Hips", f"{_s}LowerLeg": f"{_s}UpperLeg",
        f"{_s}Foot": f"{_s}LowerLeg", f"{_s}Toes": f"{_s}Foot",
    })
    for _f in ("Index", "Middle", "Ring", "Little"):
        BONE_PARENTS.update({
            f"{_s}{_f}Proximal": f"{_s}Hand",
            f"{_s}{_f}Intermediate": f"{_s}{_f}Proximal",
            f"{_s}{_f}Distal": f"{_s}{_f}Intermediate",
        })

A_POSE_DEG = 39.0
_ca, _sa = math.cos(math.radians(A_POSE_DEG)), math.sin(math.radians(A_POSE_DEG))


def V(x, y, z):
    return Vector((x, y, z))


def joints():
    """Anatomical joint positions for the left side (+X); right is mirrored."""
    j = {
        "Root": V(0, 0.0, 0.0),
        "Hips": V(0, 0.01, 0.975),
        "Spine": V(0, 0.015, 1.075),
        "Chest": V(0, 0.01, 1.19),
        "UpperChest": V(0, 0.0, 1.31),
        "Neck": V(0, 0.005, 1.505),
        "Head": V(0, -0.005, 1.585),
        "HeadTop": V(0, -0.01, 1.795),
    }
    arm = V(_ca, 0.06, -_sa).normalized()      # slightly forward A-pose arm
    fore = V(_ca, -0.10, -_sa).normalized()    # elbows relaxed, hands forward
    sh = V(0.035, 0.01, 1.462)
    ua = V(0.188, 0.02, 1.452)
    el = ua + arm * 0.290
    wr = el + fore * 0.255
    j.update({
        "LeftShoulder": sh, "LeftUpperArm": ua, "LeftLowerArm": el,
        "LeftHand": wr,
        "LeftUpperLeg": V(0.095, 0.015, 0.925),
        "LeftLowerLeg": V(0.105, 0.005, 0.505),
        "LeftFoot": V(0.112, 0.035, 0.085),
        "LeftToes": V(0.118, -0.105, 0.025),
        "LeftToeTip": V(0.120, -0.185, 0.025),
    })
    # Hand frame: x along the hand, z = palm normal (palm faces the thigh/down)
    hx = fore
    hz = V(-0.35, 0.0, -0.94)
    hz = (hz - hx * hz.dot(hx)).normalized()
    hy = hz.cross(hx).normalized()             # points forward (-Y-ish)
    if hy.y > 0:
        hy = -hy
    j["_hand_frame"] = (hx, hy, hz)
    knuckle = wr + hx * 0.095
    fingers = {
        "Index": (0.026, 0.044, 0.026, 0.020),
        "Middle": (0.008, 0.048, 0.030, 0.022),
        "Ring": (-0.010, 0.045, 0.028, 0.020),
        "Little": (-0.027, 0.035, 0.021, 0.018),
    }
    for f, (off, l1, l2, l3) in fingers.items():
        base = knuckle + hy * off - hx * (0.006 if f in ("Ring", "Little") else 0.0)
        d = (hx + hz * 0.18).normalized()
        p1 = base
        p2 = p1 + d * l1
        d2 = (hx + hz * 0.45).normalized()
        p3 = p2 + d2 * l2
        d3 = (hx + hz * 0.75).normalized()
        p4 = p3 + d3 * l3
        j[f"Left{f}Proximal"] = p1
        j[f"Left{f}Intermediate"] = p2
        j[f"Left{f}Distal"] = p3
        j[f"Left{f}Tip"] = p4
    tb = wr + hx * 0.025 + hy * 0.022 + hz * 0.012
    td = (hx * 0.55 + hy * 0.70 + hz * 0.25).normalized()
    j["LeftThumbMetacarpal"] = tb
    j["LeftThumbProximal"] = tb + td * 0.042
    td2 = (hx * 0.85 + hy * 0.40 + hz * 0.35).normalized()
    j["LeftThumbDistal"] = j["LeftThumbProximal"] + td2 * 0.032
    j["LeftThumbTip"] = j["LeftThumbDistal"] + td2 * 0.027
    # mirror
    for k in list(j.keys()):
        if k.startswith("Left"):
            p = j[k]
            j["Right" + k[4:]] = V(-p.x, p.y, p.z)
    hx, hy, hz = j["_hand_frame"]
    m = lambda v: V(-v.x, v.y, v.z)
    j["_hand_frame_R"] = (m(hx), m(hy), m(hz))
    return j


J = joints()

BONE_TAILS = {
    "Root": lambda: J["Root"] + V(0, 0, 0.12),
    "Hips": lambda: J["Spine"], "Spine": lambda: J["Chest"],
    "Chest": lambda: J["UpperChest"], "UpperChest": lambda: J["Neck"],
    "Neck": lambda: J["Head"], "Head": lambda: J["HeadTop"],
}


def bone_tail(bn):
    if bn in BONE_TAILS:
        return BONE_TAILS[bn]()
    side = "Left" if bn.startswith("Left") else "Right"
    rest = bn[len(side):]
    chain = {
        "Shoulder": "UpperArm", "UpperArm": "LowerArm", "LowerArm": "Hand",
        "UpperLeg": "LowerLeg", "LowerLeg": "Foot", "Foot": "Toes", "Toes": "ToeTip",
        "ThumbMetacarpal": "ThumbProximal", "ThumbProximal": "ThumbDistal",
        "ThumbDistal": "ThumbTip",
    }
    for f in ("Index", "Middle", "Ring", "Little"):
        chain[f + "Proximal"] = f + "Intermediate"
        chain[f + "Intermediate"] = f + "Distal"
        chain[f + "Distal"] = f + "Tip"
    if rest == "Hand":
        return (J[side + "MiddleProximal"])
    return J[side + chain[rest]]


# ----------------------------------------------------------------------------
# Scene helpers
# ----------------------------------------------------------------------------
def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.unit_settings.system = "METRIC"
    return sc


def link(obj):
    bpy.context.scene.collection.objects.link(obj)
    return obj


def activate(obj, select_only=True):
    if select_only:
        for o in bpy.context.view_layer.objects:
            o.select_set(False)
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj


def apply_modifiers(obj):
    activate(obj)
    for m in list(obj.modifiers):
        bpy.ops.object.modifier_apply(modifier=m.name)


def mesh_from_bm(name, bm, smooth=True):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    if smooth:
        me.shade_smooth()
    return link(bpy.data.objects.new(name, me))


def skin_object(name, nodes, edges, subdiv=1, smooth_angle=None):
    """nodes: list of (Vector, (rx, ry)); edges: list of index pairs."""
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(p) for p, _ in nodes], edges, [])
    obj = link(bpy.data.objects.new(name, me))
    mod = obj.modifiers.new("Skin", "SKIN")
    mod.use_smooth_shade = True
    mod.branch_smoothing = 0.6
    sv = me.skin_vertices[0].data
    for i, (_, r) in enumerate(nodes):
        sv[i].radius = r
    roots = set()
    # one root per loose part
    parent = list(range(len(nodes)))

    def find(a):
        while parent[a] != a:
            parent[a] = parent[parent[a]]
            a = parent[a]
        return a
    for a, b in edges:
        parent[find(a)] = find(b)
    for i in range(len(nodes)):
        r = find(i)
        if r not in roots:
            roots.add(r)
            sv[i].use_root = True
    if subdiv:
        s = obj.modifiers.new("Sub", "SUBSURF")
        s.levels = subdiv
        s.render_levels = subdiv
    apply_modifiers(obj)
    obj.data.shade_smooth()
    return obj


def chain(nodes, edges, pts):
    """Append a polyline of (pos, radius) and return its node indices."""
    idx = []
    for p, r in pts:
        nodes.append((p, r))
        idx.append(len(nodes) - 1)
    for a, b in zip(idx[:-1], idx[1:]):
        edges.append((a, b))
    return idx


def lerp(a, b, t):
    return a + (b - a) * t


# ----------------------------------------------------------------------------
# Body: shirt + pants (one mesh, "Cloth" atlas)
# ----------------------------------------------------------------------------
def build_body():
    """Posed, scaled realistic sculpt (see load_base_human). Not exported: it
    is the cloth-sim collider, the skin-weight source and the balaclava form."""
    return load_base_human(BASE_LEVEL)


# ----------------------------------------------------------------------------
# Generic gear geometry
# ----------------------------------------------------------------------------
from mathutils.bvhtree import BVHTree  # noqa: E402

PARTS = {}          # group name -> list of objects (joined at the end)


def put(group, obj, mat):
    obj.data.materials.clear()
    obj.data.materials.append(get_mat(mat))
    PARTS.setdefault(group, []).append(obj)
    return obj


def get_mat(name):
    m = bpy.data.materials.get(name)
    if m is None:
        m = bpy.data.materials.new(name)
    return m


def rbox(name, center, size, rot=(0, 0, 0), bevel=0.004, segs=2, basis=None, subdiv=0):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co = V(v.co.x * size[0], v.co.y * size[1], v.co.z * size[2])
    obj = mesh_from_bm(name, bm, smooth=False)
    if bevel > 0:
        b = obj.modifiers.new("Bev", "BEVEL")
        b.width = min(bevel, min(size) * 0.45)
        b.segments = segs
        b.limit_method = "NONE"
        b.harden_normals = False
    if subdiv:
        s = obj.modifiers.new("Sub", "SUBSURF")
        s.levels = subdiv
    apply_modifiers(obj)
    obj.data.shade_smooth()
    m = basis if basis is not None else Matrix.Identity(3)
    if basis is None:
        from mathutils import Euler
        m = Euler(rot, "XYZ").to_matrix()
    obj.data.transform(Matrix.Translation(center) @ m.to_4x4())
    return obj


def cyl(name, p0, p1, r, segs=12, r1=None, cap=True, bevel=0.0):
    d = p1 - p0
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=cap, cap_tris=False, segments=segs,
                          radius1=r, radius2=r if r1 is None else r1, depth=d.length)
    obj = mesh_from_bm(name, bm, smooth=True)
    if bevel > 0:
        b = obj.modifiers.new("Bev", "BEVEL")
        b.width = bevel
        b.segments = 2
        b.limit_method = "ANGLE"
        apply_modifiers(obj)
    q = d.normalized().to_track_quat("Z", "Y")
    obj.data.transform(Matrix.Translation((p0 + p1) * 0.5) @ q.to_matrix().to_4x4())
    obj.data.shade_smooth()
    return obj


def grid_obj(name, pts, thick=0.0, closed_u=False, offset=1.0, smooth=True, bevel=0.0):
    """pts: 2D list [v][u] of Vectors -> quad surface, optional solidify."""
    nv, nu = len(pts), len(pts[0])
    bm = bmesh.new()
    vs = [[bm.verts.new(p) for p in row] for row in pts]
    ucount = nu if closed_u else nu - 1
    for j in range(nv - 1):
        for i in range(ucount):
            i2 = (i + 1) % nu
            bm.faces.new((vs[j][i], vs[j][i2], vs[j + 1][i2], vs[j + 1][i]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    obj = mesh_from_bm(name, bm, smooth=smooth)
    if thick > 0:
        so = obj.modifiers.new("Sol", "SOLIDIFY")
        so.thickness = thick
        so.offset = offset
        so.use_rim = True
        so.use_even_offset = True
    if bevel > 0:
        b = obj.modifiers.new("Bev", "BEVEL")
        b.width = bevel
        b.segments = 2
        b.limit_method = "ANGLE"
        b.angle_limit = math.radians(50)
    apply_modifiers(obj)
    obj.data.shade_smooth()
    return obj


class Wrap:
    """Ray-cast wrapper around a body mesh: point on the surface at (theta, z)
    measured around a vertical axis. theta=0 is the front (-Y), +pi/2 is the
    character's left (+X)."""

    def __init__(self, obj, cy=0.012):
        dg = bpy.context.evaluated_depsgraph_get()
        self.bvh = BVHTree.FromObject(obj, dg)
        self.cy = cy

    def dir(self, th):
        return V(math.sin(th), -math.cos(th), 0.0)

    def surf(self, th, z, off=0.0, cx=0.0, cy=None):
        o = V(cx, self.cy if cy is None else cy, z)
        d = self.dir(th)
        hit = self.bvh.ray_cast(o, d, 0.6)
        if hit[0] is None:
            return o + d * (0.12 + off)
        return hit[0] + d * off

    def radius(self, th, z, cx=0.0, cy=None):
        o = V(cx, self.cy if cy is None else cy, z)
        return (self.surf(th, z, 0.0, cx, cy) - o).length


def smooth_ring(vals, passes=2):
    v = list(vals)
    n = len(v)
    for _ in range(passes):
        v = [(v[(i - 1) % n] + 2 * v[i] + v[(i + 1) % n]) / 4 for i in range(n)]
    return v


def band(name, w, z0, z1, off, thick, th0=-math.pi, th1=math.pi, nu=48, nv=3,
         closed=True, cx=0.0, cy=None, smooth_passes=3, min_r=None, max_r=None):
    """A strap / band hugging the body between heights z0..z1."""
    rows = []
    for j in range(nv):
        z = lerp(z0, z1, j / (nv - 1))
        ths = [lerp(th0, th1, i / (nu if closed else nu - 1)) for i in range(nu)]
        rs = [w.radius(t, z, cx, cy) for t in ths]
        rs = smooth_ring(rs, smooth_passes) if closed else rs
        if min_r:
            rs = [max(r, min_r) for r in rs]
        if max_r:
            rs = [min(r, max_r) for r in rs]
        o = V(cx, w.cy if cy is None else cy, z)
        rows.append([o + w.dir(t) * (r + off) for t, r in zip(ths, rs)])
    return grid_obj(name, rows, thick=thick, closed_u=closed)


# ----------------------------------------------------------------------------
# Head: balaclava, ballistic glasses
# ----------------------------------------------------------------------------
HEAD_C = V(0.0, -0.050, 1.680)       # fitted to the scaled base sculpt's skull
HEAD_R = V(0.085, 0.113, 0.112)
EYE_Z = 1.676


def _g(x, s):
    return math.exp(-(x * x) / (2 * s * s))


def build_balaclava():
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=32, v_segments=20, radius=1.0)
    for v in bm.verts:
        x, y, z = v.co
        f = -y                                   # +f = face side
        sx = 1.0 - 0.18 * max(0.0, -z) ** 1.4    # jaw tapers
        sx *= 1.0 - 0.06 * max(0.0, f) * max(0.0, -z)
        px, py, pz = x * HEAD_R.x * sx, y * HEAD_R.y, z * HEAD_R.z
        if f > 0:                                # flatten the face plane a bit
            py = -min(-py, HEAD_R.y * (0.86 + 0.14 * (1 - abs(x))))
        if z < -0.3:                             # chin forward
            py -= 0.012 * f * min(1.0, (-z - 0.3) * 2)
        if f < 0 and z > -0.4:                   # fuller back of skull
            py += 0.008 * (-f)
        face = max(0.0, f) ** 3
        nose = 0.024 * _g(x, 0.13) * _g(z + 0.10, 0.17) * face
        brow = 0.010 * _g(z - 0.18, 0.08) * _g(x, 0.45) * face
        cheek = 0.008 * _g(abs(x) - 0.45, 0.15) * _g(z + 0.15, 0.12) * face
        eye = -0.009 * _g(abs(x) - 0.36, 0.13) * _g(z - 0.07, 0.08) * face
        mouth = -0.004 * _g(x, 0.25) * _g(z + 0.42, 0.06) * face
        py -= nose + brow + cheek + eye + mouth
        if z < -0.80:                            # below the jaw: neck tube
            t = min(1.0, (-z - 0.80) / 0.2)
            ang = math.atan2(y, x)
            px = lerp(px, 0.066 * math.cos(ang), t)
            py = lerp(py, 0.070 * math.sin(ang) + 0.012, t)
            pz = lerp(pz, -0.215, t)
        v.co = V(px, py, pz) + HEAD_C
    for v in bm.verts:                           # bunching rolls at the neck
        if v.co.z < HEAD_C.z - 0.13:
            d = V(v.co.x, v.co.y - 0.012, 0)
            if d.length > 1e-4:
                k = 0.003 * math.sin((v.co.z - 1.45) * 260) * (1 + 0.5 * math.sin(math.atan2(d.y, d.x) * 3))
                v.co += d.normalized() * k
    return mesh_from_bm("Head_Balaclava", bm)


def build_glasses():
    rows = []
    for j in range(4):
        z = EYE_Z + lerp(-0.020, 0.024, j / 3)
        row = []
        for i in range(21):
            u = lerp(-1.05, 1.05, i / 20)
            x = math.sin(u) * (HEAD_R.x + 0.011) * 1.05
            y = HEAD_C.y - math.cos(u) * (HEAD_R.y * 0.93 + 0.012) - 0.006
            y -= 0.004 * _g(u, 0.5)
            z2 = z - 0.010 * _g(u, 0.18) * (1 - j / 3)      # nose notch
            row.append(V(x, y, z2))
        rows.append(row)
    parts = [grid_obj("Face_Glasses", rows, thick=0.0025, offset=0.0)]
    for sx in (1, -1):
        parts.append(cyl("Face_Glasses_arm", V(sx * (HEAD_R.x + 0.006), HEAD_C.y - 0.045, EYE_Z + 0.012),
                         V(sx * (HEAD_R.x + 0.007), HEAD_C.y + 0.045, EYE_Z + 0.006), 0.0032, segs=6))
    return parts


# ----------------------------------------------------------------------------
# Helmet (high-cut shell, side rails, NVG shroud, counterweight) + headset
# ----------------------------------------------------------------------------
HELM_C = V(0.0, -0.046, 1.698)
HELM_R = V(0.114, 0.136, 0.126)


def helm_point(th, el, off=0.0):
    """th around (0 = front), el = elevation (0..pi/2) on the shell ellipsoid."""
    c = math.cos(el)
    return HELM_C + V(math.sin(th) * c * (HELM_R.x + off),
                      -math.cos(th) * c * (HELM_R.y + off),
                      math.sin(el) * (HELM_R.z + off))


def helm_cut(th):
    a = abs(math.atan2(math.sin(th), math.cos(th)))     # 0 front .. pi back
    zc = 0.050 - 0.028 * (a / math.pi) - 0.010 * _g(a - math.pi / 2, 0.42)
    zc += 0.022 * _g(a - 1.62, 0.30)                       # high cut over the ears
    return zc


def helm_el(th, extra=0.0):
    return math.asin(max(-0.9, min(0.99, helm_cut(th) / HELM_R.z))) + extra


def build_helmet():
    nu, nv = 56, 12
    rows = []
    for j in range(nv):
        row = []
        for i in range(nu):
            th = -math.pi + 2 * math.pi * i / nu
            el = lerp(helm_el(th), math.pi / 2 * 0.985, (j / (nv - 1)) ** 0.85)
            row.append(helm_point(th, el))
        rows.append(row)
    parts = [grid_obj("Helmet_Shell", rows, thick=0.011, closed_u=True, offset=1.0, bevel=0.003)]
    parts.append(rbox("Helmet_Top", HELM_C + V(0, 0, HELM_R.z + 0.006), (0.04, 0.04, 0.006), bevel=0.002))
    for sx in (1, -1):                            # side rails
        rows = []
        for j in range(2):
            row = []
            for i in range(12):
                th = sx * lerp(0.62, 2.35, i / 11)
                row.append(helm_point(th, helm_el(th, lerp(0.10, 0.36, j)), 0.0185))
            rows.append(row)
        parts.append(grid_obj("Helmet_Rail", rows, thick=0.009, offset=0.0, bevel=0.002))
        for k in range(5):
            th = sx * lerp(0.75, 2.2, k / 4)
            p = helm_point(th, helm_el(th, 0.23), 0.024)
            q = (p - HELM_C).normalized().to_track_quat("Z", "Y").to_matrix()
            parts.append(rbox("Helmet_RailBolt", p, (0.008, 0.008, 0.006), basis=q, bevel=0.002))
    p = helm_point(0.0, helm_el(0.0, 0.16), 0.012)          # NVG shroud + mount
    tilt = (math.radians(-20), 0, 0)
    parts.append(rbox("Helmet_Shroud", p, (0.060, 0.018, 0.045), rot=tilt, bevel=0.004))
    parts.append(rbox("Helmet_NVGMount", p + V(0, -0.022, 0.006), (0.032, 0.026, 0.030), rot=tilt, bevel=0.004))
    parts.append(cyl("Helmet_NVGKnob", p + V(-0.022, -0.024, 0.006), p + V(0.022, -0.024, 0.006), 0.007, segs=10))
    for th, el, sz in ((0.0, 1.38, (0.075, 0.10)), (0.0, 0.95, (0.07, 0.06)), (math.pi, 0.85, (0.08, 0.06))):
        pc = helm_point(th, el, 0.012)
        q = (pc - HELM_C).normalized().to_track_quat("Z", "Y").to_matrix()
        parts.append(rbox("Helmet_Velcro", pc, (sz[0], sz[1], 0.004), basis=q, bevel=0.002))
    pc = helm_point(math.pi, 0.38, 0.030)
    parts.append(rbox("Helmet_Counterweight", pc, (0.085, 0.034, 0.060),
                      rot=(math.radians(-18), 0, 0), bevel=0.008, subdiv=1))
    hs = []
    ear_z = HEAD_C.z - 0.010
    for sx in (1, -1):
        c = V(sx * (HEAD_R.x + 0.020), HEAD_C.y + 0.012, ear_z)
        hs.append(cyl("Headset_Cup", c - V(sx * 0.016, 0, 0), c + V(sx * 0.020, 0, 0), 0.043, segs=20, r1=0.038, bevel=0.004))
        hs.append(cyl("Headset_Cushion", c - V(sx * 0.024, 0, 0), c - V(sx * 0.012, 0, 0), 0.040, segs=20, bevel=0.003))
        hs.append(rbox("Headset_Arm", c + V(sx * 0.010, 0, 0.055), (0.012, 0.022, 0.060),
                       rot=(0, sx * math.radians(-12), 0), bevel=0.003))
        hs.append(rbox("Headset_Grille", c + V(sx * 0.021, 0, 0), (0.004, 0.040, 0.032), bevel=0.0015))
    c = V(HEAD_R.x + 0.03, HEAD_C.y - 0.02, ear_z - 0.01)
    pts = [c, c + V(-0.004, -0.045, -0.018), c + V(-0.025, -0.085, -0.035),
           V(0.032, HEAD_C.y - 0.152, HEAD_C.z - 0.064)]
    for a, b in zip(pts[:-1], pts[1:]):
        hs.append(cyl("Headset_Boom", a, b, 0.004, segs=8))
    hs.append(cyl("Headset_Mic", pts[-1] + V(0.010, 0, 0), pts[-1] - V(0.018, 0, 0), 0.010, segs=12, bevel=0.003))
    return parts, hs


# ----------------------------------------------------------------------------
# Gloves and boots
# ----------------------------------------------------------------------------
def build_gloves():
    out = []
    for s, frame_key in (("Left", "_hand_frame"), ("Right", "_hand_frame_R")):
        hx, hy, hz = J[frame_key]
        wr = J[s + "Hand"]
        basis = Matrix((hx, hy, hz)).transposed()
        palm = rbox("Glove_Palm", wr + hx * 0.050 - hz * 0.002, (0.098, 0.084, 0.030),
                    basis=basis, bevel=0.012, segs=2, subdiv=1)
        nodes, edges = [], []
        radii = {"Index": 0.0105, "Middle": 0.0108, "Ring": 0.0102, "Little": 0.0090}
        for f, r in radii.items():
            chain(nodes, edges, [(J[f"{s}{f}Proximal"] - hx * 0.012, (r, r)),
                                 (J[f"{s}{f}Intermediate"], (r * 0.97, r * 0.95)),
                                 (J[f"{s}{f}Distal"], (r * 0.92, r * 0.90)),
                                 (J[f"{s}{f}Tip"] - (J[f"{s}{f}Tip"] - J[f"{s}{f}Distal"]).normalized() * 0.006,
                                  (r * 0.82, r * 0.80))])
        chain(nodes, edges, [(J[s + "ThumbMetacarpal"], (0.016, 0.014)),
                             (J[s + "ThumbProximal"], (0.0125, 0.012)),
                             (J[s + "ThumbDistal"], (0.0115, 0.011)),
                             (J[s + "ThumbTip"] - (J[s + "ThumbTip"] - J[s + "ThumbDistal"]).normalized() * 0.007,
                              (0.0098, 0.0095))])
        fingers = skin_object("Glove_Fingers", nodes, edges, subdiv=1)
        cuff = cyl("Glove_Cuff", wr - hx * 0.055, wr + hx * 0.020, 0.043, segs=16, r1=0.040, bevel=0.003)
        knuckle = rbox("Glove_Knuckle", wr + hx * 0.088 - hz * 0.019, (0.026, 0.074, 0.010),
                       basis=basis, bevel=0.004, subdiv=1)
        strap = rbox("Glove_Strap", wr + hx * 0.004 - hz * 0.026, (0.024, 0.060, 0.006),
                     basis=basis, bevel=0.002)
        out.append((s, [palm, fingers, cuff, knuckle, strap]))
    return out


def build_boots():
    out = []
    for sx in (1, -1):
        x0 = 0.112 * sx
        parts = [cyl("Boot_Shaft", V(x0, 0.028, 0.07), V(x0, 0.030, 0.240), 0.056, r1=0.052, segs=20),
                 rbox("Boot_Foot", V(x0 + 0.006 * sx, -0.050, 0.066), (0.100, 0.255, 0.078), bevel=0.034, subdiv=2),
                 rbox("Boot_Heel", V(x0, 0.050, 0.070), (0.086, 0.075, 0.100), bevel=0.034, subdiv=2)]
        join(parts)
        up = parts[0]
        r = up.modifiers.new("Rem", "REMESH")
        r.mode = "VOXEL"
        r.voxel_size = 0.0055
        apply_modifiers(up)
        for v in up.data.vertices:              # taper the toe box, sit on the sole
            if v.co.y < -0.06:
                k = min(1.0, (-0.06 - v.co.y) / 0.14)
                v.co.z = 0.032 + (v.co.z - 0.032) * (1 - 0.42 * k)
                v.co.x = x0 + sx * 0.008 * k + (v.co.x - x0 - sx * 0.008 * k) * (1 - 0.18 * k * k)
            v.co.z = max(v.co.z, 0.032 + max(0.0, -0.13 - v.co.y) * 0.18)
            f = max(0.0, 1.0 - (v.co.z - 0.032) / 0.035)
            v.co.x = x0 + (v.co.x - x0) * (1 + 0.16 * f)
            v.co.y = -0.05 + (v.co.y + 0.05) * (1 + 0.06 * f)
        d = up.modifiers.new("Dec", "DECIMATE")
        d.ratio = 0.9
        apply_modifiers(up)
        target = 1300
        tri = sum(len(p.vertices) - 2 for p in up.data.polygons)
        d = up.modifiers.new("Dec", "DECIMATE")
        d.ratio = min(1.0, target / max(tri, 1))
        sm = up.modifiers.new("Smo", "SMOOTH")
        sm.factor = 0.5
        sm.iterations = 3
        apply_modifiers(up)
        up.data.shade_smooth()
        up.name = "Boot_Upper"
        # sole: outline grid, solidified
        rows = []
        for j in range(16):
            t = j / 15
            y = lerp(0.080, -0.186, t)
            hw = 0.034 + 0.009 * _g(t - 0.66, 0.18) - 0.004 * _g(t - 0.38, 0.1)
            hw *= 1.0 - 0.55 * max(0.0, t - 0.88) / 0.12 * max(0.0, t - 0.88) / 0.12
            hw *= 1.0 - 0.25 * max(0.0, 0.08 - t) / 0.08
            cx = x0 + sx * 0.010 * t
            rows.append([V(cx + hw * lerp(-1, 1, i / 6), y, 0.008 + max(0.0, t - 0.82) * 0.12) for i in range(7)])
        sole = grid_obj("Boot_Sole", rows, thick=0.026, offset=1.0, bevel=0.004)
        lugs = []
        for j in range(10):
            for i in (-1, 1):
                t = (j + 0.5) / 10
                y = lerp(0.085, -0.17, t)
                if 0.33 < t < 0.45:
                    continue
                hw = 0.020 + 0.006 * _g(t - 0.68, 0.18)
                lugs.append(rbox("Boot_Lug", V(x0 + sx * 0.010 * t + i * hw, y, 0.004 + max(0.0, t - 0.82) * 0.12),
                                 (0.030, 0.014, 0.009), rot=(0, 0, i * math.radians(28)), bevel=0.0))
        join(lugs)
        # speed-lace hooks
        hooks = []
        for k in range(4):
            z = 0.13 + k * 0.03
            for i in (-1, 1):
                hooks.append(rbox("Boot_Hook", V(x0 + i * 0.022, -0.026, z), (0.008, 0.010, 0.008), bevel=0.002))
        join(hooks)
        out.append((sx, [up, sole, lugs[0], hooks[0]]))
    return out


def join(objs):
    if len(objs) < 2:
        return objs[0]
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.join()
    return objs[0]


# ----------------------------------------------------------------------------
# Plate carrier, belt rig, holster, knee pads, uniform details
# ----------------------------------------------------------------------------
CARRIER_OFF = 0.014
PLATE_T = 0.024


def tangent_basis(w, th, z, cx=0.0, cy=None):
    """Local frame on the body surface: x = around (tangent), y = outward, z = up."""
    n = w.dir(th)
    t = V(math.cos(th), math.sin(th), 0.0)
    return Matrix((t, n, V(0, 0, 1))).transposed()


def on_body(name, w, th, z, off, size, cx=0.0, cy=None, bevel=0.004, subdiv=0, tilt=0.0):
    p = w.surf(th, z, off + size[1] * 0.5, cx, cy)
    b = tangent_basis(w, th, z)
    if tilt:
        from mathutils import Euler
        b = b @ Euler((tilt, 0, 0), "XYZ").to_matrix()
    return rbox(name, p, size, basis=b, bevel=bevel, subdiv=subdiv)


def build_carrier(w):
    G = []
    A = []                                    # webbing/cordura (Armor)
    # plates (front sits lower on the belly, back higher)
    front = band("Carrier_Front", w, 1.095, 1.430, CARRIER_OFF, PLATE_T, -0.66, 0.66, nu=18, nv=7,
                 closed=False)
    back = band("Carrier_Back", w, 1.110, 1.450, CARRIER_OFF, PLATE_T, math.pi - 0.66, math.pi + 0.66,
                nu=18, nv=7, closed=False)
    flatten(front, -1)
    flatten(back, 1)
    A += [front, back]
    # cummerbunds
    for sx in (1, -1):
        A.append(band("Carrier_Cummerbund", w, 1.075, 1.245, 0.008, 0.012,
                      sx * 0.58, sx * (math.pi - 0.58), nu=16, nv=4, closed=False))
        for r in range(3):                     # MOLLE rows on the cummerbund
            z0 = 1.090 + r * 0.050
            A.append(band("Carrier_Molle", w, z0, z0 + 0.025, 0.020, 0.003,
                          sx * 0.75, sx * (math.pi - 0.75), nu=12, nv=2, closed=False))
    # MOLLE on the back plate
    for r in range(5):
        z0 = 1.140 + r * 0.050
        A.append(band("Carrier_Molle", w, z0, z0 + 0.025, CARRIER_OFF + PLATE_T + 0.0005, 0.003,
                      math.pi - 0.55, math.pi + 0.55, nu=12, nv=2, closed=False))
    # shoulder straps
    for sx in (1, -1):
        rows = []
        for xo in (-0.034, 0.034):
            row = []
            for k in range(11):
                a = lerp(0.0, math.pi, k / 10)
                d = V(0, -math.cos(a), math.sin(a))
                o = V(sx * 0.105 + xo, 0.010, 1.34)
                hit = w.bvh.ray_cast(o, d, 0.5)
                p = hit[0] if hit[0] is not None else o + d * 0.15
                p = p + d * (0.010 + 0.006 * math.sin(a))
                row.append(p)
            rows.append(row)
        A.append(grid_obj("Carrier_Strap", rows, thick=0.010, offset=1.0, bevel=0.002))
    # triple mag shingle on the front
    for i, x in enumerate((-0.082, 0.0, 0.082)):
        th = x / 0.175
        A.append(on_body("Pouch_Mag", w, th, 1.165, CARRIER_OFF + PLATE_T, (0.072, 0.034, 0.120),
                         bevel=0.006, subdiv=1))
        G.append(on_body("Mag_Body", w, th, 1.248, CARRIER_OFF + PLATE_T + 0.004, (0.062, 0.022, 0.050),
                         bevel=0.003, tilt=math.radians(-6)))
        A.append(on_body("Pouch_Bungee", w, th, 1.262, CARRIER_OFF + PLATE_T + 0.018, (0.012, 0.006, 0.030),
                         bevel=0.002))
    # admin pouch with a blank velcro ID panel
    A.append(on_body("Pouch_Admin", w, 0.0, 1.320, CARRIER_OFF + PLATE_T, (0.185, 0.024, 0.090),
                     bevel=0.008, subdiv=1))
    A.append(on_body("Carrier_Velcro", w, 0.0, 1.330, CARRIER_OFF + PLATE_T + 0.022, (0.110, 0.004, 0.055),
                     bevel=0.002))
    # radio on the left cummerbund + antenna, PTT on the chest
    G.append(on_body("Radio_Body", w, 1.42, 1.170, 0.024, (0.060, 0.038, 0.125), bevel=0.006))
    A.append(on_body("Pouch_Radio", w, 1.42, 1.150, 0.020, (0.068, 0.034, 0.105), bevel=0.006, subdiv=1))
    rtop = w.surf(1.42, 1.235, 0.045)
    G.append(cyl("Radio_Antenna", rtop + V(0.006, 0.0, 0.0), rtop + V(0.025, 0.06, 0.22), 0.0045, r1=0.003, segs=8))
    G.append(cyl("Radio_Knob", rtop + V(-0.012, 0, 0), rtop + V(-0.012, 0, 0.018), 0.0085, segs=10, bevel=0.002))
    G.append(on_body("Radio_PTT", w, -0.38, 1.375, CARRIER_OFF + PLATE_T, (0.040, 0.020, 0.050), bevel=0.006))
    # tourniquet on the right strap, drag handle, back zip panel
    A.append(on_body("Pouch_TQ", w, -0.48, 1.330, CARRIER_OFF + PLATE_T, (0.045, 0.040, 0.095), bevel=0.012, subdiv=1))
    A.append(on_body("Carrier_ZipPanel", w, math.pi, 1.250, CARRIER_OFF + PLATE_T + 0.004, (0.240, 0.030, 0.240),
                     bevel=0.012, subdiv=1))
    A.append(on_body("Carrier_Handle", w, math.pi, 1.410, CARRIER_OFF + PLATE_T, (0.090, 0.022, 0.025), bevel=0.008))
    return A, G


def flatten(obj, side, k=0.75):
    """Pull a plate toward a gentle single-curve arc (rigid plate look)."""
    ys = [v.co.y for v in obj.data.vertices]
    ref = min(ys) if side < 0 else max(ys)
    for v in obj.data.vertices:
        arc = ref - side * 2.2 * v.co.x * v.co.x
        if side < 0:
            target = arc + (v.co.y - ref) * 0.25
        else:
            target = arc + (v.co.y - ref) * 0.25
        if abs(v.co.x) < 0.17:
            v.co.y = lerp(v.co.y, target, k * (1 - (abs(v.co.x) / 0.17) ** 4))


def build_belt_rig(w):
    A, G = [], []
    A.append(band("Belt", w, 0.935, 0.992, 0.012, 0.014, nu=48, nv=3))
    for r in range(1):
        A.append(band("Belt_Molle", w, 0.950, 0.975, 0.0265, 0.003, 0.45, math.pi - 0.3, nu=14, nv=2, closed=False))
        A.append(band("Belt_Molle", w, 0.950, 0.975, 0.0265, 0.003, -math.pi + 0.3, -0.45, nu=14, nv=2, closed=False))
    G.append(on_body("Belt_Buckle", w, 0.0, 0.963, 0.026, (0.070, 0.012, 0.046), bevel=0.004))
    A.append(on_body("Pouch_Pistol", w, 0.62, 0.930, 0.030, (0.050, 0.030, 0.095), bevel=0.006, subdiv=1))
    A.append(on_body("Pouch_Pistol", w, 0.86, 0.930, 0.030, (0.050, 0.030, 0.095), bevel=0.006, subdiv=1))
    A.append(on_body("Pouch_Dump", w, 2.25, 0.925, 0.030, (0.120, 0.060, 0.150), bevel=0.020, subdiv=2))
    A.append(on_body("Pouch_IFAK", w, math.pi, 0.950, 0.030, (0.150, 0.065, 0.100), bevel=0.016, subdiv=1))
    # drop-leg holster on the right thigh
    lx, ly = -0.112, 0.010
    A.append(rbox("Holster_Hanger", w.surf(-math.pi / 2, 0.90, 0.016), (0.010, 0.040, 0.090), bevel=0.003))
    A.append(band("Holster_Platform", w, 0.660, 0.840, 0.006, 0.008, -1.95, -1.15, nu=8, nv=4, closed=False,
                  cx=lx, cy=ly))
    for z in (0.700, 0.790):
        A.append(band("Holster_ThighStrap", w, z, z + 0.028, 0.003, 0.004, nu=24, nv=2, cx=lx, cy=ly))
    hp = w.surf(-math.pi / 2, 0.735, 0.044, lx, ly)
    G.append(rbox("Holster_Shell", hp + V(0, -0.006, 0), (0.042, 0.072, 0.175),
                  rot=(math.radians(-8), 0, 0), bevel=0.010, subdiv=1))
    G.append(rbox("Pistol_Grip", hp + V(0, 0.010, 0.120), (0.030, 0.048, 0.080),
                  rot=(math.radians(14), 0, 0), bevel=0.006, subdiv=1))
    G.append(rbox("Pistol_Slide", hp + V(0, -0.014, 0.090), (0.026, 0.060, 0.022),
                  rot=(math.radians(-8), 0, 0), bevel=0.003))
    # knee pads
    for sx in (1, -1):
        kx, ky = J["LeftLowerLeg"].x * sx, J["LeftLowerLeg"].y
        A.append(band("KneePad_Shell", w, 0.455, 0.575, 0.010, 0.020, -0.95, 0.95, nu=12, nv=6, closed=False,
                      cx=kx, cy=ky))
        for z in (0.475, 0.545):
            A.append(band("KneePad_Strap", w, z, z + 0.022, 0.002, 0.004, nu=24, nv=2, cx=kx, cy=ky))
    return A, G


def build_uniform_details(w):
    C = []
    C.append(band("Shirt_Collar", w, 1.470, 1.540, 0.005, 0.009, nu=28, nv=3, max_r=0.085))
    for sx in (1, -1):
        s = "Left" if sx > 0 else "Right"
        ua, el = J[s + "UpperArm"], J[s + "LowerArm"]
        ax = (el - ua).normalized()
        outv = V(sx, 0, 0)
        outv = (outv - ax * outv.dot(ax)).normalized()
        b = Matrix((ax.cross(outv), outv, ax)).transposed()
        # sleeve pocket with a blank velcro field (no faction patch)
        c = ua + ax * 0.10 + outv * 0.064
        C.append(rbox("Sleeve_Pocket", c, (0.085, 0.016, 0.110), basis=b, bevel=0.008, subdiv=1))
        C.append(rbox("Sleeve_Flap", c + ax * 0.045 + outv * 0.010, (0.088, 0.010, 0.032), basis=b, bevel=0.004))
        # elbow pad (integrated combat-shirt style)
        bk = V(0, 1, 0)
        bk = (bk - ax * bk.dot(ax)).normalized()
        b2 = Matrix((ax.cross(bk), bk, ax)).transposed()
        C.append(rbox("Sleeve_ElbowPad", el + bk * 0.044, (0.070, 0.016, 0.085), basis=b2, bevel=0.010, subdiv=1))
    # cargo pocket on the left thigh, pants side pocket on the right
    C.append(rbox("Pants_Cargo", w.surf(math.pi / 2, 0.705, 0.018, 0.106, 0.008), (0.024, 0.140, 0.165),
                  bevel=0.010, subdiv=1))
    C.append(rbox("Pants_CargoFlap", w.surf(math.pi / 2, 0.785, 0.030, 0.106, 0.008), (0.012, 0.148, 0.045),
                  bevel=0.005))
    return C


# ----------------------------------------------------------------------------
# Cloth folds on the body (geometry) + limb coordinates for the shaders
# ----------------------------------------------------------------------------
LIMBS = []
for _s in ("Left", "Right"):
    LIMBS += [(_s + "UpperArm", _s + "LowerArm"), (_s + "LowerArm", _s + "Hand"),
              (_s + "UpperLeg", _s + "LowerLeg"), (_s + "LowerLeg", _s + "Foot")]


def seg_closest(p, a, b):
    ab = b - a
    t = max(0.0, min(1.0, (p - a).dot(ab) / ab.length_squared))
    return t, (a + ab * t - p).length


def add_folds(body):
    me = body.data
    me.update()
    lt = me.attributes.new("limb_t", "FLOAT", "POINT")
    la = me.attributes.new("limb_k", "FLOAT", "POINT")
    for v in me.vertices:
        p = v.co.copy()
        best = None
        for a, b in LIMBS:
            pa, pb = J[a], J[b]
            t, d = seg_closest(p, pa, pb)
            if best is None or d < best[1]:
                best = (t, d, a, pa, pb)
        t, d, a, pa, pb = best
        if d > 0.12 or (p.z > 1.0 and abs(p.x) < 0.17) or (p.z > 0.86 and p.z < 1.0 and abs(p.x) < 0.07):
            lt.data[v.index].value = 0.0
            la.data[v.index].value = 0.0
            continue
        ax = (pb - pa)
        along = (p - pa).dot(ax.normalized())          # metres along the bone
        perp = p - (pa + ax * t)
        side = ax.normalized().cross(V(0, 0, 1))
        ang = math.atan2(perp.dot(side), perp.dot(V(0, 0, 1)) if "Arm" in a else perp.dot(V(0, -1, 0)))
        is_lower = "Lower" in a
        # fold strength: near elbows/knees and at the boot blousing
        if "Arm" in a:
            joint = _g(t - (0.0 if is_lower else 1.0), 0.28)
            wrist = _g(t - 1.0, 0.12) if is_lower else 0.0
            amp = 0.0038 * joint + 0.0025 * wrist
        else:
            joint = _g(t - (0.0 if is_lower else 1.0), 0.25)
            boot = _g(t - 0.72, 0.09) if is_lower else 0.0
            crotch = _g(t, 0.12) * 0.6 if not is_lower else 0.0
            amp = 0.0035 * joint + 0.0050 * boot + 0.0025 * crotch
        phase = ang * 1.3 + math.sin(ang * 2.0 + t * 7) * 0.8
        disp = amp * math.sin(along * 95.0 + phase) * (0.65 + 0.35 * math.sin(ang * 3 + along * 20))
        v.co = p + v.normal * disp
        lt.data[v.index].value = along
        la.data[v.index].value = min(1.0, amp / 0.004)


# ----------------------------------------------------------------------------
# Cloth simulation (real drape / compression folds)
# ----------------------------------------------------------------------------
def vgroup(obj, name, fn):
    g = obj.vertex_groups.get(name) or obj.vertex_groups.new(name=name)
    for v in obj.data.vertices:
        w = fn(v.co)
        if w > 0.0:
            g.add([v.index], min(1.0, w), "REPLACE")
    return g


def cloth_settle(garments, collider, frames=40, quality=7):
    """Drop every garment onto the collider body under gravity. Each entry is
    (obj, pin_fn, grow_fn, params): pin_fn weights stay put (seams held by the
    belt, collar, cuffs, boots), grow_fn weights get extra fabric (negative
    shrink) so it buckles against the body into compression folds."""
    sc = bpy.context.scene
    cm = collider.modifiers.new("Collision", "COLLISION")
    collider.collision.thickness_outer = 0.0035
    collider.collision.cloth_friction = 8.0
    collider.collision.damping = 0.6
    for obj, pin_fn, grow_fn, prm in garments:
        vgroup(obj, "pin", pin_fn)
        vgroup(obj, "grow", grow_fn)
        m = obj.modifiers.new("Cloth", "CLOTH")
        s = m.settings
        s.quality = quality
        m.collision_settings.collision_quality = 5
        s.mass = prm.get("mass", 0.35)
        s.air_damping = 1.0
        s.tension_stiffness = s.compression_stiffness = prm.get("stiff", 25.0)
        s.shear_stiffness = prm.get("shear", 12.0)
        s.bending_stiffness = prm.get("bend", 0.9)
        s.tension_damping = s.compression_damping = 5.0
        s.vertex_group_mass = "pin"
        s.pin_stiffness = 1.0
        s.shrink_min = 0.0
        s.shrink_max = -prm.get("grow", 0.12)
        s.vertex_group_shrink = "grow"
        c = m.collision_settings
        c.use_collision = True
        c.distance_min = 0.003
        c.collision_quality = 4
        c.use_self_collision = prm.get("self", False)
        c.self_distance_min = 0.002
        m.point_cache.frame_start = 1
        m.point_cache.frame_end = frames
    sc.frame_start, sc.frame_end = 1, frames
    for f in range(1, frames + 1):
        sc.frame_set(f)
        if f % 10 == 0:
            print(f"  cloth frame {f}/{frames}")
    for obj, *_ in garments:
        dg = bpy.context.evaluated_depsgraph_get()
        me = bpy.data.meshes.new_from_object(obj.evaluated_get(dg))
        old = obj.data
        obj.modifiers.clear()
        obj.data = me
        bpy.data.meshes.remove(old)
    collider.modifiers.remove(cm)
    sc.frame_set(1)


# ----------------------------------------------------------------------------
# Realistic base body (Blender "Human Base Meshes" bundle, CC0) + garments
# ----------------------------------------------------------------------------
HBM_BLEND = os.path.join(SCAN_DIR, "_humanbase", "human-base-meshes-bundle-v1.4.1", "human_base_meshes_bundle.blend")
HBM_URL = "https://download.blender.org/demo/asset-bundles/human-base-meshes/human-base-meshes-bundle-v1.4.1.zip"
BASE_SCALE = 1.064                         # 1.684 m sculpt -> head top on our HeadTop
BASE_SHOULDER = V(0.182, 0.010, 1.330)     # measured on the sculpt (its own units)
BASE_WRIST = V(0.378, -0.068, 0.872)
BASE_LEVEL = _arg("--base-level", 1)
UNIFORM_TRIS = (8500, 6500)
GLOVE_TRIS = 1800
BOOT_TRIS = 2600                # game-mesh budget for shirt, pants       # multires level of the sculpt used for the body
CLOTH_FRAMES = _arg("--cloth-frames", 60)
CLOTH_SUBDIV = _arg("--cloth-subdiv", 0)   # >0 = finer but noisier folds


def smooth01(x):
    x = max(0.0, min(1.0, x))
    return x * x * (3 - 2 * x)


def load_base_human(level):
    """Realistic male sculpt, multires applied at `level`, scaled to our height
    and with both arms swung up into the rig's A-pose (linear blend around the
    shoulder, so the deltoid/armpit stretch smoothly)."""
    if not os.path.exists(HBM_BLEND):
        raise SystemExit(f"Missing {HBM_BLEND}\nDownload and unzip {HBM_URL} into tools/scans/_humanbase/")
    with bpy.data.libraries.load(HBM_BLEND, link=False) as (src, dst):
        dst.objects = ["GEO-body_male_realistic"]
    o = link(dst.objects[0])
    o.name = "Base_Body"
    o.parent = None
    o.matrix_world = Matrix.Identity(4)
    for m in list(o.modifiers):
        if m.type == "MULTIRES" and level > 0:
            m.levels = level
            activate(o)
            bpy.ops.object.modifier_apply(modifier=m.name)
        else:
            o.modifiers.remove(m)
    o.data.materials.clear()
    s = BASE_SCALE
    for v in o.data.vertices:
        v.co = v.co * s
    for sx in (1, -1):
        side = "Left" if sx > 0 else "Right"
        S0 = V(BASE_SHOULDER.x * sx, BASE_SHOULDER.y, BASE_SHOULDER.z) * s
        W0 = V(BASE_WRIST.x * sx, BASE_WRIST.y, BASE_WRIST.z) * s
        S1, W1 = J[side + "UpperArm"], J[side + "Hand"]
        d0, d1 = (W0 - S0), (W1 - S1)
        rot = d0.normalized().rotation_difference(d1.normalized())
        stretch = d1.length / d0.length
        a0 = d0.normalized()
        for v in o.data.vertices:
            p = v.co.copy()
            if p.x * sx < 0.09:
                continue
            q = p - S0
            along = q.dot(a0)
            radial = (q - a0 * along).length
            w = smooth01((along + 0.02) / 0.09) * smooth01((0.12 - radial) / 0.05)
            if along > 0.22 and p.x * sx > 0.235 and p.z > 0.65:     # whole forearm + hand (thumb!), not the feet
                w = 1.0
            if w <= 0.0:
                continue
            k = (stretch - 1.0) * smooth01(along / d0.length)
            target = S1 + rot @ (q + a0 * along * k)
            v.co = p.lerp(target, w)
    o.data.update()
    return o


def region_copy(src, name, keep):
    """Copy of `src` keeping only the faces whose every vertex passes keep(p)."""
    bm = bmesh.new()
    bm.from_mesh(src.data)
    kill = [f for f in bm.faces if not all(keep(v.co) for v in f.verts)]
    bmesh.ops.delete(bm, geom=kill, context="FACES")
    loose = [v for v in bm.verts if not v.link_faces]
    bmesh.ops.delete(bm, geom=loose, context="VERTS")
    return mesh_from_bm(name, bm)


def arm_coord(p, side):
    """(t along shoulder->wrist 0..1, distance from that segment)."""
    return seg_closest(p, J[side + "UpperArm"], J[side + "Hand"])


def leg_t(p):
    return (J["LeftUpperLeg"].z - p.z) / (J["LeftUpperLeg"].z - J["LeftFoot"].z)


def is_arm(p):
    t, d = arm_coord(p, "Left" if p.x > 0 else "Right")
    return abs(p.x) > 0.17 and d < 0.10 and t > 0.05


def wrist_cut(p):
    """Hand + wrist (the gloves cover them)."""
    t, d = arm_coord(p, "Left" if p.x > 0 else "Right")
    return abs(p.x) > 0.30 and t > 0.93


def offset_shell(obj, off_fn):
    me = obj.data
    me.update()
    for v in me.vertices:
        v.co = v.co + v.normal * off_fn(v.co)
    me.update()


SHIRT_HEM, PANTS_TOP, BOOT_TOP, COLLAR_Z = 0.935, 1.035, 0.175, 1.505


def build_garments(base):
    """Combat shirt + pants cut from the posed body, pushed out to their ease
    and dropped on the body with a cloth sim (real drape + compression folds).
    Returns (shirt_hi, pants_hi) - the high-res simulated shells."""
    shirt = region_copy(base, "Shirt_Hi", lambda p: SHIRT_HEM < p.z < COLLAR_Z + 0.02 and not wrist_cut(p))
    pants = region_copy(base, "Pants_Hi", lambda p: BOOT_TOP - 0.035 < p.z < PANTS_TOP and not is_arm(p)
                        and not (p.z > 0.80 and abs(p.x) > 0.20))

    for o in (shirt, pants) if CLOTH_SUBDIV > 0 else ():             # denser cloth = finer folds
        sm = o.modifiers.new("Sub", "SUBSURF")
        sm.levels = CLOTH_SUBDIV
        sm.subdivision_type = "SIMPLE"
        apply_modifiers(o)

    def shirt_off(p):
        if is_arm(p):
            return 0.016
        return 0.011 + 0.006 * smooth01((1.10 - p.z) / 0.12)      # looser over the belly
    offset_shell(shirt, shirt_off)
    offset_shell(pants, lambda p: 0.011 + 0.008 * smooth01((0.62 - p.z) / 0.25)
                 - 0.008 * smooth01((0.26 - p.z) / 0.06))                 # tucked into the boot shaft

    def shirt_pin(p):
        if p.z > COLLAR_Z - 0.035 and not is_arm(p):
            return 1.0
        if p.z < SHIRT_HEM + 0.035:
            return 1.0                                               # tucked under the belt
        if is_arm(p):
            t, _ = arm_coord(p, "Left" if p.x > 0 else "Right")
            return smooth01((t - 0.86) / 0.05)                       # elastic cuffs
        return 0.0

    def shirt_grow(p):
        if is_arm(p):
            t, _ = arm_coord(p, "Left" if p.x > 0 else "Right")
            return 0.35 + 0.65 * max(math.exp(-((t - 0.53) / 0.12) ** 2), smooth01((t - 0.62) / 0.2))
        return 0.55 * smooth01((1.15 - p.z) / 0.15)                  # blousing over the belt

    def pants_pin(p):
        if p.z > PANTS_TOP - 0.05:
            return 1.0
        if p.z < BOOT_TOP + 0.02:
            return 1.0                                               # tucked into the boots
        return 0.0

    def pants_grow(p):
        t = leg_t(p)
        knee = math.exp(-((t - 0.50) / 0.10) ** 2)
        blouse = 0.45 * smooth01((t - 0.70) / 0.10) * smooth01((0.30 - p.z) / 0.04 + 1.0) * smooth01((p.z - BOOT_SHAFT_Z) / 0.03)
        crotch = 0.5 * math.exp(-((p.z - 0.86) / 0.06) ** 2)
        return min(1.0, 0.25 + 0.75 * max(knee, blouse) + crotch)

    collider = base.copy()
    collider.data = base.data.copy()
    link(collider)
    collider.name = "Cloth_Collider"
    offset_shell(collider, lambda p: -0.002)
    cloth_settle([(shirt, shirt_pin, shirt_grow, dict(grow=0.08, bend=8.0, stiff=40.0, mass=0.3)),
                  (pants, pants_pin, pants_grow, dict(grow=0.07, bend=12.0, stiff=45.0, mass=0.4))],
                 collider, frames=CLOTH_FRAMES)
    bpy.data.objects.remove(collider)
    for o in (shirt, pants):
        o.vertex_groups.clear()
        floor_z = (SHIRT_HEM - 0.06) if o is shirt else (BOOT_TOP - 0.07)
        bm = bmesh.new()                                             # anything that slid off the body
        bm.from_mesh(o.data)
        near = BVHTree.FromObject(base, bpy.context.evaluated_depsgraph_get())
        bmesh.ops.delete(bm, geom=[v for v in bm.verts if v.co.z < floor_z
                                   or near.find_nearest(v.co)[3] > 0.06], context="VERTS")
        bm.to_mesh(o.data)
        bm.free()
        drop_small_islands(o, 0.03)                                  # stray bits that fell off
        m = o.modifiers.new("Relax", "SMOOTH")                      # kill sim jitter, keep folds
        m.factor = 0.5
        m.iterations = 3
        sm = o.modifiers.new("Sub", "SUBSURF")                       # high-res bake source
        sm.levels = 1
        apply_modifiers(o)
        o.data.polygons.foreach_set("use_smooth", [True] * len(o.data.polygons))
        print(f"  {o.name}: {tri_count(o)} tris (sim)")
    return shirt, pants


def drop_small_islands(obj, frac):
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    seen, kill = set(), []
    for v in bm.verts:
        if v in seen:
            continue
        isl, stack = [], [v]
        seen.add(v)
        while stack:
            x = stack.pop()
            isl.append(x)
            for e in x.link_edges:
                y = e.other_vert(x)
                if y not in seen:
                    seen.add(y)
                    stack.append(y)
        if len(isl) < frac * len(bm.verts):
            kill += isl
    bmesh.ops.delete(bm, geom=kill, context="VERTS")
    bm.to_mesh(obj.data)
    bm.free()


def make_low(hi, name, ratio):
    lo = hi.copy()
    lo.data = hi.data.copy()
    link(lo)
    lo.name = name
    m = lo.modifiers.new("Dec", "DECIMATE")
    m.ratio = ratio
    m.use_collapse_triangulate = True
    apply_modifiers(lo)
    return lo


def _hand_points(base, side):
    sx = 1 if side == "Left" else -1
    W = J[side + "Hand"]
    return W, np.array([v.co[:] for v in base.data.vertices
                        if v.co.x * sx > 0.30 and arm_coord(v.co, side)[0] > 0.93
                        and (v.co - W).length < 0.24], dtype=np.float64)


def fit_hand_joints(base):
    """Finger/thumb joints measured on the sculpt's own hands, so the
    finger bones sit inside the real fingers (the gloves are those hands)."""
    for side in ("Left", "Right"):
        sx = 1 if side == "Left" else -1
        W, P = _hand_points(base, side)
        w = np.array(W[:])
        d = P - w
        far = d[np.linalg.norm(d, axis=1) > 0.04]
        hx = far.mean(0)
        hx /= np.linalg.norm(hx)
        a = d @ hx
        amax = a.max()
        knuck = 0.47 * amax
        palm = d[(a > 0.015) & (a < knuck)]
        _, _, vt = np.linalg.svd(palm - palm.mean(0))
        hz = vt[2] - hx * (vt[2] @ hx)
        hz /= np.linalg.norm(hz)
        hy = np.cross(hz, hx)
        if hy[1] > 0:                      # hy points forward (thumb side, -Y)
            hy, hz = -hy, -hz
        lat = d @ hy
        pc = palm.mean(0)
        lat0 = pc @ hy
        thumb = (lat - lat0 > 0.028) & (a < knuck + 0.04)
        fing = (a > knuck) & ~thumb
        fl = lat[fing]
        # 1-D k-means into four fingers (thumb side first = Index)
        cs = np.quantile(fl, [0.88, 0.62, 0.38, 0.12])
        for _ in range(25):
            lab = np.argmin(np.abs(fl[:, None] - cs[None, :]), axis=1)
            cs = np.array([fl[lab == k].mean() if np.any(lab == k) else cs[k] for k in range(4)])
        FP = P[fing]
        FA = a[fing]

        def centre_line(pts, base_pt, tip_pt, fracs):
            ax = tip_pt - base_pt
            L = np.linalg.norm(ax)
            ax /= L
            t = (pts - base_pt) @ ax
            out = []
            for f in fracs:
                sl = pts[np.abs(t - f * L) < 0.006]
                out.append(sl.mean(0) if len(sl) >= 3 else base_pt + ax * f * L)
            return out

        for k, name in enumerate(("Index", "Middle", "Ring", "Little")):
            pts = FP[lab == k]
            pa = FA[lab == k]
            if len(pts) < 10:
                continue
            tip = pts[pa.argmax()]
            web = pts[pa < knuck + 0.012]
            root = (web.mean(0) if len(web) else pts[pa.argmin()]) - hx * 0.014
            tip_in = tip - (tip - root) / np.linalg.norm(tip - root) * 0.006
            p1, p2, p3 = centre_line(pts, root, tip_in, (0.08, 0.47, 0.75))
            J[side + name + "Proximal"] = V(*root)
            J[side + name + "Intermediate"] = V(*p2)
            J[side + name + "Distal"] = V(*p3)
            J[side + name + "Tip"] = V(*tip_in)
        TP = P[thumb]
        if len(TP) > 10:
            td = np.linalg.norm(TP - w, axis=1)
            tip = TP[td.argmax()]
            near = TP[td < np.quantile(td, 0.12)]
            cmc = near.mean(0)
            tip_in = tip - (tip - cmc) / np.linalg.norm(tip - cmc) * 0.006
            _, p2, p3 = centre_line(TP, cmc, tip_in, (0.0, 0.42, 0.72))
            J[side + "ThumbMetacarpal"] = V(*cmc)
            J[side + "ThumbProximal"] = V(*p2)
            J[side + "ThumbDistal"] = V(*p3)
            J[side + "ThumbTip"] = V(*tip_in)
        print(f"  {side} hand fit: {len(P)} verts, fingers {[int((lab == k).sum()) for k in range(4)]}, thumb {len(TP)}")


def build_gloves_from(base):
    """Gloves = the sculpt's hands + wrists pushed out by the glove thickness,
    with a thicker knuckle/cuff band."""
    out = []
    for side in ("Left", "Right"):
        sx = 1 if side == "Left" else -1
        g = region_copy(base, f"Glove_{side}", lambda p: p.x * sx > 0.30 and arm_coord(p, side)[0] > 0.89)
        W = J[side + "Hand"]
        ax = (J[side + "Hand"] - J[side + "LowerArm"]).normalized()

        def off(p):
            along = (p - W).dot(ax)
            cuff = smooth01((-along + 0.005) / 0.02)                # gauntlet over the sleeve
            return 0.0018 + 0.0045 * cuff
        offset_shell(g, off)
        dm = g.modifiers.new("Dec", "DECIMATE")
        dm.ratio = min(1.0, GLOVE_TRIS / max(1, tri_count(g)))
        apply_modifiers(g)
        out.append((side, [g]))
    return out


MASK_GLB = os.path.join(REPO, "assets", "models", "masks", "mask_ballistic_visor.glb")
MASK_SCALE = 1.06
MASK_DROP = ("Visor_HoloBrow",)          # the glowing brow strip reads as sci-fi, not kit


def build_face_mask():
    """Full-face ballistic visor (the project's own mask_ballistic_visor.glb)
    mounted over the balaclava: no face is ever visible. Its screen becomes a
    plain smoked polycarbonate shield. Glb origin = the face anchor TacticalSkin
    uses at runtime (front of the face, brow height), +Z glTF forward."""
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=MASK_GLB)
    new = [o for o in bpy.data.objects if o not in before]
    out = []
    # anchor: just in front of the nose tip, a little above the eyes
    anchor = V(0.0, HEAD_C.y - 0.120, EYE_Z - 0.006)
    xf = Matrix.Translation(anchor) @ Matrix.Scale(MASK_SCALE, 4)
    for o in new:
        if o.type != "MESH" or o.name.split(".")[0] in MASK_DROP:
            bpy.data.objects.remove(o)
            continue
        mw = o.matrix_world.copy()
        o.parent = None
        o.data = o.data.copy()
        o.data.transform(xf @ mw)
        o.matrix_world = Matrix.Identity(4)
        for i, m in enumerate(o.data.materials):
            if m and m.name.startswith("MAT_Visor_Screen"):
                sm = bpy.data.materials.new("MAT_Visor_Screen")
                sm.use_nodes = True
                b = sm.node_tree.nodes["Principled BSDF"]
                b.inputs["Base Color"].default_value = (0.012, 0.014, 0.017, 1)
                b.inputs["Metallic"].default_value = 0.25
                b.inputs["Roughness"].default_value = 0.08
                b.inputs["Coat Weight"].default_value = 1.0
                b.inputs["Coat Roughness"].default_value = 0.03
                o.data.materials[i] = sm
        out.append(o)
    return out


def _slice(P, z, half=0.006):
    s = P[np.abs(P[:, 2] - z) < half]
    return s


def fit_leg_joints(base):
    """Knee, ankle, ball and toe-tip joints measured on the sculpt's legs
    (it stands wider than the old procedural rig), so the boots, pants and
    leg bones all line up with the real legs."""
    P = np.array([v.co[:] for v in base.data.vertices], dtype=np.float64)
    for side, sx in (("Left", 1), ("Right", -1)):
        L = P[P[:, 0] * sx > 0.03]
        L = L * np.array([sx, 1, 1])

        def centre(z):
            s = _slice(L, z)
            return V((s[:, 0].min() + s[:, 0].max()) / 2, (s[:, 1].min() + s[:, 1].max()) / 2, z)
        knee = centre(J["LeftLowerLeg"].z)
        ankle = centre(0.09)
        sole = L[L[:, 2] < 0.03]
        tip_i = sole[:, 1].argmin()
        tip = V(sole[tip_i, 0], sole[tip_i, 1] + 0.008, 0.022)
        heel_y = sole[:, 1].max()
        ball_y = heel_y + (tip.y - heel_y) * 0.70
        ball_pts = sole[np.abs(sole[:, 1] - ball_y) < 0.01]
        ball = V((ball_pts[:, 0].min() + ball_pts[:, 0].max()) / 2, ball_y, 0.028)
        hip = J["LeftUpperLeg"]
        for k, p in (("UpperLeg", V(hip.x, hip.y, hip.z)), ("LowerLeg", knee), ("Foot", ankle),
                     ("Toes", ball), ("ToeTip", tip)):
            J[side + k] = V(p.x * sx, p.y, p.z)
    print(f"  leg fit: knee {J['LeftLowerLeg'][:]}, ankle {J['LeftFoot'][:]}, ball {J['LeftToes'][:]}")


BOOT_SHAFT_Z = 0.215


def loft_boot(base, side, sx, n=32):
    """Boot upper lofted from the sculpt's foot cross-sections: at each height
    the slice's support curve (a rounded convex outline), pushed out by the
    leather/padding thickness. Always clean, toes and ankle bones vanish."""
    P = np.array([v.co[:] for v in base.data.vertices if v.co.x * sx > 0.03 and v.co.z < BOOT_SHAFT_Z + 0.03])
    zs = [0.014, 0.022, 0.032, 0.044, 0.058, 0.074, 0.092, 0.112, 0.134, 0.158, 0.184, BOOT_SHAFT_Z]
    dirs = [V(math.cos(2 * math.pi * i / n), math.sin(2 * math.pi * i / n), 0) for i in range(n)]
    rings = []
    for z in zs:
        sl = P[np.abs(P[:, 2] - max(z, 0.02)) < 0.010]
        c = sl[:, :2].mean(0)
        shaft = smooth01((z - 0.10) / 0.06)
        toe_z = smooth01((0.075 - z) / 0.04)
        ring = []
        for d in dirs:
            h = float(np.max((sl[:, :2] - c) @ np.array([d.x, d.y])))
            fwd = max(0.0, -d.y)                                      # toe box is roomier
            h += 0.007 + 0.009 * shaft + 0.004 * shaft * smooth01((z - 0.17) / 0.04) + 0.007 * toe_z * fwd
            ring.append(V(c[0], c[1], z) + d * h)
        for _ in range(2):
            ring = [(ring[i - 1] + ring[i] * 2 + ring[(i + 1) % n]) / 4 for i in range(n)]
        rings.append(ring)
    for _ in range(2):                                                 # smooth between heights
        rings = [rings[0]] + [[(rings[k - 1][i] + rings[k][i] * 2 + rings[k + 1][i]) / 4 for i in range(n)]
                              for k in range(1, len(rings) - 1)] + [rings[-1]]
    for i in range(n):                                                 # keep the heights exact
        for k, z in enumerate(zs):
            rings[k][i].z = z
    bm = bmesh.new()
    vr = [[bm.verts.new(p) for p in r] for r in rings]
    for k in range(len(vr) - 1):
        for i in range(n):
            j = (i + 1) % n
            bm.faces.new((vr[k][i], vr[k][j], vr[k + 1][j], vr[k + 1][i]))
    ctr = bm.verts.new(sum(rings[0], V(0, 0, 0)) / n)
    for i in range(n):
        bm.faces.new((vr[0][(i + 1) % n], vr[0][i], ctr))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    up = mesh_from_bm(f"Boot_Upper_{side}", bm)
    sm = up.modifiers.new("Sub", "SUBSURF")
    sm.levels = 1
    apply_modifiers(up)
    up.data.shade_smooth()
    return up


def build_boots_from(base):
    """Boots = the sculpt's feet + ankles pushed out (snug over the foot, a
    wider shaft that swallows the tucked pants), on a rubber cup sole."""
    out = []
    for side, sx in (("Left", 1), ("Right", -1)):
        up = loft_boot(base, side, sx)
        print(f"  boot {side}: {tri_count(up)} tris")
        # rubber cup sole: footprint outline, extruded, rand walls
        fp = [v.co.copy() for v in base.data.vertices if v.co.x * sx > 0.03 and v.co.z < 0.035]
        cx = sum(p.x for p in fp) / len(fp)
        cy = sum(p.y for p in fp) / len(fp)
        ring = []
        n = 40
        for i in range(n):
            a = 2 * math.pi * i / n
            d = V(math.cos(a), math.sin(a), 0)
            r = max(((p - V(cx, cy, p.z)).dot(d)) for p in fp)
            ring.append(V(cx, cy, 0) + d * (r + 0.012))
        ring = [lerp(ring[(i - 1) % n], ring[i], 0.5) * 0.5 + ring[i] * 0.25 + ring[(i + 1) % n] * 0.25
                for i in range(n)]
        bm = bmesh.new()
        bot = [bm.verts.new(p + V(0, 0, -0.010)) for p in ring]
        mid = [bm.verts.new(p + V(0, 0, 0.012)) for p in ring]
        top = [bm.verts.new((p - V(cx, cy, 0)) * 0.96 + V(cx, cy, 0.032)) for p in ring]
        for i in range(n):
            j = (i + 1) % n
            bm.faces.new((bot[j], bot[i], mid[i], mid[j]))
            bm.faces.new((mid[j], mid[i], top[i], top[j]))
        bm.faces.new(list(reversed(bot)))
        bm.faces.new(top)
        sole = mesh_from_bm(f"Boot_Sole_{side}", bm, smooth=False)
        b = sole.modifiers.new("Bev", "BEVEL")
        b.width = 0.003
        b.segments = 2
        b.limit_method = "ANGLE"
        apply_modifiers(sole)
        out.append((up, sole))
    return out


# ----------------------------------------------------------------------------
# Assembly
# ----------------------------------------------------------------------------
def tri_count(o):
    return sum(len(p.vertices) - 2 for p in o.data.polygons)


EYE_HOLE = (0.068, 0.019)        # half width, half height of the balaclava eye opening


def eye_zone(p, grow=0.0):
    return (p.y < HEAD_C.y - 0.06 and abs(p.z - EYE_Z) < EYE_HOLE[1] + grow
            and abs(p.x) < EYE_HOLE[0] + grow - 0.25 * max(0.0, (p.z - EYE_Z)) ** 1)


def build_balaclava_from(base):
    """Knit balaclava = the sculpt's head/neck pushed out by the fabric
    thickness (the real skull, jaw and neck read through it). Fully closed:
    the operator has no visible face - a ballistic visor covers the front."""
    bal = region_copy(base, "Head_Balaclava", lambda p: p.z > 1.465 and abs(p.x) < 0.13)
    offset_shell(bal, lambda p: 0.0035 + 0.003 * smooth01((p.z - 1.70) / 0.06)
                 + 0.006 * smooth01((1.56 - p.z) / 0.05))            # neck gaiter sits looser
    for v in bal.data.vertices:                                       # knit bunching at the neck
        if v.co.z < 1.56:
            d = V(v.co.x, v.co.y - HEAD_C.y * 0.5, 0)
            if d.length > 1e-4:
                k = 0.0012 * math.sin((v.co.z - 1.45) * 140) * (1 + 0.5 * math.sin(math.atan2(d.y, d.x) * 3))
                v.co += d.normalized() * k
    dm = bal.modifiers.new("Dec", "DECIMATE")
    dm.ratio = min(1.0, 4200 / max(1, tri_count(bal)))
    apply_modifiers(bal)
    parts = [(bal, "Balaclava")]
    return parts


def build_geometry():
    base = build_body()
    base.hide_render = True
    fit_hand_joints(base)
    fit_leg_joints(base)
    shirt_hi, pants_hi = build_garments(base)
    lows = []
    for hi, name, mat, target in ((shirt_hi, "Uniform_Shirt", "Shirt", UNIFORM_TRIS[0]),
                                  (pants_hi, "Uniform_Pants", "Pants", UNIFORM_TRIS[1])):
        hi.data.materials.append(get_mat(mat))
        lo = make_low(hi, name, min(1.0, target / max(1, tri_count(hi))))
        put("Operator_Uniform", lo, mat)
        hi.hide_render = True
        lows.append(lo)
    HIGH_SOURCES["Operator_Uniform"] = [shirt_hi, pants_hi]
    copies = []
    for o in lows:
        c = o.copy()
        c.data = o.data.copy()
        copies.append(link(c))
    wrap_src = join(copies)
    w = Wrap(wrap_src)
    for o in build_uniform_details(w):
        put("Operator_Body", o, "Pants" if o.name.startswith("Pants") else "Shirt")
    for s, parts in build_gloves_from(base):
        for o in parts:
            put("Operator_Body", o, "Glove")
    for up, sole in build_boots_from(base):
        put("Operator_Body", up, "Boot")
        put("Operator_Body", sole, "Rubber")
    A, G = build_carrier(w)
    A2, G2 = build_belt_rig(w)
    for o in A + A2:
        mat = "Webbing" if ("Molle" in o.name or "Strap" in o.name or "Belt" == o.name) else "Cordura"
        if o.name.startswith("KneePad_Shell"):
            mat = "Rubber"
        if "Velcro" in o.name:
            mat = "Velcro"
        put("Operator_Gear", o, mat)
    for o in G + G2:
        mat = "Polymer"
        if o.name.startswith(("Belt_Buckle", "Pistol_Slide", "Radio_Antenna")):
            mat = "Metal"
        put("Operator_Gear", o, mat)
    for o, mat in build_balaclava_from(base):
        put("Head_Balaclava", o, mat)
    PARTS["Face_Mask"] = build_face_mask()       # keeps its own materials (not atlased)
    helm, hs = build_helmet()
    for o in helm:
        mat = "HelmetPaint"
        if "Velcro" in o.name:
            mat = "Velcro"
        elif "Rail" in o.name or "NVG" in o.name or "Shroud" in o.name:
            mat = "Polymer" if "Rail" == o.name.split("_")[-1] or "Bolt" in o.name else "Metal"
        elif "Counterweight" in o.name:
            mat = "Cordura"
        put("Helmet", o, mat)
    for o in hs:
        put("Helmet_Headset", o, "Cushion" if "Cushion" in o.name else "Polymer")
    bpy.data.objects.remove(wrap_src)
    return base


def split_material(obj, mat_name, pred):
    obj.data.materials.append(get_mat(mat_name))
    idx = len(obj.data.materials) - 1
    for poly in obj.data.polygons:
        if pred(poly.center):
            poly.material_index = idx


# ----------------------------------------------------------------------------
# Procedural PBR shaders (Cycles, baked into the two atlases)
# ----------------------------------------------------------------------------
def scan_path(asset, kind):
    names = {"diff": ("diff", "albedo"), "disp": ("disp", "height")}.get(kind, (kind,))
    for res in ("2k", "1k"):
        for k in names:
            p = os.path.join(SCAN_DIR, asset, f"{asset}_{k}_{res}.jpg")
            if os.path.exists(p) and os.path.getsize(p) > 50000:
                with open(p, "rb") as f:                   # skip truncated downloads
                    f.seek(-2, 2)
                    if f.read(2) == b"\xff\xd9":
                        return p
    return None


def lin(c):
    return tuple(((x / 255.0 + 0.055) / 1.055) ** 2.4 if x / 255.0 > 0.04045 else x / 255.0 / 12.92
                 for x in c) + (1.0,)


class NB:
    """Tiny node-builder for procedural materials. All texture lookups use
    Object coordinates; every mesh sits at the origin, so that's metres."""

    def __init__(self, mat):
        mat.use_nodes = True
        self.t = mat.node_tree
        self.t.nodes.clear()
        self.out = self.n("ShaderNodeOutputMaterial")
        self.bsdf = self.n("ShaderNodeBsdfPrincipled")
        self.link(self.bsdf.outputs["BSDF"], self.out.inputs["Surface"])
        self.co = self.n("ShaderNodeTexCoord").outputs["Object"]
        self.geo = self.n("ShaderNodeNewGeometry")
        self.normal = None

    def n(self, kind, **props):
        node = self.t.nodes.new(kind)
        for k, v in props.items():
            setattr(node, k, v)
        return node

    def link(self, a, b):
        self.t.links.new(a, b)

    def sock(self, node, ident, out=False):
        for s in (node.outputs if out else node.inputs):
            if s.identifier == ident:
                return s
        raise KeyError(ident)

    def _in(self, sock, val):
        if hasattr(val, "is_output") or hasattr(val, "links"):
            self.link(val, sock)
        else:
            sock.default_value = val

    def vec(self, scale=(1, 1, 1), offset=(0, 0, 0)):
        m = self.n("ShaderNodeMapping")
        self.link(self.co, m.inputs["Vector"])
        m.inputs["Scale"].default_value = scale
        m.inputs["Location"].default_value = offset
        return m.outputs["Vector"]

    def noise(self, scale, detail=4.0, rough=0.55, dist=0.0, vec=None, color=False):
        t = self.n("ShaderNodeTexNoise")
        self.link(vec if vec is not None else self.co, t.inputs["Vector"])
        t.inputs["Scale"].default_value = scale
        t.inputs["Detail"].default_value = detail
        t.inputs["Roughness"].default_value = rough
        t.inputs["Distortion"].default_value = dist
        return t.outputs["Color" if color else "Fac"]

    def voronoi(self, scale, vec=None, feature="F1", out="Distance"):
        t = self.n("ShaderNodeTexVoronoi", feature=feature)
        self.link(vec if vec is not None else self.co, t.inputs["Vector"])
        t.inputs["Scale"].default_value = scale
        return t.outputs[out]

    def wave(self, scale, axis="X", dist=0.0, detail=0.0, kind="BANDS", profile="SIN", vec=None):
        t = self.n("ShaderNodeTexWave", wave_type=kind, bands_direction=axis, wave_profile=profile)
        self.link(vec if vec is not None else self.co, t.inputs["Vector"])
        t.inputs["Scale"].default_value = scale
        t.inputs["Distortion"].default_value = dist
        t.inputs["Detail"].default_value = detail
        return t.outputs["Fac"]

    def math(self, op, a, b=0.0, clamp=False):
        m = self.n("ShaderNodeMath", operation=op, use_clamp=clamp)
        self._in(m.inputs[0], a)
        self._in(m.inputs[1], b)
        return m.outputs[0]

    def ramp(self, val, lo, hi, out_lo=0.0, out_hi=1.0, smooth=True):
        m = self.n("ShaderNodeMapRange", interpolation_type="SMOOTHSTEP" if smooth else "LINEAR", clamp=True)
        self._in(m.inputs["Value"], val)
        m.inputs["From Min"].default_value = lo
        m.inputs["From Max"].default_value = hi
        m.inputs["To Min"].default_value = out_lo
        m.inputs["To Max"].default_value = out_hi
        return m.outputs["Result"]

    def mixc(self, fac, a, b):
        m = self.n("ShaderNodeMix", data_type="RGBA", blend_type="MIX", clamp_factor=True)
        self._in(self.sock(m, "Factor_Float"), fac)
        self._in(self.sock(m, "A_Color"), a)
        self._in(self.sock(m, "B_Color"), b)
        return self.sock(m, "Result_Color", out=True)

    def multc(self, fac, a, b):
        m = self.n("ShaderNodeMix", data_type="RGBA", blend_type="MULTIPLY", clamp_factor=True)
        self._in(self.sock(m, "Factor_Float"), fac)
        self._in(self.sock(m, "A_Color"), a)
        self._in(self.sock(m, "B_Color"), b)
        return self.sock(m, "Result_Color", out=True)

    def mixf(self, fac, a, b):
        m = self.n("ShaderNodeMix", data_type="FLOAT", clamp_factor=True)
        self._in(self.sock(m, "Factor_Float"), fac)
        self._in(self.sock(m, "A_Float"), a)
        self._in(self.sock(m, "B_Float"), b)
        return self.sock(m, "Result_Float", out=True)

    def scan(self, asset, tile_m, kinds=("diff", "rough", "disp"), offset=(0, 0, 0)):
        """Photo-scanned CC0 maps (tools/scans/<asset>), box-projected in
        object space at the scan's real-world size. Returns {kind: socket}:
        diff -> Color, rough/disp -> Fac. Missing maps are skipped."""
        vec = self.vec((1.0 / tile_m,) * 3, offset)
        out = {}
        for k in kinds:
            p = scan_path(asset, k)
            if p is None:
                continue
            img = bpy.data.images.load(p, check_existing=True)
            img.colorspace_settings.name = "sRGB" if k == "diff" else "Non-Color"
            t = self.n("ShaderNodeTexImage", projection="BOX", interpolation="Cubic")
            t.projection_blend = 0.25
            t.image = img
            self.link(vec, t.inputs["Vector"])
            out[k] = t.outputs["Color"]
            if k == "diff":
                # weave factor: scan luminance normalised to mean 1, so a flat
                # base colour picks up the real fabric's yarn / grain contrast
                px = np.array(img.pixels[:], dtype=np.float32).reshape(-1, img.channels)[::7, :3]
                mean = float((px @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)).mean())
                bw = self.n("ShaderNodeRGBToBW")
                self.link(t.outputs["Color"], bw.inputs["Color"])
                out["weave"] = self.math("DIVIDE", bw.outputs["Val"], max(mean, 0.02))
        return out

    def woven(self, color, weave, contrast=1.0):
        """Multiply a base colour by a (contrast-scaled) weave factor."""
        f = self.math("ADD", self.math("MULTIPLY", self.math("SUBTRACT", weave, 1.0), contrast), 1.0)
        return self.multc(1.0, color, self._gray(f))

    def attr(self, name):
        a = self.n("ShaderNodeAttribute", attribute_name=name)
        return a.outputs["Fac"]

    def edge(self, radius):
        """0 on flat areas -> 1 right on a convex/concave edge (Bevel node)."""
        b = self.n("ShaderNodeBevel", samples=8)
        b.inputs["Radius"].default_value = radius
        d = self.n("ShaderNodeVectorMath", operation="DOT_PRODUCT")
        self.link(b.outputs["Normal"], d.inputs[0])
        self.link(self.geo.outputs["Normal"], d.inputs[1])
        return self.ramp(d.outputs["Value"], 0.995, 0.80)

    def ao(self, dist=0.05):
        a = self.n("ShaderNodeAmbientOcclusion", samples=8)
        a.inputs["Distance"].default_value = dist
        return a.outputs["AO"]

    def bump(self, height, strength, distance=0.001):
        b = self.n("ShaderNodeBump")
        b.inputs["Strength"].default_value = strength
        b.inputs["Distance"].default_value = distance
        self._in(b.inputs["Height"], height)
        if self.normal is not None:
            self.link(self.normal, b.inputs["Normal"])
        self.normal = b.outputs["Normal"]

    def finish(self, color, rough, metal=0.0):
        self._in(self.bsdf.inputs["Base Color"], color)
        self._in(self.bsdf.inputs["Roughness"], rough)
        self._in(self.bsdf.inputs["Metallic"], metal)
        if self.normal is not None:
            self.link(self.normal, self.bsdf.inputs["Normal"])
        # metallic is also routed to emission (strength 0) so it can be baked
        self._in(self.bsdf.inputs["Emission Color"], self._gray(metal))
        self.bsdf.inputs["Emission Strength"].default_value = 0.0

    def _gray(self, v):
        if hasattr(v, "is_output"):
            c = self.n("ShaderNodeCombineColor")
            for i in range(3):
                self.link(v, c.inputs[i])
            return c.outputs[0]
        return (v, v, v, 1.0)

    # --- shared layers -------------------------------------------------------
    def grime(self, color, amount=0.45, dirt=lin((58, 47, 34))):
        """Cavity grime (AO), dust on up-facing areas, mud toward the boots."""
        cav = self.math("SUBTRACT", 1.0, self.ao(0.035), clamp=True)
        cav = self.math("MULTIPLY", cav, amount * 1.6, clamp=True)
        color = self.mixc(cav, color, dirt)
        nz = self.n("ShaderNodeSeparateXYZ")
        self.link(self.geo.outputs["Normal"], nz.inputs[0])
        up = self.ramp(nz.outputs["Z"], 0.35, 0.95)
        dn = self.noise(9.0, 6.0, 0.6)
        dust = self.math("MULTIPLY", up, self.ramp(dn, 0.42, 0.72), clamp=True)
        color = self.mixc(self.math("MULTIPLY", dust, 0.35), color, lin((122, 108, 86)))
        zz = self.n("ShaderNodeSeparateXYZ")
        self.link(self.co, zz.inputs[0])
        mud = self.math("MULTIPLY", self.ramp(zz.outputs["Z"], 0.55, 0.04),
                        self.ramp(self.noise(6.0, 8.0, 0.65, 0.4), 0.30, 0.65), clamp=True)
        color = self.mixc(self.math("MULTIPLY", mud, 0.75), color, lin((64, 50, 36)))
        return color, self.math("ADD", self.math("MULTIPLY", dust, 0.08), self.math("MULTIPLY", mud, 0.12))


def camo(nb):
    """Original 4-tone organic camo (no real-world pattern)."""
    v = nb.vec((1, 1, 0.75))
    base = lin((112, 104, 80))
    c1 = lin((92, 90, 64))
    c2 = lin((66, 56, 42))
    c3 = lin((132, 124, 98))
    n1 = nb.noise(5.5, 3.0, 0.55, 1.2, vec=v)
    n2 = nb.noise(9.0, 2.0, 0.6, 0.9, vec=nb.vec((1.1, 1.1, 0.8), (3.1, 1.7, 0.4)))
    n3 = nb.noise(14.0, 2.0, 0.5, 0.6, vec=nb.vec((1, 1, 1), (7.2, 3.3, 9.1)))
    col = nb.mixc(nb.ramp(n1, 0.50, 0.53), base, c1)
    col = nb.mixc(nb.ramp(n2, 0.58, 0.61), col, c2)
    col = nb.mixc(nb.ramp(n3, 0.62, 0.64), col, c3)
    return col


def fabric_bump(nb, ripstop=0.006, fold_gain=1.0):
    # ripstop grid
    gx = nb.wave(1.0 / ripstop / 6.0, "X", profile="SAW")
    gz = nb.wave(1.0 / ripstop / 6.0, "Z", profile="SAW")
    grid = nb.math("MAXIMUM", nb.ramp(gx, 0.92, 1.0), nb.ramp(gz, 0.92, 1.0))
    nb.bump(grid, 0.12, 0.0006)
    # random creases + compression folds from the limb attribute
    cre = nb.noise(22.0, 3.0, 0.55, 2.5, vec=nb.vec((1, 1, 0.32)))
    nb.bump(cre, 0.35 * fold_gain, 0.004)
    lt = nb.attr("limb_t")
    lk = nb.attr("limb_k")
    ph = nb.math("ADD", nb.math("MULTIPLY", lt, 160.0), nb.math("MULTIPLY", nb.noise(30.0, 2.0), 6.0))
    folds = nb.math("MULTIPLY", nb.math("SINE", ph), lk)
    nb.bump(folds, 0.5 * fold_gain, 0.004)
    nb.bump(nb.noise(150.0, 2.0, 0.5), 0.10, 0.0003)        # yarn fuzz


def stitch_edges(nb, color, inset=0.0045, strength=0.35, dark=0.6):
    """Seam/stitch line a few mm inside every panel edge + edge wear."""
    e1 = nb.edge(inset)
    e2 = nb.edge(inset * 1.5)
    seam = nb.math("SUBTRACT", e2, e1, clamp=True)
    dots = nb.ramp(nb.voronoi(520.0), 0.22, 0.12)
    stitch = nb.math("MULTIPLY", nb.ramp(seam, 0.15, 0.5), dots, clamp=True)
    nb.bump(nb.math("MULTIPLY", stitch, -1.0), strength, 0.0008)
    color = nb.mixc(nb.math("MULTIPLY", stitch, 0.35), color, nb._gray(dark * 0.12))
    wear = nb.math("MULTIPLY", nb.edge(0.0025), nb.ramp(nb.noise(60.0, 4.0, 0.7), 0.35, 0.65), clamp=True)
    color = nb.mixc(nb.math("MULTIPLY", wear, 0.45), color, lin((150, 140, 118)))
    return color, wear


def build_materials():
    M = {}

    def mk(name):
        m = get_mat(name)
        return m, NB(m)

    # Combat shirt / pants (camo) ---------------------------------------
    for name, tint in (("Shirt", 1.0), ("Pants", 0.93)):
        m, nb = mk(name)
        sc = nb.scan("stretch_poplin", 0.22 if name == "Shirt" else 0.25, offset=(0.3, 0.1, 0) if name == "Pants" else (0, 0, 0))
        col = camo(nb)
        col = nb.multc(1.0, col, (tint, tint, tint, 1))
        col = nb.mixc(nb.math("MULTIPLY", nb.noise(55.0, 3.0), 0.25), col, lin((96, 88, 70)))
        if "weave" in sc:
            col = nb.woven(col, sc["weave"], 1.35)
        if "disp" in sc:
            nb.bump(sc["disp"], 0.45, 0.0005)
        fabric_bump(nb, fold_gain=0.0)
        e = nb.edge(0.004)
        nb.bump(nb.math("MULTIPLY", e, -0.4), 0.3, 0.001)
        col, extra = nb.grime(col, 0.55)
        r = nb.ramp(sc["rough"], 0.2, 0.9, 0.80, 0.96) if "rough" in sc else nb.ramp(nb.noise(40.0), 0.3, 0.7, 0.82, 0.94)
        nb.finish(col, nb.math("ADD", r, extra))
    # Gloves -----------------------------------------------------------
    m, nb = mk("Glove")
    sc = nb.scan("fabric_leather_02", 0.14)
    col = nb.mixc(nb.ramp(nb.noise(30.0, 4.0), 0.4, 0.7), lin((52, 48, 40)), lin((74, 66, 52)))
    if "weave" in sc:
        col = nb.woven(col, sc["weave"], 1.2)
    if "disp" in sc:
        nb.bump(sc["disp"], 0.5, 0.0006)
    nb.bump(nb.noise(60.0, 3.0, 0.6, 3.0), 0.25, 0.002)
    col, w = stitch_edges(nb, col, 0.003)
    col, extra = nb.grime(col, 0.6)
    r = nb.ramp(sc["rough"], 0.0, 1.0, 0.55, 0.85) if "rough" in sc else 0.68
    nb.finish(col, nb.math("ADD", r, extra))
    # Boots: suede upper, rubber toe rand, laces ----------------------------
    m, nb = mk("Boot")
    sc = nb.scan("brown_leather", 0.22, ("diff", "disp"))
    col = nb.mixc(nb.ramp(nb.noise(18.0, 6.0, 0.6), 0.35, 0.7), lin((104, 84, 60)), lin((132, 108, 78)))
    if "weave" in sc:
        col = nb.woven(col, sc["weave"], 0.9)
    if "disp" in sc:
        nb.bump(sc["disp"], 0.5, 0.0008)
    xyz = nb.n("ShaderNodeSeparateXYZ")
    nb.link(nb.co, xyz.inputs[0])
    rand = nb.ramp(xyz.outputs["Z"], 0.040, 0.034)
    col = nb.mixc(rand, col, lin((46, 38, 30)))
    nrm = nb.n("ShaderNodeSeparateXYZ")
    nb.link(nb.geo.outputs["Normal"], nrm.inputs[0])
    lace_zone = nb.math("MULTIPLY", nb.ramp(nrm.outputs["Y"], -0.55, -0.85),     # boot front (tongue)
                        nb.math("MULTIPLY", nb.ramp(xyz.outputs["Z"], 0.06, 0.08),
                                nb.ramp(xyz.outputs["Z"], 0.21, 0.19)), clamp=True)
    laces = nb.wave(55.0, "Z", profile="SIN")
    col = nb.mixc(nb.math("MULTIPLY", lace_zone, 0.85), col, lin((36, 32, 28)))
    nb.bump(nb.math("MULTIPLY", lace_zone, laces), 0.6, 0.002)
    nb.bump(nb.noise(140.0, 4.0, 0.7), 0.25, 0.0006)
    col, extra = nb.grime(col, 0.7)
    nb.finish(col, nb.math("ADD", nb.mixf(rand, 0.9, 0.7), extra))
    # Rubber ------------------------------------------------------------
    m, nb = mk("Rubber")
    col = nb.mixc(nb.ramp(nb.noise(40.0), 0.3, 0.7), lin((26, 26, 25)), lin((40, 39, 36)))
    nb.bump(nb.noise(300.0, 2.0), 0.15, 0.0004)
    col, w = stitch_edges(nb, col, 0.004, 0.1)
    col, extra = nb.grime(col, 0.8)
    nb.finish(col, nb.math("ADD", 0.72, extra))
    # Metal (parkerized steel / alu) ------------------------------------
    m, nb = mk("Metal")
    sp = nb.scan("metal_plate", 0.35, ("rough", "disp"), offset=(0,0,0))
    if "disp" in sp:
        nb.bump(sp["disp"], 0.25, 0.0005)
    e = nb.math("MULTIPLY", nb.edge(0.0018), nb.ramp(nb.noise(80.0, 4.0, 0.7), 0.3, 0.6), clamp=True)
    col = nb.mixc(e, lin((52, 52, 50)), lin((150, 150, 146)))
    col = nb.mixc(nb.math("MULTIPLY", nb.ramp(nb.noise(25.0), 0.5, 0.8), 0.3), col, lin((70, 58, 44)))
    nb.bump(nb.noise(200.0, 3.0), 0.12, 0.0004)
    nb.finish(col, (nb.math("ADD", nb.mixf(e, 0.48, 0.30), nb.math("MULTIPLY", nb.math("SUBTRACT", sp["rough"], 0.5), 0.25)) if "rough" in sp else nb.mixf(e, 0.48, 0.30)), nb.mixf(e, 0.75, 1.0))
    # Cordura gear (ranger green) ---------------------------------------
    for name, base, alt in (("Cordura", (78, 82, 62), (94, 96, 74)), ("Webbing", (70, 74, 56), (86, 88, 68))):
        m, nb = mk(name)
        sc = nb.scan("rough_linen", 0.11 if name == "Cordura" else 0.07)
        col = nb.mixc(nb.ramp(nb.noise(16.0, 5.0, 0.6), 0.35, 0.70), lin(base), lin(alt))
        if "weave" in sc:
            col = nb.woven(col, sc["weave"], 1.1)
        if "disp" in sc:
            nb.bump(sc["disp"], 0.55, 0.0006)
        nb.bump(nb.noise(35.0, 3.0, 0.55, 2.0), 0.2, 0.002)
        if name == "Webbing":
            rib = nb.wave(200.0, "Z", profile="SIN")
            nb.bump(rib, 0.2, 0.0003)
            tack = nb.ramp(nb.wave(8.3, "X", profile="SAW"), 0.93, 0.98)
            nb.bump(tack, 0.3, 0.0005)
        col, wear = stitch_edges(nb, col, 0.005)
        col, extra = nb.grime(col, 0.6)
        nb.finish(col, nb.math("ADD", nb.mixf(wear, 0.86, 0.95), extra))
    # Velcro loop field --------------------------------------------------
    m, nb = mk("Velcro")
    col = nb.mixc(nb.noise(200.0), lin((66, 70, 52)), lin((80, 84, 64)))
    nb.bump(nb.noise(700.0, 2.0), 0.5, 0.0006)
    col, extra = nb.grime(col, 0.5)
    nb.finish(col, 0.98)
    # Polymer (mags, radio, holster, rails) ------------------------------
    m, nb = mk("Polymer")
    sp = nb.scan("metal_plate", 0.35, ("rough", "disp"), offset=(0.2,0.5,0.1))
    if "disp" in sp:
        nb.bump(sp["disp"], 0.25, 0.0005)
    col = nb.mixc(nb.ramp(nb.noise(20.0), 0.3, 0.7), lin((30, 30, 29)), lin((40, 40, 38)))
    nb.bump(nb.noise(500.0, 2.0), 0.18, 0.0003)
    scr = nb.ramp(nb.noise(30.0, 8.0, 0.75, 0.0, vec=nb.vec((1, 1, 14))), 0.66, 0.70)
    col = nb.mixc(nb.math("MULTIPLY", scr, 0.5), col, lin((80, 80, 76)))
    col, wear = stitch_edges(nb, col, 0.003, 0.0, 0.0)
    col, extra = nb.grime(col, 0.5)
    nb.finish(col, (nb.math("ADD", nb.math("ADD", nb.mixf(scr, 0.55, 0.40), extra), nb.math("MULTIPLY", nb.math("SUBTRACT", sp["rough"], 0.5), 0.25)) if "rough" in sp else nb.math("ADD", nb.mixf(scr, 0.55, 0.40), extra)))
    # Helmet paint (textured matte + chips) ------------------------------
    m, nb = mk("HelmetPaint")
    sp = nb.scan("metal_plate", 0.35, ("rough", "disp"), offset=(0.7,0.3,0.2))
    if "disp" in sp:
        nb.bump(sp["disp"], 0.25, 0.0005)
    col = nb.mixc(nb.ramp(nb.noise(12.0, 5.0, 0.6), 0.3, 0.7), lin((100, 98, 76)), lin((118, 114, 90)))
    nb.bump(nb.noise(380.0, 2.0, 0.5), 0.22, 0.0004)
    chips = nb.math("MULTIPLY", nb.edge(0.004), nb.ramp(nb.noise(45.0, 6.0, 0.7), 0.52, 0.6), clamp=True)
    col = nb.mixc(chips, col, lin((38, 38, 36)))
    nb.bump(nb.math("MULTIPLY", chips, -1.0), 0.4, 0.0006)
    col, extra = nb.grime(col, 0.5)
    nb.finish(col, (nb.math("ADD", nb.math("ADD", nb.mixf(chips, 0.62, 0.45), extra), nb.math("MULTIPLY", nb.math("SUBTRACT", sp["rough"], 0.5), 0.25)) if "rough" in sp else nb.math("ADD", nb.mixf(chips, 0.62, 0.45), extra)))
    # Lens / cushion / balaclava ------------------------------------------
    m, nb = mk("Lens")
    nb.finish(lin((10, 12, 14)), 0.06)
    m, nb = mk("Cushion")
    nb.bump(nb.noise(90.0, 3.0, 0.6, 3.0), 0.4, 0.001)
    col, extra = nb.grime(lin((18, 18, 18)), 0.3)
    nb.finish(col, 0.45)
    m, nb = mk("Skin")
    col = nb.mixc(nb.ramp(nb.noise(60.0, 5.0, 0.6), 0.3, 0.7), lin((150, 108, 86)), lin((176, 128, 102)))
    col = nb.mixc(nb.math("MULTIPLY", nb.ramp(nb.noise(220.0, 3.0), 0.55, 0.8), 0.35), col, lin((128, 84, 70)))
    nb.bump(nb.math("MULTIPLY", nb.ramp(nb.voronoi(900.0), 0.0, 0.35), -1.0), 0.18, 0.0002)   # pores
    nb.bump(nb.noise(90.0, 4.0, 0.6), 0.15, 0.0006)
    col = nb.mixc(nb.math("MULTIPLY", nb.math("SUBTRACT", 1.0, nb.ao(0.012), clamp=True), 0.8), col, lin((70, 44, 38)))
    nb.finish(col, nb.ramp(nb.noise(50.0), 0.3, 0.7, 0.42, 0.58))
    m, nb = mk("Eye")
    nb.bump(nb.noise(400.0, 2.0), 0.05, 0.0002)
    nb.finish(lin((36, 30, 26)), 0.05)
    m, nb = mk("Balaclava")
    sc = nb.scan("cotton_jersey", 0.09)
    if "disp" in sc:
        nb.bump(sc["disp"], 0.5, 0.0005)
    nb.bump(nb.noise(30.0, 3.0, 0.5, 3.0), 0.2, 0.002)
    col = nb.mixc(nb.noise(80.0), lin((24, 24, 23)), lin((34, 33, 31)))
    if "weave" in sc:
        col = nb.woven(col, sc["weave"], 1.4)
    col, extra = nb.grime(col, 0.3)
    nb.finish(col, 0.95)
    return M


# ----------------------------------------------------------------------------
# Armature + skin weights
# ----------------------------------------------------------------------------
def create_armature():
    data = bpy.data.armatures.new("Op_Armature")
    arm = link(bpy.data.objects.new("Op_Armature", data))
    activate(arm)
    bpy.ops.object.mode_set(mode="EDIT")
    eb = data.edit_bones
    for bn in HUMANOID_BONES:
        b = eb.new(bn)
        b.head = J[bn]
        t = bone_tail(bn)
        b.tail = t if (t - b.head).length > 1e-3 else b.head + V(0, 0, 0.05)
        b.roll = 0.0
        b.use_connect = False
    for bn in HUMANOID_BONES:
        if BONE_PARENTS[bn]:
            eb[bn].parent = eb[BONE_PARENTS[bn]]
    bpy.ops.object.mode_set(mode="OBJECT")
    data.display_type = "STICK"
    return arm


def bone_seg(bn):
    return J[bn], bone_tail(bn)


def set_weights(obj, weights):
    """weights: list (per vertex) of dict bone->w."""
    obj.vertex_groups.clear()
    groups = {}
    for vi, wd in enumerate(weights):
        tot = sum(wd.values()) or 1.0
        for bn, wv in wd.items():
            if wv / tot < 0.01:
                continue
            g = groups.get(bn)
            if g is None:
                g = groups[bn] = obj.vertex_groups.new(name=bn)
            g.add([vi], wv / tot, "REPLACE")


def segment_weights(obj, bones, sigma=0.02, top=3):
    segs = [(bn,) + bone_seg(bn) for bn in bones]
    out = []
    for v in obj.data.vertices:
        p = v.co
        ds = sorted(((seg_closest(p, a, b)[1], bn) for bn, a, b in segs))
        d0 = ds[0][0]
        wd = {}
        for d, bn in ds[:top]:
            wd[bn] = math.exp(-((d - d0) / sigma) ** 2)
        out.append(wd)
    set_weights(obj, out)


def read_weights(obj):
    names = {g.index: g.name for g in obj.vertex_groups}
    return [{names[g.group]: g.weight for g in v.groups if g.weight > 0} for v in obj.data.vertices]


def transfer_weights(src, dst, allow=None):
    dst.vertex_groups.clear()
    mod = dst.modifiers.new("DT", "DATA_TRANSFER")
    mod.object = src
    mod.use_vert_data = True
    mod.data_types_verts = {"VGROUP_WEIGHTS"}
    mod.vert_mapping = "POLYINTERP_NEAREST"
    mod.layers_vgroup_select_src = "ALL"
    mod.layers_vgroup_select_dst = "NAME"
    activate(dst)
    bpy.ops.object.datalayout_transfer(modifier="DT")
    bpy.ops.object.modifier_apply(modifier="DT")
    if allow is not None:
        ws = read_weights(dst)
        fixed = []
        for v, wd in zip(dst.data.vertices, ws):
            ok = allow(v.co)
            nd = {b: w for b, w in wd.items() if b in ok} or {ok[0]: 1.0}
            fixed.append(nd)
        set_weights(dst, fixed)


TORSO = ["Hips", "Spine", "Chest", "UpperChest"]


def rig_parts(arm, body):
    # body: bone-heat weights over the main deform bones
    deform = [b for b in HUMANOID_BONES if not any(k in b for k in ("Thumb", "Index", "Middle", "Ring", "Little",
                                                                      "Toes", "Root", "Head"))]
    for b in arm.data.bones:
        b.use_deform = b.name in deform
    activate(body)
    arm.select_set(True)
    bpy.context.view_layer.objects.active = arm
    bpy.ops.object.parent_set(type="ARMATURE_AUTO")
    body.parent = None
    for m in list(body.modifiers):
        body.modifiers.remove(m)
    # vertices that heat weighting missed: nearest segment
    ws = read_weights(body)
    if any(not wd for wd in ws):
        segs = [(bn,) + bone_seg(bn) for bn in deform if bn not in ("LeftShoulder", "RightShoulder")]
        for v, wd in zip(body.data.vertices, ws):
            if not wd:
                wd[min(segs, key=lambda s: seg_closest(v.co, s[1], s[2])[1])[0]] = 1.0
        set_weights(body, ws)
    for b in arm.data.bones:
        b.use_deform = True
    ws = read_weights(body)
    for v, wd in zip(body.data.vertices, ws):
        p = v.co
        if 1.0 < p.z < 1.47 and abs(p.x) < 0.15:
            keep = {b: w for b, w in wd.items() if b in TORSO + ["Neck"]}
            if keep:
                wd.clear()
                wd.update(keep)
    set_weights(body, ws)

    def torso_only(p):
        if p.z > 0.90:
            return TORSO + (["Neck"] if p.z > 1.40 else [])
        return HUMANOID_BONES[1:]

    for o in PARTS["Operator_Body"]:
        if o is body:
            continue
        if o.name.startswith("Glove"):
            s = "Left" if sum(v.co.x for v in o.data.vertices) > 0 else "Right"
            bones = [s + "Hand", s + "LowerArm"] + [b for b in HUMANOID_BONES if b.startswith(s) and any(
                k in b for k in ("Thumb", "Index", "Middle", "Ring", "Little"))]
            segment_weights(o, bones, sigma=0.006)
        elif o.name.startswith("Boot"):
            s = "Left" if sum(v.co.x for v in o.data.vertices) > 0 else "Right"
            segment_weights(o, [s + "Foot", s + "Toes", s + "LowerLeg"], sigma=0.03)
        else:
            transfer_weights(body, o)
    for o in PARTS["Operator_Uniform"]:
        transfer_weights(body, o)
    for o in PARTS["Operator_Gear"]:
        transfer_weights(body, o, torso_only)
    for g in ("Helmet", "Helmet_Headset", "Face_Glasses", "Face_Mask"):
        for o in PARTS.get(g, []):
            set_weights(o, [{"Head": 1.0} for _ in o.data.vertices])
    for o in PARTS["Head_Balaclava"]:
        ws = []
        for v in o.data.vertices:
            z = v.co.z
            h = min(1.0, max(0.0, (z - 1.545) / 0.05))
            n = 1.0 - h
            u = min(1.0, max(0.0, (1.515 - z) / 0.04))
            ws.append({"Head": h, "Neck": n * (1 - u), "UpperChest": n * u})
        set_weights(o, ws)


def join_groups(arm):
    objs = {}
    for g, lst in PARTS.items():
        o = join(lst)
        o.name = g
        o.data.name = g
        o.parent = arm
        m = o.modifiers.new("Armature", "ARMATURE")
        m.object = arm
        objs[g] = o
    return objs


# ----------------------------------------------------------------------------
# UV atlases + Cycles bake
# ----------------------------------------------------------------------------
ATLASES = {
    "Cloth": ["Operator_Uniform", "Operator_Body", "Head_Balaclava"],
    "Armor": ["Operator_Gear", "Helmet", "Helmet_Headset"],
}


def unwrap(objs):
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    for o in objs:
        o.select_set(True)
        if not o.data.uv_layers:
            o.data.uv_layers.new(name="UVMap")
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(58), island_margin=0.0015, area_weight=0.0,
                             correct_aspect=True, scale_to_bounds=False)
    bpy.ops.uv.pack_islands(rotate=True, margin=0.0025)
    bpy.ops.object.mode_set(mode="OBJECT")


def new_img(name, size, color=True):
    img = bpy.data.images.get(name)
    if img:
        bpy.data.images.remove(img)
    img = bpy.data.images.new(name, size, size, alpha=False, float_buffer=False)
    img.colorspace_settings.name = "sRGB" if color else "Non-Color"
    return img


HIGH_SOURCES = {}   # low object name -> [high-res bake source objects]


def bake_atlas(atlas, objs, size, samples):
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.render.bake.margin = 8
    sc.render.bake.use_clear = True
    if sc.world is None:
        sc.world = bpy.data.worlds.new("World")
    sc.world.light_settings.distance = 0.12
    # per-atlas copies of the bake materials with a target image node
    targets = []
    for o in objs:
        for slot in o.material_slots:
            base = slot.material
            name = f"{base.name}@{atlas}"
            m = bpy.data.materials.get(name)
            if m is None:
                m = base.copy()
                m.name = name
                node = m.node_tree.nodes.new("ShaderNodeTexImage")
                node.name = "BakeTarget"
                targets.append(m)
            slot.material = m
    imgs = {}

    # High-poly sources (cloth-sim garments): objects listed in HIGH_SOURCES
    # are baked selected-to-active from their high-res copies, the rest of
    # the atlas bakes from itself into the same images afterwards.
    hi_pairs = [(o, HIGH_SOURCES[o.name]) for o in objs if HIGH_SOURCES.get(o.name)]
    plain = [o for o in objs if not HIGH_SOURCES.get(o.name)]

    def run(kind, img_name, color, smp, **kw):
        img = new_img(f"{atlas}_{img_name}", size, color)
        if kind == "NORMAL":
            img.generated_color = (0.5, 0.5, 1.0, 1.0)
        for m in targets:
            n = m.node_tree.nodes["BakeTarget"]
            n.image = img
            m.node_tree.nodes.active = n
        sc.cycles.samples = smp
        first = True
        for low, highs in hi_pairs:
            for o in bpy.context.view_layer.objects:
                o.select_set(o in highs or o is low)
            for h in highs:
                h.hide_render = False
            bpy.context.view_layer.objects.active = low
            sc.render.bake.use_clear = first
            bpy.ops.object.bake(type=kind, use_selected_to_active=True, cage_extrusion=0.012,
                                max_ray_distance=0.03, **kw)
            first = False
        if plain:
            for o in bpy.context.view_layer.objects:
                o.select_set(o in plain)
            bpy.context.view_layer.objects.active = plain[0]
            sc.render.bake.use_clear = first
            bpy.ops.object.bake(type=kind, use_selected_to_active=False, **kw)
        sc.render.bake.use_clear = True
        imgs[img_name] = img
        print(f"  baked {atlas} {img_name}")

    run("DIFFUSE", "albedo", True, 1, pass_filter={"COLOR"})
    run("ROUGHNESS", "rough", False, 1)
    run("NORMAL", "normal", False, 1, normal_space="TANGENT")
    run("AO", "ao", False, samples)
    hi_mats = {sl.material for _, hs in hi_pairs for h in hs for sl in h.material_slots if sl.material}
    for m in list(targets) + list(hi_mats):                 # metallic via emission
        m.node_tree.nodes["Principled BSDF"].inputs["Emission Strength"].default_value = 1.0
    run("EMIT", "metal", False, 1)

    def arr(img):
        return np.array(img.pixels[:], dtype=np.float32).reshape(size, size, 4)
    alb, ao, rough, metal = arr(imgs["albedo"]), arr(imgs["ao"]), arr(imgs["rough"]), arr(imgs["metal"])
    aof = 0.30 + 0.70 * ao[..., :1]
    alb[..., :3] *= (0.35 + 0.65 * aof)                    # AO multiplied into albedo (linear-ish)
    orm = np.ones_like(alb)
    orm[..., 0] = ao[..., 0]
    orm[..., 1] = rough[..., 0]
    orm[..., 2] = metal[..., 0]
    os.makedirs(TEX_DIR, exist_ok=True)
    out = {}
    for key, data, color in (("albedo", alb, True), ("orm", orm, False)):
        img = new_img(f"{atlas}_{key}_final", size, color)
        img.pixels = data.ravel()
        out[key] = img
    out["normal"] = imgs["normal"]
    for key, img in out.items():
        img.name = f"warden_{atlas.lower()}_{key}"
        img.filepath_raw = os.path.join(TEX_DIR, img.name + ".png")
        img.file_format = "PNG"
        img.save()
    return out


def final_material(atlas, imgs):
    m = get_mat(atlas)
    nb = NB(m)
    t = nb.t

    def tex(img):
        n = t.nodes.new("ShaderNodeTexImage")
        n.image = img
        return n
    a = tex(imgs["albedo"])
    nb.link(a.outputs["Color"], nb.bsdf.inputs["Base Color"])
    o = tex(imgs["orm"])
    sep = t.nodes.new("ShaderNodeSeparateColor")
    nb.link(o.outputs["Color"], sep.inputs["Color"])
    nb.link(sep.outputs["Green"], nb.bsdf.inputs["Roughness"])
    nb.link(sep.outputs["Blue"], nb.bsdf.inputs["Metallic"])
    nm = tex(imgs["normal"])
    nmap = t.nodes.new("ShaderNodeNormalMap")
    nb.link(nm.outputs["Color"], nmap.inputs["Color"])
    nb.link(nmap.outputs["Normal"], nb.bsdf.inputs["Normal"])
    if atlas == "Armor":
        nb.bsdf.inputs["Specular IOR Level"].default_value = 0.5
    return m


def assign_final(objs, mat):
    for o in objs:
        for p in o.data.polygons:
            p.material_index = 0
        o.data.materials.clear()
        o.data.materials.append(mat)


# ----------------------------------------------------------------------------
# Export + previews
# ----------------------------------------------------------------------------
def export_glb(arm, objs):
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    arm.select_set(True)
    for o in objs.values():
        o.select_set(True)
    bpy.context.view_layer.objects.active = arm
    kw = dict(filepath=OUT_GLB, export_format="GLB", use_selection=True, export_yup=True,
              export_apply=True, export_skins=True, export_materials="EXPORT", export_tangents=True,
              export_animations=False, export_morph=False, export_image_format="JPEG")
    try:
        bpy.ops.export_scene.gltf(export_image_quality=90, **kw)
    except TypeError:
        bpy.ops.export_scene.gltf(**kw)
    print(f"Exported {OUT_GLB} ({os.path.getsize(OUT_GLB) / 1e6:.1f} MB)")


def pose_for_preview(arm):
    """Relaxed ready stance (only for the preview renders)."""
    activate(arm)
    bpy.ops.object.mode_set(mode="POSE")
    from mathutils import Euler

    def rot(bn, world_axis, deg):
        pb = arm.pose.bones[bn]
        b = arm.data.bones[bn].matrix_local.to_3x3()
        r = Matrix.Rotation(math.radians(deg), 3, world_axis)
        pb.rotation_mode = "QUATERNION"
        pb.rotation_quaternion = (b.inverted() @ r @ b).to_quaternion()
    for s, sx in (("Left", 1), ("Right", -1)):
        rot(s + "UpperArm", "Y", sx * 30)
        rot(s + "LowerArm", "X", -20)
        rot(s + "UpperLeg", "Z", sx * 4)
    rot("Head", "Z", -8)
    rot("LeftUpperLeg", "X", 6)
    rot("LeftLowerLeg", "X", -9)
    bpy.ops.object.mode_set(mode="OBJECT")


def render_previews(arm, objs):
    os.makedirs(PREVIEW_DIR, exist_ok=True)
    gi = os.path.join(PREVIEW_DIR, ".gdignore")
    if not os.path.exists(gi):
        open(gi, "w").close()
    keep = set(objs.values())
    for o in bpy.data.objects:                  # only what is exported (no bake sources, no base body)
        if o.type == "MESH" and o not in keep:
            o.hide_render = True
    pose_for_preview(arm)
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 48
    sc.cycles.use_denoising = True
    sc.view_settings.view_transform = "AgX"
    sc.view_settings.look = "AgX - Medium High Contrast"
    sc.render.film_transparent = False
    w = sc.world or bpy.data.worlds.new("World")
    sc.world = w
    w.use_nodes = True
    bg = w.node_tree.nodes.get("Background")
    bg.inputs["Color"].default_value = (0.020, 0.022, 0.026, 1)
    bg.inputs["Strength"].default_value = 1.0
    # ground
    bm = bmesh.new()
    bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=6)
    floor = mesh_from_bm("Floor", bm)
    fm = get_mat("PreviewFloor")
    fnb = NB(fm)
    fcol = fnb.mixc(fnb.noise(3.0, 8.0, 0.65), lin((42, 42, 40)), lin((64, 62, 58)))
    fnb.bump(fnb.noise(40.0, 6.0, 0.6), 0.3, 0.003)
    fnb.finish(fcol, 0.8)
    floor.data.materials.append(fm)

    def area(name, loc, energy, size, color=(1, 1, 1)):
        L = bpy.data.lights.new(name, "AREA")
        L.energy = energy
        L.size = size
        L.color = color
        o = link(bpy.data.objects.new(name, L))
        o.location = loc
        o.rotation_euler = (V(0, 0, 1.2) - V(*loc)).to_track_quat("-Z", "Y").to_euler()
        return o
    area("Key", (-2.2, -2.6, 3.0), 700, 1.6, (1.0, 0.95, 0.88))
    area("Fill", (2.8, -1.5, 1.6), 160, 2.5, (0.80, 0.88, 1.0))
    area("Rim", (1.2, 3.0, 2.6), 650, 1.2, (0.9, 0.95, 1.0))
    area("RimL", (-2.0, 2.6, 2.0), 300, 1.0, (1.0, 0.85, 0.7))
    cam = link(bpy.data.objects.new("PrevCam", bpy.data.cameras.new("PrevCam")))
    sc.camera = cam
    shots = [
        ("front", V(0, -1, 0.0), 0.90, 4.2, 50, (900, 1300)),
        ("three_quarter", V(0.75, -1, 0.02), 0.90, 4.2, 50, (900, 1300)),
        ("back", V(-0.15, 1, 0.0), 0.90, 4.2, 50, (900, 1300)),
        ("closeup", V(0.45, -1, 0.05), 1.48, 1.05, 70, (1100, 1100)),
    ]
    for name, d, tz, dist, lens, (rx, ry) in shots:
        sc.render.resolution_x, sc.render.resolution_y = rx, ry
        cam.data.lens = lens
        tgt = V(0, 0, tz)
        cam.location = tgt + d.normalized() * dist + V(0, 0, 0.12)
        cam.rotation_euler = (tgt - cam.location).to_track_quat("-Z", "Y").to_euler()
        sc.render.filepath = os.path.join(PREVIEW_DIR, f"warden_{name}.jpg")
        sc.render.image_settings.file_format = "JPEG"
        sc.render.image_settings.quality = 90
        bpy.ops.render.render(write_still=True)
        print("Preview", sc.render.filepath)


def geo_test_render():
    """--geo-test: quick Workbench turnaround of the raw geometry."""
    sc = bpy.context.scene
    sc.render.engine = "BLENDER_WORKBENCH"
    sc.display.shading.light = "STUDIO"
    sc.display.shading.color_type = "MATERIAL"
    sc.display.shading.show_cavity = True
    sc.render.resolution_x, sc.render.resolution_y = 700, 1000
    cam = link(bpy.data.objects.new("GeoCam", bpy.data.cameras.new("GeoCam")))
    sc.camera = cam
    cam.data.type = "ORTHO"
    os.makedirs(TEX_DIR, exist_ok=True)
    for name, d, tz, size in (("front", V(0, -1, 0), 0.92, 2.0), ("side", V(1, -0.25, 0), 0.92, 2.0),
                              ("back", V(0, 1, 0), 0.92, 2.0), ("head", V(0.5, -1, 0), 1.6, 0.55),
                              ("hand", V(0.3, -1, 0.2), J["LeftHand"], 0.45), ("shin", V(0.4, -1, 0), V(0.1, 0, 0.35), 0.6), ("boot", V(0.6, -1, 0.25), V(0.18, 0, 0.12), 0.3)):
        cam.data.ortho_scale = size
        tgt = tz if isinstance(tz, Vector) else V(0, 0, tz)
        cam.location = tgt + d.normalized() * 5
        cam.rotation_euler = (tgt - cam.location).to_track_quat("-Z", "Y").to_euler()
        sc.render.filepath = os.path.join(TEX_DIR, f"geo_{name}.png")
        bpy.ops.render.render(write_still=True)
    for o in PARTS.get("Operator_Uniform", []):                  # boot without the pants
        o.hide_render = True
    cam.data.ortho_scale = 0.3
    tgt = V(0.18, 0, 0.12)
    cam.location = tgt + V(0.6, -1, 0.25).normalized() * 5
    cam.rotation_euler = (tgt - cam.location).to_track_quat("-Z", "Y").to_euler()
    sc.render.filepath = os.path.join(TEX_DIR, "geo_boot_bare.png")
    bpy.ops.render.render(write_still=True)
    # finger-joint check: base hand (wire-ish) + joint spheres
    for o in bpy.context.view_layer.objects:
        o.hide_render = True
    base = bpy.data.objects["Base_Body"]
    base.hide_render = False
    for k, p in J.items():
        if k.startswith("Left") and any(f in k for f in ("Thumb", "Index", "Middle", "Ring", "Little", "Hand")):
            bm = bmesh.new()
            bmesh.ops.create_icosphere(bm, subdivisions=1, radius=0.004)
            sp = mesh_from_bm("J_" + k, bm)
            sp.location = p
            sp.show_in_front = True
    sc.display.shading.show_xray = True
    sc.display.shading.xray_alpha = 0.35
    cam.data.ortho_scale = 0.3
    for name, d in (("bones_top", V(0.3, -0.4, 1)), ("bones_front", V(0.2, -1, 0.1))):
        tgt = J["LeftHand"] + (J["LeftMiddleProximal"] - J["LeftHand"])
        cam.location = tgt + d.normalized() * 3
        cam.rotation_euler = (tgt - cam.location).to_track_quat("-Z", "Y").to_euler()
        sc.render.filepath = os.path.join(TEX_DIR, f"geo_{name}.png")
        bpy.ops.render.render(write_still=True)


def main():
    clear_scene()
    body = build_geometry()
    if "--geo-test" in ARGS:
        build_materials()
        for g, lst in PARTS.items():
            print(f"  {g}: {sum(tri_count(o) for o in lst)} tris")
            if g == "Operator_Body":
                agg = {}
                for o in lst:
                    k = o.name.split(".")[0].split("_")[0]
                    agg[k] = agg.get(k, 0) + tri_count(o)
                print("    ", agg)
        for o in bpy.data.objects:
            if o and o.type == "MESH" and not o.hide_render:
                ws = [o.matrix_world @ v.co for v in o.data.vertices]
                zs = [w.z for w in ws] or [1.0]
                ys = [w.y for w in ws] or [0.0]
                if min(zs) < 0.12 and not o.name.startswith("Boot"):
                    print(f"  LOW {o.name} z {min(zs):.3f}..{max(zs):.3f} y {min(ys):.3f}..{max(ys):.3f}")
        geo_test_render()
        return
    build_materials()
    arm = create_armature()
    rig_parts(arm, body)
    objs = join_groups(arm)
    tri = 0
    for n, o in objs.items():
        t = sum(len(p.vertices) - 2 for p in o.data.polygons)
        tri += t
        print(f"  {n}: {t} tris")
    print(f"  TOTAL {tri} tris")
    for atlas, names in ATLASES.items():
        group = [objs[n] for n in names]
        unwrap(group)
        if DO_BAKE:
            imgs = bake_atlas(atlas, group, TEX, SAMPLES)
            assign_final(group, final_material(atlas, imgs))
    export_glb(arm, objs)
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(TEX_DIR, "operator_warden.blend"))
    if DO_PREVIEWS:
        render_previews(arm, objs)


if __name__ == "__main__":
    main()

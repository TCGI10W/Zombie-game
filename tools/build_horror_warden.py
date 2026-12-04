"""Build THE LAMPLIGHTER (horror_warden.glb) -- the HORROR-mode stalker.

A real armature-skinned character with baked animation actions:
  bones (18): Hips, Spine, Chest, Head, Jaw, UpperArmL/R, ForearmL/R, HandL/R,
              ThighL/R, ShinL/R, FootL/R, Lantern (child of HandR)
  actions:    idle, stalk, advance, windup, lunge, drag, stun, death, spawn

Convention (matches the rest of the repo):
  +Y forward in Blender  ->  -Z forward in Godot
  +Z up                  ->  +Y up in Godot
  -X = Left (L), +X = Right (R), ground at Z = 0

Usage:
    "D:\\blender.exe" -b --factory-startup -P tools/build_horror_warden.py
"""

import math
import os
import sys

import bmesh
import bpy
import numpy as np
from mathutils import Euler, Matrix, Quaternion, Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sculpt_kit_v7 import (  # noqa: E402
    add_pivot,
    assign_mat,
    auto_uv,
    clear_scene,
    loft_anatomical,
    loft_open_arc,
    make_mat,
    neon_mat,
    parent_keep_world,
    prim_mesh,
    seg_limb,
    spline_tube,
)

OUT_GLB = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                       "assets", "models", "horror_warden.glb")

# ---------------------------------------------------------------------------
# Skeleton definition (Blender armature space, Z up, +Y forward)
# A 2.35 m gaunt figure: very long legs, narrow chest, arms that hang to the knees.
# ---------------------------------------------------------------------------
BONES = [
    # name, parent, head, tail
    ("Hips", None, (0.0, 0.0, 1.30), (0.0, 0.0, 1.42)),
    ("Spine", "Hips", (0.0, 0.0, 1.42), (0.0, 0.01, 1.64)),
    ("Chest", "Spine", (0.0, 0.01, 1.64), (0.0, 0.02, 1.96)),
    ("Head", "Chest", (0.0, 0.03, 2.02), (0.0, 0.04, 2.28)),
    ("Jaw", "Head", (0.0, 0.08, 2.06), (0.0, 0.15, 2.00)),
]
for sx, nm in ((-1.0, "L"), (1.0, "R")):
    BONES += [
        ("UpperArm" + nm, "Chest", (sx * 0.20, 0.02, 1.93), (sx * 0.24, 0.03, 1.50)),
        ("Forearm" + nm, "UpperArm" + nm, (sx * 0.24, 0.03, 1.50), (sx * 0.25, 0.06, 1.06)),
        ("Hand" + nm, "Forearm" + nm, (sx * 0.25, 0.06, 1.06), (sx * 0.25, 0.09, 0.84)),
        ("Thigh" + nm, "Hips", (sx * 0.105, 0.0, 1.28), (sx * 0.11, 0.01, 0.70)),
        ("Shin" + nm, "Thigh" + nm, (sx * 0.11, 0.01, 0.70), (sx * 0.11, 0.0, 0.11)),
        ("Foot" + nm, "Shin" + nm, (sx * 0.11, 0.0, 0.11), (sx * 0.11, 0.20, 0.02)),
    ]
BONES.append(("Lantern", "HandR", (0.25, 0.10, 0.84), (0.25, 0.10, 0.60)))

BONE_NAMES = [b[0] for b in BONES]
BONE_IDX = {n: i for i, n in enumerate(BONE_NAMES)}
BONE_PARENT = {b[0]: b[1] for b in BONES}

# Which bones each tagged mesh may be weighted to (prevents cross-bleed).
ALLOWED = {
    "Hips": ["Hips", "Spine", "ThighL", "ThighR"],
    "Spine": ["Hips", "Spine", "Chest"],
    "Chest": ["Spine", "Chest"],
    "Head": ["Head"],
    "Jaw": ["Jaw"],
    "UpperArmL": ["UpperArmL", "ForearmL", "HandL"],
    "ForearmL": ["UpperArmL", "ForearmL", "HandL"],
    "HandL": ["ForearmL", "HandL"],
    "UpperArmR": ["UpperArmR", "ForearmR", "HandR"],
    "ForearmR": ["UpperArmR", "ForearmR", "HandR"],
    "HandR": ["ForearmR", "HandR"],
    "ThighL": ["ThighL", "ShinL", "FootL"],
    "ShinL": ["ThighL", "ShinL", "FootL"],
    "FootL": ["ShinL", "FootL"],
    "ThighR": ["ThighR", "ShinR", "FootR"],
    "ShinR": ["ThighR", "ShinR", "FootR"],
    "FootR": ["ShinR", "FootR"],
    "Lantern": ["Lantern"],
    # The long coat has to follow the legs as well as the torso.
    "Coat": ["Hips", "Spine", "Chest", "ThighL", "ThighR", "ShinL", "ShinR"],
    "Collar": ["Chest", "Spine"],
}


# ---------------------------------------------------------------------------
# Geometry
# ---------------------------------------------------------------------------
def build_geometry():
    m_skin = make_mat("WardenSkin", (0.40, 0.40, 0.36, 1), roughness=0.68,
                      tex_prefix="necrotic_flesh", contrast=1.45)
    m_coat = make_mat("WardenCoat", (0.09, 0.09, 0.10, 1), roughness=0.90,
                      tex_prefix="fabric", normal_strength=1.4, contrast=1.5)
    m_wrap = make_mat("WardenWrap", (0.46, 0.42, 0.34, 1), roughness=0.92,
                      tex_prefix="burlap", normal_strength=1.3, contrast=1.4)
    m_iron = make_mat("WardenIron", (0.20, 0.19, 0.18, 1), metallic=0.82, roughness=0.46,
                      tex_prefix="rusted_metal", contrast=1.4)
    m_bone = make_mat("WardenBone", (0.72, 0.68, 0.56, 1), roughness=0.52)
    m_glow = neon_mat("WardenEmber", (1.0, 0.46, 0.12), strength=9.0, roughness=0.2)
    m_eye = neon_mat("WardenEye", (0.95, 0.96, 0.88), strength=14.0, roughness=0.1)

    piv = {}
    for name in BONE_NAMES:
        piv[name] = add_pivot(name, BONES[BONE_IDX[name]][2])
    for extra in ("Coat", "Collar"):
        piv[extra] = add_pivot(extra, (0.0, 0.0, 0.0))

    # ---- torso: narrow, hunched ribcage over a starved waist -----------------
    loft_anatomical("WardenTorso", [
        ((0.0, 0.00, 1.24), 0.150, 0.105, 0.110),
        ((0.0, 0.00, 1.34), 0.165, 0.115, 0.120),
        ((0.0, 0.01, 1.48), 0.120, 0.090, 0.100),
        ((0.0, 0.02, 1.62), 0.135, 0.105, 0.115),
        ((0.0, 0.03, 1.76), 0.185, 0.135, 0.140),
        ((0.0, 0.04, 1.88), 0.205, 0.135, 0.145),
        ((0.0, 0.03, 1.97), 0.150, 0.100, 0.115),
        ((0.0, 0.03, 2.02), 0.070, 0.062, 0.070),
    ], mat=m_skin, parent=piv["Chest"], segs=22)

    # Ribs showing through the skin (purely visual silhouette detail)
    for k in range(4):
        z = 1.66 + 0.058 * k
        w = 0.150 + 0.012 * k
        for sx in (-1.0, 1.0):
            spline_tube("WardenRib_%d_%s" % (k, "L" if sx < 0 else "R"), [
                (sx * 0.03, 0.118, z + 0.02),
                (sx * w * 0.72, 0.105, z + 0.012),
                (sx * w, 0.035, z),
                (sx * w * 0.82, -0.055, z - 0.01),
            ], radius=0.011, mat=m_bone, parent=piv["Chest"], segs=8)

    # ---- neck + head ---------------------------------------------------------
    loft_anatomical("WardenNeck", [
        ((0.0, 0.03, 1.96), 0.062, 0.058, 0.062),
        ((0.0, 0.035, 2.03), 0.048, 0.046, 0.050),
        ((0.0, 0.04, 2.08), 0.050, 0.050, 0.052),
    ], mat=m_skin, parent=piv["Chest"], segs=14)

    # Long, narrow skull with a heavy brow and a sunken face
    loft_anatomical("WardenSkull", [
        ((0.0, 0.045, 2.06), 0.070, 0.085, 0.070),
        ((0.0, 0.050, 2.11), 0.088, 0.105, 0.088),
        ((0.0, 0.050, 2.17), 0.094, 0.112, 0.098),
        ((0.0, 0.045, 2.23), 0.090, 0.105, 0.100),
        ((0.0, 0.040, 2.28), 0.066, 0.078, 0.080),
        ((0.0, 0.035, 2.31), 0.030, 0.036, 0.040),
    ], mat=m_skin, parent=piv["Head"], segs=20)

    # Sackcloth hood pulled over the skull, torn at the hem
    loft_anatomical("WardenHood", [
        ((0.0, 0.035, 1.95), 0.165, 0.150, 0.170),
        ((0.0, 0.040, 2.04), 0.140, 0.135, 0.160),
        ((0.0, 0.045, 2.14), 0.128, 0.140, 0.155),
        ((0.0, 0.040, 2.25), 0.118, 0.128, 0.148),
        ((0.0, 0.030, 2.34), 0.085, 0.092, 0.118),
        ((0.0, 0.015, 2.40), 0.030, 0.030, 0.055),
    ], mat=m_wrap, parent=piv["Head"], segs=20, open_shell_thickness=0.012,
        tear_end_amp=0.05, tear_seed=3)

    # Glowing eye slits + a hinged lower jaw
    for sx in (-1.0, 1.0):
        prim_mesh("WardenEye_%s" % ("L" if sx < 0 else "R"), kind="SPHERE",
                  center=(sx * 0.043, 0.148, 2.185), size=(0.030, 0.014, 0.012),
                  mat=m_eye, parent=piv["Head"], verts=10)
    loft_anatomical("WardenJaw", [
        ((0.0, 0.060, 2.075), 0.066, 0.070, 0.040),
        ((0.0, 0.105, 2.045), 0.060, 0.060, 0.040),
        ((0.0, 0.150, 2.020), 0.040, 0.040, 0.030),
    ], mat=m_skin, parent=piv["Jaw"], segs=14)
    for i in range(7):
        tx = -0.036 + 0.012 * i
        prim_mesh("WardenTooth_%d" % i, kind="CONE",
                  center=(tx, 0.150 - abs(tx) * 0.5, 2.052), size=(0.010, 0.010, 0.030),
                  rot=(math.pi, 0, 0), mat=m_bone, parent=piv["Jaw"], verts=6)

    # ---- long tattered coat --------------------------------------------------
    loft_open_arc("WardenCoat", [
        {"pos": (0.0, 0.00, 0.42), "rx": 0.300, "ry_f": 0.235, "ry_b": 0.275},
        {"pos": (0.0, 0.00, 0.72), "rx": 0.270, "ry_f": 0.215, "ry_b": 0.250},
        {"pos": (0.0, 0.00, 1.05), "rx": 0.235, "ry_f": 0.190, "ry_b": 0.215},
        {"pos": (0.0, 0.00, 1.36), "rx": 0.205, "ry_f": 0.165, "ry_b": 0.185},
        {"pos": (0.0, 0.01, 1.62), "rx": 0.215, "ry_f": 0.165, "ry_b": 0.180},
        {"pos": (0.0, 0.02, 1.86), "rx": 0.245, "ry_f": 0.170, "ry_b": 0.185},
        {"pos": (0.0, 0.02, 1.98), "rx": 0.215, "ry_f": 0.150, "ry_b": 0.165},
    ], default_gap_deg=44.0, mat=m_coat, parent=piv["Coat"], segs=26,
        thickness=0.014, tear_end_amp=0.0, tear_seed=7, subsurf=1)

    # High collar
    loft_open_arc("WardenCollar", [
        {"pos": (0.0, 0.03, 1.90), "rx": 0.200, "ry_f": 0.145, "ry_b": 0.165},
        {"pos": (0.0, 0.03, 2.00), "rx": 0.180, "ry_f": 0.140, "ry_b": 0.165},
        {"pos": (0.0, 0.03, 2.09), "rx": 0.165, "ry_f": 0.140, "ry_b": 0.170},
    ], default_gap_deg=64.0, mat=m_coat, parent=piv["Collar"], segs=22,
        thickness=0.012, tear_end_amp=0.03, tear_seed=11)

    # ---- arms: absurdly long, thin, hands to the knees ------------------------
    for sx, nm in ((-1.0, "L"), (1.0, "R")):
        side = "L" if sx < 0 else "R"
        loft_anatomical("WardenUpperArm" + side, [
            ((sx * 0.205, 0.02, 1.95), 0.066, 0.062, 0.066),
            ((sx * 0.215, 0.02, 1.82), 0.056, 0.054, 0.058),
            ((sx * 0.232, 0.03, 1.62), 0.045, 0.044, 0.046),
            ((sx * 0.240, 0.03, 1.50), 0.043, 0.042, 0.044),
        ], mat=m_skin, parent=piv["UpperArm" + side], segs=14)
        loft_anatomical("WardenForearm" + side, [
            ((sx * 0.240, 0.03, 1.52), 0.044, 0.042, 0.044),
            ((sx * 0.244, 0.04, 1.36), 0.040, 0.038, 0.040),
            ((sx * 0.248, 0.05, 1.18), 0.031, 0.030, 0.032),
            ((sx * 0.250, 0.06, 1.06), 0.028, 0.027, 0.029),
        ], mat=m_skin, parent=piv["Forearm" + side], segs=14)
        # Hand: palm + five long fingers
        loft_anatomical("WardenPalm" + side, [
            ((sx * 0.250, 0.060, 1.07), 0.030, 0.022, 0.024),
            ((sx * 0.250, 0.070, 0.99), 0.044, 0.022, 0.024),
            ((sx * 0.250, 0.078, 0.93), 0.042, 0.020, 0.022),
        ], mat=m_skin, parent=piv["Hand" + side], segs=12)
        for fi in range(5):
            fx = sx * (0.250 + (fi - 2) * 0.016)
            fy = 0.080 + (0.016 if fi == 0 else 0.0)
            ln = 0.20 if fi == 0 else 0.235 - abs(fi - 2) * 0.012
            spline_tube("WardenFinger%s_%d" % (side, fi), [
                (fx, fy, 0.935),
                (fx, fy + 0.030, 0.935 - ln * 0.45),
                (fx, fy + 0.020, 0.935 - ln * 0.80),
                (fx, fy - 0.012, 0.935 - ln),
            ], radius=0.0085, mat=m_skin, parent=piv["Hand" + side], segs=8)
        # Coat sleeve cuff
        loft_open_arc("WardenCuff" + side, [
            {"pos": (sx * 0.238, 0.03, 1.58), "rx": 0.062, "ry_f": 0.060, "ry_b": 0.062},
            {"pos": (sx * 0.246, 0.05, 1.36), "rx": 0.056, "ry_f": 0.054, "ry_b": 0.056},
            {"pos": (sx * 0.250, 0.06, 1.14), "rx": 0.050, "ry_f": 0.048, "ry_b": 0.050},
        ], default_gap_deg=20.0, mat=m_coat, parent=piv["Forearm" + side], segs=16,
            thickness=0.010, tear_end_amp=0.0, tear_seed=5)

    # ---- legs ---------------------------------------------------------------
    for sx, nm in ((-1.0, "L"), (1.0, "R")):
        side = "L" if sx < 0 else "R"
        loft_anatomical("WardenThigh" + side, [
            ((sx * 0.105, 0.00, 1.30), 0.086, 0.090, 0.094),
            ((sx * 0.108, 0.00, 1.12), 0.076, 0.080, 0.082),
            ((sx * 0.110, 0.01, 0.88), 0.060, 0.062, 0.062),
            ((sx * 0.110, 0.01, 0.70), 0.054, 0.056, 0.054),
        ], mat=m_skin, parent=piv["Thigh" + side], segs=16)
        loft_anatomical("WardenShin" + side, [
            ((sx * 0.110, 0.01, 0.72), 0.054, 0.054, 0.058),
            ((sx * 0.110, 0.00, 0.52), 0.050, 0.046, 0.060),
            ((sx * 0.110, 0.00, 0.30), 0.036, 0.034, 0.040),
            ((sx * 0.110, 0.00, 0.11), 0.032, 0.032, 0.034),
        ], mat=m_skin, parent=piv["Shin" + side], segs=14)
        loft_anatomical("WardenFoot" + side, [
            ((sx * 0.110, -0.055, 0.045), 0.040, 0.045, 0.040),
            ((sx * 0.110, 0.020, 0.050), 0.046, 0.052, 0.044),
            ((sx * 0.110, 0.110, 0.038), 0.046, 0.038, 0.034),
            ((sx * 0.110, 0.200, 0.022), 0.034, 0.022, 0.020),
        ], mat=m_skin, parent=piv["Foot" + side], segs=14)
        # Wrapped shins
        loft_anatomical("WardenShinWrap" + side, [
            ((sx * 0.110, 0.00, 0.58), 0.058, 0.056, 0.066),
            ((sx * 0.110, 0.00, 0.36), 0.046, 0.044, 0.050),
            ((sx * 0.110, 0.00, 0.16), 0.042, 0.042, 0.044),
        ], mat=m_wrap, parent=piv["Shin" + side], segs=14)

    # ---- the dead lantern (right hand) --------------------------------------
    prim_mesh("WardenLanternCage", kind="CYLINDER", center=(0.25, 0.10, 0.66),
              size=(0.115, 0.115, 0.19), mat=m_iron, parent=piv["Lantern"], verts=10)
    prim_mesh("WardenLanternCap", kind="CONE", center=(0.25, 0.10, 0.79),
              size=(0.15, 0.15, 0.09), mat=m_iron, parent=piv["Lantern"], verts=10)
    prim_mesh("WardenLanternBase", kind="CYLINDER", center=(0.25, 0.10, 0.555),
              size=(0.14, 0.14, 0.03), mat=m_iron, parent=piv["Lantern"], verts=10)
    prim_mesh("WardenLanternEmber", kind="SPHERE", center=(0.25, 0.10, 0.66),
              size=(0.075, 0.075, 0.10), mat=m_glow, parent=piv["Lantern"], verts=12)
    spline_tube("WardenLanternBail", [
        (0.205, 0.10, 0.78), (0.225, 0.10, 0.86), (0.25, 0.10, 0.885), (0.275, 0.10, 0.86),
        (0.295, 0.10, 0.78),
    ], radius=0.007, mat=m_iron, parent=piv["Lantern"], segs=8)

    # ---- a ring of rusted keys on the belt ----------------------------------
    for k in range(6):
        a = k * (math.tau / 6.0)
        prim_mesh("WardenKey_%d" % k, kind="CUBE",
                  center=(0.10 * math.cos(a), 0.02 + 0.10 * math.sin(a), 1.24),
                  size=(0.012, 0.006, 0.09), rot=(0, 0, a), mat=m_iron,
                  parent=piv["Hips"], verts=8)

    return piv


# ---------------------------------------------------------------------------
# Skinning: tag every mesh by its pivot, then blend weights along the allowed
# bone chain by distance to the bone segments.
# ---------------------------------------------------------------------------
def ancestor_tag(obj):
    p = obj.parent
    while p is not None:
        if p.name in ALLOWED:
            return p.name
        p = p.parent
    return "Chest"


def skin_all(piv):
    bpy.context.view_layer.update()
    segs_a = np.array([b[2] for b in BONES], np.float32)
    segs_b = np.array([b[3] for b in BONES], np.float32)

    mesh_objs = [o for o in list(bpy.data.objects) if o.type == "MESH"]
    tags = {o: ancestor_tag(o) for o in mesh_objs}

    for o in mesh_objs:
        tag = tags[o]
        mw = o.matrix_world.copy()
        o.parent = None
        o.matrix_world = mw
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.select_all(action="DESELECT")
        o.select_set(True)
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

        allowed = ALLOWED.get(tag, ["Spine", "Chest"])
        for bn in BONE_NAMES:
            if bn not in o.vertex_groups:
                o.vertex_groups.new(name=bn)

        if len(allowed) == 1:
            o.vertex_groups[allowed[0]].add(list(range(len(o.data.vertices))), 1.0, "REPLACE")
            continue

        idxs = [BONE_IDX[bn] for bn in allowed]
        A = segs_a[idxs]
        B = segs_b[idxs]
        AB = B - A
        AB_len2 = np.maximum(np.sum(AB * AB, axis=1), 1e-6)

        nv = len(o.data.vertices)
        vco = np.empty(nv * 3, np.float32)
        o.data.vertices.foreach_get("co", vco)
        vco = vco.reshape(-1, 3)

        diff = vco[:, None, :] - A[None, :, :]
        t = np.clip(np.sum(diff * AB[None, :, :], axis=2) / AB_len2[None, :], 0.0, 1.0)
        closest = A[None, :, :] + t[:, :, None] * AB[None, :, :]
        dist = np.linalg.norm(vco[:, None, :] - closest, axis=2)

        sigma = 0.075 if tag in ("Coat",) else 0.062
        weights = np.exp(-((dist / sigma) ** 2))
        w_sum = np.maximum(np.sum(weights, axis=1, keepdims=True), 1e-8)
        weights /= w_sum

        for k_local, bn in enumerate(allowed):
            vg = o.vertex_groups[bn]
            w_col = weights[:, k_local]
            for vi in np.where(w_col > 0.01)[0]:
                vg.add([int(vi)], float(w_col[vi]), "REPLACE")

    # Join into one skinned body
    bpy.ops.object.select_all(action="DESELECT")
    for o in mesh_objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = mesh_objs[0]
    if len(mesh_objs) > 1:
        bpy.ops.object.join()
    body = mesh_objs[0]
    body.name = "WardenBody"

    for emp in list(bpy.data.objects):
        if emp.type == "EMPTY":
            bpy.data.objects.remove(emp, do_unlink=True)

    arm_data = bpy.data.armatures.new("WardenArmature")
    rig = bpy.data.objects.new("Warden", arm_data)
    bpy.context.collection.objects.link(rig)
    bpy.context.view_layer.objects.active = rig
    bpy.ops.object.mode_set(mode="EDIT")
    eb = arm_data.edit_bones
    for bname, pname, head, tail in BONES:
        b = eb.new(bname)
        b.head = head
        b.tail = tail
        b.roll = 0.0
        b.use_connect = False
        if pname:
            b.parent = eb[pname]
    bpy.ops.object.mode_set(mode="OBJECT")

    body.parent = rig
    mod = body.modifiers.new("Armature", "ARMATURE")
    mod.object = rig
    return rig, body


# ---------------------------------------------------------------------------
# Animation: pose bones from armature-space rotations about each bone's head.
# ---------------------------------------------------------------------------
class Poser:
    def __init__(self, rig):
        self.rig = rig
        self.rest = {b.name: b.matrix_local.copy() for b in rig.data.bones}
        self.head = {b.name: b.head_local.copy() for b in rig.data.bones}
        for pb in rig.pose.bones:
            pb.rotation_mode = "QUATERNION"

    def apply(self, bone, rot_deg=(0.0, 0.0, 0.0), offset=None):
        """rot_deg = (pitch about +X, yaw about +Z, roll about +Y) in armature space."""
        pb = self.rig.pose.bones[bone]
        rest = self.rest[bone]
        h = self.head[bone]
        rx, ry, rz = (math.radians(v) for v in rot_deg)
        R = (Matrix.Rotation(rz, 4, "Z") @ Matrix.Rotation(ry, 4, "Y") @ Matrix.Rotation(rx, 4, "X"))
        M = Matrix.Translation(h) @ R @ Matrix.Translation(-h)
        if offset is not None:
            M = Matrix.Translation(Vector(offset)) @ M
        pb.matrix_basis = rest.inverted() @ M @ rest

    def key(self, frame, bones):
        for b in bones:
            pb = self.rig.pose.bones[b]
            pb.keyframe_insert("rotation_quaternion", frame=frame)
            pb.keyframe_insert("location", frame=frame)


def _walk_cycle(poser, action, frames, stride_deg, lean, bob, arm_swing, head_tilt):
    """Generic two-step walk. frames = total loop length."""
    for f in range(0, frames + 1, max(1, frames // 8)):
        ph = (f / float(frames)) * math.tau
        s = math.sin(ph)
        c = math.cos(ph)
        poser.apply("Hips", (lean, 0.0, 0.0), (0.0, 0.0, bob * c))
        poser.apply("Spine", (lean * 0.6, 0.0, 4.0 * s))
        poser.apply("Chest", (lean * 0.5, 0.0, 6.0 * s))
        poser.apply("Head", (-lean * 0.8 + head_tilt, 0.0, -8.0 * s))
        poser.apply("ThighL", (-stride_deg * s, 0.0, 0.0))
        poser.apply("ShinL", (max(0.0, stride_deg * 0.9 * c) + 4.0, 0.0, 0.0))
        poser.apply("FootL", (stride_deg * 0.35 * s, 0.0, 0.0))
        poser.apply("ThighR", (stride_deg * s, 0.0, 0.0))
        poser.apply("ShinR", (max(0.0, -stride_deg * 0.9 * c) + 4.0, 0.0, 0.0))
        poser.apply("FootR", (-stride_deg * 0.35 * s, 0.0, 0.0))
        poser.apply("UpperArmL", (arm_swing * s + 6.0, 0.0, 0.0))
        poser.apply("ForearmL", (-14.0 - 8.0 * abs(s), 0.0, 0.0))
        poser.apply("UpperArmR", (-arm_swing * 0.35 * s - 16.0, 0.0, 0.0))
        poser.apply("ForearmR", (-34.0, 0.0, 0.0))
        poser.apply("HandR", (0.0, 0.0, 0.0))
        poser.apply("Lantern", (-18.0 + 10.0 * c, 0.0, 6.0 * s))
        poser.apply("UpperArmL", (arm_swing * s + 6.0, 0.0, 0.0))
        poser.key(f, ["Hips", "Spine", "Chest", "Head", "ThighL", "ShinL", "FootL",
                      "ThighR", "ShinR", "FootR", "UpperArmL", "ForearmL",
                      "UpperArmR", "ForearmR", "HandR", "Lantern"])


def author_actions(rig):
    poser = Poser(rig)
    rig.animation_data_create()
    out = {}

    def new_action(name):
        act = bpy.data.actions.new(name)
        act.use_fake_user = True
        rig.animation_data.action = act
        out[name] = act
        return act

    # ---- idle: slow sway, lantern arm hanging, head cocked -------------------
    new_action("idle")
    for f in range(0, 121, 12):
        ph = (f / 120.0) * math.tau
        s, c = math.sin(ph), math.cos(ph)
        poser.apply("Hips", (0.0, 0.0, 0.0), (0.0, 0.0, 0.012 * c))
        poser.apply("Spine", (3.0 + 1.5 * c, 0.0, 2.0 * s))
        poser.apply("Chest", (4.0 + 2.0 * c, 0.0, 3.0 * s))
        poser.apply("Head", (6.0, 0.0, 26.0 + 5.0 * s))
        poser.apply("Jaw", (3.0 + 3.0 * c, 0.0, 0.0))
        poser.apply("UpperArmL", (4.0 * s, 0.0, 0.0))
        poser.apply("ForearmL", (-10.0, 0.0, 0.0))
        poser.apply("UpperArmR", (-12.0, 0.0, 0.0))
        poser.apply("ForearmR", (-30.0 + 4.0 * c, 0.0, 0.0))
        poser.apply("Lantern", (-16.0 + 6.0 * s, 0.0, 5.0 * c))
        poser.apply("ThighL", (-2.0, 0.0, 0.0))
        poser.apply("ThighR", (2.0, 0.0, 0.0))
        poser.key(f, BONE_NAMES)

    # ---- stalk: slow creeping walk ------------------------------------------
    new_action("stalk")
    _walk_cycle(poser, out["stalk"], 64, 20.0, 6.0, 0.02, 8.0, 14.0)

    # ---- advance: faster, hunched -------------------------------------------
    new_action("advance")
    _walk_cycle(poser, out["advance"], 40, 32.0, 12.0, 0.035, 16.0, 4.0)

    # ---- windup: the telegraph (both arms rise, body rears back) ------------
    new_action("windup")
    keys = [
        (0, 0.0), (10, 0.35), (22, 0.80), (30, 1.0), (36, 1.0),
    ]
    for f, k in keys:
        poser.apply("Hips", (-8.0 * k, 0.0, 0.0), (0.0, -0.06 * k, -0.05 * k))
        poser.apply("Spine", (-10.0 * k, 0.0, 0.0))
        poser.apply("Chest", (-14.0 * k, 0.0, 0.0))
        poser.apply("Head", (18.0 * k, 0.0, 0.0))
        poser.apply("Jaw", (22.0 * k, 0.0, 0.0))
        poser.apply("UpperArmL", (-110.0 * k, 0.0, -18.0 * k))
        poser.apply("ForearmL", (-40.0 * k, 0.0, 0.0))
        poser.apply("UpperArmR", (-118.0 * k, 0.0, 18.0 * k))
        poser.apply("ForearmR", (-36.0 * k, 0.0, 0.0))
        poser.apply("Lantern", (-30.0 * k, 0.0, 0.0))
        poser.apply("ThighL", (10.0 * k, 0.0, 0.0))
        poser.apply("ShinL", (14.0 * k, 0.0, 0.0))
        poser.apply("ThighR", (-14.0 * k, 0.0, 0.0))
        poser.apply("ShinR", (10.0 * k, 0.0, 0.0))
        poser.key(f, BONE_NAMES)

    # ---- lunge: the strike ---------------------------------------------------
    new_action("lunge")
    for f, k in [(0, 0.0), (4, 0.6), (8, 1.0), (14, 0.85), (20, 0.0)]:
        poser.apply("Hips", (16.0 * k, 0.0, 0.0), (0.0, 0.16 * k, -0.10 * k))
        poser.apply("Spine", (20.0 * k, 0.0, 0.0))
        poser.apply("Chest", (22.0 * k, 0.0, 0.0))
        poser.apply("Head", (-24.0 * k, 0.0, 0.0))
        poser.apply("Jaw", (30.0 * k, 0.0, 0.0))
        poser.apply("UpperArmL", (-52.0 * k, 0.0, 8.0 * k))
        poser.apply("ForearmL", (-8.0 * k, 0.0, 0.0))
        poser.apply("UpperArmR", (-58.0 * k, 0.0, -8.0 * k))
        poser.apply("ForearmR", (-6.0 * k, 0.0, 0.0))
        poser.apply("Lantern", (20.0 * k, 0.0, 0.0))
        poser.apply("ThighL", (-34.0 * k, 0.0, 0.0))
        poser.apply("ShinL", (30.0 * k, 0.0, 0.0))
        poser.apply("ThighR", (26.0 * k, 0.0, 0.0))
        poser.apply("ShinR", (18.0 * k, 0.0, 0.0))
        poser.key(f, BONE_NAMES)

    # ---- drag: hauling the victim backwards ---------------------------------
    new_action("drag")
    for f in range(0, 41, 8):
        ph = (f / 40.0) * math.tau
        s, c = math.sin(ph), math.cos(ph)
        poser.apply("Hips", (-12.0, 0.0, 0.0), (0.0, -0.05 * c, -0.04))
        poser.apply("Spine", (-8.0, 0.0, 4.0 * s))
        poser.apply("Chest", (-6.0, 0.0, 5.0 * s))
        poser.apply("Head", (-18.0, 0.0, -6.0 * s))
        poser.apply("Jaw", (16.0, 0.0, 0.0))
        poser.apply("UpperArmL", (-46.0, 0.0, 14.0))
        poser.apply("ForearmL", (-20.0, 0.0, 0.0))
        poser.apply("UpperArmR", (-46.0, 0.0, -14.0))
        poser.apply("ForearmR", (-20.0, 0.0, 0.0))
        poser.apply("Lantern", (10.0, 0.0, 8.0 * s))
        poser.apply("ThighL", (-22.0 * s, 0.0, 0.0))
        poser.apply("ShinL", (16.0 + 10.0 * c, 0.0, 0.0))
        poser.apply("ThighR", (22.0 * s, 0.0, 0.0))
        poser.apply("ShinR", (16.0 - 10.0 * c, 0.0, 0.0))
        poser.key(f, BONE_NAMES)

    # ---- stun: recoils, arms shielding the face -----------------------------
    new_action("stun")
    for f, k in [(0, 0.0), (5, 1.0), (16, 0.9), (26, 0.45), (34, 0.0)]:
        poser.apply("Hips", (-16.0 * k, 0.0, 0.0), (0.0, -0.14 * k, -0.06 * k))
        poser.apply("Spine", (-14.0 * k, 0.0, 0.0))
        poser.apply("Chest", (-18.0 * k, 0.0, 0.0))
        poser.apply("Head", (26.0 * k, 0.0, 20.0 * k))
        poser.apply("Jaw", (34.0 * k, 0.0, 0.0))
        poser.apply("UpperArmL", (-84.0 * k, 0.0, 30.0 * k))
        poser.apply("ForearmL", (-70.0 * k, 0.0, 0.0))
        poser.apply("UpperArmR", (-84.0 * k, 0.0, -30.0 * k))
        poser.apply("ForearmR", (-70.0 * k, 0.0, 0.0))
        poser.apply("Lantern", (40.0 * k, 0.0, 0.0))
        poser.apply("ThighL", (16.0 * k, 0.0, 0.0))
        poser.apply("ShinL", (22.0 * k, 0.0, 0.0))
        poser.apply("ThighR", (8.0 * k, 0.0, 0.0))
        poser.apply("ShinR", (20.0 * k, 0.0, 0.0))
        poser.key(f, BONE_NAMES)

    # ---- death: collapses to the floor --------------------------------------
    new_action("death")
    for f, k in [(0, 0.0), (8, 0.30), (18, 0.65), (28, 0.92), (36, 1.0)]:
        poser.apply("Hips", (0.0, 0.0, 0.0), (0.0, 0.0, -1.12 * k))
        poser.apply("Spine", (24.0 * k, 0.0, 0.0))
        poser.apply("Chest", (30.0 * k, 0.0, 0.0))
        poser.apply("Head", (34.0 * k, 0.0, 30.0 * k))
        poser.apply("Jaw", (26.0 * k, 0.0, 0.0))
        poser.apply("UpperArmL", (-20.0 * k, 0.0, -40.0 * k))
        poser.apply("ForearmL", (-20.0 * k, 0.0, 0.0))
        poser.apply("UpperArmR", (-30.0 * k, 0.0, 40.0 * k))
        poser.apply("ForearmR", (-24.0 * k, 0.0, 0.0))
        poser.apply("Lantern", (60.0 * k, 0.0, 0.0))
        poser.apply("ThighL", (-70.0 * k, 0.0, 0.0))
        poser.apply("ShinL", (95.0 * k, 0.0, 0.0))
        poser.apply("ThighR", (-50.0 * k, 0.0, 0.0))
        poser.apply("ShinR", (80.0 * k, 0.0, 0.0))
        poser.key(f, BONE_NAMES)

    # ---- spawn: rises out of the dark ---------------------------------------
    new_action("spawn")
    for f, k in [(0, 1.0), (14, 0.55), (26, 0.15), (34, 0.0)]:
        poser.apply("Hips", (0.0, 0.0, 0.0), (0.0, 0.0, -0.95 * k))
        poser.apply("Spine", (26.0 * k, 0.0, 0.0))
        poser.apply("Chest", (30.0 * k, 0.0, 0.0))
        poser.apply("Head", (-40.0 * k, 0.0, 0.0))
        poser.apply("Jaw", (20.0 * k, 0.0, 0.0))
        poser.apply("UpperArmL", (-60.0 * k, 0.0, -20.0 * k))
        poser.apply("ForearmL", (-50.0 * k, 0.0, 0.0))
        poser.apply("UpperArmR", (-60.0 * k, 0.0, 20.0 * k))
        poser.apply("ForearmR", (-50.0 * k, 0.0, 0.0))
        poser.apply("Lantern", (30.0 * k, 0.0, 0.0))
        poser.apply("ThighL", (-62.0 * k, 0.0, 0.0))
        poser.apply("ShinL", (88.0 * k, 0.0, 0.0))
        poser.apply("ThighR", (-52.0 * k, 0.0, 0.0))
        poser.apply("ShinR", (78.0 * k, 0.0, 0.0))
        poser.key(f, BONE_NAMES)

    # Push every action onto its own NLA track so the glTF exporter emits them all.
    for name, act in out.items():
        tr = rig.animation_data.nla_tracks.new()
        tr.name = name
        tr.strips.new(name, 0, act)
    rig.animation_data.action = None

    # Rest pose back on every bone so the exported bind pose is clean.
    for pb in rig.pose.bones:
        pb.matrix_basis = Matrix.Identity(4)
    bpy.context.view_layer.update()
    return out


# ---------------------------------------------------------------------------
def main():
    clear_scene()
    piv = build_geometry()
    rig, body = skin_all(piv)
    acts = author_actions(rig)

    bpy.ops.object.select_all(action="DESELECT")
    rig.select_set(True)
    body.select_set(True)
    bpy.context.view_layer.objects.active = rig

    os.makedirs(os.path.dirname(OUT_GLB), exist_ok=True)
    bpy.ops.export_scene.gltf(
        filepath=OUT_GLB,
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=False,
        export_materials="EXPORT",
        export_image_format="WEBP",
        export_image_quality=90,
        export_animations=True,
        export_animation_mode="NLA_TRACKS",
        export_skins=True,
        export_def_bones=False,
        export_force_sampling=True,
        export_frame_range=False,
        export_optimize_animation_size=False,
    )
    print("EXPORTED:", OUT_GLB)
    print("BONES:", len(rig.data.bones), "ACTIONS:", sorted(acts.keys()))
    print("VERTS:", len(body.data.vertices), "POLYS:", len(body.data.polygons))


main()

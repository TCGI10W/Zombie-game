"""Author the zombie animation clips in Blender and export them.

Run:
    blender -b --factory-startup -P tools/build_zombie_anims.py -- [--only a,b]

Writes
    assets/animations/zombie_anims.glb    17-joint armature + one glTF animation per clip
    assets/animations/zombie_anims.json   clip metadata + leg IK targets (foot path,
                                          knee pole, ground contact) that glTF cannot carry

The clips themselves live in tools/zombie_anim_clips.py; the maths (key
splines, two-bone leg solve, rest frames) in tools/zombie_anim_lib.py.
"""

import json
import math
import os
import sys

import bpy
import numpy as np
from mathutils import Matrix, Quaternion, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import zombie_anim_clips as clips_mod          # noqa: E402
from zombie_anim_lib import (JOINTS, ORDER, PARENT, RefSkeleton, _frame,  # noqa: E402
                             euler_mat, mat_to_quat, qlerp, quat_to_mat, solve_leg)

REPO_ROOT = os.path.abspath(os.path.join(HERE, ".."))
REF_GLB = os.path.join(REPO_ROOT, "assets", "models", "zombie_walker.glb")
OUT_DIR = os.path.join(REPO_ROOT, "assets", "animations")
OUT_GLB = os.path.join(OUT_DIR, "zombie_anims.glb")
OUT_JSON = os.path.join(OUT_DIR, "zombie_anims.json")

FPS = 60

# Godot character space -> Blender armature space.
#   Godot   +X right, +Y up,   +Z back  (forward is -Z)
#   Blender +X right, +Y fwd,  +Z up
C = np.array([[1.0, 0.0, 0.0], [0.0, 0.0, -1.0], [0.0, 1.0, 0.0]])


def to_blender_vec(v):
    return C @ np.asarray(v, dtype=float)


def to_blender_basis(m):
    return C @ m @ C.T


# ---------------------------------------------------------------------------
# Bake one clip into per-frame hierarchical deltas + leg IK targets
# ---------------------------------------------------------------------------
def bake(clip, ref):
    length = float(clip["length"])
    n = int(round(length * FPS)) + 1
    out = {
        "frames": n,
        "quat": {j: [] for j in JOINTS},
        "hips": [],
        "ankle": {"L": [], "R": []},
        "knee": {"L": [], "R": []},
        "contact": {"L": [], "R": []},
    }
    for f in range(n):
        t = min(f / FPS, length)
        pose = clip["sample"](t)
        rot = pose["rot"]
        zero = np.zeros(3)
        G = {}
        for j in ORDER:
            p = PARENT[j]
            D = euler_mat(rot.get(j, zero))
            G[j] = D if p is None else G[p] @ D
        pos = {"Hips": ref.pos["Hips"] + np.asarray(pose["hips_off"], dtype=float)}
        for j in ORDER[1:]:
            p = PARENT[j]
            pos[j] = pos[p] + G[p] @ ref.off[j]

        for side, sfx in (("L", "L"), ("R", "R")):
            thigh, shin, foot = "Thigh" + sfx, "Shin" + sfx, "Foot" + sfx
            w = float(pose["leg_w"][side])
            if w > 0.0:
                ankle, pole = pose["leg"][side]
                _knee, _ankle, tdir, sdir, normal = solve_leg(
                    pos[thigh], np.asarray(ankle, dtype=float), np.asarray(pole, dtype=float),
                    ref.thigh_len, ref.shin_len)
                g_ik_thigh = _frame(tdir, normal) @ ref.f_thigh.T
                g_ik_shin = _frame(sdir, normal) @ ref.f_shin.T
                if w >= 0.999:
                    G[thigh] = g_ik_thigh
                    G[shin] = g_ik_shin
                else:
                    G[thigh] = quat_to_mat(qlerp(mat_to_quat(G[thigh]), mat_to_quat(g_ik_thigh), w))
                    G[shin] = quat_to_mat(qlerp(mat_to_quat(G[shin]), mat_to_quat(g_ik_shin), w))
                pos[shin] = pos[thigh] + G[thigh] @ ref.off[shin]
                pos[foot] = pos[shin] + G[shin] @ ref.off[foot]

        D = {}
        for j in ORDER:
            p = PARENT[j]
            if j in ("FootL", "FootR"):
                D[j] = G["Shin" + j[-1]].T @ euler_mat(pose["foot_g"].get(j, zero))
            else:
                D[j] = G[j] if p is None else G[p].T @ G[j]
            out["quat"][j].append(mat_to_quat(D[j]))

        out["hips"].append(np.asarray(pose["hips_off"], dtype=float))
        for side, sfx in (("L", "L"), ("R", "R")):
            hip_joint = pos["Thigh" + sfx]
            out["ankle"][side].append((pos["Foot" + sfx] - hip_joint) / ref.leg_len)
            out["knee"][side].append((pos["Shin" + sfx] - hip_joint) / ref.leg_len)
            out["contact"][side].append(float(pose["contact"][side]))
    return out


def footsteps_from_contact(contact, length):
    """Frame indices where a foot lands, as times in seconds."""
    out = []
    for side in ("L", "R"):
        c = contact[side]
        for i in range(1, len(c)):
            if c[i - 1] < 0.5 <= c[i]:
                out.append(round(min(i / FPS, length), 4))
    return sorted(out)


# ---------------------------------------------------------------------------
# Blender armature
# ---------------------------------------------------------------------------
def build_armature(ref):
    arm_data = bpy.data.armatures.new("Zombie_Armature")
    arm_obj = bpy.data.objects.new("Zombie_Armature", arm_data)
    bpy.context.collection.objects.link(arm_obj)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="EDIT")
    eb = arm_data.edit_bones
    children = {}
    for j in JOINTS:
        p = PARENT[j]
        if p:
            children.setdefault(p, []).append(j)
    for j in ORDER:
        b = eb.new(j)
        head = Vector(to_blender_vec(ref.pos[j]))
        kids = children.get(j, [])
        if kids:
            tail = Vector(to_blender_vec(ref.pos[kids[0]]))
        else:
            tail = head + Vector((0.0, 0.0, 0.05))
        if (tail - head).length < 1e-4:
            tail = head + Vector((0.0, 0.0, 0.05))
        b.head = head
        b.tail = tail
        b.roll = 0.0
        b.use_connect = False
    for j in ORDER:
        p = PARENT[j]
        if p:
            eb[j].parent = eb[p]
    bpy.ops.object.mode_set(mode="OBJECT")
    for pb in arm_obj.pose.bones:
        pb.rotation_mode = "QUATERNION"
    return arm_obj


def bone_rest_basis(arm_obj):
    return {b.name: np.array(b.matrix_local.to_3x3()) for b in arm_obj.data.bones}


def write_action(arm_obj, rest, name, baked):
    """Key every frame of one clip into its own action, pushed onto an NLA track."""
    act = bpy.data.actions.new(name)
    if arm_obj.animation_data is None:
        arm_obj.animation_data_create()
    arm_obj.animation_data.action = act
    # Blender 4.4+ / 5.x slotted actions
    try:
        if act.slots and arm_obj.animation_data.action_slot is None:
            arm_obj.animation_data.action_slot = act.slots[0]
    except Exception:
        pass

    for f in range(baked["frames"]):
        for j in ORDER:
            pb = arm_obj.pose.bones[j]
            R = rest[j]
            Dg = quat_to_mat(np.array(baked["quat"][j][f], dtype=float))
            Db = to_blender_basis(Dg)
            L = R.T @ Db @ R
            q = Matrix(L.tolist()).to_quaternion()
            pb.rotation_quaternion = q
            pb.keyframe_insert("rotation_quaternion", frame=f)
            if j == "Hips":
                off_b = to_blender_vec(baked["hips"][f])
                pb.location = Vector((R.T @ off_b).tolist())
                pb.keyframe_insert("location", frame=f)

    # push onto an NLA track so the exporter picks it up by name
    arm_obj.animation_data.action = None
    track = arm_obj.animation_data.nla_tracks.new()
    track.name = name
    strip = track.strips.new(name, 0, act)
    strip.name = name
    try:
        strip.action_slot = act.slots[0] if act.slots else None
    except Exception:
        pass
    return act


def r4(a):
    return [round(float(x), 4) for x in a]


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    only = None
    for i, a in enumerate(argv):
        if a == "--only" and i + 1 < len(argv):
            only = {x.strip() for x in argv[i + 1].split(",") if x.strip()}

    ref = RefSkeleton(REF_GLB)
    clips_mod.set_geom({"ankle_h": ref.ankle_h, "hip_h": ref.hip_h, "leg": ref.leg_len,
                        "hips_y": float(ref.pos["Hips"][1])})
    print(f"reference: leg={ref.leg_len:.4f} thigh={ref.thigh_len:.4f} shin={ref.shin_len:.4f} "
          f"ankle_h={ref.ankle_h:.4f}")

    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o, do_unlink=True)
    for coll in (bpy.data.meshes, bpy.data.armatures, bpy.data.actions, bpy.data.materials):
        for d in list(coll):
            coll.remove(d)

    scene = bpy.context.scene
    scene.render.fps = FPS
    scene.frame_start = 0
    scene.frame_end = 600

    arm_obj = build_armature(ref)
    rest = bone_rest_basis(arm_obj)

    meta = {
        "fps": FPS,
        "ref_leg_len": round(ref.leg_len, 5),
        "ref_ankle_h": round(ref.ankle_h, 5),
        "ref_hip_h": round(ref.hip_h, 5),
        "ref_hips_y": round(float(ref.pos["Hips"][1]), 5),
        "joints": JOINTS,
        "parents": {j: (PARENT[j] or "") for j in JOINTS},
        "clips": {},
    }

    written = 0
    for clip in clips_mod.all_clips():
        name = clip["name"]
        if only and name not in only:
            continue
        baked = bake(clip, ref)
        write_action(arm_obj, rest, name, baked)
        entry = {
            "length": round(float(clip["length"]), 4),
            "loop": bool(clip["loop"]),
            "speed": round(float(clip.get("speed", 0.0)), 4),
            "kind": clip.get("kind", "oneshot"),
            "additive": bool(clip.get("additive", False)),
            "note": clip.get("note", ""),
            "frames": baked["frames"],
            "hips": [r4(v) for v in baked["hips"]],
        }
        for side in ("L", "R"):
            entry["ankle_" + side.lower()] = [r4(v) for v in baked["ankle"][side]]
            entry["knee_" + side.lower()] = [r4(v) for v in baked["knee"][side]]
            entry["contact_" + side.lower()] = [round(v, 3) for v in baked["contact"][side]]
        if clip.get("kind") == "locomotion":
            entry["footsteps"] = footsteps_from_contact(baked["contact"], clip["length"])
        meta["clips"][name] = entry
        written += 1
        print(f"  baked {name:14s} {entry['frames']:4d} frames  len={entry['length']:.3f}s "
              f"loop={entry['loop']} speed={entry['speed']}")

    if written == 0:
        print("nothing to write")
        return

    os.makedirs(OUT_DIR, exist_ok=True)
    with open(OUT_JSON, "w", encoding="utf-8") as fh:
        json.dump(meta, fh, separators=(",", ":"))
    print(f"wrote {OUT_JSON} ({os.path.getsize(OUT_JSON) / 1024:.1f} KiB)")

    bpy.ops.object.select_all(action="DESELECT")
    arm_obj.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.export_scene.gltf(
        filepath=OUT_GLB,
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=False,
        export_skins=False,
        export_animations=True,
        export_animation_mode="NLA_TRACKS",
        export_force_sampling=True,
        export_frame_range=False,
        export_optimize_animation_size=False,
        export_bake_animation=False,
        export_anim_slide_to_zero=False,
    )
    print(f"wrote {OUT_GLB} ({os.path.getsize(OUT_GLB) / 1024:.1f} KiB)")


main()

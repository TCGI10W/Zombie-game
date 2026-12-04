"""Build the skinned first-person arm rig: godot_characters/fp_arms_rig.glb

The viewmodel arms shipped inside assets/models/weapons/vm_*.gltf are frozen:
tools/build_mw_viewmodels.py poses the fingers once and bakes the whole arm
into a rigid mesh (GhostArmL_Mesh / GhostArmR_Mesh), so the fingers can never
re-grip and the trigger finger can never pull.  This script produces the same
Ghost limbs, with the SAME geometry and the SAME grip pose, but keeps the
armature and the skin weights, so the game can drive the fingers, the wrist
and the elbow at runtime.

The rest pose baked here is the exact FK pose tools/build_mw_viewmodels.py
uses for the default rifle hold (upper arm 8/-18 deg, forearm 10/-58 deg,
wrist twist, finger curl 0.88 with a half-extended trigger finger).  Because
the geometry is identical to the baked rigid arms, the game can align this rig
onto each weapon's ArmL / ArmR node by matching three sleeve-derived points,
and the hand lands exactly where the frozen mesh used to sit.

Textures are deliberately NOT embedded: the game copies the Body_CT_1 /
Glove_CT_1 materials from godot_characters/tactical_operator.glb onto these
meshes at load, so the arms match the third-person body pixel for pixel.

Usage:
    "D:\\blender.exe" -b --factory-startup -P tools/build_fp_arms.py
"""

import math
import os
import sys

import bmesh
import bpy
from mathutils import Euler, Matrix, Vector

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
OP_GLB = os.path.join(REPO_ROOT, "godot_characters", "tactical_operator.glb")
OUT_GLB = os.path.join(REPO_ROOT, "godot_characters", "fp_arms_rig.glb")

TARGET_ARM_MATS = {"Body_CT_1", "Glove_CT_1"}

# Same numbers as build_mw_viewmodels.build_ghost_arms() for the default hold.
UPPER_ARM_EULER = (8.0, 0.0, 18.0)      # multiplied by -sgn on Z
LOWER_ARM_EULER = (10.0, 0.0, 58.0)     # multiplied by -sgn on Z
RIGHT_HAND_TWIST_DEG = -45.0
LEFT_HAND_TWIST_DEG = -25.0
FINGER_CURL = 0.88
RIGHT_INDEX_MULT = 0.45
FINGER_SEG_ANG = (0.65, 0.85, 0.65)
THUMB_SEG = (("ThumbMetacarpal", 0.35, -0.45), ("ThumbProximal", 0.45, -0.35), ("ThumbDistal", 0.40, -0.25))

FINGERS = ("Index", "Middle", "Ring", "Little")
SEGS = ("Proximal", "Intermediate", "Distal")

ARM_BONE_PREFIXES = ("Shoulder", "UpperArm", "LowerArm", "Hand", "Thumb", "Index", "Middle", "Ring", "Little")


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def keep_large_islands(mesh_obj, min_faces=30):
    """Prune stray disconnected mesh islands smaller than min_faces."""
    bm = bmesh.new()
    bm.from_mesh(mesh_obj.data)
    bm.faces.ensure_lookup_table()
    visited = set()
    to_del = []
    for f in bm.faces:
        if f.index in visited:
            continue
        comp = []
        stack = [f]
        visited.add(f.index)
        while stack:
            cur = stack.pop()
            comp.append(cur)
            for e in cur.edges:
                for lf in e.link_faces:
                    if lf.index not in visited:
                        visited.add(lf.index)
                        stack.append(lf)
        if len(comp) < min_faces:
            to_del.extend(comp)
    if to_del:
        bmesh.ops.delete(bm, geom=to_del, context="FACES")
        rmv = [v for v in bm.verts if not v.link_faces]
        if rmv:
            bmesh.ops.delete(bm, geom=rmv, context="VERTS")
        bm.to_mesh(mesh_obj.data)
    bm.free()


def isolate_arm_mesh(op_mesh, side):
    """Duplicate Op_Body keeping only limb + glove geometry and limb weights."""
    dup = op_mesh.copy()
    dup.data = op_mesh.data.copy()
    bpy.context.collection.objects.link(dup)
    dup.name = f"FPArm{side[0]}"

    keep_mats = {
        i for i, s in enumerate(dup.material_slots)
        if s.material and any(k in s.material.name for k in TARGET_ARM_MATS)
    }

    bm = bmesh.new()
    bm.from_mesh(dup.data)
    bm.verts.ensure_lookup_table()
    bm.faces.ensure_lookup_table()

    sign_x = 1.0 if side == "Left" else -1.0
    del_faces = []
    for f in bm.faces:
        c = f.calc_center_median()
        if f.material_index not in keep_mats or c.z < 0.96 or (c.x * sign_x) < 0.205:
            del_faces.append(f)
    if del_faces:
        bmesh.ops.delete(bm, geom=del_faces, context="FACES")
    del_verts = [v for v in bm.verts if not v.link_faces]
    if del_verts:
        bmesh.ops.delete(bm, geom=del_verts, context="VERTS")
    bm.to_mesh(dup.data)
    bm.free()

    keep_large_islands(dup, min_faces=30)

    allowed_prefixes = tuple(f"{side}{p}" for p in ARM_BONE_PREFIXES if p != "Shoulder")
    allowed_names = {g.name for g in dup.vertex_groups if g.name.startswith(allowed_prefixes)}
    allowed_idxs = {g.index for g in dup.vertex_groups if g.name in allowed_names}
    ua_vg = dup.vertex_groups.get(f"{side}UpperArm")

    for v in dup.data.vertices:
        kept_w = {}
        total = 0.0
        for ge in list(v.groups):
            if ge.group in allowed_idxs:
                kept_w[ge.group] = ge.weight
                total += ge.weight
        for g in dup.vertex_groups:
            if g.index not in allowed_idxs:
                g.remove([v.index])
        if total < 1e-4:
            if ua_vg:
                ua_vg.add([v.index], 1.0, "REPLACE")
        else:
            inv = 1.0 / total
            for gi, w in kept_w.items():
                dup.vertex_groups[gi].add([v.index], w * inv, "REPLACE")

    used_mats = {p.material_index for p in dup.data.polygons}
    for i in range(len(dup.data.materials) - 1, -1, -1):
        if i not in used_mats:
            dup.data.materials.pop(index=i)

    # Drop the now-empty groups so the exported skin only carries arm joints.
    # Match by NAME: removing a group shifts every later group's index.
    for g in [g for g in dup.vertex_groups if g.name not in allowed_names]:
        dup.vertex_groups.remove(g)
    # The viewmodel only ever used UV0; drop the extra UV / colour layers the
    # operator model carries so the exported primitives stay lean.
    while len(dup.data.uv_layers) > 1:
        dup.data.uv_layers.remove(dup.data.uv_layers[-1])
    for attr in [a for a in dup.data.color_attributes]:
        dup.data.color_attributes.remove(attr)
    dup.data.name = f"FPArm{side[0]}_Mesh"
    return dup


def prune_armature(arm_obj):
    """Keep only the two arm chains so the exported skeleton stays small."""
    keep = set()
    for side in ("Left", "Right"):
        keep.add(f"{side}Shoulder")
        keep.add(f"{side}UpperArm")
        keep.add(f"{side}LowerArm")
        keep.add(f"{side}Hand")
        for f in FINGERS:
            for s in SEGS:
                keep.add(f"{side}{f}{s}")
        for t in ("ThumbMetacarpal", "ThumbProximal", "ThumbDistal"):
            keep.add(f"{side}{t}")
    bpy.ops.object.select_all(action="DESELECT")
    arm_obj.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="EDIT")
    removed = 0
    for eb in list(arm_obj.data.edit_bones):
        if eb.name not in keep:
            arm_obj.data.edit_bones.remove(eb)
            removed += 1
    bpy.ops.object.mode_set(mode="OBJECT")
    print(f"  pruned {removed} non-arm bones, kept {len(arm_obj.data.bones)}")


def pose_grip(arm_obj, side):
    """The exact FK hold build_mw_viewmodels.py bakes into the rigid arms."""
    sgn = 1.0 if side == "Left" else -1.0
    pb = arm_obj.pose.bones
    pb[f"{side}UpperArm"].rotation_euler = (
        math.radians(UPPER_ARM_EULER[0]), 0.0, math.radians(-UPPER_ARM_EULER[2] * sgn))
    pb[f"{side}LowerArm"].rotation_euler = (
        math.radians(LOWER_ARM_EULER[0]), 0.0, math.radians(-LOWER_ARM_EULER[2] * sgn))
    twist = LEFT_HAND_TWIST_DEG if side == "Left" else RIGHT_HAND_TWIST_DEG
    pb[f"{side}Hand"].rotation_euler = (0.0, math.radians(twist), 0.0)

    for fname in FINGERS:
        mult = RIGHT_INDEX_MULT if (side == "Right" and fname == "Index") else 1.0
        for seg_i, seg in enumerate(SEGS):
            bone = pb.get(f"{side}{fname}{seg}")
            if bone:
                ang = FINGER_SEG_ANG[seg_i] * FINGER_CURL * mult
                bone.rotation_euler = (-ang, 0.0, 0.0)
    for seg_name, r_y, r_z in THUMB_SEG:
        bone = pb.get(f"{side}{seg_name}")
        if bone:
            bone.rotation_euler = (-r_y * FINGER_CURL, 0.0, r_z * FINGER_CURL * (-sgn))


def apply_armature_modifier(mesh_obj):
    """Bake the current pose into the mesh vertices."""
    bpy.ops.object.select_all(action="DESELECT")
    mesh_obj.select_set(True)
    bpy.context.view_layer.objects.active = mesh_obj
    bpy.ops.object.modifier_apply(modifier=mesh_obj.modifiers[0].name)


def bake_pose_as_rest(arm_obj):
    """Freeze the posed arm shape as the rig's rest pose, keeping the weights.

    Must run once, after BOTH arm meshes have had their armature modifier
    applied: armature_apply resets every pose rotation, so a second
    modifier_apply would deform nothing and leave that arm in the T-pose.
    """
    bpy.ops.object.select_all(action="DESELECT")
    arm_obj.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="POSE")
    bpy.ops.pose.armature_apply(selected=False)
    bpy.ops.object.mode_set(mode="OBJECT")


def reattach_armature(arm_obj, mesh_obj):
    mod = mesh_obj.modifiers.new("ArmRig", "ARMATURE")
    mod.object = arm_obj
    bpy.context.view_layer.update()


def main():
    clear_scene()
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=OP_GLB)
    imported = [o for o in bpy.data.objects if o not in before]
    arm_obj = next(o for o in imported if o.type == "ARMATURE")
    op_mesh = next(o for o in imported if o.type == "MESH" and len(o.data.vertices) > 1000)
    print(f"  arm_obj world={arm_obj.matrix_world}")
    print(f"  op_mesh world={op_mesh.matrix_world}")

    prune_armature(arm_obj)

    arms = []
    for side in ("Left", "Right"):
        dup = isolate_arm_mesh(op_mesh, side)
        mods = [m for m in dup.modifiers if m.type == "ARMATURE"]
        for m in mods[1:]:
            dup.modifiers.remove(m)
        if not mods:
            dup.modifiers.new("ArmRig", "ARMATURE")
        dup.modifiers[0].name = "ArmRig"
        dup.modifiers[0].object = arm_obj
        arms.append((side, dup))

    # Pose both arms at once, then bake both into the rest pose in one go so
    # the single armature keeps one consistent rest.
    bpy.ops.object.select_all(action="DESELECT")
    arm_obj.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="POSE")
    for pb in arm_obj.pose.bones:
        pb.rotation_mode = "XYZ"
        pb.rotation_euler = (0.0, 0.0, 0.0)
        pb.location = (0.0, 0.0, 0.0)
        for c in list(pb.constraints):
            pb.constraints.remove(c)
    for side in ("Left", "Right"):
        pose_grip(arm_obj, side)
    bpy.context.view_layer.update()
    bpy.ops.object.mode_set(mode="OBJECT")

    # Deform BOTH meshes with the posed armature first, then freeze the pose
    # into the rest pose in one go so the single armature keeps one rest.
    for _, dup in arms:
        apply_armature_modifier(dup)
    bake_pose_as_rest(arm_obj)
    for side, dup in arms:
        reattach_armature(arm_obj, dup)
        tris = sum(max(1, len(p.vertices) - 2) for p in dup.data.polygons)
        print(f"  {side} arm: verts={len(dup.data.vertices)} tris={tris} groups={len(dup.vertex_groups)}")

    # The other body mesh is not wanted in the arm rig.
    for o in imported:
        if o.type == "MESH" and o not in [a[1] for a in arms] and o.name in bpy.data.objects:
            bpy.data.objects.remove(o, do_unlink=True)

    bpy.ops.object.select_all(action="DESELECT")
    arm_obj.select_set(True)
    for _, dup in arms:
        dup.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj

    bpy.ops.export_scene.gltf(
        filepath=OUT_GLB,
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=False,
        export_materials="EXPORT",
        export_tangents=True,
        export_skins=True,
        export_animations=False,
        export_vertex_color="NONE",
        export_image_format="NONE",
    )
    mb = os.path.getsize(OUT_GLB) / (1024.0 * 1024.0)
    print(f"  EXPORTED {OUT_GLB}: {mb:.2f} MB")


if __name__ == "__main__":
    main()

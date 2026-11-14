"""Build CoD:MW-grade PBR zombie/infected roster GLBs for Dead Protocol.

Produces all runtime zombie GLBs conforming strictly to ``ZombieRig``
(``scripts/enemies/zombie_rig.gd``):
  - +Y forward in Blender (-Z forward in Godot; no PI rotation on spawn)
  - Arms hanging down in rest pose (~68 deg below horizontal)
  - Exact 17 bones: Hips, Spine, Chest, Head, Jaw, UpperArmL/R, ForearmL/R,
    HandL/R, ThighL/R, ShinL/R, FootL/R (roll=0, use_connect=False)
  - Strict leg weight isolation on Thigh/Shin/Foot for crawler ``hide_legs()``
  - Strict head weight isolation on Head/Jaw for clean headshot scaling
  - Head bone origin placed at (0, eye_y - 0.105, eye_z - 0.11) so
    ``ZombieEnemy._attach_pinprick_eyes()`` sits inside the eye sockets
  - No material named ``Shirt`` (prevents procedural dye override)

Outputs:
  - assets/models/zombie_walker_v2.glb   (Chained_Monster stripped & rigged)
  - assets/models/zombie_walker.glb      (copy of zombie_walker_v2.glb)
  - assets/models/zombie_bloater.glb     (Bloodfang armored brute mutant)
  - assets/models/zombie_runner_v2.glb   (Faceless shroud + rotted legs)
  - assets/models/zombie_soldier_v2.glb  (Ghost bloodied tactical soldier + skull)

Usage:
    "D:\\blender.exe" -b --factory-startup -P tools/build_mw_zombies.py
"""

import math
import os
import shutil
import sys
import bpy
import numpy as np
from mathutils import Euler, Matrix, Vector

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
RAW_DIR = (
    r"C:\Users\NDS\.gemini\antigravity\brain\de2eab70-0cab-4574-87e8-39b45999f86f"
    r"\scratch\raw_assets"
)
SHEET_OUT = (
    r"C:\Users\NDS\.gemini\antigravity\brain\de2eab70-0cab-4574-87e8-39b45999f86f"
    r"\scratch\mw_zombies_sheet.png"
)

CHAINED_SRC = os.path.join(
    RAW_DIR,
    r"blenderkit-6d047885-21ff-4828-a779-54e8016bf876\chained-humanoid-monster_gltf_godot.glb",
)
BLOODFANG_SRC = os.path.join(
    RAW_DIR,
    r"blenderkit-26c4e5a8-4ba5-44e9-96bf-028bddfdffd6\horror-monster-bloodfang-rigged-animated_gltf_godot.glb",
)
FACELESS_SRC = os.path.join(
    RAW_DIR,
    r"blenderkit-d7cc34e1-4772-48b3-86dc-5eff93213e2c\faceless-horror-entity_gltf_godot.glb",
)
GHOST_SRC = os.path.join(
    RAW_DIR,
    r"blenderkit-99f4c683-9572-4153-86b5-5aaec359c05c\ghost-callofduty_gltf_godot.glb",
)

OUT_WALKER_V2 = os.path.join(REPO_ROOT, "assets", "models", "zombie_walker_v2.glb")
OUT_WALKER = os.path.join(REPO_ROOT, "assets", "models", "zombie_walker.glb")
OUT_BLOATER = os.path.join(REPO_ROOT, "assets", "models", "zombie_bloater.glb")
OUT_RUNNER_V2 = os.path.join(REPO_ROOT, "assets", "models", "zombie_runner_v2.glb")
OUT_SOLDIER_V2 = os.path.join(REPO_ROOT, "assets", "models", "zombie_soldier_v2.glb")

ZOMBIE_BONES = [
    "Hips", "Spine", "Chest", "Head", "Jaw",
    "UpperArmL", "ForearmL", "HandL",
    "UpperArmR", "ForearmR", "HandR",
    "ThighL", "ShinL", "FootL",
    "ThighR", "ShinR", "FootR",
]

ZOMBIE_PARENTS = {
    "Hips": None,
    "Spine": "Hips",
    "Chest": "Spine",
    "Head": "Chest",
    "Jaw": "Head",
    "UpperArmL": "Chest",
    "ForearmL": "UpperArmL",
    "HandL": "ForearmL",
    "UpperArmR": "Chest",
    "ForearmR": "UpperArmR",
    "HandR": "ForearmR",
    "ThighL": "Hips",
    "ShinL": "ThighL",
    "FootL": "ShinL",
    "ThighR": "Hips",
    "ShinR": "ThighR",
    "FootR": "ShinR",
}

LEG_BONES = {"ThighL", "ShinL", "FootL", "ThighR", "ShinR", "FootR"}
HEAD_BONES = {"Head", "Jaw"}


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    for db in (bpy.data.objects, bpy.data.meshes, bpy.data.armatures, bpy.data.materials, bpy.data.images, bpy.data.actions):
        for item in list(db):
            try:
                db.remove(item)
            except Exception:
                pass


def world_bbox(mesh_objs):
    mins = Vector((1e9, 1e9, 1e9))
    maxs = Vector((-1e9, -1e9, -1e9))
    for obj in mesh_objs:
        if obj.type != "MESH" or not obj.data or len(obj.data.vertices) == 0:
            continue
        mw = obj.matrix_world
        for v in obj.data.vertices:
            p = mw @ v.co
            mins.x = min(mins.x, p.x)
            mins.y = min(mins.y, p.y)
            mins.z = min(mins.z, p.z)
            maxs.x = max(maxs.x, p.x)
            maxs.y = max(maxs.y, p.y)
            maxs.z = max(maxs.z, p.z)
    return mins, maxs


def apply_all_transforms(objs):
    for obj in objs:
        bpy.ops.object.select_all(action="DESELECT")
        obj.select_set(True)
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)


def detach_and_bake_rest(objs):
    """Unparent all objects keeping evaluated transform cleanly baked into world space."""
    for obj in objs:
        obj.animation_data_clear()
        if obj.type == "MESH":
            for m in list(obj.modifiers):
                if m.type == "ARMATURE":
                    obj.modifiers.remove(m)
    bpy.context.view_layer.update()
    for obj in objs:
        mw = obj.matrix_world.copy()
        obj.parent = None
        obj.matrix_world = mw
    apply_all_transforms(objs)


def transform_objs(objs, scale=1.0, offset=Vector((0.0, 0.0, 0.0)), rot_z=0.0):
    """Scale, offset, and Z-rotate objects (armatures + meshes) cleanly into world space."""
    m = (
        Matrix.Rotation(rot_z, 4, "Z")
        @ Matrix.Translation(offset)
        @ Matrix.Scale(scale, 4)
    )
    for obj in objs:
        obj.matrix_world = m @ obj.matrix_world
    bpy.context.view_layer.update()
    apply_all_transforms(objs)


def image_has_alpha(img):
    if not img or img.size[0] == 0:
        return False
    w, h = img.size
    arr = np.empty(w * h * 4, dtype=np.float32)
    img.pixels.foreach_get(arr)
    alpha = arr[3::4]
    return float((alpha < 0.5).mean()) > 0.0005


def find_material_images(mat):
    nt = mat.node_tree
    if not nt:
        return None, None, None
    img_nodes = [n for n in nt.nodes if n.type == "TEX_IMAGE" and n.image is not None]
    bc_img, orm_img, nrm_img = None, None, None
    for n in img_nodes:
        targets = []
        for out in n.outputs:
            for lk in out.links:
                targets.append((lk.to_node.type, lk.to_socket.name))
        name_l = n.image.name.lower()
        if any(t[0] == "NORMAL_MAP" for t in targets) or "normal" in name_l or name_l.endswith("_n"):
            if nrm_img is None:
                nrm_img = n.image
        elif any(t[0] in ("SEPARATE_COLOR", "SEPRGB") for t in targets) or "roughness" in name_l or "metallic" in name_l or name_l.endswith("_orm"):
            if orm_img is None:
                orm_img = n.image
        else:
            if bc_img is None:
                bc_img = n.image
    if bc_img is None and img_nodes:
        for n in img_nodes:
            if n.image not in (orm_img, nrm_img):
                bc_img = n.image
                break
    return bc_img, orm_img, nrm_img


def sanitize_and_dedupe_materials(mesh_objs, max_res=2048, secondary_res=1024):
    """Clean PBR shader trees for glTF export, dedupe, and forbid any material named Shirt."""
    unique_map = {}
    rebuilt = {}
    alpha_cache = {}

    for obj in mesh_objs:
        for slot in obj.material_slots:
            mat = slot.material
            if not mat:
                continue
            bc_img, orm_img, nrm_img = find_material_images(mat)
            key = (
                bc_img.name if bc_img else "",
                orm_img.name if orm_img else "",
                nrm_img.name if nrm_img else "",
            )
            if key in unique_map:
                slot.material = unique_map[key]
                continue

            clean_name = mat.name.split("_unique_")[0].strip() or mat.name
            if "shirt" in clean_name.lower():
                clean_name = clean_name.replace("Shirt", "Cloth").replace("shirt", "cloth")
            if clean_name in rebuilt:
                clean_name = f"{clean_name}_{len(rebuilt)}"
            mat.name = clean_name
            unique_map[key] = mat
            rebuilt[clean_name] = mat

            nt = mat.node_tree
            if nt is None:
                continue
            nt.nodes.clear()
            out_n = nt.nodes.new("ShaderNodeOutputMaterial")
            out_n.location = (350, 0)
            bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
            bsdf.location = (50, 0)
            bsdf.inputs["Base Color"].default_value = (1.0, 1.0, 1.0, 1.0)
            bsdf.inputs["Roughness"].default_value = 0.78
            bsdf.inputs["Metallic"].default_value = 0.04
            nt.links.new(bsdf.outputs["BSDF"], out_n.inputs["Surface"])

            low_name = clean_name.lower()
            cap = secondary_res if any(k in low_name for k in ("eye", "teeth", "glove", "backpack", "holder", "rope")) else max_res

            if bc_img is not None:
                bc_img.colorspace_settings.name = "sRGB"
                if max(bc_img.size[0], bc_img.size[1]) > cap:
                    bc_img.scale(cap, cap)
                if bc_img.name not in alpha_cache:
                    alpha_cache[bc_img.name] = image_has_alpha(bc_img)
                tex_bc = nt.nodes.new("ShaderNodeTexImage")
                tex_bc.image = bc_img
                tex_bc.location = (-360, 240)
                nt.links.new(tex_bc.outputs["Color"], bsdf.inputs["Base Color"])
                if alpha_cache[bc_img.name]:
                    nt.links.new(tex_bc.outputs["Alpha"], bsdf.inputs["Alpha"])
                    if hasattr(mat, "blend_method"):
                        mat.blend_method = "CLIP"
                        mat.alpha_threshold = 0.5
                else:
                    if hasattr(mat, "blend_method"):
                        mat.blend_method = "OPAQUE"
            else:
                if hasattr(mat, "blend_method"):
                    mat.blend_method = "OPAQUE"

            if orm_img is not None:
                orm_img.colorspace_settings.name = "Non-Color"
                if max(orm_img.size[0], orm_img.size[1]) > cap:
                    orm_img.scale(cap, cap)
                tex_orm = nt.nodes.new("ShaderNodeTexImage")
                tex_orm.image = orm_img
                tex_orm.location = (-560, -40)
                sep = nt.nodes.new("ShaderNodeSeparateColor")
                sep.mode = "RGB"
                sep.location = (-260, -40)
                nt.links.new(tex_orm.outputs["Color"], sep.inputs["Color"])
                nt.links.new(sep.outputs["Green"], bsdf.inputs["Roughness"])
                nt.links.new(sep.outputs["Blue"], bsdf.inputs["Metallic"])

            if nrm_img is not None:
                nrm_img.colorspace_settings.name = "Non-Color"
                if max(nrm_img.size[0], nrm_img.size[1]) > cap:
                    nrm_img.scale(cap, cap)
                tex_nrm = nt.nodes.new("ShaderNodeTexImage")
                tex_nrm.image = nrm_img
                tex_nrm.location = (-560, -340)
                nrm_map = nt.nodes.new("ShaderNodeNormalMap")
                nrm_map.location = (-260, -340)
                nt.links.new(tex_nrm.outputs["Color"], nrm_map.inputs["Color"])
                nt.links.new(nrm_map.outputs["Normal"], bsdf.inputs["Normal"])

    for img in bpy.data.images:
        if img.users > 0 and img.size[0] > 0:
            try:
                img.pack()
            except Exception:
                pass


def build_arp_zombie_table():
    m = {
        "root.x": "Hips",
        "c_tail_00.x": "Hips",
        "c_tail_01.x": "Hips",
        "c_tail_02.x": "Hips",
        "c_tail_03.x": "Hips",
        "spine_01.x": "Spine",
        "spine_02.x": "Chest",
        "spine_03.x": "Chest",
        "spine_04.x": "Chest",
        "spine_05.x": "Chest",
        "neck.x": "Head",
        "subneck_twist_1.x": "Head",
        "head.x": "Head",
    }
    for arp_s, z_s in (("l", "L"), ("r", "R")):
        m.update({
            f"shoulder.{arp_s}": "Chest",
            f"arm_stretch.{arp_s}": f"UpperArm{z_s}",
            f"arm_twist.{arp_s}": f"UpperArm{z_s}",
            f"arm_twist_2.{arp_s}": f"UpperArm{z_s}",
            f"c_arm_twist_offset.{arp_s}": f"UpperArm{z_s}",
            f"forearm_stretch.{arp_s}": f"Forearm{z_s}",
            f"forearm_twist.{arp_s}": f"Forearm{z_s}",
            f"forearm_twist_2.{arp_s}": f"Forearm{z_s}",
            f"hand.{arp_s}": f"Hand{z_s}",
            f"thumb1.{arp_s}": f"Hand{z_s}",
            f"c_thumb2.{arp_s}": f"Hand{z_s}",
            f"c_thumb3.{arp_s}": f"Hand{z_s}",
            f"thigh_stretch.{arp_s}": f"Thigh{z_s}",
            f"thigh_twist.{arp_s}": f"Thigh{z_s}",
            f"thigh_twist_2.{arp_s}": f"Thigh{z_s}",
            f"leg_stretch.{arp_s}": f"Shin{z_s}",
            f"leg_twist.{arp_s}": f"Shin{z_s}",
            f"leg_twist_2.{arp_s}": f"Shin{z_s}",
            f"foot.{arp_s}": f"Foot{z_s}",
            f"toes_01.{arp_s}": f"Foot{z_s}",
        })
        for arp_f in ("index", "middle", "ring", "pinky"):
            m[f"c_{arp_f}1_base.{arp_s}"] = f"Hand{z_s}"
            m[f"{arp_f}1.{arp_s}"] = f"Hand{z_s}"
            m[f"c_{arp_f}2.{arp_s}"] = f"Hand{z_s}"
            m[f"c_{arp_f}3.{arp_s}"] = f"Hand{z_s}"
    return m


ARP_TO_ZOMBIE = build_arp_zombie_table()


def rigify_vg_to_zombie(vg_name):
    """Map Rigify DEF-* vertex group names (Bloodfang) -> 17 ZombieRig bones."""
    if vg_name in ("DEF-spine", "DEF-pelvis.L", "DEF-pelvis.R"):
        return "Hips"
    if vg_name in ("DEF-spine.001", "DEF-spine.002"):
        return "Spine"
    if vg_name in ("DEF-spine.003", "DEF-spine.004", "DEF-breast.L", "DEF-breast.R", "DEF-shoulder.L", "DEF-shoulder.R"):
        return "Chest"
    if vg_name in ("DEF-spine.005", "DEF-spine.006"):
        return "Head"
    if any(k in vg_name for k in ("DEF-jaw", "DEF-chin", "DEF-tongue", "DEF-lip.B", "DEF-teeth.B")):
        return "Jaw"
    if vg_name.startswith("DEF-"):
        if vg_name.endswith(".L") or ".L." in vg_name:
            side = "L"
        elif vg_name.endswith(".R") or ".R." in vg_name:
            side = "R"
        else:
            side = ""
        if side:
            if "upper_arm" in vg_name:
                return f"UpperArm{side}"
            if "forearm" in vg_name:
                return f"Forearm{side}"
            if any(k in vg_name for k in ("hand", "palm", "thumb", "f_index", "f_middle", "f_ring", "f_pinky")):
                return f"Hand{side}"
            if "thigh" in vg_name:
                return f"Thigh{side}"
            if "shin" in vg_name:
                return f"Shin{side}"
            if "foot" in vg_name or "toe" in vg_name:
                return f"Foot{side}"
        return "Head"
    return None


def create_zombie_armature(segs):
    arm_data = bpy.data.armatures.new("Zombie_Armature")
    arm_obj = bpy.data.objects.new("Zombie_Armature", arm_data)
    bpy.context.collection.objects.link(arm_obj)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="EDIT")
    eb = arm_data.edit_bones
    for bn in ZOMBIE_BONES:
        h, t = segs[bn]
        b = eb.new(bn)
        b.head = h
        b.tail = t if (t - h).length > 1e-4 else (h + Vector((0.0, 0.0, 0.05)))
        b.roll = 0.0
        b.use_connect = False
    for bn in ZOMBIE_BONES:
        pn = ZOMBIE_PARENTS[bn]
        if pn:
            eb[bn].parent = eb[pn]
    bpy.ops.object.mode_set(mode="OBJECT")
    return arm_obj


def remap_to_zombie_weights(
    obj,
    bone_segs,
    mapper_fn,
    force_bone=None,
    isolate_legs=True,
    isolate_head=True,
    clamp_skirt_above_z=None,
):
    """Vectorized weight remapping onto 17 ZombieRig bones with strict leg & head isolation."""
    nv = len(obj.data.vertices)
    nb = len(ZOMBIE_BONES)
    bidx = {bn: i for i, bn in enumerate(ZOMBIE_BONES)}
    W = np.zeros((nv, nb), dtype=np.float32)

    src_groups = list(obj.vertex_groups)
    if force_bone is not None:
        W[:, bidx[force_bone]] = 1.0
    else:
        src_map = []
        for vg in src_groups:
            target = mapper_fn(vg.name)
            src_map.append(bidx[target] if target in bidx else -1)
        for v in obj.data.vertices:
            vi = v.index
            for g in v.groups:
                col = src_map[g.group]
                if col >= 0 and g.weight > 0.0:
                    W[vi, col] += g.weight

    # Repair unweighted vertices by nearest bone segment
    row_sums = W.sum(axis=1)
    unw = np.where(row_sums < 1e-4)[0]
    if len(unw) > 0:
        vco = np.empty(nv * 3, dtype=np.float32)
        obj.data.vertices.foreach_get("co", vco)
        vco = vco.reshape(-1, 3)[unw]
        cand_names = [bn for bn in ZOMBIE_BONES if bn != "Jaw"]
        segs_a = np.array([bone_segs[bn][0] for bn in cand_names], dtype=np.float32)
        segs_b = np.array([bone_segs[bn][1] for bn in cand_names], dtype=np.float32)
        ab = segs_b - segs_a
        ab_len2 = np.maximum(np.sum(ab * ab, axis=1), 1e-8)
        diff = vco[:, None, :] - segs_a[None, :, :]
        t = np.clip(np.sum(diff * ab[None, :, :], axis=2) / ab_len2[None, :], 0.0, 1.0)
        closest = segs_a[None, :, :] + t[:, :, None] * ab[None, :, :]
        dist = np.linalg.norm(vco[:, None, :] - closest, axis=2)
        nearest = np.argmin(dist, axis=1)
        for k, vi in enumerate(unw):
            W[int(vi), bidx[cand_names[int(nearest[k])]]] = 1.0

    # Strict crawler hide_legs() isolation:
    # Leg vertices have 0 weight on Hips/Spine/etc.; non-leg vertices have 0 weight on legs.
    if isolate_legs:
        leg_cols = [bidx[bn] for bn in LEG_BONES]
        non_leg_cols = [i for i in range(nb) if i not in leg_cols]
        leg_sum = W[:, leg_cols].sum(axis=1)
        is_leg = leg_sum >= 0.45
        if clamp_skirt_above_z is not None:
            vco_all = np.empty(nv * 3, dtype=np.float32)
            obj.data.vertices.foreach_get("co", vco_all)
            vco_all = vco_all.reshape(-1, 3)
            # Never hide torso/hips/skirt verts, or above hip split
            is_leg = is_leg & (vco_all[:, 2] < clamp_skirt_above_z)
        if np.any(is_leg):
            for c in non_leg_cols:
                W[is_leg, c] = 0.0
        not_leg = ~is_leg
        if np.any(not_leg):
            W[not_leg, bidx["Hips"]] += W[not_leg][:, leg_cols].sum(axis=1)
            for c in leg_cols:
                W[not_leg, c] = 0.0
        # Ensure L vs R legs never mix
        l_cols = [bidx["ThighL"], bidx["ShinL"], bidx["FootL"]]
        r_cols = [bidx["ThighR"], bidx["ShinR"], bidx["FootR"]]
        l_win = W[:, l_cols].sum(axis=1) >= W[:, r_cols].sum(axis=1)
        for c in r_cols:
            W[is_leg & l_win, c] = 0.0
        for c in l_cols:
            W[is_leg & (~l_win), c] = 0.0

    # Strict headshot isolation:
    # Head/Jaw vertices belong strictly to Head/Jaw; torso vertices have 0 weight on Head/Jaw.
    if isolate_head:
        head_cols = [bidx[bn] for bn in HEAD_BONES]
        non_head_cols = [i for i in range(nb) if i not in head_cols]
        head_sum = W[:, head_cols].sum(axis=1)
        is_head = head_sum >= 0.45
        if np.any(is_head):
            for c in non_head_cols:
                W[is_head, c] = 0.0
        not_head = ~is_head
        if np.any(not_head):
            for c in head_cols:
                W[not_head, c] = 0.0

    # Top-4 prune + normalize per vertex
    for vi in range(nv):
        row = W[vi]
        nz = np.where(row > 0.002)[0]
        if len(nz) > 4:
            top4 = nz[np.argsort(row[nz])[-4:]]
            keep = np.zeros(nb, dtype=bool)
            keep[top4] = True
            row[~keep] = 0.0
        s = float(row.sum())
        if s > 1e-6:
            W[vi] = row / s
        else:
            W[vi, bidx["Spine"]] = 1.0

    for vg in src_groups:
        obj.vertex_groups.remove(vg)
    for bi, bn in enumerate(ZOMBIE_BONES):
        vg = obj.vertex_groups.new(name=bn)
        col = W[:, bi]
        for vi in np.where(col > 0.002)[0]:
            vg.add([int(vi)], float(col[vi]), "REPLACE")


def bake_arms_down(arm_obj, meshes, target_deg_below_horiz=68.0):
    """Rotate UpperArmL/R down into natural hanging zombie rest pose and bake mesh."""
    sh_l = arm_obj.data.bones["UpperArmL"].head_local
    el_l = arm_obj.data.bones["UpperArmL"].tail_local
    # In +Y facing space, Left is -X, Right is +X!
    cur_deg = math.degrees(math.atan2(sh_l.z - el_l.z, max(1e-4, abs(el_l.x - sh_l.x))))
    delta_deg = target_deg_below_horiz - cur_deg
    print(f"  Arm rest angle below horizontal: {cur_deg:.1f} deg (target {target_deg_below_horiz:.1f} deg)")
    if delta_deg <= 2.0:
        return

    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="POSE")
    rad = math.radians(delta_deg)
    # In +Y facing space, Left is at -X (rotating clockwise around +Y moves -X down toward -Z: negative Y rot!),
    # Right is at +X (rotating CCW around +Y moves +X down toward -Z: positive Y rot!).
    sign_l = -1.0 if sh_l.x < 0.0 else 1.0
    for bname, sign_y in (("UpperArmL", sign_l), ("UpperArmR", -sign_l)):
        pb = arm_obj.pose.bones[bname]
        b3 = arm_obj.data.bones[bname].matrix_local.to_3x3()
        wrot = Matrix.Rotation(sign_y * rad, 3, "Y")
        pb.rotation_mode = "QUATERNION"
        pb.rotation_quaternion = (b3.inverted() @ wrot @ b3).to_quaternion()

        # Subtle forward hang in Forearm (+14 deg toward +Y face)
        fb = arm_obj.pose.bones[bname.replace("UpperArm", "Forearm")]
        fb3 = arm_obj.data.bones[bname.replace("UpperArm", "Forearm")].matrix_local.to_3x3()
        frot = Matrix.Rotation(math.radians(-14.0), 3, "X")
        fb.rotation_mode = "QUATERNION"
        fb.rotation_quaternion = (fb3.inverted() @ frot @ fb3).to_quaternion()

    bpy.context.view_layer.update()
    bpy.ops.object.mode_set(mode="OBJECT")

    for m in meshes:
        bpy.ops.object.select_all(action="DESELECT")
        m.select_set(True)
        bpy.context.view_layer.objects.active = m
        bpy.ops.object.modifier_apply(modifier="Armature")

    bpy.ops.object.select_all(action="DESELECT")
    arm_obj.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="POSE")
    bpy.ops.pose.armature_apply(selected=False)
    bpy.ops.object.mode_set(mode="OBJECT")

    for m in meshes:
        m.parent = arm_obj
        mod = m.modifiers.new("Armature", "ARMATURE")
        mod.object = arm_obj


def finalize_and_export(arm_obj, meshes, out_glb):
    sanitize_and_dedupe_materials(meshes, max_res=2048, secondary_res=1024)

    bpy.ops.object.select_all(action="DESELECT")
    for m in meshes:
        m.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    if len(meshes) > 1:
        bpy.ops.object.join()
    body = meshes[0]
    body.name = "Zombie_Body"
    body.data.name = "Zombie_Body_Mesh"

    mn, mx = world_bbox([body])
    tris = sum(max(1, len(p.vertices) - 2) for p in body.data.polygons)
    mats = [s.material.name for s in body.material_slots if s.material]
    hb = arm_obj.data.bones["Head"].head_local
    print(f"  Result: verts={len(body.data.vertices)} tris={tris} mats={mats}")
    print(f"  Bounds: X=({mn.x:.3f}..{mx.x:.3f}) Y=({mn.y:.3f}..{mx.y:.3f}) Z=({mn.z:.3f}..{mx.z:.3f})")
    print(f"  Head bone origin: ({hb.x:.3f}, {hb.y:.3f}, {hb.z:.3f}) -> Godot Eye target: Y={hb.z+0.11:.3f}, Yfwd={hb.y+0.105:.3f}")

    os.makedirs(os.path.dirname(out_glb), exist_ok=True)
    bpy.ops.object.select_all(action="DESELECT")
    arm_obj.select_set(True)
    body.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.export_scene.gltf(
        filepath=out_glb,
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=True,
        export_skins=True,
        export_materials="EXPORT",
        export_tangents=True,
    )
    mb = os.path.getsize(out_glb) / (1024.0 * 1024.0)
    print(f"  EXPORTED: {out_glb} ({mb:.2f} MB)")


def arp_segments(arm_obj):
    mw = arm_obj.matrix_world
    bones = arm_obj.data.bones

    def bh(name):
        b = bones.get(name)
        return (mw @ b.head_local) if b else None

    def bt(name):
        b = bones.get(name)
        return (mw @ b.tail_local) if b else None

    th_l = bh("thigh.l")
    hips_z = (th_l.z + 0.03) if th_l else 0.92
    sp1 = bh("spine_01.x")
    hips_h = Vector((0.0, sp1.y if sp1 else 0.0, hips_z))
    sp1_h = sp1 or (hips_h + Vector((0.0, 0.0, 0.08)))
    sp2_h = bh("spine_02.x") or (sp1_h + Vector((0.0, 0.0, 0.14)))
    sp3_h = bh("spine_03.x") or (sp2_h + Vector((0.0, 0.0, 0.14)))
    neck_h = bh("neck.x") or (sp3_h + Vector((0.0, 0.0, 0.14)))
    head_h = bh("head.x") or (neck_h + Vector((0.0, 0.0, 0.06)))
    head_t = Vector((head_h.x, head_h.y, head_h.z + 0.21))

    segs = {
        "Hips": (hips_h, sp1_h),
        "Spine": (sp1_h, sp2_h),
        "Chest": (sp2_h, sp3_h),
        "Head": (head_h, head_t),
        "Jaw": (head_h + Vector((0.0, 0.03, 0.02)), head_h + Vector((0.0, 0.09, 0.01))),
    }
    for arp_s, z_s in (("l", "L"), ("r", "R")):
        ar_h = bh(f"arm.{arp_s}")
        fa_h = bh(f"forearm.{arp_s}")
        hd_h = bh(f"hand.{arp_s}")
        hd_t = bt(f"hand.{arp_s}")
        segs[f"UpperArm{z_s}"] = (ar_h, fa_h)
        segs[f"Forearm{z_s}"] = (fa_h, hd_h)
        segs[f"Hand{z_s}"] = (hd_h, hd_t or (hd_h + Vector((0.0, 0.0, -0.09))))

        th_h = bh(f"thigh.{arp_s}")
        lg_h = bh(f"leg.{arp_s}")
        ft_h = bh(f"foot.{arp_s}")
        to_t = bt(f"toes_01.{arp_s}") or bt(f"foot.{arp_s}")
        if th_h and lg_h and ft_h:
            segs[f"Thigh{z_s}"] = (th_h, lg_h)
            segs[f"Shin{z_s}"] = (lg_h, ft_h)
            segs[f"Foot{z_s}"] = (ft_h, to_t or (ft_h + Vector((0.0, 0.10, -0.04))))
    return segs


def align_head_bone_to_eyes(segs, eye_center_pos):
    """Place Head bone origin at (0, eye_y - 0.105, eye_z - 0.11) for _attach_pinprick_eyes."""
    head_h = Vector((0.0, eye_center_pos.y - 0.105, eye_center_pos.z - 0.11))
    head_t = head_h + Vector((0.0, 0.0, 0.22))
    segs["Head"] = (head_h, head_t)


# ---------------------------------------------------------------------------
# 1. ZOMBIE WALKER (Chained_Monster stripped)
# ---------------------------------------------------------------------------
def build_walker():
    print("\n=== BUILDING ZOMBIE WALKER (Chained_Monster) ===")
    clear_scene()
    bpy.ops.import_scene.gltf(filepath=CHAINED_SRC)

    strip_keys = ("pillory", "sphere", "leg chain", "bag_low", "icosphere")
    meshes = []
    src_arm = None
    for obj in list(bpy.data.objects):
        if obj.type == "ARMATURE":
            src_arm = obj
        elif obj.type == "MESH":
            nm = obj.name.lower()
            if any(k in nm for k in strip_keys) or len(obj.data.vertices) < 10:
                bpy.data.objects.remove(obj, do_unlink=True)
            else:
                meshes.append(obj)

    detach_and_bake_rest(meshes + [src_arm])
    mn, mx = world_bbox(meshes)
    scale = 1.78 / max(0.1, mx.z - mn.z)
    offset = Vector((-(mn.x + mx.x) * 0.5 * scale, -(mn.y + mx.y) * 0.5 * scale, -mn.z * scale))
    transform_objs(meshes + [src_arm], scale=scale, offset=offset, rot_z=math.pi)

    segs = arp_segments(src_arm)
    # Find eye center from Eyes_low in +Y facing space
    eye_obj = next((m for m in meshes if "eye" in m.name.lower()), None)
    if eye_obj:
        emn, emx = world_bbox([eye_obj])
        align_head_bone_to_eyes(segs, (emn + emx) * 0.5)
    bpy.data.objects.remove(src_arm, do_unlink=True)

    hip_split_z = float(segs["ThighL"][0].z) + 0.06
    for m in meshes:
        nm_l = m.name.lower()
        forced = "Head" if "eye" in nm_l else ("Chest" if "rope" in nm_l and "neck" not in nm_l else None)
        # Never assign leg weights to loincloth (drees_low) so hide_legs() leaves waist cloth intact
        clamp_z = -1.0 if "drees" in nm_l else hip_split_z
        if "leg" in nm_l and "shackles" in nm_l:
            mmn, mmx = world_bbox([m])
            cx = (mmn.x + mmx.x) * 0.5
            forced = "ShinR" if cx >= 0.0 else "ShinL"
        remap_to_zombie_weights(m, segs, lambda g: ARP_TO_ZOMBIE.get(g), force_bone=forced, clamp_skirt_above_z=clamp_z)

    arm_obj = create_zombie_armature(segs)
    for m in meshes:
        m.parent = arm_obj
        mod = m.modifiers.new("Armature", "ARMATURE")
        mod.object = arm_obj

    # Trim vertices inside neck_rope if it hangs weirdly? Print neck_rope bounds first (we saw earlier).
    bake_arms_down(arm_obj, meshes, target_deg_below_horiz=68.0)
    finalize_and_export(arm_obj, meshes, OUT_WALKER_V2)
    shutil.copy2(OUT_WALKER_V2, OUT_WALKER)
    print(f"  COPIED: {OUT_WALKER}")


# ---------------------------------------------------------------------------
# 2. ZOMBIE BLOATER (Bloodfang brute mutant)
# ---------------------------------------------------------------------------
def build_bloater():
    print("\n=== BUILDING ZOMBIE BLOATER (Bloodfang) ===")
    clear_scene()
    bpy.ops.import_scene.gltf(filepath=BLOODFANG_SRC)

    meshes = []
    src_arm = None
    for obj in list(bpy.data.objects):
        if obj.type == "ARMATURE":
            src_arm = obj
        elif obj.type == "MESH":
            if "icosphere" in obj.name.lower() or len(obj.data.vertices) < 10:
                bpy.data.objects.remove(obj, do_unlink=True)
            else:
                meshes.append(obj)

    detach_and_bake_rest(meshes + [src_arm])
    mn, mx = world_bbox(meshes)
    scale = 1.92 / max(0.1, mx.z - mn.z)
    offset = Vector((-(mn.x + mx.x) * 0.5 * scale, -(mn.y + mx.y) * 0.5 * scale, -mn.z * scale))
    transform_objs(meshes + [src_arm], scale=scale, offset=offset, rot_z=math.pi)

    mw = src_arm.matrix_world
    bones = src_arm.data.bones
    bh = lambda n: (mw @ bones[n].head_local) if n in bones else None
    bt = lambda n: (mw @ bones[n].tail_local) if n in bones else None

    segs = {
        "Hips": (bh("DEF-spine"), bh("DEF-spine.001")),
        "Spine": (bh("DEF-spine.001"), bh("DEF-spine.003")),
        "Chest": (bh("DEF-spine.003"), bh("DEF-spine.005")),
        "Head": (bh("DEF-spine.006"), bt("DEF-spine.006")),
        "Jaw": (bh("DEF-jaw"), bt("DEF-jaw")),
    }
    for s in ("L", "R"):
        ua_h = bh(f"DEF-upper_arm.{s}")
        fa_h = bh(f"DEF-forearm.{s}")
        hd_h = bh(f"DEF-hand.{s}")
        hd_t = bt(f"DEF-hand.{s}")
        segs[f"UpperArm{s}"] = (ua_h, fa_h)
        segs[f"Forearm{s}"] = (fa_h, hd_h)
        segs[f"Hand{s}"] = (hd_h, hd_t)

        th_h = bh(f"DEF-thigh.{s}")
        sh_h = bh(f"DEF-shin.{s}")
        ft_h = bh(f"DEF-foot.{s}")
        to_t = bt(f"DEF-toe.{s}") or bt(f"DEF-foot.{s}")
        segs[f"Thigh{s}"] = (th_h, sh_h)
        segs[f"Shin{s}"] = (sh_h, ft_h)
        segs[f"Foot{s}"] = (ft_h, to_t)

    eye_obj = next((m for m in meshes if "eye" in m.name.lower()), None)
    if eye_obj:
        emn, emx = world_bbox([eye_obj])
        align_head_bone_to_eyes(segs, (emn + emx) * 0.5)
    bpy.data.objects.remove(src_arm, do_unlink=True)

    hip_split_z = float(segs["ThighL"][0].z) + 0.08
    for m in meshes:
        forced = "Head" if "eye" in m.name.lower() else None
        remap_to_zombie_weights(m, segs, rigify_vg_to_zombie, force_bone=forced, clamp_skirt_above_z=hip_split_z)

    arm_obj = create_zombie_armature(segs)
    for m in meshes:
        m.parent = arm_obj
        mod = m.modifiers.new("Armature", "ARMATURE")
        mod.object = arm_obj

    # Slightly wider hulking arm angle (~60 deg below horizontal so broad biceps don't clip ribs)
    bake_arms_down(arm_obj, meshes, target_deg_below_horiz=60.0)
    finalize_and_export(arm_obj, meshes, OUT_BLOATER)


# ---------------------------------------------------------------------------
# 3. ZOMBIE RUNNER (Faceless Entity + Chained_Monster rotted lower legs)
# ---------------------------------------------------------------------------
def delete_faces_by_vert_mask(mesh_obj, keep_vert_mask):
    """Keep only polygons whose vertices ALL pass keep_vert_mask, then clean loose verts."""
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(mesh_obj.data)
    bm.verts.ensure_lookup_table()
    kill_faces = [f for f in bm.faces if not any(keep_vert_mask[v.index] for v in f.verts)]
    bmesh.ops.delete(bm, geom=kill_faces, context="FACES")
    loose = [v for v in bm.verts if len(v.link_faces) == 0]
    bmesh.ops.delete(bm, geom=loose, context="VERTS")
    bm.to_mesh(mesh_obj.data)
    bm.free()
    mesh_obj.data.update()


def build_runner():
    print("\n=== BUILDING ZOMBIE RUNNER (Faceless_Entity + Rotted Legs) ===")
    clear_scene()
    # Part A: extract scaled Chained_Monster lower legs (Z < 0.90m, ground Z=0) facing +Y
    bpy.ops.import_scene.gltf(filepath=CHAINED_SRC)
    leg_src = next(o for o in bpy.data.objects if o.type == "MESH" and "undead body" in o.name.lower())
    c_arm = next(o for o in bpy.data.objects if o.type == "ARMATURE")
    for o in list(bpy.data.objects):
        if o not in (leg_src, c_arm):
            bpy.data.objects.remove(o, do_unlink=True)
    detach_and_bake_rest([leg_src, c_arm])
    cmn, cmx = world_bbox([leg_src])
    cscale = 1.76 / max(0.1, cmx.z - cmn.z)
    coff = Vector((-(cmn.x + cmx.x) * 0.5 * cscale, -(cmn.y + cmx.y) * 0.5 * cscale, -cmn.z * cscale))
    transform_objs([leg_src, c_arm], scale=cscale, offset=coff, rot_z=math.pi)
    leg_segs = arp_segments(c_arm)
    bpy.data.objects.remove(c_arm, do_unlink=True)

    # Keep pelvis + leg vertices (Z <= 1.04m inside hip width) so raised front cloak leaves zero crotch/hip gap
    thigh_names = ("thigh_", "leg_", "foot.", "toes_")
    leg_vg_idxs = {vg.index for vg in leg_src.vertex_groups if any(vg.name.startswith(k) for k in thigh_names)}
    keep_leg = []
    hip_z = float(leg_segs["ThighL"][0].z) + 0.02
    for v in leg_src.data.vertices:
        lw = sum(g.weight for g in v.groups if g.group in leg_vg_idxs)
        keep_leg.append((lw >= 0.35 or v.co.z >= hip_z - 0.08) and v.co.z <= 1.04 and abs(v.co.x) < 0.23)
    delete_faces_by_vert_mask(leg_src, keep_leg)
    leg_src.name = "Runner_Legs"
    # Move leg mesh out of way cleanly by hiding temporarily? No, we'll append after Faceless import,
    # OR import Faceless right into same scene! Check object names: clear collections carefully.
    leg_data_name = leg_src.data.name

    # Part B: Import Faceless_Entity into same scene!
    before_objs = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=FACELESS_SRC)
    faceless_objs = [o for o in bpy.data.objects if o not in before_objs]

    f_arm = None
    f_meshes = []
    for o in faceless_objs:
        if o.type == "ARMATURE":
            f_arm = o
        elif o.type == "MESH":
            nm = o.name.lower()
            if "icosphere" in nm or "knife" in nm or len(o.data.vertices) < 10:
                bpy.data.objects.remove(o, do_unlink=True)
            else:
                f_meshes.append(o)

    detach_and_bake_rest(f_meshes + [f_arm])
    fmn, fmx = world_bbox(f_meshes)
    # Match Faceless cowl height to ~1.78m standing above ground (cloak bottom ~0.095m above ankles)
    fscale = 1.76 / max(0.1, fmx.z)
    foff = Vector((-(fmn.x + fmx.x) * 0.5 * fscale, -(fmn.y + fmx.y) * 0.5 * fscale, 0.0))
    transform_objs(f_meshes + [f_arm], scale=fscale, offset=foff, rot_z=math.pi)

    f_segs = arp_segments(f_arm)
    # Merge leg segments into f_segs
    for k in ("ThighL", "ShinL", "FootL", "ThighR", "ShinR", "FootR"):
        f_segs[k] = leg_segs[k]
    bpy.data.objects.remove(f_arm, do_unlink=True)

    # Eye anchor inside Faceless cowl opening: look at head bone + forward face
    hb = f_segs["Head"][0]
    align_head_bone_to_eyes(f_segs, Vector((0.0, hb.y + 0.085, hb.z + 0.08)))

    # Tattered high-low mantle trim on cloak meshes (preserving sleeves/hands) so sprinting legs never clip
    for m in f_meshes:
        arm_vgs = {
            vg.index for vg in m.vertex_groups
            if ARP_TO_ZOMBIE.get(vg.name, "") in ("UpperArmL", "ForearmL", "HandL", "UpperArmR", "ForearmR", "HandR")
        }
        keep_cloak = []
        for v in m.data.vertices:
            arm_w = sum(g.weight for g in v.groups if g.group in arm_vgs)
            if arm_w >= 0.12 or v.co.z >= 1.02:
                keep_cloak.append(True)
            else:
                theta = math.atan2(v.co.x, v.co.y)
                frontness = 0.5 + 0.5 * math.cos(theta)
                z_hem = (
                    0.95 * frontness
                    + 0.66 * (1.0 - frontness)
                    + 0.04 * math.sin(7.0 * theta + 0.6)
                    + 0.025 * math.cos(13.0 * theta - 1.1)
                )
                keep_cloak.append(v.co.z >= z_hem)
        if any(keep_cloak) and not all(keep_cloak):
            delete_faces_by_vert_mask(m, keep_cloak)
        arm_vgs_after = {
            vg.index for vg in m.vertex_groups
            if ARP_TO_ZOMBIE.get(vg.name, "") in ("UpperArmL", "ForearmL", "HandL", "UpperArmR", "ForearmR", "HandR")
        }
        for v in m.data.vertices:
            arm_w = sum(g.weight for g in v.groups if g.group in arm_vgs_after)
            if arm_w < 0.12 and v.co.z < 0.96 and v.co.y < 0.0:
                v.co.y -= 0.07 * min(1.0, (0.96 - v.co.z) / 0.30)
        m.data.update()

    for m in f_meshes:
        remap_to_zombie_weights(m, f_segs, lambda g: ARP_TO_ZOMBIE.get(g), isolate_legs=True, isolate_head=True, clamp_skirt_above_z=-1.0)
    remap_to_zombie_weights(leg_src, f_segs, lambda g: ARP_TO_ZOMBIE.get(g), isolate_legs=True, isolate_head=False, clamp_skirt_above_z=hip_z + 0.03)

    all_meshes = f_meshes + [leg_src]
    arm_obj = create_zombie_armature(f_segs)
    for m in all_meshes:
        m.parent = arm_obj
        mod = m.modifiers.new("Armature", "ARMATURE")
        mod.object = arm_obj

    bake_arms_down(arm_obj, all_meshes, target_deg_below_horiz=68.0)
    finalize_and_export(arm_obj, all_meshes, OUT_RUNNER_V2)


# ---------------------------------------------------------------------------
# 4. ZOMBIE SOLDIER (Ghost combat armor/helmet + Chained rotted skull + blood/grime)
# ---------------------------------------------------------------------------
def apply_blood_grime_to_images(meshes):
    """Mutate copied BaseColor images on soldier gear to add mud/grime & arterial bloodstains."""
    processed = {}
    rng = np.random.default_rng(1337)
    for obj in meshes:
        for slot in obj.material_slots:
            mat = slot.material
            if not mat:
                continue
            bc_img, _, _ = find_material_images(mat)
            if not bc_img or bc_img.size[0] == 0:
                continue
            nm = mat.name.lower()
            if "skull" in nm or "eye" in nm or "undead" in nm:
                continue
            if bc_img.name in processed:
                continue
            processed[bc_img.name] = True

            w, h = bc_img.size
            arr = np.empty(w * h * 4, dtype=np.float32)
            bc_img.pixels.foreach_get(arr)
            img = arr.reshape(h, w, 4)

            # Darken & add earthy grime tint
            img[:, :, 0] *= 0.78
            img[:, :, 1] *= 0.72
            img[:, :, 2] *= 0.64

            # Procedural organic splatter + drip streaks across UV canvas
            yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
            xx /= float(w)
            yy /= float(h)
            noise = (
                0.45 * np.sin(xx * 23.0 + np.cos(yy * 17.0) * 1.8)
                + 0.35 * np.cos(yy * 31.0 + np.sin(xx * 19.0) * 1.5)
                + 0.20 * np.sin((xx + yy) * 47.0)
            )
            mask = np.clip((noise - 0.34) * 2.2, 0.0, 1.0)
            # Scattered blood pools
            blood = np.zeros((h, w), dtype=np.float32)
            for _ in range(28):
                cx = float(rng.uniform(0.06, 0.94))
                cy = float(rng.uniform(0.06, 0.94))
                rx = float(rng.uniform(0.03, 0.13))
                ry = float(rng.uniform(0.04, 0.18))
                d2 = ((xx - cx) / rx) ** 2 + ((yy - cy) / ry) ** 2
                blob = np.clip(1.0 - d2 + noise * 0.25, 0.0, 1.0)
                blood = np.maximum(blood, blob)
            blood_m = np.clip(blood * (0.55 + 0.45 * mask), 0.0, 0.90)
            img[:, :, 0] = img[:, :, 0] * (1.0 - blood_m) + 0.36 * blood_m
            img[:, :, 1] = img[:, :, 1] * (1.0 - blood_m) + 0.015 * blood_m
            img[:, :, 2] = img[:, :, 2] * (1.0 - blood_m) + 0.012 * blood_m
            np.clip(img, 0.0, 1.0, out=img)
            bc_img.pixels.foreach_set(img.ravel())
            bc_img.update()


def filter_polygons_by_material(mesh_obj, allow_substrings):
    import bmesh
    keep_mat_idxs = {
        i for i, s in enumerate(mesh_obj.material_slots)
        if s.material and any(k in s.material.name.lower() for k in allow_substrings)
    }
    bm = bmesh.new()
    bm.from_mesh(mesh_obj.data)
    kill = [f for f in bm.faces if f.material_index not in keep_mat_idxs]
    bmesh.ops.delete(bm, geom=kill, context="FACES")
    loose = [v for v in bm.verts if len(v.link_faces) == 0]
    bmesh.ops.delete(bm, geom=loose, context="VERTS")
    bm.to_mesh(mesh_obj.data)
    bm.free()
    mesh_obj.data.update()


def build_soldier():
    print("\n=== BUILDING ZOMBIE SOLDIER (Ghost Armor/Helmet + Rotted Skull) ===")
    clear_scene()
    # Part A: Import Chained_Monster skull/neck + eyes ONLY
    bpy.ops.import_scene.gltf(filepath=CHAINED_SRC)
    c_body = next(o for o in bpy.data.objects if o.type == "MESH" and "undead body" in o.name.lower())
    c_eyes = next(o for o in bpy.data.objects if o.type == "MESH" and "eye" in o.name.lower())
    c_arm = next(o for o in bpy.data.objects if o.type == "ARMATURE")
    for o in list(bpy.data.objects):
        if o not in (c_body, c_eyes, c_arm):
            bpy.data.objects.remove(o, do_unlink=True)
    detach_and_bake_rest([c_body, c_eyes, c_arm])
    cmn, cmx = world_bbox([c_body])
    cscale = 1.80 / max(0.1, cmx.z - cmn.z)
    coff = Vector((-(cmn.x + cmx.x) * 0.5 * cscale, -(cmn.y + cmx.y) * 0.5 * cscale, -cmn.z * cscale))
    transform_objs([c_body, c_eyes, c_arm], scale=cscale, offset=coff, rot_z=math.pi)
    bpy.data.objects.remove(c_arm, do_unlink=True)

    # Keep only neck/head vertices and exclude wide clavicle/shoulder skin
    keep_skull = [
        v.co.z >= 1.46 and (v.co.z >= 1.56 or math.hypot(v.co.x, v.co.y) <= 0.095)
        for v in c_body.data.vertices
    ]
    delete_faces_by_vert_mask(c_body, keep_skull)
    # Tuck upper/back skull inside tactical helmet envelope so cranium never pokes outside helmet
    for v in c_body.data.vertices:
        if v.co.z > 1.62:
            rel = v.co - Vector((0.0, 0.02, 1.63))
            rel.x *= 0.80
            if rel.y < 0.03:
                rel.y *= 0.72
            else:
                rel.y *= 0.90
            if rel.z > 0.04:
                rel.z = 0.04 + (rel.z - 0.04) * 0.58
            v.co = Vector((0.0, 0.02, 1.63)) + rel
        elif v.co.z < 1.54:
            # Keep narrow rotting neck inside Ghost collar
            rel = v.co - Vector((0.0, 0.0, 1.48))
            rel.x *= 0.95
            rel.y *= 0.95
            v.co = Vector((0.0, 0.0, 1.48)) + rel
    c_body.data.update()
    c_body.name = "Zombie_Skull"
    c_eyes.name = "Zombie_Eyes"

    # Part B: Import Ghost tactical soldier (keep Body, Back_Pack, Glove, Pistol_Holder, and Helmet+headset from Head_2)
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=GHOST_SRC)
    g_arm = None
    g_meshes = []
    keep_ghost = {"Body", "Back_Pack", "Glove", "Pistol_Holder", "Head_2"}
    for o in bpy.data.objects:
        if o in before:
            continue
        if o.type == "ARMATURE":
            if o.name.startswith("rig"):
                g_arm = o
            else:
                bpy.data.objects.remove(o, do_unlink=True)
        elif o.type == "MESH":
            if o.name in keep_ghost:
                g_meshes.append(o)
            else:
                bpy.data.objects.remove(o, do_unlink=True)

    detach_and_bake_rest(g_meshes + [g_arm])
    gmn, gmx = world_bbox(g_meshes)
    gscale = 1.80 / max(0.1, gmx.z - gmn.z)
    goff = Vector((0.0, 0.0, -gmn.z * gscale))
    transform_objs(g_meshes + [g_arm], scale=gscale, offset=goff, rot_z=math.pi)

    # Filter Head_2 to ONLY Helmet & headset (drop clean Skull_Mask / HeadMask_2 / Ghost eyes)
    for m in g_meshes:
        if m.name == "Head_2":
            filter_polygons_by_material(m, ("helmet", "headset"))

    # Fine-align Chained skull + eyes directly into Ghost eye opening under helmet brim
    emn, emx = world_bbox([c_eyes])
    eye_center = (emn + emx) * 0.5
    # Ghost's eye line sits around Y=+0.085..0.105 forward, Z=1.675 in +Y facing space
    shift = Vector((0.0 - eye_center.x, 0.095 - eye_center.y, 1.665 - eye_center.z))
    transform_objs([c_body, c_eyes], scale=1.0, offset=shift, rot_z=0.0)

    segs = arp_segments(g_arm)
    bpy.data.objects.remove(g_arm, do_unlink=True)

    emn2, emx2 = world_bbox([c_eyes])
    align_head_bone_to_eyes(segs, (emn2 + emx2) * 0.5)

    hip_split_z = float(segs["ThighL"][0].z) + 0.06
    for m in g_meshes:
        # Head_2 (helmet/headset) is strictly locked 1.0 onto Head!
        forced = "Head" if m.name == "Head_2" else None
        remap_to_zombie_weights(m, segs, lambda g: ARP_TO_ZOMBIE.get(g), force_bone=forced, clamp_skirt_above_z=hip_split_z)

    # Skull below neck blends slightly or force upper verts >= 1.50 to Head so headshot kills clean skull
    remap_to_zombie_weights(c_body, segs, lambda g: "Head", force_bone="Head", isolate_legs=False, isolate_head=True)
    remap_to_zombie_weights(c_eyes, segs, lambda g: "Head", force_bone="Head", isolate_legs=False, isolate_head=True)

    all_meshes = g_meshes + [c_body, c_eyes]
    apply_blood_grime_to_images(all_meshes)

    arm_obj = create_zombie_armature(segs)
    for m in all_meshes:
        m.parent = arm_obj
        mod = m.modifiers.new("Armature", "ARMATURE")
        mod.object = arm_obj

    bake_arms_down(arm_obj, all_meshes, target_deg_below_horiz=78.0)
    finalize_and_export(arm_obj, all_meshes, OUT_SOLDIER_V2)


# ---------------------------------------------------------------------------
# 5. VERIFICATION RENDER SHEET
# ---------------------------------------------------------------------------
def pose_test_zombie(arm_obj, mode="reach"):
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="POSE")

    def rot_world(bname, euler_xyz):
        pb = arm_obj.pose.bones[bname]
        b3 = arm_obj.data.bones[bname].matrix_local.to_3x3()
        wrot = Euler(euler_xyz, "XYZ").to_matrix()
        pb.rotation_mode = "QUATERNION"
        pb.rotation_quaternion = (b3.inverted() @ wrot @ b3).to_quaternion()

    if mode in ("reach", "crawler"):
        # Reach arms forward toward +Y (+82 deg around X) & slight forward hunch
        rot_world("Spine", (math.radians(-10), 0.0, 0.0))
        rot_world("Chest", (math.radians(-12), 0.0, math.radians(6)))
        rot_world("UpperArmL", (math.radians(82), 0.0, math.radians(10)))
        rot_world("UpperArmR", (math.radians(78), 0.0, math.radians(-10)))
        rot_world("ForearmL", (math.radians(22), 0.0, 0.0))
        rot_world("ForearmR", (math.radians(26), 0.0, 0.0))
        rot_world("Jaw", (math.radians(24), 0.0, 0.0))

    if mode == "crawler":
        # Exact ZombieRig.hide_legs() test: ThighL/R scaled to (0.001, 0.001, 0.001) & drop Hips
        for bname in ("ThighL", "ThighR"):
            pb = arm_obj.pose.bones[bname]
            pb.scale = (0.001, 0.001, 0.001)
        arm_obj.pose.bones["Hips"].location = (0.0, 0.0, -0.58)
        rot_world("Hips", (math.radians(-58), 0.0, 0.0))

    if mode == "headshot":
        rot_world("UpperArmL", (math.radians(78), 0.0, math.radians(8)))
        rot_world("UpperArmR", (math.radians(74), 0.0, math.radians(-8)))
        pb = arm_obj.pose.bones["Head"]
        pb.scale = (0.001, 0.001, 0.001)

    bpy.context.view_layer.update()
    bpy.ops.object.mode_set(mode="OBJECT")


def render_verification_sheet():
    print("\n=== RENDERING ZOMBIE VERIFICATION SHEET ===")
    clear_scene()
    # Row 1 (Rest, Z=1.8m higher row or X=-3..-1..+1..+3): 4 zombies in Rest Pose
    # Row 2 (Posed rig checks): Walker Crawler (hide_legs), Runner Reach, Soldier Crawler, Bloater Headshot+Reach
    specs = [
        # (glb_path, x, y, yaw_deg, mode)
        (OUT_WALKER_V2,  -2.20,  0.2, 155.0, "rest"),
        (OUT_RUNNER_V2,  -0.75,  0.2, 165.0, "rest"),
        (OUT_SOLDIER_V2,  0.75,  0.2, -165.0, "rest"),
        (OUT_BLOATER,     2.25,  0.2, -155.0, "rest"),
        (OUT_WALKER_V2,  -1.85, -2.0, 140.0, "crawler"),
        (OUT_RUNNER_V2,  -0.65, -2.0, 145.0, "reach"),
        (OUT_SOLDIER_V2,  0.75, -2.0, -145.0, "crawler"),
        (OUT_BLOATER,     2.25, -2.0, -145.0, "headshot"),
    ]
    for path, x, y, yaw_deg, mode in specs:
        before = set(bpy.data.objects)
        bpy.ops.import_scene.gltf(filepath=path)
        added = [o for o in bpy.data.objects if o not in before]
        arm = next((o for o in added if o.type == "ARMATURE"), None)
        roots = [o for o in added if o.parent is None and o.type == "ARMATURE"]
        for r in roots:
            r.location = (x, y, 0.0)
            r.rotation_mode = "XYZ"
            # Rotate +Y-facing zombie around Z by yaw_deg so it faces camera at -Y with 3/4 angle
            r.rotation_euler = (0.0, 0.0, math.radians(yaw_deg))
        if arm and mode != "rest":
            pose_test_zombie(arm, mode=mode)

    for img in bpy.data.images:
        if img.size[0] > 512 or img.size[1] > 512:
            img.scale(512, 512)

    scene = bpy.context.scene
    scene.render.engine = "BLENDER_EEVEE"
    scene.eevee.taa_render_samples = 8
    scene.eevee.use_shadows = False

    cam_data = bpy.data.cameras.new("Cam")
    cam_data.lens = 42.0
    cam_obj = bpy.data.objects.new("Cam", cam_data)
    scene.collection.objects.link(cam_obj)
    cam_obj.location = (0.0, -9.2, 2.35)
    direction = Vector((0.0, -0.8, 0.92)) - cam_obj.location
    cam_obj.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    scene.camera = cam_obj

    sun_data = bpy.data.lights.new("Sun", type="SUN")
    sun_data.energy = 3.2
    sun = bpy.data.objects.new("Sun", sun_data)
    scene.collection.objects.link(sun)
    sun.rotation_euler = (math.radians(42.0), math.radians(-18.0), math.radians(24.0))

    fill_data = bpy.data.lights.new("Fill", type="SUN")
    fill_data.energy = 1.4
    fill = bpy.data.objects.new("Fill", fill_data)
    scene.collection.objects.link(fill)
    fill.rotation_euler = (math.radians(55.0), math.radians(25.0), math.radians(-120.0))

    world = bpy.data.worlds.new("World")
    scene.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    if bg:
        bg.inputs[0].default_value = (0.16, 0.18, 0.21, 1.0)
        bg.inputs[1].default_value = 1.25

    scene.render.resolution_x = 1600
    scene.render.resolution_y = 900
    scene.render.filepath = SHEET_OUT
    bpy.ops.render.render(write_still=True)
    print(f"RENDERED: {SHEET_OUT}")


if __name__ == "__main__":
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    only = None
    for i, a in enumerate(argv):
        if a == "--only" and i + 1 < len(argv):
            only = {x.strip().lower() for x in argv[i + 1].split(",") if x.strip()}
        elif a.startswith("--only="):
            only = {x.strip().lower() for x in a.split("=", 1)[1].split(",") if x.strip()}
    if only is None or "walker" in only:
        build_walker()
    if only is None or "bloater" in only:
        build_bloater()
    if only is None or "runner" in only:
        build_runner()
    if only is None or "soldier" in only:
        build_soldier()
    if only is None or "sheet" in only:
        render_verification_sheet()

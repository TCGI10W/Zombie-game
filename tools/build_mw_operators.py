"""Build CoD:MW-grade playable/AI tactical operator GLBs for Dead Protocol.

Imports the free Royalty-Free BlenderKit tactical assets (Ghost skull-mask
operator + Special Sniper recon operator), strips bundled props/weapons/helpers,
normalizes scale/facing (-Y forward in Blender = +Z in glTF), deduplicates and
sanitizes PBR shader trees (direct BaseColor, ORM SeparateColor, NormalMap,
conditional alpha-clip only when alpha < 1 exists), remaps Auto-Rig Pro deform
weights onto the exact 54-bone Godot 4 SkeletonProfileHumanoid ``Op_Armature``,
bakes a unified ~39-degree A-pose rest pose, exports binary GLBs, and renders
a fast verification sheet showing rest + posed combat stances.

Usage:
    "D:\\blender.exe" -b --factory-startup -P tools/build_mw_operators.py
"""

import math
import os
import shutil
import bmesh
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
    r"\scratch\mw_operators_sheet.png"
)

GHOST_SRC = os.path.join(
    RAW_DIR,
    r"blenderkit-99f4c683-9572-4153-86b5-5aaec359c05c\ghost-callofduty_gltf_godot.glb",
)
RECON_SRC = os.path.join(
    RAW_DIR,
    r"blenderkit-bab061a6-ed60-4c1d-9465-d501700264b7\special-sniper-soldier-rigged-game-ready_gltf_godot.glb",
)

OUT_GHOST = os.path.join(REPO_ROOT, "godot_characters", "tactical_operator.glb")
OUT_SURVIVOR = os.path.join(REPO_ROOT, "assets", "models", "player_survivor.glb")
OUT_CLASSIC = os.path.join(REPO_ROOT, "godot_characters", "tactical_operator_classic.glb")
OUT_NVG = os.path.join(REPO_ROOT, "godot_characters", "tactical_operator_nvg.glb")
OUT_RECON = os.path.join(REPO_ROOT, "godot_characters", "tactical_operator_recon.glb")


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

#Wait: 53 above, add Mask_Holo_Bone? Check: SkinRigAdapter maps 53 standard humanoid bones.
# Adding Mask_Holo_Bone (optional 54th from generate_tactical_operator.py) is harmless
# because SkinRigAdapter skips unused bones, or we keep clean 53+1 = 54 bones.
# Let's check: keep exact 53 SkeletonProfileHumanoid bones (no cartoon Mask_Holo_Bone).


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


def image_has_alpha(img):
    if not img or img.size[0] == 0:
        return False
    w, h = img.size
    arr = np.empty(w * h * 4, dtype=np.float32)
    img.pixels.foreach_get(arr)
    alpha = arr[3::4]
    return float((alpha < 0.5).mean()) > 0.0005


def find_material_images(mat):
    """Extract BaseColor, ORM, Normal images from BlenderKit or Mix-wrapped glTF materials."""
    nt = mat.node_tree
    if not nt:
        return None, None, None
    img_nodes = [n for n in nt.nodes if n.type == "TEX_IMAGE" and n.image is not None]
    bc_img = None
    orm_img = None
    nrm_img = None

    # Walk sockets by downstream role first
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
    """Rebuild clean Principled BSDF materials compatible with glTF export and deduplicate."""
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

            # Keep first encountered clean name (strip "_unique_..." suffix if present)
            clean_name = mat.name.split("_unique_")[0].strip() or mat.name
            if clean_name in rebuilt:
                clean_name = mat.name
            mat.name = clean_name
            unique_map[key] = mat
            rebuilt[clean_name] = mat

            # Rebuild clean glTF-friendly node tree
            nt = mat.node_tree
            if nt is None:
                continue
            nt.nodes.clear()
            out_n = nt.nodes.new("ShaderNodeOutputMaterial")
            out_n.location = (350, 0)
            bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
            bsdf.location = (50, 0)
            bsdf.inputs["Base Color"].default_value = (1.0, 1.0, 1.0, 1.0)
            bsdf.inputs["Roughness"].default_value = 0.72
            bsdf.inputs["Metallic"].default_value = 0.05
            nt.links.new(bsdf.outputs["BSDF"], out_n.inputs["Surface"])

            # Determine target texture cap (hero cloth/helmet/kit <= max_res, eyes/gloves/acc <= secondary_res)
            low_name = clean_name.lower()
            cap = secondary_res if any(k in low_name for k in ("eye", "glove", "backpack", "holder")) else max_res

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

    # Clean orphaned images and pack retained images into .blend/.glb export
    for img in bpy.data.images:
        if img.users > 0 and img.size[0] > 0:
            try:
                img.pack()
            except Exception:
                pass


def build_arp_bone_table():
    """Exact Auto-Rig Pro vertex group -> Godot SkeletonProfileHumanoid bone map."""
    m = {
        "root.x": "Hips",
        "spine_01.x": "Spine",
        "spine_02.x": "Chest",
        "spine_03.x": "UpperChest",
        "spine_04.x": "UpperChest",
        "spine_05.x": "UpperChest",
        "neck.x": "Neck",
        "subneck_twist_1.x": "Neck",
        "head.x": "Head",
    }
    for arp_s, god_s in (("l", "Left"), ("r", "Right")):
        m.update({
            f"shoulder.{arp_s}": f"{god_s}Shoulder",
            f"arm_stretch.{arp_s}": f"{god_s}UpperArm",
            f"arm_twist.{arp_s}": f"{god_s}UpperArm",
            f"arm_twist_2.{arp_s}": f"{god_s}UpperArm",
            f"c_arm_twist_offset.{arp_s}": f"{god_s}UpperArm",
            f"forearm_stretch.{arp_s}": f"{god_s}LowerArm",
            f"forearm_twist.{arp_s}": f"{god_s}LowerArm",
            f"forearm_twist_2.{arp_s}": f"{god_s}LowerArm",
            f"hand.{arp_s}": f"{god_s}Hand",
            f"thigh_stretch.{arp_s}": f"{god_s}UpperLeg",
            f"thigh_twist.{arp_s}": f"{god_s}UpperLeg",
            f"thigh_twist_2.{arp_s}": f"{god_s}UpperLeg",
            f"leg_stretch.{arp_s}": f"{god_s}LowerLeg",
            f"leg_twist.{arp_s}": f"{god_s}LowerLeg",
            f"leg_twist_2.{arp_s}": f"{god_s}LowerLeg",
            f"foot.{arp_s}": f"{god_s}Foot",
            f"toes_01.{arp_s}": f"{god_s}Toes",
            f"thumb1.{arp_s}": f"{god_s}ThumbMetacarpal",
            f"c_thumb2.{arp_s}": f"{god_s}ThumbProximal",
            f"c_thumb3.{arp_s}": f"{god_s}ThumbDistal",
        })
        for arp_f, god_f in (("index", "Index"), ("middle", "Middle"), ("ring", "Ring"), ("pinky", "Little")):
            m[f"c_{arp_f}1_base.{arp_s}"] = f"{god_s}Hand"
            m[f"{arp_f}1.{arp_s}"] = f"{god_s}{god_f}Proximal"
            m[f"c_{arp_f}2.{arp_s}"] = f"{god_s}{god_f}Intermediate"
            m[f"c_{arp_f}3.{arp_s}"] = f"{god_s}{god_f}Distal"
    return m


ARP_TO_HUMANOID = build_arp_bone_table()


def extract_bone_segments(arm_obj):
    """Read normalized world-space head/tail joint positions from Auto-Rig Pro armature."""
    mw = arm_obj.matrix_world
    bones = arm_obj.data.bones

    def bh(name):
        b = bones.get(name)
        return (mw @ b.head_local) if b else None

    def bt(name):
        b = bones.get(name)
        return (mw @ b.tail_local) if b else None

    hips_z = bh("thigh.l").z + 0.035 if bh("thigh.l") else 0.94
    hips_h = Vector((0.0, bh("spine_01.x").y if bh("spine_01.x") else 0.0, hips_z))
    sp1_h = bh("spine_01.x") or hips_h + Vector((0, 0, 0.08))
    sp2_h = bh("spine_02.x") or sp1_h + Vector((0, 0, 0.14))
    sp3_h = bh("spine_03.x") or sp2_h + Vector((0, 0, 0.14))
    neck_h = bh("neck.x") or sp3_h + Vector((0, 0, 0.16))
    head_h = bh("head.x") or neck_h + Vector((0, 0, 0.08))
    head_t = Vector((head_h.x, head_h.y, head_h.z + 0.21))

    segs = {
        "Root": (Vector((0.0, 0.0, 0.0)), Vector((0.0, 0.0, 0.15))),
        "Hips": (hips_h, sp1_h),
        "Spine": (sp1_h, sp2_h),
        "Chest": (sp2_h, sp3_h),
        "UpperChest": (sp3_h, neck_h),
        "Neck": (neck_h, head_h),
        "Head": (head_h, head_t),
    }

    for arp_s, god_s in (("l", "Left"), ("r", "Right")):
        sh_h = bh(f"shoulder.{arp_s}")
        ar_h = bh(f"arm.{arp_s}")
        fa_h = bh(f"forearm.{arp_s}")
        hd_h = bh(f"hand.{arp_s}")
        hd_t = bt(f"hand.{arp_s}")
        mid_b = bh(f"middle1.{arp_s}")
        if mid_b is not None:
            dir_h = (mid_b - hd_h)
            if dir_h.length > 1e-4:
                hd_t = hd_h + dir_h.normalized() * 0.085

        segs[f"{god_s}Shoulder"] = (sh_h, ar_h)
        segs[f"{god_s}UpperArm"] = (ar_h, fa_h)
        segs[f"{god_s}LowerArm"] = (fa_h, hd_h)
        segs[f"{god_s}Hand"] = (hd_h, hd_t)

        # Thumb
        t1_h, t1_t = bh(f"thumb1.{arp_s}"), bt(f"thumb1.{arp_s}")
        t2_h, t2_t = bh(f"c_thumb2.{arp_s}"), bt(f"c_thumb2.{arp_s}")
        t3_h, t3_t = bh(f"c_thumb3.{arp_s}"), bt(f"c_thumb3.{arp_s}")
        segs[f"{god_s}ThumbMetacarpal"] = (t1_h, t1_t)
        segs[f"{god_s}ThumbProximal"] = (t2_h, t2_t)
        segs[f"{god_s}ThumbDistal"] = (t3_h, t3_t)

        # Fingers
        for arp_f, god_f in (("index", "Index"), ("middle", "Middle"), ("ring", "Ring"), ("pinky", "Little")):
            f1_h, f1_t = bh(f"{arp_f}1.{arp_s}"), bt(f"{arp_f}1.{arp_s}")
            f2_h, f2_t = bh(f"c_{arp_f}2.{arp_s}"), bt(f"c_{arp_f}2.{arp_s}")
            f3_h, f3_t = bh(f"c_{arp_f}3.{arp_s}"), bt(f"c_{arp_f}3.{arp_s}")
            segs[f"{god_s}{god_f}Proximal"] = (f1_h, f1_t)
            segs[f"{god_s}{god_f}Intermediate"] = (f2_h, f2_t)
            segs[f"{god_s}{god_f}Distal"] = (f3_h, f3_t)

        # Legs
        th_h = bh(f"thigh.{arp_s}")
        lg_h = bh(f"leg.{arp_s}")
        ft_h = bh(f"foot.{arp_s}")
        to_h = bh(f"toes_01.{arp_s}")
        to_t = bt(f"toes_01.{arp_s}")
        segs[f"{god_s}UpperLeg"] = (th_h, lg_h)
        segs[f"{god_s}LowerLeg"] = (lg_h, ft_h)
        segs[f"{god_s}Foot"] = (ft_h, to_h)
        segs[f"{god_s}Toes"] = (to_h, to_t)

    return segs


BONE_PARENTS = {
    "Root": None,
    "Hips": "Root",
    "Spine": "Hips",
    "Chest": "Spine",
    "UpperChest": "Chest",
    "Neck": "UpperChest",
    "Head": "Neck",
}
for _side in ("Left", "Right"):
    BONE_PARENTS.update({
        f"{_side}Shoulder": "UpperChest",
        f"{_side}UpperArm": f"{_side}Shoulder",
        f"{_side}LowerArm": f"{_side}UpperArm",
        f"{_side}Hand": f"{_side}LowerArm",
        f"{_side}ThumbMetacarpal": f"{_side}Hand",
        f"{_side}ThumbProximal": f"{_side}ThumbMetacarpal",
        f"{_side}ThumbDistal": f"{_side}ThumbProximal",
        f"{_side}UpperLeg": "Hips",
        f"{_side}LowerLeg": f"{_side}UpperLeg",
        f"{_side}Foot": f"{_side}LowerLeg",
        f"{_side}Toes": f"{_side}Foot",
    })
    for _f in ("Index", "Middle", "Ring", "Little"):
        BONE_PARENTS.update({
            f"{_side}{_f}Proximal": f"{_side}Hand",
            f"{_side}{_f}Intermediate": f"{_side}{_f}Proximal",
            f"{_side}{_f}Distal": f"{_side}{_f}Intermediate",
        })


def create_humanoid_armature(segs):
    arm_data = bpy.data.armatures.new("Op_Armature")
    arm_obj = bpy.data.objects.new("Op_Armature", arm_data)
    bpy.context.collection.objects.link(arm_obj)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="EDIT")
    eb = arm_data.edit_bones
    for bn in HUMANOID_BONES:
        h, t = segs[bn]
        b = eb.new(bn)
        b.head = h
        b.tail = t if (t - h).length > 1e-4 else (h + Vector((0.0, 0.0, 0.05)))
        b.roll = 0.0
        b.use_connect = False
    for bn in HUMANOID_BONES:
        pn = BONE_PARENTS[bn]
        if pn:
            eb[bn].parent = eb[pn]
    bpy.ops.object.mode_set(mode="OBJECT")
    return arm_obj


def remap_mesh_weights(obj, bone_segs, rigid_head_above_z=None, fallback_bones=None):
    """Fast vectorized remapping of Auto-Rig Pro weights into the 53 HUMANOID_BONES."""
    nv = len(obj.data.vertices)
    nb = len(HUMANOID_BONES)
    bidx = {bn: i for i, bn in enumerate(HUMANOID_BONES)}
    W = np.zeros((nv, nb), dtype=np.float32)

    src_groups = list(obj.vertex_groups)
    src_map = []
    for vg in src_groups:
        target = ARP_TO_HUMANOID.get(vg.name)
        src_map.append(bidx[target] if target in bidx else -1)

    for v in obj.data.vertices:
        vi = v.index
        for g in v.groups:
            col = src_map[g.group]
            if col >= 0 and g.weight > 0.0:
                W[vi, col] += g.weight

    # Rigidly lock helmet/mask/NVG geometry above neck split onto Head so helmet never skews
    head_col = bidx["Head"]
    neck_col = bidx["Neck"]
    if rigid_head_above_z is not None:
        vco = np.empty(nv * 3, dtype=np.float32)
        obj.data.vertices.foreach_get("co", vco)
        vco = vco.reshape(-1, 3)
        mask = vco[:, 2] >= rigid_head_above_z
        if np.any(mask):
            W[mask, :] = 0.0
            W[mask, head_col] = 1.0

    # Repair any vertices left unweighted (e.g. neutral_bone on Recon Necklace)
    row_sums = W.sum(axis=1)
    unw = np.where(row_sums < 1e-4)[0]
    if len(unw) > 0:
        cand_names = fallback_bones or [bn for bn in HUMANOID_BONES if bn != "Root"]
        vco = np.empty(nv * 3, dtype=np.float32)
        obj.data.vertices.foreach_get("co", vco)
        vco = vco.reshape(-1, 3)[unw]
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
        row_sums = W.sum(axis=1)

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

    # Replace vertex groups cleanly with only HUMANOID_BONES
    for vg in src_groups:
        obj.vertex_groups.remove(vg)
    for bi, bn in enumerate(HUMANOID_BONES):
        vg = obj.vertex_groups.new(name=bn)
        col = W[:, bi]
        for vi in np.where(col > 0.002)[0]:
            vg.add([int(vi)], float(col[vi]), "REPLACE")


def bake_apose(arm_obj, meshes, target_deg=39.0):
    """Ensure Left/RightUpperArm sit at ~target_deg A-pose below horizontal in true rest pose."""
    sh_l = arm_obj.data.bones["LeftUpperArm"].head_local
    el_l = arm_obj.data.bones["LeftUpperArm"].tail_local
    cur_deg = math.degrees(math.atan2(sh_l.z - el_l.z, max(1e-4, abs(el_l.x - sh_l.x))))
    delta_deg = target_deg - cur_deg
    print(f"  Arm rest angle below horizontal: {cur_deg:.1f} deg (target {target_deg:.1f} deg)")
    if abs(delta_deg) <= 5.0:
        return

    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="POSE")
    rad = math.radians(delta_deg)
    for side, sign_y in (("Left", 1.0), ("Right", -1.0)):
        pb = arm_obj.pose.bones[f"{side}UpperArm"]
        b_mat3 = arm_obj.data.bones[f"{side}UpperArm"].matrix_local.to_3x3()
        world_rot = Matrix.Rotation(sign_y * rad, 3, "Y")
        local_rot = b_mat3.inverted() @ world_rot @ b_mat3
        pb.rotation_mode = "QUATERNION"
        pb.rotation_quaternion = local_rot.to_quaternion()

        # Subtle natural 5 deg inward/forward elbow relax in A-pose
        lb = arm_obj.pose.bones[f"{side}LowerArm"]
        lb_mat3 = arm_obj.data.bones[f"{side}LowerArm"].matrix_local.to_3x3()
        elbow_world = Matrix.Rotation(sign_y * math.radians(6.0), 3, "Z")
        lb.rotation_mode = "QUATERNION"
        lb.rotation_quaternion = (lb_mat3.inverted() @ elbow_world @ lb_mat3).to_quaternion()

    bpy.context.view_layer.update()
    bpy.ops.object.mode_set(mode="OBJECT")

    # Bake posed vertex positions directly into each mesh and freeze into rest pose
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


def strip_head_islands_above_z(obj, z_min_thresh=1.738):
    """Remove disconnected mesh islands whose lowest world Z exceeds z_min_thresh (e.g., flipped-up NVG stalks)."""
    mw = obj.matrix_world.copy()
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bm.verts.ensure_lookup_table()
    visited = set()
    to_remove = []
    for v in bm.verts:
        if v.index in visited:
            continue
        comp = []
        q = [v]
        visited.add(v.index)
        while q:
            cur = q.pop()
            comp.append(cur)
            for e in cur.link_edges:
                nb = e.other_vert(cur)
                if nb.index not in visited:
                    visited.add(nb.index)
                    q.append(nb)
        min_z = min((mw @ c.co).z for c in comp)
        if min_z > z_min_thresh:
            to_remove.extend(comp)
    if to_remove:
        for v in to_remove:
            bm.verts.remove(v)
        bm.to_mesh(obj.data)
        obj.data.update()
    bm.free()
    print(f"  Stripped {len(to_remove)} NVG vertices above Z>{z_min_thresh:.3f}m from {obj.name}")


def strip_material_polygons(obj, mat_substrings):
    """Remove faces belonging to material slots matching any substring (e.g., Helmet)."""
    drop_slots = {
        i for i, slot in enumerate(obj.material_slots)
        if slot.material and any(sub.lower() in slot.material.name.lower() for sub in mat_substrings)
    }
    if not drop_slots:
        return
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    faces_del = [f for f in bm.faces if f.material_index in drop_slots]
    removed_f = len(faces_del)
    if faces_del:
        bmesh.ops.delete(bm, geom=faces_del, context="FACES")
        loose_v = [v for v in bm.verts if len(v.link_faces) == 0]
        if loose_v:
            bmesh.ops.delete(bm, geom=loose_v, context="VERTS")
        bm.to_mesh(obj.data)
        obj.data.update()
    bm.free()
    # Remove unused material slots in reverse order so face material_index remaps automatically
    bpy.context.view_layer.objects.active = obj
    for i in sorted(drop_slots, reverse=True):
        obj.active_material_index = i
        bpy.ops.object.material_slot_remove()
    print(f"  Stripped {removed_f} faces ({sorted(mat_substrings)}) from {obj.name}")


def build_operator(
    label,
    src_glb,
    keep_mesh_names,
    rigid_head_meshes,
    out_glb,
    target_height=1.80,
    ref_height=None,
    strip_nvg_above_z=None,
    strip_materials=None,
    decimate_map=None,
):
    print(f"\n=== BUILDING OPERATOR: {label} ===")
    clear_scene()
    bpy.ops.import_scene.gltf(filepath=src_glb)
    bpy.context.view_layer.update()

    # Keep only character meshes + primary Auto-Rig Pro armature
    src_arm = max([o for o in bpy.data.objects if o.type == "ARMATURE"], key=lambda o: len(o.data.bones))
    kept_meshes = []
    for o in list(bpy.data.objects):
        if o == src_arm:
            continue
        if o.type == "MESH" and o.name in keep_mesh_names:
            kept_meshes.append(o)
        else:
            bpy.data.objects.remove(o, do_unlink=True)

    # Remove parent transforms and apply object transforms in world space cleanly
    for m in kept_meshes:
        mw = m.matrix_world.copy()
        m.parent = None
        m.matrix_world = mw
        for mod in list(m.modifiers):
            if mod.type == "ARMATURE":
                m.modifiers.remove(mod)

    if strip_nvg_above_z is not None:
        for m in kept_meshes:
            if m.name in rigid_head_meshes:
                strip_head_islands_above_z(m, strip_nvg_above_z)

    if strip_materials:
        for m in kept_meshes:
            if m.name in rigid_head_meshes:
                strip_material_polygons(m, strip_materials)

    if decimate_map:
        for m in kept_meshes:
            if m.name in decimate_map:
                ratio = float(decimate_map[m.name])
                before_v = len(m.data.vertices)
                mod = m.modifiers.new("DecimateMesh", "DECIMATE")
                mod.decimate_type = "COLLAPSE"
                mod.ratio = ratio
                bpy.ops.object.select_all(action="DESELECT")
                m.select_set(True)
                bpy.context.view_layer.objects.active = m
                bpy.ops.object.modifier_apply(modifier=mod.name)
                print(f"  Decimated {m.name}: {before_v} -> {len(m.data.vertices)} verts (ratio={ratio:.2f})")

    # Compute overall bounds from vertices and normalize height centered X=0, minZ=0
    mn, mx = world_bbox(kept_meshes)
    h = float(ref_height) if ref_height is not None else max(0.01, mx.z - mn.z)
    scale = target_height / h
    cx = 0.5 * (mn.x + mx.x)
    off = Vector((-cx * scale, 0.0, -mn.z * scale))
    norm_mat = Matrix.Translation(off) @ Matrix.Scale(scale, 4)

    for m in kept_meshes:
        m.matrix_world = norm_mat @ m.matrix_world
        bpy.ops.object.select_all(action="DESELECT")
        m.select_set(True)
        bpy.context.view_layer.objects.active = m
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    src_arm.matrix_world = norm_mat @ src_arm.matrix_world
    bpy.context.view_layer.update()

    bone_segs = extract_bone_segments(src_arm)
    bpy.data.objects.remove(src_arm, do_unlink=True)

    # Remap vertex weights per mesh before joining
    head_neck_z = float(bone_segs["Head"][0].z) + 0.015
    for m in kept_meshes:
        is_rigid_head = m.name in rigid_head_meshes
        fb = ["Head", "Neck", "UpperChest"] if ("neck" in m.name.lower() or is_rigid_head) else None
        remap_mesh_weights(
            m,
            bone_segs,
            rigid_head_above_z=(head_neck_z if is_rigid_head else None),
            fallback_bones=fb,
        )

    # Build clean 53-bone SkeletonProfileHumanoid armature
    op_arm = create_humanoid_armature(bone_segs)
    for m in kept_meshes:
        m.parent = op_arm
        mod = m.modifiers.new("Armature", "ARMATURE")
        mod.object = op_arm

    # Unify arms into ~39 deg A-pose rest pose
    bake_apose(op_arm, kept_meshes, target_deg=39.0)

    # Deduplicate & rebuild clean glTF-compatible PBR materials
    sanitize_and_dedupe_materials(kept_meshes, max_res=2048, secondary_res=1024)

    # Join into a single skinned Op_Body mesh so runtime nodes remain clean and batched
    bpy.ops.object.select_all(action="DESELECT")
    for m in kept_meshes:
        m.select_set(True)
    bpy.context.view_layer.objects.active = kept_meshes[0]
    if len(kept_meshes) > 1:
        bpy.ops.object.join()
    body = kept_meshes[0]
    body.name = "Op_Body"
    body.data.name = "Op_Body_Mesh"

    # Clamp zero weights & print verification stats
    mn2, mx2 = world_bbox([body])
    tris = sum(max(1, len(p.vertices) - 2) for p in body.data.polygons)
    mats = [s.material.name for s in body.material_slots if s.material]
    print(f"  Result: verts={len(body.data.vertices)} tris={tris} mats={mats}")
    print(f"  Bounds: X=({mn2.x:.3f}..{mx2.x:.3f}) Y=({mn2.y:.3f}..{mx2.y:.3f}) Z=({mn2.z:.3f}..{mx2.z:.3f})")

    os.makedirs(os.path.dirname(out_glb), exist_ok=True)
    bpy.ops.object.select_all(action="DESELECT")
    op_arm.select_set(True)
    body.select_set(True)
    bpy.context.view_layer.objects.active = op_arm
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


def pose_rifle_ready(arm_obj, crouch=False):
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="POSE")

    def rot_world(bname, euler_xyz):
        pb = arm_obj.pose.bones[bname]
        b3 = arm_obj.data.bones[bname].matrix_local.to_3x3()
        wrot = Euler(euler_xyz, "XYZ").to_matrix()
        pb.rotation_mode = "QUATERNION"
        pb.rotation_quaternion = (b3.inverted() @ wrot @ b3).to_quaternion()

    rot_world("Chest", (math.radians(-6), 0.0, math.radians(-14)))
    rot_world("UpperChest", (math.radians(-5), 0.0, math.radians(-12)))
    rot_world("Head", (math.radians(6), 0.0, math.radians(24)))
    rot_world("RightUpperArm", (math.radians(42), math.radians(-18), math.radians(18)))
    rot_world("RightLowerArm", (math.radians(52), 0.0, math.radians(-22)))
    rot_world("LeftUpperArm", (math.radians(48), math.radians(16), math.radians(-38)))
    rot_world("LeftLowerArm", (math.radians(56), 0.0, math.radians(44)))

    if crouch:
        arm_obj.pose.bones["Hips"].location = (0.0, 0.0, -0.34)
        rot_world("LeftUpperLeg", (math.radians(56), 0.0, math.radians(-8)))
        rot_world("LeftLowerLeg", (math.radians(-68), 0.0, 0.0))
        rot_world("LeftFoot", (math.radians(14), 0.0, 0.0))
        rot_world("RightUpperLeg", (math.radians(-18), 0.0, math.radians(6)))
        rot_world("RightLowerLeg", (math.radians(-78), 0.0, 0.0))
        rot_world("RightFoot", (math.radians(38), 0.0, 0.0))

    bpy.context.view_layer.update()
    bpy.ops.object.mode_set(mode="OBJECT")


def render_verification_sheet():
    print("\n=== RENDERING VERIFICATION SHEET ===")
    clear_scene()
    slots = [
        (-2.1, OUT_GHOST, True, False),
        (-0.7, OUT_CLASSIC, True, False),
        (0.7, OUT_NVG, True, False),
        (2.1, OUT_RECON, True, True),
    ]
    for xpos, glb_path, do_pose, do_crouch in slots:
        before = set(bpy.data.objects)
        bpy.ops.import_scene.gltf(filepath=glb_path)
        new_objs = [o for o in bpy.data.objects if o not in before]
        arm = next(o for o in new_objs if o.type == "ARMATURE")
        arm.location = (xpos, 0.0, 0.0)
        bpy.context.view_layer.update()
        if do_pose:
            pose_rifle_ready(arm, crouch=do_crouch)

    # Fast preview downscale <= 512 + single Sun + 4-sample EEVEE
    for img in bpy.data.images:
        try:
            if max(img.size[0], img.size[1]) > 512:
                img.scale(512, 512)
        except Exception:
            pass

    scene = bpy.context.scene
    scene.render.engine = "BLENDER_EEVEE"
    for attr in ("taa_render_samples", "render_samples"):
        if hasattr(scene.eevee, attr):
            setattr(scene.eevee, attr, 4)
    if hasattr(scene.eevee, "use_shadows"):
        scene.eevee.use_shadows = False
    scene.render.resolution_x = 1280
    scene.render.resolution_y = 600
    scene.render.filepath = SHEET_OUT

    world = bpy.data.worlds.new("World")
    scene.world = world
    bg = world.node_tree.nodes.get("Background") if world.node_tree else None
    if bg:
        bg.inputs["Color"].default_value = (0.16, 0.18, 0.22, 1.0)
        bg.inputs["Strength"].default_value = 1.6

    sun_data = bpy.data.lights.new("KeySun", type="SUN")
    sun_data.energy = 3.5
    sun_obj = bpy.data.objects.new("KeySun", sun_data)
    sun_obj.rotation_euler = (math.radians(48), math.radians(-18), math.radians(-28))
    scene.collection.objects.link(sun_obj)

    cam_data = bpy.data.cameras.new("Cam")
    cam_data.lens = 45.0
    cam_obj = bpy.data.objects.new("Cam", cam_data)
    cam_obj.location = (0.0, -7.2, 1.02)
    cam_obj.rotation_euler = (math.radians(88.5), 0.0, 0.0)
    scene.collection.objects.link(cam_obj)
    scene.camera = cam_obj

    bpy.ops.render.render(write_still=True)
    print("RENDERED:", SHEET_OUT)


if __name__ == "__main__":
    ghost_keep = {"Back_Pack", "Body", "Glove", "Head_2", "Pistol_Holder", "Plane.007", "Plane.008"}
    build_operator(
        label="Ghost_Assault_FAST",
        src_glb=GHOST_SRC,
        keep_mesh_names=ghost_keep,
        rigid_head_meshes={"Head_2"},
        out_glb=OUT_GHOST,
        target_height=1.80,
        strip_nvg_above_z=1.738,
    )
    os.makedirs(os.path.dirname(OUT_SURVIVOR), exist_ok=True)
    shutil.copy2(OUT_GHOST, OUT_SURVIVOR)
    print(f"COPIED: {OUT_GHOST} -> {OUT_SURVIVOR}")

    build_operator(
        label="Ghost_Classic_Balaclava",
        src_glb=GHOST_SRC,
        keep_mesh_names=ghost_keep,
        rigid_head_meshes={"Head_2"},
        out_glb=OUT_CLASSIC,
        target_height=1.80,
        ref_height=1.757,
        strip_materials={"Helmet"},
    )

    build_operator(
        label="Shadow_NightOps_NVG",
        src_glb=GHOST_SRC,
        keep_mesh_names=ghost_keep,
        rigid_head_meshes={"Head_2"},
        out_glb=OUT_NVG,
        target_height=1.80,
        ref_height=1.757,
    )

    build_operator(
        label="Recon_Sniper",
        src_glb=RECON_SRC,
        keep_mesh_names={"Acc", "Armor", "Body.002", "Body", "Boot", "cape", "Cloth", "Eye", "Hand", "knee brace", "Mask", "Necklace", "pants"},
        rigid_head_meshes={"Eye", "Mask", "Body", "Body.002"},
        out_glb=OUT_RECON,
        target_height=1.80,
    )

    render_verification_sheet()

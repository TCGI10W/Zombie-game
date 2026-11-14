"""Build CoD:MW-grade 3rd-person PBR world weapon GLBs for Dead Protocol.

Produces decimated, single-material / deduplicated PBR GLBs in ``godot_characters/``
ready for ``WeaponRigBuilder.build_world_gun()``, ``PvpBot``, ``RemotePlayer``,
and ``MainMenu`` weapon pedestal / showcase:

Coordinate convention (Blender space -> Godot space via glTF +Y Up):
  - Muzzle points toward ``+Y`` in Blender (``-Z`` forward in Godot)
  - Top rail / optic points toward ``+Z`` in Blender (``+Y`` up in Godot)
  - Right side points toward ``+X`` in both
  - Origin ``(0, 0, 0)`` is seated at the upper-rear receiver / pistol-grip junction
    so ``gun.position`` places the grip inside RightHand and barrel through LeftHand.

Outputs:
  - godot_characters/wpn_m4_rifle.glb      (Modular M4 packed into 1x 2048x2048 atlas)
  - godot_characters/wpn_shotgun.glb       (M4 Breacher heavy tubular-mag shotgun)
  - godot_characters/wpn_kriss_vector.glb  (Ghost KV Tactical SMG w/ silencer & optic)
  - godot_characters/wpn_sniper_rifle.glb  (SpecSniper long-range precision rifle)
  - godot_characters/wpn_deagle_pistol.glb (Ghost Desert Eagle heavy sidearm)
  - godot_characters/wpn_tactical_knife.glb (Modern Tactical Combat Knife)

Usage:
    "D:\\blender.exe" -b --factory-startup -P tools/build_mw_world_weapons.py
"""

import math
import os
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
    r"\scratch\mw_weapons_sheet.png"
)

M4_SRC = os.path.join(
    RAW_DIR,
    r"blenderkit-46da008d-7f35-4c3a-830a-c8d44ec7d430\modular-m4-rifle_gltf_godot.glb",
)
GHOST_SRC = os.path.join(
    RAW_DIR,
    r"blenderkit-99f4c683-9572-4153-86b5-5aaec359c05c\ghost-callofduty_gltf_godot.glb",
)
SNIPER_SRC = os.path.join(
    RAW_DIR,
    r"blenderkit-bab061a6-ed60-4c1d-9465-d501700264b7\special-sniper-soldier-rigged-game-ready_gltf_godot.glb",
)
KNIFE_SRC = os.path.join(
    RAW_DIR,
    r"blenderkit-4944d029-5d89-414b-93c7-ba73fa8ba5e8\modern-tactical-knife_gltf_godot.glb",
)

OUT_DIR = os.path.join(REPO_ROOT, "godot_characters")
OUT_M4 = os.path.join(OUT_DIR, "wpn_m4_rifle.glb")
OUT_SHOTGUN = os.path.join(OUT_DIR, "wpn_shotgun.glb")
OUT_SMG = os.path.join(OUT_DIR, "wpn_kriss_vector.glb")
OUT_SNIPER = os.path.join(OUT_DIR, "wpn_sniper_rifle.glb")
OUT_PISTOL = os.path.join(OUT_DIR, "wpn_deagle_pistol.glb")
OUT_KNIFE = os.path.join(OUT_DIR, "wpn_tactical_knife.glb")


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


def detach_and_apply(objs):
    for o in objs:
        o.animation_data_clear()
        if o.type == "MESH":
            for m in list(o.modifiers):
                if m.type == "ARMATURE":
                    o.modifiers.remove(m)
    bpy.context.view_layer.update()
    for o in objs:
        mw = o.matrix_world.copy()
        o.parent = None
        o.matrix_world = mw
        bpy.ops.object.select_all(action="DESELECT")
        o.select_set(True)
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)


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


def sanitize_and_dedupe_materials(mesh_objs, max_res=1024):
    unique_map = {}
    rebuilt = {}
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
            bsdf.inputs["Roughness"].default_value = 0.48
            bsdf.inputs["Metallic"].default_value = 0.55
            nt.links.new(bsdf.outputs["BSDF"], out_n.inputs["Surface"])

            if bc_img is not None:
                bc_img.colorspace_settings.name = "sRGB"
                if max(bc_img.size[0], bc_img.size[1]) > max_res:
                    bc_img.scale(max_res, max_res)
                tex_bc = nt.nodes.new("ShaderNodeTexImage")
                tex_bc.image = bc_img
                tex_bc.location = (-360, 240)
                nt.links.new(tex_bc.outputs["Color"], bsdf.inputs["Base Color"])

            if orm_img is not None:
                orm_img.colorspace_settings.name = "Non-Color"
                if max(orm_img.size[0], orm_img.size[1]) > max_res:
                    orm_img.scale(max_res, max_res)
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
                if max(nrm_img.size[0], nrm_img.size[1]) > max_res:
                    nrm_img.scale(max_res, max_res)
                tex_nrm = nt.nodes.new("ShaderNodeTexImage")
                tex_nrm.image = nrm_img
                tex_nrm.location = (-560, -340)
                nrm_map = nt.nodes.new("ShaderNodeNormalMap")
                nrm_map.location = (-260, -340)
                nt.links.new(tex_nrm.outputs["Color"], nrm_map.inputs["Color"])
                nt.links.new(nrm_map.outputs["Normal"], bsdf.inputs["Normal"])

            if hasattr(mat, "blend_method"):
                mat.blend_method = "OPAQUE"

    for img in bpy.data.images:
        if img.users > 0 and img.size[0] > 0:
            try:
                img.pack()
            except Exception:
                pass


def decimate_and_export(obj, out_glb, ratio=0.45):
    if ratio < 0.99:
        bpy.ops.object.select_all(action="DESELECT")
        obj.select_set(True)
        bpy.context.view_layer.objects.active = obj
        mod = obj.modifiers.new("Decimate", "DECIMATE")
        mod.ratio = ratio
        bpy.ops.object.modifier_apply(modifier="Decimate")

    mn, mx = world_bbox([obj])
    tris = sum(max(1, len(p.vertices) - 2) for p in obj.data.polygons)
    mats = [s.material.name for s in obj.material_slots if s.material]
    print(f"  Result {obj.name}: verts={len(obj.data.vertices)} tris={tris} mats={mats}")
    print(f"  Bounds: X=({mn.x:.3f}..{mx.x:.3f}) Y=({mn.y:.3f}..{mx.y:.3f}) Z=({mn.z:.3f}..{mx.z:.3f})")

    os.makedirs(os.path.dirname(out_glb), exist_ok=True)
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(
        filepath=out_glb,
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=True,
        export_materials="EXPORT",
        export_tangents=True,
    )
    mb = os.path.getsize(out_glb) / (1024.0 * 1024.0)
    print(f"  EXPORTED: {out_glb} ({mb:.2f} MB)")


def _img_to_cell(img, cell_inner=248, pad=4, default_rgba=(0.15, 0.15, 0.16, 1.0)):
    """Rescale image into (256, 256, 4) float32 numpy cell with clamped 4px border."""
    cell = np.empty((cell_inner + 2 * pad, cell_inner + 2 * pad, 4), dtype=np.float32)
    if img is None or img.size[0] == 0:
        cell[:, :, :] = default_rgba
        return cell
    if img.size[0] != cell_inner or img.size[1] != cell_inner:
        img.scale(cell_inner, cell_inner)
    arr = np.empty(cell_inner * cell_inner * 4, dtype=np.float32)
    img.pixels.foreach_get(arr)
    inner = arr.reshape(cell_inner, cell_inner, 4)
    cell[pad:pad + cell_inner, pad:pad + cell_inner] = inner
    # Edge-clamp borders to eliminate mipmap tile bleed
    cell[:pad, pad:pad + cell_inner] = inner[0:1, :]
    cell[pad + cell_inner:, pad:pad + cell_inner] = inner[-1:, :]
    cell[:, :pad] = cell[:, pad:pad + 1]
    cell[:, pad + cell_inner:] = cell[:, pad + cell_inner - 1:pad + cell_inner]
    return cell


def pack_m4_atlas(mesh_objs):
    """Pack all M4 sub-mesh textures into one 2048x2048 8x8 tile atlas and remap UVs."""
    cell_size = 256
    pad = 4
    inner = cell_size - 2 * pad
    grid = 8
    atlas_size = cell_size * grid  # 2048

    bc_atlas = np.zeros((atlas_size, atlas_size, 4), dtype=np.float32)
    orm_atlas = np.zeros((atlas_size, atlas_size, 4), dtype=np.float32)
    nrm_atlas = np.zeros((atlas_size, atlas_size, 4), dtype=np.float32)
    orm_atlas[:, :] = (1.0, 0.45, 0.45, 1.0)
    nrm_atlas[:, :] = (0.5, 0.5, 1.0, 1.0)

    key_to_idx = {}
    cells_info = []
    for obj in mesh_objs:
        mat = obj.material_slots[0].material if obj.material_slots else None
        bc_i, orm_i, nrm_i = find_material_images(mat) if mat else (None, None, None)
        key = (bc_i.name if bc_i else "", orm_i.name if orm_i else "", nrm_i.name if nrm_i else "")
        if key not in key_to_idx:
            idx = len(cells_info)
            if idx >= grid * grid:
                idx = grid * grid - 1
            else:
                cells_info.append((bc_i, orm_i, nrm_i))
            key_to_idx[key] = idx

    for idx, (bc_i, orm_i, nrm_i) in enumerate(cells_info):
        row = idx // grid
        col = idx % grid
        y0, y1 = row * cell_size, (row + 1) * cell_size
        x0, x1 = col * cell_size, (col + 1) * cell_size
        bc_atlas[y0:y1, x0:x1] = _img_to_cell(bc_i, inner, pad, (0.12, 0.12, 0.13, 1.0))
        orm_atlas[y0:y1, x0:x1] = _img_to_cell(orm_i, inner, pad, (1.0, 0.45, 0.45, 1.0))
        nrm_atlas[y0:y1, x0:x1] = _img_to_cell(nrm_i, inner, pad, (0.5, 0.5, 1.0, 1.0))

    print(f"  Atlas numpy means: BC={bc_atlas[:,:,:3].mean():.3f} ORM={orm_atlas[:,:,:3].mean():.3f} NRM={nrm_atlas[:,:,:3].mean():.3f}")

    # Build packed images via PNG disk write -> reload -> pack so packed buffer is non-empty
    tmp_paths = []
    def make_img(name, data, is_srgb):
        im = bpy.data.images.new(name + "_raw", width=atlas_size, height=atlas_size, alpha=False)
        im.pixels.foreach_set(data.ravel())
        im.update()
        tmp_png = os.path.join(os.path.dirname(SHEET_OUT), f"_tmp_{name}.png")
        im.filepath_raw = tmp_png
        im.file_format = "PNG"
        im.save()
        bpy.data.images.remove(im)
        im2 = bpy.data.images.load(tmp_png)
        im2.name = name
        im2.colorspace_settings.name = "sRGB" if is_srgb else "Non-Color"
        im2.pack()
        tmp_paths.append(tmp_png)
        return im2

    im_bc = make_img("M4_Atlas_BC", bc_atlas, True)
    im_orm = make_img("M4_Atlas_ORM", orm_atlas, False)
    im_nrm = make_img("M4_Atlas_NRM", nrm_atlas, False)
    for tp in tmp_paths:
        try:
            os.remove(tp)
        except OSError:
            pass

    atlas_mat = bpy.data.materials.new("MAT_M4_Atlas")
    atlas_mat.use_nodes = True
    nt = atlas_mat.node_tree
    nt.nodes.clear()
    out_n = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = (1.0, 1.0, 1.0, 1.0)
    nt.links.new(bsdf.outputs["BSDF"], out_n.inputs["Surface"])

    t_bc = nt.nodes.new("ShaderNodeTexImage")
    t_bc.image = im_bc
    nt.links.new(t_bc.outputs["Color"], bsdf.inputs["Base Color"])

    t_orm = nt.nodes.new("ShaderNodeTexImage")
    t_orm.image = im_orm
    sep = nt.nodes.new("ShaderNodeSeparateColor")
    sep.mode = "RGB"
    nt.links.new(t_orm.outputs["Color"], sep.inputs["Color"])
    nt.links.new(sep.outputs["Green"], bsdf.inputs["Roughness"])
    nt.links.new(sep.outputs["Blue"], bsdf.inputs["Metallic"])

    t_nrm = nt.nodes.new("ShaderNodeTexImage")
    t_nrm.image = im_nrm
    nm = nt.nodes.new("ShaderNodeNormalMap")
    nt.links.new(t_nrm.outputs["Color"], nm.inputs["Color"])
    nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])

    # Remap UVs per mesh into assigned atlas tile
    for obj in mesh_objs:
        mat = obj.material_slots[0].material if obj.material_slots else None
        bc_i, orm_i, nrm_i = find_material_images(mat) if mat else (None, None, None)
        key = (bc_i.name if bc_i else "", orm_i.name if orm_i else "", nrm_i.name if nrm_i else "")
        idx = key_to_idx[key]
        row = idx // grid
        col = idx % grid

        # Ensure single UV layer
        while len(obj.data.uv_layers) > 1:
            obj.data.uv_layers.remove(obj.data.uv_layers[-1])
        uv_layer = obj.data.uv_layers.active
        if uv_layer is not None:
            for poly in obj.data.polygons:
                lis = poly.loop_indices
                us = [uv_layer.data[li].uv.x for li in lis]
                vs = [uv_layer.data[li].uv.y for li in lis]
                du = math.floor(sum(us) / max(1, len(us)))
                dv = math.floor(sum(vs) / max(1, len(vs)))
                for li in lis:
                    u = max(0.002, min(0.998, uv_layer.data[li].uv.x - du))
                    v = max(0.002, min(0.998, uv_layer.data[li].uv.y - dv))
                    uv_layer.data[li].uv.x = (col * cell_size + pad + u * inner) / float(atlas_size)
                    uv_layer.data[li].uv.y = (row * cell_size + pad + v * inner) / float(atlas_size)

        obj.data.materials.clear()
        obj.data.materials.append(atlas_mat)

    print(f"  Packed {len(cells_info)} M4 material tiles into 2048x2048 atlas.")
    return atlas_mat


# ---------------------------------------------------------------------------
# 1 & 2. M4 RIFLE + BREACHER SHOTGUN
# ---------------------------------------------------------------------------
def _prepare_m4_base():
    clear_scene()
    bpy.ops.import_scene.gltf(filepath=M4_SRC)
    meshes = [o for o in bpy.data.objects if o.type == "MESH"]
    for o in list(bpy.data.objects):
        if o.type != "MESH":
            bpy.data.objects.remove(o, do_unlink=True)
    detach_and_apply(meshes)
    return meshes


def _orient_m4_parts(parts, target_len=0.82):
    """Rotate M4 (-Y barrel -> +Y muzzle), scale to target_len, center grip at origin."""
    # Find grip reference BEFORE rotating if available
    grip_obj = next((o for o in parts if "pistol_grip" in o.name.lower()), None)
    mn, mx = world_bbox(parts)
    raw_len = max(0.1, mx.y - mn.y)
    scale = target_len / raw_len

    if grip_obj:
        gmn, gmx = world_bbox([grip_obj])
        ref = Vector(((gmn.x + gmx.x) * 0.5, (gmn.y + gmx.y) * 0.5 - 0.02, gmx.z - 0.01))
    else:
        ref = Vector(((mn.x + mx.x) * 0.5, (mn.y + mx.y) * 0.5, (mn.z + mx.z) * 0.5))

    m = Matrix.Rotation(math.pi, 4, "Z") @ Matrix.Scale(scale, 4) @ Matrix.Translation(-ref)
    for o in parts:
        o.matrix_world = m @ o.matrix_world
    bpy.context.view_layer.update()
    detach_and_apply(parts)


def build_m4_and_shotgun():
    print("\n=== BUILDING M4 RIFLE ===")
    meshes = _prepare_m4_base()
    pack_m4_atlas(meshes)
    _orient_m4_parts(meshes, target_len=0.82)

    bpy.ops.object.select_all(action="DESELECT")
    for m in meshes:
        m.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    bpy.ops.object.join()
    m4 = meshes[0]
    m4.name = "Wpn_M4"
    m4.data.name = "Wpn_M4_Mesh"
    decimate_and_export(m4, OUT_M4, ratio=0.22)

    # Breacher Shotgun: omit rifle box magazine & optic sights, add chunky tubular underbarrel mag
    print("\n=== BUILDING BREACHER SHOTGUN ===")
    meshes2 = _prepare_m4_base()
    omit = ("magazine", "magwell", "rear_sight", "front_sight", "charging", "bolt_")
    kept = []
    for m in meshes2:
        nl = m.name.lower()
        if any(k in nl for k in omit) and "release" not in nl:
            bpy.data.objects.remove(m, do_unlink=True)
        else:
            kept.append(m)
    atlas_mat = pack_m4_atlas(kept)
    _orient_m4_parts(kept, target_len=0.72)

    # Duplicate barrel shifted underneath as 12-gauge tubular magazine
    barrel = next((m for m in kept if "rifle_barrel" in m.name.lower()), None)
    if barrel:
        tube = barrel.copy()
        tube.data = barrel.data.copy()
        bpy.context.collection.objects.link(tube)
        # Scale thickness up around its own center and shift down -0.036m under barrel
        bmn, bmx = world_bbox([tube])
        bc = (bmn + bmx) * 0.5
        for v in tube.data.vertices:
            rel = v.co - bc
            rel.x *= 1.45
            rel.y *= 0.85
            rel.z *= 1.45
            v.co = bc + rel + Vector((0.0, -0.025, -0.036))
        tube.data.update()
        tube.data.materials.clear()
        tube.data.materials.append(atlas_mat)
        kept.append(tube)

    bpy.ops.object.select_all(action="DESELECT")
    for m in kept:
        m.select_set(True)
    bpy.context.view_layer.objects.active = kept[0]
    bpy.ops.object.join()
    sg = kept[0]
    sg.name = "Wpn_Shotgun"
    sg.data.name = "Wpn_Shotgun_Mesh"
    decimate_and_export(sg, OUT_SHOTGUN, ratio=0.22)


# ---------------------------------------------------------------------------
# 3 & 5. KRISS VECTOR SMG + DESERT EAGLE PISTOL (from Ghost_CoD)
# ---------------------------------------------------------------------------
def build_kriss_vector():
    print("\n=== BUILDING KRISS VECTOR SMG ===")
    clear_scene()
    bpy.ops.import_scene.gltf(filepath=GHOST_SRC)
    keep = {
        "KS_Body", "BreechBlock", "Mag", "Red_Dot", "SafetyLock_1", "SafetyLock_2",
        "Side_Sight", "Silencer_1", "Stock_1", "Trigger", "Vertical_Grip", "Laser&PowerLight",
    }
    kept = []
    for o in list(bpy.data.objects):
        if o.type == "MESH" and o.name in keep:
            kept.append(o)
        else:
            bpy.data.objects.remove(o, do_unlink=True)

    detach_and_apply(kept)
    mn, mx = world_bbox(kept)
    scale = 0.64 / max(0.1, mx.y - mn.y)
    # Grip sits around Y=-0.04, Z=0.05 in raw coords before scaling/flipping
    trig = next((o for o in kept if "trigger" in o.name.lower()), None)
    if trig:
        tmn, tmx = world_bbox([trig])
        ref = Vector(((mn.x + mx.x) * 0.5, tmx.y + 0.03, tmn.z + 0.01))
    else:
        ref = Vector(((mn.x + mx.x) * 0.5, (mn.y + mx.y) * 0.5, (mn.z + mx.z) * 0.5))

    m = Matrix.Rotation(math.pi, 4, "Z") @ Matrix.Scale(scale, 4) @ Matrix.Translation(-ref)
    for o in kept:
        o.matrix_world = m @ o.matrix_world
    detach_and_apply(kept)

    sanitize_and_dedupe_materials(kept, max_res=1024)
    bpy.ops.object.select_all(action="DESELECT")
    for o in kept:
        o.select_set(True)
    bpy.context.view_layer.objects.active = kept[0]
    if len(kept) > 1:
        bpy.ops.object.join()
    smg = kept[0]
    smg.name = "Wpn_SMG"
    smg.data.name = "Wpn_SMG_Mesh"
    decimate_and_export(smg, OUT_SMG, ratio=0.45)


def build_deagle():
    print("\n=== BUILDING DESERT EAGLE PISTOL ===")
    clear_scene()
    bpy.ops.import_scene.gltf(filepath=GHOST_SRC)
    deagle = None
    for o in list(bpy.data.objects):
        if o.type == "MESH" and o.name == "Desert_Eagle":
            deagle = o
        else:
            bpy.data.objects.remove(o, do_unlink=True)

    detach_and_apply([deagle])
    mn, mx = world_bbox([deagle])
    scale = 0.27 / max(0.05, mx.y - mn.y)
    # Pistol grip lies near +Y side (0.01..0.06), Z middle
    ref = Vector(((mn.x + mx.x) * 0.5, mx.y - 0.04, mn.z + (mx.z - mn.z) * 0.58))
    m = Matrix.Rotation(math.pi, 4, "Z") @ Matrix.Scale(scale, 4) @ Matrix.Translation(-ref)
    deagle.matrix_world = m @ deagle.matrix_world
    detach_and_apply([deagle])

    sanitize_and_dedupe_materials([deagle], max_res=1024)
    deagle.name = "Wpn_Pistol"
    deagle.data.name = "Wpn_Pistol_Mesh"
    decimate_and_export(deagle, OUT_PISTOL, ratio=0.50)


# ---------------------------------------------------------------------------
# 4. SNIPER RIFLE (from SpecSniper Weapon)
# ---------------------------------------------------------------------------
def build_sniper():
    print("\n=== BUILDING PRECISION SNIPER RIFLE ===")
    clear_scene()
    bpy.ops.import_scene.gltf(filepath=SNIPER_SRC)
    wpn = None
    for o in list(bpy.data.objects):
        if o.type == "MESH" and (o.name.lower() == "weapon" or o.data.name == "Cube.004"):
            wpn = o
        else:
            bpy.data.objects.remove(o, do_unlink=True)

    detach_and_apply([wpn])
    pts = np.array([tuple(v.co) for v in wpn.data.vertices], dtype=np.float64)
    mean = pts.mean(axis=0)
    centered = pts - mean
    _, _, vt = np.linalg.svd(centered, full_matrices=False)

    # vt[0] = long axis; check spread along vt[1] near ends to confirm muzzle (+Y) vs stock (-Y)
    p0 = centered @ vt[0]
    low_sp = float(np.ptp(centered[p0 < np.percentile(p0, 10)] @ vt[1]))
    high_sp = float(np.ptp(centered[p0 > np.percentile(p0, 90)] @ vt[1]))
    fwd_v = Vector(vt[0]).normalized()
    if low_sp < high_sp:
        fwd_v = -fwd_v

    # Up axis: check which sign of vt[1] has the narrow high scope crest (vs wider grip/mag belly)
    p1 = centered @ vt[1]
    # Along +up vs -up around receiver center (middle 40% of rifle)
    mid_m = (p0 > np.percentile(p0, 25)) & (p0 < np.percentile(p0, 75))
    mid_p1 = p1[mid_m]
    up_v = Vector(vt[1]).normalized()
    # Scope rises less frequently (sparse high outliers above receiver) -> check skew/extremes:
    pos_ext = float(np.max(mid_p1) - np.median(mid_p1))
    neg_ext = float(np.median(mid_p1) - np.min(mid_p1))
    # SpecSniper has pistol grip + extended magazine protruding downward on belly side and compact scope on top
    if pos_ext > neg_ext:
        up_v = -up_v
    right_v = fwd_v.cross(up_v).normalized()
    up_v = right_v.cross(fwd_v).normalized()

    # Matrix mapping (right_v -> +X, fwd_v -> +Y, up_v -> +Z)
    rot3 = Matrix((right_v, fwd_v, up_v))
    for v in wpn.data.vertices:
        v.co = rot3 @ (v.co - Vector(mean))
    wpn.data.update()

    mn, mx = world_bbox([wpn])
    scale = 1.10 / max(0.1, mx.y - mn.y)
    # Grip sits ~34% forward from buttstock end (Y_min)
    grip_y = mn.y + (mx.y - mn.y) * 0.34
    ref = Vector(((mn.x + mx.x) * 0.5, grip_y, (mn.z + mx.z) * 0.5))
    m = Matrix.Scale(scale, 4) @ Matrix.Translation(-ref)
    wpn.matrix_world = m @ wpn.matrix_world
    detach_and_apply([wpn])

    sanitize_and_dedupe_materials([wpn], max_res=1024)
    wpn.name = "Wpn_Sniper"
    wpn.data.name = "Wpn_Sniper_Mesh"
    decimate_and_export(wpn, OUT_SNIPER, ratio=0.80)


# ---------------------------------------------------------------------------
# 6. TACTICAL KNIFE
# ---------------------------------------------------------------------------
def build_knife():
    print("\n=== BUILDING TACTICAL COMBAT KNIFE ===")
    clear_scene()
    bpy.ops.import_scene.gltf(filepath=KNIFE_SRC)
    knife = None
    for o in list(bpy.data.objects):
        if o.type == "MESH" and len(o.data.vertices) > 10:
            knife = o
        else:
            bpy.data.objects.remove(o, do_unlink=True)

    detach_and_apply([knife])
    mn, mx = world_bbox([knife])
    scale = 0.30 / max(0.05, mx.y - mn.y)
    ref = Vector(((mn.x + mx.x) * 0.5, mx.y - 0.06, (mn.z + mx.z) * 0.5))
    # Rotate 90 deg around Y so blade stands vertically (+Z edge/spine) & 180 deg Z (+Y tip)
    m = (
        Matrix.Rotation(math.pi, 4, "Z")
        @ Matrix.Rotation(math.pi * 0.5, 4, "Y")
        @ Matrix.Scale(scale, 4)
        @ Matrix.Translation(-ref)
    )
    knife.matrix_world = m @ knife.matrix_world
    detach_and_apply([knife])

    sanitize_and_dedupe_materials([knife], max_res=1024)
    knife.name = "Wpn_Knife"
    knife.data.name = "Wpn_Knife_Mesh"
    decimate_and_export(knife, OUT_KNIFE, ratio=0.45)


# ---------------------------------------------------------------------------
# 7. VERIFICATION SHEET
# ---------------------------------------------------------------------------
def render_weapons_sheet():
    print("\n=== RENDERING WEAPONS VERIFICATION SHEET ===")
    clear_scene()
    glbs = [
        (OUT_M4, -1.35, 0.42, 1.0),
        (OUT_SHOTGUN, 0.0, 0.42, 1.0),
        (OUT_SMG, 1.35, 0.42, 1.0),
        (OUT_SNIPER, -1.25, -0.38, 1.0),
        (OUT_PISTOL, 0.15, -0.38, 2.0),
        (OUT_KNIFE, 1.35, -0.38, 2.0),
    ]
    for path, col_x, row_z, pscale in glbs:
        before = set(bpy.data.objects)
        bpy.ops.import_scene.gltf(filepath=path)
        for o in [ob for ob in bpy.data.objects if ob not in before]:
            if o.parent is None:
                o.location = (col_x, 0.0, row_z)
                o.scale = (pscale, pscale, pscale)
                o.rotation_mode = "XYZ"
                o.rotation_euler = (math.radians(8.0), 0.0, math.radians(-84.0))

    for img in bpy.data.images:
        if img.size[0] > 512 or img.size[1] > 512:
            img.scale(512, 512)

    scene = bpy.context.scene
    scene.render.engine = "BLENDER_EEVEE"
    scene.eevee.taa_render_samples = 8
    scene.eevee.use_shadows = False

    cam_d = bpy.data.cameras.new("Cam")
    cam_d.lens = 35.0
    cam = bpy.data.objects.new("Cam", cam_d)
    scene.collection.objects.link(cam)
    cam.location = (0.0, -5.0, 0.05)
    cam.rotation_euler = (Vector((0.0, 0.0, 0.02)) - cam.location).to_track_quat("-Z", "Y").to_euler()
    scene.camera = cam

    for rot in ((45, -18, 25), (35, 25, -140)):
        sd = bpy.data.lights.new("Sun", type="SUN")
        sd.energy = 3.0 if rot[0] == 45 else 1.8
        s = bpy.data.objects.new("Sun", sd)
        scene.collection.objects.link(s)
        s.rotation_euler = tuple(math.radians(a) for a in rot)

    world = bpy.data.worlds.new("World")
    scene.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    if bg:
        bg.inputs[0].default_value = (0.18, 0.20, 0.23, 1.0)
        bg.inputs[1].default_value = 1.4

    scene.render.resolution_x = 1600
    scene.render.resolution_y = 900
    scene.render.filepath = SHEET_OUT
    bpy.ops.render.render(write_still=True)
    print(f"RENDERED: {SHEET_OUT}")


if __name__ == "__main__":
    build_m4_and_shotgun()
    build_kriss_vector()
    build_deagle()
    build_sniper()
    build_knife()
    render_weapons_sheet()

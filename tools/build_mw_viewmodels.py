"""Build CoD:MW-grade 1st-person PBR weapon viewmodels for Dead Protocol.

Replaces all 11 primitive viewmodel GLBs in ``assets/models/vm_*.glb`` with:
  - High-detail kitbashed firearms (Modular M4, Breacher 12G, KRISS Vector,
    Desert Eagle .50, SpecSniper Long-Range, M249-M4 SAW LMG, Custom .44/.357
    Machined Revolver, Electromagnetic Railgun Volt) using 2K/1K PBR textures.
  - Rigged/posed Ghost camo forearms & carbon-knuckle tactical gloves
    (``Body_CT_1``, ``Glove_CT_1``) from ``tactical_operator.glb``, posed via
    Blender 2-bone IK + finger curl around each weapon's real grip/forend.
  - High-detail combat knife (``KNIFE_SRC``), beveled M67 frag grenade with PBR
    cast-iron/olive maps, and Bloodfang-sourced hunter monster claws.
  - Exact ``PlayerController.VM_PARTS`` pivots (``SlidePivot``, ``BoltPivot``,
    ``PumpPivot``, ``MagPivot``, ``CylinderPivot``, ``CoverPivot``,
    ``HammerPivot``, ``CoilPivot``, ``ArmL``, ``ArmR``, ``ClawArmL``, ``ClawArmR``)
    and exact rail/iron-sight heights matching ``WeaponRigBuilder.decorate_viewmodel``.

Usage:
    "D:\\blender.exe" -b --factory-startup -P tools/build_mw_viewmodels.py
"""

import math
import os
import bmesh
import bpy
import numpy as np
from mathutils import Euler, Matrix, Vector

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
RAW_DIR = (
    r"C:\Users\NDS\.gemini\antigravity\brain\de2eab70-0cab-4574-87e8-39b45999f86f"
    r"\scratch\raw_assets"
)
SCRATCH_DIR = (
    r"C:\Users\NDS\.gemini\antigravity\brain\de2eab70-0cab-4574-87e8-39b45999f86f"
    r"\scratch"
)
SHEET_OUT = os.path.join(SCRATCH_DIR, "mw_viewmodels_sheet.png")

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
BLOODFANG_SRC = os.path.join(
    RAW_DIR,
    r"blenderkit-26c4e5a8-4ba5-44e9-96bf-028bddfdffd6\horror-monster-bloodfang-rigged-animated_gltf_godot.glb",
)
OP_GLB = os.path.join(REPO_ROOT, "godot_characters", "tactical_operator.glb")
OUT_DIR = os.path.join(REPO_ROOT, "assets", "models")

TARGET_ARM_MATS = {"Body_CT_1", "Glove_CT_1"}


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def world_bbox(objs):
    mn = Vector((1e9, 1e9, 1e9))
    mx = Vector((-1e9, -1e9, -1e9))
    for o in objs:
        if o.type != "MESH" or len(o.data.vertices) == 0:
            continue
        mw = o.matrix_world
        for v in o.data.vertices:
            p = mw @ v.co
            mn.x = min(mn.x, p.x)
            mn.y = min(mn.y, p.y)
            mn.z = min(mn.z, p.z)
            mx.x = max(mx.x, p.x)
            mx.y = max(mx.y, p.y)
            mx.z = max(mx.z, p.z)
    return mn, mx


def bake_world_transforms(objs):
    """Unparent, bake world matrix directly into vertices, clear transforms."""
    for o in objs:
        if o.type != "MESH":
            continue
        mw = o.matrix_world.copy()
        if o.parent:
            o.parent = None
        for v in o.data.vertices:
            v.co = mw @ v.co
        o.data.update()
        o.matrix_world = Matrix.Identity(4)


def make_empty(name, loc=(0.0, 0.0, 0.0), parent=None):
    e = bpy.data.objects.new(name, None)
    e.empty_display_type = "PLAIN_AXES"
    e.empty_display_size = 0.03
    bpy.context.collection.objects.link(e)
    if parent is not None:
        e.parent = parent
        e.matrix_parent_inverse = Matrix.Identity(4)
    e.location = Vector(loc)
    bpy.context.view_layer.update()
    return e


def parent_clean(child, parent):
    """Parent child mesh under parent keeping world geometry & zero local transform."""
    bpy.context.view_layer.update()
    pmw = parent.matrix_world.copy()
    cmw = child.matrix_world.copy()
    rel = pmw.inverted() @ cmw
    for v in child.data.vertices:
        v.co = rel @ v.co
    child.data.update()
    child.parent = parent
    child.matrix_parent_inverse = Matrix.Identity(4)
    child.location = (0.0, 0.0, 0.0)
    child.rotation_euler = (0.0, 0.0, 0.0)
    child.scale = (1.0, 1.0, 1.0)


def join_meshes(objs, name):
    objs = [o for o in objs if o is not None and o.type == "MESH" and len(o.data.vertices) > 0]
    if not objs:
        return None
    bake_world_transforms(objs)
    if len(objs) == 1:
        obj = objs[0]
        obj.name = name
        obj.data.name = f"{name}_Mesh"
        return obj
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.join()
    obj = objs[0]
    obj.name = name
    obj.data.name = f"{name}_Mesh"
    return obj


def decimate_mesh(obj, ratio=0.40, min_verts=1200):
    if obj is None or obj.type != "MESH" or ratio >= 0.99 or len(obj.data.vertices) <= min_verts:
        return
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    mod = obj.modifiers.new("Decimate", "DECIMATE")
    mod.ratio = ratio
    bpy.ops.object.modifier_apply(modifier="Decimate")


# ---------------------------------------------------------------------------
# Material & Image helpers (with temp-PNG reload so Blender 5.2 never packs black)
# ---------------------------------------------------------------------------
def _trace_image_from_socket(sock, visited=None):
    if visited is None:
        visited = set()
    if not sock.is_linked:
        return None
    for link in sock.links:
        node = link.from_node
        if node in visited:
            continue
        visited.add(node)
        if node.type == "TEX_IMAGE" and node.image is not None:
            return node.image
        for inp in node.inputs:
            img = _trace_image_from_socket(inp, visited)
            if img is not None:
                return img
    return None


def find_material_images(mat):
    if not mat or not mat.use_nodes or not mat.node_tree:
        return None, None, None
    bsdf = next((n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
    if bsdf is None:
        return None, None, None
    bc_img = _trace_image_from_socket(bsdf.inputs["Base Color"])
    orm_img = _trace_image_from_socket(bsdf.inputs["Roughness"]) or _trace_image_from_socket(bsdf.inputs["Metallic"])
    nrm_img = _trace_image_from_socket(bsdf.inputs["Normal"])
    return bc_img, orm_img, nrm_img


def _make_packed_image_via_png(name, rgba_array, is_srgb):
    """Save float32 RGBA HxWx4 array to temp PNG, reload & pack reliably."""
    h, w, _ = rgba_array.shape
    im = bpy.data.images.new(name + "_tmp", width=w, height=h, alpha=False)
    im.pixels.foreach_set(np.clip(rgba_array, 0.0, 1.0).astype(np.float32).ravel())
    im.update()
    tmp_png = os.path.join(SCRATCH_DIR, f"_tmp_vm_{name}.png")
    im.filepath_raw = tmp_png
    im.file_format = "PNG"
    im.save()
    bpy.data.images.remove(im)
    im2 = bpy.data.images.load(tmp_png)
    im2.name = name
    im2.colorspace_settings.name = "sRGB" if is_srgb else "Non-Color"
    im2.pack()
    try:
        os.remove(tmp_png)
    except OSError:
        pass
    return im2


def _repack_existing_image(img, cap_res, is_srgb):
    """Resize if oversized and ensure non-empty packed buffer via temp PNG if modified."""
    if img is None or img.size[0] == 0:
        return None
    w, h = img.size[0], img.size[1]
    resized = max(w, h) > cap_res
    if resized:
        img.scale(cap_res, cap_res)
        arr = np.empty(cap_res * cap_res * 4, dtype=np.float32)
        img.pixels.foreach_get(arr)
        tmp_png = os.path.join(SCRATCH_DIR, f"_tmp_rs_{os.getpid()}_{len(bpy.data.images)}.png")
        im_tmp = bpy.data.images.new("_rs_tmp", width=cap_res, height=cap_res, alpha=True)
        im_tmp.pixels.foreach_set(arr)
        im_tmp.filepath_raw = tmp_png
        im_tmp.file_format = "PNG"
        im_tmp.save()
        bpy.data.images.remove(im_tmp)
        old_name = img.name
        new_img = bpy.data.images.load(tmp_png)
        new_img.name = old_name + "_c"
        new_img.colorspace_settings.name = "sRGB" if is_srgb else "Non-Color"
        new_img.pack()
        try:
            os.remove(tmp_png)
        except OSError:
            pass
        return new_img
    img.colorspace_settings.name = "sRGB" if is_srgb else "Non-Color"
    try:
        img.pack()
    except Exception:
        pass
    return img


def sanitize_materials(mesh_objs, max_res=1024, metallic_default=0.35, rough_default=0.52):
    unique_map = {}
    rebuilt = {}
    for obj in mesh_objs:
        if obj is None or obj.type != "MESH":
            continue
        for slot in obj.material_slots:
            mat = slot.material
            if not mat:
                continue
            bc_img, orm_img, nrm_img = find_material_images(mat)
            key = (
                bc_img.name if bc_img else mat.name,
                orm_img.name if orm_img else "",
                nrm_img.name if nrm_img else "",
            )
            if key in unique_map:
                slot.material = unique_map[key]
                continue
            clean = mat.name.split("_unique_")[0].split(".")[0].strip() or mat.name
            if clean in rebuilt:
                clean = f"{clean}_{len(rebuilt)}"
            mat.name = clean
            unique_map[key] = mat
            rebuilt[clean] = mat

            nt = mat.node_tree
            if nt is None:
                continue
            # Preserve existing Emission if present (e.g. emissive lenses/coils)
            emissive_col = None
            bsdf_old = next((n for n in nt.nodes if n.type == "BSDF_PRINCIPLED"), None)
            if bsdf_old and "Emission Strength" in bsdf_old.inputs:
                es = bsdf_old.inputs["Emission Strength"].default_value
                if es > 0.05:
                    emissive_col = (tuple(bsdf_old.inputs["Emission Color"].default_value), es)

            nt.nodes.clear()
            out_n = nt.nodes.new("ShaderNodeOutputMaterial")
            bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
            bsdf.inputs["Base Color"].default_value = (1.0, 1.0, 1.0, 1.0)
            bsdf.inputs["Roughness"].default_value = rough_default
            bsdf.inputs["Metallic"].default_value = metallic_default
            if emissive_col:
                bsdf.inputs["Emission Color"].default_value = emissive_col[0]
                bsdf.inputs["Emission Strength"].default_value = emissive_col[1]
            nt.links.new(bsdf.outputs["BSDF"], out_n.inputs["Surface"])

            if bc_img is not None:
                bc_c = _repack_existing_image(bc_img, max_res, True)
                t = nt.nodes.new("ShaderNodeTexImage")
                t.image = bc_c
                nt.links.new(t.outputs["Color"], bsdf.inputs["Base Color"])
            if orm_img is not None:
                orm_c = _repack_existing_image(orm_img, max_res, False)
                t = nt.nodes.new("ShaderNodeTexImage")
                t.image = orm_c
                sep = nt.nodes.new("ShaderNodeSeparateColor")
                sep.mode = "RGB"
                nt.links.new(t.outputs["Color"], sep.inputs["Color"])
                nt.links.new(sep.outputs["Green"], bsdf.inputs["Roughness"])
                nt.links.new(sep.outputs["Blue"], bsdf.inputs["Metallic"])
            if nrm_img is not None:
                nrm_c = _repack_existing_image(nrm_img, max_res, False)
                t = nt.nodes.new("ShaderNodeTexImage")
                t.image = nrm_c
                nm = nt.nodes.new("ShaderNodeNormalMap")
                nt.links.new(t.outputs["Color"], nm.inputs["Color"])
                nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])
            if hasattr(mat, "blend_method"):
                mat.blend_method = "OPAQUE"


def _img_to_cell(img, cell_inner=248, pad=4, default_rgba=(0.14, 0.14, 0.15, 1.0)):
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
    cell[:pad, pad:pad + cell_inner] = inner[0:1, :]
    cell[pad + cell_inner:, pad:pad + cell_inner] = inner[-1:, :]
    cell[:, :pad] = cell[:, pad:pad + 1]
    cell[:, pad + cell_inner:] = cell[:, pad + cell_inner - 1:pad + cell_inner]
    return cell


def pack_m4_atlas(mesh_objs, atlas_name="MAT_M4_VM_Atlas", grid=8, cell_size=256):
    pad = 4
    inner = cell_size - 2 * pad
    atlas_size = cell_size * grid
    bc_atlas = np.zeros((atlas_size, atlas_size, 4), dtype=np.float32)
    orm_atlas = np.full((atlas_size, atlas_size, 4), (1.0, 0.45, 0.45, 1.0), dtype=np.float32)
    nrm_atlas = np.full((atlas_size, atlas_size, 4), (0.5, 0.5, 1.0, 1.0), dtype=np.float32)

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
        r, c = idx // grid, idx % grid
        y0, y1 = r * cell_size, (r + 1) * cell_size
        x0, x1 = c * cell_size, (c + 1) * cell_size
        bc_atlas[y0:y1, x0:x1] = _img_to_cell(bc_i, inner, pad, (0.12, 0.12, 0.13, 1.0))
        orm_atlas[y0:y1, x0:x1] = _img_to_cell(orm_i, inner, pad, (1.0, 0.45, 0.45, 1.0))
        nrm_atlas[y0:y1, x0:x1] = _img_to_cell(nrm_i, inner, pad, (0.5, 0.5, 1.0, 1.0))

    im_bc = _make_packed_image_via_png(f"{atlas_name}_BC", bc_atlas, True)
    im_orm = _make_packed_image_via_png(f"{atlas_name}_ORM", orm_atlas, False)
    im_nrm = _make_packed_image_via_png(f"{atlas_name}_NRM", nrm_atlas, False)

    atlas_mat = bpy.data.materials.new(atlas_name)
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

    for obj in mesh_objs:
        mat = obj.material_slots[0].material if obj.material_slots else None
        bc_i, orm_i, nrm_i = find_material_images(mat) if mat else (None, None, None)
        key = (bc_i.name if bc_i else "", orm_i.name if orm_i else "", nrm_i.name if nrm_i else "")
        idx = key_to_idx[key]
        r, c = idx // grid, idx % grid
        while len(obj.data.uv_layers) > 1:
            obj.data.uv_layers.remove(obj.data.uv_layers[-1])
        uv = obj.data.uv_layers.active
        if uv is not None:
            for poly in obj.data.polygons:
                lis = poly.loop_indices
                us = [uv.data[li].uv.x for li in lis]
                vs = [uv.data[li].uv.y for li in lis]
                du = math.floor(sum(us) / max(1, len(us)))
                dv = math.floor(sum(vs) / max(1, len(vs)))
                for li in lis:
                    u = max(0.002, min(0.998, uv.data[li].uv.x - du))
                    v = max(0.002, min(0.998, uv.data[li].uv.y - dv))
                    uv.data[li].uv.x = (c * cell_size + pad + u * inner) / float(atlas_size)
                    uv.data[li].uv.y = (r * cell_size + pad + v * inner) / float(atlas_size)
        obj.data.materials.clear()
        obj.data.materials.append(atlas_mat)
    return atlas_mat


def make_pbr_metal_mat(name, base_rgb=(0.14, 0.14, 0.15), rough=0.36, metallic=0.88, grain=0.04, tex_res=256):
    """Build procedural micro-grained metal/polymer PBR material via temp-PNG."""
    rng = np.random.default_rng(abs(hash(name)) % (2**32))
    noise = rng.normal(0.0, grain, (tex_res, tex_res)).astype(np.float32)
    bc = np.empty((tex_res, tex_res, 4), dtype=np.float32)
    bc[:, :, 0] = base_rgb[0] + noise
    bc[:, :, 1] = base_rgb[1] + noise
    bc[:, :, 2] = base_rgb[2] + noise
    bc[:, :, 3] = 1.0
    orm = np.empty((tex_res, tex_res, 4), dtype=np.float32)
    orm[:, :, 0] = 1.0
    orm[:, :, 1] = np.clip(rough + noise * 1.6, 0.08, 0.96)
    orm[:, :, 2] = metallic
    orm[:, :, 3] = 1.0

    im_bc = _make_packed_image_via_png(f"{name}_BC", bc, True)
    im_orm = _make_packed_image_via_png(f"{name}_ORM", orm, False)

    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out_n = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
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
    return mat


def make_simple_pbr_mat(name, rgba, metallic=0.1, roughness=0.4, emission=None, emission_strength=0.0):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Base Color"].default_value = (rgba[0], rgba[1], rgba[2], rgba[3] if len(rgba) > 3 else 1.0)
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    if emission is not None and emission_strength > 0.0:
        bsdf.inputs["Emission Color"].default_value = (emission[0], emission[1], emission[2], 1.0)
        bsdf.inputs["Emission Strength"].default_value = emission_strength
    return mat


def ensure_uvs(obj):
    if obj.data.uv_layers.active is None:
        obj.data.uv_layers.new(name="UVMap")
        bpy.ops.object.select_all(action="DESELECT")
        obj.select_set(True)
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.mode_set(mode="EDIT")
        bpy.ops.mesh.select_all(action="SELECT")
        bpy.ops.uv.smart_project(angle_limit=math.radians(66.0), island_margin=0.02)
        bpy.ops.object.mode_set(mode="OBJECT")


def export_vm_glb(root, filename):
    out_path = os.path.join(OUT_DIR, filename)
    os.makedirs(OUT_DIR, exist_ok=True)

    # Collect all objects under root
    all_objs = [root]
    def _collect(p):
        for ch in p.children:
            all_objs.append(ch)
            _collect(ch)
    _collect(root)

    bpy.ops.object.select_all(action="DESELECT")
    for o in all_objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = root

    bpy.ops.export_scene.gltf(
        filepath=out_path,
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=False,
        export_materials="EXPORT",
        export_tangents=True,
    )
    mb = os.path.getsize(out_path) / (1024.0 * 1024.0)
    tris = sum(sum(max(1, len(p.vertices) - 2) for p in o.data.polygons) for o in all_objs if o.type == "MESH")
    print(f"  EXPORTED {filename}: {mb:.2f} MB | tris={tris} | nodes={len(all_objs)}")
    return out_path


# ---------------------------------------------------------------------------
# Ghost FPS Arms Extractor & 2-Bone IK Poser
# ---------------------------------------------------------------------------
def _keep_large_islands(mesh_obj, min_faces=60):
    """Prune stray disconnected mesh islands smaller than min_faces using bmesh BFS."""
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
        mesh_obj.data.update()
    bm.free()


def _isolate_arm_mesh(op_mesh, side="Right"):
    """Duplicate Op_Body keeping only clean limb+glove geometry and limb vertex weights."""
    dup = op_mesh.copy()
    dup.data = op_mesh.data.copy()
    bpy.context.collection.objects.link(dup)
    dup.name = f"_TempGhostArm_{side}"

    keep_mats = {i for i, s in enumerate(dup.material_slots) if s.material and any(k in s.material.name for k in TARGET_ARM_MATS)}

    bm = bmesh.new()
    bm.from_mesh(dup.data)
    bm.verts.ensure_lookup_table()
    bm.faces.ensure_lookup_table()

    # In tactical_operator.glb (facing -Y), Left arm extends +X (>= 0.21), Right arm extends -X (<= -0.21)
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

    _keep_large_islands(dup, min_faces=30)

    # Strip non-limb vertex groups (LeftShoulder, UpperChest, etc.) so nothing stays pinned
    allowed_prefixes = (
        f"{side}UpperArm", f"{side}LowerArm", f"{side}Hand",
        f"{side}Thumb", f"{side}Index", f"{side}Middle", f"{side}Ring", f"{side}Little",
    )
    allowed_idxs = {g.index for g in dup.vertex_groups if g.name.startswith(allowed_prefixes)}
    ua_vg = dup.vertex_groups.get(f"{side}UpperArm")

    for v in dup.data.vertices:
        kept_w = {}
        total = 0.0
        for ge in list(v.groups):
            if ge.group in allowed_idxs:
                kept_w[ge.group] = ge.weight
                total += ge.weight
        # Remove all existing groups on this vertex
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

    # Strip unused material slots
    used_mats = {p.material_index for p in dup.data.polygons}
    for i in range(len(dup.data.materials) - 1, -1, -1):
        if i not in used_mats:
            dup.data.materials.pop(index=i)
    return dup


def build_ghost_arms(
    root,
    r_grip_pos=None,
    r_arm_parent=None,
    r_shoulder_pos=(0.24, -0.46, -0.28),
    r_hand_euler_deg=(0.0, 0.0, 0.0),
    l_grip_pos=None,
    l_arm_parent=None,
    l_shoulder_pos=(-0.25, -0.42, -0.26),
    l_hand_euler_deg=(0.0, 0.0, 0.0),
    l_style="forend",
    finger_curl=0.88,
):
    """Import tactical_operator.glb, pose Ghost L/R arms cleanly via pure FK + rigid palm alignment."""
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=OP_GLB)
    imported = [o for o in bpy.data.objects if o not in before]
    arm_obj = next(o for o in imported if o.type == "ARMATURE")
    op_mesh = next(o for o in imported if o.type == "MESH" and len(o.data.vertices) > 1000)

    # Keep arm_obj at rest Identity while posing & baking so side_mesh matches bind inverse
    bpy.context.view_layer.update()

    results = []

    def _pose_side(side, target_w, shoulder_w, hand_euler_deg, parent_empty, style):
        side_mesh = _isolate_arm_mesh(op_mesh, side=side)
        arm_mods = [m for m in side_mesh.modifiers if m.type == "ARMATURE"]
        for m in arm_mods[1:]:
            side_mesh.modifiers.remove(m)
        mod = arm_mods[0] if arm_mods else side_mesh.modifiers.new("ArmRig", "ARMATURE")
        mod.name = "ArmRig"
        mod.object = arm_obj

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

        # Pure FK rotations in rest Identity space (zero bone location offsets -> zero torn triangles)
        # In Op_Armature, local Y is bone axis; negative local X curls fingers inward on both hands.
        ua_name = f"{side}UpperArm"
        la_name = f"{side}LowerArm"
        ha_name = f"{side}Hand"

        sgn = 1.0 if side == "Left" else -1.0
        arm_obj.pose.bones[ua_name].rotation_euler = (math.radians(8.0), 0.0, math.radians(-18.0 * sgn))
        arm_obj.pose.bones[la_name].rotation_euler = (math.radians(10.0), 0.0, math.radians(-58.0 * sgn))

        if style == "forend" and side == "Left":
            arm_obj.pose.bones[ha_name].rotation_euler = (0.0, math.radians(-25.0), 0.0)
        elif style in ("pistol_cup", "grenade") and side == "Left":
            arm_obj.pose.bones[ha_name].rotation_euler = (0.0, math.radians(-15.0), 0.0)
        else:
            arm_obj.pose.bones[ha_name].rotation_euler = (0.0, math.radians(45.0 * sgn), 0.0)

        curl = finger_curl
        if style == "pistol_cup":
            curl = 0.72
        elif style == "grenade":
            curl = 0.78

        for fname in ("Index", "Middle", "Ring", "Little"):
            f_mult = 0.45 if (side == "Right" and fname == "Index" and style != "knife") else 1.0
            for seg_i, seg in enumerate(("Proximal", "Intermediate", "Distal")):
                pb = arm_obj.pose.bones.get(f"{side}{fname}{seg}")
                if pb:
                    ang = [0.65, 0.85, 0.65][seg_i] * curl * f_mult
                    pb.rotation_euler = (-ang, 0.0, 0.0)

        for seg_name, r_y, r_z in [
            ("ThumbMetacarpal", 0.35, -0.45),
            ("ThumbProximal", 0.45, -0.35),
            ("ThumbDistal", 0.40, -0.25),
        ]:
            pb = arm_obj.pose.bones.get(f"{side}{seg_name}")
            if pb:
                pb.rotation_euler = (-r_y * curl, 0.0, r_z * curl * (-sgn))

        bpy.context.view_layer.update()
        bpy.ops.object.mode_set(mode="OBJECT")

        # Apply Armature cleanly -> static world-space posed sleeve + glove, then rotate +Z=180 to +Y fwd!
        bpy.ops.object.select_all(action="DESELECT")
        side_mesh.select_set(True)
        bpy.context.view_layer.objects.active = side_mesh
        bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")
        bpy.ops.object.modifier_apply(modifier="ArmRig")
        bake_world_transforms([side_mesh])

        rot_z180 = Matrix.Rotation(math.pi, 4, "Z")
        for v in side_mesh.data.vertices:
            v.co = rot_z180 @ v.co
        side_mesh.data.update()

        bm_chk = bmesh.new()
        bm_chk.from_mesh(side_mesh.data)
        max_e = max((e.calc_length() for e in bm_chk.edges), default=0.0)
        bm_chk.free()
        print(f"  [{side} arm] max_edge_len={max_e:.4f}m")

        # Compute baked palm center (Glove_CT_1 verts) & bicep cut center (Sleeve verts closest to shoulder)
        glv_pts = [
            v.co.copy() for p in side_mesh.data.polygons
            if side_mesh.material_slots[p.material_index].material
            and "Glove" in side_mesh.material_slots[p.material_index].material.name
            for vi in p.vertices
            for v in [side_mesh.data.vertices[vi]]
        ]
        slv_pts = [
            v.co.copy() for p in side_mesh.data.polygons
            if side_mesh.material_slots[p.material_index].material
            and "Body" in side_mesh.material_slots[p.material_index].material.name
            for vi in p.vertices
            for v in [side_mesh.data.vertices[vi]]
        ]
        p_palm = sum(glv_pts, Vector()) / float(max(1, len(glv_pts)))
        # Upper bicep anchor = shoulder cut ring
        slv_pts.sort(key=lambda pt: pt.z - pt.y, reverse=True)
        top_n = slv_pts[:max(1, len(slv_pts) // 8)]
        p_bicep = sum(top_n, Vector()) / float(max(1, len(top_n)))

        d_now = p_palm - p_bicep
        d_tgt = Vector(target_w) - Vector(shoulder_w)
        q_align = d_now.normalized().rotation_difference(d_tgt.normalized())
        extra_m = Euler(tuple(math.radians(a) for a in hand_euler_deg), "XYZ").to_matrix()
        rot_m = extra_m @ q_align.to_matrix()

        for v in side_mesh.data.vertices:
            v.co = Vector(target_w) + (rot_m @ (v.co - p_palm))
        side_mesh.data.update()

        side_mesh.name = f"GhostArm{side[0]}"
        side_mesh.data.name = f"GhostArm{side[0]}_Mesh"
        parent_clean(side_mesh, parent_empty)
        results.append(side_mesh)

    if r_grip_pos is not None and r_arm_parent is not None:
        _pose_side("Right", r_grip_pos, r_shoulder_pos, r_hand_euler_deg, r_arm_parent, l_style if l_style == "knife" else "rifle")
    if l_grip_pos is not None and l_arm_parent is not None:
        _pose_side("Left", l_grip_pos, l_shoulder_pos, l_hand_euler_deg, l_arm_parent, l_style)

    for o in imported:
        if o.name in bpy.data.objects:
            bpy.data.objects.remove(o, do_unlink=True)

    sanitize_materials(results, max_res=1024, metallic_default=0.08, rough_default=0.72)
    return results


# ---------------------------------------------------------------------------
# M4 Modular Helpers
# ---------------------------------------------------------------------------
def _import_m4_parts():
    bpy.ops.import_scene.gltf(filepath=M4_SRC)
    meshes = [o for o in bpy.data.objects if o.type == "MESH"]
    for o in list(bpy.data.objects):
        if o.type != "MESH" and not o.name.startswith("Root"):
            if o.parent is None and not o.children:
                bpy.data.objects.remove(o, do_unlink=True)
    for o in list(bpy.data.objects):
        if o.type == "ARMATURE":
            bpy.data.objects.remove(o, do_unlink=True)
    bake_world_transforms(meshes)
    return [o for o in meshes if len(o.data.vertices) > 0]


def _orient_m4_parts(parts, target_len=0.78, target_rail_top_z=0.065):
    """Orient M4 +Y muzzle, grip near origin, and align upper_rail top to exact Z."""
    grip_obj = next((o for o in parts if "pistol_grip" in o.name.lower()), None)
    mn, mx = world_bbox(parts)
    scale = target_len / max(0.1, mx.y - mn.y)
    if grip_obj:
        gmn, gmx = world_bbox([grip_obj])
        ref = Vector(((gmn.x + gmx.x) * 0.5, (gmn.y + gmx.y) * 0.5 + 0.03, gmx.z))
    else:
        ref = Vector(((mn.x + mx.x) * 0.5, (mn.y + mx.y) * 0.5, (mn.z + mx.z) * 0.5))

    m = Matrix.Rotation(math.pi, 4, "Z") @ Matrix.Scale(scale, 4) @ Matrix.Translation(-ref)
    for o in parts:
        o.matrix_world = m @ o.matrix_world
    bake_world_transforms(parts)

    # Fine-align top rail Z + grip Y=-0.065
    rail_objs = [o for o in parts if "upper_rail" in o.name.lower() or o.name.strip().lower() == "rail"]
    if rail_objs:
        _, rmx = world_bbox(rail_objs)
        dz = target_rail_top_z - rmx.z
    else:
        _, amx = world_bbox(parts)
        dz = target_rail_top_z - (amx.z - 0.04)

    dy = 0.0
    if grip_obj:
        gmn, gmx = world_bbox([grip_obj])
        dy = -0.065 - (gmn.y + gmx.y) * 0.5

    for o in parts:
        for v in o.data.vertices:
            v.co.y += dy
            v.co.z += dz
        o.data.update()


def _scale_obj_vertices_z_top(objs, target_top_z):
    """Adjust Z height of iron sight meshes so their highest tip equals target_top_z."""
    objs = [o for o in objs if o is not None and len(o.data.vertices) > 0]
    if not objs:
        return
    _, mx = world_bbox(objs)
    dz = target_top_z - mx.z
    for o in objs:
        for v in o.data.vertices:
            v.co.z += dz
        o.data.update()


# ---------------------------------------------------------------------------
# 1. VM_RIFLE.GLB
# ---------------------------------------------------------------------------
def build_vm_rifle():
    print("\n=== BUILDING vm_rifle.glb ===")
    clear_scene()
    parts = _import_m4_parts()
    _orient_m4_parts(parts, target_len=0.78, target_rail_top_z=0.065)
    pack_m4_atlas(parts, atlas_name="MAT_M4_VM_Atlas")

    bolt_objs, mag_objs, front_objs, rear_objs, body_objs = [], [], [], [], []
    for o in parts:
        nl = o.name.lower().strip()
        if any(k in nl for k in ("bolt_carrier", "charging_handle", "forward_assist")):
            bolt_objs.append(o)
        elif "magazine_release" not in nl and "magwell" not in nl and "magazine" in nl:
            mag_objs.append(o)
        elif "front_sight" in nl:
            front_objs.append(o)
        elif "rear_sight" in nl:
            rear_objs.append(o)
        else:
            body_objs.append(o)

    root = make_empty("Root")
    bolt_p = make_empty("BoltPivot", loc=(0.035, 0.08, 0.045), parent=root)
    mag_p = make_empty("MagPivot", loc=(0.0, 0.10, -0.01), parent=root)
    arm_r = make_empty("ArmR", loc=(0.0, -0.07, -0.04), parent=root)
    arm_l = make_empty("ArmL", loc=(0.0, 0.34, -0.01), parent=root)

    body = join_meshes(body_objs, "Receiver")
    bolt = join_meshes(bolt_objs, "BoltKnob")
    mag = join_meshes(mag_objs, "Mag")
    front = join_meshes(front_objs, "FrontPost")
    rear = join_meshes(rear_objs, "RearSight")

    _scale_obj_vertices_z_top([front], 0.0755)
    _scale_obj_vertices_z_top([rear], 0.0785)

    for m in (body, front, rear):
        if m:
            decimate_mesh(m, ratio=0.45)
            parent_clean(m, root)
    if bolt:
        parent_clean(bolt, bolt_p)
    if mag:
        decimate_mesh(mag, ratio=0.50)
        parent_clean(mag, mag_p)

    build_ghost_arms(
        root,
        r_grip_pos=(0.012, -0.068, -0.048),
        r_arm_parent=arm_r,
        l_grip_pos=(-0.016, 0.32, -0.012),
        l_arm_parent=arm_l,
        l_style="forend",
    )
    export_vm_glb(root, "vm_rifle.glb")


# ---------------------------------------------------------------------------
# 2. VM_SHOTGUN.GLB
# ---------------------------------------------------------------------------
def build_vm_shotgun():
    print("\n=== BUILDING vm_shotgun.glb ===")
    clear_scene()
    parts = _import_m4_parts()
    omit = ("magazine", "magwell", "rear_sight", "front_sight", "charging", "bolt_carrier")
    kept = []
    for o in parts:
        nl = o.name.lower()
        if any(k in nl for k in omit) and "release" not in nl:
            bpy.data.objects.remove(o, do_unlink=True)
        else:
            kept.append(o)

    _orient_m4_parts(kept, target_len=0.72, target_rail_top_z=0.062)
    atlas_mat = pack_m4_atlas(kept, atlas_name="MAT_Shotgun_Atlas")

    # Add 12-gauge underbarrel mag tube
    barrel = next((m for m in kept if "rifle_barrel" in m.name.lower()), None)
    if barrel:
        tube = barrel.copy()
        tube.data = barrel.data.copy()
        bpy.context.collection.objects.link(tube)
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

    # Separate handguard/gas_block front forend as pump forend or add sculpted ribbed pump
    pump_parts = []
    body_parts = []
    for o in kept:
        if "gas_block" in o.name.lower() or "sling_mount" in o.name.lower():
            pump_parts.append(o)
        else:
            body_parts.append(o)

    root = make_empty("Root")
    pump_p = make_empty("PumpPivot", loc=(0.0, 0.35, 0.012), parent=root)
    arm_l = make_empty("ArmL", loc=(0.0, 0.35, 0.0), parent=pump_p)
    arm_r = make_empty("ArmR", loc=(0.0, -0.07, -0.04), parent=root)

    body = join_meshes(body_parts, "Receiver")
    decimate_mesh(body, ratio=0.45)
    parent_clean(body, root)

    pump = join_meshes(pump_parts, "PumpForend")
    if pump:
        decimate_mesh(pump, ratio=0.45)
        parent_clean(pump, pump_p)

    build_ghost_arms(
        root,
        r_grip_pos=(0.012, -0.068, -0.048),
        r_arm_parent=arm_r,
        l_grip_pos=(-0.016, 0.34, -0.015),
        l_arm_parent=arm_l,
        l_style="forend",
    )
    export_vm_glb(root, "vm_shotgun.glb")


# ---------------------------------------------------------------------------
# 3. VM_SMG.GLB (KRISS Vector from Ghost)
# ---------------------------------------------------------------------------
def build_vm_smg():
    print("\n=== BUILDING vm_smg.glb ===")
    clear_scene()
    bpy.ops.import_scene.gltf(filepath=GHOST_SRC)
    keep = {
        "KS_Body", "BreechBlock", "Mag", "SafetyLock_1", "SafetyLock_2",
        "Side_Sight", "Silencer_1", "Stock_1", "Trigger", "Vertical_Grip", "Laser&PowerLight",
    }
    kept = []
    for o in list(bpy.data.objects):
        if o.type == "MESH" and o.name in keep:
            kept.append(o)
        else:
            bpy.data.objects.remove(o, do_unlink=True)
    bake_world_transforms(kept)

    mn, mx = world_bbox(kept)
    scale = 0.64 / max(0.1, mx.y - mn.y)
    trig = next((o for o in kept if "trigger" in o.name.lower()), None)
    if trig:
        tmn, tmx = world_bbox([trig])
        ref = Vector(((mn.x + mx.x) * 0.5, tmx.y + 0.03, tmn.z + 0.01))
    else:
        ref = (mn + mx) * 0.5
    m = Matrix.Rotation(math.pi, 4, "Z") @ Matrix.Scale(scale, 4) @ Matrix.Translation(-ref)
    for o in kept:
        o.matrix_world = m @ o.matrix_world
    bake_world_transforms(kept)

    # Align KS_Body upper rail height cleanly to Z = 0.064 (<= rail_top_y = 0.066)
    ks_body = next(o for o in kept if o.name == "KS_Body")
    _, kmx = world_bbox([ks_body])
    dz = 0.064 - kmx.z
    for o in kept:
        for v in o.data.vertices:
            v.co.z += dz
        o.data.update()

    sanitize_materials(kept, max_res=1024, metallic_default=0.40, rough_default=0.45)

    # Replace overly bright white suppressor / vertical grip / side sight / laser materials with matte parkerized titanium
    vec_dark = make_pbr_metal_mat("MAT_VectorDark", (0.12, 0.13, 0.14), rough=0.42, metallic=0.82, tex_res=256)
    for o in kept:
        if any(k in o.name for k in ("Silencer", "Vertical_Grip", "Side_Sight", "Laser", "Safety")):
            o.data.materials.clear()
            o.data.materials.append(vec_dark)

    root = make_empty("Root")
    bolt_p = make_empty("BoltPivot", loc=(0.03, 0.12, 0.05), parent=root)
    mag_p = make_empty("MagPivot", loc=(0.0, 0.11, -0.01), parent=root)
    arm_r = make_empty("ArmR", loc=(0.0, -0.055, -0.045), parent=root)
    arm_l = make_empty("ArmL", loc=(0.0, 0.25, -0.025), parent=root)

    bolt = join_meshes([o for o in kept if o.name == "BreechBlock"], "ChargingHandle")
    mag = join_meshes([o for o in kept if o.name == "Mag"], "Mag")
    body = join_meshes([o for o in kept if o.name not in ("BreechBlock", "Mag")], "Receiver")

    decimate_mesh(body, ratio=0.55)
    parent_clean(body, root)
    if bolt:
        parent_clean(bolt, bolt_p)
    if mag:
        parent_clean(mag, mag_p)

    build_ghost_arms(
        root,
        r_grip_pos=(0.010, -0.048, -0.048),
        r_arm_parent=arm_r,
        l_grip_pos=(-0.014, 0.24, -0.028),
        l_arm_parent=arm_l,
        l_style="forend",
    )
    export_vm_glb(root, "vm_smg.glb")


# ---------------------------------------------------------------------------
# 4. VM_PISTOL.GLB (Desert Eagle .50 AE from Ghost)
# ---------------------------------------------------------------------------
def build_vm_pistol():
    print("\n=== BUILDING vm_pistol.glb ===")
    clear_scene()
    bpy.ops.import_scene.gltf(filepath=GHOST_SRC)
    deagle = None
    for o in list(bpy.data.objects):
        if o.type == "MESH" and o.name == "Desert_Eagle":
            deagle = o
        else:
            bpy.data.objects.remove(o, do_unlink=True)
    bake_world_transforms([deagle])

    mn, mx = world_bbox([deagle])
    scale = 0.27 / max(0.05, mx.y - mn.y)
    ref = Vector(((mn.x + mx.x) * 0.5, mx.y - 0.04, mn.z + (mx.z - mn.z) * 0.58))
    m = Matrix.Rotation(math.pi, 4, "Z") @ Matrix.Scale(scale, 4) @ Matrix.Translation(-ref)
    deagle.matrix_world = m @ deagle.matrix_world
    bake_world_transforms([deagle])

    # Align slide top flat to Z = 0.068 (sights at Z <= 0.072) -> wait rail_top_y = 0.062!
    _, dmx = world_bbox([deagle])
    dz = 0.069 - dmx.z
    for v in deagle.data.vertices:
        v.co.z += dz
    deagle.data.update()

    sanitize_materials([deagle], max_res=1024, metallic_default=0.75, rough_default=0.34)
    decimate_mesh(deagle, ratio=0.60)

    # Split into Slide (upper Z > 0.025, Y > -0.05), Magazine (lower grip bottom), Frame
    bm_all = bmesh.new()
    bm_all.from_mesh(deagle.data)

    def _submesh_filter(src_obj, name, face_pred):
        copy_o = src_obj.copy()
        copy_o.data = src_obj.data.copy()
        bpy.context.collection.objects.link(copy_o)
        copy_o.name = name
        bm = bmesh.new()
        bm.from_mesh(copy_o.data)
        rm = [f for f in bm.faces if not face_pred(f.calc_center_median())]
        if rm:
            bmesh.ops.delete(bm, geom=rm, context="FACES")
        rmv = [v for v in bm.verts if not v.link_faces]
        if rmv:
            bmesh.ops.delete(bm, geom=rmv, context="VERTS")
        bm.to_mesh(copy_o.data)
        bm.free()
        return copy_o

    slide_o = _submesh_filter(deagle, "Slide", lambda c: c.z > 0.028)
    mag_o = _submesh_filter(deagle, "Mag", lambda c: c.z < -0.055 and abs(c.x) < 0.013 and -0.052 < c.y < 0.008)
    frame_o = _submesh_filter(deagle, "Frame", lambda c: not (c.z > 0.028) and not (c.z < -0.055 and abs(c.x) < 0.013 and -0.052 < c.y < 0.008))
    bpy.data.objects.remove(deagle, do_unlink=True)
    bm_all.free()

    root = make_empty("Root")
    slide_p = make_empty("SlidePivot", loc=(0.0, 0.0, 0.04), parent=root)
    mag_p = make_empty("MagPivot", loc=(0.0, -0.025, -0.07), parent=root)
    arm_r = make_empty("ArmR", loc=(0.0, -0.025, -0.055), parent=root)
    arm_l = make_empty("ArmL", loc=(-0.01, -0.02, -0.065), parent=root)

    parent_clean(frame_o, root)
    if len(slide_o.data.vertices) > 0:
        parent_clean(slide_o, slide_p)
    else:
        bpy.data.objects.remove(slide_o, do_unlink=True)
    if len(mag_o.data.vertices) > 0:
        parent_clean(mag_o, mag_p)
    else:
        bpy.data.objects.remove(mag_o, do_unlink=True)

    build_ghost_arms(
        root,
        r_grip_pos=(0.008, -0.028, -0.058),
        r_arm_parent=arm_r,
        r_shoulder_pos=(0.24, -0.44, -0.28),
        l_grip_pos=(-0.018, -0.022, -0.068),
        l_arm_parent=arm_l,
        l_shoulder_pos=(-0.24, -0.44, -0.28),
        l_style="pistol_cup",
    )
    export_vm_glb(root, "vm_pistol.glb")


# ---------------------------------------------------------------------------
# 5. VM_REVOLVER.GLB (High-detail CNC-beveled Tactical Revolver + PBR Steel)
# ---------------------------------------------------------------------------
def build_vm_revolver():
    print("\n=== BUILDING vm_revolver.glb ===")
    clear_scene()
    steel = make_pbr_metal_mat("MAT_RevSteel", (0.28, 0.30, 0.33), rough=0.26, metallic=0.92, grain=0.025)
    dark = make_pbr_metal_mat("MAT_RevDark", (0.09, 0.09, 0.10), rough=0.45, metallic=0.80, grain=0.03)
    grip_mat = make_pbr_metal_mat("MAT_RevRubberGrip", (0.14, 0.09, 0.07), rough=0.72, metallic=0.05, grain=0.06)
    brass = make_pbr_metal_mat("MAT_RevBrass", (0.76, 0.56, 0.24), rough=0.24, metallic=0.94, grain=0.02)
    sight_mat = make_simple_pbr_mat("MAT_RevFiber", (1.0, 0.25, 0.1, 1.0), 0.1, 0.25, (1.0, 0.25, 0.1), 1.8)

    def _beveled_box(name, cx, cy, cz, sx, sy, sz, mat, bevel=0.0025):
        bm = bmesh.new()
        bmesh.ops.create_cube(bm, size=1.0, matrix=Matrix.Diagonal((sx, sy, sz, 1.0)))
        bmesh.ops.bevel(bm, geom=bm.edges[:], offset=min(bevel, min(sx, sy, sz) * 0.25), segments=2, affect="EDGES")
        bmesh.ops.translate(bm, verts=bm.verts[:], vec=(cx, cy, cz))
        me = bpy.data.meshes.new(name + "_M")
        bm.to_mesh(me)
        bm.free()
        ob = bpy.data.objects.new(name, me)
        bpy.context.collection.objects.link(ob)
        ob.data.materials.append(mat)
        ensure_uvs(ob)
        return ob

    def _cyl(name, cx, cy, cz, r, h, mat, segs=24, rx=math.pi * 0.5):
        bm = bmesh.new()
        bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=segs, radius1=r, radius2=r, depth=h)
        bmesh.ops.bevel(bm, geom=bm.edges[:], offset=min(0.0012, r * 0.12), segments=1, affect="EDGES")
        rot = Matrix.Rotation(rx, 4, "X")
        for v in bm.verts:
            v.co = (Matrix.Translation((cx, cy, cz)) @ rot) @ v.co
        me = bpy.data.meshes.new(name + "_M")
        bm.to_mesh(me)
        bm.free()
        ob = bpy.data.objects.new(name, me)
        bpy.context.collection.objects.link(ob)
        ob.data.materials.append(mat)
        ensure_uvs(ob)
        return ob

    frame_objs = [
        _beveled_box("FrameBody", 0.0, 0.025, 0.028, 0.026, 0.13, 0.056, steel, 0.004),
        _beveled_box("TopStrap", 0.0, 0.032, 0.057, 0.020, 0.115, 0.008, steel, 0.002),
        _cyl("BarrelMain", 0.0, 0.19, 0.044, 0.013, 0.21, steel, 24),
        _beveled_box("UnderLug", 0.0, 0.19, 0.023, 0.018, 0.20, 0.022, steel, 0.003),
        _beveled_box("TopRib", 0.0, 0.185, 0.056, 0.016, 0.21, 0.008, dark, 0.0015),
        _beveled_box("TriggerGuard", 0.0, 0.00, -0.015, 0.010, 0.046, 0.006, steel, 0.0015),
    ]
    # Angled textured grip
    bm_g = bmesh.new()
    bmesh.ops.create_cube(bm_g, size=1.0, matrix=Matrix.Diagonal((0.028, 0.044, 0.115, 1.0)))
    bmesh.ops.bevel(bm_g, geom=bm_g.edges[:], offset=0.006, segments=3, affect="EDGES")
    for v in bm_g.verts:
        v.co = (Matrix.Translation((0.0, -0.068, -0.050)) @ Matrix.Rotation(math.radians(-22.0), 4, "X")) @ v.co
    gm = bpy.data.meshes.new("Grip_M")
    bm_g.to_mesh(gm)
    bm_g.free()
    grip_o = bpy.data.objects.new("Grip", gm)
    bpy.context.collection.objects.link(grip_o)
    grip_o.data.materials.append(grip_mat)
    ensure_uvs(grip_o)
    frame_objs.append(grip_o)

    # Fluted 6-shot cylinder + brass rims
    cyl_objs = [_cyl("CylMain", 0.0, 0.035, 0.028, 0.029, 0.058, steel, 30)]
    for i in range(6):
        ang = i * math.pi / 3.0
        fx = math.cos(ang) * 0.027
        fz = 0.028 + math.sin(ang) * 0.027
        cyl_objs.append(_cyl(f"Flute{i}", fx, 0.035, fz, 0.006, 0.050, dark, 12))
        cx = math.cos(ang) * 0.017
        cz = 0.028 + math.sin(ang) * 0.017
        cyl_objs.append(_cyl(f"Cart{i}", cx, 0.004, cz, 0.0052, 0.004, brass, 14))

    hammer = _beveled_box("Hammer", 0.0, -0.054, 0.056, 0.008, 0.026, 0.014, dark, 0.002)
    fs = _beveled_box("FrontSight", 0.0, 0.282, 0.062, 0.005, 0.014, 0.009, sight_mat, 0.001)
    rs1 = _beveled_box("RearSight", -0.008, -0.018, 0.063, 0.005, 0.014, 0.010, dark, 0.001)
    rs2 = _beveled_box("RearSight.001", 0.008, -0.018, 0.063, 0.005, 0.014, 0.010, dark, 0.001)

    root = make_empty("Root")
    cyl_p = make_empty("CylinderPivot", loc=(0.0, 0.035, 0.028), parent=root)
    ham_p = make_empty("HammerPivot", loc=(0.0, -0.045, 0.05), parent=root)
    arm_r = make_empty("ArmR", loc=(0.0, -0.07, -0.05), parent=root)
    arm_l = make_empty("ArmL", loc=(-0.01, -0.065, -0.06), parent=root)

    frame = join_meshes(frame_objs, "Frame")
    cyl = join_meshes(cyl_objs, "Cylinder")
    parent_clean(frame, root)
    parent_clean(fs, root)
    parent_clean(rs1, root)
    parent_clean(rs2, root)
    parent_clean(cyl, cyl_p)
    parent_clean(hammer, ham_p)

    build_ghost_arms(
        root,
        r_grip_pos=(0.008, -0.068, -0.055),
        r_arm_parent=arm_r,
        r_shoulder_pos=(0.24, -0.44, -0.28),
        l_grip_pos=(-0.018, -0.062, -0.065),
        l_arm_parent=arm_l,
        l_shoulder_pos=(-0.24, -0.44, -0.28),
        l_style="pistol_cup",
    )
    export_vm_glb(root, "vm_revolver.glb")


# ---------------------------------------------------------------------------
# 6. VM_SNIPER.GLB (Precision SpecSniper Rifle)
# ---------------------------------------------------------------------------
def build_vm_sniper():
    print("\n=== BUILDING vm_sniper.glb ===")
    clear_scene()
    bpy.ops.import_scene.gltf(filepath=SNIPER_SRC)
    wpn = None
    for o in list(bpy.data.objects):
        if o.type == "MESH" and (o.name.lower() == "weapon" or o.data.name == "Cube.004"):
            wpn = o
        else:
            bpy.data.objects.remove(o, do_unlink=True)
    bake_world_transforms([wpn])

    # SVD auto-align: +Y muzzle, +Z scope up, +X right
    pts = np.array([tuple(v.co) for v in wpn.data.vertices], dtype=np.float64)
    mean = pts.mean(axis=0)
    centered = pts - mean
    _, _, vt = np.linalg.svd(centered, full_matrices=False)
    p0 = centered @ vt[0]
    low_sp = float(np.ptp(centered[p0 < np.percentile(p0, 10)] @ vt[1]))
    high_sp = float(np.ptp(centered[p0 > np.percentile(p0, 90)] @ vt[1]))
    fwd_v = Vector(vt[0]).normalized()
    if low_sp < high_sp:
        fwd_v = -fwd_v
    p1 = centered @ vt[1]
    mid_m = (p0 > np.percentile(p0, 25)) & (p0 < np.percentile(p0, 75))
    mid_p1 = p1[mid_m]
    up_v = Vector(vt[1]).normalized()
    if float(np.max(mid_p1) - np.median(mid_p1)) > float(np.median(mid_p1) - np.min(mid_p1)):
        up_v = -up_v
    right_v = fwd_v.cross(up_v).normalized()
    up_v = right_v.cross(fwd_v).normalized()
    rot3 = Matrix((right_v, fwd_v, up_v))
    for v in wpn.data.vertices:
        v.co = rot3 @ (v.co - Vector(mean))
    wpn.data.update()

    mn, mx = world_bbox([wpn])
    scale = 1.10 / max(0.1, mx.y - mn.y)
    grip_y = mn.y + (mx.y - mn.y) * 0.34
    ref = Vector(((mn.x + mx.x) * 0.5, grip_y, (mn.z + mx.z) * 0.5))
    m = Matrix.Scale(scale, 4) @ Matrix.Translation(-ref)
    wpn.matrix_world = m @ wpn.matrix_world
    bake_world_transforms([wpn])

    # Position sniper scope centerline right at Z = 0.115 (matching iron_y = 0.1150)
    _, smx = world_bbox([wpn])
    # SpecSniper top of scope turret sits ~0.032 above optical tube center
    dz = 0.145 - smx.z
    dy = -0.11 - 0.0
    for v in wpn.data.vertices:
        v.co.y += dy
        v.co.z += dz
    wpn.data.update()

    sanitize_materials([wpn], max_res=1024, metallic_default=0.50, rough_default=0.42)
    decimate_mesh(wpn, ratio=0.80)

    root = make_empty("Root")
    bolt_p = make_empty("BoltPivot", loc=(0.03, -0.05, 0.05), parent=root)
    mag_p = make_empty("MagPivot", loc=(0.0, 0.06, -0.005), parent=root)
    arm_r = make_empty("ArmR", loc=(0.0, -0.12, -0.055), parent=root)
    arm_l = make_empty("ArmL", loc=(0.0, 0.30, -0.012), parent=root)

    wpn.name = "Receiver"
    parent_clean(wpn, root)

    # Add machined bolt handle under BoltPivot so bolting cycles visibly
    bolt_m = make_pbr_metal_mat("MAT_SnpBolt", (0.28, 0.30, 0.32), rough=0.22, metallic=0.92, tex_res=128)
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0, matrix=Matrix.Translation((0.052, -0.05, 0.052)) @ Matrix.Diagonal((0.05, 0.01, 0.01, 1.0)))
    bmesh.ops.create_icosphere(bm, subdivisions=2, radius=0.011, matrix=Matrix.Translation((0.082, -0.05, 0.052)))
    bmesh_me = bpy.data.meshes.new("BoltKnob_M")
    bm.to_mesh(bmesh_me)
    bm.free()
    bk = bpy.data.objects.new("BoltKnob", bmesh_me)
    bpy.context.collection.objects.link(bk)
    bk.data.materials.append(bolt_m)
    ensure_uvs(bk)
    parent_clean(bk, bolt_p)

    build_ghost_arms(
        root,
        r_grip_pos=(0.012, -0.115, -0.055),
        r_arm_parent=arm_r,
        r_shoulder_pos=(0.24, -0.50, -0.28),
        l_grip_pos=(-0.016, 0.28, -0.018),
        l_arm_parent=arm_l,
        l_shoulder_pos=(-0.25, -0.44, -0.28),
        l_style="forend",
    )
    export_vm_glb(root, "vm_sniper.glb")


# ---------------------------------------------------------------------------
# 7. VM_LMG.GLB (M249-M4 Heavy Squad Automatic)
# ---------------------------------------------------------------------------
def build_vm_lmg():
    print("\n=== BUILDING vm_lmg.glb ===")
    clear_scene()
    parts = _import_m4_parts()
    # Omit M4 sights/mag so we can build chunky LMG feed cover + box mag + belt
    omit = ("magazine", "magwell", "rear_sight", "front_sight")
    kept = []
    for o in parts:
        nl = o.name.lower()
        if any(k in nl for k in omit) and "release" not in nl:
            bpy.data.objects.remove(o, do_unlink=True)
        else:
            kept.append(o)

    _orient_m4_parts(kept, target_len=0.92, target_rail_top_z=0.084)
    pack_m4_atlas(kept, atlas_name="MAT_LMG_Atlas")

    bolt_objs, body_objs = [], []
    for o in kept:
        if any(k in o.name.lower() for k in ("bolt_carrier", "charging_handle")):
            bolt_objs.append(o)
        else:
            body_objs.append(o)

    root = make_empty("Root")
    bolt_p = make_empty("BoltPivot", loc=(0.04, 0.12, 0.05), parent=root)
    cover_p = make_empty("CoverPivot", loc=(0.0, -0.10, 0.086), parent=root)
    mag_p = make_empty("MagPivot", loc=(-0.02, 0.06, -0.03), parent=root)
    arm_r = make_empty("ArmR", loc=(0.0, -0.105, -0.055), parent=root)
    arm_l = make_empty("ArmL", loc=(0.0, 0.36, 0.012), parent=root)

    body = join_meshes(body_objs, "Receiver")
    decimate_mesh(body, ratio=0.45)
    parent_clean(body, root)

    bolt = join_meshes(bolt_objs, "ChargingHandle")
    if bolt:
        parent_clean(bolt, bolt_p)

    # Box magazine + belted 5.56 brass rounds + FeedCover
    lmg_dark = make_pbr_metal_mat("MAT_LmgBox", (0.12, 0.14, 0.11), rough=0.58, metallic=0.25, grain=0.04)
    lmg_steel = make_pbr_metal_mat("MAT_LmgSteel", (0.14, 0.15, 0.16), rough=0.35, metallic=0.85, grain=0.03)
    brass = make_pbr_metal_mat("MAT_LmgBrass", (0.78, 0.58, 0.22), rough=0.25, metallic=0.94, grain=0.02)
    sight_m = make_simple_pbr_mat("MAT_LmgSight", (0.1, 0.9, 0.4, 1.0), 0.1, 0.3, (0.1, 0.9, 0.4), 1.5)

    def _box(name, cx, cy, cz, sx, sy, sz, mat):
        bm = bmesh.new()
        bmesh.ops.create_cube(bm, size=1.0, matrix=Matrix.Diagonal((sx, sy, sz, 1.0)))
        bmesh.ops.bevel(bm, geom=bm.edges[:], offset=0.0025, segments=2, affect="EDGES")
        bmesh.ops.translate(bm, verts=bm.verts[:], vec=(cx, cy, cz))
        me = bpy.data.meshes.new(name + "_M")
        bm.to_mesh(me)
        bm.free()
        ob = bpy.data.objects.new(name, me)
        bpy.context.collection.objects.link(ob)
        ob.data.materials.append(mat)
        ensure_uvs(ob)
        return ob

    box_parts = [_box("BoxBase", -0.02, 0.06, -0.09, 0.11, 0.12, 0.13, lmg_dark)]
    for i in range(6):
        bm_r = bmesh.new()
        bmesh.ops.create_cone(bm_r, cap_ends=True, cap_tris=False, segments=10, radius1=0.0055, radius2=0.0055, depth=0.045)
        for v in bm_r.verts:
            v.co = Matrix.Translation((-0.055 + i * 0.011, 0.02 + i * 0.015, 0.015)) @ Matrix.Rotation(math.pi * 0.5, 4, "Y") @ v.co
        me_r = bpy.data.meshes.new(f"Round{i}_M")
        bm_r.to_mesh(me_r)
        bm_r.free()
        ob_r = bpy.data.objects.new(f"Round{i}", me_r)
        bpy.context.collection.objects.link(ob_r)
        ob_r.data.materials.append(brass)
        ensure_uvs(ob_r)
        box_parts.append(ob_r)

    box_mag = join_meshes(box_parts, "BoxMag")
    parent_clean(box_mag, mag_p)

    feed_cover = _box("FeedCover", 0.0, 0.01, 0.082, 0.066, 0.19, 0.012, lmg_steel)
    parent_clean(feed_cover, cover_p)

    # Front sight post seated physically on top of front barrel at y=0.44
    lmg_bz = max(
        (v.co.z for v in body.data.vertices if abs(v.co.x) < 0.02 and 0.40 < v.co.y < 0.48),
        default=0.068,
    )
    front_s = _box("FrontPost", 0.0, 0.44, lmg_bz + 0.008, 0.006, 0.014, 0.018, lmg_steel)
    rear_l = _box("RearSight", -0.011, -0.06, 0.098, 0.005, 0.014, 0.022, lmg_steel)
    rear_r = _box("RearSight.001", 0.011, -0.06, 0.098, 0.005, 0.014, 0.022, lmg_steel)
    parent_clean(front_s, root)
    parent_clean(rear_l, cover_p)
    parent_clean(rear_r, cover_p)

    build_ghost_arms(
        root,
        r_grip_pos=(0.012, -0.10, -0.052),
        r_arm_parent=arm_r,
        r_shoulder_pos=(0.25, -0.50, -0.30),
        l_grip_pos=(-0.016, 0.35, -0.008),
        l_arm_parent=arm_l,
        l_shoulder_pos=(-0.26, -0.44, -0.28),
        l_style="forend",
    )
    export_vm_glb(root, "vm_lmg.glb")


# ---------------------------------------------------------------------------
# 8. VM_VOLT.GLB (Electromagnetic Railgun derived from M4 chassis + Copper/Cyan Coils)
# ---------------------------------------------------------------------------
def build_vm_volt():
    print("\n=== BUILDING vm_volt.glb ===")
    clear_scene()
    parts = _import_m4_parts()
    omit = ("magazine", "rear_sight", "front_sight")
    kept = [o for o in parts if not (any(k in o.name.lower() for k in omit) and "release" not in o.name.lower())]
    _orient_m4_parts(kept, target_len=0.76, target_rail_top_z=0.102)
    pack_m4_atlas(kept, atlas_name="MAT_Volt_Atlas")

    volt_dark = make_pbr_metal_mat("MAT_VoltDark", (0.10, 0.12, 0.15), rough=0.35, metallic=0.88, grain=0.03)
    copper = make_pbr_metal_mat("MAT_VoltCopper", (0.78, 0.42, 0.22), rough=0.22, metallic=0.95, grain=0.02)
    glow = make_simple_pbr_mat("MAT_VoltGlow", (0.18, 0.88, 1.0, 1.0), 0.1, 0.18, (0.18, 0.88, 1.0), 3.2)

    def _vbox(name, cx, cy, cz, sx, sy, sz, mat):
        bm = bmesh.new()
        bmesh.ops.create_cube(bm, size=1.0, matrix=Matrix.Diagonal((sx, sy, sz, 1.0)))
        bmesh.ops.bevel(bm, geom=bm.edges[:], offset=0.0025, segments=2, affect="EDGES")
        bmesh.ops.translate(bm, verts=bm.verts[:], vec=(cx, cy, cz))
        me = bpy.data.meshes.new(name + "_M")
        bm.to_mesh(me)
        bm.free()
        ob = bpy.data.objects.new(name, me)
        bpy.context.collection.objects.link(ob)
        ob.data.materials.append(mat)
        ensure_uvs(ob)
        return ob

    # Shroud & twin accelerator rails around front barrel
    shroud_parts = kept + [
        _vbox("RailUpper", 0.0, 0.36, 0.088, 0.036, 0.36, 0.018, volt_dark),
        _vbox("RailLower", 0.0, 0.36, 0.032, 0.036, 0.36, 0.018, volt_dark),
    ]

    coil_objs = []
    for i in range(4):
        cy = 0.22 + i * 0.072
        coil_objs.append(_vbox(f"CoilFin{i}", 0.0, cy, 0.060, 0.068, 0.014, 0.076, copper))
        coil_objs.append(_vbox(f"CoilArc{i}", 0.0, cy, 0.060, 0.072, 0.006, 0.044, glow))

    bat_objs = [
        _vbox("BatCase", 0.0, -0.14, 0.045, 0.056, 0.095, 0.068, volt_dark),
        _vbox("BatGlow", 0.0, -0.14, 0.045, 0.060, 0.040, 0.028, glow),
    ]

    root = make_empty("Root")
    coil_p = make_empty("CoilPivot", loc=(0.0, 0.18, 0.02), parent=root)
    mag_p = make_empty("MagPivot", loc=(0.0, -0.16, 0.02), parent=root)
    arm_r = make_empty("ArmR", loc=(0.0, -0.035, -0.065), parent=root)
    arm_l = make_empty("ArmL", loc=(0.0, 0.17, -0.035), parent=root)

    body = join_meshes(shroud_parts, "Body")
    decimate_mesh(body, ratio=0.45)
    parent_clean(body, root)

    coils = join_meshes(coil_objs, "Coil")
    parent_clean(coils, coil_p)

    bat = join_meshes(bat_objs, "Battery")
    parent_clean(bat, mag_p)

    tube = _vbox("GlowTube", 0.0, 0.18, 0.060, 0.018, 0.42, 0.018, glow)
    fs = _vbox("FrontSight", 0.0, 0.52, 0.100, 0.006, 0.014, 0.016, glow)
    rs1 = _vbox("RearSight", -0.011, 0.19, 0.100, 0.005, 0.014, 0.016, volt_dark)
    rs2 = _vbox("RearSight.001", 0.011, 0.19, 0.100, 0.005, 0.014, 0.016, volt_dark)
    for m in (tube, fs, rs1, rs2):
        parent_clean(m, root)

    build_ghost_arms(
        root,
        r_grip_pos=(0.012, -0.055, -0.045),
        r_arm_parent=arm_r,
        l_grip_pos=(-0.016, 0.17, -0.032),
        l_arm_parent=arm_l,
        l_style="forend",
    )
    export_vm_glb(root, "vm_volt.glb")


# ---------------------------------------------------------------------------
# 9. VM_KNIFE.GLB
# ---------------------------------------------------------------------------
def build_vm_knife():
    print("\n=== BUILDING vm_knife.glb ===")
    clear_scene()
    bpy.ops.import_scene.gltf(filepath=KNIFE_SRC)
    knife = None
    for o in list(bpy.data.objects):
        if o.type == "MESH" and len(o.data.vertices) > 10:
            knife = o
        else:
            bpy.data.objects.remove(o, do_unlink=True)
    bake_world_transforms([knife])

    mn, mx = world_bbox([knife])
    scale = 0.28 / max(0.05, mx.y - mn.y)
    ref = Vector(((mn.x + mx.x) * 0.5, mx.y - 0.06, (mn.z + mx.z) * 0.5))
    m = Matrix.Rotation(math.pi, 4, "Z") @ Matrix.Rotation(math.pi * 0.5, 4, "Y") @ Matrix.Scale(scale, 4) @ Matrix.Translation(-ref)
    knife.matrix_world = m @ knife.matrix_world
    bake_world_transforms([knife])
    sanitize_materials([knife], max_res=1024, metallic_default=0.72, rough_default=0.28)
    decimate_mesh(knife, ratio=0.55)
    knife.name = "CombatKnife"

    root = make_empty("Root")
    arm_r = make_empty("ArmR", loc=(0.0, 0.0, 0.0), parent=root)
    parent_clean(knife, root)

    build_ghost_arms(
        root,
        r_grip_pos=(0.008, -0.015, -0.012),
        r_arm_parent=arm_r,
        r_shoulder_pos=(0.24, -0.40, -0.26),
        l_style="knife",
    )
    export_vm_glb(root, "vm_knife.glb")


# ---------------------------------------------------------------------------
# 10. VM_GRENADE_HAND.GLB (Sculpted M67 Frag Grenade + Ghost ArmL)
# ---------------------------------------------------------------------------
def build_vm_grenade_hand():
    print("\n=== BUILDING vm_grenade_hand.glb ===")
    clear_scene()
    olive = make_pbr_metal_mat("MAT_M67Body", (0.18, 0.24, 0.14), rough=0.52, metallic=0.45, grain=0.055)
    steel = make_pbr_metal_mat("MAT_M67Fuze", (0.28, 0.30, 0.32), rough=0.28, metallic=0.88, grain=0.03)
    brass = make_pbr_metal_mat("MAT_M67Spoon", (0.65, 0.55, 0.25), rough=0.32, metallic=0.85, grain=0.03)

    # Smooth high-poly oval grenade sphere at (0, 0.02, 0.05)
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=28, v_segments=20, radius=0.036, matrix=Matrix.Translation((0.0, 0.02, 0.05)) @ Matrix.Diagonal((1.0, 1.0, 1.15, 1.0)))
    me = bpy.data.meshes.new("NadeBody_M")
    bm.to_mesh(me)
    bm.free()
    body = bpy.data.objects.new("NadeBody", me)
    bpy.context.collection.objects.link(body)
    body.data.materials.append(olive)
    ensure_uvs(body)

    # M213 Fuze cylinder + collar
    bm_f = bmesh.new()
    bmesh.ops.create_cone(bm_f, cap_ends=True, cap_tris=False, segments=20, radius1=0.013, radius2=0.012, depth=0.024, matrix=Matrix.Translation((0.0, 0.02, 0.098)))
    fme = bpy.data.meshes.new("Fuze_M")
    bm_f.to_mesh(fme)
    bm_f.free()
    fuze = bpy.data.objects.new("Fuze", fme)
    bpy.context.collection.objects.link(fuze)
    fuze.data.materials.append(steel)
    ensure_uvs(fuze)

    # Curved safety spoon lever + pull ring
    bm_s = bmesh.new()
    bmesh.ops.create_cube(bm_s, size=1.0, matrix=Matrix.Translation((0.024, 0.02, 0.072)) @ Matrix.Diagonal((0.008, 0.016, 0.064, 1.0)))
    bmesh.ops.bevel(bm_s, geom=bm_s.edges[:], offset=0.002, segments=2, affect="EDGES")
    sme = bpy.data.meshes.new("Lever_M")
    bm_s.to_mesh(sme)
    bm_s.free()
    lever = bpy.data.objects.new("Lever", sme)
    bpy.context.collection.objects.link(lever)
    lever.data.materials.append(brass)
    ensure_uvs(lever)

    bm_r = bmesh.new()
    # Ring built from 16-segment beveled circle via torus/cylinder
    bmesh.ops.create_circle(bm_r, cap_ends=False, radius=0.014, segments=20)
    bmesh.ops.extrude_edge_only(bm_r, edges=bm_r.edges[:])
    for v in bm_r.verts:
        v.co = Matrix.Translation((-0.020, 0.02, 0.104)) @ Matrix.Rotation(math.pi * 0.5, 4, "Y") @ v.co
    rme = bpy.data.meshes.new("Pin_M")
    bm_r.to_mesh(rme)
    bm_r.free()
    ring = bpy.data.objects.new("Pin", rme)
    bpy.context.collection.objects.link(ring)
    ring.data.materials.append(steel)
    ensure_uvs(ring)

    nade = join_meshes([body, fuze, lever, ring], "M67Grenade")

    root = make_empty("Root")
    arm_l = make_empty("ArmL", loc=(0.0, 0.0, 0.0), parent=root)
    parent_clean(nade, root)

    build_ghost_arms(
        root,
        l_grip_pos=(-0.005, 0.018, 0.048),
        l_arm_parent=arm_l,
        l_shoulder_pos=(-0.22, -0.38, -0.26),
        l_style="grenade",
    )
    export_vm_glb(root, "vm_grenade_hand.glb")


# ---------------------------------------------------------------------------
# 11. VM_MONSTER_CLAWS.GLB (Bloodfang Creature Arms & Razor Talons)
# ---------------------------------------------------------------------------
def build_vm_monster_claws():
    print("\n=== BUILDING vm_monster_claws.glb ===")
    clear_scene()
    bpy.ops.import_scene.gltf(filepath=BLOODFANG_SRC)
    bf_body = next(o for o in bpy.data.objects if o.type == "MESH" and o.name == "Body")
    bf_rig = next(o for o in bpy.data.objects if o.type == "ARMATURE")
    for o in list(bpy.data.objects):
        if o not in (bf_body, bf_rig):
            bpy.data.objects.remove(o, do_unlink=True)

    # Apply armature in rest pose, slice forearms + claws by X/Z bounds
    bpy.ops.object.select_all(action="DESELECT")
    bf_body.select_set(True)
    bpy.context.view_layer.objects.active = bf_body
    bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")
    for m in list(bf_body.modifiers):
        if m.type == "ARMATURE":
            bpy.ops.object.modifier_apply(modifier=m.name)
    bpy.data.objects.remove(bf_rig, do_unlink=True)
    bake_world_transforms([bf_body])

    # Bloodfang arms stick out along +-X around Z in [0.95, 1.55], |X| > 0.36
    def _slice_bf_arm(side):
        dup = bf_body.copy()
        dup.data = bf_body.data.copy()
        bpy.context.collection.objects.link(dup)
        bm = bmesh.new()
        bm.from_mesh(dup.data)
        sx = 1.0 if side == "R" else -1.0
        # Bloodfang faces -Y; right arm is -X or +X
        rm = [f for f in bm.faces if not (f.calc_center_median().x * sx > 0.42 and f.calc_center_median().z > 0.90)]
        bmesh.ops.delete(bm, geom=rm, context="FACES")
        rmv = [v for v in bm.verts if not v.link_faces]
        bmesh.ops.delete(bm, geom=rmv, context="VERTS")
        bm.to_mesh(dup.data)
        bm.free()
        _keep_large_islands(dup, min_faces=120)
        return dup

    arm_r_mesh = _slice_bf_arm("R")
    arm_l_mesh = _slice_bf_arm("L")
    bpy.data.objects.remove(bf_body, do_unlink=True)

    # Orient creature arms from sideways X-outreach into forward +Y slashing pose
    root = make_empty("Root")
    claw_l = make_empty("ClawArmL", loc=(-0.3, 0.04, -0.18), parent=root)
    claw_r = make_empty("ClawArmR", loc=(0.3, 0.04, -0.18), parent=root)

    for ob, sign, pivot in [(arm_l_mesh, -1.0, claw_l), (arm_r_mesh, 1.0, claw_r)]:
        mn, mx = world_bbox([ob])
        # Center wrist near (sign*0.24, 0.42, -0.14) pointing tips toward +Y
        # Raw limb runs from |X|=0.42 (shoulder) -> |X|=1.08 (claws)
        # Rotate around Z so shoulder->claw points +Y
        rot_z = math.radians(-82.0 * sign)
        rot_x = math.radians(14.0)
        piv_raw = Vector((sign * 0.48, 0.0, (mn.z + mx.z) * 0.5))
        scale = 0.65
        m = (
            Matrix.Translation((sign * 0.28, -0.02, -0.18))
            @ Euler((rot_x, 0.0, rot_z), "XYZ").to_matrix().to_4x4()
            @ Matrix.Scale(scale, 4)
            @ Matrix.Translation(-piv_raw)
        )
        ob.matrix_world = m @ ob.matrix_world
        bake_world_transforms([ob])
        sanitize_materials([ob], max_res=1024, metallic_default=0.05, rough_default=0.58)
        decimate_mesh(ob, ratio=0.70)
        ob.name = "MonsterArmL" if sign < 0 else "MonsterArmR"
        parent_clean(ob, pivot)

    export_vm_glb(root, "vm_monster_claws.glb")


# ---------------------------------------------------------------------------
# Verification Sheet (Side + FPS Sightline Preview)
# ---------------------------------------------------------------------------
def render_sheet():
    print("\n=== RENDERING VIEWMODELS SHEET ===")
    clear_scene()
    files = [
        ("vm_rifle.glb", -1.6, 0.48),
        ("vm_smg.glb", -0.8, 0.48),
        ("vm_shotgun.glb", 0.0, 0.48),
        ("vm_sniper.glb", 0.9, 0.48),
        ("vm_lmg.glb", 1.8, 0.48),
        ("vm_pistol.glb", -1.6, -0.35),
        ("vm_revolver.glb", -0.8, -0.35),
        ("vm_volt.glb", 0.0, -0.35),
        ("vm_knife.glb", 0.85, -0.35),
        ("vm_grenade_hand.glb", 1.35, -0.35),
        ("vm_monster_claws.glb", 1.9, -0.35),
    ]
    for fn, cx, cz in files:
        before = set(bpy.data.objects)
        bpy.ops.import_scene.gltf(filepath=os.path.join(OUT_DIR, fn))
        for o in [ob for ob in bpy.data.objects if ob not in before]:
            if o.parent is None:
                o.location = (cx, 0.0, cz)
                o.rotation_mode = "XYZ"
                o.rotation_euler = (math.radians(8.0), 0.0, math.radians(-82.0))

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
    cam.location = (0.15, -5.2, 0.08)
    cam.rotation_euler = (Vector((0.15, 0.0, 0.06)) - cam.location).to_track_quat("-Z", "Y").to_euler()
    scene.camera = cam

    for rot in ((45, -18, 25), (35, 25, -140)):
        sd = bpy.data.lights.new("Sun", type="SUN")
        sd.energy = 3.2 if rot[0] == 45 else 1.8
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

    scene.render.resolution_x = 1800
    scene.render.resolution_y = 950
    scene.render.filepath = SHEET_OUT
    bpy.ops.render.render(write_still=True)
    print(f"RENDERED: {SHEET_OUT}")


if __name__ == "__main__":
    build_vm_rifle()
    build_vm_shotgun()
    build_vm_smg()
    build_vm_pistol()
    build_vm_revolver()
    build_vm_sniper()
    build_vm_lmg()
    build_vm_volt()
    build_vm_knife()
    build_vm_grenade_hand()
    build_vm_monster_claws()
    render_sheet()

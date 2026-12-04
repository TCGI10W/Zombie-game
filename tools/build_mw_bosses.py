"""Build CoD:MW-grade PBR Round Bosses and Blight Hound GLBs for Dead Protocol.

Replaces all 5 primitive boss GLBs (``assets/models/boss_*.glb``) and the
primitive hound GLB (``assets/models/enemy_hound.glb``) with detailed,
texture-baked PBR assemblies matching ``ZombieEnemy``, ``HitboxRig``, and
``HoundEnemy`` runtime contracts:
  - +Y forward in Blender (-Z forward in Godot)
  - Direct MeshInstance3D children under ``Torso``, ``Head``, ``ArmL``,
    ``ArmR``, ``LegL``, ``LegR`` for ``HitboxRig.attach_boss()``
  - ``Head`` pivot positioned so eyes align at ``(±0.044, +0.105, +0.11)``
  - ``boss_juggernaut`` Weakpoint reactor core at ``Torso`` local ``(0.0, +0.36, +0.35)``
  - ``enemy_hound`` with all 18 ``HoundEnemy.PIVOTS`` joints in hierarchy

Outputs:
  - assets/models/boss_gun_zombie.glb
  - assets/models/boss_gorilla.glb
  - assets/models/boss_necromancer.glb
  - assets/models/boss_juggernaut.glb
  - assets/models/boss_phantom.glb
  - assets/models/enemy_hound.glb

Usage:
    "D:\\blender.exe" -b --factory-startup -P tools/build_mw_bosses.py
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
SHEET_OUT = os.path.join(SCRATCH_DIR, "mw_bosses_sheet.png")
OUT_DIR = os.path.join(REPO_ROOT, "assets", "models")

OP_GLB = os.path.join(REPO_ROOT, "godot_characters", "tactical_operator.glb")
OP_RECON_GLB = os.path.join(REPO_ROOT, "godot_characters", "tactical_operator_recon.glb")
WPN_M4_GLB = os.path.join(REPO_ROOT, "godot_characters", "wpn_m4_rifle.glb")
WPN_KNIFE_GLB = os.path.join(REPO_ROOT, "godot_characters", "wpn_tactical_knife.glb")

BLOODFANG_SRC = os.path.join(
    RAW_DIR,
    r"blenderkit-26c4e5a8-4ba5-44e9-96bf-028bddfdffd6\horror-monster-bloodfang-rigged-animated_gltf_godot.glb",
)
CHAINED_SRC = os.path.join(
    RAW_DIR,
    r"blenderkit-6d047885-21ff-4828-a779-54e8016bf876\chained-humanoid-monster_gltf_godot.glb",
)
FACELESS_SRC = os.path.join(
    RAW_DIR,
    r"blenderkit-d7cc34e1-4772-48b3-86dc-5eff93213e2c\faceless-horror-entity_gltf_godot.glb",
)


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def world_bbox(objs):
    mn = Vector((1e9, 1e9, 1e9))
    mx = Vector((-1e9, -1e9, -1e9))
    for o in objs:
        if o is None or o.type != "MESH" or len(o.data.vertices) == 0:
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


def bake_world(objs):
    for o in objs:
        if o is None or o.type != "MESH":
            continue
        mw = o.matrix_world.copy()
        if o.parent:
            o.parent = None
        for v in o.data.vertices:
            v.co = mw @ v.co
        o.data.update()
        o.matrix_world = Matrix.Identity(4)


def make_empty_world(name, world_loc=(0.0, 0.0, 0.0), parent=None):
    e = bpy.data.objects.new(name, None)
    e.empty_display_type = "PLAIN_AXES"
    e.empty_display_size = 0.08
    bpy.context.collection.objects.link(e)
    bpy.context.view_layer.update()
    if parent is not None:
        e.parent = parent
        e.matrix_parent_inverse = Matrix.Identity(4)
        e.location = parent.matrix_world.inverted() @ Vector(world_loc)
    else:
        e.location = Vector(world_loc)
    bpy.context.view_layer.update()
    return e


def parent_clean(child, parent):
    if child is None:
        return
    bpy.context.view_layer.update()
    rel = parent.matrix_world.inverted() @ child.matrix_world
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
    bake_world(objs)
    if len(objs) == 1:
        ob = objs[0]
        ob.name = name
        ob.data.name = f"{name}_M"
        return ob
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.join()
    ob = objs[0]
    ob.name = name
    ob.data.name = f"{name}_M"
    return ob


def decimate_mesh(obj, ratio=0.45, min_verts=1500):
    if obj is None or obj.type != "MESH" or ratio >= 0.99 or len(obj.data.vertices) <= min_verts:
        return
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    mod = obj.modifiers.new("Decimate", "DECIMATE")
    mod.ratio = ratio
    bpy.ops.object.modifier_apply(modifier="Decimate")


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


# ---------------------------------------------------------------------------
# Material & Image helpers (temp-PNG reload for safe packing)
# ---------------------------------------------------------------------------
def _trace_image(sock, visited=None):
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
            img = _trace_image(inp, visited)
            if img is not None:
                return img
    return None


def find_material_images(mat):
    if not mat or not mat.use_nodes or not mat.node_tree:
        return None, None, None
    bsdf = next((n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
    if bsdf is None:
        return None, None, None
    bc = _trace_image(bsdf.inputs["Base Color"])
    orm = _trace_image(bsdf.inputs["Roughness"]) or _trace_image(bsdf.inputs["Metallic"])
    nrm = _trace_image(bsdf.inputs["Normal"])
    return bc, orm, nrm


def _repack_image(img, cap_res, is_srgb):
    if img is None or img.size[0] == 0:
        return None
    w, h = img.size[0], img.size[1]
    if max(w, h) > cap_res:
        img.scale(cap_res, cap_res)
        arr = np.empty(cap_res * cap_res * 4, dtype=np.float32)
        img.pixels.foreach_get(arr)
        tmp_png = os.path.join(SCRATCH_DIR, f"_tmp_bs_{os.getpid()}_{len(bpy.data.images)}.png")
        im_tmp = bpy.data.images.new("_bs_tmp", width=cap_res, height=cap_res, alpha=True)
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


def _make_packed_png_img(name, arr, is_srgb):
    h, w, _ = arr.shape
    im = bpy.data.images.new(name + "_t", width=w, height=h, alpha=False)
    im.pixels.foreach_set(np.clip(arr, 0.0, 1.0).astype(np.float32).ravel())
    im.update()
    tmp_png = os.path.join(SCRATCH_DIR, f"_tmp_bs_{name}.png")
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


def sanitize_materials(mesh_objs, max_res=1024, tint_mult=None, rough_default=0.58, metal_default=0.18, emit_tint=None, emit_strength=0.0):
    unique = {}
    rebuilt = {}
    for obj in mesh_objs:
        if obj is None or obj.type != "MESH":
            continue
        for slot in obj.material_slots:
            mat = slot.material
            if not mat:
                continue
            bc_i, orm_i, nrm_i = find_material_images(mat)
            key = (mat.name.split("_unique_")[0], bc_i.name if bc_i else "", orm_i.name if orm_i else "")
            if key in unique:
                slot.material = unique[key]
                continue
            clean = mat.name.split("_unique_")[0].split(".")[0].strip() or mat.name
            if clean in rebuilt:
                clean = f"{clean}_{len(rebuilt)}"
            mat.name = clean
            unique[key] = mat
            rebuilt[clean] = mat

            nt = mat.node_tree
            if nt is None:
                continue
            bsdf_old = next((n for n in nt.nodes if n.type == "BSDF_PRINCIPLED"), None)
            old_emit = None
            if bsdf_old and "Emission Strength" in bsdf_old.inputs:
                es = bsdf_old.inputs["Emission Strength"].default_value
                if es > 0.05:
                    old_emit = (tuple(bsdf_old.inputs["Emission Color"].default_value), es)

            nt.nodes.clear()
            out_n = nt.nodes.new("ShaderNodeOutputMaterial")
            bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
            bsdf.inputs["Base Color"].default_value = (1.0, 1.0, 1.0, 1.0)
            bsdf.inputs["Roughness"].default_value = rough_default
            bsdf.inputs["Metallic"].default_value = metal_default
            if emit_tint and emit_strength > 0.0:
                bsdf.inputs["Emission Color"].default_value = (emit_tint[0], emit_tint[1], emit_tint[2], 1.0)
                bsdf.inputs["Emission Strength"].default_value = emit_strength
            elif old_emit:
                bsdf.inputs["Emission Color"].default_value = old_emit[0]
                bsdf.inputs["Emission Strength"].default_value = old_emit[1]
            nt.links.new(bsdf.outputs["BSDF"], out_n.inputs["Surface"])

            if bc_i is not None:
                bc_c = _repack_image(bc_i, max_res, True)
                t = nt.nodes.new("ShaderNodeTexImage")
                t.image = bc_c
                if tint_mult is not None:
                    mix = nt.nodes.new("ShaderNodeMix")
                    mix.data_type = "RGBA"
                    mix.blend_type = "MULTIPLY"
                    mix.inputs["Factor"].default_value = 1.0
                    mix.inputs["B"].default_value = (tint_mult[0], tint_mult[1], tint_mult[2], 1.0)
                    nt.links.new(t.outputs["Color"], mix.inputs["A"])
                    nt.links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])
                else:
                    nt.links.new(t.outputs["Color"], bsdf.inputs["Base Color"])
            elif tint_mult is not None:
                bsdf.inputs["Base Color"].default_value = (tint_mult[0], tint_mult[1], tint_mult[2], 1.0)

            if orm_i is not None:
                orm_c = _repack_image(orm_i, max_res, False)
                t = nt.nodes.new("ShaderNodeTexImage")
                t.image = orm_c
                sep = nt.nodes.new("ShaderNodeSeparateColor")
                sep.mode = "RGB"
                nt.links.new(t.outputs["Color"], sep.inputs["Color"])
                nt.links.new(sep.outputs["Green"], bsdf.inputs["Roughness"])
                nt.links.new(sep.outputs["Blue"], bsdf.inputs["Metallic"])

            if nrm_i is not None:
                nrm_c = _repack_image(nrm_i, max_res, False)
                t = nt.nodes.new("ShaderNodeTexImage")
                t.image = nrm_c
                nm = nt.nodes.new("ShaderNodeNormalMap")
                nt.links.new(t.outputs["Color"], nm.inputs["Color"])
                nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])

            if hasattr(mat, "blend_method"):
                mat.blend_method = "OPAQUE"


def make_emissive_mat(name, rgba, emission_rgb, strength=4.0):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    bsdf = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Base Color"].default_value = rgba
    bsdf.inputs["Roughness"].default_value = 0.2
    bsdf.inputs["Emission Color"].default_value = (emission_rgb[0], emission_rgb[1], emission_rgb[2], 1.0)
    bsdf.inputs["Emission Strength"].default_value = strength
    return mat


def make_metal_mat(name, rgb=(0.14, 0.16, 0.14), rough=0.45, metal=0.82):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    bsdf = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Base Color"].default_value = (rgb[0], rgb[1], rgb[2], 1.0)
    bsdf.inputs["Roughness"].default_value = rough
    bsdf.inputs["Metallic"].default_value = metal
    return mat


def export_glb(root, filename):
    out_path = os.path.join(OUT_DIR, filename)
    os.makedirs(OUT_DIR, exist_ok=True)
    all_objs = [root]
    def _walk(p):
        for c in p.children:
            all_objs.append(c)
            _walk(c)
    _walk(root)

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


# ---------------------------------------------------------------------------
# Rigged Humanoid Slicer -> HitboxRig.attach_boss() 6-part Pivot Hierarchy
# ---------------------------------------------------------------------------
def _classify_bone_name(bname):
    bl = bname.lower()
    is_l = (
        bl.startswith("left")
        or bl.endswith(".l")
        or ".l." in bl
        or "_l_" in bl
        or bl.endswith("_l")
    )
    is_r = (
        bl.startswith("right")
        or bl.endswith(".r")
        or ".r." in bl
        or "_r_" in bl
        or bl.endswith("_r")
    )
    if any(k in bl for k in ("head", "neck", "jaw", "skull", "eye", "teeth", "mask", "helmet", "hair")):
        return "Head"
    if any(k in bl for k in ("upperarm", "upper_arm", "lowerarm", "forearm", "hand", "thumb", "index", "middle", "ring", "little", "pinky", "arm_", "clavicle", "shoulder", "wrist")):
        if is_l:
            return "ArmL"
        if is_r:
            return "ArmR"
    if any(k in bl for k in ("thigh", "upperleg", "upper_leg", "lowerleg", "shin", "calf", "foot", "toe", "leg_", "ankle", "knee")):
        if is_l:
            return "LegL"
        if is_r:
            return "LegR"
    return "Torso"


def _apply_all_armatures_and_orient_fwd_y(objs, extra_scale=1.0, rot_z_deg=180.0):
    """Apply all ARMATURE modifiers on meshes, remove armatures, scale feet->Z=0, face +Y."""
    bpy.context.view_layer.update()
    for o in list(objs):
        if o.type == "MESH":
            bpy.ops.object.select_all(action="DESELECT")
            o.select_set(True)
            bpy.context.view_layer.objects.active = o
            bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")
            for m in list(o.modifiers):
                if m.type == "ARMATURE":
                    bpy.ops.object.modifier_apply(modifier=m.name)
    for o in list(bpy.data.objects):
        if o.type == "ARMATURE":
            bpy.data.objects.remove(o, do_unlink=True)
    bake_world(objs)

    mn, mx = world_bbox(objs)
    cx = (mn.x + mx.x) * 0.5
    cy = (mn.y + mx.y) * 0.5
    m = (
        Matrix.Rotation(math.radians(rot_z_deg), 4, "Z")
        @ Matrix.Scale(extra_scale, 4)
        @ Matrix.Translation(Vector((-cx, -cy, -mn.z)))
    )
    for o in objs:
        o.matrix_world = m @ o.matrix_world
    bake_world(objs)


def _reassign_duplicated_arm_islands(joined_mesh, v_part):
    """Give every island that is mostly arm to that arm, torso vertices included.

    The bucket split votes per face, so an arm island carrying a few
    torso-weighted vertices is torn in two: the torso half stays rigid while the
    arm swings and shows up as a floating fragment beside the hand.
    """
    bm = bmesh.new()
    bm.from_mesh(joined_mesh.data)
    bm.verts.ensure_lookup_table()
    bm.verts.index_update()
    seen = set()
    moved_islands = 0
    moved_verts = 0
    for v in bm.verts:
        if v.index in seen:
            continue
        comp = []
        stack = [v]
        seen.add(v.index)
        while stack:
            cur = stack.pop()
            comp.append(cur.index)
            for e in cur.link_edges:
                o = e.other_vert(cur)
                if o.index not in seen:
                    seen.add(o.index)
                    stack.append(o)
        counts = {}
        for i in comp:
            counts[v_part[i]] = counts.get(v_part[i], 0) + 1
        arm = "ArmL" if counts.get("ArmL", 0) >= counts.get("ArmR", 0) else "ArmR"
        if counts.get(arm, 0) < len(comp) * 0.6:
            continue
        changed = [i for i in comp if v_part[i] != arm]
        if not changed:
            continue
        for i in changed:
            v_part[i] = arm
        moved_islands += 1
        moved_verts += len(changed)
    bm.free()
    if moved_verts:
        print(f"  moved {moved_verts} verts of {moved_islands} island(s) onto the arms")


def _split_mesh_into_6_parts(joined_mesh, pivots):
    """Split a merged boss mesh into Head/Torso/ArmL/ArmR/LegL/LegR by vertex weights + spatial fallback."""
    vg_bucket = {}
    for g in joined_mesh.vertex_groups:
        vg_bucket[g.index] = _classify_bone_name(g.name)

    mn, mx = world_bbox([joined_mesh])
    h = max(0.5, mx.z - mn.z)
    head_z = pivots["Head"][2] - 0.04
    leg_z = pivots["LegL"][2] + 0.04
    arm_x = abs(pivots["ArmR"][0]) * 0.85

    v_part = []
    for v in joined_mesh.data.vertices:
        scores = {}
        for ge in v.groups:
            b = vg_bucket.get(ge.group, "Torso")
            scores[b] = scores.get(b, 0.0) + ge.weight
        best = max(scores.items(), key=lambda kv: kv[1])[0] if scores else None
        if best is None or scores.get(best, 0.0) < 0.15:
            p = v.co
            if p.z >= head_z and abs(p.x) < arm_x * 0.85:
                best = "Head"
            elif p.z <= leg_z and abs(p.x) < arm_x:
                best = "LegL" if p.x < 0.0 else "LegR"
            elif p.x <= -arm_x and p.z > leg_z - 0.15:
                best = "ArmL"
            elif p.x >= arm_x and p.z > leg_z - 0.15:
                best = "ArmR"
            else:
                best = "Torso"
        elif best == "Torso" and v.co.z < (pivots["LegL"][2] - 0.12) and abs(v.co.x) < arm_x * 1.15:
            best = "LegL" if v.co.x < 0.0 else "LegR"
        v_part.append(best)

    _reassign_duplicated_arm_islands(joined_mesh, v_part)

    buckets = {}
    for pname in ("Torso", "Head", "ArmL", "ArmR", "LegL", "LegR"):
        dup = joined_mesh.copy()
        dup.data = joined_mesh.data.copy()
        bpy.context.collection.objects.link(dup)
        dup.name = f"{pname}_Geo"
        bm = bmesh.new()
        bm.from_mesh(dup.data)
        rm = []
        for f in bm.faces:
            votes = {}
            for v in f.verts:
                b = v_part[v.index]
                votes[b] = votes.get(b, 0) + 1
            winner = max(votes.items(), key=lambda kv: kv[1])[0]
            if winner != pname:
                rm.append(f)
        if rm:
            bmesh.ops.delete(bm, geom=rm, context="FACES")
        rmv = [v for v in bm.verts if not v.link_faces]
        if rmv:
            bmesh.ops.delete(bm, geom=rmv, context="VERTS")
        bm.to_mesh(dup.data)
        bm.free()
        if len(dup.data.vertices) > 0:
            buckets[pname] = dup
        else:
            bpy.data.objects.remove(dup, do_unlink=True)

    bpy.data.objects.remove(joined_mesh, do_unlink=True)
    return buckets


def _assemble_boss_rig(buckets, pivots, extra_torso=None, extra_arm_r=None, extra_arm_l=None, extra_head=None):
    """Build Root->(Torso->(Head,ArmL,ArmR), LegL, LegR) with direct MeshInstance3D children."""
    root = make_empty_world("Root", (0.0, 0.0, 0.0))
    torso = make_empty_world("Torso", pivots["Torso"], parent=root)
    head = make_empty_world("Head", pivots["Head"], parent=torso)
    arm_l = make_empty_world("ArmL", pivots["ArmL"], parent=torso)
    arm_r = make_empty_world("ArmR", pivots["ArmR"], parent=torso)
    leg_l = make_empty_world("LegL", pivots["LegL"], parent=root)
    leg_r = make_empty_world("LegR", pivots["LegR"], parent=root)

    p_map = {
        "Torso": torso, "Head": head, "ArmL": arm_l,
        "ArmR": arm_r, "LegL": leg_l, "LegR": leg_r,
    }
    extras = {
        "Torso": extra_torso or [],
        "Head": extra_head or [],
        "ArmL": extra_arm_l or [],
        "ArmR": extra_arm_r or [],
        "LegL": [],
        "LegR": [],
    }

    for pname, emp in p_map.items():
        parts = []
        if pname in buckets and buckets[pname] is not None:
            parts.append(buckets[pname])
        parts.extend(extras[pname])
        merged = join_meshes(parts, f"{pname}_Geo")
        if merged:
            decimate_mesh(merged, ratio=0.60, min_verts=1800)
            parent_clean(merged, emp)

    return root


def point_bone_world(arm_obj, bname, tgt_dir):
    """Rotate pose bone `bname` in world space so its head->tail axis aims along `tgt_dir`."""
    pb = arm_obj.pose.bones.get(bname)
    if not pb:
        return
    bpy.context.view_layer.update()
    hw = arm_obj.matrix_world @ pb.head
    tw = arm_obj.matrix_world @ pb.tail
    cur = tw - hw
    if cur.length < 1e-6:
        return
    q = cur.normalized().rotation_difference(Vector(tgt_dir).normalized())
    rw = Matrix.Translation(hw) @ q.to_matrix().to_4x4() @ Matrix.Translation(-hw)
    pb.matrix = arm_obj.matrix_world.inverted() @ rw @ (arm_obj.matrix_world @ pb.matrix)
    bpy.context.view_layer.update()


# ---------------------------------------------------------------------------
# 1. BOSS_GUN_ZOMBIE.GLB ("Vex the Infected Gunner", model_scale=1.15)
# ---------------------------------------------------------------------------
def build_boss_gun_zombie():
    print("\n=== BUILDING boss_gun_zombie.glb ===")
    clear_scene()
    # Import Ghost operator + M4 rifle
    bpy.ops.import_scene.gltf(filepath=OP_GLB)
    op_meshes = [o for o in bpy.data.objects if o.type == "MESH" and len(o.data.vertices) > 500]
    arm_obj = next(o for o in bpy.data.objects if o.type == "ARMATURE")
    for o in list(bpy.data.objects):
        if o not in op_meshes and o != arm_obj:
            bpy.data.objects.remove(o, do_unlink=True)

    # Pose Ghost operator into forward weapon-firing combat stance via world-space bone aiming
    bpy.ops.object.select_all(action="DESELECT")
    arm_obj.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="POSE")
    for bname, degs in {
        "Spine": (8.0, 0.0, 0.0),
        "Chest": (6.0, 0.0, 0.0),
        "UpperChest": (4.0, 0.0, 0.0),
    }.items():
        pb = arm_obj.pose.bones.get(bname)
        if pb:
            pb.rotation_mode = "XYZ"
            pb.rotation_euler = tuple(math.radians(a) for a in degs)
    point_bone_world(arm_obj, "RightUpperArm", (-0.25, -0.55, -0.75))
    point_bone_world(arm_obj, "RightLowerArm", (0.35, -0.85, 0.25))
    point_bone_world(arm_obj, "LeftUpperArm", (0.15, -0.72, -0.65))
    point_bone_world(arm_obj, "LeftLowerArm", (-0.42, -0.86, 0.20))
    bpy.ops.object.mode_set(mode="OBJECT")

    _apply_all_armatures_and_orient_fwd_y(op_meshes, extra_scale=1.08, rot_z_deg=180.0)
    # Give infected necrotic greenish-bloodied tint on tactical gear
    sanitize_materials(op_meshes, max_res=1024, tint_mult=(0.72, 0.84, 0.68), rough_default=0.65)
    body = join_meshes(op_meshes, "GunZombieBody")

    # Import CoD:MW M4 Rifle into right forearm/hand extending forward +Y
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=WPN_M4_GLB)
    wpn_objs = [o for o in bpy.data.objects if o not in before and o.type == "MESH"]
    bake_world(wpn_objs)
    wpn = join_meshes(wpn_objs, "BossM4Rifle")
    wpn.matrix_world = Matrix.Translation((0.15, 0.36, 1.38)) @ Matrix.Rotation(math.radians(24.0), 4, "Z") @ Matrix.Scale(1.12, 4)
    bake_world([wpn])
    sanitize_materials([wpn], max_res=1024)

    pivots = {
        "Torso": (0.0, 0.0, 1.02),
        "Head": (0.0, 0.03, 1.66),
        "ArmL": (-0.28, 0.02, 1.50),
        "ArmR": (0.28, 0.02, 1.50),
        "LegL": (-0.14, 0.0, 0.96),
        "LegR": (0.14, 0.0, 0.96),
    }

    buckets = _split_mesh_into_6_parts(body, pivots)
    root = _assemble_boss_rig(buckets, pivots, extra_torso=[], extra_arm_r=[wpn])
    export_glb(root, "boss_gun_zombie.glb")


# ---------------------------------------------------------------------------
# 2. BOSS_GORILLA.GLB ("Apex Brute Bloodfang", model_scale=1.32)
# ---------------------------------------------------------------------------
def _sweep_ramp(z, z0=0.72, z1=1.12):
    """Smooth 0..1 weight for the forward arm sweep.

    The sweep used to switch on at a hard height, which tore every face that
    straddled it into a flat plate hanging off the hand.
    """
    t = min(max((z - z0) / (z1 - z0), 0.0), 1.0)
    return t * t * (3.0 - 2.0 * t)


def build_boss_gorilla():
    print("\n=== BUILDING boss_gorilla.glb ===")
    clear_scene()
    bpy.ops.import_scene.gltf(filepath=BLOODFANG_SRC)
    bf_meshes = [o for o in bpy.data.objects if o.type == "MESH" and len(o.data.vertices) > 50]
    bf_rig = next((o for o in bpy.data.objects if o.type == "ARMATURE"), None)
    for o in list(bpy.data.objects):
        if o not in bf_meshes and o != bf_rig:
            bpy.data.objects.remove(o, do_unlink=True)

    # Keep Bloodfang's natural wide-shouldered monster A-pose intact before baking
    _apply_all_armatures_and_orient_fwd_y(bf_meshes, extra_scale=1.0, rot_z_deg=180.0)
    # Bulk shoulder/chest width & sweep massive clawed arms menacingly forward
    for m in bf_meshes:
        for v in m.data.vertices:
            v.co.x *= 1.18
            if v.co.z > 1.25:
                v.co.y += (v.co.z - 1.25) * 0.14
            if abs(v.co.x) > 0.34:
                v.co.y += (abs(v.co.x) - 0.34) * 0.38 * _sweep_ramp(v.co.z)
        m.data.update()

    sanitize_materials(bf_meshes, max_res=1024, tint_mult=(0.82, 0.72, 0.68), rough_default=0.58)
    joined = join_meshes(bf_meshes, "BloodfangBody")

    mn, mx = world_bbox([joined])
    # Eye height in Bloodfang ~1.92m -> put Head pivot at z=1.80 so Head+(0,0.105,0.11)=1.91
    pivots = {
        "Torso": (0.0, 0.0, 1.08),
        "Head": (0.0, 0.10, mx.z - 0.30),
        "ArmL": (-0.54, 0.04, 1.66),
        "ArmR": (0.54, 0.04, 1.66),
        "LegL": (-0.28, 0.0, 0.96),
        "LegR": (0.28, 0.0, 0.96),
    }
    buckets = _split_mesh_into_6_parts(joined, pivots)
    root = _assemble_boss_rig(buckets, pivots)
    export_glb(root, "boss_gorilla.glb")


# ---------------------------------------------------------------------------
# 3. BOSS_NECROMANCER.GLB ("Plague Harbinger", model_scale=1.22)
# ---------------------------------------------------------------------------
def build_boss_necromancer():
    print("\n=== BUILDING boss_necromancer.glb ===")
    clear_scene()
    bpy.ops.import_scene.gltf(filepath=FACELESS_SRC)
    meshes = [o for o in bpy.data.objects if o.type == "MESH" and len(o.data.vertices) > 50 and "knife" not in o.name.lower()]
    rig = next((o for o in bpy.data.objects if o.type == "ARMATURE"), None)
    for o in list(bpy.data.objects):
        if o not in meshes and o != rig:
            bpy.data.objects.remove(o, do_unlink=True)

    # Keep Auto-Rig rest A-pose intact to avoid twisted sleeves, then bake and orient +Y fwd
    _apply_all_armatures_and_orient_fwd_y(meshes, extra_scale=0.92, rot_z_deg=180.0)
    sanitize_materials(meshes, max_res=1024, tint_mult=(0.76, 0.65, 0.82), rough_default=0.68)
    body = join_meshes(meshes, "NecroBody")
    mn, mx = world_bbox([body])

    # Small dark-iron occult diamond amulet flush on sternum (replaces bright sphere)
    chest_y = max(
        (v.co.y for v in body.data.vertices if abs(v.co.x) < 0.08 and abs(v.co.z - 1.44) < 0.07),
        default=0.13,
    )
    bm = bmesh.new()
    bmesh.ops.create_cone(
        bm,
        cap_ends=True,
        cap_tris=False,
        segments=4,
        radius1=0.026,
        radius2=0.004,
        depth=0.016,
        matrix=Matrix.Translation((0.0, chest_y + 0.006, 1.44)) @ Matrix.Rotation(math.radians(-90.0), 4, "X"),
    )
    me = bpy.data.meshes.new("NecroSigil_M")
    bm.to_mesh(me)
    bm.free()
    sigil = bpy.data.objects.new("NecroSigil", me)
    bpy.context.collection.objects.link(sigil)
    sigil.data.materials.append(make_emissive_mat("MAT_NecroAura", (0.10, 0.24, 0.16, 1.0), (0.18, 0.65, 0.35), 1.5))
    ensure_uvs(sigil)

    pivots = {
        "Torso": (0.0, 0.0, 1.06),
        "Head": (0.0, 0.05, mx.z - 0.34),
        "ArmL": (-0.34, 0.02, 1.62),
        "ArmR": (0.34, 0.02, 1.62),
        "LegL": (-0.16, 0.0, 0.96),
        "LegR": (0.16, 0.0, 0.96),
    }
    buckets = _split_mesh_into_6_parts(body, pivots)
    root = _assemble_boss_rig(buckets, pivots, extra_torso=[sigil])
    export_glb(root, "boss_necromancer.glb")


# ---------------------------------------------------------------------------
# 4. BOSS_JUGGERNAUT.GLB ("Heavy Armored Juggernaut", model_scale=1.30)
# ---------------------------------------------------------------------------
def build_boss_juggernaut():
    print("\n=== BUILDING boss_juggernaut.glb ===")
    clear_scene()
    # Start from tactical_operator_recon (heavy armored tactical kit) scaled to EOD Juggernaut proportions
    src_op = OP_RECON_GLB if os.path.exists(OP_RECON_GLB) else OP_GLB
    bpy.ops.import_scene.gltf(filepath=src_op)
    op_meshes = [o for o in bpy.data.objects if o.type == "MESH" and len(o.data.vertices) > 500]
    arm_obj = next(o for o in bpy.data.objects if o.type == "ARMATURE")
    for o in list(bpy.data.objects):
        if o not in op_meshes and o != arm_obj:
            bpy.data.objects.remove(o, do_unlink=True)

    # Pose into wide heavy-gunner firing stance via world-space bone aiming
    bpy.ops.object.select_all(action="DESELECT")
    arm_obj.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="POSE")
    point_bone_world(arm_obj, "RightUpperArm", (-0.28, -0.55, -0.72))
    point_bone_world(arm_obj, "RightLowerArm", (0.30, -0.88, 0.20))
    point_bone_world(arm_obj, "LeftUpperArm", (0.18, -0.70, -0.65))
    point_bone_world(arm_obj, "LeftLowerArm", (-0.40, -0.88, 0.18))
    bpy.ops.object.mode_set(mode="OBJECT")

    _apply_all_armatures_and_orient_fwd_y(op_meshes, extra_scale=1.18, rot_z_deg=180.0)
    # Bulk X/Y across chest & limbs for intimidating Juggernaut silhouette
    for m in op_meshes:
        for v in m.data.vertices:
            v.co.x *= 1.24
            v.co.y *= 1.18
        m.data.update()

    sanitize_materials(op_meshes, max_res=1024, tint_mult=(0.70, 0.72, 0.76), rough_default=0.52, metal_default=0.35)
    body = join_meshes(op_meshes, "JugBody")

    eod_steel = make_metal_mat("MAT_JugArmor", (0.12, 0.14, 0.15), rough=0.38, metal=0.88)
    core_mat = make_emissive_mat("MAT_JugCore", (1.0, 0.35, 0.08, 1.0), (1.0, 0.32, 0.05), 4.0)

    torso_z = 1.12
    pivots = {
        "Torso": (0.0, 0.0, torso_z),
        "Head": (0.0, 0.06, 1.82),
        "ArmL": (-0.42, 0.02, 1.72),
        "ArmR": (0.42, 0.02, 1.72),
        "LegL": (-0.22, 0.0, 1.04),
        "LegR": (0.22, 0.0, 1.04),
    }

    # Flush dark-steel cylindrical bezel + small amber weakpoint core at Torso z = torso_z + 0.35
    chest_y = max(
        (v.co.y for v in body.data.vertices if abs(v.co.x) < 0.12 and abs(v.co.z - (torso_z + 0.35)) < 0.08),
        default=0.22,
    )
    bm_b = bmesh.new()
    bmesh.ops.create_cone(
        bm_b,
        cap_ends=True,
        cap_tris=False,
        segments=20,
        radius1=0.046,
        radius2=0.040,
        depth=0.024,
        matrix=Matrix.Translation((0.0, chest_y, torso_z + 0.35)) @ Matrix.Rotation(math.radians(-90.0), 4, "X"),
    )
    b_me = bpy.data.meshes.new("ReactorBezel_M")
    bm_b.to_mesh(b_me)
    bm_b.free()
    bezel_o = bpy.data.objects.new("ReactorBezel", b_me)
    bpy.context.collection.objects.link(bezel_o)
    bezel_o.data.materials.append(eod_steel)
    ensure_uvs(bezel_o)

    bm_c = bmesh.new()
    bmesh.ops.create_icosphere(bm_c, subdivisions=3, radius=0.024, matrix=Matrix.Translation((0.0, chest_y + 0.010, torso_z + 0.35)))
    c_me = bpy.data.meshes.new("ReactorCore_M")
    bm_c.to_mesh(c_me)
    bm_c.free()
    core_o = bpy.data.objects.new("ReactorCore", c_me)
    bpy.context.collection.objects.link(core_o)
    core_o.data.materials.append(core_mat)
    ensure_uvs(core_o)

    # Heavy LMG/Carbine held across front chest
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=WPN_M4_GLB)
    wpn_objs = [o for o in bpy.data.objects if o not in before and o.type == "MESH"]
    bake_world(wpn_objs)
    heavy_gun = join_meshes(wpn_objs, "HeavyLMG")
    heavy_gun.matrix_world = Matrix.Translation((0.18, 0.42, 1.50)) @ Matrix.Rotation(math.radians(22.0), 4, "Z") @ Matrix.Scale(1.34, 4)
    bake_world([heavy_gun])
    sanitize_materials([heavy_gun], max_res=1024)

    buckets = _split_mesh_into_6_parts(body, pivots)
    root = _assemble_boss_rig(
        buckets,
        pivots,
        extra_torso=[bezel_o, core_o],
        extra_arm_r=[heavy_gun],
    )
    export_glb(root, "boss_juggernaut.glb")


# ---------------------------------------------------------------------------
# 5. BOSS_PHANTOM.GLB ("Spectral Assassin Wraith", model_scale=1.18)
# ---------------------------------------------------------------------------
def build_boss_phantom():
    print("\n=== BUILDING boss_phantom.glb ===")
    clear_scene()
    bpy.ops.import_scene.gltf(filepath=FACELESS_SRC)
    meshes = [o for o in bpy.data.objects if o.type == "MESH" and len(o.data.vertices) > 50 and "knife" not in o.name.lower()]
    rig = next((o for o in bpy.data.objects if o.type == "ARMATURE"), None)
    for o in list(bpy.data.objects):
        if o not in meshes and o != rig:
            bpy.data.objects.remove(o, do_unlink=True)

    # Keep natural A-pose intact to prevent sleeve folding, then sweep outer arms forward
    _apply_all_armatures_and_orient_fwd_y(meshes, extra_scale=0.88, rot_z_deg=180.0)
    for m in meshes:
        for v in m.data.vertices:
            if abs(v.co.x) > 0.24:
                v.co.y += (abs(v.co.x) - 0.24) * 0.55 * _sweep_ramp(v.co.z)
        m.data.update()
    sanitize_materials(meshes, max_res=1024, tint_mult=(0.22, 0.26, 0.36), rough_default=0.38, metal_default=0.50)
    body = join_meshes(meshes, "PhantomBody")
    mn, mx = world_bbox([body])

    pivots = {
        "Torso": (0.0, 0.0, 1.06),
        "Head": (0.0, 0.04, mx.z - 0.32),
        "ArmL": (-0.32, 0.03, 1.56),
        "ArmR": (0.32, 0.03, 1.56),
        "LegL": (-0.15, 0.0, 0.96),
        "LegR": (0.15, 0.0, 0.96),
    }
    buckets = _split_mesh_into_6_parts(body, pivots)

    # Mount dual CoD:MW Tactical Knives directly on outer posed wrist vertices of ArmL / ArmR
    wrist_knives = {}
    for side, sx, bkey in [("L", -1.0, "ArmL"), ("R", 1.0, "ArmR")]:
        before = set(bpy.data.objects)
        bpy.ops.import_scene.gltf(filepath=WPN_KNIFE_GLB)
        kobjs = [o for o in bpy.data.objects if o not in before and o.type == "MESH"]
        bake_world(kobjs)
        ko = join_meshes(kobjs, f"WristBlade{side}")
        arm_m = buckets.get(bkey)
        if arm_m and len(arm_m.data.vertices) > 0:
            outer = sorted(arm_m.data.vertices, key=lambda v: abs(v.co.x), reverse=True)[:25]
            w_pos = sum((v.co.copy() for v in outer), Vector()) / float(len(outer))
        else:
            w_pos = Vector((sx * 0.58, 0.24, 1.24))
        ko.matrix_world = (
            Matrix.Translation((w_pos.x * 0.84, w_pos.y + 0.02, w_pos.z - 0.02))
            @ Matrix.Rotation(math.radians(-sx * 28.0), 4, "Z")
            @ Matrix.Rotation(math.radians(-18.0), 4, "X")
            @ Matrix.Scale(1.35, 4)
        )
        bake_world([ko])
        sanitize_materials([ko], max_res=512, tint_mult=(0.18, 0.24, 0.28), emit_tint=(0.12, 0.55, 0.78), emit_strength=0.45)
        wrist_knives[side] = ko

    root = _assemble_boss_rig(
        buckets,
        pivots,
        extra_arm_l=[wrist_knives["L"]],
        extra_arm_r=[wrist_knives["R"]],
    )
    export_glb(root, "boss_phantom.glb")


# ---------------------------------------------------------------------------
# 6. ENEMY_HOUND.GLB (Subsurf-Lofted Canine Blight Hellhound + 18 Exact Pivots)
# ---------------------------------------------------------------------------
def _loft_segments(name, cross_sections, mats, closed_caps=True):
    """Build smooth organic lofted limb mesh from [(center_vec, rx, rz, euler_x)] slices."""
    bm = bmesh.new()
    rings = []
    segs = 14
    for center, rx, rz, rx_deg in cross_sections:
        rot = Matrix.Rotation(math.radians(rx_deg), 4, "X")
        ring = []
        for i in range(segs):
            a = 2.0 * math.pi * i / float(segs)
            p_loc = Vector((math.cos(a) * rx, 0.0, math.sin(a) * rz))
            v = bm.verts.new(Vector(center) + (rot @ p_loc))
            ring.append(v)
        rings.append(ring)

    for r_i in range(len(rings) - 1):
        r0, r1 = rings[r_i], rings[r_i + 1]
        for i in range(segs):
            ni = (i + 1) % segs
            f = bm.faces.new((r0[i], r0[ni], r1[ni], r1[i]))
            f.smooth = True

    if closed_caps and len(rings) >= 2:
        bmesh.ops.contextual_create(bm, geom=rings[0])
        bmesh.ops.contextual_create(bm, geom=rings[-1])

    me = bpy.data.meshes.new(name + "_M")
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(ob)
    if mats:
        ob.data.materials.append(mats[0])
    mod = ob.modifiers.new("Subsurf", "SUBSURF")
    mod.levels = 1
    mod.render_levels = 1
    bpy.ops.object.select_all(action="DESELECT")
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.object.modifier_apply(modifier="Subsurf")
    ensure_uvs(ob)
    return ob


def build_enemy_hound():
    print("\n=== BUILDING enemy_hound.glb ===")
    clear_scene()

    # Harvest Bloodfang's high-res charred flesh + fang/tooth materials for photorealistic hellhound hide!
    bpy.ops.import_scene.gltf(filepath=BLOODFANG_SRC)
    bf_body = next((o for o in bpy.data.objects if o.type == "MESH" and o.name == "Body"), None)
    hide_mat = bf_body.data.materials[0].copy() if (bf_body and bf_body.data.materials) else make_metal_mat("MAT_HoundHide", (0.16, 0.07, 0.06), 0.62, 0.10)
    hide_mat.name = "MAT_HoundCharredHide"
    # Clean all Bloodfang objects but retain copied materials
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o, do_unlink=True)

    # Darken hide_mat slightly & add subtle glowing volcanic blight veins via roughness/tint
    dummy = bpy.data.objects.new("_MatHolder", bpy.data.meshes.new("_MH"))
    bpy.context.collection.objects.link(dummy)
    dummy.data.materials.append(hide_mat)
    sanitize_materials([dummy], max_res=1024, tint_mult=(0.48, 0.24, 0.20), rough_default=0.62, metal_default=0.08)
    bpy.data.objects.remove(dummy, do_unlink=True)

    ember_mat = make_emissive_mat("MAT_HoundEmber", (1.0, 0.35, 0.05, 1.0), (1.0, 0.28, 0.04), 5.5)
    claw_mat = make_metal_mat("MAT_HoundFangClaw", (0.58, 0.52, 0.44), rough=0.35, metal=0.10)

    # Exact 18 HoundEnemy pivots (Blender coords, +Y forward, Z up)
    root = make_empty_world("Root", (0.0, 0.0, 0.0))
    body_p = make_empty_world("Body", (0.0, 0.0, 0.66), parent=root)
    neck_p = make_empty_world("Neck", (0.0, 0.40, 0.78), parent=body_p)
    head_p = make_empty_world("Head", (0.0, 0.60, 0.90), parent=neck_p)
    jaw_p = make_empty_world("Jaw", (0.0, 0.68, 0.86), parent=head_p)
    tail_p = make_empty_world("Tail", (0.0, -0.56, 0.76), parent=body_p)
    tail_tip_p = make_empty_world("TailTip", (0.0, -0.78, 0.72), parent=tail_p)

    fu_l = make_empty_world("FrontUpperL", (-0.15, 0.30, 0.68), parent=body_p)
    fl_l = make_empty_world("FrontLowerL", (-0.16, 0.33, 0.38), parent=fu_l)
    fp_l = make_empty_world("FrontPawL", (-0.15, 0.36, 0.09), parent=fl_l)

    fu_r = make_empty_world("FrontUpperR", (0.15, 0.30, 0.68), parent=body_p)
    fl_r = make_empty_world("FrontLowerR", (0.16, 0.33, 0.38), parent=fu_r)
    fp_r = make_empty_world("FrontPawR", (0.15, 0.36, 0.09), parent=fl_r)

    hu_l = make_empty_world("HindUpperL", (-0.16, -0.42, 0.66), parent=body_p)
    hl_l = make_empty_world("HindLowerL", (-0.17, -0.30, 0.38), parent=hu_l)
    hp_l = make_empty_world("HindPawL", (-0.16, -0.44, 0.10), parent=hl_l)

    hu_r = make_empty_world("HindUpperR", (0.16, -0.42, 0.66), parent=body_p)
    hl_r = make_empty_world("HindLowerR", (0.17, -0.30, 0.38), parent=hu_r)
    hp_r = make_empty_world("HindPawR", (0.16, -0.44, 0.10), parent=hl_r)

    # 1. Body_Geo: gaunt muscled canine ribcage -> pinched waist -> pelvis haunches + ember spine nodes
    torso_m = _loft_segments(
        "HoundTorsoRaw",
        [
            ((0.0, -0.56, 0.70), 0.11, 0.13, 0.0),
            ((0.0, -0.38, 0.66), 0.14, 0.15, 0.0),
            ((0.0, -0.14, 0.65), 0.10, 0.12, 0.0),  # gaunt waist
            ((0.0, 0.12, 0.68), 0.16, 0.19, 0.0),   # deep chest ribcage
            ((0.0, 0.34, 0.72), 0.17, 0.20, 0.0),   # broad shoulders
            ((0.0, 0.44, 0.75), 0.12, 0.14, 0.0),
        ],
        [hide_mat],
    )
    spine_embers = []
    for i in range(5):
        bm_e = bmesh.new()
        sy = -0.36 + i * 0.17
        sz = 0.80 + (0.06 if i >= 3 else 0.02)
        bmesh.ops.create_cone(bm_e, cap_ends=True, cap_tris=False, segments=8, radius1=0.018, radius2=0.004, depth=0.08)
        for v in bm_e.verts:
            v.co = (Matrix.Translation((0.0, sy, sz)) @ Matrix.Rotation(math.radians(-18.0), 4, "X")) @ v.co
        me_e = bpy.data.meshes.new(f"SpineSpike{i}_M")
        bm_e.to_mesh(me_e)
        bm_e.free()
        ob_e = bpy.data.objects.new(f"SpineSpike{i}", me_e)
        bpy.context.collection.objects.link(ob_e)
        ob_e.data.materials.append(ember_mat if i % 2 == 0 else claw_mat)
        ensure_uvs(ob_e)
        spine_embers.append(ob_e)
    body_geo = join_meshes([torso_m] + spine_embers, "Body_Geo")
    parent_clean(body_geo, body_p)

    # 2. Neck_Geo
    neck_geo = _loft_segments(
        "Neck_Geo",
        [
            ((0.0, 0.36, 0.74), 0.13, 0.14, -18.0),
            ((0.0, 0.50, 0.83), 0.11, 0.12, -18.0),
            ((0.0, 0.62, 0.90), 0.095, 0.10, -10.0),
        ],
        [hide_mat],
    )
    parent_clean(neck_geo, neck_p)

    # 3. Head_Geo (skull + snout + ears + glowing ember eyes + upper fangs)
    skull_m = _loft_segments(
        "HeadRaw",
        [
            ((0.0, 0.56, 0.92), 0.095, 0.095, 0.0),
            ((0.0, 0.68, 0.93), 0.102, 0.088, 0.0),
            ((0.0, 0.82, 0.91), 0.056, 0.052, 0.0),
            ((0.0, 0.95, 0.89), 0.036, 0.032, 0.0),
        ],
        [hide_mat],
    )
    head_bits = [skull_m]
    for sx in (-1.0, 1.0):
        # Swept demonic hound ears
        bm_ear = bmesh.new()
        bmesh.ops.create_cone(bm_ear, cap_ends=True, cap_tris=False, segments=8, radius1=0.030, radius2=0.005, depth=0.12)
        for v in bm_ear.verts:
            v.co = (Matrix.Translation((sx * 0.072, 0.62, 1.04)) @ Euler((math.radians(-42.0), math.radians(sx * 18.0), 0.0), "XYZ").to_matrix().to_4x4()) @ v.co
        me_ear = bpy.data.meshes.new(f"Ear{sx}_M")
        bm_ear.to_mesh(me_ear)
        bm_ear.free()
        ob_ear = bpy.data.objects.new(f"Ear{sx}", me_ear)
        bpy.context.collection.objects.link(ob_ear)
        ob_ear.data.materials.append(hide_mat)
        ensure_uvs(ob_ear)
        head_bits.append(ob_ear)

        # Glowing hellhound eyes
        bm_eye = bmesh.new()
        bmesh.ops.create_icosphere(bm_eye, subdivisions=2, radius=0.015, matrix=Matrix.Translation((sx * 0.048, 0.76, 0.955)))
        me_eye = bpy.data.meshes.new(f"Eye{sx}_M")
        bm_eye.to_mesh(me_eye)
        bm_eye.free()
        ob_eye = bpy.data.objects.new(f"Eye{sx}", me_eye)
        bpy.context.collection.objects.link(ob_eye)
        ob_eye.data.materials.append(ember_mat)
        ensure_uvs(ob_eye)
        head_bits.append(ob_eye)

        # Upper canine fangs
        bm_f = bmesh.new()
        bmesh.ops.create_cone(bm_f, cap_ends=True, cap_tris=False, segments=8, radius1=0.009, radius2=0.002, depth=0.036, matrix=Matrix.Translation((sx * 0.025, 0.91, 0.855)) @ Matrix.Rotation(math.pi, 4, "X"))
        me_f = bpy.data.meshes.new(f"UFang{sx}_M")
        bm_f.to_mesh(me_f)
        bm_f.free()
        ob_f = bpy.data.objects.new(f"UFang{sx}", me_f)
        bpy.context.collection.objects.link(ob_f)
        ob_f.data.materials.append(claw_mat)
        ensure_uvs(ob_f)
        head_bits.append(ob_f)

    head_geo = join_meshes(head_bits, "Head_Geo")
    parent_clean(head_geo, head_p)

    # 4. Jaw_Geo (lower mandible + bottom fangs)
    jaw_m = _loft_segments(
        "JawRaw",
        [
            ((0.0, 0.68, 0.855), 0.052, 0.024, 0.0),
            ((0.0, 0.81, 0.848), 0.042, 0.020, 0.0),
            ((0.0, 0.93, 0.845), 0.028, 0.016, 0.0),
        ],
        [hide_mat],
    )
    jaw_bits = [jaw_m]
    for sx in (-1.0, 1.0):
        bm_f = bmesh.new()
        bmesh.ops.create_cone(bm_f, cap_ends=True, cap_tris=False, segments=8, radius1=0.007, radius2=0.0015, depth=0.028, matrix=Matrix.Translation((sx * 0.022, 0.90, 0.868)))
        me_f = bpy.data.meshes.new(f"LFang{sx}_M")
        bm_f.to_mesh(me_f)
        bm_f.free()
        ob_f = bpy.data.objects.new(f"LFang{sx}", me_f)
        bpy.context.collection.objects.link(ob_f)
        ob_f.data.materials.append(claw_mat)
        ensure_uvs(ob_f)
        jaw_bits.append(ob_f)
    jaw_geo = join_meshes(jaw_bits, "Jaw_Geo")
    parent_clean(jaw_geo, jaw_p)

    # 5. Tail + TailTip
    tail_geo = _loft_segments(
        "Tail_Geo",
        [
            ((0.0, -0.55, 0.76), 0.036, 0.036, 0.0),
            ((0.0, -0.78, 0.72), 0.026, 0.026, 0.0),
        ],
        [hide_mat],
    )
    parent_clean(tail_geo, tail_p)

    tail_tip_geo = _loft_segments(
        "TailTip_Geo",
        [
            ((0.0, -0.78, 0.72), 0.024, 0.024, 0.0),
            ((0.0, -1.04, 0.65), 0.014, 0.014, 0.0),
            ((0.0, -1.16, 0.60), 0.004, 0.004, 0.0),
        ],
        [hide_mat],
    )
    parent_clean(tail_tip_geo, tail_tip_p)

    # 6. Forelegs & Hindlegs (muscled canine thighs, hocks, clawed paws, overlapped across joints)
    def _build_limb(name, p_node, p0, r0, p1, r1, add_claws=False):
        v0, v1 = Vector(p0), Vector(p1)
        d = (v1 - v0).normalized()
        v0_ext = v0 - d * 0.048
        v1_ext = v1 + d * (0.012 if add_claws else 0.048)
        mid = (v0 + v1) * 0.5
        seg = _loft_segments(
            name + "_Raw",
            [
                (v0_ext, r0 * 0.92, r0 * 0.92, 75.0),
                (v0, r0, r0, 75.0),
                (mid, (r0 + r1) * 0.54, (r0 + r1) * 0.54, 75.0),
                (v1, r1, r1, 75.0),
                (v1_ext, r1 * 0.90, r1 * 0.90, 75.0),
            ],
            [hide_mat],
        )
        parts = [seg]
        if add_claws:
            for ci in (-0.022, 0.0, 0.022):
                bm_c = bmesh.new()
                bmesh.ops.create_cone(bm_c, cap_ends=True, cap_tris=False, segments=8, radius1=0.008, radius2=0.001, depth=0.045)
                for v in bm_c.verts:
                    v.co = (Matrix.Translation((v1.x + ci, v1.y + 0.04, 0.015)) @ Matrix.Rotation(math.radians(-78.0), 4, "X")) @ v.co
                cme = bpy.data.meshes.new(f"{name}_Claw{ci}_M")
                bm_c.to_mesh(cme)
                bm_c.free()
                cob = bpy.data.objects.new(f"{name}_Claw{ci}", cme)
                bpy.context.collection.objects.link(cob)
                cob.data.materials.append(claw_mat)
                ensure_uvs(cob)
                parts.append(cob)
        merged = join_meshes(parts, name)
        parent_clean(merged, p_node)

    _build_limb("FrontUpperMeshL", fu_l, (-0.15, 0.30, 0.68), 0.088, (-0.16, 0.33, 0.38), 0.048)
    _build_limb("FrontLowerMeshL", fl_l, (-0.16, 0.33, 0.38), 0.048, (-0.15, 0.36, 0.09), 0.036)
    _build_limb("FrontPawMeshL", fp_l, (-0.15, 0.36, 0.09), 0.036, (-0.15, 0.44, 0.025), 0.040, add_claws=True)

    _build_limb("FrontUpperMeshR", fu_r, (0.15, 0.30, 0.68), 0.088, (0.16, 0.33, 0.38), 0.048)
    _build_limb("FrontLowerMeshR", fl_r, (0.16, 0.33, 0.38), 0.048, (0.15, 0.36, 0.09), 0.036)
    _build_limb("FrontPawMeshR", fp_r, (0.15, 0.36, 0.09), 0.036, (0.15, 0.44, 0.025), 0.040, add_claws=True)

    _build_limb("HindUpperMeshL", hu_l, (-0.16, -0.42, 0.66), 0.105, (-0.17, -0.30, 0.38), 0.056)
    _build_limb("HindLowerMeshL", hl_l, (-0.17, -0.30, 0.38), 0.052, (-0.16, -0.44, 0.10), 0.036)
    _build_limb("HindPawMeshL", hp_l, (-0.16, -0.44, 0.10), 0.036, (-0.16, -0.35, 0.025), 0.040, add_claws=True)

    _build_limb("HindUpperMeshR", hu_r, (0.16, -0.42, 0.66), 0.105, (0.17, -0.30, 0.38), 0.056)
    _build_limb("HindLowerMeshR", hl_r, (0.17, -0.30, 0.38), 0.052, (0.16, -0.44, 0.10), 0.036)
    _build_limb("HindPawMeshR", hp_r, (0.16, -0.44, 0.10), 0.036, (0.16, -0.35, 0.025), 0.040, add_claws=True)

    export_glb(root, "enemy_hound.glb")


# ---------------------------------------------------------------------------
# Verification Sheet
# ---------------------------------------------------------------------------
def render_sheet():
    print("\n=== RENDERING BOSSES & HOUND VERIFICATION SHEET ===")
    clear_scene()
    entries = [
        ("boss_gun_zombie.glb", -3.8),
        ("boss_gorilla.glb", -2.2),
        ("boss_necromancer.glb", -0.7),
        ("boss_juggernaut.glb", 0.9),
        ("boss_phantom.glb", 2.4),
        ("enemy_hound.glb", 3.9),
    ]
    for fn, cx in entries:
        before = set(bpy.data.objects)
        bpy.ops.import_scene.gltf(filepath=os.path.join(OUT_DIR, fn))
        for o in [ob for ob in bpy.data.objects if ob not in before]:
            if o.parent is None:
                o.location = (cx, 0.0, 0.0)
                o.rotation_mode = "XYZ"
                o.rotation_euler = (0.0, 0.0, math.radians(-165.0))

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
    cam.location = (0.0, -7.8, 1.35)
    cam.rotation_euler = (Vector((0.0, 0.0, 1.05)) - cam.location).to_track_quat("-Z", "Y").to_euler()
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
        bg.inputs[0].default_value = (0.16, 0.18, 0.21, 1.0)
        bg.inputs[1].default_value = 1.4

    scene.render.resolution_x = 1800
    scene.render.resolution_y = 820
    scene.render.filepath = SHEET_OUT
    bpy.ops.render.render(write_still=True)
    print(f"RENDERED: {SHEET_OUT}")


if __name__ == "__main__":
    build_boss_gun_zombie()
    build_boss_gorilla()
    build_boss_necromancer()
    build_boss_juggernaut()
    build_boss_phantom()
    build_enemy_hound()
    render_sheet()

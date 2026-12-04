"""Build a distinct, original viewmodel GLB for every weapon that used to share
another weapon's mesh (plus rebuilt sniper / revolver / launchers).

    D:\\blender.exe -b --factory-startup -P tools/build_weapon_models.py -- [id,id,...]

For each weapon the script:
  1. imports the base class viewmodel (vm_rifle / vm_smg / ...) only to reuse
     its posed arms and animation pivots (ArmL, ArmR, MagPivot, BoltPivot, ...),
  2. deletes the base gun meshes and builds a new gun with ``weapon_kit``
     around the same hand positions,
  3. joins parts per pivot group (body / mag / bolt / slide / pump / cover /
     cylinder / hammer / coil), keeps iron-sight parts as separately named
     meshes (FrontPost, RearSight, ...) so optics can hide them,
  4. adds spec empties read by ``WeaponRigBuilder``:
     Spec_Muzzle (bore exit), Spec_Rail (top of optic rail), Spec_Iron (iron
     sight line-of-sight point), optional Spec_Scope (scope eye-line centre),
  5. exports ``assets/models/weapons/vm_<id>.glb`` and writes
     ``assets/models/weapons/weapon_specs.json``
     (exported as ``vm_<id>.gltf`` + ``.bin``; textures shared in ``weapons/textures/``) (muzzle, tris, base).

Materials are ``WPN_<role>`` slots with no textures (see weapon_kit.py).
"""

import json
import math
import os
import sys

import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import weapon_kit as K  # noqa: E402
import weapon_designs as D  # noqa: E402

REPO = os.path.abspath(os.path.join(HERE, ".."))
OUT_DIR = os.path.join(REPO, "assets", "models", "weapons")
BASE_DIR = os.path.join(REPO, "assets", "models")

GROUP_PIVOT = {
    "mag": "MagPivot", "bolt": "BoltPivot", "slide": "SlidePivot", "pump": "PumpPivot",
    "cover": "CoverPivot", "cyl": "CylinderPivot", "hammer": "HammerPivot", "coil": "CoilPivot",
}
# Rear limit for stocks in viewmodel space: longer stocks swing past the camera
# during the reload pose, so the part behind STOCK_Y0 is compressed to fit.
STOCK_Y0 = -0.14
STOCK_LIMIT = {"sniper": -0.36, "lmg": -0.35}
IRON_NAMES = {"FrontPost", "FrontSight", "RearSight", "RearSight.001", "RearEar", "RearEar.001", "Bead"}
# Default casing-ejection point per base viewmodel (Blender coords), used when a
# design does not return an explicit "eject".  Godot reads it from Spec_Eject.
EJECT_DEFAULT = {
    "rifle": (0.034, 0.055, 0.042), "smg": (0.032, 0.050, 0.042), "pistol": (0.026, 0.075, 0.052),
    "shotgun": (0.034, 0.045, 0.038), "sniper": (0.034, 0.020, 0.050), "lmg": (0.034, 0.040, 0.040),
    "revolver": (0.020, 0.030, 0.050),
}


def clear():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    K._CUTTERS.clear()


def import_base(base):
    bpy.ops.import_scene.gltf(filepath=os.path.join(BASE_DIR, "vm_%s.glb" % base))
    root = None
    for o in list(bpy.context.scene.objects):
        if o.type == "MESH" and not o.name.startswith("GhostArm"):
            bpy.data.objects.remove(o, do_unlink=True)
    for o in bpy.context.scene.objects:
        if o.parent is None and o.type == "EMPTY":
            root = o
    for o in list(bpy.context.scene.objects):
        if o.type == "EMPTY" and o.name.startswith("Spec_"):
            bpy.data.objects.remove(o, do_unlink=True)
    return root


def bake(ob):
    """Apply all modifiers -> plain mesh object (returns new mesh data)."""
    dg = bpy.context.evaluated_depsgraph_get()
    me = bpy.data.meshes.new_from_object(ob.evaluated_get(dg), preserve_all_data_layers=True, depsgraph=dg)
    me.transform(ob.matrix_world)
    return me


def join_group(name, objs):
    import bmesh
    bm = bmesh.new()
    mats = []
    for ob in objs:
        me = bake(ob)
        remap = {}
        for i, m in enumerate(me.materials):
            if m is None:
                m = me.materials[0] if me.materials[0] is not None else K.role_mat("primary")
            if m.name not in [x.name for x in mats]:
                mats.append(m)
            remap[i] = [x.name for x in mats].index(m.name)
        for p in me.polygons:
            p.material_index = remap.get(p.material_index, 0)
        bm.from_mesh(me)
        bpy.data.meshes.remove(me)
    # n-gons (boolean leftovers) must go: the glTF exporter cannot write
    # TANGENT data for them, and Godot needs tangents for the baked normal map.
    ngons = [f for f in bm.faces if len(f.verts) > 4]
    if ngons:
        bmesh.ops.triangulate(bm, faces=ngons)
    out = bpy.data.meshes.new(name)
    bm.to_mesh(out)
    bm.free()
    for m in mats:
        out.materials.append(m)
    ob = bpy.data.objects.new(name, out)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def parent_keep(child, parent):
    mw = child.matrix_world.copy()
    child.parent = parent
    child.matrix_parent_inverse = parent.matrix_world.inverted()
    child.matrix_world = mw


def spec(name, loc, root):
    e = bpy.data.objects.new(name, None)
    bpy.context.scene.collection.objects.link(e)
    e.location = loc
    e.parent = root
    return e


def tri_count(objs):
    t = 0
    for o in objs:
        if o.type == "MESH":
            t += sum(len(p.vertices) - 2 for p in o.data.polygons)
    return t


def unwrap(objs):
    """One shared 0-1 UV atlas for every gun mesh of this weapon.

    The arm meshes are deliberately left alone (another workstream owns them).
    The atlas is what tools/bake_weapon_textures.py bakes into.
    """
    meshes = [o for o in objs if o.type == "MESH"]
    if not meshes:
        return
    bpy.ops.object.select_all(action="DESELECT")
    for o in meshes:
        o.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(66.0), island_margin=0.002, area_weight=0.0)
    bpy.ops.uv.select_all(action="SELECT")
    bpy.ops.uv.pack_islands(margin=0.0012)
    bpy.ops.object.mode_set(mode="OBJECT")
    for o in meshes:
        o.select_set(False)


def build(wid, design):
    clear()
    root = import_base(design["base"])
    bpy.context.view_layer.update()
    K.reset()
    info = design["fn"](K)
    # relocate animation pivots on request (bolt axis, cylinder axis) unless they carry the arm
    for grp, loc in info.get("pivots", {}).items():
        piv = bpy.data.objects.get(GROUP_PIVOT.get(grp, ""))
        if piv is not None and not piv.children:
            piv.location = loc
    bpy.context.view_layer.update()
    groups = {}
    irons = []
    for ob, grp in K.parts():
        if ob.name.split(".")[0] in IRON_NAMES or ob.name in IRON_NAMES:
            irons.append(ob)
        else:
            groups.setdefault(grp, []).append(ob)
    made = []
    limit = STOCK_LIMIT.get(design["base"], -0.33)
    all_min = min(min((o.matrix_world @ __import__("mathutils").Vector(c)).y for c in o.bound_box) for o, _g in K.parts())
    squash = (limit - STOCK_Y0) / (all_min - STOCK_Y0) if all_min < limit else 1.0
    for grp, objs in groups.items():
        nm = {"body": "Body", "mag": "Mag", "bolt": "Bolt", "slide": "Slide", "pump": "PumpForend",
              "cover": "FeedCover", "cyl": "Cylinder", "hammer": "Hammer", "coil": "Coil"}.get(grp, grp.title())
        ob = join_group(nm, objs)
        if squash < 1.0:
            for v in ob.data.vertices:
                if v.co.y < STOCK_Y0:
                    v.co.y = STOCK_Y0 + (v.co.y - STOCK_Y0) * squash
        piv = bpy.data.objects.get(GROUP_PIVOT.get(grp, "")) if grp in GROUP_PIVOT else None
        if piv is None and grp in GROUP_PIVOT:
            piv = spec(GROUP_PIVOT[grp], info.get("pivots", {}).get(grp, (0, 0, 0)), root)
        parent_keep(ob, piv if piv is not None else root)
        made.append(ob)
    for ob in irons:
        nm = ob.name.split(".")[0] if ob.name not in IRON_NAMES else ob.name
        j = join_group(nm + "_tmp", [ob])
        j.name = nm
        j.data.name = nm
        parent_keep(j, root)
        made.append(j)
    for ob, _g in K.parts():
        bpy.data.objects.remove(ob, do_unlink=True)
    for c in K._CUTTERS:
        bpy.data.objects.remove(c, do_unlink=True)
    spec("Spec_Muzzle", info["muzzle"], root)
    spec("Spec_Rail", info["rail"], root)
    spec("Spec_Iron", info["iron"], root)
    eject = info.get("eject", EJECT_DEFAULT.get(design["base"], (0.035, 0.06, 0.045)))
    spec("Spec_Eject", eject, root)
    if "scope" in info:
        spec("Spec_Scope", info["scope"], root)
    unwrap(made)
    # select whole hierarchy and export
    bpy.ops.object.select_all(action="DESELECT")
    for o in bpy.context.scene.objects:
        o.select_set(True)
    os.makedirs(OUT_DIR, exist_ok=True)
    # glTF + .bin with textures in one shared folder: every native model points
    # at the same arm/glove images, so Godot imports (and keeps in VRAM) one set.
    out = os.path.join(OUT_DIR, "vm_%s.gltf" % wid)
    bpy.ops.export_scene.gltf(filepath=out, export_format="GLTF_SEPARATE", export_texture_dir="textures", use_selection=True,
                              export_apply=True, export_yup=True, export_normals=True,
                              export_texcoords=True, export_tangents=True, export_materials="EXPORT",
                              export_extras=False, export_cameras=False, export_lights=False,
                              export_animations=False, export_image_format="AUTO")
    gun_tris = tri_count(made)
    stock_y = min(min((o.matrix_world @ Vector(c)).y for c in o.bound_box) for o in made if o.type == "MESH")
    print("BUILT %s base=%s tris=%d muzzle=%s" % (wid, design["base"], gun_tris, tuple(round(v, 3) for v in info["muzzle"])))
    return {"base": design["base"], "tris": gun_tris, "muzzle": [round(v, 4) for v in info["muzzle"]],
            "rail": [round(v, 4) for v in info["rail"]], "iron": [round(v, 4) for v in info["iron"]],
            "eject": [round(v, 4) for v in eject],
            "scope": [round(v, 4) for v in info["scope"]] if "scope" in info else None,
            "stock_y": round(stock_y, 4)}


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    only = set(argv[0].split(",")) if argv and argv[0] else set()
    spec_path = os.path.join(OUT_DIR, "weapon_specs.json")
    specs = {}
    if os.path.exists(spec_path):
        with open(spec_path, "r", encoding="utf-8") as f:
            specs = json.load(f)
    for wid, design in D.DESIGNS.items():
        if only and wid not in only:
            continue
        try:
            specs[wid] = build(wid, design)
        except Exception as e:  # keep going, report
            import traceback
            traceback.print_exc()
            print("FAILED %s: %s" % (wid, e))
    os.makedirs(OUT_DIR, exist_ok=True)
    with open(spec_path, "w", encoding="utf-8") as f:
        json.dump(specs, f, indent=1, sort_keys=True)


main()

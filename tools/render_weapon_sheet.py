"""Render side + 3/4 previews of built weapon GLBs into one contact sheet.

    D:\\blender.exe -b --factory-startup -P tools/render_weapon_sheet.py -- <out.png> id,id,... [--arms] [--baked] [--cw=400] [--ch=240]

``--baked`` applies the per-weapon maps written by tools/bake_weapon_textures.py
instead of the flat WPN_<role> placeholder colours.
"""

import math
import os
import sys

import bpy
from mathutils import Vector

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
argv = sys.argv[sys.argv.index("--") + 1:]
# Blender resolves relative render paths against its own cwd (the drive root
# after read_factory_settings), not the shell's, so always go absolute here.
OUT = os.path.abspath(argv[0])
os.makedirs(os.path.dirname(OUT), exist_ok=True)
IDS = argv[1].split(",")
ARMS = "--arms" in argv
BAKED = "--baked" in argv
CW = int(next((a.split("=")[1] for a in argv if a.startswith("--cw=")), 400))
CH = int(next((a.split("=")[1] for a in argv if a.startswith("--ch=")), 240))
TEX_DIR = os.path.join(REPO, "assets", "models", "weapons", "textures")
# sRGB tints the runtime multiplies over the neutral primary / accent bake
TINT = {"primary": (0.22, 0.23, 0.25), "accent": (0.16, 0.17, 0.19)}


def _lin(c):
    return tuple(((x / 12.92) if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4) for x in c)


def apply_baked(wid):
    """Rebuild every WPN_<role> material from the baked albedo/normal/ORM maps."""
    paths = {}
    for key in ("albedo", "normal", "orm"):
        p = os.path.join(TEX_DIR, "%s_%s.jpg" % (wid, key))
        if not os.path.exists(p):
            return False
        img = bpy.data.images.load(p)
        img.colorspace_settings.name = "sRGB" if key == "albedo" else "Non-Color"
        paths[key] = img
    for mat in bpy.data.materials:
        if not mat.name.startswith("WPN_"):
            continue
        role = mat.name[4:]
        mat.use_nodes = True
        nt = mat.node_tree
        nt.nodes.clear()
        out = nt.nodes.new("ShaderNodeOutputMaterial")
        bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
        nt.links.new(bsdf.outputs[0], out.inputs[0])
        alb = nt.nodes.new("ShaderNodeTexImage")
        alb.image = paths["albedo"]
        if role in TINT:
            mix = nt.nodes.new("ShaderNodeMixRGB")
            mix.blend_type = "MULTIPLY"
            mix.inputs[0].default_value = 1.0
            mix.inputs[2].default_value = _lin(TINT[role]) + (1.0,)
            nt.links.new(alb.outputs[0], mix.inputs[1])
            nt.links.new(mix.outputs[0], bsdf.inputs["Base Color"])
        else:
            nt.links.new(alb.outputs[0], bsdf.inputs["Base Color"])
        orm = nt.nodes.new("ShaderNodeTexImage")
        orm.image = paths["orm"]
        sep = nt.nodes.new("ShaderNodeSeparateColor")
        nt.links.new(orm.outputs[0], sep.inputs[0])
        nt.links.new(sep.outputs[1], bsdf.inputs["Roughness"])
        nt.links.new(sep.outputs[2], bsdf.inputs["Metallic"])
        nrm = nt.nodes.new("ShaderNodeTexImage")
        nrm.image = paths["normal"]
        nm = nt.nodes.new("ShaderNodeNormalMap")
        nt.links.new(nrm.outputs[0], nm.inputs["Color"])
        nt.links.new(nm.outputs[0], bsdf.inputs["Normal"])
    return True


tiles = []
for wid in IDS:
    path = os.path.join(REPO, "assets", "models", "weapons", "vm_%s.gltf" % wid)
    if not os.path.exists(path):
        path = os.path.join(REPO, "assets", "models", "vm_%s.glb" % wid)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=path)
    sc = bpy.context.scene
    if BAKED and not apply_baked(wid):
        print("NO BAKED MAPS for", wid)
    for o in list(sc.objects):
        if o.type == "MESH" and o.name.startswith("GhostArm") and not ARMS:
            bpy.data.objects.remove(o, do_unlink=True)
    pts = []
    for o in sc.objects:
        if o.type == "MESH":
            pts += [o.matrix_world @ Vector(c) for c in o.bound_box]
    mn = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    mx = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    c = (mn + mx) * 0.5
    span = max(mx.y - mn.y, (mx.z - mn.z) * 1.7)
    sc.render.engine = "BLENDER_EEVEE"
    sc.render.resolution_x, sc.render.resolution_y = CW, CH
    w = bpy.data.worlds.new("w")
    w.use_nodes = True
    w.node_tree.nodes["Background"].inputs[0].default_value = (0.32, 0.34, 0.37, 1)
    w.node_tree.nodes["Background"].inputs[1].default_value = 0.8
    sc.world = w
    for rot, e in (((math.radians(50), 0, math.radians(30)), 3.0), ((math.radians(120), 0, math.radians(-140)), 1.2)):
        ld = bpy.data.lights.new("sun", "SUN")
        ld.energy = e
        lo = bpy.data.objects.new("sun", ld)
        lo.rotation_euler = rot
        sc.collection.objects.link(lo)
    cam_d = bpy.data.cameras.new("cam")
    cam_d.type = "ORTHO"
    cam_d.ortho_scale = span * 1.08
    cam = bpy.data.objects.new("cam", cam_d)
    sc.collection.objects.link(cam)
    sc.camera = cam
    for view in ("side", "q"):
        if view == "side":
            cam.location = c + Vector((1.5, 0, 0))
            cam.rotation_euler = (math.radians(90), 0, math.radians(90))
        else:
            d = Vector((1.0, 0.7, 0.55)).normalized() * 1.5
            cam.location = c + d
            cam.rotation_euler = (d * -1).to_track_quat("-Z", "Y").to_euler()
        f = os.path.join(os.path.dirname(OUT), "_tile_%s_%s.png" % (wid, view))
        sc.render.filepath = f
        bpy.ops.render.render(write_still=True)
        tiles.append(f)

cols = 2
rows = len(IDS)
sheet = bpy.data.images.new("sheet", CW * cols, CH * rows)
import numpy as np
buf = np.zeros((CH * rows, CW * cols, 4), dtype=np.float32)
for i, f in enumerate(tiles):
    im = bpy.data.images.load(f)
    a = np.array(im.pixels[:], dtype=np.float32).reshape(CH, CW, 4)
    r, cidx = i // cols, i % cols
    y0 = (rows - 1 - r) * CH
    buf[y0:y0 + CH, cidx * CW:(cidx + 1) * CW] = a
    os.remove(f)
sheet.pixels = buf.ravel()
sheet.filepath_raw = OUT
sheet.file_format = "PNG"
sheet.save()
print("SHEET", OUT)

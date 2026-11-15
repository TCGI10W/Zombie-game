"""Render side + 3/4 previews of built weapon GLBs into one contact sheet.

    D:\\blender.exe -b --factory-startup -P tools/render_weapon_sheet.py -- <out.png> id,id,... [--arms]
"""

import math
import os
import sys

import bpy
from mathutils import Vector

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
argv = sys.argv[sys.argv.index("--") + 1:]
OUT = argv[0]
IDS = argv[1].split(",")
ARMS = "--arms" in argv
CW, CH = 400, 240

tiles = []
for wid in IDS:
    path = os.path.join(REPO, "assets", "models", "weapons", "vm_%s.gltf" % wid)
    if not os.path.exists(path):
        path = os.path.join(REPO, "assets", "models", "vm_%s.glb" % wid)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=path)
    sc = bpy.context.scene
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

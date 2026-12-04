"""Diagnose which weapon_kit part loses its geometry (read-only, no export)."""
import os
import sys

import bpy

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import weapon_kit as K  # noqa: E402
import weapon_designs as D  # noqa: E402

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
wid = argv[0]

bpy.ops.wm.read_factory_settings(use_empty=True)
K.reset()
design = D.DESIGNS[wid]
info = design["fn"](K)
bpy.context.view_layer.update()
dg = bpy.context.evaluated_depsgraph_get()
print("PARTS for", wid)
for ob, grp in K.parts():
    me = bpy.data.meshes.new_from_object(ob.evaluated_get(dg), preserve_all_data_layers=True, depsgraph=dg)
    n = len(me.polygons)
    bb = [ob.matrix_world @ __import__("mathutils").Vector(c) for c in ob.bound_box]
    y0 = min(v.y for v in bb)
    y1 = max(v.y for v in bb)
    flag = "  <== EMPTY" if n == 0 else ""
    print("  %-16s grp=%-6s polys=%-6d y=[%.3f, %.3f] mods=%s%s" % (
        ob.name, grp, n, y0, y1, [m.type for m in ob.modifiers], flag))
    bpy.data.meshes.remove(me)

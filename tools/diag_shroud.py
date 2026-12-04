"""Find a robust fix for the chamfer+bevel+boolean collapse."""
import os
import sys

import bpy

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import weapon_kit as K  # noqa: E402

PTS = [(0.16, 0.012), (0.27, 0.016), (0.27, 0.052), (0.16, 0.056)]
WIDTH = 0.036


def report(tag, ob):
    bpy.context.view_layer.update()
    dg = bpy.context.evaluated_depsgraph_get()
    me = bpy.data.meshes.new_from_object(ob.evaluated_get(dg), preserve_all_data_layers=True, depsgraph=dg)
    ys = [v.co.y for v in me.vertices]
    ok = "OK " if (len(me.polygons) > 20 and min(ys) < 0.17 and max(ys) > 0.26) else "BAD"
    print("RESULT %-4s %-40s polys=%-5d y=[%.3f, %.3f]" % (ok, tag, len(me.polygons), min(ys), max(ys)))
    bpy.data.meshes.remove(me)


def build(bevel=0.004, seg=3, chamfer=0.007, cb=0.006, solver=None, clamp=None, bake_first=False):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    K.reset()
    ob = K.prof("Shroud", PTS, WIDTH, "accent", bevel=bevel, seg=seg, chamfer=chamfer, chamfer_bot=cb)
    if bake_first:
        bpy.context.view_layer.update()
        dg = bpy.context.evaluated_depsgraph_get()
        me = bpy.data.meshes.new_from_object(ob.evaluated_get(dg), preserve_all_data_layers=True, depsgraph=dg)
        old = ob.data
        ob.modifiers.clear()
        ob.data = me
        bpy.data.meshes.remove(old)
    K.slots(ob, 0.17, 0.26, 0.034, 3, (0.05, 0.018, 0.008))
    if solver:
        for m in ob.modifiers:
            if m.type == "BOOLEAN":
                m.solver = solver
    if clamp is not None:
        for m in ob.modifiers:
            if m.type == "BEVEL":
                m.use_clamp_overlap = clamp
    return ob


report("bevel=0.004 (shipped)", build())
report("bevel=0.0015 (kit default)", build(bevel=0.0015))
report("bevel=0.003", build(bevel=0.003))
report("bevel=0.004 solver=FLOAT", build(solver="FLOAT"))
report("bevel=0.004 solver=MANIFOLD", build(solver="MANIFOLD"))
report("bevel=0.004 clamp=False", build(clamp=False))
report("bevel=0.004 baked-first", build(bake_first=True))
report("bevel=0.004 seg=1", build(seg=1))
report("bevel=0.004 seg=2", build(seg=2))

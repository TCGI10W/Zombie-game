"""Scan every weapon design for parts whose modifiers destroy their geometry.

A boolean that cuts slots or ports never shrinks a part's outer bounding box,
so a part whose evaluated box is much smaller than its raw box has been
collapsed by a failed boolean chain.
"""
import os
import sys

import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import weapon_kit as K  # noqa: E402
import weapon_designs as D  # noqa: E402

# make sure every design module is imported
for mod in ("wd_rifles", "wd_compact", "wd_heavy"):
    try:
        __import__(mod)
    except Exception as e:  # pragma: no cover
        print("IMPORT FAIL", mod, e)


def extent(vals):
    return max(vals) - min(vals)


bad = 0
for wid in sorted(D.DESIGNS):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    K.reset()
    try:
        D.DESIGNS[wid]["fn"](K)
    except Exception as e:
        print("BUILD FAIL %s: %s" % (wid, e))
        continue
    bpy.context.view_layer.update()
    dg = bpy.context.evaluated_depsgraph_get()
    for ob, grp in K.parts():
        raw = ob.data
        rys = [v.co.y for v in raw.vertices]
        rzs = [v.co.z for v in raw.vertices]
        rxs = [v.co.x for v in raw.vertices]
        if not rys:
            continue
        me = bpy.data.meshes.new_from_object(ob.evaluated_get(dg), preserve_all_data_layers=True, depsgraph=dg)
        if len(me.polygons) == 0:
            print("EMPTY  %-18s %-18s raw y=[%.3f, %.3f]" % (wid, ob.name, min(rys), max(rys)))
            bad += 1
            bpy.data.meshes.remove(me)
            continue
        eys = [v.co.y for v in me.vertices]
        ezs = [v.co.z for v in me.vertices]
        exs = [v.co.x for v in me.vertices]
        bpy.data.meshes.remove(me)
        ry, rz, rx = extent(rys), extent(rzs), extent(rxs)
        ey, ez, ex = extent(eys), extent(ezs), extent(exs)
        shrink = max(
            (ry - ey) / ry if ry > 1e-4 else 0.0,
            (rz - ez) / rz if rz > 1e-4 else 0.0,
            (rx - ex) / rx if rx > 1e-4 else 0.0,
        )
        if shrink > 0.25:
            print("SHRUNK %-18s %-18s grp=%-6s raw y=[%.3f,%.3f] z=[%.3f,%.3f] -> eval y=[%.3f,%.3f] z=[%.3f,%.3f] (%.0f%%) mods=%s" % (
                wid, ob.name, grp, min(rys), max(rys), min(rzs), max(rzs),
                min(eys), max(eys), min(ezs), max(ezs), shrink * 100.0,
                [m.type for m in ob.modifiers]))
            bad += 1
print("SUSPECT PARTS:", bad)

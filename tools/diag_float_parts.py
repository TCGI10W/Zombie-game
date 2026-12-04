"""Find weapon parts that float: an AABB that touches no other part of the gun.

Catches the class of bug the collapse scan cannot see -- a part that was built
fine but placed in mid-air (the mp7 foregrip, for example).
"""
import os
import sys

import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import weapon_kit as K  # noqa: E402
import weapon_designs as D  # noqa: E402

for mod in ("wd_rifles", "wd_compact", "wd_heavy"):
    try:
        __import__(mod)
    except Exception as e:
        print("IMPORT FAIL", mod, e)

TOL = 0.004  # 4 mm of slack: a part resting on a surface still counts as attached
total = 0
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
    boxes = []
    for ob, grp in K.parts():
        me = bpy.data.meshes.new_from_object(ob.evaluated_get(dg), preserve_all_data_layers=True, depsgraph=dg)
        if not me.vertices:
            bpy.data.meshes.remove(me)
            continue
        cs = [ob.matrix_world @ v.co for v in me.vertices]
        bpy.data.meshes.remove(me)
        lo = Vector((min(c.x for c in cs), min(c.y for c in cs), min(c.z for c in cs)))
        hi = Vector((max(c.x for c in cs), max(c.y for c in cs), max(c.z for c in cs)))
        boxes.append((ob.name, grp, lo, hi))

    # A part can be "attached" to its own clamp/ribs and still hang in mid-air,
    # so group mutually touching parts and flag every group that is not the gun.
    n = len(boxes)
    parent = list(range(n))

    def find(a):
        while parent[a] != a:
            parent[a] = parent[parent[a]]
            a = parent[a]
        return a

    for i in range(n):
        _, _, lo, hi = boxes[i]
        for j in range(i + 1, n):
            _, _, lo2, hi2 = boxes[j]
            if (lo.x - TOL <= hi2.x and hi.x + TOL >= lo2.x and
                    lo.y - TOL <= hi2.y and hi.y + TOL >= lo2.y and
                    lo.z - TOL <= hi2.z and hi.z + TOL >= lo2.z):
                ra, rb = find(i), find(j)
                if ra != rb:
                    parent[ra] = rb
    comps = {}
    for i in range(n):
        comps.setdefault(find(i), []).append(i)
    biggest = max(comps.values(), key=len)
    for root, idxs in comps.items():
        if idxs is biggest:
            continue
        names = [boxes[i][0] for i in idxs]
        lo = Vector((min(boxes[i][2].x for i in idxs), min(boxes[i][2].y for i in idxs), min(boxes[i][2].z for i in idxs)))
        hi = Vector((max(boxes[i][3].x for i in idxs), max(boxes[i][3].y for i in idxs), max(boxes[i][3].z for i in idxs)))
        print("FLOAT %-18s %-46s y=[%.3f,%.3f] z=[%.3f,%.3f] x=[%.3f,%.3f]" % (
            wid, ",".join(names)[:46], lo.y, hi.y, lo.z, hi.z, lo.x, hi.x))
        total += 1
print("FLOATING GROUPS:", total)

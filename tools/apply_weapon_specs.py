"""Point weapon_catalog.gd at the native models and their measured muzzles.

    python tools/apply_weapon_specs.py
"""
import json
import os
import re

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
CAT = os.path.join(REPO, "scripts", "weapons", "weapon_catalog.gd")
specs = json.load(open(os.path.join(REPO, "assets", "models", "weapons", "weapon_specs.json"), encoding="utf-8"))
src = open(CAT, encoding="utf-8").read()
for wid, sp in sorted(specs.items()):
    m = re.search(r'\n\t"%s": \{\n(.*?)\n\t\},' % re.escape(wid), src, re.S)
    if not m:
        print("MISSING", wid)
        continue
    block = m.group(1)
    nb = re.sub(r'"model": "[^"]+"', '"model": "res://assets/models/weapons/vm_%s.gltf"' % wid, block)
    mz = sp["muzzle"]
    nb = re.sub(r'"muzzle": Vector2\([^)]*\)', '"muzzle": Vector2(%.3f, %.3f)' % (mz[2], mz[1]), nb)
    # ADS eye over the stock comb (~17 cm ahead of the butt) instead of at the butt,
    # so the stock no longer fills the lower half of the screen when aiming.
    if "stock_y" in sp and not re.search(r'"class": "pistol"', nb):
        eye = max(-0.30, min(-0.14, sp["stock_y"] + 0.17))
        nb = re.sub(r'("ads_pos": Vector3\([^,]+, [^,]+, )[^)]+\)', lambda mm: mm.group(1) + "%.2f)" % eye, nb)
    src = src[:m.start(1)] + nb + src[m.end(1):]
open(CAT, "w", encoding="utf-8", newline="\n").write(src)
print("applied", len(specs))

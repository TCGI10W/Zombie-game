"""Godot import settings for the baked per-weapon PBR maps written by
tools/bake_weapon_textures.py (assets/models/weapons/textures/<id>_*.jpg).

Those materials are built at runtime, so Godot's "used in 3D" detection never
kicks in and the maps would otherwise import uncompressed with no mipmaps.
Run it after the textures have been imported once, then re-import:

    python tools/tune_weapon_texture_imports.py
    godot --headless --path . --import
"""

import glob
import os
import re

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TEX_DIR = os.path.join(ROOT, "assets", "models", "weapons", "textures")


def wanted(stem):
    normal = stem.endswith("_normal")
    orm = stem.endswith("_orm")
    return {
        "compress/mode": "2",
        "compress/high_quality": "false" if orm else "true",
        "compress/normal_map": "1" if normal else "2",
        "compress/channel_pack": "0",
        "mipmaps/generate": "true",
    }


def main():
    changed = 0
    for path in sorted(glob.glob(os.path.join(TEX_DIR, "*.jpg.import"))):
        stem = os.path.basename(path)[: -len(".jpg.import")]
        text = open(path, encoding="utf-8").read()
        new = text
        for key, val in wanted(stem).items():
            pat = re.compile(r"^%s=.*$" % re.escape(key), re.M)
            if pat.search(new):
                new = pat.sub("%s=%s" % (key, val), new)
            else:
                new = new.replace("[params]\n", "[params]\n\n%s=%s\n" % (key, val), 1)
        if new == text:
            continue
        open(path, "w", encoding="utf-8", newline="\n").write(new)
        changed += 1
        m = re.search(r'path(?:\.\w+)?="res://\.godot/imported/([^"]+?-[0-9a-f]{32})', text)
        if m:
            md5 = os.path.join(ROOT, ".godot", "imported", m.group(1) + ".md5")
            if os.path.exists(md5):
                os.remove(md5)
    print("updated %d weapon texture import files" % changed)


if __name__ == "__main__":
    main()

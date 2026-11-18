"""Label the probe sheets and write docs/weapon_previews/.

    python tools/compose_weapon_previews.py <probe_out_dir>

Inputs (from tools/probe_weapon_audit.gd, probe_weapon_ingame.gd,
probe_weapon_operator.gd): sheet_studio.png, sheet_world.png,
ingame_hip.png, ingame_ads.png, ingame_reload.png, operator_guns.png and the
audit log (audit.txt) for the weapon order and triangle counts.
"""

import os
import re
import sys

from PIL import Image, ImageDraw, ImageFont

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
OUT = os.path.join(REPO, "docs", "weapon_previews")
SRC = sys.argv[1]
COLS = 8

log = open(os.path.join(SRC, "audit.txt"), encoding="utf-8", errors="ignore").read()
order = [m.group(2) for m in re.finditer(r"ORDER (\d+) (\S+)", log)]
tris = {m.group(1): (m.group(2), int(m.group(3))) for m in re.finditer(r"AUDIT (\S+) \| vm=(\S+) tris=(\d+)", log)}

try:
    FONT = ImageFont.truetype("arial.ttf", 15)
    FONT_B = ImageFont.truetype("arialbd.ttf", 26)
except OSError:
    FONT = ImageFont.load_default()
    FONT_B = FONT


def label(sheet_path, out_name, title, cell, scale=1.0):
    im = Image.open(sheet_path).convert("RGB")
    cw, ch = cell
    head = 40
    out = Image.new("RGB", (im.width, im.height + head), (18, 19, 22))
    out.paste(im, (0, head))
    d = ImageDraw.Draw(out)
    d.text((10, 6), title, fill=(235, 235, 235), font=FONT_B)
    for i, wid in enumerate(order):
        x, y = (i % COLS) * cw, head + (i // COLS) * ch
        model, t = tris.get(wid, ("?", 0))
        txt = "%s  %s  %dk" % (wid, model.replace(".glb", ""), round(t / 1000))
        d.rectangle((x, y + ch - 20, x + cw, y + ch), fill=(0, 0, 0))
        d.text((x + 5, y + ch - 19), txt, fill=(255, 210, 120), font=FONT)
        d.rectangle((x, y, x + cw - 1, y + ch - 1), outline=(45, 47, 52))
    if scale != 1.0:
        out = out.resize((int(out.width * scale), int(out.height * scale)), Image.LANCZOS)
    os.makedirs(OUT, exist_ok=True)
    out.save(os.path.join(OUT, out_name), optimize=True)
    print("wrote", out_name, out.size)


label(os.path.join(SRC, "sheet_studio.png"), "contact_sheet.png", "Dead Protocol armory - all 40 weapons (menu / gunsmith model, factory finish)", (480, 270), 0.75)
label(os.path.join(SRC, "ingame_hip.png"), "fp_hip.png", "First person - hip (real player_controller, combat range)", (320, 180))
label(os.path.join(SRC, "ingame_ads.png"), "fp_ads.png", "First person - ADS (aim action held)", (320, 180))
label(os.path.join(SRC, "ingame_reload.png"), "fp_reload.png", "First person - mid reload", (320, 180))
label(os.path.join(SRC, "sheet_world.png"), "world_third_person.png", "Third-person world model (build_world_gun)", (320, 180))
label(os.path.join(SRC, "operator_guns.png"), "operator_screen.png", "Main menu Operator screen (build_world_gun on the operator)", (320, 180))

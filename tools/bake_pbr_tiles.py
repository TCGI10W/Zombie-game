"""Bake the procedural PBR materials from the generate_*_pbr.py scripts as
seamless, tileable texture sets the game can use directly.

The other scripts bake onto preview meshes, so their PNGs are UV-island
layouts that only fit those meshes. The game instead maps textures by name
(assets/textures/<prefix>_{albedo,normal,rough,height}.png) with triplanar
projection, so each material is baked here onto a flat square of a real-world
size, then made seamless (offset cross-fade) and given a height map rebuilt
from its normal map.

Also bakes the emoji mask and LED visor as flat face decals (mask_emoji_*,
visor_emoji_*).

Run headless from the project folder (PowerShell):
  & 'D:\\blender.exe' -b --python tools/bake_pbr_tiles.py
  python tools/tune_texture_imports.py
Options after "--": --only tac_concrete,tac_asphalt  --size 1024  --samples 32
"""
import math
import os
import sys
import tempfile

import bpy
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import generate_tactical_pbr as tac  # noqa: E402
import generate_character_pbr as char  # noqa: E402
import generate_gear_pbr as gear  # noqa: E402
import generate_mask_pbr as mask  # noqa: E402

OUT_DIR = os.path.join(os.path.dirname(HERE), "assets", "textures")

# prefix: (builder, tile size in metres, orientation, z of the tile's bottom edge)
# "floor" tiles lie in XY; "wall" tiles stand in XZ so height-driven effects
# (rust run-off, ground-up dust) have a vertical axis.
TILES = {
    "tac_gunmetal": (tac.build_gunmetal, 0.25, "floor", 0.0),
    "tac_concrete": (tac.build_concrete, 2.0, "wall", 0.0),
    "tac_polymer": (tac.build_carbon_polymer, 0.2, "floor", 0.0),
    "tac_asphalt": (tac.build_asphalt, 3.0, "floor", 0.0),
    "char_skin": (char.build_skin, 0.3, "floor", 0.0),
    "char_ripstop": (char.build_shirt, 0.5, "floor", 0.0),
    "char_gloves": (char.build_gloves, 0.15, "floor", 0.0),
    "gear_cordura": (lambda: gear.build_cordura("coyote"), 0.5, "wall", 0.55),
    "gear_hardware": (gear.build_hardware, 0.1, "floor", 0.0),
}

# Face decals: baked flat in the same front projection the mask materials use,
# so texture (u, v) = position on the face. Godot builds curved shells with
# matching UVs (scripts/core/tactical_skin.gd).
# prefix: (builder(stencil_img, led_img), width, height, centre z, emission?)
DECALS = {
    "mask_emoji": (lambda st, led: mask.build_ballistic_mask(st, "offwhite"),
                   mask.STENCIL_W, mask.STENCIL_H, mask.STENCIL_Z, False),
    "visor_emoji": (lambda st, led: mask.build_balaclava(led, "amber"),
                    mask.VISOR_W * 0.96, mask.VISOR_H * 0.94, mask.VISOR_Z, True),
}

TILE_NEUTRALIZE = dict(tac.NEUTRALIZE)
TILE_NEUTRALIZE["albedo"] = ("Metallic", "Coat Weight", "Sheen Weight", "Subsurface Weight")
TILE_NEUTRALIZE["emission"] = (("Emission Strength", 1.0),)


def spawn_tile(mat, size, orient, z0):
    bpy.ops.mesh.primitive_plane_add(size=size, location=(0.0, 0.0, 0.0))
    ob = bpy.context.active_object
    ob.name = "TILE_" + mat.name
    if orient == "wall":
        ob.rotation_euler = (math.radians(90.0), 0.0, 0.0)  # faces -Y, UV V runs up Z
        bpy.ops.object.transform_apply(location=False, rotation=True, scale=False)
        for v in ob.data.vertices:
            v.co.z += size * 0.5 + z0
    ob.data.materials.append(mat)
    return ob


def spawn_decal(mat, width, height, z_center):
    """Flat card in front of the test-head origin (object Y = -0.12), so the
    mask shader's front projection maps it 1:1 onto the card's UVs."""
    bpy.ops.mesh.primitive_plane_add(size=1.0, location=(0.0, 0.0, 0.0))
    ob = bpy.context.active_object
    ob.name = "DECAL_" + mat.name
    ob.rotation_euler = (math.radians(90.0), 0.0, 0.0)
    ob.scale = (width, height, 1.0)
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    for v in ob.data.vertices:
        v.co.y = -0.12
        v.co.z += z_center
    ob.data.materials.append(mat)
    return ob


# --- numpy post-processing --------------------------------------------------
def read_png(path):
    img = bpy.data.images.load(path, check_existing=False)
    w, h = img.size
    buf = np.empty(w * h * 4, np.float32)
    img.pixels.foreach_get(buf)
    bpy.data.images.remove(img)
    return buf.reshape(h, w, 4)[..., :3]


def write_png(path, rgb):
    h, w = rgb.shape[:2]
    img = bpy.data.images.new("tmp_out", w, h, alpha=False, float_buffer=False)
    img.colorspace_settings.name = "Non-Color"  # store the values as they are
    rgba = np.ones((h, w, 4), np.float32)
    rgba[..., :3] = np.clip(rgb, 0.0, 1.0)
    img.pixels.foreach_set(rgba.ravel())
    img.filepath_raw = path
    img.file_format = "PNG"
    img.save()
    bpy.data.images.remove(img)


def make_seamless(a):
    """Cross-fade with a copy rolled by half a tile, one axis at a time: the
    original owns the centre, the rolled copy (continuous across the wrap)
    owns the borders, so opposite edges match. The weights always sum to 1."""
    h, w = a.shape[:2]
    for axis, n in ((1, w), (0, h)):
        t = np.clip((1.0 - np.abs(np.linspace(-1.0, 1.0, n))) * 1.6, 0.0, 1.0)
        t = t * t * (3.0 - 2.0 * t)  # smoothstep: short, soft transition band
        t = t[None, :, None] if axis == 1 else t[:, None, None]
        a = a * t + np.roll(a, n // 2, axis=axis) * (1.0 - t)
    return a


def renormalize(n_rgb):
    n = n_rgb * 2.0 - 1.0
    n[..., 2] = np.maximum(n[..., 2], 0.05)
    n /= np.linalg.norm(n, axis=2, keepdims=True)
    return n * 0.5 + 0.5


def height_from_normal(n_rgb):
    """Integrate an OpenGL (+Y) normal map into a periodic height field (FFT
    Poisson solve; the tile is seamless so the periodic assumption holds)."""
    n = n_rgb * 2.0 - 1.0
    nz = np.maximum(n[..., 2], 0.1)
    gx = -n[..., 0] / nz        # dh/dx, x to the right
    gy = n[..., 1] / nz         # dh/dv, v up; image rows run upward in Blender
    h, w = gx.shape
    fx = np.fft.fftfreq(w)[None, :] * 2.0 * math.pi
    fy = np.fft.fftfreq(h)[:, None] * 2.0 * math.pi
    denom = fx ** 2 + fy ** 2
    denom[0, 0] = 1.0
    hf = (-1j * fx * np.fft.fft2(gx) - 1j * fy * np.fft.fft2(gy)) / denom
    hf[0, 0] = 0.0
    hgt = np.real(np.fft.ifft2(hf))
    lo, hi = np.percentile(hgt, [0.5, 99.5])
    return np.clip((hgt - lo) / max(hi - lo, 1e-6), 0.0, 1.0)


def finish_tile(prefix, mat_name, stage_dir):
    def src(suffix):
        return os.path.join(stage_dir, "%s_%s.png" % (mat_name, suffix))
    albedo = make_seamless(read_png(src("albedo")))
    rough = make_seamless(read_png(src("roughness")))
    normal = renormalize(make_seamless(read_png(src("normal"))))
    height = height_from_normal(normal)
    out = {}
    for suffix, data in (("albedo", albedo), ("rough", rough), ("normal", normal),
                         ("height", np.repeat(height[..., None], 3, axis=2))):
        path = os.path.join(OUT_DIR, "%s_%s.png" % (prefix, suffix))
        write_png(path, data)
        out[suffix] = path
        print("Exported %s" % path)
    return out


def finish_decal(prefix, mat_name, stage_dir, emission):
    suffixes = [("albedo", "albedo"), ("roughness", "rough"), ("normal", "normal")]
    if emission:
        suffixes.append(("emission", "emission"))
    for src_suffix, dst_suffix in suffixes:
        data = read_png(os.path.join(stage_dir, "%s_%s.png" % (mat_name, src_suffix)))
        if dst_suffix == "normal":
            data = renormalize(data)
        path = os.path.join(OUT_DIR, "%s_%s.png" % (prefix, dst_suffix))
        write_png(path, data)
        print("Exported %s" % path)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    only = None
    size, samples = 1024, 32
    for i, a in enumerate(argv):
        if a == "--only":
            only = set(argv[i + 1].split(","))
        elif a == "--size":
            size = int(argv[i + 1])
        elif a == "--samples":
            samples = int(argv[i + 1])
    prefixes = [p for p in TILES if only is None or p in only]
    decals = [p for p in DECALS if only is None or p in only]

    stage = tempfile.mkdtemp(prefix="pbr_tiles_")
    os.makedirs(OUT_DIR, exist_ok=True)
    for prefix in prefixes:
        builder, tile_m, orient, z0 = TILES[prefix]
        tac.clear_scene()
        mat = builder()
        spawn_tile(mat, tile_m, orient, z0)
        bake_dir = os.path.join(stage, prefix) + os.sep
        tac.bake_pbr_to_godot(output_dir=bake_dir, size=size, samples=samples,
                              materials=[mat], neutralize=TILE_NEUTRALIZE)
        finish_tile(prefix, mat.name, bake_dir)
    for prefix in decals:
        builder, w, h, zc, emission = DECALS[prefix]
        tac.clear_scene()
        stencil = mask.to_image("TEX_Emoji_Stencil_Alpha", mask.draw_stencil())
        led = mask.to_image("TEX_Emoji_LED_Matrix", mask.draw_led_matrix())
        mat = builder(stencil, led)
        spawn_decal(mat, w, h, zc)
        bake_dir = os.path.join(stage, prefix) + os.sep
        passes = tac.PASSES + ((tac.EMISSION_PASS,) if emission else ())
        tac.bake_pbr_to_godot(output_dir=bake_dir, size=size, samples=samples,
                              materials=[mat], neutralize=TILE_NEUTRALIZE, passes=passes)
        finish_decal(prefix, mat.name, bake_dir, emission)
    print("[tiles] %d tile sets and %d decals written to %s" % (len(prefixes), len(decals), OUT_DIR))


if __name__ == "__main__":
    main()

"""Face-gear PBR kit: paints two original emoji textures with numpy, builds a
painted ballistic mask and a balaclava with an LED emoji visor on Principled
BSDF (Blender 4.x+ socket names, also valid in 5.x), puts them on two test
heads and bakes albedo / roughness / normal / emission PNGs for Godot 4.
The baker and node helpers are shared with tools/generate_tactical_pbr.py.

Generated images (1024x1024, packed into the .blend, not written as PNGs):
  TEX_Emoji_Stencil_Alpha   grayscale spray stencil: winking skull with a stitched smirk
  TEX_Emoji_LED_Matrix      RGB 48x32 round-diode matrix: angled eyes + skull grin

Materials:
  MAT_Ballistic_Mask_Painted_Emoji   Kevlar shell with chipped stencil paint
  MAT_Balaclava_OLED_Emoji_Visor     ribbed knit with a glossy, glowing LED visor

Output (per material, 2048x2048, 8-bit PNG, in //godot_mask_textures/):
  <Name>_albedo.png     DIFFUSE color pass, sRGB
  <Name>_roughness.png  Non-Color
  <Name>_normal.png     Non-Color, tangent space, OpenGL (+Y)
  <Name>_emission.png   sRGB emission color at strength 1 (use 4.8 energy in Godot)

Run headless from the project folder (PowerShell):
  & 'D:\\blender.exe' -b --python tools/generate_mask_pbr.py -- --save 'D:\\PRO\\games\\pbr_bake\\mask.blend'
Options after "--": --paint offwhite|orange  --led cyan|amber
                    --save <file.blend>  --size 1024  --samples 16  --no-bake
"""
import math
import os
import sys

import bpy
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from generate_tactical_pbr import (  # noqa: E402  (shared helpers + baker)
    BLACK, EMISSION_PASS, FRAME_COLORS, NEUTRALIZE, PASSES, WHITE, Graph, _cli_args,
    bake_pbr_to_godot, clear_scene, hex_rgba,
)

MATERIAL_NAMES = ("MAT_Ballistic_Mask_Painted_Emoji", "MAT_Balaclava_OLED_Emoji_Visor")
PAINT_COLORS = {"offwhite": "#E8DFC8", "orange": "#FF6B00"}
LED_TINTS = {"cyan": "#00F0FF", "amber": "#FF8A00"}
TEX_SIZE = 1024

# Test head: UV sphere r=0.11 m scaled (1, 1.1, 1.3); its face looks down -Y.
HEAD_SCALE = (1.0, 1.1, 1.3)
STENCIL_W, STENCIL_H, STENCIL_Z = 0.20, 0.20, 0.0     # stencil footprint on the face
VISOR_W, VISOR_Z = 0.19, -0.005
VISOR_H = VISOR_W * 32.0 / 48.0                      # keeps the 48x32 diodes round

MASK_NEUTRALIZE = dict(NEUTRALIZE)
MASK_NEUTRALIZE["albedo"] = NEUTRALIZE["albedo"] + ("Sheen Weight",)
MASK_NEUTRALIZE["emission"] = (("Emission Strength", 1.0),)


# ---------------------------------------------------------------------------
# STEP 1 - numpy emoji textures (row 0 = bottom, like Blender image pixels)
# ---------------------------------------------------------------------------
def _gauss_blur(a, sigma):
    fy = np.fft.fftfreq(a.shape[0])[:, None]
    fx = np.fft.fftfreq(a.shape[1])[None, :]
    k = np.exp(-2.0 * math.pi ** 2 * sigma ** 2 * (fx ** 2 + fy ** 2))
    return np.real(np.fft.ifft2(np.fft.fft2(a) * k))


def draw_stencil(n=TEX_SIZE, seed=7):
    """Winking skull: hexagon eye with an off-centre pupil, a tapered wink arc,
    triangle nose, lop-sided stitched grin and two paint drips. 1 = paint."""
    v, u = np.mgrid[0:n, 0:n].astype(np.float32) / (n - 1)
    t = math.radians(-7.0)  # the whole stencil is sprayed slightly crooked
    U = math.cos(t) * (u - 0.5) - math.sin(t) * (v - 0.5) + 0.5
    V = math.sin(t) * (u - 0.5) + math.cos(t) * (v - 0.5) + 0.5

    def circle(cx, cy, r):
        return (U - cx) ** 2 + (V - cy) ** 2 < r * r

    cranium = circle(0.5, 0.60, 0.29)
    jaw = ((U - 0.5) / 0.19) ** 4 + ((V - 0.34) / 0.15) ** 4 < 1.0
    skull = cranium | jaw

    # Left eye: flat-topped hexagon hole with a diamond pupil looking right.
    dx, dy = np.abs(U - 0.385), np.abs(V - 0.60)
    hex_eye = np.maximum(dx * 0.866 + dy * 0.5, dy) < 0.072
    pupil = np.abs(U - 0.405) + np.abs(V - 0.595) < 0.026
    # Right eye: sharp wink, a crescent that tapers to points at both ends.
    ex, ey = U - 0.62, V - 0.565
    ang = np.arctan2(ey, ex)
    phi = (ang - math.radians(12.0)) / math.radians(156.0) * math.pi
    rad = np.sqrt(ex * ex + ey * ey)
    wink = (phi > 0) & (phi < math.pi) & (np.abs(rad - 0.068) < 0.019 * np.sin(np.clip(phi, 0, math.pi)))
    # Nose: inverted triangle.
    nose = (V > 0.425) & (V < 0.495) & (np.abs(U - 0.5) < (V - 0.425) * 0.55)

    # Grin: lop-sided curve (higher on the right = smirk) with stitch bars.
    def grin_y(x):
        return 0.30 + 0.95 * (x - 0.44) ** 2 + 0.07 * (x - 0.35)
    gu0, gu1 = 0.31, 0.71
    gy = grin_y(U)
    grin = (U > gu0) & (U < gu1) & (np.abs(V - gy) < 0.017)
    for cx in (gu0, gu1):  # round caps
        grin |= circle(cx, grin_y(cx), 0.017)
    stitches = np.zeros_like(grin)
    for x in np.linspace(gu0 + 0.03, gu1 - 0.03, 9):
        stitches |= (np.abs(U - x) < 0.0075) & (np.abs(V - grin_y(x)) < 0.048)
    holes = hex_eye | wink | nose | grin | stitches
    paint = (skull & ~holes) | (pupil & hex_eye)

    # Paint drips running down from the jaw.
    for x, y_end, w in ((0.44, 0.12, 0.010), (0.60, 0.16, 0.007)):
        paint |= (np.abs(U - x) < w) & (V > y_end) & (V < 0.25)
        paint |= circle(x, y_end, w * 1.5)

    # Overspray: soft edge plus a speckle halo that thins out with distance.
    p = paint.astype(np.float32)
    soft = np.clip(_gauss_blur(p, 2.5), 0.0, 1.0)
    halo = np.clip(_gauss_blur(p, 14.0), 0.0, 1.0)
    rng = np.random.default_rng(seed)
    speckle = (rng.random(p.shape) < halo * 0.22).astype(np.float32)
    speckle = np.clip(_gauss_blur(speckle, 0.7) * 2.0, 0.0, 1.0)
    return np.maximum(soft, speckle * 0.75)


def led_pattern(cols=48, rows=32):
    """48x32 lit map (row 0 = bottom): angled digital eyes and a skull grin
    that rides up on the right."""
    lit = np.zeros((rows, cols), bool)
    for c in range(cols):
        if 8 <= c <= 19:   # left eye: wide, heavy lid sloping down toward the nose
            top = int(round(25 - (c - 8) * 0.4))
            lit[19:top + 1, c] = True
        if 29 <= c <= 39:  # right eye: thin squint rising outward (the smirk side)
            lo = int(round(19 + (c - 29) * 0.35))
            lit[lo:lo + 2, c] = True
    lit[14:16, 22] = lit[14:16, 25] = True  # skull nostrils
    for c in range(9, 40):             # grin box, raised on the right side
        lo = 4 + int(round((c - 9) * 0.13))
        hi = lo + 6
        lit[lo, c] = lit[hi, c] = lit[lo + 3, c] = True  # lips + bite line
        if (c - 9) % 3 == 0:
            lit[lo:hi + 1, c] = True   # tooth separators
    return lit


def draw_led_matrix(n=TEX_SIZE, cols=48, rows=32):
    lit = led_pattern(cols, rows)
    y, x = np.mgrid[0:n, 0:n].astype(np.float32) + 0.5
    px, py = n / cols, n / rows
    ci = np.minimum((x / px).astype(int), cols - 1)
    ri = np.minimum((y / py).astype(int), rows - 1)
    # Local position in cell units: cells are 1.5:1 in the image, square once
    # projected onto the 1.5:1 visor, so the diodes come out round.
    dx = x / px - (ci + 0.5)
    dy = y / py - (ri + 0.5)
    r = np.sqrt(dx * dx + dy * dy)
    diode = np.clip((0.38 - r) / 0.04, 0.0, 1.0)            # soft-edged round LED
    hot = 1.0 - 0.45 * np.clip(r / 0.38, 0.0, 1.0) ** 2      # brighter centre
    on = lit[ri, ci]
    level = np.where(on, hot, 0.012) * diode                 # unlit diodes barely glimmer
    return np.repeat(level[..., None], 3, axis=2)


def to_image(name, arr, colorspace="Non-Color"):
    n = arr.shape[0]
    old = bpy.data.images.get(name)
    if old:
        bpy.data.images.remove(old)
    img = bpy.data.images.new(name, n, n, alpha=False, float_buffer=False)
    img.colorspace_settings.name = colorspace
    rgba = np.ones((n, n, 4), np.float32)
    rgba[..., :3] = arr[..., None] if arr.ndim == 2 else arr
    img.pixels.foreach_set(rgba.ravel())
    img.pack()
    return img


# ---------------------------------------------------------------------------
# STEP 2 - materials
# ---------------------------------------------------------------------------
def _front_projection(g, coord, width, height, z_center, loc):
    """Object coords -> (u, v) of a decal facing -Y, centred on the face."""
    m = g.node("ShaderNodeMapping", loc)
    m.inputs["Rotation"].default_value = (math.radians(-90.0), 0.0, 0.0)  # Z becomes V
    m.inputs["Scale"].default_value = (1.0 / width, 1.0, 1.0 / height)
    m.inputs["Location"].default_value = (0.5, 0.5 - z_center / height, 0.0)
    g.link(coord.outputs["Object"], m.inputs["Vector"])
    return m


def _front_mask(g, coord, loc):
    """1 on the face side (object Y < -0.06), 0 behind - stops the decal
    projecting through to the back of the head."""
    sep = g.node("ShaderNodeSeparateXYZ", loc)
    g.link(coord.outputs["Object"], sep.inputs["Vector"])
    return g.map_range((loc[0] + 220, loc[1]), sep.outputs["Y"], -0.02, -0.06, 0.0, 1.0), sep


def build_ballistic_mask(stencil_img, paint="offwhite"):
    mat = bpy.data.materials.new("MAT_Ballistic_Mask_Painted_Emoji")
    g = Graph(mat)
    bsdf = g.output()

    g.begin_frame("Kevlar Weave", FRAME_COLORS["bump"])
    coord = g.node("ShaderNodeTexCoord", (-1700, 0))
    tows = []
    for i, angle in enumerate((45.0, -45.0)):
        m = g.node("ShaderNodeMapping", (-1450, -500 - i * 400))
        m.inputs["Rotation"].default_value = (0.0, 0.0, math.radians(angle))
        g.link(coord.outputs["UV"], m.inputs["Vector"])
        w = g.node("ShaderNodeTexWave", (-1200, -500 - i * 400), wave_type="BANDS", bands_direction="X")
        g.set(w, Scale=220.0, Distortion=0.0)
        g.link(m.outputs["Vector"], w.inputs["Vector"])
        tows.append(w)
    weave = g.math((-950, -700), "MAXIMUM", tows[0].outputs["Fac"], tows[1].outputs["Fac"])
    bump_weave = g.node("ShaderNodeBump", (300, -700))
    g.set(bump_weave, Strength=0.10, Distance=0.001)
    g.link(weave.outputs[0], bump_weave.inputs["Height"])

    g.begin_frame("Impact Scratches", FRAME_COLORS["mask"])
    warp_n = g.node("ShaderNodeTexNoise", (-1450, 600))
    g.set(warp_n, Scale=8.0, Detail=4.0)
    g.link(coord.outputs["Object"], warp_n.inputs["Vector"])
    warp = g.mix((-1200, 600), "VECTOR", 0.08, coord.outputs["Object"], warp_n.outputs["Color"])
    voro = g.node("ShaderNodeTexVoronoi", (-1000, 600), feature="DISTANCE_TO_EDGE")
    g.set(voro, Scale=26.0)
    g.link(warp, voro.inputs["Vector"])
    lines = g.ramp((-800, 600), [(0.0, WHITE), (0.02, BLACK)])  # 1 on cell edges
    g.link(voro.outputs["Distance"], lines.inputs["Fac"])
    keep_n = g.node("ShaderNodeTexNoise", (-1000, 300))
    g.set(keep_n, Scale=11.0, Detail=6.0, Roughness=0.65)
    g.link(coord.outputs["Object"], keep_n.inputs["Vector"])
    keep = g.ramp((-800, 300), [(0.52, BLACK), (0.60, WHITE)])  # only some edges scratched
    g.link(keep_n.outputs["Fac"], keep.inputs["Fac"])
    scratch = g.math((-550, 450), "MULTIPLY", lines.outputs["Color"], keep.outputs["Color"])

    g.begin_frame("Chipped Stencil Paint", FRAME_COLORS["color"])
    proj = _front_projection(g, coord, STENCIL_W, STENCIL_H, STENCIL_Z, (-1450, 1100))
    sten = g.node("ShaderNodeTexImage", (-1200, 1100), image=stencil_img,
                  extension="CLIP", interpolation="Cubic")
    g.link(proj.outputs["Vector"], sten.inputs["Vector"])
    front, _ = _front_mask(g, coord, (-1450, 1400))
    sten_f = g.math((-900, 1200), "MULTIPLY", sten.outputs["Color"], front.outputs["Result"])
    chip_n = g.node("ShaderNodeTexNoise", (-900, 900))
    g.set(chip_n, Scale=95.0, Detail=12.0)
    g.link(coord.outputs["Object"], chip_n.inputs["Vector"])
    paint_raw = g.math((-650, 1050), "MULTIPLY", sten_f.outputs[0], chip_n.outputs["Fac"])
    paint_m = g.ramp((-450, 1050), [(0.42, BLACK), (0.52, WHITE)])
    g.link(paint_raw.outputs[0], paint_m.inputs["Fac"])

    g.begin_frame("Base Color", FRAME_COLORS["color"])
    shell = g.mix((0, 600), "RGBA", scratch.outputs[0], hex_rgba("#2A2E28"), hex_rgba("#2A2E28", 1.9))
    base = g.mix((300, 600), "RGBA", paint_m.outputs["Color"], shell, hex_rgba(PAINT_COLORS[paint]))

    g.begin_frame("Roughness", FRAME_COLORS["rough"])
    shell_r = g.mix((0, 250), "FLOAT", scratch.outputs[0], 0.68, 0.42)
    rough = g.mix((300, 250), "FLOAT", paint_m.outputs["Color"], shell_r, 0.34)

    g.begin_frame("Normal", FRAME_COLORS["bump"])
    scratch_h = g.math((0, -250), "SUBTRACT", 1.0, scratch.outputs[0])
    bump_scr = g.node("ShaderNodeBump", (300, -300))
    g.set(bump_scr, Strength=0.25, Distance=0.0005)
    g.link(scratch_h.outputs[0], bump_scr.inputs["Height"])
    g.link(bump_weave.outputs["Normal"], bump_scr.inputs["Normal"])
    bump_paint = g.node("ShaderNodeBump", (550, -300))  # raised paint film
    g.set(bump_paint, Strength=0.05, Distance=0.001)
    g.link(paint_m.outputs["Color"], bump_paint.inputs["Height"])
    g.link(bump_scr.outputs["Normal"], bump_paint.inputs["Normal"])

    g.link(base, bsdf.inputs["Base Color"])
    g.link(rough, bsdf.inputs["Roughness"])
    g.link(bump_paint.outputs["Normal"], bsdf.inputs["Normal"])
    g.set(bsdf, Metallic=0.0, IOR=1.5, Emission_Color=(0.0, 0.0, 0.0, 1.0), Emission_Strength=0.0)
    return mat


def build_balaclava(led_img, tint="cyan"):
    mat = bpy.data.materials.new("MAT_Balaclava_OLED_Emoji_Visor")
    g = Graph(mat)
    bsdf = g.output()

    g.begin_frame("Visor Zone", FRAME_COLORS["mask"])
    coord = g.node("ShaderNodeTexCoord", (-1800, 0))
    front, sep = _front_mask(g, coord, (-1550, 1300))
    ax = g.math((-1300, 1100), "ABSOLUTE", sep.outputs["X"])
    nx = g.math((-1100, 1100), "MULTIPLY", ax.outputs[0], 2.0 / VISOR_W)
    dz = g.math((-1300, 900), "SUBTRACT", sep.outputs["Z"], VISOR_Z)
    az = g.math((-1100, 900), "ABSOLUTE", dz.outputs[0])
    nz = g.math((-900, 900), "MULTIPLY", az.outputs[0], 2.0 / VISOR_H)
    box = g.math((-700, 1000), "MAXIMUM", nx.outputs[0], nz.outputs[0])
    inside = g.map_range((-500, 1000), box.outputs[0], 0.97, 1.0, 1.0, 0.0)
    zone = g.math((-300, 1100), "MULTIPLY", inside.outputs["Result"], front.outputs["Result"])
    knit_amt = g.math((-100, 1100), "SUBTRACT", 1.0, zone.outputs[0])

    g.begin_frame("Rib Knit", FRAME_COLORS["bump"])
    rib = g.node("ShaderNodeTexWave", (-1300, 300), wave_type="BANDS", bands_direction="X")
    g.set(rib, Scale=160.0, Distortion=0.0)  # X bands = vertical ribs
    g.link(coord.outputs["Object"], rib.inputs["Vector"])
    fiber = g.node("ShaderNodeTexNoise", (-1300, 0))
    g.set(fiber, Scale=400.0, Detail=8.0, Roughness=0.7)
    g.link(coord.outputs["Object"], fiber.inputs["Vector"])
    knit_h = g.math((-1000, 150), "MULTIPLY_ADD", fiber.outputs["Fac"], 0.35, rib.outputs["Fac"])

    g.begin_frame("Visor Wipe Marks", FRAME_COLORS["mask"])
    wipe_map = g.node("ShaderNodeMapping", (-1300, -400))
    wipe_map.inputs["Scale"].default_value = (1.0, 1.0, 14.0)  # horizontal wipe streaks
    wipe_map.inputs["Rotation"].default_value = (0.0, math.radians(8.0), 0.0)
    g.link(coord.outputs["Object"], wipe_map.inputs["Vector"])
    wipe_n = g.node("ShaderNodeTexNoise", (-1050, -400))
    g.set(wipe_n, Scale=60.0, Detail=10.0, Roughness=0.7)
    g.link(wipe_map.outputs["Vector"], wipe_n.inputs["Vector"])
    wipes = g.ramp((-800, -400), [(0.60, BLACK), (0.66, WHITE)])
    g.link(wipe_n.outputs["Fac"], wipes.inputs["Fac"])

    g.begin_frame("LED Emission", FRAME_COLORS["color"])
    proj = _front_projection(g, coord, VISOR_W, VISOR_H, VISOR_Z, (-1300, -900))
    led = g.node("ShaderNodeTexImage", (-1050, -900), image=led_img,
                 extension="CLIP", interpolation="Linear")
    g.link(proj.outputs["Vector"], led.inputs["Vector"])
    tinted = g.mix((-700, -900), "RGBA", 1.0, led.outputs["Color"], hex_rgba(LED_TINTS[tint]), "MULTIPLY")
    glow = g.mix((-450, -900), "RGBA", zone.outputs[0], (0.0, 0.0, 0.0, 1.0), tinted)

    g.begin_frame("Base Color + Shading", FRAME_COLORS["rough"])
    base = g.mix((0, 600), "RGBA", zone.outputs[0], hex_rgba("#16181B"), hex_rgba("#0A0D12"))
    visor_r = g.mix((0, 300), "FLOAT", wipes.outputs["Color"], 0.08, 0.22)
    rough = g.mix((250, 300), "FLOAT", zone.outputs[0], 0.88, visor_r)
    ior = g.mix((250, 100), "FLOAT", zone.outputs[0], 1.5, 1.58)
    sheen = g.math((250, -100), "MULTIPLY", knit_amt.outputs[0], 0.90)

    g.begin_frame("Normal", FRAME_COLORS["bump"])
    wipe_h = g.math((0, -300), "MULTIPLY", wipes.outputs["Color"], -0.15)
    height = g.mix((250, -300), "FLOAT", zone.outputs[0], knit_h.outputs[0], wipe_h.outputs[0])
    bump_rim = g.node("ShaderNodeBump", (500, -500))  # visor sits proud of the knit
    g.set(bump_rim, Strength=0.4, Distance=0.002)
    g.link(zone.outputs[0], bump_rim.inputs["Height"])
    bump = g.node("ShaderNodeBump", (750, -400))
    g.set(bump, Strength=0.3, Distance=0.0015)
    g.link(height, bump.inputs["Height"])
    g.link(bump_rim.outputs["Normal"], bump.inputs["Normal"])

    g.link(base, bsdf.inputs["Base Color"])
    g.link(rough, bsdf.inputs["Roughness"])
    g.link(ior, bsdf.inputs["IOR"])
    g.link(sheen.outputs[0], bsdf.inputs["Sheen Weight"])
    g.link(zone.outputs[0], bsdf.inputs["Coat Weight"])  # Coat Weight 1.0 on the visor
    g.link(glow, bsdf.inputs["Emission Color"])
    g.link(bump.outputs["Normal"], bsdf.inputs["Normal"])
    g.set(bsdf, Metallic=0.0, Sheen_Roughness=0.45, Coat_Roughness=0.04, Coat_IOR=1.58,
          Emission_Strength=4.8)
    return mat


# ---------------------------------------------------------------------------
# SCENE + MAIN
# ---------------------------------------------------------------------------
def spawn_heads(materials):
    heads = []
    for i, mat in enumerate(materials):
        bpy.ops.mesh.primitive_uv_sphere_add(segments=64, ring_count=32, radius=0.11,
                                             location=(i * 0.5, 0.0, 0.0))
        ob = bpy.context.active_object
        ob.name = "TEST_Head_" + mat.name[4:]
        ob.scale = HEAD_SCALE
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
        ob.data.materials.append(mat)
        bpy.ops.object.shade_smooth()
        bpy.ops.object.mode_set(mode="EDIT")
        bpy.ops.mesh.select_all(action="SELECT")
        bpy.ops.uv.smart_project(angle_limit=math.radians(66.0), island_margin=0.02)
        bpy.ops.object.mode_set(mode="OBJECT")
        heads.append(ob)
    return heads


def _choice(flag, table, default):
    if flag in sys.argv:
        value = sys.argv[sys.argv.index(flag) + 1]
        if value not in table:
            raise SystemExit("%s must be one of %s" % (flag, ", ".join(table)))
        return value
    return default


def main():
    opts = _cli_args()
    paint = _choice("--paint", PAINT_COLORS, "offwhite")
    tint = _choice("--led", LED_TINTS, "cyan")
    if bpy.context.object and bpy.context.object.mode != "OBJECT":
        bpy.ops.object.mode_set(mode="OBJECT")
    clear_scene()

    stencil = to_image("TEX_Emoji_Stencil_Alpha", draw_stencil())
    led = to_image("TEX_Emoji_LED_Matrix", draw_led_matrix())
    mats = [build_ballistic_mask(stencil, paint), build_balaclava(led, tint)]
    spawn_heads(mats)
    bpy.context.scene.render.engine = "CYCLES"

    if opts["save"]:
        path = os.path.abspath(opts["save"])
        os.makedirs(os.path.dirname(path), exist_ok=True)
        bpy.ops.wm.save_as_mainfile(filepath=path)
        print("[bake] saved %s" % path)

    if opts["bake"]:
        files = bake_pbr_to_godot(output_dir="//godot_mask_textures/",
                                  size=opts["size"], samples=opts["samples"],
                                  materials=mats, neutralize=MASK_NEUTRALIZE,
                                  passes=PASSES + (EMISSION_PASS,))
        print("[bake] %d textures written" % len(files))
        if opts["save"]:
            bpy.ops.wm.save_mainfile()


if __name__ == "__main__":
    main()

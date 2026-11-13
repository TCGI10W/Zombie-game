"""First-person character PBR kit: builds three procedural materials for the
player's arms on Principled BSDF (Blender 4.x+ socket names, also valid in
5.x), puts them on three preview spheres and bakes albedo / roughness / normal
PNGs for Godot 4. Node helpers and the baker are shared with
tools/generate_tactical_pbr.py.

Materials:
  MAT_Operator_Forearm_Skin           skin with veins, pores, creases, SSS, peach fuzz
  MAT_Combat_Shirt_Ripstop            4-colour camo on a ripstop grid, faded on folds
  MAT_Tactical_Gloves_Clarino_Carbon  perforated suede with a glossy carbon knuckle plate

Output (per material, 2048x2048, 8-bit PNG, in //godot_character_textures/):
  <Name>_albedo.png     DIFFUSE color pass, sRGB
  <Name>_roughness.png  Non-Color (base layer; coat/sheen/SSS stay in Godot's material)
  <Name>_normal.png     Non-Color, tangent space, OpenGL (+Y) like Godot expects

Run headless from the project folder (PowerShell):
  & 'D:\\blender.exe' -b --python tools/generate_character_pbr.py -- --save 'D:\\PRO\\games\\pbr_bake\\character.blend'
Options after "--": --save <file.blend>  --size 1024  --samples 16  --no-bake
"""
import math
import os
import sys

import bpy

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from generate_tactical_pbr import (  # noqa: E402  (shared helpers + baker)
    BLACK, FRAME_COLORS, NEUTRALIZE, WHITE, Graph, _cli_args, bake_pbr_to_godot,
    clear_scene, hex_rgba,
)

MATERIAL_NAMES = (
    "MAT_Operator_Forearm_Skin",
    "MAT_Combat_Shirt_Ripstop",
    "MAT_Tactical_Gloves_Clarino_Carbon",
)

# Besides Metallic/Coat, zero Subsurface and Sheen while baking the albedo:
# Cycles moves part of the base color into those lobes, which would make the
# DIFFUSE color pass darker than the real skin/fabric color.
CHARACTER_NEUTRALIZE = dict(NEUTRALIZE)
CHARACTER_NEUTRALIZE["albedo"] = NEUTRALIZE["albedo"] + ("Subsurface Weight", "Sheen Weight")


# ---------------------------------------------------------------------------
# 1. SKIN - forearm with vein undertones, pores, creases and peach fuzz
# ---------------------------------------------------------------------------
def build_skin():
    mat = bpy.data.materials.new("MAT_Operator_Forearm_Skin")
    g = Graph(mat)
    bsdf = g.output()

    g.begin_frame("Albedo: veins + knuckle/elbow warmth", FRAME_COLORS["color"])
    coord = g.node("ShaderNodeTexCoord", (-1500, 200))
    vein_noise = g.node("ShaderNodeTexNoise", (-1200, 500))
    g.set(vein_noise, Scale=6.5, Detail=4.0)
    g.link(coord.outputs["Object"], vein_noise.inputs["Vector"])
    veins = g.ramp((-950, 500), [(0.40, BLACK), (0.70, WHITE)], "EASE")
    g.link(vein_noise.outputs["Fac"], veins.inputs["Fac"])
    vein_amt = g.math((-700, 500), "MULTIPLY", veins.outputs["Color"], 0.45)
    skin = g.mix((-450, 500), "RGBA", vein_amt.outputs[0], hex_rgba("#C98E72"), hex_rgba("#7A4948"))
    ao = g.node("ShaderNodeAmbientOcclusion", (-1200, 850), samples=16)
    g.set(ao, Distance=0.08)
    # Occluded folds (knuckles, elbow crease) turn darker and warmer.
    warm = g.ramp((-950, 850), [(0.55, WHITE), (0.95, BLACK)], "EASE")
    g.link(ao.outputs["AO"], warm.inputs["Fac"])
    base = g.mix((-200, 600), "RGBA", warm.outputs["Color"], skin, hex_rgba("#A86850"))

    g.begin_frame("Micro Relief: pores + creases", FRAME_COLORS["bump"])
    pores_v = g.node("ShaderNodeTexVoronoi", (-1200, -200), feature="F1")
    g.set(pores_v, Scale=260.0, Randomness=1.0)
    g.link(coord.outputs["Object"], pores_v.inputs["Vector"])
    pores = g.ramp((-950, -200), [(0.0, BLACK), (0.32, WHITE)], "EASE")  # 0 = pore pit
    g.link(pores_v.outputs["Distance"], pores.inputs["Fac"])
    crease_w = g.node("ShaderNodeTexWave", (-1200, -550), wave_type="BANDS")
    g.set(crease_w, Scale=32.0, Distortion=6.5, Detail=3.0)
    g.link(coord.outputs["Object"], crease_w.inputs["Vector"])
    creases = g.ramp((-950, -550), [(0.0, BLACK), (0.12, WHITE)], "EASE")  # 0 = crease line
    g.link(crease_w.outputs["Fac"], creases.inputs["Fac"])
    relief = g.math((-650, -350), "MINIMUM", pores.outputs["Color"], creases.outputs["Color"])
    bump = g.node("ShaderNodeBump", (300, -400))
    g.set(bump, Strength=0.08, Distance=0.001)
    g.link(relief.outputs[0], bump.inputs["Height"])

    g.begin_frame("Roughness", FRAME_COLORS["rough"])
    # Ridges are oily (0.38); pores and creases trap dry skin (0.58).
    rough = g.map_range((300, 50), relief.outputs[0], 0.0, 1.0, 0.58, 0.38)

    g.link(base, bsdf.inputs["Base Color"])
    g.link(rough.outputs["Result"], bsdf.inputs["Roughness"])
    g.link(bump.outputs["Normal"], bsdf.inputs["Normal"])
    g.set(bsdf, Metallic=0.0, IOR=1.4,
          Subsurface_Weight=0.35, Subsurface_Radius=(1.0, 0.35, 0.2), Subsurface_Scale=0.012,
          Sheen_Weight=0.25, Sheen_Roughness=0.65)
    return mat


# ---------------------------------------------------------------------------
# 2. SHIRT - ripstop weave with four-colour camo that fades along folds
# ---------------------------------------------------------------------------
def build_shirt():
    mat = bpy.data.materials.new("MAT_Combat_Shirt_Ripstop")
    g = Graph(mat)
    bsdf = g.output()

    g.begin_frame("Ripstop Grid", FRAME_COLORS["bump"])
    coord = g.node("ShaderNodeTexCoord", (-1500, 0))
    lines = []
    for i, angle in enumerate((0.0, 90.0)):
        m = g.node("ShaderNodeMapping", (-1250, -250 - i * 400))
        m.inputs["Rotation"].default_value = (0.0, 0.0, math.radians(angle))
        g.link(coord.outputs["UV"], m.inputs["Vector"])
        w = g.node("ShaderNodeTexWave", (-1000, -250 - i * 400),
                   wave_type="BANDS", bands_direction="X", wave_profile="SAW")
        g.set(w, Scale=180.0, Distortion=0.0)
        g.link(m.outputs["Vector"], w.inputs["Vector"])
        r = g.ramp((-750, -250 - i * 400), [(0.82, BLACK), (0.95, WHITE)])  # thick rib thread
        g.link(w.outputs["Fac"], r.inputs["Fac"])
        lines.append(r)
    grid = g.math((-500, -450), "MAXIMUM", lines[0].outputs["Color"], lines[1].outputs["Color"])
    bump = g.node("ShaderNodeBump", (300, -450))
    g.set(bump, Strength=0.18, Distance=0.0015)
    g.link(grid.outputs[0], bump.inputs["Height"])

    g.begin_frame("Camo + Fold Fade", FRAME_COLORS["color"])
    camo_noise = g.node("ShaderNodeTexNoise", (-1250, 500))
    g.set(camo_noise, Scale=4.2, Detail=3.0, Distortion=1.8)
    g.link(coord.outputs["Object"], camo_noise.inputs["Vector"])
    camo = g.ramp((-950, 500), [
        (0.00, hex_rgba("#3B4034")),
        (0.38, hex_rgba("#6B6352")),
        (0.52, hex_rgba("#242622")),
        (0.62, hex_rgba("#8C7F6A")),
    ], "CONSTANT")
    g.link(camo_noise.outputs["Fac"], camo.inputs["Fac"])
    geo = g.node("ShaderNodeNewGeometry", (-1250, 900))
    # Convex folds are rubbed and sun-bleached: the camo washes out there.
    fold = g.ramp((-950, 900), [(0.50, BLACK), (0.60, WHITE)], "EASE")
    g.link(geo.outputs["Pointiness"], fold.inputs["Fac"])
    fold_amt = g.math((-650, 900), "MULTIPLY", fold.outputs["Color"], 0.6)
    faded = g.mix((-300, 600), "RGBA", fold_amt.outputs[0], camo.outputs["Color"], hex_rgba("#7E7766"))
    thread_shade = g.math((-300, 300), "MULTIPLY", grid.outputs[0], 0.12)
    base = g.mix((0, 500), "RGBA", thread_shade.outputs[0], faded, (0.0, 0.0, 0.0, 1.0))

    g.begin_frame("Roughness", FRAME_COLORS["rough"])
    rough_grid = g.map_range((0, 100), grid.outputs[0], 0.0, 1.0, 0.86, 0.92)
    rough = g.mix((300, 100), "FLOAT", fold.outputs["Color"], rough_grid.outputs["Result"], 0.78)

    g.link(base, bsdf.inputs["Base Color"])
    g.link(rough, bsdf.inputs["Roughness"])
    g.link(bump.outputs["Normal"], bsdf.inputs["Normal"])
    g.set(bsdf, Metallic=0.0, IOR=1.45, Sheen_Weight=0.65, Sheen_Roughness=0.55)
    return mat


# ---------------------------------------------------------------------------
# 3. GLOVES - perforated suede palm with a glossy carbon knuckle plate
# ---------------------------------------------------------------------------
def build_gloves():
    mat = bpy.data.materials.new("MAT_Tactical_Gloves_Clarino_Carbon")
    g = Graph(mat)
    bsdf = g.output()

    g.begin_frame("Knuckle Plate Mask", FRAME_COLORS["mask"])
    coord = g.node("ShaderNodeTexCoord", (-1700, 0))
    sep = g.node("ShaderNodeSeparateXYZ", (-1450, 900))
    g.link(coord.outputs["Generated"], sep.inputs["Vector"])
    wobble = g.node("ShaderNodeTexNoise", (-1450, 1150))
    g.set(wobble, Scale=3.0, Detail=2.0)
    g.link(coord.outputs["Object"], wobble.inputs["Vector"])
    wob = g.math((-1200, 1050), "MULTIPLY_ADD", wobble.outputs["Fac"], 0.08, -0.04)
    plate_z = g.math((-1000, 950), "ADD", sep.outputs["Z"], wob.outputs[0])
    # Upper part of the preview sphere = moulded knuckle plate.
    plate = g.ramp((-800, 950), [(0.60, BLACK), (0.615, WHITE)])
    g.link(plate_z.outputs[0], plate.inputs["Fac"])
    border = g.ramp((-800, 700), [(0.585, BLACK), (0.607, WHITE), (0.63, BLACK)], "EASE")
    g.link(plate_z.outputs[0], border.inputs["Fac"])

    g.begin_frame("Suede: perforation + frayed seams", FRAME_COLORS["bump"])
    holes_v = g.node("ShaderNodeTexVoronoi", (-1450, 300), feature="F1")
    g.set(holes_v, Scale=140.0, Randomness=0.15)  # near-regular punched grid
    g.link(coord.outputs["Object"], holes_v.inputs["Vector"])
    holes = g.ramp((-1200, 300), [(0.10, WHITE), (0.14, BLACK)])  # 1 = hole
    g.link(holes_v.outputs["Distance"], holes.inputs["Fac"])
    vent_noise = g.node("ShaderNodeTexNoise", (-1450, 550))
    g.set(vent_noise, Scale=2.5, Detail=1.0)
    g.link(coord.outputs["Object"], vent_noise.inputs["Vector"])
    vent_zone = g.ramp((-1200, 550), [(0.50, BLACK), (0.53, WHITE)])  # vent panels only
    g.link(vent_noise.outputs["Fac"], vent_zone.inputs["Fac"])
    vents = g.math((-950, 400), "MULTIPLY", holes.outputs["Color"], vent_zone.outputs["Color"])
    seam_w = g.node("ShaderNodeTexWave", (-1450, -50), wave_type="BANDS", bands_direction="Z")
    g.set(seam_w, Scale=5.0, Distortion=1.5, Detail=2.0)
    g.link(coord.outputs["Object"], seam_w.inputs["Vector"])
    fray_n = g.node("ShaderNodeTexNoise", (-1450, -300))
    g.set(fray_n, Scale=220.0, Detail=6.0, Roughness=0.7)
    g.link(coord.outputs["Object"], fray_n.inputs["Vector"])
    fray = g.math((-1200, -150), "MULTIPLY_ADD", fray_n.outputs["Fac"], 0.06, -0.03)
    seam_f = g.math((-1000, -100), "ADD", seam_w.outputs["Fac"], fray.outputs[0])
    seams = g.ramp((-800, -100), [(0.0, WHITE), (0.05, BLACK)])  # 1 = seam groove
    g.link(seam_f.outputs[0], seams.inputs["Fac"])
    nap = g.node("ShaderNodeTexNoise", (-1200, -450))
    g.set(nap, Scale=60.0, Detail=8.0)
    g.link(coord.outputs["Object"], nap.inputs["Vector"])
    suede_cut = g.math((-650, 150), "MAXIMUM", vents.outputs[0], seams.outputs["Color"])
    suede_h = g.math((-450, 0), "MULTIPLY_ADD", nap.outputs["Fac"], 0.25, None)
    suede_h_inv = g.math((-650, -50), "SUBTRACT", 1.0, suede_cut.outputs[0])
    g.link(suede_h_inv.outputs[0], suede_h.inputs[2])

    g.begin_frame("Carbon Weave", FRAME_COLORS["bump"])
    tows = []
    for i, angle in enumerate((45.0, -45.0)):
        m = g.node("ShaderNodeMapping", (-1450, -700 - i * 400))
        m.inputs["Rotation"].default_value = (0.0, 0.0, math.radians(angle))
        g.link(coord.outputs["UV"], m.inputs["Vector"])
        w = g.node("ShaderNodeTexWave", (-1200, -700 - i * 400), wave_type="BANDS", bands_direction="X")
        g.set(w, Scale=110.0, Distortion=0.0)
        g.link(m.outputs["Vector"], w.inputs["Vector"])
        tows.append(w)
    # |a-b| of the crossed tows gives the over/under twill checker.
    weave_d = g.math((-950, -900), "SUBTRACT", tows[0].outputs["Fac"], tows[1].outputs["Fac"])
    weave_a = g.math((-750, -900), "ABSOLUTE", weave_d.outputs[0])
    weave = g.ramp((-550, -900), [(0.05, BLACK), (0.6, WHITE)], "EASE")
    g.link(weave_a.outputs[0], weave.inputs["Fac"])

    g.begin_frame("Edge Scratches", FRAME_COLORS["mask"])
    geo = g.node("ShaderNodeNewGeometry", (-1450, 1500))
    edge_p = g.ramp((-1200, 1500), [(0.52, BLACK), (0.60, WHITE)], "EASE")
    g.link(geo.outputs["Pointiness"], edge_p.inputs["Fac"])
    edge = g.math((-950, 1400), "MAXIMUM", edge_p.outputs["Color"], border.outputs["Color"])
    scratch_n = g.node("ShaderNodeTexNoise", (-1200, 1250))
    g.set(scratch_n, Scale=320.0, Detail=10.0, Roughness=0.7)
    g.link(coord.outputs["Object"], scratch_n.inputs["Vector"])
    edge_n = g.math((-750, 1350), "MULTIPLY", edge.outputs[0], scratch_n.outputs["Fac"])
    scratch_r = g.ramp((-550, 1350), [(0.30, BLACK), (0.36, WHITE)])
    g.link(edge_n.outputs[0], scratch_r.inputs["Fac"])
    scratch = g.math((-350, 1350), "MULTIPLY", scratch_r.outputs["Color"], plate.outputs["Color"])

    g.begin_frame("Base Color", FRAME_COLORS["color"])
    suede_col = g.mix((-200, 400), "RGBA", suede_cut.outputs[0],
                      hex_rgba("#262423"), hex_rgba("#262423", 0.45))
    carbon_col = g.mix((-200, 150), "RGBA", weave.outputs["Color"],
                       hex_rgba("#101113"), hex_rgba("#2B2D30"))
    scuffed = g.mix((50, 150), "RGBA", scratch.outputs[0], carbon_col, hex_rgba("#3A3B3D"))
    base = g.mix((300, 300), "RGBA", plate.outputs["Color"], suede_col, scuffed)

    g.begin_frame("Roughness + Coat", FRAME_COLORS["rough"])
    suede_r = g.map_range((-200, -150), suede_h.outputs[0], 0.0, 1.25, 0.88, 0.72)
    carbon_r = g.mix((50, -150), "FLOAT", scratch.outputs[0], 0.18, 0.65)
    rough = g.mix((300, -150), "FLOAT", plate.outputs["Color"], suede_r.outputs["Result"], carbon_r)
    no_scratch = g.math((50, -400), "SUBTRACT", plate.outputs["Color"], scratch.outputs[0], clamp=True)
    coat = g.math((300, -400), "MULTIPLY", no_scratch.outputs[0], 0.85)
    suede_only = g.math((300, -600), "SUBTRACT", 1.0, plate.outputs["Color"])
    sheen = g.math((500, -600), "MULTIPLY", suede_only.outputs[0], 0.4)

    g.begin_frame("Normal", FRAME_COLORS["bump"])
    bump_plate = g.node("ShaderNodeBump", (300, -900))  # raised plate rim
    g.set(bump_plate, Strength=0.5, Distance=0.003)
    g.link(plate.outputs["Color"], bump_plate.inputs["Height"])
    detail_h = g.mix((300, -1150), "FLOAT", plate.outputs["Color"], suede_h.outputs[0], weave.outputs["Color"])
    bump = g.node("ShaderNodeBump", (550, -1000))
    g.set(bump, Strength=0.25, Distance=0.001)
    g.link(detail_h, bump.inputs["Height"])
    g.link(bump_plate.outputs["Normal"], bump.inputs["Normal"])

    g.link(base, bsdf.inputs["Base Color"])
    g.link(rough, bsdf.inputs["Roughness"])
    g.link(bump.outputs["Normal"], bsdf.inputs["Normal"])
    g.link(coat.outputs[0], bsdf.inputs["Coat Weight"])
    g.link(sheen.outputs[0], bsdf.inputs["Sheen Weight"])
    g.set(bsdf, Metallic=0.0, IOR=1.5, Coat_Roughness=0.14, Sheen_Roughness=0.5)
    return mat


# ---------------------------------------------------------------------------
# SCENE
# ---------------------------------------------------------------------------
def spawn_spheres(materials):
    spheres = []
    for i, mat in enumerate(materials):
        bpy.ops.mesh.primitive_uv_sphere_add(segments=48, ring_count=24, radius=0.35,
                                             location=(i * 1.0, 0.0, 0.0))
        ob = bpy.context.active_object
        ob.name = "PBR_" + mat.name[4:]
        mod = ob.modifiers.new("Subdiv", "SUBSURF")
        mod.levels = mod.render_levels = 1
        bpy.ops.object.modifier_apply(modifier=mod.name)
        ob.data.materials.append(mat)
        bpy.ops.object.shade_smooth()
        bpy.ops.object.mode_set(mode="EDIT")
        bpy.ops.mesh.select_all(action="SELECT")
        bpy.ops.uv.smart_project(angle_limit=math.radians(66.0), island_margin=0.02)
        bpy.ops.object.mode_set(mode="OBJECT")
        spheres.append(ob)
    return spheres


def main():
    opts = _cli_args()
    if bpy.context.object and bpy.context.object.mode != "OBJECT":
        bpy.ops.object.mode_set(mode="OBJECT")
    clear_scene()
    mats = [build_skin(), build_shirt(), build_gloves()]
    spawn_spheres(mats)
    bpy.context.scene.render.engine = "CYCLES"

    if opts["save"]:
        path = os.path.abspath(opts["save"])
        os.makedirs(os.path.dirname(path), exist_ok=True)
        bpy.ops.wm.save_as_mainfile(filepath=path)
        print("[bake] saved %s" % path)

    if opts["bake"]:
        files = bake_pbr_to_godot(output_dir="//godot_character_textures/",
                                  size=opts["size"], samples=opts["samples"],
                                  materials=mats, neutralize=CHARACTER_NEUTRALIZE)
        print("[bake] %d textures written" % len(files))
        if opts["save"]:
            bpy.ops.wm.save_mainfile()


if __name__ == "__main__":
    main()

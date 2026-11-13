"""Load-bearing gear PBR kit: 1000D Cordura nylon with frayed edges and
ground-up dirt, plus worn polymer / anodized hardware, built on Principled
BSDF (Blender 4.x+ socket names, also valid in 5.x) and baked to albedo /
roughness / normal PNGs for Godot 4. The baker and node helpers are shared
with tools/generate_tactical_pbr.py.

Test meshes (origins at their base, so object Z is height above the ground):
  TEST_Pack_Cordura      beveled 0.30 x 0.18 x 0.90 m pack body
  TEST_Buckle_Hardware   beveled 8 x 5 x 2.5 cm buckle block

Output (per material, 2048x2048, 8-bit PNG, in //godot_gear_textures/):
  <Name>_albedo.png     DIFFUSE color pass, sRGB
  <Name>_roughness.png  Non-Color
  <Name>_normal.png     Non-Color, tangent space, OpenGL (+Y)

Run headless from the project folder (PowerShell):
  & 'D:\\blender.exe' -b --python tools/generate_gear_pbr.py -- --save 'D:\\PRO\\games\\pbr_bake\\gear.blend'
Options after "--": --color coyote|wolfgrey
                    --save <file.blend>  --size 1024  --samples 16  --no-bake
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

MATERIAL_NAMES = ("MAT_Cordura_1000D_Ballistic_Nylon", "MAT_Anodized_Gear_Hardware_And_Polymer")
CORDURA_COLORS = {"coyote": "#594D3C", "wolfgrey": "#3B4046"}

GEAR_NEUTRALIZE = dict(NEUTRALIZE)
GEAR_NEUTRALIZE["albedo"] = NEUTRALIZE["albedo"] + ("Sheen Weight",)


# ---------------------------------------------------------------------------
# 1. CORDURA - basketweave nylon, frayed edges, dust and mud from the ground up
# ---------------------------------------------------------------------------
def build_cordura(color="coyote"):
    mat = bpy.data.materials.new("MAT_Cordura_1000D_Ballistic_Nylon")
    g = Graph(mat)
    bsdf = g.output()

    g.begin_frame("Basketweave", FRAME_COLORS["bump"])
    coord = g.node("ShaderNodeTexCoord", (-1700, 0))
    yarns = []
    for i, direction in enumerate(("X", "Y")):
        w = g.node("ShaderNodeTexWave", (-1400, -400 - i * 300), wave_type="BANDS",
                   bands_direction=direction, wave_profile="SIN")
        g.set(w, Scale=240.0, Distortion=0.0)
        g.link(coord.outputs["UV"], w.inputs["Vector"])
        yarns.append(w)
    weave = g.math((-1150, -550), "MAXIMUM", yarns[0].outputs["Fac"], yarns[1].outputs["Fac"])
    bump = g.node("ShaderNodeBump", (400, -550))
    g.set(bump, Strength=0.28, Distance=0.002)
    g.link(weave.outputs[0], bump.inputs["Height"])

    g.begin_frame("Edge Fray", FRAME_COLORS["mask"])
    geo = g.node("ShaderNodeNewGeometry", (-1400, 700))
    ao = g.node("ShaderNodeAmbientOcclusion", (-1400, 1000), samples=16)
    g.set(ao, Distance=0.10)
    exposure = g.math((-1150, 1000), "MULTIPLY_ADD", ao.outputs["AO"], 0.5, 0.5)
    edge = g.math((-950, 800), "MULTIPLY", geo.outputs["Pointiness"], exposure.outputs[0])
    fray_n = g.node("ShaderNodeTexNoise", (-950, 550))
    g.set(fray_n, Scale=70.0, Detail=8.0, Roughness=0.65)
    g.link(coord.outputs["Object"], fray_n.inputs["Vector"])
    # Smooth beveled gear peaks at Pointiness ~0.53, so the edge band is narrow.
    edge_ramp = g.ramp((-750, 800), [(0.505, BLACK), (0.52, WHITE)], "EASE")
    g.link(edge.outputs[0], edge_ramp.inputs["Fac"])
    fray_raw = g.math((-550, 700), "MULTIPLY", edge_ramp.outputs["Color"], fray_n.outputs["Fac"])
    fray = g.ramp((-350, 700), [(0.30, BLACK), (0.52, WHITE)])
    g.link(fray_raw.outputs[0], fray.inputs["Fac"])

    g.begin_frame("Ground-up Dirt", FRAME_COLORS["mask"])
    sep = g.node("ShaderNodeSeparateXYZ", (-1400, 250))
    g.link(coord.outputs["Object"], sep.inputs["Vector"])
    buildup = g.map_range((-1150, 250), sep.outputs["Z"], 0.0, 0.9, 1.0, 0.0)
    dirt_n = g.node("ShaderNodeTexNoise", (-1150, 0))
    g.set(dirt_n, Scale=18.0, Detail=10.0, Distortion=1.2, Roughness=0.6)
    g.link(coord.outputs["Object"], dirt_n.inputs["Vector"])
    dirt = g.math((-900, 150), "MULTIPLY", buildup.outputs["Result"], dirt_n.outputs["Fac"])
    dust = g.ramp((-700, 250), [(0.18, BLACK), (0.36, WHITE)])
    g.link(dirt.outputs[0], dust.inputs["Fac"])
    mud = g.ramp((-700, 0), [(0.46, BLACK), (0.49, WHITE)])  # hard-edged splatters
    g.link(dirt.outputs[0], mud.inputs["Fac"])

    g.begin_frame("Base Color", FRAME_COLORS["color"])
    yarn_shade = g.map_range((-300, 450), weave.outputs[0], 0.0, 1.0, 0.8, 1.0)
    nylon = g.mix((-50, 450), "RGBA", 1.0, hex_rgba(CORDURA_COLORS[color]),
                  yarn_shade.outputs["Result"], "MULTIPLY")
    frayed = g.mix((200, 450), "RGBA", fray.outputs["Color"], nylon, hex_rgba("#8A8275"))
    dusty = g.mix((400, 450), "RGBA", dust.outputs["Color"], frayed, hex_rgba("#6E6558"))
    muddy = g.mix((600, 450), "RGBA", mud.outputs["Color"], dusty, hex_rgba("#2A231D"))

    g.begin_frame("Roughness + Sheen", FRAME_COLORS["rough"])
    # Yarn crowns catch light (0.76); the valleys between them are 0.90.
    weave_r = g.map_range((-50, 100), weave.outputs[0], 0.0, 1.0, 0.90, 0.76)
    dust_r = g.mix((200, 100), "FLOAT", dust.outputs["Color"], weave_r.outputs["Result"], 0.95)
    rough = g.mix((400, 100), "FLOAT", mud.outputs["Color"], dust_r, 0.24)
    dry = g.math((200, -150), "SUBTRACT", 1.0, mud.outputs["Color"])
    sheen = g.math((400, -150), "MULTIPLY", dry.outputs[0], 0.75)

    g.link(muddy, bsdf.inputs["Base Color"])
    g.link(rough, bsdf.inputs["Roughness"])
    g.link(sheen.outputs[0], bsdf.inputs["Sheen Weight"])
    g.link(bump.outputs["Normal"], bsdf.inputs["Normal"])
    g.set(bsdf, Metallic=0.0, IOR=1.5, Sheen_Roughness=0.5)
    return mat


# ---------------------------------------------------------------------------
# 2. HARDWARE - matte polymer / anodized aluminium, bare metal on worn edges
# ---------------------------------------------------------------------------
def build_hardware():
    mat = bpy.data.materials.new("MAT_Anodized_Gear_Hardware_And_Polymer")
    g = Graph(mat)
    bsdf = g.output()

    g.begin_frame("Edge Wear", FRAME_COLORS["mask"])
    coord = g.node("ShaderNodeTexCoord", (-1400, 0))
    geo = g.node("ShaderNodeNewGeometry", (-1400, 500))
    edge = g.ramp((-1150, 500), [(0.505, BLACK), (0.52, WHITE)], "EASE")
    g.link(geo.outputs["Pointiness"], edge.inputs["Fac"])
    wear_n = g.node("ShaderNodeTexNoise", (-1150, 250))
    g.set(wear_n, Scale=60.0, Detail=10.0, Roughness=0.7)
    g.link(coord.outputs["Object"], wear_n.inputs["Vector"])
    wear_raw = g.math((-900, 400), "MULTIPLY", edge.outputs["Color"], wear_n.outputs["Fac"])
    wear = g.ramp((-700, 400), [(0.42, BLACK), (0.50, WHITE)], "EASE")  # patchy, not a solid band
    g.link(wear_raw.outputs[0], wear.inputs["Fac"])

    g.begin_frame("Base + Metal + Roughness", FRAME_COLORS["color"])
    base = g.mix((-200, 500), "RGBA", wear.outputs["Color"], hex_rgba("#1D2024"), hex_rgba("#9AA0A8"))
    metal = g.mix((-200, 250), "FLOAT", wear.outputs["Color"], 0.0, 0.85)
    rough = g.mix((-200, 0), "FLOAT", wear.outputs["Color"], 0.58, 0.32)

    g.begin_frame("Micro-grain", FRAME_COLORS["bump"])
    grain = g.node("ShaderNodeTexNoise", (-900, -400))
    g.set(grain, Scale=190.0, Detail=6.0)
    g.link(coord.outputs["Object"], grain.inputs["Vector"])
    bump = g.node("ShaderNodeBump", (-200, -400))
    g.set(bump, Strength=0.07, Distance=0.0005)
    g.link(grain.outputs["Fac"], bump.inputs["Height"])

    g.link(base, bsdf.inputs["Base Color"])
    g.link(metal, bsdf.inputs["Metallic"])
    g.link(rough, bsdf.inputs["Roughness"])
    g.link(bump.outputs["Normal"], bsdf.inputs["Normal"])
    g.set(bsdf, IOR=1.5)
    return mat


# ---------------------------------------------------------------------------
# SCENE + MAIN
# ---------------------------------------------------------------------------
def _beveled_block(name, size, location, bevel):
    """Box with its origin at the bottom face, beveled and subdivided so
    Pointiness picks up the edges."""
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=location)
    ob = bpy.context.active_object
    ob.name = name
    ob.scale = size
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    for v in ob.data.vertices:
        v.co.z += size[2] * 0.5
    bev = ob.modifiers.new("Bevel", "BEVEL")
    bev.width, bev.segments = bevel, 3
    sub = ob.modifiers.new("Subdiv", "SUBSURF")
    sub.levels = sub.render_levels = 2
    for mod in (bev.name, sub.name):
        bpy.ops.object.modifier_apply(modifier=mod)
    bpy.ops.object.shade_smooth()
    return ob


def spawn_meshes(cordura, hardware):
    pack = _beveled_block("TEST_Pack_Cordura", (0.30, 0.18, 0.90), (0.0, 0.0, 0.0), 0.02)
    buckle = _beveled_block("TEST_Buckle_Hardware", (0.08, 0.05, 0.025), (0.6, 0.0, 0.0), 0.003)
    for ob, mat in ((pack, cordura), (buckle, hardware)):
        ob.data.materials.append(mat)
        bpy.ops.object.select_all(action="DESELECT")
        ob.select_set(True)
        bpy.context.view_layer.objects.active = ob
        bpy.ops.object.mode_set(mode="EDIT")
        bpy.ops.mesh.select_all(action="SELECT")
        bpy.ops.uv.smart_project(angle_limit=math.radians(66.0), island_margin=0.02)
        bpy.ops.object.mode_set(mode="OBJECT")
    return pack, buckle


def main():
    opts = _cli_args()
    color = "coyote"
    if "--color" in sys.argv:
        color = sys.argv[sys.argv.index("--color") + 1]
        if color not in CORDURA_COLORS:
            raise SystemExit("--color must be one of %s" % ", ".join(CORDURA_COLORS))
    if bpy.context.object and bpy.context.object.mode != "OBJECT":
        bpy.ops.object.mode_set(mode="OBJECT")
    clear_scene()
    mats = [build_cordura(color), build_hardware()]
    spawn_meshes(*mats)
    bpy.context.scene.render.engine = "CYCLES"

    if opts["save"]:
        path = os.path.abspath(opts["save"])
        os.makedirs(os.path.dirname(path), exist_ok=True)
        bpy.ops.wm.save_as_mainfile(filepath=path)
        print("[bake] saved %s" % path)

    if opts["bake"]:
        files = bake_pbr_to_godot(output_dir="//godot_gear_textures/",
                                  size=opts["size"], samples=opts["samples"],
                                  materials=mats, neutralize=GEAR_NEUTRALIZE)
        print("[bake] %d textures written" % len(files))
        if opts["save"]:
            bpy.ops.wm.save_mainfile()


if __name__ == "__main__":
    main()

"""Tactical PBR material kit: builds four combat-weathered procedural materials
on Principled BSDF (Blender 4.x+ socket names, also valid in 5.x), puts them on
four preview spheres, and bakes albedo / roughness / normal PNGs for Godot 4.

Materials:
  MAT_Gunmetal_Anodized_Worn      parkerized steel, chipped bare edges, oil coat
  MAT_Ballistic_Concrete_Damaged  cracked, pitted concrete with rust run-off
  MAT_Carbon_Polymer_Knurled      polymer grip with a diamond knurl
  MAT_Asphalt_Rain_Puddles        gritty asphalt with mirror-flat puddles

Output (per material, 2048x2048, 8-bit PNG):
  <Name>_albedo.png     DIFFUSE color pass, sRGB
  <Name>_roughness.png  Non-Color
  <Name>_normal.png     Non-Color, tangent space, OpenGL (+Y) like Godot expects

Run headless (the .blend is saved first so "//" resolves next to it):
  blender -b --python tools/generate_tactical_pbr.py -- --save D:/scratch/tactical.blend
Without --save, an unsaved file's "//" resolves to the current directory.
Extra options after "--": --size 1024  --samples 16  --no-bake
"""
import math
import os
import sys

import bpy

MATERIAL_NAMES = (
    "MAT_Gunmetal_Anodized_Worn",
    "MAT_Ballistic_Concrete_Damaged",
    "MAT_Carbon_Polymer_Knurled",
    "MAT_Asphalt_Rain_Puddles",
)


# ---------------------------------------------------------------------------
# HELPERS
# ---------------------------------------------------------------------------
def srgb_to_linear(c):
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def hex_rgba(hex_str, scale=1.0):
    """'#1C1F24' -> linear RGBA tuple (node colors are scene-linear)."""
    h = hex_str.lstrip("#")
    rgb = [srgb_to_linear(int(h[i:i + 2], 16) / 255.0) * scale for i in (0, 2, 4)]
    return (rgb[0], rgb[1], rgb[2], 1.0)


def _socket(sockets, name):
    """Pick the enabled socket called `name` (Mix nodes have one per data type)."""
    for s in sockets:
        if s.name == name and s.enabled:
            return s
    raise KeyError(name)


class Graph:
    """Small wrapper that keeps node creation, framing and linking terse."""

    def __init__(self, mat):
        mat.use_nodes = True
        self.nt = mat.node_tree
        self.nodes = self.nt.nodes
        self.nodes.clear()
        self.frame = None

    def begin_frame(self, label, color):
        fr = self.nodes.new("NodeFrame")
        fr.label = label
        fr.name = "FRAME_" + label.replace(" ", "_")
        fr.use_custom_color = True
        fr.color = color
        fr.label_size = 20
        self.frame = fr
        return fr

    def node(self, bl_idname, loc, **props):
        n = self.nodes.new(bl_idname)
        if self.frame is not None:
            n.parent = self.frame
        n.location = loc
        for k, v in props.items():
            setattr(n, k, v)
        return n

    def link(self, out_socket, in_socket):
        self.nt.links.new(out_socket, in_socket)

    @staticmethod
    def set(node, **inputs):
        for k, v in inputs.items():
            node.inputs[k.replace("_", " ")].default_value = v
        return node

    # --- common building blocks -------------------------------------------
    def ramp(self, loc, stops, interp="LINEAR"):
        """stops: [(position, (r,g,b,a)), ...] - exactly the stops given."""
        n = self.node("ShaderNodeValToRGB", loc)
        cr = n.color_ramp
        cr.interpolation = interp
        while len(cr.elements) > len(stops):
            cr.elements.remove(cr.elements[-1])
        while len(cr.elements) < len(stops):
            cr.elements.new(0.5)
        for el, (pos, col) in zip(cr.elements, stops):
            el.position = pos
            el.color = col
        return n

    def math(self, loc, op, a=None, b=None, c=None, clamp=False):
        n = self.node("ShaderNodeMath", loc, operation=op, use_clamp=clamp)
        for i, v in enumerate((a, b, c)):
            if v is None:
                continue
            if isinstance(v, bpy.types.NodeSocket):
                self.link(v, n.inputs[i])
            else:
                n.inputs[i].default_value = v
        return n

    def mix(self, loc, data_type, fac, a, b, blend="MIX", clamp_result=False):
        n = self.node("ShaderNodeMix", loc, data_type=data_type, blend_type=blend,
                      clamp_result=clamp_result)
        for name, v in (("Factor", fac), ("A", a), ("B", b)):
            s = _socket(n.inputs, name)
            if isinstance(v, bpy.types.NodeSocket):
                self.link(v, s)
            else:
                s.default_value = v
        return _socket(n.outputs, "Result")  # mix() returns its Result socket

    def map_range(self, loc, value, from_min, from_max, to_min, to_max, clamp=True):
        n = self.node("ShaderNodeMapRange", loc, clamp=clamp)
        self.link(value, n.inputs["Value"])
        self.set(n, From_Min=from_min, From_Max=from_max, To_Min=to_min, To_Max=to_max)
        return n

    def output(self, loc_x=1600):
        self.frame = None
        bsdf = self.node("ShaderNodeBsdfPrincipled", (loc_x, 0))
        out = self.node("ShaderNodeOutputMaterial", (loc_x + 400, 0))
        self.link(bsdf.outputs["BSDF"], out.inputs["Surface"])
        return bsdf


BLACK = (0.0, 0.0, 0.0, 1.0)
WHITE = (1.0, 1.0, 1.0, 1.0)
FRAME_COLORS = {
    "mask": (0.25, 0.18, 0.12),
    "color": (0.14, 0.20, 0.28),
    "rough": (0.16, 0.24, 0.16),
    "bump": (0.26, 0.14, 0.24),
}


# ---------------------------------------------------------------------------
# 1. GUNMETAL - parkerized steel, chipped to bare metal on sharp edges
# ---------------------------------------------------------------------------
def build_gunmetal():
    mat = bpy.data.materials.new("MAT_Gunmetal_Anodized_Worn")
    g = Graph(mat)
    bsdf = g.output()

    g.begin_frame("Edge Wear Mask", FRAME_COLORS["mask"])
    coord = g.node("ShaderNodeTexCoord", (-1400, 300))
    geo = g.node("ShaderNodeNewGeometry", (-1400, 600))
    ao = g.node("ShaderNodeAmbientOcclusion", (-1400, 900), samples=16)
    g.set(ao, Distance=0.12)
    # Exposure term: open areas keep full pointiness, occluded ones are damped,
    # so only convex AND exposed edges wear through.
    exposure = g.math((-1150, 900), "MULTIPLY_ADD", ao.outputs["AO"], 0.5, 0.5)
    edge = g.math((-950, 700), "MULTIPLY", geo.outputs["Pointiness"], exposure.outputs[0])
    edge_ramp = g.ramp((-750, 700), [(0.48, BLACK), (0.56, WHITE)], "EASE")
    g.link(edge.outputs[0], edge_ramp.inputs["Fac"])
    chip_noise = g.node("ShaderNodeTexNoise", (-750, 400))
    g.set(chip_noise, Scale=85.0, Detail=12.0, Roughness=0.75)
    g.link(coord.outputs["Object"], chip_noise.inputs["Vector"])
    chips = g.math((-480, 600), "MULTIPLY", edge_ramp.outputs["Color"], chip_noise.outputs["Fac"])
    # Hard paint-break threshold so the wear reads as chips, not a gradient.
    wear = g.ramp((-300, 600), [(0.30, BLACK), (0.36, WHITE)], "EASE")
    g.link(chips.outputs[0], wear.inputs["Fac"])
    grime = g.ramp((-750, 1000), [(0.55, WHITE), (0.95, BLACK)], "EASE")
    g.link(ao.outputs["AO"], grime.inputs["Fac"])

    g.begin_frame("Base Color + Metal", FRAME_COLORS["color"])
    base = g.mix((300, 500), "RGBA", wear.outputs["Color"], hex_rgba("#1C1F24"), hex_rgba("#8C929A"))
    metal = g.mix((300, 250), "FLOAT", wear.outputs["Color"], 0.6, 1.0)

    g.begin_frame("Roughness", FRAME_COLORS["rough"])
    rough_wear = g.mix((300, 0), "FLOAT", wear.outputs["Color"], 0.48, 0.22)
    # Grime minus wear: freshly chipped edges stay clean.
    grime_free = g.math((300, -200), "SUBTRACT", grime.outputs["Color"], wear.outputs["Color"], clamp=True)
    rough = g.mix((550, -100), "FLOAT", grime_free.outputs[0], rough_wear, 0.62)

    g.begin_frame("Brushed Grain Micro-Bump", FRAME_COLORS["bump"])
    mapping = g.node("ShaderNodeMapping", (-750, -500))
    mapping.inputs["Scale"].default_value = (1.0, 18.0, 18.0)  # 1:18 stretch -> grain runs along X
    g.link(coord.outputs["Object"], mapping.inputs["Vector"])
    grain = g.node("ShaderNodeTexNoise", (-500, -500))
    g.set(grain, Scale=140.0, Detail=4.0)
    g.link(mapping.outputs["Vector"], grain.inputs["Vector"])
    bump = g.node("ShaderNodeBump", (300, -500))
    g.set(bump, Strength=0.06, Distance=0.002)
    g.link(grain.outputs["Fac"], bump.inputs["Height"])

    g.link(base, bsdf.inputs["Base Color"])
    g.link(metal, bsdf.inputs["Metallic"])
    g.link(rough, bsdf.inputs["Roughness"])
    g.link(bump.outputs["Normal"], bsdf.inputs["Normal"])
    g.set(bsdf, IOR=1.5, Coat_Weight=0.15, Coat_Roughness=0.18)
    return mat


# ---------------------------------------------------------------------------
# 2. CONCRETE - cracked, pitted, with damp aggregate and rust run-off at the base
# ---------------------------------------------------------------------------
def build_concrete():
    mat = bpy.data.materials.new("MAT_Ballistic_Concrete_Damaged")
    g = Graph(mat)
    bsdf = g.output()

    g.begin_frame("Height Streak Masks", FRAME_COLORS["mask"])
    coord = g.node("ShaderNodeTexCoord", (-1600, 200))
    sep = g.node("ShaderNodeSeparateXYZ", (-1350, 600))
    g.link(coord.outputs["Generated"], sep.inputs["Vector"])
    # 1 at Z=0 m, fading to 0 at Z=0.8 m (Generated Z spans the 1 m sphere).
    buildup = g.map_range((-1150, 600), sep.outputs["Z"], 0.0, 0.8, 1.0, 0.0)
    streak_map = g.node("ShaderNodeMapping", (-1350, 300))
    streak_map.inputs["Scale"].default_value = (22.0, 22.0, 1.2)  # long vertical drips
    g.link(coord.outputs["Object"], streak_map.inputs["Vector"])
    streak_noise = g.node("ShaderNodeTexNoise", (-1150, 300))
    g.set(streak_noise, Scale=4.0, Detail=6.0, Roughness=0.6)
    g.link(streak_map.outputs["Vector"], streak_noise.inputs["Vector"])
    streak_ramp = g.ramp((-950, 300), [(0.45, BLACK), (0.62, WHITE)])
    g.link(streak_noise.outputs["Fac"], streak_ramp.inputs["Fac"])
    rust = g.math((-700, 450), "MULTIPLY", streak_ramp.outputs["Color"], buildup.outputs["Result"], clamp=True)

    g.begin_frame("Cracks + Pitting", FRAME_COLORS["bump"])
    pit_noise = g.node("ShaderNodeTexNoise", (-1150, -200))
    g.set(pit_noise, Scale=14.0, Detail=15.0, Distortion=0.4)
    g.link(coord.outputs["Object"], pit_noise.inputs["Vector"])
    # Warp the crack cells a little so the edges wander like real fractures.
    warp = g.mix((-950, -450), "VECTOR", 0.04, coord.outputs["Object"], pit_noise.outputs["Color"])
    voro = g.node("ShaderNodeTexVoronoi", (-750, -450), feature="DISTANCE_TO_EDGE")
    g.set(voro, Scale=28.0)
    g.link(warp, voro.inputs["Vector"])
    crack = g.ramp((-550, -450), [(0.0, BLACK), (0.05, WHITE)])
    g.link(voro.outputs["Distance"], crack.inputs["Fac"])
    bump_cracks = g.node("ShaderNodeBump", (-300, -450))
    g.set(bump_cracks, Strength=0.35, Distance=0.015)
    g.link(crack.outputs["Color"], bump_cracks.inputs["Height"])
    bump_pits = g.node("ShaderNodeBump", (-100, -250))
    g.set(bump_pits, Strength=0.35, Distance=0.015)
    g.link(pit_noise.outputs["Fac"], bump_pits.inputs["Height"])
    g.link(bump_cracks.outputs["Normal"], bump_pits.inputs["Normal"])

    g.begin_frame("Base Color", FRAME_COLORS["color"])
    aggregate = g.ramp((-550, 100), [(0.42, BLACK), (0.62, WHITE)])
    g.link(pit_noise.outputs["Fac"], aggregate.inputs["Fac"])
    c1 = g.mix((0, 300), "RGBA", aggregate.outputs["Color"], hex_rgba("#52565B"), hex_rgba("#2B2E33"))
    c2 = g.mix((250, 300), "RGBA", rust.outputs[0], c1, hex_rgba("#3B2D24"))
    crack_dark = g.math((0, 50), "SUBTRACT", 1.0, crack.outputs["Color"])
    scale_dark = g.math((250, 50), "MULTIPLY", crack_dark.outputs[0], 0.55)
    c3 = g.mix((500, 300), "RGBA", scale_dark.outputs[0], c2, (0.0, 0.0, 0.0, 1.0))

    g.begin_frame("Roughness", FRAME_COLORS["rough"])
    agg_damp = g.math((250, -100), "MULTIPLY", aggregate.outputs["Color"], 0.45)
    damp = g.math((500, -100), "MAXIMUM", rust.outputs[0], agg_damp.outputs[0])
    rough = g.map_range((750, -100), damp.outputs[0], 0.0, 1.0, 0.94, 0.68)

    g.link(c3, bsdf.inputs["Base Color"])
    g.link(rough.outputs["Result"], bsdf.inputs["Roughness"])
    g.link(bump_pits.outputs["Normal"], bsdf.inputs["Normal"])
    g.set(bsdf, Metallic=0.0, IOR=1.5)
    return mat


# ---------------------------------------------------------------------------
# 3. CARBON POLYMER - diamond knurl from two crossed diagonal wave bands
# ---------------------------------------------------------------------------
def build_carbon_polymer():
    mat = bpy.data.materials.new("MAT_Carbon_Polymer_Knurled")
    g = Graph(mat)
    bsdf = g.output()

    g.begin_frame("Diamond Knurl", FRAME_COLORS["bump"])
    coord = g.node("ShaderNodeTexCoord", (-1400, 0))
    waves = []
    for i, angle in enumerate((45.0, -45.0)):
        m = g.node("ShaderNodeMapping", (-1150, 250 - i * 450))
        m.inputs["Rotation"].default_value = (0.0, 0.0, math.radians(angle))
        g.link(coord.outputs["UV"], m.inputs["Vector"])
        w = g.node("ShaderNodeTexWave", (-900, 250 - i * 450),
                   wave_type="BANDS", bands_direction="DIAGONAL", wave_profile="TRI")
        g.set(w, Scale=95.0, Distortion=0.0)
        g.link(m.outputs["Vector"], w.inputs["Vector"])
        waves.append(w)
    # min() of two crossed triangle waves = a field of four-sided pyramids.
    knurl = g.math((-650, 0), "MINIMUM", waves[0].outputs["Fac"], waves[1].outputs["Fac"])
    bump = g.node("ShaderNodeBump", (300, -400))
    g.set(bump, Strength=0.22, Distance=0.004)
    g.link(knurl.outputs[0], bump.inputs["Height"])

    g.begin_frame("Base Color", FRAME_COLORS["color"])
    grooves = g.ramp((-400, 300), [(0.15, BLACK), (0.6, WHITE)], "EASE")
    g.link(knurl.outputs[0], grooves.inputs["Fac"])
    base = g.mix((300, 400), "RGBA", grooves.outputs["Color"],
                 hex_rgba("#141619", 0.7), hex_rgba("#141619"))

    g.begin_frame("Roughness", FRAME_COLORS["rough"])
    # Grip tips are polished by hands (0.45); grooves collect dust (0.68).
    rough = g.mix((300, 100), "FLOAT", grooves.outputs["Color"], 0.68, 0.45)

    g.link(base, bsdf.inputs["Base Color"])
    g.link(rough, bsdf.inputs["Roughness"])
    g.link(bump.outputs["Normal"], bsdf.inputs["Normal"])
    g.set(bsdf, Metallic=0.0, IOR=1.46)
    return mat


# ---------------------------------------------------------------------------
# 4. ASPHALT - gritty road surface with flat, mirror-like rain puddles
# ---------------------------------------------------------------------------
def build_asphalt():
    mat = bpy.data.materials.new("MAT_Asphalt_Rain_Puddles")
    g = Graph(mat)
    bsdf = g.output()

    g.begin_frame("Grit", FRAME_COLORS["bump"])
    coord = g.node("ShaderNodeTexCoord", (-1400, 0))
    voro = g.node("ShaderNodeTexVoronoi", (-1150, 0), feature="F1")
    g.set(voro, Scale=160.0, Randomness=1.0)
    g.link(coord.outputs["Object"], voro.inputs["Vector"])
    stone = g.ramp((-900, 0), [(0.0, WHITE), (0.75, BLACK)], "EASE")
    g.link(voro.outputs["Distance"], stone.inputs["Fac"])
    tint = g.node("ShaderNodeSeparateColor", (-900, -300))
    g.link(voro.outputs["Color"], tint.inputs["Color"])
    stone_var = g.math((-650, -100), "MULTIPLY", stone.outputs["Color"], tint.outputs["Red"])

    g.begin_frame("Puddle Mask", FRAME_COLORS["mask"])
    pud_noise = g.node("ShaderNodeTexNoise", (-1150, 500))
    g.set(pud_noise, Scale=2.2, Detail=4.0)
    g.link(coord.outputs["Object"], pud_noise.inputs["Vector"])
    puddle = g.ramp((-900, 500), [(0.46, BLACK), (0.51, WHITE)])
    g.link(pud_noise.outputs["Fac"], puddle.inputs["Fac"])

    g.begin_frame("Base Color", FRAME_COLORS["color"])
    dry = g.mix((-200, 400), "RGBA", stone_var.outputs[0],
                hex_rgba("#181A1D", 0.85), hex_rgba("#181A1D", 1.6))
    # Puddles: darken the base color by 40%.
    wet = g.mix((100, 400), "RGBA", puddle.outputs["Color"], dry, (0.6, 0.6, 0.6, 1.0), "MULTIPLY")

    g.begin_frame("Roughness", FRAME_COLORS["rough"])
    dry_rough = g.map_range((-200, 100), stone_var.outputs[0], 0.0, 1.0, 0.95, 0.82)
    rough = g.mix((100, 100), "FLOAT", puddle.outputs["Color"], dry_rough.outputs["Result"], 0.03)

    g.begin_frame("Normal (flat in puddles)", FRAME_COLORS["bump"])
    # Bump strength fades to 0 under water, so the baked tangent normal is
    # exactly (0.5, 0.5, 1.0) wherever the puddle mask is 1.
    dryness = g.math((-200, -300), "SUBTRACT", 1.0, puddle.outputs["Color"], clamp=True)
    strength = g.math((0, -300), "MULTIPLY", dryness.outputs[0], 0.3)
    bump = g.node("ShaderNodeBump", (250, -300))
    g.set(bump, Distance=0.004)
    g.link(strength.outputs[0], bump.inputs["Strength"])
    g.link(stone_var.outputs[0], bump.inputs["Height"])

    g.link(wet, bsdf.inputs["Base Color"])
    g.link(rough, bsdf.inputs["Roughness"])
    g.link(bump.outputs["Normal"], bsdf.inputs["Normal"])
    g.set(bsdf, Metallic=0.0, IOR=1.5)
    return mat


# ---------------------------------------------------------------------------
# SCENE
# ---------------------------------------------------------------------------
def clear_scene():
    for ob in list(bpy.data.objects):
        bpy.data.objects.remove(ob, do_unlink=True)
    for coll in (bpy.data.meshes, bpy.data.materials, bpy.data.images):
        for block in list(coll):
            if block.users == 0 or coll is bpy.data.materials:
                coll.remove(block)


def spawn_spheres(materials):
    spheres = []
    for i, mat in enumerate(materials):
        bpy.ops.mesh.primitive_uv_sphere_add(segments=64, ring_count=32, radius=0.5,
                                             location=(i * 1.5, 0.0, 0.0))
        ob = bpy.context.active_object
        ob.name = "PBR_" + mat.name[4:]
        ob.data.materials.append(mat)
        bpy.ops.object.shade_smooth()
        bpy.ops.object.mode_set(mode="EDIT")
        bpy.ops.mesh.select_all(action="SELECT")
        bpy.ops.uv.smart_project(angle_limit=math.radians(66.0), island_margin=0.02)
        bpy.ops.object.mode_set(mode="OBJECT")
        spheres.append(ob)
    return spheres


# ---------------------------------------------------------------------------
# BAKING
# ---------------------------------------------------------------------------
def _setup_cycles(samples):
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.samples = samples
    scene.cycles.device = "CPU"
    try:
        prefs = bpy.context.preferences.addons["cycles"].preferences
    except KeyError:
        print("[bake] Cycles add-on prefs unavailable, using CPU")
        return "CPU"
    for backend in ("OPTIX", "CUDA", "HIP", "ONEAPI", "METAL"):
        try:
            prefs.compute_device_type = backend
        except TypeError:
            continue  # backend not compiled into this build
        prefs.get_devices()
        gpus = [d for d in prefs.devices if d.type == backend]
        if gpus:
            for d in prefs.devices:
                d.use = d.type == backend
            scene.cycles.device = "GPU"
            print("[bake] GPU via %s: %s" % (backend, ", ".join(d.name for d in gpus)))
            return backend
    prefs.compute_device_type = "NONE"
    print("[bake] no GPU found, using CPU")
    return "CPU"


def _material_object(mat, objects):
    for ob in objects:
        if ob.type == "MESH" and any(s.material == mat for s in ob.material_slots):
            return ob
    return None


# Principled inputs forced to 0 while baking a pass, so the PNG holds the
# value Godot wants: DIFFUSE color is black on metals unless Metallic=0, and
# Cycles folds the clear coat into the ROUGHNESS pass (Godot has its own
# clearcoat, so the map must stay the base-layer roughness).
NEUTRALIZE = {
    "albedo": ("Metallic", "Coat Weight"),
    "roughness": ("Coat Weight",),
}


def _neutralize(mat, socket_names):
    """Temporarily unlink the given Principled inputs and set them to 0, or to
    v for a (name, v) entry. Returns a restore callback."""
    nt = mat.node_tree
    saved = []
    for n in nt.nodes:
        if n.bl_idname != "ShaderNodeBsdfPrincipled":
            continue
        for entry in socket_names:
            name, value = entry if isinstance(entry, tuple) else (entry, 0.0)
            sock = n.inputs[name]
            src = [l.from_socket for l in sock.links]
            saved.append((sock, src, sock.default_value))
            for l in list(sock.links):
                nt.links.remove(l)
            sock.default_value = value

    def restore():
        for sock, src, val in saved:
            sock.default_value = val
            for s in src:
                nt.links.new(s, sock)
    return restore


# suffix, bake type, colorspace, extra operator kwargs
PASSES = (
    ("albedo", "DIFFUSE", "sRGB", {"pass_filter": {"COLOR"}}),
    ("roughness", "ROUGHNESS", "Non-Color", {}),
    ("normal", "NORMAL", "Non-Color", {"normal_space": "TANGENT", "normal_r": "POS_X",
                                       "normal_g": "POS_Y", "normal_b": "POS_Z"}),
)
# Optional emission color map; neutralize "Emission Strength" to 1.0 for it so
# the PNG holds the color and the strength becomes Godot's emission energy.
EMISSION_PASS = ("emission", "EMIT", "sRGB", {})


def bake_pbr_to_godot(output_dir="//godot_textures/", size=2048, samples=32, materials=None,
                      neutralize=None, passes=PASSES):
    """Bake albedo / roughness / normal PNGs for every material in `materials`
    (default: the four tactical materials) from the object that wears it.
    `neutralize` maps a pass suffix to the Principled inputs zeroed while it
    bakes (default: NEUTRALIZE); `passes` lists the maps to bake (default: PASSES)."""
    if neutralize is None:
        neutralize = NEUTRALIZE
    out_dir = bpy.path.abspath(output_dir)
    if output_dir.startswith("//") and not bpy.data.filepath:
        out_dir = os.path.join(os.getcwd(), output_dir[2:])
        print("[bake] .blend not saved, '//' -> %s" % os.getcwd())
    os.makedirs(out_dir, exist_ok=True)

    scene = bpy.context.scene
    _setup_cycles(samples)
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_depth = "8"
    scene.render.bake.margin = 16
    scene.render.bake.use_clear = True

    if materials is None:
        materials = [bpy.data.materials[n] for n in MATERIAL_NAMES if n in bpy.data.materials]

    written = []
    for mat in materials:
        ob = _material_object(mat, scene.objects)
        if ob is None:
            print("[bake] skip %s: no object uses it" % mat.name)
            continue
        bpy.ops.object.select_all(action="DESELECT")
        ob.select_set(True)
        bpy.context.view_layer.objects.active = ob

        nt = mat.node_tree
        target = nt.nodes.new("ShaderNodeTexImage")
        target.name = target.label = "BAKE_TARGET"
        target.location = (2400, -400)
        for suffix, bake_type, colorspace, kwargs in passes:
            name = "%s_%s" % (mat.name, suffix)
            old = bpy.data.images.get(name)
            if old:
                bpy.data.images.remove(old)
            img = bpy.data.images.new(name, size, size, alpha=False, float_buffer=False)
            img.colorspace_settings.name = colorspace
            target.image = img
            for n in nt.nodes:
                n.select = False
            target.select = True
            nt.nodes.active = target

            restore = _neutralize(mat, neutralize.get(suffix, ()))
            try:
                bpy.ops.object.bake(type=bake_type, margin=16, use_clear=True, **kwargs)
            finally:
                restore()

            path = os.path.join(out_dir, name + ".png")
            img.filepath_raw = path
            img.file_format = "PNG"
            img.save()
            written.append(path)
            print("Exported %s" % path)
        nt.nodes.remove(target)
    return written


# ---------------------------------------------------------------------------
# MAIN
# ---------------------------------------------------------------------------
def _cli_args():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    opts = {"save": None, "size": 2048, "samples": 32, "bake": True}
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--save":
            opts["save"] = argv[i + 1]; i += 1
        elif a == "--size":
            opts["size"] = int(argv[i + 1]); i += 1
        elif a == "--samples":
            opts["samples"] = int(argv[i + 1]); i += 1
        elif a == "--no-bake":
            opts["bake"] = False
        i += 1
    return opts


def main():
    opts = _cli_args()
    if bpy.context.object and bpy.context.object.mode != "OBJECT":
        bpy.ops.object.mode_set(mode="OBJECT")
    clear_scene()
    mats = [build_gunmetal(), build_concrete(), build_carbon_polymer(), build_asphalt()]
    spawn_spheres(mats)
    bpy.context.scene.render.engine = "CYCLES"

    if opts["save"]:
        path = os.path.abspath(opts["save"])
        os.makedirs(os.path.dirname(path), exist_ok=True)
        bpy.ops.wm.save_as_mainfile(filepath=path)
        print("[bake] saved %s" % path)

    if opts["bake"]:
        files = bake_pbr_to_godot(output_dir="//godot_textures/",
                                  size=opts["size"], samples=opts["samples"])
        print("[bake] %d textures written" % len(files))
        if opts["save"]:
            bpy.ops.wm.save_mainfile()


if __name__ == "__main__":
    main()

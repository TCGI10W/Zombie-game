"""Build modular CoD:MW-grade 3D tactical masks and crisp LED matrix textures.

Generates:
  1) 5 crisp 512x256 LED dot-matrix emission maps in ``assets/textures/``:
       visor_led_smirk.png, visor_led_skull.png, visor_led_xeyes.png,
       visor_led_angry.png, visor_led_target.png
     White LED dots on pure black background so Godot ``EMISSION_OP_MULTIPLY``
     tints ONLY the lit pixels cleanly with zero background washout.
  2) 3 contoured 3D mask GLBs in ``assets/models/masks/`` (modeled facing -Y in
     Blender = +Z in glTF, origin at eye-line / nose-bridge front contact point):
       mask_ballistic_visor.glb, mask_wraith_skull.glb, mask_oni_fang.glb
  3) Contact sheet ``scratch/mw_masks_sheet.png`` for visual verification.

Usage:
    "D:/blender.exe" -b --factory-startup -P tools/build_operator_masks.py
"""

import math
import os
import bmesh
import bpy
import numpy as np
from mathutils import Euler, Matrix, Vector

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
TEX_DIR = os.path.join(REPO_ROOT, "assets", "textures")
MASK_DIR = os.path.join(REPO_ROOT, "assets", "models", "masks")
SHEET_OUT = (
    r"C:\Users\NDS\.gemini\antigravity\brain\de2eab70-0cab-4574-87e8-39b45999f86f"
    r"\scratch\mw_masks_sheet.png"
)


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    for db in (bpy.data.objects, bpy.data.meshes, bpy.data.materials, bpy.data.images, bpy.data.lights, bpy.data.cameras):
        for item in list(db):
            try:
                db.remove(item)
            except Exception:
                pass


def save_np_png(arr_rgb, path):
    """Save (H, W, 3) float32 [0..1] top-down image to PNG via Blender Image."""
    h, w, _ = arr_rgb.shape
    flipped = np.flipud(np.clip(arr_rgb, 0.0, 1.0))
    rgba = np.ones((h, w, 4), dtype=np.float32)
    rgba[:, :, :3] = flipped
    img = bpy.data.images.new(os.path.basename(path), width=w, height=h, alpha=True)
    img.colorspace_settings.name = "sRGB"
    img.pixels.foreach_set(rgba.ravel())
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.filepath_raw = path
    img.file_format = "PNG"
    img.save()
    return path


def render_led_matrix(grid, w=512, h=256):
    """Convert a coarse binary LED grid (rows x cols) into a crisp glowing dot-matrix."""
    rows, cols = grid.shape
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    # Map pixel center to fractional cell coordinate inside a generous margin
    pad_x = w * 0.08
    pad_y = h * 0.12
    cell_w = (w - 2.0 * pad_x) / cols
    cell_h = (h - 2.0 * pad_y) / rows

    out = np.zeros((h, w), dtype=np.float32)
    cy_all = pad_y + (np.arange(rows, dtype=np.float32) + 0.5) * cell_h
    cx_all = pad_x + (np.arange(cols, dtype=np.float32) + 0.5) * cell_w
    rad = min(cell_w, cell_h) * 0.36

    # Subtle unlit dot grid floor (very faint 0.015 only near cells, 0 elsewhere so multiply stays black)
    for r in range(rows):
        dy = (yy - cy_all[r]) / rad
        dy2 = dy * dy
        if np.min(dy2) > 9.0:
            continue
        for c in range(cols):
            val = float(grid[r, c])
            if val <= 0.01:
                continue
            dx = (xx - cx_all[c]) / rad
            d2 = dx * dx + dy2
            core = np.clip(1.0 - np.maximum(0.0, np.sqrt(d2) - 0.52) / 0.35, 0.0, 1.0)
            halo = 0.28 * np.exp(-d2 * 0.45)
            out = np.maximum(out, val * np.clip(core + halo, 0.0, 1.0))

    rgb = np.stack([out, out, out], axis=-1)
    return rgb


def generate_led_textures():
    """Generate all 5 512x256 white-on-black LED matrix textures."""
    R, C = 16, 32

    def new_grid():
        return np.zeros((R, C), dtype=np.float32)

    def box(g, r0, r1, c0, c1, val=1.0):
        g[max(0, r0):min(R, r1), max(0, c0):min(C, c1)] = val

    def line(g, r0, c0, r1, c1, val=1.0, thick=1):
        steps = max(abs(r1 - r0), abs(c1 - c0), 1) * 2
        for i in range(steps + 1):
            t = i / steps
            r = int(round(r0 + (r1 - r0) * t))
            c = int(round(c0 + (c1 - c0) * t))
            for dr in range(-thick + 1, thick):
                for dc in range(-thick + 1, thick):
                    if 0 <= r + dr < R and 0 <= c + dc < C:
                        g[r + dr, c + dc] = max(g[r + dr, c + dc], val)

    # 1) visor_led_smirk: Winking chevron '^' eye + fierce cyber lens + angled smirk + ticks
    g = new_grid()
    line(g, 5, 5, 3, 8, 1.0)
    line(g, 3, 8, 5, 11, 1.0)
    line(g, 6, 5, 4, 8, 0.7)
    line(g, 4, 8, 6, 11, 0.7)
    # Right cyber wedge eye
    box(g, 3, 6, 20, 26, 1.0)
    box(g, 4, 5, 22, 24, 0.2)
    # Smirk mouth
    line(g, 11, 8, 12, 19, 1.0)
    line(g, 12, 19, 9, 25, 1.0)
    line(g, 12, 8, 13, 19, 0.65)
    # Telemetry corner ticks
    g[1, 1:4] = 0.6; g[2, 1] = 0.6
    g[1, 28:31] = 0.6; g[2, 30] = 0.6
    save_np_png(render_led_matrix(g), os.path.join(TEX_DIR, "visor_led_smirk.png"))

    # 2) visor_led_skull: Pixel skull hollow sockets, nasal wedge, stitched teeth
    g = new_grid()
    box(g, 2, 7, 5, 12, 1.0)
    box(g, 3, 6, 7, 10, 0.0)
    box(g, 2, 7, 20, 27, 1.0)
    box(g, 3, 6, 22, 25, 0.0)
    # Nasal bridge
    line(g, 6, 15, 8, 14, 0.9)
    line(g, 6, 16, 8, 17, 0.9)
    # Jaw grille & teeth
    box(g, 10, 11, 8, 24, 0.85)
    box(g, 13, 14, 8, 24, 0.85)
    for col in (9, 12, 15, 18, 21):
        box(g, 10, 14, col, col + 1, 1.0)
    save_np_png(render_led_matrix(g), os.path.join(TEX_DIR, "visor_led_skull.png"))

    # 3) visor_led_xeyes: Glitch X   X eyes + stitched grimace
    g = new_grid()
    line(g, 2, 5, 7, 11, 1.0)
    line(g, 7, 5, 2, 11, 1.0)
    line(g, 2, 20, 7, 26, 1.0)
    line(g, 7, 20, 2, 26, 1.0)
    box(g, 11, 12, 7, 25, 1.0)
    for c in range(8, 25, 3):
        box(g, 10, 13, c, c + 1, 0.95)
    save_np_png(render_led_matrix(g), os.path.join(TEX_DIR, "visor_led_xeyes.png"))

    # 4) visor_led_angry: Fierce slanted visor brows + menacing fang teeth
    g = new_grid()
    line(g, 2, 4, 5, 12, 1.0)
    line(g, 3, 4, 6, 12, 1.0)
    line(g, 5, 19, 2, 27, 1.0)
    line(g, 6, 19, 3, 27, 1.0)
    # Pupil slit glow
    box(g, 6, 7, 7, 11, 0.75)
    box(g, 6, 7, 21, 25, 0.75)
    # Fang bar mouth
    box(g, 11, 12, 8, 24, 1.0)
    line(g, 11, 9, 14, 11, 1.0)
    line(g, 11, 22, 14, 20, 1.0)
    for col in (13, 15, 17, 19):
        box(g, 12, 14, col, col + 1, 0.85)
    save_np_png(render_led_matrix(g), os.path.join(TEX_DIR, "visor_led_angry.png"))

    # 5) visor_led_target: Sniper ballistic reticle over left eye + rangefinder bars
    g = new_grid()
    # Left reticle ring
    for dr in range(-4, 5):
        for dc in range(-4, 5):
            d = math.hypot(dr, dc)
            if 2.6 <= d <= 3.9:
                g[5 + dr, 9 + dc] = 1.0
    line(g, 5, 4, 5, 14, 0.9)
    line(g, 1, 9, 9, 9, 0.9)
    g[5, 9] = 1.0
    # Right rangefinder HUD bars
    box(g, 3, 4, 20, 27, 0.95)
    box(g, 5, 6, 20, 25, 0.75)
    box(g, 7, 8, 20, 28, 0.95)
    # Bottom range scale
    box(g, 12, 13, 10, 22, 0.85)
    for c in (10, 14, 18, 21):
        box(g, 11, 14, c, c + 1, 1.0)
    save_np_png(render_led_matrix(g), os.path.join(TEX_DIR, "visor_led_target.png"))
    print("Generated 5 LED matrix textures in", TEX_DIR)


def make_material(name, base_col=(0.06, 0.06, 0.07, 1.0), rough=0.4, met=0.2,
                  tex_prefix=None, emission_tex=None, emission_col=None, emission_str=0.0):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out_n = nt.nodes.new("ShaderNodeOutputMaterial")
    out_n.location = (380, 0)
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.location = (60, 0)
    bsdf.inputs["Base Color"].default_value = base_col
    bsdf.inputs["Roughness"].default_value = rough
    bsdf.inputs["Metallic"].default_value = met
    nt.links.new(bsdf.outputs["BSDF"], out_n.inputs["Surface"])

    if tex_prefix:
        al = os.path.join(TEX_DIR, f"{tex_prefix}_albedo.png")
        rg = os.path.join(TEX_DIR, f"{tex_prefix}_rough.png")
        nr = os.path.join(TEX_DIR, f"{tex_prefix}_normal.png")
        if os.path.exists(al):
            t = nt.nodes.new("ShaderNodeTexImage")
            t.image = bpy.data.images.load(al, check_existing=True)
            t.image.colorspace_settings.name = "sRGB"
            nt.links.new(t.outputs["Color"], bsdf.inputs["Base Color"])
        if os.path.exists(rg):
            t = nt.nodes.new("ShaderNodeTexImage")
            t.image = bpy.data.images.load(rg, check_existing=True)
            t.image.colorspace_settings.name = "Non-Color"
            nt.links.new(t.outputs["Color"], bsdf.inputs["Roughness"])
        if os.path.exists(nr):
            t = nt.nodes.new("ShaderNodeTexImage")
            t.image = bpy.data.images.load(nr, check_existing=True)
            t.image.colorspace_settings.name = "Non-Color"
            nm = nt.nodes.new("ShaderNodeNormalMap")
            nt.links.new(t.outputs["Color"], nm.inputs["Color"])
            nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])

    if emission_str > 0.0 and "Emission Strength" in bsdf.inputs:
        bsdf.inputs["Emission Strength"].default_value = emission_str
        if emission_tex and os.path.exists(emission_tex):
            et = nt.nodes.new("ShaderNodeTexImage")
            et.image = bpy.data.images.load(emission_tex, check_existing=True)
            et.image.colorspace_settings.name = "sRGB"
            if emission_col is not None:
                mul = nt.nodes.new("ShaderNodeMix")
                mul.data_type = "RGBA"
                mul.blend_type = "MULTIPLY"
                mul.inputs["Factor"].default_value = 1.0
                mul.inputs["B"].default_value = (emission_col[0], emission_col[1], emission_col[2], 1.0)
                nt.links.new(et.outputs["Color"], mul.inputs["A"])
                nt.links.new(mul.outputs["Result"], bsdf.inputs["Emission Color"])
            else:
                nt.links.new(et.outputs["Color"], bsdf.inputs["Emission Color"])
        elif emission_col is not None:
            bsdf.inputs["Emission Color"].default_value = (emission_col[0], emission_col[1], emission_col[2], 1.0)

    return mat


def add_curved_shell_mesh(name, mat, u_res=28, v_res=22, x_radius=0.088, z_top=0.046, z_bot=-0.095,
                          y_front=-0.008, y_back=0.088, chin_taper=0.38, thickness=0.0045,
                          bevel_depth=0.0, cylindrical_uv=True):
    """Build a solid curved face shell centered near nose/eye front (facing -Y -> +Z glTF)."""
    bm = bmesh.new()
    grid_front = []
    for j in range(v_res + 1):
        vf = j / v_res  # 0 at bottom, 1 at top
        z = z_bot + (z_top - z_bot) * vf
        # Narrow width softly down toward chin, full width around eyes/brow
        lower_t = max(0.0, (0.55 - vf) / 0.55)
        w_scale = 1.0 - chin_taper * (lower_t ** 1.65)
        row = []
        for i in range(u_res + 1):
            uf = i / u_res  # 0 at -X (viewer left), 1 at +X (viewer right)
            sn = (uf - 0.5) * 2.0  # -1..+1
            theta = sn * 1.18  # +/- 67.6 deg wrap around face
            x = math.sin(theta) / math.sin(1.18) * x_radius * w_scale
            # Wrap back +Y smoothly along head curvature + slight brow/nose protrusion
            wrap = 1.0 - math.cos(theta)
            v_bulge = 0.006 * math.sin(vf * math.pi)
            y = y_front + wrap * (y_back - y_front) - v_bulge + bevel_depth * (sn * sn) * 0.2
            row.append(bm.verts.new((x, y, z)))
        grid_front.append(row)

    uv_layer = bm.loops.layers.uv.new("UVMap")
    front_faces = []
    for j in range(v_res):
        for i in range(u_res):
            v00 = grid_front[j][i]
            v10 = grid_front[j][i + 1]
            v11 = grid_front[j + 1][i + 1]
            v01 = grid_front[j + 1][i]
            f = bm.faces.new((v00, v10, v11, v01))
            f.smooth = True
            front_faces.append(f)
            u0, u1 = i / u_res, (i + 1) / u_res
            v0, v1 = j / v_res, (j + 1) / v_res
            for loop, uv in zip(f.loops, ((u0, v0), (u1, v0), (u1, v1), (u0, v1))):
                loop[uv_layer].uv = uv

    # Solidify slightly inward (+Y) so silhouette edges have crisp armored thickness
    if thickness > 0.0:
        bm.normal_update()
        res = bmesh.ops.extrude_face_region(bm, geom=front_faces)
        ext_verts = [g for g in res["geom"] if isinstance(g, bmesh.types.BMVert)]
        for ev in ext_verts:
            # Push inward along local radial +Y
            ev.co += (ev.normal * -thickness)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    obj.data.materials.append(mat)
    bpy.context.collection.objects.link(obj)
    return obj


def build_mask_ballistic_visor():
    clear_scene()
    led_smirk = os.path.join(TEX_DIR, "visor_led_smirk.png")
    mat_screen = make_material(
        "MAT_Visor_Screen",
        base_col=(0.025, 0.032, 0.042, 1.0),
        rough=0.10,
        met=0.25,
        emission_tex=led_smirk,
        emission_col=(1.0, 0.54, 0.0),
        emission_str=3.0,
    )
    mat_frame = make_material(
        "MAT_Visor_Frame",
        base_col=(0.08, 0.09, 0.11, 1.0),
        rough=0.38,
        met=0.72,
    )
    mat_brow = make_material(
        "MAT_Mask_Holo_Brow",
        base_col=(1.0, 0.54, 0.0, 1.0),
        rough=0.18,
        met=0.10,
        emission_col=(1.0, 0.54, 0.0),
        emission_str=2.6,
    )

    objs = []
    # Main panoramic LED glass shield (brow +0.040 to jaw -0.092)
    lens = add_curved_shell_mesh(
        "Visor_Screen", mat_screen,
        u_res=32, v_res=20,
        x_radius=0.086, z_top=0.038, z_bot=-0.090,
        y_front=-0.008, y_back=0.086, chin_taper=0.34, thickness=0.004,
    )
    objs.append(lens)

    # Outer carbon/titanium armor bezel slightly behind/larger around perimeter
    frame_top = add_curved_shell_mesh(
        "Visor_BrowFrame", mat_frame,
        u_res=24, v_res=4,
        x_radius=0.091, z_top=0.048, z_bot=0.034,
        y_front=-0.012, y_back=0.094, chin_taper=0.0, thickness=0.008,
    )
    frame_chin = add_curved_shell_mesh(
        "Visor_ChinGuard", mat_frame,
        u_res=24, v_res=5,
        x_radius=0.072, z_top=-0.086, z_bot=-0.104,
        y_front=-0.009, y_back=0.084, chin_taper=0.22, thickness=0.008,
    )
    objs.extend([frame_top, frame_chin])

    # Side rail temple clamps (-X / +X)
    for sx in (-1.0, 1.0):
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(sx * 0.088, 0.068, 0.010))
        clamp = bpy.context.active_object
        clamp.name = f"TempleClamp_{'L' if sx > 0 else 'R'}"
        clamp.scale = (0.012, 0.042, 0.024)
        clamp.rotation_euler = (0.0, 0.0, sx * -0.18)
        bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
        bev = clamp.modifiers.new("Bevel", "BEVEL")
        bev.width = 0.003
        bev.segments = 2
        bpy.ops.object.modifier_apply(modifier="Bevel")
        clamp.data.materials.append(mat_frame)
        objs.append(clamp)

    # Thin glowing brow telemetry bar curved flush with brow bezel
    brow = add_curved_shell_mesh(
        "Visor_HoloBrow", mat_brow,
        u_res=22, v_res=2,
        x_radius=0.076, z_top=0.045, z_bot=0.039,
        y_front=-0.013, y_back=0.072, chin_taper=0.0, thickness=0.003,
    )
    objs.append(brow)

    out_glb = os.path.join(MASK_DIR, "mask_ballistic_visor.glb")
    export_mask_glb(objs, out_glb)


def build_mask_wraith_skull():
    clear_scene()
    mat_skull = make_material(
        "MAT_Skull_Shell",
        base_col=(0.88, 0.85, 0.78, 1.0),
        rough=0.62,
        met=0.06,
        tex_prefix="mask_emoji",
    )
    mat_dark = make_material(
        "MAT_Visor_Frame",
        base_col=(0.04, 0.045, 0.055, 1.0),
        rough=0.35,
        met=0.55,
    )
    mat_brow = make_material(
        "MAT_Mask_Holo_Brow",
        base_col=(1.0, 0.54, 0.0, 1.0),
        rough=0.20,
        met=0.10,
        emission_col=(1.0, 0.54, 0.0),
        emission_str=2.2,
    )

    # Contoured 3D ballistic skull plate with cheek & brow relief
    shell = add_curved_shell_mesh(
        "Wraith_SkullShell", mat_skull,
        u_res=32, v_res=26,
        x_radius=0.088, z_top=0.044, z_bot=-0.108,
        y_front=-0.009, y_back=0.095, chin_taper=0.36, thickness=0.006,
    )
    # Sculpt cheekbone ridges, nasal bridge relief & sunken eye sockets
    for v in shell.data.vertices:
        nx = v.co.x / 0.088
        nz = (v.co.z + 0.032) / 0.076  # ~+1 brow, 0 mid, -1 chin
        # Eye depressions around |nx|=0.35, z in [0.002..0.030]
        eye_d = min(
            math.hypot((v.co.x - 0.030) / 0.019, (v.co.z - 0.012) / 0.015),
            math.hypot((v.co.x + 0.030) / 0.019, (v.co.z - 0.012) / 0.015),
        )
        if eye_d < 1.15:
            v.co.y += 0.006 * (1.0 - eye_d / 1.15)
        # Nasal ridge
        if abs(v.co.x) < 0.015 and -0.025 < v.co.z < 0.025:
            v.co.y -= 0.006 * (1.0 - abs(v.co.x) / 0.015) * max(0.0, 1.0 - abs(v.co.z) / 0.025)
        # Cheekbones
        cheek_d = min(
            math.hypot((v.co.x - 0.044) / 0.022, (v.co.z + 0.018) / 0.018),
            math.hypot((v.co.x + 0.044) / 0.022, (v.co.z + 0.018) / 0.018),
        )
        if cheek_d < 1.0:
            v.co.y -= 0.005 * (1.0 - cheek_d)
        # Jaw vent teeth ridges
        if -0.082 < v.co.z < -0.048 and abs(v.co.x) < 0.042:
            v.co.y -= 0.0025 * (0.5 + 0.5 * math.cos(v.co.x * 380.0))
    shell.data.update()

    objs = [shell]

    # Subtle brow holo micro-strip flush along brow curve
    brow = add_curved_shell_mesh(
        "Wraith_HoloStrip", mat_brow,
        u_res=18, v_res=2,
        x_radius=0.068, z_top=0.044, z_bot=0.040,
        y_front=-0.013, y_back=0.056, chin_taper=0.0, thickness=0.0025,
    )
    objs.append(brow)

    export_mask_glb(objs, os.path.join(MASK_DIR, "mask_wraith_skull.glb"))


def build_mask_oni_fang():
    clear_scene()
    mat_armor = make_material(
        "MAT_Oni_Armor",
        base_col=(0.075, 0.082, 0.095, 1.0),
        rough=0.40,
        met=0.68,
    )
    mat_fang = make_material(
        "MAT_Oni_Steel",
        base_col=(0.66, 0.69, 0.74, 1.0),
        rough=0.28,
        met=0.90,
    )
    mat_goggle = make_material(
        "MAT_Visor_Screen",
        base_col=(0.02, 0.03, 0.04, 1.0),
        rough=0.08,
        met=0.35,
    )
    mat_brow = make_material(
        "MAT_Mask_Holo_Brow",
        base_col=(1.0, 0.54, 0.0, 1.0),
        rough=0.18,
        met=0.10,
        emission_col=(1.0, 0.54, 0.0),
        emission_str=2.5,
    )

    objs = []
    # Upper smoked tactical goggles
    goggle = add_curved_shell_mesh(
        "Oni_Goggles", mat_goggle,
        u_res=28, v_res=8,
        x_radius=0.085, z_top=0.038, z_bot=-0.012,
        y_front=-0.009, y_back=0.082, chin_taper=0.0, thickness=0.004,
    )
    goggle_rim = add_curved_shell_mesh(
        "Oni_GoggleRim", mat_armor,
        u_res=24, v_res=4,
        x_radius=0.089, z_top=0.044, z_bot=0.034,
        y_front=-0.012, y_back=0.088, chin_taper=0.0, thickness=0.006,
    )
    goggle_lowrim = add_curved_shell_mesh(
        "Oni_GoggleLowerRim", mat_armor,
        u_res=24, v_res=3,
        x_radius=0.089, z_top=-0.006, z_bot=-0.015,
        y_front=-0.012, y_back=0.090, chin_taper=0.04, thickness=0.006,
    )
    # Lower cyber-Oni half mandible
    mandible = add_curved_shell_mesh(
        "Oni_Mandible", mat_armor,
        u_res=30, v_res=16,
        x_radius=0.088, z_top=-0.008, z_bot=-0.112,
        y_front=-0.011, y_back=0.095, chin_taper=0.38, thickness=0.006,
    )
    objs.extend([goggle, goggle_rim, goggle_lowrim, mandible])

    # Twin cheek respirator canisters
    for sx in (-1.0, 1.0):
        bpy.ops.mesh.primitive_cylinder_add(
            vertices=18, radius=0.022, depth=0.034,
            location=(sx * 0.056, 0.012, -0.058),
            rotation=(math.radians(78), math.radians(sx * -26), 0.0),
        )
        pod = bpy.context.active_object
        pod.name = f"Oni_Respirator_{'L' if sx > 0 else 'R'}"
        bev = pod.modifiers.new("Bevel", "BEVEL")
        bev.width = 0.004
        bev.segments = 2
        bpy.ops.object.modifier_apply(modifier="Bevel")
        pod.data.materials.append(mat_armor)
        objs.append(pod)

    # Metallic tactical fang slats across the lower grille
    for i, fx in enumerate((-0.028, -0.018, -0.009, 0.0, 0.009, 0.018, 0.028)):
        h_fang = 0.028 if abs(abs(fx) - 0.018) < 0.003 else 0.018
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(fx, -0.014, -0.068))
        fang = bpy.context.active_object
        fang.name = f"Oni_Fang_{i}"
        fang.scale = (0.0045, 0.007, h_fang)
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
        fang.data.materials.append(mat_fang)
        objs.append(fang)

    # Thin glowing brow telemetry accent curved flush along goggle rim
    brow = add_curved_shell_mesh(
        "Oni_HoloBrow", mat_brow,
        u_res=20, v_res=2,
        x_radius=0.070, z_top=0.043, z_bot=0.039,
        y_front=-0.013, y_back=0.058, chin_taper=0.0, thickness=0.0025,
    )
    objs.append(brow)

    export_mask_glb(objs, os.path.join(MASK_DIR, "mask_oni_fang.glb"))


def export_mask_glb(objs, out_path):
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    for o in objs:
        bpy.ops.object.select_all(action="DESELECT")
        o.select_set(True)
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    for img in bpy.data.images:
        if img.users > 0 and img.size[0] > 0:
            try:
                img.pack()
            except Exception:
                pass
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.export_scene.gltf(
        filepath=out_path,
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=True,
        export_materials="EXPORT",
    )
    print(f"EXPORTED MASK: {out_path} ({os.path.getsize(out_path) / 1024:.1f} KB)")


def render_masks_sheet():
    clear_scene()
    masks = [
        ("visor", os.path.join(MASK_DIR, "mask_ballistic_visor.glb"), -0.26, 0.06),
        ("wraith", os.path.join(MASK_DIR, "mask_wraith_skull.glb"), 0.0, 0.06),
        ("oni", os.path.join(MASK_DIR, "mask_oni_fang.glb"), 0.26, 0.06),
    ]
    for label, path, x, z in masks:
        before = set(bpy.data.objects)
        bpy.ops.import_scene.gltf(filepath=path)
        for o in bpy.data.objects:
            if o not in before:
                o.location += Vector((x, 0.0, z))

    # Show all 5 LED emission textures cleanly in the bottom row for visual verification
    led_files = [
        "visor_led_smirk.png",
        "visor_led_skull.png",
        "visor_led_xeyes.png",
        "visor_led_angry.png",
        "visor_led_target.png",
    ]
    for i, fname in enumerate(led_files):
        px = -0.32 + i * 0.16
        bpy.ops.mesh.primitive_plane_add(size=1.0, location=(px, 0.0, -0.11), rotation=(math.radians(90), 0.0, 0.0))
        pl = bpy.context.active_object
        pl.scale = (0.145, 0.075, 1.0)
        bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
        m = make_material(
            f"MAT_Preview_{i}",
            base_col=(0.02, 0.025, 0.03, 1.0),
            rough=0.15,
            met=0.1,
            emission_tex=os.path.join(TEX_DIR, fname),
            emission_col=(1.0, 0.60, 0.08),
            emission_str=3.5,
        )
        pl.data.materials.append(m)

    scene = bpy.context.scene
    scene.render.engine = "BLENDER_EEVEE"
    for attr in ("taa_render_samples", "render_samples"):
        if hasattr(scene.eevee, attr):
            setattr(scene.eevee, attr, 4)
    scene.render.resolution_x = 1280
    scene.render.resolution_y = 640
    scene.render.filepath = SHEET_OUT

    world = bpy.data.worlds.new("World")
    scene.world = world
    bg = world.node_tree.nodes.get("Background") if world.node_tree else None
    if bg:
        bg.inputs["Color"].default_value = (0.12, 0.14, 0.17, 1.0)
        bg.inputs["Strength"].default_value = 1.4

    sun_data = bpy.data.lights.new("Sun", type="SUN")
    sun_data.energy = 3.2
    sun = bpy.data.objects.new("Sun", sun_data)
    sun.rotation_euler = (math.radians(48), math.radians(-20), math.radians(-22))
    scene.collection.objects.link(sun)

    cam_data = bpy.data.cameras.new("Cam")
    cam_data.lens = 50.0
    cam = bpy.data.objects.new("Cam", cam_data)
    cam.location = (0.0, -0.98, 0.0)
    cam.rotation_euler = (math.radians(90), 0.0, 0.0)
    scene.collection.objects.link(cam)
    scene.camera = cam

    bpy.ops.render.render(write_still=True)
    print("RENDERED MASK SHEET:", SHEET_OUT)


if __name__ == "__main__":
    generate_led_textures()
    build_mask_ballistic_visor()
    build_mask_wraith_skull()
    build_mask_oni_fang()
    render_masks_sheet()

"""Procedural Modern Tactical Operator builder & Godot 4 humanoid rigger.

Builds a hyper-detailed, game-ready 1.80 m Modern Tactical Operator in A-pose
facing -Y inside Collection ``"01_Tactical_Operator"``, completely faceless
with a high-cut OPS-CORE FAST helmet, over-ear tactical comms, ballistic
Emoji Mask (``MAT_Mask_Emoji_Visor``), and Brow Holo Projector
(``MAT_Mask_Holo_Brow``), rigged to a 54-bone Godot 4
``SkeletonProfileHumanoid`` armature (``Op_Armature``), Smart-UV unwrapped, and
exported as binary glTF to ``//godot_characters/tactical_operator.glb``.

Coordinate Convention (Blender world):
  -Y = Forward (+Z in glTF/Godot)
  +Y = Backward (-Z in glTF/Godot)
  +Z = Up (+Y in glTF/Godot), ground plane at Z = 0.000 m
  +X = Anatomical Left (Left*), -X = Anatomical Right (Right*)

Run headless:
  blender -b --factory-startup -P tools/generate_tactical_operator.py
"""
import math
import os
import sys

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

COLLECTION_NAME = "01_Tactical_Operator"
EXPORT_REL_PATH = "//godot_characters/tactical_operator.glb"

# Core anatomical landmarks (meters)
ANKLE_X = 0.108
KNEE_X = 0.108
HIP_X = 0.098

SHOULDER_X = 0.190
ELBOW_X = 0.375
WRIST_X = 0.525

# Finger bone chain definitions (relative directions along A-pose hand frame)
FINGER_ORDER = ("Thumb", "Index", "Middle", "Ring", "Little")


# ---------------------------------------------------------------------------
# SCENE, COLLECTION & PATH HELPERS
# ---------------------------------------------------------------------------
def resolve_blend_path(rel_path):
    """Resolve Blender ``//`` path safely even in unsaved headless sessions."""
    if not rel_path.startswith("//"):
        return os.path.abspath(rel_path)
    if bpy.data.filepath:
        return bpy.path.abspath(rel_path)
    repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    return os.path.join(repo_root, rel_path[2:].replace("/", os.sep))


def setup_scene():
    """Reset the scene cleanly and return the target ``01_Tactical_Operator`` collection."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1.0

    col = bpy.data.collections.new(COLLECTION_NAME)
    scene.collection.children.link(col)
    layer_col = bpy.context.view_layer.layer_collection.children[COLLECTION_NAME]
    bpy.context.view_layer.active_layer_collection = layer_col
    return col


def link_to_collection(obj, col):
    """Ensure ``obj`` belongs exclusively to ``col``."""
    for c in list(obj.users_collection):
        c.objects.unlink(obj)
    col.objects.link(obj)


# ---------------------------------------------------------------------------
# PACKED PBR MATERIAL SUITE (ALL TEXTURES PACKED FOR NATIVE GLB EXPORT)
# ---------------------------------------------------------------------------
def _srgb_to_linear(c):
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def _hex_rgba(hex_str, scale=1.0):
    h = hex_str.lstrip("#")
    rgb = [_srgb_to_linear(int(h[i:i + 2], 16) / 255.0) * scale for i in (0, 2, 4)]
    return (rgb[0], rgb[1], rgb[2], 1.0)


def _pack_image(name, rgb_or_gray, colorspace="sRGB", alpha=None):
    """Create and pack an RGBA image from a float32 HxW or HxWx3 numpy array (row 0 = bottom)."""
    h, w = rgb_or_gray.shape[:2]
    old = bpy.data.images.get(name)
    if old:
        bpy.data.images.remove(old)
    has_alpha = alpha is not None
    img = bpy.data.images.new(name, w, h, alpha=has_alpha, float_buffer=False)
    img.colorspace_settings.name = colorspace
    rgba = np.ones((h, w, 4), dtype=np.float32)
    if rgb_or_gray.ndim == 2:
        rgba[..., 0] = rgb_or_gray
        rgba[..., 1] = rgb_or_gray
        rgba[..., 2] = rgb_or_gray
    else:
        rgba[..., :3] = rgb_or_gray[..., :3]
    if has_alpha:
        rgba[..., 3] = np.clip(alpha, 0.0, 1.0)
    rgba = np.clip(rgba, 0.0, 1.0)
    img.pixels.foreach_set(rgba.ravel())
    img.pack()
    return img


def _height_to_normal(height, strength=2.2):
    """Convert a 2D height field [0..1] to an OpenGL (+Y) tangent-space normal RGB [0..1]."""
    dx = np.roll(height, -1, axis=1) - np.roll(height, 1, axis=1)
    dy = np.roll(height, -1, axis=0) - np.roll(height, 1, axis=0)
    nx = -dx * strength
    ny = -dy * strength
    nz = np.ones_like(height)
    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz + 1e-8)
    rgb = np.stack((nx * inv_len * 0.5 + 0.5, ny * inv_len * 0.5 + 0.5, nz * inv_len * 0.5 + 0.5), axis=-1)
    return rgb.astype(np.float32)


def _fbm_tile(n, seed=1, octaves=4, base_freq=4):
    """Generate a seamless tileable periodic fBm noise field in [0..1] via spectral synthesis."""
    rng = np.random.default_rng(seed)
    fy = np.fft.fftfreq(n)[:, None] * n
    fx = np.fft.fftfreq(n)[None, :] * n
    freq2 = fx * fx + fy * fy
    acc = np.zeros((n, n), dtype=np.float32)
    amp = 1.0
    for oc in range(octaves):
        cutoff = base_freq * (2 ** oc)
        phase = rng.uniform(0.0, math.tau, (n, n))
        spec = np.exp(1j * phase) * np.exp(-freq2 / (2.0 * (cutoff ** 2)))
        spec[0, 0] = 0.0
        layer = np.real(np.fft.ifft2(spec)).astype(np.float32)
        std = max(float(layer.std()), 1e-6)
        acc += (layer / std) * amp
        amp *= 0.52
    acc = (acc - acc.min()) / max(float(acc.max() - acc.min()), 1e-6)
    return acc


def _make_pbr_mat(name, albedo_arr=None, rough_arr=None, normal_arr=None, emit_arr=None, alpha_arr=None,
                  base_color=(0.3, 0.3, 0.3, 1.0), metallic=0.0, roughness=0.65,
                  coat_weight=0.0, coat_roughness=0.1, emission_strength=0.0,
                  alpha_blend=False, tex_scale=1.0):
    """Build a glTF-exportable Principled BSDF material backed by packed PNG images."""
    mat = bpy.data.materials.new(name)
    if mat.node_tree is None:
        mat.use_nodes = True
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.bl_idname == "ShaderNodeBsdfPrincipled")

    bsdf.inputs["Base Color"].default_value = base_color
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    if "Coat Weight" in bsdf.inputs:
        bsdf.inputs["Coat Weight"].default_value = coat_weight
        bsdf.inputs["Coat Roughness"].default_value = coat_roughness
    if "Emission Strength" in bsdf.inputs:
        bsdf.inputs["Emission Strength"].default_value = emission_strength

    coord = nt.nodes.new("ShaderNodeTexCoord")
    coord.location = (-900, 0)
    mapping = nt.nodes.new("ShaderNodeMapping")
    mapping.location = (-700, 0)
    mapping.inputs["Scale"].default_value = (tex_scale, tex_scale, tex_scale)
    nt.links.new(coord.outputs["UV"], mapping.inputs["Vector"])

    def add_tex(img_name, arr, colorspace, loc_y, alpha_data=None):
        img = _pack_image(img_name, arr, colorspace=colorspace, alpha=alpha_data)
        tex = nt.nodes.new("ShaderNodeTexImage")
        tex.image = img
        tex.location = (-400, loc_y)
        nt.links.new(mapping.outputs["Vector"], tex.inputs["Vector"])
        return tex

    if albedo_arr is not None:
        tex_a = add_tex(f"TEX_{name}_Albedo", albedo_arr, "sRGB", 300, alpha_data=alpha_arr)
        nt.links.new(tex_a.outputs["Color"], bsdf.inputs["Base Color"])
        if alpha_arr is not None and "Alpha" in bsdf.inputs:
            nt.links.new(tex_a.outputs["Alpha"], bsdf.inputs["Alpha"])

    if rough_arr is not None:
        tex_r = add_tex(f"TEX_{name}_Rough", rough_arr, "Non-Color", 20)
        nt.links.new(tex_r.outputs["Color"], bsdf.inputs["Roughness"])

    if normal_arr is not None:
        tex_n = add_tex(f"TEX_{name}_Normal", normal_arr, "Non-Color", -260)
        nm = nt.nodes.new("ShaderNodeNormalMap")
        nm.location = (-120, -260)
        nm.inputs["Strength"].default_value = 0.85
        nt.links.new(tex_n.outputs["Color"], nm.inputs["Color"])
        nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])

    if emit_arr is not None:
        tex_e = add_tex(f"TEX_{name}_Emit", emit_arr, "sRGB", -540)
        ekey = "Emission Color" if "Emission Color" in bsdf.inputs else "Emission"
        nt.links.new(tex_e.outputs["Color"], bsdf.inputs[ekey])

    if alpha_blend:
        if hasattr(mat, "surface_render_method"):
            mat.surface_render_method = "BLENDED"
        elif hasattr(mat, "blend_method"):
            mat.blend_method = "BLEND"

    return mat


def _draw_emoji_visor_textures(n=1024, cols=48, rows=28):
    """Paint the 48x28 round-diode glowing tactical emoji matrix & smoked glass maps."""
    lit = np.zeros((rows, cols), dtype=bool)
    # Left angled hostile-cool eye (viewer's left = low column index)
    for c in range(7, 19):
        top = int(round(22 - (c - 7) * 0.42))
        lit[16:top + 1, c] = True
    # Right winking/smirking squint eye (viewer's right = high column index)
    for c in range(29, 41):
        lo = int(round(16 + (c - 29) * 0.35))
        lit[lo:lo + 2, c] = True
    # Digital skull nostrils
    lit[12:14, 22] = True
    lit[12:14, 25] = True
    # Lopsided stitched cyber-grin rising toward viewer's right
    for c in range(9, 39):
        lo = 3 + int(round((c - 9) * 0.14))
        hi = lo + 5
        lit[lo, c] = True
        lit[hi, c] = True
        lit[lo + 2, c] = True
        if (c - 9) % 3 == 0:
            lit[lo:hi + 1, c] = True
    # Corner visor calibration bracket ticks
    lit[25, 2:5] = True
    lit[23:26, 2] = True
    lit[25, 43:46] = True
    lit[23:26, 45] = True
    lit[2, 2:5] = True
    lit[2:5, 2] = True
    lit[2, 43:46] = True
    lit[2:5, 45] = True

    y, x = np.mgrid[0:n, 0:n].astype(np.float32) + 0.5
    px, py = n / cols, n / rows
    ci = np.minimum((x / px).astype(int), cols - 1)
    ri = np.minimum((y / py).astype(int), rows - 1)
    dx = x / px - (ci + 0.5)
    dy = y / py - (ri + 0.5)
    r = np.sqrt(dx * dx + dy * dy)
    diode = np.clip((0.39 - r) / 0.05, 0.0, 1.0)
    hot = 1.0 - 0.38 * np.clip(r / 0.39, 0.0, 1.0) ** 2
    on = lit[ri, ci]
    level = np.where(on, hot, 0.015) * diode

    # Amber-gold LED tint (#FF9418) in sRGB -> linear stored in texture
    amber = np.array([1.0, 0.44, 0.03], dtype=np.float32)
    emit_rgb = level[..., None] * amber[None, None, :]
    # Subtle off-state smoked polycarbonate base albedo + micro-wipe roughness
    albedo_rgb = np.full((n, n, 3), 0.012, dtype=np.float32)
    albedo_rgb[..., 2] = 0.020
    albedo_rgb += level[..., None] * np.array([0.18, 0.09, 0.015], dtype=np.float32)

    wipe = _fbm_tile(n, seed=41, octaves=3, base_freq=8)
    rough = np.clip(0.20 + 0.06 * wipe - 0.04 * diode, 0.14, 0.28).astype(np.float32)
    normal = _height_to_normal(diode * 0.25 + wipe * 0.04, strength=1.2)
    return np.clip(albedo_rgb, 0.0, 1.0), rough, normal, np.clip(emit_rgb, 0.0, 1.0)


def _draw_holo_brow_textures(n=512):
    """Paint the translucent cyan holographic brow HUD reticle + scanlines."""
    v, u = np.mgrid[0:n, 0:n].astype(np.float32) / (n - 1)
    scan = 0.68 + 0.32 * np.sin(v * math.pi * 64.0)
    border = (v < 0.06) | (v > 0.94) | (u < 0.03) | (u > 0.97)
    center_tick = (np.abs(u - 0.5) < 0.006) & (v > 0.18) & (v < 0.82)
    # Tactical rangefinder bracket ticks flanking center
    brackets = np.zeros_like(u, dtype=bool)
    for bx in (0.18, 0.30, 0.70, 0.82):
        brackets |= (np.abs(u - bx) < 0.005) & (v > 0.26) & (v < 0.74)
    # Subtle chevron V-reticle at center
    chev = (np.abs((v - 0.35) - 0.85 * np.abs(u - 0.5)) < 0.015) & (np.abs(u - 0.5) < 0.085)
    # Horizontal telemetry rule
    rule = (np.abs(v - 0.50) < 0.008) & ((u > 0.08) & (u < 0.26) | (u > 0.74) & (u < 0.92))

    hud_mask = (border | center_tick | brackets | chev | rule).astype(np.float32)
    glow_field = np.clip(0.20 * scan + 0.80 * hud_mask, 0.0, 1.0)

    cyan = np.array([0.05, 0.88, 1.0], dtype=np.float32)
    albedo = glow_field[..., None] * cyan[None, None, :] * 0.45
    emit = glow_field[..., None] * cyan[None, None, :]
    alpha = np.clip(0.24 * scan + 0.68 * hud_mask, 0.14, 0.94).astype(np.float32)
    return albedo, emit, alpha


def build_materials():
    """Create the complete operator PBR material dictionary."""
    mats = {}
    n = 512
    yy, xx = np.mgrid[0:n, 0:n].astype(np.float32)

    # 1. MAT_Combat_Uniform_Camo: MultiCam 4-tone blotches + fine micro-ripstop grid
    f1 = _fbm_tile(n, seed=11, octaves=4, base_freq=4)
    f2 = _fbm_tile(n, seed=23, octaves=3, base_freq=9)
    rip = np.maximum((np.sin(xx * math.tau * 128.0 / n) > 0.86).astype(np.float32),
                     (np.sin(yy * math.tau * 128.0 / n) > 0.86).astype(np.float32))
    micro = _fbm_tile(n, seed=31, octaves=2, base_freq=48)

    c_olive = np.array([0.22, 0.24, 0.18], dtype=np.float32)
    c_tan = np.array([0.45, 0.41, 0.32], dtype=np.float32)
    c_brown = np.array([0.25, 0.20, 0.15], dtype=np.float32)
    c_dark = np.array([0.13, 0.14, 0.11], dtype=np.float32)
    camo = np.where(f1[..., None] < 0.38, c_olive, c_tan)
    camo = np.where(f2[..., None] > 0.64, c_brown, camo)
    camo = np.where((f1 * f2)[..., None] < 0.12, c_dark, camo)
    camo *= (1.0 - 0.06 * rip[..., None]) * (0.93 + 0.12 * micro[..., None])
    camo_rough = np.clip(0.84 + 0.06 * rip - 0.05 * micro, 0.72, 0.95).astype(np.float32)
    camo_norm = _height_to_normal(rip * 0.25 + micro * 0.20, strength=0.55)
    mats["camo"] = _make_pbr_mat(
        "MAT_Combat_Uniform_Camo", albedo_arr=camo, rough_arr=camo_rough,
        normal_arr=camo_norm, tex_scale=3.0,
    )

    # 2. MAT_Combat_Shirt_Torso: Dark Ranger/Charcoal moisture-wicking jersey knit
    rib = 0.5 + 0.5 * np.sin(xx * math.tau * 120.0 / n)
    knit_n = _fbm_tile(n, seed=17, octaves=3, base_freq=28)
    torso_alb = np.full((n, n, 3), 0.13, dtype=np.float32)
    torso_alb[..., 0] = 0.125
    torso_alb[..., 1] = 0.138
    torso_alb[..., 2] = 0.118
    torso_alb *= (0.90 + 0.10 * rib[..., None] * 0.5 + 0.10 * knit_n[..., None])
    torso_rough = np.clip(0.86 + 0.05 * rib, 0.78, 0.94).astype(np.float32)
    torso_norm = _height_to_normal(rib * 0.25 + knit_n * 0.25, strength=0.55)
    mats["torso_shirt"] = _make_pbr_mat(
        "MAT_Combat_Shirt_Torso", albedo_arr=torso_alb, rough_arr=torso_rough,
        normal_arr=torso_norm, tex_scale=4.0,
    )

    # 3. MAT_Operator_Forearm_Skin: Exposed muscular lower forearm only (Z = 1.045..1.125)
    skin_n = _fbm_tile(n, seed=53, octaves=4, base_freq=10)
    skin_pores = _fbm_tile(n, seed=59, octaves=2, base_freq=42)
    skin_base = np.array([0.62, 0.43, 0.34], dtype=np.float32)
    skin_vein = np.array([0.46, 0.33, 0.30], dtype=np.float32)
    skin_alb = skin_base * (1.0 - 0.18 * skin_n[..., None]) + skin_vein * (0.18 * skin_n[..., None])
    skin_rough = np.clip(0.46 + 0.14 * skin_pores, 0.38, 0.62).astype(np.float32)
    skin_norm = _height_to_normal(skin_pores * 0.25 + skin_n * 0.12, strength=0.35)
    mats["forearm_skin"] = _make_pbr_mat(
        "MAT_Operator_Forearm_Skin", albedo_arr=skin_alb, rough_arr=skin_rough,
        normal_arr=skin_norm, tex_scale=2.0,
    )

    # 4. MAT_Operator_Balaclava: Ribbed charcoal tactical FR knit
    bal_rib = 0.5 + 0.5 * np.sin(xx * math.tau * 128.0 / n)
    bal_fib = _fbm_tile(n, seed=67, octaves=3, base_freq=36)
    bal_alb = np.full((n, n, 3), 0.075, dtype=np.float32) * (0.88 + 0.18 * bal_rib[..., None])
    bal_rough = np.clip(0.88 + 0.06 * bal_fib, 0.80, 0.96).astype(np.float32)
    bal_norm = _height_to_normal(bal_rib * 0.35 + bal_fib * 0.20, strength=0.65)
    mats["balaclava"] = _make_pbr_mat(
        "MAT_Operator_Balaclava", albedo_arr=bal_alb, rough_arr=bal_rough,
        normal_arr=bal_norm, tex_scale=4.0,
    )

    # 5. MAT_Cordura_1000D_Coyote: Coyote Brown 1000D basketweave nylon
    c_weave = np.maximum(0.5 + 0.5 * np.sin(xx * math.tau * 144.0 / n),
                         0.5 + 0.5 * np.sin(yy * math.tau * 144.0 / n))
    c_grit = _fbm_tile(n, seed=71, octaves=4, base_freq=22)
    coyote_base = np.array([0.36, 0.29, 0.21], dtype=np.float32)
    cord_alb = coyote_base * (0.90 + 0.14 * c_weave[..., None]) * (0.92 + 0.14 * c_grit[..., None])
    cord_rough = np.clip(0.78 + 0.10 * (1.0 - c_weave), 0.68, 0.92).astype(np.float32)
    cord_norm = _height_to_normal(c_weave * 0.30 + c_grit * 0.20, strength=0.60)
    mats["cordura"] = _make_pbr_mat(
        "MAT_Cordura_1000D_Coyote", albedo_arr=cord_alb, rough_arr=cord_rough,
        normal_arr=cord_norm, tex_scale=4.0,
    )

    # 6. MAT_Tactical_Leather_And_Suede: Boots & Glove Clarino suede
    l_grain = _fbm_tile(n, seed=83, octaves=4, base_freq=28)
    l_alb = np.array([0.16, 0.14, 0.12], dtype=np.float32) * (0.87 + 0.22 * l_grain[..., None])
    l_rough = np.clip(0.58 + 0.20 * l_grain, 0.45, 0.82).astype(np.float32)
    l_norm = _height_to_normal(l_grain * 0.30, strength=0.55)
    mats["leather"] = _make_pbr_mat(
        "MAT_Tactical_Leather_And_Suede", albedo_arr=l_alb, rough_arr=l_rough,
        normal_arr=l_norm, tex_scale=3.0,
    )

    # 7. MAT_Tactical_Polymer_And_Hardware: Matte Charcoal/FDE Polymer + Carbon/Metal
    p_grain = _fbm_tile(n, seed=97, octaves=3, base_freq=64)
    p_alb = np.array([0.16, 0.17, 0.16], dtype=np.float32) * (0.92 + 0.14 * p_grain[..., None])
    p_rough = np.clip(0.44 + 0.14 * p_grain, 0.32, 0.62).astype(np.float32)
    p_norm = _height_to_normal(p_grain * 0.25, strength=0.35)
    mats["polymer"] = _make_pbr_mat(
        "MAT_Tactical_Polymer_And_Hardware", albedo_arr=p_alb, rough_arr=p_rough,
        normal_arr=p_norm, metallic=0.18, tex_scale=2.5,
    )

    # 7b. MAT_Carbon_Knuckle: Glossy woven carbon fiber for glove knuckle guards
    diag_a = np.sin((xx + yy) * math.tau * 32.0 / n)
    diag_b = np.sin((xx - yy) * math.tau * 32.0 / n)
    twill = np.abs(diag_a - diag_b) * 0.5
    k_alb = np.array([0.08, 0.085, 0.095], dtype=np.float32) * (0.65 + 0.65 * twill[..., None])
    k_rough = np.clip(0.22 + 0.18 * (1.0 - twill), 0.16, 0.42).astype(np.float32)
    k_norm = _height_to_normal(twill * 0.40, strength=2.0)
    mats["carbon"] = _make_pbr_mat(
        "MAT_Carbon_Knuckle", albedo_arr=k_alb, rough_arr=k_rough, normal_arr=k_norm,
        metallic=0.12, coat_weight=0.75, coat_roughness=0.10, tex_scale=2.0,
    )

    # 7c. MAT_Hardware_Coyote_Polymer: FDE helmet shell / Coyote Kydex / Cobra accents
    f_alb = np.array([0.33, 0.30, 0.24], dtype=np.float32) * (0.90 + 0.18 * p_grain[..., None])
    mats["fde_polymer"] = _make_pbr_mat(
        "MAT_Hardware_FDE_Polymer", albedo_arr=f_alb, rough_arr=p_rough,
        normal_arr=p_norm, metallic=0.08, tex_scale=2.0,
    )

    # 7d. MAT_Anodized_Metal_Accent: Cobra buckle / NVG shroud / rail metal
    mats["metal"] = _make_pbr_mat(
        "MAT_Anodized_Metal", base_color=_hex_rgba("#2B2F36"),
        metallic=0.85, roughness=0.32,
    )
    mats["brass_cobra"] = _make_pbr_mat(
        "MAT_Anodized_Cobra_Brass", base_color=_hex_rgba("#B4914A"),
        metallic=0.90, roughness=0.28,
    )
    mats["ifak_cross"] = _make_pbr_mat(
        "MAT_IFAK_Medical_Tab", base_color=_hex_rgba("#9E1C1C"),
        metallic=0.0, roughness=0.55,
    )

    # 8. MAT_Mask_Emoji_Visor (EXACT NAME REQUIRED)
    v_alb, v_rough, v_norm, v_emit = _draw_emoji_visor_textures(1024, 48, 28)
    mats["emoji_visor"] = _make_pbr_mat(
        "MAT_Mask_Emoji_Visor", albedo_arr=v_alb, rough_arr=v_rough,
        normal_arr=v_norm, emit_arr=v_emit, metallic=0.0,
        coat_weight=0.28, coat_roughness=0.18, emission_strength=5.2,
    )

    # 9. MAT_Mask_Holo_Brow (EXACT NAME REQUIRED)
    h_alb, h_emit, h_alpha = _draw_holo_brow_textures(512)
    mats["holo_brow"] = _make_pbr_mat(
        "MAT_Mask_Holo_Brow", albedo_arr=h_alb, emit_arr=h_emit, alpha_arr=h_alpha,
        metallic=0.0, roughness=0.06, emission_strength=5.2, alpha_blend=True,
    )

    return mats


# ---------------------------------------------------------------------------
# BMESH CROSS-SECTIONAL LOFTING & HARD-SURFACE TOOLKIT
# ---------------------------------------------------------------------------
def _parallel_transport_frames(pts):
    """Compute twist-free orthonormal frames (tangent, x_axis, y_axis) along 3D stations."""
    n = len(pts)
    tangents = []
    for i in range(n):
        if i == 0:
            t = pts[1] - pts[0]
        elif i == n - 1:
            t = pts[-1] - pts[-2]
        else:
            t = pts[i + 1] - pts[i - 1]
        if t.length < 1e-6:
            t = Vector((0.0, 0.0, 1.0))
        tangents.append(t.normalized())

    t0 = tangents[0]
    # Forward is -Y, Up is +Z: choose anterior reference (-Y when vertical, +Z when horizontal)
    ref_fwd = Vector((0.0, -1.0, 0.0)) if abs(t0.y) < 0.85 else Vector((0.0, 0.0, 1.0))
    fwd0 = (ref_fwd - t0 * t0.dot(ref_fwd)).normalized()
    right0 = t0.cross(fwd0).normalized()

    frames = [(t0, right0, fwd0)]
    for i in range(1, n):
        tp, rp, fp = frames[-1]
        ti = tangents[i]
        q = tp.rotation_difference(ti)
        ri = (q @ rp).normalized()
        fi = (q @ fp).normalized()
        frames.append((ti, ri, fi))
    return frames


def _ring_verts_on_frame(bm, center, x_ax, y_ax, rx, ry_f, ry_b, segs, harmonics=()):
    """Create ``segs`` vertices around an elliptical cross-section with optional harmonic folds."""
    ring = []
    for j in range(segs):
        th = (j / segs) * math.tau
        ct, st = math.cos(th), math.sin(th)
        ry = ry_f if st >= 0.0 else ry_b
        mod = 1.0
        for freq, amp, ph in harmonics:
            mod += amp * math.cos(freq * th + ph)
        wp = center + x_ax * (ct * rx * mod) + y_ax * (st * ry * mod)
        ring.append(bm.verts.new(wp))
    return ring


def _bridge_rings(bm, rings, mat_indices=None):
    """Create quad strips between consecutive rings of equal length."""
    segs = len(rings[0])
    faces = []
    for si in range(len(rings) - 1):
        r0, r1 = rings[si], rings[si + 1]
        midx = mat_indices[si] if mat_indices else 0
        for j in range(segs):
            jn = (j + 1) % segs
            f = bm.faces.new((r0[j], r0[jn], r1[jn], r1[j]))
            f.material_index = midx
            faces.append(f)
    return faces


def _cap_ring(bm, ring, normal_dir, cap_offset=0.0, mat_index=0, tag_group=None, tag_layer=None):
    """Close an open loop with a quad/tri fan cleanly."""
    center = sum((v.co for v in ring), Vector()) / len(ring) + normal_dir * cap_offset
    cv = bm.verts.new(center)
    if tag_layer is not None and tag_group is not None:
        cv[tag_layer][tag_group] = 1.0
    n = len(ring)
    faces = []
    for j in range(n):
        jn = (j + 1) % n
        f = bm.faces.new((ring[j], ring[jn], cv))
        f.material_index = mat_index
        faces.append(f)
    return faces


def _add_lofted_tube(bm, stations, segs=16, cap_start=True, cap_end=True, mat_index=0,
                     mat_per_span=None, tag_group=None, tag_layer=None):
    """Loft a closed or open tube into an existing bmesh and return its created vertices."""
    pts = [Vector(st[0]) for st in stations]
    frames = _parallel_transport_frames(pts)
    rings = []
    created_verts = []
    for si, st in enumerate(stations):
        pos = Vector(st[0])
        rx, ry_f, ry_b = st[1], st[2], st[3]
        harm = st[4] if len(st) > 4 else ()
        _, x_ax, y_ax = frames[si]
        ring = _ring_verts_on_frame(bm, pos, x_ax, y_ax, rx, ry_f, ry_b, segs, harm)
        rings.append(ring)
        created_verts.extend(ring)

    _bridge_rings(bm, rings, mat_indices=mat_per_span or [mat_index] * (len(rings) - 1))
    if cap_start:
        t0 = frames[0][0]
        f0 = _cap_ring(bm, list(reversed(rings[0])), -t0, min(stations[0][1], stations[0][2]) * 0.25, mat_index)
        for f in f0:
            for v in f.verts:
                if v not in created_verts:
                    created_verts.append(v)
    if cap_end:
        t1 = frames[-1][0]
        f1 = _cap_ring(bm, rings[-1], t1, min(stations[-1][1], stations[-1][2]) * 0.25, mat_index)
        for f in f1:
            for v in f.verts:
                if v not in created_verts:
                    created_verts.append(v)

    if tag_layer is not None and tag_group is not None:
        for v in created_verts:
            v[tag_layer][tag_group] = 1.0
    return created_verts, rings


def _add_box(bm, center, size, rot_euler=(0.0, 0.0, 0.0), rot_matrix=None, mat_index=0,
             tag_group=None, tag_layer=None, sub_x=1, sub_y=1, sub_z=1):
    """Add an optionally subdivided oriented box into ``bm`` using an isolated bmesh."""
    if rot_matrix is None:
        rot_m = Matrix.Rotation(rot_euler[2], 4, "Z") @ \
                Matrix.Rotation(rot_euler[1], 4, "Y") @ \
                Matrix.Rotation(rot_euler[0], 4, "X")
    else:
        rot_m = rot_matrix.to_4x4()
    mat_xf = Matrix.Translation(center) @ rot_m @ Matrix.Diagonal((size[0], size[1], size[2], 1.0))

    bm_tmp = bmesh.new()
    bmesh.ops.create_cube(bm_tmp, size=1.0)
    if sub_x > 1 or sub_y > 1 or sub_z > 1:
        bmesh.ops.subdivide_edges(bm_tmp, edges=list(bm_tmp.edges),
                                  cuts=max(sub_x, sub_y, sub_z) - 1, use_grid_fill=True)
    bmesh.ops.transform(bm_tmp, matrix=mat_xf, verts=list(bm_tmp.verts))

    vmap = {}
    new_verts = []
    for bv in bm_tmp.verts:
        nv = bm.verts.new(bv.co)
        vmap[bv] = nv
        new_verts.append(nv)
        if tag_layer is not None and tag_group is not None:
            nv[tag_layer][tag_group] = 1.0
    for bf in bm_tmp.faces:
        nf = bm.faces.new([vmap[bv] for bv in bf.verts])
        nf.material_index = mat_index
    bm_tmp.free()
    return new_verts


def _add_curved_panel(bm, center, arc_width, arc_depth, height, curve_radius=0.16,
                      thickness=0.014, cols=8, rows=6, face_dir=-1.0, tilt_x=0.0,
                      swimmer_taper=0.0, mat_index=0, tag_group=None, tag_layer=None):
    """Add a curved, beveled ballistic plate / pouch / shield panel facing ``-Y`` (face_dir=-1) or ``+Y`` (+1)."""
    half_ang = (arc_width * 0.5) / max(curve_radius, 0.04)
    front_grid = []
    back_grid = []
    all_verts = []
    cy_center = center[1] - face_dir * curve_radius

    for r in range(rows + 1):
        v_frac = r / rows
        z = center[2] - height * 0.5 + v_frac * height
        # Swimmer cut narrows top shoulders of SAPI plate cleanly
        taper = 1.0 - swimmer_taper * max(0.0, (v_frac - 0.58) / 0.42)
        y_tilt = (v_frac - 0.5) * height * math.sin(tilt_x)
        f_row, b_row = [], []
        for c in range(cols + 1):
            u_frac = (c / cols) * 2.0 - 1.0
            ang = u_frac * half_ang * taper
            px = center[0] + math.sin(ang) * curve_radius
            py = cy_center + face_dir * math.cos(ang) * curve_radius + y_tilt
            nx = math.sin(ang)
            ny = face_dir * math.cos(ang)
            vf = bm.verts.new((px + nx * (thickness * 0.5), py + ny * (thickness * 0.5), z))
            vb = bm.verts.new((px - nx * (thickness * 0.5), py - ny * (thickness * 0.5), z))
            f_row.append(vf)
            b_row.append(vb)
            all_verts.extend((vf, vb))
        front_grid.append(f_row)
        back_grid.append(b_row)

    for r in range(rows):
        for c in range(cols):
            ff = bm.faces.new((front_grid[r][c], front_grid[r][c + 1], front_grid[r + 1][c + 1], front_grid[r + 1][c]))
            fb = bm.faces.new((back_grid[r][c + 1], back_grid[r][c], back_grid[r + 1][c], back_grid[r + 1][c + 1]))
            ff.material_index = mat_index
            fb.material_index = mat_index
    for r in range(rows):
        fl = bm.faces.new((back_grid[r][0], front_grid[r][0], front_grid[r + 1][0], back_grid[r + 1][0]))
        fr = bm.faces.new((front_grid[r][cols], back_grid[r][cols], back_grid[r + 1][cols], front_grid[r + 1][cols]))
        fl.material_index = mat_index
        fr.material_index = mat_index
    for c in range(cols):
        fbot = bm.faces.new((back_grid[0][c], back_grid[0][c + 1], front_grid[0][c + 1], front_grid[0][c]))
        ftop = bm.faces.new((front_grid[rows][c], front_grid[rows][c + 1], back_grid[rows][c + 1], back_grid[rows][c]))
        fbot.material_index = mat_index
        ftop.material_index = mat_index

    if tag_layer is not None and tag_group is not None:
        for v in all_verts:
            v[tag_layer][tag_group] = 1.0
    return all_verts


def _surface_query(obj):
    """Return a fast evaluated-surface closest-point function for ``obj``."""
    dg = bpy.context.evaluated_depsgraph_get()
    ev = obj.evaluated_get(dg)
    mw = ev.matrix_world
    mwi = mw.inverted()
    mwn = mw.to_3x3()

    def closest(pt):
        ok, loc, nrm, _ = ev.closest_point_on_mesh(mwi @ Vector(pt), depsgraph=dg)
        if not ok:
            return Vector(pt), Vector((0.0, -1.0, 0.0))
        return mw @ Vector(loc), (mwn @ Vector(nrm)).normalized()

    return closest


def _wrap_band_around_target(bm, z_center, band_height, z_segs, segs, offset, target_closest,
                             mat_index=0, center_xy=(0.0, 0.0), tag_group=None, tag_layer=None,
                             wrap_group=None, radius_xy=(0.18, 0.14), thickness=0.006,
                             probe_scale=1.08, x_bounds=None):
    """Sample a closed 3D solid conformal strap/belt band cleanly around an evaluated mesh surface."""
    inner_rings, outer_rings = [], []
    inner_verts, outer_verts = [], []
    for zi in range(z_segs + 1):
        z = z_center - band_height * 0.5 + (zi / z_segs) * band_height
        r_in, r_out = [], []
        for j in range(segs):
            th = (j / segs) * math.tau
            probe = Vector((center_xy[0] + math.cos(th) * radius_xy[0] * probe_scale,
                            center_xy[1] + math.sin(th) * radius_xy[1] * probe_scale,
                            z))
            loc, nrm = target_closest(probe)
            if x_bounds is not None and not (x_bounds[0] <= loc.x <= x_bounds[1]):
                loc = Vector((center_xy[0] + math.cos(th) * radius_xy[0],
                              center_xy[1] + math.sin(th) * radius_xy[1],
                              z))
                out_dir = Vector((math.cos(th), math.sin(th), 0.0)).normalized()
            else:
                out_dir = Vector((loc.x - center_xy[0], loc.y - center_xy[1], 0.0))
                if out_dir.length > 1e-4:
                    out_dir.normalize()
                else:
                    out_dir = Vector((nrm.x, nrm.y, 0.0)).normalized()
            vi = bm.verts.new(loc + out_dir * offset)
            vo = bm.verts.new(loc + out_dir * (offset + max(thickness, 0.002)))
            r_in.append(vi)
            r_out.append(vo)
            inner_verts.append(vi)
            outer_verts.append(vo)
        inner_rings.append(r_in)
        outer_rings.append(r_out)

    _bridge_rings(bm, outer_rings, mat_indices=[mat_index] * (len(outer_rings) - 1))
    # Bridge inner wall reversed + top/bottom rims so the band is a closed 3D manifold
    for si in range(len(inner_rings) - 1):
        r0, r1 = inner_rings[si], inner_rings[si + 1]
        for j in range(segs):
            jn = (j + 1) % segs
            f = bm.faces.new((r0[jn], r0[j], r1[j], r1[jn]))
            f.material_index = mat_index
    top_out, top_in = outer_rings[-1], inner_rings[-1]
    bot_out, bot_in = outer_rings[0], inner_rings[0]
    for j in range(segs):
        jn = (j + 1) % segs
        ft = bm.faces.new((top_out[j], top_out[jn], top_in[jn], top_in[j]))
        fb = bm.faces.new((bot_in[j], bot_in[jn], bot_out[jn], bot_out[j]))
        ft.material_index = mat_index
        fb.material_index = mat_index

    if tag_layer is not None:
        if tag_group is not None:
            for v in outer_verts + inner_verts:
                v[tag_layer][tag_group] = 1.0
        if wrap_group is not None:
            for v in inner_verts:
                v[tag_layer][wrap_group] = 1.0
    return outer_rings, outer_verts + inner_verts


def _finalize_bmesh(name, bm, mat_list, col, smooth=True):
    """Convert bmesh to a clean Mesh object with recalculated normals inside ``col``."""
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    obj = bpy.data.objects.new(name, me)
    col.objects.link(obj)
    for m in mat_list:
        obj.data.materials.append(m)
    if smooth:
        for p in me.polygons:
            p.use_smooth = True
    return obj


def _bake_shrinkwrap(obj, mod_name, vg_name):
    """Apply rest-pose Shrinkwrap fit before rigging so later posing never re-snaps verts."""
    bpy.context.view_layer.update()
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.modifier_apply(modifier=mod_name)
    vg_w = obj.vertex_groups.get(vg_name)
    if vg_w:
        obj.vertex_groups.remove(vg_w)


# ---------------------------------------------------------------------------
# SECTION 1A: OP_COMBAT_UNIFORM (ALL-QUAD MANIFOLD LOFT + POCKETS + KNEE PADS)
# ---------------------------------------------------------------------------
def build_combat_uniform(mats, col):
    """Build ``Op_Combat_Uniform`` with heroic proportions (0.48m shoulders, 0.33m waist),
    raglan seams, rolled cuffs (Z=1.12m), thigh pockets, knee pads (Z=0.50m),
    bloused ankles, Subdivision Surface (levels=2), and Displace (Strength=0.008)."""
    bm = bmesh.new()
    deform = bm.verts.layers.deform.verify()

    vg_names = [
        "VG_Cloth_Folds",
        "TAG_Cuff_Left", "TAG_Cuff_Right",
        "TAG_ArmPocket_Left", "TAG_ArmPocket_Right",
        "TAG_ThighPocket_Left", "TAG_ThighPocket_Right",
        "TAG_KneePad_Left", "TAG_KneePad_Right",
        "TAG_ZipPlacket",
    ]
    vg_idx = {nm: i for i, nm in enumerate(vg_names)}
    idx_folds = vg_idx["VG_Cloth_Folds"]

    # Material slots: 0 = camo, 1 = torso_shirt, 2 = forearm_skin, 3 = polymer (knee caps/zipper)
    mat_list = [mats["camo"], mats["torso_shirt"], mats["forearm_skin"], mats["polymer"]]

    # --- 1. Continuous 24-segment Torso + Pelvis Base (Z = 0.855m .. 1.545m) ---
    # Angle convention on Z-up XY ring: j=0 -> +X (Left), j=6 -> -Y (Front), j=12 -> -X (Right), j=18 -> +Y (Back)
    # Wait: math.cos(th), math.sin(th): th=0 -> +X, th=pi/2 -> +Y (Back), th=pi -> -X, th=3pi/2 -> -Y (Front).
    # Keep consistent: j=0 (+X), j=6 (+Y Back), j=12 (-X), j=18 (-Y Front).
    segs_torso = 24
    torso_stations = [
        # (z, rx, ry_front, ry_back, y_off, fold_w, mat_idx)
        (0.855, 0.174, 0.122, 0.132, 0.004, 0.35, 0),  # Pelvis base (trousers)
        (0.920, 0.172, 0.118, 0.128, 0.002, 0.40, 0),  # Upper hip / belt line
        (0.975, 0.168, 0.116, 0.116, 0.000, 0.70, 0),  # Waistband / bloused shirt bottom
        (1.030, 0.165, 0.112, 0.108, 0.000, 0.85, 1),  # Athletic waist (0.33m wide!)
        (1.135, 0.176, 0.118, 0.112, -0.002, 0.40, 1), # Lower ribcage / oblique taper
        (1.255, 0.190, 0.128, 0.118, -0.005, 0.20, 1), # Mid chest / lat flare
        (1.365, 0.198, 0.128, 0.116, -0.003, 0.18, 1), # Armpit floor / pectoral shelf
        (1.430, 0.198, 0.114, 0.108, 0.002, 0.15, 1),  # Mid armhole
        (1.495, 0.184, 0.095, 0.095, 0.004, 0.15, 1),  # Clavicle / trapezius top
        (1.525, 0.088, 0.072, 0.074, 0.004, 0.10, 0),  # Crye collar base (camo)
        (1.555, 0.076, 0.068, 0.070, 0.003, 0.05, 0),  # Raised Crye collar top
    ]

    torso_rings = []
    for si, (z, rx, ry_f, ry_b, y_off, fw, _mi) in enumerate(torso_stations):
        ring = []
        for j in range(segs_torso):
            th = (j / segs_torso) * math.tau
            ct, st = math.cos(th), math.sin(th)
            # Notice st < 0 is -Y (Front), st > 0 is +Y (Back)!
            ry = ry_f if st < 0.0 else ry_b
            # Subtle anatomical chest/back contour
            mod = 1.0 + 0.03 * math.cos(2.0 * th)
            if 1.18 <= z <= 1.40 and st < -0.2:
                mod += 0.04 * (1.0 - abs(ct))  # subtle pectoral projection
            if 0.85 <= z <= 0.96 and st > 0.25:
                mod += 0.05 * math.sin(th * 2.0) ** 2  # gluteal contour
            v = bm.verts.new((ct * rx * mod, y_off + st * ry * mod, z))
            v[deform][idx_folds] = fw
            ring.append(v)
        torso_rings.append(ring)

    torso_faces = []
    for si in range(len(torso_rings) - 1):
        r0, r1 = torso_rings[si], torso_rings[si + 1]
        mi = torso_stations[si][6]
        row_faces = []
        for j in range(segs_torso):
            jn = (j + 1) % segs_torso
            f = bm.faces.new((r0[j], r0[jn], r1[jn], r1[j]))
            f.material_index = mi
            row_faces.append(f)
        torso_faces.append(row_faces)

    # Cap Crye collar top inward cleanly so there is no thin open rim
    collar_top = torso_rings[-1]
    collar_in = [bm.verts.new((v.co.x * 0.84, v.co.y * 0.84, v.co.z - 0.025)) for v in collar_top]
    for j in range(segs_torso):
        jn = (j + 1) % segs_torso
        f = bm.faces.new((collar_top[j], collar_top[jn], collar_in[jn], collar_in[j]))
        f.material_index = 0
    _cap_ring(bm, collar_in, Vector((0, 0, -1)), cap_offset=0.01, mat_index=1)

    # --- 2. Crotch Saddle Y-Bifurcation -> Left (+X) & Right (-X) Tapered Cargo Legs ---
    p_ring = torso_rings[0]  # Z = 0.855, 24 verts
    v_front_mid = p_ring[18]  # -Y
    v_back_mid = p_ring[6]    # +Y
    v_crotch = bm.verts.new((0.0, 0.008, 0.805))
    v_crotch[deform][idx_folds] = 0.45

    # Ordered 14-vert loops sharing (v_front_mid -> v_crotch -> v_back_mid)
    # Left loop (+X): 18 -> 19..23 -> 0..6 -> v_crotch -> 18
    left_top_loop = [p_ring[j % 24] for j in range(18, 31)] + [v_crotch]
    # Right loop (-X): 6 -> 7..18 -> v_crotch -> 6
    right_top_loop = [p_ring[j] for j in range(6, 19)] + [v_crotch]

    for sx, loop_top in ((1, left_top_loop), (-1, right_top_loop)):
        # Compute loop center & normal radial directions for smooth leg extrusion
        leg_stations = [
            # (cx, cy, cz, rx, ry_f, ry_b, fold_w, harmonics)
            (sx * 0.100, -0.002, 0.770, 0.088, 0.094, 0.092, 0.55, ()),
            (sx * 0.104, -0.006, 0.650, 0.080, 0.084, 0.082, 0.35, ()),
            (sx * 0.107, -0.012, 0.550, 0.070, 0.073, 0.068, 0.65, ((4, 0.03, 0.3),)),  # Upper knee crease
            (sx * 0.108, -0.015, 0.500, 0.067, 0.072, 0.064, 0.35, ()),                 # Knee center Z=0.50
            (sx * 0.108, -0.006, 0.450, 0.066, 0.064, 0.068, 0.75, ((4, 0.035, 1.1),)), # Popliteal folds
            (sx * 0.108, 0.008, 0.340, 0.064, 0.056, 0.069, 0.30, ()),                  # Muscular calf
            (sx * 0.108, 0.002, 0.255, 0.063, 0.062, 0.062, 0.90, ((6, 0.05, 0.4),)),   # Bloused cuff flare
            (sx * 0.108, 0.003, 0.220, 0.057, 0.058, 0.058, 0.95, ((6, 0.04, 1.5),)),   # Bloused cuff gather
            (sx * 0.108, 0.004, 0.185, 0.043, 0.046, 0.046, 0.0, ()),                   # Tucked inside boot top
        ]
        # Build rings aligned by vertex angle around the leg center so twist = 0
        top_c = sum((v.co for v in loop_top), Vector()) / len(loop_top)
        base_angles = [math.atan2(v.co.y - top_c.y, v.co.x - top_c.x) for v in loop_top]

        leg_rings = [loop_top]
        for cx, cy, cz, rx, ry_f, ry_b, fw, harm in leg_stations:
            ring = []
            for th in base_angles:
                ct, st = math.cos(th), math.sin(th)
                ry = ry_f if st < 0.0 else ry_b
                mod = 1.0
                for freq, amp, ph in harm:
                    mod += amp * math.cos(freq * th + ph)
                v = bm.verts.new((cx + ct * rx * mod, cy + st * ry * mod, cz))
                v[deform][idx_folds] = fw
                ring.append(v)
            leg_rings.append(ring)

        # Bridge loop_top -> first leg ring with exact winding matching torso
        _bridge_rings(bm, leg_rings, mat_indices=[0] * (len(leg_rings) - 1))
        _cap_ring(bm, leg_rings[-1], Vector((0, 0, -1)), cap_offset=0.015, mat_index=0)

    # --- 3. Cut All-Quad Raglan Armholes (rows 6..8, 4 columns) -> Extrude A-Pose Sleeves & Forearms ---
    # Torso face rows: 6 is Z=1.365..1.430, 7 is Z=1.430..1.495.
    # Left side faces around j=0: columns j=22, 23, 0, 1 (boundary = 12 verts).
    # Right side faces around j=12: columns j=10, 11, 12, 13 (boundary = 12 verts).
    for sx, col_indices in ((1, (22, 23, 0, 1)), (-1, (10, 11, 12, 13))):
        to_del = []
        for ri in (6, 7):
            for ci in col_indices:
                to_del.append(torso_faces[ri][ci])
        bmesh.ops.delete(bm, geom=to_del, context="FACES")

        # Extract the exact 12 boundary vertices in ordered circular order around the armhole
        r6, r7, r8 = torso_rings[6], torso_rings[7], torso_rings[8]
        c0, c1, c2, c3, c4 = col_indices[0], col_indices[1], col_indices[2], col_indices[3], (col_indices[3] + 1) % 24
        armhole = [
            r6[c0], r6[c1], r6[c2], r6[c3], r6[c4],
            r7[c4], r8[c4], r8[c3], r8[c2], r8[c1], r8[c0], r7[c0],
        ]
        # Compute local angle of each armhole vertex around its armhole plane so extruded rings align cleanly
        ah_center = sum((v.co for v in armhole), Vector()) / len(armhole)
        sh_pt = Vector((sx * SHOULDER_X, 0.005, 1.480))
        el_pt = Vector((sx * ELBOW_X, 0.022, 1.265))
        # Rolled cuff at exact Z = 1.120m along forearm
        t_cuff = (1.265 - 1.120) / (1.265 - 1.045)
        wr_pt = Vector((sx * WRIST_X, -0.025, 1.045))
        cuff_pt = el_pt.lerp(wr_pt, t_cuff)
        skin_end = el_pt.lerp(wr_pt, 1.03)

        # Spine along arm for parallel-transport frames
        arm_pts = [
            ah_center,
            sh_pt + Vector((sx * 0.032, 0.0, -0.015)),  # Deltoid cap (outer edge ~0.24m -> 0.48m total!)
            sh_pt.lerp(el_pt, 0.50),                    # Bicep/tricep mid
            el_pt,                                      # Elbow joint
            el_pt.lerp(cuff_pt, 0.65),                  # Upper forearm sleeve
            cuff_pt + Vector((0, 0, 0.010)),            # Above rolled cuff (Z ~ 1.13m)
            cuff_pt,                                    # Rolled cuff step-in (Z = 1.12m)
            cuff_pt.lerp(wr_pt, 0.50),                  # Exposed forearm skin mid
            skin_end,                                   # Forearm skin tucked into glove cuff
        ]
        arm_specs = [
            # (rx, ry, fold_w, mat_idx_to_next, harm)
            (0.068, 0.072, 0.25, 0, ()),   # Deltoid cap
            (0.065, 0.068, 0.35, 0, ()),   # Bicep
            (0.056, 0.056, 0.90, 0, ((4, 0.05, 0.5),)),  # Elbow cloth folds!
            (0.058, 0.058, 0.60, 0, ()),   # Forearm sleeve
            (0.054, 0.054, 0.70, 0, ()),   # Sleeve just above roll
            (0.042, 0.038, 0.00, 2, ()),   # Step-in under rolled cuff -> forearm skin
            (0.039, 0.035, 0.00, 2, ()),   # Forearm skin
            (0.033, 0.029, 0.00, 2, ()),   # Wrist tucked inside glove
        ]

        frames = _parallel_transport_frames(arm_pts)
        # Parameterize armhole vertices in frame[0] local polar coordinates
        _, rx0, ry0 = frames[0]
        hole_angles = []
        for v in armhole:
            dv = v.co - ah_center
            hole_angles.append(math.atan2(dv.dot(ry0), dv.dot(rx0)))

        arm_rings = [armhole]
        mat_spans = []
        for si in range(1, len(arm_pts)):
            pos = arm_pts[si]
            _, x_ax, y_ax = frames[si]
            rx, ry, fw, midx, harm = arm_specs[si - 1]
            ring = []
            for th in hole_angles:
                ct, st = math.cos(th), math.sin(th)
                mod = 1.0
                for freq, amp, ph in harm:
                    mod += amp * math.cos(freq * th + ph)
                v = bm.verts.new(pos + x_ax * (ct * rx * mod) + y_ax * (st * ry * mod))
                v[deform][idx_folds] = fw
                ring.append(v)
            arm_rings.append(ring)
            mat_spans.append(midx)

        # Ensure consistent outward winding by testing first quad normal against radial vector
        r0, r1 = arm_rings[0], arm_rings[1]
        test_n = (r0[1].co - r0[0].co).cross(r1[0].co - r0[0].co)
        out_v = r0[0].co - ah_center
        if test_n.dot(out_v) < 0.0:
            arm_rings = [list(reversed(r)) for r in arm_rings]

        _bridge_rings(bm, arm_rings, mat_indices=mat_spans)
        _cap_ring(bm, arm_rings[-1], frames[-1][0], cap_offset=0.008, mat_index=2)

    # --- 4. Rolled Forearm Cuffs (Z = 1.12m), Upper-Arm Pockets, Thigh Cargo Pockets & Knee Pads (Z = 0.50m) ---
    for sx in (1, -1):
        side = "Left" if sx > 0 else "Right"
        el_pt = Vector((sx * ELBOW_X, 0.022, 1.265))
        wr_pt = Vector((sx * WRIST_X, -0.025, 1.045))
        t_cuff = (1.265 - 1.120) / (1.265 - 1.045)
        cuff_pt = el_pt.lerp(wr_pt, t_cuff)
        arm_dir = (wr_pt - el_pt).normalized()

        # Rolled forearm cuff collar at Z = 1.12m (layered thick fabric roll)
        cuff_st = [
            (cuff_pt - arm_dir * 0.036, 0.056, 0.055, 0.055),
            (cuff_pt - arm_dir * 0.020, 0.065, 0.064, 0.064, ((5, 0.03, 0.2),)),
            (cuff_pt - arm_dir * 0.004, 0.066, 0.065, 0.065, ((5, 0.035, 1.1),)),
            (cuff_pt + arm_dir * 0.010, 0.056, 0.055, 0.055),
        ]
        cv, _ = _add_lofted_tube(bm, cuff_st, segs=16, cap_start=True, cap_end=True, mat_index=0,
                                 tag_group=vg_idx[f"TAG_Cuff_{side}"], tag_layer=deform)
        for v in cv:
            v[deform][idx_folds] = 0.70

        # Upper-arm Crye sleeve pocket + Velcro panel
        sh_pt = Vector((sx * SHOULDER_X, 0.005, 1.480))
        ua_mid = sh_pt.lerp(el_pt, 0.42)
        ua_dir = (el_pt - sh_pt).normalized()
        ua_rot_y = math.atan2(ua_dir.x, -ua_dir.z)
        _add_box(bm, ua_mid + Vector((sx * 0.052, 0.0, 0.0)), (0.018, 0.078, 0.110),
                 rot_euler=(0.0, sx * ua_rot_y * (-sx), 0.0), mat_index=0, sub_x=1, sub_y=2, sub_z=2,
                 tag_group=vg_idx[f"TAG_ArmPocket_{side}"], tag_layer=deform)

        # Pleated Thigh Bellow Cargo Pocket + Top Flap (Z = 0.60..0.77m)
        _add_box(bm, (sx * 0.178, 0.002, 0.675), (0.030, 0.125, 0.155),
                 rot_euler=(0.0, sx * 0.04, 0.0), mat_index=0, sub_x=1, sub_y=2, sub_z=2,
                 tag_group=vg_idx[f"TAG_ThighPocket_{side}"], tag_layer=deform)
        _add_box(bm, (sx * 0.184, 0.002, 0.742), (0.026, 0.130, 0.036),
                 rot_euler=(0.0, sx * 0.05, 0.0), mat_index=0, sub_x=1, sub_y=2, sub_z=1,
                 tag_group=vg_idx[f"TAG_ThighPocket_{side}"], tag_layer=deform)

        # Articulated Integrated Knee Pad at exact Z = 0.50m (cordura surround + hard polymer shell)
        _add_curved_panel(bm, (sx * KNEE_X, -0.072, 0.500), arc_width=0.110, arc_depth=0.025,
                          height=0.118, curve_radius=0.075, thickness=0.016, cols=6, rows=4,
                          face_dir=-1.0, mat_index=0,
                          tag_group=vg_idx[f"TAG_KneePad_{side}"], tag_layer=deform)
        kv = _add_curved_panel(bm, (sx * KNEE_X, -0.083, 0.500), arc_width=0.082, arc_depth=0.020,
                               height=0.088, curve_radius=0.070, thickness=0.014, cols=6, rows=4,
                               face_dir=-1.0, mat_index=3,
                               tag_group=vg_idx[f"TAG_KneePad_{side}"], tag_layer=deform)
        for v in kv:
            v[deform][idx_folds] = 0.0

    # Front Crye quarter-zip placket at collar/upper chest
    _add_box(bm, (0.0, -0.086, 1.485), (0.022, 0.014, 0.115),
             rot_euler=(math.radians(-18.0), 0.0, 0.0), mat_index=3, sub_x=1, sub_y=1, sub_z=2,
             tag_group=vg_idx["TAG_ZipPlacket"], tag_layer=deform)

    obj = _finalize_bmesh("Op_Combat_Uniform", bm, mat_list, col, smooth=True)
    # Register VG_Cloth_Folds + TAG_* vertex groups matching bmesh deform indices 0..N
    for nm in vg_names:
        obj.vertex_groups.new(name=nm)

    # Subdivision Surface (levels=2) + Displace (Musgrave directional cloth folds, Strength=0.008)
    sub = obj.modifiers.new("Subdivision", "SUBSURF")
    sub.levels = 2
    sub.render_levels = 2

    tex = bpy.data.textures.new("TEX_Cloth_Compression_Folds", type="MUSGRAVE")
    tex.musgrave_type = "RIDGED_MULTIFRACTAL"
    tex.noise_scale = 0.038
    tex.octaves = 3.0
    tex.lacunarity = 2.1
    tex.dimension_max = 1.15

    disp = obj.modifiers.new("Cloth_Folds_Displace", "DISPLACE")
    disp.texture = tex
    disp.texture_coords = "GLOBAL"
    disp.direction = "NORMAL"
    disp.strength = 0.008
    disp.mid_level = 0.5
    disp.vertex_group = "VG_Cloth_Folds"

    return obj


# ---------------------------------------------------------------------------
# HAND FRAME & FINGER GEOMETRY SPEC (SHARED BETWEEN GLOVES & ARMATURE BONES)
# ---------------------------------------------------------------------------
def _hand_frame(sx):
    """Return wrist pos and orthonormal (hand_axis, hand_dorsal, hand_anterior) for side ``sx`` (+1=L, -1=R)."""
    wr = Vector((sx * WRIST_X, -0.025, 1.045))
    # Left (+1) hand points down and outward along A-pose, palm slightly inward (-X), thumb anterior (-Y)
    axis = Vector((sx * 0.45, -0.08, -0.89)).normalized()
    # Back of hand faces outward-forward (+sx*X, -Y*0.25, +Z*0.45)
    raw_dorsal = Vector((sx * 0.85, -0.18, 0.48))
    dorsal = (raw_dorsal - axis * axis.dot(raw_dorsal)).normalized()
    # Anterior (-Y direction toward thumb): for Left (+1), axis.cross(dorsal) points toward -Y!
    anterior = axis.cross(dorsal).normalized() if sx == 1 else dorsal.cross(axis).normalized()
    return wr, axis, dorsal, anterior


def _finger_chain_joints(sx):
    """Return exact 3D joint positions for all 5 fingers on side ``sx`` (used by both glove mesh & bones)."""
    wr, axis, dorsal, anterior = _hand_frame(sx)
    chains = {}

    # Thumb: 3 bones (Metacarpal, Proximal, Distal) starting near radial wrist
    t0 = wr + axis * 0.018 + anterior * 0.020 - dorsal * 0.008
    t_dir0 = (axis * 0.60 + anterior * 0.78 - dorsal * 0.18).normalized()
    t1 = t0 + t_dir0 * 0.034
    t_dir1 = (axis * 0.72 + anterior * 0.64 - dorsal * 0.25).normalized()
    t2 = t1 + t_dir1 * 0.028
    t_dir2 = (axis * 0.80 + anterior * 0.48 - dorsal * 0.35).normalized()
    t3 = t2 + t_dir2 * 0.023
    chains["Thumb"] = [(t0, t1, 0.0105), (t1, t2, 0.0092), (t2, t3, 0.0078)]

    # 4 Fingers (Index, Middle, Ring, Little): 3 phalanges each (Proximal, Intermediate, Distal)
    specs = [
        ("Index",  +0.028, 0.082, 0.036, 0.024, 0.019, 0.0090),
        ("Middle", +0.009, 0.085, 0.041, 0.027, 0.021, 0.0094),
        ("Ring",   -0.010, 0.082, 0.037, 0.025, 0.019, 0.0088),
        ("Little", -0.028, 0.075, 0.030, 0.020, 0.017, 0.0078),
    ]
    for fname, ant_off, palm_reach, l0, l1, l2, rad in specs:
        p0 = wr + axis * palm_reach + anterior * ant_off
        d0 = (axis * 0.96 - dorsal * 0.26 + anterior * (ant_off * 1.2)).normalized()
        p1 = p0 + d0 * l0
        d1 = (axis * 0.86 - dorsal * 0.50).normalized()
        p2 = p1 + d1 * l1
        d2 = (axis * 0.74 - dorsal * 0.67).normalized()
        p3 = p2 + d2 * l2
        chains[fname] = [(p0, p1, rad), (p1, p2, rad * 0.88), (p2, p3, rad * 0.74)]
    return chains


# ---------------------------------------------------------------------------
# SECTION 1B: OP_TACTICAL_GLOVES_AND_BOOTS
# ---------------------------------------------------------------------------
def build_gloves_and_boots(mats, col):
    """Build 5-fingered articulated tactical gloves with molded carbon knuckle guards
    and high-ankle lugged combat boots (Z = 0.0m .. 0.22m)."""
    bm = bmesh.new()
    deform = bm.verts.layers.deform.verify()

    # Semantic tag groups to guarantee clean finger/boot skinning refinement
    tag_names = []
    for side in ("Left", "Right"):
        tag_names.append(f"TAG_Glove_{side}")
        tag_names.append(f"TAG_Boot_{side}")
        for fn in FINGER_ORDER:
            tag_names.append(f"TAG_{side}{fn}")
    tag_idx = {nm: i for i, nm in enumerate(tag_names)}

    mat_list = [mats["leather"], mats["carbon"], mats["cordura"], mats["polymer"]]

    # --- 1. 5-Fingered Articulated Tactical Gloves ---
    for sx, side in ((1, "Left"), (-1, "Right")):
        wr, axis, dorsal, anterior = _hand_frame(sx)
        glove_tg = tag_idx[f"TAG_Glove_{side}"]

        # Wrist gauntlet cuff + Clarino palm body
        palm_stations = [
            (wr - axis * 0.030, 0.041, 0.036, 0.036),
            (wr - axis * 0.005, 0.038, 0.033, 0.033),
            (wr + axis * 0.035, 0.044, 0.022, 0.022),
            (wr + axis * 0.072, 0.043, 0.017, 0.017),
            (wr + axis * 0.088, 0.038, 0.013, 0.013),
        ]
        # Build palm using explicit local frame aligned to (anterior, dorsal)
        palm_rings = []
        palm_verts = []
        for pos, w_ant, t_dor, t_pal in palm_stations:
            ring = []
            for j in range(14):
                th = (j / 14) * math.tau
                ct, st = math.cos(th), math.sin(th)
                td = t_dor if st >= 0.0 else t_pal
                v = bm.verts.new(pos + anterior * (ct * w_ant) + dorsal * (st * td))
                ring.append(v)
                palm_verts.append(v)
            palm_rings.append(ring)
        _bridge_rings(bm, palm_rings, mat_indices=[2, 0, 0, 0])
        _cap_ring(bm, list(reversed(palm_rings[0])), -axis, 0.004, mat_index=2,
                  tag_group=glove_tg, tag_layer=deform)
        _cap_ring(bm, palm_rings[-1], axis, 0.006, mat_index=0,
                  tag_group=glove_tg, tag_layer=deform)
        for v in palm_verts:
            v[deform][glove_tg] = 1.0

        # Orthonormal right-handed hand basis (x_lat=across knuckles, dorsal=back of hand, axis=along fingers)
        hand_lat = axis.cross(dorsal).normalized()
        hand_rot = Matrix((hand_lat, dorsal, axis)).transposed()

        # Reinforced Clarino palm grip pad (flush on palm side)
        pad_c = wr + axis * 0.048 - dorsal * 0.015
        _add_box(bm, pad_c, (0.056, 0.008, 0.044),
                 rot_matrix=hand_rot, mat_index=0,
                 tag_group=glove_tg, tag_layer=deform)

        # Molded Carbon-Fiber Knuckle Guard across MCP joints (4 sculpted ridges flush on back of glove)
        for ant_off in (-0.025, -0.008, 0.009, 0.026):
            kc = wr + axis * 0.075 + anterior * ant_off + dorsal * 0.014
            _add_lofted_tube(bm, [
                (kc - axis * 0.012, 0.0085, 0.0075, 0.0075),
                (kc,                 0.0105, 0.0090, 0.0090),
                (kc + axis * 0.012, 0.0080, 0.0070, 0.0070),
            ], segs=10, cap_start=True, cap_end=True, mat_index=1,
               tag_group=glove_tg, tag_layer=deform)
        # Carbon guard bridge shell aligned flush with dorsal surface
        k_bar = wr + axis * 0.075 + dorsal * 0.015
        _add_box(bm, k_bar, (0.070, 0.009, 0.022),
                 rot_matrix=hand_rot, mat_index=1,
                 tag_group=glove_tg, tag_layer=deform)

        # 5 Articulated Fingers (3 phalanges each, coaxially aligned to finger bones)
        chains = _finger_chain_joints(sx)
        for fn in FINGER_ORDER:
            ftg = tag_idx[f"TAG_{side}{fn}"]
            segs_list = chains[fn]
            p_start = segs_list[0][0]
            p_j1 = segs_list[0][1]
            p_j2 = segs_list[1][1]
            p_tip = segs_list[2][1]
            r0, r1, r2 = segs_list[0][2], segs_list[1][2], segs_list[2][2]
            f_stations = [
                (p_start,               r0 * 1.04, r0, r0),
                (p_start.lerp(p_j1, 0.5), r0 * 0.96, r0 * 0.94, r0 * 0.94),
                (p_j1,                  r0 * 0.95, r0 * 0.92, r0 * 0.92),
                (p_j1.lerp(p_j2, 0.5),  r1 * 0.92, r1 * 0.90, r1 * 0.90),
                (p_j2,                  r1 * 0.88, r1 * 0.86, r1 * 0.86),
                (p_tip,                 r2 * 0.78, r2 * 0.74, r2 * 0.74),
            ]
            _add_lofted_tube(bm, f_stations, segs=10, cap_start=True, cap_end=True,
                             mat_index=0, tag_group=ftg, tag_layer=deform)
            # Molded carbon/rubber dorsal knuckle bumper aligned flush to proximal phalanx axis
            f_z = (p_j1 - p_start).normalized()
            f_y = (dorsal - f_z * f_z.dot(dorsal)).normalized()
            f_x = f_y.cross(f_z).normalized()
            f_rot = Matrix((f_x, f_y, f_z)).transposed()
            bumper_c = p_start.lerp(p_j1, 0.52) + f_y * (r0 * 0.85)
            _add_box(bm, bumper_c, (r0 * 1.35, r0 * 0.55, (p_j1 - p_start).length * 0.44),
                     rot_matrix=f_rot, mat_index=1,
                     tag_group=ftg, tag_layer=deform)

    # --- 2. High-Ankle Lugged Tactical Combat Boots (Z = 0.00m .. 0.22m) ---
    for sx, side in ((1, "Left"), (-1, "Right")):
        bx = sx * ANKLE_X
        boot_tg = tag_idx[f"TAG_Boot_{side}"]

        # Upper high-ankle shaft + padded collar (Z = 0.06m .. 0.22m)
        shaft_st = [
            ((bx, 0.010, 0.055), 0.052, 0.062, 0.054),
            ((bx, 0.008, 0.095), 0.051, 0.056, 0.052),
            ((bx, 0.004, 0.145), 0.053, 0.057, 0.053),
            ((bx, 0.003, 0.195), 0.055, 0.059, 0.055),
            ((bx, 0.003, 0.220), 0.057, 0.061, 0.057),
        ]
        _add_lofted_tube(bm, shaft_st, segs=16, cap_start=True, cap_end=True,
                         mat_per_span=[0, 2, 2, 0], tag_group=boot_tg, tag_layer=deform)

        # Boot foot vamp & armored toe box (heel +0.070 -> toe -0.195, Z = 0.022 .. 0.085)
        foot_st = [
            ((bx,  0.072, 0.056), 0.044, 0.036, 0.034),  # Heel back
            ((bx,  0.030, 0.056), 0.048, 0.039, 0.036),  # Heel seat
            ((bx, -0.028, 0.052), 0.048, 0.034, 0.033),  # Midfoot arch
            ((bx, -0.095, 0.048), 0.052, 0.030, 0.028),  # Ball of foot
            ((bx, -0.155, 0.044), 0.050, 0.026, 0.024),  # Toe cap transition
            ((bx, -0.195, 0.040), 0.038, 0.019, 0.018),  # Armored toe tip
        ]
        _add_lofted_tube(bm, foot_st, segs=16, cap_start=True, cap_end=True,
                         mat_index=0, tag_group=boot_tg, tag_layer=deform)

        # Reinforced molded heel counter (Y = +0.02 .. +0.078, Z = 0.025 .. 0.115)
        _add_curved_panel(bm, (bx, 0.056, 0.070), arc_width=0.092, arc_depth=0.022,
                          height=0.088, curve_radius=0.048, thickness=0.009, cols=6, rows=3,
                          face_dir=+1.0, mat_index=3, tag_group=boot_tg, tag_layer=deform)

        # Armored rubberized toe cap bumper (Y = -0.145 .. -0.200)
        _add_curved_panel(bm, (bx, -0.178, 0.044), arc_width=0.088, arc_depth=0.022,
                          height=0.042, curve_radius=0.048, thickness=0.008, cols=6, rows=2,
                          face_dir=-1.0, mat_index=3, tag_group=boot_tg, tag_layer=deform)

        # Speed-lace eyelets & crossed tactical boot laces along front tongue (Z = 0.085 .. 0.195)
        for li in range(5):
            lz = 0.088 + li * 0.026
            ly = -0.068 + li * 0.006
            for lx_off in (-0.024, 0.024):
                _add_box(bm, (bx + lx_off, ly, lz), (0.008, 0.010, 0.009),
                         mat_index=3, tag_group=boot_tg, tag_layer=deform)
            _add_box(bm, (bx, ly - 0.004, lz + 0.006), (0.044, 0.006, 0.005),
                     rot_euler=(0.0, math.radians(18.0 if li % 2 == 0 else -18.0), 0.0),
                     mat_index=2, tag_group=boot_tg, tag_layer=deform)

        # EVA Midsole (Z = 0.016 .. 0.032) + Outsole base (Z = 0.008 .. 0.016)
        sole_st = [
            ((bx,  0.076, 0.021), 0.048, 0.012, 0.012),
            ((bx,  0.025, 0.021), 0.051, 0.012, 0.012),
            ((bx, -0.035, 0.021), 0.046, 0.012, 0.012),
            ((bx, -0.105, 0.021), 0.055, 0.012, 0.012),
            ((bx, -0.175, 0.021), 0.051, 0.012, 0.012),
            ((bx, -0.200, 0.021), 0.038, 0.011, 0.011),
        ]
        _add_lofted_tube(bm, sole_st, segs=12, cap_start=True, cap_end=True,
                         mat_index=3, tag_group=boot_tg, tag_layer=deform)

        # Deep Vibram-style treaded outsole lugs sitting flush on Z = 0.000m
        for ly, lw in ((0.056, 0.082), (0.022, 0.086), (-0.068, 0.088),
                       (-0.105, 0.094), (-0.142, 0.090), (-0.176, 0.072)):
            _add_box(bm, (bx, ly, 0.0055), (lw, 0.024, 0.011),
                     mat_index=3, tag_group=boot_tg, tag_layer=deform)

    obj = _finalize_bmesh("Op_Tactical_Gloves_And_Boots", bm, mat_list, col, smooth=True)
    for tname in tag_names:
        obj.vertex_groups.new(name=tname)

    bev = obj.modifiers.new("Gear_Bevel", "BEVEL")
    bev.width = 0.0014
    bev.segments = 1
    bev.limit_method = "ANGLE"
    bev.angle_limit = math.radians(38.0)
    bev.use_clamp_overlap = True

    return obj


# ---------------------------------------------------------------------------
# SECTION 2A: OP_PLATE_CARRIER_JPC
# ---------------------------------------------------------------------------
def build_plate_carrier(mats, col, uniform_obj):
    """Build JPC 2.0 Plate Carrier (Z = 1.05m..1.42m) fitted over ``Op_Combat_Uniform``
    with front/rear SAPI plates, skeletonized cummerbund, shoulder straps, 3 M4 mag pouches,
    admin pouch, PRC-152 radio + whip antenna, and rear hydration pack."""
    closest = _surface_query(uniform_obj)
    bm = bmesh.new()
    deform = bm.verts.layers.deform.verify()

    vg_names = ["VG_Wrap_JPC", "TAG_JPC_Rig"]
    vg_wrap, vg_rig = 0, 1
    mat_list = [mats["cordura"], mats["polymer"], mats["metal"], mats["camo"]]

    # 1. Front & Rear Angled Swimmer-Cut SAPI Ballistic Plates (Z = 1.05m .. 1.42m)
    fc_loc, _ = closest((0.0, -0.140, 1.240))
    rc_loc, _ = closest((0.0, +0.140, 1.240))
    _add_curved_panel(bm, (0.0, fc_loc.y - 0.015, 1.235), arc_width=0.258, arc_depth=0.032,
                      height=0.370, curve_radius=0.22, thickness=0.026, cols=8, rows=6,
                      face_dir=-1.0, tilt_x=math.radians(4.0), swimmer_taper=0.34,
                      mat_index=0, tag_group=vg_rig, tag_layer=deform)
    _add_curved_panel(bm, (0.0, rc_loc.y + 0.015, 1.235), arc_width=0.258, arc_depth=0.032,
                      height=0.370, curve_radius=0.22, thickness=0.026, cols=8, rows=6,
                      face_dir=+1.0, tilt_x=math.radians(-4.0), swimmer_taper=0.34,
                      mat_index=0, tag_group=vg_rig, tag_layer=deform)

    # MOLLE webbing rows across front & rear plate faces
    for row_z in (1.08, 1.13, 1.18, 1.25, 1.30, 1.35):
        f_pt, _ = closest((0.0, -0.14, row_z))
        _add_curved_panel(bm, (0.0, f_pt.y - 0.029, row_z), arc_width=0.210, arc_depth=0.018,
                          height=0.022, curve_radius=0.22, thickness=0.005, cols=6, rows=1,
                          face_dir=-1.0, mat_index=3, tag_group=vg_rig, tag_layer=deform)
        r_pt, _ = closest((0.0, +0.14, row_z))
        _add_curved_panel(bm, (0.0, r_pt.y + 0.029, row_z), arc_width=0.210, arc_depth=0.018,
                          height=0.022, curve_radius=0.22, thickness=0.005, cols=6, rows=1,
                          face_dir=+1.0, mat_index=3, tag_group=vg_rig, tag_layer=deform)

    # 2. Skeletonized 3-Band Cummerbund (wrapped tightly around torso ribs, isolated from arms)
    for band_z in (1.080, 1.130, 1.180):
        _wrap_band_around_target(
            bm, z_center=band_z, band_height=0.024, z_segs=1, segs=32, offset=0.006,
            target_closest=closest, mat_index=0, tag_group=vg_rig, tag_layer=deform,
            wrap_group=vg_wrap, radius_xy=(0.178, 0.118), thickness=0.007,
            probe_scale=1.06, x_bounds=(-0.205, 0.205),
        )

    # 3. Padded Shoulder Straps + Elastic Cable Routing Loops (Z = 1.40 .. 1.52)
    for sx in (-1, 1):
        strap_pts = [
            Vector((sx * 0.105, -0.095, 1.405)),
            Vector((sx * 0.112, -0.055, 1.472)),
            Vector((sx * 0.114,  0.000, 1.505)),
            Vector((sx * 0.112,  0.058, 1.474)),
            Vector((sx * 0.105,  0.095, 1.405)),
        ]
        # Snap strap underside onto shoulder trapezius surface + small offset
        snapped_st = []
        for pt in strap_pts:
            sp, nrm = closest(pt)
            c = sp + nrm * 0.011
            snapped_st.append((c, 0.032, 0.009, 0.009))
        _add_lofted_tube(bm, snapped_st, segs=8, cap_start=True, cap_end=True,
                         mat_index=0, tag_group=vg_rig, tag_layer=deform)
        # Elastic routing loop on each shoulder pad
        lp_c, lp_n = closest((sx * 0.113, -0.030, 1.485))
        _add_box(bm, lp_c + lp_n * 0.011, (0.042, 0.018, 0.007),
                 rot_euler=(math.radians(-22.0), 0.0, 0.0), mat_index=1,
                 tag_group=vg_rig, tag_layer=deform)

    # 4. 3 Front M4 Magazine Pouches + 5.56 PMAGs + Retention Bungee Cords
    for mx in (-0.084, 0.0, 0.084):
        p_surf, p_nrm = closest((mx, -0.15, 1.135))
        ang_z = math.atan2(p_surf.x, -p_surf.y) * 0.55
        pouch_c = p_surf + p_nrm * 0.042
        _add_box(bm, pouch_c, (0.072, 0.038, 0.145), rot_euler=(math.radians(4.0), 0.0, ang_z),
                 mat_index=0, tag_group=vg_rig, tag_layer=deform, sub_x=2, sub_y=1, sub_z=2)
        # Seated 5.56 PMAG magazine top protruding out of pouch
        _add_box(bm, pouch_c + Vector((0.0, -0.002, 0.086)), (0.064, 0.025, 0.056),
                 rot_euler=(math.radians(6.0), 0.0, ang_z), mat_index=1,
                 tag_group=vg_rig, tag_layer=deform)
        # Elastic shock-cord retention bungee & pull tab
        _add_box(bm, pouch_c + Vector((0.0, -0.018, 0.114)), (0.022, 0.012, 0.012),
                 rot_euler=(0.0, 0.0, ang_z), mat_index=1,
                 tag_group=vg_rig, tag_layer=deform)
        for bx_off in (-0.024, 0.024):
            _add_box(bm, pouch_c + Vector((bx_off, -0.018, 0.056)), (0.005, 0.006, 0.110),
                     rot_euler=(0.0, 0.0, ang_z), mat_index=1,
                     tag_group=vg_rig, tag_layer=deform)

    # 5. Upper-Chest Admin Pouch + Velcro Morale Panel (Z = 1.25 .. 1.35)
    adm_s, adm_n = closest((0.0, -0.15, 1.300))
    _add_box(bm, adm_s + adm_n * 0.036, (0.175, 0.032, 0.092),
             rot_euler=(math.radians(6.0), 0.0, 0.0), mat_index=0,
             tag_group=vg_rig, tag_layer=deform, sub_x=2, sub_y=1, sub_z=1)
    _add_box(bm, adm_s + adm_n * 0.052, (0.110, 0.008, 0.052),
             rot_euler=(math.radians(6.0), 0.0, 0.0), mat_index=3,
             tag_group=vg_rig, tag_layer=deform)

    # 6. Shoulder/Chest-Mounted AN/PRC-152 Tactical Radio (+X Left Side) + Flexible Whip Antenna
    rad_s, rad_n = closest((0.128, -0.118, 1.215))
    rad_c = rad_s + rad_n * 0.024
    _add_box(bm, rad_c, (0.056, 0.036, 0.155),
             rot_euler=(math.radians(4.0), math.radians(-3.0), math.radians(-18.0)),
             mat_index=1, tag_group=vg_rig, tag_layer=deform, sub_x=1, sub_y=1, sub_z=2)
    # Frequency selector knob & PTT unit on left shoulder strap
    _add_box(bm, rad_c + Vector((0.004, -0.006, 0.086)), (0.015, 0.015, 0.020),
             mat_index=2, tag_group=vg_rig, tag_layer=deform)
    ptt_s, ptt_n = closest((0.112, -0.065, 1.385))
    _add_box(bm, ptt_s + ptt_n * 0.022, (0.042, 0.022, 0.054),
             rot_euler=(math.radians(-18.0), 0.0, math.radians(-15.0)),
             mat_index=1, tag_group=vg_rig, tag_layer=deform)
    # Flexible whip antenna routing upward behind the left shoulder (away from head/helmet)
    ant_base = rad_c + Vector((-0.012, 0.006, 0.080))
    _add_lofted_tube(bm, [
        (ant_base, 0.0060, 0.0060, 0.0060),
        (ant_base + Vector((0.006, 0.028, 0.075)), 0.0052, 0.0052, 0.0052),
        (ant_base + Vector((0.012, 0.060, 0.165)), 0.0042, 0.0042, 0.0042),
        (ant_base + Vector((0.018, 0.095, 0.265)), 0.0030, 0.0030, 0.0030),
    ], segs=8, cap_start=True, cap_end=True, mat_index=1, tag_group=vg_rig, tag_layer=deform)

    # 7. Rear Zip-On Hydration Pack (Y > 0, Z = 1.07 .. 1.40) + Right-Shoulder Hydration Tube
    hyd_s, hyd_n = closest((0.0, 0.15, 1.245))
    hyd_c = hyd_s + hyd_n * 0.058
    _add_box(bm, hyd_c, (0.220, 0.072, 0.320), rot_euler=(math.radians(-4.0), 0.0, 0.0),
             mat_index=0, tag_group=vg_rig, tag_layer=deform, sub_x=2, sub_y=1, sub_z=2)
    _add_box(bm, hyd_c + Vector((0.0, 0.036, -0.075)), (0.185, 0.044, 0.135),
             rot_euler=(math.radians(-4.0), 0.0, 0.0), mat_index=3,
             tag_group=vg_rig, tag_layer=deform)
    # Insulated hydration hose routing over Right (-X) shoulder strap
    _add_lofted_tube(bm, [
        (hyd_c + Vector((-0.080, 0.015, 0.150)), 0.0085, 0.0085, 0.0085),
        (Vector((-0.114, 0.065, 1.482)), 0.0085, 0.0085, 0.0085),
        (Vector((-0.118, 0.000, 1.522)), 0.0085, 0.0085, 0.0085),
        (Vector((-0.114, -0.068, 1.472)), 0.0085, 0.0085, 0.0085),
        (Vector((-0.108, -0.118, 1.365)), 0.0085, 0.0085, 0.0085),
    ], segs=8, cap_start=True, cap_end=True, mat_index=1, tag_group=vg_rig, tag_layer=deform)

    obj = _finalize_bmesh("Op_Plate_Carrier_JPC", bm, mat_list, col, smooth=True)
    for nm in vg_names:
        obj.vertex_groups.new(name=nm)

    sw = obj.modifiers.new("Shrinkwrap_JPC", "SHRINKWRAP")
    sw.target = uniform_obj
    sw.wrap_method = "NEAREST_SURFACEPOINT"
    sw.wrap_mode = "OUTSIDE_SURFACE"
    sw.offset = 0.005
    sw.vertex_group = "VG_Wrap_JPC"
    _bake_shrinkwrap(obj, "Shrinkwrap_JPC", "VG_Wrap_JPC")

    bev = obj.modifiers.new("Gear_Bevel", "BEVEL")
    bev.width = 0.0020
    bev.segments = 1
    bev.limit_method = "ANGLE"
    bev.angle_limit = math.radians(32.0)
    bev.use_clamp_overlap = True

    return obj


# ---------------------------------------------------------------------------
# SECTION 2B: OP_GUNFIGHTER_BELT (BELT, COBRA BUCKLE, POUCHES, DROP-LEG HOLSTER)
# ---------------------------------------------------------------------------
def build_gunfighter_belt(mats, col, uniform_obj):
    """Build two-piece Gunfighter battle belt (Z = 0.96m) with Cobra buckle,
    dual pistol mag pouches, dump pouch, IFAK, and right-thigh drop-leg pistol holster."""
    closest = _surface_query(uniform_obj)
    bm = bmesh.new()
    deform = bm.verts.layers.deform.verify()

    vg_names = ["VG_Wrap_Belt", "TAG_Belt_Torso", "TAG_Holster_Rig"]
    vg_wrap, vg_belt, vg_holster = 0, 1, 2
    mat_list = [mats["cordura"], mats["polymer"], mats["brass_cobra"], mats["metal"], mats["ifak_cross"]]

    # 1. Rigid Two-Piece Gunfighter Battle Belt centered at Z = 0.96m (inner liner + outer MOLLE band)
    # Sample top (0.984m) & bottom (0.936m) edges independently so Shrinkwrap never inverts a bevel corner
    belt_segs = 32
    belt_top_out, belt_bot_out, belt_top_in, belt_bot_in = [], [], [], []
    belt_verts = []
    for j in range(belt_segs):
        th = (j / belt_segs) * math.tau
        px, py = math.cos(th) * 0.195, math.sin(th) * 0.140
        for lst_in, lst_out, z_edge in (
            (belt_top_in, belt_top_out, 0.984),
            (belt_bot_in, belt_bot_out, 0.936),
        ):
            loc, _ = closest((px, py, z_edge))
            if not (-0.205 <= loc.x <= 0.205):
                loc = Vector((math.cos(th) * 0.172, math.sin(th) * 0.118, z_edge))
            rad = Vector((loc.x, loc.y, 0.0))
            rad = rad.normalized() if rad.length > 1e-4 else Vector((math.cos(th), math.sin(th), 0.0))
            vi = bm.verts.new((loc.x + rad.x * 0.006, loc.y + rad.y * 0.006, z_edge))
            vo = bm.verts.new((loc.x + rad.x * 0.017, loc.y + rad.y * 0.017, z_edge))
            vi[deform][vg_belt] = 1.0
            vo[deform][vg_belt] = 1.0
            vi[deform][vg_wrap] = 1.0
            lst_in.append(vi)
            lst_out.append(vo)
            belt_verts.extend((vi, vo))

    for j in range(belt_segs):
        jn = (j + 1) % belt_segs
        for quad, mi in (
            ((belt_bot_out[j], belt_bot_out[jn], belt_top_out[jn], belt_top_out[j]), 0),
            ((belt_top_in[j], belt_top_in[jn], belt_bot_in[jn], belt_bot_in[j]), 1),
            ((belt_top_out[j], belt_top_out[jn], belt_top_in[jn], belt_top_in[j]), 0),
            ((belt_bot_in[j], belt_bot_in[jn], belt_bot_out[jn], belt_bot_out[j]), 0),
        ):
            f = bm.faces.new(quad)
            f.material_index = mi

    # 2. Machined Cobra Buckle centered at Front (X = 0, Y < 0, Z = 0.96m)
    cb_s, cb_n = closest((0.0, -0.15, 0.960))
    cb_c = cb_s + cb_n * 0.018
    _add_box(bm, cb_c, (0.068, 0.018, 0.056), mat_index=3, tag_group=vg_belt, tag_layer=deform)
    for ex in (-0.036, 0.036):
        _add_box(bm, cb_c + Vector((ex, -0.002, 0.0)), (0.014, 0.014, 0.044),
                 mat_index=2, tag_group=vg_belt, tag_layer=deform)
    _add_box(bm, cb_c + Vector((-0.022, -0.008, 0.0)), (0.022, 0.008, 0.046),
             mat_index=2, tag_group=vg_belt, tag_layer=deform)

    # 3. Left-Front Dual Canted Pistol Mag Pouches (+X, Y < 0)
    for idx, (px, py, rot_z) in enumerate(((0.158, -0.068, -0.35), (0.174, -0.022, -0.15))):
        ms, mn = closest((px, py, 0.965))
        mc = ms + mn * 0.026
        _add_box(bm, mc + Vector((0, 0, 0.015)), (0.034, 0.044, 0.088),
                 rot_euler=(math.radians(-12.0), 0.0, rot_z),
                 mat_index=0, tag_group=vg_belt, tag_layer=deform)
        _add_box(bm, mc + Vector((0, -0.006, 0.066)), (0.026, 0.034, 0.024),
                 rot_euler=(math.radians(-12.0), 0.0, rot_z),
                 mat_index=1, tag_group=vg_belt, tag_layer=deform)

    # 4. Left-Rear Rolled Dump Pouch (+X, Y > 0)
    dp_s, dp_n = closest((0.150, 0.090, 0.915))
    dp_c = dp_s + dp_n * 0.042
    _add_lofted_tube(bm, [
        (dp_c - Vector((0, 0, 0.085)), 0.055, 0.048, 0.048, ((6, 0.06, 0.3),)),
        (dp_c,                         0.058, 0.050, 0.050, ((5, 0.05, 1.2),)),
        (dp_c + Vector((0, 0, 0.068)), 0.048, 0.042, 0.042),
    ], segs=14, cap_start=True, cap_end=True, mat_index=0, tag_group=vg_belt, tag_layer=deform)

    # 5. Center-Rear Horizontal Medical IFAK Pouch (X = 0, Y > 0, Z = 0.955m) + Tourniquet
    if_s, if_n = closest((0.0, 0.16, 0.955))
    if_c = if_s + if_n * 0.036
    _add_box(bm, if_c, (0.165, 0.062, 0.095), mat_index=0, tag_group=vg_belt, tag_layer=deform, sub_x=2)
    _add_box(bm, if_c + Vector((0.0, 0.032, 0.012)), (0.038, 0.008, 0.038),
             mat_index=4, tag_group=vg_belt, tag_layer=deform)
    # Tourniquet slung beneath IFAK
    _add_lofted_tube(bm, [
        (if_c + Vector((-0.072, 0.010, -0.058)), 0.018, 0.018, 0.018),
        (if_c + Vector((+0.072, 0.010, -0.058)), 0.018, 0.018, 0.018),
    ], segs=10, cap_start=True, cap_end=True, mat_index=1, tag_group=vg_belt, tag_layer=deform)

    # 6. Right-Thigh (-X) Drop-Leg Tactical Pistol Holster + Dual Conformal Leg Straps
    # Drop hanger UBL plate descending from right belt (-X)
    ubl_s, ubl_n = closest((-0.180, -0.012, 0.895))
    _add_box(bm, ubl_s + ubl_n * 0.016, (0.018, 0.068, 0.175),
             rot_euler=(0.0, math.radians(-6.0), 0.0),
             mat_index=1, tag_group=vg_holster, tag_layer=deform)

    # Molded Kydex ALS Holster Body + Weapon-Light Channel on Right Thigh (-X)
    hol_s, hol_n = closest((-0.185, -0.015, 0.765))
    hol_c = hol_s + hol_n * 0.026
    _add_box(bm, hol_c, (0.042, 0.082, 0.150),
             rot_euler=(math.radians(8.0), math.radians(-3.0), 0.0),
             mat_index=1, tag_group=vg_holster, tag_layer=deform, sub_x=1, sub_y=2, sub_z=2)
    # Contoured tactical weapon-light rib, retention hood & seated pistol slide + grip
    _add_box(bm, hol_c + Vector((-0.012, -0.026, -0.014)), (0.024, 0.026, 0.115),
             rot_euler=(math.radians(8.0), math.radians(-3.0), 0.0),
             mat_index=1, tag_group=vg_holster, tag_layer=deform)
    _add_box(bm, hol_c + Vector((0.0, 0.014, 0.086)), (0.028, 0.064, 0.036),
             rot_euler=(math.radians(8.0), 0.0, 0.0),
             mat_index=3, tag_group=vg_holster, tag_layer=deform)
    _add_box(bm, hol_c + Vector((0.0, 0.036, 0.058)), (0.028, 0.038, 0.086),
             rot_euler=(math.radians(-22.0), 0.0, 0.0),
             mat_index=1, tag_group=vg_holster, tag_layer=deform)

    # Dual horizontal thigh straps wrapping strictly around cylindrical right thigh (-X, Z = 0.705m & 0.760m)
    for strap_z in (0.705, 0.760):
        _wrap_band_around_target(
            bm, z_center=strap_z, band_height=0.024, z_segs=1, segs=22, offset=0.006,
            target_closest=closest, mat_index=0, center_xy=(-0.108, -0.004),
            tag_group=vg_holster, tag_layer=deform, wrap_group=vg_wrap,
            radius_xy=(0.068, 0.076), thickness=0.005, probe_scale=1.06,
            x_bounds=(-0.205, -0.038),
        )

    obj = _finalize_bmesh("Op_Gunfighter_Belt", bm, mat_list, col, smooth=True)
    for nm in vg_names:
        obj.vertex_groups.new(name=nm)

    sw = obj.modifiers.new("Shrinkwrap_Belt", "SHRINKWRAP")
    sw.target = uniform_obj
    sw.wrap_method = "NEAREST_SURFACEPOINT"
    sw.wrap_mode = "OUTSIDE_SURFACE"
    sw.offset = 0.005
    sw.vertex_group = "VG_Wrap_Belt"
    _bake_shrinkwrap(obj, "Shrinkwrap_Belt", "VG_Wrap_Belt")

    bev = obj.modifiers.new("Gear_Bevel", "BEVEL")
    bev.width = 0.0018
    bev.segments = 1
    bev.limit_method = "ANGLE"
    bev.angle_limit = math.radians(34.0)
    bev.use_clamp_overlap = True

    return obj


# ---------------------------------------------------------------------------
# SECTION 2C: OP_HELMET_AND_EMOJI_MASK (ZERO SKIN HEAD + FAST HELMET + MASK + HOLO)
# ---------------------------------------------------------------------------
def build_helmet_and_emoji_mask(mats, col):
    """Build full-enclosure ribbed balaclava (zero exposed skin), high-cut OPS-CORE FAST
    helmet (Z=1.67..1.82m), NVG shroud, ARC rails, ComTac comms headset, Faceless Ballistic
    Emoji Mask (``MAT_Mask_Emoji_Visor``), and Brow Holo Projector (``MAT_Mask_Holo_Brow``)."""
    bm = bmesh.new()
    deform = bm.verts.layers.deform.verify()

    # Semantic tags for rigging: 0=TAG_Head_Rigid, 1=TAG_Mask_Holo, 2=TAG_Balaclava_Neck
    vg_names = ["TAG_Head_Rigid", "TAG_Mask_Holo", "TAG_Balaclava_Neck"]
    tg_head, tg_holo, tg_neck = 0, 1, 2
    # Material slots: 0=balaclava, 1=fde_polymer, 2=polymer, 3=metal, 4=emoji_visor, 5=holo_brow
    mat_list = [
        mats["balaclava"], mats["fde_polymer"], mats["polymer"],
        mats["metal"], mats["emoji_visor"], mats["holo_brow"],
    ]

    # 1. Zero-Skin Full-Head & Neck Balaclava Shroud (Z = 1.465m tucked inside collar -> Z = 1.788m crown)
    bal_st = [
        ((0.0,  0.005, 1.465), 0.072, 0.068, 0.068),  # Deep inside Crye shirt collar
        ((0.0,  0.004, 1.525), 0.062, 0.062, 0.062),  # Neck gaiter
        ((0.0,  0.002, 1.575), 0.065, 0.076, 0.072),  # Chin / jaw seal
        ((0.0, -0.003, 1.630), 0.080, 0.096, 0.096),  # Mid face / cheekbones
        ((0.0, -0.002, 1.695), 0.086, 0.104, 0.104),  # Brow / temple
        ((0.0,  0.004, 1.755), 0.080, 0.096, 0.098),  # Upper cranium
        ((0.0,  0.006, 1.788), 0.054, 0.066, 0.068),  # Crown seal under helmet pads
    ]
    _add_lofted_tube(bm, bal_st, segs=22, cap_start=True, cap_end=True,
                     mat_index=0, tag_group=tg_neck, tag_layer=deform)

    # 2. High-Cut OPS-CORE FAST Ballistic Helmet Shell (Z = 1.670m .. 1.820m)
    # Build smooth curved high-cut outer + inner shell with clean ear cutouts
    helm_segs = 36
    helm_layers = [
        # (z_center, rx, ry_f, ry_b, y_off, side_cut_lift)
        (1.682, 0.105, 0.118, 0.128, 0.002, 0.036),  # Brim & high-cut ear arch
        (1.716, 0.108, 0.120, 0.130, 0.002, 0.014),  # Mid shell band
        (1.748, 0.103, 0.116, 0.124, 0.002, 0.004),  # Lower dome curve
        (1.778, 0.090, 0.103, 0.110, 0.003, 0.000),  # Upper dome curve
        (1.802, 0.068, 0.080, 0.086, 0.004, 0.000),  # Crown shoulder
        (1.815, 0.042, 0.050, 0.054, 0.005, 0.000),  # Upper crown
        (1.820, 0.020, 0.026, 0.028, 0.005, 0.000),  # Top apex (exact 1.82m!)
    ]
    outer_rings, inner_rings = [], []
    shell_verts = []
    for li, (zc, rx, ry_f, ry_b, y_off, cut_lift) in enumerate(helm_layers):
        r_out, r_in = [], []
        for j in range(helm_segs):
            th = (j / helm_segs) * math.tau
            ct, st = math.cos(th), math.sin(th)
            ry = ry_f if st < 0.0 else ry_b
            # High-cut ear-arch lift on lateral sides (|ct| > 0.55)
            ear_arch = max(0.0, abs(ct) - 0.35) / 0.65
            # Slight downward nape drop at back (st > 0.5)
            nape_drop = max(0.0, st - 0.45) * 0.024 if li == 0 else 0.0
            vz = zc + cut_lift * (ear_arch ** 1.4) - nape_drop
            vo = bm.verts.new((ct * rx, y_off + st * ry, vz))
            vi = bm.verts.new((ct * (rx - 0.011), y_off + st * (ry - 0.011), max(vz - 0.009, 1.675)))
            r_out.append(vo)
            r_in.append(vi)
            shell_verts.extend((vo, vi))
        outer_rings.append(r_out)
        inner_rings.append(r_in)

    _bridge_rings(bm, outer_rings, mat_indices=[1] * (len(outer_rings) - 1))
    # Bridge inner cavity reversed for inward normals, and connect lower brim rim
    for si in range(len(inner_rings) - 1):
        r0, r1 = inner_rings[si], inner_rings[si + 1]
        for j in range(helm_segs):
            jn = (j + 1) % helm_segs
            f = bm.faces.new((r0[jn], r0[j], r1[j], r1[jn]))
            f.material_index = 2
    for j in range(helm_segs):
        jn = (j + 1) % helm_segs
        f = bm.faces.new((inner_rings[0][j], inner_rings[0][jn], outer_rings[0][jn], outer_rings[0][j]))
        f.material_index = 2
    _cap_ring(bm, outer_rings[-1], Vector((0, 0, 1)), 0.002, mat_index=1,
              tag_group=tg_head, tag_layer=deform)
    _cap_ring(bm, list(reversed(inner_rings[-1])), Vector((0, 0, -1)), 0.002, mat_index=2,
              tag_group=tg_head, tag_layer=deform)
    for v in shell_verts:
        v[deform][tg_head] = 1.0

    # 3. Wilcox NVG Shroud, ARC Side Rails, Strobe & Rear Counterweight Pouch
    # Front Wilcox NVG shroud (Y < 0, Z = 1.725..1.775)
    _add_box(bm, (0.0, -0.119, 1.748), (0.048, 0.016, 0.052),
             rot_euler=(math.radians(14.0), 0.0, 0.0), mat_index=3, tag_group=tg_head, tag_layer=deform)
    _add_box(bm, (0.0, -0.125, 1.748), (0.030, 0.012, 0.036),
             rot_euler=(math.radians(14.0), 0.0, 0.0), mat_index=2, tag_group=tg_head, tag_layer=deform)
    # Left & Right ARC Side Rails + Right-side Helmet Task Light
    for sx in (-1, 1):
        _add_box(bm, (sx * 0.104, -0.010, 1.726), (0.012, 0.130, 0.022),
                 rot_euler=(math.radians(-6.0), 0.0, sx * math.radians(-10.0)),
                 mat_index=1, tag_group=tg_head, tag_layer=deform, sub_y=2)
        # Velcro loop panels on helmet sides
        _add_box(bm, (sx * 0.095, 0.015, 1.765), (0.008, 0.088, 0.044),
                 rot_euler=(0.0, sx * math.radians(-18.0), 0.0),
                 mat_index=0, tag_group=tg_head, tag_layer=deform)
    # Compact helmet task light on right ARC rail (-X)
    _add_lofted_tube(bm, [
        ((-0.116,  0.018, 1.732), 0.010, 0.010, 0.010),
        ((-0.116, -0.055, 1.722), 0.011, 0.011, 0.011),
    ], segs=10, cap_start=True, cap_end=True, mat_index=3, tag_group=tg_head, tag_layer=deform)
    # Rear Counterweight Pouch (Y > 0, Z = 1.675..1.738) + Top IR Strobe
    _add_box(bm, (0.0, 0.130, 1.702), (0.105, 0.028, 0.062),
             rot_euler=(math.radians(-12.0), 0.0, 0.0),
             mat_index=1, tag_group=tg_head, tag_layer=deform, sub_x=2)
    _add_box(bm, (0.0, 0.020, 1.816), (0.042, 0.062, 0.016),
             mat_index=2, tag_group=tg_head, tag_layer=deform)

    # 4. Over-Ear Tactical Comms Headset (Peltor ComTac cups + rail wires + boom mic)
    for sx in (-1, 1):
        # Outer contoured polymer ear-cup + foam cushion pressing flush onto balaclava
        cup_st = [
            ((sx * 0.086, 0.008, 1.642), 0.036, 0.044, 0.044),
            ((sx * 0.106, 0.008, 1.642), 0.034, 0.042, 0.042),
            ((sx * 0.120, 0.008, 1.642), 0.022, 0.028, 0.028),
        ]
        # Build lateral cup tube along X
        _add_lofted_tube(bm, [
            ((sx * 0.082, 0.008, 1.642), 0.036, 0.044, 0.044),
            ((sx * 0.105, 0.008, 1.642), 0.035, 0.042, 0.042),
            ((sx * 0.118, 0.008, 1.642), 0.024, 0.029, 0.029),
        ], segs=14, cap_start=True, cap_end=True, mat_per_span=[0, 2],
           tag_group=tg_head, tag_layer=deform)
        # Dual steel suspension wires from ARC rail down to ear-cup
        for wy in (-0.018, 0.030):
            _add_lofted_tube(bm, [
                ((sx * 0.108, wy, 1.720), 0.0028, 0.0028, 0.0028),
                ((sx * 0.115, wy * 0.5, 1.682), 0.0028, 0.0028, 0.0028),
                ((sx * 0.112, 0.008 + wy * 0.3, 1.652), 0.0028, 0.0028, 0.0028),
            ], segs=6, cap_start=True, cap_end=True, mat_index=3,
               tag_group=tg_head, tag_layer=deform)
    # Flexible boom microphone from Left (+X) ear-cup to left lower mask cheek
    _add_lofted_tube(bm, [
        (( 0.114, -0.020, 1.622), 0.0040, 0.0040, 0.0040),
        (( 0.105, -0.075, 1.602), 0.0038, 0.0038, 0.0038),
        (( 0.068, -0.108, 1.594), 0.0038, 0.0038, 0.0038),
        (( 0.036, -0.118, 1.590), 0.0075, 0.0075, 0.0075),  # Foam mic windscreen
    ], segs=8, cap_start=True, cap_end=True, mat_index=2, tag_group=tg_head, tag_layer=deform)

    # 5. Seamless Faceless Ballistic Emoji Mask (Z = 1.562m .. 1.702m) beneath Helmet Brim
    # Lower/outer armored ballistic cheek & jaw shell framing the OLED visor cleanly
    _add_curved_panel(bm, (0.0, -0.098, 1.596), arc_width=0.190, arc_depth=0.055,
                      height=0.072, curve_radius=0.095, thickness=0.014, cols=10, rows=4,
                      face_dir=-1.0, tilt_x=math.radians(10.0),
                      mat_index=2, tag_group=tg_head, tag_layer=deform)
    # Upper visor brow gasket sealing mask flush into helmet front brim
    _add_curved_panel(bm, (0.0, -0.102, 1.696), arc_width=0.194, arc_depth=0.050,
                      height=0.024, curve_radius=0.098, thickness=0.016, cols=10, rows=2,
                      face_dir=-1.0, mat_index=2, tag_group=tg_head, tag_layer=deform)
    # Left & Right slim contoured side cheek armor panels linking mask cleanly under ComTac ear-cups
    for sx in (-1, 1):
        _add_box(bm, (sx * 0.080, -0.056, 1.640), (0.012, 0.072, 0.078),
                 rot_euler=(math.radians(6.0), sx * math.radians(10.0), sx * math.radians(-28.0)),
                 mat_index=2, tag_group=tg_head, tag_layer=deform, sub_y=2, sub_z=2)
        # Side intake vent louvers on lower jaw shell
        _add_box(bm, (sx * 0.050, -0.104, 1.588), (0.026, 0.010, 0.020),
                 rot_euler=(0.0, 0.0, sx * math.radians(24.0)),
                 mat_index=3, tag_group=tg_head, tag_layer=deform)

    # Curved Panoramic OLED Emoji Visor Panel (MAT_Mask_Emoji_Visor, mat_index = 4)
    # Build explicit single-layer curved visor grid so UVs can be planar-projected cleanly to [0..1]
    visor_w, visor_h, visor_zc = 0.160, 0.088, 1.652
    visor_r = 0.098
    v_cols, v_rows = 12, 6
    visor_grid = []
    visor_verts = []
    half_vang = (visor_w * 0.5) / visor_r
    for r in range(v_rows + 1):
        vf = r / v_rows
        vz = visor_zc - visor_h * 0.5 + vf * visor_h
        row = []
        for c in range(v_cols + 1):
            uf = c / v_cols
            ang = (uf * 2.0 - 1.0) * half_vang
            vx = math.sin(ang) * visor_r
            vy = -0.012 - math.cos(ang) * visor_r  # Front apex at Y = -0.110m
            v = bm.verts.new((vx, vy, vz))
            v[deform][tg_head] = 1.0
            row.append(v)
            visor_verts.append(v)
        visor_grid.append(row)
    for r in range(v_rows):
        for c in range(v_cols):
            # Outward normal points toward -Y: (r, c) -> (r, c+1) -> (r+1, c+1) -> (r+1, c)
            # Check winding: dU is +X, dV is +Z. (+X) cross (+Z) = -Y! So CCW is (r,c)->(r,c+1)->(r+1,c+1)->(r+1,c)
            f = bm.faces.new((visor_grid[r][c], visor_grid[r][c + 1],
                              visor_grid[r + 1][c + 1], visor_grid[r + 1][c]))
            f.material_index = 4

    # 6. Brow Holo Projector Bar + Floating Cyan Holographic Visor (MAT_Mask_Holo_Brow, weighted 100% to Mask_Holo_Bone)
    # Compact emitter bar tucked cleanly behind the floating HUD arc under front helmet brim
    _add_box(bm, (0.0, -0.115, 1.703), (0.096, 0.018, 0.011),
             mat_index=3, tag_group=tg_holo, tag_layer=deform)
    for ex in (-0.032, 0.032):
        _add_box(bm, (ex, -0.123, 1.703), (0.014, 0.005, 0.007),
                 mat_index=5, tag_group=tg_holo, tag_layer=deform)

    # Floating translucent curved HUD brow arc 10mm proud of emitter lenses & upper emoji visor
    holo_w, holo_h, holo_zc, holo_r = 0.148, 0.032, 1.696, 0.108
    h_cols, h_rows = 12, 2
    holo_grid = []
    half_hang = (holo_w * 0.5) / holo_r
    for r in range(h_rows + 1):
        vf = r / h_rows
        hz = holo_zc - holo_h * 0.5 + vf * holo_h
        row = []
        for c in range(h_cols + 1):
            uf = c / h_cols
            ang = (uf * 2.0 - 1.0) * half_hang
            hx = math.sin(ang) * holo_r
            hy = -0.028 - math.cos(ang) * holo_r  # Front apex at Y = -0.136m (clear of emitter bar!)
            v = bm.verts.new((hx, hy, hz))
            v[deform][tg_holo] = 1.0
            row.append(v)
        holo_grid.append(row)
    for r in range(h_rows):
        for c in range(h_cols):
            f = bm.faces.new((holo_grid[r][c], holo_grid[r][c + 1],
                              holo_grid[r + 1][c + 1], holo_grid[r + 1][c]))
            f.material_index = 5

    obj = _finalize_bmesh("Op_Helmet_And_Emoji_Mask", bm, mat_list, col, smooth=True)
    for nm in vg_names:
        obj.vertex_groups.new(name=nm)

    bev = obj.modifiers.new("Gear_Bevel", "BEVEL")
    bev.width = 0.0016
    bev.segments = 1
    bev.limit_method = "ANGLE"
    bev.angle_limit = math.radians(34.0)
    bev.use_clamp_overlap = True

    return obj


# ---------------------------------------------------------------------------
# SMART UV UNWRAPPING + DEDICATED EMOJI VISOR & HOLO BROW UV PROJECTION
# ---------------------------------------------------------------------------
def unwrap_all_meshes(objs):
    """Apply Smart UV Project across all meshes, then re-project Emoji Visor and
    Holo Brow faces to clean [0..1] front UV coordinates so decals never split or flip."""
    bpy.ops.object.select_all(action="DESELECT")
    for obj in objs:
        bpy.context.view_layer.objects.active = obj
        obj.select_set(True)
        bpy.ops.object.mode_set(mode="EDIT")
        bpy.ops.mesh.select_all(action="SELECT")
        bpy.ops.uv.smart_project(angle_limit=math.radians(66.0), island_margin=0.015)
        bpy.ops.object.mode_set(mode="OBJECT")
        obj.select_set(False)

        # Clean front UV projection for MAT_Mask_Emoji_Visor & MAT_Mask_Holo_Brow
        me = obj.data
        visor_mi = next((i for i, m in enumerate(me.materials) if m and m.name == "MAT_Mask_Emoji_Visor"), -1)
        holo_mi = next((i for i, m in enumerate(me.materials) if m and m.name == "MAT_Mask_Holo_Brow"), -1)
        if visor_mi >= 0 or holo_mi >= 0:
            bm = bmesh.new()
            bm.from_mesh(me)
            uv_layer = bm.loops.layers.uv.verify()
            for mi, w, h, zc in ((visor_mi, 0.156, 0.088, 1.652), (holo_mi, 0.142, 0.032, 1.696)):
                if mi < 0:
                    continue
                for f in bm.faces:
                    if f.material_index != mi:
                        continue
                    for loop in f.loops:
                        co = loop.vert.co
                        # Viewer faces +Y (looking from -Y): -X is left (u=0), +X is right (u=1)
                        ang = math.atan2(co.x, max(-co.y, 0.04))
                        u = 0.5 + (ang * 0.098) / w
                        v = 0.5 + (co.z - zc) / h
                        loop[uv_layer].uv = (max(0.01, min(0.99, u)), max(0.01, min(0.99, v)))
            bm.to_mesh(me)
            bm.free()


# ---------------------------------------------------------------------------
# SECTION 3: GODOT 4 SKELETONPROFILEHUMANOID ARMATURE, AUTO HEAT + REFINEMENT
# ---------------------------------------------------------------------------
def build_godot_humanoid_armature(col):
    """Create ``Op_Armature`` with exact Godot 4 ``SkeletonProfileHumanoid`` bone names."""
    arm_data = bpy.data.armatures.new("Op_Armature")
    arm_obj = bpy.data.objects.new("Op_Armature", arm_data)
    col.objects.link(arm_obj)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="EDIT")

    eb = arm_data.edit_bones
    bones = []

    def add_b(name, parent_name, head, tail, roll=0.0):
        b = eb.new(name)
        b.head = Vector(head)
        b.tail = Vector(tail)
        b.roll = roll
        b.use_connect = False
        if parent_name:
            b.parent = eb[parent_name]
        bones.append(name)
        return b

    # Core Axial Chain (8 bones)
    add_b("Root", None, (0.0, 0.0, 0.0), (0.0, 0.0, 0.15))
    add_b("Hips", "Root", (0.0, 0.0, 0.94), (0.0, 0.0, 1.01))
    add_b("Spine", "Hips", (0.0, 0.0, 1.01), (0.0, 0.0, 1.14))
    add_b("Chest", "Spine", (0.0, 0.0, 1.14), (0.0, 0.0, 1.30))
    add_b("UpperChest", "Chest", (0.0, 0.0, 1.30), (0.0, 0.0, 1.50))
    add_b("Neck", "UpperChest", (0.0, 0.005, 1.50), (0.0, 0.002, 1.60))
    add_b("Head", "Neck", (0.0, 0.002, 1.60), (0.0, -0.004, 1.79))
    add_b("Mask_Holo_Bone", "Head", (0.0, -0.105, 1.700), (0.0, -0.155, 1.700))

    # Left & Right Arms + 30 Articulated Finger Bones
    for sx, side in ((1, "Left"), (-1, "Right")):
        sh = (sx * SHOULDER_X, 0.005, 1.480)
        el = (sx * ELBOW_X, 0.022, 1.265)
        wr = (sx * WRIST_X, -0.025, 1.045)
        _, axis, _, _ = _hand_frame(sx)
        hn_tail = Vector(wr) + axis * 0.085

        add_b(f"{side}Shoulder", "UpperChest", (sx * 0.055, 0.005, 1.465), sh)
        add_b(f"{side}UpperArm", f"{side}Shoulder", sh, el)
        add_b(f"{side}LowerArm", f"{side}UpperArm", el, wr)
        add_b(f"{side}Hand", f"{side}LowerArm", wr, hn_tail)

        chains = _finger_chain_joints(sx)
        # Thumb: Metacarpal -> Proximal -> Distal
        t0, t1, _ = chains["Thumb"][0]
        _, t2, _ = chains["Thumb"][1]
        _, t3, _ = chains["Thumb"][2]
        add_b(f"{side}ThumbMetacarpal", f"{side}Hand", t0, t1)
        add_b(f"{side}ThumbProximal", f"{side}ThumbMetacarpal", t1, t2)
        add_b(f"{side}ThumbDistal", f"{side}ThumbProximal", t2, t3)

        # Index, Middle, Ring, Little: Proximal -> Intermediate -> Distal
        for fn in ("Index", "Middle", "Ring", "Little"):
            p0, p1, _ = chains[fn][0]
            _, p2, _ = chains[fn][1]
            _, p3, _ = chains[fn][2]
            add_b(f"{side}{fn}Proximal", f"{side}Hand", p0, p1)
            add_b(f"{side}{fn}Intermediate", f"{side}{fn}Proximal", p1, p2)
            add_b(f"{side}{fn}Distal", f"{side}{fn}Intermediate", p2, p3)

    # Left & Right Legs (8 bones)
    for sx, side in ((1, "Left"), (-1, "Right")):
        hp = (sx * HIP_X, 0.000, 0.920)
        kn = (sx * KNEE_X, -0.015, 0.500)
        an = (sx * ANKLE_X, 0.005, 0.095)
        bl = (sx * ANKLE_X, -0.110, 0.032)
        to = (sx * ANKLE_X, -0.185, 0.025)
        add_b(f"{side}UpperLeg", "Hips", hp, kn)
        add_b(f"{side}LowerLeg", f"{side}UpperLeg", kn, an)
        add_b(f"{side}Foot", f"{side}LowerLeg", an, bl)
        add_b(f"{side}Toes", f"{side}Foot", bl, to)

    bpy.ops.object.mode_set(mode="OBJECT")
    return arm_obj, bones


def _dist_point_to_segments(vco, segs_a, segs_b):
    """Vectorized minimum Euclidean distance from N vertices to K bone segments."""
    ab = segs_b - segs_a
    ab_len2 = np.maximum(np.sum(ab * ab, axis=1), 1e-8)
    diff = vco[:, None, :] - segs_a[None, :, :]
    t = np.clip(np.sum(diff * ab[None, :, :], axis=2) / ab_len2[None, :], 0.0, 1.0)
    closest = segs_a[None, :, :] + t[:, :, None] * ab[None, :, :]
    return np.linalg.norm(vco[:, None, :] - closest, axis=2)


def _assign_gaussian_subset(obj, v_indices, bone_names, seg_map, sigma=0.045):
    """Replace weights on ``v_indices`` with normalized Gaussian distance weights over ``bone_names``."""
    if not v_indices:
        return
    nv = len(obj.data.vertices)
    vco = np.empty(nv * 3, dtype=np.float32)
    obj.data.vertices.foreach_get("co", vco)
    vco = vco.reshape(-1, 3)[v_indices]

    segs_a = np.array([seg_map[bn][0] for bn in bone_names], dtype=np.float32)
    segs_b = np.array([seg_map[bn][1] for bn in bone_names], dtype=np.float32)
    dist = _dist_point_to_segments(vco, segs_a, segs_b)
    w = np.exp(-((dist / sigma) ** 2))
    w_sum = np.sum(w, axis=1, keepdims=True)
    # Fallback to nearest bone if all Gaussian exponentials underflow at large distances
    zero_mask = (w_sum[:, 0] < 1e-12)
    if np.any(zero_mask):
        nearest = np.argmin(dist[zero_mask], axis=1)
        w[zero_mask, :] = 0.0
        w[zero_mask, nearest] = 1.0
        w_sum = np.sum(w, axis=1, keepdims=True)
    w /= np.maximum(w_sum, 1e-12)

    # Zero existing bone vertex groups on these vertices before writing clean subset
    for vg in obj.vertex_groups:
        if vg.name in seg_map:
            vg.remove(v_indices)
    for k, bn in enumerate(bone_names):
        vg = obj.vertex_groups.get(bn) or obj.vertex_groups.new(name=bn)
        col_w = w[:, k]
        for local_i in np.where(col_w > 0.005)[0]:
            vg.add([int(v_indices[local_i])], float(col_w[local_i]), "REPLACE")


def _tag_vertices(obj, tag_name):
    vg = obj.vertex_groups.get(tag_name)
    if vg is None:
        return []
    idx = vg.index
    out = []
    for v in obj.data.vertices:
        for g in v.groups:
            if g.group == idx and g.weight > 0.5:
                out.append(v.index)
                break
    return out


def rig_and_refine_weights(arm_obj, meshes):
    """Parent all meshes to ``Op_Armature`` with automatic heat weights
    (``parent_set(type='ARMATURE_AUTO')``) and perform clean rigger weight refinement."""
    # Ensure every mesh starts with zero transform offset
    bpy.ops.object.select_all(action="DESELECT")
    for m in meshes:
        m.select_set(True)
    arm_obj.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.parent_set(type="ARMATURE_AUTO")

    # Build bone segment dictionary in object space
    seg_map = {
        b.name: (np.array(b.head_local, dtype=np.float32), np.array(b.tail_local, dtype=np.float32))
        for b in arm_obj.data.bones
    }
    bone_set = set(seg_map.keys())

    # 1. Refine Op_Combat_Uniform: strip any Mask_Holo_Bone / Root / cross-side arm bleed,
    #    ensure zero orphaned vertices, clamp max 4 influences & normalize.
    uni = next(m for m in meshes if m.name == "Op_Combat_Uniform")
    for bname in ("Root", "Mask_Holo_Bone"):
        vg = uni.vertex_groups.get(bname)
        if vg:
            vg.remove(list(range(len(uni.data.vertices))))
    # Also isolate Left arm bones to X > 0.14 and Right arm bones to X < -0.14 so sleeves never pull ribs
    for v in uni.data.vertices:
        if abs(v.co.x) < 0.165 and v.co.z < 1.50:
            for side in ("Left", "Right"):
                for part in ("UpperArm", "LowerArm", "Hand"):
                    vg = uni.vertex_groups.get(side + part)
                    if vg:
                        vg.remove([v.index])

    # Explicit weights for disconnected uniform detail shells (cuffs, pockets, knee pads, placket)
    for side in ("Left", "Right"):
        _assign_gaussian_subset(uni, _tag_vertices(uni, f"TAG_Cuff_{side}"), [f"{side}LowerArm"], seg_map, sigma=0.05)
        _assign_gaussian_subset(uni, _tag_vertices(uni, f"TAG_ArmPocket_{side}"), [f"{side}UpperArm"], seg_map, sigma=0.06)
        _assign_gaussian_subset(uni, _tag_vertices(uni, f"TAG_ThighPocket_{side}"), [f"{side}UpperLeg"], seg_map, sigma=0.08)
        _assign_gaussian_subset(uni, _tag_vertices(uni, f"TAG_KneePad_{side}"), [f"{side}UpperLeg", f"{side}LowerLeg"], seg_map, sigma=0.055)
    _assign_gaussian_subset(uni, _tag_vertices(uni, "TAG_ZipPlacket"), ["Chest", "UpperChest", "Neck"], seg_map, sigma=0.06)

    # Fallback repair if Bone Heat left any vertex on Op_Combat_Uniform unweighted
    core_bones = [bn for bn in seg_map if bn not in ("Root", "Mask_Holo_Bone")]
    unweighted = []
    for v in uni.data.vertices:
        tot = sum(g.weight for g in v.groups if uni.vertex_groups[g.group].name in bone_set)
        if tot < 1e-4:
            unweighted.append(v.index)
    if unweighted:
        _assign_gaussian_subset(uni, unweighted, core_bones, seg_map, sigma=0.065)

    # 2. Refine Op_Tactical_Gloves_And_Boots: strict per-finger & per-boot chains
    gb = next(m for m in meshes if m.name == "Op_Tactical_Gloves_And_Boots")
    for sx, side in ((1, "Left"), (-1, "Right")):
        g_verts = _tag_vertices(gb, f"TAG_Glove_{side}")
        _assign_gaussian_subset(gb, g_verts, [f"{side}LowerArm", f"{side}Hand"], seg_map, sigma=0.045)

        t_verts = _tag_vertices(gb, f"TAG_{side}Thumb")
        _assign_gaussian_subset(gb, t_verts, [
            f"{side}Hand", f"{side}ThumbMetacarpal", f"{side}ThumbProximal", f"{side}ThumbDistal",
        ], seg_map, sigma=0.018)
        for fn in ("Index", "Middle", "Ring", "Little"):
            f_verts = _tag_vertices(gb, f"TAG_{side}{fn}")
            _assign_gaussian_subset(gb, f_verts, [
                f"{side}Hand", f"{side}{fn}Proximal", f"{side}{fn}Intermediate", f"{side}{fn}Distal",
            ], seg_map, sigma=0.016)

        b_verts = _tag_vertices(gb, f"TAG_Boot_{side}")
        _assign_gaussian_subset(gb, b_verts, [
            f"{side}LowerLeg", f"{side}Foot", f"{side}Toes",
        ], seg_map, sigma=0.055)

    # 3. Refine Op_Plate_Carrier_JPC: isolate plates/pouches/antenna to Spine/Chest/UpperChest (zero arm bleed)
    jpc = next(m for m in meshes if m.name == "Op_Plate_Carrier_JPC")
    jpc_verts = list(range(len(jpc.data.vertices)))
    _assign_gaussian_subset(jpc, jpc_verts, ["Spine", "Chest", "UpperChest"], seg_map, sigma=0.11)

    # 4. Refine Op_Gunfighter_Belt: battle belt on Hips/Spine, right-thigh holster + straps on RightUpperLeg/Hips
    belt = next(m for m in meshes if m.name == "Op_Gunfighter_Belt")
    belt_verts = _tag_vertices(belt, "TAG_Belt_Torso")
    _assign_gaussian_subset(belt, belt_verts, ["Hips", "Spine"], seg_map, sigma=0.085)
    hol_verts = _tag_vertices(belt, "TAG_Holster_Rig")
    if hol_verts:
        for vg in belt.vertex_groups:
            if vg.name in bone_set:
                vg.remove(hol_verts)
        vg_rul = belt.vertex_groups.get("RightUpperLeg") or belt.vertex_groups.new(name="RightUpperLeg")
        vg_hips = belt.vertex_groups.get("Hips") or belt.vertex_groups.new(name="Hips")
        for vi in hol_verts:
            z = belt.data.vertices[vi].co.z
            if z > 0.90:
                vg_hips.add([vi], 0.45, "REPLACE")
                vg_rul.add([vi], 0.55, "REPLACE")
            else:
                vg_rul.add([vi], 1.0, "REPLACE")

    # 5. Refine Op_Helmet_And_Emoji_Mask: rigid Head (1.0), Mask_Holo_Bone (1.0), smooth balaclava neck
    hm = next(m for m in meshes if m.name == "Op_Helmet_And_Emoji_Mask")
    head_verts = _tag_vertices(hm, "TAG_Head_Rigid")
    _assign_gaussian_subset(hm, head_verts, ["Head"], seg_map, sigma=0.50)

    holo_verts = _tag_vertices(hm, "TAG_Mask_Holo")
    _assign_gaussian_subset(hm, holo_verts, ["Mask_Holo_Bone"], seg_map, sigma=0.50)

    neck_verts = _tag_vertices(hm, "TAG_Balaclava_Neck")
    _assign_gaussian_subset(hm, neck_verts, ["UpperChest", "Neck", "Head"], seg_map, sigma=0.055)

    # Final pass: remove temporary TAG_* groups, limit to 4 bone influences & normalize
    for m in meshes:
        for vg in list(m.vertex_groups):
            if vg.name.startswith("TAG_"):
                m.vertex_groups.remove(vg)
        bpy.ops.object.select_all(action="DESELECT")
        m.select_set(True)
        bpy.context.view_layer.objects.active = m
        bpy.ops.object.vertex_group_limit_total(group_select_mode="BONE_DEFORM", limit=4)
        bpy.ops.object.vertex_group_normalize_all(group_select_mode="BONE_DEFORM", lock_active=False)


# ---------------------------------------------------------------------------
# MAIN BUILD & GLTF EXPORT
# ---------------------------------------------------------------------------
def build_tactical_operator(export_path=EXPORT_REL_PATH):
    """Build, rig, UV-unwrap, and export the Modern Tactical Operator to binary glTF."""
    col = setup_scene()
    mats = build_materials()

    # Section 1: Uniform + Gloves & Boots
    uniform_obj = build_combat_uniform(mats, col)
    gloves_boots_obj = build_gloves_and_boots(mats, col)

    # Evaluate uniform depsgraph before fitting hard-surface gear tightly over it
    bpy.context.view_layer.update()

    # Section 2: Modular Hard-Surface Tactical Gear
    jpc_obj = build_plate_carrier(mats, col, uniform_obj)
    belt_obj = build_gunfighter_belt(mats, col, uniform_obj)
    helmet_obj = build_helmet_and_emoji_mask(mats, col)

    meshes = [uniform_obj, gloves_boots_obj, jpc_obj, belt_obj, helmet_obj]
    unwrap_all_meshes(meshes)

    # Section 3: Godot 4 SkeletonProfileHumanoid Armature & Rigging
    arm_obj, bones = build_godot_humanoid_armature(col)
    rig_and_refine_weights(arm_obj, meshes)

    # Export binary glTF (.glb)
    abs_out = resolve_blend_path(export_path)
    os.makedirs(os.path.dirname(abs_out), exist_ok=True)
    bpy.ops.object.select_all(action="DESELECT")
    arm_obj.select_set(True)
    for m in meshes:
        m.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj

    bpy.ops.export_scene.gltf(
        filepath=abs_out,
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=True,
        export_skins=True,
        export_def_bones=False,
        export_materials="EXPORT",
    )
    print(f"[TacticalOperator] Built {len(bones)} bones, {len(meshes)} meshes -> {abs_out}")
    return arm_obj, meshes, abs_out


if __name__ == "__main__":
    build_tactical_operator()

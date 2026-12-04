"""Bake a per-weapon PBR texture set for the procedural gun models.

    D:\\blender.exe -b --factory-startup -P tools/bake_weapon_textures.py -- [id,id,...]

For every ``assets/models/weapons/vm_<id>.gltf`` this script

  1. imports the model, hides the first-person arms (they move during reload,
     so they must not occlude the baked ambient occlusion),
  2. bakes four cheap data passes into the model's shared UV atlas:
        position  (world space, float)
        normal    (object space, float)
        ao        (Cycles AO, short range)
        role      (index of the WPN_<role> material slot + coverage mask)
  3. composes the final maps in numpy:
        albedo  - CC0 ambientCG scan sampled triplanar in world space, scaled
                  to the role's base colour, plus curvature-driven edge wear
                  and AO/cavity dirt
        normal  - tangent-space, derived from a height field built out of the
                  scan displacement, the chipped-paint wear mask and the dirt
        orm     - R = ambient occlusion, G = roughness, B = metallic
                  (Godot's StandardMaterial3D channel order)
  4. writes ``assets/models/weapons/textures/<id>_albedo.jpg``,
     ``<id>_normal.jpg`` and ``<id>_orm.jpg`` plus ``baked.json``.

Nothing here needs a GPU: the Cycles passes are 1 sample except the AO pass.
Run one Blender process at a time; each weapon takes roughly a minute.

``primary`` and ``accent`` are baked as a neutral light grey so the runtime
can multiply a camo / factory tint over them (``_apply_native_mats`` in
scripts/weapons/weapon_rig_builder.gd).  Every other role is baked with its
final colour.
"""

import json
import os
import sys
import time

import bpy
import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCAN_DIR = os.path.join(ROOT, "tools", "bake_scans")
WEAPON_DIR = os.path.join(ROOT, "assets", "models", "weapons")
OUT_DIR = os.path.join(WEAPON_DIR, "textures")

ROLES = ["primary", "accent", "barrel", "dark", "grip", "wood", "brass", "red", "glow", "mark"]

# scan      : folder under tools/bake_scans
# scale     : scan tiles per metre (world-space triplanar)
# base      : linear albedo the scan detail is normalised onto
# rough/metal: base PBR values
# wear      : how strongly convex edges are worn (0..1)
# wearcol   : linear albedo of a fully worn edge
# wrough/wmetal: PBR values of a fully worn edge
# dirt      : how strongly cavities collect grime (0..1)
# disp      : height contribution of the scan displacement
# var       : low-frequency brightness variation (breaks up the tiling)
ROLE_DEF = {
    "primary": dict(scan="Metal046B", scale=7.0, base=(0.74, 0.75, 0.78), rough=0.52, metal=0.80,
                    wear=1.00, wearcol=(0.90, 0.90, 0.92), wrough=0.25, wmetal=1.0, dirt=1.0,
                    disp=0.55, var=0.10),
    "accent": dict(scan="Plastic010", scale=9.0, base=(0.78, 0.78, 0.78), rough=0.68, metal=0.0,
                   wear=0.55, wearcol=(0.92, 0.92, 0.92), wrough=0.82, wmetal=0.0, dirt=1.0,
                   disp=0.40, var=0.08),
    "barrel": dict(scan="Metal032", scale=6.0, base=(0.105, 0.110, 0.120), rough=0.40, metal=0.88,
                   wear=0.70, wearcol=(0.72, 0.73, 0.75), wrough=0.22, wmetal=1.0, dirt=0.9,
                   disp=0.30, var=0.06),
    "dark": dict(scan="Metal046B", scale=9.0, base=(0.056, 0.058, 0.064), rough=0.58, metal=0.82,
                 wear=0.95, wearcol=(0.60, 0.61, 0.63), wrough=0.30, wmetal=1.0, dirt=0.8,
                 disp=0.45, var=0.08),
    "grip": dict(scan="Rubber004", scale=16.0, base=(0.074, 0.074, 0.079), rough=0.90, metal=0.0,
                 wear=0.45, wearcol=(0.20, 0.20, 0.21), wrough=0.96, wmetal=0.0, dirt=0.9,
                 disp=0.90, var=0.06),
    "wood": dict(scan="Wood051", scale=5.0, base=(0.235, 0.108, 0.052), rough=0.50, metal=0.0,
                 wear=0.80, wearcol=(0.52, 0.33, 0.18), wrough=0.76, wmetal=0.0, dirt=1.0,
                 disp=0.55, var=0.12),
    "brass": dict(scan="Metal032", scale=8.0, base=(0.780, 0.560, 0.240), rough=0.30, metal=1.0,
                  wear=0.50, wearcol=(0.94, 0.80, 0.50), wrough=0.20, wmetal=1.0, dirt=0.9,
                  disp=0.25, var=0.05),
    "red": dict(scan="Plastic010", scale=9.0, base=(0.480, 0.042, 0.034), rough=0.42, metal=0.0,
                wear=0.60, wearcol=(0.70, 0.68, 0.66), wrough=0.56, wmetal=0.6, dirt=0.9,
                disp=0.30, var=0.06),
    "glow": dict(scan="Plastic010", scale=9.0, base=(0.10, 0.28, 0.34), rough=0.25, metal=0.0,
                 wear=0.0, wearcol=(0.20, 0.50, 0.60), wrough=0.25, wmetal=0.0, dirt=0.4,
                 disp=0.10, var=0.0),
    "mark": dict(scan="Plastic010", scale=12.0, base=(0.80, 0.78, 0.72), rough=0.74, metal=0.0,
                 wear=0.25, wearcol=(0.90, 0.88, 0.82), wrough=0.82, wmetal=0.0, dirt=0.7,
                 disp=0.10, var=0.03),
}

_scan_cache = {}


def load_scan(name):
    """Return (color, rough, disp) float32 arrays normalised for triplanar use."""
    if name in _scan_cache:
        return _scan_cache[name]
    out = []
    for fn in ("color.jpg", "rough.jpg", "disp.jpg"):
        path = os.path.join(SCAN_DIR, name, fn)
        img = bpy.data.images.load(path)
        img.colorspace_settings.name = "Non-Color"
        w, h = img.size
        buf = np.empty(w * h * 4, dtype=np.float32)
        img.pixels.foreach_get(buf)
        arr = buf.reshape(h, w, 4)[:, :, :3].copy()
        bpy.data.images.remove(img)
        out.append(blur3(arr))
    color, rough, disp = out
    mean = color.reshape(-1, 3).mean(axis=0)
    mean = np.maximum(mean, 1e-4)
    _scan_cache[name] = (color / mean, np.clip(rough, 0.0, 1.0), disp)
    return _scan_cache[name]


def blur3(a):
    """Cheap separable 3x3 blur with wrap-around (scan textures tile)."""
    a = (np.roll(a, 1, 0) + a + np.roll(a, -1, 0)) / 3.0
    a = (np.roll(a, 1, 1) + a + np.roll(a, -1, 1)) / 3.0
    return a


def box_blur(a, r, passes=2):
    """Separable box blur, used to soften the curvature / mask maps."""
    for _ in range(passes):
        for ax in (0, 1):
            acc = np.zeros_like(a)
            for k in range(-r, r + 1):
                acc += np.roll(a, k, ax)
            a = acc / float(2 * r + 1)
    return a


def sample(tex, u, v):
    """Bilinear wrap-around sampler. tex is (T, T, C); u/v are in tile units."""
    t = tex.shape[0]
    x = u * t
    y = v * t
    x0 = np.floor(x).astype(np.int64)
    y0 = np.floor(y).astype(np.int64)
    fx = (x - x0).astype(np.float32)
    fy = (y - y0).astype(np.float32)
    x0 %= t
    y0 %= t
    x1 = (x0 + 1) % t
    y1 = (y0 + 1) % t
    a = tex[y0, x0]
    b = tex[y0, x1]
    c = tex[y1, x0]
    d = tex[y1, x1]
    fx = fx[:, None]
    fy = fy[:, None]
    return (a * (1.0 - fx) + b * fx) * (1.0 - fy) + (c * (1.0 - fx) + d * fx) * fy


def triplanar(tex, pos, nrm, scale, sharp=4.0):
    """World-space triplanar lookup for a flattened set of texels."""
    w = np.abs(nrm) ** sharp
    w /= np.maximum(w.sum(axis=1, keepdims=True), 1e-6)
    px = pos[:, 0] * scale
    py = pos[:, 1] * scale
    pz = pos[:, 2] * scale
    sx = sample(tex, py, pz)
    sy = sample(tex, px, pz)
    sz = sample(tex, px, py)
    return sx * w[:, 0:1] + sy * w[:, 1:2] + sz * w[:, 2:3]


def _hash3(ix, iy, iz, seed):
    n = (ix * 374761393 + iy * 668265263 + iz * 2147483647 + seed * 1274126177) & 0xFFFFFFFF
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    n = n ^ (n >> 16)
    return (n & 0xFFFF).astype(np.float32) / 65535.0


def vnoise(pos, freq, seed=0):
    """Trilinear value noise in 0..1 for a flattened position array."""
    p = pos * freq
    i = np.floor(p).astype(np.int64)
    f = (p - i).astype(np.float32)
    f = f * f * (3.0 - 2.0 * f)
    ix, iy, iz = i[:, 0], i[:, 1], i[:, 2]
    out = np.zeros(pos.shape[0], dtype=np.float32)
    for dx in (0, 1):
        for dy in (0, 1):
            for dz in (0, 1):
                wx = f[:, 0] if dx else 1.0 - f[:, 0]
                wy = f[:, 1] if dy else 1.0 - f[:, 1]
                wz = f[:, 2] if dz else 1.0 - f[:, 2]
                out += wx * wy * wz * _hash3(ix + dx, iy + dy, iz + dz, seed)
    return out


def fbm(pos, freq, seed=0, octaves=4):
    out = np.zeros(pos.shape[0], dtype=np.float32)
    amp = 0.5
    tot = 0.0
    for o in range(octaves):
        out += amp * vnoise(pos, freq * (2.0 ** o), seed + o * 17)
        tot += amp
        amp *= 0.5
    return out / tot


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / max(e1 - e0, 1e-9), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def srgb_encode(x):
    x = np.clip(x, 0.0, 1.0)
    return np.where(x <= 0.0031308, x * 12.92, 1.055 * np.power(x, 1.0 / 2.4) - 0.055)


# ---------------------------------------------------------------- baking ----

def read_pixels(img):
    w, h = img.size
    buf = np.empty(w * h * 4, dtype=np.float32)
    img.pixels.foreach_get(buf)
    return buf.reshape(h, w, 4)


def new_image(name, size, is_float=True):
    img = bpy.data.images.new(name, size, size, alpha=False, float_buffer=is_float, is_data=True)
    return img


def setup_material(mat, role_idx, img):
    """Rebuild a WPN_<role> material as a bake target with a switchable emission."""
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    emi = nt.nodes.new("ShaderNodeEmission")
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    rgb = nt.nodes.new("ShaderNodeRGB")
    rgb.outputs[0].default_value = ((role_idx + 1) / 16.0, 1.0, 0.0, 1.0)
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = img
    nt.links.new(emi.outputs[0], out.inputs[0])
    nt.nodes.active = tex
    for n in nt.nodes:
        n.select = False
    tex.select = True
    return dict(nt=nt, emi=emi, geo=geo, rgb=rgb, tex=tex)


def set_pass(mats, img, mode):
    for m in mats:
        nt = m["nt"]
        for l in list(m["emi"].inputs[0].links):
            nt.links.remove(l)
        src = m["geo"].outputs["Position"] if mode == "pos" else m["rgb"].outputs[0]
        nt.links.new(src, m["emi"].inputs[0])
        m["tex"].image = img
        nt.nodes.active = m["tex"]


def grad(a, valid):
    """Central differences along image u (axis 1) and v (axis 0), masked."""
    r = np.roll(a, -1, 1)
    l = np.roll(a, 1, 1)
    ok = valid & np.roll(valid, -1, 1) & np.roll(valid, 1, 1)
    du = np.where(ok[..., None], (r - l) * 0.5, 0.0)
    u = np.roll(a, -1, 0)
    d = np.roll(a, 1, 0)
    ok = valid & np.roll(valid, -1, 0) & np.roll(valid, 1, 0)
    dv = np.where(ok[..., None], (u - d) * 0.5, 0.0)
    return du, dv


def bake_one(wid, size, orm_size, samples):
    t0 = time.time()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 1
    scene.cycles.use_denoising = False
    scene.cycles.use_adaptive_sampling = False
    if scene.world is None:
        scene.world = bpy.data.worlds.new("BakeWorld")
    scene.world.light_settings.distance = 0.05

    src = os.path.join(WEAPON_DIR, "vm_%s.gltf" % wid)
    bpy.ops.import_scene.gltf(filepath=src)

    guns = []
    for ob in scene.objects:
        if ob.type != "MESH":
            continue
        if ob.name.startswith("GhostArm") or "Arm" == ob.name[:3]:
            ob.hide_render = True
            ob.hide_viewport = True
            continue
        guns.append(ob)
    if not guns:
        print("SKIP %s (no gun meshes)" % wid)
        return False

    for ob in bpy.context.view_layer.objects:
        ob.select_set(False)
    for ob in guns:
        ob.select_set(True)
    bpy.context.view_layer.objects.active = guns[0]

    mats = []
    seen = set()
    for ob in guns:
        for slot in ob.material_slots:
            mat = slot.material
            if mat is None or mat.name in seen:
                continue
            seen.add(mat.name)
            role = mat.name[4:] if mat.name.startswith("WPN_") else "primary"
            if role not in ROLES:
                role = "primary"
            mats.append(setup_material(mat, ROLES.index(role), None))

    bk = scene.render.bake
    bk.use_selected_to_active = False
    bk.use_clear = False
    bk.margin = 12
    bk.margin_type = "EXTEND"
    bk.target = "IMAGE_TEXTURES"

    def run(kind, name, mode=None, **kw):
        img = new_image(name, size)
        if mode:
            set_pass(mats, img, mode)
        else:
            for m in mats:
                m["tex"].image = img
                m["nt"].nodes.active = m["tex"]
        bpy.ops.object.bake(type=kind, **kw)
        arr = read_pixels(img)[:, :, :3].copy()
        bpy.data.images.remove(img)
        return arr

    pos = run("EMIT", "bk_pos", "pos")
    role = run("EMIT", "bk_role", "role")
    scene.world.light_settings.distance = 0.012
    bk.normal_space = "OBJECT"
    nrm = run("NORMAL", "bk_nrm")
    nrm = nrm * 2.0 - 1.0
    ln = np.linalg.norm(nrm, axis=2, keepdims=True)
    nrm = np.where(ln > 1e-4, nrm / np.maximum(ln, 1e-6), np.array([0.0, 0.0, 1.0], dtype=np.float32))
    # Two occlusion radii: a tight one for cavities (rail teeth, serrations,
    # pin recesses) and a wide one for contact shadows between parts.
    scene.cycles.samples = samples
    ao_fine = run("AO", "bk_ao_fine")
    scene.world.light_settings.distance = 0.07
    ao_wide = run("AO", "bk_ao_wide")
    scene.cycles.samples = 1
    ao = np.clip(0.60 * ao_fine[:, :, 0] + 0.40 * ao_wide[:, :, 0], 0.0, 1.0)

    valid = role[:, :, 1] > 0.5
    role_idx = np.rint(role[:, :, 0] * 16.0).astype(np.int64) - 1
    role_idx = np.clip(role_idx, 0, len(ROLES) - 1)

    # --- curvature from the position / normal Jacobians (1/m, convex > 0) ---
    pdu, pdv = grad(pos, valid)
    ndu, ndv = grad(nrm, valid)
    lu = np.maximum((pdu * pdu).sum(axis=2), 1e-12)
    lv = np.maximum((pdv * pdv).sum(axis=2), 1e-12)
    curv = (ndu * pdu).sum(axis=2) / lu + (ndv * pdv).sum(axis=2) / lv
    curv = np.where(valid, curv, 0.0)
    curv = box_blur(curv, 1, 1)
    texel = np.sqrt(0.5 * (lu + lv))
    texel = np.where(valid, texel, float(np.median(texel[valid])) if valid.any() else 1e-3)

    # --- global masks -------------------------------------------------------
    ys, xs = np.where(valid)
    flat_pos = pos[ys, xs]
    flat_nrm = nrm[ys, xs]
    flat_role = role_idx[ys, xs]
    flat_ao = ao[ys, xs]
    flat_curv = curv[ys, xs]
    flat_texel = texel[ys, xs]

    # grime sits in cavities; wear sits on convex edges
    cav = smoothstep(8.0, 90.0, -flat_curv)
    occl = smoothstep(0.38, 0.96, 1.0 - flat_ao)
    grime_n = fbm(flat_pos, 55.0, 7, 3)
    wear_n = fbm(flat_pos, 90.0, 3, 4)
    patch_n = fbm(flat_pos, 14.0, 11, 3)

    dirt = np.clip((cav * 0.70 + occl * 0.85) * (0.40 + 0.90 * grime_n), 0.0, 1.0)
    edge = smoothstep(22.0, 170.0, flat_curv)
    wear = np.clip(edge * (0.35 + 1.1 * wear_n) * (0.55 + 0.9 * patch_n), 0.0, 1.0)

    alb = np.zeros((ys.size, 3), dtype=np.float32)
    rgh = np.zeros(ys.size, dtype=np.float32)
    mtl = np.zeros(ys.size, dtype=np.float32)
    hgt = np.zeros(ys.size, dtype=np.float32)

    for ri, rname in enumerate(ROLES):
        sel = np.where(flat_role == ri)[0]
        if sel.size == 0:
            continue
        d = ROLE_DEF[rname]
        p = flat_pos[sel]
        n = flat_nrm[sel]
        color, srough, sdisp = load_scan(d["scan"])
        det = np.clip(triplanar(color, p, n, d["scale"]), 0.30, 1.85)
        r_scan = triplanar(srough, p, n, d["scale"])[:, 0]
        h_scan = triplanar(sdisp, p, n, d["scale"])[:, 0]

        w = wear[sel] * d["wear"]
        g = dirt[sel] * d["dirt"]
        var = 1.0 + (fbm(p, 9.0, 23 + ri, 3) - 0.5) * 2.0 * d["var"]

        base = np.array(d["base"], dtype=np.float32)[None, :] * det * var[:, None]
        wcol = np.array(d["wearcol"], dtype=np.float32)[None, :]
        a = base * (1.0 - w[:, None]) + wcol * w[:, None]

        # grime: darken towards a dusty brown-black, rougher, less metallic
        grime_col = np.array([0.035, 0.030, 0.026], dtype=np.float32)[None, :]
        a = a * (1.0 - 0.50 * g[:, None]) + grime_col * (0.50 * g[:, None])

        r = d["rough"] * (0.72 + 0.56 * r_scan)
        r = r * (1.0 - w) + d["wrough"] * w
        r = np.clip(r + 0.30 * g, 0.04, 1.0)

        m = np.full(sel.size, d["metal"], dtype=np.float32)
        m = m * (1.0 - w) + d["wmetal"] * w
        m = np.clip(m * (1.0 - 0.60 * g), 0.0, 1.0)

        h = h_scan * d["disp"] - w * 0.55 + g * 0.18
        h += (fbm(p, 520.0, 41 + ri, 3) - 0.5) * 0.22
        h += (fbm(p, 160.0, 61 + ri, 2) - 0.5) * 0.12

        alb[sel] = a
        rgh[sel] = r
        mtl[sel] = m
        hgt[sel] = h

    def to_img(flat, fill):
        arr = np.full((size, size, 3), fill, dtype=np.float32)
        arr[ys, xs] = flat
        return arr

    alb_img = to_img(alb, np.array([0.20, 0.20, 0.21], dtype=np.float32))
    rgh_img = to_img(np.repeat(rgh[:, None], 3, axis=1), 0.6)
    mtl_img = to_img(np.repeat(mtl[:, None], 3, axis=1), 0.0)
    ao_img = to_img(np.repeat(flat_ao[:, None], 3, axis=1), 1.0)
    hgt_img = to_img(np.repeat(hgt[:, None], 3, axis=1), 0.0)

    # --- tangent-space normal from the height field -------------------------
    vmask = valid.copy()
    gdu, gdv = grad(hgt_img, vmask)
    slope_u = gdu[:, :, 0] / np.maximum(texel, 1e-5)
    slope_v = gdv[:, :, 0] / np.maximum(texel, 1e-5)
    mag = np.abs(slope_u[valid]) + np.abs(slope_v[valid])
    ref = float(np.percentile(mag, 92.0)) if mag.size else 1.0
    k = 0.95 / max(ref, 1e-9)
    nx = -slope_u * k
    ny = -slope_v * k
    nz = np.ones_like(nx)
    il = 1.0 / np.sqrt(nx * nx + ny * ny + 1.0)
    nmap = np.stack([nx * il * 0.5 + 0.5, ny * il * 0.5 + 0.5, nz * il * 0.5 + 0.5], axis=2)
    nmap[~valid] = (0.5, 0.5, 1.0)

    os.makedirs(OUT_DIR, exist_ok=True)
    paths = {}

    def save(arr, suffix, res, quality):
        if res != size:
            step = size // res
            arr = arr[::step, ::step]
        img = bpy.data.images.new("out_%s_%s" % (wid, suffix), res, res, alpha=False,
                                  float_buffer=False, is_data=True)
        rgba = np.ones((res, res, 4), dtype=np.float32)
        rgba[:, :, :3] = np.clip(arr, 0.0, 1.0)
        img.pixels.foreach_set(rgba.reshape(-1))
        img.file_format = "JPEG"
        path = os.path.join(OUT_DIR, "%s_%s.jpg" % (wid, suffix))
        img.save(filepath=path, quality=quality)
        bpy.data.images.remove(img)
        paths[suffix] = os.path.getsize(path)

    save(srgb_encode(alb_img), "albedo", size, 90)
    save(nmap, "normal", size, 93)
    save(np.stack([ao_img[:, :, 0], rgh_img[:, :, 0], mtl_img[:, :, 0]], axis=2), "orm", orm_size, 88)

    print("BAKED %s size=%d orm=%d albedo=%.0fKB normal=%.0fKB orm=%.0fKB  %.1fs" % (
        wid, size, orm_size, paths["albedo"] / 1024.0, paths["normal"] / 1024.0,
        paths["orm"] / 1024.0, time.time() - t0))
    return True


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    size = 2048
    orm_size = 1024
    samples = 24
    ids = []
    for a in argv:
        if a.startswith("--size="):
            size = int(a.split("=")[1])
        elif a.startswith("--orm="):
            orm_size = int(a.split("=")[1])
        elif a.startswith("--samples="):
            samples = int(a.split("=")[1])
        elif a.startswith("--only-missing"):
            pass
        else:
            ids.extend([x for x in a.split(",") if x])
    only_missing = "--only-missing" in argv

    manifest_path = os.path.join(OUT_DIR, "baked.json")
    manifest = {}
    if os.path.exists(manifest_path):
        try:
            manifest = json.load(open(manifest_path))
        except Exception:
            manifest = {}
    if not ids:
        ids = sorted(f[3:-5] for f in os.listdir(WEAPON_DIR) if f.startswith("vm_") and f.endswith(".gltf"))
    if only_missing:
        ids = [i for i in ids if not all(
            os.path.exists(os.path.join(OUT_DIR, "%s_%s.jpg" % (i, s))) for s in ("albedo", "normal", "orm"))]

    t0 = time.time()
    done = []
    for wid in ids:
        try:
            if bake_one(wid, size, orm_size, samples):
                done.append(wid)
                manifest[wid] = {"size": size, "orm": orm_size, "roles": ROLES}
        except Exception as exc:  # keep going, one bad model must not stop the batch
            import traceback
            traceback.print_exc()
            print("FAILED %s: %s" % (wid, exc))
        os.makedirs(OUT_DIR, exist_ok=True)
        json.dump(manifest, open(manifest_path, "w"), indent=1, sort_keys=True)
    print("DONE %d/%d weapons in %.1f min" % (len(done), len(ids), (time.time() - t0) / 60.0))


main()

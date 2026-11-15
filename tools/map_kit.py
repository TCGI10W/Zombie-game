"""Shared procedural geometry, material, UV unwrap, BVH validation, and GLB
export toolkit for Dead Protocol Blender map generators.

Coordinate convention:
- Blender: +X East, +Y North, +Z Up.
- Godot glTF import (export_yup=True): (bx, bz, -by).
- Solid static collision meshes must end with '-col' (trimesh StaticBody3D + visible mesh).
- Invisible smooth stair colliders must end with '-colonly' and visual steps use ''.
"""

import math
import os
import sys

import bpy
import bmesh
from mathutils import Euler, Matrix, Vector


class BuildContext:
    def __init__(self, map_id: str, half_x: float, half_y: float):
        self.map_id = map_id
        self.half_x = half_x
        self.half_y = half_y
        self.collections = {}
        self.doors = []
        self.ramps = []
        self.meshes = []
        self.ignore_names = set()

    def coll(self, name: str):
        c = self.collections.get(name)
        if c is not None:
            return c
        c = bpy.data.collections.get(name)
        if c is None:
            c = bpy.data.collections.new(name)
            bpy.context.scene.collection.children.link(c)
        self.collections[name] = c
        return c


def parse_args(argv=None):
    if argv is None:
        argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    opts = {"glb": None, "blend": None, "topdown": None, "skip_validate": False}
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in ("--glb", "--blend", "--topdown") and i + 1 < len(argv):
            opts[a[2:]] = argv[i + 1]
            i += 2
        elif a == "--skip-validate":
            opts["skip_validate"] = True
            i += 1
        else:
            i += 1
    return opts


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    for col in ("01_Architecture", "02_Cover_Props", "03_Foliage_Trim", "04_Spawn_Markers", "05_Colliders"):
        c = bpy.data.collections.new(col)
        bpy.context.scene.collection.children.link(c)


def make_mat(name: str, rgba, rough: float = 0.85, metal: float = 0.0,
             emit=None, emit_str: float = 1.0, alpha: float = 1.0):
    m = bpy.data.materials.get(name)
    if m is not None:
        return m
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = (rgba[0], rgba[1], rgba[2], 1.0)
    bsdf.inputs["Roughness"].default_value = rough
    bsdf.inputs["Metallic"].default_value = metal
    if "Alpha" in bsdf.inputs:
        bsdf.inputs["Alpha"].default_value = alpha
    if emit is not None and "Emission Color" in bsdf.inputs:
        bsdf.inputs["Emission Color"].default_value = (emit[0], emit[1], emit[2], 1.0)
        bsdf.inputs["Emission Strength"].default_value = emit_str
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return m


# ---------------------------------------------------------------------------
# BMesh primitives
# ---------------------------------------------------------------------------
def box(x0: float, y0: float, z0: float, x1: float, y1: float, z1: float):
    lo_x, hi_x = (x0, x1) if x0 <= x1 else (x1, x0)
    lo_y, hi_y = (y0, y1) if y0 <= y1 else (y1, y0)
    lo_z, hi_z = (z0, z1) if z0 <= z1 else (z1, z0)
    return ("box", (lo_x, lo_y, lo_z, hi_x, hi_y, hi_z))


def obox(cx: float, cy: float, z0: float, dx: float, dy: float, z1: float):
    return box(cx - dx * 0.5, cy - dy * 0.5, z0, cx + dx * 0.5, cy + dy * 0.5, z1)


def prism(prof, axis: str, a0: float, a1: float):
    return ("prism", (list(prof), axis, min(a0, a1), max(a0, a1)))


def cylinder_z(cx: float, cy: float, z0: float, z1: float, r: float, segs: int = 18):
    prof = [
        (cx + r * math.cos(2.0 * math.pi * i / segs),
         cy + r * math.sin(2.0 * math.pi * i / segs))
        for i in range(segs)
    ]
    return prism(prof, "z", z0, z1)


def cylinder_h(cx: float, cy: float, cz: float, r: float, length: float,
               axis: str = "x", segs: int = 18):
    c0, c1 = (cy, cz) if axis == "x" else (cx, cz)
    prof = [
        (c0 + r * math.cos(2.0 * math.pi * i / segs),
         c1 + r * math.sin(2.0 * math.pi * i / segs))
        for i in range(segs)
    ]
    a_mid = cx if axis == "x" else cy
    return prism(prof, axis, a_mid - length * 0.5, a_mid + length * 0.5)


def hollow_arch(axis: str, u0: float, u1: float, center_v: float, center_z: float,
                inner_r: float, thickness: float, segs: int = 14,
                ang0: float = 0.0, ang1: float = math.pi):
    """Extrude a curved arched shell along axis ('x' or 'y')."""
    outer_r = inner_r + thickness
    pts = []
    for i in range(segs + 1):
        t = i / segs
        a = ang0 + (ang1 - ang0) * t
        pts.append((center_v + outer_r * math.cos(a), center_z + outer_r * math.sin(a)))
    for i in range(segs, -1, -1):
        t = i / segs
        a = ang0 + (ang1 - ang0) * t
        pts.append((center_v + inner_r * math.cos(a), center_z + inner_r * math.sin(a)))
    return prism(pts, axis, u0, u1)


def _stamp_prim(bm, prim):
    kind, data = prim
    if kind == "box":
        x0, y0, z0, x1, y1, z1 = data
        if x1 - x0 < 1e-5 or y1 - y0 < 1e-5 or z1 - z0 < 1e-5:
            return
        m = (Matrix.Translation(((x0 + x1) * 0.5, (y0 + y1) * 0.5, (z0 + z1) * 0.5))
             @ Matrix.Diagonal((x1 - x0, y1 - y0, z1 - z0, 1.0)))
        bmesh.ops.create_cube(bm, size=1.0, matrix=m)
        return
    if kind == "prism":
        prof, axis, a0, a1 = data
        if len(prof) < 3 or a1 - a0 < 1e-5:
            return
        if axis == "x":
            v0 = [bm.verts.new((a0, p[0], p[1])) for p in prof]
            v1 = [bm.verts.new((a1, p[0], p[1])) for p in prof]
        elif axis == "y":
            v0 = [bm.verts.new((p[0], a0, p[1])) for p in prof]
            v1 = [bm.verts.new((p[0], a1, p[1])) for p in prof]
        else:
            v0 = [bm.verts.new((p[0], p[1], a0)) for p in prof]
            v1 = [bm.verts.new((p[0], p[1], a1)) for p in prof]
        bm.faces.new(v0)
        bm.faces.new(list(reversed(v1)))
        n = len(prof)
        for i in range(n):
            j = (i + 1) % n
            bm.faces.new((v0[i], v0[j], v1[j], v1[i]))


def make_obj(ctx: BuildContext, name: str, parts, mat, coll: str = "01_Architecture",
             loc=(0.0, 0.0, 0.0), rot_z: float = 0.0, role: str = "", suffix: str = "-col",
             ignore_ray: bool = False, **meta):
    bm = bmesh.new()
    for p in parts:
        _stamp_prim(bm, p)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh_name = name + suffix
    me = bpy.data.meshes.new(mesh_name)
    bm.to_mesh(me)
    bm.free()
    if mat is not None:
        me.materials.append(mat)
    ob = bpy.data.objects.new(mesh_name, me)
    ob.location = loc
    ob.rotation_euler = Euler((0.0, 0.0, math.radians(rot_z)), "XYZ")
    if role:
        ob["role"] = role
    for k, v in meta.items():
        ob[k] = v
    ctx.coll(coll).objects.link(ob)
    ctx.meshes.append(ob)
    if ignore_ray:
        ctx.ignore_names.add(ob.name)
    return ob


def make_empty(ctx: BuildContext, name: str, loc, coll: str = "04_Spawn_Markers", **meta):
    ob = bpy.data.objects.new(name, None)
    ob.empty_display_type = "PLAIN_AXES"
    ob.empty_display_size = 0.8
    ob.location = loc
    for k, v in meta.items():
        ob[k] = v
    ctx.coll(coll).objects.link(ob)
    return ob


# ---------------------------------------------------------------------------
# Architectural builders
# ---------------------------------------------------------------------------
def door(u: float, w: float = 2.4, h: float = 2.7, zb: float = 0.0, kind: str = "door"):
    return (u, w, zb, zb + h, kind)


def window(u: float, w: float = 2.6, zb: float = 1.1, zt: float = 2.5, kind: str = "window"):
    return (u, w, zb, zt, kind)


def wall(ctx: BuildContext, name: str, axis: str, c: float, u0: float, u1: float,
         z0: float, z1: float, t: float, mat, coll: str = "01_Architecture",
         openings=None, role: str = "wall", suffix: str = "-col"):
    ops = []
    for u, w, zb, zt, kind in (openings or ()):
        a0 = max(u0, u - w * 0.5)
        a1 = min(u1, u + w * 0.5)
        if a1 > a0 + 0.05:
            ops.append((a0, a1, max(z0, zb), min(z1, zt), kind, u, w))
    cuts = sorted({u0, u1} | {x for o in ops for x in (o[0], o[1])})
    parts = []
    for b0, b1 in zip(cuts, cuts[1:]):
        if b1 - b0 < 1e-5:
            continue
        mid = (b0 + b1) * 0.5
        cover = sorted((o[2], o[3]) for o in ops if o[0] < mid < o[1])
        spans = []
        cur = z0
        for zb, zt in cover:
            if zb > cur + 1e-4:
                spans.append((cur, zb))
            cur = max(cur, zt)
        if cur < z1 - 1e-4:
            spans.append((cur, z1))
        for s0, s1 in spans:
            if axis == "x":
                parts.append(box(b0, c - t * 0.5, s0, b1, c + t * 0.5, s1))
            else:
                parts.append(box(c - t * 0.5, b0, s0, c + t * 0.5, b1, s1))
    if not parts:
        return None
    for _a0, _a1, zb, zt, kind, u, w in ops:
        if kind in ("door", "arch", "breach"):
            ctx.doors.append({
                "wall": name, "axis": axis, "c": c, "u": u,
                "w": w, "zb": zb, "zt": zt, "kind": kind, "t": t,
            })
    return make_obj(ctx, name, parts, mat, coll=coll, role=role, suffix=suffix,
                    height=z1 - z0, thickness=t)


def sloped_ramp(ctx: BuildContext, name: str, axis: str, fixed_lo: float, fixed_hi: float,
                u_bot: float, u_top: float, z_bot: float, z_top: float, mat,
                coll: str = "01_Architecture", role: str = "ramp", suffix: str = "-col",
                thickness: float = 0.0):
    """Sloped wedge or slab climbing along `axis` ('x' or 'y') from (u_bot, z_bot) to (u_top, z_top)."""
    run = abs(u_top - u_bot)
    rise = abs(z_top - z_bot)
    width = abs(fixed_hi - fixed_lo)
    slope_deg = math.degrees(math.atan2(rise, max(run, 1e-4)))
    if thickness > 0.0:
        # Elevated/hollow underside tilted slab
        prof = [
            (u_bot, z_bot),
            (u_top, z_top),
            (u_top, z_top - thickness),
            (u_bot, z_bot - thickness),
        ]
    else:
        # Solid wedge from lower floor z_min up to top edge
        z_floor = min(z_bot, z_top)
        prof = [
            (u_bot, z_bot),
            (u_top, z_top),
            (u_top if z_top > z_bot else u_bot, z_floor),
        ]
    perp = "y" if axis == "x" else "x"
    ob = make_obj(ctx, name, [prism(prof, perp, min(fixed_lo, fixed_hi), max(fixed_lo, fixed_hi))],
                  mat, coll=coll, role=role, suffix=suffix)
    ctx.ramps.append({
        "name": ob.name, "axis": axis, "fixed_lo": min(fixed_lo, fixed_hi),
        "fixed_hi": max(fixed_lo, fixed_hi), "u_bot": u_bot, "u_top": u_top,
        "z_bot": z_bot, "z_top": z_top, "width": width, "run": run,
        "rise": rise, "slope_deg": slope_deg, "role": role,
    })
    return ob


def stair_flight(ctx: BuildContext, name: str, axis: str, fixed_lo: float, fixed_hi: float,
                 u_bot: float, u_top: float, z_bot: float, z_top: float, mat,
                 coll: str = "01_Architecture", riser: float = 0.20,
                 rail_mat=None):
    """Visual steps (NO -col) paired with an invisible smooth -colonly ramp (slope <= 20 deg)."""
    run = abs(u_top - u_bot)
    rise = z_top - z_bot
    n = max(4, int(round(abs(rise) / riser)))
    sgn = 1.0 if u_top >= u_bot else -1.0
    du = run / n
    dz = rise / n
    step_parts = []
    f0, f1 = min(fixed_lo, fixed_hi), max(fixed_lo, fixed_hi)
    for i in range(n):
        ua = u_bot + sgn * i * du
        ub = u_bot + sgn * (i + 1) * du
        za = z_bot + i * dz
        zb = z_bot + (i + 1) * dz
        lo_z = min(za, zb) - 0.16
        hi_z = max(za, zb)
        if axis == "y":
            step_parts.append(box(f0, min(ua, ub), lo_z, f1, max(ua, ub), hi_z))
        else:
            step_parts.append(box(min(ua, ub), f0, lo_z, max(ua, ub), f1, hi_z))
    make_obj(ctx, name + "_Steps", step_parts, mat, coll=coll, role="stair_steps", suffix="", ignore_ray=True)
    if rail_mat is not None:
        rw = 0.08
        for side_f in (f0 + rw * 0.5, f1 - rw * 0.5):
            rprof = [
                (u_bot, z_bot + 0.90),
                (u_top, z_top + 0.90),
                (u_top, z_top + 0.78),
                (u_bot, z_bot + 0.78),
            ]
            perp = "y" if axis == "x" else "x"
            posts = []
            for p_t in (0.04, 0.5, 0.96):
                pu = u_bot + (u_top - u_bot) * p_t
                pz = z_bot + (z_top - z_bot) * p_t
                if axis == "y":
                    posts.append(box(side_f - 0.04, pu - 0.04, pz, side_f + 0.04, pu + 0.04, pz + 0.85))
                else:
                    posts.append(box(pu - 0.04, side_f - 0.04, pz, pu + 0.04, side_f + 0.04, pz + 0.85))
            posts.append(prism(rprof, perp, side_f - 0.04, side_f + 0.04))
            make_obj(ctx, f"{name}_Rail_{'L' if side_f < (f0 + f1) * 0.5 else 'R'}",
                     posts, rail_mat, coll=coll, role="railing", suffix="", ignore_ray=True)
    return sloped_ramp(ctx, name + "_Ramp", axis, f0, f1, u_bot, u_top, z_bot, z_top, mat,
                       coll="05_Colliders", role="stair_collider", suffix="-colonly",
                       thickness=0.22)


def perimeter_walls(ctx: BuildContext, hx: float, hy: float, h: float, t: float, mat,
                    z0: float = -0.35):
    make_obj(ctx, "Wall_Perim_N", [box(-hx - t, hy, z0, hx + t, hy + t, h)], mat, role="perimeter")
    make_obj(ctx, "Wall_Perim_S", [box(-hx - t, -hy - t, z0, hx + t, -hy, h)], mat, role="perimeter")
    make_obj(ctx, "Wall_Perim_W", [box(-hx - t, -hy, z0, -hx, hy, h)], mat, role="perimeter")
    make_obj(ctx, "Wall_Perim_E", [box(hx, -hy, z0, hx + t, hy, h)], mat, role="perimeter")


# ---------------------------------------------------------------------------
# UV Unwrap & Export
# ---------------------------------------------------------------------------
def _uv_area(me):
    uv = me.uv_layers.active
    if uv is None:
        return 0.0
    total = 0.0
    d = uv.data
    for p in me.polygons:
        ls = p.loop_indices
        if len(ls) < 3:
            continue
        p0 = d[ls[0]].uv
        for i in range(1, len(ls) - 1):
            a = d[ls[i]].uv - p0
            b = d[ls[i + 1]].uv - p0
            total += abs(a.x * b.y - a.y * b.x) * 0.5
    return total


def unwrap_all(ctx: BuildContext, target_m_per_unit: float = 2.0):
    meshes = [o for o in ctx.meshes if o.type == "MESH" and len(o.data.polygons) > 0]
    if not meshes:
        return
    bpy.ops.object.select_all(action="DESELECT")
    for o in meshes:
        o.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=1.15, island_margin=0.005)
    bpy.ops.object.mode_set(mode="OBJECT")
    for o in meshes:
        me = o.data
        a3 = sum(p.area for p in me.polygons)
        auv = _uv_area(me)
        if auv <= 1e-8 or a3 <= 1e-8:
            o["uv_m_per_unit"] = target_m_per_unit
            continue
        k = math.sqrt(a3 / auv) / target_m_per_unit
        for d in me.uv_layers.active.data:
            d.uv = d.uv * k
        auv2 = _uv_area(me)
        o["uv_m_per_unit"] = round(math.sqrt(a3 / auv2) if auv2 > 1e-8 else target_m_per_unit, 3)
    bpy.ops.object.select_all(action="DESELECT")


def export_glb(ctx: BuildContext, path: str):
    out_dir = os.path.dirname(os.path.abspath(path))
    if out_dir:
        os.makedirs(out_dir, exist_ok=True)
    bpy.ops.object.select_all(action="DESELECT")
    for o in bpy.context.scene.objects:
        if o.type in ("MESH", "EMPTY"):
            o.select_set(True)
    bpy.ops.export_scene.gltf(
        filepath=path,
        export_format="GLB",
        export_yup=True,
        export_apply=True,
        use_selection=True,
        export_extras=True,
        export_materials="EXPORT",
    )
    print(f"[{ctx.map_id}] Exported GLB: {path}")


# ---------------------------------------------------------------------------
# BVH Validation Suite
# ---------------------------------------------------------------------------
class Validator:
    def __init__(self, ctx: BuildContext):
        self.ctx = ctx
        bpy.context.view_layer.update()
        self.dg = bpy.context.evaluated_depsgraph_get()
        self.scene = bpy.context.scene
        self.passes = 0
        self.fails = []

    def check(self, ok: bool, msg: str):
        if ok:
            self.passes += 1
        else:
            self.fails.append(msg)
            print(f"[{self.ctx.map_id}] FAIL: {msg}")

    def ray(self, origin, direction, dist: float, ignore_names=None):
        ign = set(self.ctx.ignore_names)
        if ignore_names:
            ign |= set(ignore_names)
        o = Vector(origin)
        d = Vector(direction).normalized()
        travelled = 0.0
        while travelled < dist:
            hit, loc, nrm, _idx, ob, _mat = self.scene.ray_cast(self.dg, o, d, distance=dist - travelled)
            if not hit:
                return None
            step = (loc - o).length
            if ob.name in ign:
                o = loc + d * 1e-3
                travelled += step + 1e-3
                continue
            return travelled + step, ob.name, loc, nrm
        return None

    def validate_suffixes(self):
        for ob in self.ctx.meshes:
            role = ob.get("role", "")
            if role == "stair_collider":
                self.check(ob.name.endswith("-colonly"), f"{ob.name} missing -colonly")
            elif role in ("stair_steps", "railing", "vista", "foliage_visual"):
                self.check(not ob.name.endswith("-col"), f"{ob.name} must NOT end with -col")
            else:
                self.check(ob.name.endswith("-col") or ob.name.endswith("-colonly"),
                           f"{ob.name} (role={role}) missing -col / -colonly")

    def validate_ramps(self, max_slope_deg: float = 20.5, min_width: float = 2.2):
        for r in self.ctx.ramps:
            self.check(r["slope_deg"] <= max_slope_deg,
                       f"Ramp/stair {r['name']} slope {r['slope_deg']:.1f}deg > {max_slope_deg}deg")
            self.check(r["width"] >= min_width - 1e-3,
                       f"Ramp/stair {r['name']} width {r['width']:.2f}m < {min_width}m")
            # Sample mid-point along slope from above to verify walkable surface exists
            um = (r["u_bot"] + r["u_top"]) * 0.5
            zm = (r["z_bot"] + r["z_top"]) * 0.5
            fm = (r["fixed_lo"] + r["fixed_hi"]) * 0.5
            px, py = (um, fm) if r["axis"] == "x" else (fm, um)
            hit = self.ray((px, py, zm + 1.4), (0, 0, -1), 2.5)
            self.check(hit is not None and abs(hit[2].z - zm) < 0.35,
                       f"Ramp {r['name']} surface miss at ({px:.1f},{py:.1f}) exp z={zm:.2f} got {None if hit is None else round(hit[2].z, 2)}")

    def validate_doors(self, min_w: float = 1.8, min_h: float = 2.3):
        for d in self.ctx.doors:
            self.check(d["w"] >= min_w - 1e-3, f"Door on {d['wall']} width {d['w']:.2f} < {min_w}")
            self.check((d["zt"] - d["zb"]) >= min_h - 1e-3, f"Door on {d['wall']} height < {min_h}")
            zc = d["zb"] + 1.15
            half_span = d["t"] * 0.5 + 0.35
            if d["axis"] == "x":
                o = (d["u"], d["c"] - half_span, zc)
                dirv = (0.0, 1.0, 0.0)
            else:
                o = (d["c"] - half_span, d["u"], zc)
                dirv = (1.0, 0.0, 0.0)
            hit = self.ray(o, dirv, half_span * 2.0)
            self.check(hit is None, f"Door blocked on {d['wall']} u={d['u']:.1f} hit={None if hit is None else hit[1]}")

    def validate_spawns(self, spawns_xy, courtyard_half: float = 4.8):
        self.check(len(spawns_xy) == 6, f"Expected 6 spawns, got {len(spawns_xy)}")
        offs = (-courtyard_half, -courtyard_half * 0.5, 0.0, courtyard_half * 0.5, courtyard_half)
        for tid, (sx, sy) in enumerate(spawns_xy):
            for ox in offs:
                for oy in offs:
                    px, py = sx + ox, sy + oy
                    hit = self.ray((px, py, 14.0), (0.0, 0.0, -1.0), 18.0)
                    z_ok = hit is not None and abs(hit[2].z) < 0.08
                    self.check(
                        z_ok,
                        f"Spawn {tid} courtyard blocked/roofed at ({px:.1f},{py:.1f}): "
                        f"hit={None if hit is None else (hit[1], round(hit[2].z, 2))}",
                    )
        # Team 0 <-> Team 1 sightline must be blocked at both standing (1.65) and crouch (1.0) eye height
        s0 = Vector((spawns_xy[0][0], spawns_xy[0][1], 0.0))
        s1 = Vector((spawns_xy[1][0], spawns_xy[1][1], 0.0))
        for zh in (1.0, 1.65):
            a = s0 + Vector((0, 0, zh))
            b = s1 + Vector((0, 0, zh))
            d = b - a
            dist = d.length
            hit = self.ray(a, d, dist - 0.5)
            self.check(hit is not None, f"Team 0<->1 spawn sightline OPEN at z={zh}!")

    def validate_walkables(self, points_xyz, headroom_req: float = 1.9):
        for px, py, exp_z in points_xyz:
            hit = self.ray((px, py, exp_z + 1.45), (0.0, 0.0, -1.0), 2.5)
            z_ok = hit is not None and abs(hit[2].z - exp_z) < 0.15
            self.check(
                z_ok,
                f"Walkable miss ({px:.1f},{py:.1f}) exp z={exp_z:.2f}, got {None if hit is None else (hit[1], round(hit[2].z, 2))}",
            )
            up = self.ray((px, py, exp_z + 0.15), (0.0, 0.0, 1.0), headroom_req)
            self.check(
                up is None,
                f"Low headroom at ({px:.1f},{py:.1f}, z={exp_z:.2f}): hit {None if up is None else (up[1], round(up[0], 2))}",
            )

    def validate_uvs(self):
        bad = sum(
            1 for o in self.ctx.meshes
            if o.type == "MESH" and abs(float(o.get("uv_m_per_unit", 0.0)) - 2.0) > 0.08
        )
        self.check(bad == 0, f"UV density != 2.0 on {bad} meshes")

    def finish(self) -> bool:
        print(f"[{self.ctx.map_id}] Validation: {self.passes} passed, {len(self.fails)} failed")
        return len(self.fails) == 0

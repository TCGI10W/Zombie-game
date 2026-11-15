"""Blender generator for Boneyard Scrapyard (Small 64x54m Aircraft Salvage Map)."""

import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from map_kit import (
    BuildContext,
    Validator,
    box,
    clear_scene,
    cylinder_h,
    cylinder_z,
    door,
    export_glb,
    hollow_arch,
    make_empty,
    make_mat,
    make_obj,
    obox,
    parse_args,
    perimeter_walls,
    prism,
    sloped_ramp,
    stair_flight,
    unwrap_all,
    wall,
    window,
)

MAP_ID = "scrapyard"
HALF_X = 32.0
HALF_Y = 27.0

SPAWNS = [
    (-25.0, 0.0),    # 0: W
    (25.0, 0.0),     # 1: E
    (0.0, 20.5),     # 2: N
    (0.0, -20.5),    # 3: S
    (-24.0, 19.5),   # 4: NW
    (24.0, -19.5),   # 5: SE
]


def build_materials():
    return {
        "asphalt": make_mat("Tarmac_Worn", (0.23, 0.22, 0.20), rough=0.88),
        "dirt": make_mat("Desert_Dirt", (0.38, 0.31, 0.22), rough=0.95),
        "concrete": make_mat("Concrete_Prefab", (0.48, 0.46, 0.42), rough=0.84),
        "fuse_alu": make_mat("Fuselage_Aluminum", (0.58, 0.61, 0.64), rough=0.48, metal=0.68),
        "fuse_stripe": make_mat("Fuselage_Stripe", (0.56, 0.24, 0.16), rough=0.55, metal=0.45),
        "rust_steel": make_mat("Steel_Rusted", (0.36, 0.23, 0.17), rough=0.78, metal=0.58),
        "steel": make_mat("Steel_Structural", (0.22, 0.24, 0.27), rough=0.50, metal=0.72),
        "corrugated": make_mat("Corrugated_Roof", (0.34, 0.36, 0.35), rough=0.65, metal=0.62),
        "cont_red": make_mat("Container_Red", (0.48, 0.18, 0.15), rough=0.62, metal=0.55),
        "cont_olive": make_mat("Container_Olive", (0.28, 0.34, 0.22), rough=0.66, metal=0.50),
        "hazard": make_mat("Hazard_Yellow", (0.76, 0.56, 0.12), rough=0.52),
    }


def build_ground(ctx, M):
    # Central cracked tarmac apron + sandy salvage ground edges
    make_obj(ctx, "Ground_Salvage_Soil", [box(-HALF_X, -HALF_Y, -0.35, HALF_X, HALF_Y, -0.02)],
             M["dirt"], role="floor")
    make_obj(ctx, "Ground_Apron", [box(-HALF_X, -HALF_Y, -0.02, HALF_X, HALF_Y, 0.0)],
             M["asphalt"], role="floor")
    perimeter_walls(ctx, HALF_X, HALF_Y, 4.8, 0.6, M["concrete"])


def build_fuselage(ctx, M, tag: str, cx: float, cy: float, rot_z: float):
    """Hollow walkable cargo aircraft hull with side breaches, nose/tail walk-ins, and tail fin."""
    C = "01_Architecture"
    L = 14.0
    hl = L * 0.5
    inner_r = 2.05
    wall_t = 0.16
    floor_z = 0.24
    # Walkable flat cargo deck inside hull
    parts = [
        box(-hl + 0.8, -1.75, 0.0, hl - 0.8, 1.75, floor_z),
    ]
    # Split arched shell sections leaving 2.2m side breach doors cleanly open!
    for seg_a, seg_b in ((-hl + 0.8, -2.5), (-0.3, 1.3), (3.5, hl - 0.8)):
        parts.append(hollow_arch("x", seg_a, seg_b, 0.0, 1.48, inner_r, wall_t, segs=8,
                                 ang0=math.radians(18), ang1=math.radians(162)))
    # Lower hull fairing skirts outside the flat deck so hull meets ground realistically
    for sx_a, sx_b in ((-hl + 0.8, -2.5), (-0.3, 1.3), (3.5, hl - 0.8)):
        parts.append(box(sx_a, -2.18, 0.0, sx_b, -1.75, 1.60))
        parts.append(box(sx_a, 1.75, 0.0, sx_b, 2.18, 1.60))
    # Gentle side breach sill ramps (run 1.0m, rise 0.24m => 13.5 deg)
    for bx0, bx1 in ((-2.5, -0.3), (1.3, 3.5)):
        parts.append(prism([(1.75, floor_z), (2.75, 0.0), (1.75, 0.0)], "x", bx0, bx1))
        parts.append(prism([(-1.75, floor_z), (-2.75, 0.0), (-1.75, 0.0)], "x", bx0, bx1))
    make_obj(ctx, f"Fuselage_{tag}_Hull", parts, M["fuse_alu"], coll=C,
             loc=(cx, cy, 0.0), rot_z=rot_z, role="fuselage")

    # Gentle walk-on cargo ramps at BOTH ends (slope = atan(0.34/1.8) = 10.7 deg, width = 3.2m)
    # Build in local orientation rotated matching fuselage
    ramp_parts = [
        prism([(-hl + 0.8, floor_z), (-hl - 1.1, 0.0), (-hl + 0.8, 0.0)], "y", -1.6, 1.6),
        prism([(hl - 0.8, floor_z), (hl + 1.1, 0.0), (hl - 0.8, 0.0)], "y", -1.6, 1.6),
    ]
    make_obj(ctx, f"Fuselage_{tag}_Ramps", ramp_parts, M["steel"], coll=C,
             loc=(cx, cy, 0.0), rot_z=rot_z, role="ramp")

    # Tall vertical stabilizer tail fin on nose/rear roof (adds authentic silhouette & cover)
    tail = [box(-hl + 1.2, -0.14, 3.3, -hl + 3.4, 0.14, 5.4)]
    make_obj(ctx, f"Fuselage_{tag}_Tail", tail, M["fuse_stripe"], coll="02_Cover_Props",
             loc=(cx, cy, 0.0), rot_z=rot_z, role="cover")


def build_mid_aircraft_yard(ctx, M):
    # Two iconic severed cargo fuselages across central apron
    build_fuselage(ctx, M, "North", -1.2, 4.6, 10.0)
    build_fuselage(ctx, M, "South", 1.2, -4.6, -10.0)

    # Center sightline blocker between the two fuselages: downed wing section & engine nacelle
    make_obj(ctx, "Center_Wing_Wreck", [
        obox(0.0, 0.0, 0.0, 2.4, 5.2, 1.65),
        cylinder_h(-1.2, 0.0, 1.05, 0.95, 2.8, axis="x", segs=16),
    ], M["fuse_stripe"], coll="02_Cover_Props", role="cover")

    # Detached turbine cowlings near fuselages
    make_obj(ctx, "Engine_Nacelle_W", [cylinder_h(-10.5, -2.5, 0.95, 0.95, 2.8, axis="x", segs=16)],
             M["steel"], coll="02_Cover_Props", role="cover")
    make_obj(ctx, "Engine_Nacelle_E", [cylinder_h(10.5, 2.5, 0.95, 0.95, 2.8, axis="x", segs=16)],
             M["steel"], coll="02_Cover_Props", role="cover")


def build_north_gantry_hangar(ctx, M):
    # North Hangar Gantry: strictly within y in [10.4, 14.4] (south of spawn_2 courtyard y>=15.7!)
    # Upper +3.2m steel catwalk at x in [-7.2, +7.2], y in [11.2, 13.8]
    C = "01_Architecture"
    z_cat = 3.2
    make_obj(ctx, "North_Catwalk_Deck", [box(-7.2, 11.2, z_cat - 0.24, 7.2, 13.8, z_cat)],
             M["steel"], coll=C, role="upper_floor")
    make_obj(ctx, "North_Catwalk_Parapet", [
        box(-7.2, 13.65, z_cat, 7.2, 13.8, z_cat + 1.0),
        box(-7.2, 11.2, z_cat, -3.2, 11.35, z_cat + 1.0),
        box(3.2, 11.2, z_cat, 7.2, 11.35, z_cat + 1.0),
    ], M["hazard"], coll=C, role="parapet")
    make_obj(ctx, "North_Hang_Columns", [
        box(-7.2, 10.6, 0.0, -6.7, 11.1, 6.6),
        box(6.7, 10.6, 0.0, 7.2, 11.1, 6.6),
        box(-7.2, 13.9, 0.0, -6.7, 14.4, 6.6),
        box(6.7, 13.9, 0.0, 7.2, 14.4, 6.6),
    ], M["steel"], coll=C, role="pillar")
    # High corrugated canopy strictly over [-7.4, 7.4] x [10.5, 14.5] (spawn_2 is y>=15.7)
    make_obj(ctx, "North_Hangar_Roof", [box(-7.4, 10.5, 6.5, 7.4, 14.5, 6.85)],
             M["corrugated"], coll=C, role="roof")

    # Dual 18.4 deg steel stairs up to North Catwalk (width 2.4m, x=7.2..16.8 -> clear of spawns)
    stair_flight(ctx, "Stair_North_Cat_W", "x", 11.3, 13.7, -16.8, -7.2, 0.0, z_cat,
                 M["steel"], rail_mat=M["hazard"])
    stair_flight(ctx, "Stair_North_Cat_E", "x", 11.3, 13.7, 16.8, 7.2, 0.0, z_cat,
                 M["steel"], rail_mat=M["hazard"])


def build_east_and_west_bays(ctx, M):
    C = "01_Architecture"
    # East Salvage Shed: x in [13.8, 18.8], y in [-8.0, 8.0] (strictly west of spawn_1 x>=20.2!)
    # Open N/S ends + 3 West doors + 3 East doors, high roof at z=4.5
    wall(ctx, "EastShed_W", "y", 13.8, -8.0, 8.0, 0.0, 4.4, 0.28, M["corrugated"],
         openings=[door(-4.8, w=2.6, h=2.7), door(0.0, w=2.8, h=2.7), door(4.8, w=2.6, h=2.7)])
    wall(ctx, "EastShed_E", "y", 18.8, -8.0, 8.0, 0.0, 4.4, 0.28, M["corrugated"],
         openings=[door(-4.8, w=2.6, h=2.7), door(0.0, w=2.8, h=2.7), door(4.8, w=2.6, h=2.7)])
    make_obj(ctx, "EastShed_Roof", [box(13.6, -8.2, 4.4, 19.0, 8.2, 4.7)], M["corrugated"], role="roof")
    make_obj(ctx, "EastShed_Cover", [
        obox(16.3, -2.5, 0.0, 1.4, 1.8, 1.2),
        obox(16.3, 2.5, 0.0, 1.4, 1.8, 1.2),
    ], M["cont_olive"], coll="02_Cover_Props", role="cover")

    # West Fuel & Scrap Yard: x in [-18.8, -13.8], y in [-8.5, 8.5] (east of spawn_0 x<=-20.2!)
    make_obj(ctx, "West_Fuel_Tanks", [
        cylinder_h(-16.2, 4.2, 1.1, 1.05, 4.6, axis="y", segs=16),
        cylinder_h(-16.2, -4.2, 1.1, 1.05, 4.6, axis="y", segs=16),
        obox(-16.2, 0.0, 0.0, 1.8, 2.6, 2.2),
    ], M["rust_steel"], coll="02_Cover_Props", role="cover")
    make_obj(ctx, "West_Scrap_Walls", [
        obox(-13.8, 4.5, 0.0, 0.4, 4.2, 2.2),
        obox(-13.8, -4.5, 0.0, 0.4, 4.2, 2.2),
        obox(-18.6, 0.0, 0.0, 0.45, 5.2, 2.4),
    ], M["concrete"], coll="02_Cover_Props", role="cover")


def build_south_and_corners(ctx, M):
    C = "02_Cover_Props"
    # South Scrap Lane: y in [-14.2, -10.8] (north of spawn_3 y<=-15.7)
    for tag, cx, cy, dx, dy, h, mat in [
        ("South_Cont_W", -8.0, -12.2, 5.8, 2.3, 2.5, M["cont_red"]),
        ("South_Cont_E", 8.0, -12.2, 5.8, 2.3, 2.5, M["cont_olive"]),
        ("South_Mid_Barrier", 0.0, -12.2, 3.6, 1.2, 1.3, M["concrete"]),
    ]:
        make_obj(ctx, tag, [obox(cx, cy, 0.0, dx, dy, h)], mat, coll=C, role="cover")

    # Free NE Corner: Container & Scrap Wing Yard (x in [14, 28], y in [11, 24])
    make_obj(ctx, "NE_Scrap_Yard", [
        obox(21.0, 15.5, 0.0, 6.2, 2.4, 2.6),
        obox(17.5, 20.5, 0.0, 2.4, 5.6, 2.6),
        obox(25.0, 20.5, 0.0, 3.4, 1.4, 1.35),
        obox(15.0, 12.2, 0.0, 2.8, 1.1, 1.2),
    ], M["cont_red"], coll=C, role="cover")

    # Free SW Corner: Aviation Parts Dump & Wing Frame (x in [-28, -14], y in [-24, -11])
    make_obj(ctx, "SW_Parts_Yard", [
        obox(-21.0, -15.5, 0.0, 6.2, 2.4, 2.6),
        obox(-17.5, -20.5, 0.0, 2.4, 5.6, 2.6),
        obox(-25.0, -20.5, 0.0, 3.4, 1.4, 1.35),
        obox(-15.0, -12.2, 0.0, 2.8, 1.1, 1.2),
    ], M["cont_olive"], coll=C, role="cover")


def build_spawns(ctx):
    for tid, (sx, sy) in enumerate(SPAWNS):
        make_empty(ctx, f"Spawn_Team{tid}", (sx, sy, 0.0), team=tid)


def validate(ctx):
    v = Validator(ctx)
    v.validate_suffixes()
    v.validate_ramps(max_slope_deg=20.5, min_width=2.2)
    v.validate_doors(min_w=1.8, min_h=2.3)
    v.validate_spawns(SPAWNS, courtyard_half=4.7)
    v.validate_walkables([
        (-1.2, 4.6, 0.24),       # Inside North Fuselage
        (1.2, -4.6, 0.24),       # Inside South Fuselage
        (0.0, 12.5, 3.2),        # North Hangar Catwalk
        (-12.0, 12.5, 1.6),      # West stair mid-point
        (16.3, 0.0, 0.0),        # Inside East Shed
        (-16.2, 1.5, 0.0),       # West Fuel Dump
        (0.0, -14.2, 0.0),       # South Scrap Lane
        (21.0, 20.5, 0.0),       # NE Scrap Yard
        (-21.0, -20.5, 0.0),     # SW Parts Yard
    ], headroom_req=1.9)
    v.validate_uvs()
    return v.finish()


def main():
    opts = parse_args()
    clear_scene()
    ctx = BuildContext(MAP_ID, HALF_X, HALF_Y)
    M = build_materials()
    build_ground(ctx, M)
    build_mid_aircraft_yard(ctx, M)
    build_north_gantry_hangar(ctx, M)
    build_east_and_west_bays(ctx, M)
    build_south_and_corners(ctx, M)
    build_spawns(ctx)
    unwrap_all(ctx)
    ok = True if opts["skip_validate"] else validate(ctx)
    if opts["glb"]:
        export_glb(ctx, opts["glb"])
    if not ok:
        sys.exit(2)


if __name__ == "__main__":
    main()

"""Blender generator for Karkand Crossfire (Medium 98x74m Urban Street Warzone)."""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from map_kit import (
    BuildContext,
    Validator,
    box,
    clear_scene,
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
    stair_flight,
    unwrap_all,
    wall,
    window,
)

MAP_ID = "crossfire"
HALF_X = 49.0
HALF_Y = 37.0

SPAWNS = [
    (-41.0, 0.0),    # 0: W
    (41.0, 0.0),     # 1: E
    (0.0, 29.5),     # 2: N
    (0.0, -29.5),    # 3: S
    (-39.0, 28.5),   # 4: NW
    (39.0, -28.5),   # 5: SE
]


def build_materials():
    return {
        "asphalt": make_mat("Street_Asphalt", (0.19, 0.19, 0.21), rough=0.88),
        "paver": make_mat("Plaza_Stone", (0.42, 0.38, 0.32), rough=0.86),
        "sandstone": make_mat("Sandstone_Wall", (0.64, 0.54, 0.40), rough=0.88),
        "plaster": make_mat("Weathered_Plaster", (0.56, 0.48, 0.39), rough=0.85),
        "concrete": make_mat("Concrete_Ruined", (0.44, 0.43, 0.40), rough=0.84),
        "brick": make_mat("Brick_Terracotta", (0.48, 0.27, 0.20), rough=0.86),
        "wood": make_mat("Timber_Trim", (0.34, 0.23, 0.14), rough=0.82),
        "metal": make_mat("Steel_Rusty", (0.24, 0.25, 0.27), rough=0.60, metal=0.65),
        "bus_rust": make_mat("Vehicle_Rust", (0.42, 0.28, 0.18), rough=0.72, metal=0.45),
        "sandbag": make_mat("Sandbag_Tan", (0.52, 0.45, 0.33), rough=0.95),
    }


def build_streets_and_plaza(ctx, M):
    make_obj(ctx, "Ground_Street", [box(-HALF_X, -HALF_Y, -0.35, HALF_X, HALF_Y, 0.0)],
             M["asphalt"], role="floor")
    # Raised curb stone plaza in central square (0.16m high with chamfer/ramps via low <0.18 step)
    make_obj(ctx, "Central_Plaza_Pad", [box(-11.5, -10.0, 0.0, 11.5, 10.0, 0.14)],
             M["paver"], role="floor")
    # Plaza central bombed-out monument & downed rotor mast (blocks W<->E spawn sightline cleanly!)
    make_obj(ctx, "Plaza_Monument", [
        obox(0.0, 0.0, 0.14, 4.4, 6.2, 2.5),
        cylinder_z(0.0, 0.0, 2.5, 4.2, 1.3, segs=12),
    ], M["concrete"], coll="02_Cover_Props", role="cover")

    # Wrecked buses & bombed concrete barriers along central boulevard (-34..+34)
    for tag, cx, cy, dx, dy, h, mat in [
        ("Wreck_Bus_W", -28.0, -1.2, 2.5, 6.4, 2.45, M["bus_rust"]),
        ("Wreck_Bus_E", 28.0, 1.2, 2.5, 6.4, 2.45, M["bus_rust"]),
        ("Barrier_Plaza_W", -12.5, -4.5, 1.2, 4.2, 1.35, M["concrete"]),
        ("Barrier_Plaza_E", 12.5, 4.5, 1.2, 4.2, 1.35, M["concrete"]),
        ("Barrier_Mid_N", -3.0, 7.6, 4.6, 1.1, 1.25, M["sandbag"]),
        ("Barrier_Mid_S", 3.0, -7.6, 4.6, 1.1, 1.25, M["sandbag"]),
    ]:
        make_obj(ctx, tag, [obox(cx, cy, 0.0, dx, dy, h)], mat, coll="02_Cover_Props", role="cover")

    perimeter_walls(ctx, HALF_X, HALF_Y, 6.0, 0.7, M["sandstone"])


def build_apartment_2story(ctx, M, prefix: str, x0: float, x1: float, y0: float, y1: float, flip_south: bool):
    """Build enterable 2-story apartment with +3.6m balcony & 18.4 deg interior stair."""
    C = "01_Architecture"
    z2 = 3.6
    z_top = 7.4
    t = 0.34
    xm = (x0 + x1) * 0.5
    ym = (y0 + y1) * 0.5

    # If flip_south is False (NW apt): front overlooks South (y0), stairwell on North strip [y1-3.0, y1-0.3]
    # If flip_south is True (SE apt): front overlooks North (y1), stairwell on South strip [y0+0.3, y0+3.0]
    if not flip_south:
        stair_y0, stair_y1 = y1 - 3.0, y1 - 0.3
        floor2_y0, floor2_y1 = y0, y1 - 3.2
        front_y, back_y = y0, y1
        parapet_y = (y0, y0 + 0.30)
        ux_bot, ux_top = x0 + 0.8, x1 - 2.6
        land_x0, land_x1 = ux_top, x1
    else:
        stair_y0, stair_y1 = y0 + 0.3, y0 + 3.0
        floor2_y0, floor2_y1 = y0 + 3.2, y1
        front_y, back_y = y1, y0
        parapet_y = (y1 - 0.30, y1)
        ux_bot, ux_top = x1 - 0.8, x0 + 2.6
        land_x0, land_x1 = x0, ux_top

    # Ground floor exterior walls (with wide street doors + blown facade arches)
    wall(ctx, f"{prefix}_Front", "x", front_y, x0, x1, 0.0, z_top, t, M["sandstone"],
         openings=[
             door(xm - 3.2, w=2.8, h=2.8),
             door(xm + 3.2, w=2.8, h=2.8),
             window(xm - 3.5, w=3.4, zb=z2 + 1.0, zt=z2 + 2.7),
             window(xm + 3.5, w=3.4, zb=z2 + 1.0, zt=z2 + 2.7),
         ])
    wall(ctx, f"{prefix}_Back", "x", back_y, x0, x1, 0.0, z_top, t, M["plaster"],
         openings=[door(xm, w=2.8, h=2.8)])
    wall(ctx, f"{prefix}_West", "y", x0, y0, y1, 0.0, z_top, t, M["sandstone"],
         openings=[door(ym, w=2.8, h=2.8), window(ym, w=3.0, zb=z2 + 1.0, zt=z2 + 2.6)])
    wall(ctx, f"{prefix}_East", "y", x1, y0, y1, 0.0, z_top, t, M["sandstone"],
         openings=[door(ym, w=2.8, h=2.8), window(ym, w=3.0, zb=z2 + 1.0, zt=z2 + 2.6)])

    # 2nd floor deck (open over stairwell so headroom is 7.4 - 0.0 = 7.4m!) + landing bridge at ux_top
    make_obj(ctx, f"{prefix}_Floor2", [
        box(x0 + 0.15, floor2_y0 + 0.15, z2 - 0.28, x1 - 0.15, floor2_y1, z2),
        box(land_x0, stair_y0 - 0.3, z2 - 0.28, land_x1 - 0.15, stair_y1 + 0.1, z2),
    ], M["concrete"], coll=C, role="upper_floor")

    # Upper concrete roof slab over building (giving 7.2 - 3.6 = 3.6m headroom on 2nd floor)
    make_obj(ctx, f"{prefix}_Roof", [
        box(x0 - 0.2, y0 - 0.2, z_top - 0.25, x1 + 0.2, y1 + 0.2, z_top + 0.15),
    ], M["concrete"], coll=C, role="roof")

    # Interior 18.4 deg stairs (run=10.6m, rise=3.6m => 18.7 deg, width=2.5m)
    stair_flight(ctx, f"{prefix}_Stair", "x", stair_y0 + 0.1, stair_y1 - 0.1,
                 ux_bot, ux_top, 0.0, z2, M["concrete"], rail_mat=M["metal"])

    # Interior ground & upper tactical cover tables/counters
    make_obj(ctx, f"{prefix}_Cover", [
        obox(xm, ym, 0.0, 2.4, 1.2, 1.15),
        obox(xm, (floor2_y0 + floor2_y1) * 0.5, z2, 2.6, 1.0, z2 + 1.15),
    ], M["wood"], coll="02_Cover_Props", role="cover")


def build_bazaar_and_alleys(ctx, M):
    C = "01_Architecture"
    # North Bazaar Arched Arcade (x in [-7.5, 17.5], y in [16.5, 22.8], 2m alley gap east of Apt_NW!)
    wall(ctx, "Bazaar_Wall_S", "x", 16.5, -7.5, 17.5, 0.0, 4.2, 0.34, M["plaster"],
         openings=[door(-2.5, w=3.2, h=3.0), door(5.0, w=3.2, h=3.0), door(12.5, w=3.2, h=3.0)])
    wall(ctx, "Bazaar_Wall_N", "x", 22.8, -7.5, 17.5, 0.0, 4.2, 0.34, M["plaster"],
         openings=[door(-2.5, w=3.2, h=3.0), door(5.0, w=3.2, h=3.0), door(12.5, w=3.2, h=3.0)])
    make_obj(ctx, "Bazaar_Roof_Beams", [box(-7.5, 16.4, 4.1, 17.5, 22.9, 4.45)],
             M["wood"], coll=C, role="roof")
    make_obj(ctx, "Bazaar_Stalls", [
        obox(1.2, 19.6, 0.0, 2.4, 1.6, 1.15),
        obox(8.8, 19.6, 0.0, 2.4, 1.6, 1.15),
    ], M["wood"], coll="02_Cover_Props", role="cover")

    # South Walled Alley & Arcade (x in [-17.5, 7.5], y in [-22.8, -16.5], 2m alley gap west of Apt_SE!)
    wall(ctx, "South_Alley_N", "x", -16.5, -17.5, 7.5, 0.0, 3.8, 0.34, M["sandstone"],
         openings=[door(-12.5, w=3.2, h=2.9), door(-5.0, w=3.2, h=2.9), door(2.5, w=3.2, h=2.9)])
    wall(ctx, "South_Alley_S", "x", -22.8, -17.5, 7.5, 0.0, 3.8, 0.34, M["sandstone"],
         openings=[door(-12.5, w=3.2, h=2.9), door(-5.0, w=3.2, h=2.9), door(2.5, w=3.2, h=2.9)])
    make_obj(ctx, "South_Alley_Cover", [
        obox(-8.8, -19.6, 0.0, 2.8, 1.4, 1.25),
        obox(-1.2, -19.6, 0.0, 2.8, 1.4, 1.25),
    ], M["brick"], coll="02_Cover_Props", role="cover")

    # NE Courtyard Bazaar & Fountain (x in [20, 45], y in [14, 33]) -> totally free of spawns!
    wall(ctx, "NE_Compound_W", "y", 22.0, 14.0, 31.0, 0.0, 4.0, 0.34, M["sandstone"],
         openings=[door(18.5, w=3.0, h=2.8), door(26.5, w=3.0, h=2.8)])
    wall(ctx, "NE_Compound_S", "x", 14.0, 22.0, 38.0, 0.0, 4.0, 0.34, M["sandstone"],
         openings=[door(28.0, w=3.0, h=2.8), door(34.5, w=3.0, h=2.8)])
    make_obj(ctx, "NE_Fountain_Cover", [
        cylinder_z(30.0, 23.0, 0.0, 1.15, 2.4, segs=16),
        obox(38.0, 26.0, 0.0, 4.2, 2.0, 2.2),
        obox(26.5, 28.5, 0.0, 3.2, 1.4, 1.25),
    ], M["paver"], coll="02_Cover_Props", role="cover")

    # SW Ruined Motor Pool & Bomb Craters (x in [-45, -20], y in [-33, -14]) -> free of spawns!
    wall(ctx, "SW_Compound_E", "y", -22.0, -31.0, -14.0, 0.0, 4.0, 0.34, M["brick"],
         openings=[door(-26.5, w=3.0, h=2.8), door(-18.5, w=3.0, h=2.8)])
    wall(ctx, "SW_Compound_N", "x", -14.0, -38.0, -22.0, 0.0, 4.0, 0.34, M["brick"],
         openings=[door(-34.5, w=3.0, h=2.8), door(-28.0, w=3.0, h=2.8)])
    make_obj(ctx, "SW_Truck_Cover", [
        obox(-31.0, -23.0, 0.0, 6.2, 2.4, 2.3),
        obox(-39.0, -26.5, 0.0, 3.8, 1.6, 1.35),
        obox(-26.0, -28.5, 0.0, 3.0, 1.4, 1.25),
    ], M["bus_rust"], coll="02_Cover_Props", role="cover")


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
        (-8.0, 0.0, 0.14),       # Plaza W
        (8.0, 0.0, 0.14),        # Plaza E
        (-18.0, 11.5, 3.6),      # NW Apt 2nd floor balcony
        (-13.0, 11.5, 0.0),      # NW Apt ground floor
        (18.0, -11.5, 3.6),      # SE Apt 2nd floor balcony
        (13.0, -11.5, 0.0),      # SE Apt ground floor
        (5.0, 19.6, 0.0),        # North Bazaar
        (2.5, -19.6, 0.0),       # South Alley
        (30.0, 19.0, 0.0),       # NE Courtyard
        (-30.0, -19.0, 0.0),     # SW Yard
    ], headroom_req=1.9)
    v.validate_uvs()
    return v.finish()


def main():
    opts = parse_args()
    clear_scene()
    ctx = BuildContext(MAP_ID, HALF_X, HALF_Y)
    M = build_materials()
    build_streets_and_plaza(ctx, M)
    build_apartment_2story(ctx, M, "Apt_NW", -24.5, -9.5, 7.2, 20.5, flip_south=False)
    build_apartment_2story(ctx, M, "Apt_SE", 9.5, 24.5, -20.5, -7.2, flip_south=True)
    build_bazaar_and_alleys(ctx, M)
    build_spawns(ctx)
    unwrap_all(ctx)
    ok = True if opts["skip_validate"] else validate(ctx)
    if opts["glb"]:
        export_glb(ctx, opts["glb"])
    if not ok:
        sys.exit(2)


if __name__ == "__main__":
    main()

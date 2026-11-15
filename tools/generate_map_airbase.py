"""Blender generator for Firestorm Airbase (Large 160x118m 32P Military Airfield)."""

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
    sloped_ramp,
    stair_flight,
    unwrap_all,
    wall,
    window,
)

MAP_ID = "airbase"
HALF_X = 80.0
HALF_Y = 59.0
TRENCH_Z = -1.1

SPAWNS = [
    (-68.0, 0.0),    # 0: W
    (68.0, 0.0),     # 1: E
    (0.0, 47.0),     # 2: N
    (0.0, -47.0),    # 3: S
    (-65.0, 46.0),   # 4: NW
    (65.0, -46.0),   # 5: SE
]


def build_materials():
    return {
        "asphalt": make_mat("Runway_Asphalt", (0.19, 0.20, 0.21), rough=0.86),
        "desert": make_mat("Desert_SandSoil", (0.50, 0.41, 0.29), rough=0.95),
        "concrete": make_mat("Blast_Concrete", (0.48, 0.47, 0.44), rough=0.82),
        "hangar_alu": make_mat("Hangar_Steel", (0.36, 0.39, 0.41), rough=0.58, metal=0.68),
        "steel": make_mat("Structural_Steel", (0.21, 0.24, 0.26), rough=0.48, metal=0.75),
        "olive": make_mat("Mil_Olive", (0.27, 0.32, 0.22), rough=0.72),
        "tan": make_mat("Mil_DesertTan", (0.54, 0.47, 0.34), rough=0.82),
        "fuel_white": make_mat("Fuel_Silo", (0.64, 0.63, 0.60), rough=0.52),
        "hazard": make_mat("Runway_Stripe", (0.78, 0.58, 0.14), rough=0.55),
        "sandbag": make_mat("Hesco_Sandbag", (0.52, 0.45, 0.32), rough=0.94),
    }


def build_ground_and_trench(ctx, M):
    C = "01_Architecture"
    tx0, tx1 = -22.0, 22.0
    ty0, ty1 = -28.5, -18.5
    zb = TRENCH_Z - 0.35

    # Clean non-overlapping desert ground + central runway slab
    make_obj(ctx, "Ground_West", [box(-HALF_X, -HALF_Y, -0.35, tx0, HALF_Y, 0.0)], M["desert"], coll=C, role="floor")
    make_obj(ctx, "Ground_East", [box(tx1, -HALF_Y, -0.35, HALF_X, HALF_Y, 0.0)], M["desert"], coll=C, role="floor")
    make_obj(ctx, "Ground_MidN", [box(tx0, ty1, -0.35, tx1, HALF_Y, 0.0)], M["desert"], coll=C, role="floor")
    make_obj(ctx, "Ground_MidS", [box(tx0, -HALF_Y, -0.35, tx1, ty0, 0.0)], M["desert"], coll=C, role="floor")

    # Runway Asphalt Strips (visual apron strips flush at z=0.01)
    make_obj(ctx, "Runway_Apron", [
        box(-54.0, -11.5, -0.02, 54.0, 11.5, 0.01),
    ], M["asphalt"], coll=C, role="floor")

    # Sunken South Infantry Trench Pit (z=-1.1m) + 16.5 deg ramps (run=3.7m, rise=1.1m, width=3.6m)
    make_obj(ctx, "Trench_Floor", [box(tx0, ty0, zb, tx1, ty1, TRENCH_Z)], M["concrete"], coll=C, role="pit_floor")
    t = 0.5
    make_obj(ctx, "Trench_Walls", [
        box(tx0 - t, ty1, zb, tx1 + t, ty1 + t, 0.0),
        box(tx0 - t, ty0 - t, zb, tx1 + t, ty0, 0.0),
        box(tx0 - t, ty0, zb, tx0, ty1, 0.0),
        box(tx1, ty0, zb, tx1 + t, ty1, 0.0),
    ], M["concrete"], coll=C, role="pit_wall")

    sloped_ramp(ctx, "Ramp_Trench_W", "x", -25.3, -21.7, tx0 + 3.7, tx0, TRENCH_Z, 0.0, M["tan"], role="ramp")
    sloped_ramp(ctx, "Ramp_Trench_E", "x", -25.3, -21.7, tx1 - 3.7, tx1, TRENCH_Z, 0.0, M["tan"], role="ramp")
    sloped_ramp(ctx, "Ramp_Trench_N", "y", -2.0, 2.0, ty1 - 3.7, ty1, TRENCH_Z, 0.0, M["tan"], role="ramp")

    make_obj(ctx, "Trench_Bunkers", [
        obox(-9.0, -23.5, TRENCH_Z, 2.4, 3.8, TRENCH_Z + 1.45),
        obox(9.0, -23.5, TRENCH_Z, 2.4, 3.8, TRENCH_Z + 1.45),
        obox(0.0, -25.2, TRENCH_Z, 4.4, 1.4, TRENCH_Z + 1.25),
    ], M["sandbag"], coll="02_Cover_Props", role="cover")

    perimeter_walls(ctx, HALF_X, HALF_Y, 6.5, 0.8, M["concrete"])


def build_hangars_and_runway(ctx, M):
    C = "01_Architecture"
    # Twin Hardened Arched Aircraft Hangars: [-30..-14] & [+14..+30], y in [-10..+10]
    for tag, cx in (("West", -22.0), ("East", 22.0)):
        x0, x1 = cx - 8.0, cx + 8.0
        # Side concrete blast buttresses with wide 3.6m breach doors along N/S walls
        wall(ctx, f"Hangar_{tag}_N", "x", 9.6, x0, x1, 0.0, 3.0, 0.45, M["concrete"],
             openings=[door(cx - 3.6, w=3.4, h=2.7), door(cx + 3.6, w=3.4, h=2.7)])
        wall(ctx, f"Hangar_{tag}_S", "x", -9.6, x0, x1, 0.0, 3.0, 0.45, M["concrete"],
             openings=[door(cx - 3.6, w=3.4, h=2.7), door(cx + 3.6, w=3.4, h=2.7)])
        # Huge vaulted arched roof shell (inner_r=9.4m centered at y=0, z=1.4 -> crown at z=10.8m!)
        # Open ends along X so jets/infantry walk straight through from runway!
        make_obj(ctx, f"Hangar_{tag}_Arch", [
            hollow_arch("x", x0, x1, 0.0, 0.6, 9.5, 0.38, segs=16,
                        ang0=math.radians(14), ang1=math.radians(166)),
        ], M["hangar_alu"], coll=C, role="roof")
        # Interior maintenance stands & blast barriers (blocks direct spawn sightline while wide flanks stay open)
        make_obj(ctx, f"Hangar_{tag}_InteriorCover", [
            obox(cx, 0.0, 0.0, 3.2, 4.4, 2.3),
            obox(cx - 4.0, -4.5, 0.0, 2.6, 1.4, 1.25),
            obox(cx + 4.0, 4.5, 0.0, 2.6, 1.4, 1.25),
        ], M["olive"], coll="02_Cover_Props", role="cover")

    # Central Runway Strongpoint Hub ([-6..+6] x [-7..+7]): radar truck & concrete bunker
    make_obj(ctx, "Center_Runway_Hub", [
        obox(0.0, 0.0, 0.0, 4.2, 6.8, 2.6),
        obox(-7.5, 4.8, 0.0, 3.6, 1.6, 1.35),
        obox(7.5, -4.8, 0.0, 3.6, 1.6, 1.35),
        obox(-7.5, -4.8, 0.0, 2.4, 2.4, 1.65),
        obox(7.5, 4.8, 0.0, 2.4, 2.4, 1.65),
    ], M["sandbag"], coll="02_Cover_Props", role="cover")


def build_atc_tower(ctx, M):
    C = "01_Architecture"
    # Air Traffic Control Building: x in [-8, +8], y in [16.5, 25.5] (south of spawn_2 y=41.2!)
    z_deck = 4.0
    z_roof = 7.8
    wall(ctx, "ATC_South", "x", 16.5, -8.0, 8.0, 0.0, z_roof, 0.36, M["concrete"],
         openings=[door(-3.2, w=2.8, h=2.8), door(3.2, w=2.8, h=2.8),
                   window(0.0, w=11.0, zb=z_deck + 1.0, zt=z_deck + 2.8)])
    wall(ctx, "ATC_North", "x", 25.5, -8.0, 8.0, 0.0, z_deck, 0.36, M["concrete"],
         openings=[door(0.0, w=3.2, h=2.8)])
    wall(ctx, "ATC_West", "y", -8.0, 16.5, 25.5, 0.0, z_roof, 0.36, M["concrete"],
         openings=[door(20.0, w=2.8, h=2.8), window(20.0, w=4.4, zb=z_deck + 1.0, zt=z_deck + 2.7)])
    wall(ctx, "ATC_East", "y", 8.0, 16.5, 25.5, 0.0, z_roof, 0.36, M["concrete"],
         openings=[door(20.0, w=2.8, h=2.8), window(20.0, w=4.4, zb=z_deck + 1.0, zt=z_deck + 2.7)])

    # Upper deck & roof (deck has stairs connecting outside along North edge [22.4, 25.2])
    make_obj(ctx, "ATC_Deck", [box(-7.8, 16.7, z_deck - 0.3, 7.8, 25.3, z_deck)], M["hangar_alu"], coll=C, role="upper_floor")
    make_obj(ctx, "ATC_Roof", [box(-8.4, 16.2, z_roof - 0.2, 8.4, 25.8, z_roof + 0.25)], M["steel"], coll=C, role="roof")
    # Parapet on North edge leaving openings for West/East outer stair landings!
    make_obj(ctx, "ATC_Deck_Parapet_N", [box(-4.5, 25.1, z_deck, 4.5, 25.4, z_deck + 1.05)],
             M["concrete"], coll=C, role="parapet")

    # External Dual 17.6 deg Stairs along y in [22.5, 25.1] from x=+/-20.6 up to x=+/-8.0!
    # Wait: land cleanly onto x=+/-8.0 outside ATC_North wall [22.5, 25.1]? Make ATC_West/East stair landings
    # at x=[-8.0, -4.6] & [4.6, 8.0] open on North face (y=25.5) -> put stair along y in [26.0, 28.6] going E/W cleanly outside!
    make_obj(ctx, "ATC_Stair_Landings", [
        box(-8.0, 25.4, z_deck - 0.3, -4.6, 28.6, z_deck),
        box(4.6, 25.4, z_deck - 0.3, 8.0, 28.6, z_deck),
    ], M["concrete"], coll=C, role="upper_floor")
    stair_flight(ctx, "Stair_ATC_W", "x", 25.9, 28.5, -20.6, -8.0, 0.0, z_deck,
                 M["concrete"], rail_mat=M["hazard"])
    stair_flight(ctx, "Stair_ATC_E", "x", 25.9, 28.5, 20.6, 8.0, 0.0, z_deck,
                 M["concrete"], rail_mat=M["hazard"])


def build_radar_hill_and_compounds(ctx, M):
    C = "01_Architecture"
    # East Radar Comms Hill Plateau: [38..56] x [20..38], height z=2.4m (cleanly north of spawn_1 y=5.8, away from NW/N/SE!)
    z_hill = 2.4
    make_obj(ctx, "RadarHill_Plateau", [box(38.0, 20.0, -0.3, 56.0, 38.0, z_hill)],
             M["tan"], coll=C, role="upper_floor")
    # Dual Wide 16.3 deg Vehicle Ramps ascending plateau from West (x=29.8..38.0) and South (y=11.8..20.0)!
    sloped_ramp(ctx, "Ramp_Hill_W", "x", 26.0, 31.0, 29.8, 38.0, 0.0, z_hill, M["concrete"], role="ramp")
    sloped_ramp(ctx, "Ramp_Hill_S", "y", 44.0, 49.0, 11.8, 20.0, 0.0, z_hill, M["concrete"], role="ramp")
    make_obj(ctx, "RadarHill_DishBunker", [
        obox(47.0, 29.0, z_hill, 5.2, 5.2, z_hill + 3.4),
        obox(41.0, 24.0, z_hill, 3.6, 1.4, z_hill + 1.25),
        obox(52.0, 33.5, z_hill, 3.6, 1.4, z_hill + 1.25),
    ], M["olive"], coll="02_Cover_Props", role="cover")

    # North Fuel Tank Farms (FLANK left & right of spawn_2 [-5.8..+5.8, 41.2..52.8]!)
    for tag, sx in (("NW", -24.0), ("NE", 24.0)):
        make_obj(ctx, f"FuelFarm_{tag}", [
            cylinder_z(sx - 5.0, 37.5, 0.0, 5.8, 3.0, segs=18),
            cylinder_z(sx + 5.0, 37.5, 0.0, 5.8, 3.0, segs=18),
            obox(sx, 32.0, 0.0, 12.0, 1.2, 1.3),
        ], M["fuel_white"], coll="02_Cover_Props", role="cover")

    # West & East Runway Shield Chicanes (between Hangars |x|=30 and Spawns |x|>=62.2!)
    for sx, tag in ((-1, "West"), (1, "East")):
        make_obj(ctx, f"Runway_Deflector_{tag}", [
            obox(sx * 48.0, 0.0, 0.0, 2.6, 7.6, 2.7),   # Center blast deflector blocking W<->E spawn line!
            obox(sx * 48.0, 11.0, 0.0, 2.2, 4.8, 1.65),
            obox(sx * 48.0, -11.0, 0.0, 2.2, 4.8, 1.65),
            obox(sx * 39.0, 6.5, 0.0, 4.8, 2.2, 2.2),
            obox(sx * 39.0, -6.5, 0.0, 4.8, 2.2, 2.2),
        ], M["sandbag"], coll="02_Cover_Props", role="cover")

    # Free SW Armored Motor Pool (x in [-64, -30], y in [-50, -22])
    make_obj(ctx, "SW_MotorPool", [
        obox(-42.0, -34.0, 0.0, 7.6, 2.8, 2.6),
        obox(-54.0, -32.0, 0.0, 7.6, 2.8, 2.6),
        obox(-48.0, -44.0, 0.0, 7.6, 2.8, 2.6),
        obox(-36.0, -45.0, 0.0, 4.6, 2.0, 1.5),
    ], M["olive"], coll="02_Cover_Props", role="cover")

    # Extra South-East Industrial Fuel Yard (north of SE spawn_5 y=-40.2, east of Trench x=22)
    make_obj(ctx, "SE_Storage_Pens", [
        obox(36.0, -24.0, 0.0, 6.6, 2.6, 2.5),
        obox(46.0, -30.0, 0.0, 2.8, 6.6, 2.5),
        obox(34.0, -34.0, 0.0, 4.8, 1.8, 1.4),
    ], M["hazard"], coll="02_Cover_Props", role="cover")


def build_spawns(ctx):
    for tid, (sx, sy) in enumerate(SPAWNS):
        make_empty(ctx, f"Spawn_Team{tid}", (sx, sy, 0.0), team=tid)


def validate(ctx):
    v = Validator(ctx)
    v.validate_suffixes()
    v.validate_ramps(max_slope_deg=20.5, min_width=2.2)
    v.validate_doors(min_w=1.8, min_h=2.3)
    v.validate_spawns(SPAWNS, courtyard_half=5.6)
    v.validate_walkables([
        (-22.0, 4.5, 0.0),       # Inside West Hangar
        (22.0, -4.5, 0.0),       # Inside East Hangar
        (0.0, 20.5, 0.0),        # ATC ground ops
        (0.0, 20.5, 4.0),        # ATC upper deck
        (42.0, 29.0, 2.4),       # East Radar Hilltop
        (-5.0, -21.5, TRENCH_Z), # South Infantry Trench flat floor
        (-48.0, -38.0, 0.0),     # SW Motor Pool
        (36.0, -28.0, 0.0),      # SE Storage Pens
        (10.0, 0.0, 0.0),        # Open Runway
        (-10.0, 0.0, 0.0),       # Open Runway W
    ], headroom_req=1.9)
    v.validate_uvs()
    return v.finish()


def main():
    opts = parse_args()
    clear_scene()
    ctx = BuildContext(MAP_ID, HALF_X, HALF_Y)
    M = build_materials()
    build_ground_and_trench(ctx, M)
    build_hangars_and_runway(ctx, M)
    build_atc_tower(ctx, M)
    build_radar_hill_and_compounds(ctx, M)
    build_spawns(ctx)
    unwrap_all(ctx)
    ok = True if opts["skip_validate"] else validate(ctx)
    if opts["glb"]:
        export_glb(ctx, opts["glb"])
    if not ok:
        sys.exit(2)


if __name__ == "__main__":
    main()

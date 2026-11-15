"""Blender generator for Siege Interchange (Large 148x108m 32P Highway Warzone)."""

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

MAP_ID = "highway"
HALF_X = 74.0
HALF_Y = 54.0
PIT_Z = -1.2

# 6 Team spawns with 12x12m (courtyard_half=5.6) open-sky staging yards for 16v16
SPAWNS = [
    (-63.0, 0.0),    # 0: W
    (63.0, 0.0),     # 1: E
    (0.0, 42.5),     # 2: N
    (0.0, -42.5),    # 3: S
    (-59.0, 41.5),   # 4: NW
    (59.0, -41.5),   # 5: SE
]


def build_materials():
    return {
        "asphalt": make_mat("Highway_Asphalt", (0.16, 0.17, 0.19), rough=0.88),
        "concrete_deck": make_mat("Overpass_Concrete", (0.36, 0.37, 0.39), rough=0.82),
        "concrete_wall": make_mat("Concrete_Pier", (0.44, 0.44, 0.43), rough=0.84),
        "dirt": make_mat("Pit_Earth", (0.29, 0.25, 0.20), rough=0.95),
        "steel": make_mat("Steel_Girder", (0.20, 0.22, 0.25), rough=0.52, metal=0.72),
        "brick": make_mat("Urban_Brick", (0.42, 0.24, 0.19), rough=0.86),
        "canopy": make_mat("Station_Canopy", (0.58, 0.60, 0.62), rough=0.45, metal=0.55),
        "container_a": make_mat("Freight_Rust", (0.46, 0.22, 0.16), rough=0.68, metal=0.55),
        "container_b": make_mat("Freight_Blue", (0.17, 0.28, 0.40), rough=0.62, metal=0.60),
        "hazard": make_mat("Road_Stripe", (0.76, 0.56, 0.14), rough=0.55),
        "sandbag": make_mat("Checkpoint_Sandbag", (0.48, 0.42, 0.31), rough=0.94),
    }


def build_ground_and_pit(ctx, M):
    C = "01_Architecture"
    px0, px1 = -18.0, 18.0
    py0, py1 = -31.0, -18.0
    zb = PIT_Z - 0.35

    # Clean non-overlapping ground slabs around sunken South construction pit
    make_obj(ctx, "Ground_West", [box(-HALF_X, -HALF_Y, -0.35, px0, HALF_Y, 0.0)], M["asphalt"], coll=C, role="floor")
    make_obj(ctx, "Ground_East", [box(px1, -HALF_Y, -0.35, HALF_X, HALF_Y, 0.0)], M["asphalt"], coll=C, role="floor")
    make_obj(ctx, "Ground_MidN", [box(px0, py1, -0.35, px1, HALF_Y, 0.0)], M["asphalt"], coll=C, role="floor")
    make_obj(ctx, "Ground_MidS", [box(px0, -HALF_Y, -0.35, px1, py0, 0.0)], M["asphalt"], coll=C, role="floor")

    # Sunken construction trench pit & wide 16.3 deg dirt ramps (run=4.1m, rise=1.2m, width=3.6m)
    make_obj(ctx, "Pit_Floor", [box(px0, py0, zb, px1, py1, PIT_Z)], M["dirt"], coll=C, role="pit_floor")
    t = 0.5
    make_obj(ctx, "Pit_Walls", [
        box(px0 - t, py1, zb, px1 + t, py1 + t, 0.0),
        box(px0 - t, py0 - t, zb, px1 + t, py0, 0.0),
        box(px0 - t, py0, zb, px0, py1, 0.0),
        box(px1, py0, zb, px1 + t, py1, 0.0),
    ], M["concrete_wall"], coll=C, role="pit_wall")

    sloped_ramp(ctx, "Ramp_Pit_W", "x", -26.5, -22.5, px0 + 4.1, px0, PIT_Z, 0.0, M["concrete_deck"], role="ramp")
    sloped_ramp(ctx, "Ramp_Pit_E", "x", -26.5, -22.5, px1 - 4.1, px1, PIT_Z, 0.0, M["concrete_deck"], role="ramp")
    make_obj(ctx, "Pit_Cover_Pipes", [
        cylinder_h(-4.0, -24.5, PIT_Z + 0.65, 0.65, 5.2, axis="x", segs=14),
        cylinder_h(4.0, -24.5, PIT_Z + 0.65, 0.65, 5.2, axis="x", segs=14),
        obox(0.0, -21.0, PIT_Z, 3.6, 1.4, PIT_Z + 1.25),
    ], M["concrete_wall"], coll="02_Cover_Props", role="cover")

    perimeter_walls(ctx, HALF_X, HALF_Y, 6.8, 0.8, M["concrete_wall"])


def build_highway_overpass(ctx, M):
    C = "01_Architecture"
    z_deck = 4.0
    t_deck = 0.45

    # Main 15m-wide Viaduct Deck: [-32, +32] x [-7.5, +7.5] (underside z=3.55 -> huge clearance under!)
    make_obj(ctx, "Highway_Deck", [
        box(-32.0, -7.5, z_deck - t_deck, 32.0, 7.5, z_deck),
    ], M["concrete_deck"], coll=C, role="upper_floor")

    # Outer jersey parapets (leaving clear openings at N/S transverse ramps x=[-4.5,-1.5] and [1.5,4.5]!)
    make_obj(ctx, "Highway_Parapets", [
        # North edge parapet with gap [-4.6, -1.4]
        box(-32.0, 7.2, z_deck, -4.6, 7.5, z_deck + 1.0),
        box(-1.4, 7.2, z_deck, 32.0, 7.5, z_deck + 1.0),
        # South edge parapet with gap [1.4, 4.6]
        box(-32.0, -7.5, z_deck, 1.4, -7.2, z_deck + 1.0),
        box(4.6, -7.5, z_deck, 32.0, -7.2, z_deck + 1.0),
        # Center highway median dividers with breach gaps at x=0 & x=+/-16
        box(-26.0, -0.25, z_deck, -18.0, 0.25, z_deck + 1.05),
        box(-13.0, -0.25, z_deck, -3.0, 0.25, z_deck + 1.05),
        box(3.0, -0.25, z_deck, 13.0, 0.25, z_deck + 1.05),
        box(18.0, -0.25, z_deck, 26.0, 0.25, z_deck + 1.05),
    ], M["concrete_wall"], coll=C, role="parapet")

    # Wrecked semi-trucks & cars on the overpass deck for cover
    make_obj(ctx, "Highway_Deck_Vehicles", [
        obox(-16.0, 3.6, z_deck, 7.6, 2.5, z_deck + 2.5),
        obox(16.0, -3.6, z_deck, 7.6, 2.5, z_deck + 2.5),
        obox(-6.5, -3.8, z_deck, 4.4, 2.0, z_deck + 1.45),
        obox(6.5, 3.8, z_deck, 4.4, 2.0, z_deck + 1.45),
    ], M["container_a"], coll="02_Cover_Props", role="cover")

    # Underpass support columns & central breach bunker underneath deck (clear of all 6 ramps!)
    pier_parts = []
    for px in (-24.0, -12.0, 12.0, 24.0):
        pier_parts.append(obox(px, 6.2, 0.0, 1.5, 1.5, z_deck - t_deck))
        pier_parts.append(obox(px, -6.2, 0.0, 1.5, 1.5, z_deck - t_deck))
    # Center pillbox under bridge at (0, 0) - blocks W<->E ground spawn sightline + provides cover
    pier_parts.append(obox(0.0, 0.0, 0.0, 4.2, 4.2, 2.6))
    make_obj(ctx, "Highway_Underpass_Piers", pier_parts, M["concrete_wall"], coll=C, role="pillar")

    # Four Wide 17.7 deg Concrete On-Ramps at West & East ends (run=12.5m, rise=4.0m, width=4.2m)
    sloped_ramp(ctx, "Ramp_HW_WN", "x", 3.1, 7.3, -44.5, -32.0, 0.0, z_deck, M["concrete_deck"], thickness=0.35)
    sloped_ramp(ctx, "Ramp_HW_WS", "x", -7.3, -3.1, -44.5, -32.0, 0.0, z_deck, M["concrete_deck"], thickness=0.35)
    sloped_ramp(ctx, "Ramp_HW_EN", "x", 3.1, 7.3, 44.5, 32.0, 0.0, z_deck, M["concrete_deck"], thickness=0.35)
    sloped_ramp(ctx, "Ramp_HW_ES", "x", -7.3, -3.1, 44.5, 32.0, 0.0, z_deck, M["concrete_deck"], thickness=0.35)

    # Transverse N & S Overpass Assault Stairs (run=12.0m, rise=4.0m => 18.43 deg, width=3.0m)
    stair_flight(ctx, "Stair_HW_North", "y", -4.5, -1.5, 19.5, 7.5, 0.0, z_deck,
                 M["concrete_deck"], rail_mat=M["hazard"])
    stair_flight(ctx, "Stair_HW_South", "y", 1.5, 4.5, -19.5, -7.5, 0.0, z_deck,
                 M["concrete_deck"], rail_mat=M["hazard"])


def build_north_plaza_and_overlook(ctx, M):
    C = "01_Architecture"
    # North Civic Plaza & Monument (y in [19, 32], strictly south of spawn_2 y=36.7!)
    make_obj(ctx, "North_Civic_Plaza", [
        box(-26.0, 21.0, 0.0, -8.0, 31.0, 0.16),
        box(8.0, 21.0, 0.0, 26.0, 31.0, 0.16),
        obox(-17.0, 26.0, 0.16, 4.8, 2.2, 1.45),
        obox(17.0, 26.0, 0.16, 4.8, 2.2, 1.45),
        obox(0.0, 26.5, 0.0, 5.2, 2.4, 2.2),
    ], M["concrete_wall"], coll="02_Cover_Props", role="cover")

    # West 2-Story Overlook Storefront (x in [-44, -29], y in [18, 31] -> south/east of NW spawn_4!)
    z2 = 3.6
    wall(ctx, "Overlook_S", "x", 18.0, -44.0, -29.0, 0.0, 7.2, 0.34, M["brick"],
         openings=[door(-39.5, w=3.0, h=2.8), door(-33.5, w=3.0, h=2.8),
                   window(-36.5, w=5.0, zb=z2 + 1.0, zt=z2 + 2.6)])
    wall(ctx, "Overlook_N", "x", 31.0, -44.0, -29.0, 0.0, 7.2, 0.34, M["brick"],
         openings=[door(-36.5, w=3.2, h=2.8)])
    wall(ctx, "Overlook_W", "y", -44.0, 18.0, 31.0, 0.0, 7.2, 0.34, M["brick"],
         openings=[door(23.5, w=2.8, h=2.8)])
    wall(ctx, "Overlook_E", "y", -29.0, 18.0, 31.0, 0.0, 7.2, 0.34, M["brick"],
         openings=[door(23.5, w=2.8, h=2.8)])
    # 2nd floor [x: -43.8..-29.2, y: 18.2..27.6] + landing at [27.5, 30.8] x [-31.8, -29.2]
    make_obj(ctx, "Overlook_Floor2", [
        box(-43.8, 18.2, z2 - 0.28, -29.2, 27.6, z2),
        box(-32.2, 27.4, z2 - 0.28, -29.2, 30.8, z2),
    ], M["concrete_deck"], coll=C, role="upper_floor")
    make_obj(ctx, "Overlook_Roof", [box(-44.2, 17.8, 7.1, -28.8, 31.2, 7.45)],
             M["concrete_wall"], coll=C, role="roof")
    stair_flight(ctx, "Overlook_Stair", "x", 27.8, 30.6, -43.2, -32.2, 0.0, z2,
                 M["concrete_deck"], rail_mat=M["steel"])


def build_south_gas_and_yards(ctx, M):
    C = "01_Architecture"
    # South-East Gas Station & Convenience Store (x in [24, 42], y in [-31, -17], clear of spawn_3 & spawn_5)
    wall(ctx, "GasShop_N", "x", -23.0, 26.0, 40.0, 0.0, 4.2, 0.32, M["brick"],
         openings=[door(30.0, w=2.8, h=2.7), door(36.0, w=2.8, h=2.7)])
    wall(ctx, "GasShop_S", "x", -30.5, 26.0, 40.0, 0.0, 4.2, 0.32, M["brick"],
         openings=[door(33.0, w=3.0, h=2.7)])
    wall(ctx, "GasShop_W", "y", 26.0, -30.5, -23.0, 0.0, 4.2, 0.32, M["brick"],
         openings=[door(-26.8, w=2.6, h=2.7)])
    wall(ctx, "GasShop_E", "y", 40.0, -30.5, -23.0, 0.0, 4.2, 0.32, M["brick"],
         openings=[door(-26.8, w=2.6, h=2.7)])
    make_obj(ctx, "GasShop_Roof", [box(25.8, -30.7, 4.2, 40.2, -22.8, 4.55)], M["concrete_wall"], coll=C, role="roof")
    # Fuel canopy at y in [-21.5, -15.0], z=4.6
    make_obj(ctx, "Gas_Forecourt_Canopy", [
        box(27.0, -21.5, 4.5, 39.0, -15.0, 4.9),
        obox(29.0, -18.2, 0.0, 0.5, 0.5, 4.5),
        obox(37.0, -18.2, 0.0, 0.5, 0.5, 4.5),
        obox(33.0, -18.2, 0.0, 3.2, 1.4, 1.3),
    ], M["canopy"], coll=C, role="roof")

    # West Checkpoint & East Toll Plaza (between ramps at |x|=44.5 and W/E spawns at |x|>=57.2!)
    for sx, tag in ((-1, "West"), (1, "East")):
        make_obj(ctx, f"TollPlaza_{tag}", [
            obox(sx * 50.5, 0.0, 0.0, 2.2, 6.2, 2.7),   # Center tollhouse blocking spawn sightline!
            obox(sx * 50.5, 9.5, 0.0, 1.8, 4.4, 1.45),
            obox(sx * 50.5, -9.5, 0.0, 1.8, 4.4, 1.45),
            obox(sx * 50.5, 16.5, 0.0, 4.8, 2.2, 2.5),
            obox(sx * 50.5, -16.5, 0.0, 4.8, 2.2, 2.5),
        ], M["sandbag"], coll="02_Cover_Props", role="cover")

    # Free NE Freight Container Railyard (x in [28, 66], y in [18, 46])
    make_obj(ctx, "NE_Railyard_Containers", [
        obox(36.0, 24.0, 0.0, 7.6, 2.6, 2.7),
        obox(48.0, 22.0, 0.0, 7.6, 2.6, 2.7),
        obox(42.0, 35.0, 0.0, 7.6, 2.6, 2.7),
        obox(58.0, 28.0, 0.0, 2.8, 7.6, 2.7),
        obox(56.0, 40.0, 0.0, 7.6, 2.6, 2.7),
        obox(32.0, 42.0, 0.0, 4.2, 2.0, 1.4),
    ], M["container_b"], coll="02_Cover_Props", role="cover")

    # Free SW Construction Staging Yard (x in [-66, -28], y in [-46, -18])
    make_obj(ctx, "SW_Construction_Yard", [
        obox(-36.0, -24.0, 0.0, 7.6, 2.6, 2.7),
        obox(-48.0, -22.0, 0.0, 7.6, 2.6, 2.7),
        obox(-42.0, -35.0, 0.0, 7.6, 2.6, 2.7),
        obox(-58.0, -28.0, 0.0, 2.8, 7.6, 2.7),
        obox(-56.0, -40.0, 0.0, 7.6, 2.6, 2.7),
        obox(-32.0, -42.0, 0.0, 4.2, 2.0, 1.4),
    ], M["container_a"], coll="02_Cover_Props", role="cover")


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
        (0.0, 2.5, 4.0),         # Highway center deck
        (-25.0, 3.0, 4.0),       # Highway W deck lane
        (25.0, -3.0, 4.0),       # Highway E deck lane
        (6.0, 0.0, 0.0),         # Underpass road level
        (-6.0, 0.0, 0.0),        # Underpass road W
        (-36.5, 22.0, 3.6),      # Overlook 2nd floor
        (-36.5, 22.0, 0.0),      # Overlook ground floor
        (33.0, -26.8, 0.0),      # Inside Gas Store
        (0.0, -24.5, PIT_Z),     # Sunken Construction Pit
        (45.0, 28.0, 0.0),       # NE Railyard
        (-45.0, -28.0, 0.0),     # SW Staging Yard
    ], headroom_req=1.9)
    v.validate_uvs()
    return v.finish()


def main():
    opts = parse_args()
    clear_scene()
    ctx = BuildContext(MAP_ID, HALF_X, HALF_Y)
    M = build_materials()
    build_ground_and_pit(ctx, M)
    build_highway_overpass(ctx, M)
    build_north_plaza_and_overlook(ctx, M)
    build_south_gas_and_yards(ctx, M)
    build_spawns(ctx)
    unwrap_all(ctx)
    ok = True if opts["skip_validate"] else validate(ctx)
    if opts["glb"]:
        export_glb(ctx, opts["glb"])
    if not ok:
        sys.exit(2)


if __name__ == "__main__":
    main()

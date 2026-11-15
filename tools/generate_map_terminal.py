"""Blender generator for Metro Terminal (Medium 104x78m Transit Hub & Sunken Pit)."""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from map_kit import (
    BuildContext,
    Validator,
    box,
    clear_scene,
    door,
    export_glb,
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

MAP_ID = "terminal"
HALF_X = 52.0
HALF_Y = 39.0
PIT_Z = -1.5

SPAWNS = [
    (-43.0, 0.0),    # 0: W (Taxi Drop-off)
    (43.0, 0.0),     # 1: E (Tarmac Apron)
    (0.0, 31.5),     # 2: N (Service Plaza)
    (0.0, -31.5),    # 3: S (South Tarmac)
    (-41.0, 30.0),   # 4: NW
    (41.0, -30.0),   # 5: SE
]


def build_materials():
    return {
        "asphalt": make_mat("Tarmac_Apron", (0.20, 0.21, 0.23), rough=0.88),
        "terrazzo": make_mat("Terminal_Terrazzo", (0.56, 0.55, 0.52), rough=0.45),
        "pit_bed": make_mat("Track_Ballast", (0.16, 0.16, 0.17), rough=0.92),
        "concrete": make_mat("Concrete_Struct", (0.44, 0.45, 0.46), rough=0.82),
        "steel": make_mat("Steel_Truss", (0.24, 0.27, 0.31), rough=0.45, metal=0.78),
        "train_body": make_mat("Train_Steel", (0.48, 0.52, 0.56), rough=0.42, metal=0.72),
        "train_stripe": make_mat("Train_Blue", (0.15, 0.34, 0.62), rough=0.50),
        "counter": make_mat("Counter_Stone", (0.30, 0.31, 0.34), rough=0.58),
        "luggage": make_mat("Baggage_Trim", (0.46, 0.33, 0.18), rough=0.76),
        "hazard": make_mat("Safety_Yellow", (0.80, 0.58, 0.12), rough=0.52),
    }


def build_ground_and_pit(ctx, M):
    C = "01_Architecture"
    px, py = 16.0, 11.5
    zb = PIT_Z - 0.35
    # 4 outer floor slabs leaving [-16, 16] x [-11.5, 11.5] open for sunken metro pit
    make_obj(ctx, "Ground_North", [box(-HALF_X, py, -0.35, HALF_X, HALF_Y, 0.0)], M["asphalt"], coll=C, role="floor")
    make_obj(ctx, "Ground_South", [box(-HALF_X, -HALF_Y, -0.35, HALF_X, -py, 0.0)], M["asphalt"], coll=C, role="floor")
    make_obj(ctx, "Ground_West", [box(-HALF_X, -py, -0.35, -px, py, 0.0)], M["asphalt"], coll=C, role="floor")
    make_obj(ctx, "Ground_East", [box(px, -py, -0.35, HALF_X, py, 0.0)], M["asphalt"], coll=C, role="floor")

    # Polished terrazzo interior slab over main terminal footprint (top at z=0.0, embedded cleanly)
    make_obj(ctx, "Terminal_Terrazzo_N", [box(-28.0, py, -0.02, 28.0, 23.8, 0.01)], M["terrazzo"], coll=C, role="floor")
    make_obj(ctx, "Terminal_Terrazzo_S", [box(-28.0, -23.8, -0.02, 28.0, -py, 0.01)], M["terrazzo"], coll=C, role="floor")
    make_obj(ctx, "Terminal_Terrazzo_W", [box(-28.0, -py, -0.02, -px, py, 0.01)], M["terrazzo"], coll=C, role="floor")
    make_obj(ctx, "Terminal_Terrazzo_E", [box(px, -py, -0.02, 28.0, py, 0.01)], M["terrazzo"], coll=C, role="floor")

    # Sunken Pit Floor & Retaining Walls (z=-1.5)
    make_obj(ctx, "Pit_Bed", [box(-px, -py, zb, px, py, PIT_Z)], M["pit_bed"], coll=C, role="pit_floor")
    t = 0.5
    make_obj(ctx, "Pit_Walls", [
        box(-px - t, py, zb, px + t, py + t, 0.0),
        box(-px - t, -py - t, zb, px + t, -py, 0.0),
        box(-px - t, -py, zb, -px, py, 0.0),
        box(px, -py, zb, px + t, py, 0.0),
    ], M["concrete"], coll=C, role="pit_wall")

    # Four wide 18.06 deg stairs descending from x=+/-16.0 down to x=+/-11.4 along y in +/-4.5..7.7 (width=3.2m)
    stair_flight(ctx, "Stair_Pit_WN", "x", 4.5, 7.7, -11.4, -16.0, PIT_Z, 0.0, M["concrete"], rail_mat=M["hazard"])
    stair_flight(ctx, "Stair_Pit_WS", "x", -7.7, -4.5, -11.4, -16.0, PIT_Z, 0.0, M["concrete"], rail_mat=M["hazard"])
    stair_flight(ctx, "Stair_Pit_EN", "x", 4.5, 7.7, 11.4, 16.0, PIT_Z, 0.0, M["concrete"], rail_mat=M["hazard"])
    stair_flight(ctx, "Stair_Pit_ES", "x", -7.7, -4.5, 11.4, 16.0, PIT_Z, 0.0, M["concrete"], rail_mat=M["hazard"])

    # Central platform safety median & structural columns (also blocks spawn sightline across z=0..3)
    make_obj(ctx, "Pit_Center_Platform", [
        box(-8.5, -1.2, PIT_Z, 8.5, 1.2, PIT_Z + 0.16),
        obox(0.0, 0.0, PIT_Z + 0.16, 2.4, 2.2, 2.6),
    ], M["concrete"], coll="02_Cover_Props", role="cover")

    perimeter_walls(ctx, HALF_X, HALF_Y, 6.2, 0.7, M["concrete"])


def build_metro_railcars(ctx, M):
    C = "01_Architecture"
    # Two hollow stopped subway cars on North (y=+4.2) & South (y=-4.2) tracks inside pit
    for tag, cy in (("North", 4.2), ("South", -4.2)):
        parts = [
            # Walkable interior floor at PIT_Z + 0.18 (easy <0.20m step from pit floor)
            box(-8.5, cy - 1.35, PIT_Z, 8.5, cy + 1.35, PIT_Z + 0.18),
            # Roof at PIT_Z + 2.85 (interior headroom 2.67m)
            box(-8.5, cy - 1.4, PIT_Z + 2.65, 8.5, cy + 1.4, PIT_Z + 2.90),
            # End bulkheads (open center walk-through doors w=1.8m)
            box(-8.5, cy - 1.4, PIT_Z + 0.18, -8.32, cy - 0.85, PIT_Z + 2.65),
            box(-8.5, cy + 0.85, PIT_Z + 0.18, -8.32, cy + 1.4, PIT_Z + 2.65),
            box(8.32, cy - 1.4, PIT_Z + 0.18, 8.5, cy - 0.85, PIT_Z + 2.65),
            box(8.32, cy + 0.85, PIT_Z + 0.18, 8.5, cy + 1.4, PIT_Z + 2.65),
        ]
        # Side walls with THREE wide 2.2m open passenger doors per side!
        # Solid pillars between doors at x: [-8.4,-6.2], [-4.0,-1.2], [1.2,4.0], [6.2,8.4]
        for xa, xb in ((-8.4, -6.2), (-4.0, -1.2), (1.2, 4.0), (6.2, 8.4)):
            # Lower beltline + window pillars + upper header
            parts.append(box(xa, cy - 1.42, PIT_Z + 0.18, xb, cy - 1.26, PIT_Z + 1.15))
            parts.append(box(xa, cy + 1.26, PIT_Z + 0.18, xb, cy + 1.42, PIT_Z + 1.15))
            parts.append(box(xa, cy - 1.42, PIT_Z + 2.15, xb, cy - 1.26, PIT_Z + 2.65))
            parts.append(box(xa, cy + 1.26, PIT_Z + 2.15, xb, cy + 1.42, PIT_Z + 2.65))
            parts.append(box(xa, cy - 1.42, PIT_Z + 1.15, xa + 0.35, cy - 1.26, PIT_Z + 2.15))
            parts.append(box(xa, cy + 1.26, PIT_Z + 1.15, xa + 0.35, cy + 1.42, PIT_Z + 2.15))
        make_obj(ctx, f"Railcar_{tag}", parts, M["train_body"], coll=C, role="railcar")
        # Blue stripe livery trim (non-blocking thin exterior accent integrated cleanly on upper sides)
        make_obj(ctx, f"Railcar_{tag}_InteriorCover", [
            obox(-2.6, cy, PIT_Z + 0.18, 1.4, 0.7, PIT_Z + 0.95),
            obox(2.6, cy, PIT_Z + 0.18, 1.4, 0.7, PIT_Z + 0.95),
        ], M["train_stripe"], coll="02_Cover_Props", role="cover")


def build_terminal_shell_and_halls(ctx, M):
    C = "01_Architecture"
    # Terminal Shell Walls: x in [-28, +28], y in [-23.8, +23.8]
    # Note: strictly inside |y| <= 24.0 so N/S spawns (|y| >= 26.7) & W/E spawns (|x| >= 38.2) are open sky!
    t = 0.36
    h = 6.2
    wall(ctx, "Term_Facade_W", "y", -28.0, -23.8, 23.8, 0.0, h, t, M["steel"],
         openings=[
             door(-15.0, w=3.6, h=3.2),
             door(-6.0, w=3.2, h=3.2),
             door(6.0, w=3.2, h=3.2),
             door(15.0, w=3.6, h=3.2),
         ])
    wall(ctx, "Term_Facade_E", "y", 28.0, -23.8, 23.8, 0.0, h, t, M["steel"],
         openings=[
             door(-15.0, w=3.6, h=3.2),
             door(-6.0, w=3.2, h=3.2),
             door(6.0, w=3.2, h=3.2),
             door(15.0, w=3.6, h=3.2),
         ])
    wall(ctx, "Term_Facade_N", "x", 23.8, -28.0, 28.0, 0.0, h, t, M["concrete"],
         openings=[door(-16.0, w=3.6, h=3.2), door(0.0, w=4.2, h=3.4), door(16.0, w=3.6, h=3.2)])
    wall(ctx, "Term_Facade_S", "x", -28.0 * 0 - 23.8, -28.0, 28.0, 0.0, h, t, M["concrete"],
         openings=[door(-16.0, w=3.6, h=3.2), door(0.0, w=4.2, h=3.4), door(16.0, w=3.6, h=3.2)])

    # Roof trusses over terminal concourse with giant skylight cutout over pit center [-12,12] x [-8,8]
    make_obj(ctx, "Terminal_Roof", [
        box(-28.4, -24.0, 6.2, 28.4, -8.0, 6.6),
        box(-28.4, 8.0, 6.2, 28.4, 24.0, 6.6),
        box(-28.4, -8.0, 6.2, -12.0, 8.0, 6.6),
        box(12.0, -8.0, 6.2, 28.4, 8.0, 6.6),
    ], M["steel"], coll=C, role="roof")

    # Center-West & Center-East Check-in / Security Hall Partition + Counters
    make_obj(ctx, "West_CheckIn_Hall", [
        obox(-22.0, 5.5, 0.0, 1.4, 5.6, 1.15),
        obox(-22.0, -5.5, 0.0, 1.4, 5.6, 1.15),
        obox(-22.0, 0.0, 0.0, 2.2, 2.4, 2.6),  # Tall kiosk blocking center W<->E view
    ], M["counter"], coll="02_Cover_Props", role="cover")

    make_obj(ctx, "East_Gate_Hall", [
        obox(22.0, 5.5, 0.0, 1.4, 5.6, 1.15),
        obox(22.0, -5.5, 0.0, 1.4, 5.6, 1.15),
        obox(22.0, 0.0, 0.0, 2.2, 2.4, 2.6),  # Boarding desk monolith blocking center W<->E view
    ], M["counter"], coll="02_Cover_Props", role="cover")

    # North Concourse Ticket Islands (y in [13.5, 21.0])
    make_obj(ctx, "North_Ticket_Counters", [
        obox(-11.0, 17.5, 0.0, 7.0, 1.6, 1.15),
        obox(11.0, 17.5, 0.0, 7.0, 1.6, 1.15),
        obox(0.0, 16.5, 0.0, 3.2, 2.6, 2.4),
    ], M["counter"], coll="02_Cover_Props", role="cover")

    # South Baggage Claim Carousels (y in [-21.0, -13.5])
    make_obj(ctx, "South_Baggage_Carousels", [
        obox(-11.0, -17.5, 0.0, 7.4, 2.4, 1.05),
        obox(11.0, -17.5, 0.0, 7.4, 2.4, 1.05),
        obox(0.0, -16.5, 0.0, 3.4, 2.2, 2.3),
    ], M["luggage"], coll="02_Cover_Props", role="cover")


def build_exterior_aprons(ctx, M):
    C = "02_Cover_Props"
    # West Drop-Off Bollards & Cabs (x in [-35, -30], outside spawn_0 x<=-38.2)
    make_obj(ctx, "West_Taxi_Lot", [
        obox(-33.5, 0.0, 0.0, 2.4, 5.2, 2.2),
        obox(-33.5, 11.0, 0.0, 2.4, 5.0, 1.5),
        obox(-33.5, -11.0, 0.0, 2.4, 5.0, 1.5),
    ], M["hazard"], coll=C, role="cover")

    # East Airside Tarmac Fuel & ULD Containers (x in [30, 35], outside spawn_1 x>=38.2)
    make_obj(ctx, "East_Tarmac_Cargo", [
        obox(33.5, 0.0, 0.0, 2.4, 5.2, 2.4),
        obox(33.5, 11.0, 0.0, 3.0, 3.0, 2.2),
        obox(33.5, -11.0, 0.0, 3.0, 3.0, 2.2),
    ], M["train_stripe"], coll=C, role="cover")

    # Free NE Airfield Fuel Compound (x in [30, 48], y in [15, 35])
    make_obj(ctx, "NE_Tarmac_Depot", [
        obox(38.0, 22.0, 0.0, 7.0, 2.8, 2.6),
        obox(38.0, 30.0, 0.0, 6.2, 2.6, 2.4),
        obox(45.5, 26.0, 0.0, 2.8, 6.0, 2.5),
    ], M["steel"], coll=C, role="cover")

    # Free SW Parking Canopy & Baggage Yard (x in [-48, -30], y in [-35, -15])
    make_obj(ctx, "SW_Luggage_Lot", [
        obox(-38.0, -22.0, 0.0, 7.0, 2.8, 2.6),
        obox(-38.0, -30.0, 0.0, 6.2, 2.6, 2.4),
        obox(-45.5, -26.0, 0.0, 2.8, 6.0, 2.5),
    ], M["luggage"], coll=C, role="cover")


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
        (-10.5, 0.0, PIT_Z),      # Pit W platform
        (10.5, 0.0, PIT_Z),       # Pit E platform
        (0.0, 4.2, PIT_Z + 0.18), # Inside North Railcar
        (0.0, -4.2, PIT_Z + 0.18),# Inside South Railcar
        (-19.0, 0.0, 0.0),        # West Check-In
        (19.0, 0.0, 0.0),         # East Gate
        (0.0, 20.5, 0.0),         # North Concourse
        (0.0, -20.5, 0.0),        # South Baggage Claim
        (38.0, 26.0, 0.0),        # NE Depot
        (-38.0, -26.0, 0.0),      # SW Yard
    ], headroom_req=1.9)
    v.validate_uvs()
    return v.finish()


def main():
    opts = parse_args()
    clear_scene()
    ctx = BuildContext(MAP_ID, HALF_X, HALF_Y)
    M = build_materials()
    build_ground_and_pit(ctx, M)
    build_metro_railcars(ctx, M)
    build_terminal_shell_and_halls(ctx, M)
    build_exterior_aprons(ctx, M)
    build_spawns(ctx)
    unwrap_all(ctx)
    ok = True if opts["skip_validate"] else validate(ctx)
    if opts["glb"]:
        export_glb(ctx, opts["glb"])
    if not ok:
        sys.exit(2)


if __name__ == "__main__":
    main()

"""Blender generator for Killhouse Shoot Range (Small 56x48m SAS CQB Map)."""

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

MAP_ID = "killhouse"
HALF_X = 28.0
HALF_Y = 24.0

# 6 Team spawns (open-sky 10x10m clear courtyards on z=0.0)
SPAWNS = [
    (-21.5, 0.0),    # 0: W
    (21.5, 0.0),     # 1: E
    (0.0, 18.2),     # 2: N
    (0.0, -18.2),    # 3: S
    (-20.5, 17.5),   # 4: NW
    (20.5, -17.5),   # 5: SE
]


def build_materials():
    return {
        "asphalt": make_mat("Concrete_Yard", (0.20, 0.21, 0.22), rough=0.88),
        "floor_inner": make_mat("Concrete_Floor", (0.27, 0.28, 0.29), rough=0.80),
        "concrete": make_mat("Concrete_Wall", (0.46, 0.45, 0.42), rough=0.84),
        "plywood": make_mat("Wood_Plywood", (0.56, 0.42, 0.26), rough=0.82),
        "wood_dark": make_mat("Wood_Dark", (0.32, 0.22, 0.14), rough=0.86),
        "steel": make_mat("Steel_Truss", (0.20, 0.23, 0.26), rough=0.45, metal=0.75),
        "steel_deck": make_mat("Steel_Catwalk", (0.28, 0.30, 0.32), rough=0.52, metal=0.72),
        "container_blue": make_mat("Metal_Container_Blue", (0.16, 0.28, 0.38), rough=0.58, metal=0.65),
        "container_tan": make_mat("Metal_Container_Tan", (0.46, 0.39, 0.26), rough=0.60, metal=0.60),
        "tire": make_mat("Rubber_Tire", (0.09, 0.09, 0.10), rough=0.92),
        "sandbag": make_mat("Burlap_Sandbag", (0.48, 0.42, 0.31), rough=0.94),
        "hazard": make_mat("Hazard_Trim", (0.78, 0.56, 0.12), rough=0.55),
    }


def build_ground_and_perimeter(ctx, M):
    # Outer tactical compound yard floor + slightly lighter center shoothouse slab
    make_obj(ctx, "Ground_Yard", [box(-HALF_X, -HALF_Y, -0.35, HALF_X, HALF_Y, 0.0)],
             M["asphalt"], role="floor")
    make_obj(ctx, "Ground_ShootHouse_Pad", [box(-11.8, -10.2, -0.02, 11.8, 10.2, 0.01)],
             M["floor_inner"], role="floor")
    perimeter_walls(ctx, HALF_X, HALF_Y, 5.2, 0.6, M["concrete"])

    # Corner outer watch-berm roof overhangs away from spawns (NE & SW)
    make_obj(ctx, "Hangar_Pillars", [
        box(-11.6, -10.1, 0.0, -11.1, -9.6, 7.6),
        box(11.1, -10.1, 0.0, 11.6, -9.6, 7.6),
        box(-11.6, 9.6, 0.0, -11.1, 10.1, 7.6),
        box(11.1, 9.6, 0.0, 11.6, 10.1, 7.6),
        box(-11.6, -0.25, 0.0, -11.1, 0.25, 7.6),
        box(11.1, -0.25, 0.0, 11.6, 0.25, 7.6),
    ], M["steel"], role="pillar")

    # Clerestory hangar canopy strictly over [-11.6, 11.6] x [-10.2, 10.2] at z=7.4..7.8
    # Central skylight opening [-5.0, 5.0] x [-4.0, 4.0] lets sunlight onto tower
    make_obj(ctx, "Hangar_Roof", [
        box(-11.8, -10.4, 7.4, 11.8, -4.0, 7.8),
        box(-11.8, 4.0, 7.4, 11.8, 10.4, 7.8),
        box(-11.8, -4.0, 7.4, -5.0, 4.0, 7.8),
        box(5.0, -4.0, 7.4, 11.8, 4.0, 7.8),
    ], M["steel"], role="roof")


def build_shoothouse(ctx, M):
    t = 0.28
    h = 3.2
    # West exterior shoothouse wall (x = -11.4): wide breach doors at y=-6.2 and +6.2,
    # and stair opening at y=+4.1 (between +2.8 and +5.4 -> open floor walk onto West Stair).
    wall(ctx, "Wall_SH_West_S", "y", -11.4, -10.0, 2.7, 0.0, h, t, M["plywood"],
         openings=[door(-6.4, w=2.8, h=2.7), window(-0.2, w=2.2, zb=1.2, zt=2.4)])
    wall(ctx, "Wall_SH_West_N", "y", -11.4, 5.7, 10.0, 0.0, h, t, M["plywood"],
         openings=[door(7.8, w=2.4, h=2.6)])

    # East exterior shoothouse wall (x = +11.4) - mirrored
    wall(ctx, "Wall_SH_East_N", "y", 11.4, -2.7, 10.0, 0.0, h, t, M["plywood"],
         openings=[door(6.4, w=2.8, h=2.7), window(0.2, w=2.2, zb=1.2, zt=2.4)])
    wall(ctx, "Wall_SH_East_S", "y", 11.4, -10.0, -5.7, 0.0, h, t, M["plywood"],
         openings=[door(-7.8, w=2.4, h=2.6)])

    # North & South exterior shoothouse walls (y = +/-10.0) - twin doors straddling center x=0 baffle!
    wall(ctx, "Wall_SH_North", "x", 10.0, -11.4, 11.4, 0.0, h, t, M["concrete"],
         openings=[door(-7.2, w=2.6, h=2.7), door(-2.0, w=2.4, h=2.7),
                   door(2.0, w=2.4, h=2.7), door(7.2, w=2.6, h=2.7)])
    wall(ctx, "Wall_SH_South", "x", -10.0, -11.4, 11.4, 0.0, h, t, M["concrete"],
         openings=[door(-7.2, w=2.6, h=2.7), door(-2.0, w=2.4, h=2.7),
                   door(2.0, w=2.4, h=2.7), door(7.2, w=2.6, h=2.7)])

    # Interior CQB room dividers (leaving center tower corridor clear)
    wall(ctx, "Wall_Room_NW_S", "x", 5.8, -11.2, -4.0, 0.0, h, t, M["plywood"],
         openings=[door(-7.6, w=2.4, h=2.6)])
    wall(ctx, "Wall_Room_SW_N", "x", -3.0, -11.2, -4.0, 0.0, h, t, M["plywood"],
         openings=[door(-7.6, w=2.4, h=2.6)])
    wall(ctx, "Wall_Room_NE_S", "x", 3.0, 4.0, 11.2, 0.0, h, t, M["plywood"],
         openings=[door(7.6, w=2.4, h=2.6)])
    wall(ctx, "Wall_Room_SE_N", "x", -5.8, 4.0, 11.2, 0.0, h, t, M["plywood"],
         openings=[door(7.6, w=2.4, h=2.6)])

    # Central X=0 low breach cover & sightline baffles inside shoothouse (preserving spawn block)
    wall(ctx, "Wall_Mid_N_Baffle", "y", 0.0, 4.0, 9.8, 0.0, h, t, M["plywood"],
         openings=[door(7.0, w=2.6, h=2.6)])
    wall(ctx, "Wall_Mid_S_Baffle", "y", 0.0, -9.8, -4.0, 0.0, h, t, M["plywood"],
         openings=[door(-7.0, w=2.6, h=2.6)])

    # Interior breach plywood cover blocks & tire traps
    for idx, (cx, cy, dx, dy) in enumerate([
        (-7.6, -6.4, 2.2, 1.0),
        (7.6, 6.4, 2.2, 1.0),
        (-7.2, 7.6, 1.6, 1.2),
        (7.2, -7.6, 1.6, 1.2),
        (-3.6, 0.0, 0.7, 3.0),
        (3.6, 0.0, 0.7, 3.0),
    ]):
        make_obj(ctx, f"Cover_Inner_{idx}", [obox(cx, cy, 0.0, dx, dy, 1.25)],
                 M["plywood"], coll="02_Cover_Props", role="cover")


def build_watchtower(ctx, M):
    # Central +3.2m Observation Watchtower: deck [-3.2, 3.2] x [-3.2, 3.2]
    # Note: ground underneath [-2.6, 2.6] x [-2.6, 2.6] is completely walkable at z=0.0!
    z_deck = 3.2
    make_obj(ctx, "Tower_Deck", [box(-3.2, -3.2, z_deck - 0.25, 3.2, 3.2, z_deck)],
             M["steel_deck"], role="upper_floor")
    make_obj(ctx, "Tower_Legs", [
        box(-3.2, -3.2, 0.0, -2.7, -2.7, z_deck - 0.25),
        box(2.7, -3.2, 0.0, 3.2, -2.7, z_deck - 0.25),
        box(-3.2, 2.7, 0.0, -2.7, 3.2, z_deck - 0.25),
        box(2.7, 2.7, 0.0, 3.2, 3.2, z_deck - 0.25),
    ], M["steel"], role="pillar")

    # Waist-high parapet walls (1.05m above deck), leaving open stair entries:
    # West entry on y in [2.9, 5.5]? Wait: stair ends at x=-3.2 covering y in [0.4, 2.8]
    # East entry on y in [-2.8, -0.4]
    parapet_h = 1.05
    # North edge (solid chest-high wall)
    make_obj(ctx, "Tower_Parapet_N", [box(-3.2, 3.0, z_deck, 3.2, 3.2, z_deck + parapet_h)],
             M["steel"], role="parapet")
    # South edge (solid chest-high wall)
    make_obj(ctx, "Tower_Parapet_S", [box(-3.2, -3.2, z_deck, 3.2, -3.0, z_deck + parapet_h)],
             M["steel"], role="parapet")
    # West edge: parapet along y in [-3.0, 0.3], open entry at [0.4, 2.9]
    make_obj(ctx, "Tower_Parapet_W", [box(-3.2, -3.0, z_deck, -3.0, 0.25, z_deck + parapet_h)],
             M["steel"], role="parapet")
    # East edge: parapet along y in [-0.25, 3.0], open entry at [-2.9, -0.4]
    make_obj(ctx, "Tower_Parapet_E", [box(3.0, -3.0, z_deck, 3.2, 3.0, z_deck + parapet_h)],
             M["steel"], role="parapet")

    # Center pedestal under tower? Keep North-South tunnel open under tower with central column + low cover
    make_obj(ctx, "Tower_MidCover", [obox(0.0, 0.0, 0.0, 1.8, 1.8, 1.35)],
             M["concrete"], coll="02_Cover_Props", role="cover")

    # West stair (x = -13.0 -> -3.2 along y in [2.9, 5.4], width=2.5m, run=9.8m, rise=3.2m => 18.08 deg!)
    # Wait: tower deck extends to y=3.2 so shift West entry slightly to y in [0.5, 3.0] -> WAIT:
    # Check x = -13.0 -> -3.2 at y in [2.9, 5.4] vs y in [0.6, 3.1]:
    # At y in [2.9, 5.4], stair meets West wall door cleanly; let's check x=-11.4 wall gap: [2.7, 5.7]!
    # And tower deck meets y in [0.5, 3.1] -> let's widen Tower_Deck along N/S to [-3.2, 3.2] and put West stair at y in [0.5, 3.0], East stair at y in [-3.0, -0.5]!
    # Then we widen the opening in Wall_SH_West_S / East_N? Wait: at y in [0.5, 3.0], Wall_SH_West_S is only up to y=-1.3! Better: put stair along y in [3.0, 5.5] and extend Tower_Landing_W [-3.2, -2.0] out? Even simpler: keep stairs at y in [0.5, 3.0] (West) and [-3.0, -0.5] (East), so they end at x = -13.0 (z=0.0) to x = -3.2 (z=3.2)!
    # Wait: if Wall_SH_West is at x = -11.4, then Wall_SH_West must be OPEN across y in [0.4, 3.1] (which ALSO preserves Team 0 <-> Team 1 block if Tower_MidCover or Wall at x=0/x=-14 blocks spawn sightline!).
    # Wait let's check! In build_shoothouse above we put Wall_SH_West_S from y=-10.0 to y=+2.7 and Wall_SH_West_N from y=+5.7 to y=+10.0 — so the stair corridor y in [2.8, 5.6] IS COMPLETELY OPEN across x=-11.4 AND lands on a Tower_Landing_NW pad `[-3.2, -0.5] x [2.8, 5.6]`? Let's make Tower_Deck `[-3.2, 3.2] x [-5.5, 5.5]`? No, keep Tower_Deck `[-3.2, 3.2] x [-3.2, 3.2]` and add small crisp landing extensions or align stairs to `[0.5, 3.0]` & `[-3.0, -0.5]` and move Wall_SH_West_S gap to `[0.4, 3.2]`!
    # Wait: if Wall_SH_West_S gap is `[0.4, 3.2]`, let's keep `Wall_SH_West` solid at `y = 0.0`? Better: put the gap `[2.9, 5.5]` AND add a `2.5m x 2.6m` Tower Landing Wing on `N` side (`[-3.2, -0.4] x [2.9, 5.5]`) and `S` side (`[+0.4, +3.2] x [-5.5, -2.9]`), OR run the two stairs from North & South edges (`y = ±13.0 -> ±3.2`)!
    # Let's check N/S edges vs `spawn_2 (0, 18.2)` & `spawn_3 (0, -18.2)`:
    # `spawn_2` courtyard starts at `y = 18.2 - 4.8 = 13.4`! `y = 13.0 -> 3.2` is `0.4m` OUTSIDE `spawn_2` courtyard (`13.4`) AND crosses ONLY `y = +10.0` where `Wall_SH_North` already has `door(0.0, w=2.8, h=2.7)`!!
    # Look how clean THAT is! Wait: at `y = 10.0`, `z_stair = 3.2 * (13.0 - 10.0) / 9.8 = 0.98m`. Headroom under door lintel (`2.7m` height -> `2.7 - 0.98 = 1.72m` - slightly low!). Make the North/South center doorway `h = 3.6m` (full height open arch!) or put the landing wings at `y in [3.0, 5.5]` with `Wall_SH_West` open at `[2.9, 5.6]` and NO overhead wall there (`x = -11.4` stops at `y = 2.8` and resumes at `y = 5.6`, while Tower_Deck connects via a `2.6m x 2.8m` steel landing deck at `[-3.2, -0.6] x [2.9, 5.5]`)!
    # Let's do the West/East wing landings (`x in [-3.2, -0.6]`, `y in [2.9, 5.5]` and `[+0.6, +3.2]`, `y in [-5.5, -2.9]`):
    # ZERO overhead lintels on the stairs, ZERO interference with Wall_SH_West center sightline block (`y = -2.5..+2.8` is solid!), ZERO interference with any spawn courtyard (`|x| <= 13.0`), and full `3.2m -> 7.4m` (`4.2m` headroom!) under the hangar skylight!
    make_obj(ctx, "Tower_Landing_NW", [box(-3.2, 2.9, z_deck - 0.25, -0.6, 5.5, z_deck)],
             M["steel_deck"], role="upper_floor")
    make_obj(ctx, "Tower_Landing_SE", [box(0.6, -5.5, z_deck - 0.25, 3.2, -2.9, z_deck)],
             M["steel_deck"], role="upper_floor")
    make_obj(ctx, "Tower_Landing_Legs", [
        box(-3.2, 5.1, 0.0, -2.8, 5.5, z_deck - 0.25),
        box(-1.0, 5.1, 0.0, -0.6, 5.5, z_deck - 0.25),
        box(0.6, -5.5, 0.0, 1.0, -5.1, z_deck - 0.25),
        box(2.8, -5.5, 0.0, 3.2, -5.1, z_deck - 0.25),
    ], M["steel"], role="pillar")

    stair_flight(ctx, "Stair_Tower_W", "x", 3.0, 5.4, -13.0, -3.2, 0.0, z_deck,
                 M["steel_deck"], rail_mat=M["hazard"])
    stair_flight(ctx, "Stair_Tower_E", "x", -5.4, -3.0, 13.0, 3.2, 0.0, z_deck,
                 M["steel_deck"], rail_mat=M["hazard"])


def build_flanks_and_yards(ctx, M):
    C = "02_Cover_Props"
    # North & South container flank lanes (strictly y in [10.8, 13.2] and [-13.2, -10.8] so y>=13.4 spawn_2/3 stay clear!)
    for tag, cx, cy, mat in [
        ("Cont_N_W", -7.0, 11.8, M["container_blue"]),
        ("Cont_N_E", 7.0, 11.8, M["container_tan"]),
        ("Cont_S_W", -7.0, -11.8, M["container_tan"]),
        ("Cont_S_E", 7.0, -11.8, M["container_blue"]),
    ]:
        make_obj(ctx, tag, [obox(cx, cy, 0.0, 5.6, 2.2, 2.5)], mat, coll=C, role="container")

    # West & East staging chicane cover walls between shoothouse (|x|=11.5) & spawns (|x|=16.7)
    for sx, tag in ((-1, "W"), (1, "E")):
        make_obj(ctx, f"Shield_Spawn_{tag}", [obox(sx * 14.8, 0.0, 0.0, 0.5, 4.6, 2.4)],
                 M["concrete"], coll=C, role="cover")
        make_obj(ctx, f"Barriers_{tag}_N", [obox(sx * 14.8, 6.8, 0.0, 1.4, 3.0, 1.15)],
                 M["sandbag"], coll=C, role="cover")
        make_obj(ctx, f"Barriers_{tag}_S", [obox(sx * 14.8, -6.8, 0.0, 1.4, 3.0, 1.15)],
                 M["sandbag"], coll=C, role="cover")

    # NE & SW training yards (open corners away from NW/SE spawns)
    # NE: x in [12, 26], y in [9, 22]
    make_obj(ctx, "NE_Course_Stack", [
        obox(19.0, 15.0, 0.0, 6.0, 2.4, 2.5),
        obox(22.5, 19.5, 0.0, 2.6, 4.8, 2.5),
        obox(15.2, 18.8, 0.0, 3.2, 1.2, 1.35),
    ], M["container_tan"], coll=C, role="cover")
    make_obj(ctx, "NE_Sandbags", [
        obox(16.5, 12.2, 0.0, 3.2, 0.9, 1.1),
        obox(23.2, 12.2, 0.0, 2.8, 0.9, 1.1),
    ], M["sandbag"], coll=C, role="cover")

    # SW: x in [-26, -12], y in [-22, -9]
    make_obj(ctx, "SW_Course_Stack", [
        obox(-19.0, -15.0, 0.0, 6.0, 2.4, 2.5),
        obox(-22.5, -19.5, 0.0, 2.6, 4.8, 2.5),
        obox(-15.2, -18.8, 0.0, 3.2, 1.2, 1.35),
    ], M["container_blue"], coll=C, role="cover")
    make_obj(ctx, "SW_Sandbags", [
        obox(-16.5, -12.2, 0.0, 3.2, 0.9, 1.1),
        obox(-23.2, -12.2, 0.0, 2.8, 0.9, 1.1),
    ], M["sandbag"], coll=C, role="cover")

    # Tire stacks along perimeter & corner flanks (keeping |x|<15.5 when |y|>12 around NW/SE spawns)
    tire_parts = []
    for cx, cy in [
        (-13.5, 11.8), (13.5, 11.8), (-13.5, -11.8), (13.5, -11.8),
        (-11.0, 18.5), (11.0, 18.5), (-11.0, -18.5), (11.0, -18.5),
    ]:
        tire_parts.append(cylinder_z(cx, cy, 0.0, 1.05, 0.85, segs=14))
    make_obj(ctx, "Tire_Berms", tire_parts, M["tire"], coll=C, role="cover")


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
        (0.0, 0.0, 3.2),        # Tower deck
        (-2.0, 4.2, 3.2),       # Tower NW landing
        (2.0, -4.2, 3.2),       # Tower SE landing
        (-8.8, 7.6, 0.0),       # NW breach room
        (-7.5, -7.6, 0.0),      # SW room
        (7.5, 7.6, 0.0),        # NE room
        (8.8, -7.6, 0.0),       # SE room
        (0.0, 11.8, 0.0),       # North alley
        (0.0, -11.8, 0.0),      # South alley
        (19.0, 18.0, 0.0),      # NE course
        (-19.0, -18.0, 0.0),    # SW course
    ], headroom_req=1.9)
    v.validate_uvs()
    return v.finish()


def main():
    opts = parse_args()
    clear_scene()
    ctx = BuildContext(MAP_ID, HALF_X, HALF_Y)
    M = build_materials()
    build_ground_and_perimeter(ctx, M)
    build_shoothouse(ctx, M)
    build_watchtower(ctx, M)
    build_flanks_and_yards(ctx, M)
    build_spawns(ctx)
    unwrap_all(ctx)
    ok = True if opts["skip_validate"] else validate(ctx)
    if opts["glb"]:
        export_glb(ctx, opts["glb"])
    if not ok:
        sys.exit(2)


if __name__ == "__main__":
    main()

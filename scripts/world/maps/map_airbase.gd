extends RefCounted
## Firestorm Airbase (Large 160x118m 32P Arched Hangars, ATC & Radar Hilltop Battlefield)

const GLB_PATH := "res://assets/models/map_airbase.glb"


func build(arena: PvpMapArena) -> void:
	arena._bounds = Rect2(Vector2(-80.0, -59.0), Vector2(160.0, 118.0))
	var xs: Array[float] = [-80.0, -26.67, 26.67, 80.0]
	var zs: Array[float] = [-59.0, -19.67, 19.67, 59.0]
	arena.setup_grid_zones(xs, zs, [
		{"id": "staging_nw", "name": "NW TARMAC LOT", "col": 0, "row": 0},
		{"id": "atc_north", "name": "ATC TOWER", "col": 1, "row": 0},
		{"id": "radar_hill_ne", "name": "RADAR COMMS HILL", "col": 2, "row": 0},
		{"id": "apron_west", "name": "WEST RUNWAY SHIELD", "col": 0, "row": 1},
		{"id": "runway_hub", "name": "AIRFIELD RUNWAY", "col": 1, "row": 1},
		{"id": "apron_east", "name": "EAST HANGAR APRON", "col": 2, "row": 1},
		{"id": "motor_sw", "name": "SW MOTOR POOL", "col": 0, "row": 2},
		{"id": "trench_south", "name": "SOUTH TRENCHES", "col": 1, "row": 2},
		{"id": "fuel_se", "name": "SE FUEL PENS", "col": 2, "row": 2},
	])
	arena._sector_zones = {
		0: "apron_west",
		1: "apron_east",
		2: "atc_north",
		3: "trench_south",
		4: "staging_nw",
		5: "fuel_se",
	}
	arena.player_spawn = Vector3(-68.0, 0.1, 0.0)
	arena._spawn_centers = {
		0: Vector2(-68.0, 0.0),
		1: Vector2(68.0, 0.0),
		2: Vector2(0.0, -47.0),
		3: Vector2(0.0, 47.0),
		4: Vector2(-65.0, -46.0),
		5: Vector2(65.0, 46.0),
	}
	arena._spawn_y = {0: 0.0, 1: 0.0, 2: 0.0, 3: 0.0, 4: 0.0, 5: 0.0}
	arena._objectives_snd = [
		{"id": "A", "label": "WEST HANGAR A", "kind": "bomb_site", "pos": Vector3(-22.0, 0.0, -4.5)},
		{"id": "B", "label": "RADAR HILL B", "kind": "bomb_site", "pos": Vector3(42.0, 2.4, -29.0)},
	]
	arena._objectives_dom = [
		{"id": "A", "label": "WEST HANGAR A", "kind": "dom_flag", "pos": Vector3(-22.0, 0.0, 4.5)},
		{"id": "B", "label": "ATC & RUNWAY B", "kind": "dom_flag", "pos": Vector3(0.0, 0.0, -10.5)},
		{"id": "C", "label": "EAST HANGAR C", "kind": "dom_flag", "pos": Vector3(22.0, 0.0, -4.5)},
	]
	arena._hotspots = [
		Vector3(0.0, 4.0, -20.5),
		Vector3(-22.0, 0.0, 0.0),
		Vector3(22.0, 0.0, 0.0),
		Vector3(42.0, 2.4, -29.0),
		Vector3(-5.0, -1.1, 21.5),
		Vector3(10.0, 0.0, 0.0),
		Vector3(-10.0, 0.0, 0.0),
		Vector3(-48.0, 0.0, 38.0),
	]
	arena.boss_points = {
		"atc_north": [Vector3(0.0, 4.1, -20.5)],
		"radar_hill_ne": [Vector3(42.0, 2.5, -29.0)],
		"trench_south": [Vector3(-5.0, -1.0, 21.5)],
	}

	# Blazing desert afternoon sky (BF3 Operation Firestorm crisp amber desert contrast)
	arena.build_map_environment(
		Color(0.24, 0.44, 0.78), Color(0.88, 0.74, 0.54),
		Color(0.32, 0.25, 0.16), Color(0.68, 0.54, 0.36),
		Color(0.96, 0.88, 0.74), 0.78,
		Color(1.00, 0.90, 0.72), 1.95, Vector3(-44.0, -32.0, 0.0), 1.05
	)
	if arena.world_env != null:
		arena.world_env.fog_enabled = true
		arena.world_env.fog_light_color = Color(0.84, 0.70, 0.52)
		arena.world_env.fog_density = 0.0018

	var mat_map := {
		"Runway_Asphalt": MaterialLib.get_world("tac_asphalt", 0.30, Color(0.48, 0.47, 0.46), 0.02, 0.86, 0.0, 0.32, true),
		"Desert_SandSoil": MaterialLib.get_world("concrete", 0.32, Color(0.88, 0.72, 0.50), 0.0, 0.94, 0.0, 0.25, true),
		"Blast_Concrete": MaterialLib.get_world("concrete", 0.40, Color(0.76, 0.73, 0.66), 0.0, 0.88, 0.0, 0.35),
		"Hangar_Steel": MaterialLib.get_world("panzer_steel", 0.42, Color(0.60, 0.64, 0.68), 0.68, 0.52, 0.0, 0.25),
		"Structural_Steel": MaterialLib.get_world("gunmetal", 0.48, Color(0.44, 0.48, 0.52), 0.75, 0.48, 0.0, 0.22),
		"Mil_Olive": arena.make_painted_metal(Color(0.34, 0.40, 0.26), 0.68, 0.30),
		"Mil_DesertTan": MaterialLib.get_world("concrete", 0.40, Color(0.82, 0.70, 0.50), 0.0, 0.88, 0.0, 0.28),
		"Fuel_Silo": MaterialLib.get_world("panzer_steel", 0.48, Color(0.88, 0.87, 0.84), 0.52, 0.50, 0.0, 0.16),
		"Runway_Stripe": arena.make_painted_metal(Color(0.94, 0.68, 0.14), 0.48, 0.35),
		"Hesco_Sandbag": MaterialLib.get_world("burlap", 0.75, Color(0.82, 0.72, 0.52), 0.0, 0.95, 0.0, 0.30),
	}
	arena.load_and_dress_glb(
		GLB_PATH, "AirbaseGeometry", mat_map,
		["Hangar_Steel", "Structural_Steel", "Fuel_Silo", "Runway_Stripe"]
	)

	arena.add_exterior_plane(Vector2(560.0, 560.0), mat_map["Desert_SandSoil"], -0.52)
	arena.add_vista_skyline(arena._bounds, 28, 611, mat_map["Mil_DesertTan"], mat_map["Hangar_Steel"])

	# Military helicopters/comms towers/hangar floodlights outside spawn courtyards
	arena.place_prop_glb("vehicle_helicopter", Vector3(-40.0, 0.0, -34.0), 32.0, Vector3(4.2, 2.8, 8.8), Vector3(0.0, 1.4, 0.0))
	arena.place_prop_glb("prop_radio_tower", Vector3(47.0, 5.8, -29.0), 0.0, Vector3(2.2, 5.5, 2.2), Vector3(0.0, 2.75, 0.0))
	arena.add_spot(Vector3(-22.0, 7.5, 0.0), Color(1.0, 0.88, 0.68), 5.0, 22.0, 68.0)
	arena.add_spot(Vector3(22.0, 7.5, 0.0), Color(1.0, 0.88, 0.68), 5.0, 22.0, 68.0)
	arena.add_omni(Vector3(0.0, 6.2, -20.5), Color(0.82, 0.94, 1.0), 2.5, 14.0)
	for bp in [Vector3(-12.5, 0.0, 7.5), Vector3(12.5, 0.0, -7.5), Vector3(-28.0, 0.0, 16.0), Vector3(28.0, 0.0, -16.0)]:
		arena.add_cover_barrel(bp)

extends RefCounted
## Siege Interchange (Large 148x108m 32P Floodlit Night Highway Overpass & Warzone)

const GLB_PATH := "res://assets/models/map_highway.glb"


func build(arena: PvpMapArena) -> void:
	arena._bounds = Rect2(Vector2(-74.0, -54.0), Vector2(148.0, 108.0))
	var xs: Array[float] = [-74.0, -24.67, 24.67, 74.0]
	var zs: Array[float] = [-54.0, -18.0, 18.0, 54.0]
	arena.setup_grid_zones(xs, zs, [
		{"id": "overlook_nw", "name": "NW OVERLOOK", "col": 0, "row": 0},
		{"id": "civic_plaza_n", "name": "NORTH CIVIC PLAZA", "col": 1, "row": 0},
		{"id": "railyard_ne", "name": "NE FREIGHT YARD", "col": 2, "row": 0},
		{"id": "checkpoint_w", "name": "WEST CHECKPOINT", "col": 0, "row": 1},
		{"id": "overpass_hub", "name": "HIGHWAY OVERPASS", "col": 1, "row": 1},
		{"id": "toll_e", "name": "EAST TOLL PLAZA", "col": 2, "row": 1},
		{"id": "staging_sw", "name": "SW CONSTRUCTION", "col": 0, "row": 2},
		{"id": "trench_pit_s", "name": "SOUTH TRENCH PIT", "col": 1, "row": 2},
		{"id": "gas_station_se", "name": "SE GAS STATION", "col": 2, "row": 2},
	])
	arena._sector_zones = {
		0: "checkpoint_w",
		1: "toll_e",
		2: "civic_plaza_n",
		3: "trench_pit_s",
		4: "overlook_nw",
		5: "gas_station_se",
	}
	arena.player_spawn = Vector3(-63.0, 0.1, 0.0)
	arena._spawn_centers = {
		0: Vector2(-63.0, 0.0),
		1: Vector2(63.0, 0.0),
		2: Vector2(0.0, -42.5),
		3: Vector2(0.0, 42.5),
		4: Vector2(-59.0, -41.5),
		5: Vector2(59.0, 41.5),
	}
	arena._spawn_y = {0: 0.0, 1: 0.0, 2: 0.0, 3: 0.0, 4: 0.0, 5: 0.0}
	arena._objectives_snd = [
		{"id": "A", "label": "CIVIC PLAZA A", "kind": "bomb_site", "pos": Vector3(-8.0, 0.0, -26.0)},
		{"id": "B", "label": "GAS STATION B", "kind": "bomb_site", "pos": Vector3(33.0, 0.0, 26.8)},
	]
	arena._objectives_dom = [
		{"id": "A", "label": "WEST OVERLOOK A", "kind": "dom_flag", "pos": Vector3(-36.5, 0.0, -22.0)},
		{"id": "B", "label": "INTERCHANGE DECK B", "kind": "dom_flag", "pos": Vector3(0.0, 4.0, -3.5)},
		{"id": "C", "label": "SUNKEN TRENCH C", "kind": "dom_flag", "pos": Vector3(0.0, -1.2, 24.5)},
	]
	arena._hotspots = [
		Vector3(0.0, 4.0, -3.5),
		Vector3(6.0, 0.0, 0.0),
		Vector3(0.0, -1.2, 24.5),
		Vector3(-36.5, 3.6, -22.0),
		Vector3(33.0, 0.0, 26.8),
		Vector3(45.0, 0.0, -28.0),
		Vector3(-45.0, 0.0, 28.0),
		Vector3(-12.0, 0.0, -26.0),
	]
	arena.boss_points = {
		"overpass_hub": [Vector3(0.0, 4.1, -3.5)],
		"trench_pit_s": [Vector3(0.0, -1.1, 24.5)],
		"civic_plaza_n": [Vector3(-17.0, 0.2, -26.0)],
	}

	# Deep blue BF3 Tehran midnight skyline with crisp moonlight & sodium freeway floodlights
	arena.build_map_environment(
		Color(0.06, 0.11, 0.22), Color(0.24, 0.34, 0.50),
		Color(0.05, 0.06, 0.09), Color(0.14, 0.18, 0.26),
		Color(0.58, 0.68, 0.84), 0.98,
		Color(0.72, 0.82, 1.00), 1.42, Vector3(-38.0, -145.0, 0.0), 1.18
	)
	if arena.world_env != null:
		arena.world_env.fog_enabled = true
		arena.world_env.fog_light_color = Color(0.28, 0.36, 0.50)
		arena.world_env.fog_density = 0.0022

	var mat_map := {
		"Highway_Asphalt": MaterialLib.get_world("asphalt", 0.30, Color(0.44, 0.46, 0.52), 0.02, 0.58, 0.65, 0.32, true),
		"Overpass_Concrete": MaterialLib.get_world("concrete_floor", 0.40, Color(0.68, 0.70, 0.74), 0.0, 0.78, 0.30, 0.35, true),
		"Concrete_Pier": MaterialLib.get_world("concrete", 0.40, Color(0.66, 0.66, 0.68), 0.0, 0.88, 0.18, 0.45),
		"Pit_Earth": MaterialLib.get_world("concrete", 0.38, Color(0.48, 0.40, 0.32), 0.0, 0.95, 0.20, 0.50, true),
		"Steel_Girder": MaterialLib.get_world("panzer_steel", 0.45, Color(0.44, 0.48, 0.54), 0.75, 0.50, 0.15, 0.25),
		"Urban_Brick": MaterialLib.get_world("concrete", 0.48, Color(0.62, 0.38, 0.32), 0.0, 0.88, 0.12, 0.45),
		"Station_Canopy": MaterialLib.get_world("panzer_steel", 0.50, Color(0.82, 0.84, 0.86), 0.58, 0.45, 0.18, 0.18),
		"Freight_Rust": arena.make_painted_metal(Color(0.62, 0.26, 0.18), 0.56, 0.45),
		"Freight_Blue": arena.make_painted_metal(Color(0.18, 0.36, 0.54), 0.52, 0.45),
		"Road_Stripe": arena.make_painted_metal(Color(0.94, 0.66, 0.14), 0.48, 0.32),
		"Checkpoint_Sandbag": MaterialLib.get_world("burlap", 0.75, Color(0.72, 0.64, 0.50), 0.0, 0.95, 0.0, 0.35),
	}
	arena.load_and_dress_glb(
		GLB_PATH, "HighwayGeometry", mat_map,
		["Steel_Girder", "Station_Canopy", "Freight_Rust", "Freight_Blue", "Road_Stripe"]
	)

	arena.add_exterior_plane(Vector2(500.0, 500.0), mat_map["Highway_Asphalt"], -0.50)
	arena.add_vista_skyline(arena._bounds, 34, 510, mat_map["Concrete_Pier"], mat_map["Steel_Girder"])

	# Sodium streetlamps lighting overpass deck, ramps, civic plaza, underpass & gas station
	for lp in [
		[Vector3(-34.0, 0.0, -9.5), 0.0],
		[Vector3(34.0, 0.0, 9.5), 180.0],
		[Vector3(-12.0, 0.0, -24.0), -45.0],
		[Vector3(12.0, 0.0, -24.0), 45.0],
		[Vector3(24.0, 0.0, 17.5), 90.0],
		[Vector3(-24.0, 0.0, 17.5), -90.0],
		[Vector3(-20.0, 3.8, -3.5), 0.0],
		[Vector3(0.0, 3.8, -3.5), 180.0],
		[Vector3(20.0, 3.8, -3.5), 0.0],
	]:
		arena.add_post_light(lp[0], Color(1.0, 0.62, 0.22), 3.4, 24.0, lp[1])
	arena.add_omni(Vector3(0.0, 2.8, 0.0), Color(0.55, 0.78, 1.0), 2.8, 22.0)
	arena.add_omni(Vector3(0.0, 2.2, 24.5), Color(1.0, 0.60, 0.22), 3.0, 22.0)
	arena.add_omni(Vector3(33.0, 3.8, 18.2), Color(0.85, 0.94, 1.0), 2.8, 16.0)
	arena.place_prop_glb("prop_radio_tower", Vector3(47.0, 0.0, -29.0), 0.0, Vector3(2.4, 7.5, 2.4), Vector3(0.0, 3.75, 0.0))
	for bp in [Vector3(-14.0, 0.0, -10.5), Vector3(14.0, 0.0, 10.5), Vector3(-28.0, 0.0, 12.0), Vector3(28.0, 0.0, -12.0)]:
		arena.add_cover_barrel(bp)

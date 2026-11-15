extends RefCounted
## Karkand Crossfire (Medium 98x74m War-Torn Boulevard & Multi-Story Urban Square)

const GLB_PATH := "res://assets/models/map_crossfire.glb"


func build(arena: PvpMapArena) -> void:
	arena._bounds = Rect2(Vector2(-49.0, -37.0), Vector2(98.0, 74.0))
	var xs: Array[float] = [-49.0, -16.33, 16.33, 49.0]
	var zs: Array[float] = [-37.0, -12.33, 12.33, 37.0]
	arena.setup_grid_zones(xs, zs, [
		{"id": "sector_nw", "name": "NW APARTMENT", "col": 0, "row": 0},
		{"id": "bazaar_n", "name": "NORTH BAZAAR", "col": 1, "row": 0},
		{"id": "courtyard_ne", "name": "NE COURTYARD", "col": 2, "row": 0},
		{"id": "boulevard_w", "name": "WEST BOULEVARD", "col": 0, "row": 1},
		{"id": "crash_plaza", "name": "CRASH PLAZA", "col": 1, "row": 1},
		{"id": "boulevard_e", "name": "EAST BOULEVARD", "col": 2, "row": 1},
		{"id": "motor_sw", "name": "SW MOTOR POOL", "col": 0, "row": 2},
		{"id": "alley_s", "name": "SOUTH ALLEY", "col": 1, "row": 2},
		{"id": "sector_se", "name": "SE APARTMENT", "col": 2, "row": 2},
	])
	arena._sector_zones = {
		0: "boulevard_w",
		1: "boulevard_e",
		2: "bazaar_n",
		3: "alley_s",
		4: "sector_nw",
		5: "sector_se",
	}
	arena.player_spawn = Vector3(-41.0, 0.1, 0.0)
	arena._spawn_centers = {
		0: Vector2(-41.0, 0.0),
		1: Vector2(41.0, 0.0),
		2: Vector2(0.0, -29.5),
		3: Vector2(0.0, 29.5),
		4: Vector2(-39.0, -28.5),
		5: Vector2(39.0, 28.5),
	}
	arena._spawn_y = {0: 0.0, 1: 0.0, 2: 0.0, 3: 0.0, 4: 0.0, 5: 0.0}
	arena._objectives_snd = [
		{"id": "A", "label": "NW OVERLOOK A", "kind": "bomb_site", "pos": Vector3(-16.5, 0.0, -11.5)},
		{"id": "B", "label": "BAZAAR ARCADE B", "kind": "bomb_site", "pos": Vector3(6.5, 0.0, -19.6)},
	]
	arena._objectives_dom = [
		{"id": "A", "label": "WEST BLVD A", "kind": "dom_flag", "pos": Vector3(-21.0, 0.0, 0.0)},
		{"id": "B", "label": "CRASH PLAZA B", "kind": "dom_flag", "pos": Vector3(5.0, 0.14, 0.0)},
		{"id": "C", "label": "EAST BLVD C", "kind": "dom_flag", "pos": Vector3(21.0, 0.0, 0.0)},
	]
	arena._hotspots = [
		Vector3(5.0, 0.14, 0.0),
		Vector3(-5.0, 0.14, 0.0),
		Vector3(-18.0, 3.6, -11.5),
		Vector3(18.0, 3.6, 11.5),
		Vector3(5.0, 0.0, -19.6),
		Vector3(-2.5, 0.0, 19.6),
		Vector3(30.0, 0.0, -19.0),
		Vector3(-30.0, 0.0, 19.0),
	]
	arena.boss_points = {
		"crash_plaza": [Vector3(5.0, 0.2, 0.0)],
		"boulevard_w": [Vector3(-18.0, 3.7, -11.5)],
		"boulevard_e": [Vector3(18.0, 3.7, 11.5)],
	}

	# Dusty amber-peach Middle-Eastern golden dusk
	arena.build_map_environment(
		Color(0.24, 0.28, 0.42), Color(0.88, 0.56, 0.34),
		Color(0.20, 0.17, 0.14), Color(0.56, 0.40, 0.28),
		Color(0.86, 0.70, 0.56), 0.72,
		Color(1.00, 0.74, 0.46), 1.65, Vector3(-24.0, -35.0, 0.0), 1.08
	)
	if arena.world_env != null:
		arena.world_env.fog_enabled = true
		arena.world_env.fog_light_color = Color(0.76, 0.58, 0.42)
		arena.world_env.fog_density = 0.0028

	var mat_map := {
		"Street_Asphalt": MaterialLib.get_world("tac_asphalt", 0.35, Color(0.46, 0.45, 0.44), 0.02, 0.88, 0.05, 0.42, true),
		"Plaza_Stone": MaterialLib.get_world("concrete_floor", 0.48, Color(0.80, 0.72, 0.58), 0.0, 0.86, 0.0, 0.30, true),
		"Sandstone_Wall": MaterialLib.get_world("concrete", 0.42, Color(0.88, 0.72, 0.52), 0.0, 0.90, 0.0, 0.32),
		"Weathered_Plaster": MaterialLib.get_world("concrete", 0.45, Color(0.78, 0.66, 0.52), 0.0, 0.88, 0.0, 0.40),
		"Concrete_Ruined": MaterialLib.get_world("concrete", 0.40, Color(0.66, 0.64, 0.60), 0.0, 0.90, 0.0, 0.48),
		"Brick_Terracotta": MaterialLib.get_world("concrete", 0.50, Color(0.70, 0.40, 0.30), 0.0, 0.88, 0.0, 0.42),
		"Timber_Trim": MaterialLib.get_world("wood_board", 0.55, Color(0.58, 0.42, 0.28), 0.0, 0.84, 0.0, 0.32),
		"Steel_Rusty": MaterialLib.get_world("rusted_metal", 0.50, Color(0.58, 0.50, 0.44), 0.65, 0.68, 0.0, 0.35),
		"Vehicle_Rust": MaterialLib.get_world("rusted_metal", 0.45, Color(0.68, 0.44, 0.28), 0.48, 0.72, 0.0, 0.30),
		"Sandbag_Tan": MaterialLib.get_world("burlap", 0.75, Color(0.80, 0.70, 0.52), 0.0, 0.95, 0.0, 0.32),
	}
	arena.load_and_dress_glb(
		GLB_PATH, "CrossfireGeometry", mat_map,
		["Steel_Rusty", "Vehicle_Rust"],
		["Timber_Trim"]
	)

	arena.add_exterior_plane(Vector2(360.0, 360.0), mat_map["Sandstone_Wall"], -0.45)
	arena.add_vista_skyline(arena._bounds, 28, 308, mat_map["Sandstone_Wall"], mat_map["Concrete_Ruined"])

	# Burned-out urban warfare vehicles & plaza lighting (clear of spawns)
	arena.place_prop_glb("prop_car_wreck", Vector3(-19.5, 0.0, 4.5), 24.0, Vector3(2.2, 1.4, 4.4), Vector3(0.0, 0.7, 0.0))
	arena.place_prop_glb("prop_car_wreck", Vector3(19.5, 0.0, -4.5), -156.0, Vector3(2.2, 1.4, 4.4), Vector3(0.0, 0.7, 0.0))
	arena.place_prop_glb("prop_dead_tree", Vector3(25.0, 0.0, -18.0), 10.0, Vector3(3.0, 4.8, 3.0), Vector3(0.0, 2.4, 0.0))
	arena.place_prop_glb("prop_dead_tree", Vector3(-25.0, 0.0, 18.0), 40.0, Vector3(3.0, 4.8, 3.0), Vector3(0.0, 2.4, 0.0))
	for bp in [Vector3(-12.0, 0.0, -4.5), Vector3(12.0, 0.0, 4.5), Vector3(2.0, 0.0, -17.0), Vector3(-2.0, 0.0, 17.0)]:
		arena.add_cover_barrel(bp)
	arena.add_omni(Vector3(-17.0, 2.8, -11.5), Color(1.0, 0.72, 0.40), 2.2, 12.0)
	arena.add_omni(Vector3(17.0, 2.8, 11.5), Color(1.0, 0.72, 0.40), 2.2, 12.0)

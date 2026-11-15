extends RefCounted
## Metro Terminal (Medium 104x78m International Concourse & Sunken Twin-Track Subway)

const GLB_PATH := "res://assets/models/map_terminal.glb"


func build(arena: PvpMapArena) -> void:
	arena._bounds = Rect2(Vector2(-52.0, -39.0), Vector2(104.0, 78.0))
	var xs: Array[float] = [-52.0, -17.33, 17.33, 52.0]
	var zs: Array[float] = [-39.0, -13.0, 13.0, 39.0]
	arena.setup_grid_zones(xs, zs, [
		{"id": "staging_nw", "name": "NW PLAZA", "col": 0, "row": 0},
		{"id": "concourse_n", "name": "NORTH CONCOURSE", "col": 1, "row": 0},
		{"id": "tarmac_ne", "name": "NE FUEL DEPOT", "col": 2, "row": 0},
		{"id": "taxi_drop_w", "name": "WEST CHECK-IN", "col": 0, "row": 1},
		{"id": "metro_pit", "name": "METRO SUBWAY PIT", "col": 1, "row": 1},
		{"id": "jetway_e", "name": "EAST BOARDING GATE", "col": 2, "row": 1},
		{"id": "lot_sw", "name": "SW LUGGAGE LOT", "col": 0, "row": 2},
		{"id": "baggage_s", "name": "BAGGAGE CLAIM", "col": 1, "row": 2},
		{"id": "apron_se", "name": "SE TARMAC APRON", "col": 2, "row": 2},
	])
	arena._sector_zones = {
		0: "taxi_drop_w",
		1: "jetway_e",
		2: "concourse_n",
		3: "baggage_s",
		4: "staging_nw",
		5: "apron_se",
	}
	arena.player_spawn = Vector3(-43.0, 0.1, 0.0)
	arena._spawn_centers = {
		0: Vector2(-43.0, 0.0),
		1: Vector2(43.0, 0.0),
		2: Vector2(0.0, -31.5),
		3: Vector2(0.0, 31.5),
		4: Vector2(-41.0, -30.0),
		5: Vector2(41.0, 30.0),
	}
	arena._spawn_y = {0: 0.0, 1: 0.0, 2: 0.0, 3: 0.0, 4: 0.0, 5: 0.0}
	arena._objectives_snd = [
		{"id": "A", "label": "TICKET HALL A", "kind": "bomb_site", "pos": Vector3(-5.0, 0.0, -17.5)},
		{"id": "B", "label": "BOARDING GATE B", "kind": "bomb_site", "pos": Vector3(20.0, 0.0, 6.0)},
	]
	arena._objectives_dom = [
		{"id": "A", "label": "CHECK-IN A", "kind": "dom_flag", "pos": Vector3(-19.5, 0.0, 0.0)},
		{"id": "B", "label": "METRO RAILCARS B", "kind": "dom_flag", "pos": Vector3(6.0, -1.5, 0.0)},
		{"id": "C", "label": "GATE LOUNGE C", "kind": "dom_flag", "pos": Vector3(19.5, 0.0, 0.0)},
	]
	arena._hotspots = [
		Vector3(6.0, -1.5, 0.0),
		Vector3(0.0, -1.32, -4.2),
		Vector3(0.0, -1.32, 4.2),
		Vector3(-19.5, 0.0, 0.0),
		Vector3(19.5, 0.0, 0.0),
		Vector3(0.0, 0.0, -20.5),
		Vector3(0.0, 0.0, 20.5),
	]
	arena.boss_points = {
		"metro_pit": [Vector3(-10.5, -1.4, 0.0), Vector3(10.5, -1.4, 0.0)],
		"concourse_n": [Vector3(0.0, 0.1, -20.5)],
	}

	# Crisp overcast blue glass-atrium airport daylight
	arena.build_map_environment(
		Color(0.24, 0.34, 0.50), Color(0.62, 0.72, 0.84),
		Color(0.14, 0.16, 0.19), Color(0.36, 0.42, 0.48),
		Color(0.76, 0.84, 0.94), 0.84,
		Color(0.96, 0.97, 1.00), 1.48, Vector3(-40.0, 34.0, 0.0), 1.08
	)
	if arena.world_env != null:
		arena.world_env.fog_enabled = true
		arena.world_env.fog_light_color = Color(0.58, 0.66, 0.76)
		arena.world_env.fog_density = 0.0022

	var mat_map := {
		"Tarmac_Apron": MaterialLib.get_world("tac_asphalt", 0.35, Color(0.48, 0.50, 0.54), 0.02, 0.86, 0.18, 0.25, true),
		"Terminal_Terrazzo": MaterialLib.get_world("concrete_floor", 0.50, Color(0.84, 0.84, 0.80), 0.04, 0.42, 0.12, 0.12, true),
		"Track_Ballast": MaterialLib.get_world("asphalt", 0.45, Color(0.38, 0.38, 0.40), 0.0, 0.92, 0.35, 0.45, true),
		"Concrete_Struct": MaterialLib.get_world("concrete", 0.40, Color(0.76, 0.78, 0.80), 0.0, 0.84, 0.05, 0.22),
		"Steel_Truss": MaterialLib.get_world("panzer_steel", 0.45, Color(0.48, 0.54, 0.60), 0.76, 0.44, 0.10, 0.15),
		"Train_Steel": MaterialLib.get_world("panzer_steel", 0.50, Color(0.76, 0.80, 0.86), 0.78, 0.38, 0.08, 0.15),
		"Train_Blue": arena.make_painted_metal(Color(0.16, 0.38, 0.72), 0.44, 0.45),
		"Counter_Stone": MaterialLib.get_world("gunmetal", 0.55, Color(0.46, 0.48, 0.52), 0.22, 0.52, 0.0, 0.15),
		"Baggage_Trim": MaterialLib.get_world("wood_board", 0.55, Color(0.68, 0.50, 0.30), 0.0, 0.76, 0.0, 0.25),
		"Safety_Yellow": arena.make_painted_metal(Color(0.94, 0.68, 0.14), 0.48, 0.35),
	}
	arena.load_and_dress_glb(
		GLB_PATH, "TerminalGeometry", mat_map,
		["Steel_Truss", "Train_Steel", "Train_Blue", "Safety_Yellow"],
		["Baggage_Trim"]
	)

	arena.add_exterior_plane(Vector2(380.0, 380.0), mat_map["Tarmac_Apron"], -0.45)
	arena.add_vista_skyline(arena._bounds, 24, 409, mat_map["Concrete_Struct"], mat_map["Steel_Truss"])

	# Sunken station cyan/cool fluorescent lights + terminal desk props
	for sx in [-10.0, 0.0, 10.0]:
		arena.add_spot(Vector3(sx, 5.4, 0.0), Color(0.78, 0.90, 1.0), 4.5, 16.0, 62.0)
	arena.add_omni(Vector3(-22.0, 3.6, -15.0), Color(1.0, 0.86, 0.68), 2.4, 14.0)
	arena.add_omni(Vector3(22.0, 3.6, 15.0), Color(1.0, 0.86, 0.68), 2.4, 14.0)
	arena.place_prop_glb("prop_lockers", Vector3(-24.0, 0.0, -18.5), 0.0, Vector3(2.2, 2.0, 0.7), Vector3(0.0, 1.0, 0.0))
	arena.place_prop_glb("prop_lockers", Vector3(24.0, 0.0, 18.5), 180.0, Vector3(2.2, 2.0, 0.7), Vector3(0.0, 1.0, 0.0))
	arena.place_prop_glb("prop_truck", Vector3(33.5, 0.0, 19.0), 90.0, Vector3(2.8, 2.5, 6.0), Vector3(0.0, 1.25, 0.0))
	for bp in [Vector3(-30.5, 0.0, -6.0), Vector3(30.5, 0.0, 6.0), Vector3(-13.5, -1.5, 9.5), Vector3(13.5, -1.5, -9.5)]:
		arena.add_cover_barrel(bp)

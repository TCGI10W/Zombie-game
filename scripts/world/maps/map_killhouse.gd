extends RefCounted
## Killhouse Shoot Range (Small 56x48m SAS / TF-141 Live-Fire Training Facility)

const GLB_PATH := "res://assets/models/map_killhouse.glb"


func build(arena: PvpMapArena) -> void:
	arena._bounds = Rect2(Vector2(-28.0, -24.0), Vector2(56.0, 48.0))
	var xs: Array[float] = [-28.0, -9.33, 9.33, 28.0]
	var zs: Array[float] = [-24.0, -8.0, 8.0, 24.0]
	arena.setup_grid_zones(xs, zs, [
		{"id": "staging_nw", "name": "NW STAGING", "col": 0, "row": 0},
		{"id": "breach_n", "name": "NORTH LANE", "col": 1, "row": 0},
		{"id": "course_ne", "name": "NE COURSE", "col": 2, "row": 0},
		{"id": "yard_w", "name": "WEST YARD", "col": 0, "row": 1},
		{"id": "shoothouse", "name": "KILLHOUSE HUB", "col": 1, "row": 1},
		{"id": "yard_e", "name": "EAST YARD", "col": 2, "row": 1},
		{"id": "course_sw", "name": "SW COURSE", "col": 0, "row": 2},
		{"id": "breach_s", "name": "SOUTH LANE", "col": 1, "row": 2},
		{"id": "staging_se", "name": "SE STAGING", "col": 2, "row": 2},
	])
	arena._sector_zones = {
		0: "yard_w",
		1: "yard_e",
		2: "breach_n",
		3: "breach_s",
		4: "staging_nw",
		5: "staging_se",
	}
	# Blender (bx, by) -> Godot (bx, -by)
	arena.player_spawn = Vector3(-21.5, 0.1, 0.0)
	arena._spawn_centers = {
		0: Vector2(-21.5, 0.0),
		1: Vector2(21.5, 0.0),
		2: Vector2(0.0, -18.2),
		3: Vector2(0.0, 18.2),
		4: Vector2(-20.5, -17.5),
		5: Vector2(20.5, 17.5),
	}
	arena._spawn_y = {0: 0.0, 1: 0.0, 2: 0.0, 3: 0.0, 4: 0.0, 5: 0.0}
	arena._objectives_snd = [
		{"id": "A", "label": "ARMORY ROOM A", "kind": "bomb_site", "pos": Vector3(7.5, 0.0, -7.2)},
		{"id": "B", "label": "BREACH BAY B", "kind": "bomb_site", "pos": Vector3(-7.5, 0.0, 7.2)},
	]
	arena._objectives_dom = [
		{"id": "A", "label": "WEST STAGING A", "kind": "dom_flag", "pos": Vector3(-13.8, 0.0, 0.0)},
		{"id": "B", "label": "WATCHTOWER B", "kind": "dom_flag", "pos": Vector3(0.0, 3.2, 0.0)},
		{"id": "C", "label": "EAST STAGING C", "kind": "dom_flag", "pos": Vector3(13.8, 0.0, 0.0)},
	]
	arena._hotspots = [
		Vector3(0.0, 3.2, 0.0),
		Vector3(-7.5, 0.0, -7.2),
		Vector3(7.5, 0.0, 7.2),
		Vector3(0.0, 0.0, -11.8),
		Vector3(0.0, 0.0, 11.8),
		Vector3(19.0, 0.0, -18.0),
		Vector3(-19.0, 0.0, 18.0),
	]
	arena.boss_points = {
		"shoothouse": [Vector3(0.0, 0.1, 0.0)],
		"breach_n": [Vector3(-7.5, 0.1, -6.5)],
		"breach_s": [Vector3(7.5, 0.1, 6.5)],
	}

	# Overcast Hereford dawn daylight with crisp hangar interior contrasts
	arena.build_map_environment(
		Color(0.28, 0.36, 0.48), Color(0.56, 0.62, 0.70),
		Color(0.14, 0.16, 0.14), Color(0.32, 0.35, 0.36),
		Color(0.70, 0.76, 0.84), 0.78,
		Color(1.00, 0.94, 0.84), 1.45, Vector3(-38.0, 42.0, 0.0), 1.06
	)
	if arena.world_env != null:
		arena.world_env.fog_enabled = true
		arena.world_env.fog_light_color = Color(0.56, 0.62, 0.68)
		arena.world_env.fog_density = 0.0028

	var mat_map := {
		"Concrete_Yard": MaterialLib.get_world("tac_asphalt", 0.35, Color(0.52, 0.54, 0.56), 0.02, 0.88, 0.25, 0.35, true),
		"Concrete_Floor": MaterialLib.get_world("concrete_floor", 0.45, Color(0.72, 0.74, 0.76), 0.0, 0.78, 0.10, 0.25, true),
		"Concrete_Wall": MaterialLib.get_world("concrete", 0.40, Color(0.78, 0.76, 0.72), 0.0, 0.90, 0.08, 0.40),
		"Wood_Plywood": MaterialLib.get_world("wood_planks", 0.55, Color(0.86, 0.72, 0.54), 0.0, 0.84, 0.0, 0.28),
		"Wood_Dark": MaterialLib.get_world("wood_board", 0.55, Color(0.62, 0.48, 0.36), 0.0, 0.88, 0.0, 0.35),
		"Steel_Truss": MaterialLib.get_world("panzer_steel", 0.45, Color(0.42, 0.46, 0.50), 0.72, 0.52, 0.1, 0.25),
		"Steel_Catwalk": MaterialLib.get_world("gunmetal", 0.50, Color(0.52, 0.56, 0.60), 0.68, 0.58, 0.15, 0.2),
		"Metal_Container_Blue": arena.make_painted_metal(Color(0.20, 0.38, 0.54), 0.52, 0.42),
		"Metal_Container_Tan": arena.make_painted_metal(Color(0.64, 0.54, 0.36), 0.56, 0.38),
		"Hazard_Trim": arena.make_painted_metal(Color(0.92, 0.68, 0.14), 0.46, 0.32),
		"Burlap_Sandbag": MaterialLib.get_world("burlap", 0.75, Color(0.76, 0.68, 0.52), 0.0, 0.95, 0.0, 0.3),
	}
	arena.load_and_dress_glb(
		GLB_PATH, "KillhouseGeometry", mat_map,
		["Steel_Truss", "Steel_Catwalk", "Metal_Container_Blue", "Metal_Container_Tan", "Hazard_Trim"],
		["Wood_Plywood", "Wood_Dark"]
	)

	var ext_gnd := MaterialLib.get_world("concrete", 0.35, Color(0.32, 0.36, 0.30), 0.0, 0.94, 0.0, 0.3, true)
	arena.add_exterior_plane(Vector2(240.0, 240.0), ext_gnd, -0.40)
	arena.add_vista_skyline(arena._bounds, 18, 106, mat_map["Concrete_Wall"], mat_map["Steel_Truss"])

	# Hangar interior spotlights + clean tactical barrel props outside spawn yards
	for sp in [Vector3(-7.0, 6.6, -6.0), Vector3(7.0, 6.6, 6.0), Vector3(0.0, 6.6, 0.0)]:
		arena.add_spot(sp, Color(1.0, 0.90, 0.72), 4.5, 16.0, 62.0)
	for bp in [Vector3(16.0, 0.0, -14.0), Vector3(-16.0, 0.0, 14.0), Vector3(13.8, 0.0, -8.5), Vector3(-13.8, 0.0, 8.5)]:
		arena.add_cover_barrel(bp)
	arena.place_prop_glb("prop_tire_stack", Vector3(14.5, 0.0, -19.5), 15.0, Vector3(1.8, 1.2, 1.8), Vector3(0.0, 0.6, 0.0))
	arena.place_prop_glb("prop_tire_stack", Vector3(-14.5, 0.0, 19.5), -20.0, Vector3(1.8, 1.2, 1.8), Vector3(0.0, 0.6, 0.0))
	arena.place_prop_glb("prop_radio_tower", Vector3(24.5, 0.0, -21.0), 0.0, Vector3(2.0, 6.0, 2.0), Vector3(0.0, 3.0, 0.0))

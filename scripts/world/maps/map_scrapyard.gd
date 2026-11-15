extends RefCounted
## Boneyard Scrapyard (Small 64x54m Desert Aircraft Salvage Yard)

const GLB_PATH := "res://assets/models/map_scrapyard.glb"


func build(arena: PvpMapArena) -> void:
	arena._bounds = Rect2(Vector2(-32.0, -27.0), Vector2(64.0, 54.0))
	var xs: Array[float] = [-32.0, -10.67, 10.67, 32.0]
	var zs: Array[float] = [-27.0, -9.0, 9.0, 27.0]
	arena.setup_grid_zones(xs, zs, [
		{"id": "yard_nw", "name": "NW BONEYARD", "col": 0, "row": 0},
		{"id": "north_catwalk", "name": "NORTH GANTRY", "col": 1, "row": 0},
		{"id": "crane_ne", "name": "NE CRANE YARD", "col": 2, "row": 0},
		{"id": "fuel_dump_w", "name": "WEST FUEL DUMP", "col": 0, "row": 1},
		{"id": "fuselage_mid", "name": "TWIN FUSELAGES", "col": 1, "row": 1},
		{"id": "salvage_shed_e", "name": "EAST WAREHOUSE", "col": 2, "row": 1},
		{"id": "parts_sw", "name": "SW PARTS DEPOT", "col": 0, "row": 2},
		{"id": "scrap_south", "name": "SOUTH SALVAGE", "col": 1, "row": 2},
		{"id": "apron_se", "name": "SE APRON", "col": 2, "row": 2},
	])
	arena._sector_zones = {
		0: "fuel_dump_w",
		1: "salvage_shed_e",
		2: "north_catwalk",
		3: "scrap_south",
		4: "yard_nw",
		5: "apron_se",
	}
	arena.player_spawn = Vector3(-25.0, 0.1, 0.0)
	arena._spawn_centers = {
		0: Vector2(-25.0, 0.0),
		1: Vector2(25.0, 0.0),
		2: Vector2(0.0, -20.5),
		3: Vector2(0.0, 20.5),
		4: Vector2(-24.0, -19.5),
		5: Vector2(24.0, 19.5),
	}
	arena._spawn_y = {0: 0.0, 1: 0.0, 2: 0.0, 3: 0.0, 4: 0.0, 5: 0.0}
	arena._objectives_snd = [
		{"id": "A", "label": "NORTH FUSELAGE A", "kind": "bomb_site", "pos": Vector3(-1.2, 0.24, -4.6)},
		{"id": "B", "label": "EAST SHED B", "kind": "bomb_site", "pos": Vector3(16.3, 0.0, 3.0)},
	]
	arena._objectives_dom = [
		{"id": "A", "label": "FUEL DUMP A", "kind": "dom_flag", "pos": Vector3(-16.2, 0.0, 0.0)},
		{"id": "B", "label": "FUSELAGE ROW B", "kind": "dom_flag", "pos": Vector3(0.0, 0.0, 0.0)},
		{"id": "C", "label": "WAREHOUSE C", "kind": "dom_flag", "pos": Vector3(16.3, 0.0, 0.0)},
	]
	arena._hotspots = [
		Vector3(0.0, 3.2, -12.5),
		Vector3(-1.2, 0.24, -4.6),
		Vector3(1.2, 0.24, 4.6),
		Vector3(16.3, 0.0, 0.0),
		Vector3(-16.2, 0.0, 0.0),
		Vector3(21.0, 0.0, -20.5),
		Vector3(-21.0, 0.0, 20.5),
	]
	arena.boss_points = {
		"fuselage_mid": [Vector3(0.0, 0.1, 0.0), Vector3(-1.2, 0.3, -4.6), Vector3(1.2, 0.3, 4.6)],
	}

	# High noon Mojave boneyard glare with warm dust haze
	arena.build_map_environment(
		Color(0.32, 0.50, 0.78), Color(0.84, 0.72, 0.56),
		Color(0.34, 0.28, 0.20), Color(0.62, 0.50, 0.38),
		Color(0.95, 0.86, 0.72), 0.75,
		Color(1.00, 0.90, 0.72), 1.75, Vector3(-42.0, -28.0, 0.0), 1.05
	)
	if arena.world_env != null:
		arena.world_env.fog_enabled = true
		arena.world_env.fog_light_color = Color(0.82, 0.70, 0.54)
		arena.world_env.fog_density = 0.0026

	var mat_map := {
		"Tarmac_Worn": MaterialLib.get_world("tac_asphalt", 0.35, Color(0.54, 0.50, 0.46), 0.02, 0.88, 0.0, 0.45, true),
		"Desert_Dirt": MaterialLib.get_world("concrete", 0.35, Color(0.84, 0.68, 0.48), 0.0, 0.94, 0.0, 0.35, true),
		"Concrete_Prefab": MaterialLib.get_world("concrete", 0.42, Color(0.76, 0.70, 0.60), 0.0, 0.88, 0.0, 0.40),
		"Fuselage_Aluminum": MaterialLib.get_world("panzer_steel", 0.45, Color(0.82, 0.84, 0.86), 0.72, 0.48, 0.0, 0.22),
		"Fuselage_Stripe": arena.make_painted_metal(Color(0.74, 0.30, 0.18), 0.52, 0.45),
		"Steel_Rusted": MaterialLib.get_world("rusted_metal", 0.45, Color(0.74, 0.46, 0.34), 0.55, 0.76, 0.0, 0.3),
		"Steel_Structural": MaterialLib.get_world("gunmetal", 0.50, Color(0.46, 0.48, 0.52), 0.70, 0.55, 0.0, 0.25),
		"Corrugated_Roof": MaterialLib.get_world("rusted_metal", 0.40, Color(0.60, 0.60, 0.58), 0.58, 0.68, 0.0, 0.3),
		"Container_Red": arena.make_painted_metal(Color(0.64, 0.22, 0.18), 0.56, 0.45),
		"Container_Olive": arena.make_painted_metal(Color(0.36, 0.44, 0.28), 0.60, 0.40),
		"Hazard_Yellow": arena.make_painted_metal(Color(0.92, 0.66, 0.16), 0.50, 0.35),
	}
	arena.load_and_dress_glb(
		GLB_PATH, "ScrapyardGeometry", mat_map,
		["Fuselage_Aluminum", "Fuselage_Stripe", "Steel_Rusted", "Steel_Structural", "Corrugated_Roof", "Container_Red", "Container_Olive", "Hazard_Yellow"]
	)

	arena.add_exterior_plane(Vector2(280.0, 280.0), mat_map["Desert_Dirt"], -0.42)
	arena.add_vista_skyline(arena._bounds, 20, 207, mat_map["Concrete_Prefab"], mat_map["Steel_Rusted"])

	# Airfield salvage props placed away from spawns
	arena.place_prop_glb("prop_generator", Vector3(26.5, 0.0, -14.5), 90.0, Vector3(2.2, 1.5, 1.4), Vector3(0.0, 0.75, 0.0))
	arena.place_prop_glb("prop_car_wreck", Vector3(-16.0, 0.0, -21.0), 32.0, Vector3(2.2, 1.4, 4.4), Vector3(0.0, 0.7, 0.0))
	for bp in [Vector3(-12.0, 0.0, 9.0), Vector3(12.0, 0.0, -9.0), Vector3(20.0, 0.0, -11.5), Vector3(-20.0, 0.0, 11.5)]:
		arena.add_cover_barrel(bp)
	arena.add_spot(Vector3(0.0, 6.2, -12.5), Color(1.0, 0.88, 0.68), 3.8, 16.0, 65.0)
	arena.add_spot(Vector3(16.3, 4.2, 0.0), Color(1.0, 0.84, 0.60), 3.5, 14.0, 65.0)

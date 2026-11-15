extends SceneTree
## Windowed mechanical + visual probe for the 6 new CoD/BF-style maps and 32P UI.
## Run: godot --path . --resolution 1280x720 -s res://tools/probe_new_maps.gd -- <out_png_path>

const NEW_MAPS := ["killhouse", "scrapyard", "crossfire", "terminal", "highway", "airbase"]

var out_png := "C:/Users/NDS/.gemini/antigravity-cli/brain/590bb269-c794-4f96-91c0-66883088372f/scratch/maps_contact_sheet.png"
var failures: int = 0
var shots: Array[Image] = []


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_png = args[0]
	_run.call_deferred()


func _w(n: int) -> void:
	for _i in range(n):
		await process_frame


func _wp(n: int) -> void:
	for _i in range(n):
		await physics_frame


func _check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		printerr("FAIL: " + msg)
	else:
		print("PASS: " + msg)


func _shot_overview(canvas_label: Label, text: String) -> void:
	canvas_label.text = text
	await _w(3)
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	img.resize(640, 360, Image.INTERPOLATE_BILINEAR)
	img.convert(Image.FORMAT_RGBA8)
	shots.append(img)


func _run() -> void:
	var gs: Node = root.get_node("GameState")
	var mpg_script: GDScript = load("res://scripts/ui/menu_preview_gen.gd") as GDScript
	var arena_script: GDScript = load("res://scripts/world/pvp_map_arena.gd") as GDScript
	var pvp_dir_script: GDScript = load("res://scripts/world/pvp_director.gd") as GDScript
	var player_script: GDScript = load("res://scripts/player/player_controller.gd") as GDScript

	# 1. Verify all 6 MapData .tres resources + menu_preview_gen + legacy MAP_LAYOUTS
	for mid in NEW_MAPS:
		var md: Resource = load("res://resources/maps/map_%s.tres" % mid)
		_check(md != null, "MapData load: " + mid)
		if md != null:
			_check(md.get("holo_mesh") != null, "holo_mesh non-null: " + mid)
			_check(md.get("minimap_blueprint") != null, "minimap_blueprint non-null: " + mid)
			_check(String(md.get("map_name")) != "", "map_name non-empty: " + mid)
		var btex: Texture2D = mpg_script.call("map_banner", mid) as Texture2D if mpg_script != null else null
		_check(btex != null, "MenuPreviewGen.map_banner: " + mid)

	var legacy_lobby_script := load("res://scripts/ui/MultiplayerLobby.gd") as GDScript
	_check(legacy_lobby_script != null, "Legacy MultiplayerLobby compiles")
	if legacy_lobby_script != null:
		var layouts: Dictionary = legacy_lobby_script.get_script_constant_map().get("MAP_LAYOUTS", {})
		for mid in NEW_MAPS:
			_check(layouts.has(mid), "Legacy MAP_LAYOUTS has " + mid)

	# 2. Verify Tactical Lobby 32P scaling & MapSelectOverlay size filters
	change_scene_to_file("res://scenes/main_menu.tscn")
	await _w(65)
	var menu: Node = current_scene
	var lobby: Control = menu.get("lobby")
	var btn_mp := menu.get_node("HUD_Overlay/NavRoot/NavList/Btn_Multiplayer") as Button
	btn_mp.pressed.emit()
	await _w(65)

	lobby.call("set_mode", "tdm")
	lobby.call("step_friendly", 20)
	lobby.call("step_enemy", 20)
	await _w(4)
	_check(int(lobby.get("friendly_bots")) == 15, "TDM friendly_bots clamped to 15")
	_check(int(lobby.get("enemy_bots")) == 16, "TDM enemy_bots clamped to 16")
	_check(int(lobby.call("total_bots")) == 31, "TDM total_bots == 31")
	_check((lobby.call("roster_entries") as Array).size() == 32, "TDM lobby roster == 32")

	var mo: Node = lobby.get("mode_overlay")
	_check(mo.call("_range_bots") == Vector3(0, 31, 1), "ModeSelectOverlay TDM bot slider max == 31")
	lobby.call("step_friendly", -20)
	lobby.call("step_enemy", -20)
	mo.call("_set_bot_total", 31)
	_check(int(lobby.get("friendly_bots")) == 15 and int(lobby.get("enemy_bots")) == 16, "ModeSelectOverlay _set_bot_total(31) -> 15+16")

	lobby.call("apply_to_game_state")
	_check(int(gs.get("pvp_player_cap")) == 32, "GameState.pvp_player_cap == 32 after 31-bot lobby apply")
	_check(int(gs.get("pvp_bot_count")) == 31, "GameState.pvp_bot_count == 31 after apply")

	lobby.call("set_mode", "ffa")
	lobby.call("step_enemy", 20)
	_check(int(lobby.get("enemy_bots")) == 15, "FFA enemy_bots clamped to 15")
	_check(mo.call("_range_bots") == Vector3(0, 15, 1), "ModeSelectOverlay FFA bot slider max == 15")

	menu.call("router_push", "map")
	await _w(35)
	var ov: Node = lobby.get("map_overlay")
	var cards: Dictionary = ov.get("_cards")
	for tier in ["SMALL", "MEDIUM", "LARGE", "ALL"]:
		ov.call("set_size_filter", tier)
		await _w(2)
		var vis_count := 0
		for cid in cards.keys():
			if (cards[cid] as Control).visible:
				vis_count += 1
		var expected: int = int({"SMALL": 4, "MEDIUM": 5, "LARGE": 5, "ALL": 12}[tier])
		_check(vis_count == expected, "MapSelectOverlay filter %s visible=%d (expected %d)" % [tier, vis_count, expected])
	_check(ov.find_child("Map_dockyard", true, false) != null, "Map_dockyard preserved in tree")
	_check(ov.find_child("Map_substation", true, false) != null, "Map_substation preserved in tree")
	for mid in NEW_MAPS:
		_check(ov.find_child("Map_" + mid, true, false) != null, "Map_" + mid + " card present")

	# Free main menu before instantiating heavy 3D maps
	menu.queue_free()
	await _w(6)

	# 3. Verify all 6 PvpMapArena builds, NavMesh, 96 spawns, 16v16 PvpDirector & render 3x2 sheet
	gs.set("game_mode", "pvp")
	gs.set("pvp_mode", "tdm")
	gs.set("team_preset", 2)
	gs.set("pvp_player_cap", 32)
	gs.set("pvp_bot_count", 31)

	for mid in NEW_MAPS:
		gs.set("pvp_map", mid)
		gs.set("active_pvp_map", mid)
		var host := Node3D.new()
		host.name = "ProbeHost_" + mid
		root.add_child(host)

		var arena: Node3D = arena_script.new(mid) as Node3D
		arena.name = "BunkerArena"
		host.add_child(arena)
		await _wp(3)
		await _w(3)

		_check(String(arena.call("get_map_id")) == mid, "Arena map_id == " + mid)
		var title: String = String(arena.call("get_map_title"))
		_check(title != "OUTPOST NACHT-7", "Arena title set: %s -> %s" % [mid, title])

		var poly_count := 0
		var nav_reg: NavigationRegion3D = arena.get("nav_region") as NavigationRegion3D
		if nav_reg != null and nav_reg.navigation_mesh != null:
			poly_count = nav_reg.navigation_mesh.get_polygon_count()
		_check(poly_count >= 50, "%s NavMesh polygons=%d (>= 50)" % [mid, poly_count])

		var spawn_dict: Dictionary = arena.call("get_pvp_spawn_points")
		var sec_zones: Dictionary = arena.call("get_pvp_sector_zones")
		var ok_spawns := 0
		var bad_spawns := 0
		for tid in range(6):
			var pts: Array = spawn_dict.get(tid, [])
			var zid := String(sec_zones.get(tid, ""))
			for pt_v in pts:
				var pt := pt_v as Vector3
				var res: Vector3 = arena.call("find_clear_ground_point", pt, zid, 0.42)
				if res.y > -9000.0 and absf(res.y) < 0.45 and bool(arena.call("_in_zone", zid, Vector2(res.x, res.z))):
					ok_spawns += 1
				else:
					bad_spawns += 1
					if bad_spawns <= 4:
						printerr("  BAD_SPAWN %s t=%d zid=%s raw=%s -> res=%s" % [mid, tid, zid, str(pt), str(res)])
		_check(ok_spawns == 96 and bad_spawns == 0, "%s spawns resolved: %d/96 (bad=%d)" % [mid, ok_spawns, bad_spawns])

		# Overview camera capture before spawning combatants
		var mb: Rect2 = arena.call("get_map_bounds")
		var cam := Camera3D.new()
		cam.fov = 50.0
		cam.far = 750.0
		cam.near = 0.2
		var cam_dist: float = maxf(mb.size.x, mb.size.y) * 0.48
		host.add_child(cam)
		cam.global_position = Vector3(-cam_dist * 0.62, maxf(24.0, cam_dist * 0.46), cam_dist * 0.68)
		cam.look_at(Vector3(mb.get_center().x, 1.0, mb.get_center().y), Vector3.UP)
		cam.current = true

		var cl := CanvasLayer.new()
		var badge := PanelContainer.new()
		badge.position = Vector2(18, 18)
		var lbl := Label.new()
		lbl.add_theme_font_size_override("font_size", 22)
		lbl.add_theme_color_override("font_color", Color(0.95, 0.92, 0.72))
		badge.add_child(lbl)
		cl.add_child(badge)
		host.add_child(cl)

		var gm: Dictionary = gs.get("PVP_MAPS").get(mid, {})
		var cap_txt := "%s  |  %s  |  %dx%dm  |  %d polys" % [
			title, String(gm.get("size_tier", "")), int(mb.size.x), int(mb.size.y), poly_count
		]
		await _shot_overview(lbl, cap_txt)
		cl.queue_free()

		# Live 16v16 PvpDirector roster check on Large maps
		if mid in ["highway", "airbase"]:
			current_scene = host
			var player: Node3D = player_script.new() as Node3D
			player.name = "Player"
			player.position = arena.get("player_spawn")
			host.add_child(player)
			var bots_box := Node3D.new()
			bots_box.name = "EnemiesContainer"
			host.add_child(bots_box)
			var pvp_dir: Node = pvp_dir_script.new() as Node
			pvp_dir.name = "PvpDirector"
			host.add_child(pvp_dir)
			pvp_dir.call("setup", player, arena, bots_box, null)
			await _wp(5)
			await _w(4)
			var rcount: int = (pvp_dir.get("roster") as Dictionary).size()
			var bcount: int = (pvp_dir.get("bots_by_key") as Dictionary).size()
			_check(rcount == 32 and bcount == 31, "%s 16v16 PvpDirector roster=%d bots=%d" % [mid, rcount, bcount])
			current_scene = null

		host.queue_free()
		await _w(5)

	# 4. Assemble 3x2 contact sheet (1920x720)
	if shots.size() == 6:
		var sheet := Image.create(1920, 720, false, Image.FORMAT_RGBA8)
		for i in range(6):
			sheet.blit_rect(shots[i], Rect2i(0, 0, 640, 360), Vector2i((i % 3) * 640, (i / 3) * 360))
		var err := sheet.save_png(out_png)
		_check(err == OK, "Saved 3x2 contact sheet: " + out_png)
	else:
		_check(false, "Expected 6 screenshots, got " + str(shots.size()))

	print("PROBE_NEW_MAPS_DONE failures=" + str(failures))
	quit(0 if failures == 0 else 1)

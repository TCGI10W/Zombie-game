extends SceneTree
## Windowed screenshots of the Operators screen weapon hold.
## godot --path . --resolution 1280x720 -s tools/probe_operator_hold.gd -- <out_dir>
## Back up user://dead_protocol_save.cfg + run_save.cfg first (skin picks save).
## Writes <out_dir>/hold_<skin>_<weapon>.png (full frame) and a contact sheet.

const SKINS := ["warden_field", "ghost_assault", "recon_ghillie"]
const WEAPONS := ["m4_carbine", "vector_45", "spas12", "awm_magnum"]


func _initialize() -> void:
	_run.call_deferred()


func _wait(n: int) -> void:
	for i in n:
		await process_frame


func _run() -> void:
	var out_dir := "user://operator_hold"
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	root.size = Vector2i(1280, 720)
	var gs: Node = root.get_node("GameState")
	var start_skin := String(gs.get("selected_skin"))
	var lo: Dictionary = gs.call("get_active_loadout")
	var start_primary := String(lo.get("primary", "m4_carbine"))
	var menu: Control = (load("res://scenes/main_menu.tscn") as PackedScene).instantiate() as Control
	menu.set("quit_on_request", false)
	root.add_child(menu)
	current_scene = menu
	await _wait(90)
	menu.call("open_page", "operators")
	await _wait(60)
	var pages: Node = menu.get_node("HUD_Overlay/ContentPanel")
	menu.set("_operator_spin_yaw", -0.65)         # 3/4 front-left: the gun stays clear of the UI panel
	var crops: Array[Image] = []
	for sid in SKINS:
		pages.call("_pick_skin", String(sid))
		for wid in WEAPONS:
			(gs.call("get_active_loadout") as Dictionary)["primary"] = String(wid)
			menu.call("refresh_operator_showcase")
			print("HOLD weapon ", menu.get("_operator_weapon_id"))
			await _wait(45)
			await RenderingServer.frame_post_draw
			var img: Image = root.get_texture().get_image()
			var p := "%s/hold_%s_%s.png" % [out_dir, sid, wid]
			img.save_png(p)
			# crop around the operator for the sheet (frame is window-sized)
			var fx := float(img.get_width()) / 1280.0
			var w := 360
			var h := 520
			var region := img.get_region(Rect2i(int(380 * fx), int(40 * fx), int(320 * fx), int(462 * fx)))
			region.resize(w, h, Image.INTERPOLATE_LANCZOS)
			crops.append(region)
			print("HOLD shot ", p)
	var cols := WEAPONS.size()
	var sheet := Image.create(360 * cols, 520 * SKINS.size(), false, Image.FORMAT_RGBA8)
	for i in crops.size():
		var im := crops[i]
		im.convert(Image.FORMAT_RGBA8)
		sheet.blit_rect(im, Rect2i(0, 0, 360, 520), Vector2i((i % cols) * 360, (i / cols) * 520))
	sheet.save_png(out_dir + "/hold_sheet.png")
	print("HOLD sheet ", out_dir + "/hold_sheet.png")
	(gs.call("get_active_loadout") as Dictionary)["primary"] = start_primary
	pages.call("_pick_skin", start_skin)
	await _wait(5)
	quit()

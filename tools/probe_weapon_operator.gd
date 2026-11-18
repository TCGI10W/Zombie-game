extends SceneTree
## Operator-screen probe: puts each weapon on the menu operator (the same
## build_world_gun call MainMenu makes) and screenshots the home screen.
## godot --path . --resolution 1280x720 -s tools/probe_weapon_operator.gd -- --out=<dir> [--only=a,b]
## Back up dead_protocol_save.cfg + run_save.cfg first.

const CELL := Vector2i(320, 180)
const COLS := 8


func _initialize() -> void:
	_run.call_deferred()


func _arg(key: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % key):
			return a.substr(key.length() + 3)
	return def


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _run() -> void:
	root.size = Vector2i(1280, 720)
	var out := _arg("out", "user://weapon_operator")
	DirAccess.make_dir_recursive_absolute(out)
	var menu: Control = (load("res://scenes/main_menu.tscn") as PackedScene).instantiate() as Control
	menu.set("quit_on_request", false)
	root.add_child(menu)
	current_scene = menu
	await _frames(240)
	var wrb := load("res://scripts/weapons/weapon_rig_builder.gd") as GDScript
	var weapons: Dictionary = (load("res://scripts/weapons/weapon_catalog.gd") as GDScript).get_script_constant_map()["WEAPONS"]
	var ids: Array = weapons.keys()
	var only := _arg("only", "")
	if only != "":
		ids = Array(only.split(","))
	var gun_root := menu.get("_operator_gun") as Node3D
	if gun_root == null:
		print("OPERATOR no _operator_gun")
		quit()
		return
	var rows := int(ceil(float(ids.size()) / COLS))
	var sheet := Image.create(CELL.x * COLS, CELL.y * rows, false, Image.FORMAT_RGBA8)
	var i := 0
	for id in ids:
		wrb.call("build_world_gun", gun_root, String(id), "factory", [])
		await _frames(12)
		await RenderingServer.frame_post_draw
		var img := root.get_texture().get_image()
		img.convert(Image.FORMAT_RGBA8)
		# operator stands centre-left of the home screen: crop around him
		var crop := img.get_region(Rect2i(Vector2i(300, 60), Vector2i(640, 360)))
		crop.resize(CELL.x, CELL.y, Image.INTERPOLATE_LANCZOS)
		sheet.blit_rect(crop, Rect2i(Vector2i.ZERO, CELL), Vector2i((i % COLS) * CELL.x, (i / COLS) * CELL.y))
		i += 1
	img_save(sheet, "%s/operator_guns.png" % out)
	var full := root.get_texture().get_image()
	full.save_png("%s/operator_full_last.png" % out)
	print("OPERATOR done")
	quit()


func img_save(img: Image, path: String) -> void:
	img.save_png(path)

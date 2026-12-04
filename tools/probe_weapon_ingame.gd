extends SceneTree
## In-game weapon probe: the real player_controller in the combat test range.
## For every weapon: equip, screenshot hip, hold the aim action (ADS), then a
## mid-reload frame; also checks the muzzle marker sits on the barrel tip.
## godot --path . --resolution 1280x720 -s tools/probe_weapon_ingame.gd -- --out=<dir> [--only=a,b]
## Back up dead_protocol_save.cfg + run_save.cfg first.

var CELL := Vector2i(320, 180)
var COLS := 8
## --cell=640x360 and --cols=4 give a detail sheet of a --only= subset; the
## defaults give a one-glance overview of the whole catalog.
var _prefix := "ingame"

var scene: Node3D
var p: CharacterBody3D
var _out := "user://weapon_ingame"


func _initialize() -> void:
	scene = (load("res://scenes/combat_test_range.tscn") as PackedScene).instantiate() as Node3D
	root.add_child(scene)
	current_scene = scene
	_run.call_deferred()


func _arg(key: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % key):
			return a.substr(key.length() + 3)
	return def


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _grab() -> Image:
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	img.convert(Image.FORMAT_RGBA8)
	img.resize(CELL.x, CELL.y, Image.INTERPOLATE_LANCZOS)
	return img


func _run() -> void:
	_out = _arg("out", _out)
	_prefix = _arg("prefix", _prefix)
	var cell_arg := _arg("cell", "")
	if cell_arg != "":
		var xy := cell_arg.split("x")
		CELL = Vector2i(int(xy[0]), int(xy[1]))
	COLS = int(_arg("cols", str(COLS)))
	DirAccess.make_dir_recursive_absolute(_out)
	p = (load("res://scripts/player/player_controller.gd") as GDScript).new() as CharacterBody3D
	p.name = "Player"
	p.position = Vector3(0, 0.1, 2)
	scene.add_child(p)
	await _frames(20)
	var weapons: Dictionary = (load("res://scripts/weapons/weapon_catalog.gd") as GDScript).get_script_constant_map()["WEAPONS"]
	var ids: Array = weapons.keys()
	var only := _arg("only", "")
	if only != "":
		ids = Array(only.split(","))
	var rows := int(ceil(float(ids.size()) / COLS))
	var sheets := {}
	for v in ["hip", "ads", "reload"]:
		sheets[v] = Image.create(CELL.x * COLS, CELL.y * rows, false, Image.FORMAT_RGBA8)
	var i := 0
	for id in ids:
		var w_id := String(id)
		var cfg: Dictionary = weapons[w_id]
		var owned: Array = p.get("weapons_owned")
		var slot: int = int(p.get("active_slot"))
		owned[slot] = w_id
		var mags: Dictionary = p.get("mag_ammo")
		var res: Dictionary = p.get("reserve_ammo")
		mags[w_id] = int(cfg["mag_size"])
		res[w_id] = int(cfg["reserve_max"])
		p.set("is_reloading", false)
		p.call("_equip_weapon_model", w_id)
		await _frames(30)
		var gun := p.get("gun_model") as Node3D
		var mk := gun.find_child("MuzzlePoint", true, false) as Node3D if gun != null else null
		var spec: Dictionary = (load("res://scripts/weapons/weapon_rig_builder.gd") as GDScript).call("native_spec", gun)
		var gap := -1.0
		if mk != null and spec.has("muzzle"):
			gap = mk.position.distance_to(spec["muzzle"] as Vector3)
		print("INGAME %s model=%s muzzle_err=%.3f" % [w_id, String(cfg["model"]).get_file(), gap])
		var at := Vector2i((i % COLS) * CELL.x, (i / COLS) * CELL.y)
		(sheets["hip"] as Image).blit_rect(await _grab(), Rect2i(Vector2i.ZERO, CELL), at)
		Input.action_press("aim")
		await _frames(45)
		(sheets["ads"] as Image).blit_rect(await _grab(), Rect2i(Vector2i.ZERO, CELL), at)
		Input.action_release("aim")
		await _frames(30)
		mags[w_id] = 0
		p.call("_start_reload")
		var rt := float(cfg.get("reload_time", 1.5))
		await create_timer(rt * 0.42).timeout
		(sheets["reload"] as Image).blit_rect(await _grab(), Rect2i(Vector2i.ZERO, CELL), at)
		await create_timer(rt * 0.7).timeout
		p.set("is_reloading", false)
		i += 1
	for v in sheets:
		var img: Image = sheets[v]
		img.save_png("%s/%s_%s.png" % [_out, _prefix, v])
		# The brief asks for fp_hip / fp_ads / fp_reload, the tool's own history
		# uses ingame_*; write both so neither set of references goes stale.
		img.save_png("%s/fp_%s.png" % [_out, v])
	print("INGAME done")
	quit()

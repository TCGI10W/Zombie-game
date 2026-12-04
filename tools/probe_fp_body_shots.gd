extends SceneTree
## Windowed verification shots of the player's own body / first-person arms.
##
## godot --path . --resolution 1280x720 -s tools/probe_fp_body_shots.gd -- --out=<dir> [--only=a,b]
##
## Drives the REAL player_controller with real input actions in the combat test
## range and saves full-frame PNGs.  An extra "spectator" camera is used for the
## external / third-person frames (the main camera is not moved).

var scene: Node3D
var p: CharacterBody3D
var spec: Camera3D
var _out := "user://fpbody_shots"
var _only: PackedStringArray = PackedStringArray()


func _initialize() -> void:
	_run.call_deferred()


func _arg(key: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % key):
			return a.substr(key.length() + 3)
	return def


func _want(tag: String) -> bool:
	return _only.is_empty() or _only.has(tag)


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _secs(t: float) -> void:
	await create_timer(t).timeout


func _grab(tag: String) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	img.convert(Image.FORMAT_RGBA8)
	var path := "%s/%s.png" % [_out, tag]
	img.save_png(path)
	print("SHOT ", path)


func _release_all() -> void:
	for a in ["move_forward", "move_back", "move_left", "move_right", "sprint", "crouch", "jump", "aim", "fire"]:
		if InputMap.has_action(a):
			Input.action_release(a)


func _use_main() -> void:
	if is_instance_valid(spec):
		spec.current = false
	(p.get("camera") as Camera3D).current = true


func _use_spec(pos: Vector3, look_at: Vector3, fov: float = 60.0) -> void:
	if not is_instance_valid(spec):
		spec = Camera3D.new()
		spec.name = "Spectator"
		spec.near = 0.02
		spec.far = 200.0
		scene.add_child(spec)
	spec.fov = fov
	spec.global_position = pos
	spec.look_at(look_at, Vector3.UP)
	spec.current = true


## Spectator camera placed relative to the player's own frame, so the shot
## still frames the body after the player has run somewhere.
func _spec_rel(offset: Vector3, aim_h: float = 0.9, fov: float = 55.0) -> void:
	var b: Basis = p.global_transform.basis
	var base: Vector3 = p.global_position
	_use_spec(base + b * offset, base + Vector3(0.0, aim_h, 0.0), fov)


func _pitch(deg: float) -> void:
	(p.get("head_pivot") as Node3D).rotation.x = deg_to_rad(deg)


## Crouch is a toggle, so an earlier tag can leave the player squatting.
func _ensure_standing() -> void:
	if not bool(p.get("is_crouching")):
		return
	Input.action_press("crouch")
	await _frames(3)
	Input.action_release("crouch")
	await _secs(0.7)


func _body_tri() -> void:
	var fb: Node = p.get("fp_body")
	if fb == null:
		print("BODY fp_body missing")
		return
	var d: Dictionary = fb.call("triangle_counts")
	print("BODY triangles visible=%d shadow=%d" % [int(d["visible"]), int(d["shadow"])])


func _run() -> void:
	_out = _arg("out", _out)
	DirAccess.make_dir_recursive_absolute(_out)
	var only := _arg("only", "")
	if only != "":
		_only = PackedStringArray(only.split(","))
	root.size = Vector2i(1280, 720)
	scene = (load("res://scenes/combat_test_range.tscn") as PackedScene).instantiate() as Node3D
	root.add_child(scene)
	current_scene = scene
	# The range's sun has shadows off by default; the player's own shadow is
	# one of the things being verified, so turn them on.
	for n in scene.find_children("*", "DirectionalLight3D", true, false):
		(n as DirectionalLight3D).shadow_enabled = true
	p = (load("res://scripts/player/player_controller.gd") as GDScript).new() as CharacterBody3D
	p.name = "Player"
	p.position = Vector3(0, 0.1, 2)
	scene.add_child(p)
	await _frames(60)
	_body_tri()

	if _want("stand_fwd"):
		_use_main()
		_pitch(0.0)
		await _frames(20)
		await _grab("stand_fwd")

	if _want("look_down"):
		_use_main()
		_pitch(-78.0)
		await _frames(30)
		await _grab("look_down")
		_pitch(-55.0)
		await _frames(20)
		await _grab("look_down_55")

	if _want("shadow"):
		_pitch(-30.0)
		await _frames(20)
		await _grab("shadow_fp")
		_spec_rel(Vector3(2.4, 1.4, 1.2), 0.7, 60.0)
		await _frames(8)
		await _grab("shadow_ext")
		_use_main()

	if _want("walk"):
		_pitch(-35.0)
		Input.action_press("move_forward")
		await _secs(1.2)
		await _grab("walk_down")
		_spec_rel(Vector3(2.6, 0.9, 0.6), 0.9, 55.0)
		await _frames(6)
		await _grab("walk_ext")
		_use_main()
		_release_all()
		await _secs(0.8)

	if _want("sprint"):
		_pitch(-30.0)
		Input.action_press("move_forward")
		Input.action_press("sprint")
		await _secs(1.4)
		print("STATE sprint=%s tac=%s speed=%.2f" % [p.get("is_sprinting"), p.get("is_tac_sprinting"), (p.get("velocity") as Vector3).length()])
		await _grab("sprint_fp")
		_spec_rel(Vector3(2.6, 0.9, 0.6), 0.9, 55.0)
		await _frames(4)
		await _grab("sprint_ext")
		_use_main()
		_release_all()
		await _secs(0.8)

	if _want("crouch"):
		_pitch(-45.0)
		Input.action_press("crouch")
		await _frames(4)
		Input.action_release("crouch")
		await _secs(0.9)
		print("STATE crouch=%s" % p.get("is_crouching"))
		await _grab("crouch_fp")
		_spec_rel(Vector3(2.2, 0.6, 0.4), 0.7, 55.0)
		await _frames(6)
		await _grab("crouch_ext")
		_use_main()
		Input.action_press("crouch")
		await _frames(3)
		Input.action_release("crouch")
		await _secs(0.6)

	if _want("slide"):
		_pitch(-30.0)
		Input.action_press("move_forward")
		Input.action_press("sprint")
		await _secs(1.2)
		Input.action_press("crouch")
		await _frames(3)
		Input.action_release("crouch")
		await _secs(0.28)
		print("STATE slide=%s crouch=%s speed=%.2f" % [p.get("is_sliding"), p.get("is_crouching"), (p.get("velocity") as Vector3).length()])
		await _grab("slide_fp")
		_spec_rel(Vector3(2.4, 0.5, 0.4), 0.5, 55.0)
		await _frames(3)
		await _grab("slide_ext")
		_use_main()
		_release_all()
		await _secs(1.0)

	if _want("reload"):
		_use_main()
		await _ensure_standing()
		_pitch(-8.0)
		await _secs(0.4)
		var mags: Dictionary = p.get("mag_ammo")
		var wid := String(p.call("get_current_weapon_id"))
		mags[wid] = 0
		p.call("_start_reload")
		var rt := float(p.get("reload_total"))
		print("RELOAD total=%.2f crouch=%s" % [rt, p.get("is_crouching")])
		await _secs(rt * 0.24)
		await _grab("reload_24")
		_spec_rel(Vector3(1.3, 1.25, -0.9), 1.15, 50.0)
		await _frames(2)
		await _grab("reload_24_ext")
		_use_main()
		await _secs(rt * 0.20)
		await _grab("reload_44")
		await _secs(rt * 0.22)
		await _grab("reload_66")
		await _secs(rt * 0.30)
		await _grab("reload_96")

	if _want("third_person"):
		_spec_rel(Vector3(2.4, 0.9, 1.0), 1.0, 55.0)
		await _frames(10)
		await _grab("third_person")
		_use_main()

	_release_all()
	print("PROBE done")
	quit()

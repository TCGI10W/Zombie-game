extends SceneTree
## Headless movement probe: drives the real player_controller through walk,
## run, crouch, slide, jump and a mantle, and checks every frame for script
## errors and NaN / infinite transforms on the player, the body skeleton and
## the first-person arms.
##
## godot --headless --path . -s tools/probe_movement_headless.gd

var scene: Node3D
var p: CharacterBody3D
var _nan: int = 0
var _worst: String = ""
var _frames: int = 0
var _max_y: float = -1000.0
var _saw_mantle: bool = false
var _saw_air: bool = false
var _saw_slide: bool = false


func _initialize() -> void:
	_run.call_deferred()


func _bad(v: Vector3) -> bool:
	return is_nan(v.x) or is_nan(v.y) or is_nan(v.z) or is_inf(v.x) or is_inf(v.y) or is_inf(v.z)


func _check(tag: String) -> void:
	_frames += 1
	_max_y = maxf(_max_y, p.global_position.y)
	_saw_mantle = _saw_mantle or bool(p.get("_mantle_active"))
	_saw_air = _saw_air or not p.is_on_floor()
	_saw_slide = _saw_slide or bool(p.get("is_sliding"))
	if _bad(p.global_position) or _bad(p.global_basis.x) or _bad(p.global_basis.z):
		_nan += 1
		_worst = "%s player transform" % tag
		return
	var fb: Node = p.get("fp_body")
	if fb != null and fb.get("skeleton") != null:
		var sk: Skeleton3D = fb.get("skeleton")
		for i in sk.get_bone_count():
			var o: Vector3 = sk.get_bone_global_pose(i).origin
			if _bad(o):
				_nan += 1
				_worst = "%s bone %s" % [tag, sk.get_bone_name(i)]
				return
	var arms: Node = p.get("fp_arms")
	if arms != null:
		for n in arms.find_children("*", "Node3D", true, false):
			if _bad((n as Node3D).global_position):
				_nan += 1
				_worst = "%s fp_arms %s" % [tag, n.name]
				return


func _secs(t: float, tag: String) -> void:
	var n := int(ceil(t * 60.0))
	for i in n:
		await physics_frame
		_check(tag)


func _release() -> void:
	for a in ["move_forward", "move_back", "move_left", "move_right", "sprint", "crouch", "jump"]:
		if InputMap.has_action(a):
			Input.action_release(a)


## Crouch is a toggle and a slide leaves the player squatting, so drive it to a
## known state instead of assuming what the last press did.
func _set_crouch(want: bool) -> void:
	for i in 4:
		if bool(p.get("is_crouching")) == want:
			return
		Input.action_press("crouch")
		await _secs(0.05, "crouchset")
		Input.action_release("crouch")
		await _secs(0.45, "crouchset")


func _report(tag: String) -> void:
	print("STATE %-10s speed=%.2f crouch=%s sprint=%s slide=%s air=%s mantle=%s max_y=%.2f saw[air=%s slide=%s mantle=%s] nan=%d" % [
		tag, (p.get("velocity") as Vector3).length(), p.get("is_crouching"),
		p.get("is_sprinting"), p.get("is_sliding"), not p.is_on_floor(),
		p.get("_mantle_active"), _max_y, _saw_air, _saw_slide, _saw_mantle, _nan])
	_max_y = -1000.0
	_saw_air = false
	_saw_slide = false
	_saw_mantle = false


func _run() -> void:
	scene = (load("res://scenes/combat_test_range.tscn") as PackedScene).instantiate() as Node3D
	root.add_child(scene)
	current_scene = scene
	p = (load("res://scripts/player/player_controller.gd") as GDScript).new() as CharacterBody3D
	p.name = "Player"
	p.position = Vector3(0, 0.1, 6)
	scene.add_child(p)
	await _secs(0.8, "spawn")
	_report("idle")

	Input.action_press("move_forward")
	await _secs(1.0, "walk")
	_report("walk")
	Input.action_press("sprint")
	await _secs(1.2, "run")
	_report("run")
	Input.action_press("crouch")
	await _secs(0.1, "slide")
	Input.action_release("crouch")
	await _secs(0.25, "slide")
	_report("slide")
	await _secs(1.2, "settle")
	_report("settle")
	_release()
	await _secs(0.6, "stop")
	_report("stop")

	await _set_crouch(false)
	Input.action_press("move_forward")
	await _secs(0.5, "crouchwalk")
	await _set_crouch(true)
	await _secs(0.6, "crouch")
	_report("crouch")
	await _set_crouch(false)
	await _secs(0.5, "uncrouch")
	_report("standing")
	_release()

	# Jump in the open.  Pressing jump while crouched only stands the player up,
	# so the stance has to be settled first or this measures nothing.
	await _set_crouch(false)
	Input.action_press("jump")
	await _secs(0.05, "jump")
	Input.action_release("jump")
	await _secs(0.9, "jump")
	_report("jump")

	# Mantle: a crate straight ahead, walked into from close range.
	var box := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var bm := BoxShape3D.new()
	bm.size = Vector3(3.0, 1.0, 1.2)
	cs.shape = bm
	box.add_child(cs)
	box.position = Vector3(0, 0.5, -2.0)
	scene.add_child(box)
	p.global_position = Vector3(0, 0.1, -0.45)
	p.velocity = Vector3.ZERO
	await _secs(0.4, "reposition")
	Input.action_press("move_forward")
	await _secs(0.12, "approach")
	Input.action_press("jump")
	await _secs(0.2, "mantle")
	_report("mantle")
	Input.action_release("jump")
	await _secs(1.0, "after")
	_report("after")
	_release()

	print("FRAMES %d  NAN %d  WORST %s" % [_frames, _nan, _worst if _worst != "" else "none"])
	print("PROBE done")
	quit()

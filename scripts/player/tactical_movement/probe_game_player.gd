# Headless test of the game player (player_controller.gd) in the tactical test range:
# Godot --headless --path . -s res://scripts/player/tactical_movement/probe_game_player.gd --fixed-fps 60
# (back up user://dead_protocol_save.cfg and run_save.cfg around runs)
extends SceneTree
# Drops the real game player (player_controller.gd) into the tactical test range.

var p: CharacterBody3D
var fails := 0
var tac_events: Array = []
var land_events: Array = []
var steps := 0


func _initialize() -> void:
	var gs := root.get_node("GameState")
	gs.set("sprint_mode", 0)
	gs.set("crouch_mode", 1)
	var scene := (load("res://scenes/tactical_movement_test.tscn") as PackedScene).instantiate()
	var old := scene.get_node("Player")
	scene.remove_child(old)
	old.free()
	scene.set_script(null)
	p = CharacterBody3D.new()
	p.set_script(load("res://scripts/player/player_controller.gd"))
	p.name = "Player"
	scene.add_child(p)
	root.add_child(scene)
	current_scene = scene
	p.connect("tac_sprint_changed", func(a: bool) -> void: tac_events.append(a))
	p.connect("landed", func(s: float) -> void: land_events.append(s))
	p.connect("footstep_triggered", func(_i: float) -> void: steps += 1)
	_run.call_deferred()


func f(n: int) -> void:
	for i in n:
		await physics_frame


func press(a: String) -> void:
	Input.action_press(a)


func rel(a: String) -> void:
	Input.action_release(a)


func rel_all() -> void:
	for a: String in ["move_forward", "move_back", "move_left", "move_right", "sprint", "jump", "crouch"]:
		Input.action_release(a)


func hs() -> float:
	return Vector2(p.velocity.x, p.velocity.z).length()


func b(n: String) -> bool:
	return bool(p.get(n))


func cap_h() -> float:
	return float((p.get("capsule") as CapsuleShape3D).height)


func check(label: String, ok: bool, info: String) -> void:
	print(("PASS " if ok else "FAIL ") + label + "  " + info)
	if not ok:
		fails += 1


func spawn(pos: Vector3) -> void:
	rel_all()
	await f(2)
	p.call("_reset_for_respawn", pos, 0.0)
	p.rotation = Vector3.ZERO
	p.set("stamina", 1.0)
	await f(20)


func _run() -> void:
	await f(5)
	root.get_node("GameState").set("crouch_mode", 1)
	root.get_node("GameState").set("sprint_mode", 0)
	await spawn(Vector3(0, 0, 14))
	var walk_base := float(p.get("base_move_speed"))
	press("move_forward")
	await f(60)
	var walk := hs()
	check("walk speed", walk > 4.0 and walk < 5.6, "%.3f (base %.2f)" % [walk, walk_base])
	check("footsteps fire", steps > 0, str(steps))
	press("sprint")
	await f(45)
	check("sprint = walk*6.8/4.8", absf(hs() / walk - 6.8 / 4.8) < 0.02 and b("is_sprinting"), "%.3f" % hs())
	var cam := p.get("camera") as Camera3D
	var base_fov := float(p.get("base_fov"))
	check("sprint fov +5", absf(cam.fov - base_fov - 5.0) < 0.3, "%.2f base %.1f" % [cam.fov, base_fov])
	press("move_right")
	await f(5)
	check("sprint at 45 deg", b("is_sprinting"), "")
	rel("move_right")
	rel("move_forward")
	press("move_right")
	await f(5)
	check("no sprint sideways", not b("is_sprinting"), "")
	rel("move_right")
	press("move_forward")
	await f(10)
	p.set("stamina", 1.0)
	rel("sprint"); await f(2); press("sprint"); await f(2); rel("sprint"); await f(2); press("sprint")
	await f(30)
	check("tac sprint = walk*8.4/4.8", b("is_tac_sprinting") and absf(hs() / walk - 1.75) < 0.02 and tac_events == [true], "%.3f %s fov %.1f" % [hs(), str(tac_events), cam.fov])
	var t := 0
	while b("is_tac_sprinting") and t < 400:
		await f(1)
		t += 1
	check("tac lasts 2.4s", absf((t + 31) / 60.0 - 2.4) < 0.08 and b("is_sprinting") and tac_events == [true, false], "%.2fs" % ((t + 31) / 60.0))
	rel("sprint"); await f(2); press("sprint"); await f(2); rel("sprint"); await f(2); press("sprint")
	await f(5)
	check("tac recharging", not b("is_tac_sprinting") and b("is_sprinting"), "")

	# slide
	await spawn(Vector3(0, 0, 14))
	press("move_forward"); press("sprint")
	await f(50)
	p.set("stamina", 1.0)
	var pre := hs()
	press("crouch")
	await f(2)
	check("slide entry +1.8", b("is_sliding") and absf(hs() - (pre + 1.8)) < 0.2, "%.2f -> %.2f" % [pre, hs()])
	t = 2
	while b("is_sliding") and t < 300:
		await f(1)
		t += 1
	check("slide decays into crouch ~0.85s", b("is_crouching") and absf(t / 60.0 - 0.85) < 0.07 and absf(hs() - walk * 2.6 / 4.8) < 0.15, "%.2fs %.2f" % [t / 60.0, hs()])

	# slide cancel
	await spawn(Vector3(0, 0, 14))
	press("move_forward"); press("sprint")
	await f(50)
	press("crouch")
	await f(12)
	press("jump")
	await f(3)
	check("slide-cancel to sprint, no jump", not b("is_sliding") and b("is_sprinting") and p.velocity.y < 0.5, "sprint %s vy %.2f" % [b("is_sprinting"), p.velocity.y])
	await f(12)
	check("cancel stands quickly", cap_h() > 1.7, "h %.2f" % cap_h())

	# downhill slide
	await spawn(Vector3(-10, 3.0, 3.6))
	press("move_forward"); press("sprint")
	while p.global_position.z > 0.7:
		await f(1)
	press("crouch")
	await f(2)
	var max_s := 0.0
	t = 0
	while b("is_sliding") and t < 240:
		await f(1)
		t += 1
		max_s = maxf(max_s, hs())
	check("downhill slide gains to 11.5", max_s > 10.5 and max_s <= 11.52, "max %.2f end z %.1f" % [max_s, p.global_position.z])

	# mantle by sprinting into the ledge
	await spawn(Vector3(10, 0, 0))
	press("move_forward"); press("sprint")
	t = 0
	while not b("_mantle_active") and t < 120:
		await f(1)
		t += 1
	var mt := 0
	while b("_mantle_active") and mt < 120:
		await f(1)
		mt += 1
	rel_all()
	await f(20)
	check("sprint-mantle onto 1.4m ledge", absf(p.global_position.y - 1.4) < 0.06 and p.global_position.z < -4.6, "pos %s %.2fs" % [str(p.global_position), mt / 60.0])

	# coyote
	await spawn(Vector3(20, 1.0, 1.5))
	press("move_forward")
	t = 0
	while p.is_on_floor() and t < 200:
		await f(1)
		t += 1
	await f(4)
	press("jump")
	await f(2)
	check("coyote jump", p.velocity.y > 3.5, "vy %.2f" % p.velocity.y)
	await spawn(Vector3(20, 1.0, 1.5))
	press("move_forward")
	while p.is_on_floor():
		await f(1)
	await f(12)
	press("jump")
	await f(2)
	check("no jump after coyote", p.velocity.y < 0.0, "vy %.2f" % p.velocity.y)

	# jump buffer
	await spawn(Vector3(0, 0, 14))
	land_events.clear()
	press("jump"); await f(2); rel("jump")
	while not (p.velocity.y < 0.0 and p.global_position.y < 0.3):
		await f(1)
	var airborne := not p.is_on_floor()
	press("jump")
	t = 0
	while p.velocity.y < 3.0 and t < 30:
		await f(1)
		t += 1
	check("jump buffer", airborne and t <= 8 and land_events.size() == 1, "frames %d lands %d" % [t, land_events.size()])

	# ceiling
	await spawn(Vector3(-25, 0, 0))
	press("move_forward"); press("crouch")
	while p.global_position.z > -5.0:
		await f(1)
	rel("move_forward"); rel("crouch")
	await f(30)
	check("ceiling blocks stand", b("is_crouching") and cap_h() < 1.05, "h %.2f" % cap_h())
	press("move_forward")
	while p.global_position.z > -8.5:
		await f(1)
	await f(30)
	check("stands after ceiling", not b("is_crouching") and cap_h() > 1.75, "h %.2f crouching %s can_stand %s z %.2f" % [cap_h(), b("is_crouching"), p.call("_can_stand_up"), p.global_position.z])

	rel_all()
	print("RESULT fails=%d" % fails)
	quit(1 if fails > 0 else 0)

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
	for a: String in ["move_forward", "move_back", "move_left", "move_right", "sprint", "jump", "crouch", "prone"]:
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
	check("walk speed", walk > 3.6 and walk < 4.7, "%.3f (base %.2f)" % [walk, walk_base])
	check("footsteps fire", steps > 0, str(steps))
	press("sprint")
	await f(45)
	check("sprint = walk*1.52", absf(hs() / walk - 1.52) < 0.02 and b("is_sprinting"), "%.3f" % hs())
	var cam := p.get("camera") as Camera3D
	var base_fov := float(p.get("base_fov"))
	check("sprint fov +3.5", absf(cam.fov - base_fov - 3.5) < 0.3, "%.2f base %.1f" % [cam.fov, base_fov])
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
	await f(35)
	check("tac sprint = walk*1.86", b("is_tac_sprinting") and absf(hs() / walk - 1.86) < 0.02 and tac_events == [true], "%.3f %s fov %.1f" % [hs(), str(tac_events), cam.fov])
	var t := 0
	while b("is_tac_sprinting") and t < 400:
		await f(1)
		t += 1
	check("tac lasts 2.4s", absf((t + 36) / 60.0 - 2.4) < 0.08 and b("is_sprinting") and tac_events == [true, false], "%.2fs" % ((t + 36) / 60.0))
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
	check("slide entry +0.45", b("is_sliding") and absf(hs() - minf(pre + 0.45, 9.2)) < 0.25, "%.2f -> %.2f" % [pre, hs()])
	t = 2
	while b("is_sliding") and t < 300:
		await f(1)
		t += 1
	check("slide decays into crouch ~0.72s", b("is_crouching") and absf(t / 60.0 - 0.72) < 0.08 and absf(hs() - walk * 0.52) < 0.15, "%.2fs %.2f" % [t / 60.0, hs()])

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
	check("downhill slide gains toward 9.2", max_s > 8.0 and max_s <= 9.25, "max %.2f end z %.1f" % [max_s, p.global_position.z])

	# mantle by sprinting into the ledge and pressing jump
	await spawn(Vector3(10, 0, 0))
	press("move_forward"); press("sprint")
	t = 0
	while not b("_mantle_active") and t < 150:
		if p.global_position.z < -3.2:
			press("jump")
		await f(1)
		t += 1
	rel("jump")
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

	# directional gait (forward > strafe ~0.84 > backpedal ~0.70)
	await spawn(Vector3(0, 0, 14))
	press("move_right")
	await f(40)
	var strafe_s := hs()
	rel("move_right")
	await f(20)
	press("move_back")
	await f(40)
	var back_s := hs()
	check("directional gait strafe & backpedal", strafe_s < walk * 0.88 and strafe_s > walk * 0.78 and back_s < strafe_s * 0.90 and back_s > walk * 0.64,
		"walk %.2f strafe %.2f back %.2f" % [walk, strafe_s, back_s])

	# pivot-plant reversal braking
	await spawn(Vector3(0, 0, 14))
	press("move_forward"); press("sprint")
	await f(45)
	rel("move_forward"); rel("sprint")
	press("move_back")
	await f(14)
	check("pivot-plant reversal braking", -p.velocity.z < 0.5, "vz after 0.23s = %.2f" % p.velocity.z)

	# realistic jump height + consecutive fatigue + ballistic air control + landing slow
	await spawn(Vector3(0, 0, 14))
	press("jump"); await f(2); rel("jump")
	var peak_y := 0.0
	while not p.is_on_floor():
		await f(1)
		peak_y = maxf(peak_y, p.global_position.y)
	check("realistic jump height ~0.48m", peak_y > 0.42 and peak_y < 0.56, "peak %.3f" % peak_y)

	await spawn(Vector3(0, 0, 14))
	press("jump"); await f(2); var vy1 := p.velocity.y; rel("jump")
	while not p.is_on_floor():
		await f(1)
	await f(2)
	press("jump"); await f(2); var vy2 := p.velocity.y; rel("jump")
	check("consecutive jump fatigue", vy1 > 3.5 and vy2 < vy1 * 0.90, "vy1 %.2f -> vy2 %.2f" % [vy1, vy2])

	await spawn(Vector3(0, 0, 14))
	press("move_forward"); press("sprint")
	await f(45)
	var takeoff_s := hs()
	press("jump"); await f(2); rel("jump")
	rel("sprint"); press("move_right")
	var peak_air_s := takeoff_s
	while not p.is_on_floor():
		await f(1)
		peak_air_s = maxf(peak_air_s, hs())
	check("ballistic air control no speed gain", peak_air_s <= takeoff_s + 0.1, "takeoff %.2f peak %.2f" % [takeoff_s, peak_air_s])

	await spawn(Vector3(0, 0, 14))
	press("move_forward")
	await f(35)
	land_events.clear()
	press("jump"); await f(2); rel("jump")
	while land_events.size() == 0:
		await f(1)
	await f(3)
	var slow_s := hs()
	await f(24)
	var rec_s := hs()
	check("landing knee compression slow then recovers", slow_s < walk * 0.92 and rec_s > slow_s + 0.25, "slow %.2f -> rec %.2f" % [slow_s, rec_s])

	# BF6 crouch-sprint (hold crouch + sprint in crouch_mode=1)
	await spawn(Vector3(0, 0, 14))
	press("crouch"); press("move_forward"); press("sprint")
	await f(45)
	check("BF6 crouch-sprint", b("is_crouch_sprinting") and not b("is_sprinting") and cap_h() > 1.05 and cap_h() < 1.25 and absf(hs() - walk * 0.98) < 0.2,
		"cs %s h %.2f spd %.2f" % [b("is_crouch_sprinting"), cap_h(), hs()])

	# Prone: dedicated action + crawl speed + spread reduction + hold-crouch-to-prone + ceiling block
	await spawn(Vector3(0, 0, 14))
	var stand_sp := float(p.call("current_spread_deg"))
	press("prone"); await f(2); rel("prone")
	await f(40)
	var head_node := p.get("head_pivot") as Node3D
	var prone_sp := float(p.call("current_spread_deg"))
	press("move_forward")
	await f(45)
	var crawl_s := hs()
	check("prone stance, crawl & spread", b("is_prone") and cap_h() < 0.85 and head_node.position.y < 0.50 and absf(crawl_s - walk * 0.28) < 0.15 and prone_sp < stand_sp * 0.72,
		"h %.2f head %.2f spd %.2f sp %.2f/%.2f" % [cap_h(), head_node.position.y, crawl_s, prone_sp, stand_sp])

	# Hold-crouch to prone under toggle crouch (crouch_mode == 0)
	root.get_node("GameState").set("crouch_mode", 0)
	await spawn(Vector3(0, 0, 14))
	press("crouch")
	await f(22)
	rel("crouch")
	await f(20)
	check("hold crouch enters prone in toggle mode", b("is_prone") and cap_h() < 0.85, "prone %s h %.2f" % [b("is_prone"), cap_h()])

	# Ceiling blocks rising to stand from prone (rises only to crouch under 1.4m ceiling)
	await spawn(Vector3(-25, 0, -5))
	press("prone"); await f(2); rel("prone")
	await f(25)
	press("jump"); await f(2); rel("jump")
	await f(30)
	check("ceiling caps prone rise at crouch", not b("is_prone") and b("is_crouching") and cap_h() < 1.05, "prone %s crouch %s h %.2f" % [b("is_prone"), b("is_crouching"), cap_h()])
	root.get_node("GameState").set("crouch_mode", 1)

	# Combat dive -> prone + level camera horizon
	await spawn(Vector3(0, 0, 14))
	press("move_forward"); press("sprint")
	await f(45)
	press("prone"); await f(2); rel("prone")
	rel("move_forward"); rel("sprint")
	await f(3)
	var diving_started := b("is_diving") and p.velocity.y > 0.5
	t = 0
	while b("is_diving") and t < 75:
		await f(1)
		t += 1
	await f(60)
	var roll_err := rad_to_deg(asin(clampf(cam.global_basis.x.y, -1.0, 1.0)))
	check("combat dive -> prone & level horizon", diving_started and not b("is_diving") and b("is_prone") and p.is_on_floor() and absf(roll_err) < 0.7 and absf(cam.rotation.z) < 0.02,
		"dived %s prone %s roll %.3f" % [diving_started, b("is_prone"), roll_err])

	rel_all()
	print("RESULT fails=%d" % fails)
	quit(1 if fails > 0 else 0)

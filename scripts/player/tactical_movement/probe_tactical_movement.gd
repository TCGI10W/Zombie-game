# Headless test: Godot --headless --path . -s res://scripts/player/tactical_movement/probe_tactical_movement.gd --fixed-fps 60
# (back up user://dead_protocol_save.cfg and run_save.cfg around runs)
extends SceneTree

var p: TacticalPlayerMovement
var fails := 0
var tac_events: Array = []
var land_events: Array = []
var steps := 0


func _initialize() -> void:
	var scene := (load("res://scenes/tactical_movement_test.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	p = scene.get_node("Player") as TacticalPlayerMovement
	p.tac_sprint_changed.connect(func(a: bool) -> void: tac_events.append(a))
	p.landed.connect(func(s: float) -> void: land_events.append(s))
	p.footstep_triggered.connect(func(_i: float) -> void: steps += 1)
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


func check(label: String, ok: bool, info: String) -> void:
	print(("PASS " if ok else "FAIL ") + label + "  " + info)
	if not ok:
		fails += 1


func spawn(pos: Vector3) -> void:
	rel_all()
	await f(2)
	p.reset_movement(pos, 0.0)
	await f(20)


func _run() -> void:
	await f(5)
	# --- walk / sprint / tac sprint
	await spawn(Vector3(0, 0, 14))
	press("move_forward")
	await f(60)
	check("walk speed", absf(p.get_horizontal_speed() - 4.2) < 0.05 and p.state == p.MoveState.WALK, "%.3f %s" % [p.get_horizontal_speed(), p.get_state_name()])
	check("footsteps fire", steps > 0, str(steps))
	press("sprint")
	await f(45)
	check("sprint speed", absf(p.get_horizontal_speed() - 6.38) < 0.05 and p.state == p.MoveState.SPRINT, "%.3f %s fov %.2f" % [p.get_horizontal_speed(), p.get_state_name(), p.camera.fov])
	check("sprint fov ~78.5", p.camera.fov > 78.0 and p.camera.fov < 79.2, "%.2f" % p.camera.fov)
	press("move_right")  # 45 deg diagonal still sprints
	await f(5)
	check("sprint at 45 deg", p.state == p.MoveState.SPRINT, p.get_state_name())
	rel("move_right")
	rel("move_forward")
	press("move_right")  # pure strafe: no sprint
	await f(5)
	check("no sprint sideways", p.state == p.MoveState.WALK, p.get_state_name())
	rel("move_right")
	press("move_forward")
	await f(10)
	rel("sprint"); await f(2); press("sprint"); await f(2); rel("sprint"); await f(2); press("sprint")
	await f(40)
	check("tac sprint", p.state == p.MoveState.TAC_SPRINT and absf(p.get_horizontal_speed() - 7.81) < 0.05 and tac_events == [true], "%s %.3f %s fov %.1f" % [p.get_state_name(), p.get_horizontal_speed(), str(tac_events), p.camera.fov])
	var t := 0
	while p.state == p.MoveState.TAC_SPRINT and t < 400:
		await f(1)
		t += 1
	check("tac lasts 2.4s", absf((t + 41) / 60.0 - 2.4) < 0.08 and p.state == p.MoveState.SPRINT and tac_events == [true, false], "%.2fs %s %s" % [(t + 41) / 60.0, p.get_state_name(), str(tac_events)])
	rel("sprint"); await f(2); press("sprint"); await f(2); rel("sprint"); await f(2); press("sprint")
	await f(5)
	check("tac recharging", p.state == p.MoveState.SPRINT, p.get_state_name())

	# --- slide boost + decay
	await spawn(Vector3(0, 0, 14))
	press("move_forward"); press("sprint")
	await f(50)
	var pre := p.get_horizontal_speed()
	press("crouch")
	await f(1)
	check("slide entry boost", p.state == p.MoveState.SLIDE and absf(p.get_horizontal_speed() - (pre + 0.45)) < 0.2, "%.2f -> %.2f %s" % [pre, p.get_horizontal_speed(), p.get_state_name()])
	await f(15)
	check("slide roll", p.camera_tilt.rotation_degrees.z < -3.0, "%.2f" % p.camera_tilt.rotation_degrees.z)
	t = 16
	while p.state == p.MoveState.SLIDE and t < 300:
		await f(1)
		t += 1
	check("slide decays into crouch ~0.72s", p.state == p.MoveState.CROUCH and absf(t / 60.0 - 0.72) < 0.07 and absf(p.get_horizontal_speed() - 2.18) < 0.1, "%.2fs %.2f %s" % [t / 60.0, p.get_horizontal_speed(), p.get_state_name()])

	# --- slide cancel
	await spawn(Vector3(0, 0, 14))
	press("move_forward"); press("sprint")
	await f(50)
	press("crouch")
	await f(12)
	press("jump")
	await f(1)
	check("slide-cancel to sprint", p.state == p.MoveState.SPRINT and p.velocity.y < 0.5, "%s vy %.2f" % [p.get_state_name(), p.velocity.y])
	await f(12)
	check("cancel stands quickly", float(p.collision.shape.get("height")) > 1.7 and p.head_pivot.position.y > 1.55 and p.is_on_floor(), "h %.2f head %.2f" % [float(p.collision.shape.get("height")), p.head_pivot.position.y])

	# --- downhill slide
	await spawn(Vector3(-10, 3.0, 3.6))
	press("move_forward"); press("sprint")
	while p.global_position.z > 0.7:
		await f(1)
	press("crouch")
	await f(1)
	var max_s := 0.0
	var went_air := false
	t = 0
	while p.state == p.MoveState.SLIDE and t < 240:
		await f(1)
		t += 1
		max_s = maxf(max_s, p.get_horizontal_speed())
		if p.global_position.z > -10.5 and p.state == p.MoveState.AIR:
			went_air = true
	check("downhill slide accelerates to cap", max_s > 8.0 and max_s <= 9.201 and not went_air, "max %.2f air %s end %s z %.1f" % [max_s, went_air, p.get_state_name(), p.global_position.z])

	# --- ballistic air control (no Source air-strafe speed gain)
	await spawn(Vector3(0, 0, 14))
	press("move_forward"); press("sprint")
	await f(45)
	var takeoff_s := p.get_horizontal_speed()
	press("jump"); await f(2); rel("jump")
	rel("sprint"); press("move_right")
	var peak_air_s := takeoff_s
	while not p.is_on_floor():
		await f(1)
		peak_air_s = maxf(peak_air_s, p.get_horizontal_speed())
	check("ballistic air control no speed gain", peak_air_s <= takeoff_s + 0.08, "takeoff %.2f peak %.2f" % [takeoff_s, peak_air_s])

	# --- mantle
	await spawn(Vector3(10, 0, 0))
	press("move_forward"); press("sprint")
	t = 0
	while p.state != p.MoveState.MANTLE and t < 120:
		await f(1)
		t += 1
	var mt := 0
	while p.state == p.MoveState.MANTLE and mt < 120:
		await f(1)
		mt += 1
	rel_all()
	await f(10)
	check("mantle onto 1.4m ledge", absf(p.global_position.y - 1.4) < 0.05 and p.global_position.z < -4.6 and p.is_on_floor(), "pos %s took %.2fs" % [str(p.global_position), mt / 60.0])

	# --- coyote time
	await spawn(Vector3(20, 1.0, 1.5))
	press("move_forward")
	t = 0
	while p.is_on_floor() and t < 200:
		await f(1)
		t += 1
	await f(4)
	press("jump")
	await f(2)
	check("coyote jump (4 frames late)", p.velocity.y > 3.5, "vy %.2f" % p.velocity.y)
	await spawn(Vector3(20, 1.0, 1.5))
	press("move_forward")
	while p.is_on_floor():
		await f(1)
	await f(12)
	press("jump")
	await f(2)
	check("no jump after coyote expired", p.velocity.y < 0.0, "vy %.2f" % p.velocity.y)

	# --- jump buffer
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
	check("jump buffer", airborne and t <= 8 and land_events.size() == 1 and p.velocity.y > 3.0, "frames %d lands %d vy %.2f" % [t, land_events.size(), p.velocity.y])
	check("landed signal speed", land_events.size() > 0 and float(land_events[0]) > 4.0, str(land_events))
	rel("jump")
	while not p.is_on_floor():
		await f(1)
	await f(3)
	press("jump"); await f(2); rel("jump")
	while not (p.velocity.y < 0.0 and p.global_position.y < 0.7):
		await f(1)
	press("jump")
	await f(30)
	check("early press not buffered", p.is_on_floor() and absf(p.velocity.y) < 0.1, "vy %.2f" % p.velocity.y)

	# --- crouch ceiling block
	await spawn(Vector3(-25, 0, 0))
	press("move_forward"); press("crouch")
	while p.global_position.z > -5.0:
		await f(1)
	rel("move_forward"); rel("crouch")
	await f(30)
	check("ceiling blocks stand", p.state == p.MoveState.CROUCH and float(p.collision.shape.get("height")) < 1.05 and p.head_pivot.position.y < 1.0, "%s h %.2f" % [p.get_state_name(), float(p.collision.shape.get("height"))])
	press("move_forward")
	while p.global_position.z > -8.5:
		await f(1)
	await f(30)
	check("stands after ceiling", p.state == p.MoveState.WALK and float(p.collision.shape.get("height")) > 1.75, "%s h %.2f" % [p.get_state_name(), float(p.collision.shape.get("height"))])

	rel_all()
	print("RESULT fails=%d" % fails)
	quit(1 if fails > 0 else 0)

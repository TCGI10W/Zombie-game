# Headless test of the bodycam layer on the real game player:
# Godot --headless --path . -s res://scripts/player/bodycam/probe_bodycam.gd --fixed-fps 60
# (back up user://dead_protocol_save.cfg and run_save.cfg around runs)
extends SceneTree

var p: CharacterBody3D
var fails: int = 0
var scene: Node3D


func _initialize() -> void:
	var gs: Node = root.get_node("GameState")
	gs.set("sprint_mode", 0)
	gs.set("crouch_mode", 1)
	scene = (load("res://scenes/tactical_movement_test.tscn") as PackedScene).instantiate() as Node3D
	var old: Node = scene.get_node("Player")
	scene.remove_child(old)
	old.free()
	scene.set_script(null)
	p = CharacterBody3D.new()
	p.set_script(load("res://scripts/player/player_controller.gd"))
	p.name = "Player"
	scene.add_child(p)
	# Test pads far from the range: floor + a wall ahead (tuck) + a side wall (lean)
	_box(Vector3(60, -0.5, 0), Vector3(30, 1, 30))
	_box(Vector3(60, 1.5, -1.0), Vector3(4, 3, 0.2))
	_box(Vector3(90.35, 1.6, 0), Vector3(0.2, 3, 3))
	root.add_child(scene)
	current_scene = scene
	_run.call_deferred()


func _box(pos: Vector3, size: Vector3) -> void:
	var sb := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	cs.shape = bs
	sb.add_child(cs)
	sb.position = pos
	scene.add_child(sb)


func f(n: int) -> void:
	for i in n:
		await physics_frame


func check(label: String, ok: bool, info: String) -> void:
	print(("PASS " if ok else "FAIL ") + label + "  " + info)
	if not ok:
		fails += 1


func hs() -> float:
	return Vector2(p.velocity.x, p.velocity.z).length()


func spawn(pos: Vector3) -> void:
	for a: String in ["move_forward", "move_back", "move_left", "move_right", "sprint", "jump", "crouch", "aim", "lean_left", "lean_right"]:
		Input.action_release(a)
	await f(2)
	p.call("_reset_for_respawn", pos, 0.0)
	p.rotation = Vector3.ZERO
	(p.get("head_pivot") as Node3D).rotation = Vector3.ZERO
	p.set("stamina", 1.0)
	await f(30)


func deg(r: float) -> float:
	return rad_to_deg(r)


func _run() -> void:
	await f(5)
	var rig := p.get("bodycam_rig") as BodycamCameraRig
	var feel := p.get("bodycam_feel") as BodycamWeaponFeel
	var cam := p.get("camera") as Camera3D
	var head := p.get("head_pivot") as Node3D
	var aim := p.get("aim_ctrl") as WeaponAimController
	check("rig + feel built", rig != null and feel != null, "")
	check("camera under HandheldNoisePivot", cam.get_parent() == rig.noise_pivot and rig.lean_pivot.get_parent() == head,
		str(cam.get_path()))
	check("weapon chain", aim.recoil_pivot != null and aim.recoil_pivot.get_parent() == feel and aim.model != null, "")

	# Ground accel 17.5 m/s^2: 0 -> ~1.75 m/s in 0.1 s
	await spawn(Vector3(60, 0.2, 8))
	Input.action_press("move_forward")
	await f(6)
	var v01: float = hs()
	check("ground accel ~17.5", v01 > 1.3 and v01 < 2.2, "%.2f m/s after 0.1s" % v01)
	await f(60)
	Input.action_release("move_forward")
	await f(6)
	var v_after: float = hs()
	check("ground decel ~22", v_after < 2.6, "%.2f m/s 0.1s after release" % v_after)
	await f(30)

	# Footstep asymmetric roll into the inertia pivot
	Input.action_press("move_forward")
	var max_roll: float = 0.0
	var min_roll: float = 0.0
	for i in 120:
		await f(1)
		var r: float = deg(rig.inertia_pivot.rotation.z)
		max_roll = maxf(max_roll, r)
		min_roll = minf(min_roll, r)
	Input.action_release("move_forward")
	check("footstep roll both feet", max_roll > 0.3 and min_roll < -0.3 and max_roll < 2.5, "%.2f / %.2f deg" % [max_roll, min_roll])

	# Turn inertia: instant 10 deg right turn -> lag clamps at 5.6, then settles
	await spawn(Vector3(60, 0.2, 8))
	p.rotate_y(deg_to_rad(-10.0))
	await f(1)
	var lag: float = deg(rig.inertia_pivot.rotation.y)
	check("inertia lag clamped", lag > 4.2 and lag <= 5.65, "%.2f deg" % lag)
	await f(60)
	check("inertia settles", absf(deg(rig.inertia_pivot.rotation.y)) < 0.05, "%.3f" % deg(rig.inertia_pivot.rotation.y))

	# Free-aim lead & coupled wrist cant in hipfire, shouldered barrel lag & stock cant in ADS
	await spawn(Vector3(60, 0.2, 8))
	p.rotate_y(deg_to_rad(-8.0))
	await f(2)
	var fa_yaw: float = deg(feel.rotation.y)
	var fa_roll: float = deg(feel.rotation.z)
	var sway_yaw: float = deg(aim.sway_pivot.rotation.y)
	check("free-aim lead & wrist cant uncanceled", fa_yaw < -3.0 and absf(fa_roll) > 1.5 and absf(sway_yaw) < 0.01,
		"feel yaw %.2f roll %.2f sway_pivot %.3f" % [fa_yaw, fa_roll, sway_yaw])
	await f(60)
	check("free-aim recenters", absf(deg(feel.rotation.y)) < 0.25 and absf(deg(feel.rotation.z)) < 0.25,
		"yaw %.2f roll %.2f" % [deg(feel.rotation.y), deg(feel.rotation.z)])
	Input.action_press("aim")
	await f(30)
	p.rotate_y(deg_to_rad(-8.0))
	await f(2)
	var ads_yaw: float = deg(feel.rotation.y)
	var ads_roll: float = deg(feel.rotation.z)
	check("ADS shouldered sway & stock cant", ads_yaw > 0.6 and ads_yaw < 2.2 and ads_roll < -0.6 and ads_roll > -2.8,
		"ads yaw %.3f roll %.3f" % [ads_yaw, ads_roll])
	await f(45)
	check("ADS sway settles to exact sight center", absf(deg(feel.rotation.y)) < 0.05 and absf(deg(feel.rotation.z)) < 0.05,
		"ads settled yaw %.3f roll %.3f" % [deg(feel.rotation.y), deg(feel.rotation.z)])
	feel.on_shot_fired(1.0, 1.0)
	rig.on_shot_fired(1.0, 1.0)
	await f(4)
	check("ADS shot impulse alive", absf(deg(feel.rotation.x)) > 0.35 and feel.position.z > 0.002,
		"shot rot.x %.3f z %.4f" % [deg(feel.rotation.x), feel.position.z])
	Input.action_release("aim")
	await f(30)

	# Steady-state strafe roll on camera & weapon (mean over steady frames once dv/dt == 0)
	await spawn(Vector3(60, 0.2, 8))
	Input.action_press("move_right")
	await f(35)
	var sum_cam_roll: float = 0.0
	var sum_gun_roll: float = 0.0
	for i in 30:
		await f(1)
		sum_cam_roll += deg(rig.inertia_pivot.rotation.z)
		sum_gun_roll += deg(feel.rotation.z)
	Input.action_release("move_right")
	var mean_cam_roll: float = sum_cam_roll / 30.0
	var mean_gun_roll: float = sum_gun_roll / 30.0
	check("steady-state strafe roll", mean_cam_roll < -0.8 and mean_gun_roll < -2.0,
		"cam %.2f deg, gun %.2f deg" % [mean_cam_roll, mean_gun_roll])
	await f(45)

	# Handheld noise bounded
	var nmax: float = 0.0
	for i in 120:
		await f(1)
		var nr: Vector3 = rig.noise_pivot.rotation
		nmax = maxf(nmax, maxf(absf(deg(nr.x)), absf(deg(nr.y))))
	check("handheld noise 0.06..1.05 deg", nmax > 0.06 and nmax < 1.05, "%.3f deg" % nmax)

	# Horizon: many turns + steps + lean, then settle -> camera level, camera.rotation ~0
	for i in 240:
		p.rotate_y(deg_to_rad(sin(i * 0.21) * 3.0))
		head.rotation.x = clampf(head.rotation.x + deg_to_rad(cos(i * 0.17) * 1.5), -1.2, 1.2)
		if i == 60:
			Input.action_press("move_forward")
		if i == 120:
			Input.action_press("lean_left")
		if i == 180:
			Input.action_release("lean_left")
			Input.action_release("move_forward")
		await f(1)
	head.rotation.x = 0.0
	await f(120)
	var roll_err: float = deg(asin(clampf(cam.global_basis.x.y, -1.0, 1.0)))
	check("horizon level after turns", absf(roll_err) < 0.7, "roll %.3f deg, cam rot %s" % [roll_err, str(cam.rotation)])
	check("no camera.rotation residual", absf(cam.rotation.x) < 0.005 and absf(cam.rotation.y) < 0.005, str(cam.rotation))

	# Lean in open space: +0.26 m, -10.5 deg roll
	Input.action_press("lean_right")
	await f(45)
	check("lean right full", absf(rig.lean_pivot.position.x - 0.26) < 0.01 and absf(deg(rig.lean_pivot.rotation.z) + 10.5) < 0.3,
		"x %.3f roll %.2f" % [rig.lean_pivot.position.x, deg(rig.lean_pivot.rotation.z)])
	Input.action_press("sprint")
	Input.action_press("move_forward")
	await f(30)
	check("no lean while sprinting", absf(rig.lean_pivot.position.x) < 0.03, "%.3f" % rig.lean_pivot.position.x)
	Input.action_release("sprint")
	Input.action_release("move_forward")
	Input.action_release("lean_right")

	# Wall tuck: wall face at z=-0.9, stand at z=-0.35 -> 0.55 m -> tuck ~0.65
	await spawn(Vector3(60, 0.2, -0.35))
	await f(30)
	check("wall tuck", feel.tuck_factor > 0.45 and feel.tuck_factor < 0.85, "%.2f (dist %.2f)" % [feel.tuck_factor, absf(head.global_position.z + 0.9)])
	await spawn(Vector3(60, 0.2, 8))
	await f(30)
	check("no tuck in the open", feel.tuck_factor < 0.02, "%.3f" % feel.tuck_factor)

	# Stance: optic ADS vs canted laser point-shoot (FOV 76)
	Input.action_press("aim")
	await f(40)
	var optic_fov: float = aim.ads_fov
	Input.action_press("weapon_stance")
	await f(2)
	Input.action_release("weapon_stance")
	await f(40)
	check("canted stance", feel.canted and absf(aim.ads_fov - 76.0) < 0.5 and absf(deg(feel.rotation.z) + 34.0) < 3.0,
		"optic fov %.1f -> %.1f roll %.1f" % [optic_fov, aim.ads_fov, deg(feel.rotation.z)])
	var laser := p.get("tac_laser_beam") as Node3D
	var dot := p.get("tac_laser_dot") as Node3D
	check("canted laser visible", laser != null and laser.visible and dot != null and dot.is_inside_tree(), "")
	feel.toggle_stance()
	await f(40)
	check("optic stance back", not feel.canted and absf(aim.ads_fov - optic_fov) < 0.5, "%.1f" % aim.ads_fov)
	Input.action_release("aim")
	await f(20)

	# Standalone rig: lean clamps against a wall 0.35 m to the right
	var col := Node3D.new()
	col.position = Vector3(90, 1.6, 0)
	scene.add_child(col)
	var srig := BodycamCameraRig.new()
	srig.manage_height = false
	srig.read_lean_input = false
	scene.add_child(srig)
	srig.setup(null, col, null)
	srig.lean_input = 1.0
	await f(60)
	check("standalone lean wall clamp", srig.lean_pivot.position.x > 0.0 and srig.lean_pivot.position.x < 0.15,
		"x %.3f (free 0.26)" % srig.lean_pivot.position.x)
	check("standalone camera fov 84", absf(srig.camera.fov - 84.0) < 0.01, "")

	# Tuning
	var tn := BodycamMovementTuning.new()
	check("yaw sens tuning", tn.yaw_multiplier(BodycamMovementTuning.LookState.TAC_SPRINT) == 0.82 \
		and tn.yaw_multiplier(BodycamMovementTuning.LookState.PRONE) == 0.72 \
		and tn.yaw_multiplier(BodycamMovementTuning.LookState.DIVE) == 0.48 \
		and tn.yaw_multiplier_for(false, true) == 0.65 \
		and tn.yaw_multiplier_for(false, false, true, false) == 0.72 \
		and tn.yaw_multiplier_for(false, false, true, true) == 0.48, "")
	check("directional gait tuning", absf(tn.directional_multiplier(Vector2(1.0, 0.0), false) - 0.84) < 0.01 \
		and absf(tn.directional_multiplier(Vector2(0.0, 1.0), false) - 0.70) < 0.01 \
		and tn.directional_multiplier(Vector2(1.0, -1.0), true) < 0.95, "")

	# Full body: real survivor model under the player
	var model_ps := load("res://assets/models/player_survivor.glb") as PackedScene
	if model_ps != null:
		var body_root := Node3D.new()
		body_root.name = "BodyRoot"
		p.add_child(body_root)
		var m := model_ps.instantiate() as Node3D
		body_root.add_child(m)
		var sk := m.find_children("*", "Skeleton3D", true, false)
		var fb := FullBodyProceduralAnim.new()
		fb.body = p
		fb.collarbone = head
		fb.body_root = body_root
		fb.skeleton = sk[0] as Skeleton3D if sk.size() > 0 else null
		fb.camera_rig = rig
		fb.drive_footsteps = false
		p.add_child(fb)
		var b_ok: bool = fb.skeleton != null and fb._bones[0] >= 0 and fb._bones[1] >= 0 and fb._bones[2] >= 0
		var names: Array[String] = []
		if fb.skeleton != null:
			for i in 3:
				names.append(fb.skeleton.get_bone_name(fb._bones[i]) if fb._bones[i] >= 0 else "?")
		check("full body spine bones", b_ok, str(names))
		var steps: Array[float] = []
		fb.turn_step.connect(func(s: float) -> void: steps.append(s))
		for i in 20:
			p.rotate_y(deg_to_rad(-2.0))
			await f(1)
		check("hips lag then turn-step", steps.size() >= 1 and absf(deg(body_root.rotation.y)) <= 28.01, "steps %d hip %.1f" % [steps.size(), deg(body_root.rotation.y)])
		head.rotation.x = deg_to_rad(-30.0)
		await f(2)
		check("visibility layers", (m.find_children("*", "GeometryInstance3D", true, false).size() > 0), "")
		head.rotation.x = 0.0

	print("RESULT fails=%d" % fails)
	quit(1 if fails > 0 else 0)

extends SceneTree

var fails: int = 0
var aim: WeaponAimController
var cam: Camera3D


func check(name: String, ok: bool, info: String = "") -> void:
	if not ok:
		fails += 1
	print("%s %s %s" % ["PASS" if ok else "FAIL", name, info])


func _initialize() -> void:
	_run.call_deferred()


func step(dt: float, seconds: float) -> void:
	var n: int = int(round(seconds / dt))
	for i in n:
		aim._process(dt)


func _run() -> void:
	# ---- 1. pure spring stability / FPS independence
	var configs: Array[Vector2] = [Vector2(200, 24), Vector2(420, 30), Vector2(5000, 2), Vector2(100, 60), Vector2(400, 40), Vector2(3000, 0)]
	for cfg in configs:
		var ends: Array[Vector3] = []
		var mids: Array[Vector3] = []
		var maxp: float = 0.0
		for fps in [10.0, 60.0, 240.0]:
			var s: Spring3D = Spring3D.new(cfg.x, cfg.y)
			s.impulse(Vector3(1, -2, 0.5))
			var dt: float = 1.0 / fps
			var t: float = 0.0
			while t < 3.0 - 0.0001:
				s.update(dt)
				t += dt
				maxp = maxf(maxp, s.position.length())
				if absf(t - 0.5) < 0.0001:
					mids.append(s.position)
			ends.append(s.position)
		var finite: bool = is_finite(maxp) and maxp < 10.0
		var agree: bool = mids.size() == 3 and mids[0].distance_to(mids[2]) < 1e-4 and mids[1].distance_to(mids[2]) < 1e-4
		var settled: bool = cfg.y == 0.0 or ends[0].length() < 0.01
		check("spring k=%d c=%d stable@10/60/240" % [int(cfg.x), int(cfg.y)], finite and agree and settled,
			"max=%.4f mid_diff=%.7f end=%.7f" % [maxp, mids[0].distance_to(mids[2]) if mids.size() == 3 else -1.0, ends[0].length()])
	var ks: Spring3D = Spring3D.new(420, 30)
	ks.kick(Vector3(0, 0, 0.025))
	var peak: float = 0.0
	for i in 2400:
		peak = maxf(peak, ks.update(1.0 / 2400.0).z)
	check("kick peak == requested", absf(peak - 0.025) < 1e-5, "peak=%.6f" % peak)

	# ---- scene
	var scene: Node = (load("res://scenes/weapon_aim_test/weapon_aim_test.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	await process_frame
	var player: CharacterBody3D = scene.get_node("Player") as CharacterBody3D
	player.set_physics_process(false)
	player.set_process(false)
	player.set_process_unhandled_input(false)
	cam = scene.get_node("Player/MainCamera") as Camera3D
	aim = scene.get_node("Player/MainCamera/WeaponHolder") as WeaponAimController
	aim.set_process(false)
	aim.read_input = false
	aim.read_body_state = false
	var optic: Node3D = aim.optic_point

	# ---- 2. ADS alignment
	aim.breath_sway_amplitude_deg = Vector2.ZERO
	aim.set_aiming(true)
	step(1.0 / 60.0, 0.18)
	check("ADS weight 1 at ads_time", absf(aim.ads_weight - 1.0) < 1e-4, "w=%.4f" % aim.ads_weight)
	step(1.0 / 60.0, 1.0)
	var local_optic: Vector3 = cam.global_transform.affine_inverse() * optic.global_position
	var err: float = local_optic.distance_to(Vector3(0, 0, -0.18))
	check("optic centred at full ADS", err < 0.001, "optic_cam=%s err=%.3fmm fov=%.2f" % [local_optic, err * 1000.0, cam.fov])
	check("ADS fov 58 / sens 0.55", absf(cam.fov - 58.0) < 0.01 and absf(aim.get_look_sensitivity_multiplier() - 0.55) < 1e-4)
	# move the optic (optic swap) -> realigns automatically
	optic.position += Vector3(0.004, 0.012, 0.03)
	step(1.0 / 60.0, 1.0)
	local_optic = cam.global_transform.affine_inverse() * optic.global_position
	err = local_optic.distance_to(Vector3(0, 0, -0.18))
	check("moved optic re-centred", err < 0.001, "err=%.3fmm" % (err * 1000.0))
	# breath sway on: moves, then hold breath steadies it
	aim.breath_sway_amplitude_deg = Vector2(0.22, 0.38)
	var amp_free: float = 0.0
	for i in 150:
		aim._process(1.0 / 60.0)
		amp_free = maxf(amp_free, (cam.global_transform.affine_inverse() * optic.global_position).distance_to(Vector3(0, 0, -0.18)))
	aim.set_hold_breath(true)
	step(1.0 / 60.0, 0.5)
	var amp_hold: float = 0.0
	for i in 150:
		aim._process(1.0 / 60.0)
		amp_hold = maxf(amp_hold, (cam.global_transform.affine_inverse() * optic.global_position).distance_to(Vector3(0, 0, -0.18)))
	check("hold breath steadies + zooms", amp_hold < amp_free * 0.3 and absf(cam.fov - 52.0) < 0.1,
		"free=%.2fmm hold=%.2fmm fov=%.2f" % [amp_free * 1000.0, amp_hold * 1000.0, cam.fov])
	step(1.0 / 60.0, 1.5)
	check("breath runs out after 3.5 s", aim.hold_breath_weight < 0.05 and absf(cam.fov - 58.0) < 0.1,
		"weight=%.3f fov=%.2f" % [aim.hold_breath_weight, cam.fov])
	aim.set_hold_breath(false)
	aim.breath_sway_amplitude_deg = Vector2.ZERO
	aim.set_aiming(false)
	step(1.0 / 60.0, 1.0)
	check("back to hip fov", absf(cam.fov - 75.0) < 0.01 and aim.ads_weight == 0.0)

	# ---- 3. recoil pattern + recovery, per FPS
	for fps in [10.0, 60.0, 240.0]:
		var dt: float = 1.0 / fps
		var start: Vector2 = aim._view_angles()
		var expected: float = 0.0
		var max_pitch: float = -999.0
		var max_kick: float = 0.0
		var t: float = 0.0
		var next_shot: float = 0.0
		var shots: int = 0
		while t < 1.2:
			if shots < 10 and t >= next_shot - 1e-6:
				aim.fire()
				expected += aim.recoil_pattern[mini(shots, aim.recoil_pattern.size() - 1)].x
				shots += 1
				next_shot += 0.1
			aim._process(dt)
			t += dt
			max_pitch = maxf(max_pitch, aim._view_angles().x - start.x)
			max_kick = maxf(max_kick, aim.kick_position_spring.position.length())
		step(dt, 2.5)
		var end_d: Vector2 = aim._view_angles() - start
		var ok_rise: bool = absf(max_pitch - expected) < 1.2
		var ok_back: bool = end_d.length() < 0.05
		var finite: bool = is_finite(max_kick) and max_kick < 0.1 and aim.recoil_pivot.transform.origin.is_finite()
		check("recoil @%dfps applies+recovers" % fps, ok_rise and ok_back and finite,
			"rise=%.2f (pattern %.2f) end_err=%.3f deg max_kick=%.4f" % [max_pitch, expected, end_d.length(), max_kick])

	# compensation: pull down part-way -> ends at original aim; pull past -> no further drop
	for pull in [3.0, 9.0]:
		var dt2: float = 1.0 / 60.0
		var start2: Vector2 = aim._view_angles()
		for i in 10:
			aim.fire()
			step(dt2, 0.1)
		var rise: float = aim._view_angles().x - start2.x
		cam.rotation.x -= deg_to_rad(pull)
		var after_pull: float = aim._view_angles().x - start2.x
		step(dt2, 3.0)
		var final: float = aim._view_angles().x - start2.x
		var want: float = minf(after_pull, 0.0) if pull > rise else 0.0
		check("compensation pull %.0f deg" % pull, absf(final - want) < 0.08,
			"rise=%.2f after_pull=%.2f final=%.3f want=%.3f" % [rise, after_pull, final, want])
		cam.rotation.x = 0.0
		step(dt2, 0.2)

	# ---- 4. spread
	check("spread hip still 3.2", absf(aim.compute_spread_deg(Vector3.ZERO, true, false, 0.0) - 3.2) < 1e-4)
	check("spread airborne +4.5", absf(aim.compute_spread_deg(Vector3.ZERO, false, false, 0.0) - 7.7) < 1e-4)
	check("spread crouch -35%", absf(aim.compute_spread_deg(Vector3.ZERO, true, true, 0.0) - 2.08) < 1e-4)
	var run_sp: float = aim.compute_spread_deg(Vector3(6, 0, 0), true, false, 0.0)
	var walk_sp: float = aim.compute_spread_deg(Vector3(3, 0, 0), true, false, 0.0)
	check("spread grows with speed", walk_sp > 3.2 and run_sp > walk_sp, "walk=%.2f run=%.2f" % [walk_sp, run_sp])
	check("spread ADS 0.05", absf(aim.compute_spread_deg(Vector3(6, 0, 0), false, true, 1.0) - 0.05) < 1e-4)
	aim.movement_velocity = Vector3.ZERO
	aim.is_grounded = false
	aim._process(1.0 / 60.0)
	check("current_spread_deg live", absf(aim.current_spread_deg - 7.7) < 1e-4, "%.3f" % aim.current_spread_deg)
	var fwd: Vector3 = -cam.global_basis.z
	var max_ang: float = 0.0
	for i in 2000:
		max_ang = maxf(max_ang, rad_to_deg(fwd.angle_to(aim.get_accurate_shot_direction())))
	check("shot dirs inside cone", max_ang <= 7.7 + 1e-3 and max_ang > 6.5, "max=%.3f" % max_ang)

	print("PROBE DONE fails=%d" % fails)
	quit(1 if fails > 0 else 0)

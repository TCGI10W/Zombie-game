extends SceneTree

var fails: int = 0


func check(name: String, ok: bool, info: String = "") -> void:
	if not ok:
		fails += 1
	print("%s %s %s" % ["PASS" if ok else "FAIL", name, info])


func _initialize() -> void:
	_run.call_deferred()


func frames(n: int) -> void:
	for i in n:
		await physics_frame
		await process_frame


func _run() -> void:
	var world := Node3D.new()
	world.name = "ProbeWorld"
	root.add_child(world)
	current_scene = world
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(60, 1, 60)
	shape.shape = box
	floor_body.add_child(shape)
	floor_body.position = Vector3(0, -0.5, 0)
	world.add_child(floor_body)
	var p = (load("res://scripts/player/player_controller.gd") as GDScript).new()
	world.add_child(p)
	p.global_position = Vector3(0, 0.1, 0)
	await frames(30)
	var aim = p.aim_ctrl
	check("aim controller built", aim != null and aim.camera == p.camera and aim.body == p)
	aim.breath_sway_amplitude_deg = Vector2.ZERO

	# ADS alignment for every weapon
	var worst: float = 0.0
	var bad: Array[String] = []
	var count: int = 0
	for w_id: String in (root.get_node("GameState").get("WEAPONS") as Dictionary).keys():
		Input.action_release("aim")
		await frames(40)
		var wl: Array[String] = [w_id]; p.weapons_owned = wl
		p.active_slot = 0
		p._equip_weapon_model(w_id)
		if aim.optic_point == null:
			print("  skip %s (no model)" % w_id)
			continue
		Input.action_press("aim")
		await frames(70)
		var cfg: Dictionary = p.get_weapon_cfg(w_id)
		var o: Vector3 = p.camera.global_transform.affine_inverse() * aim.optic_point.global_position
		var err: float = Vector2(o.x, o.y).length()
		count += 1
		worst = maxf(worst, err)
		if err > 0.001 or absf(aim.ads_weight - 1.0) > 1e-4:
			bad.append("%s(%.2fmm w=%.2f)" % [w_id, err * 1000.0, aim.ads_weight])
		var want_fov: float = float(cfg.get("ads_fov", 60.0))
		if absf(p.camera.fov - want_fov) > 4.0 and not bool(cfg.get("scoped", false)):
			print("  note %s fov=%.1f cfg=%.1f" % [w_id, p.camera.fov, want_fov])
	check("optic centred at full ADS, all weapons (%d)" % count, bad.is_empty(), "worst=%.3fmm %s" % [worst * 1000.0, ", ".join(bad)])

	# Recoil: hold fire with an automatic, then recover
	Input.action_release("aim")
	var auto_id: String = "smg" if (root.get_node("GameState").get("WEAPONS") as Dictionary).has("smg") else String((root.get_node("GameState").get("WEAPONS") as Dictionary).keys()[0])
	p.grant_or_refill_weapon(auto_id)
	var wl2: Array[String] = [auto_id]; p.weapons_owned = wl2
	p.active_slot = 0
	p._equip_weapon_model(auto_id)
	p.mag_ammo[auto_id] = 200
	await frames(40)
	var start: Vector2 = aim._view_angles()
	var head0: float = p.head_pivot.rotation.x
	Input.action_press("fire")
	var peak: float = 0.0
	for i in 40:
		await frames(1)
		peak = maxf(peak, aim._view_angles().x - start.x)
	Input.action_release("fire")
	var shots: int = aim.shot_index
	await frames(180)
	var end_err: float = (aim._view_angles() - start).length()
	check("game recoil climbs and recovers", shots >= 3 and peak > 1.0 and end_err < 0.1 and absf(p.head_pivot.rotation.x - head0) < 1e-5,
		"weapon=%s shots=%d peak=%.2f deg end_err=%.3f" % [auto_id, shots, peak, end_err])

	# Spread / sensitivity
	var hip_sp: float = p.current_spread_deg()
	Input.action_press("aim")
	await frames(70)
	var ads_sp: float = p.current_spread_deg()
	var cfg2: Dictionary = p.get_weapon_cfg(auto_id)
	check("spread hip/ADS from weapon cfg", absf(hip_sp - float(cfg2["spread_deg"]) - p.bloom) < 0.05 and absf(ads_sp - float(cfg2["ads_spread_deg"])) < 0.05,
		"hip=%.2f (cfg %.2f) ads=%.3f (cfg %.3f)" % [hip_sp, float(cfg2["spread_deg"]), ads_sp, float(cfg2["ads_spread_deg"])])
	check("ADS sens x0.55", absf(aim.get_look_sensitivity_multiplier() - 0.55) < 1e-4)
	Input.action_press("sprint")
	await frames(40)
	check("hold breath in ADS", p.is_holding_breath and p.breath_stamina < 1.0, "breath=%.2f fov=%.1f" % [p.breath_stamina, p.camera.fov])
	Input.action_release("sprint")
	Input.action_release("aim")
	await frames(30)
	print("PROBE DONE fails=%d" % fails)
	quit(1 if fails > 0 else 0)

extends SceneTree

var fails: int = 0
var range_node: Node3D = null


func check(label: String, ok: bool, detail: String = "") -> void:
	if not ok:
		fails += 1
	print("%s  %s  %s" % ["PASS" if ok else "FAIL", label, detail])


func near(a: float, b: float, eps: float = 0.001) -> bool:
	return absf(a - b) <= eps


func _initialize() -> void:
	var scene: PackedScene = load("res://scenes/combat_test_range.tscn")
	range_node = scene.instantiate() as Node3D
	root.add_child(range_node)
	_run.call_deferred()


func _run() -> void:
	for _i in 6:
		await physics_frame
	var mgr: BallisticsManager = range_node.get("manager")
	var hud: CombatHUDFeedback = range_node.get("hud")
	var fwd := Vector3(0, 0, -1)

	# Falloff
	for pair in [[0.0, 1.0], [28.0, 1.0], [55.0, 0.72], [100.0, 0.55], [85.0, 0.55], [41.5, 0.86]]:
		var d: float = pair[0]
		var e: float = pair[1]
		var f: float = BallisticsManager.damage_falloff(d)
		check("falloff %.1f m" % d, near(f, e), "got %.4f want %.2f" % [f, e])

	# Zone multipliers + headshot flag (direct calls on concrete-lane dummy)
	var zones: Array = [["head", 210.0, true], ["spine", 115.0, false], ["pelvis", 100.0, false], ["thigh_l", 85.0, false], ["arm_r", 85.0, false]]
	for z in zones:
		var part: String = z[0]
		var hb: HitboxComponent = range_node.call("get_hitbox", "concrete", part)
		var hc: HealthComponent = hb.get_health_component()
		hc.max_health = 1000.0
		hc.revive()
		var r: Dictionary = hb.apply_ballistic_hit(100.0, hb.global_position, Vector3.BACK, fwd, false)
		var dmg: float = r["damage"]
		var hs: bool = r["headshot"]
		var want: float = z[1]
		var want_hs: bool = z[2]
		check("zone %s" % part, near(dmg, want) and hs == want_hs and near(hc.health, 1000.0 - want),
			"dmg %.2f headshot %s hp %.1f impulse %s" % [dmg, hs, hc.health, r["impulse"]])
		hc.max_health = 100.0
		hc.revive()

	# Shared zone vocabulary + weapon headshot override
	var names_ok: bool = HitboxComponent.zone_from_name("head") == HitboxComponent.HitZone.HEAD 		and HitboxComponent.zone_from_name("torso") == HitboxComponent.HitZone.UPPER_TORSO 		and HitboxComponent.zone_from_name("pelvis") == HitboxComponent.HitZone.LOWER_TORSO 		and HitboxComponent.zone_from_name("leg_r") == HitboxComponent.HitZone.LIMB 		and HitboxComponent.zone_from_name("weakpoint") == HitboxComponent.HitZone.HEAD
	check("zone_from_name maps game zones", names_ok)
	var hb_h: HitboxComponent = range_node.call("get_hitbox", "concrete", "head")
	var hc_h: HealthComponent = hb_h.get_health_component()
	hc_h.max_health = 1000.0
	hc_h.revive()
	var r_o: Dictionary = hb_h.apply_ballistic_hit(100.0, hb_h.global_position, Vector3.BACK, fwd, false, 2.4)
	check("weapon headshot_mult overrides head", near(r_o["damage"], 240.0) and r_o["headshot"] == true, str(r_o["damage"]))
	var hb_s: HitboxComponent = range_node.call("get_hitbox", "concrete", "spine")
	var r_s: Dictionary = hb_s.apply_ballistic_hit(100.0, hb_s.global_position, Vector3.BACK, fwd, false, 2.4)
	check("headshot override ignored off-head", near(r_s["damage"], 115.0), str(r_s["damage"]))
	hc_h.max_health = 100.0
	hc_h.revive()

	# Hitscan < 25 m
	var res: Dictionary = mgr.fire(Vector3(-6, 1.35, 0), fwd, 34.0, 0.75)
	var hits: Array = res["hits"]
	check("hitscan mode at 15 m", res["mode"] == "hitscan" and hits.size() == 1 and mgr.active_projectile_count() == 0,
		"mode %s hits %d projectiles %d" % [res["mode"], hits.size(), mgr.active_projectile_count()])
	if hits.size() == 1:
		var h: Dictionary = hits[0]
		check("hitscan chest damage", near(h["damage"], 34.0 * 1.15) and h["zone"] == HitboxComponent.HitZone.UPPER_TORSO,
			"dmg %.3f dist %.2f" % [h["damage"], h["distance"]])

	# Head hitscan -> headshot flag via ballistics
	res = mgr.fire(Vector3(-6, 1.7, 0), fwd, 34.0, 0.75)
	hits = res["hits"]
	check("hitscan headshot flag", hits.size() == 1 and hits[0]["headshot"] == true and near(hits[0]["damage"], 34.0 * 2.1),
		str(hits.size()))

	# Wood wallbang
	res = mgr.fire(Vector3(-2, 1.35, 0), fwd, 34.0, 0.75)
	hits = res["hits"]
	var imps: Array = res["impacts"]
	check("wallbang through wood", hits.size() == 1 and hits[0]["wallbang"] == true and near(hits[0]["damage"], 34.0 * 0.55 * 1.15) and imps.size() == 2,
		"hits %d impacts %d dmg %s" % [hits.size(), imps.size(), str(hits[0]["damage"]) if hits.size() > 0 else "-"])
	if imps.size() == 2:
		var entry: Vector3 = imps[0]["point"]
		var exitp: Vector3 = imps[1]["point"]
		check("wood exit point found", near(entry.z, -7.94, 0.01) and near(exitp.z, -8.06, 0.01) and imps[1]["exit"] == true,
			"entry %s exit %s" % [entry, exitp])

	# Concrete stops
	var hp_before: float = (range_node.call("get_health", "concrete") as HealthComponent).health
	res = mgr.fire(Vector3(2, 1.35, 0), fwd, 34.0, 0.75)
	hits = res["hits"]
	imps = res["impacts"]
	var hp_after: float = (range_node.call("get_health", "concrete") as HealthComponent).health
	check("concrete blocks", hits.is_empty() and res["stopped"] == true and imps.size() == 1 and near(hp_before, hp_after),
		"hits %d impacts %d" % [hits.size(), imps.size()])

	# Sheet metal (0.65 < 0.75) penetrates; weak gun (0.5) does not
	res = mgr.fire(Vector3(6, 1.35, 0), fwd, 34.0, 0.75)
	hits = res["hits"]
	check("wallbang through sheet metal (pen 0.75)", hits.size() == 1 and hits[0]["wallbang"] == true, str(hits.size()))
	res = mgr.fire(Vector3(6, 1.35, 0), fwd, 34.0, 0.5)
	hits = res["hits"]
	check("sheet metal blocks pen 0.5", hits.is_empty(), str(hits.size()))

	# Long shot: projectile + drop
	var aim_y: float = 1.35
	res = mgr.fire(Vector3(10, aim_y, 0), fwd, 34.0, 0.75)
	hits = res["hits"]
	check("projectile beyond 25 m", res["mode"] == "projectile" and hits.is_empty() and mgr.active_projectile_count() == 1,
		"mode %s active %d" % [res["mode"], mgr.active_projectile_count()])
	var frames: int = 0
	while mgr.active_projectile_count() > 0 and frames < 120:
		await physics_frame
		frames += 1
	hits = res["hits"]
	if hits.size() == 1:
		var h: Dictionary = hits[0]
		var p: Vector3 = h["point"]
		var drop: float = aim_y - p.y
		check("projectile drop at 100 m", drop > 0.05 and drop < 0.1,
			"drop %.4f m (est %.4f), frames %d, mode %s" % [drop, BallisticsManager.estimate_drop(100.0), frames, h["mode"]])
		check("projectile falloff damage", near(h["damage"], 34.0 * 0.55 * 1.15, 0.01) and h["mode"] == "projectile",
			"dmg %.3f dist %.2f falloff %.3f" % [h["damage"], h["distance"], h["falloff"]])
	else:
		check("projectile hit target", false, "hits %d frames %d" % [hits.size(), frames])

	# HUD feedback
	var count_before: int = hud.hitmarker_count
	check("HUD fed by ballistics hits", count_before >= 5, "count %d" % count_before)
	hud.on_ballistic_hit({"headshot": true, "killed": false})
	check("HUD headshot marker", hud.last_hitmarker_type == CombatHUDFeedback.HitmarkerType.HEADSHOT and hud.last_sound == &"headshot_ping" and near(hud.get_hitmarker_scale(), 1.45),
		"scale %.3f sound %s" % [hud.get_hitmarker_scale(), hud.last_sound])
	for _i in 8:
		await process_frame
	check("HUD marker scale settles to 1.0", near(hud.get_hitmarker_scale(), 1.0), "%.3f" % hud.get_hitmarker_scale())
	hud.on_ballistic_hit({"headshot": true, "killed": true})
	check("HUD kill marker", hud.last_hitmarker_type == CombatHUDFeedback.HitmarkerType.KILL and hud.last_sound == &"kill_confirm", str(hud.last_sound))
	hud.on_ballistic_hit({"headshot": false, "killed": false})
	check("HUD normal marker", hud.last_hitmarker_type == CombatHUDFeedback.HitmarkerType.NORMAL and hud.last_sound == &"hit_confirm", str(hud.last_sound))

	var cam: Camera3D = range_node.get("camera")
	var cam_rot_before: Vector3 = cam.rotation
	hud.register_incoming_fire(cam.global_position + Vector3(10, 0, 0))
	var yaws: Array[float] = hud.get_chevron_yaws()
	check("chevron yaw right = +90", yaws.size() == 1 and near(yaws[0], PI * 0.5, 0.01), str(yaws))
	hud.register_incoming_fire(cam.global_position + Vector3(0, 0, 10))
	yaws = hud.get_chevron_yaws()
	check("chevron yaw behind = 180", yaws.size() == 2 and near(absf(yaws[1]), PI, 0.01), str(yaws))
	for _i in 3:
		await process_frame
	var punch: Vector3 = hud.get_punch_offset()
	check("camera punch spring", punch.length() > 0.001 and cam.rotation != cam_rot_before, "offset %s cam %s" % [punch, cam.rotation])
	check("suppression -> shader", hud.get_shader_param(&"suppression_intensity") > 0.3, "%.3f" % hud.get_shader_param(&"suppression_intensity"))
	hud.set_health_ratio(0.2)
	check("health_ratio -> shader", near(hud.get_shader_param(&"health_ratio"), 0.2), "%.3f" % hud.get_shader_param(&"health_ratio"))
	for _i in 60:
		await process_frame
	check("punch spring settles", hud.get_punch_offset().length() < 0.01, str(hud.get_punch_offset()))

	print("RESULT: %s (%d failures)" % ["ALL PASS" if fails == 0 else "FAILED", fails])
	quit(fails)

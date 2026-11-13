extends SceneTree
# Real player_controller + GameHUD + Node3D in the combat test range.

var fails: int = 0
var p: CharacterBody3D = null
var hud: CanvasLayer = null
var scene: Node3D = null
var markers: Array = []


func check(label: String, ok: bool, detail: String = "") -> void:
	if not ok:
		fails += 1
	print("%s  %s  %s" % ["PASS" if ok else "FAIL", label, detail])


func _initialize() -> void:
	scene = (load("res://scenes/combat_test_range.tscn") as PackedScene).instantiate() as Node3D
	root.add_child(scene)
	current_scene = scene
	_run.call_deferred()


func wall(pos: Vector3, thick: float, surf: String) -> void:
	var sb := StaticBody3D.new()
	sb.collision_layer = 1 | HitboxRig.BALLISTIC_WORLD_LAYER
	sb.set_meta("surface", surf)
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(2.0, 3.0, thick)
	cs.shape = bs
	sb.add_child(cs)
	sb.position = pos
	scene.add_child(sb)


func zombie(pos: Vector3) -> Node3D:
	var z := (load("res://scripts/enemies/zombie_enemy.gd") as GDScript).new() as Node3D
	z.add_to_group("enemies")
	z.position = pos
	scene.add_child(z)
	z.call("setup_regular", 1, "walker")
	return z


func torso(z: Node3D) -> Vector3:
	for hb in z.get("_hurtboxes"):
		var a := hb as Area3D
		if a != null and String(a.get_meta("hit_zone", "")) == "torso":
			return a.global_position
	return z.global_position + Vector3(0, 1.2, 0)


func _run() -> void:
	p = (load("res://scripts/player/player_controller.gd") as GDScript).new() as CharacterBody3D
	p.name = "Player"
	p.position = Vector3(0, 0.1, 2)
	scene.add_child(p)
	hud = (load("res://scripts/ui/game_hud.gd") as GDScript).new() as CanvasLayer
	hud.name = "GameHUD"
	scene.add_child(hud)
	hud.call("setup", p, null)
	p.connect("hitmarker_triggered", func(hs: bool, k: bool, ab: bool) -> void: markers.append([hs, k, ab]))
	for _i in 10:
		await physics_frame
	wall(Vector3(15.5, 1.5, -8), 0.12, "wood")
	wall(Vector3(18, 1.5, -8), 0.3, "concrete")
	var zs: Dictionary = {
		"open": zombie(Vector3(13, 0, -15)),
		"wood": zombie(Vector3(15.5, 0, -12)),
		"concrete": zombie(Vector3(18, 0, -12)),
		"far": zombie(Vector3(20.5, 0, -80)),
	}
	for _i in 30:
		await physics_frame
	for k in zs:
		var z: Node3D = zs[k]
		z.set("max_hp", 100000.0)
		z.set("hp", 100000.0)
		z.set_physics_process(false)
		z.set_process(false)
	await physics_frame

	var w_id: String = p.call("get_current_weapon_id")
	var cfg: Dictionary = p.call("get_weapon_cfg", w_id)
	cfg = cfg.duplicate()
	cfg["range"] = 120.0
	cfg["penetration"] = 0
	print("weapon %s dmg %.1f pen_power %.2f" % [w_id, float(cfg["damage"]), float(p.call("_weapon_pen_power", cfg))])
	var base: float = 40.0

	var deltas: Dictionary = {}
	for k in ["open", "wood", "concrete"]:
		var z: Node3D = zs[k]
		var t: Vector3 = torso(z)
		var origin := Vector3(t.x, t.y, 0)
		var hp0: float = float(z.get("hp"))
		var out: Dictionary = p.call("_fire_ray", origin, Vector3(0, 0, -1), cfg, base, false)
		deltas[k] = hp0 - float(z.get("hp"))
		print("%s: out %s  dmg %.2f" % [k, {"hit": out["hit"], "pending": out.get("pending", false)}, deltas[k]])
	check("hitscan zombie hit at 15 m", float(deltas["open"]) > 0.0, "%.2f" % float(deltas["open"]))
	var ratio: float = float(deltas["wood"]) / maxf(0.001, float(deltas["open"]))
	check("wallbang through wood (surface meta) at -45%", absf(ratio - 0.55) < 0.02, "ratio %.3f" % ratio)
	check("concrete blocks", is_zero_approx(float(deltas["concrete"])), "%.2f" % float(deltas["concrete"]))

	var zf: Node3D = zs["far"]
	var tf: Vector3 = torso(zf)
	var hpf: float = float(zf.get("hp"))
	var mk0: int = markers.size()
	var outf: Dictionary = p.call("_fire_ray", Vector3(tf.x, tf.y, 0), Vector3(0, 0, -1), cfg, base, false)
	check("80 m shot becomes projectile", bool(outf.get("pending", false)) and not bool(outf["hit"]) and is_equal_approx(float(zf.get("hp")), hpf), str(outf.get("pending", false)))
	var mgr: BallisticsManager = BallisticsManager.get_singleton()
	var frames: int = 0
	while frames < 60:
		await physics_frame
		frames += 1
		if mgr != null and mgr.active_projectile_count() == 0 and float(zf.get("hp")) < hpf:
			break
	var dfar: float = hpf - float(zf.get("hp"))
	var want: float = BallisticsManager.damage_falloff(80.0)
	var r2: float = dfar / maxf(0.001, float(deltas["open"]))
	check("projectile hit with falloff at 80 m", dfar > 0.0 and absf(r2 - want) < 0.03, "ratio %.3f want %.3f frames %d" % [r2, want, frames])
	check("delayed hitmarker emitted", markers.size() == mk0 + 1, str(markers.slice(mk0)))

	# Player bullets on a combat-module HitboxComponent dummy (open lane, 15 m)
	var dummy_hc: HealthComponent = scene.call("get_health", "open")
	dummy_hc.max_health = 10000.0
	dummy_hc.revive()
	var hs_mult: float = float(cfg.get("headshot_mult", -1.0))
	var head_hb: HitboxComponent = scene.call("get_hitbox", "open", "head")
	var hp_d: float = dummy_hc.health
	var out_d: Dictionary = p.call("_fire_ray", Vector3(head_hb.global_position.x, head_hb.global_position.y, 0), Vector3(0, 0, -1), cfg, base, false)
	var dealt_d: float = hp_d - dummy_hc.health
	check("player bullet hits HitboxComponent head with weapon headshot_mult", bool(out_d["headshot"]) and absf(dealt_d - base * hs_mult) < 0.01,
		"dealt %.2f want %.2f" % [dealt_d, base * hs_mult])

	# HUD wiring
	var fx: CombatHUDFeedback = hud.get("combat_fx") as CombatHUDFeedback
	check("GameHUD has CombatHUDFeedback", fx != null)
	var c0: int = fx.hitmarker_count
	p.emit_signal("hitmarker_triggered", true, false, false)
	check("player headshot -> combat hitmarker", fx.hitmarker_count == c0 + 1 and fx.last_hitmarker_type == CombatHUDFeedback.HitmarkerType.HEADSHOT)
	p.emit_signal("hitmarker_triggered", false, false, true)
	check("ability hit stays on legacy marker", fx.hitmarker_count == c0 + 1 and float(hud.get("hitmarker_timer")) > 0.0)
	p.call("take_damage", 5.0, p.global_position + Vector3(10, 0, 0))
	for _i in 4:
		await process_frame
	var yaws: Array[float] = fx.get_chevron_yaws()
	check("incoming fire chevron", yaws.size() == 1, str(yaws))
	check("camera punch reaches player", (p.get("hit_punch") as Vector3).length() > 0.0005, str(p.get("hit_punch")))
	check("health ratio -> flinch shader", fx.get_shader_param(&"health_ratio") < 1.0, "%.3f" % fx.get_shader_param(&"health_ratio"))

	print("RESULT: %s (%d failures)" % ["ALL PASS" if fails == 0 else "FAILED", fails])
	quit(fails)

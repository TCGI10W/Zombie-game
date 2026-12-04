extends SceneTree
## Headless check that the bosses are actually driven by BossProceduralAnim
## through ZombieEnemy (bind, locomotion, attacks, hits, death, cleanup).
##
##   godot --headless --path . -s tools/probe_boss_integration.gd

const BOSSES := {
	"gorilla": {"model": "res://assets/models/boss_gorilla.glb", "scale": 1.35, "speed": 3.4},
	"gun_zombie": {"model": "res://assets/models/boss_gun_zombie.glb", "scale": 1.15, "speed": 3.0},
	"juggernaut": {"model": "res://assets/models/boss_juggernaut.glb", "scale": 1.4, "speed": 2.6},
	"necromancer": {"model": "res://assets/models/boss_necromancer.glb", "scale": 1.15, "speed": 3.0},
	"phantom": {"model": "res://assets/models/boss_phantom.glb", "scale": 1.25, "speed": 4.0},
}


class DummyPlayer extends Node3D:
	var hits: int = 0
	var last_dmg: float = 0.0

	func is_valid_target() -> bool:
		return true

	func take_damage(amount: float, _from: Vector3 = Vector3.ZERO) -> void:
		hits += 1
		last_dmg = amount

	func add_camera_shake(_strength: float) -> void:
		pass


var world: Node3D
var cam: Camera3D
var shot_dir: String = "user://boss_ingame"
var player: DummyPlayer
var boss
var zombie_script: GDScript
var frames: int = 0
var log_t: float = 0.0


func _initialize() -> void:
	_run.call_deferred()


func _frames(n: int) -> void:
	for i in n:
		await physics_frame
		frames += 1


func _make_world() -> void:
	world = Node3D.new()
	root.add_child(world)
	current_scene = world

	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(80.0, 1.0, 80.0)
	cs.shape = box
	cs.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(cs)
	world.add_child(floor_body)

	player = DummyPlayer.new()
	player.add_to_group("player")
	world.add_child(player)

	if _rendering():
		var env := Environment.new()
		env.background_mode = Environment.BG_COLOR
		env.background_color = Color(0.16, 0.18, 0.22)
		env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.ambient_light_color = Color(0.62, 0.66, 0.74)
		env.ambient_light_energy = 0.85
		var we := WorldEnvironment.new()
		we.environment = env
		world.add_child(we)
		var sun := DirectionalLight3D.new()
		sun.rotation_degrees = Vector3(-42.0, 35.0, 0.0)
		sun.light_energy = 1.5
		sun.shadow_enabled = true
		world.add_child(sun)
		var ground := MeshInstance3D.new()
		var plane := PlaneMesh.new()
		plane.size = Vector2(80.0, 80.0)
		ground.mesh = plane
		world.add_child(ground)
		cam = Camera3D.new()
		cam.fov = 50.0
		world.add_child(cam)
		cam.make_current()


func _rendering() -> bool:
	return DisplayServer.get_name() != "headless"


func _shot(tag: String) -> void:
	if not _rendering():
		return
	var target: Vector3 = boss.global_position + Vector3(0.0, 1.3 * float(boss.model_scale), 0.0)
	var side: Vector3 = boss.global_transform.basis.x
	var back: Vector3 = boss.global_transform.basis.z
	cam.global_position = target + back * 4.6 + side * 2.4 + Vector3(0.0, 0.5, 0.0)
	cam.look_at(target, Vector3.UP)
	await process_frame
	await process_frame
	DirAccess.make_dir_recursive_absolute(shot_dir)
	root.get_texture().get_image().save_png("%s/%s_%s.png" % [shot_dir, boss.boss_type, tag])


func _spawn(kind: String) -> void:
	var cfg: Dictionary = BOSSES[kind]
	boss = zombie_script.new()
	boss.setup_boss({
		"type": kind,
		"name": kind.to_upper(),
		"max_hp": 1000.0,
		"endurance": 0.0,
		"speed": cfg["speed"],
		"damage": 30.0,
		"scale": cfg["scale"],
		"model": cfg["model"],
	})
	world.add_child(boss)
	boss.global_position = Vector3(0.0, 0.1, 0.0)
	player.global_position = Vector3(0.0, 0.0, -20.0)
	player.hits = 0
	frames = 0
	log_t = 0.0


func _anim_state() -> String:
	if boss.boss_anim == null:
		return "NO ANIMATOR"
	var st: Dictionary = boss.boss_anim.get_state()
	return "profile=%s speed=%.2f move_w=%.2f steps=%d attack_t=%.2f stagger_t=%.2f dead=%s" % [
		st["profile"], st["speed"], st["move_w"], st["steps"], st["attack_t"], st["stagger_t"], st["dead"]]


func _run() -> void:
	zombie_script = load("res://scripts/enemies/zombie_enemy.gd") as GDScript
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		shot_dir = args[0]
	_make_world()
	var failures: int = 0
	for kind in BOSSES:
		print("=== %s ===" % kind)
		_spawn(kind)
		if boss.boss_anim == null:
			print("  FAIL: animator did not bind")
			failures += 1
			continue
		print("  bound: %s" % _anim_state())

		# Chase: the boss walks toward the player and the gait has to advance.
		await _frames(90)
		await _shot("chase")
		await _frames(30)
		var steps_chase: int = int(boss.boss_anim.get_state()["steps"])
		print("  chase  f=%d %s" % [frames, _anim_state()])
		if steps_chase <= 0:
			print("  FAIL: no footsteps while chasing")
			failures += 1

		# Close in so the attack state machine can trigger.
		player.global_position = boss.global_position - boss.global_transform.basis.z * 2.0
		var saw_attack: bool = false
		var hits_before: int = player.hits
		var shot_attack: bool = false
		for i in 240:
			await physics_frame
			frames += 1
			if boss.boss_anim.is_attacking():
				saw_attack = true
				if not shot_attack and float(boss.boss_anim.get_state()["attack_t"]) >= 0.45:
					shot_attack = true
					await _shot("attack")
			player.global_position = boss.global_position - boss.global_transform.basis.z * 2.0
		print("  attack f=%d saw_attack=%s player_hits=%d %s" % [frames, saw_attack, player.hits - hits_before, _anim_state()])
		if not saw_attack:
			print("  FAIL: no attack animation played")
			failures += 1

		# Hits: flinch, then a heavy hit should stagger.
		var hp_before: float = boss.hp
		boss.take_damage(40.0, boss.global_position + Vector3(0.0, 1.6, -0.4), false, "bullet", "torso")
		boss.take_damage(180.0, boss.global_position + Vector3(0.0, 1.9, -0.3), false, "bullet", "head")
		await _frames(10)
		print("  hit    hp %.0f -> %.0f %s" % [hp_before, boss.hp, _anim_state()])
		if boss.hp >= hp_before:
			print("  FAIL: damage not applied")
			failures += 1

		# Death: the collapse has to run and the body has to be freed afterwards.
		boss.take_damage(5000.0, boss.global_position + Vector3(0.0, 1.6, -0.4), false, "bullet", "torso")
		for i in 4:
			await _frames(35)
			await _shot("death%d" % (i + 1))
		print("  dying  is_dead=%s %s" % [boss.is_dead, _anim_state()])
		if not boss.is_dead or not bool(boss.boss_anim.get_state()["dead"]):
			print("  FAIL: death animation did not start")
			failures += 1
		var freed: bool = false
		for i in 400:
			await physics_frame
			if not is_instance_valid(boss):
				freed = true
				break
		print("  freed=%s" % freed)
		if not freed:
			print("  FAIL: boss was never freed")
			failures += 1
			boss.queue_free()
		await _frames(5)

	print("PROBE boss integration failures=%d" % failures)
	quit(1 if failures > 0 else 0)

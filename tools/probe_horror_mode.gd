extends SceneTree
## End-to-end probe for HORROR mode ("Night Shift" / Blackwater Sanatorium).
##
## Boots the real res://scenes/game.tscn with GameState.game_mode = "horror"
## and plays a whole run on a synthetic autopilot:
##   * the player is kept alive (hp topped up every frame)
##   * each round is left to breathe for --hold simulated seconds so the
##     director's state machine has time to move, then the horde and the round
##     boss are killed and the intermission is skipped
##   * the director's own log (state transitions + scare budget) is echoed
##
## Headless, fast-forward:
##   godot --headless --fixed-fps 30 --path . -s res://tools/probe_horror_mode.gd -- --mode=horror --rounds=12 --hold=95
## Windowed, for screenshots:
##   godot --resolution 1280x720 --fixed-fps 30 --path . -s res://tools/probe_horror_mode.gd -- --mode=horror --shots=C:/tmp/horror --hold=40 --rounds=3

var mode := "horror"
var diff := 2
var rounds := 12
var hold := 95.0
var shot_dir := ""
var quit_after := 0.0
var log_tail_lines := 500

var gs: Node
var session: Node
var player: Node3D
var wave: Node
var horror: Node
var failures: int = 0
var _shot_n: int = 0
var _sim_t: float = 0.0
var _frames: int = 0
var _last_state: String = ""
var _last_round: int = 0
var _state_seen: Dictionary = {}
var _won: bool = false
var _won_t: float = 0.0
var _states_logged: Array[String] = []


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--mode="):
			mode = a.substr(7)
		elif a.begins_with("--diff="):
			diff = int(a.substr(7))
		elif a.begins_with("--rounds="):
			rounds = int(a.substr(9))
		elif a.begins_with("--hold="):
			hold = float(a.substr(7))
		elif a.begins_with("--shots="):
			shot_dir = a.substr(8)
		elif a.begins_with("--quit="):
			quit_after = float(a.substr(7))
		elif a.begins_with("--tail="):
			log_tail_lines = int(a.substr(7))
	gs = root.get_node("GameState")
	gs.set("game_mode", mode)
	gs.set("difficulty", diff)
	gs.set("pending_resume", false)
	gs.set("horror_debug_log", true)
	print("PROBE mode=%s diff=%d rounds=%d hold=%.0fs" % [mode, diff, rounds, hold])
	session = (load("res://scenes/game.tscn") as PackedScene).instantiate()
	root.add_child(session)
	current_scene = session
	_run.call_deferred()


func _w(n: int) -> void:
	for _i in range(n):
		await process_frame


func _check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		printerr("FAIL: " + msg)
	else:
		print("PASS: " + msg)


func _shot(tag: String) -> void:
	if shot_dir == "":
		return
	DirAccess.make_dir_recursive_absolute(shot_dir)
	await _w(2)
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	_shot_n += 1
	var path := "%s/%02d_%s.png" % [shot_dir, _shot_n, tag]
	img.save_png(path)
	print("SHOT %s" % path)


func _keep_alive() -> void:
	if not is_instance_valid(player):
		return
	if player.get("max_hp") != null:
		player.set("max_hp", 100000.0)
	if player.get("hp") != null:
		player.set("hp", 100000.0)


func _clear_horde() -> int:
	var n := 0
	for z in get_nodes_in_group("enemies"):
		if not is_instance_valid(z):
			continue
		if z.get("is_dead") == true:
			continue
		if z.has_method("take_damage"):
			z.call("take_damage", 1.0e9, Vector3.ZERO, true, "explosive")
			n += 1
	return n


func _snapshot(tag: String) -> void:
	if horror == null or not is_instance_valid(horror):
		return
	var s: Dictionary = horror.call("debug_snapshot")
	print("SNAP %-10s round=%s state=%-8s intensity=%.2f budget=%.2f/%.1f dread=%.2f lit=%s dark=%s wisps=%s warden=%s" % [
		tag, s["round"], s["state"], s["intensity"], s["budget"], s["max_budget"],
		s["dread"], s["lit"], s["dark"], s["wisps"], s["warden"]])


## The Lamplighter is a rigged glb: prove the animations really exist and play.
func _check_model() -> void:
	var path := "res://assets/models/horror_warden.glb"
	if not ResourceLoader.exists(path):
		_check(false, "warden model present: " + path)
		return
	var scene := (load(path) as PackedScene).instantiate() as Node3D
	root.add_child(scene)
	await _w(2)
	var ap := scene.find_child("AnimationPlayer", true, false) as AnimationPlayer
	var sk := scene.find_child("Skeleton3D", true, false) as Skeleton3D
	_check(ap != null, "warden model has an AnimationPlayer")
	_check(sk != null, "warden model has a Skeleton3D")
	if ap != null:
		var names := Array(ap.get_animation_list())
		print("PROBE warden animations: %s" % str(names))
		for want in ["idle", "stalk", "advance", "windup", "lunge", "drag", "stun", "death", "spawn"]:
			_check(names.has(want), "warden animation exists: " + want)
		if sk != null:
			print("PROBE warden bones: %d" % sk.get_bone_count())
		ap.play("stalk")
		await _w(10)
		_check(ap.is_playing() and ap.current_animation == "stalk", "warden 'stalk' plays")
		if sk != null:
			var before: Array[Transform3D] = []
			for i in range(sk.get_bone_count()):
				before.append(sk.get_bone_global_pose(i))
			await _w(20)
			var moved := 0
			for i in range(sk.get_bone_count()):
				if not sk.get_bone_global_pose(i).is_equal_approx(before[i]):
					moved += 1
			print("PROBE warden bones=%d animated_bones=%d" % [sk.get_bone_count(), moved])
			_check(moved > 0, "warden skeleton actually deforms over time")
	scene.queue_free()


func _run() -> void:
	await _w(8)
	player = session.get_node_or_null("Player")
	wave = session.get_node_or_null("WaveManager")
	horror = session.get_node_or_null("Horror")
	_check(player != null, "Player spawned")
	_check(wave != null, "WaveManager spawned")
	if wave != null and wave.has_signal("run_won"):
		wave.connect("run_won", func(): _won = true)
	if mode == "horror":
		_check(horror != null, "Horror director spawned")
		var arena: Node = session.get_node_or_null("BunkerArena")
		_check(arena != null and arena.has_method("get_map_id") and String(arena.call("get_map_id")) == "blackwater",
			"arena is Blackwater Sanatorium")
		var grid: Node = arena.get("light_grid") if arena else null
		_check(grid != null, "HorrorLightGrid present")
		if grid:
			await _w(90) # banks relight through WARMING -> LIT
			print("PROBE lamps lit=%d dark=%d" % [grid.call("lit_zones").size(), grid.call("dark_zones").size()])
			_check(grid.call("lit_zones").size() == 9, "all nine lamp banks are lit at run start")
		_check_model()
	await _w(20)
	await _shot("start")

	var round_t := 0.0
	var guard := 0
	while guard < 2000000:
		guard += 1
		await process_frame
		_frames += 1
		var dt := 1.0 / 30.0
		_sim_t += dt
		_keep_alive()
		if quit_after > 0.0 and _sim_t >= quit_after:
			print("PROBE quit_after reached")
			break
		if _won:
			_won_t += dt
			if _won_t > 12.0:
				break
			continue
		if wave == null:
			continue
		var r: int = int(gs.get("current_round"))
		if r != _last_round:
			_last_round = r
			round_t = 0.0
			print("PROBE ---- ROUND %d ----" % r)
		round_t += dt

		if mode == "horror" and horror != null and is_instance_valid(horror):
			var st := String(horror.call("state_label"))
			if st != _last_state:
				_last_state = st
				_state_seen[st] = true
				_states_logged.append("r%02d %-8s t=%6.1fs" % [r, st, _sim_t])
				print("PROBE STATE -> %s (round %d, sim t=%.1fs)" % [st, r, _sim_t])
				_snapshot(st)
				await _shot("state_" + st.to_lower())

		if r > rounds:
			print("PROBE run passed the requested round count (%d)" % rounds)
			break

		if bool(wave.get("in_intermission")):
			if float(wave.get("intermission_timer")) > 0.5:
				wave.call("skip_intermission")
			continue
		if round_t < hold:
			continue
		_clear_horde()

	# ------------------------------------------------------------------
	if mode == "horror" and horror != null and is_instance_valid(horror):
		_snapshot("final")
		print("PROBE states seen: %s" % str(_state_seen.keys()))
		print("PROBE state order: %s" % " | ".join(_states_logged))
		var tail: Array = horror.call("log_tail", log_tail_lines)
		print("PROBE ---- director log (last %d of %d lines) ----" % [mini(tail.size(), log_tail_lines), tail.size()])
		for l in tail:
			print(l)
	await _shot("end")
	print("PROBE done sim_t=%.1fs frames=%d won=%s failures=%d" % [_sim_t, _frames, str(_won), failures])
	quit(1 if failures > 0 else 0)

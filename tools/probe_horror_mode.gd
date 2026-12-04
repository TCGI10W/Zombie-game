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
## Windowed, for screenshots (never combine with --headless):
##   godot --resolution 1280x720 --fixed-fps 30 --path . -s res://tools/probe_horror_mode.gd -- --mode=horror --shots=C:/tmp/horror --hold=35 --rounds=2
##
## NOTE ON BOOT ORDER: with `-s` the SceneTree script's `_initialize()` runs
## BEFORE the root enters the tree, so the GameState autoload has not run
## `_ready()` -> `load_config()` yet and would overwrite anything we set there.
## Everything that touches GameState therefore happens in `_run()`, after a
## couple of frames.
##
## The probe also backs up user://dead_protocol_save.cfg and user://run_save.cfg
## on entry and restores them on exit, so a probe run never changes what the
## owner last selected in the menu.

const SAVE_PATH := "user://dead_protocol_save.cfg"
const RUN_SAVE_PATH := "user://run_save.cfg"

var mode := "horror"
var diff := 2
var rounds := 12
var hold := 95.0
var shot_dir := ""
var shot_zones := "atrium,ward_w,morgue"
var quit_after := 0.0
var log_tail_lines := 4000
var full_log := false

var gs: Node
var session: Node
var player: Node3D
var wave: Node
var horror: Node
var arena: Node
var grid: Node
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
var _backup: Dictionary = {}
var _backup_had: Dictionary = {}


# ---------------------------------------------------------------------------
# Persistence hygiene
# ---------------------------------------------------------------------------
func _backup_file(path: String) -> void:
	if FileAccess.file_exists(path):
		_backup[path] = FileAccess.get_file_as_bytes(path)
		_backup_had[path] = true
	else:
		_backup_had[path] = false


func _restore_files() -> void:
	for path in _backup_had:
		var abs := ProjectSettings.globalize_path(path)
		if _backup_had[path]:
			var f := FileAccess.open(path, FileAccess.WRITE)
			if f != null:
				f.store_buffer(_backup[path])
				f.close()
				print("PROBE restored %s (%d bytes)" % [path, (_backup[path] as PackedByteArray).size()])
		elif FileAccess.file_exists(abs):
			DirAccess.remove_absolute(abs)
			print("PROBE removed %s (did not exist before the run)" % path)


# ---------------------------------------------------------------------------
# Boot
# ---------------------------------------------------------------------------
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
		elif a.begins_with("--zones="):
			shot_zones = a.substr(8)
		elif a.begins_with("--quit="):
			quit_after = float(a.substr(7))
		elif a.begins_with("--tail="):
			log_tail_lines = int(a.substr(7))
		elif a == "--full":
			full_log = true
	_backup_file(SAVE_PATH)
	_backup_file(RUN_SAVE_PATH)
	if shot_dir != "":
		# A run that sees fewer state changes than the previous one would
		# otherwise leave stale, mislabelled PNGs sitting next to the new set.
		DirAccess.make_dir_recursive_absolute(shot_dir)
		for f in DirAccess.get_files_at(shot_dir):
			if f.ends_with(".png"):
				DirAccess.remove_absolute(shot_dir.path_join(f))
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


func _boot_session() -> void:
	gs = root.get_node("GameState")
	# Wait for the autoload's _ready()/load_config() to finish, otherwise it
	# overwrites the mode we are about to ask for.
	await _w(3)
	var cfg_mode := String(gs.get("game_mode"))
	gs.set("game_mode", mode)
	gs.set("difficulty", diff)
	gs.set("pending_resume", false)
	gs.set("horror_debug_log", true)
	print("PROBE mode=%s diff=%d rounds=%d hold=%.0fs shots=%s" % [mode, diff, rounds, hold, shot_dir])
	print("PROBE config game_mode was '%s', GameState.game_mode now '%s'" % [cfg_mode, str(gs.get("game_mode"))])
	# Use the real scene-change path: it is the only one that leaves
	# SceneTree.current_scene pointing at the game while game_session._ready()
	# builds the player (player_controller.gd:526 does
	# get_tree().current_scene.add_child.call_deferred(...)). Hand-rolling
	# instantiate()+add_child() leaves current_scene null and the tac laser dot
	# never enters the tree.
	var err := change_scene_to_file("res://scenes/game.tscn")
	if err != OK:
		_check(false, "change_scene_to_file(res://scenes/game.tscn) -> %d" % err)
	await _w(2)
	session = current_scene
	print("PROBE after instantiate: session=%s game_mode=%s horror_node=%s" % [
		str(session), str(gs.get("game_mode")), str(session.get_node_or_null("Horror")) if session else "none"])


# ---------------------------------------------------------------------------
# Screenshots
# ---------------------------------------------------------------------------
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
	print("SHOT %s (%dx%d)" % [path, img.get_width(), img.get_height()])


func _aim(from: Vector3, to: Vector3) -> void:
	var look := to - from
	player.rotation.y = atan2(-look.x, -look.z)
	var hp_node := player.get("head_pivot") as Node3D
	if hp_node != null:
		hp_node.rotation.x = clampf(atan2(look.y, Vector2(look.x, look.z).length()), -1.4, 1.4)


func _snap_to_floor(p: Vector3) -> Vector3:
	var w3d := player.get_world_3d()
	var map: RID = w3d.navigation_map
	var q := NavigationServer3D.map_get_closest_point(map, p)
	if q == Vector3.ZERO:
		return p
	return q


func _clear_line(from: Vector3, to: Vector3) -> bool:
	var w3d := player.get_world_3d()
	var q := PhysicsRayQueryParameters3D.create(from, to)
	return w3d.direct_space_state.intersect_ray(q).is_empty()


## Stand the player somewhere sensible inside a room and look across it.
func _shot_zone(z: String) -> void:
	if shot_dir == "" or arena == null:
		return
	var c: Vector3 = arena.get("zone_centers").get(z, Vector3.ZERO)
	if c == Vector3.ZERO:
		return
	var r: Rect2 = arena.call("_zone_rect", z)
	var stand := Vector3(c.x - r.size.x * 0.36, c.y, c.z - r.size.y * 0.36)
	stand = _snap_to_floor(stand)
	# Report where the navmesh actually put us: a room that is not covered by
	# the navmesh snaps back into a neighbouring room and the photo is a lie.
	print("PROBE zone shot '%s': centre=%s stand=%s zone_at=%s" % [
		z, str(c.snapped(Vector3.ONE * 0.1)), str(stand.snapped(Vector3.ONE * 0.1)),
		String(arena.call("zone_at", stand))])
	player.global_position = stand
	_aim(stand + Vector3(0, 1.6, 0), c + Vector3(r.size.x * 0.25, 1.5, r.size.y * 0.25))
	await _shot("arena_" + z)


## Stand in the room the player is in (or the atrium) and look across it, so a
## director-state screenshot shows the lit room instead of whatever wall the
## camera happened to be facing when the state flipped.
func _stage_room() -> void:
	# Only the sanatorium knows about zones; in a normal mode the arena has no
	# `zone_at()` and the end-of-run screenshot is taken wherever we stand.
	if arena == null or player == null or not arena.has_method("zone_at"):
		return
	var z := String(arena.call("zone_at", player.global_position))
	if z == "":
		z = "atrium"
	var centers: Variant = arena.get("zone_centers")
	if not (centers is Dictionary) or not (centers as Dictionary).has(z):
		return
	var c: Vector3 = (centers as Dictionary)[z]
	var r: Rect2 = arena.call("_zone_rect", z)
	var stand := _snap_to_floor(Vector3(c.x - r.size.x * 0.36, c.y, c.z - r.size.y * 0.36))
	player.global_position = stand
	_aim(stand + Vector3(0, 1.6, 0), c + Vector3(r.size.x * 0.25, 1.5, r.size.y * 0.25))
	await _w(3)


## Force a Lamplighter into the world and photograph it from a clear angle.
func _shot_warden() -> void:
	if shot_dir == "" or horror == null:
		return
	var home: Vector3 = player.global_position
	if horror.get("_warden") == null:
		horror.call("_spawn_warden")
	var w: Node3D = horror.get("_warden")
	if w == null or not is_instance_valid(w):
		_check(false, "warden could be force-spawned for the screenshot")
		return
	# let it finish SPAWN so the model is on its feet and animating
	await _w(75)
	w = horror.get("_warden")
	if w == null or not is_instance_valid(w):
		_check(false, "warden survived long enough to be photographed")
		return
	# The director spawns it 20-32 m out and prefers the dark, so it is often
	# standing in the unlit yard where a photograph proves nothing. Give it up
	# to 20 simulated seconds to walk inside the building, then shoot it there.
	var waited := 0
	while waited < 300 and arena != null and String(arena.call("zone_at", w.global_position)) == "":
		await _w(1)
		waited += 1
		w = horror.get("_warden")
		if w == null or not is_instance_valid(w):
			break
	w = horror.get("_warden")
	if w == null or not is_instance_valid(w):
		_check(false, "warden survived long enough to be photographed")
		return
	print("PROBE warden photo: waited %d frames for it to walk indoors" % waited)
	var wp: Vector3 = w.global_position
	var eye_from := player.global_position + Vector3(0, 1.6, 0)
	var target := wp + Vector3(0, 1.5, 0)
	var best := Vector3.INF
	for i in range(12):
		var a := TAU * float(i) / 12.0
		var cand := _snap_to_floor(wp + Vector3(cos(a), 0.0, sin(a)) * 3.6)
		if cand.distance_to(wp) < 2.0:
			continue
		if _clear_line(cand + Vector3(0, 1.6, 0), target):
			best = cand
			break
	if best == Vector3.INF:
		best = _snap_to_floor(wp + Vector3(3.6, 0.0, 0.0))
	player.global_position = best
	_aim(best + Vector3(0, 1.6, 0), target)
	print("PROBE warden at %s state=%s, camera at %s" % [
		str(wp.snapped(Vector3.ONE * 0.1)),
		str(w.call("state_label")) if w.has_method("state_label") else ("state#%d" % int(w.get("state")) if w.get("state") != null else "?"),
		str(best.snapped(Vector3.ONE * 0.1))])
	await _shot("warden")
	# Put the player back inside the building: every state screenshot after
	# this one is taken from where the player stands, and the Lamplighter
	# spawns out in the unlit yard.
	player.global_position = _snap_to_floor(home)


# ---------------------------------------------------------------------------
# Light ownership audit (requirement: one writer for light state)
# ---------------------------------------------------------------------------
func _owner_of(n: Node) -> String:
	var p := n.get_parent()
	while p != null:
		var s := p.get_script() as Script
		if s != null and s.resource_path != "":
			return "%s (%s)" % [p.name, s.resource_path]
		p = p.get_parent()
	return "<no script owner>"


func _audit_light_owners() -> void:
	if arena == null or grid == null:
		return
	var owned: Dictionary = {}
	var banks: Dictionary = grid.get("banks")
	for z in banks:
		for l in banks[z]["lights"]:
			owned[l] = true
	for f in grid.get("_fires"):
		owned[f] = true
	var lights: Array = arena.find_children("*", "OmniLight3D", true, false)
	var before: Dictionary = {}
	var vis_before: Dictionary = {}
	for l in lights:
		var ol := l as OmniLight3D
		before[ol] = ol.light_energy
		vis_before[ol] = ol.visible
	await _w(90)
	var prop: Array = []
	var vis_changed: Array = []
	var moved := 0
	for ol in before:
		if not is_instance_valid(ol):
			continue
		if not is_equal_approx(float(before[ol]), ol.light_energy):
			moved += 1
			if not owned.has(ol):
				prop.append(ol)
		if bool(vis_before[ol]) != ol.visible:
			vis_changed.append(ol)
	print("PROBE light audit: %d omni lights under the arena, %d grid-owned, %d changed energy in 90 frames" % [
		before.size(), owned.size(), moved])
	# The old bug had two writers: BunkerArena._process() rewrote lamp
	# light_energy every frame, and the director toggled .visible. HorrorArena
	# overrides _process with a no-op, so the only way the parent writer could
	# still bite is if it had lamps left to write.
	_check((arena.get("flicker_lamps") as Array).is_empty(),
		"BunkerArena's flicker_lamps list is empty in the sanatorium (parent lamp writer has nothing to do)")
	_check((arena.get("powered_lamps") as Array).is_empty(),
		"BunkerArena's powered_lamps list is empty in the sanatorium")
	_check(vis_changed.is_empty(), "nothing toggles OmniLight3D.visible in the arena (old director bug)")
	if not vis_changed.is_empty():
		for f in vis_changed:
			print("   visible toggled on %s" % str(f.get_path()))
	# Prop indicator lamps (breaker levers, wall stations, the furnace) are
	# animated by their own prop scripts and are deliberately NOT part of the
	# lamp-bank state. List them so the owner can see exactly what they are.
	print("PROBE %d non-grid lights under the arena (prop indicator lamps):" % prop.size())
	for f in prop:
		print("   %s  owner=%s" % [str(f.get_path()), _owner_of(f)])


# ---------------------------------------------------------------------------
# Autopilot helpers
# ---------------------------------------------------------------------------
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


# ---------------------------------------------------------------------------
# Director log reporting
# ---------------------------------------------------------------------------
func _report_log() -> void:
	if horror == null or not is_instance_valid(horror):
		return
	var tail: Array = horror.call("log_tail", log_tail_lines)
	print("PROBE ---- director log: %d lines captured (showing %d) ----" % [tail.size(), mini(tail.size(), log_tail_lines)])
	var per_round: Dictionary = {}
	var scare_names: Dictionary = {}
	var round_budget: Dictionary = {}
	for l in tail:
		var s := String(l)
		var r := 0
		var ri := s.find(" r")
		if ri >= 0:
			r = int(s.substr(ri + 2, 2))
		if s.contains("] STATE ") or s.contains("] ROUND ") or s.contains("] WARDEN ") or s.contains("] DAWN"):
			print(s)
		if s.contains("] SCARE "):
			var id := s.substr(s.find("] SCARE ") + 8).split(" ")[0]
			per_round[r] = int(per_round.get(r, 0)) + 1
			scare_names[id] = int(scare_names.get(id, 0)) + 1
			if not full_log and int(per_round[r]) > 4:
				continue
			print(s)
		if s.contains("budget="):
			round_budget[r] = s
	if full_log:
		for l in tail:
			print(String(l))
	print("PROBE ---- scares fired per round ----")
	var keys := per_round.keys()
	keys.sort()
	for r in keys:
		print("   round %02d: %d scares" % [r, per_round[r]])
	print("PROBE ---- scare mix ----")
	var names := scare_names.keys()
	names.sort()
	for n in names:
		print("   %-12s x%d" % [n, scare_names[n]])


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
func _run() -> void:
	await _boot_session()
	await _w(8)
	player = session.get_node_or_null("Player")
	wave = session.get_node_or_null("WaveManager")
	horror = session.get_node_or_null("Horror")
	arena = session.get_node_or_null("BunkerArena")
	_check(player != null, "Player spawned")
	_check(wave != null, "WaveManager spawned")
	_check(String(gs.get("game_mode")) == mode, "GameState.game_mode is '%s'" % mode)
	if wave != null and wave.has_signal("run_won"):
		wave.connect("run_won", func(): _won = true)

	if mode != "horror":
		_check(horror == null, "no horror director in mode '%s'" % mode)
		_check(arena != null and String(arena.call("get_map_id")) != "blackwater",
			"arena is not the horror sanatorium")
		print("PROBE non-horror mode: arena=%s map=%s" % [
			str(arena), str(arena.call("get_map_id")) if arena else "none"])

	if mode == "horror":
		_check(horror != null, "Horror director spawned")
		_check(arena != null and arena.has_method("get_map_id") and String(arena.call("get_map_id")) == "blackwater",
			"arena is Blackwater Sanatorium")
		grid = arena.get("light_grid") if arena else null
		_check(grid != null, "HorrorLightGrid present")
		if grid:
			await _w(90) # banks relight through WARMING -> LIT
			print("PROBE lamps lit=%d dark=%d" % [grid.call("lit_zones").size(), grid.call("dark_zones").size()])
			_check(grid.call("lit_zones").size() == 9, "all nine lamp banks are lit at run start")
		await _audit_light_owners()
		_check_model()
	await _w(20)
	await _shot("start")
	if mode == "horror":
		for z in shot_zones.split(",", false):
			await _shot_zone(z.strip_edges())
		await _shot_warden()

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
				await _stage_room()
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
		_report_log()
	await _stage_room()
	await _shot("end")
	# One frame with a director caption up, so the HUD layout can be checked.
	if shot_dir != "" and horror != null and is_instance_valid(horror) and horror.has_method("_caption_show"):
		horror.call("_caption_show", "the caption sits above the flashlight meter")
		await _w(6)
		await _shot("caption_check")
	print("PROBE done sim_t=%.1fs frames=%d won=%s failures=%d" % [_sim_t, _frames, str(_won), failures])
	_restore_files()
	quit(1 if failures > 0 else 0)

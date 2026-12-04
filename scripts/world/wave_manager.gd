class_name WaveManager
extends Node

signal round_started(round_num: int, boss_cfg: Dictionary)
signal wave_status_changed(status_text: String)
signal boss_spawned(boss: ZombieEnemy)
signal boss_updated(boss: ZombieEnemy)
signal boss_defeated(boss_name: String)
signal powerup_collected(kind: String)
signal exfil_won()
signal run_won()

const PowerUpScript := preload("res://scripts/world/power_up.gd")
const RelicScript := preload("res://scripts/world/boss_relic.gd")
const BOSS_RELIC_CHANCE := 0.25
const HeliScript := preload("res://scripts/world/extraction_heli.gd")
const MAX_DROPS_PER_ROUND := 4
const MAX_ALIVE := 20

var arena: BunkerArena
var player: PlayerController
var enemies_container: Node3D

var zombies_to_spawn: int = 0
var alive_enemies: int = 0
var boss_pending: bool = false
var boss_intro_triggered: bool = false
var active_boss: ZombieEnemy = null
var active_bosses: Array[ZombieEnemy] = []


func _od() -> Node:
	var p := get_parent()
	if p != null:
		var n := p.get_node_or_null("Overdrive")
		if n != null:
			return n
	return get_tree().get_first_node_in_group("overdrive")

var spawn_timer: float = 0.0
var boss_intro_timer: float = 0.0
var intermission_timer: float = 0.0
var in_intermission: bool = false

var weather: Weather

# Extraction: 0 idle, 1 hold out, 2 boarding, 3 over
const EXFIL_HOLD := 90.0
const EXFIL_BOARD := 40.0
const LZ_RADIUS := 3.0
var exfil_state: int = 0
var exfil_timer: float = 0.0
var board_progress: float = 0.0
var lz_pos: Vector3 = Vector3(0.0, 0.0, 8.5)
var heli: Node3D
var lz_marker: Node3D
var hound_round: bool = false
var hounds_to_spawn: int = 0
var hound_timer: float = 0.0

var kills_until_drop: int = 0
var drops_this_round: int = 0
var _nuking: bool = false
var _blitz_spawned_round: int = 0
var _round_total_zombies: int = 0


func setup(p_arena: BunkerArena, p_player: PlayerController, p_container: Node3D) -> void:
	arena = p_arena
	if "lz_pos" in p_arena:
		lz_pos = p_arena.lz_pos
	player = p_player
	enemies_container = p_container
	kills_until_drop = randi_range(7, 12)
	arena.zone_opened.connect(func(zid: String):
		player.status_banner_requested.emit("%s OPENED — NEW WINDOWS ARE NOW ACTIVE" % arena.zone_names[zid], Color(1.0, 0.85, 0.4))
	)
	if not Net.is_online():
		if GameState.pending_resume:
			resume_saved_world()
		else:
			start_round(1) # online: NetGame starts round 1 once everyone has loaded


func start_round(round_num: int) -> void:
	var ev := _pick_event(round_num)
	if Net.is_online():
		_c_round.rpc(round_num, ev)
	_present_round(round_num, ev)
	_roll_round_leaders(round_num)
	if ev == "cunning":
		_commander_due = true
	elif ev == "relic_drop":
		_event_relic_drop()
	var n := Net.player_count()
	var crowd := 1.0 + 0.55 * float(n - 1)
	in_intermission = false
	drops_this_round = 0
	zombies_to_spawn = int(round(float(6 + round_num * 3) * crowd * GameState.diff("crowd") * (1.8 if ev == "swarm" else 1.0)))
	_round_total_zombies = zombies_to_spawn
	hounds_to_spawn = 0
	if hound_round:
		zombies_to_spawn = 0
		hounds_to_spawn = mini(int(round(float(6 + round_num) * crowd)), 26 + 6 * (n - 1))
		hound_timer = 4.0
	elif ev == "dead_fog":
		hounds_to_spawn = randi_range(2, 5)
		hound_timer = randf_range(5.0, 9.0)
	boss_pending = true
	boss_intro_triggered = false
	boss_intro_timer = 0.0
	spawn_timer = 1.5
	_emit_wave_status()


@rpc("authority", "call_remote", "reliable")
func _c_round(round_num: int, ev: String = "") -> void:
	in_intermission = false
	_present_round(round_num, ev)


# Special rounds: from round 4, about two rounds in five change the rules.
var _last_event_round: int = -9


func _pick_event(round_num: int) -> String:
	if GameState.is_overdrive():
		return ""
	if round_num < 4 or GameState.is_final_round(round_num):
		return ""
	if round_num - _last_event_round < 2 or randf() > 0.42:
		return ""
	var pool := ["blood_moon", "swarm", "dead_fog", "relic_drop"]
	if round_num >= 6:
		pool.append("cunning")
	if round_num >= 8:
		pool.append("toxic")
	_last_event_round = round_num
	return pool[randi() % pool.size()]


# A relic for every player lands in an open part of the map, away from them
func _event_relic_drop() -> void:
	var focus := _focus_pos()
	var spots: Array = []
	for zid in arena.boss_points:
		if not arena.is_zone_open(zid):
			continue
		for p in arena.boss_points[zid]:
			if (p as Vector3).distance_to(focus) > 16.0:
				spots.append([p, zid])
	var pos: Vector3 = arena.get_boss_spawn(focus)
	var zone := String(arena.zone_at(pos))
	if not spots.is_empty():
		var pick: Array = spots[randi() % spots.size()]
		pos = pick[0]
		zone = String(pick[1])
	_boss_relics(pos, 1.0)
	var where: String = arena.zone_names.get(zone, "MAP")
	get_tree().create_timer(3.0).timeout.connect(func():
		_banner_all("RELIC DROP — A RELIC FELL IN THE %s. GRAB IT WITHIN 2 MINUTES" % where, GameState.ROUND_EVENTS["relic_drop"]["color"]))


# What every player sees and gets when a round begins.
func _present_round(round_num: int, ev: String = "") -> void:
	GameState.current_round = round_num
	GameState.round_event = ev
	for hb in get_tree().get_nodes_in_group("hazard_barrels"):
		if is_instance_valid(hb) and hb.has_method("try_respawn"):
			hb.try_respawn(round_num)
	var atmo := get_parent().get_node_or_null("Atmosphere")
	if atmo and atmo.has_method("set_event"):
		atmo.set_event(ev)
	if ev != "" and ev != "relic_drop":
		var info: Dictionary = GameState.ROUND_EVENTS[ev]
		get_tree().create_timer(3.0).timeout.connect(func():
			if GameState.round_event == ev and is_instance_valid(player):
				GameState.play_sfx("thunder_far", -4.0, 0.95)
				player.status_banner_requested.emit("%s — %s" % [info["name"], info["desc"]], info["color"]))
	if GameState.is_overdrive():
		var od := _od()
		if od and od.has_method("roll_round_mutators"):
			od.roll_round_mutators(round_num)
			var sum: Array[String] = od.mutator_summary_lines()
			if not sum.is_empty():
				get_tree().create_timer(1.2).timeout.connect(func():
					if is_instance_valid(player):
						player.status_banner_requested.emit("CHAOS MUTATORS: " + "  •  ".join(sum), Color(1.0, 0.86, 0.24)))
	GameState.round_changed.emit(round_num)
	hound_round = round_num >= 5 and (round_num % 5 == 0) and not GameState.is_final_round(round_num)
	if GameState.is_overdrive():
		GameState.play_sfx("bolt_cycle", -2.0, 1.15)
	elif hound_round:
		GameState.play_sfx("thunder_far", -2.0, 0.92)
		GameState.play_sfx("hound_howl", -4.0, randf_range(0.95, 1.05))
	else:
		GameState.play_sfx("thunder_far", -7.0, randf_range(0.90, 1.06))
	GameState.rebuild_points_round = 0
	if GameState.has_unlock("armor") and is_instance_valid(player) and not player.is_dead and player.overshield < 25.0:
		player.overshield = 25.0
		player.hp_changed.emit(player.hp, player.max_hp, player.overshield)
	if round_num > 1:
		GameState.record_run()
		player.add_grenades(2)
	if weather:
		weather.set_storm(hound_round)
	var boss_cfg := GameState.get_boss_config(round_num)
	round_started.emit(round_num, boss_cfg)
	if round_num == GameState.FINAL_ROUND and GameState.game_mode == "casual":
		player.status_banner_requested.emit("FINAL ROUND! KILL THE PROGENITOR TO END THE OUTBREAK", Color(1.0, 0.82, 0.25))
	elif GameState.is_horror_mode() and GameState.is_final_round(round_num):
		player.status_banner_requested.emit("THE LAST NIGHT. KILL THE MATRON AND THE SUN COMES UP", Color(0.72, 0.5, 1.0))
	var ng := _ng()
	if ng:
		ng.on_round_start(round_num)
	# Autosave at the top of every round
	if is_instance_valid(player) and not player.is_dead:
		GameState.save_player_state(player.export_state())
	if Net.is_host():
		GameState.save_world(world_state())


func _ng() -> Node:
	return get_tree().get_first_node_in_group("net_game")


func _banner(text: String, col: Color) -> void:
	player.status_banner_requested.emit(text, col)
	if Net.is_online() and Net.is_host():
		_c_banner.rpc(text, col)


@rpc("authority", "call_remote", "reliable")
func _c_banner(text: String, col: Color) -> void:
	player.status_banner_requested.emit(text, col)


# Every player zombies can go after (this machine's player + teammates)
func _all_players() -> Array:
	return get_tree().get_nodes_in_group("net_players")


func _any_player_alive() -> bool:
	for p in _all_players():
		if not p.is_dead and not p.extracted:
			return true
	return false


# Near a random living player: where the action is
func _focus_pos() -> Vector3:
	var alive := []
	for p in _all_players():
		if not p.is_dead and not p.extracted:
			alive.append(p)
	if alive.is_empty():
		return player.global_position
	return (alive[randi() % alive.size()] as Node3D).global_position


func _nearest_player(pos: Vector3) -> Node3D:
	var best: Node3D = player
	var best_d := INF
	for p in _all_players():
		if p.is_dead or p.is_downed or p.extracted:
			continue
		var d := pos.distance_squared_to((p as Node3D).global_position)
		if d < best_d:
			best_d = d
			best = p
	return best


func _max_alive() -> int:
	return mini(MAX_ALIVE + 3 * (Net.player_count() - 1) + (6 if GameState.round_event == "swarm" else 0), 36)


func _net_register(z: ZombieEnemy, data: Dictionary) -> void:
	var ng := _ng()
	if ng:
		ng.register_zombie(z, data)


# Clients only mirror: the HUD's extraction countdown and boarding meter.
func _client_process(delta: float) -> void:
	if exfil_state == 1 or exfil_state == 2:
		exfil_timer = maxf(0.0, exfil_timer - delta)
	if exfil_state == 2 and is_instance_valid(player):
		var bp: Vector3 = heli.board_point() if is_instance_valid(heli) else lz_pos
		var d := Vector2(player.global_position.x - bp.x, player.global_position.z - bp.z).length()
		if d < LZ_RADIUS and not player.is_downed and not player.is_dead:
			board_progress = minf(1.0, board_progress + delta / 2.5)
		else:
			board_progress = maxf(0.0, board_progress - delta * 0.8)


func _process(delta: float) -> void:
	GameState.run_time += delta
	if Net.is_client():
		_client_process(delta)
		return
	_watch_downs()
	_process_feast(delta)
	if not _any_player_alive():
		return

	if exfil_state != 0:
		_process_exfil(delta)
		return

	if in_intermission:
		intermission_timer -= delta
		if intermission_timer <= 0.0:
			start_round(GameState.current_round + 1)
		return

	# Phase 1: zombies break in through the windows
	if zombies_to_spawn > 0 and alive_enemies < _max_alive():
		spawn_timer -= delta
		if spawn_timer <= 0.0:
			spawn_timer = maxf(0.55, 1.9 - float(GameState.current_round) * 0.12) * (0.6 if GameState.round_event == "swarm" else 1.0)
			zombies_to_spawn -= 1
			_spawn_regular_zombie(GameState.current_round)
	if GameState.is_overdrive() and _blitz_spawned_round != GameState.current_round and zombies_to_spawn <= maxi(2, _round_total_zombies / 2):
		_blitz_spawned_round = GameState.current_round
		var od_mid := _od()
		if od_mid and od_mid.has_method("spawn_blitz_zone"):
			var bz_pos: Vector3 = od_mid.spawn_blitz_zone(arena, player)
			if Net.is_online() and bz_pos != Vector3.INF:
				_c_blitz_pod.rpc(bz_pos)

	# Hound raid: dogs arrive in lightning strikes around the player
	if hounds_to_spawn > 0 and alive_enemies < 6 + GameState.current_round / 5 + 2 * (Net.player_count() - 1):
		hound_timer -= delta
		if hound_timer <= 0.0:
			hound_timer = randf_range(0.9, 1.7)
			hounds_to_spawn -= 1
			_spawn_hound(GameState.current_round)

	var crow_mgr := get_tree().get_first_node_in_group("crow_manager") if GameState.is_horror_mode() else null
	var hold_for_mutations: bool = crow_mgr != null and crow_mgr.has_method("has_imminent_mutations") and bool(crow_mgr.has_imminent_mutations())

	# Phase 2: the round boss arrives once the horde is dead
	if zombies_to_spawn <= 0 and hounds_to_spawn <= 0 and alive_enemies <= 0 and not hold_for_mutations and boss_pending:
		if not boss_intro_triggered:
			boss_intro_triggered = true
			boss_intro_timer = 2.5
			GameState.play_sfx("boss_roar", 2.0, 0.92)
			var horror := get_parent().get_node_or_null("Horror")
			if horror and horror.has_method("trigger_boss_blackout"):
				horror.trigger_boss_blackout(2.6)
			var cfg := GameState.get_boss_config(GameState.current_round)
			_banner(
				"ALL ZOMBIES ELIMINATED! ROUND %d BOSS INCOMING: %s!" % [GameState.current_round, cfg["name"]],
				cfg["color"]
			)
			_emit_wave_status()
		else:
			boss_intro_timer -= delta
			if boss_intro_timer <= 0.0:
				boss_pending = false
				boss_intro_triggered = false
				_spawn_round_boss(GameState.current_round)
		return

	# Phase 3: round over once the boss and its minions are dead
	if zombies_to_spawn <= 0 and hounds_to_spawn <= 0 and not boss_pending and alive_enemies <= 0 and not hold_for_mutations:
		in_intermission = true
		if GameState.is_overdrive():
			var od_end := _od()
			if od_end and od_end.has_method("clear_blitz_zone"):
				od_end.clear_blitz_zone()
			if Net.is_online():
				_c_clear_blitz_pod.rpc()
		if weather and weather.storm:
			weather.set_storm(false)
		intermission_timer = 12.0 if GameState.is_overdrive() else 8.0
		_emit_wave_status()
		var wait_s := 12 if GameState.is_overdrive() else 8
		_banner(
			"ROUND %s CLEARED! NEXT ROUND IN %ds — [%s] READY NOW (+100)!" % [GameState.to_roman(GameState.current_round), wait_s, GameState.key_label("ready_round")],
			Color(0.95, 0.82, 0.32)
		)


func skip_intermission() -> void:
	if Net.is_client() or not in_intermission or exfil_state != 0 or intermission_timer <= 0.4:
		return
	var early := intermission_timer >= 2.0
	intermission_timer = 0.0
	GameState.play_sfx("bolt_cycle", -1.0, 1.08)
	if early:
		GameState.add_points(100)
		_banner("EARLY READY BONUS +100! LAUNCHING ROUND %d!" % (GameState.current_round + 1), Color(0.45, 1.0, 0.58))
	start_round(GameState.current_round + 1)


# Picks an open window, favouring ones near the player.
func _pick_window() -> Node3D:
	var options := arena.get_open_windows()
	if options.is_empty():
		return null
	var weights: Array[float] = []
	var total := 0.0
	var focus := _focus_pos()
	for w in options:
		var d := w.global_position.distance_to(focus)
		var wt := 1.0 / (1.0 + d / 9.0)
		weights.append(wt)
		total += wt
	var roll := randf() * total
	for i in range(options.size()):
		roll -= weights[i]
		if roll <= 0.0:
			return options[i]
	return options.back()


func _spawn_regular_zombie(round_num: int, forced_pos: Vector3 = Vector3.INF, forced_variant: String = "") -> ZombieEnemy:
	var z := ZombieEnemy.new()
	z.add_to_group("enemies")

	var variant := forced_variant
	var ev := GameState.round_event if forced_pos == Vector3.INF else ""
	if variant == "":
		var roll := randf()
		var sp := GameState.diff("special")
		if ev == "toxic" and randf() < 0.32 and _count_alive("bloater") + _count_alive("spitter") < 8:
			variant = "bloater" if randf() < 0.5 else "spitter"
		elif round_num >= 10 and randf() < 0.1 * sp and _count_alive("spitter") < int(3 * sp):
			variant = "spitter"
		elif round_num >= 10 and randf() < 0.12 * sp and _count_alive("shielded") < int(4 * sp):
			variant = "shielded"
		elif round_num >= 6 and randf() < 0.07 * sp and _count_alive("bloater") < int(2 * sp):
			variant = "bloater"
		elif round_num >= 3 and randf() < 0.03 + 0.09 * GameState.horror():
			variant = "crawler" # scuttler: fast, low, hard to see in the dark
		elif round_num >= 3 and roll < 0.22:
			variant = "armored"
		elif round_num >= 2 and roll < 0.52:
			variant = "sprinter"
		else:
			variant = "walker"

	var window: Node3D = null
	var sp := forced_pos
	var spawn_sleeper := forced_pos == Vector3.INF and variant == "walker" and round_num >= 2 and randf() < 0.14 and GameState.is_horror_mode()
	if sp == Vector3.INF:
		if spawn_sleeper:
			sp = _hound_spawn_point()
		else:
			window = _pick_window()
			if window:
				var side := window.global_basis.x * randf_range(-0.85, 0.85)
				sp = window.spawn_pos() + side
				sp.y = 0.1
				if arena.is_inside_tree() and arena.get_world_3d():
					var wspace := arena.get_world_3d().direct_space_state
					var wfrom: Vector3 = window.attack_pos() + Vector3(0.0, 0.8, 0.0)
					var wto: Vector3 = sp + Vector3(0.0, 0.8, 0.0)
					var whit := wspace.intersect_ray(PhysicsRayQueryParameters3D.create(wfrom, wto, 1))
					if not whit.is_empty():
						sp = (whit["position"] as Vector3).lerp(window.attack_pos(), 0.25)
						sp.y = 0.1
			else:
				sp = arena.get_boss_spawn(_focus_pos())

	enemies_container.add_child(z)
	z.global_position = sp
	z.setup_regular(round_num, variant)
	z.max_hp *= (1.0 + 0.12 * float(Net.player_count() - 1)) * GameState.diff_hp_mult() * (0.5 if ev == "swarm" else 1.0)
	z.hp = z.max_hp
	z.base_damage *= GameState.diff_dmg_mult()
	z.base_speed *= GameState.diff("speed") * (1.15 if ev == "blood_moon" else 1.0)
	var od := _od()
	if od and od.has_method("has_mutator") and od.has_mutator("swift_horde"):
		z.base_speed *= 1.25
		z.point_reward = int(round(float(z.point_reward) * 1.35))
	z.target_player = _nearest_player(sp)
	if variant == "crawler" and forced_pos == Vector3.INF:
		z.base_speed *= 1.9
		z.point_reward = 90
	elif variant == "walker" or variant == "armored":
		# Nobody moves the same: drag-steppers, ones that stand and then
		# sprint, and (with horror) ones that only move when you look away
		var hr := GameState.horror()
		var sr := randf()
		if sr < 0.3 * hr:
			z.move_style = "lurker"
		elif sr < 0.3 * hr + 0.18:
			z.move_style = "burst"
		elif sr < 0.3 * hr + 0.5:
			z.move_style = "lurch"
	if spawn_sleeper:
		z.make_sleeper()
	elif window:
		z.set_entry_window(window)
	z.died.connect(_on_enemy_died)
	# Tiers: most are Rotters (1), some Stalkers (2, more on harder
	# difficulties). From round 6 a commander can turn up on its own, later
	# even a Warlord or an Overlord. Your nemesis hunts you from round 4.
	var leader_ok := forced_pos == Vector3.INF and variant != "spitter" and variant != "bloater"
	if _nemesis_due and leader_ok and _count_commanders() < MAX_COMMANDERS:
		_spawn_nemesis(z)
	elif _commander_due and leader_ok and _count_commanders() == 0:
		_commander_due = false
		z.apply_tier(_natural_commander_tier(round_num))
	elif ev == "cunning" or randf() < clampf(0.25 + 0.05 * float(GameState.difficulty - 1) + 0.01 * float(round_num), 0.15, 0.6):
		z.apply_tier(2)
	_net_register(z, {"k": "z", "v": variant, "r": round_num, "w": arena.windows.find(window) if window else -1,
		"t": z.tier, "cn": z.commander_name, "sk": z.stolen_skill, "nm": z.is_nemesis})

	alive_enemies += 1
	_emit_wave_status()

	if randf() < 0.45:
		z._play_3d_roar("zombie_roar_1", randf_range(0.88, 1.12))
	return z


func _spawn_hound(round_num: int) -> void:
	var pos := _hound_spawn_point()
	if weather:
		weather.strike(pos)
	var h := HoundEnemy.new()
	h.add_to_group("enemies")
	enemies_container.add_child(h)
	h.global_position = pos + Vector3(0, 0.1, 0)
	h.setup_hound(round_num)
	h.max_hp *= 1.0 + 0.12 * float(Net.player_count() - 1)
	h.hp = h.max_hp
	h.target_player = _nearest_player(pos)
	h.died.connect(_on_enemy_died)
	_net_register(h, {"k": "h", "r": round_num})
	alive_enemies += 1
	_emit_wave_status()


# A point on the navmesh 7-13 m from the player, inside an open zone.
func _hound_spawn_point() -> Vector3:
	var map := player.get_world_3d().navigation_map
	var focus := _focus_pos()
	for i in range(18):
		var ang := randf() * TAU
		var d := randf_range(7.0, 13.0)
		var cand := focus + Vector3(cos(ang) * d, 0.0, sin(ang) * d)
		var snapped := NavigationServer3D.map_get_closest_point(map, cand)
		if snapped.distance_to(focus) < 6.0 or absf(snapped.y) > 0.6:
			continue
		var zone := arena.zone_at(snapped)
		if zone == "" or not arena.is_zone_open(zone):
			continue
		return arena.find_clear_ground_point(snapped, zone, 0.44)
	var w := _pick_window()
	if w:
		return arena.find_clear_ground_point(w.inside_pos(), String(w.zone_id), 0.44)
	return arena.get_boss_spawn(focus)


func _count_alive(kind: String) -> int:
	var n := 0
	for node in get_tree().get_nodes_in_group("enemies"):
		var z := node as ZombieEnemy
		if z and not z.is_dead and ((kind == "bloater" and z.is_bloater) or (kind == "hound" and z.is_in_group("hounds")) or (kind == "spitter" and z.is_spitter) or (kind == "shielded" and z.is_shielded)):
			n += 1
	return n


func _spawn_round_boss(round_num: int) -> void:
	var kept: Array[ZombieEnemy] = []
	for b in active_bosses:
		if is_instance_valid(b) and not b.is_dead:
			kept.append(b)
	active_bosses = kept
	var cfg := GameState.get_boss_config(round_num)
	_spawn_single_boss(round_num, cfg, Vector3.ZERO)
	var twin_every := int(GameState.diff("twin_every"))
	if GameState.is_overdrive() and twin_every > 0 and round_num >= twin_every and (round_num % twin_every == 0):
		var cfg2 := GameState.get_boss_config(round_num + 1)
		_spawn_single_boss(round_num, cfg2, Vector3(3.2, 0.0, -2.5))
		_banner("TWIN BOSS SHOWDOWN!", Color(1.0, 0.45, 0.2))


func _spawn_single_boss(round_num: int, cfg: Dictionary, spawn_offset: Vector3 = Vector3.ZERO) -> ZombieEnemy:
	var boss := ZombieEnemy.new()
	boss.add_to_group("enemies")
	enemies_container.add_child(boss)
	var raw_sp := arena.get_boss_spawn(_focus_pos()) + spawn_offset
	boss.global_position = arena.find_clear_ground_point(raw_sp, "", 0.58)
	boss.setup_boss(cfg)
	# Bosses are tougher: +70% health, +30% damage, faster, more armor
	boss.max_hp *= 1.7 * (1.0 + 0.65 * float(Net.player_count() - 1)) * GameState.diff_hp_mult() * GameState.diff("boss")
	boss.hp = boss.max_hp
	boss.base_damage *= 1.3 * GameState.diff_dmg_mult()
	boss.base_speed *= 1.12 * minf(GameState.diff("speed"), 1.28 if GameState.is_overdrive() else 1.15)
	boss.endurance = minf(0.6, boss.endurance + 0.08)
	var od := _od()
	if od and od.has_method("decorate_boss"):
		od.decorate_boss(boss, round_num)
	boss.set_meta("final", bool(cfg.get("final", false)))
	boss.target_player = _nearest_player(boss.global_position)
	if is_instance_valid(boss.target_player):
		var tp := boss.target_player.global_position
		boss.look_at(Vector3(tp.x, boss.global_position.y, tp.z), Vector3.UP)
	boss._play_3d_roar("boss_roar", 0.95)
	boss.died.connect(_on_enemy_died)
	boss.boss_damaged.connect(func(b: ZombieEnemy): boss_updated.emit(b))
	boss.spawn_minion_requested.connect(func(pos: Vector3):
		var safe := NavigationServer3D.map_get_closest_point(boss.get_world_3d().navigation_map, pos)
		safe = arena.find_clear_ground_point(safe, "", 0.40)
		_spawn_regular_zombie(round_num, safe + Vector3(0, 0.1, 0), "crawler")
	)

	active_bosses.append(boss)
	active_boss = boss
	alive_enemies += 1
	_emit_wave_status()
	boss_spawned.emit(boss)
	_net_register(boss, {"k": "b", "r": round_num})
	return boss


func _on_enemy_died(enemy: ZombieEnemy, _was_headshot: bool) -> void:
	alive_enemies = maxi(0, alive_enemies - 1)
	_emit_wave_status()
	if enemy.tier >= 3 and not enemy.is_boss:
		_commander_slain(enemy)

	if (not Net.is_online() or Net.is_host()) and not enemy.is_boss and drops_this_round < 4:
		kills_until_drop -= 1
		if kills_until_drop <= 0:
			kills_until_drop = randi_range(9, 15)
			drops_this_round += 1
			var pu_pool := ["max_ammo", "double_points", "insta_kill", "nuke", "carpenter"]
			_spawn_powerup(pu_pool[randi() % pu_pool.size()], enemy.global_position)

	if enemy.is_boss:
		var remaining: Array[ZombieEnemy] = []
		for b in active_bosses:
			if is_instance_valid(b) and not b.is_dead and b != enemy:
				remaining.append(b)
		active_bosses = remaining
		if not active_bosses.is_empty():
			active_boss = active_bosses[0]
			boss_spawned.emit(active_boss)
			if enemy.get_meta("final", false):
				if Net.is_online():
					_c_victory.rpc()
				_victory()
			return
		active_boss = null
		if enemy.get_meta("final", false):
			if Net.is_online():
				_c_victory.rpc()
			_victory()
			return
		_boss_relics(enemy.global_position)
		if Net.is_online():
			_c_boss_down.rpc(enemy.display_name)
		_boss_down(enemy.display_name)


var _next_powerup_id: int = 1
var _powerups_taken: Dictionary = {}
var _powerup_kinds: Dictionary = {}


# Host decides drops; every machine shows them; whoever touches one first
# (as the host sees it) triggers it for the whole squad.
func _spawn_powerup(kind: String, pos: Vector3, owner: int = 0) -> void:
	var id := _next_powerup_id
	_next_powerup_id += 1
	_powerup_kinds[id] = kind
	if Net.is_online():
		_c_powerup.rpc(id, kind, pos, owner)
	_make_powerup(id, kind, pos, owner)


@rpc("authority", "call_remote", "reliable")
func _c_powerup(id: int, kind: String, pos: Vector3, owner: int) -> void:
	_make_powerup(id, kind, pos, owner)


var _relic_misses: Dictionary = {} # peer id -> bosses in a row without a relic


# Every player rolls their own relic (25%); the third boss without one
# always pays out.
func _boss_relics(pos: Vector3, chance: float = BOSS_RELIC_CHANCE) -> int:
	var ids: Array = Net.players.keys() if Net.is_online() else [1]
	ids.sort()
	var dropped := 0
	for i in range(ids.size()):
		var pid := int(ids[i])
		var miss := int(_relic_misses.get(pid, 0))
		if randf() < chance or miss >= 2:
			_relic_misses[pid] = 0
			dropped += 1
			var ang := float(i) / float(ids.size()) * TAU
			_spawn_powerup(_roll_relic(), pos + Vector3(cos(ang), 0.0, sin(ang)) * (1.2 if ids.size() > 1 else 0.0), pid if Net.is_online() else 0)
		else:
			_relic_misses[pid] = miss + 1
	return dropped


func _make_powerup(id: int, kind: String, pos: Vector3, owner: int = 0) -> void:
	var pu: Area3D = RelicScript.new() if kind.begins_with("relic:") else PowerUpScript.new()
	pu.kind = kind
	if kind.begins_with("relic:"):
		pu.owner_peer = owner
	pu.set_meta("pu_id", id)
	pu.add_to_group("net_powerups")
	get_parent().add_child(pu)
	pu.global_position = Vector3(pos.x, 0.0, pos.z)
	pu.collected.connect(func(_k: String): _request_powerup(id))
	var sfx := AudioStreamPlayer3D.new()
	sfx.stream = GameState.get_sfx_stream("powerup_spawn")
	sfx.bus = &"SFX"
	sfx.unit_size = 6.0
	pu.add_child(sfx)
	sfx.position.y = 1.0
	sfx.play()


func _request_powerup(id: int) -> void:
	if Net.is_host():
		_grant_powerup(id, Net.my_id())
	else:
		_s_powerup.rpc_id(1, id)


@rpc("any_peer", "call_remote", "reliable")
func _s_powerup(id: int) -> void:
	if Net.is_host():
		_grant_powerup(id, multiplayer.get_remote_sender_id())


func _grant_powerup(id: int, collector: int) -> void:
	if _powerups_taken.has(id) or not _powerup_kinds.has(id):
		return
	_powerups_taken[id] = true
	var kind: String = _powerup_kinds[id]
	if Net.is_online():
		_c_powerup_taken.rpc(id, kind, collector)
	_powerup_taken(id, kind, collector)


@rpc("authority", "call_remote", "reliable")
func _c_powerup_taken(id: int, kind: String, collector: int) -> void:
	_powerup_taken(id, kind, collector)


func _powerup_taken(id: int, kind: String, collector: int) -> void:
	for pu in get_tree().get_nodes_in_group("net_powerups"):
		if int(pu.get_meta("pu_id", -1)) == id:
			pu.queue_free()
	if kind.begins_with("relic:"):
		if collector == Net.my_id():
			_apply_relic(kind)
		else:
			var r := RelicScript.rarity_of(kind)
			player.status_banner_requested.emit("%s FOUND A %s RELIC: %s" % [Net.player_name(collector), RelicScript.RARITY_NAMES[r], RelicScript.describe(kind)], RelicScript.RARITY_COLORS[r])
		return
	_on_powerup_collected(kind)


# Host: rarity 55% common, 28% rare, 13% epic, 4% legendary. Epic and
# legendary relics can hold another operator's skill instead of stat levels.
func _roll_relic(bonus: bool = false) -> String:
	var roll := randf() * 100.0
	if bonus:
		roll = 35.0 + randf() * 65.0 # bought caches skip most commons
	var rarity := 0 if roll < 55.0 else (1 if roll < 83.0 else (2 if roll < 96.0 else 3))
	if rarity >= 2 and randf() < 0.4:
		var skills: Array = PlayerController.BORROWED_SKILLS.keys()
		return "relic:%d:skill:%s:%d" % [rarity, skills[randi() % skills.size()], 60 if rarity == 3 else 100]
	var stat: String = GameState.STATS[randi() % GameState.STATS.size()]["id"]
	return "relic:%d:stat:%s:%d" % [rarity, stat, [1, 2, 3, 5][rarity]]


# This machine's player picked up a relic.
func _apply_relic(kind: String) -> void:
	var p := kind.split(":")
	var r := RelicScript.rarity_of(kind)
	var col: Color = RelicScript.RARITY_COLORS[r]
	var levels: int = [1, 2, 3, 5][r]
	if p[2] == "stat" and r < 3 and GameState.has_unlock("relic_luck") and randf() < 0.25:
		r += 1 # career unlock: a lucky upgrade
		col = RelicScript.RARITY_COLORS[r]
		p[4] = str([1, 2, 3, 5][r])
	GameState.play_sfx("level_up", 0.0, 1.0 + 0.08 * float(r))
	GameState.play_sfx("buy_ching", -2.0, 1.3)
	if p[2] == "skill" and player.can_borrow(p[3]):
		player.grant_borrowed_skill(p[3], float(p[4]) / 100.0)
		return
	# A stat relic (or a skill you already have): levels into a stat that isn't maxed
	var stat_id: String = p[3] if p[2] == "stat" else ""
	if p[2] == "stat":
		levels = int(p[4])
	var open_stats: Array = []
	for s in GameState.STATS:
		if player.stat_level(s["id"]) < GameState.STAT_MAX_LEVEL:
			open_stats.append(s["id"])
	if stat_id == "" or not stat_id in open_stats:
		if open_stats.is_empty():
			GameState.add_points(1000 * (r + 1))
			player.status_banner_requested.emit("%s RELIC! ALL STATS MAXED — +%d POINTS" % [RelicScript.RARITY_NAMES[r], 1000 * (r + 1)], col)
			return
		stat_id = open_stats[randi() % open_stats.size()]
	var gained: int = player.grant_stat_levels(stat_id, levels)
	var stat_name := stat_id.to_upper()
	for s in GameState.STATS:
		if s["id"] == stat_id:
			stat_name = s["name"]
	player.status_banner_requested.emit("%s RELIC! +%d %s" % [RelicScript.RARITY_NAMES[r], gained, stat_name], col)


@rpc("authority", "call_remote", "reliable")
func _c_boss_down(boss_name: String) -> void:
	_boss_down(boss_name)


func _boss_down(boss_name: String) -> void:
	GameState.bosses_slain += 1
	boss_defeated.emit(boss_name)
	if is_instance_valid(player) and not player.is_dead:
		player.refill_all_ammo()
		player.hp = minf(player.max_hp, player.hp + 45.0)
		player.hp_changed.emit(player.hp, player.max_hp, player.overshield)
	if GameState.is_overdrive():
		var od := _od()
		if od and od.has_method("spawn_boss_draft"):
			od.spawn_boss_draft(Vector3(0.0, 0.0, 5.5), player)


func _on_powerup_collected(kind: String) -> void:
	if not is_instance_valid(player):
		return
	GameState.play_sfx("buy_ching", 2.0, 0.75)
	match kind:
		"max_ammo":
			if not player.is_dead:
				player.refill_all_ammo()
		"insta_kill":
			GameState.activate_powerup("insta_kill")
			player.status_banner_requested.emit("INSTA-KILL! EVERY HIT KILLS FOR 20s", Color(0.92, 0.94, 1.0))
		"double_points":
			GameState.activate_powerup("double_points")
			player.status_banner_requested.emit("DOUBLE POINTS! 2x POINTS FOR 20s", Color(0.30, 1.0, 0.42))
		"nuke":
			_detonate_nuke()
		"carpenter":
			for w in arena.windows:
				if w.has_method("repair_all"):
					w.repair_all()
			GameState.add_points(200)
			GameState.play_sfx("carpenter", 0.0, 1.0)
			player.status_banner_requested.emit("CARPENTER! EVERY WINDOW REBUILT  +200", Color(0.95, 0.72, 0.4))
		"fire_sale":
			GameState.activate_powerup("fire_sale", 30.0)
			GameState.play_sfx("crate_open", -1.0, 1.0)
			player.status_banner_requested.emit("FIRE SALE! MYSTERY CRATE COSTS 10 POINTS FOR 30s", Color(1.0, 0.35, 0.25))
	powerup_collected.emit(kind)


func _detonate_nuke() -> void:
	_nuking = true
	var killed := 0
	for node in (get_tree().get_nodes_in_group("enemies") if Net.is_host() else []):
		var z := node as ZombieEnemy
		if z and not z.is_dead and not z.is_boss:
			var res: Dictionary = z.take_damage(1.0e9, Vector3.ZERO, true, "explosive")
			if res["killed"]:
				killed += 1
	_nuking = false
	GameState.total_kills += killed
	GameState.add_points(400)
	GameState.play_sfx("grenade_explode", 3.0, 0.6)
	player.add_camera_shake(0.6)
	player.status_banner_requested.emit(("NUKE! %d ZOMBIES VAPORIZED  +400" % killed) if killed > 0 else "NUKE! THE HORDE IS VAPORIZED  +400", Color(1.0, 0.45, 0.18))


func _emit_wave_status() -> void:
	var txt := ""
	if exfil_state != 0:
		txt = "☢ EXTRACTION — %d HOSTILES" % alive_enemies
	elif in_intermission:
		txt = "INTERMISSION"
	elif boss_pending:
		if boss_intro_triggered:
			txt = "⚠ BOSS INCOMING!"
		else:
			var z_left := alive_enemies + zombies_to_spawn + hounds_to_spawn
			txt = ("HOUNDS: %d  (THEN BOSS)" if hound_round else "ZOMBIES: %d  (THEN BOSS)") % z_left
	else:
		txt = "☠ ROUND BOSS FIGHT"
	wave_status_changed.emit(txt)
	if Net.is_online() and Net.is_host():
		_c_status.rpc(txt, in_intermission)


@rpc("authority", "call_remote", "reliable")
func _c_status(txt: String, intermission: bool) -> void:
	in_intermission = intermission
	wave_status_changed.emit(txt)


# ---------------------------------------------------------------------------
# EXTRACTION
# ---------------------------------------------------------------------------
func start_exfil() -> void:
	if not Net.is_host():
		return
	in_intermission = false
	boss_pending = false
	zombies_to_spawn = 0
	hounds_to_spawn = 0
	spawn_timer = 1.5
	hound_timer = 12.0
	_boarded.clear()
	_board_progress.clear()
	_exfil_event("start")


var _boarded: Dictionary = {} # peer id -> true once on the chopper
var _board_progress: Dictionary = {} # peer id -> 0..1


# Extraction beats happen on every machine at the same moment.
func _exfil_event(ev: String) -> void:
	if Net.is_online() and Net.is_host():
		_c_exfil_event.rpc(ev)
	_present_exfil(ev)


@rpc("authority", "call_remote", "reliable")
func _c_exfil_event(ev: String) -> void:
	_present_exfil(ev)


func _present_exfil(ev: String) -> void:
	match ev:
		"start":
			exfil_state = 1
			exfil_timer = EXFIL_HOLD
			board_progress = 0.0
			in_intermission = false
			GameState.play_sfx("radio_call", 0.0, 1.0)
			GameState.play_sfx("exfil_siren", -4.0, 1.0)
			if weather:
				weather.set_storm(true)
			lz_marker = _make_lz_marker(lz_pos)
			player.status_banner_requested.emit("EXTRACTION INBOUND! HOLD OUT FOR 90 SECONDS, THEN GET TO THE FLARE IN THE COURTYARD", Color(1.0, 0.4, 0.2))
			wave_status_changed.emit("☢ EXTRACTION")
		"heli":
			exfil_timer = minf(exfil_timer, 26.0)
			heli = HeliScript.new()
			get_parent().add_child(heli)
			heli.fly_in(lz_pos, 24.0, 90.0)
			player.status_banner_requested.emit("CHOPPER INBOUND — HOLD ON!", Color(1.0, 0.75, 0.3))
		"ladder":
			exfil_state = 2
			exfil_timer = EXFIL_BOARD
			if heli:
				heli.lower_ladder()
			GameState.play_sfx("radio_beep", 0.0, 1.0)
			player.status_banner_requested.emit("THE CHOPPER IS HERE — GET TO THE LADDER!", Color(0.4, 1.0, 0.5))
		"depart":
			exfil_state = 3
			if is_instance_valid(lz_marker):
				lz_marker.queue_free()
			if is_instance_valid(player) and not player.extracted and not player.is_dead:
				player.status_banner_requested.emit("THE CHOPPER LEFT WITHOUT YOU...", Color(1.0, 0.25, 0.2))
				get_tree().create_timer(2.5).timeout.connect(func():
					if is_instance_valid(player) and not player.is_dead:
						player.revives = 0
						player.die()
				)
			get_tree().create_timer(2.2).timeout.connect(func():
				if is_instance_valid(heli):
					heli.depart()
			)


func _process_exfil(delta: float) -> void:
	if exfil_state == 3:
		return
	# Everything that's left comes for you
	spawn_timer -= delta
	if spawn_timer <= 0.0 and alive_enemies < _max_alive() + 4:
		spawn_timer = maxf(0.35, 0.95 - float(GameState.current_round) * 0.03) / sqrt(float(Net.player_count()))
		_spawn_regular_zombie(GameState.current_round + 1)
	if GameState.current_round >= 5:
		pass # no hounds any more

	exfil_timer -= delta
	if exfil_state == 1:
		if exfil_timer <= 26.0 and heli == null:
			_exfil_event("heli")
		if exfil_timer <= 0.0:
			_exfil_event("ladder")
	elif exfil_state == 2:
		var bp: Vector3 = heli.board_point() if heli else lz_pos
		var waiting := 0
		for p in _all_players():
			var pid: int = Net.my_id() if p == player else int(p.peer_id)
			if p.is_dead or _boarded.has(pid):
				continue
			waiting += 1
			var pos: Vector3 = (p as Node3D).global_position
			var d := Vector2(pos.x - bp.x, pos.z - bp.z).length()
			var prog: float = _board_progress.get(pid, 0.0)
			if d < LZ_RADIUS and not p.is_downed:
				prog += delta / 2.5
			else:
				prog = maxf(0.0, prog - delta * 0.8)
			_board_progress[pid] = prog
			if p == player:
				board_progress = prog
			if prog >= 1.0:
				_boarded[pid] = true
				waiting -= 1
				if pid == Net.my_id():
					_extract_local()
				else:
					_c_extract.rpc_id(pid)
		if (waiting <= 0 and not _boarded.is_empty()) or exfil_timer <= 0.0:
			_exfil_event("depart")


@rpc("authority", "call_remote", "reliable")
func _c_extract() -> void:
	_extract_local()


# This machine's player climbs aboard: they made it.
func _extract_local() -> void:
	if not is_instance_valid(player) or player.extracted:
		return
	player.extract_to(heli)
	GameState.play_sfx("radio_beep", 0.0, 0.95)
	GameState.record_exfil()
	exfil_won.emit()


# Burning red flare, smoke and a painted ring marking the landing zone.
func _make_lz_marker(pos: Vector3) -> Node3D:
	var root := Node3D.new()
	get_parent().add_child(root)
	root.global_position = pos
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = LZ_RADIUS - 0.15
	tm.outer_radius = LZ_RADIUS
	tm.rings = 48
	ring.mesh = tm
	ring.scale = Vector3(1.0, 0.05, 1.0)
	ring.position.y = 0.03
	ring.material_override = MaterialLib.get_emissive(Color(1.0, 0.3, 0.12), 2.5, 0.8)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(ring)
	var stick := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.03
	cm.bottom_radius = 0.035
	cm.height = 0.3
	stick.mesh = cm
	stick.material_override = MaterialLib.get_emissive(Color(1.0, 0.15, 0.08), 6.0)
	stick.position = Vector3(0, 0.08, 0)
	stick.rotation.z = 1.3
	root.add_child(stick)
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.18, 0.08)
	light.light_energy = 3.5
	light.omni_range = 11.0
	light.position.y = 0.6
	root.add_child(light)
	light.set_meta("flicker", true)
	var smoke := CPUParticles3D.new()
	smoke.amount = 60
	smoke.lifetime = 5.0
	smoke.direction = Vector3(0.15, 1, 0.05)
	smoke.spread = 12.0
	smoke.gravity = Vector3(0.35, 0.6, 0.1)
	smoke.initial_velocity_min = 0.6
	smoke.initial_velocity_max = 1.2
	smoke.scale_amount_min = 0.8
	smoke.scale_amount_max = 2.2
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 0.3))
	curve.add_point(Vector2(1.0, 2.8))
	smoke.scale_amount_curve = curve
	var grad := Gradient.new()
	grad.set_color(0, Color(1.0, 0.25, 0.15, 0.65))
	grad.set_color(1, Color(0.5, 0.18, 0.15, 0.0))
	smoke.color_ramp = grad
	var sm := StandardMaterial3D.new()
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sm.vertex_color_use_as_albedo = true
	if ResourceLoader.exists("res://assets/textures/soft_particle.png"):
		sm.albedo_texture = load("res://assets/textures/soft_particle.png")
	var q := QuadMesh.new()
	q.size = Vector2(1.0, 1.0)
	q.material = sm
	smoke.mesh = q
	smoke.position.y = 0.15
	root.add_child(smoke)
	var snd := AudioStreamPlayer3D.new()
	var st := GameState.get_sfx_stream("flare_burn")
	if st is AudioStreamWAV:
		var wav: AudioStreamWAV = (st as AudioStreamWAV).duplicate()
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = int(wav.get_length() * float(wav.mix_rate))  # in frames, whatever the import format
		snd.stream = wav
	snd.bus = &"SFX"
	snd.unit_size = 4.0
	root.add_child(snd)
	snd.play()
	GameState.play_sfx("flare_ignite", -2.0, 1.0)
	var tw := root.create_tween().set_loops()
	tw.tween_property(light, "light_energy", 2.4, 0.09)
	tw.tween_property(light, "light_energy", 3.8, 0.13)
	return root


@rpc("authority", "call_remote", "reliable")
func _c_victory() -> void:
	_victory()


# The final boss is dead: the run is won for everyone still in it.
func _victory() -> void:
	set_process(false)
	for z in get_tree().get_nodes_in_group("enemies"):
		if is_instance_valid(z) and not z.is_dead and not z.net_puppet:
			z.take_damage(1.0e9, Vector3.ZERO, true, "explosive")
	GameState.play_sfx("radio_beep", 0.0, 0.95)
	if is_instance_valid(player):
		player.revive_invuln = 9999.0
	run_won.emit()


# ---------------------------------------------------------------------------
# RUN SAVE / RESUME / LATE JOIN
# ---------------------------------------------------------------------------
func world_state() -> Dictionary:
	var doors: Array = []
	var power := false
	for n in arena.find_children("*", "", true, false):
		if "_opened" in n and "zone_id" in n and n._opened:
			doors.append(String(n.zone_id))
		if "_running" in n and n._running:
			power = true
	return {"run_id": GameState.run_id, "round": GameState.current_round, "difficulty": GameState.active_diff_index(), "mode": GameState.game_mode,
		"doors": doors, "power": power, "players": Net.player_count()}


# Host/solo: open the saved doors, restore power, start at the saved round.
func resume_saved_world() -> void:
	var w := GameState.load_world()
	var start := maxi(1, int(w.get("round", 1)))
	for n in arena.find_children("*", "", true, false):
		if "_opened" in n and "zone_id" in n and String(n.zone_id) in w.get("doors", []):
			Net.world(n, "open")
		if "_running" in n and bool(w.get("power", false)) and not n._running:
			Net.world(n, "start")
	start_round(start)
	_banner("RUN RESUMED — ROUND %d" % start, Color(0.55, 0.9, 1.0))



# ---------------------------------------------------------------------------
# ZOMBIE TIERS: the brain feast, commanders and the nemesis
# ---------------------------------------------------------------------------
const MAX_COMMANDERS := 2
const TrapScript := preload("res://scripts/world/zombie_trap.gd")
const Brain := preload("res://scripts/enemies/commander_brain.gd")
var _commander_due: bool = false
var _nemesis_due: bool = false
var _nemesis_seen: bool = false
var _was_down: Dictionary = {}
var _feast_pos: Vector3 = Vector3.INF
var _feast_op: String = "" # operator whose brain is on the menu
var _feast_name: String = ""
var _feasters: Array = []
var _feast_t: float = 0.0
var _feast_fight: float = -1.0


func _count_commanders() -> int:
	var n := 0
	for e in get_tree().get_nodes_in_group("enemies"):
		if not e.is_dead and not e.is_boss and e.tier >= 3:
			n += 1
	return n


# Rolls what the next natural commander is, once per round
func _roll_round_leaders(round_num: int) -> void:
	_commander_due = round_num >= 6 and randf() < clampf(0.25 + 0.05 * float(round_num - 6) + 0.04 * float(GameState.difficulty), 0.0, 0.9)
	if not _nemesis_seen and not GameState.nemesis.is_empty() and round_num >= 4 and (randf() < 0.35 or round_num >= 8):
		_nemesis_due = true
		_nemesis_seen = true


func _natural_commander_tier(round_num: int) -> int:
	if round_num >= 17 and randf() < 0.2:
		return 5
	if round_num >= 12 and randf() < 0.3:
		return 4
	return 3


# The commander that killed you in an earlier run comes back for more
func _spawn_nemesis(z: ZombieEnemy) -> void:
	_nemesis_due = false
	var nm: Dictionary = GameState.nemesis
	z.commander_name = String(nm.get("name", "THE NAMELESS"))
	z.stolen_skill = String(nm.get("skill", ""))
	z.is_nemesis = true
	z.apply_tier(clampi(int(nm.get("tier", 3)), 3, 5))
	z.max_hp *= 1.35
	z.hp = z.max_hp
	_banner_all("YOUR NEMESIS HAS FOUND YOU: %s %s" % [z.commander_name, "★".repeat(z.tier)], Color(1.0, 0.2, 0.3))
	GameState.play_sfx("boss_roar", 0.0, 0.7)


func _operator_of(p: Node) -> String:
	if p is PlayerController:
		return (p as PlayerController).char_id
	if p.get("peer_id") != null:
		return String((Net.players.get(int(p.get("peer_id")), {}) as Dictionary).get("char", ""))
	return ""


func _name_of(p: Node) -> String:
	if Net.is_online() and p.get("peer_id") != null:
		return Net.player_name(int(p.get("peer_id")))
	if Net.is_online() and p is PlayerController:
		return Net.player_name(Net.my_id())
	return ""


# A player just went down: the nearest zombies run for the body and fight
# over the brain. The winner ranks up one tier.
func _watch_downs() -> void:
	for p in get_tree().get_nodes_in_group("net_players"):
		var down: bool = bool(p.get("is_downed")) or bool(p.get("is_dead"))
		var key := p.get_instance_id()
		if down and not _was_down.get(key, false):
			_start_feast(p.global_position, _operator_of(p), _name_of(p))
		_was_down[key] = down


func _start_feast(pos: Vector3, op: String = "", who: String = "") -> void:
	if _feast_pos != Vector3.INF:
		return
	var list: Array = []
	for e in get_tree().get_nodes_in_group("enemies"):
		if e.is_dead or e.is_boss or e.entry_stage < 3 or e.rise_timer > 0.0:
			continue
		var d: float = e.global_position.distance_to(pos)
		if d < 30.0:
			list.append([d, e])
		if e.commander:
			e.commander.on_player_down()
	if list.size() < 2:
		return
	list.sort_custom(func(a, b): return a[0] < b[0])
	_feasters.clear()
	for i in range(mini(4, list.size())):
		var e: ZombieEnemy = list[i][1]
		e.give_order("feast", pos + Vector3(randf_range(-0.8, 0.8), 0, randf_range(-0.8, 0.8)), 12.0)
		_feasters.append(e)
	_feast_pos = pos
	_feast_op = op
	_feast_name = who
	_feast_t = 12.0
	_feast_fight = -1.0
	_banner_all("THEY'RE FIGHTING OVER %s BRAIN — KILL THEM BEFORE ONE EATS IT" % ((who + "'S") if who != "" else "YOUR"), Color(1.0, 0.45, 0.35))


func _process_feast(delta: float) -> void:
	if _feast_pos == Vector3.INF:
		return
	_feasters = _feasters.filter(func(e): return is_instance_valid(e) and not e.is_dead)
	_feast_t -= delta
	if _feasters.is_empty() or _feast_t <= 0.0:
		_feast_pos = Vector3.INF
		return
	var arrived: Array = _feasters.filter(func(e): return e.at_order_spot(2.2))
	if _feast_fight < 0.0 and arrived.size() >= 1:
		_feast_fight = 3.5 # they claw at each other over the head
	if _feast_fight >= 0.0:
		_feast_fight -= delta
		for e in arrived:
			e.order_t = maxf(e.order_t, 1.0)
		if _feast_fight <= 0.0:
			_finish_feast(arrived if not arrived.is_empty() else _feasters)


func _finish_feast(contenders: Array) -> void:
	# Higher tiers win more often
	var total := 0.0
	for e in contenders:
		total += float(e.tier + 1)
	var r := randf() * total
	var winner: ZombieEnemy = contenders[0]
	for e in contenders:
		r -= float(e.tier + 1)
		if r <= 0.0:
			winner = e
			break
	for e in _feasters:
		e.order_t = 0.0
		e.order_kind = ""
	_feast_pos = Vector3.INF
	var whose := (_feast_name + "'S") if _feast_name != "" else "YOUR"
	var new_tier := mini(5, winner.tier + 1)
	if new_tier >= 3 and winner.tier < 3 and _count_commanders() >= MAX_COMMANDERS:
		new_tier = winner.tier # the horde has enough leaders already
	if new_tier == winner.tier:
		winner.hp = winner.max_hp
		_banner_all("A ZOMBIE ATE %s BRAIN" % whose, Color(1.0, 0.6, 0.4))
		return
	# A brain carries its owner's training: the eater learns that operator's skill
	var learned: String = Brain.OPERATOR_SKILL.get(_feast_op, "")
	if learned != "" and (winner.tier < 3 or winner.stolen_skill == ""):
		winner.stolen_skill = learned
	winner.apply_tier(new_tier)
	winner.hp = winner.max_hp
	winner.tier_up_fx()
	if new_tier >= 3:
		var skill_name: String = (Brain.SKILLS.get(winner.stolen_skill, {}) as Dictionary).get("name", "")
		_banner_all("%s ATE %s BRAIN — %s %s%s" % [winner.commander_name, whose, "★".repeat(new_tier), ZombieEnemy.TIER_NAMES[new_tier],
			("  •  IT LEARNED " + skill_name) if skill_name != "" else ""], ZombieEnemy.TIER_COLORS[new_tier])
	else:
		_banner_all("A ZOMBIE ATE %s BRAIN — IT IS NOW A %s" % [whose, ZombieEnemy.TIER_NAMES[new_tier]], ZombieEnemy.TIER_COLORS[new_tier])


# A zombie that keeps hurting players grows smarter (called by the zombie)
func blood_evolve(z: ZombieEnemy) -> void:
	if z.is_dead or z.is_boss:
		return
	var nt := z.tier + 1
	if nt >= 3 and (_count_commanders() >= MAX_COMMANDERS or GameState.current_round < 3):
		return
	z.apply_tier(nt)
	z.tier_up_fx()
	if nt >= 3:
		z.hp = z.max_hp
		_banner_all("%s TASTED BLOOD AND LEARNED TO THINK — %s %s" % [z.commander_name, "★".repeat(nt), ZombieEnemy.TIER_NAMES[nt]], ZombieEnemy.TIER_COLORS[nt])


func _commander_slain(z: ZombieEnemy) -> void:
	if z.commander:
		z.commander.on_death()
	# Leaderless: the zombies around it stand stunned
	var stun := 1.5 + 0.5 * float(z.tier - 3)
	for e in get_tree().get_nodes_in_group("enemies"):
		if e == z or e.is_dead or e.is_boss or e.tier >= 3:
			continue
		if e.global_position.distance_to(z.global_position) < 16.0:
			e.apply_stun(stun)
			e.buff_t = 0.0
			e.aura_t = 0.0
			e.order_t = 0.0
			e.order_kind = ""
	GameState.commanders_slain += 1
	var rank: String = ZombieEnemy.TIER_NAMES[z.tier]
	if z.is_nemesis:
		_boss_relics(z.global_position, 1.0)
		GameState.nemesis = {}
		GameState.life_nemesis_slain += 1
		GameState.write_save()
		GameState.add_points(2500)
		if Net.is_online():
			var ng := _ng()
			if ng:
				ng._c_award.rpc(2500, "NEMESIS")
		_banner_all("NEMESIS SLAIN! %s IS DEAD FOR GOOD  •  +2500  •  RELIC DROPPED" % z.commander_name, Color(1.0, 0.85, 0.3))
		GameState.play_sfx("level_up", 0.0, 0.8)
		return
	var dropped := _boss_relics(z.global_position, [0.5, 0.75, 1.0][z.tier - 3])
	_banner_all("%s %s SLAIN! THE HORDE IS STUNNED%s" % [rank, z.commander_name, "  •  RELIC DROPPED" if dropped > 0 else ""], Color(0.5, 1.0, 0.6))


func spawn_zombie_trap(pos: Vector3, t: int) -> void:
	_place_trap(pos, t)
	var ng := _ng()
	if ng:
		ng.zombie_trap(pos, t)


func _place_trap(pos: Vector3, t: int) -> void:
	var trap: Node3D = TrapScript.new()
	trap.tier = t
	get_tree().current_scene.add_child(trap)
	trap.global_position = pos


func _banner_all(text: String, col: Color) -> void:
	if is_instance_valid(player):
		player.status_banner_requested.emit(text, col)
	if Net.is_online():
		_c_banner.rpc(text, col)


@rpc("authority", "call_remote", "reliable")
func _c_blitz_pod(pos: Vector3) -> void:
	var od := _od()
	if od and od.has_method("spawn_blitz_zone_at"):
		od.spawn_blitz_zone_at(pos, player)


@rpc("authority", "call_remote", "reliable")
func _c_clear_blitz_pod() -> void:
	var od := _od()
	if od and od.has_method("clear_blitz_zone"):
		od.clear_blitz_zone()


func spawn_crimson_reborn(pos: Vector3) -> ZombieEnemy:
	if Net.is_online() and not Net.is_host():
		return null
	if arena and arena.has_method("find_clear_ground_point"):
		pos = arena.find_clear_ground_point(pos, "", 0.40)
	var z := ZombieEnemy.new()
	z.add_to_group("enemies")
	enemies_container.add_child(z)
	z.global_position = pos
	z.setup_regular(maxi(1, GameState.current_round), "sprinter")
	z.max_hp *= GameState.diff_hp_mult()
	z.hp = z.max_hp
	z.base_damage *= GameState.diff_dmg_mult()
	z.base_speed *= GameState.diff("speed")
	z.target_player = _nearest_player(pos)
	z.make_crimson_reborn()
	z.died.connect(_on_enemy_died)
	alive_enemies += 1
	if Net.is_online() and _ng():
		_ng().register_zombie(z, {"k": "z", "r": maxi(1, GameState.current_round), "v": "sprinter", "t": z.tier})
	return z

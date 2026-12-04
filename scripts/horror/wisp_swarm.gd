class_name WispSwarm
extends Node3D
## Owns every GLOOM WISP and the corpse->wisp bloom rule.
##
## Stays in the legacy group "crow_manager" and keeps the old crow manager's
## method names (register_corpse / has_imminent_mutations / on_world_sound)
## so scripts/enemies/zombie_enemy.gd -- which this workstream does not own --
## keeps working with no edits.

const BLOOM_TIME := 9.0
const CORPSE_MAX_AGE := 22.0
const MAX_CORPSES := 10

var arena: Node3D
var player: Node3D
var grid: HorrorLightGrid
var director: Node
var max_wisps: int = 3
var wisps: Array = []
var corpses: Array = []
var _next_corpse_id: int = 0


func setup(p_arena: Node3D, p_player: Node3D, p_grid: HorrorLightGrid, p_director: Node) -> void:
	arena = p_arena
	player = p_player
	grid = p_grid
	director = p_director
	add_to_group("crow_manager")


func _ready() -> void:
	add_to_group("crow_manager")


# ---------------------------------------------------------------------------
# Spawning
# ---------------------------------------------------------------------------
func alive() -> int:
	var n := 0
	for w in wisps:
		if is_instance_valid(w) and not w.is_dead:
			n += 1
	return n


func can_spawn() -> bool:
	return alive() < max_wisps


func spawn_wisp(pos: Vector3, zone: String = "") -> GloomWisp:
	var w := GloomWisp.new()
	w.setup(self, player, grid, director, zone)
	add_child(w)
	w.global_position = pos
	wisps.append(w)
	return w


## Spawn a wisp in a dark room far from the player, aimed at a lit bank.
func spawn_at_edge(zone: String = "") -> GloomWisp:
	if not can_spawn() or not is_instance_valid(player):
		return null
	var map := get_world_3d().navigation_map
	var from := player.global_position
	var best := Vector3.INF
	var best_score := -INF
	for i in range(14):
		var ang := randf() * TAU
		var r := randf_range(16.0, 30.0)
		var cand := NavigationServer3D.map_get_closest_point(map, from + Vector3(cos(ang) * r, 0.0, sin(ang) * r))
		if cand == Vector3.ZERO:
			continue
		var score := -cand.distance_to(from) * 0.05
		if grid != null:
			score -= grid.light_at(cand + Vector3(0, 1.0, 0)) * 4.0
		if score > best_score:
			best_score = score
			best = cand
	if best == Vector3.INF:
		return null
	var tgt := zone
	if tgt == "" and grid != null:
		var lit := grid.lit_zones()
		if not lit.is_empty():
			tgt = lit[randi() % lit.size()]
	var w := spawn_wisp(best + Vector3(0, GloomWisp.HOVER, 0), tgt)
	return w


# ---------------------------------------------------------------------------
# Legacy crow-manager contract (called from zombie_enemy.gd)
# ---------------------------------------------------------------------------
func register_corpse(zombie: Node3D, was_headshot: bool, ragdoll: Node3D = null) -> int:
	if not is_instance_valid(zombie):
		return -1
	var pos := zombie.global_position
	if is_instance_valid(ragdoll) and ragdoll.has_method("corpse_center"):
		pos = ragdoll.corpse_center()
	var cid := _next_corpse_id
	_next_corpse_id += 1
	corpses.append({
		"id": cid,
		"zombie": zombie,
		"ragdoll": ragdoll,
		"pos": pos,
		"was_headshot": was_headshot,
		"age": 0.0,
		"bloom": BLOOM_TIME * (1.35 if was_headshot else 1.0),
	})
	while corpses.size() > MAX_CORPSES:
		_drop_corpse(0)
	return cid


## The wave manager holds the boss back while a corpse is about to bloom.
func has_imminent_mutations() -> bool:
	for c in corpses:
		if float(c["bloom"]) <= 1.6 and _corpse_is_dark(c):
			return true
	return false


func on_world_sound(pos: Vector3, radius: float, _urgent: bool = false, _kind: String = "noise") -> void:
	for w in wisps:
		if is_instance_valid(w) and not w.is_dead:
			w.alert(pos, radius)


func _corpse_is_dark(c: Dictionary) -> bool:
	if grid == null:
		return true
	return grid.light_at(Vector3(c["pos"]) + Vector3(0, 1.0, 0)) < 0.15


func _drop_corpse(i: int) -> void:
	if i < 0 or i >= corpses.size():
		return
	var c: Dictionary = corpses[i]
	corpses.remove_at(i)
	var z: Node3D = c["zombie"]
	if is_instance_valid(z) and z.has_method("despawn_corpse"):
		z.despawn_corpse(0.5)
	elif is_instance_valid(z):
		z.queue_free()


func clear_all() -> void:
	for i in range(corpses.size() - 1, -1, -1):
		_drop_corpse(i)
	for w in wisps:
		if is_instance_valid(w):
			w.queue_free()
	wisps.clear()


# ---------------------------------------------------------------------------
func _process(delta: float) -> void:
	var live: Array = []
	for w in wisps:
		if is_instance_valid(w) and not w.is_dead:
			live.append(w)
	wisps = live

	for i in range(corpses.size() - 1, -1, -1):
		var c: Dictionary = corpses[i]
		var z: Node3D = c["zombie"]
		if not is_instance_valid(z):
			corpses.remove_at(i)
			continue
		c["age"] = float(c["age"]) + delta
		# a body left in the dark goes to the wisps; a body in the light does not
		if _corpse_is_dark(c):
			c["bloom"] = float(c["bloom"]) - delta
		else:
			c["bloom"] = minf(float(c["bloom"]) + delta * 0.5, BLOOM_TIME)
		if float(c["bloom"]) <= 0.0:
			var p := Vector3(c["pos"])
			corpses.remove_at(i)
			if can_spawn():
				spawn_wisp(p + Vector3(0, 0.5, 0), "")
				GameState.play_sfx("glitch_burst", -12.0, randf_range(0.7, 0.9))
			if is_instance_valid(z) and z.has_method("despawn_corpse"):
				z.despawn_corpse(0.7)
			continue
		if float(c["age"]) >= CORPSE_MAX_AGE:
			_drop_corpse(i)

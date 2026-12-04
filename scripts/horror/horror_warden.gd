class_name HorrorWarden
extends CharacterBody3D
## THE LAMPLIGHTER -- the HORROR-mode stalker.
##
## Replaces "The Hollow" (a procedural capsule that teleported and snapped its
## face into the camera). This one is a real Blender-built, armature-skinned,
## animated character that walks the navigation mesh.
##
## Behaviour
##   STALK   picks a hidden, unlit spot 9-20 m from you and walks to it. It
##           only ever closes the distance while you are not looking at it.
##   CLOSE   when you are in the dark (or your Dread is high) it walks you down.
##   WINDUP  a 1.1 s telegraphed raise of both arms + a rising iron scrape.
##           Leave the light, or simply back out of reach, and it aborts.
##   LUNGE   a short committed dash along the floor.
##   DRAG    it has you. You are hauled toward the nearest dark room while it
##           drains health. Shoot it off you (BREAK_DAMAGE) or survive the
##           3 s haul.
##   STUN    hold your flashlight beam on it for BURN_TIME: it drops you and
##           recoils.
##   RETREAT it walks away into the dark and the director puts it on cooldown.
##
## Counterplay, in order of strength: stay in lit rooms (it cannot begin a
## windup inside light), keep the beam on it, shoot it (it has real health).

signal grabbed
signal released(broke_free: bool)
signal banished(killed: bool)

const MODEL := "res://assets/models/horror_warden.glb"
const GRAVITY := 14.0

const STALK_SPEED := 2.6
const CLOSE_SPEED := 4.4
const RETREAT_SPEED := 6.0
const LUNGE_SPEED := 13.0

const WINDUP_TIME := 1.1
const LUNGE_TIME := 0.42
const DRAG_TIME := 3.0
const STUN_TIME := 2.4
const DEATH_TIME := 2.4
const SPAWN_TIME := 1.4
const BURN_TIME := 2.2
const BREAK_DAMAGE := 90.0
const REACH := 2.3
const LUNGE_REACH := 1.35
## A hunt is a visit, not a siege: if it cannot get to you (you are sitting in
## a lit room, or it cannot find a hidden spot) it gives up and walks off, so
## the director's HUNT state always resolves and the cooldown can restart.
const MAX_LIFE := 58.0

enum State { SPAWN, STALK, CLOSE, WINDUP, LUNGE, DRAG, STUN, RETREAT, DYING }

var director: Node
var player: Node3D
var grid: HorrorLightGrid
var arena: Node3D

var state: int = State.SPAWN
var hp: float = 400.0
var max_hp: float = 400.0
var matron: bool = false           # climax form: ignores light, hits harder
var aggression: float = 0.5        # 0..1, pushed by the director
var observed: bool = false
var dist: float = 99.0
var is_dead: bool = false

var _model: Node3D
var _anim: AnimationPlayer
var _skeleton: Skeleton3D
var _hurtboxes: Array = []
var _path: PackedVector3Array = PackedVector3Array()
var _path_i: int = 0
var _state_t: float = 0.0
var _life_t: float = 0.0
var _think_t: float = 0.0
var _burn_t: float = 0.0
var _stare_t: float = 0.0
var _unseen_t: float = 0.0
var _drag_dmg_t: float = 0.0
var _drag_from: Vector3 = Vector3.ZERO
var _drag_to: Vector3 = Vector3.ZERO
var _drag_break: float = 0.0
var _lunge_dir: Vector3 = Vector3.ZERO
var _static: AudioStreamPlayer3D
var _scrape: AudioStreamPlayer3D
var _wisp_t: float = 0.0
var _hint_done: bool = false


func setup(p_director: Node, p_player: Node3D, p_grid: HorrorLightGrid, p_arena: Node3D, p_hp: float, p_matron: bool) -> void:
	director = p_director
	player = p_player
	grid = p_grid
	arena = p_arena
	max_hp = p_hp
	hp = p_hp
	matron = p_matron


func _ready() -> void:
	add_to_group("shootable_horror")
	add_to_group("horror_warden")
	collision_layer = 0
	collision_mask = 1
	floor_snap_length = 0.4

	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.42
	cap.height = 2.3
	cs.shape = cap
	cs.position = Vector3(0, 1.15, 0)
	add_child(cs)

	_load_model()
	_build_hurtboxes()
	_build_audio()
	_enter(State.SPAWN)


func _exit_tree() -> void:
	HitboxRig.release_and_free(_hurtboxes)


# ---------------------------------------------------------------------------
func _load_model() -> void:
	if not ResourceLoader.exists(MODEL):
		return
	var scene := (load(MODEL) as PackedScene).instantiate() as Node3D
	scene.name = "Model"
	scene.scale = Vector3.ONE * (1.18 if matron else 1.0)
	add_child(scene)
	_model = scene
	_anim = scene.find_child("AnimationPlayer", true, false) as AnimationPlayer
	_skeleton = scene.find_child("Skeleton3D", true, false) as Skeleton3D
	if _anim:
		for n in ["idle", "stalk", "advance", "drag"]:
			if _anim.has_animation(n):
				_anim.get_animation(n).loop_mode = Animation.LOOP_LINEAR
	if _skeleton:
		# Godot's glTF import names the bones as authored in Blender.
		pass


func _play(clip: String, blend: float = 0.25, speed: float = 1.0) -> void:
	if _anim == null or not _anim.has_animation(clip):
		return
	if _anim.current_animation == clip and _anim.is_playing():
		_anim.play(clip, blend, speed)
		return
	_anim.play(clip, blend, speed)


func _build_hurtboxes() -> void:
	var defs := [
		["head", Vector3(0, 2.05, 0), 0.24, 0.5, 2.2],
		["torso", Vector3(0, 1.55, 0), 0.34, 1.0, 1.0],
		["legs", Vector3(0, 0.7, 0), 0.30, 1.4, 0.7],
	]
	for d in defs:
		var area := Area3D.new()
		area.collision_layer = HitboxRig.HITBOX_LAYER
		area.collision_mask = 0
		area.monitoring = false
		area.monitorable = true
		var cs := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = float(d[2])
		cap.height = float(d[3])
		cs.shape = cap
		cs.position = d[1]
		area.add_child(cs)
		add_child(area)
		HitboxRig.register_hurtbox(area, self, String(d[0]), float(d[4]))
		_hurtboxes.append(area)


func _build_audio() -> void:
	_static = _loop3d("static_loop", -14.0, 4.0)
	_scrape = _loop3d("metal_scrape", -60.0, 6.0)


func _loop3d(clip: String, vol: float, unit: float) -> AudioStreamPlayer3D:
	var p := AudioStreamPlayer3D.new()
	var st := GameState.get_sfx_stream(clip)
	if st is AudioStreamWAV:
		var w := st as AudioStreamWAV
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = int(w.get_length() * float(w.mix_rate))
	p.stream = st
	p.bus = &"SFX"
	p.unit_size = unit
	p.max_distance = 46.0
	p.volume_db = vol
	p.position = Vector3(0, 2.0, 0)
	add_child(p)
	if st:
		p.play()
	return p


# ---------------------------------------------------------------------------
# Brain
# ---------------------------------------------------------------------------
func _enter(s: int) -> void:
	state = s
	_state_t = 0.0
	match s:
		State.SPAWN:
			_play("spawn", 0.0)
			GameState.play_sfx("metal_scrape", -4.0, 0.6)
		State.STALK:
			_play("stalk", 0.4, 0.9)
		State.CLOSE:
			_play("advance", 0.3, 1.0)
		State.WINDUP:
			_play("windup", 0.15)
			GameState.play_sfx("metal_scrape", -1.0, 1.25)
			if _scrape:
				_scrape.volume_db = -6.0
			_path = PackedVector3Array()
			if director and director.has_method("on_warden_windup"):
				director.on_warden_windup(self)
		State.LUNGE:
			_play("lunge", 0.05)
			GameState.play_sfx("stalker_shriek", -3.0, randf_range(0.95, 1.05))
			_lunge_dir = _flat(player.global_position - global_position).normalized()
		State.DRAG:
			_play("drag", 0.2)
			_begin_drag()
		State.STUN:
			_play("stun", 0.1)
			GameState.play_sfx("stalker_shriek", -6.0, 1.35)
		State.RETREAT:
			_play("advance", 0.3, 1.25)
			_pick_retreat_point()
		State.DYING:
			_play("death", 0.1)
			GameState.play_sfx("stalker_shriek", -2.0, 0.7)


func _process(delta: float) -> void:
	if is_dead and state != State.DYING:
		return
	if not is_instance_valid(player):
		queue_free()
		return
	_state_t += delta
	_life_t += delta
	dist = _flat(player.global_position - global_position).length()
	# Give up: never let a hunt hang forever because the player is standing in
	# the light (the intended counterplay) - that would freeze the director.
	if _life_t > MAX_LIFE and (state == State.STALK or state == State.CLOSE or state == State.SPAWN):
		_enter(State.RETREAT)

	_think_t -= delta
	if _think_t <= 0.0:
		_think_t = 0.12
		_update_observation()
		_update_burn(delta * 0.12)

	# Lantern ember + static bed follow how close and how watched it is
	if _static:
		_static.volume_db = lerpf(-6.0, -30.0, clampf(dist / 34.0, 0.0, 1.0)) + (5.0 if observed else 0.0)

	match state:
		State.SPAWN:
			_face(player.global_position, delta * 4.0)
			if _state_t >= SPAWN_TIME:
				_enter(State.STALK)
		State.STALK:
			_tick_stalk(delta)
		State.CLOSE:
			_tick_close(delta)
		State.WINDUP:
			_face(player.global_position, delta * 6.0)
			velocity = Vector3.ZERO
			if _scrape:
				_scrape.volume_db = lerpf(-6.0, 2.0, clampf(_state_t / WINDUP_TIME, 0.0, 1.0))
			# Counterplay: get out of reach, or get into the light
			if dist > 4.6 or (_in_light() and not matron):
				if _scrape:
					_scrape.volume_db = -60.0
				_enter(State.STALK)
			elif _state_t >= WINDUP_TIME:
				_enter(State.LUNGE)
		State.LUNGE:
			_tick_lunge(delta)
		State.DRAG:
			_tick_drag(delta)
		State.STUN:
			velocity = Vector3.ZERO
			if _state_t >= STUN_TIME:
				_enter(State.RETREAT)
		State.RETREAT:
			_follow_path(delta, RETREAT_SPEED)
			if _state_t >= 6.0 or _path.is_empty():
				banish(false)
		State.DYING:
			velocity = Vector3.ZERO
			if _state_t >= DEATH_TIME:
				banish(true)

	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	else:
		velocity.y = -0.5
	if state != State.WINDUP and state != State.STUN and state != State.DYING and state != State.DRAG:
		move_and_slide()


func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)


func _in_light() -> bool:
	return grid != null and grid.light_at(global_position + Vector3(0, 1.0, 0)) > 0.3


func _face(target: Vector3, rate: float) -> void:
	var to := _flat(target - global_position)
	if to.length_squared() < 0.01:
		return
	var want := atan2(-to.x, -to.z)
	rotation.y = lerp_angle(rotation.y, want, clampf(rate, 0.0, 1.0))


# ---------------------------------------------------------------------------
# Observation / flashlight
# ---------------------------------------------------------------------------
func _update_observation() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		observed = false
		return
	var head := global_position + Vector3(0, 2.05, 0)
	var to := head - cam.global_position
	var d := to.length()
	if d > 55.0:
		observed = false
		return
	var dot := (-cam.global_basis.z).dot(to / maxf(d, 0.01))
	if dot < 0.55:
		observed = false
		return
	var q := PhysicsRayQueryParameters3D.create(cam.global_position, head, 1)
	observed = get_world_3d().direct_space_state.intersect_ray(q).is_empty()


func _update_burn(dt: float) -> void:
	if not observed or state == State.STUN or state == State.DYING or state == State.SPAWN:
		_burn_t = maxf(0.0, _burn_t - dt * 0.6)
		return
	var p := player as Node
	var lit: bool = p.has_method("flashlight_lit") and p.flashlight_lit()
	if not lit or dist > 24.0:
		_burn_t = maxf(0.0, _burn_t - dt * 0.6)
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var to := (global_position + Vector3(0, 2.05, 0)) - cam.global_position
	if (-cam.global_basis.z).dot(to.normalized()) < 0.93:
		_burn_t = maxf(0.0, _burn_t - dt * 0.6)
		return
	_burn_t += dt
	if _burn_t >= BURN_TIME * (0.7 if matron else 1.0):
		_burn_t = 0.0
		if state == State.DRAG:
			_end_drag(true)
		_enter(State.STUN)


# ---------------------------------------------------------------------------
# Navigation
# ---------------------------------------------------------------------------
func _nav_map() -> RID:
	return get_world_3d().navigation_map


func _set_destination(p: Vector3) -> void:
	var from := global_position
	var to := NavigationServer3D.map_get_closest_point(_nav_map(), p)
	if to == Vector3.ZERO and p != Vector3.ZERO:
		return
	_path = NavigationServer3D.map_get_path(_nav_map(), from, to, true)
	_path_i = 1 if _path.size() > 1 else 0


func _follow_path(delta: float, speed: float) -> void:
	if _path.is_empty() or _path_i >= _path.size():
		velocity = Vector3.ZERO
		return
	var tgt := _path[_path_i]
	var to := _flat(tgt - global_position)
	if to.length() < 0.4:
		_path_i += 1
		if _path_i >= _path.size():
			_path = PackedVector3Array()
			velocity = Vector3.ZERO
			return
		tgt = _path[_path_i]
		to = _flat(tgt - global_position)
	var dir := to.normalized()
	velocity = Vector3(dir.x * speed, velocity.y, dir.z * speed)
	_face(global_position + dir, delta * 7.0)


func _hidden_spot(min_r: float, max_r: float, tries: int = 10) -> Vector3:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return Vector3.INF
	var map := _nav_map()
	var base := player.global_position
	for i in range(tries):
		var ang := randf() * TAU
		var r := randf_range(min_r, max_r)
		var cand := NavigationServer3D.map_get_closest_point(map, base + Vector3(cos(ang) * r, 0.0, sin(ang) * r))
		if cand == Vector3.ZERO:
			continue
		if absf(cand.y - base.y) > 2.0:
			continue
		if not matron and grid != null and grid.light_at(cand + Vector3(0, 1.0, 0)) > 0.2:
			continue
		var q := PhysicsRayQueryParameters3D.create(cam.global_position, cand + Vector3(0, 1.7, 0), 1)
		if get_world_3d().direct_space_state.intersect_ray(q).is_empty():
			continue # the player could see it standing there
		return cand
	return Vector3.INF


func _pick_retreat_point() -> void:
	var cam := get_viewport().get_camera_3d()
	var base := global_position
	var away := Vector3.ZERO
	if cam:
		away = _flat(base - cam.global_position).normalized()
	for i in range(8):
		var dir := away.rotated(Vector3.UP, randf_range(-1.2, 1.2))
		var cand := NavigationServer3D.map_get_closest_point(_nav_map(), base + dir * randf_range(16.0, 26.0))
		if cand != Vector3.ZERO and absf(cand.y - base.y) < 2.0:
			_set_destination(cand)
			return
	_set_destination(base + away * 12.0)


# ---------------------------------------------------------------------------
# States
# ---------------------------------------------------------------------------
func _tick_stalk(delta: float) -> void:
	if observed:
		_stare_t += delta
		_unseen_t = 0.0
	else:
		_unseen_t += delta
		_stare_t = maxf(0.0, _stare_t - delta * 2.0)

	_follow_path(delta, STALK_SPEED * (1.0 + 0.5 * aggression))

	# Close in while unobserved: the longer you look away, the nearer it gets.
	var want_close := (not _in_light() or matron) and (aggression > 0.35 or _unseen_t > 5.0)
	if want_close and dist < 26.0:
		_enter(State.CLOSE)
		return

	if _state_t > _repath_time() or _path.is_empty():
		_state_t = 0.0
		var near_r := lerpf(15.0, 8.0, clampf(aggression + _unseen_t * 0.05, 0.0, 1.0))
		var spot := _hidden_spot(near_r, near_r + 8.0)
		if spot != Vector3.INF:
			_set_destination(spot)
		else:
			# Nothing hidden: hover at the edge of sight instead of freezing
			var ang := randf() * TAU
			_set_destination(player.global_position + Vector3(cos(ang), 0, sin(ang)) * randf_range(13.0, 19.0))


func _repath_time() -> float:
	return lerpf(7.0, 3.2, aggression)


func _tick_close(delta: float) -> void:
	# Re-path to the player twice a second so it never cuts through a wall.
	if _think_t <= 0.0 or _path.is_empty():
		_set_destination(player.global_position)
	_follow_path(delta, CLOSE_SPEED * (1.0 + 0.45 * aggression))
	if _in_light() and not matron and dist > 2.5:
		# It cannot take you inside light: circle the edge of the pool instead
		var away := _flat(global_position - player.global_position).normalized()
		_set_destination(global_position + away.rotated(Vector3.UP, 1.2) * 5.0)
		if _state_t > 4.0:
			_enter(State.STALK)
		return
	if dist <= REACH:
		_enter(State.WINDUP)
	elif dist > 30.0:
		_enter(State.STALK)


func _tick_lunge(delta: float) -> void:
	velocity = Vector3(_lunge_dir.x * LUNGE_SPEED, velocity.y, _lunge_dir.z * LUNGE_SPEED)
	_face(global_position + _lunge_dir, delta * 12.0)
	if dist <= LUNGE_REACH:
		_enter(State.DRAG)
	elif _state_t >= LUNGE_TIME:
		# missed: it over-commits and has to walk back in
		_enter(State.STALK)


func _begin_drag() -> void:
	_drag_from = player.global_position
	_drag_break = 0.0
	_drag_dmg_t = 0.0
	# Haul toward the darkest reachable room, never toward a lit lamp
	_drag_to = _darkest_point()
	grabbed.emit()
	if director and director.has_method("on_warden_grab"):
		director.on_warden_grab(self)
	var p := player as Node
	if p.has_method("jam_flashlight"):
		p.jam_flashlight(3.5)
	if p.has_method("add_camera_shake"):
		p.add_camera_shake(0.8)
	GameState.play_sfx("jumpscare_sting", -2.0, randf_range(0.95, 1.05))


func _darkest_point() -> Vector3:
	var map := _nav_map()
	var best := player.global_position
	var best_l := 2.0
	if arena == null:
		return best
	var centers: Dictionary = arena.get("zone_centers") if arena.get("zone_centers") != null else {}
	for z in centers:
		var c: Vector3 = centers[z]
		var snapped := NavigationServer3D.map_get_closest_point(map, c)
		if snapped == Vector3.ZERO:
			continue
		var l := grid.light_at(snapped + Vector3(0, 1.0, 0)) if grid else 0.0
		var d := snapped.distance_to(player.global_position)
		if d < 5.0 or d > 40.0:
			continue
		if l < best_l:
			best_l = l
			best = snapped
	return best


func _tick_drag(delta: float) -> void:
	_state_t = maxf(_state_t, 0.0)
	var to := _flat(_drag_to - player.global_position)
	if to.length() > 0.6:
		var step := to.normalized() * 3.4 * delta
		# never shove the player through geometry
		var q := PhysicsRayQueryParameters3D.create(player.global_position + Vector3(0, 1.0, 0),
			player.global_position + Vector3(0, 1.0, 0) + step * 2.0, 1)
		if get_world_3d().direct_space_state.intersect_ray(q).is_empty():
			player.global_position += step
		else:
			_drag_to = player.global_position
	velocity = Vector3.ZERO
	_face(player.global_position, delta * 8.0)
	_drag_dmg_t -= delta
	if _drag_dmg_t <= 0.0:
		_drag_dmg_t = 0.35
		var p := player as Node
		if p.has_method("take_damage") and not (p.get("is_downed") == true):
			var mx: float = float(p.get("max_hp")) if p.get("max_hp") != null else 100.0
			p.take_damage(mx * (0.045 if matron else 0.032), global_position)
	if _state_t >= DRAG_TIME:
		_end_drag(false)


func _end_drag(broke_free: bool) -> void:
	released.emit(broke_free)
	if director and director.has_method("on_warden_release"):
		director.on_warden_release(self, broke_free)
	if broke_free:
		_enter(State.RETREAT)
	else:
		_enter(State.RETREAT)


# ---------------------------------------------------------------------------
# Damage
# ---------------------------------------------------------------------------
func take_bullet_hit(dmg: float, hit_pos: Vector3, shooter: Node3D) -> Dictionary:
	if is_dead or state == State.SPAWN:
		return {"hit": false, "killed": false}
	var d := maxf(1.0, dmg)
	hp -= d
	if state == State.DRAG:
		_drag_break += d
		if _drag_break >= BREAK_DAMAGE:
			_end_drag(true)
			return {"hit": true, "killed": false}
	if hp <= 0.0:
		is_dead = true
		HitboxRig.release_and_free(_hurtboxes)
		_hurtboxes.clear()
		if state == State.DRAG:
			_end_drag(true)
		_enter(State.DYING)
		if is_instance_valid(shooter) and shooter.is_in_group("player"):
			GameState.add_points(600)
		return {"hit": true, "killed": true}
	# Being shot makes it flinch and back off rather than tank
	if state == State.CLOSE and d > 25.0 and randf() < 0.35:
		_enter(State.STALK)
	return {"hit": true, "killed": false}


func banish(killed: bool) -> void:
	if is_dead and state != State.DYING and not killed:
		pass
	if state == State.DRAG:
		_end_drag(true)
	banished.emit(killed)
	if director and director.has_method("on_warden_gone"):
		director.on_warden_gone(self, killed)
	queue_free()


## Called by the director when a lamp bank comes back on around it.
func on_light_restored() -> void:
	if matron:
		return
	if state == State.CLOSE or state == State.WINDUP:
		if _scrape:
			_scrape.volume_db = -60.0
		_enter(State.STALK)

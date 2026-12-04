class_name GloomWisp
extends Node3D
## A GLOOM WISP -- the horror mode's swarm unit (replaces carrion crows,
## spore sacs and the 6-second corpse mutations).
##
## Wisps eat light. Each one drifts along the navigation mesh to a lit lamp
## bank, clings to a fixture and drains it: the room visibly sags, and if
## nobody shoots the wisp off in FEED_TIME the whole bank dies. Wisps are also
## drawn to noise, so a loud gunfight pulls them onto you faster than a quiet
## knife does.
##
## Counterplay: shoot it (30 hp), knife it, or go quiet. Killing a feeding
## wisp gives the bank its light back immediately.

signal died(wisp: GloomWisp, by_player: bool)
signal bank_killed(zone_id: String)

enum State { DRIFT, FEED, SEEK, SNUFF }

const SPEED := 3.4
const SEEK_SPEED := 5.2
const FEED_TIME := 7.0
const DRAIN_PER_SEC := 0.16
const HP := 30.0
const HOVER := 1.45
const SHADER := "res://assets/shaders/gloom_wisp.gdshader"

var swarm: Node
var player: Node3D
var grid: HorrorLightGrid
var director: Node
var state: int = State.DRIFT
var hp: float = HP
var is_dead: bool = false
var target_zone: String = ""
var _target_light: OmniLight3D
var _path: PackedVector3Array = PackedVector3Array()
var _path_i: int = 0
var _state_t: float = 0.0
var _repath_t: float = 0.0
var _bob: float = 0.0
var _hurtboxes: Array = []
var _mesh: MeshInstance3D
var _mat: ShaderMaterial
var _glow: OmniLight3D
var _seed: float = 0.0
var _alert_t: float = 0.0
var _alert_pos: Vector3 = Vector3.ZERO


func setup(p_swarm: Node, p_player: Node3D, p_grid: HorrorLightGrid, p_director: Node, p_zone: String) -> void:
	swarm = p_swarm
	player = p_player
	grid = p_grid
	director = p_director
	target_zone = p_zone


func _ready() -> void:
	add_to_group("shootable_horror")
	add_to_group("gloom_wisps")
	_seed = randf()
	_bob = randf() * TAU
	_build_visual()
	_build_hurtbox()
	_pick_target_light()
	_enter(State.DRIFT)


func _exit_tree() -> void:
	HitboxRig.release_and_free(_hurtboxes)


func _build_visual() -> void:
	_mesh = MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.26
	sm.height = 0.78
	sm.radial_segments = 16
	sm.rings = 8
	_mesh.mesh = sm
	_mat = ShaderMaterial.new()
	if ResourceLoader.exists(SHADER):
		_mat.shader = load(SHADER)
	_mat.set_shader_parameter("seed", _seed)
	_mat.set_shader_parameter("feed", 0.0)
	_mesh.material_override = _mat
	_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_mesh)

	_glow = OmniLight3D.new()
	_glow.light_color = Color(0.55, 0.38, 1.0)
	_glow.light_energy = 0.32
	_glow.omni_range = 2.4
	_glow.omni_attenuation = 1.6
	_glow.shadow_enabled = false
	_glow.light_volumetric_fog_energy = 0.9
	add_child(_glow)


func _build_hurtbox() -> void:
	var area := Area3D.new()
	area.collision_layer = HitboxRig.HITBOX_LAYER
	area.collision_mask = 0
	area.monitoring = false
	area.monitorable = true
	var cs := CollisionShape3D.new()
	var sp := SphereShape3D.new()
	sp.radius = 0.5
	cs.shape = sp
	area.add_child(cs)
	add_child(area)
	HitboxRig.register_hurtbox(area, self, "torso", 1.0)
	_hurtboxes.append(area)


func _enter(s: int) -> void:
	state = s
	_state_t = 0.0
	match s:
		State.FEED:
			pass
		State.SEEK:
			_repath_t = 0.0


func _pick_target_light() -> void:
	_target_light = null
	if grid == null or target_zone == "" or not grid.banks.has(target_zone):
		return
	var b: Dictionary = grid.banks[target_zone]
	if int(b["state"]) != HorrorLightGrid.State.LIT:
		return
	var ls: Array = b["lights"]
	var best: OmniLight3D = null
	var bd := INF
	for l in ls:
		var ol := l as OmniLight3D
		if ol == null or not is_instance_valid(ol):
			continue
		var d := ol.global_position.distance_squared_to(global_position)
		if d < bd:
			bd = d
			best = ol
	_target_light = best


func _process(delta: float) -> void:
	if is_dead:
		return
	_state_t += delta
	_bob += delta * 2.4
	if is_instance_valid(_mesh):
		_mesh.position.y = sin(_bob) * 0.09
		_mesh.rotation.y += delta * 0.8
	if _alert_t > 0.0:
		_alert_t -= delta

	match state:
		State.DRIFT:
			_tick_drift(delta)
		State.FEED:
			_tick_feed(delta)
		State.SEEK:
			_tick_seek(delta)
		State.SNUFF:
			pass


# ---------------------------------------------------------------------------
func _nav_path(to: Vector3) -> void:
	var map := get_world_3d().navigation_map
	var snapped := NavigationServer3D.map_get_closest_point(map, to)
	_path = NavigationServer3D.map_get_path(map, global_position, snapped, true)
	_path_i = 1 if _path.size() > 1 else 0


func _advance(delta: float, speed: float) -> bool:
	if _path.is_empty() or _path_i >= _path.size():
		return true
	var tgt := _path[_path_i]
	var to := tgt - global_position
	to.y = 0.0
	if to.length() < 0.3:
		_path_i += 1
		return _path_i >= _path.size()
	global_position += to.normalized() * speed * delta
	return false


func _tick_drift(delta: float) -> void:
	if _alert_t > 0.0:
		_repath_t -= delta
		if _repath_t <= 0.0:
			_repath_t = 0.7
			_nav_path(_alert_pos)
		_advance(delta, SEEK_SPEED)
		return
	if not is_instance_valid(_target_light) or target_zone == "" or grid.is_dark(target_zone):
		_pick_target_light()
		if _target_light == null:
			_enter(State.SEEK)
			return
		_nav_path(_target_light.global_position)
	_repath_t -= delta
	if _repath_t <= 0.0:
		_repath_t = 1.1
		_nav_path(_target_light.global_position)
	var arrived := _advance(delta, SPEED)
	var flat := Vector3(_target_light.global_position.x, global_position.y, _target_light.global_position.z)
	if arrived or global_position.distance_to(flat) < 0.6:
		_enter(State.FEED)


func _tick_feed(delta: float) -> void:
	if grid == null or target_zone == "" or not grid.is_lit(target_zone):
		_set_feed(0.0)
		_pick_target_light()
		_enter(State.DRIFT if _target_light != null else State.SEEK)
		return
	if is_instance_valid(_target_light):
		var want := _target_light.global_position + Vector3(0, -0.55, 0)
		global_position = global_position.lerp(want, clampf(delta * 3.0, 0.0, 1.0))
	_set_feed(clampf(_state_t / FEED_TIME, 0.0, 1.0))
	grid.drain_bank(target_zone, DRAIN_PER_SEC * delta, 1.2)
	if _state_t >= FEED_TIME:
		grid.kill_bank(target_zone)
		bank_killed.emit(target_zone)
		_set_feed(0.0)
		_pick_target_light()
		_enter(State.DRIFT if _target_light != null else State.SEEK)


func _tick_seek(delta: float) -> void:
	if not is_instance_valid(player):
		return
	_repath_t -= delta
	if _repath_t <= 0.0:
		_repath_t = 0.6
		_nav_path(player.global_position)
	_advance(delta, SEEK_SPEED)
	var d := Vector2(player.global_position.x - global_position.x, player.global_position.z - global_position.z).length()
	if d < 1.15:
		_snuff()
		return
	# a lit bank nearby is more interesting than the player
	if grid != null:
		var near := grid.nearest_bank(global_position)
		if near != "" and grid.is_lit(near):
			target_zone = near
			_pick_target_light()
			if _target_light != null:
				_enter(State.DRIFT)


func _snuff() -> void:
	_enter(State.SNUFF)
	var p := player as Node
	if p != null and p.get("flash_battery") != null:
		p.set("flash_battery", maxf(0.0, float(p.get("flash_battery")) - 0.22))
	if p != null and p.get("flashlight_on") == true:
		p.set("flashlight_on", false)
		GameState.play_sfx("flashlight_click", -4.0, 0.8)
	if director and director.has_method("add_dread"):
		director.add_dread(0.22)
	if director and director.has_method("on_wisp_snuff"):
		director.on_wisp_snuff()
	if p.has_method("add_camera_shake"):
		p.add_camera_shake(0.25)
	GameState.play_sfx("glitch_burst", -9.0, randf_range(1.1, 1.4))
	_die(false)


func _set_feed(v: float) -> void:
	if _mat:
		_mat.set_shader_parameter("feed", v)
	if _glow:
		_glow.light_energy = lerpf(0.32, 0.75, v)


## Noise pulls a wisp: gunfire drags them off the lamps and onto the player.
func alert(pos: Vector3, radius: float) -> void:
	if is_dead or state == State.FEED:
		return
	if global_position.distance_to(pos) > radius:
		return
	_alert_pos = pos
	_alert_t = 2.6


# ---------------------------------------------------------------------------
func take_bullet_hit(dmg: float, _hit_pos: Vector3, shooter: Node3D) -> Dictionary:
	if is_dead:
		return {"hit": false, "killed": false}
	hp -= maxf(1.0, dmg)
	if hp <= 0.0:
		if is_instance_valid(shooter) and shooter.is_in_group("player"):
			GameState.add_points(25)
		_die(true)
		return {"hit": true, "killed": true}
	return {"hit": true, "killed": false}


func _die(by_player: bool) -> void:
	if is_dead:
		return
	is_dead = true
	if by_player and grid != null and target_zone != "":
		# a killed feeder gives the room its light back at once
		var b: Dictionary = grid.banks.get(target_zone, {})
		if not b.is_empty():
			b["dim"] = 0.0
			b["dim_t"] = 0.0
	died.emit(self, by_player)
	queue_free()

extends Node3D
# THE HOLLOW: a tall, thin, black figure that only you can see.
#   - it never walks: while you look away it is simply closer each time
#   - while you watch it, it stands still... unless you stare too long
#   - bullets pass through it; hold your flashlight on it and it burns away
#   - if it reaches you it is in your face, your light dies and it hurts
# Purely local (each player has their own), so nothing needs syncing.
# Also used without a brain as a hallucination (phantom = true).

const SKIN := preload("res://assets/shaders/stalker.gdshader")

var director: Node
var player: Node3D
var h: float = 1.0
var phantom: bool = false

var observed: bool = false
var dist: float = 99.0
var gone: bool = false

var _mat: ShaderMaterial
var _head: Node3D
var _eyes: Array[MeshInstance3D] = []
var _static: AudioStreamPlayer3D
var _step_t: float = 2.0
var _stare_t: float = 0.0
var _burn_t: float = 0.0
var _life: float = 0.0
var _check_t: float = 0.0
var _attack_t: float = -1.0
var _fade: float = 0.0


func setup(p_director: Node, p_player: Node3D, p_h: float, p_phantom: bool = false) -> void:
	director = p_director
	player = p_player
	h = p_h
	phantom = p_phantom
	_build_body()
	if not phantom:
		_static = AudioStreamPlayer3D.new()
		var st := GameState.get_sfx_stream("static_loop")
		if st is AudioStreamWAV:
			var w := st as AudioStreamWAV
			w.loop_mode = AudioStreamWAV.LOOP_FORWARD
			w.loop_begin = 0
			w.loop_end = int(w.get_length() * float(w.mix_rate))
		_static.stream = st
		_static.bus = &"SFX"
		_static.unit_size = 3.0
		_static.max_distance = 40.0
		_static.volume_db = -10.0
		_static.position = Vector3(0, 2.3, 0)
		add_child(_static)
		if st:
			_static.play()


# ---------------------------------------------------------------------------
# Body: long limbs, narrow chest, a small head tilted too far
# ---------------------------------------------------------------------------
func _build_body() -> void:
	_mat = ShaderMaterial.new()
	_mat.shader = SKIN
	_mat.set_shader_parameter("jitter", 0.012 + 0.02 * h)
	var root := Node3D.new()
	root.rotation.x = deg_to_rad(-8.0) # hunched toward you
	add_child(root)
	_limb(root, Vector3(0, 1.85, 0), 0.17, 0.95, Vector3.ZERO) # chest
	_limb(root, Vector3(0, 1.25, 0), 0.12, 0.55, Vector3.ZERO) # waist
	_limb(root, Vector3(-0.11, 0.62, 0), 0.06, 1.3, Vector3(0, 0, 0.03)) # legs
	_limb(root, Vector3(0.11, 0.62, 0), 0.06, 1.3, Vector3(0, 0, -0.03))
	_limb(root, Vector3(-0.31, 1.45, 0.04), 0.045, 1.55, Vector3(0.08, 0, -0.12)) # arms to the knees
	_limb(root, Vector3(0.31, 1.45, 0.04), 0.045, 1.55, Vector3(0.05, 0, 0.1))
	for sx in [-1.0, 1.0]: # long fingers
		for k in range(3):
			_limb(root, Vector3(sx * (0.36 + 0.015 * k), 0.62, 0.04 + 0.03 * (k - 1)), 0.012, 0.32, Vector3(0, 0, sx * 0.08))
	_limb(root, Vector3(0, 2.3, 0.02), 0.035, 0.22, Vector3(0.3, 0, 0)) # neck
	_head = Node3D.new()
	_head.position = Vector3(0, 2.48, 0.06)
	_head.rotation.z = deg_to_rad(28.0) # broken tilt
	root.add_child(_head)
	var skull := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.12
	sm.height = 0.34
	skull.mesh = sm
	skull.material_override = _mat
	skull.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_head.add_child(skull)
	var eye_mat := StandardMaterial3D.new()
	eye_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	eye_mat.albedo_color = Color(0.95, 0.95, 0.85)
	eye_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	for sx in [-0.045, 0.045]:
		var e := MeshInstance3D.new()
		var em := SphereMesh.new()
		em.radius = 0.014
		em.height = 0.028
		e.mesh = em
		e.material_override = eye_mat
		e.position = Vector3(sx, 0.02, -0.105)
		_head.add_child(e)
		_eyes.append(e)


func _limb(parent: Node3D, pos: Vector3, r: float, length: float, rot: Vector3) -> void:
	var m := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = r
	cm.height = maxf(length, r * 2.0 + 0.01)
	cm.radial_segments = 8
	cm.rings = 4
	m.mesh = cm
	m.material_override = _mat
	m.position = pos
	m.rotation = rot
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(m)


func _set_fade(f: float) -> void:
	_fade = f
	_mat.set_shader_parameter("fade", f)
	for e in _eyes:
		(e.material_override as StandardMaterial3D).albedo_color.a = f


# ---------------------------------------------------------------------------
# Brain
# ---------------------------------------------------------------------------
func _process(delta: float) -> void:
	if gone:
		return
	_life += delta
	var cam := get_viewport().get_camera_3d()
	if cam == null or not is_instance_valid(player):
		vanish(false)
		return
	_set_fade(minf(1.0, _fade + delta * (1.0 if phantom else 3.0)))
	var head_pos := global_position + Vector3(0, 2.45, 0)
	dist = Vector2(global_position.x - cam.global_position.x, global_position.z - cam.global_position.z).length()

	_check_t -= delta
	if _check_t <= 0.0:
		_check_t = 0.1
		observed = _can_see(cam, head_pos, 0.62)

	# The head slowly follows you; sometimes it snaps
	_face(cam.global_position)
	if randf() < delta * 0.6:
		_head.rotation.z = deg_to_rad(randf_range(-40.0, 40.0))

	if _attack_t >= 0.0:
		_run_attack(delta, cam)
		return
	if phantom:
		# A hallucination at the edge of your eye: look straight at it and it's gone
		if _can_see(cam, head_pos, 0.93) or _life > 2.8:
			vanish(false)
		return

	if _static:
		_static.volume_db = lerpf(-4.0, -24.0, clampf(dist / 30.0, 0.0, 1.0)) + (4.0 if observed else 0.0)

	if observed:
		_stare_t += delta
		var lp := player as Node
		var lit: bool = lp.has_method("flashlight_lit") and lp.flashlight_lit() and dist < 26.0 and _can_see(cam, head_pos, 0.94)
		if lit:
			_burn_t += delta
			_mat.set_shader_parameter("jitter", 0.03 + _burn_t * 0.08)
			if _burn_t > lerpf(1.4, 2.4, h):
				_burn_away()
				return
		else:
			_burn_t = maxf(0.0, _burn_t - delta * 0.5)
		# Stare at it too long and it breaks the rule
		if _stare_t > lerpf(5.0, 2.8, h) and dist > 4.0:
			_stare_t = 0.0
			_blink_toward(cam, 0.5)
	else:
		_stare_t = maxf(0.0, _stare_t - delta * 2.0)
		_step_t -= delta
		if _step_t <= 0.0:
			_step_t = randf_range(0.25, 0.8) * lerpf(1.1, 0.55, h)
			_blink_toward(cam, randf_range(0.12, 0.22))

	if dist < 1.9:
		_start_attack()
	elif _life > 120.0:
		vanish(true)


func _face(target: Vector3) -> void:
	var to := target - global_position
	to.y = 0.0
	if to.length_squared() > 0.01:
		rotation.y = atan2(to.x, to.z) + PI # -Z faces the target


# Teleport a fraction of the way toward you, staying on the ground
func _blink_toward(cam: Camera3D, frac: float) -> void:
	var tgt := cam.global_position
	var to := Vector3(tgt.x - global_position.x, 0, tgt.z - global_position.z)
	var step := maxf(1.2, to.length() * frac)
	var dest := global_position + to.normalized() * minf(step, to.length() - 1.0)
	dest.x += randf_range(-0.6, 0.6)
	dest.z += randf_range(-0.6, 0.6)
	var g := ground_at(get_world_3d(), dest, tgt.y)
	if g != Vector3.INF:
		global_position = g
	else:
		global_position = Vector3(dest.x, global_position.y, dest.z)


static func ground_at(world: World3D, p: Vector3, ref_y: float) -> Vector3:
	var q := PhysicsRayQueryParameters3D.create(Vector3(p.x, ref_y + 2.5, p.z), Vector3(p.x, ref_y - 6.0, p.z), 1)
	var hit := world.direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return Vector3.INF
	return hit.position


func _can_see(cam: Camera3D, pos: Vector3, min_dot: float) -> bool:
	var to := pos - cam.global_position
	var d := to.length()
	if d > 60.0 or (-cam.global_basis.z).dot(to / maxf(d, 0.01)) < min_dot:
		return false
	var q := PhysicsRayQueryParameters3D.create(cam.global_position, pos, 1)
	return get_world_3d().direct_space_state.intersect_ray(q).is_empty()


func _burn_away() -> void:
	gone = true
	GameState.play_sfx("stalker_shriek", -2.0, randf_range(0.9, 1.05))
	if director:
		director.glitch_pulse(0.7)
		director.on_stalker_gone(true)
	var t := create_tween()
	t.tween_method(_set_fade, 1.0, 0.0, 0.45)
	t.tween_callback(queue_free)


func vanish(_timeout: bool) -> void:
	if gone:
		return
	gone = true
	if director and not phantom:
		director.on_stalker_gone(false)
	if phantom:
		var t := create_tween()
		t.tween_method(_set_fade, _fade, 0.0, 0.12)
		t.tween_callback(queue_free)
	else:
		queue_free()


# In your face: snap in front of the camera, scream, hurt, gone
func _start_attack() -> void:
	_attack_t = 0.0
	if _static:
		_static.stop()
	GameState.play_sfx("jumpscare_sting", 2.0, randf_range(0.95, 1.05))
	GameState.play_sfx("stalker_shriek", 0.0, 1.25)
	if director:
		director.jumpscare(1.0)
	var p := player as Node
	if p.has_method("jam_flashlight"):
		p.jam_flashlight(7.0)
	if p.has_method("take_damage") and not (p.get("is_downed") == true):
		var mx: float = float(p.get("max_hp")) if p.get("max_hp") != null else 100.0
		p.take_damage(mx * lerpf(0.2, 0.55, h), global_position)
	if p.has_method("add_camera_shake"):
		p.add_camera_shake(1.0)


func _run_attack(delta: float, cam: Camera3D) -> void:
	_attack_t += delta
	var fwd := -cam.global_basis.z
	# Head right in front of your eyes, whichever way you look
	global_position = cam.global_position + fwd * 0.55 - Vector3(0, 2.45, 0)
	_face(cam.global_position)
	_head.rotation.z = deg_to_rad(randf_range(-50.0, 50.0))
	_mat.set_shader_parameter("jitter", 0.08)
	_mat.set_shader_parameter("rim_color", Color(1.8, 1.7, 1.6)) # the face, lit for one look
	if _attack_t > 0.75:
		vanish(false)

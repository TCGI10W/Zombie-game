class_name BodycamCameraRig
extends Node
## Bodycam camera rig: collarbone-mounted camera with coupled turn inertia,
## dual-layer handheld tremor, wall-aware Q/E lean and footstep impulses.
##
## Pivot chain (built or adopted by setup()):
##   CharacterBody3D (mouse yaw)
##     CollarbonePivot  (mouse pitch, height 1.56 stand / 0.88 crouch)
##       LeanPivot            lean X offset + roll
##         AngularInertiaPivot   turn-inertia lag + footstep impulses
##           HandheldNoisePivot     breathing + muscle jitter
##             MainCamera (FOV 84)
##
## Camera rule: this rig never writes camera.rotation. Every rotation lives on
## its own pivot and is recomputed absolutely each frame, so nothing can
## accumulate into a horizon tilt. The view-angle change the pivots cause is
## reported to an optional WeaponAimController (notify_scripted_view_delta) so
## recoil compensation / sway don't mistake it for mouse input.

@export_group("Nodes")
@export var body: CharacterBody3D
@export var collarbone: Node3D
@export var camera: Camera3D
## Optional: receives the pivots' view delta each frame.
@export var aim_controller: Node

@export_group("Collarbone")
## When true the rig owns CollarbonePivot height (standalone use). The game
## player keeps its own crouch/slide height blending.
@export var manage_height: bool = true
@export var stand_height: float = 1.56
@export var crouch_height: float = 0.88
@export var height_lerp_speed: float = 12.0
@export var camera_fov: float = 84.0
## Standalone mouse look (body yaw + collarbone pitch). Off for the game player.
@export var handle_mouse_look: bool = false
@export var mouse_sensitivity: float = 0.0022

@export_group("Turn Inertia")
@export var inertia_stiffness: float = 145.0
@export var inertia_damping: float = 19.5
@export var inertia_max_yaw_deg: float = 5.6
@export var inertia_max_pitch_deg: float = 3.8
@export var turn_roll_coupling: float = 0.38
@export var turn_roll_max_deg: float = 2.4

@export_group("Handheld Noise")
@export var noise_rot_min_deg: float = 0.32
@export var noise_rot_max_deg: float = 0.88
@export var noise_translation: float = 0.0045
@export var breath_hz: float = 0.34
@export var jitter_hz: float = 3.6
@export_range(0.0, 1.0) var hold_breath_jitter_cut: float = 0.8

@export_group("Lean")
@export var read_lean_input: bool = true
@export var lean_left_action: StringName = &"lean_left"
@export var lean_right_action: StringName = &"lean_right"
@export var lean_offset: float = 0.26
@export var lean_roll_deg: float = 10.5
@export var lean_speed: float = 11.0
@export var lean_probe_radius: float = 0.16
@export_flags_3d_physics var lean_collision_mask: int = 1

@export_group("Footsteps")
@export var step_roll_deg: float = 0.82
@export var step_drop: float = 0.013
@export var step_sway_x: float = 0.008
@export var step_pitch_deg: float = 0.42
@export var step_scale_walk: float = 1.0
@export var step_scale_tac_sprint: float = 2.15

@export_group("Continuous Gait")
@export var gait_roll_deg: float = 0.95
@export var gait_pitch_deg: float = 0.68
@export var gait_yaw_deg: float = 0.52
@export var gait_sway_x: float = 0.010
@export var gait_bob_y: float = 0.014

@export_group("Locomotion Inertia")
@export var accel_pitch_deg: float = 2.25
@export var strafe_accel_roll_deg: float = 2.20
@export var strafe_vel_roll_deg: float = 2.05
@export var move_vel_pitch_deg: float = 0.85
@export var slide_roll_deg: float = -4.8
@export var dive_pitch_deg: float = -6.5

## --- Inputs other systems feed each frame (0..1 unless noted) ---
var lean_input: float = 0.0 # -1 = left, +1 = right
var is_crouching: bool = false
var is_sliding: bool = false
var is_diving: bool = false
var is_prone: bool = false
var bob_scale: float = 1.0
var sprint_fatigue: float = 0.0
var suppression: float = 0.0 # decays on its own
var hold_breath: float = 0.0 # 1 = holding breath in ADS
var ads_weight: float = 0.0
var enabled: bool = true
var gait_auto: bool = true
var gait_phase: float = 0.0
var gait_target_weight: float = 0.0

## --- Outputs ---
var lean_amount: float = 0.0 # current -1..1 after wall clamp
var stress: float = 0.0

var lean_pivot: Node3D
var inertia_pivot: Node3D
var noise_pivot: Node3D
var lean_cast: ShapeCast3D

var _aim: Vector2 = Vector2.ZERO # accumulated aim (pitch, yaw) degrees, unwrapped
var _last_raw: Vector2 = Vector2.ZERO
var _have_aim: bool = false
var _chase: Spring3D
var _step: Spring3D # (pitch deg, yaw deg, roll deg)
var _step_pos: Spring3D # (sway X m, drop Y m, z m)
var _noise_breath: FastNoiseLite
var _noise_jitter: FastNoiseLite
var _t: float = 0.0
var _breath_phase: float = 0.0
var _landing: float = 0.0
var _lean_smooth: float = 0.0
var _lean_limit: float = 1.0
var _last_view: Vector2 = Vector2.ZERO
var _prev_vel: Vector3 = Vector3.ZERO
var _have_vel: bool = false
var _local_accel: Vector3 = Vector3.ZERO
var _local_vel: Vector3 = Vector3.ZERO
var _gait_smooth: float = 0.0
var _slide_roll_smooth: float = 0.0
var _dive_pitch_smooth: float = 0.0


func _ready() -> void:
	if collarbone != null and lean_pivot == null:
		setup(body, collarbone, camera)


## Inserts the pivot chain between `p_collarbone` and `p_camera` (reparenting
## the camera) or creates a camera if none is given. Safe to call once.
func setup(p_body: CharacterBody3D, p_collarbone: Node3D, p_camera: Camera3D = null) -> void:
	body = p_body
	collarbone = p_collarbone
	camera = p_camera
	lean_pivot = _child_pivot(collarbone, "LeanPivot")
	inertia_pivot = _child_pivot(lean_pivot, "AngularInertiaPivot")
	noise_pivot = _child_pivot(inertia_pivot, "HandheldNoisePivot")
	if camera == null:
		camera = Camera3D.new()
		camera.name = "MainCamera"
		camera.fov = camera_fov
		camera.near = 0.03
		noise_pivot.add_child(camera)
	elif camera.get_parent() != noise_pivot:
		var keep: Transform3D = camera.transform
		camera.get_parent().remove_child(camera)
		noise_pivot.add_child(camera)
		camera.transform = keep
	lean_cast = ShapeCast3D.new()
	lean_cast.name = "LeanWallProbe"
	var sph := SphereShape3D.new()
	sph.radius = lean_probe_radius
	lean_cast.shape = sph
	lean_cast.collision_mask = lean_collision_mask
	lean_cast.enabled = false # queried manually with force_shapecast_update()
	lean_cast.target_position = Vector3.ZERO
	collarbone.add_child(lean_cast)
	if body != null:
		lean_cast.add_exception(body)
	_chase = Spring3D.new(inertia_stiffness, inertia_damping)
	_step = Spring3D.new(120.0, 13.5)
	_step_pos = Spring3D.new(105.0, 12.5)
	_noise_breath = _make_noise(1337)
	_noise_jitter = _make_noise(7331)
	_have_aim = false
	_have_vel = false
	_local_accel = Vector3.ZERO
	_local_vel = Vector3.ZERO
	_gait_smooth = 0.0
	_slide_roll_smooth = 0.0
	_dive_pitch_smooth = 0.0


func _child_pivot(parent: Node3D, n: String) -> Node3D:
	var existing := parent.get_node_or_null(n) as Node3D
	if existing != null:
		return existing
	var p := Node3D.new()
	p.name = n
	parent.add_child(p)
	return p


func _make_noise(seed_v: int) -> FastNoiseLite:
	var nz := FastNoiseLite.new()
	nz.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	nz.seed = seed_v
	nz.frequency = 1.0
	nz.fractal_type = FastNoiseLite.FRACTAL_NONE
	return nz


func _unhandled_input(event: InputEvent) -> void:
	if not handle_mouse_look or body == null or collarbone == null:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var mm := event as InputEventMouseMotion
		body.rotate_y(-mm.relative.x * mouse_sensitivity)
		collarbone.rotation.x = clampf(collarbone.rotation.x - mm.relative.y * mouse_sensitivity, deg_to_rad(-86.0), deg_to_rad(86.0))


## Footstep impulse. side: -1 left foot, +1 right foot. tac_sprint_t 0..1
## blends the 1.0x (walk) -> 2.15x (tac sprint) scale; `scale` multiplies on top.
func footstep(side: float, tac_sprint_t: float = 0.0, scale: float = 1.0) -> void:
	if _step == null:
		return
	var ads_damp: float = lerpf(1.0, 0.38, clampf(ads_weight, 0.0, 1.0))
	var k: float = lerpf(step_scale_walk, step_scale_tac_sprint, clampf(tac_sprint_t, 0.0, 1.0)) * scale * bob_scale * ads_damp
	if k <= 0.001:
		return
	# Left foot (side = -1) rolls +0.9 deg, right foot -0.9 deg; heel-strike dips Y & nods pitch.
	_step.kick(Vector3(-step_pitch_deg * k, 0.0, -signf(side) * step_roll_deg * k))
	if _step_pos != null:
		_step_pos.kick(Vector3(signf(side) * step_sway_x * k, -step_drop * k, 0.0))


## Landing shake: impact 0..1 (scaled impact speed).
func add_landing(impact: float) -> void:
	_landing = maxf(_landing, clampf(impact, 0.0, 1.0))


## Damage / near-miss suppression, 0..1 added (decays over ~1.5 s).
func add_suppression(amount: float) -> void:
	suppression = clampf(suppression + amount, 0.0, 1.0)


## Jump takeoff impulse on the chest/head inertia rig.
func on_jumped(intensity: float = 1.0) -> void:
	if _step == null:
		return
	var k: float = clampf(intensity, 0.0, 1.5) * bob_scale * lerpf(1.0, 0.55, clampf(ads_weight, 0.0, 1.0))
	if k <= 0.001:
		return
	_step.kick(Vector3(1.45, 0.0, -0.85) * k)
	if _step_pos != null:
		_step_pos.kick(Vector3(0.0, -0.014, 0.0) * k)


## Mechanical chest/head shudder when firing a round.
func on_shot_fired(intensity: float = 1.0, side_sign: float = 1.0) -> void:
	if _step == null:
		return
	var k: float = clampf(intensity, 0.0, 2.0) * lerpf(1.0, 0.78, clampf(ads_weight, 0.0, 1.0))
	if k <= 0.001:
		return
	_step.kick(Vector3(0.55, 0.18 * side_sign, 0.95 * side_sign) * k)
	if _step_pos != null:
		_step_pos.kick(Vector3(0.0, -0.0025, 0.0035) * k)


func _physics_process(delta: float) -> void:
	update_rig(delta)


func update_rig(delta: float) -> void:
	if lean_pivot == null or collarbone == null or delta <= 0.0:
		return
	_t += delta
	_update_height(delta)
	if read_lean_input and InputMap.has_action(lean_left_action) and InputMap.has_action(lean_right_action):
		lean_input = Input.get_action_strength(lean_right_action) - Input.get_action_strength(lean_left_action)
	var on: float = 1.0 if enabled else 0.0
	_update_lean(delta, on)
	_update_inertia(delta, on)
	_update_noise(delta, on)
	_report_view_delta()


func _update_height(delta: float) -> void:
	if not manage_height:
		return
	var h: float = crouch_height if is_crouching else stand_height
	collarbone.position.y = lerpf(collarbone.position.y, h, 1.0 - exp(-height_lerp_speed * delta))


func _update_lean(delta: float, on: float) -> void:
	var want: float = clampf(lean_input, -1.0, 1.0) * on
	_lean_smooth = lerpf(_lean_smooth, want, 1.0 - exp(-lean_speed * delta))
	# Sphere sweep from the collarbone toward the full lean: never lean the
	# camera further than the free fraction (minus the probe radius).
	_lean_limit = 1.0
	if absf(_lean_smooth) > 0.001 and lean_cast != null and lean_cast.is_inside_tree():
		var dir: float = signf(_lean_smooth)
		lean_cast.target_position = Vector3(dir * lean_offset, 0.0, 0.0)
		lean_cast.force_shapecast_update()
		if lean_cast.is_colliding():
			_lean_limit = clampf(lean_cast.get_closest_collision_safe_fraction(), 0.0, 1.0)
	lean_amount = clampf(_lean_smooth, -_lean_limit, _lean_limit)
	lean_pivot.position = Vector3(lean_amount * lean_offset, 0.0, 0.0)
	# Lean right (+) rolls the view clockwise = negative Z roll.
	lean_pivot.rotation = Vector3(0.0, 0.0, -deg_to_rad(lean_roll_deg) * lean_amount)


func _raw_aim() -> Vector2:
	var pitch: float = rad_to_deg(collarbone.rotation.x)
	var yaw: float = rad_to_deg(body.global_rotation.y) if body != null else rad_to_deg(collarbone.global_rotation.y)
	return Vector2(pitch, yaw)


func _update_inertia(delta: float, on: float) -> void:
	var raw: Vector2 = _raw_aim()
	if not _have_aim:
		_have_aim = true
		_last_raw = raw
		_aim = raw
		_chase.reset(Vector3(raw.x, raw.y, 0.0))
	var d: Vector2 = Vector2(raw.x - _last_raw.x, wrapf(raw.y - _last_raw.y, -180.0, 180.0))
	_last_raw = raw
	_aim += d
	_chase.stiffness = inertia_stiffness
	_chase.damping = inertia_damping
	_chase.target = Vector3(_aim.x, _aim.y, 0.0)
	var p: Vector3 = _chase.update(delta)
	# The chase may never fall further behind the aim than the clamp.
	var off: Vector2 = Vector2(clampf(p.x - _aim.x, -inertia_max_pitch_deg, inertia_max_pitch_deg),
		clampf(p.y - _aim.y, -inertia_max_yaw_deg, inertia_max_yaw_deg))
	if off.x != p.x - _aim.x or off.y != p.y - _aim.y:
		_chase.position = Vector3(_aim.x + off.x, _aim.y + off.y, 0.0)
	off *= on
	if body != null:
		var vel: Vector3 = body.velocity
		var inv_basis: Basis = body.global_basis.inverse()
		var raw_local_v: Vector3 = inv_basis * vel
		if not _have_vel or (vel - _prev_vel).length() > 18.0:
			_have_vel = true
			_prev_vel = vel
			_local_accel = Vector3.ZERO
			_local_vel = raw_local_v
		else:
			var raw_acc: Vector3 = inv_basis * ((vel - _prev_vel) / delta)
			_prev_vel = vel
			_local_accel = _local_accel.lerp(raw_acc, 1.0 - exp(-11.0 * delta))
			_local_vel = _local_vel.lerp(raw_local_v, 1.0 - exp(-10.0 * delta))
		if gait_auto:
			var h_spd: float = Vector2(vel.x, vel.z).length()
			if body.is_on_floor() and h_spd > 0.15 and not is_sliding and not is_diving:
				gait_phase += delta * h_spd * (PI / 1.24)
				gait_target_weight = clampf(h_spd / 4.2, 0.0, 1.65)
			else:
				gait_target_weight = 0.0
	else:
		_local_accel = Vector3.ZERO
		_local_vel = Vector3.ZERO
		if gait_auto:
			gait_target_weight = 0.0
	var ads_c: float = clampf(ads_weight, 0.0, 1.0)
	var hold_steady: float = 1.0 - 0.55 * clampf(hold_breath, 0.0, 1.0)
	_gait_smooth = lerpf(_gait_smooth, gait_target_weight if body != null else 0.0, 1.0 - exp(-10.0 * delta))
	var gw: float = _gait_smooth * bob_scale * lerpf(1.0, 0.36 * hold_steady, ads_c) * on
	var g_roll: float = sin(gait_phase) * gait_roll_deg * gw
	var g_pitch: float = (-pow(absf(sin(gait_phase)), 1.6) * 0.65 - cos(gait_phase * 2.0) * 0.35) * gait_pitch_deg * gw
	var g_yaw: float = cos(gait_phase) * gait_yaw_deg * gw
	var g_pos := Vector3(sin(gait_phase) * gait_sway_x * gw, (absf(cos(gait_phase)) - 0.64) * -gait_bob_y * gw, 0.0)
	var accel_damp: float = bob_scale * lerpf(1.0, 0.48, ads_c) * on
	_slide_roll_smooth = lerpf(_slide_roll_smooth, slide_roll_deg if is_sliding else 0.0, 1.0 - exp(-12.0 * delta))
	_dive_pitch_smooth = lerpf(_dive_pitch_smooth, dive_pitch_deg if is_diving else 0.0, 1.0 - exp(-12.0 * delta))
	var vel_pitch: float = clampf(-_local_vel.z / 6.5, -0.7, 1.0) * move_vel_pitch_deg * accel_damp
	var vel_roll: float = clampf(-_local_vel.x / 4.0, -1.0, 1.0) * strafe_vel_roll_deg * accel_damp
	var turn_roll: float = clampf(-off.y * turn_roll_coupling, -turn_roll_max_deg, turn_roll_max_deg) * lerpf(1.0, 0.52, ads_c) * on
	var loc_pitch_deg: float = clampf(-_local_accel.z / 18.0, -1.0, 1.0) * accel_pitch_deg * accel_damp + vel_pitch + g_pitch + _dive_pitch_smooth * on
	var loc_roll_deg: float = clampf(-_local_accel.x / 18.0, -1.0, 1.0) * strafe_accel_roll_deg * accel_damp + vel_roll + g_roll + turn_roll + _slide_roll_smooth * on
	var s_rot: Vector3 = _step.update(delta) * on
	var s_pos: Vector3 = (_step_pos.update(delta) if _step_pos != null else Vector3.ZERO) * on
	inertia_pivot.rotation = Vector3(deg_to_rad(off.x + s_rot.x + loc_pitch_deg), deg_to_rad(off.y + s_rot.y + g_yaw), deg_to_rad(s_rot.z + loc_roll_deg))
	inertia_pivot.position = s_pos + g_pos


func _update_noise(delta: float, on: float) -> void:
	suppression = move_toward(suppression, 0.0, delta / 1.5)
	_landing = move_toward(_landing, 0.0, delta / 0.6)
	stress = clampf(maxf(sprint_fatigue, maxf(_landing, suppression)) + 0.25 * minf(sprint_fatigue + suppression, 1.0) * _landing, 0.0, 1.0)
	var hold: float = clampf(hold_breath, 0.0, 1.0)
	var breath_amp: float = noise_rot_min_deg * (1.0 - 0.55 * hold) * lerpf(1.0, 0.55, ads_weight)
	var jitter_amp: float = (noise_rot_max_deg - noise_rot_min_deg) * lerpf(0.14, 1.0, stress) * (1.0 - hold_breath_jitter_cut * hold)
	if is_prone and body != null and Vector2(body.velocity.x, body.velocity.z).length() < 0.25:
		breath_amp *= 0.55
		jitter_amp *= 0.55
	_breath_phase += delta * lerpf(breath_hz, breath_hz * 2.35, clampf(sprint_fatigue, 0.0, 1.0))
	var tb: float = _breath_phase
	var tj: float = _t * jitter_hz
	var resp_pitch: float = sin(tb * TAU) * breath_amp * 0.55
	var resp_roll: float = cos(tb * TAU * 0.5) * breath_amp * 0.25
	var rot := Vector3(
		_noise_breath.get_noise_2d(tb, 0.0) * breath_amp + resp_pitch + _noise_jitter.get_noise_2d(tj, 0.0) * jitter_amp,
		_noise_breath.get_noise_2d(tb, 50.0) * breath_amp * 0.7 + _noise_jitter.get_noise_2d(tj, 50.0) * jitter_amp,
		_noise_breath.get_noise_2d(tb, 100.0) * breath_amp * 0.5 + resp_roll + _noise_jitter.get_noise_2d(tj, 100.0) * jitter_amp * 0.6)
	var tr := Vector3(_noise_jitter.get_noise_2d(tj, 150.0), _noise_breath.get_noise_2d(tb, 200.0) + sin(tb * TAU) * 0.35, 0.0) * noise_translation * lerpf(0.5, 1.0, stress)
	noise_pivot.rotation = Vector3(deg_to_rad(rot.x), deg_to_rad(rot.y), deg_to_rad(rot.z)) * on
	noise_pivot.position = tr * on


## Pitch/yaw (deg) the lean + inertia + noise pivots add to the view, measured
## in collarbone space; the per-frame change is reported to the aim controller.
func _report_view_delta() -> void:
	var b: Basis = lean_pivot.transform.basis * inertia_pivot.transform.basis * noise_pivot.transform.basis
	var f: Vector3 = -b.z
	var v := Vector2(rad_to_deg(asin(clampf(f.y, -1.0, 1.0))), rad_to_deg(atan2(-f.x, -f.z)))
	var dv: Vector2 = v - _last_view
	_last_view = v
	if aim_controller != null and aim_controller.has_method("notify_scripted_view_delta"):
		# WeaponAimController convention: +pitch up, +yaw right.
		aim_controller.call("notify_scripted_view_delta", dv.x, -dv.y)


## Current view offset the rig adds (deg, x = pitch, y = yaw), for debugging/probes.
func get_view_offset_deg() -> Vector2:
	return _last_view

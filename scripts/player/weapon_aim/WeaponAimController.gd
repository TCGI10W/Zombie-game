class_name WeaponAimController
extends Node3D
## Weapon aim / ADS / recoil / sway / spread controller.
##
## Attach to `WeaponHolder`, a direct child of the camera:
##   MainCamera (Camera3D)
##     WeaponHolder            <- this script (its scene transform = hip pose)
##       WeaponSwayPivot       <- sway + breath sway
##         WeaponRecoilPivot   <- per-shot viewmodel kick
##           WeaponModel       <- contains Marker3D OpticSightPoint + MuzzlePoint
##
## The weapon logic calls fire() once per shot and uses
## get_accurate_shot_direction() for the bullet. The look script should scale
## its mouse sensitivity by get_look_sensitivity_multiplier().
##
## Camera recoil is applied as small rotation deltas to the camera
## (pitch on camera.rotation.x, yaw on camera.rotation.y). If your look script
## owns those angles and overwrites them every frame, set
## apply_camera_recoil = false and add the deltas from the
## camera_recoil_applied signal to your own pitch/yaw instead.

## Emitted every frame camera recoil moves the view (degrees; +pitch = up, +yaw = right).
signal camera_recoil_applied(delta_pitch_deg: float, delta_yaw_deg: float)
signal shot_fired(shot_index: int)
signal breath_exhausted

@export_group("Nodes")
@export var camera_path: NodePath = ^".."
@export var sway_pivot_path: NodePath = ^"WeaponSwayPivot"
@export var recoil_pivot_path: NodePath = ^"WeaponSwayPivot/WeaponRecoilPivot"
@export var model_path: NodePath = ^"WeaponSwayPivot/WeaponRecoilPivot/WeaponModel"
## Relative to the model. Searched recursively by name if the path fails.
@export var optic_point_name: String = "OpticSightPoint"
@export var muzzle_point_name: String = "MuzzlePoint"
## CharacterBody3D for velocity / floor state. Empty = first CharacterBody3D ancestor.
@export var body_path: NodePath

@export_group("Input")
## Read aim (RMB or "aim" action) and hold breath (Shift or "hold_breath" action) itself.
@export var read_input: bool = true
@export var aim_action: StringName = &"aim"
@export var hold_breath_action: StringName = &"hold_breath"

@export_group("ADS")
@export var ads_time: float = 0.18
## Where the optic sits in camera space at full ADS (straight ahead).
@export var ads_eye_distance: float = 0.18
@export var manage_fov: bool = true
@export var hip_fov: float = 75.0
@export var ads_fov: float = 58.0
@export var ads_sensitivity_multiplier: float = 0.55

@export_group("Breath")
@export var breath_sway_frequency: float = 0.4
## Figure-eight amplitude in degrees (x = pitch, y = yaw) at full ADS.
@export var breath_sway_amplitude_deg: Vector2 = Vector2(0.22, 0.38)
@export_range(0.0, 1.0) var hold_breath_steady: float = 0.85
@export var hold_breath_fov_bonus: float = 6.0
@export var hold_breath_max_time: float = 3.5
## Seconds to refill from empty after letting go.
@export var hold_breath_recharge_time: float = 2.5
## Also sway the camera itself by the breath figure-eight (x this factor).
## Use for scopes that hide the viewmodel; 0 = gun only.
@export var camera_breath_scale: float = 0.0

@export_group("Camera Recoil")
@export var apply_camera_recoil: bool = true
## Per consecutive shot: x = pitch up (deg), y = yaw right (deg). Last entry repeats.
@export var recoil_pattern: Array[Vector2] = [
	Vector2(0.55, 0.00), Vector2(0.60, 0.06), Vector2(0.65, 0.10), Vector2(0.70, -0.04),
	Vector2(0.70, -0.14), Vector2(0.65, -0.20), Vector2(0.60, 0.12), Vector2(0.55, 0.24),
	Vector2(0.50, 0.18), Vector2(0.50, -0.10), Vector2(0.45, -0.22), Vector2(0.45, 0.10),
]
## Random +- added per shot (deg).
@export var recoil_variance: Vector2 = Vector2(0.08, 0.12)
@export var camera_recoil_scale: float = 1.0
## Seconds without a shot before the pattern restarts at shot 0.
@export var pattern_reset_time: float = 0.3
## Seconds after the last shot before the aim drifts back.
@export var recovery_delay: float = 0.1
## Exponential recovery rate (1/s) toward the original aim point.
@export var recovery_rate: float = 7.0
## 1 = pulling down fully cancels the matching amount of pending recovery.
@export_range(0.0, 1.0) var compensation_strength: float = 1.0
@export var camera_spring: Spring3D = Spring3D.new(260.0, 28.0)

@export_group("Viewmodel Kick")
## Peak per-shot offset: +Z = back toward the eye, +Y = up (metres).
@export var kick_position: Vector3 = Vector3(0.0, 0.006, 0.025)
@export var kick_pitch_deg: float = 3.2
@export var kick_roll_deg: float = 1.4
@export var kick_yaw_deg: float = 0.5
@export_range(0.0, 1.0) var ads_kick_reduction: float = 0.45
@export var kick_position_spring: Spring3D = Spring3D.new(420.0, 30.0)
@export var kick_rotation_spring: Spring3D = Spring3D.new(340.0, 26.0)

@export_group("Sway")
## Degrees of gun lag per (deg/s) of view rotation.
@export var sway_rotation_per_dps: float = 0.012
## Metres of gun drift per (deg/s) of view rotation.
@export var sway_position_per_dps: float = 0.00006
## View rotation speed is clamped to this before feeding sway (deg/s).
@export var sway_max_view_speed: float = 360.0
@export var sway_max_rotation_deg: float = 4.0
@export var sway_max_position: float = 0.02
@export var strafe_roll_deg: float = 2.8
## Lateral speed (m/s) that gives the full strafe roll.
@export var strafe_roll_speed: float = 5.0
@export_range(0.0, 1.0) var ads_sway_scale: float = 0.35
@export var sway_rotation_spring: Spring3D = Spring3D.new(140.0, 16.0)
@export var sway_position_spring: Spring3D = Spring3D.new(160.0, 20.0)

@export_group("Spread")
@export var base_spread_deg: float = 3.2
@export var ads_spread_deg: float = 0.05
## Extra spread fraction at move_spread_speed (1.0 = doubles base spread).
@export var move_spread_scale: float = 1.0
@export var move_spread_speed: float = 6.0
@export var airborne_spread_deg: float = 4.5
@export_range(0.0, 1.0) var crouch_spread_reduction: float = 0.35

@export_group("Movement State")
## Pull velocity / is_on_floor() / is_crouching from the body every frame.
## Turn off and set the three vars below yourself if you use another mover.
@export var read_body_state: bool = true

var movement_velocity: Vector3 = Vector3.ZERO
var is_grounded: bool = true
var is_crouching: bool = false

## Read-only state.
var is_aiming: bool = false
var ads_weight: float = 0.0
var current_spread_deg: float = 3.2
var hold_breath_weight: float = 0.0
var breath_remaining: float = 3.5
var shot_index: int = 0
## Rest transform of this node's parent in camera space, when the holder is not
## a direct child of the camera (e.g. under an animated pose node).
var parent_rest_in_camera: Transform3D = Transform3D.IDENTITY

var camera: Camera3D
var sway_pivot: Node3D
var recoil_pivot: Node3D
var model: Node3D
var optic_point: Node3D
var muzzle_point: Node3D
var body: CharacterBody3D

var _hip_transform: Transform3D
var _sway_rest: Transform3D
var _recoil_rest: Transform3D
var _ads_progress: float = 0.0
var _breath_time: float = 0.0
var _breath_exhausted: bool = false
var _hold_breath_input: bool = false
var _time_since_shot: float = 999.0
var _recoil_target: Vector2 = Vector2.ZERO
var _recoil_applied: Vector2 = Vector2.ZERO
var _breath_cam_applied: Vector2 = Vector2.ZERO
var _last_view: Vector2 = Vector2.ZERO
var _have_last_view: bool = false
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()
	# Each controller owns its own spring state even if the resources were shared.
	camera_spring = _own_spring(camera_spring)
	kick_position_spring = _own_spring(kick_position_spring)
	kick_rotation_spring = _own_spring(kick_rotation_spring)
	sway_rotation_spring = _own_spring(sway_rotation_spring)
	sway_position_spring = _own_spring(sway_position_spring)
	camera = get_node_or_null(camera_path) as Camera3D
	sway_pivot = get_node_or_null(sway_pivot_path) as Node3D
	recoil_pivot = get_node_or_null(recoil_pivot_path) as Node3D
	model = get_node_or_null(model_path) as Node3D
	if camera == null:
		push_error("WeaponAimController: camera not found at %s" % camera_path)
	if sway_pivot == null or recoil_pivot == null or model == null:
		push_error("WeaponAimController: WeaponSwayPivot / WeaponRecoilPivot / WeaponModel missing")
	refresh_weapon_points()
	if not body_path.is_empty():
		body = get_node_or_null(body_path) as CharacterBody3D
	else:
		var n: Node = get_parent()
		while n != null and body == null:
			body = n as CharacterBody3D
			n = n.get_parent()
	_hip_transform = transform
	if sway_pivot != null:
		_sway_rest = sway_pivot.transform
	if recoil_pivot != null:
		_recoil_rest = recoil_pivot.transform
	breath_remaining = hold_breath_max_time
	current_spread_deg = compute_spread_deg()
	if manage_fov and camera != null:
		camera.fov = hip_fov


func _own_spring(s: Spring3D) -> Spring3D:
	if s == null:
		return Spring3D.new()
	return s.duplicate() as Spring3D


## Call after swapping the weapon model or its optic.
func refresh_weapon_points() -> void:
	optic_point = null
	muzzle_point = null
	if model == null:
		return
	optic_point = model.find_child(optic_point_name, true, false) as Node3D
	muzzle_point = model.find_child(muzzle_point_name, true, false) as Node3D
	if optic_point == null and model.get_child_count() > 0:
		push_warning("WeaponAimController: no %s under %s" % [optic_point_name, model.name])


# ---------------------------------------------------------------- public API

func set_aiming(value: bool) -> void:
	is_aiming = value


func set_hold_breath(value: bool) -> void:
	_hold_breath_input = value


## Multiply the look script's mouse sensitivity by this.
func get_look_sensitivity_multiplier() -> float:
	return lerpf(1.0, ads_sensitivity_multiplier, ads_weight)


## Camera recoil currently added to the view (deg; x = pitch up, y = yaw right).
func get_camera_recoil_offset() -> Vector2:
	return _recoil_applied


## Total view offset this controller has rotated the camera by right now
## (recoil + scope breath; deg, x = pitch up, y = yaw right). A look script
## that keeps its own pitch/yaw elsewhere can compare this with the camera's
## rotation: any difference is recoil the player already pulled against.
func get_camera_view_offset() -> Vector2:
	return _recoil_applied + _breath_cam_applied


## Tell the controller about scripted view motion (camera animation, landing
## pitch, hit punch) so it isn't treated as mouse input for sway or recoil
## compensation. Degrees; +pitch = up, +yaw = right.
func notify_scripted_view_delta(delta_pitch_deg: float, delta_yaw_deg: float) -> void:
	_last_view += Vector2(delta_pitch_deg, delta_yaw_deg)
	_last_view.y = wrapf(_last_view.y, -180.0, 180.0)


## Call once per bullet fired.
func fire() -> void:
	if _time_since_shot > pattern_reset_time:
		shot_index = 0
	var step: Vector2 = Vector2.ZERO
	if not recoil_pattern.is_empty():
		var i: int = mini(shot_index, recoil_pattern.size() - 1)
		step = recoil_pattern[i]
	step += Vector2(
		_rng.randf_range(-recoil_variance.x, recoil_variance.x),
		_rng.randf_range(-recoil_variance.y, recoil_variance.y))
	step *= camera_recoil_scale
	_recoil_target += step
	camera_spring.target = Vector3(_recoil_target.x, _recoil_target.y, 0.0)

	var kick_scale: float = 1.0 - ads_kick_reduction * ads_weight
	kick_position_spring.kick(kick_position * kick_scale)
	var roll: float = _rng.randf_range(-kick_roll_deg, kick_roll_deg)
	var yaw: float = _rng.randf_range(-kick_yaw_deg, kick_yaw_deg)
	kick_rotation_spring.kick(Vector3(kick_pitch_deg, yaw, roll) * kick_scale)

	_time_since_shot = 0.0
	shot_fired.emit(shot_index)
	shot_index += 1


## Spread for an arbitrary state (no side effects). Degrees, cone half-angle.
func compute_spread_deg(
		velocity: Vector3 = movement_velocity,
		grounded: bool = is_grounded,
		crouched: bool = is_crouching,
		ads: float = ads_weight) -> float:
	var h_speed: float = Vector2(velocity.x, velocity.z).length()
	var move_t: float = clampf(h_speed / maxf(move_spread_speed, 0.001), 0.0, 1.0)
	var hip: float = base_spread_deg * (1.0 + move_spread_scale * move_t)
	if not grounded:
		hip += airborne_spread_deg
	if crouched:
		hip *= 1.0 - crouch_spread_reduction
	return lerpf(hip, ads_spread_deg, clampf(ads, 0.0, 1.0))


## World-space bullet direction: camera forward (recoil included) randomised
## uniformly inside a cone of current_spread_deg half-angle.
func get_accurate_shot_direction() -> Vector3:
	if camera == null:
		return -global_basis.z
	var b: Basis = camera.global_basis.orthonormalized()
	var forward: Vector3 = -b.z
	var radius: float = tan(deg_to_rad(current_spread_deg)) * sqrt(_rng.randf())
	var angle: float = _rng.randf() * TAU
	var dir: Vector3 = forward + b.x * (cos(angle) * radius) + b.y * (sin(angle) * radius)
	return dir.normalized()


func get_muzzle_transform() -> Transform3D:
	if muzzle_point != null:
		return muzzle_point.global_transform
	return global_transform


## Holder transform (camera space) that puts the optic dead centre,
## ads_eye_distance in front of the camera. Uses the rest pose of the pivots,
## so sway/kick don't feed back into it. Recomputed every frame, so optic or
## weapon swaps line up automatically.
func compute_ads_transform() -> Transform3D:
	var ads_basis: Basis = Basis.IDENTITY
	if optic_point == null or model == null or sway_pivot == null or recoil_pivot == null:
		return Transform3D(ads_basis, _hip_transform.origin)
	var model_to_optic: Transform3D = model.global_transform.affine_inverse() * optic_point.global_transform
	var optic_in_holder: Vector3 = (_sway_rest * _recoil_rest * model.transform * model_to_optic).origin
	var eye_point: Vector3 = Vector3(0.0, 0.0, -ads_eye_distance)
	var in_camera: Transform3D = Transform3D(ads_basis, eye_point - ads_basis * optic_in_holder)
	return parent_rest_in_camera.affine_inverse() * in_camera


## Clears recoil, kick, sway and breath state (respawn, teleport).
func reset_state() -> void:
	for s: Spring3D in [camera_spring, kick_position_spring, kick_rotation_spring, sway_rotation_spring, sway_position_spring]:
		s.reset()
	_recoil_target = Vector2.ZERO
	_recoil_applied = Vector2.ZERO
	_breath_cam_applied = Vector2.ZERO
	_have_last_view = false
	_time_since_shot = 999.0
	shot_index = 0
	hold_breath_weight = 0.0
	breath_remaining = hold_breath_max_time
	_breath_exhausted = false


# ---------------------------------------------------------------- update

func _process(delta: float) -> void:
	if delta <= 0.0:
		return
	_time_since_shot += delta
	if read_input:
		_poll_input()
	if read_body_state:
		_read_body()
	_update_ads(delta)
	_update_breath(delta)

	var view_delta: Vector2 = _observe_view_delta()
	_apply_compensation(view_delta)
	_update_camera_recoil(delta)
	_update_sway(delta, view_delta)
	_update_kick(delta)
	current_spread_deg = compute_spread_deg()
	if manage_fov and camera != null:
		camera.fov = lerpf(hip_fov, ads_fov, ads_weight) - hold_breath_fov_bonus * hold_breath_weight


func _poll_input() -> void:
	var aim: bool = false
	if InputMap.has_action(aim_action):
		aim = Input.is_action_pressed(aim_action)
	aim = aim or Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)
	is_aiming = aim
	var hold: bool = false
	if InputMap.has_action(hold_breath_action):
		hold = Input.is_action_pressed(hold_breath_action)
	_hold_breath_input = hold or Input.is_key_pressed(KEY_SHIFT)


func _read_body() -> void:
	if body == null:
		return
	movement_velocity = body.velocity
	is_grounded = body.is_on_floor()
	var crouch: Variant = body.get("is_crouching")
	if crouch is bool:
		is_crouching = crouch as bool


func _update_ads(delta: float) -> void:
	var step: float = delta / maxf(ads_time, 0.001)
	if is_aiming:
		_ads_progress = minf(_ads_progress + step, 1.0)
		ads_weight = _smooth_ads_curve(_ads_progress)
	else:
		_ads_progress = maxf(_ads_progress - step, 0.0)
		ads_weight = 1.0 - _smooth_ads_curve(1.0 - _ads_progress)
	var ads_t: Transform3D = compute_ads_transform()
	var hip_q: Quaternion = _hip_transform.basis.get_rotation_quaternion()
	var ads_q: Quaternion = ads_t.basis.get_rotation_quaternion()
	var scale_v: Vector3 = _hip_transform.basis.get_scale()
	var b: Basis = Basis(hip_q.slerp(ads_q, ads_weight)).scaled_local(scale_v)
	transform = Transform3D(b, _hip_transform.origin.lerp(ads_t.origin, ads_weight))


static func _smooth_ads_curve(t: float) -> float:
	if t <= 0.0:
		return 0.0
	if t >= 1.0:
		return 1.0
	var s: float = t * t * (3.0 - 2.0 * t)
	var q: float = 1.0 - pow(1.0 - t, 2.8)
	return lerpf(s, q, 0.48)


static func _ease_out_expo(t: float) -> float:
	if t <= 0.0:
		return 0.0
	if t >= 1.0:
		return 1.0
	return (1.0 - pow(2.0, -10.0 * t)) / (1.0 - pow(2.0, -10.0))


func _update_breath(delta: float) -> void:
	_breath_time += delta
	var want_hold: bool = _hold_breath_input and is_aiming and ads_weight > 0.5
	if _breath_exhausted:
		want_hold = false
		if not _hold_breath_input and breath_remaining >= hold_breath_max_time:
			_breath_exhausted = false
	if want_hold and breath_remaining > 0.0:
		breath_remaining = maxf(breath_remaining - delta, 0.0)
		if breath_remaining <= 0.0:
			_breath_exhausted = true
			breath_exhausted.emit()
	else:
		var rate: float = hold_breath_max_time / maxf(hold_breath_recharge_time, 0.01)
		breath_remaining = minf(breath_remaining + rate * delta, hold_breath_max_time)
	var holding: bool = want_hold and not _breath_exhausted
	var goal: float = 1.0 if holding else 0.0
	hold_breath_weight = lerpf(hold_breath_weight, goal, 1.0 - exp(-12.0 * delta))


## View angles (deg) of the camera: x = pitch up, y = yaw right.
func _view_angles() -> Vector2:
	if camera == null:
		return Vector2.ZERO
	var f: Vector3 = -camera.global_basis.z.normalized()
	return Vector2(rad_to_deg(asin(clampf(f.y, -1.0, 1.0))), rad_to_deg(atan2(f.x, -f.z)))


## How far the view turned since last frame for reasons other than recoil
## (mouse look, body turning). Degrees.
func _observe_view_delta() -> Vector2:
	var now: Vector2 = _view_angles()
	if not _have_last_view:
		_have_last_view = true
		_last_view = now
		return Vector2.ZERO
	var d: Vector2 = Vector2(now.x - _last_view.x, wrapf(now.y - _last_view.y, -180.0, 180.0))
	_last_view = now
	return d


## Pulling against the recoil eats into the pending recovery, so the view
## never drifts below/past the original aim point.
func _apply_compensation(view_delta: Vector2) -> void:
	var c: Vector2 = Vector2.ZERO
	if view_delta.x < 0.0 and _recoil_applied.x > 0.0:
		c.x = minf(-view_delta.x * compensation_strength, _recoil_applied.x)
	if view_delta.y * _recoil_applied.y < 0.0:
		var amount: float = minf(absf(view_delta.y) * compensation_strength, absf(_recoil_applied.y))
		c.y = amount * signf(_recoil_applied.y)
	if c == Vector2.ZERO:
		return
	# Shift offset, target and bookkeeping together: no rotation is applied.
	_recoil_applied -= c
	_recoil_target.x = maxf(_recoil_target.x - c.x, 0.0)
	var ty: float = _recoil_target.y - c.y
	_recoil_target.y = 0.0 if ty * _recoil_target.y < 0.0 else ty
	camera_spring.position -= Vector3(c.x, c.y, 0.0)
	camera_spring.target = Vector3(_recoil_target.x, _recoil_target.y, 0.0)


func _update_camera_recoil(delta: float) -> void:
	if _time_since_shot > recovery_delay:
		_recoil_target *= exp(-recovery_rate * delta)
		if _recoil_target.length() < 0.0005:
			_recoil_target = Vector2.ZERO
	camera_spring.target = Vector3(_recoil_target.x, _recoil_target.y, 0.0)
	var p: Vector3 = camera_spring.update(delta)
	var offset: Vector2 = Vector2(p.x, p.y)
	var breath_cam: Vector2 = _breath_offset() * camera_breath_scale
	var d: Vector2 = (offset - _recoil_applied) + (breath_cam - _breath_cam_applied)
	_recoil_applied = offset
	_breath_cam_applied = breath_cam
	if d.length_squared() < 1e-12:
		return
	if apply_camera_recoil and camera != null:
		var r: Vector3 = camera.rotation
		r.x = clampf(r.x + deg_to_rad(d.x), deg_to_rad(-89.0), deg_to_rad(89.0))
		r.y -= deg_to_rad(d.y)
		camera.rotation = r
	camera_recoil_applied.emit(d.x, d.y)
	# Our own rotation is not player input.
	_last_view += d
	_last_view.y = wrapf(_last_view.y, -180.0, 180.0)


func _update_sway(delta: float, view_delta: Vector2) -> void:
	if sway_pivot == null:
		return
	var rate: Vector2 = view_delta / delta
	rate = rate.limit_length(sway_max_view_speed)
	var sway_scale: float = lerpf(1.0, ads_sway_scale, ads_weight)
	var max_r: float = sway_max_rotation_deg

	var strafe: float = 0.0
	if camera != null:
		var local_v: Vector3 = camera.global_basis.orthonormalized().inverse() * movement_velocity
		strafe = clampf(local_v.x / maxf(strafe_roll_speed, 0.01), -1.0, 1.0)

	var rot_target: Vector3 = Vector3(
		clampf(-rate.x * sway_rotation_per_dps, -max_r, max_r),
		clampf(-rate.y * sway_rotation_per_dps, -max_r, max_r),
		-strafe * strafe_roll_deg) * sway_scale
	sway_rotation_spring.target = rot_target
	var pos_target: Vector3 = Vector3(
		-rate.y * sway_position_per_dps,
		-rate.x * sway_position_per_dps,
		0.0).limit_length(sway_max_position) * sway_scale
	sway_position_spring.target = pos_target
	var rot: Vector3 = sway_rotation_spring.update(delta)
	var pos: Vector3 = sway_position_spring.update(delta)

	var breath: Vector2 = _breath_offset()
	rot.x += breath.x
	rot.y += breath.y

	sway_pivot.transform = _sway_rest * Transform3D(_euler_deg(rot), pos)


## Breath sway (deg): 0.4 Hz figure-eight, only in ADS, steadied by holding breath.
func _breath_offset() -> Vector2:
	var w: float = TAU * breath_sway_frequency * _breath_time
	var amt: float = ads_weight * (1.0 - hold_breath_steady * hold_breath_weight)
	return Vector2(sin(2.0 * w) * breath_sway_amplitude_deg.x, sin(w) * breath_sway_amplitude_deg.y) * amt


func _update_kick(delta: float) -> void:
	if recoil_pivot == null:
		return
	var pos: Vector3 = kick_position_spring.update(delta)
	var rot: Vector3 = kick_rotation_spring.update(delta)
	recoil_pivot.transform = _recoil_rest * Transform3D(_euler_deg(rot), pos)


## x = pitch, y = yaw (+ = gun turns right), z = roll. Degrees.
static func _euler_deg(r: Vector3) -> Basis:
	return Basis.from_euler(Vector3(deg_to_rad(r.x), deg_to_rad(-r.y), deg_to_rad(r.z)))

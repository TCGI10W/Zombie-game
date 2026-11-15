class_name TacticalPlayerMovement
extends CharacterBody3D
## Modular first-person movement controller for a tactical FPS.
##
## Standalone: drop it on a CharacterBody3D and it builds any missing child
## nodes (capsule, HeadPivot > CameraTiltNode > MainCamera, CeilingCheck,
## MantleChestRay, MantleLedgeRay). All motion is delta-based, and smoothing
## uses exponential decay (1 - e^(-k*dt)), so it behaves the same at any
## physics tick rate.

signal tac_sprint_changed(active: bool)
signal footstep_triggered(intensity: float)
signal landed(impact_speed: float)
signal state_changed(previous: int, current: int)

enum MoveState { IDLE, WALK, SPRINT, TAC_SPRINT, CROUCH, SLIDE, MANTLE, AIR }

@export_group("Capsule")
@export var capsule_radius := 0.40
@export var stand_height := 1.80
@export var crouch_height := 1.00
@export var head_stand_y := 1.65
@export var head_crouch_y := 0.92
@export var crouch_lerp_speed := 12.0

@export_group("Ground")
@export var walk_speed := 4.2
@export var sprint_speed := 6.38
@export var crouch_speed := 2.18
@export var ground_accel := 17.5
@export var ground_friction := 22.0
## Sprint only works while the move input is within this angle of forward.
@export var sprint_max_angle_deg := 45.0

@export_group("Tactical Sprint")
@export var tac_sprint_speed := 7.81
@export var tac_sprint_duration := 2.4
@export var tac_sprint_recharge := 3.5
@export var double_tap_window := 0.3

@export_group("Slide")
@export var slide_min_speed := 5.3
@export var slide_boost := 0.45
@export var slide_max_speed := 9.2
## Time a slide on flat ground takes to bleed down to crouch speed.
@export var slide_decay_time := 0.72
@export var slide_roll_deg := -4.5
@export var slide_min_slope_deg := 3.0
@export var slide_steer := 0.9

@export_group("Air")
@export var jump_velocity := 4.15
@export var gravity := 17.8
@export var coyote_time := 0.12
@export var jump_buffer_time := 0.12
@export var air_control_accel := 2.6

@export_group("Mantle")
@export var mantle_min_height := 0.52
@export var mantle_max_height := 1.85
@export var mantle_duration := 0.32
@export var mantle_min_normal_y := 0.75
@export var chest_ray_y := 1.15
@export var chest_ray_length := 0.75
@export var ledge_ray_forward := 0.75
@export var ledge_ray_y := 2.10
@export var ledge_ray_length := 1.35

@export_group("Camera")
@export var mouse_sensitivity := 0.0022
@export var capture_mouse := true
@export var base_fov := 75.0
@export var sprint_fov := 78.5
@export var tac_sprint_fov := 81.5
@export var fov_lerp_speed := 8.0
@export var strafe_roll_deg := 1.6
@export var roll_lerp_speed := 8.0
@export var bob_amount := 0.045
@export var bob_sway := 0.03
## Metres travelled per footstep at full speed.
@export var stride_length := 1.24
@export var land_dip_y := -0.08
## Landing nod (applied as a downward pitch on CameraTiltNode).
@export var land_dip_pitch_deg := 2.2
## Impact speed (m/s) that gives the full landing dip.
@export var land_impact_ref := 7.0
## Head/roll recovery speed right after a slide-cancel.
@export var cancel_recover_speed := 26.0

var state: MoveState = MoveState.IDLE
var tuning: BodycamMovementTuning = BodycamMovementTuning.new()

var head_pivot: Node3D
var camera_tilt: Node3D
var camera: Camera3D
var ceiling_check: ShapeCast3D
var chest_ray: RayCast3D
var ledge_ray: RayCast3D
var collision: CollisionShape3D

var _capsule: CapsuleShape3D
var _time := 0.0
var _pitch := 0.0

# Input snapshot for this physics tick
var _move_input := Vector2.ZERO
var _sprint_held := false
var _sprint_pressed := false
var _jump_held := false
var _jump_pressed := false
var _crouch_held := false
var _crouch_pressed := false

var _coyote_left := 0.0
var _jump_buffer_left := 0.0

var _tac_active := false
var _tac_left := 0.0
var _tac_recharge_left := 0.0
var _last_sprint_press := -100.0
var _tac_request := false

var _slide_dir := Vector3.FORWARD
var _slide_speed := 0.0
var _slide_on_flat := false
var _slide_decay_rate := 0.0
var _crouch_latched := false
var _crouch_block_until_release := false
var _cancel_recover_left := 0.0
var _takeoff_h_speed := 0.0

var _mantle_tween: Tween

var _roll_deg := 0.0
var _step_phase := 0.0
var _bob_weight := 0.0
var _dip_strength := 0.0
var _dip_time := 10.0

const _DEFAULT_KEYS := {
	"move_forward": [KEY_W],
	"move_back": [KEY_S],
	"move_left": [KEY_A],
	"move_right": [KEY_D],
	"sprint": [KEY_SHIFT],
	"jump": [KEY_SPACE],
	"crouch": [KEY_C, KEY_CTRL],
}


# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------
func _ready() -> void:
	_ensure_input_actions()
	_ensure_nodes()
	floor_snap_length = 0.35
	if capture_mouse and DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _ensure_input_actions() -> void:
	for action: String in _DEFAULT_KEYS:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action)
		var keys: Array = _DEFAULT_KEYS[action]
		for k: int in keys:
			var ev := InputEventKey.new()
			ev.physical_keycode = k as Key
			InputMap.action_add_event(action, ev)


func _child(parent: Node, child_name: String, fallback: Node) -> Node:
	var existing := parent.get_node_or_null(child_name)
	if existing != null:
		fallback.free()
		return existing
	fallback.name = child_name
	parent.add_child(fallback)
	return fallback


func _ensure_nodes() -> void:
	collision = _child(self, "CollisionShape3D", CollisionShape3D.new()) as CollisionShape3D
	var cap := collision.shape as CapsuleShape3D
	_capsule = CapsuleShape3D.new() if cap == null else cap.duplicate() as CapsuleShape3D
	_capsule.radius = capsule_radius
	_capsule.height = stand_height
	collision.shape = _capsule
	collision.position = Vector3(0.0, stand_height * 0.5, 0.0)

	head_pivot = _child(self, "HeadPivot", Node3D.new()) as Node3D
	head_pivot.position = Vector3(0.0, head_stand_y, 0.0)
	camera_tilt = _child(head_pivot, "CameraTiltNode", Node3D.new()) as Node3D
	camera = _child(camera_tilt, "MainCamera", Camera3D.new()) as Camera3D
	camera.fov = base_fov
	camera.current = true

	# Sweeps from inside the crouched capsule up to standing height.
	ceiling_check = _child(self, "CeilingCheck", ShapeCast3D.new()) as ShapeCast3D
	if ceiling_check.shape == null:
		var cyl := CylinderShape3D.new()
		cyl.radius = 0.36
		cyl.height = 0.80
		ceiling_check.shape = cyl
	var cyl_h := 0.80
	var cyl_shape := ceiling_check.shape as CylinderShape3D
	if cyl_shape != null:
		cyl_h = cyl_shape.height
	ceiling_check.position = Vector3(0.0, crouch_height - cyl_h * 0.5, 0.0)
	ceiling_check.target_position = Vector3(0.0, stand_height - crouch_height - 0.02, 0.0)
	ceiling_check.enabled = false
	ceiling_check.add_exception(self)

	chest_ray = _child(self, "MantleChestRay", RayCast3D.new()) as RayCast3D
	chest_ray.position = Vector3(0.0, chest_ray_y, 0.0)
	chest_ray.target_position = Vector3(0.0, 0.0, -chest_ray_length)
	chest_ray.enabled = false
	chest_ray.add_exception(self)

	ledge_ray = _child(self, "MantleLedgeRay", RayCast3D.new()) as RayCast3D
	ledge_ray.position = Vector3(0.0, ledge_ray_y, -ledge_ray_forward)
	ledge_ray.target_position = Vector3(0.0, -ledge_ray_length, 0.0)
	ledge_ray.enabled = false
	ledge_ray.add_exception(self)


## Puts the body somewhere new and clears all movement state (tests, respawns).
func reset_movement(pos: Vector3, yaw: float = 0.0) -> void:
	if _mantle_tween != null and _mantle_tween.is_valid():
		_mantle_tween.kill()
	global_position = pos
	rotation = Vector3(0.0, yaw, 0.0)
	velocity = Vector3.ZERO
	if _tac_active:
		_end_tac()
	_tac_recharge_left = 0.0
	_last_sprint_press = -100.0
	_crouch_latched = false
	_crouch_block_until_release = false
	_jump_buffer_left = 0.0
	_coyote_left = 0.0
	_takeoff_h_speed = 0.0
	_set_state(MoveState.IDLE)


# ---------------------------------------------------------------------------
# Main loop
# ---------------------------------------------------------------------------
func _unhandled_input(event: InputEvent) -> void:
	var mm := event as InputEventMouseMotion
	if mm == null or Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return
	rotate_y(-mm.relative.x * mouse_sensitivity)
	_pitch = clampf(_pitch - mm.relative.y * mouse_sensitivity, deg_to_rad(-89.0), deg_to_rad(89.0))
	head_pivot.rotation.x = _pitch


func _physics_process(delta: float) -> void:
	_time += delta
	_read_input()
	_update_timers(delta)

	if state == MoveState.MANTLE:
		_update_body_shape(delta)
		_update_camera(delta)
		return

	var on_floor := is_on_floor()
	if on_floor:
		_takeoff_h_speed = maxf(_h_speed(), walk_speed * 0.65)
		_update_ground_state(delta)
	else:
		_set_state(MoveState.AIR)
	_tac_request = false

	match state:
		MoveState.SLIDE:
			pass  # velocity set in _update_slide
		MoveState.AIR:
			_air_move(delta)
		MoveState.SPRINT:
			_ground_move(sprint_speed, delta)
		MoveState.TAC_SPRINT:
			_ground_move(tac_sprint_speed, delta)
		MoveState.CROUCH:
			_ground_move(crouch_speed, delta)
		_:
			_ground_move(walk_speed, delta)

	_try_jump(on_floor)
	if _try_mantle(on_floor):
		_update_body_shape(delta)
		_update_camera(delta)
		return

	if not on_floor:
		velocity.y -= gravity * delta
	var pre_vy := velocity.y
	move_and_slide()

	if is_on_floor():
		if not on_floor:
			_on_landed(maxf(-pre_vy, 0.0))
		_coyote_left = coyote_time
	else:
		_coyote_left = maxf(_coyote_left - delta, 0.0)

	_update_body_shape(delta)
	_update_camera(delta)


func _read_input() -> void:
	_move_input = Input.get_vector("move_left", "move_right", "move_back", "move_forward")
	var sprint := Input.is_action_pressed("sprint")
	var jump := Input.is_action_pressed("jump")
	var crouch := Input.is_action_pressed("crouch")
	_sprint_pressed = sprint and not _sprint_held
	_jump_pressed = jump and not _jump_held
	_crouch_pressed = crouch and not _crouch_held
	_sprint_held = sprint
	_jump_held = jump
	_crouch_held = crouch


func _update_timers(delta: float) -> void:
	_jump_buffer_left = maxf(_jump_buffer_left - delta, 0.0)
	if _jump_pressed:
		_jump_buffer_left = jump_buffer_time
	_cancel_recover_left = maxf(_cancel_recover_left - delta, 0.0)
	_dip_time += delta

	if _tac_active:
		_tac_left -= delta
		if _tac_left <= 0.0:
			_end_tac()
	else:
		_tac_recharge_left = maxf(_tac_recharge_left - delta, 0.0)

	if _sprint_pressed:
		if _time - _last_sprint_press <= double_tap_window and not _tac_active and _tac_recharge_left <= 0.0:
			_tac_request = true
			_last_sprint_press = -100.0
		else:
			_last_sprint_press = _time


# ---------------------------------------------------------------------------
# State machine
# ---------------------------------------------------------------------------
func _set_state(next: MoveState) -> void:
	if next == state:
		return
	var prev := state
	state = next
	state_changed.emit(prev, next)


func _update_ground_state(delta: float) -> void:
	if state == MoveState.SLIDE:
		if _jump_pressed:
			_slide_cancel()
		else:
			_update_slide(delta)
		return

	if not _crouch_held:
		_crouch_block_until_release = false

	var crouch_trigger := _crouch_pressed or (state == MoveState.AIR and _crouch_held and not _crouch_block_until_release)
	if crouch_trigger and _h_speed() > slide_min_speed:
		_start_slide()
		return

	if _crouch_latched and (_sprint_pressed or _jump_pressed or _crouch_pressed):
		_crouch_latched = false
		if _jump_pressed:
			_jump_buffer_left = 0.0  # jump from a post-slide crouch just stands up

	var want_crouch := (_crouch_held and not _crouch_block_until_release) or _crouch_latched
	if not want_crouch and _is_lowered() and not _can_stand():
		want_crouch = true

	if want_crouch:
		if _tac_active:
			_end_tac()
		_set_state(MoveState.CROUCH)
	elif _sprint_allowed():
		if _tac_request and not _tac_active:
			_start_tac()
		_set_state(MoveState.TAC_SPRINT if _tac_active else MoveState.SPRINT)
	else:
		if _tac_active:
			_end_tac()
		_set_state(MoveState.WALK if _move_input.length() > 0.1 else MoveState.IDLE)


func _sprint_allowed() -> bool:
	if not _sprint_held or _move_input.length() < 0.2:
		return false
	var angle := absf(atan2(_move_input.x, _move_input.y))
	return angle <= deg_to_rad(sprint_max_angle_deg) + 0.001


func _start_tac() -> void:
	_tac_active = true
	_tac_left = tac_sprint_duration
	tac_sprint_changed.emit(true)


func _end_tac() -> void:
	if not _tac_active:
		return
	_tac_active = false
	_tac_left = 0.0
	_tac_recharge_left = tac_sprint_recharge
	tac_sprint_changed.emit(false)


# ---------------------------------------------------------------------------
# Movement
# ---------------------------------------------------------------------------
func _flat_forward() -> Vector3:
	var f := -global_basis.z
	f.y = 0.0
	return f.normalized()


func _wish_dir() -> Vector3:
	var right := global_basis.x
	right.y = 0.0
	var w := right.normalized() * _move_input.x + _flat_forward() * _move_input.y
	return w.limit_length(1.0)


func _h_speed() -> float:
	return Vector2(velocity.x, velocity.z).length()


func _ground_move(target_speed: float, delta: float) -> void:
	var wish := _wish_dir()
	var hv := Vector3(velocity.x, 0.0, velocity.z)
	var is_sp := state == MoveState.SPRINT or state == MoveState.TAC_SPRINT
	tuning.ground_accel = ground_accel
	tuning.ground_decel = ground_friction
	var eff_speed := target_speed * tuning.directional_multiplier(Vector2(_move_input.x, -_move_input.y), is_sp)
	hv = tuning.step_ground_velocity(hv, wish * eff_speed, wish.length_squared() > 0.0001, delta, is_sp, 1.0)
	velocity.x = hv.x
	velocity.z = hv.z


## Realistic ballistic air control: mild trajectory tweak capped at takeoff speed.
func _air_move(delta: float) -> void:
	var wish := _wish_dir()
	if wish.length_squared() < 0.0001:
		return
	var wish_dir := wish.normalized()
	var hv := Vector3(velocity.x, 0.0, velocity.z)
	var cap: float = maxf(_takeoff_h_speed, walk_speed * 0.65)
	hv += wish_dir * (air_control_accel * delta)
	if hv.length() > cap:
		hv = hv.normalized() * cap
	velocity.x = hv.x
	velocity.z = hv.z


func _try_jump(on_floor: bool) -> void:
	if _jump_buffer_left <= 0.0:
		return
	if state == MoveState.SLIDE or state == MoveState.MANTLE:
		return
	if not on_floor and _coyote_left <= 0.0:
		return
	_takeoff_h_speed = maxf(_h_speed(), walk_speed * 0.65)
	velocity.y = jump_velocity
	_jump_buffer_left = 0.0
	_coyote_left = 0.0
	_set_state(MoveState.AIR)


# ---------------------------------------------------------------------------
# Slide
# ---------------------------------------------------------------------------
func _start_slide() -> void:
	if _tac_active:
		_end_tac()
	var hv := Vector3(velocity.x, 0.0, velocity.z)
	_slide_dir = hv.normalized() if hv.length_squared() > 0.01 else _flat_forward()
	_slide_speed = minf(hv.length() + slide_boost, slide_max_speed)
	_slide_on_flat = false
	_crouch_latched = false
	velocity.x = _slide_dir.x * _slide_speed
	velocity.z = _slide_dir.z * _slide_speed
	_set_state(MoveState.SLIDE)


func _update_slide(delta: float) -> void:
	var n := get_floor_normal()
	var slope_sin := Vector2(n.x, n.z).length()
	var align := 0.0
	if slope_sin > sin(deg_to_rad(slide_min_slope_deg)):
		align = _slide_dir.dot(Vector3(n.x, 0.0, n.z).normalized())

	if align > 0.25:
		# Downhill: gravity along the slope feeds the slide up to the cap.
		_slide_on_flat = false
		if _slide_speed < slide_max_speed:
			_slide_speed = minf(_slide_speed + gravity * slope_sin * align * delta, slide_max_speed)
	else:
		if not _slide_on_flat:
			_slide_on_flat = true
			_slide_decay_rate = maxf(_slide_speed - crouch_speed, 0.0) / slide_decay_time
		var uphill_drag := 0.0
		if align < -0.25:
			uphill_drag = gravity * slope_sin * -align
		_slide_speed -= (_slide_decay_rate + uphill_drag) * delta

	var wish := _wish_dir()
	if wish.length_squared() > 0.0001:
		_slide_dir = (_slide_dir + wish * slide_steer * delta).normalized()

	if _slide_speed <= crouch_speed + 0.001:
		_slide_speed = crouch_speed
		_crouch_latched = true
		_crouch_block_until_release = _crouch_held
		_set_state(MoveState.CROUCH)
	velocity.x = _slide_dir.x * _slide_speed
	velocity.z = _slide_dir.z * _slide_speed


func _slide_cancel() -> void:
	_jump_buffer_left = 0.0
	_crouch_block_until_release = _crouch_held
	_cancel_recover_left = 0.25
	if not _can_stand():
		_crouch_latched = true
		_set_state(MoveState.CROUCH)
	elif _sprint_allowed():
		_set_state(MoveState.SPRINT)
	else:
		_set_state(MoveState.WALK if _move_input.length() > 0.1 else MoveState.IDLE)


# ---------------------------------------------------------------------------
# Crouch / ceiling
# ---------------------------------------------------------------------------
func _is_lowered() -> bool:
	return _capsule.height < stand_height - 0.02


func _can_stand() -> bool:
	ceiling_check.force_shapecast_update()
	return not ceiling_check.is_colliding()


func _update_body_shape(delta: float) -> void:
	var lowered := state == MoveState.CROUCH or state == MoveState.SLIDE
	if state == MoveState.AIR and _crouch_held:
		lowered = true
	if state == MoveState.MANTLE:
		lowered = _is_lowered()
	if not lowered and _is_lowered() and not _can_stand():
		lowered = true

	var target_h := crouch_height if lowered else stand_height
	var h := lerpf(_capsule.height, target_h, _smooth(crouch_lerp_speed, delta))
	if absf(h - target_h) < 0.001:
		h = target_h
	_capsule.height = maxf(h, capsule_radius * 2.0)
	collision.position.y = _capsule.height * 0.5

	var head_speed := cancel_recover_speed if _cancel_recover_left > 0.0 else crouch_lerp_speed
	var head_target := head_crouch_y if lowered else head_stand_y
	head_pivot.position.y = lerpf(head_pivot.position.y, head_target, _smooth(head_speed, delta))


# ---------------------------------------------------------------------------
# Mantle
# ---------------------------------------------------------------------------
func _try_mantle(on_floor: bool) -> bool:
	if _move_input.y < 0.5:
		return false
	var sprinting := state == MoveState.SPRINT or state == MoveState.TAC_SPRINT
	if on_floor and not sprinting:
		return false
	if on_floor == false and state != MoveState.AIR:
		return false

	chest_ray.force_raycast_update()
	if not chest_ray.is_colliding():
		return false
	var fwd := _flat_forward()
	if chest_ray.get_collision_normal().dot(fwd) > -0.5:
		return false
	var chest_dist := (chest_ray.get_collision_point() - chest_ray.global_position).dot(fwd)

	# Probe just past the wall face so a wall right at the ray tip still works.
	ledge_ray.position.z = -maxf(ledge_ray_forward, chest_dist + 0.15)
	ledge_ray.force_raycast_update()
	var hit := ledge_ray.is_colliding()
	var top := ledge_ray.get_collision_point()
	var top_normal := ledge_ray.get_collision_normal()
	ledge_ray.position.z = -ledge_ray_forward
	if not hit or top_normal.y <= mantle_min_normal_y:
		return false
	var ledge_h := top.y - global_position.y
	if ledge_h < mantle_min_height or ledge_h > mantle_max_height:
		return false

	var target := global_position + fwd * (chest_dist + capsule_radius + 0.1)
	target.y = top.y + 0.02
	if not _space_free(target):
		return false
	_start_mantle(target)
	return true


func _space_free(feet: Vector3) -> bool:
	var probe := CapsuleShape3D.new()
	probe.radius = capsule_radius - 0.02
	probe.height = crouch_height - 0.04
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = probe
	q.transform = Transform3D(Basis(), feet + Vector3(0.0, crouch_height * 0.5 + 0.03, 0.0))
	q.collision_mask = collision_mask
	q.exclude = [get_rid()]
	return get_world_3d().direct_space_state.intersect_shape(q, 1).is_empty()


func _start_mantle(target: Vector3) -> void:
	if _tac_active:
		_end_tac()
	_set_state(MoveState.MANTLE)
	velocity = Vector3.ZERO
	var up_pos := Vector3(global_position.x, target.y, global_position.z)
	_mantle_tween = create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	_mantle_tween.tween_property(self, "global_position", up_pos, mantle_duration * 0.6) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_mantle_tween.tween_property(self, "global_position", target, mantle_duration * 0.4) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)
	_mantle_tween.finished.connect(_on_mantle_finished)


func _on_mantle_finished() -> void:
	velocity = Vector3.ZERO
	apply_floor_snap()
	_set_state(MoveState.IDLE)


# ---------------------------------------------------------------------------
# Camera feel
# ---------------------------------------------------------------------------
func _smooth(speed: float, delta: float) -> float:
	return 1.0 - exp(-speed * delta)


func _on_landed(impact_speed: float) -> void:
	landed.emit(impact_speed)
	_dip_strength = clampf(impact_speed / land_impact_ref, 0.0, 1.0)
	_dip_time = 0.0
	if impact_speed > 1.5:
		footstep_triggered.emit(clampf(impact_speed / land_impact_ref, 0.3, 1.5))


## 0..1 dip: quick drop over 60 ms, then exponential recovery.
func _dip_value() -> float:
	if _dip_strength <= 0.0:
		return 0.0
	const DOWN_T := 0.06
	if _dip_time < DOWN_T:
		return _dip_strength * (_dip_time / DOWN_T)
	return _dip_strength * exp(-(_dip_time - DOWN_T) * 9.0)


func _update_camera(delta: float) -> void:
	var target_fov := base_fov
	if state == MoveState.SPRINT:
		target_fov = sprint_fov
	elif state == MoveState.TAC_SPRINT:
		target_fov = tac_sprint_fov
	elif state == MoveState.SLIDE:
		target_fov = base_fov + 4.5
	camera.fov = lerpf(camera.fov, target_fov, _smooth(fov_lerp_speed, delta))

	var roll_target := -_move_input.x * strafe_roll_deg
	if state == MoveState.SLIDE:
		roll_target = slide_roll_deg
	elif state == MoveState.MANTLE:
		roll_target = 0.0
	var roll_speed := cancel_recover_speed if _cancel_recover_left > 0.0 else roll_lerp_speed
	_roll_deg = lerpf(_roll_deg, roll_target, _smooth(roll_speed, delta))

	# Footstep bob, scaled by horizontal speed
	var hs := _h_speed()
	var stepping := is_on_floor() and hs > 0.3 and (state == MoveState.WALK or state == MoveState.SPRINT \
		or state == MoveState.TAC_SPRINT or state == MoveState.CROUCH)
	var weight_target := clampf(hs / sprint_speed, 0.0, 1.25) if stepping else 0.0
	_bob_weight = lerpf(_bob_weight, weight_target, _smooth(10.0, delta))
	if stepping:
		var prev_phase := _step_phase
		_step_phase += hs / stride_length * delta
		if floorf(_step_phase) != floorf(prev_phase):
			var intensity := clampf(hs / sprint_speed, 0.2, 1.3)
			if state == MoveState.CROUCH:
				intensity *= 0.5
			footstep_triggered.emit(intensity)
	var s := sin(_step_phase * PI)
	var bob_y := -bob_amount * _bob_weight * (1.0 - absf(s))
	var bob_x := cos(_step_phase * PI) * bob_sway * _bob_weight

	var dip := _dip_value()
	camera_tilt.position = Vector3(bob_x, bob_y + land_dip_y * dip, 0.0)
	camera_tilt.rotation = Vector3(deg_to_rad(-land_dip_pitch_deg * dip), 0.0, deg_to_rad(_roll_deg))


# ---------------------------------------------------------------------------
# Read-only helpers for HUDs / tests
# ---------------------------------------------------------------------------
func get_state_name() -> String:
	var names: Array = MoveState.keys()
	return str(names[state])


func get_horizontal_speed() -> float:
	return _h_speed()


func is_tac_sprint_ready() -> bool:
	return not _tac_active and _tac_recharge_left <= 0.0

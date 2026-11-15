class_name BodycamMovementTuning
extends Resource
## Movement numbers for the bodycam feel. One shared resource so the player
## controller, the standalone TacticalPlayerMovement and the rigs read the
## same values.

enum LookState { DEFAULT, TAC_SPRINT, SLIDE, PRONE, DIVE }

@export_group("Ground")
## m/s^2 toward the wished velocity while walking or strafing.
@export var ground_accel: float = 17.5
## m/s^2 when building up speed into sprint or tactical sprint.
@export var sprint_accel: float = 13.5
## m/s^2 toward zero with no move input (planted boot braking).
@export var ground_decel: float = 22.0
## m/s^2 when reversing direction against current momentum (foot-plant pivot).
@export var pivot_decel: float = 28.5

@export_group("Directional Gait")
@export var strafe_speed_mult: float = 0.84
@export var backward_speed_mult: float = 0.70
@export var diagonal_sprint_mult: float = 0.92

@export_group("Look")
@export var yaw_sens_default: float = 1.0
@export var yaw_sens_tac_sprint: float = 0.82
@export var yaw_sens_slide: float = 0.65
@export var yaw_sens_prone: float = 0.72
@export var yaw_sens_dive: float = 0.48

@export_group("Footstep impulse")
@export var step_scale_walk: float = 1.0
@export var step_scale_sprint: float = 1.55
@export var step_scale_tac_sprint: float = 2.15


## Directional gait speed factor from local move input (x = right, -y = forward).
func directional_multiplier(local_input: Vector2, sprinting: bool = false) -> float:
	if local_input.length_squared() < 0.001:
		return 1.0
	var n: Vector2 = local_input.normalized()
	if sprinting:
		var ang: float = absf(atan2(n.x, -n.y))
		var t: float = clampf(ang / deg_to_rad(45.0), 0.0, 1.0)
		return lerpf(1.0, diagonal_sprint_mult, t)
	if n.y <= 0.0:
		return lerpf(1.0, strafe_speed_mult, absf(n.x))
	return lerpf(strafe_speed_mult, backward_speed_mult, clampf(n.y, 0.0, 1.0))


## Horizontal (yaw) mouse multiplier for a movement state. Pitch stays 1.0.
func yaw_multiplier(state: LookState) -> float:
	match state:
		LookState.TAC_SPRINT:
			return yaw_sens_tac_sprint
		LookState.SLIDE:
			return yaw_sens_slide
		LookState.PRONE:
			return yaw_sens_prone
		LookState.DIVE:
			return yaw_sens_dive
	return yaw_sens_default


## Convenience for controllers that track flags instead of an enum.
func yaw_multiplier_for(is_tac_sprinting: bool, is_sliding: bool, is_prone: bool = false, is_diving: bool = false) -> float:
	if is_diving:
		return yaw_sens_dive
	if is_sliding:
		return yaw_sens_slide
	if is_prone:
		return yaw_sens_prone
	if is_tac_sprinting:
		return yaw_sens_tac_sprint
	return yaw_sens_default


## Ground velocity step: foot-plant braking on reversals, progressive stride accel,
## organic ease-in/out at speed targets, and weapon-mass inertia scaling.
func step_ground_velocity(current: Vector3, wish: Vector3, has_input: bool, delta: float, sprinting: bool = false, mass_scale: float = 1.0) -> Vector3:
	var inv_mass: float = 1.0 / clampf(mass_scale, 0.75, 1.35)
	if not has_input:
		var linear_stop: Vector3 = current.move_toward(Vector3.ZERO, ground_decel * inv_mass * delta)
		var speed: float = current.length()
		if speed < 0.9:
			var exp_stop: Vector3 = current.lerp(Vector3.ZERO, 1.0 - exp(-18.0 * inv_mass * delta))
			var blend: float = clampf((0.9 - speed) / 0.9, 0.0, 1.0)
			return linear_stop.lerp(exp_stop, blend)
		return linear_stop
	var rate: float = ground_accel
	var pivoting: bool = current.length_squared() > 2.25 and wish.length_squared() > 0.001 and current.normalized().dot(wish.normalized()) < -0.15
	if pivoting:
		rate = pivot_decel
	elif sprinting and wish.length() > current.length():
		rate = sprint_accel
	var linear: Vector3 = current.move_toward(wish, rate * inv_mass * delta)
	var diff_len: float = (wish - current).length()
	if not pivoting and diff_len < 0.85:
		var exp_approach: Vector3 = current.lerp(wish, 1.0 - exp(-(rate * 1.35) * inv_mass * delta))
		var blend: float = clampf((0.85 - diff_len) / 0.85, 0.0, 1.0)
		return linear.lerp(exp_approach, blend)
	return linear

class_name BodycamMovementTuning
extends Resource
## Movement numbers for the bodycam feel. One shared resource so the player
## controller, the standalone TacticalPlayerMovement and the rigs read the
## same values.

enum LookState { DEFAULT, TAC_SPRINT, SLIDE }

@export_group("Ground")
## m/s^2 toward the wished velocity while there is move input.
@export var ground_accel: float = 24.0
## m/s^2 toward zero with no move input.
@export var ground_decel: float = 32.0

@export_group("Look")
@export var yaw_sens_default: float = 1.0
@export var yaw_sens_tac_sprint: float = 0.82
@export var yaw_sens_slide: float = 0.65

@export_group("Footstep impulse")
@export var step_scale_walk: float = 1.0
@export var step_scale_tac_sprint: float = 2.2


## Horizontal (yaw) mouse multiplier for a movement state. Pitch stays 1.0.
func yaw_multiplier(state: LookState) -> float:
	match state:
		LookState.TAC_SPRINT:
			return yaw_sens_tac_sprint
		LookState.SLIDE:
			return yaw_sens_slide
	return yaw_sens_default


## Convenience for controllers that track flags instead of an enum.
func yaw_multiplier_for(is_tac_sprinting: bool, is_sliding: bool) -> float:
	if is_sliding:
		return yaw_sens_slide
	if is_tac_sprinting:
		return yaw_sens_tac_sprint
	return yaw_sens_default


## Ground velocity step: accelerate toward `wish` with input, decelerate without.
func step_ground_velocity(current: Vector3, wish: Vector3, has_input: bool, delta: float) -> Vector3:
	if has_input:
		return current.move_toward(wish, ground_accel * delta)
	return current.move_toward(Vector3.ZERO, ground_decel * delta)

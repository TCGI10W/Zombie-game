class_name Spring3D
extends Resource
## Damped 3D Hooke spring:  a = -stiffness * (position - target) - damping * velocity
##
## Integrated with the exact closed-form solution of the damped harmonic
## oscillator, so a step of any length (10 FPS hitch, 0.5 s stall) is
## unconditionally stable: the spring can never gain energy or explode.
## All three axes share the same coefficients, so the solution is applied to
## the whole Vector3 at once. Units are whatever you feed it (metres, degrees).

## Spring constant k (1/s^2). Natural frequency = sqrt(stiffness) rad/s.
@export_range(0.0, 5000.0, 0.1) var stiffness: float = 200.0
## Velocity damping c (1/s). Critical damping = 2 * sqrt(stiffness).
@export_range(0.0, 500.0, 0.1) var damping: float = 24.0

## Current displacement. Read it, or call update() which returns it.
var position: Vector3 = Vector3.ZERO
var velocity: Vector3 = Vector3.ZERO
## Rest point the spring pulls toward (zero for a plain Hooke spring).
var target: Vector3 = Vector3.ZERO

const _MIN_STIFFNESS := 0.0001
const _CRITICAL_EPS := 0.0001


func _init(p_stiffness: float = 200.0, p_damping: float = 24.0) -> void:
	stiffness = p_stiffness
	damping = p_damping


## Instantly adds velocity (unit mass, so force * 1 s == velocity change).
func impulse(force: Vector3) -> void:
	velocity += force


## Impulse sized so that, from rest, the spring peaks at exactly `displacement`.
func kick(displacement: Vector3) -> void:
	var gain: float = get_peak_gain()
	if gain > 0.000001:
		velocity += displacement / gain


## Advances the spring by `delta` seconds and returns the new position.
func update(delta: float) -> Vector3:
	if delta <= 0.0:
		return position
	var k: float = maxf(stiffness, _MIN_STIFFNESS)
	var c: float = maxf(damping, 0.0)
	var w0: float = sqrt(k)
	var zeta: float = c / (2.0 * w0)
	var x0: Vector3 = position - target
	var v0: Vector3 = velocity
	var t: float = delta
	var x: Vector3
	var v: Vector3
	if zeta < 1.0 - _CRITICAL_EPS:
		# Under-damped.
		var a: float = zeta * w0
		var wd: float = w0 * sqrt(1.0 - zeta * zeta)
		var e: float = exp(-a * t)
		var cs: float = cos(wd * t)
		var sn: float = sin(wd * t)
		x = e * (x0 * cs + (v0 + x0 * a) * (sn / wd))
		v = e * (v0 * cs - (v0 * a + x0 * k) * (sn / wd))
	elif zeta > 1.0 + _CRITICAL_EPS:
		# Over-damped.
		var a2: float = zeta * w0
		var s: float = w0 * sqrt(zeta * zeta - 1.0)
		var r1: float = -a2 + s
		var r2: float = -a2 - s
		var c1: Vector3 = (v0 - x0 * r2) / (r1 - r2)
		var c2: Vector3 = (x0 * r1 - v0) / (r1 - r2)
		var e1: float = exp(r1 * t)
		var e2: float = exp(r2 * t)
		x = c1 * e1 + c2 * e2
		v = c1 * (r1 * e1) + c2 * (r2 * e2)
	else:
		# Critically damped.
		var e3: float = exp(-w0 * t)
		var b: Vector3 = v0 + x0 * w0
		x = e3 * (x0 + b * t)
		v = e3 * (v0 - b * (w0 * t))
	position = target + x
	velocity = v
	return position


## Peak displacement reached from rest after a unit impulse.
func get_peak_gain() -> float:
	var k: float = maxf(stiffness, _MIN_STIFFNESS)
	var c: float = maxf(damping, 0.0)
	var w0: float = sqrt(k)
	var zeta: float = c / (2.0 * w0)
	if zeta < 1.0 - _CRITICAL_EPS:
		var a: float = zeta * w0
		var wd: float = w0 * sqrt(1.0 - zeta * zeta)
		var t_peak: float = atan2(wd, a) / wd
		return exp(-a * t_peak) / w0
	if zeta > 1.0 + _CRITICAL_EPS:
		var a2: float = zeta * w0
		var s: float = w0 * sqrt(zeta * zeta - 1.0)
		var r1: float = -a2 + s
		var r2: float = -a2 - s
		var t2: float = log(r2 / r1) / (r1 - r2)
		return (exp(r1 * t2) - exp(r2 * t2)) / (r1 - r2)
	return 1.0 / (w0 * exp(1.0))


func is_settled(epsilon: float = 0.0001) -> bool:
	return (position - target).length() < epsilon and velocity.length() < epsilon


func reset(to: Vector3 = Vector3.ZERO) -> void:
	position = to
	target = to
	velocity = Vector3.ZERO

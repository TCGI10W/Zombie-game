class_name HealthComponent
extends Node
## Minimal health pool used by the combat/ballistics module.
##
## HitboxComponent areas find the nearest HealthComponent among their ancestors
## (or the ancestors' direct children) and forward ballistic hits here.
## If the owning node (this node's parent) implements
## `apply_ragdoll_impulse(impulse: Vector3, point: Vector3)`, the death impulse
## is forwarded to it so a ragdoll can be launched.

signal damaged(amount: float, is_headshot: bool, hit_point: Vector3, impulse: Vector3)
signal died(is_headshot: bool, hit_point: Vector3, impulse: Vector3)

@export var max_health: float = 100.0

var health: float = 100.0
var is_dead: bool = false
var last_impulse: Vector3 = Vector3.ZERO
var last_hit_point: Vector3 = Vector3.ZERO
var last_was_headshot: bool = false


func _ready() -> void:
	health = max_health


func get_health_ratio() -> float:
	if max_health <= 0.0:
		return 0.0
	return clampf(health / max_health, 0.0, 1.0)


## Returns true if this hit killed the owner.
func take_ballistic_damage(amount: float, is_headshot: bool, hit_point: Vector3,
		impulse: Vector3, _is_wallbang: bool = false) -> bool:
	if is_dead or amount <= 0.0:
		return false
	health = maxf(0.0, health - amount)
	last_impulse = impulse
	last_hit_point = hit_point
	last_was_headshot = is_headshot
	damaged.emit(amount, is_headshot, hit_point, impulse)
	if health <= 0.0:
		is_dead = true
		var host: Node = get_parent()
		if host != null and host.has_method("apply_ragdoll_impulse"):
			host.call("apply_ragdoll_impulse", impulse, hit_point)
		died.emit(is_headshot, hit_point, impulse)
		return true
	return false


func revive() -> void:
	is_dead = false
	health = max_health
	last_impulse = Vector3.ZERO

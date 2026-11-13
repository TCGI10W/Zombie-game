class_name HitboxComponent
extends Area3D
## Per-bone hurtbox. Place under a BoneAttachment3D with a CollisionShape3D child.
##
## BallisticsManager calls apply_ballistic_hit(); the zone multiplier is applied
## here and the result is sent to the owning HealthComponent together with an
## is-headshot flag and a ragdoll impulse.

enum HitZone { HEAD, UPPER_TORSO, LOWER_TORSO, LIMB }

const ZONE_MULTIPLIERS: Dictionary = {
	HitZone.HEAD: 2.1,
	HitZone.UPPER_TORSO: 1.15,
	HitZone.LOWER_TORSO: 1.0,
	HitZone.LIMB: 0.85,
}

## Same layer as the game's HitboxRig.HITBOX_LAYER (64) so bullet masks line up.
const DEFAULT_HITBOX_LAYER: int = 64

@export var zone: HitZone = HitZone.UPPER_TORSO
## Optional explicit link; otherwise the nearest HealthComponent up the tree is used.
@export var health_path: NodePath
## Ragdoll impulse per point of final damage (N·s).
@export var impulse_per_damage: float = 0.12

var _health: HealthComponent = null


func _ready() -> void:
	collision_layer = DEFAULT_HITBOX_LAYER
	collision_mask = 0
	monitoring = false
	monitorable = true
	_health = _find_health()


static func zone_multiplier(z: int) -> float:
	var m: float = ZONE_MULTIPLIERS.get(z, 1.0)
	return m


## Maps the game's HitboxRig zone names ("head", "torso", "pelvis", "arm_l", "leg_r",
## "weakpoint", ...) onto HitZone, so both hit systems share one vocabulary.
static func zone_from_name(zone_name: String) -> HitZone:
	if zone_name == "head" or zone_name == "weakpoint":
		return HitZone.HEAD
	if zone_name == "pelvis" or zone_name == "hips" or zone_name == "lower_torso":
		return HitZone.LOWER_TORSO
	if zone_name.begins_with("arm") or zone_name.begins_with("leg") or zone_name.begins_with("hand") or zone_name.begins_with("foot"):
		return HitZone.LIMB
	return HitZone.UPPER_TORSO


## Final multiplier for a zone. A weapon's own headshot multiplier (> 0) replaces the
## generic 2.1 head value, same rule the player's zombie hits use (weapon headshot_mult).
static func resolve_multiplier(z: int, weapon_headshot_mult: float = -1.0) -> float:
	if z == HitZone.HEAD and weapon_headshot_mult > 0.0:
		return weapon_headshot_mult
	return zone_multiplier(z)


func get_health_component() -> HealthComponent:
	if _health == null or not is_instance_valid(_health):
		_health = _find_health()
	return _health


## Applies zone multiplier and forwards to the HealthComponent.
## Returns { damage, headshot, killed, zone, impulse }.
func apply_ballistic_hit(base_damage: float, hit_point: Vector3, hit_normal: Vector3,
		impulse_dir: Vector3, is_wallbang: bool, weapon_headshot_mult: float = -1.0) -> Dictionary:
	var final_damage: float = base_damage * resolve_multiplier(zone, weapon_headshot_mult)
	var is_headshot: bool = zone == HitZone.HEAD
	var dir: Vector3 = impulse_dir
	if dir.length_squared() < 0.000001:
		dir = -hit_normal
	var impulse: Vector3 = dir.normalized() * final_damage * impulse_per_damage
	var killed: bool = false
	var hc: HealthComponent = get_health_component()
	if hc != null:
		killed = hc.take_ballistic_damage(final_damage, is_headshot, hit_point, impulse, is_wallbang)
	return {
		"damage": final_damage,
		"headshot": is_headshot,
		"killed": killed,
		"zone": zone,
		"impulse": impulse,
	}


func _find_health() -> HealthComponent:
	if not health_path.is_empty():
		var explicit: Node = get_node_or_null(health_path)
		if explicit is HealthComponent:
			return explicit as HealthComponent
	var n: Node = get_parent()
	while n != null:
		if n is HealthComponent:
			return n as HealthComponent
		for c in n.get_children():
			if c is HealthComponent:
				return c as HealthComponent
		n = n.get_parent()
	return null

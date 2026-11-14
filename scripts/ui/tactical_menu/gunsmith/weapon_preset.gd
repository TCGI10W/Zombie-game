class_name WeaponPreset
extends Resource
## A bench weapon: identity, base 3D scene (with Socket_* Marker3D hardpoints)
## and the attachment pool the gunsmith may fit onto it.

@export var weapon_name: String = ""
@export var weapon_class: String = ""
@export var base_scene: PackedScene

@export_range(0.0, 100.0) var base_damage: float = 50.0
@export_range(0.0, 100.0) var base_fire_rate: float = 50.0
@export_range(0.0, 100.0) var base_accuracy: float = 50.0
@export_range(0.0, 100.0) var base_range: float = 50.0
@export_range(0.0, 100.0) var base_handling: float = 50.0
@export_range(0.0, 100.0) var base_mobility: float = 50.0

@export var available_attachments: Array[AttachmentData] = []


func base_stats() -> Dictionary:
	return {
		"damage": base_damage,
		"fire_rate": base_fire_rate,
		"accuracy": base_accuracy,
		"range": base_range,
		"handling": base_handling,
		"mobility": base_mobility,
	}


func attachments_for(category: String) -> Array[AttachmentData]:
	var out: Array[AttachmentData] = []
	for a in available_attachments:
		if a.category == category:
			out.append(a)
	return out
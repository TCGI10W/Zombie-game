class_name AttachmentData
extends Resource
## One gunsmith attachment: a rail category, a 3D model and the stat trade-offs
## it applies to a WeaponPreset. Deltas are percentage points on the 0..100
## stat scale and stay within -25..+25.

const CATEGORIES: Array[String] = ["OPTIC", "MUZZLE", "BARREL", "GRIP", "MAG", "LASER", "AMMO", "LOAD"]

@export var id: String = ""
@export var display_name: String = ""
@export var category: String = "OPTIC"
@export var mesh_scene: PackedScene

@export_range(-25.0, 25.0) var damage_delta: float = 0.0
@export_range(-25.0, 25.0) var fire_rate_delta: float = 0.0
@export_range(-25.0, 25.0) var accuracy_delta: float = 0.0
@export_range(-25.0, 25.0) var range_delta: float = 0.0
@export_range(-25.0, 25.0) var handling_ads_delta: float = 0.0
@export_range(-25.0, 25.0) var mobility_delta: float = 0.0


func deltas() -> Dictionary:
	return {
		"damage": damage_delta,
		"fire_rate": fire_rate_delta,
		"accuracy": accuracy_delta,
		"range": range_delta,
		"handling": handling_ads_delta,
		"mobility": mobility_delta,
	}


## Short colored-card summary, e.g. {"gains": "+12 ACC  +8 RNG", "losses": "-6 ADS"}.
func summary() -> Dictionary:
	const SHORT := {"damage": "DMG", "fire_rate": "ROF", "accuracy": "ACC", "range": "RNG", "handling": "ADS", "mobility": "MOB"}
	var gains: Array[String] = []
	var losses: Array[String] = []
	for k in deltas():
		var v: float = deltas()[k]
		if v > 0.0:
			gains.append("+%d %s" % [int(v), SHORT[k]])
		elif v < 0.0:
			losses.append("%d %s" % [int(v), SHORT[k]])
	return {"gains": "  ".join(gains), "losses": "  ".join(losses)}
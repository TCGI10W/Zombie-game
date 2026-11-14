class_name GunsmithCatalog
extends RefCounted
## The bench weapon pool. One fully-kitted 5.56 preset for now; the gunsmith
## reads everything through WeaponPreset so more weapons can be added here.

static var _rifle: WeaponPreset
static var _presets: Dictionary = {}


## Live-loadout bench preset: real weapon stats plus the gameplay attachment
## pool, so gunsmith edits persist into the player's loadout.
static func preset_for(w_id: String) -> WeaponPreset:
	if _presets.has(w_id):
		return _presets[w_id]
	var wd: Dictionary = WeaponCatalog.WEAPONS.get(w_id, WeaponCatalog.WEAPONS.get("rifle", {}))
	var p := WeaponPreset.new()
	p.weapon_name = String(wd.get("name", w_id)).to_upper()
	p.weapon_class = "%s // %s" % [WeaponCatalog.CLASS_LABELS.get(String(wd.get("class", "")), "WEAPON"), String(wd.get("slot", "primary")).to_upper()]
	var pellets := maxf(1.0, float(wd.get("pellets", 1)))
	p.base_damage = clampf(float(wd.get("damage", 30)) * sqrt(pellets) / 0.7, 0.0, 100.0)
	var rpm := 60.0 / maxf(0.01, float(wd.get("fire_rate", 0.1)))
	p.base_fire_rate = clampf(rpm / 10.0, 0.0, 100.0)
	p.base_accuracy = clampf(100.0 - (float(wd.get("spread_deg", 2)) * 12.0 + float(wd.get("ads_spread_deg", 0.5)) * 20.0), 0.0, 100.0)
	p.base_range = clampf(float(wd.get("range", 40)) / 1.6, 0.0, 100.0)
	p.base_handling = clampf((0.45 - float(wd.get("ads_time", 0.25))) * 250.0, 0.0, 100.0)
	p.base_mobility = clampf(float(wd.get("move_mult", 1.0)) * 60.0 + (0.3 - float(wd.get("ads_time", 0.25))) * 80.0, 0.0, 100.0)
	var pool: Array[AttachmentData] = []
	for aid in GameState.WEAPON_ATTACHMENTS:
		if not GameState.is_attachment_allowed(w_id, String(aid)):
			continue
		pool.append(_gameplay_att(String(aid), GameState.WEAPON_ATTACHMENTS[aid]))
	p.available_attachments = pool
	_presets[w_id] = p
	return p


static func _gameplay_att(aid: String, d: Dictionary) -> AttachmentData:
	var a := AttachmentData.new()
	a.id = aid
	a.display_name = String(d.get("name", aid)).to_upper()
	a.category = String(d.get("slot", "OPTIC"))
	var dmg := float(d.get("dmg", 1.0))
	var spread := float(d.get("spread", 1.0))
	var rng := float(d.get("range", 1.0))
	var reload := float(d.get("reload", 1.0))
	var ads := float(d.get("ads_speed", 1.0))
	var mag := float(d.get("mag", 1.0))
	var recoil := float(d.get("recoil", 1.0))
	a.damage_delta = clampf((dmg - 1.0) * 100.0 + (float(d.get("stagger", 1.0)) - 1.0) * 10.0, -25.0, 25.0)
	a.accuracy_delta = clampf((1.0 - spread) * 100.0 + (1.0 - recoil) * 40.0, -25.0, 25.0)
	a.range_delta = clampf((rng - 1.0) * 100.0, -25.0, 25.0)
	a.handling_ads_delta = clampf((ads - 1.0) * 80.0 + (1.0 - reload) * 60.0, -25.0, 25.0)
	a.mobility_delta = clampf((1.0 - reload) * 30.0 - (mag - 1.0) * 25.0, -25.0, 25.0)
	return a


static func rifle_preset() -> WeaponPreset:
	if _rifle != null:
		return _rifle
	var p := WeaponPreset.new()
	p.weapon_name = "VK-556 'REVENANT'"
	p.weapon_class = "ASSAULT RIFLE // 5.56 NATO"
	p.base_scene = load("res://scenes/tactical_menu/gunsmith/rifle_556.tscn") as PackedScene
	p.base_damage = 62.0
	p.base_fire_rate = 68.0
	p.base_accuracy = 55.0
	p.base_range = 60.0
	p.base_handling = 58.0
	p.base_mobility = 55.0
	p.available_attachments = _rifle_attachments()
	_rifle = p
	return p


static func _att(id: String, name: String, cat: String, style: String, d: Array[float]) -> AttachmentData:
	var a := AttachmentData.new()
	a.id = id
	a.display_name = name
	a.category = cat
	a.mesh_scene = AttachmentMeshes.packed(style)
	a.damage_delta = d[0]
	a.fire_rate_delta = d[1]
	a.accuracy_delta = d[2]
	a.range_delta = d[3]
	a.handling_ads_delta = d[4]
	a.mobility_delta = d[5]
	return a


static func _rifle_attachments() -> Array[AttachmentData]:
	return [
		_att("optic_holo", "HOLO-7 'WRAITH'", "OPTIC", "optic_holo", [0, 0, 8, 0, 4, -2]),
		_att("optic_4x", "RECON 4X 'LONGWATCH'", "OPTIC", "optic_4x", [0, 0, 10, 12, -8, -4]),
		_att("optic_reddot", "MICRO DOT 'FIREFLY'", "OPTIC", "optic_reddot", [0, 0, 3, -2, 8, 2]),
		_att("mz_supp", "WHISPER-9 SUPPRESSOR", "MUZZLE", "mz_supp", [-3, 0, 6, -6, 0, -4]),
		_att("mz_comp", "HELLFIRE COMPENSATOR", "MUZZLE", "mz_comp", [0, 3, 9, -4, -2, 0]),
		_att("mz_brake", "TITAN MUZZLE BRAKE", "MUZZLE", "mz_brake", [2, 0, 5, 0, -3, -5]),
		_att("brl_long", "LONGBOW 16.5\" EXTENDED", "BARREL", "brl_long", [4, 0, 0, 14, -5, -6]),
		_att("brl_short", "COMPACT 10.5\" CARBINE", "BARREL", "brl_short", [0, 0, -4, -10, 6, 8]),
		_att("brl_heavy", "MATCH-GRADE FLUTED H-BARREL", "BARREL", "brl_heavy", [0, -3, 10, 6, 0, -7]),
		_att("ub_grip", "OPERATOR VERT GRIP", "UNDERBARREL", "ub_grip", [0, 0, 6, 0, 4, -2]),
		_att("ub_angled", "CQB ANGLED GRIP", "UNDERBARREL", "ub_angled", [0, 0, 2, 0, 7, 1]),
		_att("ub_bipod", "ATLAS BIPOD", "UNDERBARREL", "ub_bipod", [0, 0, 12, 5, -6, -8]),
		_att("mag_ext", "40-ROUND EXTENDED", "MAGAZINE", "mag_ext", [0, 2, 0, 0, -3, -5]),
		_att("mag_fast", "SPEEDFEED FAST MAG", "MAGAZINE", "mag_fast", [0, 1, 0, 0, 6, 3]),
		_att("mag_drum", "60-ROUND DRUM", "MAGAZINE", "mag_drum", [0, 5, -2, 0, -7, -10]),
		_att("stk_tactical", "ADJUSTABLE TACTICAL STOCK", "STOCK", "stk_tactical", [0, 0, 4, 0, 5, -2]),
		_att("stk_precision", "PRECISION MARKSMAN STOCK", "STOCK", "stk_precision", [0, 0, 10, 4, -4, -7]),
		_att("stk_skeleton", "SKELETONIZED LIGHT STOCK", "STOCK", "stk_skeleton", [0, 0, -5, 0, 4, 8]),
	]
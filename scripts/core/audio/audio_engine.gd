extends Node
## Dead Protocol audio engine (autoload "AudioEngine").
##
## Owns the whole playback path:
##   * the bus layout (Master compressor, SFX / UI / Guns / World / Zombies / Muffled / Reverb)
##   * the clip cache, with AudioStreamRandomizer variation groups so every sound
##     that has alternates on disk plays a genuinely different recording each time
##   * a 2D pool (player-own sounds), a gun pool (layered fire) and a 3D pool
##   * layered gun fire: body + mechanical action + indoor/outdoor tail
##   * positional playback with distance attenuation + distance low-pass, and
##     budgeted raycast occlusion that routes blocked sources through a muffled bus
##   * surface detection for footsteps (concrete / metal / wood / gravel / dirt)
##
## Everything the old GameState hub did still works: get_sfx_stream() returns a
## stream (or null, silently) and play_sfx() plays a 2D one-shot.

const BUS_SFX: StringName = &"SFX"
const BUS_UI: StringName = &"UI"
const BUS_GUNS: StringName = &"Guns"
const BUS_WORLD: StringName = &"World"
const BUS_ZOMBIES: StringName = &"Zombies"
const BUS_MUFFLED: StringName = &"Muffled"
const BUS_REVERB: StringName = &"Reverb"
## Buses that follow the player's SFX volume slider.
const SFX_BUSES: Array[StringName] = [&"SFX", &"UI", &"Guns", &"World", &"Zombies", &"Muffled"]

const SURFACES: PackedStringArray = ["concrete", "metal", "wood", "gravel", "dirt"]

## Clips that must resolve even if directory scanning fails (exported builds).
const BASE_NAMES: PackedStringArray = [
	"gun_pistol", "gun_rifle", "gun_shotgun", "enemy_gunshot", "reload",
	"monster_roar", "monster_rend", "monster_slam", "pain_drug",
	"gorilla_slam", "zombie_groan", "zombie_step_1", "zombie_step_2",
	"boss_step", "zombie_roar_1", "zombie_roar_2", "zombie_attack_roar",
	"boss_roar", "buy_ching",
	"gun_smg", "gun_lmg", "gun_sniper", "gun_revolver", "gun_volt",
	"knife_swing", "knife_hit", "grenade_explode", "grenade_pin",
	"crate_open", "crate_reveal", "furnace_burn", "level_up", "dry_fire",
	"board_repair", "board_tear", "door_open", "player_hurt", "weapon_swap",
	"slide", "player_step_1", "player_step_2", "shell_insert",
	"flesh_hit", "hit_flesh", "ricochet", "gore_splat", "shell_tink", "zombie_death", "pump_rack", "bolt_cycle",
	"mag_out", "mag_in", "power_on", "trap_zap", "electrocute", "skull_shatter",
	"heartbeat", "hit_tick", "kill_confirm", "low_ammo_tick",
	"rain_loop", "rain_indoor_loop", "roof_rain_loop", "wind_loop", "fire_loop", "hum_loop",
	"creak", "drip", "crow", "bell_far", "train_horn", "scream_far",
	"hound_growl", "hound_bark", "hound_howl", "hound_bite", "hound_death",
	"lightning_strike", "thunder_far", "bloater_pop", "player_cough", "player_downed", "second_wind",
	"heli_loop", "flare_ignite", "flare_burn", "radio_call", "radio_beep", "exfil_siren",
	"carpenter", "powerup_spawn",
	"breath_panic", "whisper_eerie", "metal_scrape", "fluorescent_buzz",
	"flashlight_click", "headshot_crunch", "boss_blackout", "gun_suppressed",
]

## Explicit variation groups: any name here resolves to a randomizer over the
## listed recordings (aliases may point at the same group).
const GROUPS: Dictionary = {
	"gun_pistol": ["gun_pistol", "gun_pistol_2", "gun_pistol_3", "gun_pistol_4", "gun_pistol_5"],
	"gun_rifle": ["gun_rifle", "gun_rifle_2", "gun_rifle_3", "gun_rifle_4", "gun_rifle_5"],
	"gun_smg": ["gun_smg", "gun_smg_2", "gun_smg_3", "gun_smg_4", "gun_smg_5"],
	"gun_shotgun": ["gun_shotgun", "gun_shotgun_2", "gun_shotgun_3", "gun_shotgun_4", "gun_shotgun_5"],
	"gun_lmg": ["gun_lmg", "gun_lmg_2", "gun_lmg_3", "gun_lmg_4", "gun_lmg_5"],
	"gun_sniper": ["gun_sniper", "gun_sniper_2", "gun_sniper_3", "gun_sniper_4"],
	"gun_revolver": ["gun_revolver", "gun_revolver_2", "gun_revolver_3", "gun_revolver_4"],
	"gun_suppressed": ["gun_suppressed", "gun_suppressed_2", "gun_suppressed_3"],
	"gun_tail_out": ["gun_tail_out_1", "gun_tail_out_2", "gun_tail_out_3"],
	"gun_tail_in": ["gun_tail_in_1"],
	"mech_bolt": ["mech_bolt_1", "mech_bolt_2", "mech_bolt_3"],
	"mech_slide": ["mech_slide_1", "mech_slide_2", "mech_slide_3"],
	"mech_trigger": ["mech_trigger_1", "mech_trigger_2", "mech_trigger_3"],
	"mech_charge": ["mech_charge_1", "mech_charge_2", "mech_charge_3"],
	"mech_hammer": ["mech_hammer_1", "mech_hammer_2"],
	"mag_out": ["mag_out", "reload_magout_1", "reload_magout_2", "reload_magout_3"],
	"mag_in": ["mag_in", "reload_magin_1", "reload_magin_2", "reload_magin_3"],
	"bolt_cycle": ["bolt_cycle", "reload_bolt_1", "reload_bolt_2", "reload_bolt_3", "mech_bolt_1", "mech_bolt_2", "mech_bolt_3"],
	"pump_rack": ["pump_rack", "reload_pump_1", "reload_pump_2", "reload_pump_3"],
	"shell_insert": ["shell_insert", "reload_shell_1", "reload_shell_2", "reload_shell_3"],
	"reload_cyl": ["reload_cyl_1", "reload_cyl_2"],
	"weapon_swap": ["weapon_swap", "reload_cloth_1", "reload_cloth_2"],
	"dry_fire": ["dry_fire", "mech_trigger_1", "mech_trigger_2", "mech_trigger_3"],
	"zombie_groan": ["zombie_groan", "zombie_groan_2", "zombie_groan_3", "zombie_groan_4", "zombie_groan_5"],
	"zombie_roar_1": ["zombie_roar_1", "zombie_roar_2", "zombie_roar_3", "zombie_roar_4", "zombie_roar_5"],
	"zombie_roar_2": ["zombie_roar_1", "zombie_roar_2", "zombie_roar_3", "zombie_roar_4", "zombie_roar_5"],
	"zombie_attack_roar": ["zombie_attack_roar", "zombie_attack_roar_2", "zombie_attack_roar_3", "zombie_attack_roar_4"],
	"zombie_pain": ["zombie_pain_1", "zombie_pain_2", "zombie_pain_3", "zombie_pain_4", "zombie_pain_5"],
	"zombie_death": ["zombie_death", "zombie_death_2", "zombie_death_3", "zombie_death_4"],
	"zombie_step_1": ["zombie_step_1", "zombie_step_2", "zombie_step_3", "zombie_step_4", "zombie_step_5"],
	"zombie_step_2": ["zombie_step_1", "zombie_step_2", "zombie_step_3", "zombie_step_4", "zombie_step_5"],
	"step_concrete": ["player_step_1", "player_step_2", "step_concrete_1", "step_concrete_2", "step_concrete_3", "step_concrete_4"],
	"player_step_1": ["player_step_1", "player_step_2", "step_concrete_1", "step_concrete_2", "step_concrete_3", "step_concrete_4"],
	"player_step_2": ["player_step_1", "player_step_2", "step_concrete_1", "step_concrete_2", "step_concrete_3", "step_concrete_4"],
	"step_metal": ["step_metal_1", "step_metal_2", "step_metal_3", "step_metal_4"],
	"step_wood": ["step_wood_1", "step_wood_2", "step_wood_3", "step_wood_4"],
	"step_gravel": ["step_gravel_1", "step_gravel_2", "step_gravel_3", "step_gravel_4"],
	"step_dirt": ["step_dirt_1", "step_dirt_2", "step_dirt_3", "step_dirt_4"],
	"player_jump": ["player_jump_1", "player_jump_2"],
	"player_land": ["player_land_1", "player_land_2", "player_land_3"],
	"gear_rustle": ["gear_rustle_1", "gear_rustle_2", "gear_rustle_3"],
	"player_breath": ["player_breath_1", "player_breath_2", "player_breath_3"],
	"breath_panic": ["breath_panic", "player_breath_1", "player_breath_2", "player_breath_3"],
	"player_hurt": ["player_hurt", "player_hurt_2", "player_hurt_3", "player_hurt_4"],
	"player_death": ["player_death_1", "player_death_2"],
	"player_downed": ["player_downed", "player_death_1", "player_death_2"],
	"flesh_hit": ["flesh_hit", "hit_flesh"],
}

## Layered gun fire, per weapon class.  "mech" is the action layer played a few
## milliseconds after the body; the tail layer is picked from the environment.
const GUN_LAYERS: Dictionary = {
	"pistol": {"mech": "mech_slide", "mech_db": -8.0, "mech_delay": 0.022, "mech_pitch": 1.15},
	"smg": {"mech": "mech_bolt", "mech_db": -10.0, "mech_delay": 0.016, "mech_pitch": 1.25},
	"rifle": {"mech": "mech_bolt", "mech_db": -9.0, "mech_delay": 0.020, "mech_pitch": 1.05},
	"br": {"mech": "mech_bolt", "mech_db": -8.5, "mech_delay": 0.022, "mech_pitch": 0.95},
	"shotgun": {"mech": "mech_trigger", "mech_db": -9.0, "mech_delay": 0.012, "mech_pitch": 0.90},
	"lmg": {"mech": "mech_charge", "mech_db": -9.5, "mech_delay": 0.024, "mech_pitch": 0.90},
	"sniper": {"mech": "mech_bolt", "mech_db": -8.0, "mech_delay": 0.030, "mech_pitch": 0.85},
	"launcher": {"mech": "mech_trigger", "mech_db": -8.0, "mech_delay": 0.015, "mech_pitch": 0.80},
	"special": {"mech": "mech_trigger", "mech_db": -10.0, "mech_delay": 0.015, "mech_pitch": 1.20},
	"wonder": {"mech": "", "mech_db": -99.0, "mech_delay": 0.0, "mech_pitch": 1.0},
}

## Reload foley pitch per weapon class (lighter guns click higher).
const FOLEY_PITCH: Dictionary = {
	"pistol": 1.12, "smg": 1.10, "rifle": 1.0, "br": 0.96, "shotgun": 0.94,
	"lmg": 0.86, "sniper": 0.90, "launcher": 0.82, "special": 1.15, "wonder": 0.9,
}

const _WORLD_MASK: int = 1 | 128 # world statics + ballistic prop trimeshes
const _POOL_2D: int = 36
const _POOL_GUN: int = 18
const _POOL_3D: int = 20
const _OCCLUSION_BUDGET: int = 5
const _OCCLUSION_TTL: float = 0.45

var _streams: Dictionary = {} # clip name -> AudioStream
var _groups: Dictionary = {}  # name -> AudioStreamRandomizer
var _ready_done: bool = false

var _pool_2d: Array[AudioStreamPlayer] = []
var _pool_gun: Array[AudioStreamPlayer] = []
var _pool_3d: Array[AudioStreamPlayer3D] = []
var _rr_2d: int = 0
var _rr_gun: int = 0
var _rr_3d: int = 0
var _pending: Array = [] # [time_left, pool_name, clip, db, pitch, bus]

var _reverb: AudioEffectReverb = null
var _indoor: float = 0.0
var _indoor_target: float = 0.0
var _env_t: float = 0.0
var _tail_cd: float = 0.0
var _occl_cache: Dictionary = {}
var _occl_budget: int = _OCCLUSION_BUDGET
var debug_log: bool = false
var stats: Dictionary = {"2d": 0, "3d": 0, "gun_body": 0, "gun_mech": 0, "gun_tail": 0, "occluded": 0, "steps": {}}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	debug_log = OS.get_environment("AUDIO_DEBUG") != ""
	ensure_ready()


func ensure_ready() -> void:
	if _ready_done:
		return
	_ready_done = true
	_ensure_buses()
	_load_streams()
	_build_pools()


# ---------------------------------------------------------------------------
# BUS LAYOUT
# ---------------------------------------------------------------------------
func _ensure_buses() -> void:
	# Master peak protection so overlapping gunfire, slams and explosions never clip.
	if AudioServer.get_bus_effect_count(0) == 0:
		var master_comp := AudioEffectCompressor.new()
		master_comp.threshold = -3.5
		master_comp.ratio = 10.0
		master_comp.attack_us = 25.0
		master_comp.release_ms = 90.0
		master_comp.gain = 0.5
		AudioServer.add_bus_effect(0, master_comp)

	# Reverb return: every world sound is sent through it, and its preset morphs
	# between an outdoor slap-back and a short dense indoor room.
	var rv := _ensure_bus(BUS_REVERB, &"Master")
	if AudioServer.get_bus_effect_count(rv) == 0:
		var r := AudioEffectReverb.new()
		r.room_size = 0.85
		r.damping = 0.72
		r.spread = 1.0
		r.hipass = 0.28
		r.dry = 1.0
		r.wet = 0.14
		r.predelay_msec = 38.0
		r.predelay_feedback = 0.25
		AudioServer.add_bus_effect(rv, r)
	_reverb = AudioServer.get_bus_effect(rv, 0) as AudioEffectReverb

	_ensure_bus(BUS_SFX, &"Master")
	_ensure_bus(BUS_UI, &"Master")

	var gb := _ensure_bus(BUS_GUNS, &"Master")
	if AudioServer.get_bus_effect_count(gb) == 0:
		var gcomp := AudioEffectCompressor.new()
		gcomp.threshold = -10.0
		gcomp.ratio = 4.0
		gcomp.attack_us = 60.0
		gcomp.release_ms = 110.0
		gcomp.gain = 0.0
		AudioServer.add_bus_effect(gb, gcomp)

	_ensure_bus(BUS_WORLD, BUS_REVERB)

	var zb := _ensure_bus(BUS_ZOMBIES, BUS_REVERB)
	if AudioServer.get_bus_effect_count(zb) == 0:
		var z_comp := AudioEffectCompressor.new()
		z_comp.threshold = -8.0
		z_comp.ratio = 4.5
		z_comp.attack_us = 80.0
		z_comp.release_ms = 140.0
		AudioServer.add_bus_effect(zb, z_comp)

	# Occluded sources are routed here: a real low-pass instead of volume alone.
	var mb := _ensure_bus(BUS_MUFFLED, BUS_REVERB)
	if AudioServer.get_bus_effect_count(mb) == 0:
		var lp := AudioEffectLowPassFilter.new()
		lp.cutoff_hz = 1100.0
		lp.resonance = 0.55
		AudioServer.add_bus_effect(mb, lp)


func _ensure_bus(bus_name: StringName, send_to: StringName) -> int:
	var idx := AudioServer.get_bus_index(bus_name)
	if idx == -1:
		idx = AudioServer.bus_count
		AudioServer.add_bus(idx)
		AudioServer.set_bus_name(idx, bus_name)
	AudioServer.set_bus_send(idx, send_to)
	return idx


# ---------------------------------------------------------------------------
# CLIP CACHE + VARIATION GROUPS
# ---------------------------------------------------------------------------
func _load_streams() -> void:
	var names: Dictionary = {}
	for n in BASE_NAMES:
		names[n] = true
	var dir := DirAccess.open("res://assets/audio")
	if dir:
		for f in dir.get_files():
			var base := f
			if base.ends_with(".import"):
				base = base.substr(0, base.length() - 7)
			if base.ends_with(".wav"):
				names[base.substr(0, base.length() - 4)] = true
	for n in names.keys():
		var path := "res://assets/audio/%s.wav" % n
		if ResourceLoader.exists(path):
			_streams[n] = load(path)
	# Explicit groups first, then automatic "<name>_2.._9" discovery.
	for g in GROUPS.keys():
		var members: Array = GROUPS[g]
		var r := _make_randomizer(members, _pitch_semitones_for(g), 1.2)
		if r != null:
			_groups[g] = r
	for n in _streams.keys():
		if _groups.has(n):
			continue
		var members: Array = [n]
		for i in range(2, 10):
			var alt := "%s_%d" % [n, i]
			if _streams.has(alt):
				members.append(alt)
		if members.size() > 1:
			var r := _make_randomizer(members, _pitch_semitones_for(n), 1.2)
			if r != null:
				_groups[n] = r


func _pitch_semitones_for(g: String) -> float:
	if g.begins_with("gun_"):
		return 0.5
	if g.begins_with("zombie_") or g.begins_with("breath") or g.begins_with("player_hurt") or g.begins_with("player_death"):
		return 1.4
	return 0.9


func _make_randomizer(members: Array, semitones: float, vol_db: float) -> AudioStream:
	var r := AudioStreamRandomizer.new()
	r.playback_mode = AudioStreamRandomizer.PLAYBACK_RANDOM_NO_REPEATS
	r.set_random_pitch_semitones(semitones)
	r.random_volume_offset_db = vol_db
	var i := 0
	for m in members:
		var s: AudioStream = _streams.get(m, null)
		if s == null:
			continue
		r.add_stream(i, s)
		i += 1
	if i == 0:
		return null
	return r


func _build_pools() -> void:
	for i in range(_POOL_2D):
		var p := AudioStreamPlayer.new()
		p.bus = BUS_SFX
		add_child(p)
		_pool_2d.append(p)
	for i in range(_POOL_GUN):
		var g := AudioStreamPlayer.new()
		g.bus = BUS_GUNS
		add_child(g)
		_pool_gun.append(g)
	for i in range(_POOL_3D):
		var p3 := AudioStreamPlayer3D.new()
		p3.bus = BUS_WORLD
		p3.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p3.unit_size = 6.0
		p3.max_distance = 45.0
		p3.attenuation_filter_cutoff_hz = 2600.0
		p3.attenuation_filter_db = -22.0
		p3.panning_strength = 1.2
		add_child(p3)
		_pool_3d.append(p3)


# ---------------------------------------------------------------------------
# PUBLIC API
# ---------------------------------------------------------------------------
func has_sound(sfx_name: String) -> bool:
	return _streams.has(sfx_name) or _groups.has(sfx_name)


func get_stream(sfx_name: String) -> AudioStream:
	if _groups.has(sfx_name):
		return _groups[sfx_name]
	return _streams.get(sfx_name, null)


func group_size(sfx_name: String) -> int:
	if not _groups.has(sfx_name):
		return 1 if _streams.has(sfx_name) else 0
	return (_groups[sfx_name] as AudioStreamRandomizer).streams_count


## 2D one-shot (player-own / UI).  Returns false when the clip does not exist.
func play_2d(sfx_name: String, volume_db: float = 0.0, pitch_scale: float = 1.0, bus: StringName = BUS_SFX) -> bool:
	var stream := get_stream(sfx_name)
	if stream == null:
		return false
	_play_on(_pool_2d, "_rr_2d", stream, volume_db, pitch_scale, bus)
	stats["2d"] = int(stats["2d"]) + 1
	_log("2D %s db=%.1f pitch=%.2f bus=%s" % [sfx_name, volume_db, pitch_scale, bus])
	return true


## Positional one-shot from a pooled AudioStreamPlayer3D.
func play_3d(sfx_name: String, world_pos: Vector3, volume_db: float = 0.0, pitch_scale: float = 1.0,
		unit_size: float = 6.0, max_distance: float = 45.0, bus: StringName = BUS_WORLD, occlude: bool = true) -> bool:
	var stream := get_stream(sfx_name)
	if stream == null:
		return false
	var p: AudioStreamPlayer3D = null
	for c in _pool_3d:
		if not c.playing:
			p = c
			break
	if p == null:
		p = _pool_3d[_rr_3d % _pool_3d.size()]
		_rr_3d += 1
	p.stream = stream
	p.global_position = world_pos
	p.unit_size = unit_size
	p.max_distance = max_distance
	p.pitch_scale = maxf(0.05, pitch_scale)
	p.volume_db = volume_db
	p.bus = bus
	if occlude:
		var occ := occlusion_at(world_pos, hash(world_pos))
		if occ > 0.5:
			p.bus = BUS_MUFFLED
			p.volume_db = volume_db - 7.0
			stats["occluded"] = int(stats["occluded"]) + 1
	p.play()
	stats["3d"] = int(stats["3d"]) + 1
	_log("3D %s pos=%s db=%.1f unit=%.1f max=%.0f bus=%s" % [sfx_name, str(world_pos.snapped(Vector3.ONE * 0.1)), volume_db, unit_size, max_distance, p.bus])
	return true


## Play through a caller-owned AudioStreamPlayer3D (zombies keep their own
## emitters so the sound follows the body).  Applies occlusion routing.
func play_3d_on(player: AudioStreamPlayer3D, sfx_name: String, pitch_scale: float = 1.0,
		volume_db: float = NAN, occlude: bool = true, key: int = 0) -> bool:
	if player == null:
		return false
	var stream := get_stream(sfx_name)
	if stream == null:
		return false
	var base_db: float = player.volume_db
	if not player.has_meta(&"_audio_base_db"):
		player.set_meta(&"_audio_base_db", base_db)
		player.set_meta(&"_audio_base_bus", player.bus)
	var base_bus: StringName = player.get_meta(&"_audio_base_bus")
	if not is_nan(volume_db):
		base_db = volume_db
	player.stream = stream
	player.pitch_scale = maxf(0.05, pitch_scale)
	if occlude:
		var occ := occlusion_at(player.global_position, key)
		if occ > 0.5:
			player.bus = BUS_MUFFLED
			player.volume_db = base_db - 7.0
			stats["occluded"] = int(stats["occluded"]) + 1
		else:
			player.bus = base_bus
			player.volume_db = base_db
	else:
		player.bus = base_bus
		player.volume_db = base_db
	player.play()
	stats["3d"] = int(stats["3d"]) + 1
	_log("3D(on) %s db=%.1f pitch=%.2f bus=%s" % [sfx_name, player.volume_db, pitch_scale, player.bus])
	return true


# ---------------------------------------------------------------------------
# LAYERED GUN FIRE
# ---------------------------------------------------------------------------
## Body (close, punchy) + mechanical action + environment tail.
## `w_cfg` is a weapon_catalog entry; `pitch_scale` already contains sfx_pitch.
func play_gun_fire(w_cfg: Dictionary, pitch_scale: float = 1.0, volume_db: float = -2.0) -> void:
	var sfx := String(w_cfg.get("sfx", "gun_pistol"))
	var wclass := String(w_cfg.get("class", "pistol"))
	var layers: Dictionary = GUN_LAYERS.get(wclass, GUN_LAYERS["pistol"])
	var suppressed := sfx == "gun_suppressed"

	var body := get_stream(sfx)
	if body != null:
		_play_on(_pool_gun, "_rr_gun", body, volume_db, pitch_scale, BUS_GUNS)
		stats["gun_body"] = int(stats["gun_body"]) + 1

	var mech := String(layers["mech"])
	if sfx == "gun_revolver":
		mech = "mech_hammer"
	if mech != "":
		var mstream := get_stream(mech)
		if mstream != null:
			var mdb := volume_db + float(layers["mech_db"]) - (5.0 if suppressed else 0.0)
			_queue(0.0, "gun", mstream, mdb, pitch_scale * float(layers["mech_pitch"]), BUS_GUNS, "gun_mech")

	if _tail_cd <= 0.0:
		var indoor := _indoor > 0.5
		var tail_name := "gun_tail_in" if indoor else "gun_tail_out"
		var tstream := get_stream(tail_name)
		if tstream == null:
			tstream = get_stream("gun_tail_out")
		if tstream != null:
			_tail_cd = 0.09
			var tdb := volume_db + (-7.0 if indoor else -10.0) - (12.0 if suppressed else 0.0)
			_queue(0.03, "gun", tstream, tdb, pitch_scale * 0.92, BUS_GUNS, "gun_tail")
	_log("GUN %s class=%s pitch=%.2f suppressed=%s indoor=%s" % [sfx, wclass, pitch_scale, suppressed, _indoor > 0.5])


func _queue(delay: float, pool: String, stream: AudioStream, db: float, pitch: float, bus: StringName, stat: String) -> void:
	if delay <= 0.0:
		_play_stream(pool, stream, db, pitch, bus)
		stats[stat] = int(stats.get(stat, 0)) + 1
		return
	_pending.append([delay, pool, stream, db, pitch, bus, stat])


func _play_stream(pool: String, stream: AudioStream, db: float, pitch: float, bus: StringName) -> void:
	if pool == "gun":
		_play_on(_pool_gun, "_rr_gun", stream, db, pitch, bus)
	else:
		_play_on(_pool_2d, "_rr_2d", stream, db, pitch, bus)


func _play_on(pool: Array, rr_key: String, stream: AudioStream, db: float, pitch: float, bus: StringName) -> void:
	var p: AudioStreamPlayer = null
	for c in pool:
		if not c.playing:
			p = c
			break
	if p == null:
		var n: int = int(get(rr_key))
		p = pool[n % pool.size()]
		set(rr_key, n + 1)
	p.stream = stream
	p.volume_db = db
	p.pitch_scale = maxf(0.05, pitch)
	p.bus = bus
	p.play()


# ---------------------------------------------------------------------------
# RELOAD FOLEY / FOOTSTEPS
# ---------------------------------------------------------------------------
## kind: mag_out | mag_in | bolt | pump | shell | cyl | cloth
func play_foley(kind: String, wclass: String, volume_db: float = -3.0, pitch_scale: float = 1.0) -> bool:
	var group := kind
	match kind:
		"bolt":
			group = "bolt_cycle"
		"pump":
			group = "pump_rack"
		"shell":
			group = "shell_insert"
		"cloth":
			group = "weapon_swap"
		"cyl":
			group = "reload_cyl"
	var pitch := pitch_scale * float(FOLEY_PITCH.get(wclass, 1.0))
	return play_2d(group, volume_db, pitch, BUS_SFX)


func play_footstep(surface: String, volume_db: float = -11.0, pitch_scale: float = 1.0) -> bool:
	var name := "step_" + surface
	if not has_sound(name):
		name = "step_concrete"
	var steps: Dictionary = stats["steps"]
	steps[surface] = int(steps.get(surface, 0)) + 1
	return play_2d(name, volume_db, pitch_scale, BUS_SFX)


## Detect what the player is standing on.  Returns one of SURFACES.
func surface_at(space: PhysicsDirectSpaceState3D, from: Vector3, exclude: Array[RID] = []) -> String:
	if space == null:
		return "concrete"
	var q := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 2.2, _WORLD_MASK, exclude)
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return "concrete"
	return surface_of(hit["collider"])


func surface_of(collider: Object) -> String:
	if collider == null:
		return "concrete"
	var raw := ""
	if collider.has_meta("surface"):
		raw = String(collider.get_meta("surface")).to_lower()
	if raw == "":
		raw = _surface_from_names(collider)
	return normalize_surface(raw)


func normalize_surface(raw: String) -> String:
	match raw:
		"metal", "steel", "iron", "rust":
			return "metal"
		"wood", "plank", "timber":
			return "wood"
		"gravel", "pebble", "rubble", "asphalt":
			return "gravel"
		"dirt", "sand", "mud", "soil", "grass":
			return "dirt"
		_:
			return "concrete"


func _surface_from_names(collider: Object) -> String:
	var node := collider as Node
	var depth := 0
	while node != null and depth < 4:
		var n := String(node.name).to_lower()
		if "metal" in n or "steel" in n or "grate" in n or "catwalk" in n or "container" in n or "pipe" in n or "car" in n or "truck" in n or "barrel" in n or "tank" in n or "door" in n:
			return "metal"
		if "wood" in n or "plank" in n or "pallet" in n or "crate" in n or "board" in n or "table" in n:
			return "wood"
		if "gravel" in n or "rubble" in n or "pebble" in n:
			return "gravel"
		if "dirt" in n or "sand" in n or "mud" in n or "soil" in n or "grass" in n:
			return "dirt"
		node = node.get_parent()
		depth += 1
	return "concrete"


# ---------------------------------------------------------------------------
# OCCLUSION + ENVIRONMENT
# ---------------------------------------------------------------------------
## 0.0 = clear line of sight, 1.0 = something solid between listener and source.
## Budgeted (a handful of raycasts per frame) and cached per key.
func occlusion_at(world_pos: Vector3, key: int = 0) -> float:
	var now := Time.get_ticks_msec() * 0.001
	if _occl_cache.has(key):
		var e: Array = _occl_cache[key]
		if now - float(e[0]) < _OCCLUSION_TTL:
			return float(e[1])
	if _occl_budget <= 0:
		return 0.0
	var cam := get_viewport().get_camera_3d() if get_viewport() else null
	if cam == null:
		return 0.0
	var from := cam.global_position
	var d := from.distance_to(world_pos)
	if d < 1.2:
		return 0.0
	_occl_budget -= 1
	var space := cam.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(from, world_pos, _WORLD_MASK)
	var hit := space.intersect_ray(q)
	var occ := 0.0
	if not hit.is_empty() and from.distance_to(hit["position"]) < d - 0.8:
		occ = 1.0
	_occl_cache[key] = [now, occ]
	return occ


func is_indoor() -> bool:
	return _indoor > 0.5


func apply_sfx_volume(linear: float) -> void:
	var db := linear_to_db(maxf(0.0001, linear))
	for bus in SFX_BUSES:
		var bi := AudioServer.get_bus_index(bus)
		if bi >= 0:
			AudioServer.set_bus_volume_db(bi, db)
			AudioServer.set_bus_mute(bi, linear <= 0.001)


func _process(delta: float) -> void:
	_occl_budget = _OCCLUSION_BUDGET
	_tail_cd = maxf(0.0, _tail_cd - delta)
	for i in range(_pending.size() - 1, -1, -1):
		var e: Array = _pending[i]
		e[0] = float(e[0]) - delta
		if float(e[0]) <= 0.0:
			_pending.remove_at(i)
			_play_stream(String(e[1]), e[2], float(e[3]), float(e[4]), e[5])
			stats[String(e[6])] = int(stats.get(String(e[6]), 0)) + 1

	_env_t -= delta
	if _env_t <= 0.0:
		_env_t = 0.35
		_probe_roof()
	_indoor = move_toward(_indoor, _indoor_target, delta * 1.6)
	if _reverb:
		_reverb.room_size = lerpf(0.85, 0.52, _indoor)
		_reverb.damping = lerpf(0.72, 0.42, _indoor)
		_reverb.spread = lerpf(1.0, 0.85, _indoor)
		_reverb.hipass = lerpf(0.28, 0.08, _indoor)
		_reverb.dry = lerpf(1.0, 0.88, _indoor)
		_reverb.wet = lerpf(0.14, 0.30, _indoor)
		_reverb.predelay_msec = lerpf(38.0, 12.0, _indoor)


func _probe_roof() -> void:
	var cam := get_viewport().get_camera_3d() if get_viewport() else null
	if cam == null or cam.get_world_3d() == null:
		return
	var from := cam.global_position
	var q := PhysicsRayQueryParameters3D.create(from, from + Vector3.UP * 40.0, _WORLD_MASK)
	_indoor_target = 1.0 if not cam.get_world_3d().direct_space_state.intersect_ray(q).is_empty() else 0.0


func _log(msg: String) -> void:
	if debug_log:
		print("[audio] ", msg)

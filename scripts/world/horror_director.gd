extends Node
# HORROR DIRECTOR: how frightening the game is depends on the difficulty
# (GameState.horror(): 0 on Easy = a normal zombie shooter, 1 on Extinction).
#   - darkness: weak moon and ambient light, so lamps and fires are islands
#   - lights that fail: every lamp flickers and dies for a few seconds
#   - FEAR (0..1): rises in the dark, alone, hurt, with things you can't see;
#     it narrows your view, drains colour, shakes your aim, makes you pant
#   - THE HOLLOW: a figure that follows only you (horror_stalker.gd)
#   - hallucinations: figures at the edge of your eye, words that flash
#     for a frame, whispers, knocks, a music box somewhere in the dark
#   - jumpscares when something grabs you from the dark
#   - fear feeds the player's stress (panic breathing, heartbeat)
#   - less HUD: no minimap and no zombie count on the scariest settings
# Everything here is local to each player; nothing needs syncing in co-op.
# Being alone is the worst: teammates nearby calm you down.

const STALKER := preload("res://scripts/world/horror_stalker.gd")
const WORDS := [
	"BEHIND YOU", "IT SEES YOU", "DON'T TURN AROUND", "YOU ARE ALONE",
	"NOBODY IS COMING", "LET US IN", "IT WAS NEVER A ZOMBIE", "LOOK UP",
	"STOP RUNNING", "WE REMEMBER YOU", "IT'S IN THE WALLS", "WAKE UP",
	"YOU LEFT THEM HERE", "TURN OFF THE LIGHT", "CLOSER",
]

var arena: Node
var player: Node3D
var hud: Node
var wave_mgr: Node
var h: float = 0.0
var blackout: bool = false
var fear: float = 0.0
var _lamps: Array = []
var _blackout_t: float = 60.0
var _scare_t: float = 20.0
var _busy: bool = false

var _fx: ShaderMaterial
var _glitch: float = 0.0
var _scare: float = 0.0
var _pulse: float = 0.0
var _word: Label
var _word_t: float = 0.0
var _word_cd: float = 30.0
var _phantom_cd: float = 25.0
var _music_cd: float = 90.0
var _jump_cd: float = 10.0
var _light_t: float = 0.0
var _in_light: bool = false
var _stalker: STALKER
var _stalker_cd: float = 75.0
var _stalker_hint: bool = false
var _drone: AudioStreamPlayer
var _ring: AudioStreamPlayer


func setup(p_arena: Node, p_player: Node3D, p_hud: Node, p_wave_mgr: Node) -> void:
	arena = p_arena
	player = p_player
	hud = p_hud
	wave_mgr = p_wave_mgr
	h = GameState.horror()
	if h <= 0.0:
		set_process(false)
		return
	_apply_darkness()
	for l in arena.find_children("*", "OmniLight3D", true, false):
		if not (l in arena.fire_lights):
			_lamps.append(l)
	_blackout_t = randf_range(40.0, 75.0)
	_scare_t = randf_range(10.0, 22.0)
	_stalker_cd = randf_range(35.0, 60.0) / (0.5 + h)
	if h >= 0.92:
		wave_mgr.wave_status_changed.connect(_hide_count)
	if player.has_signal("damaged"):
		player.damaged.connect(_on_damaged)
	_build_fx()
	_drone = _loop("dread_loop")
	_ring = _loop("tinnitus_loop")


# Refines BunkerArena's dark horror baseline: a little darker, greyer,
# foggier; your flashlight is how you see
func _apply_darkness() -> void:
	var env: Environment = arena.world_env
	if env == null:
		return
	env.ambient_light_energy *= lerpf(1.0, 0.62, h)
	env.tonemap_exposure = lerpf(env.tonemap_exposure, 0.94, h)
	env.volumetric_fog_density *= 1.0 + 0.5 * h
	env.volumetric_fog_albedo = env.volumetric_fog_albedo.lerp(Color(0.32, 0.34, 0.33), 0.5 * h)
	env.adjustment_enabled = true
	env.adjustment_saturation = lerpf(1.0, 0.62, h)
	env.adjustment_contrast = lerpf(1.0, 1.12, h)
	for d in arena.find_children("*", "DirectionalLight3D", true, false):
		(d as DirectionalLight3D).light_energy *= lerpf(1.0, 0.62, h)
		(d as DirectionalLight3D).light_color = (d as DirectionalLight3D).light_color.lerp(Color(0.62, 0.7, 0.85), 0.4 * h)
	var sky := env.sky.sky_material as ProceduralSkyMaterial if env.sky else null
	if sky:
		sky.sky_cover_modulate = sky.sky_cover_modulate * lerpf(1.0, 0.7, h)


func _build_fx() -> void:
	var layer := CanvasLayer.new()
	layer.name = "HorrorFX"
	layer.layer = 0 # over the world and the PostFX pass, under the HUD
	add_child(layer)
	var rect := ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fx = ShaderMaterial.new()
	_fx.shader = load("res://assets/shaders/horror_fx.gdshader")
	_fx.set_shader_parameter("base_dark", h)
	rect.material = _fx
	layer.add_child(rect)
	_word = Label.new()
	_word.set_anchors_preset(Control.PRESET_FULL_RECT)
	_word.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_word.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_word.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_word.add_theme_font_size_override("font_size", 96)
	_word.add_theme_color_override("font_color", Color(0.75, 0.04, 0.03))
	_word.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_word.add_theme_constant_override("outline_size", 18)
	_word.visible = false
	layer.add_child(_word)


func _loop(clip: String) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	var st := GameState.get_sfx_stream(clip)
	if st is AudioStreamWAV:
		var w := st as AudioStreamWAV
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = int(w.get_length() * float(w.mix_rate))
	p.stream = st
	p.bus = &"SFX"
	p.volume_db = -80.0
	add_child(p)
	if st:
		p.play()
	return p


func _hide_count(_txt: String) -> void:
	var lbl: Label = hud.hostiles_lbl
	if lbl and lbl.text.begins_with("ZOMBIES"):
		lbl.text = "ZOMBIES: ??  (THEN BOSS)"


# ---------------------------------------------------------------------------
# Called by the Hollow and by the damage hook
# ---------------------------------------------------------------------------
func glitch_pulse(amount: float) -> void:
	_glitch = maxf(_glitch, amount)
	GameState.play_sfx("glitch_burst", -6.0 + 6.0 * amount, randf_range(0.8, 1.2))


func jumpscare(amount: float) -> void:
	_scare = maxf(_scare, amount)
	_glitch = maxf(_glitch, amount)
	fear = minf(1.0, fear + 0.5 * amount)


func on_stalker_gone(burned: bool) -> void:
	_stalker = null
	_stalker_cd = randf_range(45.0, 90.0) / (0.5 + h) * (0.7 if _alone() else 1.3)
	if burned:
		fear = maxf(0.0, fear - 0.3)
		_emit_banner("IT'S GONE... FOR NOW", Color(0.7, 0.75, 0.8))


func _on_damaged(from_pos: Vector3) -> void:
	# Grabbed from the dark when you weren't looking: jumpscare
	if _jump_cd > 0.0 or h < 0.25 or from_pos == Vector3.ZERO:
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var to := from_pos - cam.global_position
	to.y = 0.0
	var fwd := -cam.global_basis.z
	fwd.y = 0.0
	if to.length() > 4.0 or fwd.normalized().dot(to.normalized()) > 0.2:
		return
	if _in_light and randf() < 0.4:
		return
	_jump_cd = randf_range(10.0, 22.0) / (0.5 + h)
	GameState.play_sfx("jumpscare_sting", -6.0 + 4.0 * h, randf_range(0.9, 1.15))
	_scare = maxf(_scare, 0.55)
	_glitch = maxf(_glitch, 0.4)
	fear = minf(1.0, fear + 0.3)


func _emit_banner(txt: String, col: Color) -> void:
	if player.has_signal("status_banner_requested"):
		player.status_banner_requested.emit(txt, col)


# ---------------------------------------------------------------------------
func _process(delta: float) -> void:
	_glitch = move_toward(_glitch, 0.0, delta * 1.6)
	_scare = move_toward(_scare, 0.0, delta * 2.2)
	_pulse = move_toward(_pulse, 0.0, delta * 3.0)
	_jump_cd -= delta
	if not is_instance_valid(player) or player.get("is_dead") == true:
		_apply_fx(delta, true)
		return
	_update_fear(delta)
	if h >= 0.25 and not _busy:
		_blackout_t -= delta
		if _blackout_t <= 0.0:
			_blackout_t = randf_range(45.0, 100.0) / (0.5 + h)
			_run_blackout()
	_scare_t -= delta
	if _scare_t <= 0.0:
		_scare_t = randf_range(9.0, 22.0) / (0.4 + h) / (0.6 + fear)
		_sound_scare()
	_hallucinate(delta)
	_haunt(delta)
	_apply_fx(delta, false)


func _alone() -> bool:
	for p in get_tree().get_nodes_in_group("net_players"):
		if p != player and is_instance_valid(p) and (p as Node3D).global_position.distance_to(player.global_position) < 10.0:
			return false
	return true


func _update_fear(delta: float) -> void:
	_light_t -= delta
	if _light_t <= 0.0:
		_light_t = 0.3
		_in_light = _near_light()
	var flash: bool = player.has_method("flashlight_lit") and player.flashlight_lit()
	var dark := 0.0 if _in_light else (0.55 if flash else 1.0)
	var target := h * (0.12 + 0.32 * dark + (0.25 if blackout else 0.0))
	# Things close by that you can't see
	var cam := get_viewport().get_camera_3d()
	if cam:
		var fwd := -cam.global_basis.z
		var unseen := 0.0
		for z in get_tree().get_nodes_in_group("enemies"):
			if z.is_dead:
				continue
			var off: Vector3 = z.global_position - cam.global_position
			var d := off.length()
			if d < 10.0:
				unseen += (1.0 - d / 10.0) * (1.0 if fwd.dot(off / maxf(d, 0.01)) < 0.3 else 0.35)
		target += minf(0.4, unseen * 0.14)
	if is_instance_valid(_stalker):
		target += 0.25 + (0.35 if _stalker.observed else 0.0) * clampf(1.0 - _stalker.dist / 25.0, 0.2, 1.0)
	var hp_ratio: float = clampf(float(player.get("hp")) / maxf(1.0, float(player.get("max_hp"))), 0.0, 1.0)
	target += 0.3 * (1.0 - hp_ratio) * h
	target *= 1.25 if _alone() else 0.7
	target = clampf(target, 0.0, 1.0)
	fear = move_toward(fear, target, delta * (0.22 if target > fear else 0.06))
	player.set("fear", fear)


func _near_light() -> bool:
	var pp := player.global_position
	if not blackout:
		for l in _lamps:
			if is_instance_valid(l) and (l as Node3D).visible and (l as OmniLight3D).light_energy > 0.2:
				if (l as Node3D).global_position.distance_to(pp) < (l as OmniLight3D).omni_range * 0.55:
					return true
	for l in arena.fire_lights:
		if is_instance_valid(l) and l.visible and l.global_position.distance_to(pp) < l.omni_range * 0.5:
			return true
	return false


func _apply_fx(delta: float, dead: bool) -> void:
	if _fx == null:
		return
	var f := 0.0 if dead else fear
	_fx.set_shader_parameter("fear", f)
	_fx.set_shader_parameter("pulse", _pulse)
	_fx.set_shader_parameter("glitch", _glitch + (0.08 * f * f if randf() < 0.04 else 0.0))
	_fx.set_shader_parameter("scare", _scare)
	var st := 0.0
	if is_instance_valid(_stalker):
		st = clampf(1.0 - _stalker.dist / 22.0, 0.0, 1.0) * (0.35 if _stalker.observed else 0.12)
	_fx.set_shader_parameter("static_amt", st)
	# Audio bed
	_set_vol(_drone, 0.0 if dead else 0.25 * h + 0.6 * f, delta)
	_set_vol(_ring, 0.0 if dead else clampf((f - 0.8) / 0.2, 0.0, 1.0) * 0.25 + _scare * 0.4, delta)
	if _word_t > 0.0:
		_word_t -= delta
		if _word_t <= 0.0:
			_word.visible = false


func _set_vol(p: AudioStreamPlayer, lin: float, delta: float) -> void:
	if p == null:
		return
	var want := linear_to_db(maxf(lin, 0.0001))
	p.volume_db = lerpf(p.volume_db, want, clampf(delta * 2.0, 0.0, 1.0))


# ---------------------------------------------------------------------------
# Hallucinations: figures at the edge of your eye, words for a frame,
# a music box somewhere in the dark
# ---------------------------------------------------------------------------
func _hallucinate(delta: float) -> void:
	if h < 0.25:
		return
	_phantom_cd -= delta
	if _phantom_cd <= 0.0:
		_phantom_cd = randf_range(8.0, 20.0) / (0.3 + fear)
		if fear > 0.25:
			_spawn_phantom()
	_word_cd -= delta
	if _word_cd <= 0.0:
		_word_cd = randf_range(10.0, 28.0) / (0.3 + fear)
		if fear > 0.3:
			_flash_word()
	_music_cd -= delta
	if _music_cd <= 0.0:
		_music_cd = randf_range(70.0, 140.0) / (0.5 + h)
		var cam := get_viewport().get_camera_3d()
		if cam:
			var dir := Vector3.FORWARD.rotated(Vector3.UP, randf() * TAU)
			_play_at("music_box", cam.global_position + dir * randf_range(12.0, 22.0), -4.0, randf_range(0.92, 1.0))


func _spawn_phantom() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var fwd := -cam.global_basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var side := 1.0 if randf() < 0.5 else -1.0
	var dir := fwd.rotated(Vector3.UP, side * deg_to_rad(randf_range(28.0, 40.0)))
	var pos := cam.global_position + dir * randf_range(7.0, 16.0)
	var g: Vector3 = STALKER.ground_at(cam.get_world_3d(), pos, player.global_position.y)
	if g == Vector3.INF:
		return
	var ph := STALKER.new()
	ph.name = "Phantom"
	add_child(ph)
	ph.global_position = g
	ph.setup(self, player, h, true)
	if randf() < 0.5:
		_play_at("whisper_%d" % (randi() % 3 + 1), g + Vector3(0, 2, 0), -10.0, randf_range(0.8, 1.0))


func _flash_word() -> void:
	_word.text = WORDS[randi() % WORDS.size()]
	_word.position = Vector2(randf_range(-260, 260), randf_range(-180, 180))
	_word.rotation = randf_range(-0.08, 0.08)
	_word.visible = true
	_word_t = randf_range(0.1, 0.18) # a couple of frames: did you see that?
	_glitch = maxf(_glitch, 0.35)
	GameState.play_sfx("glitch_burst", -14.0, 1.0)


# ---------------------------------------------------------------------------
# The Hollow
# ---------------------------------------------------------------------------
func _haunt(delta: float) -> void:
	if h < 0.3 or is_instance_valid(_stalker) or GameState.current_round < 2:
		return
	_stalker_cd -= delta * (2.0 if blackout else 1.0) * (1.0 + fear)
	if _stalker_cd > 0.0:
		return
	_stalker_cd = 12.0 # retry soon if no spot was found
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var fwd := -cam.global_basis.z
	fwd.y = 0.0
	for i in range(8):
		# Somewhere you aren't looking, at the edge of the dark
		var dir := fwd.normalized().rotated(Vector3.UP, randf_range(PI * 0.55, PI * 1.45))
		var pos := cam.global_position + dir * randf_range(18.0, 28.0)
		var g: Vector3 = STALKER.ground_at(cam.get_world_3d(), pos, player.global_position.y)
		if g == Vector3.INF or absf(g.y - player.global_position.y) > 2.5:
			continue
		_stalker = STALKER.new()
		_stalker.name = "Hollow"
		add_child(_stalker)
		_stalker.global_position = g
		_stalker.setup(self, player, h)
		_play_at("metal_scrape", g + Vector3(0, 1.5, 0), -6.0, 0.7)
		if not _stalker_hint:
			_stalker_hint = true
			_emit_banner("SOMETHING IS FOLLOWING YOU.  KEEP YOUR EYES AND YOUR LIGHT ON IT.", Color(0.8, 0.82, 0.85))
		return


# ---------------------------------------------------------------------------
# Lamps stutter, die for a few seconds, then come back. A boss arriving
# kills them too (called by the wave manager).
# ---------------------------------------------------------------------------
func trigger_boss_blackout(duration: float = 2.6) -> void:
	if _busy or not is_inside_tree():
		return
	GameState.play_sfx("boss_blackout", 1.0, 1.0)
	_blackout_cycle(4, 0.05, 0.13, duration)


func _run_blackout() -> void:
	if _busy or not is_inside_tree():
		return
	GameState.play_sfx("trap_zap", -10.0, 0.7)
	_blackout_cycle(4, 0.06, 0.18, 3.0 + 6.0 * h, true)


# Stutter -> dark for `dark_s` -> stutter back. Bails out safely if the
# match ends mid-way.
func _blackout_cycle(stutters: int, lo: float, hi: float, dark_s: float, knock: bool = false) -> void:
	_busy = true
	for i in range(stutters):
		if not await _wait(randf_range(lo, hi), func(): _set_lamps(i % 2 == 1)):
			return
	_set_lamps(false)
	blackout = true
	if knock:
		GameState.play_sfx("power_on", -8.0, 0.45)
		if randf() < 0.5:
			get_tree().create_timer(1.2, false).timeout.connect(func():
				if is_instance_valid(self) and is_instance_valid(player):
					_play_at("knock", player.global_position + Vector3(randf_range(-6, 6), 1.5, randf_range(-6, 6)), -2.0, 0.9))
	if not await _wait(dark_s, Callable()):
		return
	for i in range(3):
		if not await _wait(randf_range(0.05, 0.14), func(): _set_lamps(i % 2 == 0)):
			return
	_set_lamps(true)
	blackout = false
	_busy = false


# Runs `before` (if any), waits, and reports whether we're still in the tree
func _wait(sec: float, before: Callable) -> bool:
	if not is_inside_tree():
		_busy = false
		return false
	if before.is_valid():
		before.call()
	await get_tree().create_timer(sec, false).timeout
	if not is_inside_tree():
		_busy = false
		return false
	return true


func _set_lamps(on: bool) -> void:
	for l in _lamps:
		if is_instance_valid(l):
			(l as Node3D).visible = on


# Something moves or breathes just behind you. Nothing is really there.
func _sound_scare() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var back := cam.global_basis.z
	back.y = 0.0
	back = back.normalized().rotated(Vector3.UP, randf_range(-0.9, 0.9))
	var pos := cam.global_position + back * randf_range(2.0, 5.0)
	match randi() % 12:
		0:
			_play_at("zombie_step_1", pos, 2.0, 0.8)
			get_tree().create_timer(0.45, false).timeout.connect(func():
				if is_instance_valid(self) and is_inside_tree():
					_play_at("zombie_step_2", pos + back * -0.6, 3.0, 0.8))
		1:
			_play_at("whisper_%d" % (randi() % 3 + 1), cam.global_position + back * 0.8, -6.0, randf_range(0.85, 1.0))
		2:
			_play_at("board_tear", pos + back * 6.0, -4.0, 0.6)
		3:
			_play_at("scream_far", pos + back * 25.0, -2.0, randf_range(0.8, 1.1))
		4:
			_play_at("creak", pos, 0.0, 0.7)
		5:
			_play_at("zombie_roar_2", pos, -14.0, 0.45) # low breath
		6:
			_play_at("knock", pos + back * 3.0, -4.0, randf_range(0.85, 1.0))
		7:
			_play_at("metal_scrape", pos + back * 8.0, -8.0, randf_range(0.6, 0.9))
		8:
			# Running footsteps straight at you... then nothing
			for k in range(6):
				var kp := pos + back * (6.0 - k * 1.1)
				get_tree().create_timer(0.22 * k, false).timeout.connect(func():
					if is_instance_valid(self) and is_inside_tree():
						_play_at("zombie_step_%d" % (k % 2 + 1), kp, 4.0, 1.1))
		9:
			_play_at("whisper_%d" % (randi() % 3 + 1), pos, -4.0, 0.6)
			_play_at("whisper_%d" % (randi() % 3 + 1), cam.global_position - back * 3.0, -8.0, 0.75)
		10:
			_play_at("whisper_eerie", pos, -2.0, randf_range(0.92, 1.08))
		11:
			_play_at("fluorescent_buzz", pos, -5.0, randf_range(0.92, 1.08))


func _play_at(clip: String, pos: Vector3, db: float, pitch: float) -> void:
	var st := GameState.get_sfx_stream(clip)
	if st == null:
		return
	var p := AudioStreamPlayer3D.new()
	p.stream = st
	p.bus = &"SFX"
	p.volume_db = db
	p.pitch_scale = pitch
	p.unit_size = 5.0
	p.max_distance = 60.0
	add_child(p)
	p.global_position = pos
	p.finished.connect(p.queue_free)
	p.play()


# The player's stress heartbeat calls this so the fear tunnel throbs with it
func pulse() -> void:
	_pulse = 1.0

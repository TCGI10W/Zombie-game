extends Node
## THE NIGHT SHIFT -- director for HORROR mode.
##
## Replaces the old director, which ran six independent random timers, flashed
## words on screen for 0.1-0.18 s, toggled `.visible` on every OmniLight3D
## while the arena rewrote `light_energy` every frame, and applied a second
## round of darkening on top of the arena's own.
##
## What it does now
##   * a four-state machine with a real intensity curve over a 12-round run
##       DORMANT -> TENSION -> HUNT -> TENSION -> HUNT ... -> CLIMAX -> DAWN
##     Every transition has an explicit, logged condition and a minimum dwell.
##   * a scare BUDGET. Budget accrues at a rate set by the state and the
##     difficulty; every scare costs budget, has its own cooldown, and gets
##     more expensive each time it repeats inside a round -- so the director
##     rotates scares instead of spamming the cheap ones.
##   * lamp state is owned by HorrorLightGrid. This file only ever *requests*
##     kills / relights; it never touches a light.
##   * difficulty really scales: GameState.horror() is no longer clamped to
##     0.80-1.0, and `ht` (0..1 across the difficulty table) drives budget
##     rate, dwell times, blackout length, max dark rooms, wisp count and the
##     Lamplighter's health.
##   * DREAD replaces "fear". It is not decoration: at 0.45 the HUD starts
##     going dark, at 0.60 breakers crank slower, at 0.70 wisps multiply and
##     the Lamplighter closes faster, at 0.85 you cough (and they hear it).

signal state_changed(from_state: int, to_state: int)
signal scare_fired(id: String, cost: float, budget_left: float)
signal dread_changed(value: float)

enum State { DORMANT, TENSION, HUNT, CLIMAX, DAWN }
const STATE_NAMES: Array[String] = ["DORMANT", "TENSION", "HUNT", "CLIMAX", "DAWN"]

const WardenScript := preload("res://scripts/horror/horror_warden.gd")

## id -> cost, per-type cooldown (s), minimum state index, weight per state
const SCARES := {
	"whisper":    {"cost": 1.0, "cd": 10.0, "min": 1, "w": [0.0, 1.0, 0.6, 0.3, 0.0]},
	"creak":      {"cost": 1.2, "cd": 16.0, "min": 1, "w": [0.0, 0.9, 0.6, 0.3, 0.0]},
	"knock":      {"cost": 1.4, "cd": 18.0, "min": 1, "w": [0.0, 1.0, 0.8, 0.4, 0.0]},
	"far_scream": {"cost": 1.8, "cd": 38.0, "min": 1, "w": [0.0, 0.7, 0.9, 0.5, 0.0]},
	"music_box":  {"cost": 2.6, "cd": 85.0, "min": 1, "w": [0.0, 0.5, 0.6, 0.4, 0.0]},
	"lights_out": {"cost": 2.8, "cd": 20.0, "min": 1, "w": [0.0, 1.0, 1.0, 1.2, 0.0]},
	"wisp_pack":  {"cost": 2.4, "cd": 26.0, "min": 1, "w": [0.0, 0.8, 1.0, 1.2, 0.0]},
	"brownout":   {"cost": 2.0, "cd": 44.0, "min": 1, "w": [0.0, 0.6, 0.8, 0.9, 0.0]},
	"warden":     {"cost": 4.5, "cd": 70.0, "min": 2, "w": [0.0, 0.0, 1.0, 0.7, 0.0]},
	"blackout":   {"cost": 4.2, "cd": 110.0, "min": 2, "w": [0.0, 0.0, 0.9, 1.1, 0.0]},
}
const ESCALATION := 0.35      # each repeat of a scare inside a round costs +35%
const BUDGET_RATE: Array[float] = [0.05, 0.18, 0.30, 0.38, 0.0]
## Seconds before the next scare may fire after a state change. DORMANT and
## DAWN never fire at all (see `_tick_budget`), so their entry here must stay
## SMALL: this value is a `max()`, and a 99 here used to poison the cooldown
## for the whole round after any DORMANT entry and silence the scare system.
const GLOBAL_CD: Array[float] = [1.0, 4.2, 3.0, 2.4, 1.0]
const DREAD_HUD := 0.45
const DREAD_CRANK := 0.60
const DREAD_SWARM := 0.70
const DREAD_COUGH := 0.85

const CAPTIONS := {
	1: ["the lamps are humming.", "something counted the beds.", "you are not the first to sleep here."],
	2: ["it only walks when you are not looking.", "the keys are for you.", "hold the light."],
	3: ["she kept this building dark for nine nights.", "the last lamp is yours.", "do not run out of light."],
}

var arena: Node
var player: Node3D
var hud: Node
var wave_mgr: Node
var grid: HorrorLightGrid
var swarm: WispSwarm

var h: float = 0.0            # raw difficulty horror value (0.65 .. 1.0)
var ht: float = 0.0           # the same, rescaled 0..1 across the table
var blackout: bool = false
var dread: float = 0.0
var state: int = State.DORMANT
var intensity: float = 0.0
var budget: float = 0.0
var max_budget: float = 6.0
var log_enabled: bool = false

var _state_t: float = 0.0
var _round_t: float = 0.0
var _global_cd: float = 0.0
var _cds: Dictionary = {}
var _used: Dictionary = {}
var _warden: HorrorWarden
var _warden_cd: float = 0.0
var _warden_poll_t: float = 0.0
var _warden_out_t: float = 0.0
var _blackout_t: float = 0.0
var _blackout_restore: Array[String] = []
var _cough_t: float = 12.0
var _sting_cd: float = 0.0
var _caption_t: float = 0.0
var _caption_cd: float = 0.0
var _pulse: float = 0.0
var _glitch: float = 0.0
var _snuff: float = 0.0
var _dawn: float = 0.0
var _static: float = 0.0
var _fx: ShaderMaterial
var _caption: Label
var _drone: AudioStreamPlayer
var _ring: AudioStreamPlayer
var _hiss: AudioStreamPlayer
var _log: FileAccess
var _env: Environment
var _env_fog: float = 0.0
var _log_lines: Array[String] = []
## Game-time clock for the log. Wall-clock (Time.get_ticks_msec) is useless
## under --fixed-fps fast-forward: a headless run plays ~7x faster than real
## time, so the timestamps would not line up with the simulated rounds.
var _clock: float = 0.0
var _dead: bool = false


# ---------------------------------------------------------------------------
func setup(p_arena: Node, p_player: Node3D, p_hud: Node, p_wave_mgr: Node) -> void:
	arena = p_arena
	player = p_player
	hud = p_hud
	wave_mgr = p_wave_mgr
	h = GameState.horror()
	ht = GameState.horror_t()
	if h <= 0.0:
		set_process(false)
		return
	log_enabled = GameState.get("horror_debug_log") == true
	_open_log()
	grid = arena.get("light_grid") as HorrorLightGrid
	_apply_environment()

	swarm = WispSwarm.new()
	swarm.name = "WispSwarm"
	add_child(swarm)
	swarm.setup(arena, player, grid, self)
	swarm.max_wisps = 2 + roundi(ht * 2.0)

	max_budget = 8.0 + 4.0 * ht
	budget = 1.0
	_warden_cd = lerpf(40.0, 22.0, ht)

	if GameState.has_signal("round_changed"):
		GameState.round_changed.connect(_on_round_changed)
	if wave_mgr and wave_mgr.has_signal("run_won"):
		wave_mgr.run_won.connect(_on_run_won)
	if player and player.has_signal("damaged"):
		player.damaged.connect(_on_damaged)

	_build_fx()
	_drone = _loop("dread_loop")
	_ring = _loop("tinnitus_loop")
	_hiss = _loop("static_loop")
	_log_line("START h=%.2f ht=%.2f max_budget=%.1f wisps=%d" % [h, ht, max_budget, swarm.max_wisps])
	# GameSession builds the WaveManager (which emits round_changed for round 1)
	# BEFORE this node exists, so the first round's "light the building" pass
	# never reached us. Run it once by hand.
	_on_round_changed(GameState.current_round)
	_enter(State.DORMANT, "run start")


func _exit_tree() -> void:
	if _log:
		_log.close()


# ---------------------------------------------------------------------------
# Logging (used by the verification harness)
# ---------------------------------------------------------------------------
func _open_log() -> void:
	if not log_enabled:
		return
	_log = FileAccess.open("user://horror_director.log", FileAccess.WRITE)


func _log_line(txt: String) -> void:
	var line := "[%7.2fs r%02d] %s" % [_clock, GameState.current_round, txt]
	_log_lines.append(line)
	if _log_lines.size() > 4000:
		_log_lines.remove_at(0)
	if _log:
		_log.store_line(line)
		_log.flush()
	if log_enabled:
		print("HORROR ", line)


func log_tail(n: int = 40) -> Array[String]:
	return _log_lines.slice(maxi(0, _log_lines.size() - n), _log_lines.size())


# ---------------------------------------------------------------------------
# Environment: written ONCE here, then only the fog breathes. Nothing else
# touches it in horror mode, so there is no double darkening.
# ---------------------------------------------------------------------------
func _apply_environment() -> void:
	_env = arena.get("world_env") as Environment
	if _env == null:
		return
	_env.ambient_light_energy = lerpf(0.62, 0.48, ht)
	_env.tonemap_exposure = lerpf(1.06, 0.96, ht)
	_env.volumetric_fog_density = lerpf(0.022, 0.040, ht)
	_env_fog = _env.volumetric_fog_density
	_env.adjustment_enabled = true
	_env.adjustment_saturation = lerpf(0.92, 0.72, ht)
	_env.adjustment_contrast = lerpf(1.02, 1.10, ht)
	for d in arena.find_children("*", "DirectionalLight3D", true, false):
		var dl := d as DirectionalLight3D
		dl.light_energy = lerpf(0.44, 0.30, ht)
		dl.light_color = dl.light_color.lerp(Color(0.62, 0.70, 0.86), 0.4 * ht)


func _build_fx() -> void:
	var layer := CanvasLayer.new()
	layer.name = "HorrorFX"
	layer.layer = 0
	add_child(layer)
	var rect := ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fx = ShaderMaterial.new()
	_fx.shader = load("res://assets/shaders/horror_fx.gdshader")
	rect.material = _fx
	layer.add_child(rect)

	# Captions replaced the 0.1 s size-96 word flashes: small, low, slow.
	_caption = Label.new()
	_caption.set_anchors_preset(Control.PRESET_FULL_RECT)
	_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_caption.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_caption.add_theme_font_size_override("font_size", 21)
	_caption.add_theme_color_override("font_color", Color(0.82, 0.84, 0.88))
	_caption.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_caption.add_theme_constant_override("outline_size", 6)
	# Bottom-aligned over the full rect put the line on the very bottom pixel
	# row, underneath the HUD's flashlight meter. Lift it clear of that bar.
	_caption.offset_bottom = -84.0
	_caption.modulate.a = 0.0
	layer.add_child(_caption)


func _loop(clip: String) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	var st := _stream(clip)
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


## Horror-specific recordings live in assets/audio/horror/ and win over the
## shared bank, so this workstream never has to touch assets/audio/*.wav.
func _stream(clip: String) -> AudioStream:
	var hp := "res://assets/audio/horror/%s.wav" % clip
	if ResourceLoader.exists(hp):
		return load(hp)
	return GameState.get_sfx_stream(clip)


func _play_at(clip: String, pos: Vector3, db: float, pitch: float) -> void:
	var st := _stream(clip)
	if st == null:
		return
	var p := AudioStreamPlayer3D.new()
	p.stream = st
	p.bus = &"SFX"
	p.unit_size = 6.0
	p.max_distance = 48.0
	p.volume_db = db
	p.pitch_scale = pitch
	add_child(p)
	p.global_position = pos
	p.finished.connect(p.queue_free)
	p.play()


func _emit_banner(txt: String, col: Color) -> void:
	if player and player.has_signal("status_banner_requested"):
		player.status_banner_requested.emit(txt, col)


# ---------------------------------------------------------------------------
# Public API (kept compatible with the old director's callers)
# ---------------------------------------------------------------------------
func pulse() -> void:
	_pulse = 1.0


func glitch_pulse(amount: float) -> void:
	_glitch = maxf(_glitch, clampf(amount, 0.0, 0.7))
	GameState.play_sfx("glitch_burst", -8.0 + 6.0 * amount, randf_range(0.8, 1.2))


## No white-burn flash any more: an unseen hit costs Dread and plays one
## positional sting, on a real cooldown.
func jumpscare(amount: float) -> void:
	add_dread(0.18 * amount)
	_glitch = maxf(_glitch, clampf(0.35 * amount, 0.0, 0.6))


func add_dread(v: float) -> void:
	var before := dread
	dread = clampf(dread + v, 0.0, 1.0)
	if absf(dread - before) > 0.001:
		dread_changed.emit(dread)


func state_label() -> String:
	return STATE_NAMES[state]


func objective_text() -> String:
	var lit := 0
	var total := 0
	if grid:
		lit = grid.lit_zones().size()
		total = grid.bank_count()
	match state:
		State.DORMANT:
			return "LAMPS %d/%d  •  THE NIGHT IS YOUNG" % [lit, total]
		State.TENSION:
			return "LAMPS %d/%d  •  SOMETHING IS COUNTING THEM" % [lit, total]
		State.HUNT:
			return "LAMPS %d/%d  •  THE LAMPLIGHTER IS WALKING" % [lit, total]
		State.CLIMAX:
			return "LAMPS %d/%d  •  HOLD ON UNTIL DAWN" % [lit, total]
	return "DAWN"


## Compatibility shim: the old director had on_stalker_gone(burned).
func on_stalker_gone(burned: bool) -> void:
	on_warden_gone(_warden, burned)


func on_warden_windup(_w: Node) -> void:
	_glitch = maxf(_glitch, 0.25)
	add_dread(0.10)
	_caption_show("IT IS REACHING FOR YOU")


func on_warden_grab(_w: Node) -> void:
	add_dread(0.25)
	_glitch = maxf(_glitch, 0.55)
	_log_line("WARDEN grabbed the player")


func on_warden_release(_w: Node, broke_free: bool) -> void:
	if broke_free:
		add_dread(-0.12)
		_emit_banner("YOU TORE FREE", Color(0.75, 0.85, 0.95))
	_log_line("WARDEN released (broke_free=%s)" % str(broke_free))


func on_warden_gone(w: Node, killed: bool) -> void:
	if w == _warden:
		_warden = null
	_warden_cd = lerpf(55.0, 24.0, ht) * (0.6 if killed else 1.0)
	if killed:
		add_dread(-0.5)
		_emit_banner("THE LAMPLIGHTER IS DOWN", Color(0.85, 0.9, 1.0))
		GameState.play_sfx("level_up", -4.0, 0.8)
	_log_line("WARDEN gone killed=%s next_cd=%.0fs" % [str(killed), _warden_cd])
	if state == State.HUNT and _state_t > 20.0:
		_enter(State.TENSION, "warden gone")


func trigger_boss_blackout(duration: float = 2.6) -> void:
	if _dead or grid == null:
		return
	_blackout_restore = grid.lit_zones()
	blackout = true
	_blackout_t = maxf(duration, 2.0) * lerpf(1.0, 1.6, ht)
	for z in _blackout_restore:
		grid.kill_bank(z, true)
	GameState.play_sfx("boss_blackout", -2.0, 0.9)
	_log_line("BLACKOUT (boss) %.1fs over %d banks" % [_blackout_t, _blackout_restore.size()])


func _on_damaged(from_pos: Vector3) -> void:
	if _dead:
		return
	# A hit knocks your hand off any breaker you were cranking.
	var brk: Dictionary = arena.get("breakers") if arena and arena.get("breakers") != null else {}
	for z in brk:
		var b: Node = brk[z]
		if is_instance_valid(b) and b.has_method("interrupt"):
			b.interrupt()
	var dark := grid == null or grid.light_at(player.global_position + Vector3(0, 1.0, 0)) < 0.2
	if dark:
		add_dread(0.10)
	# One directional sting when something hits you from where you were not
	# looking -- not on every hit, and never a white flash.
	if _sting_cd > 0.0 or from_pos == Vector3.ZERO:
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var to := from_pos - cam.global_position
	to.y = 0.0
	var fwd := -cam.global_basis.z
	fwd.y = 0.0
	if to.length() > 4.0 or to.length() < 0.1:
		return
	if fwd.normalized().dot(to.normalized()) > 0.2:
		return
	_sting_cd = lerpf(26.0, 16.0, ht)
	_play_at("jumpscare_sting", from_pos, -6.0, randf_range(0.92, 1.08))
	_glitch = maxf(_glitch, 0.3)


# ---------------------------------------------------------------------------
# Round / state machine
# ---------------------------------------------------------------------------
func _on_round_changed(round_num: int) -> void:
	if _dead:
		return
	_round_t = 0.0
	_used.clear()
	_cds.clear()
	_global_cd = 3.0
	budget = maxf(budget, 1.0)
	# A blackout still running from the previous round must not re-darken the
	# freshly lit building when its timer expires.
	blackout = false
	_blackout_restore.clear()
	# Every night starts with the building lit: a breath, and a readable goal.
	if grid:
		grid.relight_all()
	_log_line("ROUND %d begins: all banks relit, budget=%.1f" % [round_num, budget])
	# `_enter` only resets the dwell clock when the state actually changes, so
	# a round that starts while we are already in the target state would
	# otherwise inherit the previous round's elapsed time and flip instantly.
	_state_t = 0.0
	if round_num >= GameState.final_round() - 1:
		_enter(State.CLIMAX, "final rounds")
	else:
		_enter(State.DORMANT, "round %d" % round_num)


func _on_run_won() -> void:
	if _dead:
		return
	_enter(State.DAWN, "the Matron is dead")


func _enter(s: int, why: String) -> void:
	if s == state:
		return
	var from := state
	state = s
	_state_t = 0.0
	_global_cd = maxf(_global_cd, GLOBAL_CD[s])
	_log_line("STATE %s -> %s (%s)  intensity=%.2f budget=%.1f dread=%.2f" % [
		STATE_NAMES[from], STATE_NAMES[s], why, intensity, budget, dread])
	state_changed.emit(from, s)
	match s:
		State.TENSION:
			_caption_show("the lamps are humming.")
		State.HUNT:
			_emit_banner("SOMETHING IS WALKING TOWARD YOU", Color(0.78, 0.55, 1.0))
		State.CLIMAX:
			_emit_banner("THE LAST NIGHT", Color(0.72, 0.5, 1.0))
			GameState.play_sfx("boss_blackout", -6.0, 0.7)
		State.DAWN:
			_start_dawn()


func _dormant_time() -> float:
	var base := 30.0 if GameState.current_round <= 1 else 16.0
	return base * lerpf(1.3, 0.7, ht)


func _tension_time() -> float:
	var r01 := clampf(float(GameState.current_round - 1) / 10.0, 0.0, 1.0)
	return lerpf(42.0, 26.0, r01) * lerpf(1.25, 0.75, ht)


func _tick_state(delta: float) -> void:
	_state_t += delta
	match state:
		State.DORMANT:
			if _state_t >= _dormant_time() and _round_live():
				_enter(State.TENSION, "dwell %.0fs" % _dormant_time())
		State.TENSION:
			if _state_t >= _tension_time():
				_enter(State.HUNT, "dwell %.0fs" % _tension_time())
		State.HUNT:
			# A hunt always ends: either the Lamplighter leaves, or its cooldown
			# expires and the night drops back to build-up.
			if _warden == null and _state_t >= 34.0:
				_enter(State.TENSION, "hunt spent")
		State.CLIMAX:
			if GameState.current_round >= GameState.final_round() and _warden == null and _state_t > 45.0 and _warden_cd <= 0.0:
				_enter(State.HUNT, "climax hunt")
		State.DAWN:
			pass


func _round_live() -> bool:
	if wave_mgr == null:
		return true
	return not bool(wave_mgr.get("in_intermission"))


# ---------------------------------------------------------------------------
# Intensity + budget
# ---------------------------------------------------------------------------
func _curve(round_num: int) -> float:
	return clampf(0.10 + 0.062 * float(round_num - 1), 0.0, 0.80)


func _update_intensity() -> void:
	var dark_frac := 1.0 - (grid.lit_fraction() if grid else 1.0)
	intensity = clampf(_curve(GameState.current_round) + 0.22 * dread + 0.12 * dark_frac, 0.0, 1.0)


func _tick_budget(delta: float) -> void:
	var rate := BUDGET_RATE[state] * lerpf(0.70, 1.40, ht)
	budget = minf(max_budget, budget + rate * delta)
	_global_cd -= delta
	_warden_cd -= delta
	for k in _cds:
		_cds[k] = float(_cds[k]) - delta
	if state == State.DORMANT or state == State.DAWN:
		return
	# The Lamplighter is what HUNT / CLIMAX *means*: it is charged to the budget
	# like everything else, but the budget may never veto it, or a state could
	# promise a hunt and then deliver nothing but whispers.
	if (state == State.HUNT or state == State.CLIMAX) and _warden == null and _warden_cd <= 0.0 and grid != null:
		_warden_poll_t -= delta
		if _warden_poll_t <= 0.0:
			_warden_poll_t = 1.5 # the spawn search is 16 nav queries + raycasts
			if _pick_warden_spawn() != Vector3.INF:
				_fire("warden")
				return
	if _global_cd > 0.0:
		return
	var pick := _choose_scare()
	if pick == "":
		return
	_fire(pick)


## Budget the director refuses to dribble away on cheap scares. Without it the
## budget sits at 0.00 and only whispers/creaks ever fire, because the global
## cooldown lets the cheapest affordable scare go the instant it can.
func _reserve() -> float:
	if state == State.HUNT or state == State.CLIMAX:
		return 2.0
	if state == State.TENSION:
		return 0.8
	return 0.0


func _cost_of(id: String) -> float:
	var base := float(SCARES[id]["cost"])
	return base * (1.0 + ESCALATION * float(_used.get(id, 0)))


func _choose_scare() -> String:
	var best := ""
	var best_w := 0.0
	var floor_budget := _reserve()
	for id in SCARES:
		if id == "warden":
			continue # spawned by the HUNT/CLIMAX gate in _tick_budget, never as filler
		var sc: Dictionary = SCARES[id]
		if int(sc["min"]) > state:
			continue
		if float(_cds.get(id, 0.0)) > 0.0:
			continue
		if _cost_of(id) > budget - floor_budget:
			continue
		if not _scare_allowed(id):
			continue
		var w: float = float((sc["w"] as Array)[state])
		if w <= 0.0:
			continue
		# novelty: a scare not yet used this round is worth more
		if int(_used.get(id, 0)) == 0:
			w *= 1.6
		# cheap scares are still less interesting than the big ones at high intensity
		w *= 0.6 + 0.9 * intensity * (float(sc["cost"]) / 4.5)
		if w > best_w:
			best_w = w
			best = id
	return best


func _scare_allowed(id: String) -> bool:
	match id:
		"warden":
			return _warden == null and _warden_cd <= 0.0
		"lights_out":
			if grid == null:
				return false
			return grid.lit_zones().size() > _max_dark_rooms() and _pick_bank_to_kill() != ""
		"wisp_pack":
			return swarm != null and swarm.can_spawn()
		"blackout":
			return grid != null and not blackout and grid.lit_zones().size() >= 2
	return true


func _fire(id: String) -> void:
	var cost := _cost_of(id)
	budget = maxf(0.0, budget - cost)
	_used[id] = int(_used.get(id, 0)) + 1
	_cds[id] = float(SCARES[id]["cd"])
	_global_cd = GLOBAL_CD[state]
	_log_line("SCARE %-10s cost=%.2f budget_left=%.2f used=%d intensity=%.2f" % [
		id, cost, budget, int(_used[id]), intensity])
	scare_fired.emit(id, cost, budget)
	_run_scare(id)


func _run_scare(id: String) -> void:
	match id:
		"whisper":
			_play_at("whisper_%d" % randi_range(1, 3), _near_player(3.0, 7.0, 1.5), -7.0, randf_range(0.92, 1.08))
			_caption_show(_pick_caption())
			add_dread(0.03)
		"creak":
			_play_at("creak", _near_player(5.0, 12.0, 2.4), -5.0, randf_range(0.8, 1.1))
		"knock":
			var p := _near_player(6.0, 14.0, 1.4)
			for i in range(randi_range(2, 4)):
				get_tree().create_timer(0.32 * float(i)).timeout.connect(func(): _play_at("knock", p, -3.0, randf_range(0.9, 1.1)))
			add_dread(0.04)
		"far_scream":
			_play_at("scream_far", _near_player(18.0, 34.0, 3.0), -4.0, randf_range(0.85, 1.05))
			add_dread(0.05)
		"music_box":
			_play_at("music_box", _near_player(9.0, 20.0, 1.6), -6.0, randf_range(0.95, 1.05))
			add_dread(0.06)
		"brownout":
			if grid:
				for z in grid.lit_zones():
					grid.drain_bank(z, 0.45, 5.0)
			GameState.play_sfx("fluorescent_buzz", -6.0, randf_range(0.9, 1.1))
		"lights_out":
			var z := _pick_bank_to_kill()
			if z != "":
				grid.kill_bank(z)
				GameState.play_sfx("fluorescent_buzz", -3.0, randf_range(0.8, 1.0))
				_caption_show("the %s goes dark." % _zone_title(z))
				add_dread(0.05)
		"wisp_pack":
			var n := 1 + (1 if dread >= DREAD_SWARM else 0) + (1 if ht >= 0.6 else 0)
			for i in range(n):
				if swarm and swarm.can_spawn():
					swarm.spawn_at_edge()
			GameState.play_sfx("glitch_burst", -10.0, randf_range(0.7, 0.9))
		"warden":
			_spawn_warden()
		"blackout":
			_run_blackout()


func _max_dark_rooms() -> int:
	match state:
		State.TENSION:
			return 2 + roundi(ht * 2.0)
		State.HUNT:
			return 4 + roundi(ht * 2.0)
		State.CLIMAX:
			return 99
	return 0


func _pick_bank_to_kill() -> String:
	if grid == null:
		return ""
	var lit := grid.lit_zones()
	if lit.size() <= 1:
		return ""
	var here := grid.nearest_bank(player.global_position) if is_instance_valid(player) else ""
	# TENSION never kills your last lamp: there is always somewhere to run
	if state == State.TENSION and lit.size() <= 2 and lit.has(here):
		return ""
	if here != "" and lit.has(here) and randf() < 0.6:
		return here
	var pool: Array[String] = []
	for z in lit:
		if z != here:
			pool.append(z)
	if pool.is_empty():
		return here
	return pool[randi() % pool.size()]


func _zone_title(z: String) -> String:
	if arena == null:
		return z
	var names: Dictionary = arena.get("zone_names") if arena.get("zone_names") != null else {}
	return String(names.get(z, z)).to_lower()


func _near_player(r_min: float, r_max: float, height: float) -> Vector3:
	if not is_instance_valid(player):
		return Vector3.ZERO
	var ang := randf() * TAU
	var r := randf_range(r_min, r_max)
	return player.global_position + Vector3(cos(ang) * r, height, sin(ang) * r)


func _pick_caption() -> String:
	var pool: Array = CAPTIONS.get(mini(state, 3), CAPTIONS[1])
	return String(pool[randi() % pool.size()])


func _caption_show(txt: String) -> void:
	if _caption == null or _caption_cd > 0.0:
		return
	_caption.text = txt
	_caption_cd = 9.0
	_caption_t = 0.0
	var tw := create_tween()
	tw.tween_property(_caption, "modulate:a", 0.85, 1.2)
	tw.tween_interval(3.0)
	tw.tween_property(_caption, "modulate:a", 0.0, 1.6)


# ---------------------------------------------------------------------------
# The Lamplighter
# ---------------------------------------------------------------------------
func _spawn_warden() -> void:
	if _warden != null or grid == null:
		return
	var p := _pick_warden_spawn()
	if p == Vector3.INF:
		return
	var r := GameState.current_round
	var hp := (300.0 + 500.0 * ht) * (1.0 + 0.08 * float(maxi(0, r - 1)))
	var matron := state == State.CLIMAX and r >= GameState.final_round()
	var w: HorrorWarden = WardenScript.new()
	w.name = "Lamplighter"
	w.setup(self, player, grid, arena, hp, matron)
	add_child(w)
	w.global_position = p
	w.aggression = clampf(0.25 + dread * 0.8 + 0.05 * float(r), 0.0, 1.0)
	_warden = w
	_play_at("stalker_shriek", p + Vector3(0, 2.0, 0), -4.0, randf_range(0.85, 0.95))
	add_dread(0.08)
	_log_line("WARDEN released at %s hp=%.0f matron=%s aggr=%.2f" % [str(p.snapped(Vector3.ONE * 0.1)), hp, str(matron), w.aggression])


func _pick_warden_spawn() -> Vector3:
	if not is_instance_valid(player):
		return Vector3.INF
	var w3d := player.get_world_3d()
	var map: RID = w3d.navigation_map
	var base := player.global_position
	var best := Vector3.INF
	var best_score := -INF
	for i in range(16):
		var ang := randf() * TAU
		var r := randf_range(20.0, 32.0)
		var cand := NavigationServer3D.map_get_closest_point(map, base + Vector3(cos(ang) * r, 0.0, sin(ang) * r))
		if cand == Vector3.ZERO or absf(cand.y - base.y) > 2.0:
			continue
		var score := -cand.distance_to(base) * 0.03
		if grid:
			score -= grid.light_at(cand + Vector3(0, 1.0, 0)) * 3.0
		var q := PhysicsRayQueryParameters3D.create(base + Vector3(0, 1.7, 0), cand + Vector3(0, 1.7, 0), 1)
		if w3d.direct_space_state.intersect_ray(q).is_empty():
			score -= 1.5 # never spawn it in plain sight
		if score > best_score:
			best_score = score
			best = cand
	return best


# ---------------------------------------------------------------------------
# Blackout: every lit bank dies, then the ones that were lit come back.
# ---------------------------------------------------------------------------
func _run_blackout() -> void:
	if grid == null or blackout:
		return
	_blackout_restore = grid.lit_zones()
	if _blackout_restore.is_empty():
		return
	blackout = true
	_blackout_t = lerpf(7.0, 12.0, ht)
	for z in _blackout_restore:
		grid.kill_bank(z)
	GameState.play_sfx("boss_blackout", -3.0, 1.0)
	add_dread(0.12)
	_caption_show("every lamp at once.")


func _tick_blackout(delta: float) -> void:
	if not blackout:
		return
	_blackout_t -= delta
	if _blackout_t > 0.0:
		return
	blackout = false
	if grid:
		for z in _blackout_restore:
			grid.relight_bank(z)
	_blackout_restore.clear()
	_log_line("BLACKOUT over")


# ---------------------------------------------------------------------------
# Dread
# ---------------------------------------------------------------------------
func _tick_dread(delta: float) -> void:
	if not is_instance_valid(player):
		return
	var here := player.global_position + Vector3(0, 1.0, 0)
	var light := grid.light_at(here) if grid else 1.0
	var v := 0.0
	v += 0.035 * (1.0 - light)
	v -= 0.055 * light
	if _warden != null and is_instance_valid(_warden):
		var d := _warden.global_position.distance_to(player.global_position)
		if d < 12.0:
			v += 0.05 * (1.0 - d / 12.0) * (1.4 if _warden.observed else 1.0)
	if swarm:
		for w in swarm.wisps:
			if is_instance_valid(w) and w.global_position.distance_to(here) < 6.0:
				v += 0.03
	v *= lerpf(0.75, 1.25, ht)
	add_dread(v * delta)
	# drive the player's own fear meter so sway / spread / stamina / heartbeat
	# all respond without this workstream editing player_controller.gd
	if player.get("fear") != null:
		player.set("fear", dread)

	# Consequences
	var breakers: Dictionary = arena.get("breakers") if arena and arena.get("breakers") != null else {}
	for z in breakers:
		var b: Node = breakers[z]
		if is_instance_valid(b) and b.get("crank_scale") != null:
			b.set("crank_scale", 1.0 + maxf(0.0, dread - DREAD_CRANK) * 2.2)
	if dread >= DREAD_SWARM and swarm:
		swarm.max_wisps = 2 + roundi(ht * 2.0) + 1
	if dread >= DREAD_COUGH:
		_cough_t -= delta
		if _cough_t <= 0.0:
			_cough_t = randf_range(11.0, 17.0)
			GameState.play_sfx("player_cough", -5.0, randf_range(0.95, 1.05))
			ZombieEnemy.broadcast_sound(get_tree(), player.global_position, 16.0, false, "cough")


## Belt and braces: the Lamplighter retires itself after MAX_LIFE, but if it
## ever gets wedged in geometry the whole HUNT state would hang forever.
func _tick_warden_watchdog(delta: float) -> void:
	if _warden == null:
		_warden_out_t = 0.0
		return
	if not is_instance_valid(_warden):
		_warden = null
		return
	_warden_out_t += delta
	if _warden_out_t > 95.0:
		_log_line("WARDEN watchdog: banishing a wedged Lamplighter after %.0fs" % _warden_out_t)
		_warden_out_t = 0.0
		_warden.banish(false)


func _start_dawn() -> void:
	_dead = true
	if grid:
		grid.relight_all(true)
	if _warden and is_instance_valid(_warden):
		_warden.banish(false)
	_emit_banner("DAWN. THE LAMPLIGHTER IS GONE.", Color(1.0, 0.86, 0.55))
	GameState.play_sfx("power_on", -2.0, 1.0)
	var tw := create_tween()
	tw.tween_property(self, "_dawn", 1.0, 9.0)
	dread = 0.0
	dread_changed.emit(0.0)
	_log_line("DAWN: run won")


# ---------------------------------------------------------------------------
func _process(delta: float) -> void:
	_clock += delta
	_pulse = move_toward(_pulse, 0.0, delta * 2.6)
	_glitch = move_toward(_glitch, 0.0, delta * 1.5)
	_snuff = move_toward(_snuff, 0.0, delta * 0.9)
	_caption_cd -= delta
	_sting_cd -= delta
	if not is_instance_valid(player) or player.get("is_dead") == true:
		_apply_fx(delta)
		return

	_update_intensity()
	_tick_state(delta)
	_tick_blackout(delta)
	_tick_budget(delta)
	_tick_warden_watchdog(delta)
	if state != State.DAWN:
		_tick_dread(delta)

	# The static bed rises as the Lamplighter gets close
	var near := 1.0
	if _warden != null and is_instance_valid(_warden):
		near = clampf(_warden.dist / 26.0, 0.0, 1.0)
	_static = move_toward(_static, (1.0 - near) * 0.5, delta * 0.8)
	_set_vol(_drone, 0.10 + 0.5 * intensity, delta)
	_set_vol(_ring, clampf(dread - 0.55, 0.0, 0.45) * 1.2, delta)
	_set_vol(_hiss, _static * 0.55, delta)
	_apply_fx(delta)


func _set_vol(p: AudioStreamPlayer, lin: float, delta: float) -> void:
	if p == null:
		return
	p.volume_db = lerpf(p.volume_db, linear_to_db(maxf(0.0001, lin)), clampf(delta * 2.0, 0.0, 1.0))


func _apply_fx(_delta: float) -> void:
	if _fx == null:
		return
	_fx.set_shader_parameter("dread", dread if not _dead else 0.0)
	_fx.set_shader_parameter("pulse", _pulse)
	_fx.set_shader_parameter("glitch", _glitch)
	_fx.set_shader_parameter("static_amt", _static)
	_fx.set_shader_parameter("snuff", _snuff)
	_fx.set_shader_parameter("dawn", _dawn)
	if _env:
		_env.volumetric_fog_density = _env_fog * (1.0 + 0.35 * intensity)


## Called by a Gloom Wisp when it takes the player's flashlight.
func on_wisp_snuff() -> void:
	_snuff = 1.0


func debug_snapshot() -> Dictionary:
	return {
		"state": STATE_NAMES[state],
		"round": GameState.current_round,
		"intensity": intensity,
		"budget": budget,
		"max_budget": max_budget,
		"dread": dread,
		"lit": grid.lit_zones().size() if grid else -1,
		"dark": grid.dark_zones().size() if grid else -1,
		"wisps": swarm.alive() if swarm else 0,
		"warden": _warden != null and is_instance_valid(_warden),
		"used": _used.duplicate(),
	}

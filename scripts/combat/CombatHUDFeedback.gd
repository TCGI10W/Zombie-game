class_name CombatHUDFeedback
extends Control
## Combat feedback layer: hitmarkers + confirm sounds, incoming-fire chevrons,
## camera punch and the damage_flinch full-screen shader.
##
## Standalone; does not replace game_hud.gd. Put it under a CanvasLayer, then:
##   hud.connect_to_ballistics(BallisticsManager.get_singleton(), player)
##   hud.register_incoming_fire(attacker.global_position)
##   hud.set_health_ratio(0.4)

enum HitmarkerType { NORMAL, HEADSHOT, KILL }

const FLINCH_SHADER_PATH: String = "res://assets/shaders/damage_flinch.gdshader"
const HM_SCALE_START: float = 1.45
const HM_SCALE_TIME: float = 0.11
const HM_HOLD_TIME: float = 0.16
const HM_FADE_TIME: float = 0.18
const CHEVRON_LIFETIME: float = 1.4
const MAX_CHEVRONS: int = 6

const COLOR_NORMAL: Color = Color(1.0, 1.0, 1.0)
const COLOR_HEADSHOT: Color = Color(1.0, 0.6, 0.12)
const COLOR_HEADSHOT_OUTER: Color = Color(0.95, 0.16, 0.1)
const COLOR_KILL: Color = Color(0.95, 0.1, 0.08)
const COLOR_CHEVRON: Color = Color(0.95, 0.18, 0.12)

## Camera that gets punched and that chevron yaw is measured from (defaults to the viewport camera).
@export var camera_path: NodePath
## Optional external spring (CameraRecoilSpring / Spring3D-style) with impulse(Vector3).
@export var recoil_spring_path: NodePath
## When no external spring is set, apply the built-in spring's offset to the camera rotation.
@export var apply_camera_punch: bool = true
@export var punch_strength: float = 0.9
@export var chevron_radius: float = 150.0
@export var suppression_decay: float = 0.55

## Plays the synthesised confirm/ping sounds.
var sounds_enabled: bool = true
## If valid, receives the built-in spring offset every frame (pitch, yaw, roll radians)
## instead of the HUD touching the camera. Use when the camera rotation is rebuilt each frame.
var punch_sink: Callable = Callable()

var last_hitmarker_type: int = -1
var hitmarker_count: int = 0
var last_sound: StringName = &""

var _hm_time: float = 999.0
var _hm_type: int = HitmarkerType.NORMAL
var _chevrons: Array[Dictionary] = []
var _health_ratio: float = 1.0
var _suppression: float = 0.0
var _flinch: float = 0.0

var _overlay: ColorRect = null
var _flinch_mat: ShaderMaterial = null
var _marks: Control = null
var _players: Dictionary = {}
var _spring := PunchSpring.new()
var _applied_punch: Vector3 = Vector3.ZERO


## Small damped spring (x'' = -k x - c x') used when no external Spring3D is supplied.
class PunchSpring:
	extends RefCounted
	var offset: Vector3 = Vector3.ZERO
	var velocity: Vector3 = Vector3.ZERO
	var stiffness: float = 210.0
	var damping: float = 19.0

	func impulse(v: Vector3) -> void:
		velocity += v

	func step(dt: float) -> void:
		var acc: Vector3 = -offset * stiffness - velocity * damping
		velocity += acc * dt
		offset += velocity * dt


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	_overlay = ColorRect.new()
	_overlay.name = "DamageFlinch"
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_flinch_mat = ShaderMaterial.new()
	_flinch_mat.shader = load(FLINCH_SHADER_PATH) as Shader
	_overlay.material = _flinch_mat
	add_child(_overlay)

	_marks = Control.new()
	_marks.name = "Marks"
	_marks.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_marks.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_marks.draw.connect(_draw_marks)
	add_child(_marks)

	_build_sounds()
	_push_shader_params()


# ----------------------------------------------------------------- public API

func connect_to_ballistics(mgr: BallisticsManager, shooter: Node = null) -> void:
	if mgr == null:
		return
	mgr.hit_registered.connect(func(info: Dictionary) -> void:
		var src: Node = info.get("shooter") as Node
		if shooter == null or src == shooter:
			on_ballistic_hit(info))


func bind_player_health(hc: HealthComponent) -> void:
	if hc == null:
		return
	hc.damaged.connect(func(_a: float, _h: bool, _p: Vector3, _i: Vector3) -> void:
		set_health_ratio(hc.get_health_ratio()))
	set_health_ratio(hc.get_health_ratio())


func on_ballistic_hit(info: Dictionary) -> void:
	var killed: bool = info.get("killed", false)
	var headshot: bool = info.get("headshot", false)
	if killed:
		show_hitmarker(HitmarkerType.KILL)
	elif headshot:
		show_hitmarker(HitmarkerType.HEADSHOT)
	else:
		show_hitmarker(HitmarkerType.NORMAL)


func show_hitmarker(kind: int) -> void:
	_hm_type = kind
	_hm_time = 0.0
	last_hitmarker_type = kind
	hitmarker_count += 1
	match kind:
		HitmarkerType.KILL:
			_play(&"kill_confirm")
		HitmarkerType.HEADSHOT:
			_play(&"headshot_ping")
		_:
			_play(&"hit_confirm")
	_marks.queue_redraw()


## Current hitmarker scale (1.45 -> 1.0 over 0.11 s).
func get_hitmarker_scale() -> float:
	var t: float = clampf(_hm_time / HM_SCALE_TIME, 0.0, 1.0)
	return lerpf(HM_SCALE_START, 1.0, 1.0 - pow(1.0 - t, 2.0))


func is_hitmarker_visible() -> bool:
	return _hm_time < HM_SCALE_TIME + HM_HOLD_TIME + HM_FADE_TIME


## Incoming fire from a shooter at attacker_global_pos.
func register_incoming_fire(attacker_global_pos: Vector3, strength: float = 1.0) -> void:
	var yaw: float = relative_yaw_to(attacker_global_pos)
	_chevrons.append({"yaw": yaw, "t": 0.0})
	while _chevrons.size() > MAX_CHEVRONS:
		_chevrons.remove_at(0)
	_suppression = clampf(_suppression + 0.35 * strength, 0.0, 1.0)
	_flinch = clampf(_flinch + 0.6 * strength, 0.0, 1.0)
	# Punch toward the impact side: yaw/roll toward the shooter, pitch kicks up.
	var k: float = punch_strength * strength
	var punch := Vector3(cos(yaw) * 0.35 * k + 0.25 * k, -sin(yaw) * 0.6 * k, -sin(yaw) * 0.45 * k)
	var ext: Node = get_node_or_null(recoil_spring_path) if not recoil_spring_path.is_empty() else null
	if ext != null and ext.has_method("impulse"):
		ext.call("impulse", punch)
	else:
		_spring.impulse(punch)
	_play(&"incoming_thud")
	_marks.queue_redraw()


## Yaw of a world point relative to the camera's facing, radians. 0 = ahead, +PI/2 = right.
func relative_yaw_to(world_pos: Vector3) -> float:
	var cam: Camera3D = _get_camera()
	if cam == null:
		return 0.0
	var local: Vector3 = cam.global_transform.basis.inverse() * (world_pos - cam.global_position)
	return atan2(local.x, -local.z)


func get_chevron_yaws() -> Array[float]:
	var out: Array[float] = []
	for c in _chevrons:
		var y: float = c["yaw"]
		out.append(y)
	return out


func get_punch_offset() -> Vector3:
	return _spring.offset


func set_health_ratio(ratio: float) -> void:
	_health_ratio = clampf(ratio, 0.0, 1.0)
	_push_shader_params()


func get_suppression() -> float:
	return _suppression


func get_shader_param(param: StringName) -> float:
	var v: float = float(_flinch_mat.get_shader_parameter(param))
	return v


# ----------------------------------------------------------------- update / draw

func _process(delta: float) -> void:
	_hm_time += delta
	for i in range(_chevrons.size() - 1, -1, -1):
		var t: float = _chevrons[i]["t"]
		t += delta
		if t >= CHEVRON_LIFETIME:
			_chevrons.remove_at(i)
		else:
			_chevrons[i]["t"] = t
	_suppression = maxf(0.0, _suppression - suppression_decay * delta)
	_flinch = maxf(0.0, _flinch - 3.0 * delta)
	_spring.step(delta)
	if punch_sink.is_valid():
		punch_sink.call(_spring.offset)
	elif apply_camera_punch and recoil_spring_path.is_empty():
		var cam: Camera3D = _get_camera()
		if cam != null:
			cam.rotation += _spring.offset - _applied_punch
			_applied_punch = _spring.offset
	_push_shader_params()
	if is_hitmarker_visible() or not _chevrons.is_empty():
		_marks.queue_redraw()


func _push_shader_params() -> void:
	if _flinch_mat == null:
		return
	_flinch_mat.set_shader_parameter("health_ratio", _health_ratio)
	_flinch_mat.set_shader_parameter("suppression_intensity", _suppression)
	_flinch_mat.set_shader_parameter("flinch", _flinch)
	_overlay.visible = _health_ratio < 0.999 or _suppression > 0.001 or _flinch > 0.001


func _draw_marks() -> void:
	var center: Vector2 = _marks.size * 0.5
	if is_hitmarker_visible():
		var s: float = get_hitmarker_scale()
		var fade_t: float = clampf((_hm_time - HM_SCALE_TIME - HM_HOLD_TIME) / HM_FADE_TIME, 0.0, 1.0)
		var alpha: float = 1.0 - fade_t
		var col: Color = COLOR_NORMAL
		var w: float = 2.2
		if _hm_type == HitmarkerType.HEADSHOT:
			col = COLOR_HEADSHOT
		elif _hm_type == HitmarkerType.KILL:
			col = COLOR_KILL
			w = 2.8
		_draw_ticks(center, 7.0 * s, 10.0 * s, w, col, alpha)
		if _hm_type == HitmarkerType.HEADSHOT:
			_draw_ticks(center, 20.0 * s, 6.0 * s, 1.8, COLOR_HEADSHOT_OUTER, alpha)
	for c in _chevrons:
		var yaw: float = c["yaw"]
		var t: float = c["t"]
		var a: float = 1.0 - smoothstep(CHEVRON_LIFETIME * 0.55, CHEVRON_LIFETIME, t)
		_draw_chevron(center, yaw, a)


func _draw_ticks(center: Vector2, gap: float, length: float, width: float, col: Color, alpha: float) -> void:
	var shadow := Color(0, 0, 0, 0.55 * alpha)
	var c := Color(col.r, col.g, col.b, alpha)
	for d in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
		var dir: Vector2 = (d as Vector2).normalized()
		var a: Vector2 = center + dir * gap
		var b: Vector2 = center + dir * (gap + length)
		_marks.draw_line(a + Vector2(1, 1), b + Vector2(1, 1), shadow, width + 1.0, true)
		_marks.draw_line(a, b, c, width, true)


func _draw_chevron(center: Vector2, yaw: float, alpha: float) -> void:
	# Screen up = camera forward; rotate clockwise by yaw.
	var fwd := Vector2(sin(yaw), -cos(yaw))
	var side := Vector2(-fwd.y, fwd.x)
	var tip: Vector2 = center + fwd * (chevron_radius + 16.0)
	var base: Vector2 = center + fwd * chevron_radius
	var pts := PackedVector2Array([
		base + side * 22.0, tip, base - side * 22.0,
		base - side * 22.0 + fwd * 6.0, tip + fwd * 7.0, base + side * 22.0 + fwd * 6.0,
	])
	_marks.draw_colored_polygon(pts, Color(COLOR_CHEVRON.r, COLOR_CHEVRON.g, COLOR_CHEVRON.b, 0.85 * alpha))


func _get_camera() -> Camera3D:
	if not camera_path.is_empty():
		var n: Node = get_node_or_null(camera_path)
		if n is Camera3D:
			return n as Camera3D
	return get_viewport().get_camera_3d()


# ----------------------------------------------------------------- sounds (synthesised, original)

func _build_sounds() -> void:
	var bus: StringName = &"SFX" if AudioServer.get_bus_index("SFX") >= 0 else &"Master"
	var defs: Dictionary = {
		&"hit_confirm": _synth_hit_confirm(),
		&"headshot_ping": _synth_headshot_ping(),
		&"kill_confirm": _synth_kill_confirm(),
		&"incoming_thud": _synth_incoming_thud(),
	}
	for key in defs:
		var p := AudioStreamPlayer.new()
		p.name = String(key)
		p.stream = defs[key] as AudioStreamWAV
		p.bus = bus
		p.volume_db = -6.0
		add_child(p)
		_players[key] = p


func _play(key: StringName) -> void:
	last_sound = key
	if not sounds_enabled:
		return
	var p: AudioStreamPlayer = _players.get(key) as AudioStreamPlayer
	if p != null and p.is_inside_tree():
		p.play()


func _make_wav(samples: PackedFloat32Array) -> AudioStreamWAV:
	var bytes := PackedByteArray()
	bytes.resize(samples.size() * 2)
	for i in samples.size():
		var v: int = int(clampf(samples[i], -1.0, 1.0) * 32767.0)
		bytes.encode_s16(i * 2, v)
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = 44100
	w.stereo = false
	w.data = bytes
	return w


func _synth(duration: float, gen: Callable) -> AudioStreamWAV:
	var n: int = int(duration * 44100.0)
	var s := PackedFloat32Array()
	s.resize(n)
	for i in n:
		var t: float = float(i) / 44100.0
		var attack: float = clampf(t / 0.0015, 0.0, 1.0)
		var v: float = gen.call(t)
		s[i] = v * attack
	return _make_wav(s)


func _synth_hit_confirm() -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	return _synth(0.06, func(t: float) -> float:
		return (sin(TAU * 2350.0 * t) * 0.6 + rng.randf_range(-0.25, 0.25)) * exp(-t * 85.0))


func _synth_headshot_ping() -> AudioStreamWAV:
	return _synth(0.3, func(t: float) -> float:
		var body: float = sin(TAU * 1820.0 * t) + 0.5 * sin(TAU * 3910.0 * t) + 0.22 * sin(TAU * 5530.0 * t)
		return body * 0.42 * exp(-t * 13.0))


func _synth_kill_confirm() -> AudioStreamWAV:
	return _synth(0.24, func(t: float) -> float:
		var thump: float = sin(TAU * (120.0 - 180.0 * t) * t) * exp(-t * 22.0)
		var tick: float = sin(TAU * 3050.0 * t) * exp(-t * 110.0)
		var tone: float = sin(TAU * 1380.0 * t) * exp(-t * 17.0)
		return thump * 0.55 + tick * 0.35 + tone * 0.3)


func _synth_incoming_thud() -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 23
	return _synth(0.18, func(t: float) -> float:
		var low: float = sin(TAU * 70.0 * t) * exp(-t * 18.0)
		return (low * 0.7 + rng.randf_range(-0.3, 0.3) * exp(-t * 40.0)))

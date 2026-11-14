extends Button
## One operator slot in the multiplayer lobby roster (scenes/LobbyPlayerRow.tscn).
##
## Wide calling-card banner (procedurally generated per operator) under a dark
## readability fade, prestige emblem + level, clan tag + callsign, animated
## voice-chat speaker, 4-bar latency indicator and a ready diamond. The root is
## a Button so mouse, keyboard and gamepad focus all work out of the box; the
## lobby listens to `activated` / `hovered` and drives live state through the
## set_* methods. Real peers plug in through MultiplayerLobby.upsert_peer().

signal activated(peer_id: int)
signal hovered(peer_id: int)

const AMBER := Color("#FF8A00")
const CYAN := Color("#00E5FF")
const GREEN := Color(0.32, 0.95, 0.56)
const RED := Color(1.0, 0.27, 0.22)
const YELLOW := Color(1.0, 0.8, 0.25)
const TEXT := Color(0.92, 0.95, 1.0, 0.96)
const DIM := Color(0.62, 0.70, 0.78, 0.85)

const ROW_H := 66.0
const CARD_W := 256
const CARD_H := 66

var peer_id: int = 0
var callsign: String = "OPERATOR"
var clan: String = ""
var level: int = 1
var prestige: int = 0
var accent: Color = CYAN
var card_seed: int = 0
var latency_ms: int = 24
var is_local: bool = false
var is_bot: bool = false
var team_id: int = 0
var is_ready: bool = false
var muted: bool = false
var talking: bool = false
var status_text: String = ""
var status_color: Color = DIM

var _font_ui: Font
var _font_mono: Font
var _time := 0.0
var _talk_phase := 0.0
var _hover_t := 0.0
var _hovered := false

static var _card_cache: Dictionary = {}

@onready var _card: TextureRect = $Card
@onready var _glow: ColorRect = $HoverGlow
@onready var _bar: ColorRect = $AccentBar
@onready var _emblem: Control = $Emblem
@onready var _level: Label = $LevelLabel
@onready var _clan: Label = $NameRow/ClanLabel
@onready var _name: Label = $NameRow/NameLabel
@onready var _status: Label = $StatusLabel
@onready var _speaker: Control = $Speaker
@onready var _latency: Control = $LatencyBars
@onready var _ping: Label = $PingLabel
@onready var _ready_mark: Control = $ReadyMark


func _ready() -> void:
	_font_ui = ThemeDB.fallback_font
	_font_mono = ThemeDB.fallback_font
	flat = true
	focus_mode = Control.FOCUS_ALL
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	custom_minimum_size = Vector2(0, ROW_H)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var empty := StyleBoxEmpty.new()
	for s: String in ["normal", "hover", "pressed", "disabled", "hover_pressed"]:
		add_theme_stylebox_override(s, empty)
	var focus := StyleBoxFlat.new()
	focus.bg_color = Color(0, 0, 0, 0)
	focus.border_color = Color(AMBER, 0.9)
	focus.set_border_width_all(1)
	focus.border_width_left = 4
	add_theme_stylebox_override("focus", focus)

	_emblem.draw.connect(_draw_emblem)
	_speaker.draw.connect(_draw_speaker)
	_latency.draw.connect(_draw_latency)
	_ready_mark.draw.connect(_draw_ready)
	pressed.connect(func() -> void: activated.emit(peer_id))
	mouse_entered.connect(_on_hover.bind(true))
	mouse_exited.connect(_on_hover.bind(false))
	focus_entered.connect(_on_hover.bind(true))
	focus_exited.connect(_on_hover.bind(false))
	_apply()


func setup(d: Dictionary, font_ui: Font, font_mono: Font) -> void:
	_font_ui = font_ui
	_font_mono = font_mono
	peer_id = int(d.get("peer_id", 0))
	callsign = String(d.get("name", "OPERATOR"))
	clan = String(d.get("clan", ""))
	level = int(d.get("level", 1))
	prestige = int(d.get("prestige", 0))
	accent = d.get("accent", CYAN)
	card_seed = int(d.get("card_seed", peer_id * 7 + 13))
	latency_ms = int(d.get("latency", 24))
	is_local = bool(d.get("is_local", false))
	is_bot = bool(d.get("is_bot", false))
	team_id = int(d.get("team", 0))
	is_ready = bool(d.get("ready", false))
	muted = bool(d.get("muted", false))
	status_text = String(d.get("status", ""))
	status_color = d.get("status_color", DIM)
	if is_local:
		accent = AMBER
	if is_inside_tree():
		_apply()


func _apply() -> void:
	if _card == null:
		return
	name = "Row_%d" % peer_id
	_card.texture = _card_texture(card_seed, accent)
	_clan.text = ("[%s] " % clan) if clan != "" else ""
	_clan.add_theme_font_override("font", _font_mono)
	_clan.add_theme_font_size_override("font_size", 13)
	_clan.add_theme_color_override("font_color", Color(AMBER, 0.95) if not is_local else AMBER)
	_name.text = callsign
	_name.add_theme_font_override("font", _font_ui)
	_name.add_theme_font_size_override("font_size", 17)
	_name.add_theme_color_override("font_color", TEXT)
	_level.text = "LVL %d" % level
	_level.add_theme_font_override("font", _font_mono)
	_level.add_theme_font_size_override("font_size", 10)
	_level.add_theme_color_override("font_color", Color(accent, 0.95))
	_status.add_theme_font_override("font", _font_mono)
	_status.add_theme_font_size_override("font_size", 11)
	_ping.add_theme_font_override("font", _font_mono)
	_ping.add_theme_font_size_override("font_size", 11)
	_bar.color = accent if (is_local or _hovered) else Color(accent, 0.35)
	_refresh_status()
	set_latency(latency_ms)
	_emblem.queue_redraw()
	_speaker.queue_redraw()
	_ready_mark.queue_redraw()


func _refresh_status() -> void:
	var t := status_text
	var c := status_color
	if is_local:
		t = "YOU  //  " + ("READY" if is_ready else "NOT READY")
		c = GREEN if is_ready else AMBER
	elif is_ready:
		t = "READY"
		c = GREEN
	elif t == "":
		t = "HOST" if peer_id == 1 else "STANDBY"
		c = CYAN if peer_id == 1 else DIM
	if is_bot:
		t += "  //  AI"
	_status.text = t
	_status.add_theme_color_override("font_color", c)


func set_latency(ms: int) -> void:
	latency_ms = ms
	if _ping == null:
		return
	if ms < 0:
		_ping.text = "--"
		_ping.add_theme_color_override("font_color", DIM)
	else:
		_ping.text = "%dms" % ms
		_ping.add_theme_color_override("font_color", _lat_color())
	_latency.queue_redraw()


func set_ready(v: bool) -> void:
	is_ready = v
	_refresh_status()
	if _ready_mark:
		_ready_mark.queue_redraw()


func set_muted(v: bool) -> void:
	muted = v
	if v:
		talking = false
	if _speaker:
		_speaker.queue_redraw()


func set_talking(v: bool) -> void:
	if muted:
		v = false
	if v and not talking:
		_talk_phase = randf() * TAU
	talking = v


func set_status(text: String, col: Color) -> void:
	status_text = text
	status_color = col
	_refresh_status()


func _lat_color() -> Color:
	if latency_ms < 0:
		return DIM
	if latency_ms < 60:
		return GREEN
	if latency_ms < 100:
		return YELLOW
	return RED


func _on_hover(on: bool) -> void:
	_hovered = on
	if on:
		hovered.emit(peer_id)
	var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	t.tween_property(_glow, "color", Color(AMBER, 0.09 if on else 0.0), 0.14)
	t.tween_property(_bar, "offset_right", 7.0 if on else 4.0, 0.14)
	_bar.color = accent if (is_local or on) else Color(accent, 0.35)


func _process(delta: float) -> void:
	_time += delta
	if talking:
		_speaker.queue_redraw()


# ------------------------------------------------------------------ drawing

func _draw_emblem() -> void:
	var c := _emblem
	var col := Color(accent, 0.95)
	var shield := PackedVector2Array([
		Vector2(17, 1), Vector2(31, 7), Vector2(31, 19), Vector2(17, 33), Vector2(3, 19), Vector2(3, 7)])
	c.draw_polyline(shield + PackedVector2Array([shield[0]]), Color(col, 0.55), 1.5)
	var chevrons := clampi(prestige + 1, 1, 4)
	for i in chevrons:
		var y := 11.0 + i * 5.0
		c.draw_polyline(PackedVector2Array([Vector2(9, y), Vector2(17, y + 4), Vector2(25, y)]), col, 2.0)
	if prestige >= 1:
		c.draw_colored_polygon(PackedVector2Array([
			Vector2(17, 3), Vector2(19.5, 6.5), Vector2(17, 10), Vector2(14.5, 6.5)]), col)


func _draw_speaker() -> void:
	var c := _speaker
	var body := PackedVector2Array([
		Vector2(3, 9), Vector2(7, 9), Vector2(12, 4), Vector2(12, 20), Vector2(7, 15), Vector2(3, 15)])
	var base := Color(DIM, 0.7)
	if talking:
		base = GREEN
	c.draw_colored_polygon(body, base)
	if muted:
		c.draw_line(Vector2(14, 7), Vector2(22, 17), RED, 2.0)
		c.draw_line(Vector2(22, 7), Vector2(14, 17), RED, 2.0)
		return
	var pulse := 0.0
	if talking:
		pulse = 0.55 + 0.45 * sin(_time * 9.0 + _talk_phase)
	for i in 2:
		var r := 5.0 + i * 3.4 + (pulse * 1.6 if talking else 0.0)
		var a := (0.85 - i * 0.3) * (pulse if talking else 0.35)
		c.draw_arc(Vector2(13, 12), r, -0.85, 0.85, 12, Color(base, a), 1.6)


func _draw_latency() -> void:
	var c := _latency
	var lit := 0 if latency_ms < 0 else (4 if latency_ms < 40 else (3 if latency_ms < 70 else (2 if latency_ms < 100 else 1)))
	var col := _lat_color()
	var h := c.size.y
	for i in 4:
		var bh := h * (0.3 + 0.7 * float(i + 1) / 4.0)
		c.draw_rect(Rect2(Vector2(i * 7.0, h - bh), Vector2(5.0, bh)), col if i < lit else Color(col, 0.16))


func _draw_ready() -> void:
	var c := _ready_mark
	var col := GREEN if is_ready else Color(DIM, 0.35)
	var dia := PackedVector2Array([Vector2(6, 0), Vector2(12, 6), Vector2(6, 12), Vector2(0, 6)])
	if is_ready:
		c.draw_colored_polygon(dia, col)
	else:
		c.draw_polyline(dia + PackedVector2Array([dia[0]]), col, 1.2)


# ------------------------------------------------------- calling card texture
# Deterministic per operator: dark tinted base, one of four tactical patterns,
# a watermark ring on the right and fine grain. Cached across rows.

static func _card_texture(seed_i: int, tint: Color) -> ImageTexture:
	var key := "%d_%d" % [seed_i, tint.to_rgba32()]
	if _card_cache.has(key):
		return _card_cache[key]
	var img := Image.create(CARD_W, CARD_H, false, Image.FORMAT_RGBA8)
	var base := Color(tint, 1.0).darkened(0.86)
	var hi := Color(tint, 1.0).darkened(0.62)
	var variant := seed_i % 4
	for y in CARD_H:
		for x in CARD_W:
			var col := base
			var lift := 0.0
			match variant:
				0:
					if (x + y * 2) % 26 < 7:
						lift = 0.35
				1:
					var gx := x % 14
					var gy := y % 14
					if Vector2(gx - 7, gy - 7).length() < 2.1:
						lift = 0.5
				2:
					if absi((x % 40) - 20) / 2 + (y % 22) < 12:
						lift = 0.28
				3:
					if y % 13 == 0 or (x % 37 == 0 and y % 26 < 13):
						lift = 0.4
			if lift > 0.0:
				col = base.lerp(hi, lift)
			# Watermark ring on the right third.
			var d := Vector2(x - 218, y - 33).length()
			if absf(d - 22.0) < 1.6 or absf(d - 13.0) < 1.2:
				col = col.lerp(hi, 0.55)
			# Grain.
			var n := float((x * 73856093 ^ y * 19349663 ^ seed_i * 83492791) % 1000) / 1000.0
			col = col.lightened(n * 0.03)
			if y == 0:
				col = hi
			elif y == CARD_H - 1:
				col = Color.BLACK
			img.set_pixel(x, y, col)
	var tex := ImageTexture.create_from_image(img)
	_card_cache[key] = tex
	return tex
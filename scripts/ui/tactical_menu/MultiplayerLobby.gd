extends Control
## Full-screen CUSTOM GAMES lobby (scenes/tactical_menu/MultiplayerLobby.tscn).
##
## Lives inside the tactical main menu's HUD and is driven by MenuRouter.
## Three zones over the live holo map table:
##   left   - START MATCH, setup (map, mode, rules, bots) and operator links
##   centre - 480x270 showcase card under the table
##   right  - live 12-slot roster (team headers or one FFA list)
##
## Real game wiring (on START MATCH): game_mode "pvp", pvp_mode, team_preset
## (FFA = preset 1), pvp_map (incl. RANDOM), exact bot count, bot skill, score
## and time limits. VISUAL ONLY: the HARDPOINT mode, starting health, friendly
## fire and radar-always-on (the PvP director has no such settings yet).

const AMBER := Color("#FF8A00")
const CYAN := Color("#00E5FF")
const ENEMY := Color("#FF3B30")
const GREEN := Color(0.32, 0.95, 0.56)
const GLASS := Color(0.04, 0.06, 0.09, 0.78)
const TEXT := Color(0.92, 0.95, 1.0, 0.96)
const DIM := Color(0.66, 0.73, 0.8, 0.85)

const MARGIN := 64.0
const LEFT_W := 340.0
const RIGHT_W := 410.0
const TOP := 112.0
const CARD_SIZE := Vector2(480, 270)
const ROW_H := 42.0
const SLIDE := 0.22
const COUNTDOWN := 5.0
const ROSTER_SLOTS := 12

const MapOverlayScript := preload("res://scripts/ui/tactical_menu/MapSelectOverlay.gd")
const ModeOverlayScript := preload("res://scripts/ui/tactical_menu/ModeSelectOverlay.gd")
const BLUEPRINT_SHADER := preload("res://scenes/tactical_menu/blueprint_fallback.gdshader")

const MODE_ORDER: Array[String] = ["tdm", "ffa", "dom", "hardpoint", "snd", "gungame"]
## real=false modes can be picked and previewed but cannot be launched.
const MODES := {
	"tdm": {"name": "TEAM DEATHMATCH", "short": "TDM", "desc": "Eliminate enemy players to reach the score limit.",
		"pvp_mode": "tdm", "preset": 2, "teams": true, "real": true,
		"score": 75, "score_min": 10, "score_max": 200, "score_step": 5, "score_unit": "KILLS", "time": 10},
	"ffa": {"name": "FREE-FOR-ALL", "short": "FFA", "desc": "Every operator for themselves. First to 30 kills wins.",
		"pvp_mode": "tdm", "preset": 1, "teams": false, "real": true,
		"score": 30, "score_min": 10, "score_max": 100, "score_step": 5, "score_unit": "KILLS", "time": 10},
	"dom": {"name": "DOMINATION", "short": "DOM", "desc": "Capture and defend objectives A, B, and C.",
		"pvp_mode": "dom", "preset": 2, "teams": true, "real": true,
		"score": 150, "score_min": 50, "score_max": 300, "score_step": 10, "score_unit": "PTS", "time": 10},
	"hardpoint": {"name": "HARDPOINT", "short": "HP", "desc": "Capture and hold rotating tactical zones.",
		"pvp_mode": "dom", "preset": 2, "teams": true, "real": false,
		"score": 250, "score_min": 100, "score_max": 500, "score_step": 25, "score_unit": "PTS", "time": 10},
	"snd": {"name": "SEARCH & DESTROY", "short": "S&D", "desc": "One life per round. Defend or detonate objectives.",
		"pvp_mode": "snd", "preset": 2, "teams": true, "real": true,
		"score": 4, "score_min": 2, "score_max": 8, "score_step": 1, "score_unit": "ROUNDS", "time": 2},
	"gungame": {"name": "GUN GAME", "short": "GUN GAME", "desc": "Advance through 12 weapon tiers with every kill.",
		"pvp_mode": "gungame", "preset": 1, "teams": false, "real": true,
		"score": 12, "score_min": 12, "score_max": 12, "score_step": 1, "score_unit": "TIERS", "time": 10},
}
const BOT_DIFFS: Array[String] = ["RECRUIT", "REGULAR", "HARDENED", "VETERAN"]
const BOT_NAMES: Array[String] = [
	"HOLLOWAY", "KESTREL", "VANTAGE", "RUSK", "OKAFOR", "BRANDT", "NOVAK", "SABLE", "QUILL",
	"MARROW", "DRAKE", "TALON", "VOSS", "IRONS", "PIKE", "HALVERSEN", "CORDOVA", "LYNX",
	"STRAND", "WOLFE", "MERCER", "GRANT", "ASHBY", "TORRES",
	"VEX", "REAPER", "BISHOP", "CASTLE", "DAGGER", "FALCON", "HAWK", "NOMAD",
]

var menu: Control
var font_ui: Font
var font_mono: Font
var font_bold: Font

# Settings (persist across opens while the menu scene lives).
var mode_id: String = "tdm"
var map_id: String = "substation"
var score_limit: int = 75
var time_limit: int = 10
var start_health: int = 100
var friendly_fire: bool = false
var radar_on: bool = false
var enemy_bots: int = 5
var friendly_bots: int = 5
var bot_diff: int = 1

var map_overlay: Control
var mode_overlay: Control

var _header: Control
var _left: Control
var _card: Control
var _right: Control
var _start_btn: Button
var _start_sub: Label
var _map_sub: Label
var _mode_sub: Label
var _rules_drawer: VBoxContainer
var _bots_drawer: VBoxContainer
var _roster_box: VBoxContainer
var _roster_count: Label
var _card_tex: TextureRect
var _card_fallback: ColorRect
var _card_emblem: Control
var _card_map: Label
var _card_mode: Label
var _card_rules: Label
var _card_tag: Label
var _countdown := -1.0
var _top_focus: Control
var _hidden_for_sub := false
var _stepper_vals: Array = []  # [Label, Callable] pairs refreshed by refresh_all()


func setup(owner_menu: Control, ui: Font, mono: Font) -> void:
	menu = owner_menu
	font_ui = ui
	font_mono = mono
	var bold := FontVariation.new()
	bold.base_font = (ui as FontVariation).base_font if ui is FontVariation else ui
	bold.variation_embolden = 0.7
	bold.spacing_glyph = 1
	font_bold = bold
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_load_from_game_state()
	_build_header()
	_build_left()
	_build_card()
	_build_right()
	map_overlay = MapOverlayScript.new()
	map_overlay.name = "MapSelectOverlay"
	add_child(map_overlay)
	map_overlay.call("setup", self)
	mode_overlay = ModeOverlayScript.new()
	mode_overlay.name = "ModeSelectOverlay"
	add_child(mode_overlay)
	mode_overlay.call("setup", self)
	visible = false
	refresh_all()


func _load_from_game_state() -> void:
	if GameState.PVP_MAPS.has(GameState.pvp_map) or GameState.pvp_map == "random":
		map_id = GameState.pvp_map
	match GameState.pvp_mode:
		"dom":
			mode_id = "dom"
		"snd":
			mode_id = "snd"
		"gungame":
			mode_id = "gungame"
		_:
			mode_id = "ffa" if GameState.pvp_is_ffa() else "tdm"
	_reset_mode_rules()


func _reset_mode_rules() -> void:
	var m: Dictionary = MODES[mode_id]
	score_limit = int(m["score"])
	time_limit = int(m["time"])
	if not bool(m["teams"]):
		enemy_bots = mini(enemy_bots, 15)


func _process(delta: float) -> void:
	if _countdown < 0.0:
		return
	var before: int = int(ceil(_countdown))
	_countdown -= delta
	var now: int = int(ceil(_countdown))
	if now != before and now > 0:
		menu.call("play_hover")
	if _countdown <= 0.0:
		_countdown = -1.0
		_launch()
	else:
		_refresh_start()


# ------------------------------------------------------------------ open / close

func open(instant: bool = false) -> void:
	visible = true
	_hidden_for_sub = false
	refresh_all()
	_slide_in(_left, -60.0, instant)
	_slide_in(_right, 60.0, instant)
	_slide_in(_card, 0.0, instant, 30.0)
	_slide_in(_header, 0.0, instant, -20.0)
	_focus_top.call_deferred()


func close() -> void:
	cancel_countdown()
	map_overlay.call("close", true)
	mode_overlay.call("close", true)
	var t := create_tween().set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
	t.tween_property(self, "modulate:a", 0.0, SLIDE)
	t.tween_callback(func() -> void:
		visible = false
		modulate.a = 1.0)


func hide_for_subscreen() -> void:
	cancel_countdown()
	_hidden_for_sub = true
	visible = false


func show_from_subscreen() -> void:
	if not _hidden_for_sub:
		return
	open(false)


func _slide_in(c: Control, dx: float, instant: bool, dy: float = 0.0) -> void:
	modulate.a = 1.0
	if instant:
		c.modulate.a = 1.0
		return
	var goal := c.position
	c.position = goal + Vector2(dx, dy)
	c.modulate.a = 0.0
	var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
	t.tween_property(c, "position", goal, 0.32)
	t.tween_property(c, "modulate:a", 1.0, 0.26)


func _focus_top() -> void:
	if _top_focus and is_instance_valid(_top_focus) and _top_focus.is_visible_in_tree():
		_top_focus.grab_focus()


func open_map_overlay() -> void:
	cancel_countdown()
	_set_columns_dimmed(true)
	menu.call("set_ops_gap_screen", "map")
	map_overlay.call("open")


func close_map_overlay() -> void:
	map_overlay.call("close", false)
	_after_overlay()


func open_mode_overlay() -> void:
	cancel_countdown()
	_set_columns_dimmed(true)
	menu.call("set_ops_gap_screen", "mode")
	mode_overlay.call("open")


func close_mode_overlay() -> void:
	mode_overlay.call("close", false)
	_after_overlay()


func _after_overlay() -> void:
	menu.call("set_ops_gap_screen", "lobby")
	menu.call("briefing_select", resolved_preview_map())
	_set_columns_dimmed(false)
	refresh_all()
	_focus_top.call_deferred()


func _set_columns_dimmed(on: bool) -> void:
	for c: Control in [_left, _right, _card, _header]:
		var t := create_tween().set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
		t.tween_property(c, "modulate:a", 0.0 if on else 1.0, SLIDE)
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE if on else Control.MOUSE_FILTER_PASS
	for b: Control in _all_buttons(_left):
		(b as Control).focus_mode = Control.FOCUS_NONE if on else Control.FOCUS_ALL
		if b is Button:
			(b as Button).mouse_filter = Control.MOUSE_FILTER_IGNORE if on else Control.MOUSE_FILTER_STOP


func _all_buttons(n: Node) -> Array[Control]:
	var out: Array[Control] = []
	for c in n.get_children():
		if c is Button:
			out.append(c as Control)
		out.append_array(_all_buttons(c))
	return out


# ------------------------------------------------------------------ shared widgets (also used by the overlays)

func make_label(text: String, size: int, col: Color, kind: String = "mono") -> Label:
	var l := Label.new()
	l.text = text
	var f: Font = font_mono
	if kind == "ui":
		f = font_ui
	elif kind == "bold":
		f = font_bold
	l.add_theme_font_override("font", f)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func glass_box(edge: Color, left: int = 3, bg: Color = GLASS) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = edge
	sb.border_width_left = left
	sb.border_width_top = 1
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	return sb


func style_button(b: Button, accent: Color, selected: bool = false) -> void:
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(accent, 0.16) if selected else Color(0.04, 0.06, 0.09, 0.7)
	normal.border_color = accent if selected else Color(1, 1, 1, 0.1)
	normal.border_width_left = 4 if selected else 1
	normal.border_width_top = 1
	normal.border_width_right = 1
	normal.border_width_bottom = 1
	normal.content_margin_left = 14
	normal.content_margin_right = 12
	var hot: StyleBoxFlat = normal.duplicate() as StyleBoxFlat
	hot.bg_color = Color(accent, 0.24)
	hot.border_color = CYAN if accent != CYAN else AMBER
	hot.border_width_left = 6
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hot)
	b.add_theme_stylebox_override("focus", hot)
	b.add_theme_stylebox_override("pressed", hot)
	b.add_theme_stylebox_override("disabled", normal)
	b.add_theme_font_override("font", font_ui)
	b.add_theme_color_override("font_color", TEXT if selected else DIM)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_focus_color", Color.WHITE)


func make_button(text: String, cb: Callable, accent: Color = AMBER, size: int = 16, h: float = 40.0) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size = Vector2(0, h)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.add_theme_font_size_override("font_size", size)
	style_button(b, accent)
	hook_sounds(b)
	b.pressed.connect(cb)
	return b


func hook_sounds(b: Control) -> void:
	b.mouse_entered.connect(func() -> void:
		if b is Button and not (b as Button).disabled:
			b.grab_focus())
	b.focus_entered.connect(func() -> void: menu.call("play_hover"))


func play_confirm() -> void:
	menu.call("play_confirm")


func play_lock() -> void:
	var s: AudioStream = load("res://assets/audio/bolt_cycle.wav") as AudioStream
	var p := AudioStreamPlayer.new()
	p.stream = s
	p.volume_db = -6.0
	add_child(p)
	p.play()
	p.finished.connect(p.queue_free)


func divider(text: String) -> Control:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 10)
	h.custom_minimum_size = Vector2(0, 30)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var l := make_label(text, 14, Color(CYAN, 0.85))
	l.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	l.size_flags_vertical = Control.SIZE_FILL
	h.add_child(l)
	var line := ColorRect.new()
	line.color = Color(CYAN, 0.22)
	line.custom_minimum_size = Vector2(0, 1)
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.size_flags_vertical = Control.SIZE_SHRINK_END
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(line)
	return h


## A focusable stepper row: "< value >" buttons; left/right keys also step.
func stepper(caption: String, value_text: Callable, on_step: Callable) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	h.custom_minimum_size = Vector2(0, 34)
	var cap := make_label(caption, 14, DIM)
	cap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cap.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	h.add_child(cap)
	var val := make_label(str(value_text.call()), 15, TEXT, "ui")
	val.custom_minimum_size = Vector2(96, 0)
	val.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	val.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var refresh_val := func() -> void: val.text = str(value_text.call())
	_stepper_vals.append([val, value_text])
	var mk := func(txt: String, dir: int) -> Button:
		var b := Button.new()
		b.text = txt
		b.custom_minimum_size = Vector2(34, 32)
		b.focus_mode = Control.FOCUS_ALL
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.add_theme_font_size_override("font_size", 16)
		style_button(b, CYAN)
		hook_sounds(b)
		b.pressed.connect(func() -> void:
			on_step.call(dir)
			refresh_val.call()
			menu.call("play_hover"))
		b.gui_input.connect(func(e: InputEvent) -> void:
			if e.is_action_pressed("ui_left"):
				on_step.call(-1)
				refresh_val.call()
				b.accept_event()
			elif e.is_action_pressed("ui_right"):
				on_step.call(1)
				refresh_val.call()
				b.accept_event())
		return b
	h.add_child(mk.call("<", -1) as Button)
	h.add_child(val)
	h.add_child(mk.call(">", 1) as Button)
	return h


## Mode emblem drawn with primitives (no external art).
func make_emblem(mode: String, size: float, col: Color) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(size, size)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.set_meta("mode", mode)
	c.draw.connect(func() -> void: _draw_emblem(c, str(c.get_meta("mode")), col))
	return c


func _draw_emblem(c: Control, mode: String, col: Color) -> void:
	var s: float = minf(c.size.x, c.size.y)
	var o := Vector2(s, s) * 0.5
	var r: float = s * 0.42
	c.draw_arc(o, r, 0.0, TAU, 6, Color(col, 0.35), 2.0)
	match mode:
		"tdm":
			c.draw_line(o + Vector2(-r, -r) * 0.6, o + Vector2(r, r) * 0.6, col, 3.0)
			c.draw_line(o + Vector2(r, -r) * 0.6, o + Vector2(-r, r) * 0.6, col, 3.0)
		"ffa":
			var pts := PackedVector2Array()
			for i in 10:
				var a: float = -PI * 0.5 + float(i) * TAU / 10.0
				pts.append(o + Vector2(cos(a), sin(a)) * (r * (0.75 if i % 2 == 0 else 0.32)))
			pts.append(pts[0])
			c.draw_polyline(pts, col, 2.5)
		"dom":
			c.draw_line(o + Vector2(-r * 0.35, r * 0.65), o + Vector2(-r * 0.35, -r * 0.65), col, 3.0)
			c.draw_colored_polygon(PackedVector2Array([o + Vector2(-r * 0.35, -r * 0.65), o + Vector2(r * 0.55, -r * 0.35), o + Vector2(-r * 0.35, -r * 0.05)]), col)
		"hardpoint":
			c.draw_arc(o, r * 0.55, 0.0, TAU, 6, col, 3.0)
			c.draw_circle(o, r * 0.16, col)
		"snd":
			c.draw_circle(o + Vector2(0, r * 0.12), r * 0.42, col)
			c.draw_line(o + Vector2(r * 0.2, -r * 0.25), o + Vector2(r * 0.45, -r * 0.6), col, 2.5)
		_:
			for i in 3:
				var y: float = -r * 0.45 + float(i) * r * 0.38
				c.draw_polyline(PackedVector2Array([o + Vector2(-r * 0.5, y + r * 0.25), o + Vector2(0, y), o + Vector2(r * 0.5, y + r * 0.25)]), col, 3.0)


# ------------------------------------------------------------------ header

func _build_header() -> void:
	_header = Control.new()
	_header.name = "Header"
	_header.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_header.offset_top = 30.0
	_header.offset_bottom = 84.0
	_header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_header)
	var crumb := make_label("ARMORY  //  MULTIPLAYER  //  CUSTOM GAMES", 16, Color(CYAN, 0.75))
	crumb.position = Vector2(MARGIN, 4)
	_header.add_child(crumb)
	var here := make_label("CUSTOM GAMES", 30, AMBER, "ui")
	here.position = Vector2(MARGIN, 22)
	_header.add_child(here)
	var back := Button.new()
	back.name = "BackButton"
	back.text = "[ESC]  BACK"
	back.focus_mode = Control.FOCUS_NONE
	back.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	back.add_theme_font_size_override("font_size", 15)
	style_button(back, CYAN)
	back.add_theme_font_override("font", font_mono)
	back.anchor_left = 1.0
	back.anchor_right = 1.0
	back.offset_left = -MARGIN - 150.0
	back.offset_right = -MARGIN
	back.offset_top = 10.0
	back.offset_bottom = 46.0
	back.pressed.connect(func() -> void: menu.call("router_back"))
	back.mouse_entered.connect(func() -> void: menu.call("play_hover"))
	_header.add_child(back)


# ------------------------------------------------------------------ left column

func _build_left() -> void:
	var panel := PanelContainer.new()
	panel.name = "LeftColumn"
	panel.anchor_top = 0.0
	panel.anchor_bottom = 1.0
	panel.offset_left = MARGIN
	panel.offset_right = MARGIN + LEFT_W
	panel.offset_top = TOP
	panel.offset_bottom = -40.0
	panel.add_theme_stylebox_override("panel", glass_box(AMBER, 3))
	add_child(panel)
	_left = panel
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 6)
	scroll.add_child(v)

	_start_btn = Button.new()
	_start_btn.name = "StartMatch"
	_start_btn.custom_minimum_size = Vector2(0, 66)
	_start_btn.focus_mode = Control.FOCUS_ALL
	_start_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var sn := StyleBoxFlat.new()
	sn.bg_color = Color(AMBER, 0.85)
	sn.border_color = Color(1, 0.8, 0.5)
	sn.set_border_width_all(1)
	var sh: StyleBoxFlat = sn.duplicate() as StyleBoxFlat
	sh.bg_color = Color(1.0, 0.62, 0.15)
	sh.border_color = Color.WHITE
	sh.border_width_left = 6
	var sd: StyleBoxFlat = sn.duplicate() as StyleBoxFlat
	sd.bg_color = Color(0.3, 0.22, 0.12, 0.8)
	_start_btn.add_theme_stylebox_override("normal", sn)
	_start_btn.add_theme_stylebox_override("hover", sh)
	_start_btn.add_theme_stylebox_override("focus", sh)
	_start_btn.add_theme_stylebox_override("pressed", sh)
	_start_btn.add_theme_stylebox_override("disabled", sd)
	hook_sounds(_start_btn)
	_start_btn.pressed.connect(_on_start_pressed)
	var sv := VBoxContainer.new()
	sv.set_anchors_preset(Control.PRESET_FULL_RECT)
	sv.offset_left = 16
	sv.alignment = BoxContainer.ALIGNMENT_CENTER
	sv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sv.add_theme_constant_override("separation", 0)
	_start_btn.add_child(sv)
	sv.add_child(make_label("START MATCH", 26, Color(0.05, 0.03, 0.0), "bold"))
	_start_sub = make_label("", 13, Color(0.1, 0.05, 0.0))
	sv.add_child(_start_sub)
	v.add_child(_start_btn)
	_top_focus = _start_btn

	v.add_child(divider("SETUP GAME"))
	var map_btn := _setup_button("CHANGE MAP", func() -> void: menu.call("router_push", "map"))
	map_btn.name = "ChangeMap"
	_map_sub = map_btn.get_meta("sub") as Label
	v.add_child(map_btn)
	var mode_btn := _setup_button("CHANGE GAME MODE", func() -> void: menu.call("router_push", "mode"))
	mode_btn.name = "ChangeMode"
	_mode_sub = mode_btn.get_meta("sub") as Label
	v.add_child(mode_btn)

	var rules_btn := _setup_button("EDIT GAME RULES", func() -> void: _toggle_drawer(_rules_drawer))
	rules_btn.name = "EditRules"
	(rules_btn.get_meta("sub") as Label).text = "SCORE · TIME · HEALTH · FF · RADAR"
	v.add_child(rules_btn)
	_rules_drawer = _drawer()
	v.add_child(_rules_drawer)
	var bots_btn := _setup_button("BOT SETUP", func() -> void: _toggle_drawer(_bots_drawer))
	bots_btn.name = "BotSetup"
	(bots_btn.get_meta("sub") as Label).text = "ENEMY · FRIENDLY · DIFFICULTY"
	v.add_child(bots_btn)
	_bots_drawer = _drawer()
	v.add_child(_bots_drawer)

	v.add_child(divider("OPERATOR"))
	var lo := _setup_button("LOADOUTS // GUNSMITH", func() -> void: menu.call("router_push", "loadout"))
	lo.name = "Loadouts"
	(lo.get_meta("sub") as Label).text = _kit_text()
	lo.set_meta("kit", true)
	v.add_child(lo)
	var net := _setup_button("HOST / JOIN ONLINE", func() -> void: menu.call("router_push", "network"))
	net.name = "Network"
	(net.get_meta("sub") as Label).text = "STEAM · LAN · CO-OP SQUAD"
	v.add_child(net)
	_fill_drawers()


func _setup_button(title: String, cb: Callable) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(0, 58)
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	style_button(b, AMBER)
	hook_sounds(b)
	b.pressed.connect(func() -> void:
		play_confirm()
		cb.call())
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	v.offset_left = 16
	v.offset_right = -10
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 1)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(v)
	var t := make_label(title, 19, TEXT, "ui")
	v.add_child(t)
	var sub := make_label("", 13, CYAN)
	sub.clip_text = true
	sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(sub)
	b.set_meta("sub", sub)
	b.focus_entered.connect(func() -> void: t.add_theme_color_override("font_color", Color.WHITE))
	b.focus_exited.connect(func() -> void: t.add_theme_color_override("font_color", TEXT))
	return b


func _drawer() -> VBoxContainer:
	var d := VBoxContainer.new()
	d.visible = false
	d.add_theme_constant_override("separation", 2)
	return d


func _toggle_drawer(d: VBoxContainer) -> void:
	var open_it: bool = not d.visible
	_rules_drawer.visible = false
	_bots_drawer.visible = false
	d.visible = open_it
	if open_it:
		d.modulate.a = 0.0
		var t := create_tween().set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
		t.tween_property(d, "modulate:a", 1.0, 0.18)


func _fill_drawers() -> void:
	for c in _rules_drawer.get_children():
		c.queue_free()
	for c in _bots_drawer.get_children():
		c.queue_free()
	_rules_drawer.add_child(stepper("SCORE LIMIT", score_text, step_score))
	_rules_drawer.add_child(stepper("TIME LIMIT", time_text, step_time))
	_rules_drawer.add_child(stepper("START HEALTH*", _health_text, _step_health))
	_rules_drawer.add_child(stepper("FRIENDLY FIRE*", _ff_text, _toggle_ff))
	_rules_drawer.add_child(stepper("RADAR ALWAYS ON*", _radar_text, _toggle_radar))
	_rules_drawer.add_child(make_label("* visual only for now", 12, Color(DIM, 0.7)))
	_bots_drawer.add_child(stepper("ENEMY BOTS", _enemy_text, step_enemy))
	_bots_drawer.add_child(stepper("FRIENDLY BOTS", _friendly_text, step_friendly))
	_bots_drawer.add_child(stepper("DIFFICULTY", _diff_text, step_diff))


func _health_text() -> String:
	return "%d%%" % start_health


func _step_health(d: int) -> void:
	start_health = clampi(start_health + d * 25, 50, 200)
	refresh_all()


func _ff_text() -> String:
	return "ON" if friendly_fire else "OFF"


func _toggle_ff(_d: int) -> void:
	friendly_fire = not friendly_fire
	refresh_all()


func _radar_text() -> String:
	return "ON" if radar_on else "OFF"


func _toggle_radar(_d: int) -> void:
	radar_on = not radar_on
	refresh_all()


func _enemy_text() -> String:
	return str(enemy_bots)


func _friendly_text() -> String:
	return str(friendly_bots) if bool(MODES[mode_id]["teams"]) else "N/A (FFA)"


func _diff_text() -> String:
	return BOT_DIFFS[bot_diff]


# Steppers shared with the mode overlay.
func score_text() -> String:
	return "%d %s" % [score_limit, String(MODES[mode_id]["score_unit"])]


func time_text() -> String:
	return ("%d MIN / RD" % time_limit) if mode_id == "snd" else ("%d:00 MIN" % time_limit)


func step_score(d: int) -> void:
	var m: Dictionary = MODES[mode_id]
	score_limit = clampi(score_limit + d * int(m["score_step"]), int(m["score_min"]), int(m["score_max"]))
	refresh_all()


func step_time(d: int) -> void:
	time_limit = clampi(time_limit + d, 1, 30)
	refresh_all()


func step_enemy(d: int) -> void:
	var max_bots: int = 16 if bool(MODES[mode_id]["teams"]) else 15
	enemy_bots = clampi(enemy_bots + d, 0, max_bots)
	refresh_all()


func step_friendly(d: int) -> void:
	friendly_bots = clampi(friendly_bots + d, 0, 15)
	refresh_all()


func step_diff(d: int) -> void:
	bot_diff = clampi(bot_diff + d, 0, BOT_DIFFS.size() - 1)
	refresh_all()


func total_bots() -> int:
	return enemy_bots + (friendly_bots if MODES[mode_id]["teams"] else 0)


func set_mode(id: String) -> void:
	if not MODES.has(id) or id == mode_id:
		return
	mode_id = id
	_reset_mode_rules()
	refresh_all()


func set_map(id: String) -> void:
	map_id = id
	refresh_all()


func _kit_text() -> String:
	var lo: Dictionary = GameState.get_active_loadout()
	return "%s  //  %s" % [String(lo.get("name", "CUSTOM")), _weapon_name(String(lo.get("primary", "")))]


func _weapon_name(w: String) -> String:
	return String(GameState.WEAPONS[w].get("name", w)) if GameState.WEAPONS.has(w) else w.to_upper()


# ------------------------------------------------------------------ centre card

func _build_card() -> void:
	var holder := Control.new()
	holder.name = "ShowcaseCard"
	# Centred in the gap between the columns, pinned to the bottom edge.
	holder.anchor_left = 0.0
	holder.anchor_right = 1.0
	holder.anchor_top = 1.0
	holder.anchor_bottom = 1.0
	holder.offset_left = MARGIN + LEFT_W
	holder.offset_right = -(MARGIN + RIGHT_W)
	holder.offset_top = -40.0 - CARD_SIZE.y
	holder.offset_bottom = -40.0
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(holder)
	_card = holder
	var card := Panel.new()
	card.name = "Card"
	card.custom_minimum_size = CARD_SIZE
	card.size = CARD_SIZE
	card.anchor_left = 0.5
	card.anchor_right = 0.5
	card.offset_left = -CARD_SIZE.x * 0.5
	card.offset_right = CARD_SIZE.x * 0.5
	card.offset_bottom = CARD_SIZE.y
	card.clip_contents = true
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.02, 0.05, 0.08, 0.95)
	sb.border_color = Color(CYAN, 0.55)
	sb.set_border_width_all(1)
	card.add_theme_stylebox_override("panel", sb)
	holder.add_child(card)

	_card_fallback = ColorRect.new()
	_card_fallback.set_anchors_preset(Control.PRESET_FULL_RECT)
	var sm := ShaderMaterial.new()
	sm.shader = BLUEPRINT_SHADER
	_card_fallback.material = sm
	_card_fallback.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(_card_fallback)
	_card_tex = TextureRect.new()
	_card_tex.set_anchors_preset(Control.PRESET_FULL_RECT)
	_card_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_card_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_card_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(_card_tex)

	var grad := Gradient.new()
	grad.set_color(0, Color(0, 0, 0, 0))
	grad.set_color(1, Color(0.0, 0.01, 0.03, 0.94))
	var gt := GradientTexture2D.new()
	gt.gradient = grad
	gt.fill_from = Vector2(0, 0)
	gt.fill_to = Vector2(0, 1)
	gt.width = 8
	gt.height = 64
	var shade := TextureRect.new()
	shade.texture = gt
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade.stretch_mode = TextureRect.STRETCH_SCALE
	shade.anchor_left = 0.0
	shade.anchor_right = 1.0
	shade.anchor_top = 1.0
	shade.anchor_bottom = 1.0
	shade.offset_top = -132.0
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(shade)

	var bar := HBoxContainer.new()
	bar.anchor_left = 0.0
	bar.anchor_right = 1.0
	bar.anchor_top = 1.0
	bar.anchor_bottom = 1.0
	bar.offset_left = 16.0
	bar.offset_right = -16.0
	bar.offset_top = -86.0
	bar.offset_bottom = -12.0
	bar.add_theme_constant_override("separation", 14)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(bar)
	_card_emblem = make_emblem(mode_id, 56.0, AMBER)
	_card_emblem.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.add_child(_card_emblem)
	var tv := VBoxContainer.new()
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tv.add_theme_constant_override("separation", 0)
	tv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_child(tv)
	_card_map = make_label("", 20, Color.WHITE, "bold")
	tv.add_child(_card_map)
	_card_mode = make_label("", 15, AMBER, "ui")
	tv.add_child(_card_mode)
	_card_rules = make_label("", 13, Color(CYAN, 0.9))
	tv.add_child(_card_rules)
	_card_tag = make_label("", 12, GREEN)
	_card_tag.position = Vector2(14, 10)
	card.add_child(_card_tag)


func map_info(id: String) -> Dictionary:
	## Display data for a map card: name, tag, preview, profile, lore, real flag.
	if id == "random":
		return {"id": "random", "name": "RANDOM // CLASSIFIED", "short": "RANDOM", "tag": "ROTATION // ANY SIZE",
			"size_tier": "ANY", "players": "6v6–32P",
			"tex": null, "profile": Vector3(34, 33, 33), "lore": "Command picks the arena at launch from the full rotation. Briefing is classified until deploy.",
			"coords": "COORDINATES WITHHELD", "real": true}
	var md: MapData = menu.call("map_data_for", id) as MapData
	var gm: Dictionary = GameState.PVP_MAPS.get(id, {})
	var prof := Vector3(34, 33, 33)
	var nm := String(gm.get("name", id.to_upper()))
	var tex: Texture2D = null
	var lore := String(gm.get("desc", ""))
	var coords := ""
	if md:
		prof = md.engagement_profile
		nm = md.map_name
		tex = md.minimap_blueprint
		if md.lore != "":
			lore = md.lore
		coords = md.location_coords
	var size_tier: String = String(gm.get("size_tier", "MEDIUM"))
	var players: String = String(gm.get("players", "8v8–16P"))
	var tag: String = "8v8 MID-RANGE"
	if gm.has("size_tier"):
		tag = "%s · %s" % [size_tier, players]
	elif prof.x >= prof.y and prof.x >= prof.z:
		tag = "6v6 CQB"
	elif prof.z >= prof.y:
		tag = "12v12 LONG-RANGE"
	return {"id": id, "name": nm, "short": String(gm.get("short", id.to_upper())), "tag": tag,
		"size_tier": size_tier, "players": players, "tex": tex,
		"profile": prof, "lore": lore, "coords": coords, "real": GameState.PVP_MAPS.has(id)}


func map_ids() -> Array[String]:
	var out: Array[String] = []
	for m in GameState.PVP_MAP_ORDER:
		out.append(String(m))
	out.append("random")
	return out


func resolved_preview_map() -> String:
	return map_id if map_id != "random" else String(GameState.PVP_MAP_ORDER[0])


func rules_summary() -> String:
	var parts: Array[String] = []
	parts.append(score_text())
	parts.append(time_text())
	parts.append("%d BOTS" % total_bots())
	return "  //  ".join(parts)


func _refresh_card() -> void:
	var mi: Dictionary = map_info(map_id)
	var tex: Texture2D = mi["tex"] as Texture2D
	_card_tex.texture = tex
	_card_tex.visible = tex != null
	_card_fallback.visible = tex == null
	_card_map.text = String(mi["name"])
	var m: Dictionary = MODES[mode_id]
	_card_mode.text = String(m["name"]) + ("" if bool(m["real"]) else "   [VISUAL ONLY]")
	_card_rules.text = rules_summary()
	_card_tag.text = String(mi["tag"])
	_card_emblem.set_meta("mode", mode_id)
	_card_emblem.queue_redraw()


# ------------------------------------------------------------------ roster

func _build_right() -> void:
	var panel := PanelContainer.new()
	panel.name = "RosterColumn"
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.anchor_bottom = 1.0
	panel.offset_left = -MARGIN - RIGHT_W
	panel.offset_right = -MARGIN
	panel.offset_top = TOP
	panel.offset_bottom = -40.0
	panel.add_theme_stylebox_override("panel", glass_box(CYAN, 3))
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(panel)
	_right = panel
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	panel.add_child(v)
	var head := HBoxContainer.new()
	v.add_child(head)
	var t := make_label("LOBBY ROSTER", 18, TEXT, "ui")
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(t)
	_roster_count = make_label("", 14, CYAN)
	head.add_child(_roster_count)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)
	_roster_box = VBoxContainer.new()
	_roster_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_roster_box.add_theme_constant_override("separation", 4)
	scroll.add_child(_roster_box)


func roster_entries() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var me_name: String = String(Net.my_name) if String(Net.my_name) != "" else "OPERATOR"
	out.append({"name": me_name, "lvl": GameState.career_level(), "bot": false, "local": true, "team": 0, "ping": 1})
	if Net.is_online():
		var ids: Array = Net.players.keys()
		ids.sort()
		for id in ids:
			if int(id) == multiplayer.get_unique_id():
				continue
			var p: Dictionary = Net.players[id]
			out.append({"name": String(p.get("name", "PLAYER")), "lvl": 1 + int(id) % 55, "bot": false, "local": false,
				"team": 0 if int(p.get("team", 0)) == Net.my_team else 1, "ping": 1 + int(id) % 3})
	var teams: bool = bool(MODES[mode_id]["teams"])
	var n := 0
	if teams:
		for i in friendly_bots:
			out.append(_bot(n, 0))
			n += 1
	for i in enemy_bots:
		out.append(_bot(n, 1))
		n += 1
	return out


func _bot(i: int, team: int) -> Dictionary:
	var lvl_base: Array[int] = [4, 18, 34, 52]
	return {"name": BOT_NAMES[i % BOT_NAMES.size()], "lvl": lvl_base[bot_diff] + (i * 7) % 12, "bot": true,
		"local": false, "team": team, "ping": 0}


func _rebuild_roster() -> void:
	for c in _roster_box.get_children():
		c.queue_free()
	var entries: Array[Dictionary] = roster_entries()
	var teams: bool = bool(MODES[mode_id]["teams"])
	_roster_count.text = "%d / %d" % [entries.size(), maxi(ROSTER_SLOTS, entries.size())]
	if teams:
		for t in 2:
			var members: Array[Dictionary] = []
			for e in entries:
				if int(e["team"]) == t:
					members.append(e)
			_roster_box.add_child(_team_header("TEAM A  //  ALLIES" if t == 0 else "TEAM B  //  HOSTILES", CYAN if t == 0 else ENEMY, members.size()))
			for e in members:
				_roster_box.add_child(_row(e))
	else:
		_roster_box.add_child(_team_header("FREE-FOR-ALL  //  ALL OPERATORS", AMBER, entries.size()))
		for e in entries:
			_roster_box.add_child(_row(e))
	var open_slots: int = ROSTER_SLOTS - entries.size()
	for i in maxi(0, open_slots):
		var empty := make_label("  OPEN SLOT", 13, Color(DIM, 0.4))
		empty.custom_minimum_size = Vector2(0, 28)
		empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_roster_box.add_child(empty)


func _team_header(text: String, col: Color, count: int) -> Control:
	var h := HBoxContainer.new()
	h.custom_minimum_size = Vector2(0, 26)
	var bar := ColorRect.new()
	bar.color = col
	bar.custom_minimum_size = Vector2(4, 0)
	h.add_child(bar)
	var l := make_label("  " + text, 14, col)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	h.add_child(l)
	var c := make_label(str(count), 14, col)
	c.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	h.add_child(c)
	return h


func _row(e: Dictionary) -> Control:
	var local: bool = bool(e["local"])
	var stripe_col: Color = AMBER if local else (CYAN if int(e["team"]) == 0 and bool(MODES[mode_id]["teams"]) else ENEMY)
	var row := Control.new()
	row.custom_minimum_size = Vector2(0, ROW_H)
	row.clip_contents = true
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Calling-card banner behind a dark gradient.
	var banner := TextureRect.new()
	banner.texture = _calling_card(String(e["name"]), stripe_col)
	banner.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	banner.stretch_mode = TextureRect.STRETCH_SCALE
	banner.set_anchors_preset(Control.PRESET_FULL_RECT)
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(banner)
	var g := Gradient.new()
	g.set_color(0, Color(0.01, 0.02, 0.04, 0.95))
	g.set_color(1, Color(0.01, 0.02, 0.04, 0.35))
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.width = 64
	gt.height = 4
	var shade := TextureRect.new()
	shade.texture = gt
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade.stretch_mode = TextureRect.STRETCH_SCALE
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(shade)
	var stripe := ColorRect.new()
	stripe.color = stripe_col
	stripe.anchor_bottom = 1.0
	stripe.offset_right = 5.0
	stripe.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(stripe)
	var h := HBoxContainer.new()
	h.set_anchors_preset(Control.PRESET_FULL_RECT)
	h.offset_left = 14.0
	h.offset_right = -10.0
	h.add_theme_constant_override("separation", 10)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(h)
	var emblem := Control.new()
	emblem.custom_minimum_size = Vector2(26, ROW_H)
	emblem.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var lvl: int = int(e["lvl"])
	emblem.draw.connect(func() -> void: _draw_rank(emblem, lvl, stripe_col))
	h.add_child(emblem)
	var lv := make_label("%02d" % lvl, 14, Color(TEXT, 0.8))
	lv.custom_minimum_size = Vector2(26, 0)
	lv.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	h.add_child(lv)
	var nm := make_label(String(e["name"]), 17, Color.WHITE if local else TEXT, "ui")
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nm.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	nm.clip_text = true
	h.add_child(nm)
	if bool(e["bot"]):
		var tag := make_label("[BOT]", 12, Color(DIM, 0.9))
		tag.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		h.add_child(tag)
	elif local:
		var you := make_label("YOU", 12, AMBER)
		you.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		h.add_child(you)
	var ping := Control.new()
	ping.custom_minimum_size = Vector2(26, ROW_H)
	ping.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bars: int = 4 - int(e["ping"])
	ping.draw.connect(func() -> void: _draw_ping(ping, bars))
	h.add_child(ping)
	return row


func _calling_card(seed_name: String, col: Color) -> Texture2D:
	var h: int = seed_name.hash()
	var g := Gradient.new()
	var base := Color.from_hsv(float(absi(h) % 360) / 360.0, 0.55, 0.32)
	g.set_color(0, base.darkened(0.4))
	g.set_color(1, base.lerp(col, 0.35))
	g.add_point(0.5 + float(absi(h >> 3) % 30) / 100.0, base.lightened(0.15))
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.width = 128
	gt.height = 16
	gt.fill_from = Vector2(0, 1)
	gt.fill_to = Vector2(1, 0)
	return gt


func _draw_rank(c: Control, lvl: int, col: Color) -> void:
	var cx: float = c.size.x * 0.5
	var cy: float = c.size.y * 0.5
	var chevrons: int = clampi(1 + int(lvl / 15.0), 1, 4)
	for i in chevrons:
		var y: float = cy + 7.0 - float(i) * 5.0
		c.draw_polyline(PackedVector2Array([Vector2(cx - 9, y), Vector2(cx, y - 5), Vector2(cx + 9, y)]), col.lerp(Color.WHITE, 0.3), 2.0)


func _draw_ping(c: Control, lit: int) -> void:
	var h: float = 14.0
	var y0: float = c.size.y * 0.5 + h * 0.5
	var col: Color = GREEN if lit >= 3 else (AMBER if lit == 2 else ENEMY)
	for i in 4:
		var bh: float = h * float(i + 1) / 4.0
		c.draw_rect(Rect2(Vector2(2.0 + i * 6.0, y0 - bh), Vector2(4, bh)), col if i < lit else Color(col, 0.18))


# ------------------------------------------------------------------ start / launch

func _on_start_pressed() -> void:
	if _countdown >= 0.0:
		cancel_countdown()
		return
	if not bool(MODES[mode_id]["real"]):
		menu.call("play_hover")
		return
	if Net.is_online() and not Net.is_host():
		return
	play_confirm()
	_countdown = COUNTDOWN
	_refresh_start()


func cancel_countdown() -> void:
	if _countdown >= 0.0:
		_countdown = -1.0
		_refresh_start()


func _refresh_start() -> void:
	if _start_sub == null:
		return
	var m: Dictionary = MODES[mode_id]
	_start_btn.disabled = false
	if not bool(m["real"]):
		_start_sub.text = "%s IS VISUAL ONLY // PICK ANOTHER MODE" % String(m["name"])
	elif Net.is_online() and not Net.is_host():
		_start_sub.text = "WAITING FOR HOST"
		_start_btn.disabled = true
	elif _countdown >= 0.0:
		_start_sub.text = "DEPLOYING IN %d  //  PRESS TO CANCEL" % int(ceil(_countdown))
	else:
		_start_sub.text = "%s  //  %s" % [String(m["short"]), String(map_info(map_id)["short"])]


## Push the lobby settings into the real PvP config and launch the match.
func apply_to_game_state() -> String:
	var m: Dictionary = MODES[mode_id]
	if GameState.game_mode != "pvp":
		GameState.last_pve_mode = GameState.game_mode
	GameState.game_mode = "pvp"
	GameState.pvp_mode = String(m["pvp_mode"])
	GameState.team_preset = int(m["preset"])
	GameState.pvp_map = map_id
	var bots: int = total_bots()
	GameState.pvp_bot_count = bots
	GameState.pvp_bot_skill = 0 if bots == 0 else (1 if bot_diff <= 1 else 2)
	var humans: int = maxi(1, Net.players.size()) if Net.is_online() else 1
	var cap: int = GameState.PVP_LOBBY_CAPS[GameState.PVP_LOBBY_CAPS.size() - 1]
	for c in GameState.PVP_LOBBY_CAPS:
		if int(c) >= humans + bots:
			cap = int(c)
			break
	GameState.pvp_player_cap = cap
	var default_score: int = int(m["score"])
	GameState.pvp_score_limit = score_limit if score_limit != default_score else 0
	var default_time: int = int(m["time"])
	GameState.pvp_time_limit = float(time_limit * 60) if time_limit != default_time else 0.0
	var resolved: String = GameState.resolve_pvp_map() if map_id == "random" else map_id
	GameState.active_pvp_map = resolved
	GameState.write_save()
	if Net.is_online() and Net.is_host():
		Net.sync_match_config()
	return resolved


func _launch() -> void:
	var resolved: String = apply_to_game_state()
	_refresh_start()
	menu.call("lobby_launch", resolved)


func refresh_all() -> void:
	if _map_sub == null:
		return
	var mi: Dictionary = map_info(map_id)
	_map_sub.text = String(mi["name"])
	var m: Dictionary = MODES[mode_id]
	_mode_sub.text = String(m["name"]) + ("" if bool(m["real"]) else "  [VISUAL ONLY]")
	for b: Control in _all_buttons(_left):
		if b.has_meta("kit"):
			(b.get_meta("sub") as Label).text = _kit_text()
	_refresh_card()
	_rebuild_roster()
	_refresh_start()
	refresh_stepper_values()


func refresh_stepper_values() -> void:
	var keep: Array = []
	for pair in _stepper_vals:
		var l: Label = pair[0] as Label
		if is_instance_valid(l):
			l.text = str((pair[1] as Callable).call())
			keep.append(pair)
	_stepper_vals = keep

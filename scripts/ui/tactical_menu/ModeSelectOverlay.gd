extends Control
## CHANGE GAME MODE overlay for the custom-games lobby.
## Left: mode cards (emblem, name, description). Right: custom rules with an
## HSlider plus < > steppers for score limit, time limit, bot count and bot
## difficulty. The holo table stays visible in the gap between them.

const AMBER := Color("#FF8A00")
const CYAN := Color("#00E5FF")
const ENEMY := Color("#FF3B30")
const TEXT := Color(0.92, 0.95, 1.0, 0.96)
const DIM := Color(0.66, 0.73, 0.8, 0.85)
const MARGIN := 64.0
const TOP := 112.0
const LIST_W := 470.0
const RULES_W := 430.0

var lobby  # MultiplayerLobby.gd (untyped: its helpers are called dynamically)
var _list: Control
var _rules: Control
var _cards: Dictionary = {}
var _sliders: Array = []  # [HSlider, getter Callable, setter Callable]
var _syncing := false
var _rules_title: Label
var _visual_note: Label


func setup(owner_lobby) -> void:
	lobby = owner_lobby
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	_build_header()
	_build_list()
	_build_rules()


func _build_header() -> void:
	var crumb: Label = lobby.make_label("ARMORY  //  MULTIPLAYER  //  CUSTOM GAMES  //  MODE", 16, Color(CYAN, 0.75))
	crumb.position = Vector2(MARGIN, 34)
	add_child(crumb)
	var title: Label = lobby.make_label("SELECT GAME MODE", 30, AMBER, "ui")
	title.position = Vector2(MARGIN, 52)
	add_child(title)
	var back := Button.new()
	back.text = "[ESC]  BACK TO LOBBY"
	back.focus_mode = Control.FOCUS_NONE
	back.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	lobby.style_button(back, CYAN)
	back.add_theme_font_override("font", lobby.font_mono)
	back.add_theme_font_size_override("font_size", 15)
	back.anchor_left = 1.0
	back.anchor_right = 1.0
	back.offset_left = -MARGIN - 230.0
	back.offset_right = -MARGIN
	back.offset_top = 40.0
	back.offset_bottom = 76.0
	back.pressed.connect(func() -> void: lobby.menu.call("router_back"))
	back.mouse_entered.connect(func() -> void: lobby.menu.call("play_hover"))
	add_child(back)


func _build_list() -> void:
	var panel := PanelContainer.new()
	panel.name = "ModeList"
	panel.anchor_bottom = 1.0
	panel.offset_left = MARGIN
	panel.offset_right = MARGIN + LIST_W
	panel.offset_top = TOP
	panel.offset_bottom = -40.0
	panel.add_theme_stylebox_override("panel", lobby.glass_box(AMBER, 3))
	add_child(panel)
	_list = panel
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 8)
	scroll.add_child(v)
	for id: String in lobby.MODE_ORDER:
		var card := _make_card(id)
		v.add_child(card)
		_cards[id] = card


func _make_card(id: String) -> Button:
	var m: Dictionary = lobby.MODES[id]
	var b := Button.new()
	b.name = "Mode_" + id
	b.custom_minimum_size = Vector2(0, 84)
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var h := HBoxContainer.new()
	h.set_anchors_preset(Control.PRESET_FULL_RECT)
	h.offset_left = 14.0
	h.offset_right = -12.0
	h.add_theme_constant_override("separation", 14)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(h)
	var em: Control = lobby.make_emblem(id, 50.0, AMBER if bool(m["real"]) else DIM)
	em.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(em)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 2)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(v)
	var top := HBoxContainer.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(top)
	var nm: Label = lobby.make_label(String(m["name"]), 20, TEXT, "bold")
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(nm)
	if not bool(m["real"]):
		top.add_child(lobby.make_label("VISUAL ONLY", 12, ENEMY))
	var d: Label = lobby.make_label(String(m["desc"]), 14, DIM, "ui")
	d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(d)
	b.mouse_entered.connect(func() -> void: b.grab_focus())
	b.focus_entered.connect(func() -> void: lobby.menu.call("play_hover"))
	b.pressed.connect(func() -> void: _pick(id))
	return b


func _style_cards() -> void:
	for id: String in _cards.keys():
		lobby.style_button(_cards[id] as Button, AMBER, id == lobby.mode_id)


func _build_rules() -> void:
	var panel := PanelContainer.new()
	panel.name = "CustomRules"
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.anchor_bottom = 1.0
	panel.offset_left = -MARGIN - RULES_W
	panel.offset_right = -MARGIN
	panel.offset_top = TOP
	panel.offset_bottom = -40.0
	panel.add_theme_stylebox_override("panel", lobby.glass_box(CYAN, 3))
	add_child(panel)
	_rules = panel
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	panel.add_child(v)
	v.add_child(lobby.make_label("CUSTOM RULES", 14, CYAN))
	_rules_title = lobby.make_label("", 24, Color.WHITE, "bold")
	v.add_child(_rules_title)
	_slider_row(v, "SCORE LIMIT", Callable(lobby, "score_text"), _get_score, _set_score, _range_score, Callable(lobby, "step_score"))
	_slider_row(v, "TIME LIMIT", Callable(lobby, "time_text"), _get_time, _set_time, _range_time, Callable(lobby, "step_time"))
	_slider_row(v, "BOT COUNT", _bots_text, _get_bots, _set_bots_f, _range_bots, _step_bots)
	_slider_row(v, "BOT DIFFICULTY", _diff_text, _get_diff, _set_diff, _range_diff, Callable(lobby, "step_diff"))
	_visual_note = lobby.make_label("", 13, ENEMY, "ui")
	_visual_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_visual_note)
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(spacer)
	var done: Button = lobby.make_button("CONFIRM  //  BACK TO LOBBY", _confirm, AMBER, 18, 52.0)
	done.name = "Confirm"
	v.add_child(done)


func _confirm() -> void:
	lobby.play_confirm()
	lobby.menu.call("router_back")


func _get_score() -> float:
	return float(lobby.score_limit)


func _set_score(x: float) -> void:
	lobby.score_limit = int(x)
	lobby.refresh_all()


func _range_score() -> Vector3:
	var m: Dictionary = lobby.MODES[lobby.mode_id]
	return Vector3(float(m["score_min"]), float(m["score_max"]), float(m["score_step"]))


func _get_time() -> float:
	return float(lobby.time_limit)


func _set_time(x: float) -> void:
	lobby.time_limit = int(x)
	lobby.refresh_all()


func _range_time() -> Vector3:
	return Vector3(1, 30, 1)


func _bots_text() -> String:
	return "%d BOTS" % int(lobby.total_bots())


func _get_bots() -> float:
	return float(lobby.total_bots())


func _set_bots_f(x: float) -> void:
	_set_bot_total(int(x))


func _range_bots() -> Vector3:
	return Vector3(0, 31 if bool(lobby.MODES[lobby.mode_id]["teams"]) else 15, 1)


func _step_bots(d: int) -> void:
	_set_bot_total(int(lobby.total_bots()) + d)


func _diff_text() -> String:
	return String(lobby.BOT_DIFFS[lobby.bot_diff])


func _get_diff() -> float:
	return float(lobby.bot_diff)


func _set_diff(x: float) -> void:
	lobby.bot_diff = int(x)
	lobby.refresh_all()


func _range_diff() -> Vector3:
	return Vector3(0, 3, 1)


func _set_bot_total(n: int) -> void:
	var teams: bool = bool(lobby.MODES[lobby.mode_id]["teams"])
	if teams:
		n = clampi(n, 0, 31)
		var fr: int = mini(15, int(n / 2.0))
		lobby.friendly_bots = fr
		lobby.enemy_bots = mini(16, n - fr)
	else:
		lobby.enemy_bots = clampi(n, 0, 15)
	lobby.refresh_all()


func _slider_row(parent: VBoxContainer, caption: String, value_text: Callable, getter: Callable, setter: Callable, range_fn: Callable, step_fn: Callable) -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	parent.add_child(box)
	var st: HBoxContainer = lobby.stepper(caption, value_text, _stepper_cb.bind(step_fn))
	box.add_child(st)
	var s := HSlider.new()
	s.custom_minimum_size = Vector2(0, 22)
	s.focus_mode = Control.FOCUS_ALL
	var grab := StyleBoxFlat.new()
	grab.bg_color = Color(AMBER, 0.85)
	var track := StyleBoxFlat.new()
	track.bg_color = Color(1, 1, 1, 0.08)
	track.content_margin_top = 3
	track.content_margin_bottom = 3
	s.add_theme_stylebox_override("slider", track)
	s.add_theme_stylebox_override("grabber_area", grab)
	s.add_theme_stylebox_override("grabber_area_highlight", grab)
	s.value_changed.connect(func(x: float) -> void:
		if _syncing:
			return
		setter.call(x)
		_sync_sliders())
	s.mouse_entered.connect(func() -> void: lobby.menu.call("play_hover"))
	box.add_child(s)
	_sliders.append([s, getter, range_fn])


func _stepper_cb(d: int, step_fn: Callable) -> void:
	step_fn.call(d)
	_sync_sliders()


func _sync_sliders() -> void:
	_syncing = true
	for row in _sliders:
		var s: HSlider = row[0] as HSlider
		var r: Vector3 = (row[2] as Callable).call()
		s.min_value = r.x
		s.max_value = r.y
		s.step = r.z
		s.editable = r.y > r.x
		s.value = float((row[1] as Callable).call())
	_syncing = false
	lobby.refresh_stepper_values()
	var m: Dictionary = lobby.MODES[lobby.mode_id]
	_rules_title.text = String(m["name"])
	_visual_note.text = "" if bool(m["real"]) else "HARDPOINT is visual only: it can be set up here but cannot be launched yet."
	if lobby.mode_id == "gungame":
		_visual_note.text = "Gun Game always runs the full 12-tier ladder."


func _pick(id: String) -> void:
	lobby.set_mode(id)
	lobby.play_lock()
	_style_cards()
	_sync_sliders()


func open() -> void:
	visible = true
	_style_cards()
	_sync_sliders()
	for c: Control in [_list, _rules]:
		var dx: float = -80.0 if c == _list else 80.0
		var goal: Vector2 = c.position
		c.position = goal + Vector2(dx, 0)
		c.modulate.a = 0.0
		var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
		t.tween_property(c, "position", goal, 0.3)
		t.tween_property(c, "modulate:a", 1.0, 0.24)
	var first: Button = _cards.get(lobby.mode_id, null) as Button
	if first:
		first.grab_focus.call_deferred()


func close(instant: bool) -> void:
	if not visible:
		return
	if instant:
		visible = false
		return
	var t := create_tween().set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
	t.tween_property(self, "modulate:a", 0.0, 0.18)
	t.tween_callback(func() -> void:
		visible = false
		modulate.a = 1.0)

extends Control
## CHANGE MAP overlay for the custom-games lobby.
## Left: 2-column grid of 320x170 map cards. Right: briefing panel.
## The holo table stays visible in the gap between them; hovering a card
## projects that arena onto it. Clicking locks the map and returns.

const AMBER := Color("#FF8A00")
const CYAN := Color("#00E5FF")
const ENEMY := Color("#FF3B30")
const TEXT := Color(0.92, 0.95, 1.0, 0.96)
const DIM := Color(0.66, 0.73, 0.8, 0.85)
const CARD := Vector2(320, 170)
const MARGIN := 64.0
const TOP := 112.0
const BRIEF_W := 410.0

var lobby  # MultiplayerLobby.gd (untyped: its helpers are called dynamically)
var _grid_panel: Control
var _brief: Control
var _cards: Dictionary = {}
var _size_filter: String = "ALL"
var _filter_btns: Dictionary = {}
var _b_name: Label
var _b_coords: Label
var _b_lore: Label
var _b_bars: Array[ProgressBar] = []
var _b_rec: Label
var _b_status: Label


func setup(owner_lobby) -> void:
	lobby = owner_lobby
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	_build_header()
	_build_grid()
	_build_brief()


func _build_header() -> void:
	var crumb: Label = lobby.make_label("ARMORY  //  MULTIPLAYER  //  CUSTOM GAMES  //  MAP", 16, Color(CYAN, 0.75))
	crumb.position = Vector2(MARGIN, 34)
	add_child(crumb)
	var title: Label = lobby.make_label("SELECT ARENA", 30, AMBER, "ui")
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


func _build_grid() -> void:
	var panel := PanelContainer.new()
	panel.name = "MapGrid"
	panel.anchor_bottom = 1.0
	panel.offset_left = MARGIN
	panel.offset_right = MARGIN + CARD.x * 2.0 + 12.0 + 28.0
	panel.offset_top = TOP
	panel.offset_bottom = -40.0
	var sb: StyleBoxFlat = lobby.glass_box(AMBER, 3)
	sb.content_margin_left = 8
	sb.content_margin_right = 8
	panel.add_theme_stylebox_override("panel", sb)
	add_child(panel)
	_grid_panel = panel
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	panel.add_child(vbox)
	var fbar := HBoxContainer.new()
	fbar.name = "SizeFilterBar"
	fbar.add_theme_constant_override("separation", 8)
	vbox.add_child(fbar)
	for tier: String in ["ALL", "SMALL", "MEDIUM", "LARGE"]:
		var fb := Button.new()
		fb.name = "Filter_" + tier
		fb.text = tier
		fb.focus_mode = Control.FOCUS_ALL
		fb.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		fb.custom_minimum_size = Vector2(96, 32)
		fb.add_theme_font_size_override("font_size", 13)
		fb.pressed.connect(func() -> void: set_size_filter(tier))
		fbar.add_child(fb)
		_filter_btns[tier] = fb
	_style_filters()
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vbox.add_child(scroll)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 12)
	scroll.add_child(grid)
	for id: String in lobby.map_ids():
		var card := _make_card(lobby.map_info(id))
		grid.add_child(card)
		_cards[id] = card


func _make_card(mi: Dictionary) -> Button:
	var id: String = String(mi["id"])
	var b := Button.new()
	b.name = "Map_" + id
	b.custom_minimum_size = CARD
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.clip_contents = true
	var tex: Texture2D = mi["tex"] as Texture2D
	if tex:
		var tr := TextureRect.new()
		tr.texture = tex
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		tr.set_anchors_preset(Control.PRESET_FULL_RECT)
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(tr)
	else:
		var fb := ColorRect.new()
		var sm := ShaderMaterial.new()
		sm.shader = lobby.BLUEPRINT_SHADER
		sm.set_shader_parameter("seed", 3.0)
		fb.material = sm
		fb.set_anchors_preset(Control.PRESET_FULL_RECT)
		fb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(fb)
	var g := Gradient.new()
	g.set_color(0, Color(0, 0, 0, 0))
	g.set_color(1, Color(0, 0.01, 0.03, 0.95))
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.fill_to = Vector2(0, 1)
	gt.width = 4
	gt.height = 64
	var shade := TextureRect.new()
	shade.texture = gt
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade.stretch_mode = TextureRect.STRETCH_SCALE
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.offset_top = 60.0
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(shade)
	var v := VBoxContainer.new()
	v.anchor_top = 1.0
	v.anchor_bottom = 1.0
	v.anchor_right = 1.0
	v.offset_left = 14.0
	v.offset_right = -12.0
	v.offset_top = -60.0
	v.offset_bottom = -10.0
	v.add_theme_constant_override("separation", 0)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(v)
	var title: Label = lobby.make_label(String(mi["name"]), 18, Color.WHITE, "bold")
	title.clip_text = true
	v.add_child(title)
	v.add_child(lobby.make_label(String(mi["tag"]) + ("" if bool(mi["real"]) else "   //   COMING SOON"), 13, CYAN if bool(mi["real"]) else ENEMY))
	var lock: Label = lobby.make_label("LOCKED IN", 12, AMBER)
	lock.name = "Lock"
	lock.position = Vector2(12, 10)
	b.add_child(lock)
	b.mouse_entered.connect(func() -> void:
		b.grab_focus())
	b.focus_entered.connect(func() -> void:
		lobby.menu.call("play_hover")
		_preview(id))
	b.pressed.connect(func() -> void: _pick(id))
	return b


func _apply_button_style(b: Button, on: bool, active_col: Color, bw: int = 3, pad_x: float = 0.0, pad_y: float = 0.0) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.14, 0.20, 0.92) if (on and pad_x > 0.0) else Color(0.02, 0.05, 0.08, 0.9)
	sb.border_color = active_col if on else Color(1, 1, 1, 0.14)
	sb.set_border_width_all(bw if on else 1)
	if pad_x > 0.0 or pad_y > 0.0:
		sb.content_margin_left = pad_x
		sb.content_margin_right = pad_x
		sb.content_margin_top = pad_y
		sb.content_margin_bottom = pad_y
	var hot: StyleBoxFlat = sb.duplicate() as StyleBoxFlat
	hot.border_color = CYAN
	hot.set_border_width_all(bw)
	b.add_theme_stylebox_override("normal", sb)
	b.add_theme_stylebox_override("hover", hot)
	b.add_theme_stylebox_override("focus", hot)
	b.add_theme_stylebox_override("pressed", hot)


func _style_filters() -> void:
	for tier: String in _filter_btns.keys():
		var fb: Button = _filter_btns[tier] as Button
		var on: bool = tier == _size_filter
		_apply_button_style(fb, on, AMBER, 2, 12.0, 4.0)
		fb.add_theme_color_override("font_color", AMBER if on else TEXT)
		fb.add_theme_color_override("font_hover_color", CYAN)
		fb.add_theme_color_override("font_focus_color", CYAN)


## Filter visible map cards by size tier ("ALL", "SMALL", "MEDIUM", "LARGE") while preserving all nodes in tree.
func set_size_filter(tier: String) -> void:
	_size_filter = tier if tier in ["ALL", "SMALL", "MEDIUM", "LARGE"] else "ALL"
	for id: String in _cards.keys():
		var card: Button = _cards[id] as Button
		var mi: Dictionary = lobby.map_info(id)
		var card_tier: String = String(mi.get("size_tier", "MEDIUM"))
		card.visible = (_size_filter == "ALL" or id == "random" or card_tier == _size_filter)
	_style_filters()


func _style_cards() -> void:
	for id: String in _cards.keys():
		var b: Button = _cards[id] as Button
		var on: bool = id == lobby.map_id
		_apply_button_style(b, on, AMBER, 3)
		(b.get_node("Lock") as Label).visible = on


func _build_brief() -> void:
	var panel := PanelContainer.new()
	panel.name = "Briefing"
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.anchor_bottom = 1.0
	panel.offset_left = -MARGIN - BRIEF_W
	panel.offset_right = -MARGIN
	panel.offset_top = TOP
	panel.offset_bottom = -40.0
	panel.add_theme_stylebox_override("panel", lobby.glass_box(CYAN, 3))
	add_child(panel)
	_brief = panel
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	panel.add_child(v)
	v.add_child(lobby.make_label("TACTICAL BRIEFING", 14, CYAN))
	_b_name = lobby.make_label("", 24, Color.WHITE, "bold")
	_b_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_b_name)
	_b_coords = lobby.make_label("", 13, Color(CYAN, 0.7))
	v.add_child(_b_coords)
	v.add_child(lobby.divider("OVERVIEW"))
	_b_lore = lobby.make_label("", 15, TEXT, "ui")
	_b_lore.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_b_lore.custom_minimum_size = Vector2(BRIEF_W - 40.0, 0)
	v.add_child(_b_lore)
	v.add_child(lobby.divider("ENGAGEMENT RANGES"))
	for cap: String in ["CQB", "MID", "LONG"]:
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 10)
		var l: Label = lobby.make_label(cap, 14, DIM)
		l.custom_minimum_size = Vector2(56, 0)
		h.add_child(l)
		var bar := ProgressBar.new()
		bar.show_percentage = false
		bar.custom_minimum_size = Vector2(0, 12)
		bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var bg := StyleBoxFlat.new()
		bg.bg_color = Color(1, 1, 1, 0.06)
		var fill := StyleBoxFlat.new()
		fill.bg_color = AMBER if cap == "CQB" else (CYAN if cap == "MID" else Color(0.7, 0.85, 1.0))
		bar.add_theme_stylebox_override("background", bg)
		bar.add_theme_stylebox_override("fill", fill)
		h.add_child(bar)
		var pct: Label = lobby.make_label("", 13, TEXT)
		pct.custom_minimum_size = Vector2(44, 0)
		pct.name = "Pct"
		h.add_child(pct)
		bar.set_meta("pct", pct)
		v.add_child(h)
		_b_bars.append(bar)
	v.add_child(lobby.divider("RECOMMENDED MODES"))
	_b_rec = lobby.make_label("", 15, AMBER, "ui")
	_b_rec.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_b_rec)
	_b_status = lobby.make_label("", 13, DIM)
	v.add_child(_b_status)


func _preview(id: String) -> void:
	var mi: Dictionary = lobby.map_info(id)
	_b_name.text = String(mi["name"])
	_b_coords.text = "%s  //  %s · %s" % [String(mi["coords"]), String(mi.get("size_tier", "ANY")), String(mi.get("players", ""))]
	_b_lore.text = String(mi["lore"])
	var prof: Vector3 = mi["profile"]
	var tot: float = maxf(1.0, prof.x + prof.y + prof.z)
	var vals: Array[float] = [prof.x / tot, prof.y / tot, prof.z / tot]
	for i in 3:
		var bar: ProgressBar = _b_bars[i]
		var t := create_tween().set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
		t.tween_property(bar, "value", vals[i] * 100.0, 0.25)
		(bar.get_meta("pct") as Label).text = "%d%%" % int(round(vals[i] * 100.0))
	var rec: Array[String] = []
	if prof.x >= prof.y and prof.x >= prof.z:
		rec = ["TEAM DEATHMATCH", "FREE-FOR-ALL", "GUN GAME"]
	elif prof.z >= prof.y:
		rec = ["SEARCH & DESTROY", "TEAM DEATHMATCH"]
	else:
		rec = ["DOMINATION", "HARDPOINT", "TEAM DEATHMATCH"]
	_b_rec.text = "  //  ".join(rec)
	_b_status.text = "LOCKED IN" if id == lobby.map_id else "CLICK TO LOCK IN"
	lobby.menu.call("briefing_preview", id if id != "random" else lobby.resolved_preview_map())


func _pick(id: String) -> void:
	lobby.set_map(id)
	lobby.play_lock()
	_style_cards()
	lobby.menu.call("briefing_select", id if id != "random" else lobby.resolved_preview_map())
	lobby.menu.call("router_back")


func open() -> void:
	visible = true
	_style_cards()
	_preview(lobby.map_id)
	for c: Control in [_grid_panel, _brief]:
		var dx: float = -80.0 if c == _grid_panel else 80.0
		var goal: Vector2 = c.position
		c.position = goal + Vector2(dx, 0)
		c.modulate.a = 0.0
		var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
		t.tween_property(c, "position", goal, 0.3)
		t.tween_property(c, "modulate:a", 1.0, 0.24)
	var first: Button = _cards.get(lobby.map_id, null) as Button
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

extends PanelContainer
## Glass content panel for the tactical main menu: DEPLOY (campaign setup),
## MULTIPLAYER (PvP arena + co-op squad), LOADOUT (custom kits) and SETTINGS.
## Pages are rebuilt from GameState / Net every time something changes, so
## they always show the live values.

const AMBER := Color("#FF8A00")
const CYAN := Color("#00E5FF")
const GLASS := Color(0.04, 0.06, 0.09, 0.74)
const TEXT := Color(0.92, 0.95, 1.0, 0.96)
const DIM := Color(0.66, 0.73, 0.8, 0.85)
const GREEN := Color(0.32, 0.95, 0.56)
const RED := Color(1.0, 0.27, 0.22)

const OPERATOR_ORDER: Array[String] = ["ravager", "alchemist", "warden"]
const PVE_ORDER: Array[String] = ["casual", "infinite", "horror", "overdrive"]
const PVE_MODES := {
	"casual": {"name": "CASUAL", "desc": "Lit night outpost. Hold out to Round 20 and slay the Progenitor, or evac from Round 8."},
	"infinite": {"name": "INFINITE", "desc": "Lit night siege. No final boss, no ceiling: waves escalate until the bunker falls."},
	"horror": {"name": "HORROR", "desc": "Blackwater Sanatorium. The lamp grid fails; crank the breakers. Gloom wisps eat the light, the Lamplighter walks you down. Twelve nights, then dawn."},
	"overdrive": {"name": "OVERDRIVE", "desc": "Zero-horror solar arena: kill-chain ranks, Blitz Pods, mutators and boss drafts."},
}
const PLAYER_CAPS := [[12, "12P"], [16, "16P"], [24, "24P"], [32, "32P"]]
const TEAM_STRUCTURES := [[2, "2 TEAMS"], [4, "4 TEAMS"], [6, "6 TEAMS"], [1, "FFA"]]

## Usable width inside the 384px ops column: panel margins plus scroll gutter.
## Segment labels are fitted against this so nothing is ever ellipsised.
const OPS_BODY_W := 328.0

const ArenaCardScript := preload("res://scripts/ui/tactical_menu/ArenaCard.gd")

const PAGE_TITLES := {
	"deploy": ["TACTICAL DEPLOYMENT", "01"],
	"operators": ["OPERATOR CUSTOMIZATION", "02"],
	"multiplayer": ["MULTIPLAYER OPS", "03"],
	"settings": ["SYSTEM OPTIONS", "05"],
}

var menu: Control
var font_ui: Font
var font_mono: Font
var page: String = ""

var _title: Label
var _index: Label
var _body: VBoxContainer
var _footer: VBoxContainer
var _scroll: ScrollContainer
var _options: Control
var _mp_tab: String = "pvp"
var _ip_text: String = "127.0.0.1"
var _arena_cards: Array = []
var _arena_head: Label
var _random_tex: Texture2D
var _hover_arena: String = ""
var _announced_mode: String = ""


func setup(owner_menu: Control, ui: Font, mono: Font) -> void:
	menu = owner_menu
	font_ui = ui
	font_mono = mono
	var sb := StyleBoxFlat.new()
	sb.bg_color = GLASS
	sb.border_color = Color(CYAN, 0.5)
	sb.border_width_top = 1
	sb.border_width_left = 3
	sb.content_margin_left = 22
	sb.content_margin_right = 22
	sb.content_margin_top = 12
	sb.content_margin_bottom = 12
	add_theme_stylebox_override("panel", sb)
	mouse_filter = Control.MOUSE_FILTER_STOP

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	add_child(v)
	var head := HBoxContainer.new()
	v.add_child(head)
	_title = _label("", 20, AMBER, false)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(_title)
	_index = _label("", 14, Color(CYAN, 0.7))
	head.add_child(_index)
	var rule := ColorRect.new()
	rule.custom_minimum_size = Vector2(0, 1)
	rule.color = Color(CYAN, 0.25)
	v.add_child(rule)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_style_scroll(_scroll)
	v.add_child(_scroll)
	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 6)
	_scroll.add_child(_body)
	_footer = VBoxContainer.new()
	_footer.add_theme_constant_override("separation", 12)
	v.add_child(_footer)

	Net.lobby_changed.connect(_on_net_changed)
	Net.status_changed.connect(_on_net_status)
	Net.match_config_changed.connect(_on_net_changed)


func _exit_tree() -> void:
	if Net.lobby_changed.is_connected(_on_net_changed):
		Net.lobby_changed.disconnect(_on_net_changed)
	if Net.status_changed.is_connected(_on_net_status):
		Net.status_changed.disconnect(_on_net_status)
	if Net.match_config_changed.is_connected(_on_net_changed):
		Net.match_config_changed.disconnect(_on_net_changed)


func _on_net_changed() -> void:
	if visible and (page == "multiplayer" or page == "deploy"):
		refresh()


func _on_net_status(_text: String) -> void:
	_on_net_changed()


func show_page(id: String, mp_tab: String = "") -> void:
	page = id
	if mp_tab != "":
		_mp_tab = mp_tab
	if id == "multiplayer":
		_announced_mode = ""
		_apply_mp_mode()
	elif id == "deploy" and GameState.game_mode == "pvp":
		_restore_pve_mode()
	_scroll.scroll_vertical = 0
	refresh()


## Rebuilds the current page, keeping keyboard focus and scroll position.
func refresh() -> void:
	var focus_name: String = ""
	var f: Control = get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if f and is_ancestor_of(f):
		focus_name = str(f.name)
	var scroll_at: int = _scroll.scroll_vertical
	_arena_cards.clear()
	_hover_arena = ""
	for c in _body.get_children():
		_body.remove_child(c)
		if c != _options:
			c.queue_free()
	for c in _footer.get_children():
		_footer.remove_child(c)
		c.queue_free()
	_arena_head = null
	var t: Array = PAGE_TITLES.get(page, ["", ""])
	_title.text = str(t[0])
	_index.text = "%s / 05" % str(t[1])
	match page:
		"deploy":
			_build_deploy()
		"operators":
			_build_operators()
		"multiplayer":
			_build_multiplayer()
		"settings":
			_build_settings()
	_scroll.set_deferred("scroll_vertical", scroll_at)
	if focus_name != "":
		var n: Node = _find_named(self, focus_name)
		if n is Control and (n as Control).focus_mode != Control.FOCUS_NONE:
			(n as Control).grab_focus.call_deferred()
	if menu and menu.has_method("refresh_operator_showcase"):
		menu.call("refresh_operator_showcase")


func first_focus() -> Control:
	return _first_button(_body)


func _first_button(n: Node) -> Control:
	for c in n.get_children():
		if c is Button and (c as Button).focus_mode != Control.FOCUS_NONE and not (c as Button).disabled:
			return c as Control
		var deeper: Control = _first_button(c)
		if deeper:
			return deeper
	return null


func _find_named(n: Node, nm: String) -> Node:
	for c in n.get_children():
		if str(c.name) == nm:
			return c
		var d: Node = _find_named(c, nm)
		if d:
			return d
	return null


# ------------------------------------------------------------------ widgets

func _label(text: String, size: int, col: Color, mono: bool = true, wrap: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", font_mono if mono else font_ui)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


func _section(text: String, right: String = "", right_col: Color = AMBER) -> Label:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 8)
	var bar := ColorRect.new()
	bar.custom_minimum_size = Vector2(3, 14)
	bar.color = AMBER
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(bar)
	var l := _label(text, 14, CYAN)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(l)
	var rl: Label
	if right != "":
		rl = _label(right, 14, right_col)
		h.add_child(rl)
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 2)
	_body.add_child(spacer)
	_body.add_child(h)
	return rl


func _box(bg: Color, border: Color, left: int, other: int = 1) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.border_width_left = left
	sb.border_width_top = other
	sb.border_width_right = other
	sb.border_width_bottom = other
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	return sb


func _chip(id: String, text: String, selected: bool, on_press: Callable, accent: Color = AMBER, font_size: int = 15, clip: bool = true) -> Button:
	var b := Button.new()
	b.name = id
	b.text = text
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.custom_minimum_size = Vector2(0, 38)
	b.clip_text = clip
	b.add_theme_font_override("font", font_ui)
	b.add_theme_font_size_override("font_size", font_size)
	var normal: StyleBoxFlat = _box(Color(accent, 0.2), accent, 4, 1) if selected else _box(Color(1, 1, 1, 0.035), Color(1, 1, 1, 0.12), 1)
	var hot: StyleBoxFlat = _box(Color(accent, 0.28), CYAN, 4, 1)
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hot)
	b.add_theme_stylebox_override("focus", hot)
	b.add_theme_stylebox_override("pressed", hot)
	b.add_theme_stylebox_override("disabled", _box(Color(1, 1, 1, 0.02), Color(1, 1, 1, 0.06), 1))
	b.add_theme_color_override("font_color", Color.WHITE if selected else DIM)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_focus_color", Color.WHITE)
	b.add_theme_color_override("font_disabled_color", Color(DIM, 0.4))
	b.mouse_entered.connect(func() -> void: menu.call("play_hover"))
	b.pressed.connect(func() -> void:
		menu.call("play_confirm")
		on_press.call())
	return b


func _row(cols: int = 0) -> Container:
	if cols > 0:
		var g := GridContainer.new()
		g.columns = cols
		g.add_theme_constant_override("h_separation", 6)
		g.add_theme_constant_override("v_separation", 6)
		_body.add_child(g)
		return g
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	_body.add_child(h)
	return h


func _card(border: Color) -> VBoxContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", _box(Color(1, 1, 1, 0.03), border, 3))
	_body.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 3)
	p.add_child(v)
	return v


func _action(text: String, col: Color, enabled: bool, on_press: Callable) -> Button:
	var b := _chip("Action_" + text.left(10).replace(" ", "_"), text, true, on_press, col, 20, false)
	b.custom_minimum_size = Vector2(0, 48)
	b.disabled = not enabled
	b.add_theme_font_size_override("font_size", _fit_size(font_ui, text, OPS_BODY_W - 24.0, 20, 12))
	b.add_theme_color_override("font_color", Color.WHITE)
	_footer.add_child(b)
	return b


## Largest font size at or below `start` whose rendered text still fits `avail`.
## Used wherever a label must stay whole instead of being ellipsised.
func _fit_size(font: Font, text: String, avail: float, start: int, minimum: int) -> int:
	var s: int = start
	while s > minimum and font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, s).x > avail:
		s -= 1
	return s


func _style_scroll(scroll: ScrollContainer) -> void:
	var bar := scroll.get_v_scroll_bar()
	var track := StyleBoxFlat.new()
	track.bg_color = Color(CYAN, 0.07)
	track.content_margin_left = 8
	track.content_margin_right = 8
	var grab := StyleBoxFlat.new()
	grab.bg_color = Color(CYAN, 0.5)
	grab.content_margin_left = 8
	grab.content_margin_right = 8
	var hot := StyleBoxFlat.new()
	hot.bg_color = AMBER
	hot.content_margin_left = 8
	hot.content_margin_right = 8
	bar.add_theme_stylebox_override("scroll", track)
	bar.add_theme_stylebox_override("grabber", grab)
	bar.add_theme_stylebox_override("grabber_highlight", hot)
	bar.add_theme_stylebox_override("grabber_pressed", hot)


## Horizontal segmented selector: a caption plus a single row of equal-width
## chips whose labels are font-fitted so every option reads in full.
func _segmented(caption: String, id_prefix: String, options: Array, current: int, on_pick: Callable, accent: Color, enabled: bool) -> void:
	var cap := _label(caption, 11, Color(CYAN, 0.75))
	cap.custom_minimum_size = Vector2(OPS_BODY_W, 0)
	_body.add_child(cap)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 4)
	_body.add_child(h)
	var slot: float = (OPS_BODY_W - 4.0 * float(options.size() - 1)) / float(options.size())
	for opt in options:
		var value: int = int(opt[0])
		var text: String = String(opt[1])
		var b := _chip("%s_%d" % [id_prefix, value], text, current == value, on_pick.bind(value), accent, 12, false)
		b.custom_minimum_size = Vector2(0, 32)
		b.add_theme_font_override("font", font_mono)
		b.add_theme_font_size_override("font_size", _fit_size(font_mono, text, slot - 20.0, 12, 8))
		b.disabled = not enabled
		h.add_child(b)


func _save_and_sync() -> void:
	GameState.write_save()
	if Net.is_online() and Net.is_host():
		Net.sync_match_config()


# ------------------------------------------------------------------ DEPLOY

func _build_deploy() -> void:
	var online: bool = Net.is_online()
	var saved: Dictionary = GameState.load_world()
	if not online and not saved.is_empty() and int(saved.get("players", 1)) <= 1:
		var sm: String = String(saved.get("mode", "casual"))
		var sv := _card(GREEN)
		sv.add_child(_label("SAVED OPERATION AVAILABLE", 14, GREEN))
		var h := HBoxContainer.new()
		sv.add_child(h)
		var info := _label("%s  //  ROUND %d  //  %s" % [String(PVE_MODES.get(sm, PVE_MODES["casual"])["name"]), int(saved.get("round", 1)), GameState.diff_name_for(sm, int(saved.get("difficulty", 1)))], 16, TEXT, false)
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(info)
		var cb := _chip("Continue", "CONTINUE  >", true, _continue_run.bind(saved), GREEN)
		cb.size_flags_horizontal = Control.SIZE_SHRINK_END
		cb.custom_minimum_size = Vector2(150, 34)
		h.add_child(cb)

	# 01 operator
	_section("01 // SELECT OPERATOR")
	var ops := _row()
	for cid in OPERATOR_ORDER:
		if not GameState.CHARACTERS.has(cid):
			continue
		var cd: Dictionary = GameState.CHARACTERS[cid]
		var full: String = String(cd["name"])
		var short: String = full.get_slice("'", 1) if full.contains("'") else full
		ops.add_child(_chip("Op_" + cid, short, GameState.selected_character == cid, _select_operator.bind(cid), Color(cd["accent"])))
	var cur: Dictionary = GameState.CHARACTERS.get(GameState.selected_character, GameState.CHARACTERS["ravager"])
	var dv := _card(Color(cur["accent"]))
	var nh := HBoxContainer.new()
	dv.add_child(nh)
	var nm := _label(String(cur["name"]), 18, TEXT, false)
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nh.add_child(nm)
	nh.add_child(_label(String(cur["codename"]), 13, Color(cur["accent"])))
	dv.add_child(_label(String(cur["summary"]), 14, DIM, true, true))
	dv.add_child(_label("HEALTH %d HP   //   SPEED %.1f M/S" % [int(cur["max_hp"]), float(cur["move_speed"])], 14, CYAN))
	var op_cust := _chip("OpenOperators", "CUSTOMIZE APPEARANCE & MASK  >", false, func() -> void: menu.call("open_page", "operators"), CYAN, 13)
	op_cust.custom_minimum_size = Vector2(0, 32)
	_row().add_child(op_cust)

	# 02 mode
	var mode: String = GameState.game_mode if PVE_MODES.has(GameState.game_mode) else "casual"
	var best: int = _best_round_for(mode)
	_section("02 // OPERATION MODE", ("BEST RD %d" % best) if best > 0 else "")
	var mg := _row(4)
	for mid in PVE_ORDER:
		var col: Color = RED if mid == "horror" else (CYAN if mid == "infinite" else AMBER)
		var mb := _chip("Mode_" + mid, String(PVE_MODES[mid]["name"]), mode == mid, _select_mode.bind(mid), col)
		mb.disabled = online and not Net.is_host()
		mg.add_child(mb)
	_body.add_child(_label(String(PVE_MODES[mode]["desc"]), 14, DIM, true, true))

	# 03 threat tier
	var od: bool = GameState.is_overdrive()
	var names: Array = GameState.OVERDRIVE_DIFFICULTY_NAMES if od else GameState.DIFFICULTY_NAMES
	var tiers: Array = GameState.OVERDRIVE_DIFFICULTIES if od else GameState.DIFFICULTIES
	var cur_d: int = GameState.overdrive_difficulty if od else GameState.difficulty
	cur_d = clampi(cur_d, 0, tiers.size() - 1)
	var score: float = float((tiers[cur_d] as Dictionary).get("score", 1.0))
	_section("03 // THREAT TIER", "SCORE x%s" % str(snappedf(score, 0.01)))
	var dg := _row(4)
	for i in tiers.size():
		var dcol: Color = AMBER.lerp(RED, clampf(float(i - 2) / 4.0, 0.0, 1.0)) if i >= 3 else CYAN
		var db := _chip("Tier_%d" % i, "%s  x%s" % [String(names[i]), str(snappedf(float((tiers[i] as Dictionary).get("score", 1.0)), 0.01))], i == cur_d, _select_tier.bind(i), dcol, 13)
		db.disabled = online and not Net.is_host()
		dg.add_child(db)
	var lines: Array[String] = GameState.overdrive_diff_lines(cur_d) if od else GameState.diff_lines(cur_d)
	_body.add_child(_label("\n".join(lines), 13, DIM, true, true))

	# 04 kit
	_section("04 // DEPLOY KIT")
	var kr := _row()
	var custom: bool = GameState.pve_use_custom_loadout
	var kt := _chip("KitToggle", "CUSTOM KIT: %s" % ("ON" if custom else "OFF"), custom, _toggle_custom_kit, GREEN, 13)
	kt.custom_minimum_size = Vector2(170, 34)
	kt.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	kr.add_child(kt)
	for i in WeaponCatalog.DEFAULT_LOADOUTS.size():
		var sb := _chip("Kit_%d" % i, "S%d" % (i + 1), custom and GameState.active_loadout_index == i, _select_kit.bind(i), CYAN, 13)
		sb.custom_minimum_size = Vector2(46, 34)
		sb.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		kr.add_child(sb)
	if custom:
		var lo: Dictionary = GameState.get_active_loadout()
		_body.add_child(_label("%s   //   %s + %s" % [String(lo.get("name", "")), _weapon_name(String(lo.get("primary", ""))), _weapon_name(String(lo.get("secondary", "")))], 13, CYAN, true, true))
	else:
		_body.add_child(_label("Standard issue sidearm. Earn weapons in the field.", 13, DIM, true, true))

	# footer
	var mode_name: String = String(PVE_MODES[mode]["name"])
	if online and not Net.is_host():
		_action("WAITING FOR HOST TO DEPLOY", DIM, false, func() -> void: pass)
	else:
		_action("DEPLOY  //  %s  //  %s" % [mode_name, String(names[cur_d])], RED if mode == "horror" else AMBER, true, deploy_pve)


func _best_round_for(mid: String) -> int:
	match mid:
		"overdrive":
			return GameState.best_round_overdrive
		"horror":
			return GameState.best_round_horror
		"infinite":
			return GameState.best_round_infinite
	return GameState.best_round


func _weapon_name(w: String) -> String:
	if GameState.WEAPONS.has(w):
		return String(GameState.WEAPONS[w].get("name", w))
	return w.to_upper()


func _select_operator(cid: String) -> void:
	GameState.selected_character = cid
	Net.set_character(cid)
	GameState.write_save()
	refresh()


func _select_mode(mid: String) -> void:
	GameState.game_mode = mid
	GameState.last_pve_mode = mid
	_save_and_sync()
	refresh()


func _select_tier(i: int) -> void:
	if GameState.is_overdrive():
		GameState.overdrive_difficulty = i
	else:
		GameState.difficulty = i
	_save_and_sync()
	refresh()


func _toggle_custom_kit() -> void:
	GameState.pve_use_custom_loadout = not GameState.pve_use_custom_loadout
	GameState.write_save()
	refresh()


func _select_kit(i: int) -> void:
	GameState.pve_use_custom_loadout = true
	GameState.set_active_loadout(i)
	refresh()


## Same steps as the old console's DEPLOY button.
func deploy_pve() -> void:
	if GameState.game_mode == "pvp":
		_restore_pve_mode()
	if Net.is_online():
		if Net.is_host():
			Net.start_game(false)
		return
	GameState.reset_run()
	GameState.run_id = GameState.new_run_id()
	GameState.pending_resume = false
	GameState.late_join = false
	GameState.write_save()
	menu.call("briefing_launch", "nacht")


func _continue_run(saved: Dictionary) -> void:
	GameState.reset_run()
	GameState.run_id = int(saved.get("run_id", 0))
	GameState.game_mode = String(saved.get("mode", "casual"))
	if GameState.is_overdrive():
		GameState.overdrive_difficulty = clampi(int(saved.get("difficulty", 1)), 0, GameState.OVERDRIVE_DIFFICULTIES.size() - 1)
	else:
		GameState.difficulty = clampi(int(saved.get("difficulty", 1)), 0, GameState.DIFFICULTIES.size() - 1)
	GameState.pending_resume = true
	GameState.late_join = false
	menu.call("fade_to", "res://scenes/game.tscn", "RETURNING TO NACHT-7")


# ------------------------------------------------------------------ MULTIPLAYER

func _apply_mp_mode() -> void:
	if _mp_tab == "pvp":
		if GameState.game_mode != "pvp":
			GameState.last_pve_mode = GameState.game_mode
		GameState.game_mode = "pvp"
		if Net.is_online() and Net.is_host():
			Net.sync_match_config()
	elif GameState.game_mode == "pvp":
		_restore_pve_mode()


func _restore_pve_mode() -> void:
	GameState.game_mode = GameState.last_pve_mode if GameState.last_pve_mode != "pvp" else "casual"
	if Net.is_online() and Net.is_host():
		Net.sync_match_config()


func _set_mp_tab(tab: String) -> void:
	_mp_tab = tab
	_apply_mp_mode()
	menu.call("briefing_select", "nacht" if tab == "coop" else GameState.pvp_map)
	refresh()


func _net_status_text() -> String:
	if Net.status_text != "":
		return Net.status_text
	if Net.steam_ok:
		return "STEAM ONLINE AS %s  //  HOST A LOBBY OR ACCEPT AN INVITE" % Net.my_name
	return "STEAM OFFLINE  //  START STEAM FOR RELAY PLAY OR USE DIRECT IP"


func _build_multiplayer() -> void:
	var tabs := _row()
	var half: float = (OPS_BODY_W - 6.0) * 0.5
	for t in [["pvp", "PVP ARENA", AMBER], ["coop", "CO-OP SQUAD", CYAN]]:
		var id: String = String(t[0])
		var text: String = String(t[1])
		var b := _chip("Tab_" + id, text, _mp_tab == id, _set_mp_tab.bind(id), t[2], 15, false)
		b.add_theme_font_size_override("font_size", _fit_size(font_ui, text, half - 22.0, 15, 11))
		tabs.add_child(b)
	if _mp_tab == "pvp":
		_build_pvp()
	else:
		_build_coop()


func _open_lobby() -> void:
	menu.call("fade_to", "res://scenes/MultiplayerLobby.tscn", "OPENING OPS LOBBY")


func _can_edit_match() -> bool:
	return not Net.is_online() or Net.is_host()


func _briefing() -> Node:
	return menu.get("briefing") as Node


# ------------------------------------------------------------------ PVP OPS

func _build_pvp() -> void:
	var edit: bool = _can_edit_match()
	var cur_md: Dictionary = GameState.PVP_MODES.get(GameState.pvp_mode, GameState.PVP_MODES["tdm"])

	_section("01 // GAME MODE", String(cur_md.get("tag", "")))
	for pid in GameState.PVP_MODES.keys():
		_body.add_child(_mode_row(str(pid), GameState.PVP_MODES[pid], edit))
	_announce_mode()

	var locked_short: String = String(GameState.PVP_MAPS.get(GameState.pvp_map, {}).get("short", "RANDOM"))
	_arena_head = _section("02 // ARENA SELECT", locked_short)
	_build_arena_grid(edit)

	_section("03 // MATCH CONFIG")
	_segmented("LOBBY SIZE", "Cap", PLAYER_CAPS, GameState.pvp_player_cap, func(v: int) -> void: _set_pvp("pvp_player_cap", v), CYAN, edit)
	_segmented("TEAM STRUCTURE", "Teams", TEAM_STRUCTURES, GameState.team_preset, _set_team_preset, AMBER, edit)
	var bots: Array = []
	for i in GameState.PVP_BOT_SKILLS.size():
		bots.append([i, String(GameState.PVP_BOT_SKILLS[i]["label"])])
	_segmented("BOT FILL", "Bots", bots, GameState.pvp_bot_skill, func(v: int) -> void: _set_pvp("pvp_bot_skill", v), GREEN, edit)
	_body.add_child(_note(_config_summary(), Color(CYAN, 0.85)))

	_build_squad_picker()
	_build_connection(true)

	_footer.add_child(_lobby_status_bar())
	if Net.is_online() and not Net.is_host():
		_action("WAITING FOR HOST", DIM, false, func() -> void: pass)
	else:
		_action("DEPLOY  //  %s" % String(cur_md.get("name", "PVP")), AMBER, true, _deploy_pvp)


func _note(text: String, col: Color = DIM) -> Label:
	var l := _label(text, 11, col, true, true)
	l.custom_minimum_size = Vector2(OPS_BODY_W, 0)
	return l


## Full-width mode row: complete mode name on the left, rule tag on the right.
## The name is font-fitted rather than ellipsised, so SEARCH & DESTROY reads whole.
func _mode_row(pid: String, md: Dictionary, edit: bool) -> Button:
	var title: String = String(md["name"])
	var on: bool = GameState.pvp_mode == pid
	var b := _chip("Pvp_" + pid, title, on, _set_pvp.bind("pvp_mode", pid), AMBER, 13, false)
	b.custom_minimum_size = Vector2(OPS_BODY_W, 28)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.add_theme_font_size_override("font_size", _fit_size(font_ui, title, OPS_BODY_W - 132.0, 13, 10))
	b.disabled = not edit
	var tag := _label(String(md.get("tag", "")), 10, AMBER if on else Color(CYAN, 0.8))
	tag.anchor_left = 1.0
	tag.anchor_right = 1.0
	tag.anchor_top = 0.0
	tag.anchor_bottom = 1.0
	tag.offset_left = -116.0
	tag.offset_right = -10.0
	tag.offset_top = 0.0
	tag.offset_bottom = 0.0
	tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	tag.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	b.add_child(tag)
	return b


## The arena grid owns its own 220px scroll window so the visual selector stays
## on screen with GAME MODE, instead of pushing MATCH CONFIG off the panel.
func _build_arena_grid(edit: bool) -> void:
	var scroll := ScrollContainer.new()
	scroll.name = "ArenaScroll"
	scroll.custom_minimum_size = Vector2(OPS_BODY_W, 220)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_style_scroll(scroll)
	_body.add_child(scroll)
	var grid := GridContainer.new()
	grid.name = "ArenaGrid"
	grid.columns = 2
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 6)
	scroll.add_child(grid)
	var brief := _briefing()
	var ids: Array = GameState.PVP_MAP_ORDER.duplicate()
	ids.append("random")
	for map_id in ids:
		var card := ArenaCardScript.new()
		var title: String = "CLASSIFIED // RANDOM"
		var tag: String = "AUTO-SELECT ON DEPLOY"
		var tex: Texture2D = _classified_texture()
		if map_id != "random":
			var mi: Dictionary = GameState.PVP_MAPS[map_id]
			title = String(mi.get("short", map_id))
			tag = String(mi.get("combat", mi.get("tag", "")))
			tex = null
			if brief:
				var md = brief.call("map_for", map_id)
				if md:
					tex = md.minimap_blueprint
		grid.add_child(card)
		card.setup(str(map_id), title, tag, tex, font_ui, font_mono)
		card.disabled = not edit
		card.preview_requested.connect(_on_arena_preview)
		card.preview_ended.connect(_on_arena_preview_end)
		card.lock_requested.connect(_on_arena_lock)
		_arena_cards.append(card)
	_refresh_arena_marks()


## Redacted overhead plate for the RANDOM slot, drawn once and cached.
func _classified_texture() -> Texture2D:
	if _random_tex:
		return _random_tex
	var w := 160
	var h := 100
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20771
	for y in h:
		for x in w:
			var n: float = rng.randf_range(0.0, 0.055)
			var grid_line: bool = (x % 16 == 0) or (y % 16 == 0)
			var c := Color(0.02 + n, 0.10 + n, 0.12 + n)
			if grid_line:
				c = Color(0.03, 0.24, 0.28, 1.0)
			if (x + y) % 28 < 7 and y > 24 and y < 34:
				c = Color(0.55, 0.32, 0.02, 1.0)
			if (x + y) % 28 < 7 and y > 66 and y < 76:
				c = Color(0.55, 0.32, 0.02, 1.0)
			img.set_pixel(x, y, c)
	for y in range(40, 60):
		for x in range(24, w - 24):
			var edge: bool = y == 40 or y == 59 or x == 24 or x == w - 25
			img.set_pixel(x, y, Color(0.0, 0.9, 1.0, 1.0) if edge else Color(0.01, 0.02, 0.03, 1.0))
	_random_tex = ImageTexture.create_from_image(img)
	return _random_tex


func _refresh_arena_marks() -> void:
	var locked: String = GameState.pvp_map
	for c in _arena_cards:
		c.set_locked(c.map_id == locked)
		c.set_previewing(c.map_id == _hover_arena and c.map_id != locked)
	if _arena_head:
		var mi: Dictionary = GameState.PVP_MAPS.get(locked, {})
		_arena_head.text = String(mi.get("short", "RANDOM"))


## The command bar at the foot of the HUD narrates the highlighted mode, which
## keeps the ops column's vertical budget for the arena cards.
func _announce_mode() -> void:
	if _announced_mode == GameState.pvp_mode:
		return
	_announced_mode = GameState.pvp_mode
	var md: Dictionary = GameState.PVP_MODES.get(GameState.pvp_mode, {})
	menu.call("_show_description", "%s — %s" % [String(md.get("name", "")), String(md.get("desc", ""))])


func _on_arena_preview(map_id: String) -> void:
	_hover_arena = map_id
	menu.call("briefing_preview", map_id)
	_refresh_arena_marks()


func _on_arena_preview_end(map_id: String) -> void:
	if _hover_arena != map_id:
		return
	_hover_arena = ""
	menu.call("briefing_clear_preview")
	_refresh_arena_marks()


## Locking an arena updates the marks in place: a full rebuild would drop the
## hover state and scroll position out from under the pointer.
func _on_arena_lock(map_id: String) -> void:
	GameState.pvp_map = map_id
	menu.call("briefing_select", map_id)
	_save_and_sync()
	_refresh_arena_marks()


func _config_summary() -> String:
	var structure: String = "FREE-FOR-ALL" if GameState.pvp_is_ffa() else "%d SQUADS OF %d" % [GameState.pvp_team_count(), GameState.pvp_max_per_team()]
	var total: int = GameState.pvp_target_roster(1)
	if GameState.pvp_is_ffa():
		total = mini(total, GameState.pvp_team_count())
	var prof: Dictionary = GameState.pvp_bot_profile()
	return "%02d COMBATANTS  //  %s  //  %s" % [total, structure, String(prof["desc"])]


func _build_squad_picker() -> void:
	_body.add_child(_label("ASSIGNED SQUAD:", 12, AMBER))
	if GameState.pvp_is_ffa():
		_body.add_child(_note("FREE-FOR-ALL: every operator deploys as an independent unit. Squad assignment is disabled."))
		return
	var count: int = GameState.pvp_team_count()
	var my_team: int = clampi(Net.my_team if Net.is_online() else GameState.pvp_selected_team, 0, count - 1)
	var cols: int = 2 if count <= 4 else 3
	var g := GridContainer.new()
	g.columns = cols
	g.add_theme_constant_override("h_separation", 6)
	g.add_theme_constant_override("v_separation", 6)
	_body.add_child(g)
	var slot: float = (OPS_BODY_W - 6.0 * float(cols - 1)) / float(cols)
	for t in count:
		var col: Color = GameState.pvp_team_color(t)
		var text: String = GameState.pvp_team_name(t)
		if Net.is_online():
			text += " (%d)" % Net.count_on_team(t)
		var b := _chip("Team_%d" % t, text, my_team == t, _pick_team.bind(t), col, 12, false)
		b.custom_minimum_size = Vector2(0, 34)
		b.add_theme_font_size_override("font_size", _fit_size(font_ui, text, slot - 22.0, 12, 8))
		if my_team != t:
			b.add_theme_stylebox_override("normal", _box(Color(col, 0.10), Color(col, 0.55), 3))
			b.add_theme_color_override("font_color", col.lightened(0.35))
		g.add_child(b)


## Pinned telemetry strip above DEPLOY. Both live in the footer VBox with a
## 12px gap and 48px minimum height so neither can ever be clipped.
func _lobby_status_bar() -> Control:
	var online: bool = Net.is_online()
	var p := PanelContainer.new()
	p.name = "LobbyStatus"
	p.custom_minimum_size = Vector2(OPS_BODY_W, 48)
	p.add_theme_stylebox_override("panel", _box(Color(CYAN, 0.06), Color(GREEN, 0.55) if online else Color(CYAN, 0.32), 3))
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 10)
	p.add_child(h)
	var led := ColorRect.new()
	led.custom_minimum_size = Vector2(8, 8)
	led.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	led.color = GREEN if online else Color(CYAN, 0.45)
	h.add_child(led)
	if online:
		var tw := led.create_tween().set_loops()
		tw.tween_property(led, "color", Color(GREEN, 0.25), 0.7)
		tw.tween_property(led, "color", GREEN, 0.7)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 1)
	h.add_child(v)
	v.add_child(_label("CONNECTION // LOBBY STATUS", 10, Color(CYAN, 0.7)))
	var line: String = "OFFLINE // LOCAL SIM"
	if online:
		line = ("HOSTING // %s" % Net.transport.to_upper()) if Net.is_host() else ("LINKED // %s" % Net.player_name(1))
	var ll := _label(line, 11, GREEN if online else TEXT)
	ll.clip_text = true
	ll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(ll)
	var humans: int = Net.player_count() if online else 1
	var slots := _label("%02d/%02d" % [humans, GameState.pvp_player_cap], 13, AMBER)
	slots.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(slots)
	var lb := _chip("EnterLobby", "LOBBY  >", false, _open_lobby, AMBER, 11, false)
	lb.custom_minimum_size = Vector2(78, 32)
	lb.size_flags_horizontal = Control.SIZE_SHRINK_END
	lb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lb.tooltip_text = "Open the full pre-match lobby: playlists, map vote and squad ready-up."
	h.add_child(lb)
	return p


func _set_pvp(key: String, value: Variant) -> void:
	GameState.set(key, value)
	if key == "pvp_map":
		menu.call("briefing_select", str(value))
	_save_and_sync()
	refresh()


func _set_team_preset(tp: int) -> void:
	GameState.team_preset = tp
	if GameState.pvp_selected_team >= GameState.pvp_team_count():
		GameState.pvp_selected_team = 0
		Net.set_team(0)
	_save_and_sync()
	refresh()


func _pick_team(t: int) -> void:
	GameState.pvp_selected_team = t
	if Net.is_online():
		Net.set_team(t)
	GameState.write_save()
	refresh()


func _deploy_pvp() -> void:
	GameState.game_mode = "pvp"
	var m_id: String = GameState.resolve_pvp_map()
	menu.call("briefing_select", m_id)
	menu.call("enter_staging", m_id)


func _build_connection(pvp: bool) -> void:
	_section("04 // CONNECTION", "ONLINE" if Net.is_online() else "OFFLINE", GREEN if Net.is_online() else DIM)
	_body.add_child(_note(_net_status_text(), GREEN if Net.is_online() else DIM))
	var half: float = (OPS_BODY_W - 6.0) * 0.5
	var r1 := _row()
	var hs := _seg_button("HostSteam", "HOST STEAM LOBBY", _host.bind(true, pvp), GREEN, half)
	hs.disabled = not Net.steam_ok or Net.is_online()
	r1.add_child(hs)
	var inv := _seg_button("Invite", "INVITE FRIENDS", func() -> void: Net.invite_friends(), GREEN, half)
	inv.disabled = not (Net.steam_ok and Net.lobby_id != 0)
	r1.add_child(inv)
	var hl := _seg_button("HostLan", "HOST DIRECT IP LOBBY", _host.bind(false, pvp), CYAN, OPS_BODY_W)
	hl.disabled = Net.is_online()
	_row().add_child(hl)
	var r2 := _row()
	var ip := LineEdit.new()
	ip.name = "IpEdit"
	ip.text = _ip_text
	ip.placeholder_text = "HOST IP ADDRESS"
	ip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ip.custom_minimum_size = Vector2(120, 36)
	ip.add_theme_font_override("font", font_mono)
	ip.add_theme_font_size_override("font_size", 13)
	ip.add_theme_stylebox_override("normal", _box(Color(0, 0, 0, 0.35), Color(CYAN, 0.4), 1))
	ip.add_theme_stylebox_override("focus", _box(Color(0, 0, 0, 0.45), CYAN, 2, 1))
	ip.add_theme_color_override("font_color", TEXT)
	ip.add_theme_color_override("font_placeholder_color", Color(DIM, 0.6))
	ip.text_changed.connect(func(t: String) -> void: _ip_text = t)
	ip.editable = not Net.is_online()
	r2.add_child(ip)
	var jb := _seg_button("JoinIp", "JOIN", _join_ip, CYAN, 84)
	jb.size_flags_horizontal = Control.SIZE_SHRINK_END
	jb.disabled = Net.is_online()
	r2.add_child(jb)
	if Net.is_online():
		var lv := _seg_button("Leave", "LEAVE LOBBY", _leave_lobby, RED, OPS_BODY_W)
		_row().add_child(lv)
	var roster: Array[String] = []
	var ids: Array = Net.players.keys()
	ids.sort()
	for id in ids:
		var pinfo: Dictionary = Net.players[id]
		var cname: String = String(GameState.CHARACTERS.get(String(pinfo.get("char", "")), {}).get("name", "?"))
		var extra: String = ("  [%s]" % GameState.pvp_team_code(int(pinfo.get("team", 0)))) if pvp else ""
		roster.append("> %s  //  %s%s%s" % [String(pinfo.get("name", "?")), cname, extra, "  (HOST)" if int(id) == 1 else ""])
	_body.add_child(_note("\n".join(roster) if not roster.is_empty() else "NO SQUAD CONNECTED", TEXT if not roster.is_empty() else DIM))


## Connection chip with a fitted mono label so long captions never ellipsise.
func _seg_button(id: String, text: String, on_press: Callable, accent: Color, width: float) -> Button:
	var b := _chip(id, text, false, on_press, accent, 12, false)
	b.custom_minimum_size = Vector2(0, 36)
	b.add_theme_font_override("font", font_mono)
	b.add_theme_font_size_override("font_size", _fit_size(font_mono, text, width - 22.0, 12, 8))
	return b


func _host(steam: bool, pvp: bool) -> void:
	if steam:
		Net.host_steam()
	else:
		Net.host_direct()
	if pvp:
		Net.sync_match_config()
	refresh()


func _join_ip() -> void:
	var addr: String = _ip_text.strip_edges()
	Net.join_direct(addr if addr != "" else "127.0.0.1")
	refresh()


func _leave_lobby() -> void:
	Net.leave()
	refresh()


func _build_coop() -> void:
	var mode: String = GameState.game_mode if PVE_MODES.has(GameState.game_mode) else "casual"
	_section("OPERATION")
	_body.add_child(_label("%s  //  %s  //  %s   (change in CAMPAIGN)" % [String(PVE_MODES[mode]["name"]), GameState.active_diff_name(), String(GameState.CHARACTERS[GameState.selected_character]["name"])], 14, CYAN, true, true))
	_build_connection(false)
	_footer.add_child(_lobby_status_bar())
	if Net.is_online() and Net.is_host():
		var sw: Dictionary = GameState.load_world()
		if not sw.is_empty():
			_action("RESUME ROUND %d" % int(sw.get("round", 1)), GREEN, true, func() -> void: Net.start_game(true))
		_action("START SQUAD GAME", AMBER, true, func() -> void: Net.start_game(false))
	elif Net.is_online():
		_action("WAITING FOR HOST", DIM, false, func() -> void: pass)
	else:
		_action("HOST OR JOIN A SQUAD TO START", DIM, false, func() -> void: pass)


# ------------------------------------------------------------------ OPERATORS

func _build_operators() -> void:
	var zoomed: bool = bool(menu.get("operator_zoom_mask")) if menu else false
	var cam_row := _row(5)
	cam_row.add_child(_chip("ViewFull", "FULL RIG", not zoomed, func() -> void:
		if menu and menu.has_method("set_operator_zoom"):
			menu.call("set_operator_zoom", false)
		refresh()
	, CYAN, 13))
	cam_row.add_child(_chip("ViewMask", "MASK ZOOM", zoomed, func() -> void:
		if menu and menu.has_method("set_operator_zoom"):
			menu.call("set_operator_zoom", true)
		refresh()
	, AMBER, 13))
	cam_row.add_child(_chip("SpinLeft", "< SPIN", false, func() -> void:
		if menu and menu.has_method("spin_operator"):
			menu.call("spin_operator", -0.55)
	, DIM, 13))
	cam_row.add_child(_chip("SpinFront", "FRONT", false, func() -> void:
		if menu and menu.has_method("reset_operator_view"):
			menu.call("reset_operator_view")
	, CYAN, 13))
	cam_row.add_child(_chip("SpinRight", "SPIN >", false, func() -> void:
		if menu and menu.has_method("spin_operator"):
			menu.call("spin_operator", 0.55)
	, DIM, 13))

	# 01 Combat Class
	_section("01 // COMBAT CLASS")
	var ops := _row(3)
	for cid in OPERATOR_ORDER:
		if not GameState.CHARACTERS.has(cid):
			continue
		var cd: Dictionary = GameState.CHARACTERS[cid]
		var full: String = String(cd["name"])
		var short: String = full.get_slice("'", 1) if full.contains("'") else full
		ops.add_child(_chip("Class_" + cid, short, GameState.selected_character == cid, _pick_op_class.bind(cid), Color(cd["accent"]), 14))
	var cur_cd: Dictionary = GameState.CHARACTERS.get(GameState.selected_character, GameState.CHARACTERS["ravager"])
	_body.add_child(_label("%s  —  %s" % [String(cur_cd["name"]), String(cur_cd["codename"])], 13, Color(cur_cd["accent"]), true, true))

	# 02 Tactical Outfit Rig
	var cur_skin: Dictionary = GameState.OPERATOR_SKINS.get(GameState.selected_skin, {})
	_section("02 // TACTICAL OUTFIT RIG", String(cur_skin.get("name", "")))
	var sg := _row(2)
	for sid in GameState.OPERATOR_SKIN_ORDER:
		var sd: Dictionary = GameState.OPERATOR_SKINS[sid]
		sg.add_child(_chip("Skin_" + sid, String(sd["name"]), GameState.selected_skin == sid, _pick_skin.bind(sid), CYAN, 14))
	if cur_skin.has("desc"):
		_body.add_child(_label(String(cur_skin["desc"]), 13, DIM, true, true))

	# 03 Ballistic Mask & LED Emoji Visor
	var cur_mask: Dictionary = GameState.OPERATOR_MASKS.get(GameState.selected_mask, {})
	_section("03 // BALLISTIC MASK & LED VISOR", String(cur_mask.get("name", "")))
	var mg := _row(3)
	for mid in GameState.OPERATOR_MASK_ORDER:
		var md: Dictionary = GameState.OPERATOR_MASKS[mid]
		mg.add_child(_chip("Mask_" + mid, String(md["short"]), GameState.selected_mask == mid, _pick_mask.bind(mid), AMBER, 13))

	# 04 Visor LED & Holo Color
	var cur_acc: Dictionary = GameState.OPERATOR_ACCENTS.get(GameState.selected_accent, {})
	_section("04 // VISOR LED & HOLO COLOR", String(cur_acc.get("name", "")), GameState.get_accent_color())
	var ag := _row(3)
	for aid in GameState.OPERATOR_ACCENT_ORDER:
		var ad: Dictionary = GameState.OPERATOR_ACCENTS[aid]
		var acol: Color = ad.get("color", AMBER) as Color
		ag.add_child(_chip("Accent_" + aid, String(ad["name"]), GameState.selected_accent == aid, _pick_accent.bind(aid), acol, 13))

	# 05 Uniform & Armor Camo
	var cur_camo: Dictionary = GameState.OPERATOR_CAMOS.get(GameState.selected_camo, {})
	_section("05 // UNIFORM & ARMOR CAMO", String(cur_camo.get("name", "")))
	var cg := _row(3)
	for cm_id in GameState.OPERATOR_CAMO_ORDER:
		var cm: Dictionary = GameState.OPERATOR_CAMOS[cm_id]
		var ccol: Color = (cm.get("uniform_tint", Color.WHITE) as Color).lerp(CYAN, 0.25)
		cg.add_child(_chip("Camo_" + cm_id, String(cm["name"]), GameState.selected_camo == cm_id, _pick_camo.bind(cm_id), ccol, 13))

	var frow := HBoxContainer.new()
	frow.add_theme_constant_override("separation", 6)
	_footer.add_child(frow)
	for arr: Array in [
		["RandApp", "RANDOMIZE", CYAN, _randomize_appearance],
		["ResetApp", "DEFAULT", DIM, _reset_appearance],
		["BackApp", "BACK", AMBER, func() -> void: menu.call("close_page")],
	]:
		var fb := _chip(String(arr[0]), String(arr[1]), true, arr[3] as Callable, arr[2] as Color, 16)
		fb.custom_minimum_size = Vector2(0, 44)
		frow.add_child(fb)


func _pick_op_class(cid: String) -> void:
	GameState.set_operator_appearance("character", cid)
	refresh()


func _pick_skin(sid: String) -> void:
	GameState.set_operator_appearance("skin", sid)
	if menu and menu.has_method("set_operator_zoom"):
		menu.call("set_operator_zoom", false)
	refresh()


func _pick_mask(mid: String) -> void:
	GameState.set_operator_appearance("mask", mid)
	if menu and menu.has_method("set_operator_zoom"):
		menu.call("set_operator_zoom", mid != "native")
	refresh()


func _pick_accent(aid: String) -> void:
	GameState.set_operator_appearance("accent", aid)
	refresh()


func _pick_camo(cm_id: String) -> void:
	GameState.set_operator_appearance("camo", cm_id)
	refresh()


func _randomize_appearance() -> void:
	GameState.selected_skin = GameState.OPERATOR_SKIN_ORDER[randi() % GameState.OPERATOR_SKIN_ORDER.size()]
	GameState.selected_mask = GameState.OPERATOR_MASK_ORDER[randi() % GameState.OPERATOR_MASK_ORDER.size()]
	GameState.selected_camo = GameState.OPERATOR_CAMO_ORDER[randi() % GameState.OPERATOR_CAMO_ORDER.size()]
	GameState.set_operator_appearance("accent", GameState.OPERATOR_ACCENT_ORDER[randi() % GameState.OPERATOR_ACCENT_ORDER.size()])
	refresh()


func _reset_appearance() -> void:
	GameState.selected_skin = GameState.OPERATOR_SKIN_ORDER[0]
	GameState.selected_mask = GameState.OPERATOR_MASK_ORDER[0]
	GameState.selected_camo = GameState.OPERATOR_CAMO_ORDER[0]
	GameState.set_operator_appearance("accent", GameState.OPERATOR_ACCENT_ORDER[0])
	if menu and menu.has_method("reset_operator_view"):
		menu.call("reset_operator_view")
	if menu and menu.has_method("set_operator_zoom"):
		menu.call("set_operator_zoom", false)
	refresh()
# ------------------------------------------------------------------ SETTINGS

func _build_settings() -> void:
	if _options == null:
		_options = OptionsPanel.new()
		_options.name = "Options"
		_options.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(_options)

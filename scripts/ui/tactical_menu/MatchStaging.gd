extends PanelContainer
## Pre-match staging lobby. DEPLOY swaps the narrow ops column for this wide
## drawer: live link telemetry on top, the exact roster the director will field
## in the middle, and a five second commit window with a cancel affordance at
## the bottom. The arena streams in on a worker thread while the countdown
## runs, so the hand-off never lands on a black screen.

signal cancelled

const AMBER := Color("#FF8A00")
const CYAN := Color("#00E5FF")
const GREEN := Color(0.32, 0.95, 0.56)
const RED := Color(1.0, 0.27, 0.22)
const GLASS := Color(0.03, 0.05, 0.08, 0.965)
const TEXT := Color(0.92, 0.95, 1.0, 0.96)
const DIM := Color(0.66, 0.73, 0.8, 0.85)

const LEFT_EDGE := 312.0 # clears the compact nav rail
const RIGHT_INSET := 336.0 # leaves the Map Dossier docked on the right
const TOP_EDGE := 150.0
const BOTTOM_INSET := 124.0
const COUNTDOWN := 5.0
const ROW_H := 26.0

var menu: Control
var briefing: Node

var _font_ui: Font
var _font_mono: Font
var _map: MapData

var _title: Label
var _arena: Label
var _telemetry: Label
var _sweep: ColorRect
var _rule: Control
var _roster_grid: GridContainer
var _roster_scroll: ScrollContainer
var _load_label: Label
var _load_bar: ProgressBar
var _load_pct: Label
var _count: Label
var _cancel: Button
var _ready_tally: Label

var _rows: Array[Dictionary] = []
var _t := 0.0
var _tel_t := 0.0
var _armed := false
var _committed := false
var _load_path := ""
var _payload: PackedScene
var _progress := 0.0
var _ready_n := -1
var _tween: Tween


func setup(owner_menu: Control, briefing_controller: Node, ui: Font, mono: Font) -> void:
	menu = owner_menu
	briefing = briefing_controller
	_font_ui = ui
	_font_mono = mono
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	anchor_left = 0.0
	anchor_right = 1.0
	anchor_top = 0.0
	anchor_bottom = 1.0
	offset_left = LEFT_EDGE
	offset_right = -RIGHT_INSET
	offset_top = TOP_EDGE
	offset_bottom = -BOTTOM_INSET
	grow_horizontal = Control.GROW_DIRECTION_BOTH

	var sb := StyleBoxFlat.new()
	sb.bg_color = GLASS
	sb.border_color = Color(AMBER, 0.62)
	sb.border_width_left = 3
	sb.border_width_top = 1
	sb.border_width_right = 1
	sb.border_width_bottom = 1
	sb.content_margin_left = 22
	sb.content_margin_right = 22
	sb.content_margin_top = 16
	sb.content_margin_bottom = 16
	add_theme_stylebox_override("panel", sb)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	add_child(v)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	v.add_child(head)
	_title = _label("// PRE-MATCH STAGING", 22, AMBER, false)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(_title)
	_arena = _label("", 15, CYAN)
	head.add_child(_arena)

	_rule = Control.new()
	_rule.custom_minimum_size = Vector2(0, 2)
	_rule.clip_contents = true
	v.add_child(_rule)
	var rule_bg := ColorRect.new()
	rule_bg.color = Color(CYAN, 0.22)
	rule_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rule.add_child(rule_bg)
	_sweep = ColorRect.new()
	_sweep.color = AMBER
	_sweep.custom_minimum_size = Vector2(90, 2)
	_sweep.size = Vector2(90, 2)
	_rule.add_child(_sweep)

	var tel := PanelContainer.new()
	tel.add_theme_stylebox_override("panel", _box(Color(CYAN, 0.07), Color(CYAN, 0.34), 2))
	tel.custom_minimum_size = Vector2(0, 38)
	v.add_child(tel)
	_telemetry = _label("", 12, CYAN)
	_telemetry.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_telemetry.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	tel.add_child(_telemetry)

	var rhead := HBoxContainer.new()
	v.add_child(rhead)
	var rl := _label("SQUAD & BOT ROSTER", 13, DIM)
	rl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rhead.add_child(rl)
	_ready_tally = _label("", 12, GREEN)
	rhead.add_child(_ready_tally)

	_roster_scroll = ScrollContainer.new()
	_roster_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_roster_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_style_scroll(_roster_scroll)
	v.add_child(_roster_scroll)
	_roster_grid = GridContainer.new()
	_roster_grid.columns = 2
	_roster_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_roster_grid.add_theme_constant_override("h_separation", 12)
	_roster_grid.add_theme_constant_override("v_separation", 10)
	_roster_scroll.add_child(_roster_grid)

	var load_row := HBoxContainer.new()
	load_row.add_theme_constant_override("separation", 10)
	v.add_child(load_row)
	_load_label = _label("ESTABLISHING SECURE UPLINK...", 11, DIM)
	_load_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_load_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	load_row.add_child(_load_label)
	_load_bar = ProgressBar.new()
	_load_bar.custom_minimum_size = Vector2(240, 10)
	_load_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_load_bar.show_percentage = false
	_load_bar.max_value = 100.0
	var bar_bg := StyleBoxFlat.new()
	bar_bg.bg_color = Color(0, 0, 0, 0.45)
	bar_bg.border_color = Color(CYAN, 0.35)
	bar_bg.set_border_width_all(1)
	var bar_fg := StyleBoxFlat.new()
	bar_fg.bg_color = CYAN
	_load_bar.add_theme_stylebox_override("background", bar_bg)
	_load_bar.add_theme_stylebox_override("fill", bar_fg)
	load_row.add_child(_load_bar)
	_load_pct = _label("000%", 12, CYAN)
	_load_pct.custom_minimum_size = Vector2(44, 0)
	_load_pct.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	load_row.add_child(_load_pct)

	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 12)
	v.add_child(foot)
	_count = _label("DEPLOYING IN 00:05", 24, AMBER, false)
	_count.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_count.custom_minimum_size = Vector2(0, 48)
	_count.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	foot.add_child(_count)
	_cancel = Button.new()
	_cancel.name = "CancelDeploy"
	_cancel.text = "[ CANCEL DEPLOY ]"
	_cancel.focus_mode = Control.FOCUS_ALL
	_cancel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_cancel.custom_minimum_size = Vector2(216, 48)
	_cancel.add_theme_font_override("font", _font_ui)
	_cancel.add_theme_font_size_override("font_size", 15)
	var c_normal := _box(Color(RED, 0.12), Color(RED, 0.6), 2)
	var c_hot := _box(Color(RED, 0.3), RED, 3)
	_cancel.add_theme_stylebox_override("normal", c_normal)
	_cancel.add_theme_stylebox_override("hover", c_hot)
	_cancel.add_theme_stylebox_override("focus", c_hot)
	_cancel.add_theme_stylebox_override("pressed", c_hot)
	_cancel.add_theme_color_override("font_color", TEXT)
	_cancel.add_theme_color_override("font_hover_color", Color.WHITE)
	_cancel.add_theme_color_override("font_focus_color", Color.WHITE)
	_cancel.mouse_entered.connect(func() -> void: menu.call("play_hover"))
	_cancel.pressed.connect(_on_cancel)
	foot.add_child(_cancel)

	set_process(false)


# ------------------------------------------------------------------ lifecycle

func open(md: MapData) -> void:
	if md == null:
		return
	_map = md
	_t = 0.0
	_tel_t = 0.0
	_progress = 0.0
	_ready_n = -1
	_payload = null
	_armed = true
	_committed = false
	_arena.text = md.map_name
	_roster_scroll.scroll_vertical = 0
	_build_roster()
	_refresh_telemetry()
	_set_progress(0.0)
	_count.text = "DEPLOYING IN 00:05"
	_count.add_theme_color_override("font_color", AMBER)
	_cancel.disabled = false
	_cancel.text = "[ CANCEL DEPLOY ]"

	_load_path = ""
	if not Net.is_online() and md.scene_path != "" and ResourceLoader.exists(md.scene_path):
		if ResourceLoader.load_threaded_request(md.scene_path) == OK:
			_load_path = md.scene_path
		else:
			_load_label.text = "DIRECT HAND-OFF // WORKER UNAVAILABLE"

	visible = true
	modulate.a = 0.0
	set_process(true)
	if _tween and _tween.is_valid():
		_tween.kill()
	_tween = create_tween()
	_tween.tween_property(self, "modulate:a", 1.0, 0.22) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_cancel.grab_focus.call_deferred()


func close() -> void:
	_armed = false
	_payload = null
	set_process(false)
	if _tween and _tween.is_valid():
		_tween.kill()
	visible = false
	_rows.clear()
	for c in _roster_grid.get_children():
		_roster_grid.remove_child(c)
		c.queue_free()


func _on_cancel() -> void:
	if _committed:
		return
	menu.call("play_confirm")
	_armed = false
	cancelled.emit()


func _process(delta: float) -> void:
	_t += delta
	_tel_t += delta
	if _rule.size.x > 0.0:
		_sweep.position.x = fmod(_t * 220.0, _rule.size.x + 90.0) - 90.0
	_poll_load()
	_refresh_ready()
	if _tel_t >= 0.25:
		_tel_t = 0.0
		_refresh_telemetry()
	if not _armed:
		return
	var left: float = maxf(0.0, COUNTDOWN - _t)
	_count.text = "DEPLOYING IN 00:%02d" % int(ceil(left))
	if left <= 0.0:
		_count.text = "COMMITTING DEPLOYMENT"
		_cancel.disabled = true
		_cancel.text = "[ LOCKED IN ]"
		if _load_path == "" or _progress >= 1.0:
			_commit()


# ------------------------------------------------------------------ telemetry

func _refresh_telemetry() -> void:
	var relay := "ISTANBUL-02"
	var ping := "00ms"
	var link := "LOCAL SIM"
	if Net.is_online():
		if Net.transport == "steam":
			relay = "STEAM-EU-%02d" % (1 + int(Net.lobby_id % 4))
			link = "STEAM RELAY"
		else:
			relay = "DIRECT-01"
			link = "DIRECT LINK"
		var host_id: int = 1 if Net.is_client() else Net.my_id()
		var rtt: int = Net.peer_latency(host_id)
		if Net.is_host():
			rtt = _worst_peer_ping()
		ping = "%02dms" % rtt if rtt >= 0 else "--"
	var humans: int = maxi(1, Net.player_count()) if Net.is_online() else 1
	var total: int = _rows.size()
	_telemetry.text = "RELAY: %s   //   PING: %s   //   TICKRATE: %dHz   //   %s   //   SLOTS %02d/%02d   //   HUMANS %d" % [
		relay, ping, Engine.physics_ticks_per_second, link, total, GameState.pvp_player_cap, humans]


func _worst_peer_ping() -> int:
	var worst := 0
	var found := false
	for id in Net.players.keys():
		var p: int = Net.peer_latency(int(id))
		if p >= 0:
			worst = maxi(worst, p)
			found = true
	return worst if found else -1


# ------------------------------------------------------------------ roster

## Mirrors PvpDirector._build_initial_roster exactly: humans claim their slots
## first, then bots round-robin into the least filled squad. Same callsigns,
## same order, so nothing on this screen contradicts the match that starts.
func _build_roster() -> void:
	_rows.clear()
	for c in _roster_grid.get_children():
		_roster_grid.remove_child(c)
		c.queue_free()

	var team_count: int = GameState.pvp_team_count()
	var max_per: int = GameState.pvp_max_per_team()
	var counts: Array[int] = []
	counts.resize(team_count)
	var members: Array[Dictionary] = []

	if Net.is_online():
		var ids: Array = Net.players.keys()
		ids.sort()
		for id_v in ids:
			var pid: int = int(id_v)
			var tid: int = clampi(Net.player_team(pid), 0, team_count - 1)
			if counts[tid] >= max_per:
				tid = _least_filled(counts, team_count, max_per)
			if tid < 0:
				break
			counts[tid] += 1
			members.append({
				"name": Net.player_name(pid), "team": tid, "bot": false,
				"peer": pid, "me": pid == Net.my_id(), "rank": 3,
				"ready_at": 0.0 if pid == Net.my_id() else 0.6,
			})
	else:
		var my_t: int = clampi(GameState.pvp_selected_team, 0, team_count - 1)
		counts[my_t] += 1
		members.append({
			"name": Net.my_name if Net.my_name != "" else "OPERATOR", "team": my_t,
			"bot": false, "peer": Net.my_id(), "me": true, "rank": 3, "ready_at": 0.0,
		})

	var target: int = GameState.pvp_target_roster(members.size())
	if GameState.pvp_is_ffa():
		target = mini(target, team_count)
	var skill: int = clampi(GameState.pvp_bot_skill, 0, 2)
	var bot_idx := 0
	var safety := 0
	while members.size() < target and safety < 64:
		safety += 1
		var pick: int = _least_filled(counts, team_count, max_per)
		if pick < 0:
			break
		counts[pick] += 1
		var bname: String = PvpDirector.BOT_CALLSIGNS[bot_idx % PvpDirector.BOT_CALLSIGNS.size()]
		if bot_idx >= PvpDirector.BOT_CALLSIGNS.size():
			bname += "-%d" % (1 + bot_idx / PvpDirector.BOT_CALLSIGNS.size())
		members.append({
			"name": bname, "team": pick, "bot": true, "peer": -1, "me": false,
			"rank": 1 + ((bot_idx * 3 + skill) % (2 if skill < 2 else 3)),
			"ready_at": 0.30 + float(bot_idx) * 0.115,
		})
		bot_idx += 1

	if GameState.pvp_is_ffa():
		_build_ffa_columns(members)
	else:
		# Reserve rows for the slots this lobby will actually field, not the
		# squad's hard ceiling — a 16P match on 2 squads fills 8 of 16 each.
		var expect: int = int(ceil(float(target) / float(team_count)))
		for t in team_count:
			var squad: Array[Dictionary] = []
			for m in members:
				if int(m["team"]) == t:
					squad.append(m)
			_roster_grid.add_child(_team_block(t, squad, max_per, expect))
	_refresh_ready()


func _least_filled(counts: Array[int], team_count: int, max_per: int) -> int:
	var best_t := -1
	var best_c := 999
	for i in team_count:
		if counts[i] < max_per and counts[i] < best_c:
			best_c = counts[i]
			best_t = i
	return best_t


func _build_ffa_columns(members: Array[Dictionary]) -> void:
	var half: int = int(ceil(float(members.size()) * 0.5))
	for col in 2:
		var from: int = half * col
		var to: int = mini(half * (col + 1), members.size())
		var slice: Array[Dictionary] = []
		for i in range(from, to):
			slice.append(members[i])
		var block := _shell(Color(CYAN, 0.32))
		var head := HBoxContainer.new()
		block.add_child(head)
		var t := _label("OPERATORS %02d-%02d" % [from + 1, maxi(from + 1, to)], 13, CYAN, false)
		t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(t)
		head.add_child(_label("FREE-FOR-ALL", 10, AMBER))
		for m in slice:
			block.add_child(_member_row(m, GameState.pvp_team_color(int(m["team"])), "FFA"))
		_roster_grid.add_child(block.get_parent())


func _team_block(t: int, squad: Array[Dictionary], max_per: int, expect: int) -> Control:
	var col: Color = GameState.pvp_team_color(t)
	var block := _shell(Color(col, 0.55))
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	block.add_child(head)
	var name_l := _label(GameState.pvp_team_name(t) + " SQUAD", 14, col, false)
	name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(name_l)
	head.add_child(_label("[%s]" % GameState.pvp_team_code(t), 11, Color(col, 0.8)))
	head.add_child(_label("%02d/%02d" % [squad.size(), max_per], 11, DIM))
	for m in squad:
		block.add_child(_member_row(m, col, GameState.pvp_team_code(t)))
	for _i in range(maxi(0, expect - squad.size())):
		block.add_child(_empty_row())
	return block.get_parent()


func _shell(border: Color) -> VBoxContainer:
	var p := PanelContainer.new()
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.add_theme_stylebox_override("panel", _box(Color(1, 1, 1, 0.028), border, 2))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	p.add_child(v)
	return v


func _member_row(m: Dictionary, col: Color, code: String) -> Control:
	var row := PanelContainer.new()
	row.custom_minimum_size = Vector2(0, ROW_H)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_stylebox_override("panel", _box(Color(col, 0.10) if bool(m["me"]) else Color(1, 1, 1, 0.02), Color(col, 0.55) if bool(m["me"]) else Color(1, 1, 1, 0.06), 2, 0))
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	row.add_child(h)

	var pips := _label("▲".repeat(int(m["rank"])), 9, Color(col, 0.95))
	pips.custom_minimum_size = Vector2(28, 0)
	pips.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	h.add_child(pips)

	var tag := _label("[%s]" % code, 10, Color(col, 0.85))
	tag.custom_minimum_size = Vector2(38, 0)
	tag.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	h.add_child(tag)

	var nm := _label(String(m["name"]), 12, Color.WHITE if bool(m["me"]) else TEXT, false)
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nm.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	nm.clip_text = true
	h.add_child(nm)

	if bool(m["me"]):
		var you := _label("YOU", 9, AMBER)
		you.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		h.add_child(you)

	var st := _label("", 10, DIM)
	st.custom_minimum_size = Vector2(78, 0)
	st.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	st.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	h.add_child(st)

	_rows.append({"data": m, "status": st, "row": row, "ready": false, "seen": false})
	return row


func _empty_row() -> Control:
	var row := PanelContainer.new()
	row.custom_minimum_size = Vector2(0, ROW_H)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_stylebox_override("panel", _box(Color(1, 1, 1, 0.012), Color(1, 1, 1, 0.04), 2, 0))
	var l := _label("-- OPEN SLOT --", 10, Color(DIM, 0.4))
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(l)
	return row


func _refresh_ready() -> void:
	var ready_n := 0
	for r in _rows:
		var m: Dictionary = r["data"]
		var is_ready: bool = _t >= float(m["ready_at"])
		if not bool(m["bot"]) and Net.is_online() and not bool(m["me"]):
			is_ready = Net.lobby_ready_of(int(m["peer"]))
		if is_ready:
			ready_n += 1
		if is_ready == bool(r["ready"]) and bool(r["seen"]):
			continue
		r["seen"] = true
		r["ready"] = is_ready
		var st: Label = r["status"]
		if is_ready:
			st.text = "READY"
			st.add_theme_color_override("font_color", GREEN)
			st.self_modulate = Color(2.2, 2.2, 2.2, 1.0)
			var tw := create_tween()
			tw.tween_property(st, "self_modulate", Color.WHITE, 0.4) \
				.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		elif bool(m["bot"]):
			st.text = "BOT // %s" % String(GameState.pvp_bot_profile()["short"])
			st.add_theme_color_override("font_color", Color(CYAN, 0.8))
		else:
			st.text = "SYNCING"
			st.add_theme_color_override("font_color", AMBER)
	if ready_n == _ready_n:
		return
	_ready_n = ready_n
	_ready_tally.text = "%02d / %02d READY" % [ready_n, _rows.size()]
	_ready_tally.add_theme_color_override("font_color", GREEN if ready_n == _rows.size() else AMBER)


# ------------------------------------------------------------------ payload

func _poll_load() -> void:
	if _load_path == "":
		return
	var prog: Array = []
	var st := ResourceLoader.load_threaded_get_status(_load_path, prog)
	match st:
		ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			_set_progress(float(prog[0]) if prog.size() > 0 else _progress)
		ResourceLoader.THREAD_LOAD_LOADED:
			var ps: PackedScene = ResourceLoader.load_threaded_get(_load_path) as PackedScene
			_load_path = ""
			_payload = ps
			_set_progress(1.0)
			if ps == null:
				_fail("PAYLOAD CORRUPT // RETURNING TO OPS TABLE")
			elif _armed and _t >= COUNTDOWN:
				_commit_packed(ps)
			elif not _armed:
				_load_label.text = "ARENA CACHED // STANDING BY"
		ResourceLoader.THREAD_LOAD_FAILED, ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			_load_path = ""
			_fail("UPLINK FAILED // RESOURCE UNAVAILABLE")


func _set_progress(p: float) -> void:
	_progress = clampf(p, 0.0, 1.0)
	_load_bar.value = _progress * 100.0
	_load_pct.text = "%03d%%" % int(_progress * 100.0)
	if _progress >= 1.0:
		_load_label.text = "ARENA RESIDENT // AWAITING COMMIT"
	elif _progress < 0.25:
		_load_label.text = "ESTABLISHING SECURE UPLINK..."
	elif _progress < 0.6:
		_load_label.text = "STREAMING TERRAIN GEOMETRY..."
	elif _progress < 0.9:
		_load_label.text = "BAKING NAVIGATION MESH..."
	else:
		_load_label.text = "SYNCING SQUAD TELEMETRY..."


func _fail(msg: String) -> void:
	_armed = false
	_load_label.text = msg
	_load_label.add_theme_color_override("font_color", RED)
	_count.text = "DEPLOY ABORTED"
	_count.add_theme_color_override("font_color", RED)
	_cancel.disabled = false
	_cancel.text = "[ RETURN TO OPS ]"


func _commit() -> void:
	if _committed or _map == null:
		return
	_armed = false
	if _load_path != "":
		var ps: PackedScene = ResourceLoader.load_threaded_get(_load_path) as PackedScene
		_load_path = ""
		_payload = ps
	if _payload and not Net.is_online():
		_commit_packed(_payload)
		return
	_committed = true
	set_process(false)
	menu.call("play_confirm")
	menu.set("_leaving", true)
	if Net.is_online():
		if Net.is_host():
			Net.sync_match_config()
			Net.start_game(false)
		return
	briefing.call("prepare_run", _map)
	menu.call("fade_to", _map.scene_path, "DEPLOYING TO %s" % _map.map_name)


func _commit_packed(ps: PackedScene) -> void:
	if _committed or _map == null:
		return
	_committed = true
	_armed = false
	set_process(false)
	menu.call("play_confirm")
	menu.set("_leaving", true)
	briefing.call("prepare_run", _map)
	get_tree().change_scene_to_packed(ps)


# ------------------------------------------------------------------ widgets

func _label(text: String, size: int, col: Color, ui_font: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_override("font", _font_ui if ui_font else _font_mono)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	return l


func _box(bg: Color, border: Color, left: int, other: int = 1) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.border_width_left = left
	sb.border_width_top = other
	sb.border_width_right = other
	sb.border_width_bottom = other
	sb.content_margin_left = 8
	sb.content_margin_right = 8
	sb.content_margin_top = 3
	sb.content_margin_bottom = 3
	return sb


func _style_scroll(scroll: ScrollContainer) -> void:
	var bar := scroll.get_v_scroll_bar()
	var track := StyleBoxFlat.new()
	track.bg_color = Color(CYAN, 0.07)
	track.content_margin_left = 8
	track.content_margin_right = 8
	var grab := StyleBoxFlat.new()
	grab.bg_color = Color(CYAN, 0.55)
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
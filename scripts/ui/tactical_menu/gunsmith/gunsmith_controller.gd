class_name GunsmithController
extends Node
## Interactive 3D gunsmith for the tactical menu's LOADOUTS state.
##
## Owns the bench while active: damped drag-orbit of the WeaponPedestal, wheel
## macro zoom, cyan callout pins projected from the rifle's Socket_* hardpoints,
## a bottom attachment selector strip and a live segmented stat panel with
## green/red trade-off previews. Equipping slams the part onto its rail with a
## scale punch, a positional kick, an amber flash and a bolt-cycle snap.

const CYAN := Color("#00E5FF")
const AMBER := Color("#FF8A00")
const GREEN := Color("#2EFF7B")
const RED := Color("#FF3B30")
const GLASS := Color(0.04, 0.06, 0.09, 0.74)
const DIM := Color(0.78, 0.84, 0.9, 0.82)

const ZOOM_FULL := 1.35
const ZOOM_MACRO := 0.48
const SOCKET_FRAME := 0.52
const YAW_LIMIT := deg_to_rad(180.0)
const PITCH_LIMIT := deg_to_rad(35.0)
const DRAG_SPEED := 0.0052          # rad per pixel
const INERTIA_DAMP := 5.5
const STAT_KEYS: Array[String] = ["damage", "fire_rate", "accuracy", "range", "handling", "mobility"]
const STAT_LABELS := {"damage": "DAMAGE", "fire_rate": "FIRE RATE", "accuracy": "ACCURACY", "range": "RANGE", "handling": "HANDLING", "mobility": "MOBILITY"}
const SOCK_ALIAS := {"GRIP": "Socket_Underbarrel", "AMMO": "Socket_Ammo_FMJ", "LOAD": "Socket_Ammo_PlusP"}
# decorate_viewmodel only emits Socket_* nodes for equipped attachments, so
# empty rails get these model-space anchors (fractions of the weapon span).
const RAIL_POS := {
	"OPTIC": Vector3(0.0, 0.10, -0.10),
	"MUZZLE": Vector3(0.0, 0.02, -0.48),
	"BARREL": Vector3(0.0, 0.02, -0.32),
	"GRIP": Vector3(0.0, -0.12, 0.10),
	"MAG": Vector3(0.0, -0.16, 0.02),
	"LASER": Vector3(0.06, -0.02, -0.30),
	"AMMO": Vector3(0.0, 0.02, 0.06),
	"LOAD": Vector3(0.0, 0.08, 0.14),
}

var active := false
var preset: WeaponPreset
var equipped: Dictionary = {}       # category -> AttachmentData
var slot := "primary"
var show_kit_setup := true
var _w_id := ""
var _title: Label
var _class: Label
var _kit: Button
var _slot_chips: Dictionary = {}

var _menu: Control
var _pedestal: Node3D
var _rig: Node3D
var _camera: Camera3D
var _hud: Control
var _container: SubViewportContainer
var _subvp: SubViewport
var _rifle: Node3D
var _font_ui: Font
var _font_mono: Font

var _ui: Control
var _pins: Dictionary = {}          # category -> RailPin
var _strip: PanelContainer
var _strip_title: Label
var _strip_row: HBoxContainer
var _cards: Array[Button] = []
var _stats: StatPanel
var _snap: AudioStreamPlayer

var _open_cat := ""
var _preview: AttachmentData
var _preview_cat := ""
var _yaw := 0.0
var _pitch := 0.0
var _yaw_vel := 0.0
var _pitch_vel := 0.0
var _dragging := false
var _last_mouse := Vector2.ZERO
var _last_motion_t := 0.0
var _zoom := ZOOM_FULL
var _zoom_target := ZOOM_FULL
var _frame_dist := ZOOM_FULL
var _framing := false
var _kick := Vector3.ZERO
var _time := 0.0
var _orient_tween: Tween
var _fly_tween: Tween


func setup(menu: Control, pedestal: Node3D, rig: Node3D, camera: Camera3D, hud: Control,
		container: SubViewportContainer, subvp: SubViewport, ui_font: Font, mono_font: Font) -> void:
	_menu = menu
	_pedestal = pedestal
	_rig = rig
	_camera = camera
	_hud = hud
	_container = container
	_subvp = subvp
	_font_ui = ui_font
	_font_mono = mono_font
	preset = GunsmithCatalog.preset_for(String(GameState.get_active_loadout().get("primary", "rifle")))
	_build_ui()
	_snap = AudioStreamPlayer.new()
	_snap.stream = load("res://assets/audio/bolt_cycle.wav") as AudioStream
	_snap.volume_db = -5.0
	add_child(_snap)


# ------------------------------------------------------------------ lifecycle

func enter_for(w_id: String, slot_name: String) -> void:
	if active:
		return
	slot = slot_name
	_w_id = w_id
	preset = GunsmithCatalog.preset_for(w_id)
	_load_equipped()
	_rebuild_bench()
	_refresh_header()
	active = true
	_yaw = wrapf(_pedestal.rotation.y, -PI, PI)
	_pitch = _pedestal.rotation.x
	_yaw_vel = 0.0
	_pitch_vel = 0.0
	_zoom = ZOOM_FULL
	_zoom_target = ZOOM_FULL
	_frame_dist = ZOOM_FULL
	_open_cat = ""
	_preview = null
	_ui.visible = true
	_strip.visible = false
	_menu.call("set_nav_visible", false)
	_menu.call("cancel_camera_tween")
	_fly_to(_frame_full(), ZOOM_FULL)
	if _orient_tween and _orient_tween.is_valid():
		_orient_tween.kill()
	_orient_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	_orient_tween.tween_property(self, "_yaw", -0.3, 0.7)
	_orient_tween.tween_property(self, "_pitch", 0.0, 0.7)
	_refresh_stats()
	_refresh_pins()
	if not _pins.is_empty():
		(_pins["OPTIC"] as Control).grab_focus.call_deferred()


func exit() -> void:
	if not active:
		return
	active = false
	_dragging = false
	_open_cat = ""
	_preview = null
	_ui.visible = false
	if is_instance_valid(_rifle):
		_rifle.queue_free()
	_rifle = null
	_menu.call("set_nav_visible", true)


# ------------------------------------------------------------------ loadout bridge

func _atts_key() -> String:
	return "attachments" if slot == "primary" else "sec_attachments"


func _camo_id() -> String:
	return String(GameState.get_active_loadout().get("pri_camo" if slot == "primary" else "sec_camo", "factory"))


func _att_by_id(aid: String) -> AttachmentData:
	for a in preset.available_attachments:
		if a.id == aid:
			return a
	return null


func _load_equipped() -> void:
	equipped.clear()
	var atts: Array = GameState.get_active_loadout().get(_atts_key(), [])
	for aid in atts:
		var a := _att_by_id(String(aid))
		if a != null:
			equipped[a.category] = a


func _rebuild_bench() -> void:
	if is_instance_valid(_rifle):
		_rifle.queue_free()
	var atts: Array = GameState.get_active_loadout().get(_atts_key(), [])
	var gun := WeaponRigBuilder.build_gunsmith_weapon(_w_id, atts, _camo_id())
	var span := float(gun.get_meta("span", 0.7))
	var target := 0.70 if span >= 0.45 else 0.48
	gun.scale = Vector3.ONE * clampf(target / span, 0.55, 1.95)
	gun.rotation = Vector3(0, deg_to_rad(90), 0)
	_pedestal.add_child(gun)
	_rifle = gun
	for cat in AttachmentData.CATEGORIES:
		if _socket_for(cat) != null:
			continue
		var mk := Node3D.new()
		mk.name = SOCK_ALIAS.get(cat, WeaponBuilder.socket_name(cat))
		mk.position = RAIL_POS.get(cat, Vector3.ZERO) * span
		gun.add_child(mk)


func _socket_for(cat: String) -> Node3D:
	var nm: String = SOCK_ALIAS.get(cat, WeaponBuilder.socket_name(cat))
	return _rifle.find_child(nm, true, false) as Node3D


func _anchor_pos(cat: String) -> Vector3:
	var sock := _socket_for(cat)
	if sock != null:
		return sock.global_position
	return _rifle.global_position + Vector3(0, 0.06, 0)


func _swap_slot(s: String) -> void:
	if s == slot:
		return
	slot = s
	_w_id = String(GameState.get_active_loadout().get(s, "rifle" if s == "primary" else "pistol"))
	preset = GunsmithCatalog.preset_for(_w_id)
	_load_equipped()
	_rebuild_bench()
	_refresh_header()
	close_strip()
	_refresh_pins()
	_refresh_stats()
	_menu.call("play_confirm")


func _refresh_header() -> void:
	_title.text = preset.weapon_name
	_class.text = preset.weapon_class
	_kit.visible = show_kit_setup
	for s in _slot_chips:
		var b: Button = _slot_chips[s]
		var on: bool = s == slot
		b.add_theme_color_override("font_color", AMBER if on else DIM)
		b.add_theme_stylebox_override("normal", _card_box(on))
		b.add_theme_stylebox_override("hover", _card_box(true))
		b.add_theme_stylebox_override("focus", _card_box(true))
		b.add_theme_stylebox_override("pressed", _card_box(true))


func _process(delta: float) -> void:
	if not active:
		return
	_time += delta
	if not _dragging:
		_yaw += _yaw_vel * delta
		_pitch += _pitch_vel * delta
		var damp := exp(-INERTIA_DAMP * delta)
		_yaw_vel *= damp
		_pitch_vel *= damp
		if absf(_yaw) >= YAW_LIMIT:
			_yaw = clampf(_yaw, -YAW_LIMIT, YAW_LIMIT)
			_yaw_vel = 0.0
		if absf(_pitch) >= PITCH_LIMIT:
			_pitch = clampf(_pitch, -PITCH_LIMIT, PITCH_LIMIT)
			_pitch_vel = 0.0
	_pedestal.rotation.y = _yaw
	_pedestal.rotation.x = _pitch
	if not _framing:
		_zoom = lerpf(_zoom, _zoom_target, clampf(1.0 - exp(-10.0 * delta), 0.0, 1.0))
	_camera.position = Vector3(0.0, 0.0, _zoom - _frame_dist)
	_camera.rotation = Vector3.ZERO
	_kick *= exp(-9.0 * delta)
	_rifle.position.x = _kick.x
	_rifle.position.z = _kick.z
	_update_pins()
	_stats.tick(_time)


func _unhandled_input(event: InputEvent) -> void:
	if not active:
		return
	if event.is_action_pressed("ui_cancel"):
		if _open_cat != "":
			close_strip()
			get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if _open_cat != "":
					close_strip()
					get_viewport().set_input_as_handled()
					return
				_dragging = true
				_last_mouse = mb.position
				_yaw_vel = 0.0
				_pitch_vel = 0.0
				if _orient_tween and _orient_tween.is_valid():
					_orient_tween.kill()
				get_viewport().set_input_as_handled()
			else:
				_dragging = false
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			if _open_cat != "":
				close_strip()
			else:
				_menu.call("cancel_camera_tween")
				_fly_to(_frame_full(), ZOOM_FULL)
			get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_zoom_target = clampf(_zoom_target - 0.14, ZOOM_MACRO, ZOOM_FULL)
			get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_zoom_target = clampf(_zoom_target + 0.14, ZOOM_MACRO, ZOOM_FULL)
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		var d := mm.position - _last_mouse
		_last_mouse = mm.position
		_yaw = clampf(_yaw - d.x * DRAG_SPEED, -YAW_LIMIT, YAW_LIMIT)
		_pitch = clampf(_pitch + d.y * DRAG_SPEED, -PITCH_LIMIT, PITCH_LIMIT)
		var now := Time.get_ticks_msec() / 1000.0
		var dt := maxf(now - _last_motion_t, 1.0 / 240.0)
		_last_motion_t = now
		_yaw_vel = clampf(-d.x * DRAG_SPEED / dt, -5.0, 5.0)
		_pitch_vel = clampf(d.y * DRAG_SPEED / dt, -5.0, 5.0)


# ------------------------------------------------------------------ camera

func _frame_full() -> Transform3D:
	var center := _pedestal.global_position
	var dir := Vector3(0.42, 0.18, 0.9).normalized()
	return Transform3D(Basis.IDENTITY, center + dir * ZOOM_FULL).looking_at(center, Vector3.UP)


func _fly_to(target: Transform3D, dist: float) -> void:
	if _fly_tween and _fly_tween.is_valid():
		_fly_tween.kill()
	_framing = true
	_frame_dist = dist
	var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	t.tween_property(_rig, "global_transform", target, 0.6)
	t.tween_property(self, "_zoom", dist, 0.6)
	t.chain().tween_callback(func() -> void:
		_framing = false
		_zoom_target = _zoom)
	_fly_tween = t


func _focus_socket(cat: String) -> void:
	var focus := _anchor_pos(cat)
	var fwd := -_rig.global_transform.basis.z
	var origin := focus - fwd * SOCKET_FRAME + Vector3.UP * 0.02
	_menu.call("cancel_camera_tween")
	_fly_to(Transform3D(Basis.IDENTITY, origin).looking_at(focus, Vector3.UP), SOCKET_FRAME)


# ------------------------------------------------------------------ pins

func _update_pins() -> void:
	var vp_size := Vector2(_subvp.size)
	var scale := _container.size / vp_size
	for cat in _pins:
		var pin: RailPin = _pins[cat]
		var world_pos := _anchor_pos(cat)
		if _camera.is_position_behind(world_pos):
			pin.visible = false
			continue
		var proj := _camera.unproject_position(world_pos)
		if proj.x < -60.0 or proj.y < -60.0 or proj.x > vp_size.x + 60.0 or proj.y > vp_size.y + 60.0:
			pin.visible = false
			continue
		pin.visible = true
		var hud_pos := proj * scale
		pin.flip = hud_pos.x > _hud.size.x * 0.6
		pin.position = hud_pos - pin.dot_pos()


func _refresh_pins() -> void:
	for cat in _pins:
		var pin: RailPin = _pins[cat]
		var att: AttachmentData = equipped.get(cat)
		pin.set_texts(cat, att.display_name if att else "")
		pin.highlighted = cat == _open_cat
		pin.queue_redraw()


# ------------------------------------------------------------------ selector strip

func open_category(cat: String) -> void:
	if _open_cat == cat:
		close_strip()
		return
	_open_cat = cat
	_preview = null
	_strip_title.text = "%s RAIL  //  SELECT ATTACHMENT  [%d/3 MODS]" % [cat, equipped.size()]
	for c in _cards:
		c.queue_free()
	_cards.clear()
	_add_card(cat, null)
	for att in preset.attachments_for(cat):
		_add_card(cat, att)
	_strip.visible = true
	_strip.modulate.a = 0.0
	var t := create_tween()
	t.tween_property(_strip, "modulate:a", 1.0, 0.18)
	_focus_socket(cat)
	_refresh_pins()
	_refresh_stats()
	_menu.call("play_confirm")


func close_strip() -> void:
	if _open_cat == "":
		return
	_open_cat = ""
	_preview = null
	_strip.visible = false
	_menu.call("cancel_camera_tween")
	_fly_to(_frame_full(), ZOOM_FULL)
	_refresh_pins()
	_refresh_stats()


func _add_card(cat: String, att: AttachmentData) -> void:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size = Vector2(0, 96)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.set_meta("att", att)
	b.add_theme_stylebox_override("normal", _card_box(false))
	b.add_theme_stylebox_override("hover", _card_box(true))
	b.add_theme_stylebox_override("focus", _card_box(true))
	b.add_theme_stylebox_override("pressed", _card_box(true))
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	v.offset_left = 10.0
	v.offset_right = -10.0
	v.offset_top = 8.0
	v.add_theme_constant_override("separation", 3)
	b.add_child(v)
	var nm := Label.new()
	nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	nm.text = att.display_name if att else "STANDARD ISSUE"
	nm.add_theme_font_override("font", _font_ui)
	nm.add_theme_font_size_override("font_size", 13)
	nm.add_theme_color_override("font_color", Color.WHITE)
	nm.clip_text = true
	v.add_child(nm)
	var sum: Dictionary = att.summary() if att else {"gains": "", "losses": ""}
	var gain := Label.new()
	gain.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gain.text = str(sum["gains"]) if str(sum["gains"]) != "" else "NO MODIFIERS"
	gain.add_theme_font_override("font", _font_mono)
	gain.add_theme_font_size_override("font_size", 11)
	gain.add_theme_color_override("font_color", GREEN if att and str(sum["gains"]) != "" else DIM)
	v.add_child(gain)
	var loss := Label.new()
	loss.mouse_filter = Control.MOUSE_FILTER_IGNORE
	loss.text = str(sum["losses"])
	loss.add_theme_font_override("font", _font_mono)
	loss.add_theme_font_size_override("font_size", 11)
	loss.add_theme_color_override("font_color", RED)
	v.add_child(loss)
	b.pressed.connect(func() -> void: equip(cat, att))
	b.mouse_entered.connect(func() -> void: _set_preview(cat, att))
	b.mouse_exited.connect(func() -> void: _clear_preview())
	b.focus_entered.connect(func() -> void: _set_preview(cat, att))
	b.focus_exited.connect(func() -> void: _clear_preview())
	_strip_row.add_child(b)
	_cards.append(b)
	_style_card(b, cat)


func _style_card(b: Button, cat: String) -> void:
	var att: AttachmentData = b.get_meta("att") if b.has_meta("att") else null
	var selected: bool = (att == null and not equipped.has(cat)) or (att != null and equipped.get(cat) == att)
	b.add_theme_stylebox_override("normal", _card_box(selected))


func _card_box(hot: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(AMBER, 0.16) if hot else Color(1, 1, 1, 0.035)
	sb.border_color = AMBER if hot else Color(CYAN, 0.25)
	sb.set_border_width_all(1)
	sb.border_width_left = 4 if hot else 1
	sb.content_margin_left = 8
	sb.content_margin_right = 8
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	return sb


func _set_preview(cat: String, att: AttachmentData) -> void:
	_preview = att
	_preview_cat = cat
	_refresh_stats()
	_menu.call("play_hover")


func _clear_preview() -> void:
	_preview = null
	_preview_cat = ""
	_refresh_stats()


# ------------------------------------------------------------------ equip

func equip(cat: String, att: AttachmentData) -> void:
	var lo: Dictionary = GameState.get_active_loadout()
	var atts: Array = lo.get(_atts_key(), []).duplicate()
	var had := false
	for i in range(atts.size() - 1, -1, -1):
		var adata := _att_by_id(String(atts[i]))
		if adata != null and adata.category == cat:
			atts.remove_at(i)
			had = true
	if att != null:
		if not had and atts.size() >= 3:
			atts.remove_at(0)
		atts.append(att.id)
	lo[_atts_key()] = atts
	GameState.update_loadout(GameState.active_loadout_index, lo)
	_load_equipped()
	_rebuild_bench()
	var s := _rifle.scale
	_rifle.scale = s * 1.05
	var t := create_tween()
	t.tween_property(_rifle, "scale", s, 0.26).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_kick = Vector3(randf_range(-1.0, 1.0), 0.0, randf_range(-1.0, 1.0)).normalized() * 0.018
	var sock := _socket_for(cat)
	if sock != null:
		_flash(sock)
	if not _snap_muted():
		_snap.pitch_scale = randf_range(0.94, 1.08)
		_snap.play()
	for b in _cards:
		_style_card(b, cat)
	_refresh_pins()
	_refresh_stats()
	_menu.call("play_confirm")


func _flash(socket: Node3D) -> void:
	var light := OmniLight3D.new()
	light.light_color = AMBER
	light.light_energy = 4.0
	light.omni_range = 0.55
	socket.add_child(light)
	var t := light.create_tween()
	t.tween_property(light, "light_energy", 0.0, 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.tween_callback(light.queue_free)


func _snap_muted() -> bool:
	var gs: Node = get_node_or_null("/root/GameState")
	return gs != null and "menu_sound" in gs and not bool(gs.get("menu_sound"))


# ------------------------------------------------------------------ stats

func _compute(pv: AttachmentData, pv_cat: String) -> Dictionary:
	var out := preset.base_stats()
	for cat in equipped:
		if cat == pv_cat:
			continue
		var d: Dictionary = (equipped[cat] as AttachmentData).deltas()
		for k in out:
			out[k] += float(d[k])
	if pv != null:
		var d2 := pv.deltas()
		for k in out:
			out[k] += float(d2[k])
	for k in out:
		out[k] = clampf(float(out[k]), 0.0, 100.0)
	return out


func _refresh_stats() -> void:
	var cur := _compute(null, "")
	var previewing := _open_cat != "" and (_preview != null or _preview_cat != "")
	var pv := _compute(_preview, _preview_cat) if previewing else cur
	_stats.refresh(cur, pv, previewing)


# ------------------------------------------------------------------ UI build

func _build_ui() -> void:
	_ui = Control.new()
	_ui.name = "GunsmithUI"
	_ui.set_anchors_preset(Control.PRESET_FULL_RECT)
	_ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.visible = false
	_hud.add_child(_ui)

	# Header: weapon identity + controls hint + bridge to the classic kit page.
	var header := VBoxContainer.new()
	header.position = Vector2(72, 36)
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_theme_constant_override("separation", 4)
	_ui.add_child(header)
	_title = Label.new()
	_title.text = preset.weapon_name
	_title.add_theme_font_override("font", _font_ui)
	_title.add_theme_font_size_override("font_size", 30)
	_title.add_theme_color_override("font_color", AMBER)
	header.add_child(_title)
	_class = Label.new()
	_class.text = preset.weapon_class
	_tag(_class, CYAN, 14)
	header.add_child(_class)
	var chips := HBoxContainer.new()
	chips.add_theme_constant_override("separation", 6)
	header.add_child(chips)
	for s in ["primary", "secondary"]:
		var cb := Button.new()
		cb.text = "PRIMARY" if s == "primary" else "SECONDARY"
		cb.focus_mode = Control.FOCUS_ALL
		cb.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		cb.custom_minimum_size = Vector2(110, 28)
		cb.add_theme_font_override("font", _font_mono)
		cb.add_theme_font_size_override("font_size", 12)
		cb.pressed.connect(_swap_slot.bind(s))
		chips.add_child(cb)
		_slot_chips[s] = cb
	var hint := Label.new()
	hint.text = "[DRAG] ROTATE   [WHEEL] ZOOM   [RMB] RESET VIEW   [ESC] BACK"
	_tag(hint, DIM, 12)
	header.add_child(hint)
	_kit = Button.new()
	_kit.text = "KIT SETUP  >"
	_kit.focus_mode = Control.FOCUS_ALL
	_kit.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_kit.custom_minimum_size = Vector2(150, 32)
	_kit.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_kit.add_theme_font_override("font", _font_mono)
	_kit.add_theme_font_size_override("font_size", 13)
	_kit.add_theme_stylebox_override("normal", _card_box(false))
	_kit.add_theme_stylebox_override("hover", _card_box(true))
	_kit.add_theme_stylebox_override("focus", _card_box(true))
	_kit.add_theme_stylebox_override("pressed", _card_box(true))
	_kit.add_theme_color_override("font_color", CYAN)
	_kit.add_theme_color_override("font_hover_color", Color.WHITE)
	_kit.add_theme_color_override("font_focus_color", Color.WHITE)
	_kit.pressed.connect(func() -> void: _menu.call("show_loadout_overview"))
	header.add_child(_kit)

	# Bottom-left telemetry panel.
	_stats = StatPanel.new()
	_stats.setup(_font_ui, _font_mono)
	_stats.anchor_top = 1.0
	_stats.anchor_bottom = 1.0
	_stats.offset_left = 72.0
	_stats.offset_right = 372.0
	_stats.offset_top = -392.0
	_stats.offset_bottom = -126.0
	_ui.add_child(_stats)

	# Bottom attachment selector strip.
	_strip = PanelContainer.new()
	_strip.anchor_top = 1.0
	_strip.anchor_bottom = 1.0
	_strip.anchor_right = 1.0
	_strip.offset_left = 400.0
	_strip.offset_right = -48.0
	_strip.offset_top = -286.0
	_strip.offset_bottom = -126.0
	_strip.add_theme_stylebox_override("panel", _glass(CYAN))
	_strip.visible = false
	_ui.add_child(_strip)
	var sv := VBoxContainer.new()
	sv.add_theme_constant_override("separation", 8)
	_strip.add_child(sv)
	var head := HBoxContainer.new()
	sv.add_child(head)
	_strip_title = Label.new()
	_strip_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tag(_strip_title, CYAN, 14)
	head.add_child(_strip_title)
	var close := Button.new()
	close.text = "CLOSE  [X]"
	close.focus_mode = Control.FOCUS_ALL
	close.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	close.add_theme_font_override("font", _font_mono)
	close.add_theme_font_size_override("font_size", 12)
	close.add_theme_stylebox_override("normal", _card_box(false))
	close.add_theme_stylebox_override("hover", _card_box(true))
	close.add_theme_stylebox_override("focus", _card_box(true))
	close.add_theme_color_override("font_color", DIM)
	close.add_theme_color_override("font_hover_color", Color.WHITE)
	close.add_theme_color_override("font_focus_color", Color.WHITE)
	close.pressed.connect(close_strip)
	head.add_child(close)
	_strip_row = HBoxContainer.new()
	_strip_row.add_theme_constant_override("separation", 8)
	_strip_row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sv.add_child(_strip_row)

	# Hardpoint pins.
	for cat in AttachmentData.CATEGORIES:
		var pin := RailPin.new()
		pin.setup(cat, _font_ui, _font_mono)
		pin.pressed.connect(open_category.bind(cat))
		pin.mouse_entered.connect(func() -> void: _menu.call("play_hover"))
		_ui.add_child(pin)
		_pins[cat] = pin


func _glass(edge: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = GLASS
	sb.border_color = Color(edge, 0.55)
	sb.border_width_left = 3
	sb.border_width_top = 1
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	return sb


func _tag(l: Label, col: Color, size: int) -> void:
	l.add_theme_font_override("font", _font_mono)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE


# ------------------------------------------------------------------ widgets

class RailPin extends Button:
	const PIN_CYAN := Color("#00E5FF")
	const PIN_AMBER := Color("#FF8A00")
	const PIN_DIM := Color(0.78, 0.84, 0.9, 0.82)
	var category := ""
	var flip := false
	var highlighted := false
	var _hover := false
	var _mono: Font
	var _chip: PanelContainer
	var _cat_lbl: Label
	var _name_lbl: Label

	func setup(cat: String, ui_font: Font, mono_font: Font) -> void:
		category = cat
		_mono = mono_font
		flat = true
		text = ""
		focus_mode = Control.FOCUS_ALL
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		custom_minimum_size = Vector2(196, 60)
		size = Vector2(196, 60)
		for s in ["normal", "hover", "pressed", "focus", "disabled", "hover_pressed"]:
			add_theme_stylebox_override(s, StyleBoxEmpty.new())
		_chip = PanelContainer.new()
		_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_chip.custom_minimum_size = Vector2(156, 36)
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.04, 0.06, 0.09, 0.78)
		sb.border_color = Color(PIN_CYAN, 0.4)
		sb.set_border_width_all(1)
		sb.content_margin_left = 8
		sb.content_margin_right = 8
		sb.content_margin_top = 3
		sb.content_margin_bottom = 3
		_chip.add_theme_stylebox_override("panel", sb)
		add_child(_chip)
		var v := VBoxContainer.new()
		v.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v.add_theme_constant_override("separation", 0)
		_chip.add_child(v)
		_cat_lbl = Label.new()
		_cat_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_cat_lbl.text = cat
		_cat_lbl.add_theme_font_override("font", mono_font)
		_cat_lbl.add_theme_font_size_override("font_size", 10)
		_cat_lbl.add_theme_color_override("font_color", Color(PIN_CYAN, 0.75))
		v.add_child(_cat_lbl)
		_name_lbl = Label.new()
		_name_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_name_lbl.add_theme_font_override("font", ui_font)
		_name_lbl.add_theme_font_size_override("font_size", 13)
		_name_lbl.add_theme_color_override("font_color", Color.WHITE)
		v.add_child(_name_lbl)
		mouse_entered.connect(func() -> void: _hover = true; queue_redraw())
		mouse_exited.connect(func() -> void: _hover = false; queue_redraw())
		focus_entered.connect(func() -> void: queue_redraw())
		focus_exited.connect(func() -> void: queue_redraw())
		_layout()

	func set_texts(cat: String, att_name: String) -> void:
		_cat_lbl.text = cat
		_name_lbl.text = att_name if att_name != "" else "STANDARD ISSUE"
		_name_lbl.add_theme_color_override("font_color", Color.WHITE if att_name != "" else PIN_DIM)
		var w := maxf(196.0, _chip.get_combined_minimum_size().x + 54.0)
		custom_minimum_size = Vector2(w, 60)
		size = Vector2(w, 60)

	func dot_pos() -> Vector2:
		return Vector2(size.x - 14.0 if flip else 14.0, 46.0)

	func _layout() -> void:
		_chip.position = Vector2(0, 0) if flip else Vector2(40, 0)

	func _draw() -> void:
		var expanded := _hover or has_focus() or highlighted
		var w := 28.0
		if expanded:
			w = maxf(196.0, _chip.get_combined_minimum_size().x + 54.0)
		if size.x != w:
			size = Vector2(w, 60.0)
			custom_minimum_size = Vector2(w, 60.0)
		_chip.visible = expanded
		_layout()
		var d := dot_pos()
		var c := PIN_AMBER if highlighted else PIN_CYAN
		var a := 1.0 if expanded else 0.72
		if expanded:
			var elbow := Vector2(d.x + (-22.0 if flip else 22.0), 18.0)
			var edge := Vector2(_chip.get_combined_minimum_size().x if flip else 40.0, 18.0)
			draw_line(d, elbow, Color(c, 0.55 * a), 1.5)
			draw_line(elbow, edge, Color(c, 0.55 * a), 1.5)
		else:
			draw_string(_mono, Vector2(d.x + 18.0, d.y - 10.0), category, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(c, 0.85 * a))
		draw_arc(d, 8.0, 0.0, TAU, 24, Color(c, a), 1.5, true)
		draw_circle(d, 2.4, Color(c, a))
		for v in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]:
			draw_line(d + v * 10.0, d + v * 14.0, Color(c, 0.8 * a), 1.5)


class StatPanel extends PanelContainer:
	const P_CYAN := Color("#00E5FF")
	const P_AMBER := Color("#FF8A00")
	const P_DIM := Color(0.78, 0.84, 0.9, 0.82)
	var _bars: Dictionary = {}
	var _previewing := false

	func setup(ui_font: Font, mono_font: Font) -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.04, 0.06, 0.09, 0.74)
		sb.border_color = Color(P_CYAN, 0.5)
		sb.border_width_left = 3
		sb.border_width_top = 1
		sb.content_margin_left = 14
		sb.content_margin_right = 14
		sb.content_margin_top = 10
		sb.content_margin_bottom = 10
		add_theme_stylebox_override("panel", sb)
		var v := VBoxContainer.new()
		v.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v.add_theme_constant_override("separation", 4)
		add_child(v)
		var head := Label.new()
		head.text = "WEAPON TELEMETRY  //  LIVE"
		head.add_theme_font_override("font", mono_font)
		head.add_theme_font_size_override("font_size", 13)
		head.add_theme_color_override("font_color", P_AMBER)
		v.add_child(head)
		for k in GunsmithController.STAT_KEYS:
			var bar := StatBar.new()
			bar.setup(str(GunsmithController.STAT_LABELS[k]), mono_font)
			v.add_child(bar)
			_bars[k] = bar

	func refresh(cur: Dictionary, pv: Dictionary, previewing: bool) -> void:
		_previewing = previewing
		for k in _bars:
			(_bars[k] as StatBar).set_data(float(cur[k]), float(pv[k]), previewing)

	func tick(t: float) -> void:
		if not _previewing:
			return
		for k in _bars:
			var bar: StatBar = _bars[k]
			bar.pulse = t
			bar.queue_redraw()


class StatBar extends Control:
	const B_CYAN := Color("#00E5FF")
	const B_GREEN := Color("#2EFF7B")
	const B_RED := Color("#FF3B30")
	const B_DIM := Color(0.78, 0.84, 0.9, 0.82)
	var value := 0.0
	var preview := 0.0
	var previewing := false
	var pulse := 0.0
	var _val_lbl: Label

	func setup(stat_name: String, mono_font: Font) -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		custom_minimum_size = Vector2(272, 30)
		var nm := Label.new()
		nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
		nm.text = stat_name
		nm.position = Vector2(0, 6)
		nm.add_theme_font_override("font", mono_font)
		nm.add_theme_font_size_override("font_size", 12)
		nm.add_theme_color_override("font_color", B_DIM)
		add_child(nm)
		_val_lbl = Label.new()
		_val_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_val_lbl.position = Vector2(226, 6)
		_val_lbl.custom_minimum_size = Vector2(46, 0)
		_val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_val_lbl.add_theme_font_override("font", mono_font)
		_val_lbl.add_theme_font_size_override("font_size", 12)
		add_child(_val_lbl)

	func set_data(v: float, pv: float, has_preview: bool) -> void:
		value = v
		preview = pv
		previewing = has_preview
		var diff := int(round(pv - v))
		if has_preview and diff != 0:
			_val_lbl.text = "%d%s%d" % [int(round(v)), "+" if diff > 0 else "", diff]
			_val_lbl.add_theme_color_override("font_color", B_GREEN if diff > 0 else B_RED)
		else:
			_val_lbl.text = "%d" % int(round(v))
			_val_lbl.add_theme_color_override("font_color", Color.WHITE)
		queue_redraw()

	func _draw() -> void:
		var bar_x := 92.0
		var bar_w := size.x - 92.0 - 52.0
		var segs := 20
		var gap := 2.0
		var sw := (bar_w - gap * float(segs - 1)) / float(segs)
		var filled := int(round(value / 100.0 * float(segs)))
		var pfilled := int(round(preview / 100.0 * float(segs)))
		for i in segs:
			var r := Rect2(Vector2(bar_x + float(i) * (sw + gap), 9.0), Vector2(sw, 12.0))
			var col := Color(B_CYAN, 0.10)
			if i < filled:
				col = Color(B_CYAN, 0.85)
			if previewing:
				if pfilled > filled and i >= filled and i < pfilled:
					draw_rect(r.grow(1.0), Color(B_GREEN, 0.25))
					col = B_GREEN
				elif pfilled < filled and i >= pfilled and i < filled:
					col = Color(B_RED, 0.5 + 0.35 * sin(pulse * 7.0))
			draw_rect(r, col)
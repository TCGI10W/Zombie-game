class_name LoadoutMenu
extends Control
## Two-tier ARMORY // LOADOUTS screen.
## State A: compact right-hand overview (sets, slot cards, camo swatches, equipment).
## State B: bottom horizontal weapon drawer with live 3D hover preview + telemetry.

const CYAN := Color("#00E5FF")
const AMBER := Color("#FF8A00")
const GLASS := Color(0.04, 0.06, 0.09, 0.86)
const TEXT := Color(0.92, 0.95, 1.0, 0.96)
const DIM := Color(0.66, 0.73, 0.8, 0.85)
const GREEN := Color("#2EFF7B")
const RED := Color("#FF3B30")

const OVERVIEW_W := 440.0
const DRAWER_H := 250.0
const CARD_W := 220.0
const CARD_H := 135.0
const SWATCH := 36.0
const MAX_MODS := 3

const PRIMARY_TABS := [
	["ALL", ""], ["ASSAULT", "rifle"], ["SMG", "smg"], ["SHOTGUN", "shotgun"],
	["LMG", "lmg"], ["MARKSMAN", "br"], ["SNIPER", "sniper"],
]
const SECONDARY_TABS := [
	["ALL", ""], ["PISTOLS", "pistol"], ["LAUNCHERS", "launcher"], ["MELEE", "melee"],
]
const EQUIP_TABS := [["ALL", ""]]

const CALIBER := {
	"pistol": ".45 ACP", "revolver": ".44 MAG", "glock18_auto": "9x19", "deagle_50": ".50 AE",
	"usp_tactical": ".45 ACP", "smg": "9x19", "mp5_sd": "9x19", "vector_45": ".45 ACP",
	"p90_pdw": "5.7x28", "ump45": ".45 ACP", "mp7_pdw": "4.6x30", "rifle": "5.56 NATO",
	"m4_carbine": "5.56 NATO", "ak47": "7.62x39", "scar_h": "7.62 NATO", "famas_burst": "5.56 NATO",
	"aug_a3": "5.56 NATO", "honey_badger": ".300 BLK", "mk14_ebr": "7.62 NATO", "fal_osw": ".308 WIN",
	"g3_auto": "7.62 NATO", "vss_vintorez": "9x39", "shotgun": "12 GA", "benelli_m4": "12 GA",
	"aa12_auto": "12 GA", "double_barrel": ".725", "spas12": "12 GA", "lmg": "5.56 NATO",
	"m249_saw": "5.56 NATO", "pkm_heavy": "7.62x54", "minigun_vulcan": "7.62 NATO",
	"sniper": ".50 BMG", "awm_magnum": ".338 LAPUA", "barrett_amr": ".50 BMG",
	"kar98k_marksman": "7.92x57", "rpg7": "40MM ROCKET", "m79_thumper": "40MM HE",
	"m32_rotary": "40MM MGL", "crossbow_fury": "BOLT", "volt": "CELL",
}

const STAT_KEYS := ["damage", "fire_rate", "accuracy", "range", "mobility"]
const STAT_LABELS := {
	"damage": "DAMAGE", "fire_rate": "FIRE RATE", "accuracy": "ACCURACY",
	"range": "RANGE", "mobility": "MOBILITY",
}

var menu: Control
var font_ui: Font
var font_mono: Font
var active := false
var inspecting := false

var _pedestal: Node3D
var _rig: Node3D
var _camera: Camera3D
var _hud: Control
var _container: SubViewportContainer
var _subvp: SubViewport

var _state := "overview"
var _slot := "primary"
var _filter := ""
var _overview: PanelContainer
var _ov_body: VBoxContainer
var _drawer: Control
var _drawer_panel: PanelContainer
var _drawer_title: Label
var _tabs: HBoxContainer
var _scroll: ScrollContainer
var _gs_btn: Button
var _card_row: HBoxContainer
var _cards: Array[Button] = []
var _card_idx := 0
var _tele: PanelContainer
var _tele_name: Label
var _tele_desc: Label
var _tele_bars := {}
var _bench: Node3D
var _bench_sig := ""
var _clack: AudioStreamPlayer

var _yaw := 0.0
var _pitch := 0.0
var _yaw_v := 0.0
var _pitch_v := 0.0
var _dragging := false
var _rig_tween: Tween
var _ui_tween: Tween
var _drawer_tween: Tween
var _drop_tween: Tween
var _inspect_tween: Tween


func setup(owner_menu: Control, pedestal: Node3D, rig: Node3D, camera: Camera3D,
		hud: Control, container: SubViewportContainer, subvp: SubViewport,
		ui: Font, mono: Font) -> void:
	menu = owner_menu
	_pedestal = pedestal
	_rig = rig
	_camera = camera
	_hud = hud
	_container = container
	_subvp = subvp
	font_ui = ui
	font_mono = mono
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_overview()
	_build_drawer()
	_build_telemetry()
	_bench = Node3D.new()
	_bench.name = "LoadoutBench"
	_pedestal.add_child(_bench)
	_clack = AudioStreamPlayer.new()
	_clack.volume_db = -8.0
	if ResourceLoader.exists("res://assets/audio/bolt_cycle.wav"):
		_clack.stream = load("res://assets/audio/bolt_cycle.wav")
	add_child(_clack)
	visible = false


# ------------------------------------------------------------------ lifecycle

func enter() -> void:
	if active:
		return
	active = true
	visible = true
	inspecting = false
	_state = "overview"
	menu.call("set_loadout_chrome", false)
	menu.call("set_command_table_visible", false)
	menu.call("cancel_camera_tween")
	menu._rifle.visible = false
	_pedestal.rotation = Vector3.ZERO
	_camera.position = Vector3.ZERO
	_camera.rotation = Vector3.ZERO
	_fly_to(_frame_loadout())
	_refresh_overview()
	_set_bench(_slot_weapon("primary"), _slot_atts("primary"), _slot_camo("primary"), true)
	_overview.modulate.a = 0.0
	_overview.position.x += 30.0
	_ui_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	_ui_tween.tween_property(_overview, "modulate:a", 1.0, 0.3)
	_ui_tween.tween_property(_overview, "position:x", _overview.position.x - 30.0, 0.35)
	_set_drawer_open(false, true)
	_tele.visible = false


func exit() -> void:
	if not active:
		return
	active = false
	inspecting = false
	visible = false
	_dragging = false
	menu.call("set_loadout_chrome", true)
	menu.call("set_command_table_visible", true)
	menu._rifle.visible = true
	_pedestal.rotation = Vector3.ZERO
	_clear_bench()


func _clear_bench() -> void:
	for c in _bench.get_children():
		_bench.remove_child(c)
		c.queue_free()
	_bench_sig = ""


# ------------------------------------------------------------------ data helpers

func _lo() -> Dictionary:
	return GameState.get_active_loadout()


func _slot_weapon(slot: String) -> String:
	return String(_lo().get(slot, "rifle" if slot == "primary" else "pistol"))


func _slot_atts(slot: String) -> Array:
	return _lo().get("attachments" if slot == "primary" else "sec_attachments", []) as Array


func _slot_camo(slot: String) -> String:
	return String(_lo().get("pri_camo" if slot == "primary" else "sec_camo", "factory"))


func _weapon_ids(slot: String) -> Array[String]:
	var out: Array[String] = []
	for w in GameState.WEAPONS:
		var ok: bool = GameState.is_valid_primary(w) if slot == "primary" else GameState.is_valid_secondary(w)
		if ok:
			out.append(String(w))
	return out


func _filtered_ids() -> Array[String]:
	if _slot == "lethal" or _slot == "tactical" or _slot == "perk":
		var src: Dictionary = GameState.LETHALS if _slot == "lethal" else (GameState.TACTICALS if _slot == "tactical" else GameState.FIELD_PERKS)
		var out: Array[String] = []
		for k in src:
			out.append(String(k))
		return out
	var ids := _weapon_ids(_slot)
	if _filter == "":
		return ids
	var out: Array[String] = []
	for w in ids:
		if String(GameState.WEAPONS[w].get("class", "")) == _filter:
			out.append(w)
	return out


func _stat_scores(w: String) -> Dictionary:
	var wd: Dictionary = GameState.WEAPONS.get(w, {})
	if wd.is_empty():
		return {"damage": 0.0, "fire_rate": 0.0, "accuracy": 0.0, "range": 0.0, "mobility": 0.0}
	var dmg := float(wd.get("damage", 0.0)) * sqrt(float(wd.get("pellets", 1)))
	var rpm := 60.0 / maxf(0.01, float(wd.get("fire_rate", 1.0)))
	var spread := float(wd.get("spread_deg", 2.0))
	var ads := float(wd.get("ads_spread_deg", 0.5))
	var rng := float(wd.get("range", 50.0))
	var mob := float(wd.get("move_mult", 1.0))
	var ads_t := float(wd.get("ads_time", 0.2))
	return {
		"damage": clampf(dmg / 0.7, 0.0, 100.0),
		"fire_rate": clampf(rpm / 10.0, 0.0, 100.0),
		"accuracy": clampf(100.0 - (spread * 12.0 + ads * 20.0), 0.0, 100.0),
		"range": clampf(rng / 1.6, 0.0, 100.0),
		"mobility": clampf(mob * 60.0 + (0.3 - ads_t) * 80.0, 0.0, 100.0),
	}


# ------------------------------------------------------------------ 3D bench

func _frame_loadout() -> Transform3D:
	var focus := _pedestal.global_position + Vector3(0, 0.12, 0)
	var pos := focus + Vector3(0.42, 0.30, 1.55)
	return Transform3D(Basis.IDENTITY, pos).looking_at(focus, Vector3.UP)


func _fly_to(target: Transform3D) -> void:
	if _rig_tween and _rig_tween.is_valid():
		_rig_tween.kill()
	_rig_tween = create_tween().set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	_rig_tween.tween_property(_rig, "global_transform", target, 0.6)


func _set_bench(w_id: String, atts: Array, camo: String, drop: bool) -> void:
	var sig := "%s|%s|%s" % [w_id, camo, ",".join(atts)]
	if sig == _bench_sig and _bench.get_child_count() > 0:
		return
	_bench_sig = sig
	_clear_bench_keep_sig(sig)
	var gun := WeaponRigBuilder.build_gunsmith_weapon(w_id, atts, camo)
	if gun == null:
		return
	var span: float = maxf(0.28, float(gun.get_meta("span", 0.72)))
	var target_span: float = 0.70 if span >= 0.45 else 0.48
	gun.scale = Vector3.ONE * clampf(target_span / span, 0.55, 1.95)
	gun.rotation = Vector3(0, deg_to_rad(90), 0)
	_bench.add_child(gun)
	if drop:
		gun.position.y = 0.3
		if _drop_tween and _drop_tween.is_valid():
			_drop_tween.kill()
		_drop_tween = create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_drop_tween.tween_property(gun, "position:y", 0.0, 0.32)
		_play_clack()


func _clear_bench_keep_sig(sig: String) -> void:
	for c in _bench.get_children():
		_bench.remove_child(c)
		c.queue_free()
	_bench_sig = sig


func _play_clack() -> void:
	if _clack.stream:
		_clack.play()


func _preview_weapon(w_id: String) -> void:
	var atts: Array = _slot_atts(_slot) if w_id == _slot_weapon(_slot) else []
	_set_bench(w_id, atts, _slot_camo(_slot), true)
	_update_telemetry(w_id)


func _preview_camo(slot: String, camo: String) -> void:
	_set_bench(_slot_weapon(slot), _slot_atts(slot), camo, false)


# ------------------------------------------------------------------ overview (State A)

func _build_overview() -> void:
	_overview = PanelContainer.new()
	_overview.name = "LoadoutOverview"
	_overview.anchor_left = 1.0
	_overview.anchor_right = 1.0
	_overview.anchor_top = 0.0
	_overview.anchor_bottom = 1.0
	_overview.offset_left = -OVERVIEW_W - 48.0
	_overview.offset_right = -48.0
	_overview.offset_top = 40.0
	_overview.offset_bottom = -24.0
	_overview.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_overview.add_theme_stylebox_override("panel", _glass(CYAN, 1))
	_overview.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_overview)
	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_left", 16)
	m.add_theme_constant_override("margin_right", 16)
	m.add_theme_constant_override("margin_top", 14)
	m.add_theme_constant_override("margin_bottom", 24)
	_overview.add_child(m)
	_ov_body = VBoxContainer.new()
	_ov_body.add_theme_constant_override("separation", 10)
	m.add_child(_ov_body)


func _refresh_overview() -> void:
	for c in _ov_body.get_children():
		_ov_body.remove_child(c)
		c.queue_free()
	var lo := _lo()
	var head := _label("ARMORY // LOADOUTS", 20, AMBER, false)
	_ov_body.add_child(head)
	_ov_body.add_child(_label(String(lo.get("name", "")), 13, DIM))

	_ov_body.add_child(_label("CUSTOM SETS", 12, CYAN))
	var sr := HBoxContainer.new()
	sr.add_theme_constant_override("separation", 6)
	for i in WeaponCatalog.DEFAULT_LOADOUTS.size():
		sr.add_child(_chip("S%d" % (i + 1), i == GameState.active_loadout_index, _pick_set.bind(i), CYAN))
	_ov_body.add_child(sr)
	var tg := _chip("USE CUSTOM SET IN PVE: %s" % ("ON" if GameState.pve_use_custom_loadout else "OFF"),
		GameState.pve_use_custom_loadout, _toggle_pve, GREEN)
	_ov_body.add_child(tg)

	_ov_body.add_child(_slot_card("primary"))
	_ov_body.add_child(_slot_card("secondary"))

	_ov_body.add_child(_label("EQUIPMENT", 12, CYAN))
	var er := VBoxContainer.new()
	er.add_theme_constant_override("separation", 4)
	er.add_child(_equip_chip("lethal", "LETHAL", GameState.LETHALS))
	er.add_child(_equip_chip("tactical", "TACTICAL", GameState.TACTICALS))
	er.add_child(_equip_chip("perk", "PERK", GameState.FIELD_PERKS))
	_ov_body.add_child(er)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_ov_body.add_child(spacer)
	var fr := HBoxContainer.new()
	fr.add_theme_constant_override("separation", 8)
	var ih := _label("[R] INSPECT", 12, DIM)
	ih.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fr.add_child(ih)
	var bench_btn := _chip("3D GUNSMITH // BENCH", false, func() -> void: menu.call("open_gunsmith"), CYAN)
	bench_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fr.add_child(bench_btn)
	_ov_body.add_child(fr)


func _slot_card(slot: String) -> Control:
	var card := SlotCard.new()
	card.setup(self, slot, font_ui, font_mono)
	card.custom_minimum_size = Vector2(0, 168)
	card.pressed.connect(_open_drawer.bind(slot))
	return card


func _equip_chip(key: String, caption: String, catalog: Dictionary) -> Button:
	var cur := String(_lo().get(key, ""))
	var info: Dictionary = catalog.get(cur, {})
	var b := _chip("%s: %s" % [caption, String(info.get("name", cur)).to_upper()], false, _open_drawer.bind(key), CYAN)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 11)
	return b


func _pick_set(i: int) -> void:
	GameState.set_active_loadout(i)
	menu.call("play_confirm")
	_refresh_overview()
	_set_bench(_slot_weapon("primary"), _slot_atts("primary"), _slot_camo("primary"), true)


func _toggle_pve() -> void:
	GameState.pve_use_custom_loadout = not GameState.pve_use_custom_loadout
	GameState.write_save()
	menu.call("play_confirm")
	_refresh_overview()


func _set_camo(slot: String, camo: String) -> void:
	var lo := _lo().duplicate(true)
	lo["pri_camo" if slot == "primary" else "sec_camo"] = camo
	GameState.update_loadout(GameState.active_loadout_index, lo)
	menu.call("play_confirm")
	_refresh_overview()
	_set_bench(_slot_weapon(slot), _slot_atts(slot), camo, false)


# ------------------------------------------------------------------ drawer (State B)

func _build_drawer() -> void:
	_drawer = Control.new()
	_drawer.name = "WeaponDrawer"
	_drawer.anchor_left = 0.0
	_drawer.anchor_right = 1.0
	_drawer.anchor_top = 1.0
	_drawer.anchor_bottom = 1.0
	_drawer.offset_left = 0.0
	_drawer.offset_right = 0.0
	_drawer.offset_top = 0.0
	_drawer.offset_bottom = DRAWER_H
	_drawer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_drawer)
	_drawer_panel = PanelContainer.new()
	_drawer_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_drawer_panel.add_theme_stylebox_override("panel", _glass(CYAN, 1))
	_drawer_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_drawer.add_child(_drawer_panel)
	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_left", 24)
	m.add_theme_constant_override("margin_right", 24)
	m.add_theme_constant_override("margin_top", 12)
	m.add_theme_constant_override("margin_bottom", 12)
	_drawer_panel.add_child(m)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	m.add_child(v)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 10)
	_drawer_title = _label("PRIMARY WEAPON // SELECT", 16, AMBER, false)
	_drawer_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(_drawer_title)
	_tabs = HBoxContainer.new()
	_tabs.add_theme_constant_override("separation", 4)
	top.add_child(_tabs)
	_gs_btn = _chip("3D GUNSMITH [G]", false, _open_gunsmith_from_drawer, AMBER)
	top.add_child(_gs_btn)
	var back := _chip("[ESC] BACK", false, _close_drawer, CYAN)
	top.add_child(back)
	v.add_child(top)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.gui_input.connect(_on_scroll_input)
	var hb := _scroll.get_h_scroll_bar()
	var track := StyleBoxFlat.new()
	track.bg_color = Color(0.02, 0.04, 0.06, 0.65)
	track.set_content_margin_all(2)
	var grab := StyleBoxFlat.new()
	grab.bg_color = Color(CYAN, 0.45)
	grab.set_content_margin_all(2)
	var grab_hot := StyleBoxFlat.new()
	grab_hot.bg_color = Color(CYAN, 0.85)
	grab_hot.set_content_margin_all(2)
	hb.add_theme_stylebox_override("scroll", track)
	hb.add_theme_stylebox_override("grabber", grab)
	hb.add_theme_stylebox_override("grabber_highlight", grab_hot)
	hb.add_theme_stylebox_override("grabber_pressed", grab_hot)
	v.add_child(_scroll)
	_card_row = HBoxContainer.new()
	_card_row.add_theme_constant_override("separation", 10)
	_scroll.add_child(_card_row)


func _set_drawer_open(open: bool, instant: bool = false) -> void:
	var top := -DRAWER_H if open else 0.0
	var bot := 0.0 if open else DRAWER_H
	if instant:
		_drawer.offset_top = top
		_drawer.offset_bottom = bot
		return
	if _drawer_tween and _drawer_tween.is_valid():
		_drawer_tween.kill()
	_drawer_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	_drawer_tween.tween_property(_drawer, "offset_top", top, 0.35)
	_drawer_tween.tween_property(_drawer, "offset_bottom", bot, 0.35)


func _open_drawer(slot: String) -> void:
	_slot = slot
	_filter = ""
	_state = "drawer"
	menu.call("play_confirm")
	_refresh_tabs()
	_refresh_cards()
	_drawer_title.text = _drawer_title_for(slot)
	_set_drawer_open(true)
	_tele.visible = _is_weapon_slot()
	_gs_btn.visible = _is_weapon_slot()
	if _is_weapon_slot():
		_update_telemetry(_slot_weapon(slot))
		_set_bench(_slot_weapon(slot), _slot_atts(slot), _slot_camo(slot), false)
	# slide overview out
	if _ui_tween and _ui_tween.is_valid():
		_ui_tween.kill()
	_ui_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	_ui_tween.tween_property(_overview, "modulate:a", 0.0, 0.25)
	_ui_tween.tween_property(_overview, "offset_left", -OVERVIEW_W - 48.0 + 60.0, 0.3)
	_ui_tween.tween_property(_overview, "offset_right", -48.0 + 60.0, 0.3)
	_overview.mouse_filter = Control.MOUSE_FILTER_IGNORE


func _close_drawer() -> void:
	_state = "overview"
	menu.call("play_hover")
	_set_drawer_open(false)
	_tele.visible = false
	if _ui_tween and _ui_tween.is_valid():
		_ui_tween.kill()
	_ui_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	_ui_tween.tween_property(_overview, "modulate:a", 1.0, 0.25)
	_ui_tween.tween_property(_overview, "offset_left", -OVERVIEW_W - 48.0, 0.3)
	_ui_tween.tween_property(_overview, "offset_right", -48.0, 0.3)
	_overview.mouse_filter = Control.MOUSE_FILTER_STOP
	_refresh_overview()
	_set_bench(_slot_weapon("primary"), _slot_atts("primary"), _slot_camo("primary"), false)


func _is_weapon_slot() -> bool:
	return _slot == "primary" or _slot == "secondary"


func _open_gunsmith_from_drawer() -> void:
	if not _is_weapon_slot() or _cards.is_empty():
		return
	var c := _cards[_card_idx]
	if c.w_id != _slot_weapon(_slot):
		_on_card_press(c)
	menu.call("open_gunsmith", _slot, c.w_id)


func _drawer_title_for(slot: String) -> String:
	match slot:
		"primary": return "PRIMARY WEAPON // SELECT"
		"secondary": return "SECONDARY WEAPON // SELECT"
		"lethal": return "LETHAL EQUIPMENT // SELECT"
		"tactical": return "TACTICAL EQUIPMENT // SELECT"
		"perk": return "FIELD PERK // SELECT"
	return "SELECT"


func _refresh_tabs() -> void:
	for c in _tabs.get_children():
		_tabs.remove_child(c)
		c.queue_free()
	var tabs: Array = PRIMARY_TABS if _slot == "primary" else (SECONDARY_TABS if _slot == "secondary" else EQUIP_TABS)
	for t in tabs:
		var label: String = t[0]
		var cls: String = t[1]
		_tabs.add_child(_chip(label, _filter == cls, _set_filter.bind(cls), CYAN))


func _set_filter(cls: String) -> void:
	_filter = cls
	menu.call("play_hover")
	_refresh_tabs()
	_refresh_cards()


func _refresh_cards() -> void:
	for c in _card_row.get_children():
		_card_row.remove_child(c)
		c.queue_free()
	_cards.clear()
	_card_idx = 0
	var ids := _filtered_ids()
	if ids.is_empty():
		_card_row.add_child(_label("NO ENTRIES IN THIS CATEGORY", 14, DIM))
		return
	for id in ids:
		var card := WeaponCard.new()
		card.setup(self, id, font_ui, font_mono)
		card.custom_minimum_size = Vector2(CARD_W, CARD_H)
		card.mouse_entered.connect(_on_card_hover.bind(card))
		card.pressed.connect(_on_card_press.bind(card))
		_card_row.add_child(card)
		_cards.append(card)
	_scroll.scroll_horizontal = 0


func _on_card_hover(card: Button) -> void:
	_card_idx = _cards.find(card)
	if _is_weapon_slot():
		_preview_weapon(card.w_id)
	else:
		_update_telemetry(card.w_id)


func _on_card_press(card: Button) -> void:
	if _is_weapon_slot():
		var lo := _lo().duplicate(true)
		lo[_slot] = card.w_id
		GameState.update_loadout(GameState.active_loadout_index, lo)
		menu.call("play_confirm")
		_set_bench(card.w_id, _slot_atts(_slot), _slot_camo(_slot), false)
		_update_telemetry(card.w_id)
		_mark_equipped_card()
	else:
		var lo2 := _lo().duplicate(true)
		lo2[_slot] = card.w_id
		GameState.update_loadout(GameState.active_loadout_index, lo2)
		menu.call("play_confirm")
		_mark_equipped_card()


func _mark_equipped_card() -> void:
	var cur := String(_lo().get(_slot, ""))
	for c in _cards:
		c.equipped = c.w_id == cur
		c.queue_redraw()


func _on_scroll_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and (mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			var dir := 1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1.0
			_scroll.scroll_horizontal += int(dir * 120.0)
			get_viewport().set_input_as_handled()


# ------------------------------------------------------------------ telemetry

func _build_telemetry() -> void:
	_tele = PanelContainer.new()
	_tele.name = "WeaponTelemetry"
	_tele.anchor_left = 1.0
	_tele.anchor_right = 1.0
	_tele.offset_left = -380.0
	_tele.offset_right = -48.0
	_tele.offset_top = 40.0
	_tele.offset_bottom = 300.0
	_tele.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_tele.add_theme_stylebox_override("panel", _glass(CYAN, 1))
	_tele.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_tele)
	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_left", 14)
	m.add_theme_constant_override("margin_right", 14)
	m.add_theme_constant_override("margin_top", 10)
	m.add_theme_constant_override("margin_bottom", 10)
	_tele.add_child(m)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	m.add_child(v)
	_tele_name = _label("WEAPON TELEMETRY", 14, AMBER, false)
	v.add_child(_tele_name)
	for k in STAT_KEYS:
		var bar := TeleBar.new()
		bar.setup(k, STAT_LABELS[k], font_mono)
		v.add_child(bar)
		_tele_bars[k] = bar
	_tele_desc = _label("", 11, DIM, true, true)
	_tele_desc.custom_minimum_size = Vector2(0, 30)
	v.add_child(_tele_desc)


func _update_telemetry(preview_id: String) -> void:
	if _is_weapon_slot():
		var base := _stat_scores(_slot_weapon(_slot))
		var pv := _stat_scores(preview_id)
		for k in STAT_KEYS:
			(_tele_bars[k] as TeleBar).set_values(base[k], pv[k])
		var wd: Dictionary = GameState.WEAPONS.get(preview_id, {})
		_tele_name.text = String(wd.get("name", preview_id)).to_upper()
		_tele_desc.text = String(wd.get("desc", ""))
	else:
		var src: Dictionary = GameState.LETHALS if _slot == "lethal" else (GameState.TACTICALS if _slot == "tactical" else GameState.FIELD_PERKS)
		var info: Dictionary = src.get(preview_id, {})
		_tele_name.text = String(info.get("name", preview_id)).to_upper()
		_tele_desc.text = String(info.get("desc", ""))
		for k in STAT_KEYS:
			(_tele_bars[k] as TeleBar).set_values(0, 0)


# ------------------------------------------------------------------ inspect / input

func _process(delta: float) -> void:
	if not active:
		return
	if inspecting:
		_yaw += _yaw_v * delta
		_pitch += _pitch_v * delta
		_yaw_v = lerpf(_yaw_v, 0.0, 1.0 - exp(-5.5 * delta))
		_pitch_v = lerpf(_pitch_v, 0.0, 1.0 - exp(-5.5 * delta))
		_pitch = clampf(_pitch, deg_to_rad(-35), deg_to_rad(35))
		_yaw = clampf(_yaw, deg_to_rad(-180), deg_to_rad(180))
		_pedestal.rotation = Vector3(_pitch, _yaw, 0)


func _unhandled_input(event: InputEvent) -> void:
	if not active:
		return
	if event is InputEventKey and event.pressed:
		var k := event as InputEventKey
		if k.keycode == KEY_R and _state == "overview":
			_start_inspect()
			get_viewport().set_input_as_handled()
			return
		if k.keycode == KEY_ESCAPE:
			# Only swallow Escape when it closes something here; on the plain
			# overview it falls through so the menu / router can go back.
			if inspecting:
				_stop_inspect()
				get_viewport().set_input_as_handled()
			elif _state == "drawer":
				_close_drawer()
				get_viewport().set_input_as_handled()
			return
		if _state == "drawer":
			if k.keycode == KEY_LEFT or k.keycode == KEY_A:
				_step_card(-1)
				get_viewport().set_input_as_handled()
			elif k.keycode == KEY_RIGHT or k.keycode == KEY_D:
				_step_card(1)
				get_viewport().set_input_as_handled()
			elif k.keycode == KEY_G:
				_open_gunsmith_from_drawer()
				get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if inspecting:
				_dragging = mb.pressed
				get_viewport().set_input_as_handled()
			return
	if event is InputEventMouseMotion and _dragging and inspecting:
		var mm := event as InputEventMouseMotion
		_yaw_v = mm.relative.x * 0.0052 / maxf(0.001, get_process_delta_time())
		_pitch_v = -mm.relative.y * 0.0052 / maxf(0.001, get_process_delta_time())
		_yaw += mm.relative.x * 0.0052
		_pitch -= mm.relative.y * 0.0052
		get_viewport().set_input_as_handled()


func _step_card(dir: int) -> void:
	if _cards.is_empty():
		return
	_card_idx = posmod(_card_idx + dir, _cards.size())
	var c := _cards[_card_idx]
	c.grab_focus()
	_scroll.scroll_horizontal = int(maxf(0.0, c.position.x - 200.0))
	_on_card_hover(c)


func _start_inspect() -> void:
	inspecting = true
	_yaw = 0.0
	_pitch = 0.0
	menu.call("play_confirm")
	if _inspect_tween and _inspect_tween.is_valid():
		_inspect_tween.kill()
	_inspect_tween = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_inspect_tween.tween_property(_pedestal, "rotation:x", -0.35, 0.4)
	_inspect_tween.tween_property(_pedestal, "rotation:y", 0.9, 0.6)
	_inspect_tween.tween_property(_pedestal, "rotation:x", 0.0, 0.4)
	_inspect_tween.tween_callback(_play_clack)


func _stop_inspect() -> void:
	inspecting = false
	_dragging = false
	if _inspect_tween and _inspect_tween.is_valid():
		_inspect_tween.kill()
	var t := create_tween().set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	t.tween_property(_pedestal, "rotation", Vector3.ZERO, 0.4)


# ------------------------------------------------------------------ style helpers

func _glass(border: Color, w: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = GLASS
	sb.border_color = Color(border, 0.5)
	sb.set_border_width_all(w)
	sb.content_margin_left = 2
	sb.content_margin_right = 2
	sb.content_margin_top = 2
	sb.content_margin_bottom = 2
	return sb


func _label(text: String, size: int, col: Color, mono: bool = true, wrap: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", font_mono if mono else font_ui)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _chip(text: String, selected: bool, on_press: Callable, accent: Color) -> Button:
	var b := Button.new()
	b.text = text
	b.flat = true
	b.focus_mode = Control.FOCUS_ALL
	b.add_theme_font_override("font", font_mono)
	b.add_theme_font_size_override("font_size", 13)
	b.add_theme_color_override("font_color", AMBER if selected else TEXT)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(accent, 0.12) if selected else Color(0.05, 0.08, 0.11, 0.6)
	sb.border_color = Color(accent, 0.8 if selected else 0.3)
	sb.set_border_width_all(1)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	for s in ["normal", "hover", "pressed", "focus"]:
		b.add_theme_stylebox_override(s, sb)
	b.pressed.connect(on_press)
	b.mouse_entered.connect(func() -> void: menu.call("play_hover"))
	return b


# ------------------------------------------------------------------ inner classes

class SlotCard extends Button:
	var owner_menu: LoadoutMenu
	var slot := "primary"
	var _sil: TextureRect
	var _tag: Label
	var _name: Label
	var _pips: Label
	var _prompt: Label
	var _swatches: HBoxContainer

	func setup(om: LoadoutMenu, s: String, ui: Font, mono: Font) -> void:
		owner_menu = om
		slot = s
		flat = true
		focus_mode = Control.FOCUS_ALL
		add_theme_stylebox_override("normal", _card_sb(false))
		add_theme_stylebox_override("hover", _card_sb(true))
		add_theme_stylebox_override("pressed", _card_sb(true))
		add_theme_stylebox_override("focus", _card_sb(true))
		var m := MarginContainer.new()
		m.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		m.add_theme_constant_override("margin_left", 12)
		m.add_theme_constant_override("margin_right", 12)
		m.add_theme_constant_override("margin_top", 10)
		m.add_theme_constant_override("margin_bottom", 10)
		m.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(m)
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 4)
		v.mouse_filter = Control.MOUSE_FILTER_IGNORE
		m.add_child(v)
		var top := HBoxContainer.new()
		top.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_tag = om._label("", 11, CYAN)
		_tag.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		top.add_child(_tag)
		_pips = om._label("", 11, AMBER)
		top.add_child(_pips)
		v.add_child(top)
		var mid := HBoxContainer.new()
		mid.add_theme_constant_override("separation", 10)
		mid.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_sil = TextureRect.new()
		_sil.custom_minimum_size = Vector2(120, 44)
		_sil.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_sil.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		_sil.mouse_filter = Control.MOUSE_FILTER_IGNORE
		mid.add_child(_sil)
		var nv := VBoxContainer.new()
		nv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nv.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_name = om._label("", 17, TEXT, false)
		nv.add_child(_name)
		_prompt = om._label("[CHANGE WEAPON]", 11, AMBER)
		_prompt.modulate.a = 0.0
		nv.add_child(_prompt)
		mid.add_child(nv)
		v.add_child(mid)
		_swatches = HBoxContainer.new()
		_swatches.add_theme_constant_override("separation", 4)
		_swatches.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v.add_child(_swatches)
		mouse_entered.connect(func() -> void: _prompt.modulate.a = 1.0)
		mouse_exited.connect(func() -> void: _prompt.modulate.a = 0.0)
		refresh()

	func _card_sb(hover: bool) -> StyleBoxFlat:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.05, 0.08, 0.11, 0.6)
		sb.border_color = Color(AMBER, 0.8) if hover else Color(CYAN, 0.35)
		sb.set_border_width_all(1)
		return sb

	func refresh() -> void:
		var lo := owner_menu._lo()
		var w := String(lo.get(slot, ""))
		var wd: Dictionary = GameState.WEAPONS.get(w, {})
		var cls := String(wd.get("class", ""))
		var cal: String = LoadoutMenu.CALIBER.get(w, "")
		_tag.text = "%s // %s" % [WeaponCatalog.CLASS_LABELS.get(cls, cls.to_upper()), cal]
		_name.text = String(wd.get("name", w)).to_upper()
		var atts: Array = owner_menu._slot_atts(slot)
		_pips.text = "[%d/%d MODS]" % [atts.size(), LoadoutMenu.MAX_MODS]
		_sil.texture = MenuPreviewGen.weapon_silhouette(w, wd, CYAN)
		for c in _swatches.get_children():
			_swatches.remove_child(c)
			c.queue_free()
		var cur_camo := owner_menu._slot_camo(slot)
		for cid in GameState.WEAPON_CAMO_ORDER:
			var sw := TextureButton.new()
			sw.texture_normal = MenuPreviewGen.camo_swatch(cid)
			sw.custom_minimum_size = Vector2(LoadoutMenu.SWATCH, LoadoutMenu.SWATCH)
			sw.ignore_texture_size = true
			sw.stretch_mode = TextureButton.STRETCH_SCALE
			sw.tooltip_text = String(GameState.WEAPON_CAMOS[cid].get("name", cid))
			var sb := StyleBoxFlat.new()
			sb.bg_color = Color(0, 0, 0, 0)
			sb.border_color = Color(AMBER, 1.0) if cid == cur_camo else Color(CYAN, 0.25)
			sb.set_border_width_all(3 if cid == cur_camo else 1)
			var hov := StyleBoxFlat.new()
			hov.bg_color = Color(0, 0, 0, 0)
			hov.border_color = Color(AMBER, 1.0) if cid == cur_camo else Color(CYAN, 0.7)
			hov.set_border_width_all(3 if cid == cur_camo else 2)
			sw.add_theme_stylebox_override("normal", sb)
			sw.add_theme_stylebox_override("hover", hov)
			sw.add_theme_stylebox_override("pressed", sb)
			sw.add_theme_stylebox_override("focus", sb)
			sw.mouse_entered.connect(owner_menu._preview_camo.bind(slot, cid))
			sw.mouse_exited.connect(owner_menu._preview_camo.bind(slot, cur_camo))
			sw.pressed.connect(owner_menu._set_camo.bind(slot, cid))
			_swatches.add_child(sw)


class WeaponCard extends Button:
	var owner_menu: LoadoutMenu
	var w_id := ""
	var equipped := false
	var _name: Label
	var _tag: Label
	var _badge: Label
	var _sil: TextureRect

	func setup(om: LoadoutMenu, id: String, ui: Font, mono: Font) -> void:
		owner_menu = om
		w_id = id
		flat = true
		focus_mode = Control.FOCUS_ALL
		add_theme_stylebox_override("normal", _sb(false))
		add_theme_stylebox_override("hover", _sb(true))
		add_theme_stylebox_override("pressed", _sb(true))
		add_theme_stylebox_override("focus", _sb(true))
		var m := MarginContainer.new()
		m.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		m.add_theme_constant_override("margin_left", 10)
		m.add_theme_constant_override("margin_right", 10)
		m.add_theme_constant_override("margin_top", 8)
		m.add_theme_constant_override("margin_bottom", 8)
		m.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(m)
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 3)
		v.mouse_filter = Control.MOUSE_FILTER_IGNORE
		m.add_child(v)
		var wd: Dictionary = GameState.WEAPONS.get(id, {})
		var is_w := om._is_weapon_slot()
		_name = om._label(String(wd.get("name", id)).to_upper(), 14, TEXT, false)
		_name.clip_text = true
		v.add_child(_name)
		var cls := String(wd.get("class", ""))
		var cal: String = LoadoutMenu.CALIBER.get(id, "")
		_tag = om._label(("%s // %s" % [WeaponCatalog.CLASS_LABELS.get(cls, cls.to_upper()), cal]) if is_w else String(wd.get("tag", "")), 10, CYAN)
		_tag.clip_text = true
		v.add_child(_tag)
		_sil = TextureRect.new()
		_sil.custom_minimum_size = Vector2(0, 40)
		_sil.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_sil.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_sil.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		_sil.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if is_w:
			_sil.texture = MenuPreviewGen.weapon_silhouette(id, wd, CYAN)
		v.add_child(_sil)
		_badge = om._label("UNLOCKED", 10, GREEN)
		v.add_child(_badge)
		equipped = String(om._lo().get(om._slot, "")) == id
		queue_redraw()

	func _sb(hover: bool) -> StyleBoxFlat:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.05, 0.08, 0.11, 0.6)
		sb.border_color = Color(AMBER, 0.8) if (hover or equipped) else Color(CYAN, 0.3)
		sb.set_border_width_all(1)
		return sb

	func _draw() -> void:
		if equipped:
			draw_rect(Rect2(Vector2.ZERO, size), Color(AMBER, 0.08), true)


class TeleBar extends Control:
	var key := ""
	var _label: Label
	var _val: Label
	var _base := 0.0
	var _preview := 0.0
	var _pulse := 0.0

	func setup(k: String, label: String, mono: Font) -> void:
		key = k
		custom_minimum_size = Vector2(0, 22)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_label = Label.new()
		_label.text = label
		_label.add_theme_font_override("font", mono)
		_label.add_theme_font_size_override("font_size", 10)
		_label.add_theme_color_override("font_color", DIM)
		_label.position = Vector2(0, 4)
		_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_label)
		_val = Label.new()
		_val.add_theme_font_override("font", mono)
		_val.add_theme_font_size_override("font_size", 10)
		_val.add_theme_color_override("font_color", TEXT)
		_val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_val.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_val)

	func set_values(base: float, preview: float) -> void:
		_base = base
		_preview = preview
		_val.text = "%d" % int(round(preview))
		queue_redraw()

	func _process(delta: float) -> void:
		if _preview < _base:
			_pulse += delta
			queue_redraw()

	func _resize() -> void:
		_val.position = Vector2(size.x - 40, 4)
		_val.size = Vector2(40, 14)

	func _draw() -> void:
		_resize()
		var x0 := 90.0
		var w := size.x - x0 - 46.0
		var segs := 20
		var sw := w / segs
		var base_n := int(round(_base / 100.0 * segs))
		var pv_n := int(round(_preview / 100.0 * segs))
		for i in segs:
			var r := Rect2(x0 + i * sw, 6, sw - 2, 10)
			if i < mini(base_n, pv_n):
				draw_rect(r, Color(CYAN, 0.85), true)
			elif i < base_n and i >= pv_n:
				var a := 0.5 + 0.4 * sin(_pulse * 7.0)
				draw_rect(r, Color(RED, a), true)
			elif i < pv_n and i >= base_n:
				draw_rect(r, Color(GREEN, 0.9), true)
			else:
				draw_rect(r, Color(CYAN, 0.12), true)
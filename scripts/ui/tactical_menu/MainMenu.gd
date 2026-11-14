extends Control
## Tactical armory main menu (scenes/tactical_menu/MainMenu.tscn).
##
## Live 3D armory in a SubViewport (rotating rifle over a holographic bench,
## map table, server rack, dust in volumetric light) under a tilted glass HUD.
## The set dressing is built from primitives at runtime; the camera, lights,
## particles, markers and HUD widgets live in the scene file.

signal state_changed(new_state: int)
signal campaign_requested
signal quit_requested

enum MenuState { HOME, OPERATORS, MULTIPLAYER, LOADOUT, SETTINGS }

const AMBER := Color("#FF8A00")
const CYAN := Color("#00E5FF")
const GLASS := Color(0.04, 0.06, 0.09, 0.74)
const TEXT_DIM := Color(0.78, 0.84, 0.9, 0.82)

const TAG_SIZE := 14
const BUTTON_SIZE := 26
const LETTER_SPACING := 3

const RIG_TWEEN_TIME := 0.85
const PEDESTAL_SPEED := 0.12            # rad/s
const PARALLAX_SPEED := 4.5
const PARALLAX_MOVE := 0.08             # metres
const PARALLAX_ROT_DEG := 2.2

const HOVER_TIME := 0.14
const LABEL_X := 18.0
const LABEL_X_HOVER := 32.0             # +14 px
const BAR_W_HOVER := 6.0

## Scene to open when CAMPAIGN is pressed. Empty = only emit campaign_requested.
@export_file("*.tscn") var campaign_scene_path: String = ""
## Quit the application on QUIT (otherwise only emit quit_requested).
@export var quit_on_request: bool = true
@export var hover_sfx: AudioStream
@export var confirm_sfx: AudioStream

@onready var _world: Node3D = $SubViewportContainer/SubViewport/ArmoryWorld3D
@onready var _pedestal: Node3D = _world.get_node("WeaponPedestal")
@onready var _rim_light: SpotLight3D = _world.get_node("RimLight_Amber")
@onready var _key_light: SpotLight3D = _world.get_node("KeyLight_Cyan")
@onready var _rig: Node3D = _world.get_node("CameraRig")
@onready var _camera: Camera3D = _world.get_node("CameraRig/MainCamera")
@onready var _targets: Node3D = _world.get_node("CameraTargets")

@onready var _hud: Control = $HUD_Overlay
@onready var _nav_header: Label = $HUD_Overlay/NavRoot/Header
@onready var _nav_title: Label = $HUD_Overlay/NavRoot/Title
@onready var _nav_list: VBoxContainer = $HUD_Overlay/NavRoot/NavList
@onready var _badge: PanelContainer = $HUD_Overlay/TelemetryBadge
@onready var _rank_label: Label = $HUD_Overlay/TelemetryBadge/VBox/RankLabel
@onready var _clock_label: Label = $HUD_Overlay/TelemetryBadge/VBox/ClockLabel
@onready var _lat_bars: Control = $HUD_Overlay/TelemetryBadge/VBox/LatencyRow/LatencyBars
@onready var _lat_label: Label = $HUD_Overlay/TelemetryBadge/VBox/LatencyRow/LatencyLabel
@onready var _state_panel: PanelContainer = $HUD_Overlay/StatePanel
@onready var _state_title: Label = $HUD_Overlay/StatePanel/VBox/StateTitle
@onready var _state_body: Label = $HUD_Overlay/StatePanel/VBox/StateBody
@onready var _desc_panel: PanelContainer = $HUD_Overlay/BottomBar/DescPanel
@onready var _desc_label: Label = $HUD_Overlay/BottomBar/DescPanel/DescLabel
@onready var _ticker_label: Label = $HUD_Overlay/BottomBar/TickerClip/TickerLabel
@onready var _sfx: AudioStreamPlayer = $HoverSfx

const SkinRigAdapterScript := preload("res://scripts/enemies/skin_rig_adapter.gd")
const ZombieRigScript := preload("res://scripts/enemies/zombie_rig.gd")
const WeaponRigBuilderScript := preload("res://scripts/weapons/weapon_rig_builder.gd")
const OPERATOR_MODEL := "res://godot_characters/tactical_operator.glb"
const OPERATOR_RECON_MODEL := "res://godot_characters/tactical_operator_recon.glb"
const OPERATOR_FALLBACK_MODEL := "res://assets/models/player_survivor.glb"

var state: MenuState = MenuState.HOME

var _rig_tween: Tween
var _parallax := Vector2.ZERO
var _time := 0.0
var _latency := 32.0
var _latency_timer := 0.0
var _ticker_half := 1000.0
var _font_ui: FontVariation
var _font_mono: FontVariation
var _rifle: Node3D
var _operator_root: Node3D
var _operator_inst: Node3D
var _operator_rig: RefCounted
var _operator_adapter: Node
var _operator_gun: Node3D
var _operator_light: OmniLight3D
var _operator_fill_light: OmniLight3D
var _operator_rim_light: OmniLight3D
var _page_tween: Tween
var _operator_model_path: String = ""
var _operator_weapon_id: String = ""
var _operator_appearance_key: String = ""
var operator_zoom_mask: bool = false
var _operator_spin_yaw: float = -0.08
var _operator_dragging: bool = false
var _buttons: Array[Button] = []
var _hover_tweens: Dictionary = {}
var _leaving := false
var _open_btn: Button
var _pages: PanelContainer
var _page_id: String = ""
var _muted := true   # no hover sound for the initial auto-focus

# id, label, description, action
const NAV_ITEMS: Array[Dictionary] = [
	{"id": "campaign", "label": "CAMPAIGN", "tag": "01",
		"desc": "Deploy to the outbreak zone. Hold the line, recover the protocol."},
	{"id": "operators", "label": "OPERATORS", "tag": "02",
		"desc": "Customize operator rig, ballistic mask, LED emoji visor and uniform camo."},
	{"id": "multiplayer", "label": "MULTIPLAYER", "tag": "03",
		"desc": "Squad up over secure relay. Co-op survival and team operations."},
	{"id": "loadouts", "label": "LOADOUTS", "tag": "04",
		"desc": "Configure primaries, optics and attachments on the armory bench."},
	{"id": "settings", "label": "SETTINGS", "tag": "05",
		"desc": "Video, audio, controls and network diagnostics."},
	{"id": "quit", "label": "QUIT", "tag": "06",
		"desc": "Terminate session and power down the terminal."},
]

# Nav id -> camera state previewed on hover/press.
const NAV_STATES: Dictionary = {
	"campaign": MenuState.HOME,
	"operators": MenuState.OPERATORS,
	"multiplayer": MenuState.MULTIPLAYER,
	"loadouts": MenuState.LOADOUT,
	"settings": MenuState.SETTINGS,
}

# Nav id -> content page (scripts/ui/tactical_menu/tactical_pages.gd).
const NAV_PAGES: Dictionary = {
	"campaign": "deploy",
	"operators": "operators",
	"multiplayer": "multiplayer",
	"loadouts": "loadout",
	"settings": "settings",
}

const PAGE_STATES: Dictionary = {
	"deploy": MenuState.HOME,
	"operators": MenuState.OPERATORS,
	"multiplayer": MenuState.MULTIPLAYER,
	"loadout": MenuState.LOADOUT,
	"settings": MenuState.SETTINGS,
}

const PagesScript := preload("res://scripts/ui/tactical_menu/tactical_pages.gd")

const STATE_INFO: Dictionary = {
	MenuState.HOME: ["SECTOR // ARMORY", "Bench online. Primary weapon staged for inspection."],
	MenuState.OPERATORS: ["SECTOR // OPERATOR RIG", "Subject in frame. Customize armor rig, mask, LED visor and camo. Drag left pane to rotate."],
	MenuState.MULTIPLAYER: ["SECTOR // OPS TABLE", "Relay uplink stable. 3 squads staging, 1 contact marked."],
	MenuState.LOADOUT: ["SECTOR // BENCH MACRO", "Receiver and optic in focus. Attachments ready to fit."],
	MenuState.SETTINGS: ["SECTOR // SERVER RACK", "Node diagnostics nominal. Configuration channel open."],
}

const TICKER_TEXT := "  ///  OUTBREAK CONTAINMENT AT 41%  ///  NIGHT CYCLE IN EFFECT: EXPECT LOW VISIBILITY  ///  RELAY 07 HANDSHAKE OK  ///  NEW OPTIC CALIBRATION PROFILES AVAILABLE AT THE BENCH  ///  SUPPLY DROP ETA 02:40  ///  REPORT ALL SLEEPER SIGHTINGS TO COMMAND"


func _ready() -> void:
	_make_fonts()
	_build_armory_set()
	_aim_lights()
	_style_hud()
	_build_nav()
	_setup_audio()
	_build_open_button()
	_build_pages()
	_ticker_label.text = TICKER_TEXT + TICKER_TEXT
	_ticker_half = _font_mono.get_string_size(TICKER_TEXT, HORIZONTAL_ALIGNMENT_LEFT, -1, TAG_SIZE).x
	_lat_bars.draw.connect(_draw_latency_bars)
	if not GameState.appearance_changed.is_connected(refresh_operator_showcase):
		GameState.appearance_changed.connect(refresh_operator_showcase)
	set_state(MenuState.HOME, true)
	_rank_label.text = "RANK // LVL %d" % GameState.career_level()
	_buttons[0].grab_focus.call_deferred()
	# Lobby / network flows return to the main menu scene: reopen the lobby.
	if Net.is_online() or Net.status_text != "":
		open_page.call_deferred("multiplayer", "pvp" if GameState.is_pvp() else "coop")
	_unmute.call_deferred()


func _exit_tree() -> void:
	if GameState.appearance_changed.is_connected(refresh_operator_showcase):
		GameState.appearance_changed.disconnect(refresh_operator_showcase)


func _unmute() -> void:
	_muted = false


func _process(delta: float) -> void:
	_time += delta
	_pedestal.rotate_y(PEDESTAL_SPEED * delta)
	if _rifle:
		_rifle.position.y = sin(_time * 0.9) * 0.012
	if is_instance_valid(_operator_root):
		var target_yaw: float = (PI + _operator_spin_yaw) if state == MenuState.OPERATORS else (PI + 0.36)
		_operator_root.rotation.y = lerp_angle(_operator_root.rotation.y, target_yaw, minf(1.0, delta * 9.0))
	if _operator_rig:
		var look_local := Vector3(0.0, 1.58, -2.8) if state == MenuState.OPERATORS else Vector3(0.12 - _parallax.x * 0.45, 1.58 - _parallax.y * 0.16, -2.8)
		_operator_rig.update(delta, "idle", 0.0, {"look_local": look_local})
		SkinRigAdapterScript.pose_tactical_arms(_operator_rig.nodes, -0.05, false, false, _time, true)
		if _operator_gun:
			_operator_gun.visible = not (state == MenuState.OPERATORS and operator_zoom_mask)
			_operator_gun.position.y = 1.15 + sin(_time * 1.3) * 0.008
		if _operator_adapter:
			_operator_adapter.call("sync_now")
	_update_parallax(delta)
	_update_telemetry(delta)
	_ticker_label.position.x -= 58.0 * delta
	if _ticker_label.position.x <= -_ticker_half:
		_ticker_label.position.x += _ticker_half


func _input(event: InputEvent) -> void:
	if _leaving or state != MenuState.OPERATORS:
		_operator_dragging = false
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed and mb.position.x < size.x * 0.55 and _page_id == "operators":
				var nav_root := _nav_list.get_parent() as Control
				var on_nav: bool = is_instance_valid(nav_root) and nav_root.get_global_rect().has_point(mb.position)
				_operator_dragging = not on_nav
			elif not mb.pressed:
				_operator_dragging = false
	elif event is InputEventMouseMotion and _operator_dragging:
		var mm := event as InputEventMouseMotion
		_operator_spin_yaw = wrapf(_operator_spin_yaw + mm.relative.x * 0.011, -PI, PI)


func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed("ui_cancel") or _leaving:
		return
	if _page_id != "":
		close_page()
		get_viewport().set_input_as_handled()
	elif state != MenuState.HOME:
		set_state(MenuState.HOME)
		get_viewport().set_input_as_handled()


# ---------------------------------------------------------------- state / camera

func set_state(new_state: MenuState, instant: bool = false) -> void:
	state = new_state
	if new_state != MenuState.OPERATORS:
		operator_zoom_mask = false
		_operator_dragging = false
	var marker: Marker3D = _marker_for(new_state)
	if _rig_tween and _rig_tween.is_valid():
		_rig_tween.kill()
	if instant:
		_rig.global_transform = marker.global_transform
	else:
		_rig_tween = create_tween()
		_rig_tween.tween_property(_rig, "global_transform", marker.global_transform, RIG_TWEEN_TIME) \
			.set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	var info: Array = STATE_INFO[new_state]
	_state_title.text = str(info[0])
	_state_body.text = str(info[1])
	if new_state == MenuState.HOME:
		var op: Dictionary = GameState.CHARACTERS.get(GameState.selected_character, {})
		var mode_name: String = "PVP" if GameState.is_pvp() else GameState.game_mode.to_upper()
		_state_body.text = "%s\n%s  //  %s" % [String(op.get("name", "")), mode_name, GameState.active_diff_name()]
	_state_body.visible_ratio = 0.0
	var t := create_tween()
	t.tween_property(_state_body, "visible_ratio", 1.0, 0.35)
	_refresh_active_marks()
	state_changed.emit(new_state)


func _marker_for(s: MenuState) -> Marker3D:
	var marker_name: String = "Target_Home"
	match s:
		MenuState.OPERATORS:
			marker_name = "Target_Operators_Mask" if operator_zoom_mask else "Target_Operators"
		MenuState.MULTIPLAYER:
			marker_name = "Target_Multiplayer"
		MenuState.LOADOUT:
			marker_name = "Target_Loadout"
		MenuState.SETTINGS:
			marker_name = "Target_Settings"
	return _targets.get_node(marker_name) as Marker3D


func set_operator_zoom(mask_zoom: bool) -> void:
	if operator_zoom_mask == mask_zoom and state == MenuState.OPERATORS:
		return
	operator_zoom_mask = mask_zoom
	if state == MenuState.OPERATORS:
		set_state(MenuState.OPERATORS, false)


func spin_operator(delta_yaw: float) -> void:
	_operator_spin_yaw = wrapf(_operator_spin_yaw + delta_yaw, -PI, PI)


func reset_operator_view() -> void:
	_operator_spin_yaw = -0.08


## The rig owns the tweened world transform; parallax only touches the
## camera's LOCAL transform under it, so the two never fight.
func _update_parallax(delta: float) -> void:
	var vp_size: Vector2 = get_viewport_rect().size
	var target := Vector2.ZERO
	if vp_size.x > 0.0 and vp_size.y > 0.0:
		var m: Vector2 = get_viewport().get_mouse_position()
		target = (m / vp_size) * 2.0 - Vector2.ONE
		target = target.clamp(Vector2(-1, -1), Vector2(1, 1))
	_parallax = _parallax.lerp(target, clampf(PARALLAX_SPEED * delta, 0.0, 1.0))
	var rot := deg_to_rad(PARALLAX_ROT_DEG)
	_camera.position = Vector3(_parallax.x * PARALLAX_MOVE, -_parallax.y * PARALLAX_MOVE, 0.0)
	_camera.rotation = Vector3(-_parallax.y * rot, -_parallax.x * rot, 0.0)


# ---------------------------------------------------------------- navigation

func _build_nav() -> void:
	_buttons.clear()
	var children: Array[Node] = _nav_list.get_children()
	for i in children.size():
		var btn: Button = children[i] as Button
		var item: Dictionary = NAV_ITEMS[i]
		_setup_nav_button(btn, item)
		btn.mouse_entered.connect(_on_nav_mouse_entered.bind(i))
		btn.focus_entered.connect(_on_nav_focus.bind(i, true, true))
		btn.focus_exited.connect(_on_nav_focus.bind(i, false, false))
		btn.pressed.connect(_on_nav_pressed.bind(str(item["id"])))
		_buttons.append(btn)


func _setup_nav_button(btn: Button, item: Dictionary) -> void:
	btn.text = ""
	btn.flat = true
	btn.focus_mode = Control.FOCUS_ALL
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var empty := StyleBoxEmpty.new()
	for s: String in ["normal", "hover", "pressed", "focus", "disabled", "hover_pressed"]:
		btn.add_theme_stylebox_override(s, empty)

	var bg := ColorRect.new()
	bg.name = "Glow"
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.color = Color(AMBER, 0.0)
	btn.add_child(bg)

	var line := ColorRect.new()
	line.name = "Rule"
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.anchor_top = 1.0
	line.anchor_bottom = 1.0
	line.anchor_right = 1.0
	line.offset_top = -1.0
	line.color = Color(CYAN, 0.12)
	btn.add_child(line)

	var bar := ColorRect.new()
	bar.name = "AccentBar"
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.anchor_bottom = 1.0
	bar.offset_top = 6.0
	bar.offset_bottom = -6.0
	bar.offset_right = 0.0
	bar.color = AMBER
	btn.add_child(bar)

	var lbl := Label.new()
	lbl.name = "Text"
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.text = str(item["label"]).to_upper()
	lbl.add_theme_font_override("font", _font_ui)
	lbl.add_theme_font_size_override("font_size", BUTTON_SIZE)
	lbl.add_theme_color_override("font_color", TEXT_DIM)
	lbl.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.6))
	lbl.add_theme_constant_override("shadow_offset_x", 2)
	lbl.add_theme_constant_override("shadow_offset_y", 2)
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.position = Vector2(LABEL_X, 0.0)
	lbl.size = Vector2(320.0, btn.custom_minimum_size.y)
	btn.add_child(lbl)

	var tag := Label.new()
	tag.name = "Tag"
	tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tag.text = "[%s]" % str(item["tag"])
	tag.add_theme_font_override("font", _font_mono)
	tag.add_theme_font_size_override("font_size", TAG_SIZE)
	tag.add_theme_color_override("font_color", Color(CYAN, 0.55))
	tag.anchor_left = 1.0
	tag.anchor_right = 1.0
	tag.anchor_bottom = 1.0
	tag.offset_left = -52.0
	tag.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	btn.add_child(tag)

	var active := ColorRect.new()
	active.name = "ActiveMark"
	active.mouse_filter = Control.MOUSE_FILTER_IGNORE
	active.color = CYAN
	active.size = Vector2(6, 6)
	active.position = Vector2(-14.0, btn.custom_minimum_size.y * 0.5 - 3.0)
	active.visible = false
	btn.add_child(active)


func _on_nav_mouse_entered(i: int) -> void:
	if _buttons[i].has_focus():
		_on_nav_focus(i, true, true)
	else:
		_buttons[i].grab_focus()


func _on_nav_focus(i: int, on: bool, with_sound: bool) -> void:
	var btn: Button = _buttons[i]
	var bar: ColorRect = btn.get_node("AccentBar") as ColorRect
	var lbl: Label = btn.get_node("Text") as Label
	var glow: ColorRect = btn.get_node("Glow") as ColorRect
	var prev: Tween = _hover_tweens.get(i) as Tween
	if prev and prev.is_valid():
		prev.kill()
	var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	t.tween_property(bar, "offset_right", BAR_W_HOVER if on else 0.0, HOVER_TIME)
	t.tween_property(lbl, "position:x", LABEL_X_HOVER if on else LABEL_X, HOVER_TIME)
	t.tween_property(glow, "color", Color(AMBER, 0.10 if on else 0.0), HOVER_TIME)
	t.tween_property(lbl, "theme_override_colors/font_color", Color.WHITE if on else TEXT_DIM, HOVER_TIME)
	_hover_tweens[i] = t
	if on:
		if with_sound and not _muted:
			_play(hover_sfx, randf_range(0.96, 1.06))
		_show_description(str(NAV_ITEMS[i]["desc"]))
		var nav_id: String = str(NAV_ITEMS[i]["id"])
		if NAV_STATES.has(nav_id) and not _leaving and _page_id == "":
			var preview: MenuState = NAV_STATES[nav_id] as MenuState
			if preview != state:
				set_state(preview)


func _show_description(text: String) -> void:
	_desc_label.text = "> " + text
	_desc_label.visible_ratio = 0.0
	var t := create_tween()
	t.tween_property(_desc_label, "visible_ratio", 1.0, 0.22)


func _on_nav_pressed(id: String) -> void:
	if _leaving:
		return
	play_confirm()
	if id == "quit":
		quit_requested.emit()
		if quit_on_request:
			get_tree().quit()
		return
	if id == "campaign":
		campaign_requested.emit()
		if campaign_scene_path != "":
			fade_to(campaign_scene_path, "")
			return
	if NAV_PAGES.has(id):
		open_page(str(NAV_PAGES[id]))


## Opens a content page on the glass panel and flies the camera to its marker.
func open_page(page_id: String, mp_tab: String = "") -> void:
	_page_id = page_id
	var target: MenuState = PAGE_STATES.get(page_id, MenuState.HOME) as MenuState
	if target != state:
		set_state(target)
	else:
		_refresh_active_marks()
	_state_panel.visible = false
	_pages.visible = true
	_pages.call("show_page", page_id, mp_tab)
	var target_left: float = 64.0 if page_id == "operators" else 10.0
	if _page_tween and _page_tween.is_valid():
		_page_tween.kill()
	_pages.modulate.a = 0.0
	_pages.offset_left = target_left + 40.0
	_page_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	_page_tween.tween_property(_pages, "modulate:a", 1.0, 0.3)
	_page_tween.tween_property(_pages, "offset_left", target_left, 0.35)
	_link_focus.call_deferred()


func close_page() -> void:
	_page_id = ""
	_pages.visible = false
	_state_panel.visible = true
	set_state(MenuState.HOME)
	_buttons[0].grab_focus()


func _link_focus() -> void:
	var first: Control = _pages.call("first_focus") as Control
	if first == null:
		return
	for b in _buttons:
		b.focus_neighbor_right = b.get_path_to(first)
	first.focus_neighbor_left = first.get_path_to(_buttons[0])
	first.grab_focus()


func _build_pages() -> void:
	_pages = PagesScript.new() as PanelContainer
	_pages.name = "ContentPanel"
	_hud.add_child(_pages)
	_hud.move_child(_pages, _hud.get_node("HUD_PostFX").get_index())
	_pages.anchor_left = 0.5
	_pages.anchor_right = 1.0
	_pages.anchor_top = 0.0
	_pages.anchor_bottom = 1.0
	_pages.offset_left = 10.0
	_pages.offset_right = -48.0
	_pages.offset_top = 150.0
	_pages.offset_bottom = -124.0
	_pages.call("setup", self, _font_ui, _font_mono)
	_pages.visible = false


## Quick deploy from the home panel with the current campaign setup.
func _on_open_pressed() -> void:
	if _leaving:
		return
	play_confirm()
	_pages.call("deploy_pve")


func _build_open_button() -> void:
	_open_btn = Button.new()
	_open_btn.name = "QuickDeploy"
	_open_btn.text = "QUICK DEPLOY  >"
	_open_btn.focus_mode = Control.FOCUS_ALL
	_open_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_open_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_open_btn.add_theme_font_override("font", _font_mono)
	_open_btn.add_theme_font_size_override("font_size", TAG_SIZE)
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(CYAN, 0.08)
	normal.border_color = Color(CYAN, 0.6)
	normal.set_border_width_all(1)
	normal.content_margin_left = 10
	normal.content_margin_right = 10
	normal.content_margin_top = 6
	normal.content_margin_bottom = 6
	var hot: StyleBoxFlat = normal.duplicate() as StyleBoxFlat
	hot.bg_color = Color(AMBER, 0.22)
	hot.border_color = AMBER
	hot.border_width_left = 6
	_open_btn.add_theme_stylebox_override("normal", normal)
	_open_btn.add_theme_stylebox_override("hover", hot)
	_open_btn.add_theme_stylebox_override("focus", hot)
	_open_btn.add_theme_stylebox_override("pressed", hot)
	_open_btn.add_theme_color_override("font_color", CYAN)
	_open_btn.add_theme_color_override("font_hover_color", Color.WHITE)
	_open_btn.add_theme_color_override("font_focus_color", Color.WHITE)
	_open_btn.pressed.connect(_on_open_pressed)
	_open_btn.mouse_entered.connect(play_hover)
	_state_body.get_parent().add_child(_open_btn)


func play_hover() -> void:
	if not _muted:
		_play(hover_sfx, randf_range(1.05, 1.15))


func play_confirm() -> void:
	_play(confirm_sfx, 1.0)


## Fade to black (with a status line) and change scene.
func fade_to(scene_path: String, text: String) -> void:
	if _leaving:
		return
	_leaving = true
	for b in _buttons:
		b.disabled = true
	var fade := ColorRect.new()
	fade.name = "HandOffFade"
	fade.mouse_filter = Control.MOUSE_FILTER_STOP
	fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	fade.color = Color(0.027, 0.039, 0.059, 0.0)
	add_child(fade)
	if text != "":
		var l := Label.new()
		l.text = text + "  ..."
		l.set_anchors_preset(Control.PRESET_CENTER)
		l.add_theme_font_override("font", _font_ui)
		l.add_theme_font_size_override("font_size", 30)
		l.add_theme_color_override("font_color", AMBER)
		l.grow_horizontal = Control.GROW_DIRECTION_BOTH
		l.grow_vertical = Control.GROW_DIRECTION_BOTH
		fade.add_child(l)
	var t := create_tween()
	t.tween_property(fade, "color:a", 1.0, 0.5).set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_IN)
	t.tween_interval(0.15)
	t.tween_callback(func() -> void: get_tree().change_scene_to_file(scene_path))


func _refresh_active_marks() -> void:
	var active_id: String = ""
	for k in NAV_PAGES.keys():
		if str(NAV_PAGES[k]) == _page_id:
			active_id = str(k)
	for i in _buttons.size():
		var mark: ColorRect = _buttons[i].get_node("ActiveMark") as ColorRect
		mark.visible = str(NAV_ITEMS[i]["id"]) == active_id


# ---------------------------------------------------------------- telemetry

func _update_telemetry(delta: float) -> void:
	_clock_label.text = "SYS %s  //  UTC%s" % [Time.get_time_string_from_system(), _utc_offset()]
	_latency_timer -= delta
	if _latency_timer <= 0.0:
		_latency_timer = 0.6
		_latency = clampf(_latency + randf_range(-6.0, 6.0), 14.0, 96.0)
		if randf() < 0.04:
			_latency = randf_range(70.0, 110.0)
		_lat_label.text = "LAT %03dms  //  RELAY 07" % int(_latency)
		var c: Color = CYAN if _latency < 60.0 else AMBER
		_lat_label.add_theme_color_override("font_color", c)
		_lat_bars.queue_redraw()


func _utc_offset() -> String:
	var bias: int = int(Time.get_time_zone_from_system().get("bias", 0))
	var sgn: String = "+" if bias >= 0 else "-"
	return "%s%02d" % [sgn, int(absi(bias) / 60.0)]


func _draw_latency_bars() -> void:
	var lit: int = 4 if _latency < 40.0 else (3 if _latency < 60.0 else (2 if _latency < 85.0 else 1))
	var c: Color = CYAN if lit >= 3 else AMBER
	var h: float = _lat_bars.size.y
	for i in 4:
		var bh: float = h * (0.35 + 0.65 * float(i + 1) / 4.0)
		var r := Rect2(Vector2(i * 8.0, h - bh), Vector2(5.0, bh))
		_lat_bars.draw_rect(r, c if i < lit else Color(c, 0.18))


# ---------------------------------------------------------------- styling

func _make_fonts() -> void:
	var sans := SystemFont.new()
	sans.font_names = PackedStringArray(["Bahnschrift", "Eurostile", "Segoe UI", "Roboto", "DejaVu Sans"])
	sans.font_weight = 600
	_font_ui = FontVariation.new()
	_font_ui.base_font = sans
	_font_ui.spacing_glyph = LETTER_SPACING

	var mono := SystemFont.new()
	mono.font_names = PackedStringArray(["Consolas", "Cascadia Mono", "Lucida Console", "DejaVu Sans Mono", "monospace"])
	_font_mono = FontVariation.new()
	_font_mono.base_font = mono
	_font_mono.spacing_glyph = 1


func _glass_box(edge: Color, left_edge: int = 3) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = GLASS
	sb.border_color = edge
	sb.border_width_left = left_edge
	sb.border_width_top = 1
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	sb.corner_detail = 1
	sb.skew = Vector2(-0.08, 0.0)
	return sb


func _tag_label(l: Label, col: Color, size: int = TAG_SIZE) -> void:
	l.add_theme_font_override("font", _font_mono)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)


func _style_hud() -> void:
	_tag_label(_nav_header, Color(CYAN, 0.8))
	_nav_title.add_theme_font_override("font", _font_ui)
	_nav_title.add_theme_font_size_override("font_size", 40)
	_nav_title.add_theme_color_override("font_color", AMBER)

	_badge.add_theme_stylebox_override("panel", _glass_box(AMBER))
	_rank_label.add_theme_font_override("font", _font_ui)
	_rank_label.add_theme_font_size_override("font_size", 20)
	_rank_label.add_theme_color_override("font_color", AMBER)
	_tag_label(_clock_label, Color(0.85, 0.92, 0.98, 0.9))
	_tag_label(_lat_label, CYAN)

	_state_panel.add_theme_stylebox_override("panel", _glass_box(CYAN))
	_tag_label(_state_title, CYAN)
	_tag_label(_state_body, TEXT_DIM)

	var desc_box := _glass_box(AMBER, 6)
	desc_box.skew = Vector2.ZERO
	_desc_panel.add_theme_stylebox_override("panel", desc_box)
	_tag_label(_desc_label, Color(0.92, 0.95, 1.0, 0.95), 16)
	_tag_label(_ticker_label, Color(AMBER, 0.85))


func _setup_audio() -> void:
	var gs: Node = get_node_or_null("/root/GameState")
	if gs and "menu_sound" in gs and not bool(gs.get("menu_sound")):
		_sfx.volume_db = -80.0
	if hover_sfx == null:
		hover_sfx = _try_load_audio("res://assets/audio/hit_tick.wav")
	if confirm_sfx == null:
		confirm_sfx = _try_load_audio("res://assets/audio/radio_beep.wav")


func _try_load_audio(path: String) -> AudioStream:
	if ResourceLoader.exists(path):
		return load(path) as AudioStream
	return null


func _play(stream: AudioStream, pitch: float) -> void:
	if stream == null:
		return
	_sfx.stream = stream
	_sfx.pitch_scale = pitch
	_sfx.play()


func _aim_lights() -> void:
	var focus: Vector3 = _pedestal.global_position
	_rim_light.look_at(focus, Vector3.UP)
	_key_light.look_at(focus + Vector3(-0.05, -0.05, 0.0), Vector3.UP)


# ---------------------------------------------------------------- 3D set

func _mat(albedo: Color, metallic: float, roughness: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = albedo
	m.metallic = metallic
	m.roughness = roughness
	m.metallic_specular = 0.6
	return m


func _emissive(col: Color, energy: float, alpha: float = 1.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(col, alpha)
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = energy
	if alpha < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


func _holo(mode: int, tint: Color, cells: Vector2, intensity: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://scenes/tactical_menu/holo_surface.gdshader") as Shader
	m.set_shader_parameter("mode", mode)
	m.set_shader_parameter("tint", tint)
	m.set_shader_parameter("alt_tint", AMBER)
	m.set_shader_parameter("cells", cells)
	m.set_shader_parameter("intensity", intensity)
	return m


func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material, rot: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi


## Cylinder along local X when `along_x`, else upright.
func _cyl(parent: Node3D, radius: float, height: float, pos: Vector3, mat: Material, along_x: bool = true, sides: int = 16) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = sides
	mesh.rings = 1
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	if along_x:
		mi.rotation = Vector3(0, 0, PI * 0.5)
	parent.add_child(mi)
	return mi


func _plane(parent: Node3D, size: Vector2, pos: Vector3, mat: Material, rot: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mesh := PlaneMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


func _build_armory_set() -> void:
	var set_root := Node3D.new()
	set_root.name = "ArmorySet"
	_world.add_child(set_root)

	var concrete := _mat(Color(0.055, 0.06, 0.065), 0.0, 0.92)
	var wall := _mat(Color(0.05, 0.058, 0.07), 0.35, 0.62)
	var steel := _mat(Color(0.09, 0.1, 0.11), 0.85, 0.4)
	var dark_steel := _mat(Color(0.035, 0.04, 0.045), 0.8, 0.48)
	var cyan_strip := _emissive(CYAN, 2.4)
	var amber_strip := _emissive(AMBER, 2.6)

	# Room shell.
	_plane(set_root, Vector2(24, 24), Vector3.ZERO, concrete)
	_box(set_root, Vector3(14, 5, 0.2), Vector3(0, 2.5, -3.7), wall)
	_box(set_root, Vector3(0.2, 5, 10), Vector3(-5.6, 2.5, 0), wall)
	_box(set_root, Vector3(0.2, 5, 10), Vector3(5.6, 2.5, 0), wall)
	_box(set_root, Vector3(13.6, 0.03, 0.04), Vector3(0, 2.9, -3.58), amber_strip)
	_box(set_root, Vector3(13.6, 0.02, 0.04), Vector3(0, 0.12, -3.58), cyan_strip)
	for i in 9:
		var x: float = -4.8 + i * 1.2
		_box(set_root, Vector3(0.12, 4.8, 0.14), Vector3(x, 2.4, -3.52), dark_steel)
	_box(set_root, Vector3(14, 0.35, 0.5), Vector3(0, 4.4, -3.3), dark_steel)

	# Workbench with holographic top.
	var bench := Node3D.new()
	bench.name = "Workbench"
	set_root.add_child(bench)
	_box(bench, Vector3(2.2, 0.82, 0.9), Vector3(0, 0.41, 0), dark_steel)
	_box(bench, Vector3(2.34, 0.06, 1.02), Vector3(0, 0.88, 0), steel)
	_box(bench, Vector3(2.3, 0.012, 0.012), Vector3(0, 0.88, 0.515), cyan_strip)
	for k in 3:
		_box(bench, Vector3(0.62, 0.22, 0.02), Vector3(-0.72 + k * 0.72, 0.55, 0.455), steel)
		_box(bench, Vector3(0.2, 0.012, 0.012), Vector3(-0.72 + k * 0.72, 0.62, 0.468), amber_strip)
	_plane(bench, Vector2(2.1, 0.86), Vector3(0, 0.913, 0), _holo(0, CYAN, Vector2(42, 17), 0.55))
	_plane(bench, Vector2(0.95, 0.95), Vector3(0, 0.918, 0), _holo(3, CYAN, Vector2(1, 1), 0.9))
	var beam := MeshInstance3D.new()
	var cone := CylinderMesh.new()
	cone.top_radius = 0.42
	cone.bottom_radius = 0.06
	cone.height = 0.24
	cone.cap_top = false
	cone.cap_bottom = false
	beam.mesh = cone
	beam.material_override = _emissive(CYAN, 0.6, 0.05)
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	beam.position = Vector3(0, 1.04, 0)
	bench.add_child(beam)
	# Bench clutter: spare mags and a tool case.
	var polymer := _mat(Color(0.03, 0.03, 0.034), 0.1, 0.72)
	_box(bench, Vector3(0.06, 0.03, 0.19), Vector3(0.78, 0.93, 0.18), polymer, Vector3(0, 0.3, 0))
	_box(bench, Vector3(0.06, 0.03, 0.19), Vector3(0.86, 0.93, 0.12), polymer, Vector3(0, 0.1, 0))
	_box(bench, Vector3(0.42, 0.1, 0.28), Vector3(-0.8, 0.96, -0.2), steel, Vector3(0, -0.2, 0))
	_box(bench, Vector3(0.1, 0.006, 0.01), Vector3(-0.8, 1.012, -0.2), amber_strip, Vector3(0, -0.2, 0))

	# Map table (multiplayer).
	var map_table := Node3D.new()
	map_table.name = "MapTable"
	map_table.position = Vector3(-2.95, 0, -1.6)
	map_table.rotation.y = 0.15
	set_root.add_child(map_table)
	_box(map_table, Vector3(1.9, 0.86, 1.3), Vector3(0, 0.43, 0), dark_steel)
	_box(map_table, Vector3(2.0, 0.05, 1.4), Vector3(0, 0.885, 0), steel)
	_plane(map_table, Vector2(1.84, 1.24), Vector3(0, 0.913, 0), _holo(1, CYAN, Vector2(18, 12), 0.9))
	_box(map_table, Vector3(1.98, 0.01, 0.012), Vector3(0, 0.912, 0.7), amber_strip)
	var table_glow := OmniLight3D.new()
	table_glow.light_color = CYAN
	table_glow.light_energy = 0.6
	table_glow.omni_range = 2.2
	table_glow.position = Vector3(0, 1.25, 0)
	map_table.add_child(table_glow)

	# Server rack (settings).
	var rack := Node3D.new()
	rack.name = "ServerRack"
	rack.position = Vector3(2.9, 0, -1.8)
	rack.rotation.y = -0.59
	set_root.add_child(rack)
	for r in 2:
		var x: float = -0.4 + r * 0.82
		_box(rack, Vector3(0.76, 2.1, 0.9), Vector3(x, 1.05, 0), dark_steel)
		for u in 14:
			_box(rack, Vector3(0.66, 0.1, 0.02), Vector3(x, 0.2 + u * 0.135, 0.455), steel)
		_plane(rack, Vector2(0.14, 1.86), Vector3(x + 0.22, 1.1, 0.468), _holo(2, CYAN, Vector2(5, 66), 1.6), Vector3(PI * 0.5, 0, 0))
		_box(rack, Vector3(0.012, 2.0, 0.012), Vector3(x - 0.37, 1.05, 0.46), cyan_strip)
	var rack_glow := OmniLight3D.new()
	rack_glow.light_color = CYAN
	rack_glow.light_energy = 0.45
	rack_glow.omni_range = 2.0
	rack_glow.position = Vector3(0, 1.2, 0.9)
	rack.add_child(rack_glow)

	# Background props reused from the game, when present.
	_place_prop(set_root, "res://assets/models/prop_lockers.glb", Vector3(-1.3, 0, -3.2), 0.0)
	_place_prop(set_root, "res://assets/models/prop_crate.glb", Vector3(1.4, 0, -2.9), 0.4)
	_place_prop(set_root, "res://assets/models/prop_crate.glb", Vector3(-4.6, 0, -0.4), -0.7)

	_rifle = _build_rifle()
	_pedestal.add_child(_rifle)
	_build_operator_showcase(set_root)


func _resolve_operator_model_path() -> String:
	var p := GameState.resolve_skin_model_path(GameState.selected_skin)
	if ResourceLoader.exists(p):
		return p
	return OPERATOR_FALLBACK_MODEL


func _spawn_operator_mesh(op_path: String) -> void:
	if is_instance_valid(_operator_inst):
		if _operator_inst.get_parent():
			_operator_inst.get_parent().remove_child(_operator_inst)
		_operator_inst.queue_free()
	_operator_inst = null
	_operator_rig = null
	_operator_adapter = null
	if not is_instance_valid(_operator_root) or not ResourceLoader.exists(op_path):
		return
	var ps: PackedScene = load(op_path) as PackedScene
	if ps == null:
		return
	_operator_inst = ps.instantiate() as Node3D
	if _operator_inst == null:
		return
	_operator_inst.rotation.y = PI
	_operator_root.add_child(_operator_inst)
	_operator_model_path = op_path
	_operator_appearance_key = ""

	var proxies := SkinRigAdapterScript.attach(_operator_inst)
	_operator_adapter = _operator_inst.get_node_or_null("SkinRigAdapter")
	_operator_rig = ZombieRigScript.new()
	if _operator_rig.bind(proxies if proxies else _operator_inst):
		_operator_rig.limp = 0.0
		_operator_rig.hunch = 0.0
		_operator_rig.arm_style = 2
		_operator_rig.sway = 0.18
		_operator_rig.head_tilt = 0.0
		_operator_rig.stride_mult = 1.0
		_operator_rig.gait_mult = 1.0
		SkinRigAdapterScript.pose_tactical_arms(_operator_rig.nodes, -0.05, false, false, 0.0, true)
		if _operator_adapter:
			_operator_adapter.call("sync_now")
	else:
		_operator_rig = null


func _build_operator_showcase(set_root: Node3D) -> void:
	var op_path := _resolve_operator_model_path()
	if not ResourceLoader.exists(op_path):
		return
	_operator_root = Node3D.new()
	_operator_root.name = "OperatorShowcase"
	_operator_root.position = Vector3(-1.05, 0.0, -0.98)
	_operator_root.rotation.y = PI + 0.36
	set_root.add_child(_operator_root)

	_spawn_operator_mesh(op_path)
	if _operator_inst == null:
		return

	_operator_gun = Node3D.new()
	_operator_gun.name = "OperatorWeapon"
	_operator_gun.position = Vector3(0.06, 1.16, -0.23)
	_operator_gun.rotation = Vector3(-0.34, 0.62, -0.18)
	_operator_root.add_child(_operator_gun)

	_operator_light = OmniLight3D.new()
	_operator_light.name = "OperatorKeyLight"
	_operator_light.shadow_enabled = false
	_operator_light.light_energy = 1.85
	_operator_light.omni_range = 3.8
	_operator_light.position = Vector3(-0.65, 1.55, 0.35)
	set_root.add_child(_operator_light)

	_operator_fill_light = OmniLight3D.new()
	_operator_fill_light.name = "OperatorFillLight"
	_operator_fill_light.shadow_enabled = false
	_operator_fill_light.light_energy = 1.15
	_operator_fill_light.omni_range = 3.4
	_operator_fill_light.light_color = Color(0.86, 0.92, 1.0)
	_operator_fill_light.position = Vector3(-1.45, 0.85, 0.45)
	set_root.add_child(_operator_fill_light)

	_operator_rim_light = OmniLight3D.new()
	_operator_rim_light.name = "OperatorRimLight"
	_operator_rim_light.shadow_enabled = false
	_operator_rim_light.light_energy = 1.35
	_operator_rim_light.omni_range = 3.2
	_operator_rim_light.light_color = Color(0.75, 0.92, 1.0)
	_operator_rim_light.position = Vector3(-1.35, 2.15, -1.85)
	set_root.add_child(_operator_rim_light)

	refresh_operator_showcase()


func refresh_operator_showcase() -> void:
	var target_path := _resolve_operator_model_path()
	if is_instance_valid(_operator_root) and target_path != _operator_model_path:
		_spawn_operator_mesh(target_path)
	var op: Dictionary = GameState.CHARACTERS.get(GameState.selected_character, GameState.CHARACTERS["ravager"])
	var app: Dictionary = GameState.get_operator_appearance()
	var accent: Color = GameState.get_accent_color(String(app.get("accent", "amber")))
	var app_key := "%s|%s|%s|%s|%s" % [target_path, String(app.get("skin", "")), String(app.get("mask", "")), String(app.get("camo", "")), String(app.get("accent", ""))]
	if is_instance_valid(_operator_inst) and app_key != _operator_appearance_key:
		_operator_appearance_key = app_key
		TacticalSkin.apply_operator_appearance(_operator_inst, app)
	if is_instance_valid(_operator_light):
		_operator_light.light_color = accent.lerp(Color.WHITE, 0.55)
	if is_instance_valid(_operator_gun):
		var lo: Dictionary = GameState.get_active_loadout()
		var pri := String(lo.get("primary", "m4_carbine"))
		var camo := String(lo.get("pri_camo", "factory"))
		var atts: Array = lo.get("attachments", []) as Array
		var key := "%s|%s|%s" % [pri, camo, str(atts)]
		if key != _operator_weapon_id:
			_operator_weapon_id = key
			WeaponRigBuilderScript.build_world_gun(_operator_gun, pri, camo, atts)
	if state == MenuState.HOME and is_instance_valid(_state_body):
		var mode_name: String = "PVP" if GameState.is_pvp() else GameState.game_mode.to_upper()
		_state_body.text = "%s\n%s  //  %s" % [String(op.get("name", "")), mode_name, GameState.active_diff_name()]


func _place_prop(parent: Node3D, path: String, pos: Vector3, yaw: float) -> void:
	if not ResourceLoader.exists(path):
		return
	var ps: PackedScene = load(path) as PackedScene
	if ps == null:
		return
	var inst: Node3D = ps.instantiate() as Node3D
	if inst == null:
		return
	inst.position = pos
	inst.rotation.y = yaw
	parent.add_child(inst)


## Near-future 5.56 carbine built from primitives, barrel along +X,
## receiver centred on the pedestal axis.
func _build_rifle() -> Node3D:
	var rifle := Node3D.new()
	rifle.name = "Rifle"
	if ResourceLoader.exists("res://godot_characters/wpn_m4_rifle.glb"):
		var ps: PackedScene = load("res://godot_characters/wpn_m4_rifle.glb") as PackedScene
		if ps:
			var inst := ps.instantiate() as Node3D
			if inst:
				inst.rotation.y = -PI * 0.5
				inst.position = Vector3(-0.05, 0.02, 0.0)
				rifle.add_child(inst)
				rifle.rotation = Vector3(0.0, 0.0, 0.04)
				return rifle
	var gun := _mat(Color(0.06, 0.065, 0.07), 0.9, 0.3)
	var gun_dark := _mat(Color(0.025, 0.027, 0.03), 0.75, 0.42)
	var poly := _mat(Color(0.12, 0.105, 0.085), 0.05, 0.68)     # tan polymer furniture
	var poly_dark := _mat(Color(0.035, 0.035, 0.04), 0.1, 0.62)
	var lens := _emissive(CYAN, 1.2, 0.28)
	var reticle := _emissive(AMBER, 6.0)

	# Receivers.
	_box(rifle, Vector3(0.32, 0.07, 0.055), Vector3(0, 0.02, 0), gun)
	_box(rifle, Vector3(0.21, 0.05, 0.05), Vector3(-0.02, -0.035, 0), gun_dark)
	_box(rifle, Vector3(0.07, 0.025, 0.003), Vector3(0.0, 0.025, 0.029), gun_dark)       # ejection port
	_box(rifle, Vector3(0.03, 0.012, 0.04), Vector3(-0.15, 0.05, 0.0), gun_dark)         # charging handle
	_box(rifle, Vector3(0.05, 0.004, 0.002), Vector3(-0.06, 0.0, 0.0285), _emissive(CYAN, 2.0))
	# Top rail with teeth.
	_box(rifle, Vector3(0.6, 0.012, 0.03), Vector3(0.13, 0.061, 0), gun_dark)
	for i in 22:
		_box(rifle, Vector3(0.012, 0.008, 0.032), Vector3(-0.15 + i * 0.026, 0.071, 0), gun_dark)
	# Handguard with vents.
	_box(rifle, Vector3(0.32, 0.068, 0.062), Vector3(0.32, 0.018, 0), poly)
	for v in 5:
		_box(rifle, Vector3(0.035, 0.018, 0.064), Vector3(0.21 + v * 0.055, 0.02, 0), poly_dark)
	_box(rifle, Vector3(0.13, 0.004, 0.002), Vector3(0.36, -0.008, 0.0315), _emissive(CYAN, 2.4))
	# Barrel + muzzle brake.
	_cyl(rifle, 0.011, 0.2, Vector3(0.57, 0.02, 0), gun)
	_cyl(rifle, 0.019, 0.07, Vector3(0.7, 0.02, 0), gun_dark, true, 8)
	_box(rifle, Vector3(0.012, 0.01, 0.042), Vector3(0.69, 0.02, 0), poly_dark)
	_box(rifle, Vector3(0.012, 0.01, 0.042), Vector3(0.71, 0.02, 0), poly_dark)
	# Foregrip.
	_cyl(rifle, 0.016, 0.085, Vector3(0.35, -0.055, 0), poly_dark, false, 10)
	# Magazine (slight forward curve) + mag well.
	_box(rifle, Vector3(0.07, 0.04, 0.054), Vector3(0.07, -0.07, 0), gun_dark)
	_box(rifle, Vector3(0.06, 0.12, 0.034), Vector3(0.075, -0.145, 0), poly, Vector3(0, 0, 0.1))
	_box(rifle, Vector3(0.06, 0.09, 0.034), Vector3(0.095, -0.245, 0), poly, Vector3(0, 0, 0.24))
	# Pistol grip + trigger guard + trigger.
	_box(rifle, Vector3(0.045, 0.13, 0.04), Vector3(-0.1, -0.1, 0), poly_dark, Vector3(0, 0, -0.32))
	_box(rifle, Vector3(0.075, 0.006, 0.016), Vector3(-0.045, -0.085, 0), gun_dark)
	_box(rifle, Vector3(0.006, 0.026, 0.006), Vector3(-0.04, -0.07, 0), gun, Vector3(0, 0, -0.2))
	# Buffer tube + stock + butt pad.
	_cyl(rifle, 0.016, 0.2, Vector3(-0.25, 0.015, 0), gun_dark)
	_box(rifle, Vector3(0.17, 0.085, 0.046), Vector3(-0.37, -0.005, 0), poly)
	_box(rifle, Vector3(0.12, 0.03, 0.048), Vector3(-0.36, -0.06, 0), poly, Vector3(0, 0, 0.12))
	_box(rifle, Vector3(0.022, 0.125, 0.052), Vector3(-0.462, -0.015, 0), poly_dark)
	_box(rifle, Vector3(0.03, 0.01, 0.001), Vector3(-0.36, 0.01, 0.0235), _emissive(AMBER, 3.0))  # ammo counter
	# Holographic optic: mount, open frame, tinted window, reticle.
	_box(rifle, Vector3(0.09, 0.02, 0.036), Vector3(0.03, 0.08, 0), gun_dark)
	_box(rifle, Vector3(0.1, 0.01, 0.05), Vector3(0.03, 0.143, 0), gun)
	_box(rifle, Vector3(0.1, 0.055, 0.008), Vector3(0.03, 0.115, 0.021), gun)
	_box(rifle, Vector3(0.1, 0.055, 0.008), Vector3(0.03, 0.115, -0.021), gun)
	_box(rifle, Vector3(0.004, 0.045, 0.034), Vector3(0.07, 0.115, 0), lens)
	var dot := MeshInstance3D.new()
	var sph := SphereMesh.new()
	sph.radius = 0.0025
	sph.height = 0.005
	dot.mesh = sph
	dot.material_override = reticle
	dot.position = Vector3(0.067, 0.115, 0)
	rifle.add_child(dot)
	# Rear flip-up sight.
	_box(rifle, Vector3(0.015, 0.025, 0.02), Vector3(-0.13, 0.083, 0), gun_dark)

	rifle.rotation = Vector3(0.0, 0.0, 0.04)
	return rifle

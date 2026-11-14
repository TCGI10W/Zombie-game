class_name GunsmithOverlay
extends Control
## In-match gunsmith: a private SubViewport bench running the same
## GunsmithController as the armory, opened from the pause menu. Pauses the
## tree offline only (supply-depot pattern); edits persist to the active
## loadout and are pushed into the live viewmodel when the bench closes.

signal closed

const CYAN := Color("#00E5FF")
const AMBER := Color("#FF8A00")
const DIM := Color(0.78, 0.84, 0.9, 0.82)

var active := false
var gunsmith: GunsmithController
var _pedestal: Node3D
var _rig: Node3D
var _camera: Camera3D
var _container: SubViewportContainer
var _subvp: SubViewport
var _was_paused := false
var _hover: AudioStreamPlayer
var _confirm: AudioStreamPlayer


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false

	var dim := ColorRect.new()
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.color = Color(0.01, 0.02, 0.03, 0.72)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)

	_container = SubViewportContainer.new()
	_container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_container.stretch = true
	_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_container)
	_subvp = SubViewport.new()
	_subvp.own_world_3d = true
	_subvp.size = Vector2i(1280, 720)
	_subvp.msaa_3d = Viewport.MSAA_2X
	_container.add_child(_subvp)

	var world := Node3D.new()
	_subvp.add_child(world)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.012, 0.02, 0.03)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.35, 0.45, 0.55)
	env.ambient_light_energy = 0.5
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	var key := DirectionalLight3D.new()
	key.light_energy = 1.4
	key.rotation = Vector3(deg_to_rad(-52), deg_to_rad(24), 0)
	world.add_child(key)
	var rim := OmniLight3D.new()
	rim.light_color = CYAN
	rim.light_energy = 1.2
	rim.omni_range = 3.0
	rim.position = Vector3(-0.8, 0.5, -0.6)
	world.add_child(rim)

	_pedestal = Node3D.new()
	world.add_child(_pedestal)
	var disc := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.34
	cm.bottom_radius = 0.38
	cm.height = 0.05
	disc.mesh = cm
	disc.material_override = _mat(Color(0.03, 0.04, 0.05), 0.6, 0.5)
	disc.position = Vector3(0, -0.16, 0)
	_pedestal.add_child(disc)
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.35
	tm.outer_radius = 0.37
	ring.mesh = tm
	ring.material_override = _emissive(CYAN, 1.6)
	ring.position = Vector3(0, -0.13, 0)
	_pedestal.add_child(ring)

	_rig = Node3D.new()
	world.add_child(_rig)
	_camera = Camera3D.new()
	_camera.current = true
	_camera.fov = 40
	_rig.add_child(_camera)

	gunsmith = GunsmithController.new()
	gunsmith.name = "Gunsmith"
	add_child(gunsmith)
	gunsmith.setup(self, _pedestal, _rig, _camera, self, _container, _subvp, _ui_font(), _mono_font())
	gunsmith.show_kit_setup = false

	_hover = _sfx("res://assets/audio/hit_tick.wav")
	_confirm = _sfx("res://assets/audio/radio_beep.wav")

	var close := Button.new()
	close.text = "[ESC] CLOSE  "
	close.focus_mode = Control.FOCUS_NONE
	close.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	close.anchor_left = 1.0
	close.anchor_right = 1.0
	close.offset_left = -170.0
	close.offset_right = -24.0
	close.offset_top = 24.0
	close.offset_bottom = 56.0
	close.add_theme_font_override("font", _mono_font())
	close.add_theme_font_size_override("font_size", 13)
	close.add_theme_color_override("font_color", DIM)
	close.add_theme_color_override("font_hover_color", Color.WHITE)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.08, 0.11, 0.8)
	sb.border_color = Color(CYAN, 0.4)
	sb.set_border_width_all(1)
	for s in ["normal", "hover", "pressed", "focus"]:
		close.add_theme_stylebox_override(s, sb)
	close.pressed.connect(close_overlay)
	add_child(close)


func open() -> void:
	if active:
		return
	active = true
	visible = true
	_was_paused = get_tree().paused
	if not Net.is_online():
		get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var lo := GameState.get_active_loadout()
	gunsmith.enter_for(String(lo.get("primary", "rifle")), "primary")


func close_overlay() -> void:
	if not active:
		return
	gunsmith.exit()
	active = false
	visible = false
	var player := get_tree().get_first_node_in_group("player")
	if is_instance_valid(player):
		if GameState.is_pvp():
			if player.has_method("set_pvp_loadout"):
				player.set_pvp_loadout()
		elif player.has_method("apply_custom_loadout"):
			player.apply_custom_loadout()
	GameState.write_save()
	if not _was_paused:
		get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if get_tree().paused else Input.MOUSE_MODE_CAPTURED
	closed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if active and event.is_action_pressed("ui_cancel"):
		close_overlay()
		get_viewport().set_input_as_handled()


# ------------------------------------------------------------- shim menu API

func set_nav_visible(_on: bool) -> void:
	pass


func cancel_camera_tween() -> void:
	pass


func show_loadout_overview() -> void:
	pass


func play_hover() -> void:
	if GameState.menu_sound:
		_hover.play()


func play_confirm() -> void:
	if GameState.menu_sound:
		_confirm.play()


# ------------------------------------------------------------------- helpers

func _sfx(path: String) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.stream = load(path) as AudioStream
	p.volume_db = -8.0
	add_child(p)
	return p


func _ui_font() -> Font:
	var sans := SystemFont.new()
	sans.font_names = PackedStringArray(["Bahnschrift", "Eurostile", "Segoe UI", "Roboto", "DejaVu Sans"])
	sans.font_weight = 600
	var v := FontVariation.new()
	v.base_font = sans
	v.spacing_glyph = 2
	return v


func _mono_font() -> Font:
	var mono := SystemFont.new()
	mono.font_names = PackedStringArray(["Consolas", "Cascadia Mono", "Lucida Console", "DejaVu Sans Mono", "monospace"])
	var v := FontVariation.new()
	v.base_font = mono
	v.spacing_glyph = 1
	return v


func _mat(col: Color, metallic: float, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.metallic = metallic
	m.roughness = rough
	return m


func _emissive(col: Color, energy: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = col
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = energy
	return m
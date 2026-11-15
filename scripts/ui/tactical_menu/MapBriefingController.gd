extends Node
## 3D holographic map projection + tactical mission briefing for the armory
## main menu. Activates when the camera flies to Target_Multiplayer (the
## MULTIPLAYER / custom-games ops table). Projects MapData.holo_mesh inside
## CommandTable/HoloProjector with the holo_terrain shader, spawns objective
## pins, drives the right-hand Map Dossier card, and launches matches through
## a threaded scene load behind a diegetic uplink overlay (no frame freeze).

signal active_changed(active: bool)

const AMBER := Color("#FF8A00")
const CYAN := Color("#00E5FF")
const GLASS := Color(0.04, 0.06, 0.09, 0.82)
const TEXT := Color(0.92, 0.95, 1.0, 0.96)
const DIM := Color(0.66, 0.73, 0.8, 0.85)

const SHADER_PATH := "res://scenes/tactical_menu/holo_terrain.gdshader"
const STATIC_SFX := "res://assets/audio/holo_static.wav"
const MAP_FILES := {
	"nacht": "res://resources/maps/map_nacht.tres",
	"dockyard": "res://resources/maps/map_dockyard.tres",
	"black_site": "res://resources/maps/map_black_site.tres",
	"quarry": "res://resources/maps/map_quarry.tres",
	"substation": "res://resources/maps/map_substation.tres",
	"killhouse": "res://resources/maps/map_killhouse.tres",
	"scrapyard": "res://resources/maps/map_scrapyard.tres",
	"crossfire": "res://resources/maps/map_crossfire.tres",
	"terminal": "res://resources/maps/map_terminal.tres",
	"highway": "res://resources/maps/map_highway.tres",
	"airbase": "res://resources/maps/map_airbase.tres",
}
const CONTENT_SCALE := 0.52 # diorama metres -> table metres (fits radius 0.65)
const ROT_SPEED := 0.18 # rad/s
const MATERIALIZE_TIME := 0.22
const DOSSIER_W := 272.0
const DOSSIER_MARGIN := 48.0
const PIN_LABELS: Array[String] = ["[A]", "[B]", "[C]", "[N]", "[S]"]
const PIN_PIXEL_SIZE := 0.0018 # world metres per text pixel, after content scale
const PIN_FONT_SIZE := 44
const PIN_REF_DIST := 4.4 # camera distance the pin geometry is authored for
const PING_SFX := "res://assets/audio/radio_beep.wav"

const PagesScript := preload("res://scripts/ui/tactical_menu/tactical_pages.gd")

var menu: Control
var _projector: Node3D
var _content: Node3D
var _holo_mat: ShaderMaterial
var _maps: Dictionary = {}
var _current: MapData # locked selection (what DEPLOY launches)
var _shown: MapData # currently projected (may be a hover preview)
var _active := false
var _pins: Array[Dictionary] = []
var _previewing := false
var _random_shown := false
var _time := 0.0
var _mat_tween: Tween
var _font_ui: Font
var _font_mono: Font
var _sfx: AudioStreamPlayer
var _ping: AudioStreamPlayer

# Dossier card
var _dossier: PanelContainer
var _d_state: Label
var _d_name: Label
var _d_size: Label
var _d_blueprint: TextureRect
var _d_coords: Label
var _d_weather: Label
var _d_bars: Array[ProgressBar] = []
var _d_bar_labels: Array[Label] = []
var _d_lore: Label
var _d_mode: Label
var _d_hint: Label

# Threaded launch
var _overlay: Control
var _o_name: Label
var _o_meta: Label
var _o_lore: Label
var _o_rules: Label
var _o_bar: ProgressBar
var _o_pct: Label
var _o_status: Label
var _load_path := ""
var _load_map: MapData


func setup(owner_menu: Control, world: Node3D, hud: Control, font_ui: Font, font_mono: Font) -> void:
	menu = owner_menu
	_font_ui = font_ui
	_font_mono = font_mono
	# HoloProjector is nested under ArmorySet/CommandTable; find it by unique name
	# so the lookup survives the procedural set's node hierarchy.
	_projector = world.find_child("HoloProjector", true, false) as Node3D
	if _projector == null:
		push_error("MapBriefing: HoloProjector not found under armory world")
		return
	_content = Node3D.new()
	_content.name = "HoloContent"
	_content.visible = false
	_projector.add_child(_content)

	_holo_mat = ShaderMaterial.new()
	_holo_mat.shader = load(SHADER_PATH) as Shader
	_holo_mat.set_shader_parameter("table_center", _projector.global_position)
	_holo_mat.set_shader_parameter("table_radius", 0.65)

	for id in MAP_FILES.keys():
		var md: MapData = load(MAP_FILES[id]) as MapData
		if md:
			_maps[id] = md

	_sfx = AudioStreamPlayer.new()
	_sfx.volume_db = -9.0
	if ResourceLoader.exists(STATIC_SFX):
		_sfx.stream = load(STATIC_SFX) as AudioStream
	add_child(_sfx)
	_ping = AudioStreamPlayer.new()
	_ping.volume_db = -16.0
	if ResourceLoader.exists(PING_SFX):
		_ping.stream = load(PING_SFX) as AudioStream
	add_child(_ping)

	_build_dossier(hud)
	_build_overlay()
	menu.state_changed.connect(_on_state_changed)


func map_for(map_id: String) -> MapData:
	var id := map_id
	if id == "random":
		id = GameState.active_pvp_map
	return _maps.get(id) as MapData


func is_loading() -> bool:
	return _load_path != ""


# ------------------------------------------------------------------ activation

func _on_state_changed(s: int) -> void:
	set_active(s == menu.MenuState.MULTIPLAYER)


## The custom-games lobby draws its own panels; it hides the dossier column.
var dossier_suppressed := false


func set_dossier_suppressed(on: bool) -> void:
	dossier_suppressed = on
	if _dossier:
		_dossier.visible = _active and not on


func set_active(on: bool) -> void:
	if on == _active:
		return
	_active = on
	_dossier.visible = on and not dossier_suppressed
	if on:
		select_map(_default_map_id())
	else:
		if _mat_tween and _mat_tween.is_valid():
			_mat_tween.kill()
		_content.visible = false
		_previewing = false
	active_changed.emit(on)


func _default_map_id() -> String:
	if GameState.is_pvp():
		var m: String = GameState.pvp_map
		if m == "random":
			m = GameState.active_pvp_map
		if _maps.has(m):
			return m
	return "nacht"


## The locked selection: what DEPLOY will actually launch.
func locked_map() -> MapData:
	return _current


func locked_id() -> String:
	if GameState.is_pvp() and GameState.pvp_map == "random":
		return "random"
	return _current.map_id if _current else ""


## Hover preview. Projects the hovered arena and drives the dossier from the
## SAME MapData, so the table and the card can never disagree.
func preview_map(map_id: String) -> void:
	if not _active:
		return
	var md := map_for(map_id)
	if md == null:
		return
	_random_shown = map_id == "random"
	_previewing = md != _current or _random_shown
	if md != _shown:
		_project(md)
		_radar_ping()
	else:
		_update_dossier(md)


## Mouse left the card: fall back to whatever is locked in.
func clear_preview() -> void:
	if not _active or _current == null:
		return
	_previewing = false
	_random_shown = false
	if _shown != _current:
		_project(_current)
	else:
		_update_dossier(_current)


## Click / tab selection: locks the map that DEPLOY will launch.
func select_map(map_id: String) -> void:
	var md := map_for(map_id)
	if md == null:
		return
	_current = md
	_random_shown = map_id == "random"
	_previewing = false
	if _active and md != _shown:
		_project(md)
	elif _active:
		_update_dossier(md)


func _radar_ping() -> void:
	if _ping.stream and bool(GameState.get("menu_sound")):
		_ping.pitch_scale = randf_range(1.35, 1.55)
		_ping.play()


# ------------------------------------------------------------------ hologram

func _project(md: MapData) -> void:
	_shown = md
	if _mat_tween and _mat_tween.is_valid():
		_mat_tween.kill()
	for c in _content.get_children():
		_content.remove_child(c)
		c.queue_free()
	_pins.clear()

	var mi := MeshInstance3D.new()
	mi.name = "Terrain"
	mi.mesh = md.holo_mesh
	mi.material_override = _holo_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_content.add_child(mi)
	_spawn_pins(md)

	_content.visible = true
	_content.scale = Vector3(CONTENT_SCALE, 0.0, CONTENT_SCALE)
	# Tween the full scale Vector3, not "scale:y": a zero y-column makes the basis
	# singular, and the per-frame rotate_y below would otherwise collapse it to zero.
	_mat_tween = create_tween()
	_mat_tween.tween_property(_content, "scale", Vector3(CONTENT_SCALE, CONTENT_SCALE, CONTENT_SCALE), MATERIALIZE_TIME) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	if _sfx.stream and bool(GameState.get("menu_sound")):
		_sfx.pitch_scale = randf_range(0.95, 1.05)
		_sfx.play()
	_update_dossier(md)


func _spawn_pins(md: MapData) -> void:
	for i in mini(PIN_LABELS.size(), md.objective_points.size()):
		var is_spawn := i >= 3
		var col := AMBER if is_spawn else CYAN
		var pin := Node3D.new()
		pin.name = "Pin%d" % i
		pin.position = md.objective_points[i]
		var glow := _pin_mat(col)

		var stem := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.014
		cm.bottom_radius = 0.014
		cm.height = 0.20
		cm.radial_segments = 6
		stem.mesh = cm
		stem.material_override = glow
		stem.position.y = 0.10
		stem.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		pin.add_child(stem)

		var head := MeshInstance3D.new()
		if is_spawn:
			var tm := TorusMesh.new()
			tm.inner_radius = 0.030
			tm.outer_radius = 0.048
			tm.rings = 16
			tm.ring_segments = 6
			head.mesh = tm
			head.rotation = Vector3(PI * 0.5, 0, 0)
		else:
			var bm := BoxMesh.new()
			bm.size = Vector3(0.062, 0.062, 0.062)
			head.mesh = bm
			head.rotation = Vector3(0, 0, PI * 0.25)
		head.material_override = glow
		head.position.y = 0.215
		head.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		pin.add_child(head)

		var lbl := Label3D.new()
		lbl.text = PIN_LABELS[i]
		# _content is scaled, so divide it back out to hit the intended
		# world-space pixel size no matter how the diorama is scaled.
		lbl.pixel_size = PIN_PIXEL_SIZE / CONTENT_SCALE
		lbl.font_size = PIN_FONT_SIZE
		lbl.outline_size = 10
		lbl.outline_modulate = Color(0.01, 0.03, 0.05, 0.9)
		lbl.font = _font_mono
		lbl.modulate = col.lightened(0.25)
		lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lbl.no_depth_test = false
		lbl.fixed_size = false
		lbl.position.y = 0.30
		pin.add_child(lbl)

		_content.add_child(pin)
		_pins.append({"node": pin, "label": lbl, "mat": glow, "base_y": pin.position.y, "alpha": 0.0})


func _pin_mat(col: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_color = Color(col, 0.85)
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = 1.8
	return m


func _process(delta: float) -> void:
	_time += delta
	if _active and _content.visible:
		_content.rotate_y(ROT_SPEED * delta)
		_update_pins(delta)
	if _load_path != "":
		_poll_load()


## Pins bob, hold a roughly constant screen size, and dissolve whenever they
## would draw over a glass panel — the hologram never fights the UI for space.
func _update_pins(delta: float) -> void:
	var cam: Camera3D = menu.call("ops_camera") as Camera3D
	var rects: Array[Rect2] = []
	if cam:
		rects = menu.call("ui_occluder_rects")
	var k := clampf(delta * 9.0, 0.0, 1.0)
	for i in _pins.size():
		var p: Dictionary = _pins[i]
		var node: Node3D = p["node"]
		var lbl: Label3D = p["label"]
		node.position.y = float(p["base_y"]) + sin(_time * 2.0 + i * 1.3) * 0.02
		var want := 1.0
		if cam == null:
			want = 0.0
		else:
			var gp: Vector3 = lbl.global_position
			if cam.is_position_behind(gp):
				want = 0.0
			else:
				var sp: Vector2 = cam.unproject_position(gp)
				for r in rects:
					if r.grow(10.0).has_point(sp):
						want = 0.0
						break
				node.scale = Vector3.ONE * clampf(cam.global_position.distance_to(gp) / PIN_REF_DIST, 0.9, 1.18)
		p["alpha"] = lerpf(float(p["alpha"]), want, k)
		var a: float = p["alpha"]
		node.visible = a > 0.02
		lbl.modulate.a = a
		var m: StandardMaterial3D = p["mat"]
		m.albedo_color.a = 0.85 * a
		m.emission_energy_multiplier = 1.8 * a


# ------------------------------------------------------------------ dossier

func _build_dossier(hud: Control) -> void:
	_dossier = PanelContainer.new()
	_dossier.name = "MapDossier"
	var sb := StyleBoxFlat.new()
	sb.bg_color = GLASS
	sb.border_color = Color(CYAN, 0.55)
	sb.border_width_left = 3
	sb.border_width_top = 1
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	_dossier.add_theme_stylebox_override("panel", sb)
	_dossier.anchor_left = 1.0
	_dossier.anchor_right = 1.0
	_dossier.anchor_top = 0.0
	_dossier.anchor_bottom = 1.0
	_dossier.offset_left = -(DOSSIER_W + DOSSIER_MARGIN)
	_dossier.offset_right = -DOSSIER_MARGIN
	_dossier.offset_top = 150.0
	_dossier.offset_bottom = -124.0
	_dossier.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_dossier.grow_vertical = Control.GROW_DIRECTION_BOTH
	_dossier.visible = false
	hud.add_child(_dossier)
	hud.move_child(_dossier, hud.get_node("HUD_PostFX").get_index())

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_dossier.add_child(scroll)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 6)
	scroll.add_child(v)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	v.add_child(head)
	var ht := _tag("// MAP DOSSIER", Color(CYAN, 0.75))
	ht.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(ht)
	_d_state = _label("LOCKED", 11, AMBER)
	head.add_child(_d_state)
	_d_name = _label("", 19, AMBER, false)
	_d_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_d_name.custom_minimum_size = Vector2(DOSSIER_W - 32.0, 0)
	v.add_child(_d_name)
	_d_size = _label("", 11, CYAN)
	_d_size.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_d_size.custom_minimum_size = Vector2(DOSSIER_W - 32.0, 0)
	v.add_child(_d_size)
	_d_blueprint = TextureRect.new()
	_d_blueprint.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_d_blueprint.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_d_blueprint.custom_minimum_size = Vector2(0, 150)
	_d_blueprint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(_d_blueprint)
	_d_coords = _label("", 11, CYAN)
	_d_coords.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_d_coords.custom_minimum_size = Vector2(DOSSIER_W - 32.0, 0)
	v.add_child(_d_coords)
	_d_weather = _label("", 11, DIM)
	_d_weather.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_d_weather.custom_minimum_size = Vector2(DOSSIER_W - 32.0, 0)
	v.add_child(_d_weather)

	var rule := ColorRect.new()
	rule.custom_minimum_size = Vector2(0, 1)
	rule.color = Color(CYAN, 0.25)
	v.add_child(rule)
	v.add_child(_tag("ENGAGEMENT PROFILE", Color(CYAN, 0.75)))
	var names: Array[String] = ["CQB", "MID", "LONG"]
	for i in 3:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		v.add_child(row)
		var cap := _label(names[i], 11, DIM)
		cap.custom_minimum_size = Vector2(38, 0)
		row.add_child(cap)
		var bar := ProgressBar.new()
		bar.max_value = 100.0
		bar.show_percentage = false
		bar.custom_minimum_size = Vector2(0, 8)
		bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var bg := StyleBoxFlat.new()
		bg.bg_color = Color(1, 1, 1, 0.06)
		var fill := StyleBoxFlat.new()
		fill.bg_color = CYAN if i < 2 else AMBER
		bar.add_theme_stylebox_override("background", bg)
		bar.add_theme_stylebox_override("fill", fill)
		row.add_child(bar)
		var pct := _label("", 11, TEXT)
		pct.custom_minimum_size = Vector2(34, 0)
		pct.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(pct)
		_d_bars.append(bar)
		_d_bar_labels.append(pct)

	v.add_child(_tag("TACTICAL NOTES", Color(CYAN, 0.75)))
	_d_lore = _label("", 11, DIM)
	_d_lore.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_d_lore.custom_minimum_size = Vector2(DOSSIER_W - 32.0, 0)
	v.add_child(_d_lore)
	_d_mode = _label("", 11, AMBER)
	_d_mode.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_d_mode.custom_minimum_size = Vector2(DOSSIER_W - 32.0, 0)
	v.add_child(_d_mode)
	_d_hint = _tag("HOVER TO PROJECT · CLICK TO LOCK", Color(CYAN, 0.85))
	_d_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_d_hint.custom_minimum_size = Vector2(DOSSIER_W - 32.0, 0)
	v.add_child(_d_hint)
	_style_scroll(scroll)


func _style_scroll(scroll: ScrollContainer) -> void:
	var sb := scroll.get_v_scroll_bar()
	sb.custom_minimum_size = Vector2(8, 0)
	var track := StyleBoxFlat.new()
	track.bg_color = Color(CYAN, 0.07)
	track.content_margin_left = 2
	track.content_margin_right = 2
	var grab := StyleBoxFlat.new()
	grab.bg_color = Color(CYAN, 0.45)
	grab.corner_radius_top_left = 2
	grab.corner_radius_top_right = 2
	grab.corner_radius_bottom_left = 2
	grab.corner_radius_bottom_right = 2
	grab.content_margin_left = 6
	grab.content_margin_right = 6
	var hot := grab.duplicate() as StyleBoxFlat
	hot.bg_color = AMBER
	sb.add_theme_stylebox_override("scroll", track)
	sb.add_theme_stylebox_override("grabber", grab)
	sb.add_theme_stylebox_override("grabber_highlight", hot)
	sb.add_theme_stylebox_override("grabber_pressed", hot)


func _update_dossier(md: MapData) -> void:
	var info: Dictionary = GameState.PVP_MAPS.get(md.map_id, {})
	_d_state.text = "PREVIEW" if _previewing else "LOCKED"
	_d_state.add_theme_color_override("font_color", CYAN if _previewing else AMBER)
	_d_name.text = ("RANDOM // %s" % md.map_name) if _random_shown else md.map_name
	_d_size.text = String(info.get("tag", "STANDARD ARENA"))
	_d_blueprint.texture = md.minimap_blueprint
	_d_coords.text = md.location_coords
	_d_weather.text = md.weather_time
	var prof: Vector3 = md.engagement_profile
	var vals: Array[float] = [prof.x, prof.y, prof.z]
	for i in 3:
		_d_bars[i].value = vals[i]
		_d_bar_labels[i].text = "%d%%" % int(vals[i])
	_d_lore.text = md.lore
	_d_mode.text = _mode_rules()
	_d_hint.text = "PREVIEWING — RELEASE TO RETURN TO LOCKED ARENA" if _previewing else "HOVER TO PROJECT · CLICK TO LOCK"
	_d_hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.95) if _previewing else Color(CYAN, 0.85))
	var sb := _dossier.get_theme_stylebox("panel") as StyleBoxFlat
	if sb:
		sb.border_color = Color(CYAN, 0.75) if _previewing else Color(AMBER, 0.8)


func _mode_rules() -> String:
	if GameState.is_pvp():
		var md: Dictionary = GameState.PVP_MODES.get(GameState.pvp_mode, {})
		var structure: String = "FREE-FOR-ALL" if GameState.pvp_is_ffa() else "%d SQUADS" % GameState.pvp_team_count()
		return "%s // %dP // %s // %s" % [String(md.get("name", "PVP")), GameState.pvp_player_cap, structure, String(GameState.pvp_bot_profile()["label"])]
	var pm: Dictionary = PagesScript.PVE_MODES.get(GameState.game_mode, PagesScript.PVE_MODES["casual"])
	return "%s // %s // %s" % [String(pm["name"]), GameState.active_diff_name(), String(pm["desc"])]


# ------------------------------------------------------------------ threaded launch

## Diegetic match launch: the hologram keeps spinning behind the uplink
## overlay while the gameplay scene streams in on a background thread.
## Shared run reset so the campaign uplink and the PvP staging lobby commit
## a match through exactly the same state transition.
func prepare_run(map_data: MapData) -> void:
	if GameState.is_pvp():
		GameState.pvp_map = map_data.map_id
		GameState.active_pvp_map = map_data.map_id
	GameState.reset_run()
	GameState.run_id = GameState.new_run_id()
	GameState.pending_resume = false
	GameState.late_join = false
	GameState.write_save()


func launch_match(map_data: MapData) -> void:
	if map_data == null or _load_path != "":
		return
	if Net.is_online():
		# The host's RPC scene-change drives every machine; keep that path.
		if Net.is_host():
			Net.sync_match_config()
			Net.start_game(false)
		return
	prepare_run(map_data)
	_load_map = map_data
	_load_path = map_data.scene_path
	var err := ResourceLoader.load_threaded_request(_load_path)
	if err != OK:
		_load_path = ""
		menu.call("fade_to", map_data.scene_path, "DEPLOYING TO %s" % map_data.map_name)
		return
	menu.set("_leaving", true) # lock nav input while committing
	_show_overlay(map_data)


func _show_overlay(md: MapData) -> void:
	_o_name.text = md.map_name
	_o_meta.text = "%s\n%s" % [md.location_coords, md.weather_time]
	_o_lore.text = md.lore
	_o_rules.text = _mode_rules()
	_o_bar.value = 0.0
	_o_pct.text = "000%"
	_o_status.text = "ESTABLISHING SECURE UPLINK..."
	_overlay.visible = true
	_overlay.modulate.a = 0.0
	var t := create_tween()
	t.tween_property(_overlay, "modulate:a", 1.0, 0.22)


func _poll_load() -> void:
	var prog: Array = []
	var st := ResourceLoader.load_threaded_get_status(_load_path, prog)
	match st:
		ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			_set_load_progress(float(prog[0]) if prog.size() > 0 else 0.0)
		ResourceLoader.THREAD_LOAD_LOADED:
			var ps: PackedScene = ResourceLoader.load_threaded_get(_load_path) as PackedScene
			_load_path = ""
			_set_load_progress(1.0)
			if ps:
				get_tree().change_scene_to_packed(ps)
			else:
				_load_failed("PAYLOAD CORRUPT — RETURNING TO OPS TABLE")
		ResourceLoader.THREAD_LOAD_FAILED, ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			_load_failed("UPLINK FAILED — RESOURCE UNAVAILABLE")


func _set_load_progress(p: float) -> void:
	var pct := clampf(p, 0.0, 1.0)
	_o_bar.value = pct * 100.0
	_o_pct.text = "%03d%%" % int(pct * 100.0)
	if pct < 0.25:
		_o_status.text = "ESTABLISHING SECURE UPLINK..."
	elif pct < 0.6:
		_o_status.text = "STREAMING TERRAIN GEOMETRY..."
	elif pct < 0.9:
		_o_status.text = "BAKING NAVIGATION MESH..."
	else:
		_o_status.text = "SYNCING SQUAD TELEMETRY..."


func _load_failed(msg: String) -> void:
	_load_path = ""
	_o_status.text = msg
	_o_status.add_theme_color_override("font_color", Color(1.0, 0.27, 0.22))
	menu.set("_leaving", false)
	var t := create_tween()
	t.tween_interval(1.6)
	t.tween_callback(func() -> void: _overlay.visible = false)


func _build_overlay() -> void:
	_overlay = Control.new()
	_overlay.name = "UplinkOverlay"
	_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_overlay.visible = false
	menu.add_child(_overlay)
	var bg := ColorRect.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.color = Color(0.012, 0.022, 0.04, 0.72) # hologram stays visible behind
	_overlay.add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay.add_child(center)
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.03, 0.05, 0.08, 0.92)
	sb.border_color = AMBER
	sb.border_width_left = 4
	sb.border_width_top = 1
	sb.border_width_right = 1
	sb.border_width_bottom = 1
	sb.content_margin_left = 26
	sb.content_margin_right = 26
	sb.content_margin_top = 18
	sb.content_margin_bottom = 18
	panel.add_theme_stylebox_override("panel", sb)
	panel.custom_minimum_size = Vector2(640, 0)
	center.add_child(panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	panel.add_child(v)

	v.add_child(_tag("// TACTICAL UPLINK  ·  OPERATION LOADING", Color(CYAN, 0.8)))
	_o_name = _label("", 30, AMBER, false)
	v.add_child(_o_name)
	_o_meta = _label("", 13, DIM)
	v.add_child(_o_meta)
	var rule := ColorRect.new()
	rule.custom_minimum_size = Vector2(0, 1)
	rule.color = Color(CYAN, 0.25)
	v.add_child(rule)
	_o_lore = _label("", 14, TEXT)
	_o_lore.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_o_lore.custom_minimum_size = Vector2(588, 0)
	v.add_child(_o_lore)
	_o_rules = _label("", 13, CYAN)
	_o_rules.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_o_rules.custom_minimum_size = Vector2(588, 0)
	v.add_child(_o_rules)

	var bar_row := HBoxContainer.new()
	bar_row.add_theme_constant_override("separation", 12)
	v.add_child(bar_row)
	_o_bar = ProgressBar.new()
	_o_bar.max_value = 100.0
	_o_bar.show_percentage = false
	_o_bar.custom_minimum_size = Vector2(0, 14)
	_o_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_o_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var bg2 := StyleBoxFlat.new()
	bg2.bg_color = Color(1, 1, 1, 0.07)
	bg2.border_color = Color(CYAN, 0.4)
	bg2.set_border_width_all(1)
	var fill2 := StyleBoxFlat.new()
	fill2.bg_color = CYAN
	_o_bar.add_theme_stylebox_override("background", bg2)
	_o_bar.add_theme_stylebox_override("fill", fill2)
	bar_row.add_child(_o_bar)
	_o_pct = _label("000%", 16, AMBER)
	bar_row.add_child(_o_pct)
	_o_status = _label("", 12, DIM)
	v.add_child(_o_status)


# ------------------------------------------------------------------ widgets

func _label(text: String, size: int, col: Color, ui_font: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", _font_ui if ui_font else _font_mono)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	return l


func _tag(text: String, col: Color) -> Label:
	return _label(text, 12, col)
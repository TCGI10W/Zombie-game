class_name ArenaCard
extends Button
## One arena in the ops table's 2-column visual grid. Hovering previews the
## arena on the holographic table and in the Map Dossier; clicking locks it
## in for deployment. The card never owns the selection itself — it mirrors
## whatever the briefing controller reports back.

signal preview_requested(map_id: String)
signal preview_ended(map_id: String)
signal lock_requested(map_id: String)

const AMBER := Color("#FF8A00")
const CYAN := Color("#00E5FF")
const TEXT := Color(0.92, 0.95, 1.0, 0.96)
const DIM := Color(0.66, 0.73, 0.8, 0.85)
const SCREEN_BG := Color(0.015, 0.10, 0.12, 1.0)

const CARD_H := 96.0
const THUMB_H := 54.0

var map_id: String = ""
var locked := false
var previewing := false

var _thumb: TextureRect
var _name: Label
var _tag: Label
var _badge: Label
var _scan: ColorRect
var _tween: Tween


func setup(id: String, title: String, size_tag: String, blueprint: Texture2D, font_ui: Font, font_mono: Font) -> void:
	map_id = id
	name = "Arena_" + id
	text = ""
	focus_mode = Control.FOCUS_ALL
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	clip_contents = true
	custom_minimum_size = Vector2(0, CARD_H)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var body := VBoxContainer.new()
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.set_anchors_preset(Control.PRESET_FULL_RECT)
	body.offset_left = 6.0
	body.offset_right = -6.0
	body.offset_top = 5.0
	body.offset_bottom = -5.0
	body.add_theme_constant_override("separation", 2)
	add_child(body)

	var screen := ColorRect.new()
	screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	screen.color = SCREEN_BG
	screen.custom_minimum_size = Vector2(0, THUMB_H)
	screen.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(screen)

	_thumb = TextureRect.new()
	_thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_thumb.set_anchors_preset(Control.PRESET_FULL_RECT)
	_thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_thumb.texture = blueprint
	screen.add_child(_thumb)

	_scan = ColorRect.new()
	_scan.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scan.color = Color(CYAN, 0.0)
	_scan.set_anchors_preset(Control.PRESET_FULL_RECT)
	screen.add_child(_scan)

	_badge = Label.new()
	_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_badge.text = "[LOCKED]"
	_badge.add_theme_font_override("font", font_mono)
	_badge.add_theme_font_size_override("font_size", 9)
	_badge.add_theme_color_override("font_color", Color(0.04, 0.03, 0.01))
	_badge.add_theme_stylebox_override("normal", _badge_box())
	_badge.anchor_left = 1.0
	_badge.anchor_right = 1.0
	_badge.offset_left = -60.0
	_badge.offset_right = -3.0
	_badge.offset_top = 3.0
	_badge.offset_bottom = 17.0
	_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_badge.visible = false
	screen.add_child(_badge)

	_name = Label.new()
	_name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_name.text = title
	var name_font := _card_font(font_ui)
	_name.add_theme_font_override("font", name_font)
	_name.add_theme_font_size_override("font_size", _fit(name_font, title, 146.0, 12, 8))
	_name.add_theme_color_override("font_color", TEXT)
	_name.clip_text = false
	_name.autowrap_mode = TextServer.AUTOWRAP_OFF
	body.add_child(_name)

	_tag = Label.new()
	_tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tag.text = size_tag
	_tag.add_theme_font_override("font", font_mono)
	_tag.add_theme_font_size_override("font_size", 9)
	_tag.add_theme_color_override("font_color", DIM)
	body.add_child(_tag)

	mouse_entered.connect(func() -> void: preview_requested.emit(map_id))
	mouse_exited.connect(func() -> void: preview_ended.emit(map_id))
	focus_entered.connect(func() -> void: preview_requested.emit(map_id))
	focus_exited.connect(func() -> void: preview_ended.emit(map_id))
	pressed.connect(func() -> void: lock_requested.emit(map_id))
	_apply_style(false)


func _badge_box() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = AMBER
	sb.content_margin_left = 3
	sb.content_margin_right = 3
	return sb


## Card names carry tighter tracking than the rest of the HUD so long arena
## names such as CLASSIFIED // RANDOM still fit a half-width column whole.
func _card_font(base: Font) -> Font:
	var fv := FontVariation.new()
	fv.base_font = base
	fv.spacing_glyph = 1
	return fv


func _fit(font: Font, text: String, avail: float, start: int, minimum: int) -> int:
	var s := start
	while s > minimum and font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, s).x > avail:
		s -= 1
	return s


func set_locked(on: bool) -> void:
	if locked == on:
		return
	locked = on
	_badge.visible = on
	_apply_style(is_hovered())
	if on:
		_pulse()


func set_previewing(on: bool) -> void:
	if previewing == on:
		return
	previewing = on
	_apply_style(is_hovered())


func _notification(what: int) -> void:
	if _scan == null:
		return
	if what == NOTIFICATION_MOUSE_ENTER or what == NOTIFICATION_MOUSE_EXIT:
		_apply_style(what == NOTIFICATION_MOUSE_ENTER)


func _apply_style(hot: bool) -> void:
	var edge := AMBER if locked else (CYAN if hot or previewing else Color(CYAN, 0.24))
	var bg := Color(AMBER, 0.13) if locked else (Color(CYAN, 0.09) if hot or previewing else Color(0.05, 0.07, 0.10, 0.72))
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = edge
	sb.set_border_width_all(2 if locked or hot or previewing else 1)
	sb.content_margin_left = 0
	sb.content_margin_right = 0
	sb.content_margin_top = 0
	sb.content_margin_bottom = 0
	for s: String in ["normal", "hover", "pressed", "focus", "hover_pressed"]:
		add_theme_stylebox_override(s, sb)
	var disabled := StyleBoxFlat.new()
	disabled.bg_color = Color(0.04, 0.05, 0.07, 0.6)
	disabled.border_color = Color(1, 1, 1, 0.07)
	disabled.set_border_width_all(1)
	add_theme_stylebox_override("disabled", disabled)
	_name.add_theme_color_override("font_color", Color.WHITE if locked or hot else TEXT)
	_tag.add_theme_color_override("font_color", AMBER if locked else (CYAN if hot or previewing else DIM))
	_thumb.modulate = Color(1, 1, 1, 1) if locked or hot else Color(0.72, 0.78, 0.84, 1)
	_scan.color = Color(CYAN, 0.10) if hot and not locked else Color(AMBER, 0.06) if locked else Color(CYAN, 0.0)


## Amber sweep across the blueprint the moment the arena is locked in.
func _pulse() -> void:
	if _tween and _tween.is_valid():
		_tween.kill()
	_scan.color = Color(AMBER, 0.42)
	_tween = create_tween()
	_tween.tween_property(_scan, "color", Color(AMBER, 0.06), 0.42) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
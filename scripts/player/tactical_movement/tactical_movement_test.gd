extends Node3D
## Test range for TacticalPlayerMovement: shows state/speed, Esc frees the mouse.

@onready var player := $Player as TacticalPlayerMovement
var _label: Label


func _ready() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	_label = Label.new()
	_label.position = Vector2(16, 16)
	_label.add_theme_font_size_override("font_size", 20)
	layer.add_child(_label)


func _process(_delta: float) -> void:
	_label.text = "%s   %.2f m/s   FOV %.1f   tac ready: %s\nWASD move, Shift sprint (double-tap = tac sprint), C/Ctrl crouch/slide, Space jump/slide-cancel, Esc mouse" % [
		player.get_state_name(), player.get_horizontal_speed(), player.camera.fov,
		"yes" if player.is_tac_sprint_ready() else "no"]


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and (event as InputEventKey).pressed and (event as InputEventKey).physical_keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

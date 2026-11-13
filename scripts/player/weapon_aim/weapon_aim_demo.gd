extends CharacterBody3D
## Minimal player for weapon_aim_test.tscn: WASD, Space jump, C crouch,
## mouse look, LMB fire (600 rpm), RMB aim, Shift hold breath, Esc frees mouse.

@export var mouse_sensitivity: float = 0.0025
@export var move_speed: float = 5.0
@export var fire_rate_rpm: float = 600.0

var is_crouching: bool = false

@onready var cam: Camera3D = $MainCamera
@onready var aim: WeaponAimController = $MainCamera/WeaponHolder
@onready var hud: Label = $HUD/Info
@onready var tracer: MeshInstance3D = get_node_or_null("../ShotMarker") as MeshInstance3D

var _fire_cooldown: float = 0.0


func _ready() -> void:
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var m: InputEventMouseMotion = event as InputEventMouseMotion
		var s: float = mouse_sensitivity * aim.get_look_sensitivity_multiplier()
		rotate_y(-m.relative.x * s)
		cam.rotation.x = clampf(cam.rotation.x - m.relative.y * s, deg_to_rad(-89.0), deg_to_rad(89.0))
	elif event is InputEventKey and (event as InputEventKey).pressed and (event as InputEventKey).keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _physics_process(delta: float) -> void:
	is_crouching = Input.is_key_pressed(KEY_C)
	var input: Vector2 = Vector2(
		float(Input.is_key_pressed(KEY_D)) - float(Input.is_key_pressed(KEY_A)),
		float(Input.is_key_pressed(KEY_S)) - float(Input.is_key_pressed(KEY_W))).limit_length(1.0)
	var speed: float = move_speed * (0.5 if is_crouching else 1.0)
	var dir: Vector3 = global_basis * Vector3(input.x, 0.0, input.y)
	velocity.x = dir.x * speed
	velocity.z = dir.z * speed
	if is_on_floor():
		if Input.is_key_pressed(KEY_SPACE):
			velocity.y = 4.5
	else:
		velocity.y -= 9.8 * delta
	move_and_slide()


func _process(delta: float) -> void:
	_fire_cooldown -= delta
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and _fire_cooldown <= 0.0:
		_fire_cooldown = 60.0 / fire_rate_rpm
		aim.fire()
		var dir: Vector3 = aim.get_accurate_shot_direction()
		var q: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
			cam.global_position, cam.global_position + dir * 100.0)
		q.exclude = [get_rid()]
		var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(q)
		if not hit.is_empty() and tracer != null:
			tracer.global_position = hit["position"] as Vector3
	hud.text = "spread %.2f deg | ADS %.2f | breath %.1fs | shot %d\nWASD move, C crouch, Space jump, RMB aim, Shift hold breath, LMB fire" % [
		aim.current_spread_deg, aim.ads_weight, aim.breath_remaining, aim.shot_index]

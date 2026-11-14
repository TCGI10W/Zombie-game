extends Node3D
## Small firing range for the combat/ballistics module.
## Lanes (shooter faces -Z):
##   x=-6  open lane, dummy at 15 m (hitscan)
##   x=-2  wood wall (0.25) at 8 m, dummy behind at 12 m
##   x= 2  concrete wall (1.0) at 8 m, dummy behind at 12 m
##   x= 6  sheet metal (0.65) at 8 m, dummy behind at 12 m
##   x=10  long lane, dummy at 100 m (projectile + drop)
## Controls: mouse look (RMB capture), LMB fire, F = incoming fire, H = toggle low health, R = reset.

const LANE_OPEN_X: float = -6.0
const LANE_WOOD_X: float = -2.0
const LANE_CONCRETE_X: float = 2.0
const LANE_METAL_X: float = 6.0
const LANE_LONG_X: float = 10.0
const CHEST_Y: float = 1.35

var manager: BallisticsManager = null
var hud: CombatHUDFeedback = null
var camera: Camera3D = null
var targets: Dictionary = {}
var walls: Dictionary = {}

var _low_health: bool = false
var _yaw: float = 0.0
var _pitch: float = 0.0


func _ready() -> void:
	_build_environment()
	manager = BallisticsManager.new()
	manager.name = "BallisticsManager"
	add_child(manager)

	camera = Camera3D.new()
	camera.name = "Camera"
	camera.position = Vector3(0, 1.6, 2.0)
	camera.current = true
	add_child(camera)

	var layer := CanvasLayer.new()
	layer.name = "HUD"
	add_child(layer)
	hud = CombatHUDFeedback.new()
	hud.name = "CombatHUDFeedback"
	layer.add_child(hud)
	hud.camera_path = hud.get_path_to(camera)
	hud.connect_to_ballistics(manager)

	var help := Label.new()
	help.text = "RMB: capture mouse   LMB: fire   F: incoming fire   H: low health   R: reset"
	help.position = Vector2(16, 12)
	layer.add_child(help)

	targets["open"] = _make_target(Vector3(LANE_OPEN_X, 0, -15))
	targets["wood"] = _make_target(Vector3(LANE_WOOD_X, 0, -12))
	targets["concrete"] = _make_target(Vector3(LANE_CONCRETE_X, 0, -12))
	targets["metal"] = _make_target(Vector3(LANE_METAL_X, 0, -12))
	targets["long"] = _make_target(Vector3(LANE_LONG_X, 0, -100))
	walls["wood"] = _make_wall(Vector3(LANE_WOOD_X, 1.2, -8), 0.12, BallisticsManager.RESISTANCE_WOOD, Color(0.55, 0.38, 0.22))
	walls["concrete"] = _make_wall(Vector3(LANE_CONCRETE_X, 1.2, -8), 0.3, BallisticsManager.RESISTANCE_CONCRETE, Color(0.55, 0.55, 0.53))
	walls["metal"] = _make_wall(Vector3(LANE_METAL_X, 1.2, -8), 0.03, BallisticsManager.RESISTANCE_SHEET_METAL, Color(0.42, 0.47, 0.5))


func get_health(key: String) -> HealthComponent:
	var t: Node3D = targets.get(key) as Node3D
	if t == null:
		return null
	return t.get_node("Health") as HealthComponent


func get_hitbox(key: String, part: String) -> HitboxComponent:
	var t: Node3D = targets.get(key) as Node3D
	return t.get_node("Skeleton/%s/Hitbox" % part) as HitboxComponent


func reset_targets() -> void:
	for k in targets:
		var t: Node3D = targets[k]
		t.rotation = Vector3.ZERO
		(t.get_node("Health") as HealthComponent).revive()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			manager.fire(camera.global_position, -camera.global_transform.basis.z, 34.0, 0.75)
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var mm := event as InputEventMouseMotion
		_yaw -= mm.relative.x * 0.003
		_pitch = clampf(_pitch - mm.relative.y * 0.003, -1.3, 1.3)
		camera.rotation = Vector3(_pitch, _yaw, 0)
	elif event is InputEventKey and event.pressed and not event.is_echo():
		var k := event as InputEventKey
		match k.keycode:
			KEY_F:
				var side: float = randf_range(-PI, PI)
				hud.register_incoming_fire(camera.global_position + Vector3(sin(side), 0, cos(side)) * 20.0)
			KEY_H:
				_low_health = not _low_health
				hud.set_health_ratio(0.18 if _low_health else 1.0)
			KEY_R:
				reset_targets()
			KEY_ESCAPE:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


# ----------------------------------------------------------------- builders

func _build_environment() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.12, 0.13, 0.15)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.5, 0.5, 0.55)
	env.environment = e
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.9, 0.5, 0)
	add_child(sun)

	var floor_body := StaticBody3D.new()
	floor_body.name = "Floor"
	var fs := CollisionShape3D.new()
	var fb := BoxShape3D.new()
	fb.size = Vector3(40, 0.2, 140)
	fs.shape = fb
	floor_body.add_child(fs)
	floor_body.position = Vector3(2, -0.1, -55)
	floor_body.add_child(_box_mesh(fb.size, Color(0.22, 0.23, 0.22)))
	add_child(floor_body)


func _make_wall(pos: Vector3, thickness: float, resistance: float, col: Color) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.set_meta(BallisticsManager.META_RESISTANCE, resistance)
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(2.2, 2.4, thickness)
	cs.shape = box
	body.add_child(cs)
	body.add_child(_box_mesh(box.size, col))
	body.position = pos
	add_child(body)
	return body


func _make_target(pos: Vector3) -> Node3D:
	var root := Node3D.new()
	root.name = "Target_%d_%d" % [int(pos.x), int(-pos.z)]
	root.position = pos
	add_child(root)

	var hc := HealthComponent.new()
	hc.name = "Health"
	hc.max_health = 100.0
	root.add_child(hc)
	hc.died.connect(func(_hs: bool, _p: Vector3, impulse: Vector3) -> void:
		var tw: Tween = root.create_tween()
		var tip: Vector3 = Vector3(-impulse.z, 0, impulse.x).normalized() * -1.4
		tw.tween_property(root, "rotation", tip, 0.35).set_trans(Tween.TRANS_QUAD)
		tw.tween_interval(1.5)
		tw.tween_callback(func() -> void:
			root.rotation = Vector3.ZERO
			hc.revive()))

	var sk := Skeleton3D.new()
	sk.name = "Skeleton"
	root.add_child(sk)
	var pelvis: int = _add_bone(sk, "pelvis", -1, Vector3(0, 1.0, 0))
	var spine: int = _add_bone(sk, "spine", pelvis, Vector3(0, 0.35, 0))
	_add_bone(sk, "head", spine, Vector3(0, 0.35, 0))
	_add_bone(sk, "thigh_l", pelvis, Vector3(0.12, -0.45, 0))
	_add_bone(sk, "thigh_r", pelvis, Vector3(-0.12, -0.45, 0))
	_add_bone(sk, "arm_l", spine, Vector3(0.33, 0.0, 0))
	_add_bone(sk, "arm_r", spine, Vector3(-0.33, 0.0, 0))
	sk.reset_bone_poses()

	var skin := Color(0.85, 0.5, 0.25)
	_attach_hitbox(sk, "head", HitboxComponent.HitZone.HEAD, _sphere(0.13), Color(0.9, 0.35, 0.2))
	_attach_hitbox(sk, "spine", HitboxComponent.HitZone.UPPER_TORSO, _box(Vector3(0.5, 0.4, 0.28)), skin)
	_attach_hitbox(sk, "pelvis", HitboxComponent.HitZone.LOWER_TORSO, _box(Vector3(0.44, 0.3, 0.26)), skin.darkened(0.15))
	_attach_hitbox(sk, "thigh_l", HitboxComponent.HitZone.LIMB, _box(Vector3(0.16, 0.8, 0.18)), skin.darkened(0.3))
	_attach_hitbox(sk, "thigh_r", HitboxComponent.HitZone.LIMB, _box(Vector3(0.16, 0.8, 0.18)), skin.darkened(0.3))
	_attach_hitbox(sk, "arm_l", HitboxComponent.HitZone.LIMB, _box(Vector3(0.12, 0.6, 0.12)), skin.darkened(0.3))
	_attach_hitbox(sk, "arm_r", HitboxComponent.HitZone.LIMB, _box(Vector3(0.12, 0.6, 0.12)), skin.darkened(0.3))
	var model_path := "res://godot_characters/tactical_operator_recon.glb"
	if not ResourceLoader.exists(model_path):
		model_path = "res://assets/models/zombie_walker_v2.glb"
	if ResourceLoader.exists(model_path):
		var op_inst := (load(model_path) as PackedScene).instantiate() as Node3D
		if op_inst:
			op_inst.name = "OperatorVisual"
			root.add_child(op_inst)
	return root


func _add_bone(sk: Skeleton3D, bone: String, parent_idx: int, offset: Vector3) -> int:
	var idx: int = sk.get_bone_count()
	sk.add_bone(bone)
	if parent_idx >= 0:
		sk.set_bone_parent(idx, parent_idx)
	sk.set_bone_rest(idx, Transform3D(Basis.IDENTITY, offset))
	return idx


func _attach_hitbox(sk: Skeleton3D, bone: String, zone: int, shape: Shape3D, col: Color) -> void:
	var att := BoneAttachment3D.new()
	att.name = bone
	sk.add_child(att)
	att.bone_name = bone
	var hb := HitboxComponent.new()
	hb.name = "Hitbox"
	hb.zone = zone as HitboxComponent.HitZone
	att.add_child(hb)
	var cs := CollisionShape3D.new()
	cs.shape = shape
	hb.add_child(cs)
	var mi := MeshInstance3D.new()
	if shape is SphereShape3D:
		var sm := SphereMesh.new()
		sm.radius = (shape as SphereShape3D).radius
		sm.height = sm.radius * 2.0
		mi.mesh = sm
	else:
		var bm := BoxMesh.new()
		bm.size = (shape as BoxShape3D).size
		mi.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mi.material_override = mat
	mi.visible = false
	att.add_child(mi)


func _sphere(r: float) -> SphereShape3D:
	var s := SphereShape3D.new()
	s.radius = r
	return s


func _box(sz: Vector3) -> BoxShape3D:
	var b := BoxShape3D.new()
	b.size = sz
	return b


func _box_mesh(sz: Vector3, col: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = sz
	mi.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mi.material_override = mat
	return mi

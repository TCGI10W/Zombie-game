extends SceneTree
## Numeric + visual check of the player's own body pose.
##
## godot --path . --resolution 1280x720 -s tools/probe_body_pose.gd -- --out=<dir>
##
## Prints world-space positions of the key bones of the operator skeleton and
## takes clean side / front / back / top spectator shots of the player standing
## still, so a broken pose can be told from a correct one without guessing.

var scene: Node3D
var p: CharacterBody3D
var spec: Camera3D
var _out := "user://bodypose"

const BONES := [
	"Hips", "Spine", "Chest", "UpperChest", "Neck", "Head",
	"LeftUpperLeg", "LeftLowerLeg", "LeftFoot", "LeftToes",
	"RightUpperLeg", "RightLowerLeg", "RightFoot", "RightToes",
	"LeftUpperArm", "LeftLowerArm", "LeftHand",
	"RightUpperArm", "RightLowerArm", "RightHand",
]


func _initialize() -> void:
	_run.call_deferred()


func _arg(key: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % key):
			return a.substr(key.length() + 3)
	return def


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _secs(t: float) -> void:
	await create_timer(t).timeout


func _grab(tag: String) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	img.convert(Image.FORMAT_RGBA8)
	var path := "%s/%s.png" % [_out, tag]
	img.save_png(path)
	print("SHOT ", path)


func _spec_rel(offset: Vector3, aim_h: float = 0.9, fov: float = 55.0) -> void:
	if not is_instance_valid(spec):
		spec = Camera3D.new()
		spec.name = "Spectator"
		spec.near = 0.02
		spec.far = 200.0
		scene.add_child(spec)
	var b: Basis = p.global_transform.basis
	var base: Vector3 = p.global_position
	spec.fov = fov
	spec.global_position = base + b * offset
	spec.look_at(base + Vector3(0.0, aim_h, 0.0), Vector3.UP)
	spec.current = true


func _dump(tag: String) -> void:
	var fb: Node = p.get("fp_body")
	if fb == null:
		print("POSE ", tag, " fp_body missing")
		return
	var sk: Skeleton3D = fb.get("skeleton")
	if sk == null:
		print("POSE ", tag, " skeleton missing")
		return
	var inv := sk.global_transform.affine_inverse()
	var player_inv: Transform3D = p.global_transform.affine_inverse()
	print("POSE ", tag, " player=", p.global_position, " skel=", sk.global_position,
		" stance=", fb.get("anim").get("stance"), " phase=%.3f" % float(fb.get("anim").get("gait_phase")))
	for bn in BONES:
		var i := sk.find_bone(bn)
		if i < 0:
			continue
		var wp := sk.global_transform * sk.get_bone_global_pose(i).origin
		var lp := player_inv * wp
		print("  %-14s world=(%.3f %.3f %.3f) local=(%.3f %.3f %.3f)" % [bn, wp.x, wp.y, wp.z, lp.x, lp.y, lp.z])


func _run() -> void:
	_out = _arg("out", _out)
	DirAccess.make_dir_recursive_absolute(_out)
	root.size = Vector2i(1280, 720)
	scene = (load("res://scenes/combat_test_range.tscn") as PackedScene).instantiate() as Node3D
	root.add_child(scene)
	current_scene = scene
	for n in scene.find_children("*", "DirectionalLight3D", true, false):
		(n as DirectionalLight3D).shadow_enabled = true
	p = (load("res://scripts/player/player_controller.gd") as GDScript).new() as CharacterBody3D
	p.name = "Player"
	p.position = Vector3(0, 0.1, 2)
	scene.add_child(p)
	await _frames(90)
	print("BODY fp_body=", p.get("fp_body"))

	for pitch in [0.0, -30.0, -60.0]:
		(p.get("head_pivot") as Node3D).rotation.x = deg_to_rad(pitch)
		await _frames(40)
		_dump("stand pitch=%.0f" % pitch)
		_spec_rel(Vector3(3.2, 1.0, 0.0), 0.95, 50.0)
		await _frames(4)
		await _grab("side_p%d" % int(pitch))
		_spec_rel(Vector3(0.0, 1.0, -3.2), 0.95, 50.0)
		await _frames(4)
		await _grab("front_p%d" % int(pitch))
		_spec_rel(Vector3(0.0, 1.0, 3.2), 0.95, 50.0)
		await _frames(4)
		await _grab("back_p%d" % int(pitch))
		_spec_rel(Vector3(0.01, 3.4, 0.0), 0.6, 50.0)
		await _frames(4)
		await _grab("top_p%d" % int(pitch))

	print("PROBE done")
	quit()

extends SceneTree
## Windowed check of the co-op teammate body (RemotePlayer).
##
## godot --path . --resolution 1280x720 -s tools/probe_remote_player.gd -- --out=<dir>
##
## Spawns a real RemotePlayer, feeds it real network states through
## apply_state() and photographs it walking, sprinting, crouching, going prone
## and aiming up / down.

var scene: Node3D
var rp: Node3D
var spec: Camera3D
var _out := "user://remote_shots"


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


## Autoloads are not resolvable by name inside a `-s` script, so reach the
## Net singleton through the tree instead.
func _host_time() -> float:
	var n: Node = root.get_node_or_null("/root/Net")
	if n != null:
		return float(n.call("host_time"))
	return float(Time.get_ticks_msec()) / 1000.0


func _grab(tag: String) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	img.convert(Image.FORMAT_RGBA8)
	var path := "%s/%s.png" % [_out, tag]
	img.save_png(path)
	print("SHOT ", path)


func _spec_at(pos: Vector3, look_at: Vector3, fov: float = 50.0) -> void:
	if not is_instance_valid(spec):
		spec = Camera3D.new()
		spec.name = "Spectator"
		spec.near = 0.02
		spec.far = 200.0
		scene.add_child(spec)
	spec.fov = fov
	spec.global_position = pos
	spec.look_at(look_at, Vector3.UP)
	spec.current = true


## Follow camera placed relative to the teammate's own frame.
func _spec_rel(offset: Vector3, aim_h: float = 0.95) -> void:
	var b: Basis = rp.global_transform.basis
	_spec_at(rp.global_position + b * offset, rp.global_position + Vector3(0.0, aim_h, 0.0))


func _state(extra: Dictionary) -> void:
	var s := {
		"pitch": 0.0, "light": false, "downed": false, "dead": false,
		"extracted": false, "self_revive": false, "crouch": false, "prone": false,
		"hp": 1.0, "points": 0, "bleed": 0.0, "weapon": "rifle",
	}
	for k in extra:
		s[k] = extra[k]
	rp.call("apply_state", _host_time(), rp.global_position, rp.global_rotation.y, s)


func _dump(tag: String) -> void:
	var a: FullBodyProceduralAnim = rp.get("body_anim")
	if a == null:
		print("REMOTE ", tag, " no body_anim")
		return
	print("REMOTE %s stance=%d speed=%.2f hips=%s hand_r=%s" % [tag, a.stance,
		Vector2(a.velocity.x, a.velocity.z).length(), str(a.solved_chest), str(a.solved_hand_r)])


func _run() -> void:
	_out = _arg("out", _out)
	DirAccess.make_dir_recursive_absolute(_out)
	root.size = Vector2i(1280, 720)
	scene = (load("res://scenes/combat_test_range.tscn") as PackedScene).instantiate() as Node3D
	root.add_child(scene)
	current_scene = scene
	for n in scene.find_children("*", "DirectionalLight3D", true, false):
		(n as DirectionalLight3D).shadow_enabled = true

	rp = (load("res://scripts/net/remote_player.gd") as GDScript).new() as Node3D
	rp.call("setup", 99, "MATE", Color(0.3, 0.85, 1.0), 0)
	rp.position = Vector3(0, 0.1, 0)
	scene.add_child(rp)
	await _frames(30)
	print("REMOTE body_anim=", rp.get("body_anim"), " hurtboxes=", (rp.get("_hurtboxes") as Array).size())

	# Standing still, aimed level, then aimed down and up.
	_state({})
	await _frames(40)
	_dump("idle")
	_spec_rel(Vector3(2.6, 1.1, -0.4))
	await _frames(4)
	await _grab("remote_idle_side")
	_spec_rel(Vector3(-1.6, 1.2, -2.2))
	await _frames(4)
	await _grab("remote_idle_front")
	_state({"pitch": -0.9})
	await _frames(30)
	_spec_rel(Vector3(2.6, 1.1, -0.4))
	await _frames(4)
	await _grab("remote_aim_down")
	_state({"pitch": 0.8})
	await _frames(30)
	_spec_rel(Vector3(2.6, 1.1, -0.4))
	await _frames(4)
	await _grab("remote_aim_up")

	# Walk, then run, along -Z.  States are pushed at a fixed 30 Hz, like the
	# real network does; pushing once per rendered frame fills the 10-slot
	# buffer with a window far shorter than the 80 ms render delay, which makes
	# the buffer fall back to "no motion".
	var pos := rp.global_position
	_state({})
	for i in 60:
		pos += Vector3(0.0, 0.0, -1.6 / 30.0)
		rp.global_position = pos
		_state({})
		await create_timer(1.0 / 30.0).timeout
	_dump("walk")
	_spec_rel(Vector3(2.6, 1.0, 0.0))
	await _frames(2)
	await _grab("remote_walk_side")
	for i in 60:
		pos += Vector3(0.0, 0.0, -6.0 / 30.0)
		rp.global_position = pos
		_state({})
		await create_timer(1.0 / 30.0).timeout
	_dump("run")
	_spec_rel(Vector3(2.6, 1.0, 0.0))
	await _frames(2)
	await _grab("remote_run_side")

	# Crouch, prone, downed.
	_state({"crouch": true})
	await _frames(45)
	_dump("crouch")
	_spec_rel(Vector3(2.4, 0.8, -0.3), 0.7)
	await _frames(3)
	await _grab("remote_crouch_side")
	_state({"prone": true})
	await _frames(60)
	_dump("prone")
	_spec_rel(Vector3(2.4, 0.9, -0.3), 0.35)
	await _frames(3)
	await _grab("remote_prone_side")
	_state({"downed": true})
	await _frames(60)
	_dump("downed")
	_spec_rel(Vector3(2.4, 0.9, -0.3), 0.35)
	await _frames(3)
	await _grab("remote_downed_side")

	print("PROBE done")
	quit()

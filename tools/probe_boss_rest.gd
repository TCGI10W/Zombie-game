extends SceneTree
## Standalone probe: renders every boss model in its rest pose so the pivot
## geometry can be eyeballed before the procedural animator is tuned.
## godot --path . --resolution 1280x720 -s tools/probe_boss_rest.gd -- <out_dir>

const MODELS := {
	"gorilla": "res://assets/models/boss_gorilla.glb",
	"gun_zombie": "res://assets/models/boss_gun_zombie.glb",
	"juggernaut": "res://assets/models/boss_juggernaut.glb",
	"necromancer": "res://assets/models/boss_necromancer.glb",
	"phantom": "res://assets/models/boss_phantom.glb",
}


func _initialize() -> void:
	_run.call_deferred()


func _wait(n: int) -> void:
	for i in n:
		await process_frame


func _run() -> void:
	var out_dir := "user://boss_rest"
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	root.size = Vector2i(1280, 720)

	var world := Node3D.new()
	root.add_child(world)
	world.name = "World"

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.16, 0.18, 0.22)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.66, 0.74)
	env.ambient_light_energy = 0.85
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42.0, 35.0, 0.0)
	sun.light_energy = 1.5
	sun.shadow_enabled = true
	world.add_child(sun)

	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(40, 40)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.24, 0.25, 0.27)
	gm.roughness = 0.95
	ground.material_override = gm
	world.add_child(ground)

	var cam := Camera3D.new()
	cam.fov = 38.0
	cam.near = 0.05
	cam.far = 200.0
	world.add_child(cam)
	cam.current = true

	var views := {
		"front": Vector3(0.0, 1.35, -4.6),
		"side": Vector3(-4.6, 1.35, 0.0),
		"quarter": Vector3(-3.0, 1.9, -3.5),
	}
	var crops: Array[Image] = []
	for key in MODELS:
		var inst: Node3D = (load(MODELS[key]) as PackedScene).instantiate()
		world.add_child(inst)
		_print_tree(inst, 0)
		await _wait(4)
		for vname in views:
			cam.position = views[vname]
			cam.look_at(Vector3(0.0, 1.05, 0.0), Vector3.UP)
			await _wait(6)
			await RenderingServer.frame_post_draw
			var img: Image = root.get_texture().get_image()
			var p := "%s/rest_%s_%s.png" % [out_dir, key, vname]
			img.save_png(p)
			print("REST shot ", p)
			if vname == "side" or vname == "quarter":
				crops.append(img)
		world.remove_child(inst)
		inst.queue_free()
		await _wait(2)
	var cols := 2
	var rows := int(ceil(crops.size() / float(cols)))
	var sheet := Image.create(640 * cols, 360 * rows, false, Image.FORMAT_RGBA8)
	for i in crops.size():
		var im := crops[i]
		im.convert(Image.FORMAT_RGBA8)
		im.resize(640, 360, Image.INTERPOLATE_LANCZOS)
		sheet.blit_rect(im, Rect2i(0, 0, 640, 360), Vector2i((i % cols) * 640, (i / cols) * 360))
	sheet.save_png(out_dir + "/rest_sheet.png")
	print("REST sheet ", out_dir + "/rest_sheet.png")
	quit()


func _print_tree(n: Node, depth: int) -> void:
	var line := "  ".repeat(depth) + n.name + " [" + n.get_class() + "]"
	var n3 := n as Node3D
	if n3:
		line += " pos=" + str(n3.position.snapped(Vector3.ONE * 0.001))
	var mi := n as MeshInstance3D
	if mi and mi.mesh:
		line += " aabb=" + str(mi.mesh.get_aabb())
	print("TREE ", line)
	for c in n.get_children():
		_print_tree(c, depth + 1)

extends SceneTree
## Close-up renders of the Operators-screen weapon hold (hands on the gun).
## godot --path . --resolution 1280x720 -s tools/probe_operator_hands.gd -- <out_dir>
## Back up user://dead_protocol_save.cfg + run_save.cfg first (skin picks save).

const SKINS := ["warden_field", "ghost_assault"]
const WEAPONS := ["m4_carbine", "spas12"]


func _initialize() -> void:
	_run.call_deferred()


func _wait(n: int) -> void:
	for i in n:
		await process_frame


func _run() -> void:
	var out_dir := "user://operator_hands"
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	root.size = Vector2i(1280, 720)
	var gs: Node = root.get_node("GameState")
	var start_skin := String(gs.get("selected_skin"))
	var start_primary := String((gs.call("get_active_loadout") as Dictionary).get("primary", "m4_carbine"))
	var menu: Control = (load("res://scenes/main_menu.tscn") as PackedScene).instantiate() as Control
	menu.set("quit_on_request", false)
	root.add_child(menu)
	current_scene = menu
	await _wait(90)
	menu.call("open_page", "operators")
	await _wait(30)
	var ui := menu.get_node("HUD_Overlay") as CanvasItem
	var pages: Node = menu.get_node("HUD_Overlay/ContentPanel")
	var vp := SubViewport.new()                  # own camera, same world as the menu
	vp.size = Vector2i(960, 540)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.world_3d = (menu.get("_operator_root") as Node3D).get_world_3d()
	root.add_child(vp)
	var cam := Camera3D.new()
	cam.fov = 32.0
	cam.near = 0.02
	vp.add_child(cam)
	cam.current = true
	var light := OmniLight3D.new()
	light.light_energy = 2.2
	light.omni_range = 2.0
	var shots: Array[Image] = []
	for sid in SKINS:
		pages.call("_pick_skin", String(sid))
		for wid in WEAPONS:
			(gs.call("get_active_loadout") as Dictionary)["primary"] = String(wid)
			menu.call("refresh_operator_showcase")
			await _wait(40)
			var inst := menu.get("_operator_inst") as Node3D
			if light.get_parent() == null:
				(menu.get("_operator_root") as Node3D).get_parent().add_child(light)
			var rig = menu.get("_operator_rig")
			var nodes: Dictionary = rig.get("nodes")
			var gun0 := menu.get("_operator_gun") as Node3D
			var ginv := gun0.global_transform.affine_inverse()
			var hr := nodes["HandR"] as Node3D
			for nm in ["RightIndexProximal", "RightIndexIntermediate", "RightIndexDistal", "RightMiddleProximal", "RightThumbProximal"]:
				var nn := hr.find_child(nm, true, false) as Node3D
				if nn:
					print("HANDS %s %s %s gun-local %s" % [sid, wid, nm, str(ginv * nn.global_position)])
			print("HANDS %s %s wrist gun-local %s" % [sid, wid, str(ginv * hr.global_position)])
			for side in ["R", "L"]:
				var hand := nodes["Hand" + side] as Node3D
				var c := hand.global_position
				var root3 := menu.get("_operator_root") as Node3D
				var fwd := -root3.global_basis.z
				var rgt := root3.global_basis.x
				var gun := menu.get("_operator_gun") as Node3D
				var gbs := gun.global_basis.orthonormalized()
				var dirs := [(fwd * 0.9 + rgt * (0.6 if side == "R" else -0.6) + Vector3.UP * 0.25).normalized(),
						(fwd * 0.3 - rgt * (0.8 if side == "R" else -0.8) + Vector3.UP * 0.4).normalized()]
				if side == "R":      # gun-relative: from its right side and from above
					dirs = [(gbs.x + gbs.z * 0.15).normalized(), (gbs.y + gbs.x * 0.35).normalized()]
				for d in dirs:
					cam.global_position = c + d * 0.42
					cam.look_at(c, Vector3.UP)
					light.global_position = c + d * 0.5 + Vector3.UP * 0.3
					await _wait(3)
					await RenderingServer.frame_post_draw
					var img := vp.get_texture().get_image()
					img.resize(480, 270, Image.INTERPOLATE_LANCZOS)
					shots.append(img)
	var cols := 4
	var rows := int(ceil(float(shots.size()) / cols))
	var sheet := Image.create(480 * cols, 270 * rows, false, Image.FORMAT_RGBA8)
	for i in shots.size():
		var im := shots[i]
		im.convert(Image.FORMAT_RGBA8)
		sheet.blit_rect(im, Rect2i(0, 0, 480, 270), Vector2i((i % cols) * 480, (i / cols) * 270))
	sheet.save_png(out_dir + "/hands_sheet.png")
	print("HANDS sheet ", out_dir + "/hands_sheet.png")
	(gs.call("get_active_loadout") as Dictionary)["primary"] = start_primary
	pages.call("_pick_skin", start_skin)
	await _wait(5)
	quit()

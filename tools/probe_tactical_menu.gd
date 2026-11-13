extends SceneTree
## Windowed probe for scenes/tactical_menu/MainMenu.tscn.
## godot --path . -s tools/probe_tactical_menu.gd -- <out_png>

var out_path := "user://tactical_menu_probe.png"


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_path = args[0]
	_run.call_deferred()


func _wait(n: int) -> void:
	for i in n:
		await process_frame


func _shot() -> Image:
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	img.resize(640, 360, Image.INTERPOLATE_BILINEAR)
	return img


func _run() -> void:
	root.size = Vector2i(1280, 720)
	var ps: PackedScene = load("res://scenes/tactical_menu/MainMenu.tscn") as PackedScene
	var menu: Control = ps.instantiate() as Control
	menu.set("quit_on_request", false)
	root.add_child(menu)
	await _wait(60)

	# Parallax: feed a mouse motion toward the top-right corner.
	var mm := InputEventMouseMotion.new()
	mm.position = Vector2(1240, 40)
	mm.global_position = mm.position
	root.push_input(mm)
	await _wait(90)
	var cam: Camera3D = menu.get_node("SubViewportContainer/SubViewport/ArmoryWorld3D/CameraRig/MainCamera") as Camera3D
	print("PROBE parallax cam pos=", cam.position, " rot_deg=", cam.rotation_degrees)

	# Hover LOADOUTS.
	var btn: Button = menu.get_node("HUD_Overlay/NavRoot/NavList/Btn_Loadouts") as Button
	btn.mouse_entered.emit()
	await _wait(30)
	var bar: ColorRect = btn.get_node("AccentBar") as ColorRect
	var lbl: Label = btn.get_node("Text") as Label
	var desc: Label = menu.get_node("HUD_Overlay/BottomBar/DescPanel/DescLabel") as Label
	print("PROBE hover bar_w=", bar.size.x, " label_x=", lbl.position.x, " desc=", desc.text)
	var shots: Array[Image] = []
	shots.append(await _shot())

	var rig: Node3D = menu.get_node("SubViewportContainer/SubViewport/ArmoryWorld3D/CameraRig") as Node3D
	var names := ["Target_Multiplayer", "Target_Loadout", "Target_Settings"]
	for s in [1, 2, 3]:
		menu.call("set_state", s)
		await _wait(8)
		var mid: Vector3 = rig.global_position
		await _wait(80)
		var mk: Marker3D = menu.get_node("SubViewportContainer/SubViewport/ArmoryWorld3D/CameraTargets/" + names[s - 1]) as Marker3D
		print("PROBE state ", s, " mid=", mid, " end=", rig.global_position, " marker=", mk.global_position)
		shots.append(await _shot())

	var sheet := Image.create(1280, 720, false, Image.FORMAT_RGBA8)
	for i in shots.size():
		var im: Image = shots[i]
		im.convert(Image.FORMAT_RGBA8)
		sheet.blit_rect(im, Rect2i(0, 0, 640, 360), Vector2i((i % 2) * 640, (i / 2) * 360))
	sheet.save_png(out_path)
	print("PROBE saved ", out_path)

	# Side-panel button: MULTIPLAYER state -> legacy console on its multiplayer page.
	(menu.get_node("HUD_Overlay/NavRoot/NavList/Btn_Multiplayer") as Button).pressed.emit()
	await _wait(10)
	var open_btn: Button = menu.get_node("HUD_Overlay/StatePanel/VBox/OpenConsole") as Button
	print("PROBE open_btn='", open_btn.text, "' state=", menu.get("state"))
	open_btn.pressed.emit()
	await _wait(150)
	for c in root.get_children():
		if c.get_script() and str(c.get_script().resource_path).ends_with("ui/main_menu_legacy.gd"):
			print("PROBE legacy page=", c.get("_current_page"))
			c.queue_free()
	# CAMPAIGN deploys straight into the game.
	var ps2: PackedScene = load("res://scenes/main_menu.tscn") as PackedScene
	var menu2: Control = ps2.instantiate() as Control
	root.add_child(menu2)
	current_scene = menu2
	await _wait(30)
	(menu2.get_node("HUD_Overlay/NavRoot/NavList/Btn_Campaign") as Button).pressed.emit()
	await _wait(200)
	print("PROBE after campaign current_scene=", current_scene.scene_file_path if current_scene else "null")
	var g: Image = await _shot()
	g.save_png(out_path.replace(".png", "_game.png"))
	quit()

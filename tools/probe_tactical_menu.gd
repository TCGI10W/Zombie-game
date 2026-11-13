extends SceneTree
## Windowed probe for the tactical main menu (scenes/main_menu.tscn).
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
	var ps: PackedScene = load("res://scenes/main_menu.tscn") as PackedScene
	var menu: Control = ps.instantiate() as Control
	menu.set("quit_on_request", false)
	root.add_child(menu)
	current_scene = menu
	await _wait(60)
	var nav := "HUD_Overlay/NavRoot/NavList/"
	var shots: Array[Image] = []
	var pages: Node = menu.get_node("HUD_Overlay/ContentPanel")
	for b in ["Btn_Campaign", "Btn_Multiplayer", "Btn_Loadouts", "Btn_Settings"]:
		(menu.get_node(nav + b) as Button).pressed.emit()
		await _wait(70)
		print("PROBE ", b, " page=", pages.get("page"), " visible=", (pages as Control).visible, " state=", menu.get("state"))
		shots.append(await _shot())
	# Loadout cycler changes the active set's primary.
	(menu.get_node(nav + "Btn_Loadouts") as Button).pressed.emit()
	await _wait(10)
	var before: String = String(root.get_node("GameState").call("get_active_loadout")["primary"])
	var nxt: Button = pages.call("_find_named", pages, "Next_primary") as Button
	nxt.pressed.emit()
	await _wait(5)
	print("PROBE primary ", before, " -> ", root.get_node("GameState").call("get_active_loadout")["primary"])
	# Esc closes the page.
	var esc := InputEventAction.new()
	esc.action = "ui_cancel"
	esc.pressed = true
	root.push_input(esc)
	await _wait(10)
	print("PROBE after esc page_id='", menu.get("_page_id"), "' visible=", (pages as Control).visible)

	var sheet := Image.create(1280, 720, false, Image.FORMAT_RGBA8)
	for i in shots.size():
		var im: Image = shots[i]
		im.convert(Image.FORMAT_RGBA8)
		sheet.blit_rect(im, Rect2i(0, 0, 640, 360), Vector2i((i % 2) * 640, (i / 2) * 360))
	sheet.save_png(out_path)
	print("PROBE saved ", out_path)

	# Deploy from the campaign page loads the game.
	(menu.get_node(nav + "Btn_Campaign") as Button).pressed.emit()
	await _wait(10)
	pages.call("deploy_pve")
	await _wait(200)
	print("PROBE after deploy current_scene=", current_scene.scene_file_path if current_scene else "null")
	quit()

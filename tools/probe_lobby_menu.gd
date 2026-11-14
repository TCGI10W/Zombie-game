extends SceneTree
## Windowed probe for the tactical menu screen stack + custom-games lobby.
## godot --path . --resolution 1600x900 -s tools/probe_lobby_menu.gd -- <out_prefix>
## Writes <out_prefix>_sheet.png (3x2 contact sheet) and prints PROBE lines.

var out := "user://lobby_probe"
var shots: Array[Image] = []
var labels: Array[String] = []


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out = args[0]
	_run.call_deferred()


func _w(n: int) -> void:
	for i in n:
		await process_frame


func _shot(label: String) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	img.resize(640, 360, Image.INTERPOLATE_BILINEAR)
	shots.append(img)
	labels.append(label)


func _esc() -> void:
	var e := InputEventAction.new()
	e.action = "ui_cancel"
	e.pressed = true
	root.push_input(e)
	await _w(2)
	var r := InputEventAction.new()
	r.action = "ui_cancel"
	r.pressed = false
	root.push_input(r)


func _focus_name() -> String:
	var f: Control = root.gui_get_focus_owner()
	return str(f.name) if f else "<none>"


func _run() -> void:
	print("PROBE window=", DisplayServer.window_get_size(), " canvas=", root.get_visible_rect().size)
	change_scene_to_file("res://scenes/main_menu.tscn")
	await _w(70)
	var m: Node = current_scene
	var router: Node = m.get("router")
	var lobby: Control = m.get("lobby")
	await _shot("main menu")

	(m.get_node("HUD_Overlay/NavRoot/NavList/Btn_Multiplayer") as Button).pressed.emit()
	await _w(70)
	print("PROBE lobby screen=", router.call("current"), " nav_visible=", (m.get_node("HUD_Overlay/NavRoot") as Control).visible,
		" lobby_visible=", lobby.visible, " focus=", _focus_name())
	await _shot("lobby")

	# Switch to FFA through the lobby API and open the bot drawer.
	var start_rows: int = (lobby.call("roster_entries") as Array).size()
	lobby.call("set_mode", "ffa")
	lobby.call("step_enemy", 3)
	await _w(5)
	print("PROBE roster rows tdm=", start_rows, " ffa+3=", (lobby.call("roster_entries") as Array).size(), " card=", (lobby.get("_card_rules") as Label).text)
	lobby.call("_toggle_drawer", lobby.get("_bots_drawer"))
	await _w(20)
	await _shot("lobby ffa + bots")
	lobby.call("_toggle_drawer", lobby.get("_bots_drawer"))

	m.call("router_push", "map")
	await _w(50)
	print("PROBE map overlay screen=", router.call("current"), " focus=", _focus_name())
	var ov: Node = lobby.get("map_overlay")
	var card: Button = ov.find_child("Map_dockyard", true, false) as Button
	if card:
		card.grab_focus()
	await _w(40)
	await _shot("map overlay (hover dockyard)")
	card = ov.find_child("Map_substation", true, false) as Button
	if card:
		card.pressed.emit()
	await _w(40)
	print("PROBE after pick map=", lobby.get("map_id"), " screen=", router.call("current"), " focus=", _focus_name())

	m.call("router_push", "mode")
	await _w(50)
	print("PROBE mode overlay screen=", router.call("current"), " focus=", _focus_name())
	var mo: Node = lobby.get("mode_overlay")
	var dom: Button = mo.find_child("Mode_dom", true, false) as Button
	if dom:
		dom.pressed.emit()
	await _w(30)
	await _shot("mode overlay (domination)")
	await _esc()
	await _w(40)
	print("PROBE esc from mode -> screen=", router.call("current"), " mode=", lobby.get("mode_id"), " focus=", _focus_name())

	m.call("router_push", "loadout")
	await _w(60)
	print("PROBE loadout screen=", router.call("current"), " nav_visible=", (m.get_node("HUD_Overlay/NavRoot") as Control).visible, " lobby_visible=", lobby.visible)
	await _shot("loadout from lobby")
	await _esc()
	await _w(60)
	print("PROBE esc from loadout -> screen=", router.call("current"), " lobby_visible=", lobby.visible, " nav_visible=", (m.get_node("HUD_Overlay/NavRoot") as Control).visible)

	# Countdown starts, then cancel (do not launch a match in the probe).
	(lobby.get("_start_btn") as Button).pressed.emit()
	await _w(30)
	print("PROBE countdown sub=", (lobby.get("_start_sub") as Label).text)
	(lobby.get("_start_btn") as Button).pressed.emit()
	await _w(5)
	print("PROBE cancelled sub=", (lobby.get("_start_sub") as Label).text)
	var resolved: String = lobby.call("apply_to_game_state")
	var gs: Node = root.get_node("GameState")
	print("PROBE applied map=", resolved, " pvp_mode=", gs.get("pvp_mode"), " preset=", gs.get("team_preset"), " bots=", gs.get("pvp_bot_count"),
		" skill=", gs.get("pvp_bot_skill"), " score=", gs.get("pvp_score_limit"), " roster=", gs.call("pvp_target_roster", 1))

	await _esc()
	await _w(60)
	print("PROBE esc from lobby -> screen=", router.call("current"), " nav_visible=", (m.get_node("HUD_Overlay/NavRoot") as Control).visible,
		" lobby_visible=", lobby.visible, " focus=", _focus_name())
	await _shot("back to main menu")

	var sheet := Image.create(1920, 1080, false, Image.FORMAT_RGBA8)
	for i in shots.size():
		var im: Image = shots[i]
		im.convert(Image.FORMAT_RGBA8)
		sheet.blit_rect(im, Rect2i(0, 0, 640, 360), Vector2i((i % 3) * 640, (i / 3) * 360))
	sheet.save_png(out + "_sheet.png")
	print("PROBE shots=", labels)
	quit()

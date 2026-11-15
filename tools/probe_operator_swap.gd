extends SceneTree
## Windowed timing probe: operator skin switching in the tactical menu.
## godot --path . --disable-vsync --resolution 1280x720 -s tools/probe_operator_swap.gd [-- --breakdown]
## Back up user://dead_protocol_save.cfg + run_save.cfg first (picking a skin saves).
## For every skin pick it prints the synchronous cost of the click handler and
## the worst frame over the next 40 frames (CPU + GPU, incl. shader compiles).

const ROUNDS := 2
const HITCH_MS := 20.0


func _initialize() -> void:
	_run.call_deferred()


func _wait(n: int) -> void:
	for i in n:
		await process_frame


func _worst_frame(n: int) -> float:
	var worst := 0.0
	var last := Time.get_ticks_usec()
	for i in n:
		await process_frame
		var now := Time.get_ticks_usec()
		worst = maxf(worst, float(now - last) / 1000.0)
		last = now
	return worst


func _run() -> void:
	root.size = Vector2i(1280, 720)
	var gs: Node = root.get_node("GameState")
	var start_skin := String(gs.get("selected_skin"))
	if "--breakdown" in OS.get_cmdline_user_args():
		await _breakdown(gs)
	var ps: PackedScene = load("res://scenes/main_menu.tscn") as PackedScene
	var menu: Control = ps.instantiate() as Control
	menu.set("quit_on_request", false)
	root.add_child(menu)
	current_scene = menu
	await _wait(90)
	menu.call("open_page", "operators")
	await _wait(90)
	var pages: Node = menu.get_node("HUD_Overlay/ContentPanel")
	var t_wait := Time.get_ticks_msec()
	while menu.get("_operator_scene_loading") != null and not (menu.get("_operator_scene_loading") as Dictionary).is_empty() and Time.get_ticks_msec() - t_wait < 20000:
		menu.call("_process", 0.0)
		for k in (menu.get("_operator_scene_loading") as Dictionary).keys():
			menu.call("_operator_scene_ready", String(k))
		await process_frame
	print("SWAP background preload finished %d ms after the operators page opened" % (Time.get_ticks_msec() - t_wait))
	await _wait(30)
	var base := await _worst_frame(120)
	print("SWAP idle worst frame %.1f ms" % base)
	var order: Array = gs.get("OPERATOR_SKIN_ORDER")
	var worst_all := 0.0
	var worst_warm := 0.0
	if "--split" in OS.get_cmdline_user_args():
		var tsk: GDScript = load("res://scripts/core/tactical_skin.gd") as GDScript
		for sid in order:
			var want := String(gs.call("resolve_skin_model_path", String(sid)))
			gs.set("selected_skin", String(sid))
			var t := Time.get_ticks_usec()
			menu.call("_spawn_operator_mesh", want)
			var t_spawn := Time.get_ticks_usec() - t
			t = Time.get_ticks_usec()
			tsk.call("apply_operator_appearance", menu.get("_operator_inst"), gs.call("get_operator_appearance"))
			var t_app := Time.get_ticks_usec() - t
			t = Time.get_ticks_usec()
			pages.call("refresh")
			var t_page := Time.get_ticks_usec() - t
			t = Time.get_ticks_usec()
			gs.call("write_save")
			var t_save := Time.get_ticks_usec() - t
			var fr := await _worst_frame(20)
			print("SWAP split %-14s spawn %5.1f  appearance %5.1f  page %5.1f  save %5.1f  frame %5.1f ms" % [sid, t_spawn / 1000.0, t_app / 1000.0, t_page / 1000.0, t_save / 1000.0, fr])
	for r in ROUNDS:
		for sid in order:
			var want := String(gs.call("resolve_skin_model_path", String(sid)))
			var t0 := Time.get_ticks_usec()
			pages.call("_pick_skin", String(sid))
			var click_ms := float(Time.get_ticks_usec() - t0) / 1000.0
			# worst frame until the new model is on screen (a pick made while its
			# scene still streams in swaps a few frames later), plus 30 frames
			var frame_ms := 0.0
			var last := Time.get_ticks_usec()
			var waited := 0
			while String(menu.get("_operator_model_path")) != want and waited < 2000:
				await process_frame
				var now := Time.get_ticks_usec()
				frame_ms = maxf(frame_ms, float(now - last) / 1000.0)
				last = now
				waited += 1
			frame_ms = maxf(frame_ms, await _worst_frame(30))
			if String(menu.get("_operator_model_path")) != want:
				print("SWAP FAIL model never swapped to ", want)
			var hitch := maxf(click_ms, frame_ms)
			worst_all = maxf(worst_all, hitch)
			if r > 0:
				worst_warm = maxf(worst_warm, hitch)
			print("SWAP round %d %-14s click %6.1f ms  worst frame %6.1f ms  (swap after %d frames)" % [r, sid, click_ms, frame_ms, waited])
	pages.call("_pick_skin", start_skin)
	await _wait(10)
	print("SWAP RESULT worst %.1f ms (first round incl.), warm %.1f ms, limit %.0f ms -> %s" % [
		worst_all, worst_warm, HITCH_MS, "PASS" if worst_all <= HITCH_MS else "FAIL"])
	quit()


## Per-step cost of one swap, done twice per skin (cold, then with the
## PackedScene still referenced = what a cache would give).
func _breakdown(gs: Node) -> void:
	var adapter: GDScript = load("res://scripts/enemies/skin_rig_adapter.gd") as GDScript
	var rig_script: GDScript = load("res://scripts/enemies/zombie_rig.gd") as GDScript
	var ts: GDScript = load("res://scripts/core/tactical_skin.gd") as GDScript
	var holder := Node3D.new()
	root.add_child(holder)
	var keep: Array = []
	for pass_i in 2:
		for sid in gs.get("OPERATOR_SKIN_ORDER"):
			var path := String(gs.call("resolve_skin_model_path", String(sid)))
			var t := Time.get_ticks_usec()
			var ps := load(path) as PackedScene
			var t_load := Time.get_ticks_usec() - t
			if pass_i == 0:
				keep.append(ps)
			t = Time.get_ticks_usec()
			var inst := ps.instantiate() as Node3D
			holder.add_child(inst)
			var t_inst := Time.get_ticks_usec() - t
			t = Time.get_ticks_usec()
			var proxies = adapter.call("attach", inst)
			var t_attach := Time.get_ticks_usec() - t
			t = Time.get_ticks_usec()
			var rig = rig_script.new()
			rig.call("bind", proxies if proxies else inst)
			var t_bind := Time.get_ticks_usec() - t
			t = Time.get_ticks_usec()
			ts.call("apply_operator_appearance", inst, {"skin": String(sid), "camo": "factory", "mask": "native"})
			var t_app := Time.get_ticks_usec() - t
			print("SWAP step pass %d %-14s load %6.1f  inst %6.1f  attach %6.1f  bind %6.1f  appearance %6.1f ms" % [
				pass_i, sid, t_load / 1000.0, t_inst / 1000.0, t_attach / 1000.0, t_bind / 1000.0, t_app / 1000.0])
			inst.queue_free()
			await process_frame
	holder.queue_free()

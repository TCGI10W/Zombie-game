extends Node3D
## TEMPORARY verification probe for the audio workstream.
## Run:  godot --headless --path . res://tools/audio_probe.tscn

var _cam: Camera3D
var _floor: StaticBody3D
var _zsrc: AudioStreamPlayer3D
var _frame: int = 0


func _ready() -> void:
	AudioEngine.debug_log = true
	print("=== BUS LAYOUT ===")
	for i in range(AudioServer.bus_count):
		var fx := ""
		for e in range(AudioServer.get_bus_effect_count(i)):
			fx += AudioServer.get_bus_effect(i, e).get_class() + " "
		print("  bus %d '%s' -> '%s'  effects=[%s]" % [i, AudioServer.get_bus_name(i), AudioServer.get_bus_send(i), fx.strip_edges()])

	print("=== CLIP RESOLUTION (pre-existing names) ===")
	var missing: Array[String] = []
	var grouped := 0
	for n in AudioEngine.BASE_NAMES:
		if AudioEngine.get_stream(n) == null:
			missing.append(n)
		elif AudioEngine.group_size(n) > 1:
			grouped += 1
	print("  %d base names checked, %d missing, %d resolve to a variation group" % [AudioEngine.BASE_NAMES.size(), missing.size(), grouped])
	if missing.size() > 0:
		print("  MISSING: ", missing)
	print("  silent-null check (unknown name) -> ", AudioEngine.get_stream("does_not_exist_xyz"))

	print("=== VARIATION GROUPS ===")
	for g in ["gun_pistol", "gun_rifle", "gun_shotgun", "zombie_pain", "zombie_roar_1", "zombie_groan", "zombie_death",
			"zombie_attack_roar", "step_concrete", "step_metal", "step_wood", "step_gravel", "step_dirt",
			"mag_out", "mag_in", "bolt_cycle", "pump_rack", "mech_bolt", "gun_tail_out", "gun_tail_in", "player_hurt"]:
		print("  %-20s -> %d recordings" % [g, AudioEngine.group_size(g)])

	print("=== HORROR CLIPS (the 13 names restored from main) ===")
	var horror: Array[String] = ["breath_loop", "dread_loop", "static_loop", "tinnitus_loop", "music_box",
			"glitch_burst", "holo_static", "jumpscare_sting", "stalker_shriek", "knock",
			"whisper_1", "whisper_2", "whisper_3"]
	var hmissing: Array[String] = []
	for n in horror:
		var st := AudioEngine.get_stream(n)
		if st == null:
			hmissing.append(n)
		else:
			print("  %-16s %-16s %6.2fs" % [n, st.get_class(), st.get_length()])
	print("  %d/%d resolve; missing: %s" % [horror.size() - hmissing.size(), horror.size(), hmissing])

	print("=== HORROR LOOPS (runtime loop_mode, exactly as horror_director / horror_stalker do) ===")
	for n in ["breath_loop", "dread_loop", "static_loop", "tinnitus_loop", "music_box"]:
		var st := AudioEngine.get_stream(n)
		if not (st is AudioStreamWAV):
			print("  %-14s NOT an AudioStreamWAV (%s)" % [n, st])
			continue
		var frames := int(st.get_length() * float((st as AudioStreamWAV).mix_rate))
		# control: same clip, looping switched off - it must run out after one pass
		var off: AudioStreamWAV = (st as AudioStreamWAV).duplicate()
		off.loop_mode = AudioStreamWAV.LOOP_DISABLED
		var pb_off := off.instantiate_playback()
		pb_off.start(0.0)
		pb_off.mix_audio(1.0, frames)
		pb_off.mix_audio(1.0, frames)
		# the real thing: LOOP_FORWARD over the whole clip, as the game sets it
		var w: AudioStreamWAV = (st as AudioStreamWAV).duplicate()
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = frames
		var pb := w.instantiate_playback()
		pb.start(0.0)
		pb.mix_audio(1.0, frames) # one full pass
		pb.mix_audio(1.0, frames) # a second pass: it must wrap, not run out
		pb.mix_audio(1.0, frames) # and a third
		print("  %-14s loop_end=%-7d frames  looping: playing_after_3_passes=%s  |  control(LOOP_DISABLED): playing=%s"
				% [n, frames, pb.is_playing(), pb_off.is_playing()])
		pb.stop() # the playbacks register with AudioServer; release them again
		pb_off.stop()

	# --- world: floor + camera so surface detection and occlusion have something to hit
	_cam = Camera3D.new()
	_cam.position = Vector3(0, 1.7, 0)
	add_child(_cam)
	_cam.make_current()
	_floor = StaticBody3D.new()
	_floor.collision_layer = 1
	_floor.set_meta("surface", "metal")
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(20, 0.5, 20)
	cs.shape = bs
	_floor.add_child(cs)
	_floor.position = Vector3(0, -0.25, 0)
	add_child(_floor)
	# a wall between the camera and the zombie source, to prove occlusion
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	var wcs := CollisionShape3D.new()
	var wbs := BoxShape3D.new()
	wbs.size = Vector3(6, 4, 0.4)
	wcs.shape = wbs
	wall.add_child(wcs)
	wall.position = Vector3(0, 2, -6)
	add_child(wall)
	_zsrc = AudioStreamPlayer3D.new()
	_zsrc.bus = &"Zombies"
	_zsrc.unit_size = 5.8
	_zsrc.max_distance = 26.0
	_zsrc.volume_db = -2.2
	_zsrc.attenuation_filter_cutoff_hz = 3400.0
	_zsrc.attenuation_filter_db = -16.0
	add_child(_zsrc)
	_zsrc.global_position = Vector3(0, 1.4, -12)

	await get_tree().physics_frame
	await get_tree().physics_frame

	print("=== SURFACE DETECTION ===")
	var space := get_world_3d().direct_space_state
	for meta in ["metal", "wood", "concrete", "sand", "gravel"]:
		_floor.set_meta("surface", meta)
		var s := GameState.surface_under(space, Vector3(0, 0.4, 0))
		print("  meta='%s' -> detected '%s'" % [meta, s])
	_floor.set_meta("surface", "metal")

	print("=== LAYERED GUN FIRE ===")
	for wid in ["pistol", "m4_carbine", "ak47", "smg", "shotgun", "lmg", "sniper", "revolver", "honey_badger", "rpg7", "volt"]:
		var cfg: Dictionary = WeaponCatalog.WEAPONS[wid]
		GameState.play_gun_fire(cfg, float(cfg.get("sfx_pitch", 1.0)), -2.0)

	print("=== ZOMBIE PAIN VOCAL (3D + occlusion) ===")
	AudioEngine.play_3d_on(_zsrc, "zombie_pain", 1.05, -4.0, true, 12345) # behind the wall
	_zsrc.global_position = Vector3(0, 1.4, -3) # in front of the wall -> clear
	await get_tree().physics_frame
	AudioEngine.play_3d_on(_zsrc, "zombie_pain", 1.05, -4.0, true, 54321)

	print("=== ENVIRONMENT (indoor / outdoor reverb) ===")
	print("  outdoor (no roof): indoor=%s room_size=%.2f wet=%.2f" % [AudioEngine.is_indoor(), AudioEngine._reverb.room_size, AudioEngine._reverb.wet])
	var roof := StaticBody3D.new()
	roof.collision_layer = 1
	var rcs := CollisionShape3D.new()
	var rbs := BoxShape3D.new()
	rbs.size = Vector3(20, 0.4, 20)
	rcs.shape = rbs
	roof.add_child(rcs)
	roof.position = Vector3(0, 4.0, 0)
	add_child(roof)
	AudioEngine._env_t = 0.0
	AudioEngine._indoor = 0.0
	AudioEngine._indoor_target = 0.0
	for i in range(40):
		await get_tree().process_frame
	print("  under a roof:      indoor=%s room_size=%.2f wet=%.2f" % [AudioEngine.is_indoor(), AudioEngine._reverb.room_size, AudioEngine._reverb.wet])
	AudioEngine._tail_cd = 0.0
	GameState.play_gun_fire(WeaponCatalog.WEAPONS["m4_carbine"], 1.0, -2.0) # should pick the indoor tail

	print("=== SURFACE-AWARE FOOTSTEP ===")
	GameState.play_footstep("metal", -11.0, 1.0)
	GameState.play_footstep("wood", -11.0, 1.0)
	GameState.play_footstep("gravel", -11.0, 1.0)
	GameState.play_footstep("dirt", -11.0, 1.0)
	GameState.play_footstep("concrete", -11.0, 1.0)
	print("=== RELOAD FOLEY ===")
	GameState.play_foley("mag_out", "rifle", -4.0, 1.0)
	GameState.play_foley("mag_in", "smg", -3.0, 1.0)
	GameState.play_foley("bolt", "sniper", -4.0, 1.0)
	GameState.play_foley("pump", "shotgun", -4.0, 1.0)
	GameState.play_foley("cyl", "pistol", -4.0, 1.0)
	GameState.play_foley("cloth", "lmg", -6.0, 1.0)
	print("=== BACKWARDS-COMPAT play_sfx ===")
	GameState.play_sfx("gun_rifle", -2.0, 1.0)
	GameState.play_sfx("zombie_death", -3.0, 1.0)
	GameState.play_sfx("does_not_exist_xyz", -2.0, 1.0) # must stay silent


func _process(_delta: float) -> void:
	_frame += 1
	if _frame == 90:
		print("=== ENGINE STATS ===")
		print("  ", AudioEngine.stats)
		print("=== PROBE DONE ===")
		get_tree().quit()

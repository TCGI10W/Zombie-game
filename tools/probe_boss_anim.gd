extends SceneTree
## Standalone verification probe for BossProceduralAnim.
##
## Instantiates every boss model, drives the animator through idle / walk / run /
## attack / stagger / death with a deterministic 60 Hz simulation and writes
## preview sheets so the motion can be judged by eye.
##
##   godot --path . --resolution 1280x720 -s tools/probe_boss_anim.gd -- <out_dir> [boss] [profile]
##
## <boss> is optional (gorilla | gun_zombie | juggernaut | necromancer | phantom)
## and limits the run to one model; <profile> overrides the personality.

const BossAnim := preload("res://scripts/enemies/boss_anim.gd")

const BOSSES := {
	"gorilla": {"model": "res://assets/models/boss_gorilla.glb", "profile": "gorilla", "scale": 1.35},
	"gun_zombie": {"model": "res://assets/models/boss_gun_zombie.glb", "profile": "gunner", "scale": 1.15},
	"juggernaut": {"model": "res://assets/models/boss_juggernaut.glb", "profile": "juggernaut", "scale": 1.4},
	"necromancer": {"model": "res://assets/models/boss_necromancer.glb", "profile": "caster", "scale": 1.15},
	"phantom": {"model": "res://assets/models/boss_phantom.glb", "profile": "phantom", "scale": 1.25},
}

const DT := 1.0 / 60.0
const CELL := Vector2i(426, 320)

var world: Node3D
var cam: Camera3D
var out_dir: String = "user://boss_previews"
var ctx: Dictionary = {"t": 0.0}


func _initialize() -> void:
	_run.call_deferred()


func _wait(n: int) -> void:
	for i in n:
		await process_frame


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	root.size = Vector2i(1280, 720)
	_build_world()
	var only := ""
	var profile_override := ""
	if args.size() > 1 and args[1] != "all":
		only = args[1]
	if args.size() > 2:
		profile_override = args[2]
	for key in BOSSES:
		if only != "" and key != only:
			continue
		var tag: String = key if profile_override == "" else key + "_" + profile_override
		await _run_boss(tag, BOSSES[key], profile_override)
	print("PROBE done ", out_dir)
	quit()


func _build_world() -> void:
	world = Node3D.new()
	root.add_child(world)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.15, 0.17, 0.21)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.66, 0.70, 0.78)
	env.ambient_light_energy = 0.9
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48.0, 38.0, 0.0)
	sun.light_energy = 1.6
	sun.shadow_enabled = true
	world.add_child(sun)
	# checker ground so foot sliding is visible in the previews
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	for y in 64:
		for x in 64:
			var c := Color(0.30, 0.31, 0.34) if ((x / 16 + y / 16) % 2) == 0 else Color(0.22, 0.23, 0.26)
			img.set_pixel(x, y, c)
	var tex := ImageTexture.create_from_image(img)
	var gm := StandardMaterial3D.new()
	gm.albedo_texture = tex
	gm.uv1_scale = Vector3(40.0, 40.0, 1.0)
	gm.roughness = 0.95
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(80, 80)
	ground.mesh = pm
	ground.material_override = gm
	world.add_child(ground)
	cam = Camera3D.new()
	cam.fov = 34.0
	cam.near = 0.05
	cam.far = 300.0
	world.add_child(cam)
	cam.current = true


func _shot(path: String) -> Image:
	await _wait(3)
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	img.convert(Image.FORMAT_RGBA8)
	img.save_png(path)
	print("SHOT ", path)
	return img


func _sheet(cells: Array[Image], cols: int, path: String) -> void:
	if cells.is_empty():
		return
	var rows := int(ceil(cells.size() / float(cols)))
	var sheet := Image.create(CELL.x * cols, CELL.y * rows, false, Image.FORMAT_RGBA8)
	for i in cells.size():
		var im := cells[i]
		im.resize(CELL.x, CELL.y, Image.INTERPOLATE_LANCZOS)
		sheet.blit_rect(im, Rect2i(0, 0, CELL.x, CELL.y), Vector2i((i % cols) * CELL.x, (i / cols) * CELL.y))
	sheet.save_png(path)
	print("SHEET ", path)


func _run_boss(key: String, cfg: Dictionary, profile_override: String) -> void:
	var inst: Node3D = (load(cfg["model"]) as PackedScene).instantiate()
	var scale: float = float(cfg["scale"])
	inst.scale = Vector3.ONE * scale
	world.add_child(inst)
	var profile: String = profile_override if profile_override != "" else String(cfg["profile"])
	var anim := BossAnim.new()
	var ok := anim.bind(inst, profile, scale)
	print("BOSS ", key, " bind=", ok, " profile=", profile, " scale=", scale,
		" hip=", anim.hip_height, " leg_len=", anim.leg_len, " knee=", anim.get_state()["knee"])
	if not ok:
		world.remove_child(inst)
		inst.queue_free()
		return

	var events: Array[String] = []
	var t_ref := ctx
	anim.footstep.connect(func(side: int, strength: float) -> void:
		events.append("step side=%d str=%.2f t=%.2f" % [side, strength, float(t_ref["t"])]))
	anim.attack_windup.connect(func(k: int) -> void:
		events.append("windup kind=%d t=%.2f" % [k, float(t_ref["t"])]))
	anim.attack_impact.connect(func(k: int) -> void:
		events.append("impact kind=%d t=%.2f" % [k, float(t_ref["t"])]))
	anim.attack_finished.connect(func(k: int) -> void:
		events.append("attack_end kind=%d t=%.2f" % [k, float(t_ref["t"])]))
	anim.stagger_started.connect(func(s: float) -> void:
		events.append("stagger str=%.2f t=%.2f" % [s, float(t_ref["t"])]))
	anim.death_impact.connect(func(s: float) -> void:
		events.append("death_impact str=%.2f t=%.2f" % [s, float(t_ref["t"])]))
	anim.death_finished.connect(func() -> void:
		events.append("death_end t=%.2f" % float(t_ref["t"])))

	var walk_cells: Array[Image] = []
	var run_cells: Array[Image] = []
	var act_cells: Array[Image] = []
	var stage := 0
	var stage_shot := 0
	var act_marks: Array[float] = []
	var captured_walk := 0
	var captured_run := 0
	var walk_start := -1.0
	var run_start := -1.0
	var sim_t := 0.0
	var total := 60 * 24
	for step in total:
		sim_t = step * DT
		ctx["t"] = sim_t
		var speed := 0.0
		if sim_t >= 1.0 and sim_t < 4.4:
			speed = 2.2
			if walk_start < 0.0:
				walk_start = sim_t
		elif sim_t >= 4.4 and sim_t < 7.4:
			speed = 4.6
			if run_start < 0.0:
				run_start = sim_t
		var fwd := -inst.global_basis.z
		inst.global_position += fwd * speed * DT
		var player := inst.global_position + fwd * 7.0 + Vector3(0, 1.5, 0)
		var look_local: Vector3 = (inst.global_transform.affine_inverse() * player) * scale
		anim.update(DT, "walk", speed, Vector3(0, 0, -speed / scale), 0.0, look_local)

		if sim_t >= 8.2 and stage == 0:
			stage = 1
			stage_shot = 0
			anim.start_attack()
			act_marks = [8.55, 8.85, 9.15, 9.55]
		if sim_t >= 10.2 and stage == 1:
			stage = 2
			stage_shot = 0
			anim.start_stagger(1.0, Vector3(0.3, 0, -1.0))
			act_marks = [10.35, 10.6, 11.0]
		if sim_t >= 11.8 and stage == 2:
			stage = 3
			stage_shot = 0
			anim.start_death(0)
			act_marks = [12.0, 12.5, 13.0, 13.5, 14.2]

		var side_cam := inst.global_position + Vector3(-6.2, 1.5, 0.0)
		var q_cam := inst.global_position + Vector3(-4.2, 2.3, -4.6)
		if captured_walk < 8 and walk_start >= 0.0 and sim_t >= walk_start + 1.0 + captured_walk * 0.12:
			cam.position = side_cam
			cam.look_at(inst.global_position + Vector3(0, 1.0 * scale, 0), Vector3.UP)
			walk_cells.append(await _shot("%s/walk_%s_%d.png" % [out_dir, key, captured_walk]))
			captured_walk += 1
		elif captured_run < 8 and run_start >= 0.0 and sim_t >= run_start + 1.0 + captured_run * 0.09:
			cam.position = side_cam
			cam.look_at(inst.global_position + Vector3(0, 1.0 * scale, 0), Vector3.UP)
			run_cells.append(await _shot("%s/run_%s_%d.png" % [out_dir, key, captured_run]))
			captured_run += 1
		elif stage > 0 and stage_shot < act_marks.size() and sim_t >= act_marks[stage_shot]:
			var torso := inst.find_child("Torso", true, false) as Node3D
			var focus: Vector3 = torso.global_position if torso else inst.global_position + Vector3(0, 0.95 * scale, 0)
			cam.position = focus + Vector3(-4.6, 2.6, -5.2)
			cam.look_at(focus, Vector3.UP)
			act_cells.append(await _shot("%s/act_%s_%d.png" % [out_dir, key, act_cells.size()]))
			stage_shot += 1
		if captured_walk >= 8 and captured_run >= 8 and act_cells.size() >= 12:
			break

	_sheet(walk_cells, 4, "%s/%s_walk.png" % [out_dir, key])
	_sheet(run_cells, 4, "%s/%s_run.png" % [out_dir, key])
	_sheet(act_cells, 4, "%s/%s_actions.png" % [out_dir, key])
	print("STATE ", key, " ", anim.get_state())
	for e in events:
		print("EVENT ", key, " ", e)
	world.remove_child(inst)
	inst.queue_free()
	await _wait(2)

extends SceneTree
# Renders every zombie animation state to PNGs and stitches a contact sheet.
#
#   godot --path . -s tools/zombie_anim_render.gd -- [out_dir]
#
# Needs a real (non-headless) run: it opens a window, poses one zombie in
# each state and grabs the viewport.

const ZombieRigScript := preload("res://scripts/enemies/zombie_rig.gd")
const SkinRigAdapterScript := preload("res://scripts/enemies/skin_rig_adapter.gd")
const Anim := preload("res://scripts/enemies/zombie_anim.gd")

const MODEL := "res://assets/models/zombie_walker_v2.glb"
const DT := 1.0 / 60.0
const CELL := 384
const COLS := 5

# One 3/4 view hides cross-body twisting and floor penetration, so every state
# is also shot head-on and from the side.
const VIEWS := [
	{"tag": "", "pos": Vector3(2.3, 1.25, -3.3), "look": Vector3(0.0, 0.92, 0.0)},
	{"tag": "_front", "pos": Vector3(0.0, 1.25, -3.95), "look": Vector3(0.0, 0.92, 0.0)},
	{"tag": "_side", "pos": Vector3(3.95, 1.25, 0.0), "look": Vector3(0.0, 0.92, 0.0)},
]

# label, mode, speed, frames, extras
const SHOTS := [
	{"label": "idle_a", "mode": "idle", "speed": 0.0, "frames": 90, "variant": 0},
	{"label": "idle_b", "mode": "idle", "speed": 0.0, "frames": 150, "variant": 1},
	{"label": "idle_c", "mode": "idle", "speed": 0.0, "frames": 120, "variant": 2},
	{"label": "walk_a 1.2", "mode": "walk", "speed": 1.2, "frames": 20, "variant": 0, "limp": false},
	{"label": "walk_a 1.2 (b)", "mode": "walk", "speed": 1.2, "frames": 48, "variant": 0, "limp": false},
	{"label": "walk_limp 1.6", "mode": "walk", "speed": 1.6, "frames": 30, "variant": 0, "limp": true},
	{"label": "walk_b 2.8", "mode": "walk", "speed": 2.8, "frames": 24, "variant": 0, "limp": false},
	{"label": "run 4.0", "mode": "run", "speed": 4.0, "frames": 20, "variant": 0, "limp": false},
	{"label": "sprint 5.6", "mode": "run", "speed": 5.6, "frames": 16, "variant": 0, "limp": false},
	{"label": "reach", "mode": "walk", "speed": 1.6, "frames": 40, "variant": 0, "limp": false,
		"look": Vector3(0.15, 1.35, -1.1), "reach": 1.0},
	{"label": "attack_slam", "mode": "walk", "speed": 1.2, "frames": 22, "variant": 0, "limp": false,
		"attack": 0, "attack_len": 0.8},
	{"label": "attack_hook", "mode": "walk", "speed": 1.2, "frames": 22, "variant": 0, "limp": false,
		"attack": 1, "attack_len": 0.8},
	{"label": "attack_lunge", "mode": "walk", "speed": 1.2, "frames": 26, "variant": 0, "limp": false,
		"attack": 2, "attack_len": 0.8},
	{"label": "hit_head", "mode": "walk", "speed": 1.2, "frames": 12, "variant": 0, "limp": false, "hit": "head"},
	{"label": "hit_stagger", "mode": "walk", "speed": 1.2, "frames": 16, "variant": 0, "limp": false, "hit": "torso"},
	{"label": "hit_leg", "mode": "walk", "speed": 1.2, "frames": 18, "variant": 0, "limp": false, "hit": "leg_l"},
	{"label": "stunned", "mode": "stunned", "speed": 0.0, "frames": 90, "variant": 0},
	{"label": "climb", "mode": "climb", "speed": 1.0, "frames": 40, "variant": 0},
	{"label": "crawl", "mode": "crawl", "speed": 0.8, "frames": 60, "variant": 0},
	{"label": "rise", "mode": "rise", "speed": 0.0, "frames": 75, "variant": 0},
	{"label": "death_back", "mode": "dead", "speed": 0.0, "frames": 100, "variant": 0, "dead": "back", "hips": 1.0},
	{"label": "death_fwd", "mode": "dead", "speed": 0.0, "frames": 100, "variant": 0, "dead": "forward", "hips": 1.0},
	{"label": "death_side", "mode": "dead", "speed": 0.0, "frames": 100, "variant": 0, "dead": "side", "hips": 1.0},
	{"label": "death_back (tween)", "mode": "dead", "speed": 0.0, "frames": 100, "variant": 0, "dead": "back", "hips": 0.0},
]

var _out_dir := "user://zombie_anim_shots"
var _model: Node3D = null


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		_out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(_out_dir)
	root.size = Vector2i(CELL, CELL)

	var scene := Node3D.new()
	root.add_child(scene)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.16, 0.17, 0.2)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.57, 0.62)
	env.ambient_light_energy = 1.0
	var we := WorldEnvironment.new()
	we.environment = env
	scene.add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48.0, 38.0, 0.0)
	sun.light_energy = 1.5
	sun.shadow_enabled = true
	scene.add_child(sun)

	# Floor the foot IK can raycast against
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(30.0, 0.2, 30.0)
	cs.shape = box
	floor_body.add_child(cs)
	var fm := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(30.0, 30.0)
	fm.mesh = pm
	var fmat := StandardMaterial3D.new()
	fmat.albedo_color = Color(0.3, 0.31, 0.33)
	fm.material_override = fmat
	floor_body.add_child(fm)
	floor_body.position = Vector3(0.0, -0.1, 0.0)
	scene.add_child(floor_body)

	var cam := Camera3D.new()
	cam.position = Vector3(2.3, 1.25, -3.3)
	cam.fov = 38.0
	scene.add_child(cam)
	cam.look_at(Vector3(0.0, 0.92, 0.0), Vector3.UP)
	cam.current = true

	var packed: PackedScene = load(MODEL)
	var inst := packed.instantiate()
	_model = inst
	scene.add_child(inst)
	var proxies = SkinRigAdapterScript.attach(inst)
	var rig = ZombieRigScript.new()
	if not rig.bind(proxies if proxies else inst):
		push_error("rig.bind failed")
		quit(1)
		return
	rig.twitch_amt = 0.0
	await physics_frame
	await physics_frame

	var per_view := {}
	for v in VIEWS:
		per_view[v["tag"]] = [] as Array[Image]

	for i in SHOTS.size():
		var s: Dictionary = SHOTS[i]
		_pose(rig, s)
		for v in VIEWS:
			cam.position = v["pos"]
			cam.look_at(v["look"], Vector3.UP)
			for k in 2:
				await process_frame
			await RenderingServer.frame_post_draw
			var img := root.get_texture().get_image()
			if img == null:
				push_error("no viewport image for %s" % s["label"])
				continue
			img.convert(Image.FORMAT_RGB8)
			var safe := String(s["label"]).replace(" ", "_").replace("(", "").replace(")", "")
			img.save_png("%s/%02d_%s%s.png" % [_out_dir, i, safe, v["tag"]])
			per_view[v["tag"]].append(_square(img))
		print("shot %2d  %s" % [i, s["label"]])

	# contact sheet per view
	for v in VIEWS:
		var shots: Array = per_view[v["tag"]]
		var rows := int(ceil(float(shots.size()) / float(COLS)))
		var sheet := Image.create(COLS * CELL, rows * CELL, false, Image.FORMAT_RGB8)
		sheet.fill(Color(0.1, 0.1, 0.12))
		for i in shots.size():
			var img: Image = shots[i]
			var cx := (i % COLS) * CELL
			var cy := (i / COLS) * CELL
			sheet.blit_rect(img, Rect2i(0, 0, CELL, CELL), Vector2i(cx, cy))
		var sheet_path := "%s/contact_sheet%s.png" % [_out_dir, v["tag"]]
		sheet.save_png(sheet_path)
		print("contact sheet: ", sheet_path, "  (", COLS, "x", rows, " cells)")
	quit(0)


# The window is 16:9, so squash-to-square would distort every limb. Crop the
# centre square instead.
func _square(img: Image) -> Image:
	var side := mini(img.get_width(), img.get_height())
	var out := img.get_region(Rect2i((img.get_width() - side) / 2, (img.get_height() - side) / 2, side, side))
	out.resize(CELL, CELL, Image.INTERPOLATE_LANCZOS)
	return out


func _pose(rig, s: Dictionary) -> void:
	rig._state = ""
	rig.attack_t = -1.0
	rig._hit_t = -1.0
	if _model:
		_model.transform = Transform3D.IDENTITY
	rig.stagger = 0.0
	rig.death_hips_w = float(s.get("hips", 0.0))
	var variant: int = int(s.get("variant", 0))
	if variant != 0:
		var names := ["idle_a", "idle_b", "idle_c"]
		rig._idle = Anim.clip(names[variant])
	if s.has("limp"):
		rig._loco = _loco_set(bool(s["limp"]))
	var mode: String = s["mode"]
	var spd: float = float(s["speed"])
	var extra := {
		"vel": Vector3(0.0, 0.0, -spd),
		"look_local": s.get("look", Vector3.ZERO),
		"reach_w": float(s.get("reach", 0.0)),
		"airborne": false,
		"yaw_rate": 0.0,
	}
	if s.has("dead"):
		rig.set_dead_pose(s["dead"])
	if s.has("attack"):
		rig.start_attack(float(s.get("attack_len", 0.8)))
		rig.attack_kind = int(s["attack"])
		rig._attack_clip = rig._attacks[int(s["attack"])]
	if s.has("hit"):
		rig.hit(1.5, Vector3(0.7, 0.0, 1.0), s["hit"])
	var n: int = int(s.get("frames", 60))
	for i in n:
		rig.update(DT, mode, spd, extra)
	# Mirror zombie_enemy.gd's scripted death: with death_hips_w below 0.5 the
	# owner tips the whole visual root instead of the clip carrying the pelvis.
	if _model and s.has("dead") and float(s.get("hips", 0.0)) < 0.5:
		var ang := 84.0 if String(s["dead"]) == "back" else -84.0
		_model.rotation.x = deg_to_rad(ang)
		_model.position.y = 0.14


func _loco_set(use_limp: bool) -> Array:
	var out: Array = []
	var src: Array = ZombieRigScript.LOCO_LIMP if use_limp else ZombieRigScript.LOCO
	for e in src:
		var c = Anim.clip(e[0])
		if c != null:
			out.append([c, float(e[1])])
	return out

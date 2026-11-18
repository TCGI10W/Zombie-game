extends SceneTree
## Weapon audit probe: renders every weapon in first person (hip / ADS / reload),
## in the menu (gunsmith preview) and as a 3rd-person world gun, and prints mesh
## stats (tris, textures, near-plane clipping, floating parts, sight alignment).
## Windowed:  godot --path . --resolution 1280x720 -s tools/probe_weapon_audit.gd -- --out=<dir> [--only=a,b]
## Headless (stats only): add --headless and --stats.

const HIP_POS := Vector3(0.19, -0.2, -0.36)
const CELL := Vector2i(320, 180)
const STUDIO_CELL := Vector2i(480, 270)
const COLS := 8
const VIEWS := ["studio", "hip", "ads", "reload", "world"]

var _vp: SubViewport
var _cam: Camera3D
var _stage: Node3D
var _out := "user://weapon_audit"
var _stats_only := false
var _wrb: GDScript


func _initialize() -> void:
	_run.call_deferred()


func _wait(n: int) -> void:
	for i in n:
		await process_frame


func _arg(key: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % key):
			return a.substr(key.length() + 3)
	return def


func _run() -> void:
	_wrb = load("res://scripts/weapons/weapon_rig_builder.gd") as GDScript
	_out = _arg("out", _out)
	_stats_only = "--stats" in OS.get_cmdline_user_args()
	DirAccess.make_dir_recursive_absolute(_out)

	var weapons: Dictionary = (load("res://scripts/weapons/weapon_catalog.gd") as GDScript).get_script_constant_map()["WEAPONS"]
	var ids: Array = weapons.keys()
	var only := _arg("only", "")
	if only != "":
		ids = Array(only.split(","))
	_build_stage()
	var sheets := {}
	for v in VIEWS:
		var rows := int(ceil(float(ids.size()) / COLS))
		var cs := STUDIO_CELL if v == "studio" else CELL
		sheets[v] = Image.create(cs.x * COLS, cs.y * rows, false, Image.FORMAT_RGBA8)
		(sheets[v] as Image).fill(Color(0.05, 0.05, 0.06))
	var i := 0
	for id in ids:
		var w_id := String(id)
		var cfg: Dictionary = weapons[w_id]
		print("ORDER %d %s" % [i, w_id])
		_stats(w_id, cfg)
		if not _stats_only:
			for v in VIEWS:
				var img := await _shot(w_id, cfg, String(v))
				if img != null:
					img.convert(Image.FORMAT_RGBA8)
					var cs := STUDIO_CELL if String(v) == "studio" else CELL
					img.resize(cs.x, cs.y, Image.INTERPOLATE_LANCZOS)
					(sheets[v] as Image).blit_rect(img, Rect2i(Vector2i.ZERO, cs), Vector2i((i % COLS) * cs.x, (i / COLS) * cs.y))
		i += 1
	if not _stats_only:
		for v in VIEWS:
			(sheets[v] as Image).save_png("%s/sheet_%s.png" % [_out, v])
		print("AUDIT sheets written to ", ProjectSettings.globalize_path(_out))
	quit()


func _build_stage() -> void:
	_vp = SubViewport.new()
	_vp.size = Vector2i(960, 540)
	_vp.msaa_3d = Viewport.MSAA_4X
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.own_world_3d = true
	root.add_child(_vp)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.32, 0.34, 0.37)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.55, 0.57, 0.6)
	e.ambient_light_energy = 0.7
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	_vp.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, -30, 0)
	sun.light_energy = 1.6
	_vp.add_child(sun)
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-20, 150, 0)
	fill.light_energy = 0.5
	_vp.add_child(fill)
	_cam = Camera3D.new()
	_cam.near = 0.025
	_vp.add_child(_cam)
	_cam.current = true
	_stage = Node3D.new()
	_vp.add_child(_stage)


func _clear_stage() -> void:
	for c in _stage.get_children():
		_stage.remove_child(c)
		c.free()


func _load_vm(cfg: Dictionary) -> Node3D:
	var path := String(cfg.get("model", ""))
	if not ResourceLoader.exists(path):
		return null
	return (load(path) as PackedScene).instantiate() as Node3D


func _shot(w_id: String, cfg: Dictionary, view: String) -> Image:
	_clear_stage()
	_stage.rotation = Vector3.ZERO
	_cam.transform = Transform3D.IDENTITY
	_cam.fov = 75.0
	if view in ["hip", "ads", "reload"]:
		var gun := _load_vm(cfg)
		if gun == null:
			return null
		var rig := Node3D.new()
		_stage.add_child(rig)
		rig.add_child(gun)
		_wrb.decorate_viewmodel(gun, w_id, cfg.duplicate(true))
		rig.position = HIP_POS
		if view == "ads":
			var anchor := gun.find_child("SightAnchor", true, false) as Node3D
			var base_ads: Vector3 = cfg.get("ads_pos", Vector3(0.0, -0.075, -0.32))
			if anchor != null:
				var a: Vector3 = gun.scale * anchor.position
				var ads_z: float = minf(base_ads.z, -0.18 - a.z)
				rig.position = Vector3(-a.x, -a.y, ads_z)
			else:
				rig.position = base_ads
			_cam.fov = float(cfg.get("ads_fov", 60.0))
		elif view == "reload":
			rig.rotation_degrees = Vector3(18, 12, 28)
			rig.position = HIP_POS + Vector3(-0.04, -0.03, 0.02)
			var mag := gun.find_child("MagPivot", true, false) as Node3D
			if mag != null:
				mag.position += Vector3(0, -0.14, 0.02)
	elif view == "studio":
		var gs_node: Node3D = _wrb.build_gunsmith_weapon(w_id, [], "factory")
		_stage.add_child(gs_node)
		gs_node.position = Vector3.ZERO
		gs_node.rotation_degrees = Vector3(0, 112, 0)
		var sb := _aabb(_stage)
		gs_node.position = -sb.get_center()
		var sspan := maxf(sb.size.x * 0.62, maxf(sb.size.y * 1.1, sb.size.z * 0.62))
		_cam.fov = 30.0
		_cam.position = Vector3(0.0, sspan * 0.55, sspan * 2.1)
		_cam.look_at(Vector3.ZERO, Vector3.UP)
	elif view == "menu":
		var g: Node3D = _wrb.build_gunsmith_weapon(w_id, [], "factory")
		_stage.add_child(g)
		var span := float(g.get_meta("span", 0.7))
		_cam.position = Vector3(0.0, 0.0, span * 1.25)
		g.rotation_degrees = Vector3(0, 90, 0)
		_cam.fov = 50.0
	else:
		var root3 := Node3D.new()
		_stage.add_child(root3)
		_wrb.build_world_gun(root3, w_id, "factory", [])
		root3.rotation_degrees = Vector3(0, 90, 0)
		var aabb := _aabb(root3)
		root3.position = -aabb.get_center()
		var span := maxf(maxf(aabb.size.x, aabb.size.y), aabb.size.z)
		_cam.position = Vector3(0, 0, span * 1.3)
		_cam.fov = 50.0
	await _wait(4)
	return _vp.get_texture().get_image()


func _aabb(n: Node3D) -> AABB:
	var out := AABB()
	var first := true
	for m in n.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi.mesh == null or not mi.is_visible_in_tree():
			continue
		var xf := n.global_transform.affine_inverse() * mi.global_transform
		var b := xf * mi.get_aabb()
		if first:
			out = b
			first = false
		else:
			out = out.merge(b)
	return out


func _mesh_tris(m: Mesh) -> int:
	var t := 0
	for s in m.get_surface_count():
		var arr := m.surface_get_arrays(s)
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		if idx.size() > 0:
			t += idx.size() / 3
		else:
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			t += v.size() / 3
	return t


func _tex_desc(m: Mesh, mi: MeshInstance3D) -> PackedStringArray:
	var out := PackedStringArray()
	for s in m.get_surface_count():
		var mat := mi.get_active_material(s) as BaseMaterial3D
		if mat == null:
			continue
		if mat.albedo_texture != null:
			out.append("%dx%d" % [mat.albedo_texture.get_width(), mat.albedo_texture.get_height()])
	return out


func _stats(w_id: String, cfg: Dictionary) -> void:
	var gun := _load_vm(cfg)
	if gun == null:
		print("AUDIT %s MISSING model %s" % [w_id, cfg.get("model", "")])
		return
	root.add_child(gun)
	_wrb.decorate_viewmodel(gun, w_id, cfg.duplicate(true))
	var tris := 0
	var arm_tris := 0
	var texs := {}
	var boxes: Array = []
	var near_hits := 0
	for m in gun.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi.mesh == null or not mi.is_visible_in_tree():
			continue
		var n := _mesh_tris(mi.mesh)
		var low := String(mi.get_path()).to_lower()
		if "arm" in low or "glove" in low or "hand" in low or "body_ct" in low:
			arm_tris += n
			continue
		tris += n
		for t in _tex_desc(mi.mesh, mi):
			texs[t] = true
		var xf := gun.global_transform.affine_inverse() * mi.global_transform
		var b: AABB = xf * mi.get_aabb()
		boxes.append([String(mi.name), b])
		# near-plane clipping at hip: model sits at HIP_POS in camera space
		var cam_b := AABB(b.position * gun.scale + HIP_POS, b.size * gun.scale)
		if cam_b.end.z > -0.025:
			near_hits += 1
	# floating parts: a box that doesn't touch any other box (with 4 mm slack)
	var floating := PackedStringArray()
	for a in boxes:
		var ba: AABB = (a[1] as AABB).grow(0.004)
		var touch := false
		for b in boxes:
			if b == a:
				continue
			if ba.intersects(b[1] as AABB):
				touch = true
				break
		if not touch and boxes.size() > 1:
			floating.append(String(a[0]))
	var gun_box := AABB()
	for bx in boxes:
		gun_box = (bx[1] as AABB) if gun_box.size == Vector3.ZERO else gun_box.merge(bx[1] as AABB)
	var mzv: Vector2 = cfg.get("muzzle", Vector2.ZERO)
	var muzzle_gap := mzv.y + gun_box.position.z  # >0: flash floats ahead of the barrel
	var anchor := gun.find_child("SightAnchor", true, false) as Node3D
	var sight := "none"
	if anchor != null:
		sight = "(%.3f,%.3f,%.3f)" % [anchor.position.x, anchor.position.y, anchor.position.z]
	var wroot := Node3D.new()
	root.add_child(wroot)
	_wrb.build_world_gun(wroot, w_id, "factory", [])
	var wtris := 0
	for m in wroot.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi.mesh != null:
			wtris += _mesh_tris(mi.mesh)
	print("AUDIT %s | vm=%s tris=%d arms=%d tex=%s | world=%s tris=%d | sight=%s nearclip=%d muzzle_gap=%.3f floating=%s" % [
		w_id, String(cfg.get("model", "")).get_file(), tris, arm_tris, ",".join(PackedStringArray(texs.keys())),
		_wrb._world_gun_path(String(cfg.get("class", "rifle")), w_id).get_file(), wtris, sight, near_hits, muzzle_gap, ",".join(floating)])
	gun.free()
	wroot.free()

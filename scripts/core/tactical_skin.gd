class_name TacticalSkin
extends RefCounted
# Dresses the survivor model and the first-person arms in the baked tactical
# PBR sets (tools/bake_pbr_tiles.py) and adds emoji face gear.
#
# apply(): swaps textures surface by surface, matched on the material names
#   the Blender generators gave the GLB parts (Sleeve, Glove, Vest, ...). The
#   models' own UVs are kept: every part is a per-object unwrap at UV scale 1,
#   which is how the old tiled textures were mapped too.
# add_face_gear(): builds a curved shell in front of the face, attached to the
#   Head bone, with UVs laid out in the same front projection the face decals
#   were baked in ("mask" = painted skull mask, "visor" = amber LED visor).

const TEX := "res://assets/textures/%s_%s.png"

# GLB material name (before any ".001") -> texture set prefix.
const SURFACE_SETS := {
	"Sleeve": "char_ripstop",
	"Uniform": "char_ripstop",
	"GearCamo": "char_ripstop",
	"Glove": "char_gloves",
	"GearLeather": "char_gloves",
	"Cuff": "gear_cordura",
	"Vest": "gear_cordura",
	"Pouch": "gear_cordura",
	"PackCanvas": "gear_cordura",
	"GearSteel": "gear_hardware",
	"SurvivorSkin": "char_skin",
}
# Per set: metallic (the baked albedo already holds the colour).
const SET_METALLIC := {"gear_hardware": 0.35, "tac_polymer": 0.0}
# Glove knuckle pads get the glossy knurled carbon-polymer look.
const KNUCKLE_SET := "tac_polymer"

# Face gear placement in the survivor model's skeleton space (face looks -Z).
const FACE_CENTER_Y := 1.695
const FACE_GEAR := {
	# decal size (m), outline size (m), outline power (2 = oval, 4 = squircle),
	# depth of the shell's front, emission energy
	"mask": {"prefix": "mask_emoji", "decal": Vector2(0.20, 0.20), "outline": Vector2(0.17, 0.215),
		"power": 2.0, "front_z": -0.205, "energy": 0.0},
	"visor": {"prefix": "visor_emoji", "decal": Vector2(0.182, 0.119), "outline": Vector2(0.176, 0.114),
		"power": 4.0, "front_z": -0.21, "energy": 4.8},
}

static var _mat_cache: Dictionary = {}
static var _tex_cache: Dictionary = {}
static var _head_anchor_cache: Dictionary = {}

const UNIFORM_MAT_NAMES := ["Body_CT_1", "Upper Body", "Bottom Body", "Body", "Cloth", "cape", "pants"]
const KIT_MAT_NAMES := ["Combat_Kit_CT_1", "BackPack_Kit_CT_1", "Helmet", "Armor"]


static func _tex(prefix: String, map: String) -> Texture2D:
	var path := TEX % [prefix, map]
	if not _tex_cache.has(path):
		_tex_cache[path] = load(path) if ResourceLoader.exists(path) else null
	return _tex_cache[path]


static func _set_material(base: Material, prefix: String) -> Material:
	var key := "%s|%s" % [prefix, base.get_instance_id() if base else 0]
	if _mat_cache.has(key):
		return _mat_cache[key]
	var albedo := _tex(prefix, "albedo")
	if albedo == null:
		_mat_cache[key] = base
		return base
	var m: StandardMaterial3D = base.duplicate() if base is StandardMaterial3D else StandardMaterial3D.new()
	m.albedo_color = Color.WHITE
	m.albedo_texture = albedo
	m.roughness = 1.0
	m.roughness_texture = _tex(prefix, "rough")
	var nrm := _tex(prefix, "normal")
	m.normal_enabled = nrm != null
	m.normal_texture = nrm
	m.normal_scale = 1.0
	m.metallic = float(SET_METALLIC.get(prefix, 0.0))
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_mat_cache[key] = m
	return m


# Re-textures every matching surface under `root`. Safe to call on any model:
# surfaces with unknown material names are left alone.
static func apply(root: Node) -> void:
	if root == null:
		return
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		var knuckle := String(mi.name).begins_with("Knuckle")
		for s in mi.mesh.get_surface_count():
			var base := mi.mesh.surface_get_material(s)
			if base == null:
				continue
			var prefix := KNUCKLE_SET if knuckle else String(SURFACE_SETS.get(base.resource_name.get_slice(".", 0), ""))
			if prefix != "":
				mi.set_surface_override_material(s, _set_material(base, prefix))


# Adds face gear to a survivor-style model (needs a Skeleton3D with a "Head"
# bone). style: "mask" or "visor". Returns the shell, or null.
static func add_face_gear(model: Node, style: String) -> MeshInstance3D:
	if model == null or not FACE_GEAR.has(style):
		return null
	var found := model.find_children("*", "Skeleton3D", true, false)
	if found.is_empty():
		return null
	var skel := found[0] as Skeleton3D
	var head := skel.find_bone("Head")
	if head < 0:
		return null
	var cfg: Dictionary = FACE_GEAR[style]
	var att := BoneAttachment3D.new()
	att.name = "FaceGear"
	att.bone_name = "Head"
	skel.add_child(att)
	var mi := MeshInstance3D.new()
	mi.name = "FaceGear_" + style
	mi.mesh = _face_shell(cfg)
	mi.material_override = _face_material(cfg)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# The shell is built in skeleton space; undo the head bone's rest pose.
	mi.transform = skel.get_bone_global_rest(head).affine_inverse()
	att.add_child(mi)
	return mi


static func _face_material(cfg: Dictionary) -> StandardMaterial3D:
	var prefix := String(cfg["prefix"])
	var key := "face|" + prefix
	if _mat_cache.has(key):
		return _mat_cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_texture = _tex(prefix, "albedo")
	m.roughness_texture = _tex(prefix, "rough")
	m.normal_enabled = true
	m.normal_texture = _tex(prefix, "normal")
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	var energy := float(cfg["energy"])
	if energy > 0.0:
		m.emission_enabled = true
		m.emission_texture = _tex(prefix, "emission")
		m.emission = Color.BLACK  # ADD operator: colour + texture, so only the LEDs glow
		m.emission_energy_multiplier = energy
		m.clearcoat_enabled = true  # polycarbonate visor: Coat 1.0 / 0.04
		m.clearcoat = 1.0
		m.clearcoat_roughness = 0.04
	_mat_cache[key] = m
	return m


# Curved shell in front of the face. Vertex (x, y) maps straight to decal UVs:
# the viewer's right is -X, image rows run top-down.
static func _face_shell(cfg: Dictionary) -> ArrayMesh:
	var decal: Vector2 = cfg["decal"]
	var outline: Vector2 = cfg["outline"]
	var power := float(cfg["power"])
	var front_z := float(cfg["front_z"])
	var res := 36
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var inside := PackedByteArray()
	for j in res + 1:
		for i in res + 1:
			var u := float(i) / res
			var v := float(j) / res
			var x := (0.5 - u) * decal.x
			var y := FACE_CENTER_Y + (0.5 - v) * decal.y
			var rx := absf(2.0 * x / outline.x)
			var ry := absf(2.0 * (y - FACE_CENTER_Y) / outline.y)
			var r := pow(pow(rx, power) + pow(ry, power), 1.0 / power)
			# Wraps back toward the ears/chin so the shell hugs the head.
			var z := front_z + 0.065 * pow(minf(r, 1.2), 2.0)
			verts.append(Vector3(x, y, z))
			uvs.append(Vector2(u, v))
			inside.append(1 if r <= 1.0 else 0)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in verts.size():
		st.set_uv(uvs[k])
		st.add_vertex(verts[k])
	for j in res:
		for i in res:
			var a := j * (res + 1) + i
			var b := a + 1
			var c := a + res + 1
			var d := c + 1
			if inside[a] + inside[b] + inside[c] + inside[d] < 4:
				continue
			# Front faces point -Z (toward whoever looks at the face).
			st.add_index(a); st.add_index(b); st.add_index(c)
			st.add_index(b); st.add_index(d); st.add_index(c)
	st.generate_normals()
	st.generate_tangents()
	return st.commit()


static func _rel_transform_to_skel(n: Node3D, skel: Skeleton3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node = n
	while cur != null and cur != skel:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	if cur == skel:
		return xf
	if skel.is_inside_tree() and n.is_inside_tree():
		return skel.global_transform.affine_inverse() * n.global_transform
	return n.transform


static func _get_head_face_anchor(skel: Skeleton3D, inst: Node) -> Vector3:
	var head_idx := skel.find_bone("Head")
	if head_idx < 0:
		return Vector3(0.0, 0.072, 0.150)
	var head_rest := skel.get_bone_global_rest(head_idx)
	var cache_key := String(inst.scene_file_path)
	if cache_key == "":
		cache_key = "%d_%d" % [skel.get_bone_count(), int(round(head_rest.origin.y * 1000.0))]
	if _head_anchor_cache.has(cache_key):
		return _head_anchor_cache[cache_key] as Vector3

	var max_z := -1.0
	var y_lo := head_rest.origin.y + 0.02
	var y_hi := head_rest.origin.y + 0.11
	for child in inst.find_children("*", "MeshInstance3D", true, false):
		var mi := child as MeshInstance3D
		if mi == null or mi.mesh == null or String(mi.name) == "CustomFaceGear" or mi.get_parent().name == "MaskHolder":
			continue
		var rel_xf := _rel_transform_to_skel(mi, skel)
		for s_idx in mi.mesh.get_surface_count():
			var arrays := mi.mesh.surface_get_arrays(s_idx)
			if arrays.size() <= Mesh.ARRAY_VERTEX:
				continue
			var verts = arrays[Mesh.ARRAY_VERTEX]
			if not (verts is PackedVector3Array):
				continue
			for v in verts:
				var p: Vector3 = rel_xf * v
				if p.y >= y_lo and p.y <= y_hi and absf(p.x) <= 0.085:
					if p.z > max_z:
						max_z = p.z
	if max_z < 0.05:
		max_z = 0.150
	else:
		max_z = clampf(max_z, 0.125, 0.175)
	var eye_y := clampf(head_rest.origin.y + 0.072, 1.625, 1.652)
	var local_anchor := head_rest.affine_inverse() * Vector3(0.0, eye_y, max_z + 0.006)
	_head_anchor_cache[cache_key] = local_anchor
	return local_anchor


static func _ensure_orig_mats(mi: MeshInstance3D) -> Array:
	if mi.has_meta("_orig_surf_mats"):
		return mi.get_meta("_orig_surf_mats") as Array
	var arr: Array = []
	var cnt := mi.mesh.get_surface_count()
	arr.resize(cnt)
	for i in cnt:
		arr[i] = mi.mesh.surface_get_material(i)
	mi.set_meta("_orig_surf_mats", arr)
	return arr


static func _tint_material(base: Material, tint: Color) -> StandardMaterial3D:
	var key := "tint|%d|%s" % [base.get_instance_id() if base != null else 0, tint.to_html()]
	if _mat_cache.has(key):
		return _mat_cache[key] as StandardMaterial3D
	var std := (base.duplicate() if base is StandardMaterial3D else StandardMaterial3D.new()) as StandardMaterial3D
	if base != null:
		std.resource_name = base.resource_name
	std.albedo_color = Color(
		clampf(std.albedo_color.r * tint.r, 0.0, 2.0),
		clampf(std.albedo_color.g * tint.g, 0.0, 2.0),
		clampf(std.albedo_color.b * tint.b, 0.0, 2.0),
		std.albedo_color.a
	)
	_mat_cache[key] = std
	return std


static func _remove_custom_face_gear(inst: Node) -> void:
	for c in inst.find_children("CustomFaceGear", "", true, false):
		if c.get_parent():
			c.get_parent().remove_child(c)
		c.queue_free()


static func apply_operator_appearance(inst: Node, app: Dictionary, team_holo_override: Variant = null) -> void:
	if inst == null:
		return
	var camo_id := String(app.get("camo", "factory"))
	var mask_id := String(app.get("mask", "native"))
	var accent_id := String(app.get("accent", "amber"))
	var camo_cfg: Dictionary = GameState.OPERATOR_CAMOS.get(camo_id, GameState.OPERATOR_CAMOS["factory"])
	var uniform_tint: Color = camo_cfg.get("uniform_tint", Color.WHITE) as Color
	var kit_tint: Color = camo_cfg.get("kit_tint", Color.WHITE) as Color
	var accent_col: Color = (team_holo_override as Color) if (team_holo_override is Color) else GameState.get_accent_color(accent_id)

	_remove_custom_face_gear(inst)

	# 1) Uniform & tactical kit camo tinting preserving 2K albedo/normal/ORM maps
	for child in inst.find_children("*", "MeshInstance3D", true, false):
		var mi := child as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var orig_mats := _ensure_orig_mats(mi)
		for s_idx in mi.mesh.get_surface_count():
			var base: Material = orig_mats[s_idx] if s_idx < orig_mats.size() else mi.mesh.surface_get_material(s_idx)
			if base == null:
				continue
			var mname := String(base.resource_name).get_slice(".", 0)
			if mname == "MAT_Mask_Holo_Brow":
				continue
			if camo_id == "factory":
				if mi.get_surface_override_material(s_idx) != null:
					mi.set_surface_override_material(s_idx, base)
			elif UNIFORM_MAT_NAMES.has(mname):
				mi.set_surface_override_material(s_idx, _tint_material(base, uniform_tint))
			elif KIT_MAT_NAMES.has(mname):
				mi.set_surface_override_material(s_idx, _tint_material(base, kit_tint))
			elif mi.get_surface_override_material(s_idx) != null:
				mi.set_surface_override_material(s_idx, base)

	# 2) Modular 3D Mask / Emoji Visor mounted via BoneAttachment3D onto Head (+Z forward)
	var custom_mask := mask_id != "native" and GameState.OPERATOR_MASKS.has(mask_id)
	# Models with a built-in face mask (WARDEN's "Face_Mask" visor) swap it for the picked one.
	for fm in inst.find_children("Face_Mask*", "MeshInstance3D", true, false):
		(fm as MeshInstance3D).visible = not custom_mask
	if custom_mask:
		var mcfg: Dictionary = GameState.OPERATOR_MASKS[mask_id]
		var mpath := String(mcfg.get("model", ""))
		var led_path := String(mcfg.get("led_tex", ""))
		var found := inst.find_children("*", "Skeleton3D", true, false)
		if mpath != "" and ResourceLoader.exists(mpath) and not found.is_empty():
			var skel := found[0] as Skeleton3D
			var head_idx := skel.find_bone("Head")
			if head_idx >= 0:
				var ba := BoneAttachment3D.new()
				ba.name = "CustomFaceGear"
				ba.bone_name = "Head"
				skel.add_child(ba)
				var holder := Node3D.new()
				holder.name = "MaskHolder"
				holder.position = _get_head_face_anchor(skel, inst)
				ba.add_child(holder)
				var mask_ps := load(mpath) as PackedScene
				if mask_ps != null:
					var mask_inst := mask_ps.instantiate() as Node3D
					if mask_inst != null:
						holder.add_child(mask_inst)
						_configure_mask_materials(mask_inst, led_path, accent_col)

	SkinRigAdapter.tint_operator_holo(inst, accent_col)


static func _configure_mask_materials(mask_inst: Node, led_path: String, accent_col: Color) -> void:
	for child in mask_inst.find_children("*", "MeshInstance3D", true, false):
		var mi := child as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for s_idx in mi.mesh.get_surface_count():
			var base := mi.mesh.surface_get_material(s_idx)
			if base == null:
				continue
			var mname := String(base.resource_name)
			if mname.begins_with("MAT_Visor_Screen"):
				var skey := "visor_scr|%s|%s" % [led_path, accent_col.to_html()]
				var scr: StandardMaterial3D = _mat_cache.get(skey) as StandardMaterial3D
				if scr == null:
					scr = (base.duplicate() if base is StandardMaterial3D else StandardMaterial3D.new()) as StandardMaterial3D
					scr.resource_name = "MAT_Visor_Screen"
					scr.albedo_color = Color(0.025, 0.032, 0.042, 1.0)
					scr.metallic = 0.28 if led_path != "" else 0.35
					scr.roughness = 0.10
					if led_path != "" and ResourceLoader.exists(led_path):
						scr.emission_enabled = true
						scr.emission_texture = load(led_path) as Texture2D
						scr.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
						scr.emission = accent_col
						scr.emission_energy_multiplier = 2.8
					else:
						scr.emission_enabled = false
						scr.emission_texture = null
					_mat_cache[skey] = scr
				mi.set_surface_override_material(s_idx, scr)
			elif mname.begins_with("MAT_Mask_Holo_Brow"):
				var bkey := "visor_brow|%s" % accent_col.to_html()
				var brow: StandardMaterial3D = _mat_cache.get(bkey) as StandardMaterial3D
				if brow == null:
					brow = (base.duplicate() if base is StandardMaterial3D else StandardMaterial3D.new()) as StandardMaterial3D
					brow.resource_name = "MAT_Mask_Holo_Brow"
					brow.albedo_color = Color(accent_col.r, accent_col.g, accent_col.b, maxf(brow.albedo_color.a, 0.85))
					brow.emission_enabled = true
					brow.emission = accent_col
					brow.emission_energy_multiplier = 2.4
					_mat_cache[bkey] = brow
				mi.set_surface_override_material(s_idx, brow)


static func apply_viewmodel_sleeves(vm_root: Node, camo_id: String = "") -> void:
	if vm_root == null:
		return
	var cid := camo_id if camo_id != "" else GameState.selected_camo
	var camo_cfg: Dictionary = GameState.OPERATOR_CAMOS.get(cid, GameState.OPERATOR_CAMOS["factory"])
	var uniform_tint: Color = camo_cfg.get("uniform_tint", Color.WHITE) as Color
	for child in vm_root.find_children("*", "MeshInstance3D", true, false):
		var mi := child as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var orig_mats := _ensure_orig_mats(mi)
		for s_idx in mi.mesh.get_surface_count():
			var base: Material = orig_mats[s_idx] if s_idx < orig_mats.size() else mi.mesh.surface_get_material(s_idx)
			if base == null:
				continue
			if String(base.resource_name).begins_with("Body_CT_1"):
				if cid == "factory":
					if mi.get_surface_override_material(s_idx) != null:
						mi.set_surface_override_material(s_idx, base)
				else:
					mi.set_surface_override_material(s_idx, _tint_material(base, uniform_tint))

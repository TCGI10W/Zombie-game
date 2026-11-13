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

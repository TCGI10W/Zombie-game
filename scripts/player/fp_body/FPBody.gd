class_name FPBody
extends Node3D
## The player's own full body.
##
## Instantiates the real skinned operator so the player sees their own legs
## when looking down and casts their own shadow.  The body mesh is split once
## at load time, by dominant bone, into two MeshInstance3D that share the same
## skeleton and skin:
##
##  * `visible_body` - everything except the head and neck, on BODY_LAYER.  It
##    is what the camera sees.  The head is dropped rather than the whole upper
##    body, because a bodycam at the collarbone genuinely does see the chest,
##    shoulders and arms when you look down; only the head has to go.
##  * `shadow_body` - the untouched original mesh, on BODY_SHADOW_LAYER and set
##    to shadows-only, so the silhouette the world lights cast includes the
##    head and helmet while nothing of it is ever drawn in the main pass.
##
## The player's own flashlight excludes both layers (light_cull_mask and
## shadow_caster_mask), otherwise the head would throw a huge shadow into the
## beam.

const OPERATOR_SCENE := "res://godot_characters/tactical_operator.glb"
## Surfaces that are entirely head gear and must never be drawn.
const HEAD_SURFACES := [
	"HeadMask_2", "headset", "Skull_Mask", "Helmet", "eye",
]
## Bones whose triangles are dropped from the visible mesh.
const HEAD_BONES := ["Head", "Neck"]

var model: Node3D
var skeleton: Skeleton3D
var anim: FullBodyProceduralAnim
var visible_body: MeshInstance3D
var shadow_body: MeshInstance3D

var _built: bool = false


func build(camera_rig: BodycamCameraRig = null) -> bool:
	if _built:
		return true
	if not ResourceLoader.exists(OPERATOR_SCENE):
		return false
	var packed := load(OPERATOR_SCENE) as PackedScene
	if packed == null:
		return false
	model = packed.instantiate() as Node3D
	model.name = "OwnBody"
	# The operator faces +Z; the player body faces -Z.
	model.rotation.y = PI
	add_child(model)
	skeleton = model.find_child("Skeleton3D", true, false) as Skeleton3D
	if skeleton == null:
		return false
	var src := model.find_child("Op_Body", true, false) as MeshInstance3D
	if src == null:
		return false
	TacticalSkin.apply(model)

	visible_body = MeshInstance3D.new()
	visible_body.name = "OwnBodyVisible"
	visible_body.skin = src.skin
	visible_body.skeleton = src.skeleton
	visible_body.mesh = _split_mesh(src)
	visible_body.layers = FullBodyProceduralAnim.BODY_LAYER
	visible_body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	visible_body.extra_cull_margin = 1.0
	src.get_parent().add_child(visible_body)

	src.name = "OwnBodyShadow"
	src.layers = FullBodyProceduralAnim.BODY_SHADOW_LAYER
	src.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	shadow_body = src

	anim = FullBodyProceduralAnim.new()
	anim.name = "BodyAnim"
	anim.camera_rig = camera_rig
	add_child(anim)
	anim.setup(skeleton)
	_built = true
	return true


func is_built() -> bool:
	return _built


## Triangle counts, for the frame-cost report.
func triangle_counts() -> Dictionary:
	var out := {"visible": 0, "shadow": 0}
	for key in ["visible", "shadow"]:
		var mi: MeshInstance3D = visible_body if key == "visible" else shadow_body
		if mi == null or mi.mesh == null:
			continue
		var n := 0
		for s in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(s)
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			n += (idx.size() if idx.size() > 0 else verts.size()) / 3
		out[key] = n
	return out


static func _split_mesh(src: MeshInstance3D) -> ArrayMesh:
	var out := ArrayMesh.new()
	var drop_bones: Dictionary = {}
	var sk := src.get_node_or_null(src.skeleton) as Skeleton3D
	if sk != null:
		for bn in HEAD_BONES:
			var bi := sk.find_bone(bn)
			if bi >= 0:
				drop_bones[bi] = true
	for s in src.mesh.get_surface_count():
		var mat := src.mesh.surface_get_material(s)
		var mname := String(mat.resource_name) if mat != null else ""
		if HEAD_SURFACES.has(mname):
			continue
		var arr := src.mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		if verts.is_empty():
			continue
		var vcount: int = verts.size()
		var keep := PackedByteArray()
		keep.resize(vcount)
		var dropped := false
		if arr[Mesh.ARRAY_BONES] != null and arr[Mesh.ARRAY_BONES].size() >= vcount * 4:
			var joints: PackedInt32Array = arr[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
			for v in vcount:
				var best := -1
				var bw := -1.0
				for k in 4:
					var w: float = weights[v * 4 + k]
					if w > bw:
						bw = w
						best = joints[v * 4 + k]
				keep[v] = 0 if drop_bones.has(best) else 1
		else:
			for v in vcount:
				keep[v] = 1
		var index: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var src_index: PackedInt32Array = index if index.size() > 0 else _fan_index(vcount)
		var new_index := PackedInt32Array()
		for t in src_index.size() / 3:
			var a: int = src_index[t * 3]
			var b: int = src_index[t * 3 + 1]
			var c: int = src_index[t * 3 + 2]
			if keep[a] == 1 and keep[b] == 1 and keep[c] == 1:
				new_index.append(a)
				new_index.append(b)
				new_index.append(c)
		if new_index.is_empty():
			dropped = true
		if dropped:
			continue
		# Compact the vertex buffer down to the referenced vertices.
		var remap := PackedInt32Array()
		remap.resize(vcount)
		remap.fill(-1)
		var order := PackedInt32Array()
		for v in new_index:
			if remap[v] < 0:
				remap[v] = order.size()
				order.append(v)
		var new_arr := []
		new_arr.resize(Mesh.ARRAY_MAX)
		for slot in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_TANGENT, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2, Mesh.ARRAY_COLOR, Mesh.ARRAY_BONES, Mesh.ARRAY_WEIGHTS]:
			new_arr[slot] = _remap(arr[slot], vcount, order)
		new_arr[Mesh.ARRAY_INDEX] = _remap_index(new_index, remap)
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, new_arr)
		out.surface_set_material(out.get_surface_count() - 1, mat)
	return out


static func _fan_index(vcount: int) -> PackedInt32Array:
	var idx := PackedInt32Array()
	for i in vcount:
		idx.append(i)
	return idx


static func _remap_index(idx: PackedInt32Array, remap: PackedInt32Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(idx.size())
	for i in idx.size():
		out[i] = remap[idx[i]]
	return out


static func _remap(src: Variant, vcount: int, order: PackedInt32Array) -> Variant:
	if src == null:
		return null
	var n: int = order.size()
	match typeof(src):
		TYPE_PACKED_VECTOR3_ARRAY:
			var a: PackedVector3Array = src
			var o := PackedVector3Array()
			o.resize(n)
			for i in n:
				o[i] = a[order[i]]
			return o
		TYPE_PACKED_VECTOR2_ARRAY:
			var a2: PackedVector2Array = src
			var o2 := PackedVector2Array()
			o2.resize(n)
			for i in n:
				o2[i] = a2[order[i]]
			return o2
		TYPE_PACKED_COLOR_ARRAY:
			var a3: PackedColorArray = src
			var o3 := PackedColorArray()
			o3.resize(n)
			for i in n:
				o3[i] = a3[order[i]]
			return o3
		TYPE_PACKED_FLOAT32_ARRAY:
			var a4: PackedFloat32Array = src
			var stride: int = maxi(1, a4.size() / maxi(1, vcount))
			var o4 := PackedFloat32Array()
			o4.resize(n * stride)
			for i in n:
				for k in stride:
					o4[i * stride + k] = a4[order[i] * stride + k]
			return o4
		TYPE_PACKED_INT32_ARRAY:
			var a5: PackedInt32Array = src
			var stride2: int = maxi(1, a5.size() / maxi(1, vcount))
			var o5 := PackedInt32Array()
			o5.resize(n * stride2)
			for i in n:
				for k in stride2:
					o5[i * stride2 + k] = a5[order[i] * stride2 + k]
			return o5
	return null

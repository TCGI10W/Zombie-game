class_name FPBody
extends Node3D
## The player's own full body.
##
## Instantiates the real skinned operator so the player sees their own legs
## when looking down and casts their own shadow.  The body mesh is split once
## at load time, by dominant bone, into two MeshInstance3D that share the same
## skeleton and skin:
##
##  * `visible_body` - the LOWER body (hips, legs, feet, belt kit), on
##    BODY_LAYER.  It is what the camera sees.
##  * `shadow_body` - the untouched original mesh, on BODY_SHADOW_LAYER and set
##    to shadows-only, so the silhouette the world lights cast includes the
##    head, helmet, torso and arms while nothing of it is ever drawn in the
##    main pass.
##
## Why the upper body is not camera-visible: the camera sits at the head, and
## the animator pitches the spine with the aim, so in a crouch, a slide, a
## prone or a steep look-down the torso and the backpack swing straight
## through the lens (verified in the first screenshot pass - the whole frame
## was the inside of the plate carrier).  Nothing above the belt can be drawn
## to the player's own camera without that happening.  The first-person arms
## are a separate skinned viewmodel rig (FPArmsRig) and the full silhouette
## still exists for the shadow, so nothing is lost visually.
##
## The player's own flashlight excludes both layers (light_cull_mask and
## shadow_caster_mask), otherwise the head would throw a huge shadow into the
## beam.

const OPERATOR_SCENE := "res://godot_characters/tactical_operator.glb"
## Surfaces that are entirely head gear and must never be drawn.
const HEAD_SURFACES := [
	"HeadMask_2", "headset", "Skull_Mask", "Helmet", "eye",
]
## Surfaces that never carry lower-body geometry.
const UPPER_SURFACES := ["BackPack_Kit_CT_1", "Glove_CT_1"]
## Bones whose triangles are dropped from the camera-visible mesh: the whole
## upper body.  Everything from Hips down is kept.
const HIDDEN_BONES := [
	"Spine", "Chest", "UpperChest", "Neck", "Head",
	"LeftShoulder", "LeftUpperArm", "LeftLowerArm", "LeftHand",
	"RightShoulder", "RightUpperArm", "RightLowerArm", "RightHand",
]

var model: Node3D
var skeleton: Skeleton3D
var anim: FullBodyProceduralAnim
var visible_body: MeshInstance3D
var shadow_body: MeshInstance3D

## How far behind the player origin the body stands, in metres.
##
## The camera sits at the head, directly above the spine, so without this the
## pelvis is 0.3 m straight under the lens and fills the frame the moment you
## look down or crouch.  Pushing the body back puts the camera where a helmet
## camera actually is - in front of the face - so a steep look-down shows the
## belt at the bottom of the frame with the knees and boots receding up it.
@export var body_back_offset: float = 0.28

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
	# The player faces -Z, so "behind" is +Z.
	position = Vector3(0.0, 0.0, body_back_offset)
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
	visible_body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	visible_body.extra_cull_margin = 1.0
	src.get_parent().add_child(visible_body)
	if visible_body.mesh.get_surface_count() == 0:
		push_warning("FPBody: lower-body split produced no surfaces; legs will not be visible")
		visible_body.visible = false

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


## Builds the camera-visible lower body.  Triangles are kept when every vertex
## is dominated by a bone that is NOT in the hidden set (the hidden set is the
## upper-body bones plus every descendant of them, so the fingers go with the
## hands).  The result is cut open at the belt, so its materials are duplicated
## with culling disabled: looking straight down then shows the inside of the
## hips rather than a hole through to the floor.
static func _split_mesh(src: MeshInstance3D) -> ArrayMesh:
	var out := ArrayMesh.new()
	var drop_bones: Dictionary = {}
	var sk := src.get_node_or_null(src.skeleton) as Skeleton3D
	if sk != null:
		for bn in HIDDEN_BONES:
			var bi := sk.find_bone(bn)
			if bi >= 0:
				_mark_subtree(sk, bi, drop_bones)
	for s in src.mesh.get_surface_count():
		var mat := src.mesh.surface_get_material(s)
		var mname := String(mat.resource_name) if mat != null else ""
		if HEAD_SURFACES.has(mname) or UPPER_SURFACES.has(mname):
			continue
		var arr := src.mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		if verts.is_empty():
			continue
		var vcount: int = verts.size()
		var keep := PackedByteArray()
		keep.resize(vcount)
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
		out.surface_set_material(out.get_surface_count() - 1, _two_sided(mat))
	return out


static func _mark_subtree(sk: Skeleton3D, bone: int, into: Dictionary) -> void:
	if into.has(bone):
		return
	into[bone] = true
	for c in sk.get_bone_children(bone):
		_mark_subtree(sk, c, into)


## The cut body is open at the belt, so it must not be back-face culled.
static func _two_sided(mat: Material) -> Material:
	if mat == null or not (mat is BaseMaterial3D):
		return mat
	var m := (mat as BaseMaterial3D).duplicate() as BaseMaterial3D
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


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

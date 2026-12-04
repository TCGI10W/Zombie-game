class_name FPArmsRig
extends Node3D
## Skinned first-person arms.
##
## The viewmodel arms baked into assets/models/weapons/vm_*.gltf are frozen
## rigid meshes (tools/build_mw_viewmodels.py poses the fingers once and
## applies the armature), so the fingers can never re-grip and the trigger
## finger can never pull.  This node swaps those meshes for the skinned rig in
## godot_characters/fp_arms_rig.glb, which carries the SAME Ghost limb
## geometry and the SAME grip rest pose plus real finger bones.
##
## Placement: the rig is parented to the camera, and each arm is aligned onto
## the weapon's own ArmL / ArmR node by matching three points derived from the
## sleeve geometry (wrist band, mid band, shoulder band).  The sleeve is
## identical in both meshes, so the correspondence is exact and the hand lands
## where the frozen mesh used to sit - on every weapon, without re-tuning.
##
## Motion: two-bone IK keeps each shoulder anchored to the body and solves the
## elbow, so the arm stays connected when the weapon moves (reload, swap,
## inspect, sprint cant).  Finger curls are driven per finger.
##
## The vm_*.gltf files are never modified: the baked arm meshes are only
## hidden at runtime.

const RIG_SCENE := "res://godot_characters/fp_arms_rig.glb"
const OPERATOR_SCENE := "res://godot_characters/tactical_operator.glb"

const FINGERS := ["Index", "Middle", "Ring", "Little"]
const SEGS := ["Proximal", "Intermediate", "Distal"]
## Curl angle per finger segment, matching tools/build_fp_arms.py.
const SEG_ANG := [0.65, 0.85, 0.65]
const REST_CURL := 0.88
const REST_TRIGGER_CURL := 0.88 * 0.45
## [bone suffix, curl about X, curl about Z] for the thumb chain.
const THUMB := [["ThumbMetacarpal", 0.35, -0.45], ["ThumbProximal", 0.45, -0.35], ["ThumbDistal", 0.40, -0.25]]

const SIDES := ["L", "R"]
const SIDE_NAME := {"L": "Left", "R": "Right"}
## Same bit as PlayerController.VIEWMODEL_LAYER (render layer 3). Kept local so
## this rig does not have to depend on the controller.
const VIEWMODEL_LAYER := 4

@export_group("Shoulders (camera space)")
@export var shoulder_anchor_r := Vector3(0.22, -0.30, 0.10)
@export var shoulder_anchor_l := Vector3(-0.22, -0.30, 0.10)
## Elbow pole (camera space). Elbows hang down and slightly out.
@export var pole_r := Vector3(0.42, -1.0, 0.10)
@export var pole_l := Vector3(-0.42, -1.0, 0.10)
## Fraction of the full arm length the solver may use before the shoulder has
## to slide toward the hand (the support hand on a long rifle is further than
## a real arm reaches from a square stance).
@export_range(0.5, 1.0) var reach_limit: float = 0.97
@export_range(0.0, 1.0) var ik_weight: float = 1.0
@export var curl_speed: float = 18.0

var skeleton: Skeleton3D
var ready_to_draw: bool = false

var _mesh: Dictionary = {}          # "L"/"R" -> MeshInstance3D (rig)
var _anchor: Dictionary = {}        # "L"/"R" -> Node3D (weapon ArmL / ArmR)
var _hidden: Array[Node] = []       # the frozen arm meshes we switched off
var _align: Dictionary = {}         # "L"/"R" -> rig space -> ArmX local space
var _bone: Dictionary = {}          # bone name -> index
var _rest_global: Dictionary = {}   # bone index -> global rest Transform3D
var _finger_rest: Dictionary = {}   # bone index -> rest Quaternion
var _finger_key: Array = []         # [side, finger, seg] -> bone index
var _thumb_key: Array = []          # [side, seg] -> bone index
var _curl: Dictionary = {}          # "L"/"R" -> PackedFloat32Array(5) (thumb last)
var _curl_goal: Dictionary = {}
var _l1: Dictionary = {}
var _l2: Dictionary = {}
var _hand_offset: Dictionary = {}   # "L"/"R" -> Transform3D extra, camera space
var _trigger: float = 0.0
var _trigger_goal: float = 0.0


func _ready() -> void:
	process_priority = 20 # after the weapon animation has moved ArmL / ArmR
	_build()


func _build() -> void:
	if not ResourceLoader.exists(RIG_SCENE):
		return
	var inst := (load(RIG_SCENE) as PackedScene).instantiate() as Node3D
	add_child(inst)
	skeleton = inst.find_child("Skeleton3D", true, false) as Skeleton3D
	if skeleton == null:
		inst.queue_free()
		return
	for s_v in SIDES:
		var s: String = String(s_v)
		var mi := inst.find_child("FPArm%s" % s, true, false) as MeshInstance3D
		if mi == null:
			return
		mi.layers = VIEWMODEL_LAYER
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_mesh[s] = mi
	for b in skeleton.get_bone_count():
		var n := String(skeleton.get_bone_name(b))
		_bone[n] = b
		_rest_global[b] = skeleton.get_bone_global_rest(b)
	_apply_operator_materials()
	_setup_arm("L")
	_setup_arm("R")
	_setup_fingers()
	ready_to_draw = true


# The rig ships without textures: borrow Body_CT_1 / Glove_CT_1 straight from
# the third-person operator so the sleeves match the body exactly.
func _apply_operator_materials() -> void:
	if not ResourceLoader.exists(OPERATOR_SCENE):
		return
	var op := (load(OPERATOR_SCENE) as PackedScene).instantiate()
	var src := op.find_child("Op_Body", true, false) as MeshInstance3D
	if src != null and src.mesh != null:
		var by_name: Dictionary = {}
		for s in src.mesh.get_surface_count():
			var m := src.mesh.surface_get_material(s)
			if m != null:
				by_name[m.resource_name] = m
		for side in _mesh:
			var mi: MeshInstance3D = _mesh[side]
			for s in mi.mesh.get_surface_count():
				var m := mi.mesh.surface_get_material(s)
				if m != null and by_name.has(m.resource_name):
					mi.mesh.surface_set_material(s, by_name[m.resource_name])
	op.free()


func _setup_arm(side: String) -> void:
	var pre: String = SIDE_NAME[side]
	var up: int = _bone.get("%sUpperArm" % pre, -1)
	var lo: int = _bone.get("%sLowerArm" % pre, -1)
	var ha: int = _bone.get("%sHand" % pre, -1)
	if up < 0 or lo < 0 or ha < 0:
		return
	_l1[side] = (_rest_global[lo] as Transform3D).origin.distance_to((_rest_global[up] as Transform3D).origin)
	_l2[side] = (_rest_global[ha] as Transform3D).origin.distance_to((_rest_global[lo] as Transform3D).origin)
	_curl[side] = PackedFloat32Array([0.0, 0.0, 0.0, 0.0, 0.0])
	_curl_goal[side] = PackedFloat32Array([0.0, 0.0, 0.0, 0.0, 0.0])
	_hand_offset[side] = Transform3D.IDENTITY
	# Start exactly on the baked grip so nothing changes visually until the
	# controller drives the fingers.
	set_curl(side, -1, REST_CURL, true)
	if side == "R":
		set_curl("R", 0, REST_TRIGGER_CURL, true)


func _setup_fingers() -> void:
	for side_v in SIDES:
		var side: String = String(side_v)
		var pre: String = SIDE_NAME[side]
		for f in FINGERS.size():
			for sg in SEGS.size():
				var b: int = _bone.get("%s%s%s" % [pre, String(FINGERS[f]), String(SEGS[sg])], -1)
				if b >= 0:
					_finger_key.append([side, f, sg, b])
					_finger_rest[b] = (skeleton.get_bone_rest(b) as Transform3D).basis.get_rotation_quaternion()
		for sg in THUMB.size():
			var b: int = _bone.get("%s%s" % [pre, String(THUMB[sg][0])], -1)
			if b >= 0:
				_thumb_key.append([side, sg, b])
				_finger_rest[b] = (skeleton.get_bone_rest(b) as Transform3D).basis.get_rotation_quaternion()


## Switches the skinned arms onto a freshly equipped viewmodel.
func attach_weapon(gun_model: Node3D) -> void:
	detach_weapon()
	if not ready_to_draw or gun_model == null:
		return
	for side_v in SIDES:
		var side: String = String(side_v)
		var anchor := gun_model.find_child("Arm%s" % side, true, false) as Node3D
		if anchor == null:
			continue
		var frozen := anchor.find_child("GhostArm%s" % side, true, false) as MeshInstance3D
		if frozen == null or frozen.mesh == null:
			continue
		var baked := frozen.transform * _sleeve_frame(frozen)
		var own: MeshInstance3D = _mesh[side]
		var rig := own.transform * _sleeve_frame(own)
		# rig space -> ArmX local space, so the rig reproduces the frozen arm.
		_align[side] = baked * rig.affine_inverse()
		_anchor[side] = anchor
		frozen.visible = false
		_hidden.append(frozen)
	if _anchor.is_empty():
		detach_weapon()


func detach_weapon() -> void:
	for n in _hidden:
		if is_instance_valid(n):
			(n as Node3D).visible = true
	_hidden.clear()
	_anchor.clear()
	_align.clear()


func is_attached() -> bool:
	return not _anchor.is_empty()


## Finger curl. finger: -1 = whole hand, 0 Index, 1 Middle, 2 Ring, 3 Little,
## 4 Thumb. value: 0 = flat open hand, REST_CURL (0.88) = the baked grip,
## 1.0 = clenched. `instant` skips the smoothing.
func set_curl(side: String, finger: int, value: float, instant: bool = false) -> void:
	if not _curl_goal.has(side):
		return
	var goal: PackedFloat32Array = _curl_goal[side]
	if finger < 0:
		for i in 5:
			goal[i] = value
	else:
		goal[finger] = value
	if instant:
		_curl[side] = goal.duplicate()
		_apply_fingers()


## Extra transform for one hand, in camera space (used to carry the magazine).
func set_hand_offset(side: String, xf: Transform3D) -> void:
	_hand_offset[side] = xf


## 0..1 trigger squeeze on the right index finger.
func set_trigger(amount: float) -> void:
	_trigger_goal = clampf(amount, 0.0, 1.0)


func _process(delta: float) -> void:
	update_arms(delta)


func update_arms(delta: float) -> void:
	if not ready_to_draw:
		return
	var shown: bool = not _anchor.is_empty()
	for side in _mesh:
		(_mesh[side] as MeshInstance3D).visible = shown
	if not shown:
		return
	_trigger = lerpf(_trigger, _trigger_goal, 1.0 - exp(-34.0 * delta))
	for side_v in SIDES:
		var side: String = String(side_v)
		if not _anchor.has(side):
			continue
		var goal: PackedFloat32Array = _curl_goal[side]
		var cur: PackedFloat32Array = _curl[side]
		var k: float = 1.0 - exp(-curl_speed * delta)
		for i in 5:
			cur[i] = lerpf(cur[i], goal[i], k)
		_curl[side] = cur
		_solve_arm(side)
	_apply_fingers()


func _solve_arm(side: String) -> void:
	var pre: String = SIDE_NAME[side]
	var anchor: Node3D = _anchor[side]
	var up: int = _bone["%sUpperArm" % pre]
	var lo: int = _bone["%sLowerArm" % pre]
	var ha: int = _bone["%sHand" % pre]
	var hand_rest: Transform3D = _rest_global[ha]

	# Where the wrist has to be: the frozen arm's hand, in rig (camera) space.
	var to_rig: Transform3D = global_transform.affine_inverse() * anchor.global_transform
	var want: Transform3D = to_rig * (_align[side] as Transform3D) * hand_rest
	if _hand_offset.has(side):
		# Extra motion expressed in rig (camera) space.
		var extra: Transform3D = _hand_offset[side]
		want = Transform3D(extra.basis * want.basis, want.origin + extra.origin)
	var wrist: Vector3 = want.origin

	var l1: float = _l1[side]
	var l2: float = _l2[side]
	var s0: Vector3 = shoulder_anchor_r if side == "R" else shoulder_anchor_l
	var pole: Vector3 = pole_r if side == "R" else pole_l
	var reach: float = (l1 + l2) * reach_limit
	var d: Vector3 = wrist - s0
	var shoulder: Vector3 = s0
	if d.length() > reach:
		shoulder = wrist - d.normalized() * reach

	var elbow: Vector3 = _solve_elbow(shoulder, wrist, l1, l2, pole)
	var d1: Vector3 = (elbow - shoulder).normalized()
	var d2: Vector3 = (wrist - elbow).normalized()
	var r1: Vector3 = (_rest_global[lo] as Transform3D).origin - (_rest_global[up] as Transform3D).origin
	var r2: Vector3 = (_rest_global[ha] as Transform3D).origin - (_rest_global[lo] as Transform3D).origin
	var n_rest: Vector3 = r1.normalized().cross(r2.normalized())
	var n_now: Vector3 = d1.cross(d2)
	if n_now.length_squared() < 1e-8:
		n_now = pole.cross(d1)
	if n_rest.length_squared() < 1e-8:
		n_rest = Vector3.UP.cross(r1.normalized())
	var up_basis: Basis = _aim_basis(r1.normalized(), n_rest.normalized(), d1, n_now.normalized())
	var lo_basis: Basis = _aim_basis(r2.normalized(), n_rest.normalized(), d2, n_now.normalized())

	if ik_weight < 1.0:
		shoulder = shoulder.lerp((_rest_global[up] as Transform3D).origin, 1.0 - ik_weight)
		elbow = elbow.lerp((_rest_global[lo] as Transform3D).origin, 1.0 - ik_weight)
		up_basis = Basis.IDENTITY.slerp(up_basis, ik_weight)
		lo_basis = Basis.IDENTITY.slerp(lo_basis, ik_weight)

	skeleton.set_bone_global_pose(up, Transform3D(up_basis * (_rest_global[up] as Transform3D).basis, shoulder))
	skeleton.set_bone_global_pose(lo, Transform3D(lo_basis * (_rest_global[lo] as Transform3D).basis, elbow))
	skeleton.set_bone_global_pose(ha, want)


static func _solve_elbow(s: Vector3, w: Vector3, l1: float, l2: float, pole: Vector3) -> Vector3:
	var d: Vector3 = w - s
	var dist: float = clampf(d.length(), absf(l1 - l2) + 0.002, (l1 + l2) * 0.9995)
	var dir: Vector3 = d / maxf(d.length(), 0.00001)
	var a: float = (l1 * l1 - l2 * l2 + dist * dist) / (2.0 * dist)
	var h: float = sqrt(maxf(l1 * l1 - a * a, 0.0))
	var up: Vector3 = pole - dir * pole.dot(dir)
	if up.length_squared() < 0.000001:
		up = Vector3.UP - dir * dir.y
	up = up.normalized()
	return s + dir * a + up * h


## Rotation taking the rest frame (axis a0, normal n0) onto (a1, n1).
static func _aim_basis(a0: Vector3, n0: Vector3, a1: Vector3, n1: Vector3) -> Basis:
	var b0 := Basis(a0, n0, a0.cross(n0))
	var b1 := Basis(a1, n1, a1.cross(n1))
	return b1 * b0.inverse()


func _apply_fingers() -> void:
	for key in _finger_key:
		var side: String = key[0]
		if not _curl.has(side):
			continue
		var f: int = key[1]
		var sg: int = key[2]
		var b: int = key[3]
		var rest: Quaternion = _finger_rest[b]
		var baked: float = REST_TRIGGER_CURL if (side == "R" and f == 0) else REST_CURL
		var want: float = (_curl[side] as PackedFloat32Array)[f]
		if side == "R" and f == 0:
			want = lerpf(want, 0.92, _trigger)
		var ang: float = -SEG_ANG[sg] * (want - baked)
		skeleton.set_bone_pose_rotation(b, (rest * Quaternion(Vector3.RIGHT, ang)).normalized())
	for key in _thumb_key:
		var side: String = key[0]
		if not _curl.has(side):
			continue
		var sg: int = key[1]
		var b: int = key[2]
		var rest: Quaternion = _finger_rest[b]
		var sgn: float = 1.0 if side == "L" else -1.0
		var dc: float = (_curl[side] as PackedFloat32Array)[4] - REST_CURL
		var e := Vector3(-float(THUMB[sg][1]) * dc, 0.0, float(THUMB[sg][2]) * dc * (-sgn))
		skeleton.set_bone_pose_rotation(b, (rest * Basis.from_euler(e, EULER_ORDER_XYZ).get_rotation_quaternion()).normalized())


# ---------------------------------------------------------------------------
# Sleeve frame.
#
# The frozen viewmodel arm and the rig arm are the SAME geometry, so any
# rotation-invariant landmark rule applied to both pins down the rigid
# transform between them.  Three landmarks are used, all derived from the
# geometry itself:
#   origin = the sleeve ring nearest the glove (the wrist cuff)
#   x      = wrist cuff -> shoulder cut ring
#   y      = the elbow: the sleeve vertices furthest off the wrist/shoulder
#            chord (the baked grip pose folds the arm, so this is a large,
#            unambiguous offset rather than noise)
# A mid-sleeve centroid is NOT usable as a roll reference: it sits almost on
# the chord and its residual direction is numerically meaningless.
# ---------------------------------------------------------------------------
static func _sleeve_frame(mi: MeshInstance3D) -> Transform3D:
	var sleeve := PackedVector3Array()
	var glove := PackedVector3Array()
	for s in mi.mesh.get_surface_count():
		var mat := mi.mesh.surface_get_material(s)
		var mname := String(mat.resource_name) if mat != null else ""
		var arr := mi.mesh.surface_get_arrays(s)
		if arr.size() <= Mesh.ARRAY_VERTEX:
			continue
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		if mname.contains("Glove"):
			glove.append_array(v)
		elif mname.contains("Body_CT"):
			sleeve.append_array(v)
	if sleeve.size() < 24 or glove.size() < 4:
		return Transform3D.IDENTITY
	var palm: Vector3 = _centroid(glove)
	var n: int = sleeve.size()
	var band: int = maxi(2, n / 8)

	# Wrist cuff / shoulder cut: the sleeve rings nearest and furthest from the palm.
	var order: Array[int] = []
	order.resize(n)
	var dist := PackedFloat32Array()
	dist.resize(n)
	for i in n:
		order[i] = i
		dist[i] = sleeve[i].distance_to(palm)
	order.sort_custom(func(a: int, b: int) -> bool: return dist[a] < dist[b])
	var near := PackedVector3Array()
	var far := PackedVector3Array()
	for i in band:
		near.append(sleeve[order[i]])
		far.append(sleeve[order[n - 1 - i]])
	var p_near: Vector3 = _centroid(near)
	var p_far: Vector3 = _centroid(far)
	var chord: Vector3 = p_far - p_near
	var length: float = chord.length()
	if length < 0.01:
		return Transform3D.IDENTITY
	var x: Vector3 = chord / length

	# Elbow: the sleeve vertices furthest off the chord.
	var order2: Array[int] = []
	order2.resize(n)
	var off := PackedFloat32Array()
	off.resize(n)
	for i in n:
		order2[i] = i
		var r: Vector3 = sleeve[i] - p_near
		off[i] = (r - x * r.dot(x)).length()
	order2.sort_custom(func(a: int, b: int) -> bool: return off[a] > off[b])
	var elbow := PackedVector3Array()
	for i in band:
		elbow.append(sleeve[order2[i]])
	var p_elbow: Vector3 = _centroid(elbow)
	var y: Vector3 = (p_elbow - p_near) - x * (p_elbow - p_near).dot(x)
	if y.length_squared() < 0.000004:
		return Transform3D.IDENTITY
	y = y.normalized()
	return Transform3D(Basis(x, y, x.cross(y)), p_near)


static func _centroid(pts: PackedVector3Array) -> Vector3:
	var sum := Vector3.ZERO
	for p in pts:
		sum += p
	return sum / float(maxi(1, pts.size()))

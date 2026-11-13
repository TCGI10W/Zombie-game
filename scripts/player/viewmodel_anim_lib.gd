class_name ViewmodelAnimLib
## Procedural viewmodel clips made by tools/generate_viewmodel_anims.py.
##
## The .glb is baked once into per-frame bone offsets (pose relative to the
## bone's rest) already converted into the game's viewmodel axes:
## +X right, +Y up, -Z forward. The rig's axes are +X right, +Z up, -Y forward,
## so a Blender offset (x, y, z) becomes (x, z, y) here. Rotations use the
## physical Blender -> Godot turn (X -> -X, Y -> Z, Z -> Y): a real Blender
## camera looking down -Y sees +X on its left, and the clips' pitch/yaw/roll
## only read correctly that way (checked in-game: the reload cant shows the
## gun's side and mag well instead of pointing end-on at the camera).
##
## sample() returns {bone: [pos: Vector3, rot: Vector3 (YXZ euler radians)]}.

const PATH := "res://assets/animations/viewmodel_anims.glb"
const FPS := 60.0
const BONES: Array[String] = ["Camera_Bone", "Weapon_Root", "Receiver", "Magazine", "Bolt_Carrier", "IK_Hand_L", "IK_Hand_R"]

const IDLE := "VM_Idle_Breath"
const SPRINT := "VM_Tactical_Sprint"
const RELOAD := "VM_Reload_Tactical_Empty"
const ADS_IN := "VM_ADS_In"

# Rotation axes: Blender X/Y/Z -> game -X/Z/Y (a proper rotation, det +1).
const ROT_AXES := Basis(Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 1, 0))

static var _clips: Dictionary = {} # name -> {"frames": int, "bones": {bone: [PackedVector3Array pos, PackedVector3Array rot]}}
static var _loaded: bool = false
## Rest-space offset from Magazine to IK_Hand_L in game axes (used to put the
## hand on the game's own magazine instead of the tool rig's).
static var hand_rest_from_mag: Vector3 = Vector3.ZERO


static func is_ready() -> bool:
	if not _loaded:
		_load()
	return not _clips.is_empty()


static func length(clip: String) -> float:
	if not is_ready() or not _clips.has(clip):
		return 0.0
	return float(int(_clips[clip]["frames"]) - 1) / FPS


## Pose offsets of every bone at time t (seconds). loop wraps t; otherwise clamps.
static func sample(clip: String, t: float, loop: bool = false) -> Dictionary:
	var out := {}
	if not is_ready() or not _clips.has(clip):
		return out
	var c: Dictionary = _clips[clip]
	var last: int = int(c["frames"]) - 1
	var f: float = t * FPS
	f = fposmod(f, float(last)) if loop else clampf(f, 0.0, float(last))
	var i0: int = mini(int(floor(f)), last)
	var i1: int = mini(i0 + 1, last)
	var w: float = f - float(i0)
	var bones: Dictionary = c["bones"]
	for b in bones:
		var tracks: Array = bones[b]
		var ps: PackedVector3Array = tracks[0]
		var rs: PackedVector3Array = tracks[1]
		out[b] = [ps[i0].lerp(ps[i1], w), rs[i0].lerp(rs[i1], w)]
	return out


static func pos(s: Dictionary, bone: String) -> Vector3:
	var v: Array = s.get(bone, [])
	return v[0] if not v.is_empty() else Vector3.ZERO


static func rot(s: Dictionary, bone: String) -> Vector3:
	var v: Array = s.get(bone, [])
	return v[1] if not v.is_empty() else Vector3.ZERO


static func _load() -> void:
	_loaded = true
	if not ResourceLoader.exists(PATH):
		push_warning("ViewmodelAnimLib: %s missing; using code animation" % PATH)
		return
	var ps: PackedScene = load(PATH)
	if ps == null:
		return
	var root := ps.instantiate()
	var sks := root.find_children("*", "Skeleton3D", true, false)
	var aps := root.find_children("*", "AnimationPlayer", true, false)
	if sks.is_empty() or aps.is_empty():
		root.free()
		return
	var sk: Skeleton3D = sks[0]
	var ap: AnimationPlayer = aps[0]
	var mag_i := sk.find_bone("Magazine")
	var hand_i := sk.find_bone("IK_Hand_L")
	if mag_i >= 0 and hand_i >= 0:
		var d: Vector3 = sk.get_bone_global_rest(hand_i).origin - sk.get_bone_global_rest(mag_i).origin
		hand_rest_from_mag = _rig_vec(sk.get_bone_global_rest(mag_i).basis.inverse() * d)
	for clip_name in [IDLE, SPRINT, RELOAD, ADS_IN]:
		if not ap.has_animation(clip_name):
			continue
		var anim := ap.get_animation(clip_name)
		var frames: int = int(round(anim.length * FPS)) + 1
		var bones := {}
		for b in BONES:
			var bi := sk.find_bone(b)
			if bi < 0:
				continue
			var rest: Transform3D = sk.get_bone_rest(bi)
			var pt := -1
			var rt := -1
			for t in anim.get_track_count():
				if not str(anim.track_get_path(t)).ends_with(":" + b):
					continue
				if anim.track_get_type(t) == Animation.TYPE_POSITION_3D:
					pt = t
				elif anim.track_get_type(t) == Animation.TYPE_ROTATION_3D:
					rt = t
			var pv := PackedVector3Array()
			var rv := PackedVector3Array()
			pv.resize(frames)
			rv.resize(frames)
			for f in frames:
				var tt := float(f) / FPS
				var p: Vector3 = anim.position_track_interpolate(pt, tt) if pt >= 0 else rest.origin
				var q: Quaternion = anim.rotation_track_interpolate(rt, tt) if rt >= 0 else rest.basis.get_rotation_quaternion()
				var d := rest.affine_inverse() * Transform3D(Basis(q), p)
				pv[f] = _rig_vec(d.origin)
				rv[f] = (ROT_AXES * d.basis.orthonormalized() * ROT_AXES.inverse()).get_euler(EULER_ORDER_YXZ)
			bones[b] = [pv, rv]
		_clips[clip_name] = {"frames": frames, "bones": bones}
	root.free()


static func _rig_vec(v: Vector3) -> Vector3:
	return Vector3(v.x, v.z, v.y)

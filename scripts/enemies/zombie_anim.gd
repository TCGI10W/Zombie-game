class_name ZombieAnimLib
extends RefCounted
## Runtime clip library for the authored zombie animation clips.
##
## Loads `assets/animations/zombie_anims.glb` (real glTF keyframed clips) and
## converts every bone track into the *parent-relative character-space delta*
## that the proxy-joint rig poses in:
##
##     D_i = R_parent * L_i * R_i^-1
##
## where L_i is the glTF local rotation of the bone and R are the rest bases
## of the animation armature.  That form is independent of how the exporting
## armature happened to orient its bones, so the same clips drive every zombie
## model regardless of its own rest pose.
##
## The auxiliary leg data (foot path, knee pole, ground contact) that glTF
## cannot carry comes from `assets/animations/zombie_anims.json`.

const GLB_PATH := "res://assets/animations/zombie_anims.glb"
const META_PATH := "res://assets/animations/zombie_anims.json"

const JOINTS: PackedStringArray = [
	"Hips", "Spine", "Chest", "Head", "Jaw",
	"UpperArmL", "ForearmL", "HandL", "UpperArmR", "ForearmR", "HandR",
	"ThighL", "ShinL", "FootL", "ThighR", "ShinR", "FootR",
]
const PARENT: PackedStringArray = [
	"", "Hips", "Spine", "Chest", "Head",
	"Chest", "UpperArmL", "ForearmL", "Chest", "UpperArmR", "ForearmR",
	"Hips", "ThighL", "ShinL", "Hips", "ThighR", "ShinR",
]
const J: int = 17

# Flat pose buffer layout
const OFF_ROT: int = 0          # 17 * 4 floats
const OFF_HIPS: int = 68        # 3
const OFF_ANKLE_L: int = 71     # 3 (relative to the hip joint, / ref leg length)
const OFF_ANKLE_R: int = 74     # 3
const OFF_KNEE_L: int = 77      # 3
const OFF_KNEE_R: int = 80      # 3
const OFF_CONTACT_L: int = 83   # 1
const OFF_CONTACT_R: int = 84   # 1
const POSE_SIZE: int = 85


class Clip:
	var name: String = ""
	var length: float = 1.0
	var loop: bool = false
	var speed: float = 0.0
	var kind: String = ""
	var additive: bool = false
	var note: String = ""
	var fps: float = 60.0
	var frames: int = 1
	var rot: Array[PackedFloat32Array] = []   # per joint, frames * 4
	var hips: PackedFloat32Array = PackedFloat32Array()
	var ankle: Array[PackedFloat32Array] = []  # [L, R], frames * 3
	var knee: Array[PackedFloat32Array] = []   # [L, R], frames * 3
	var contact: Array[PackedFloat32Array] = []  # [L, R], frames
	var footsteps: PackedFloat32Array = PackedFloat32Array()

	func stride() -> float:
		return speed * length


static var _clips: Dictionary = {}
static var _loaded: bool = false
static var _failed: bool = false
static var ref_leg_len: float = 0.8525
static var ref_ankle_h: float = 0.1209
static var ref_hip_h: float = 0.9286
static var ref_hips_y: float = 0.9586


static func ensure_loaded() -> bool:
	if _loaded:
		return not _failed
	_loaded = true
	if not ResourceLoader.exists(GLB_PATH) or not ResourceLoader.exists(META_PATH):
		_failed = true
		push_warning("ZombieAnimLib: clip assets missing, falling back to the procedural rig")
		return false
	var meta: JSON = load(META_PATH)
	var d: Dictionary = meta.data
	ref_leg_len = float(d.get("ref_leg_len", ref_leg_len))
	ref_ankle_h = float(d.get("ref_ankle_h", ref_ankle_h))
	ref_hip_h = float(d.get("ref_hip_h", ref_hip_h))
	ref_hips_y = float(d.get("ref_hips_y", ref_hips_y))
	var fps: float = float(d.get("fps", 60.0))

	var scene: PackedScene = load(GLB_PATH)
	var inst: Node = scene.instantiate()
	var ap := inst.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if ap == null:
		_failed = true
		inst.free()
		push_warning("ZombieAnimLib: animation GLB has no AnimationPlayer")
		return false

	# rest bases of the exporting armature, accumulated through the node tree
	var rest: Array[Basis] = []
	var rest_inv: Array[Basis] = []
	var parent_rest: Array[Basis] = []
	for i in J:
		var n := inst.find_child(JOINTS[i], true, false) as Node3D
		if n == null:
			_failed = true
			inst.free()
			push_warning("ZombieAnimLib: joint %s missing from the animation GLB" % JOINTS[i])
			return false
		var b := _global_basis(n)
		rest.append(b)
		rest_inv.append(b.inverse())
		parent_rest.append(Basis.IDENTITY if PARENT[i] == "" else _global_basis(
			inst.find_child(PARENT[i], true, false) as Node3D))

	var clips_meta: Dictionary = d.get("clips", {})
	for cname in clips_meta:
		var cm: Dictionary = clips_meta[cname]
		var anim: Animation = ap.get_animation(cname)
		if anim == null:
			continue
		var c := Clip.new()
		c.name = cname
		c.length = float(cm.get("length", anim.length))
		c.loop = bool(cm.get("loop", false))
		c.speed = float(cm.get("speed", 0.0))
		c.kind = String(cm.get("kind", "oneshot"))
		c.additive = bool(cm.get("additive", false))
		c.note = String(cm.get("note", ""))
		c.fps = fps
		c.frames = int(cm.get("frames", maxi(1, int(round(c.length * fps)) + 1)))
		c.hips = _flat3(cm.get("hips", []))
		c.ankle = [_flat3(cm.get("ankle_l", [])), _flat3(cm.get("ankle_r", []))]
		c.knee = [_flat3(cm.get("knee_l", [])), _flat3(cm.get("knee_r", []))]
		c.contact = [_flat1(cm.get("contact_l", [])), _flat1(cm.get("contact_r", []))]
		c.footsteps = _flat1(cm.get("footsteps", []))

		# track index per joint
		var tracks: Array[int] = []
		tracks.resize(J)
		tracks.fill(-1)
		for ti in anim.get_track_count():
			if anim.track_get_type(ti) != Animation.TYPE_ROTATION_3D:
				continue
			var p: NodePath = anim.track_get_path(ti)
			var nm := String(p.get_name(p.get_name_count() - 1))
			var ji := JOINTS.find(nm)
			if ji >= 0:
				tracks[ji] = ti

		c.rot.resize(J)
		for i in J:
			var buf := PackedFloat32Array()
			buf.resize(c.frames * 4)
			var ti: int = tracks[i]
			for f in c.frames:
				var q := Quaternion.IDENTITY
				if ti >= 0:
					q = anim.rotation_track_interpolate(ti, minf(f / fps, c.length), false)
				var db: Basis = parent_rest[i] * Basis(q) * rest_inv[i]
				var dq := db.get_rotation_quaternion()
				buf[f * 4] = dq.x
				buf[f * 4 + 1] = dq.y
				buf[f * 4 + 2] = dq.z
				buf[f * 4 + 3] = dq.w
			c.rot[i] = buf
		_clips[cname] = c

	inst.free()
	return true


static func has_clip(cname: String) -> bool:
	return _clips.has(cname)


static func clip(cname: String) -> Clip:
	return _clips.get(cname)


static func clip_names() -> Array:
	return _clips.keys()


static func _global_basis(n: Node3D) -> Basis:
	var b := Basis.IDENTITY
	var cur: Node = n
	while cur is Node3D:
		b = (cur as Node3D).transform.basis * b
		cur = cur.get_parent()
	return b


# The JSON stores the auxiliary channels as one triple per frame; flatten them
# into the packed buffers the sampler reads.
static func _flat3(a: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(a.size() * 3)
	for i in a.size():
		var v = a[i]
		if v is Array or v is PackedFloat32Array:
			out[i * 3] = float(v[0])
			out[i * 3 + 1] = float(v[1])
			out[i * 3 + 2] = float(v[2])
		else:
			out[i * 3] = float(v)
	return out


static func _flat1(a: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(a.size())
	for i in a.size():
		out[i] = float(a[i])
	return out


# --- Sampling ---------------------------------------------------------------
static func _frame_pair(c: Clip, t: float) -> Vector2:
	if c.loop:
		t = fposmod(t, c.length)
	else:
		t = clampf(t, 0.0, c.length)
	var fr := t * c.fps
	var i0 := int(fr)
	if i0 > c.frames - 1:
		i0 = c.frames - 1
	var i1 := i0 + 1
	if i1 > c.frames - 1:
		i1 = c.frames - 1
	return Vector2(i0, fr - float(i0))


## Write the clip pose at time `t` into `out` (POSE_SIZE floats).
static func sample(c: Clip, t: float, out: PackedFloat32Array) -> void:
	if c == null:
		return
	var fp := _frame_pair(c, t)
	var i0 := int(fp.x)
	var i1 := i0 + 1
	if i1 > c.frames - 1:
		i1 = c.frames - 1
	var w := fp.y
	var iw := 1.0 - w
	for j in J:
		var buf: PackedFloat32Array = c.rot[j]
		var a := j * 4
		var b := i0 * 4
		var e := i1 * 4
		var ax := buf[b]
		var ay := buf[b + 1]
		var az := buf[b + 2]
		var aw := buf[b + 3]
		var bx := buf[e]
		var by := buf[e + 1]
		var bz := buf[e + 2]
		var bw := buf[e + 3]
		if ax * bx + ay * by + az * bz + aw * bw < 0.0:
			bx = -bx
			by = -by
			bz = -bz
			bw = -bw
		var x := ax * iw + bx * w
		var y := ay * iw + by * w
		var z := az * iw + bz * w
		var ww := aw * iw + bw * w
		var n := 1.0 / maxf(1e-6, sqrt(x * x + y * y + z * z + ww * ww))
		out[a] = x * n
		out[a + 1] = y * n
		out[a + 2] = z * n
		out[a + 3] = ww * n
	_sample3(c.hips, i0, i1, w, out, OFF_HIPS)
	_sample3(c.ankle[0], i0, i1, w, out, OFF_ANKLE_L)
	_sample3(c.ankle[1], i0, i1, w, out, OFF_ANKLE_R)
	_sample3(c.knee[0], i0, i1, w, out, OFF_KNEE_L)
	_sample3(c.knee[1], i0, i1, w, out, OFF_KNEE_R)
	out[OFF_CONTACT_L] = _sample1(c.contact[0], i0, i1, w)
	out[OFF_CONTACT_R] = _sample1(c.contact[1], i0, i1, w)


static func _sample3(buf: PackedFloat32Array, i0: int, i1: int, w: float, out: PackedFloat32Array, o: int) -> void:
	var n := buf.size() / 3
	if n == 0 or i0 >= n:
		out[o] = 0.0
		out[o + 1] = 0.0
		out[o + 2] = 0.0
		return
	if i1 >= n:
		i1 = n - 1
	var a := i0 * 3
	var b := i1 * 3
	var iw := 1.0 - w
	out[o] = buf[a] * iw + buf[b] * w
	out[o + 1] = buf[a + 1] * iw + buf[b + 1] * w
	out[o + 2] = buf[a + 2] * iw + buf[b + 2] * w


static func _sample1(buf: PackedFloat32Array, i0: int, i1: int, w: float) -> float:
	var n := buf.size()
	if n == 0 or i0 >= n:
		return 0.0
	if i1 >= n:
		i1 = n - 1
	return buf[i0] * (1.0 - w) + buf[i1] * w


## out = lerp(a, b, w) with shortest-path quaternion blending.
static func blend(a: PackedFloat32Array, b: PackedFloat32Array, w: float, out: PackedFloat32Array) -> void:
	var iw := 1.0 - w
	for j in J:
		var o := j * 4
		var ax := a[o]
		var ay := a[o + 1]
		var az := a[o + 2]
		var aw := a[o + 3]
		var bx := b[o]
		var by := b[o + 1]
		var bz := b[o + 2]
		var bw := b[o + 3]
		if ax * bx + ay * by + az * bz + aw * bw < 0.0:
			bx = -bx
			by = -by
			bz = -bz
			bw = -bw
		var x := ax * iw + bx * w
		var y := ay * iw + by * w
		var z := az * iw + bz * w
		var ww := aw * iw + bw * w
		var n := 1.0 / maxf(1e-6, sqrt(x * x + y * y + z * z + ww * ww))
		out[o] = x * n
		out[o + 1] = y * n
		out[o + 2] = z * n
		out[o + 3] = ww * n
	for k in range(OFF_HIPS, POSE_SIZE):
		out[k] = a[k] * iw + b[k] * w


## out = a composed with an additive delta (b) on the joint rotations, with the
## positional channels of b added on top.
static func add(a: PackedFloat32Array, b: PackedFloat32Array, w: float, out: PackedFloat32Array) -> void:
	if w <= 0.0:
		if out != a:
			for k in POSE_SIZE:
				out[k] = a[k]
		return
	for j in J:
		var o := j * 4
		var qa := Quaternion(a[o], a[o + 1], a[o + 2], a[o + 3])
		var qb := Quaternion(b[o], b[o + 1], b[o + 2], b[o + 3])
		if w < 1.0:
			qb = Quaternion.IDENTITY.slerp(qb, w)
		var r := qa * qb
		out[o] = r.x
		out[o + 1] = r.y
		out[o + 2] = r.z
		out[o + 3] = r.w
	for k in range(OFF_HIPS, OFF_CONTACT_L):
		out[k] = a[k] + b[k] * w
	out[OFF_CONTACT_L] = a[OFF_CONTACT_L]
	out[OFF_CONTACT_R] = a[OFF_CONTACT_R]

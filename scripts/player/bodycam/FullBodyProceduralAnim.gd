class_name FullBodyProceduralAnim
extends Node
## Procedural own-body layer for a first-person bodycam:
##  - own-body render layers (body on layer 2, head/helmet/mask shadows-only on layer 3)
##  - camera pitch spread over the spine (Spine 25%, Chest 35%, UpperChest 40%)
##  - hips lag camera yaw up to +-28 deg, then a foot-shuffle turn step
##  - stride-driven asymmetric footstep impulses into a BodycamCameraRig
##
## Node setup:
##   CharacterBody3D (yaw)
##     BodyModel (body_root; this node's Y rotation = hip yaw offset)
##       ... Skeleton3D (skeleton)
##     CollarbonePivot (pitch) -> ... MainCamera
## Bone pose rotations are rebuilt from the rest pose each frame, so they
## can't drift. Runs after AnimationPlayer/AnimationTree if placed after them
## (process_priority 10) and blends on top of their pose when `additive`.

signal turn_step(side: float)
signal footstep(side: float)

@export_group("Nodes")
@export var body: CharacterBody3D
@export var collarbone: Node3D
@export var body_root: Node3D
@export var skeleton: Skeleton3D
## Optional BodycamCameraRig to receive footstep impulses.
@export var camera_rig: BodycamCameraRig
@export var tuning: BodycamMovementTuning

@export_group("Visibility")
@export_range(1, 20) var body_layer: int = 2
@export_range(1, 20) var head_layer: int = 3
## Mesh names containing any of these are treated as head/helmet/mask.
@export var head_mesh_keywords: PackedStringArray = PackedStringArray(["head", "helmet", "mask", "visor", "hair", "eye", "face"])

@export_group("Spine")
@export var spine_bone: StringName = &"Spine"
@export var chest_bone: StringName = &"Chest"
@export var upper_chest_bone: StringName = &"UpperChest"
@export var spine_weights: Vector3 = Vector3(0.25, 0.35, 0.40)
## Skeleton-space axis that pitches the torso (model right). Flip the sign if
## the model faces +Z.
@export var pitch_axis: Vector3 = Vector3.RIGHT
@export var pitch_sign: float = 1.0
## When true the spine rotation is layered onto the current (animated) pose
## instead of the rest pose.
@export var additive: bool = false

@export_group("Hips")
@export var hip_max_lag_deg: float = 28.0
@export var turn_step_time: float = 0.32
@export var moving_align_speed: float = 9.0

@export_group("Footsteps")
@export var drive_footsteps: bool = true
@export var stride_walk: float = 1.75
@export var stride_sprint: float = 2.3
@export var sprint_speed_ref: float = 6.8
@export var tac_sprint_speed_ref: float = 8.4

var tac_sprint_t: float = 0.0 # fed by the movement controller (0..1)

var _bones: PackedInt32Array = PackedInt32Array([-1, -1, -1])
var _hip_yaw: float = 0.0 # degrees, body_root yaw relative to body
var _last_body_yaw: float = 0.0
var _have_yaw: bool = false
var _turn_t: float = -1.0
var _turn_from: float = 0.0
var _step_dist: float = 0.0
var _step_side: float = 1.0


func _ready() -> void:
	process_priority = 10
	if skeleton != null:
		resolve_bones()
	if body_root != null:
		apply_visibility(body_root)


## Puts every mesh under `root` on the body layer, and head-ish meshes on the
## head layer as shadows-only (seen in shadows, never in your own view).
func apply_visibility(root: Node) -> void:
	for n in root.find_children("*", "GeometryInstance3D", true, false):
		var g := n as GeometryInstance3D
		var lname: String = String(g.name).to_lower()
		var is_head: bool = false
		for kw in head_mesh_keywords:
			if lname.contains(kw):
				is_head = true
				break
		if is_head:
			g.layers = 1 << (head_layer - 1)
			g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		else:
			g.layers = 1 << (body_layer - 1)


## Finds the three spine bones, falling back to Mixamo-style names.
func resolve_bones() -> void:
	var names: Array[StringName] = [spine_bone, chest_bone, upper_chest_bone]
	var fallback: Array[PackedStringArray] = [
		PackedStringArray(["spine", "mixamorig:spine", "spine_01", "spine.001"]),
		PackedStringArray(["chest", "mixamorig:spine1", "spine_02", "spine1", "spine.002"]),
		PackedStringArray(["upperchest", "upper_chest", "mixamorig:spine2", "spine_03", "spine2", "spine.003"]),
	]
	for i in 3:
		var idx: int = skeleton.find_bone(String(names[i]))
		if idx < 0:
			for b in skeleton.get_bone_count():
				if String(skeleton.get_bone_name(b)).to_lower() in fallback[i]:
					idx = b
					break
		_bones[i] = idx


func _physics_process(delta: float) -> void:
	update_body(delta)


func update_body(delta: float) -> void:
	if body == null or delta <= 0.0:
		return
	var turn_yaw: float = _update_hips(delta)
	_update_spine(turn_yaw)
	if drive_footsteps:
		_update_steps(delta)


## Hips stay planted while the camera turns, up to the lag limit; past it a
## short shuffle step re-centres them. Moving re-aligns them smoothly.
## Returns the counter-yaw (deg) the spine must apply to face the camera.
func _update_hips(delta: float) -> float:
	var yaw: float = rad_to_deg(body.global_rotation.y)
	if not _have_yaw:
		_have_yaw = true
		_last_body_yaw = yaw
	var d: float = wrapf(yaw - _last_body_yaw, -180.0, 180.0)
	_last_body_yaw = yaw
	var h_speed: float = Vector2(body.velocity.x, body.velocity.z).length()
	if _turn_t >= 0.0:
		_turn_t += delta / maxf(turn_step_time, 0.01)
		var e: float = clampf(_turn_t, 0.0, 1.0)
		e = e * e * (3.0 - 2.0 * e)
		_turn_from -= d # keep counter-rotating while the step plays
		_hip_yaw = lerpf(_turn_from, 0.0, e)
		if _turn_t >= 1.0:
			_turn_t = -1.0
			_hip_yaw = 0.0
	elif h_speed > 0.6:
		_hip_yaw = lerpf(_hip_yaw - d, 0.0, 1.0 - exp(-moving_align_speed * delta))
	else:
		_hip_yaw -= d
		if absf(_hip_yaw) > hip_max_lag_deg:
			_turn_t = 0.0
			_turn_from = clampf(_hip_yaw, -hip_max_lag_deg, hip_max_lag_deg)
			_hip_yaw = _turn_from
			var side: float = -signf(_hip_yaw)
			turn_step.emit(side)
			if camera_rig != null:
				camera_rig.footstep(side, 0.0, 0.6)
	_hip_yaw = clampf(_hip_yaw, -hip_max_lag_deg, hip_max_lag_deg)
	if body_root != null:
		body_root.rotation.y = deg_to_rad(_hip_yaw)
	return -_hip_yaw


func _update_spine(counter_yaw_deg: float) -> void:
	if skeleton == null:
		return
	var pitch: float = collarbone.rotation.x * pitch_sign if collarbone != null else 0.0
	var yaw: float = deg_to_rad(counter_yaw_deg)
	var w: Array[float] = [spine_weights.x, spine_weights.y, spine_weights.z]
	var p_axis: Vector3 = pitch_axis.normalized()
	for i in 3:
		var b: int = _bones[i]
		if b < 0:
			continue
		var parent: int = skeleton.get_bone_parent(b)
		var parent_rot: Quaternion = Quaternion.IDENTITY
		if parent >= 0:
			parent_rot = skeleton.get_bone_global_rest(parent).basis.get_rotation_quaternion()
		var base: Quaternion = skeleton.get_bone_pose_rotation(b) if additive else skeleton.get_bone_rest(b).basis.get_rotation_quaternion()
		# Rotate around skeleton-space axes, expressed in the parent's frame.
		var world_q: Quaternion = Quaternion(Vector3.UP, yaw * w[i]) * Quaternion(p_axis, pitch * w[i])
		var local_q: Quaternion = parent_rot.inverse() * world_q * parent_rot
		skeleton.set_bone_pose_rotation(b, (local_q * base).normalized())


func _update_steps(delta: float) -> void:
	if not body.is_on_floor():
		return
	var h_speed: float = Vector2(body.velocity.x, body.velocity.z).length()
	if h_speed < 1.0:
		_step_dist = 0.0
		return
	var stride: float = lerpf(stride_walk, stride_sprint, clampf((h_speed - 4.8) / maxf(sprint_speed_ref - 4.8, 0.01), 0.0, 1.0))
	_step_dist += h_speed * delta
	if _step_dist < stride:
		return
	_step_dist = 0.0
	_step_side = -_step_side
	footstep.emit(_step_side)
	if camera_rig != null:
		var tac: float = maxf(tac_sprint_t, clampf((h_speed - sprint_speed_ref) / maxf(tac_sprint_speed_ref - sprint_speed_ref, 0.01), 0.0, 1.0))
		camera_rig.footstep(_step_side, tac)

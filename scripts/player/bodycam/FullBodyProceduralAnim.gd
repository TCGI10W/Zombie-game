class_name FullBodyProceduralAnim
extends Node
## Full procedural operator body animation.
##
## Replaces the old spine-only stub: the whole skeleton is driven from the real
## movement state - a duty-factor gait whose stance travel exactly matches the
## distance covered (so feet do not slide), two-bone leg IK, pelvis drop /
## sway / rotation, aim distributed over the spine and head, a rifle-hold arm
## pose, and blended crouch / sprint / slide / prone / dive / downed / airborne
## poses plus landing compression and lean.
##
## Everything is rebuilt from the rest pose every frame, so nothing can drift.
##
## Model space: the operator faces +Z with its left side at +X (the instance is
## rotated by PI around Y to face Godot's -Z).  A positive rotation about +X
## leans forward, about +Y turns left, about +Z leans right.

signal footstep(side: float)
signal turn_step(side: float)

enum Stance { STAND, CROUCH, CROUCH_SPRINT, SPRINT, TAC_SPRINT, SLIDE, PRONE, DIVE, DOWNED, AIR }

## Render layers for the player's own body (see FPBody).
const BODY_LAYER := 1 << 18        # layer 19: the legs you can see when looking down
const BODY_SHADOW_LAYER := 1 << 19 # layer 20: the rest of the body, shadow only

@export_group("Nodes")
@export var skeleton: Skeleton3D
## Optional BodycamCameraRig that receives the footfall impulses.
@export var camera_rig: BodycamCameraRig

@export_group("Gait")
@export var walk_speed: float = 4.2
@export var sprint_speed: float = 6.6
@export var tac_sprint_speed: float = 8.2
@export var duty_walk: float = 0.62
@export var duty_run: float = 0.40
@export var duty_sprint: float = 0.34
@export var lift_walk: float = 0.075
@export var lift_run: float = 0.14
@export var lift_sprint: float = 0.20
@export var stance_half_width: float = 0.105
@export var idle_half_width: float = 0.150
## How far the ankle may lift off the ground at the back of the stance phase
## (heel rise).  This is what lets a leg reach behind the hip without the
## pelvis having to sink.
@export var heel_rise: float = 0.09
## Hard cap on how far the pelvis may be pulled down to keep a foot reachable.
## Without it an unreachable stride collapses the whole body.
@export var max_pelvis_fix: float = 0.05

@export_group("Body")
@export var lean_angle: float = 0.20
@export var hip_lag_max_deg: float = 26.0
@export var spine_pitch_weights: Vector3 = Vector3(0.25, 0.35, 0.40)
@export var arm_reach_limit: float = 0.98
## Curl the fingers around a held weapon.  Without it the hands hang open.
@export var grip_fingers: bool = true
## How far the upper torso turns to bring the support shoulder forward when a
## weapon is shouldered (radians, negative = right).  A square stance cannot
## reach a handguard with the off hand, so the body blades like a real shooter.
@export var blade_yaw: float = -0.50

@export_group("Weapon hold")
## Third-person weapon hold.  The owner hands the animator the weapon's own
## butt / grip / handguard points; the animator shoulders the weapon, then
## drives both hands onto it with two-bone IK and curls the fingers around it.
## Off by default, so the first-person body keeps its old arm pose.
var weapon_hold: bool = false
## Radians; positive aims up / to the right.  Usually the owner's look angles.
var weapon_aim_pitch: float = 0.0
var weapon_aim_yaw: float = 0.0
## 0..1 low-ready blend (muzzle down and across the body).
var weapon_low_ready: float = 0.0
## Weapon space: muzzle is -Z, up is +Y, the shooter's right is +X.
var weapon_butt_local: Vector3 = Vector3(0.0, 0.03, 0.24)
var weapon_grip_local: Vector3 = Vector3(0.0, -0.068, 0.02)
var weapon_guard_local: Vector3 = Vector3(0.0, 0.015, -0.23)

# --- inputs, written by the owner every frame -------------------------------
var velocity: Vector3 = Vector3.ZERO
var facing_yaw: float = 0.0
## Radians, positive looks up.
var aim_pitch: float = 0.0
## Radians, camera yaw relative to the body facing (positive = left).
var aim_yaw_offset: float = 0.0
var stance: int = Stance.STAND
## -1..1, positive leans right.
var lean: float = 0.0
## Radians; advances PI per step (PlayerController.bob_phase).
var gait_phase: float = 0.0
## Distance covered per step, metres.
var stride: float = 1.24
var grounded: bool = true
## 0..1 landing compression, decays on its own if the owner stops feeding it.
var landing: float = 0.0
## -1 when idle, otherwise 0..1 through a vault / mantle.
var mantle_t: float = -1.0
var hold_weapon: bool = true
## Hand targets in model space, relative to the rest UpperChest position.
var hand_r_target: Vector3 = Vector3(-0.155, 1.30, 0.27)
var hand_l_target: Vector3 = Vector3(0.075, 1.27, 0.50)

# Read-back of the last solve, in skeleton space. Third-person code uses these
# to pin a held weapon to the hand that is actually gripping it.
var solved_hand_r: Vector3 = Vector3(-0.155, 1.30, 0.27)
var solved_hand_l: Vector3 = Vector3(0.075, 1.27, 0.50)
var solved_chest: Vector3 = Vector3(0.0, 1.3, 0.0)
var solved_head: Vector3 = Vector3(0.0, 1.6, 0.0)
## Where the weapon ended up, in skeleton space.  Third-person code puts the
## gun here; the hands are solved onto it, not the other way round.
var solved_weapon: Transform3D = Transform3D.IDENTITY

# --- weapon-hold tuning -----------------------------------------------------
## Where the butt of a shouldered weapon sits, in rest model space.
const SHOULDER_POCKET := Vector3(-0.118, 1.440, 0.020)
## Hand frames in weapon space: wrist -> knuckles, and the palm normal.
const GRIP_FWD := Vector3(0.0, 0.24, -1.0)
const GRIP_PALM := Vector3(-0.86, 0.04, -0.50)
const GUARD_FWD := Vector3(0.80, 0.28, -0.45)
const GUARD_PALM := Vector3(0.25, 0.94, 0.05)
## Where the weapon axis runs through each curled hand, in hand-bone space
## (+Y is wrist -> knuckles, the palm faces -Z).
const GRIP_IN_HAND := Vector3(0.0, 0.070, -0.028)
const GUARD_IN_HAND := Vector3(0.0, 0.058, -0.040)

# --- smoothed pose parameters ------------------------------------------------
var _drop: float = 0.0
var _pitch: float = 0.06
var _prone: float = 0.0
var _slide: float = 0.0
var _air: float = 0.0
var _downed: float = 0.0
var _move_w: float = 0.0
var _speed: float = 0.0
var _dir: Vector3 = Vector3(0, 0, 1)
var _hip_yaw: float = 0.0
var _last_yaw: float = 0.0
var _have_yaw: bool = false
var _land: float = 0.0
var _mantle: float = 0.0
var _step_phase: float = 0.0
var _time: float = 0.0
var _blade: float = 0.0

# --- rest data ---------------------------------------------------------------
var _b: Dictionary = {}        # bone name -> index
var _rest: Dictionary = {}     # bone index -> global rest Transform3D
var _l1: float = 0.46
var _l2: float = 0.41
var _a1: float = 0.29
var _a2: float = 0.25
var _ready_ok: bool = false

const TORSO := ["Spine", "Chest", "UpperChest", "Neck", "Head"]


func _ready() -> void:
	process_priority = 10
	if skeleton != null:
		setup(skeleton)


func setup(sk: Skeleton3D) -> void:
	skeleton = sk
	_b.clear()
	_rest.clear()
	if skeleton == null:
		_ready_ok = false
		return
	for i in skeleton.get_bone_count():
		_b[String(skeleton.get_bone_name(i))] = i
		_rest[i] = skeleton.get_bone_global_rest(i)
	var up: int = _b.get("LeftUpperLeg", -1)
	var lo: int = _b.get("LeftLowerLeg", -1)
	var ft: int = _b.get("LeftFoot", -1)
	if up >= 0 and lo >= 0 and ft >= 0:
		_l1 = (_rest[lo] as Transform3D).origin.distance_to((_rest[up] as Transform3D).origin)
		_l2 = (_rest[ft] as Transform3D).origin.distance_to((_rest[lo] as Transform3D).origin)
	var au: int = _b.get("LeftUpperArm", -1)
	var al: int = _b.get("LeftLowerArm", -1)
	var ah: int = _b.get("LeftHand", -1)
	if au >= 0 and al >= 0 and ah >= 0:
		_a1 = (_rest[al] as Transform3D).origin.distance_to((_rest[au] as Transform3D).origin)
		_a2 = (_rest[ah] as Transform3D).origin.distance_to((_rest[al] as Transform3D).origin)
	_ready_ok = true


func is_ready_to_animate() -> bool:
	return _ready_ok


func _physics_process(delta: float) -> void:
	update_body(delta)


func update_body(delta: float) -> void:
	if not _ready_ok or delta <= 0.0:
		return
	_time += delta
	_blend(delta)
	_solve()


# Re-run only the pose solve with the targets as they stand right now. Used by
# third-person code that repositions the weapon after the first solve and wants
# the arms to follow within the same frame.
func solve_now() -> void:
	if _ready_ok:
		_solve()


# ---------------------------------------------------------------------------
# Blending
# ---------------------------------------------------------------------------
func _blend(delta: float) -> void:
	var h: float = Vector2(velocity.x, velocity.z).length()
	_speed = h
	_move_w = lerpf(_move_w, clampf(h / 1.2, 0.0, 1.0), 1.0 - exp(-9.0 * delta))
	if h > 0.25:
		# Movement direction in model space (+Z is the model's forward).
		var local: Vector3 = skeleton.global_transform.basis.inverse() * velocity
		local.y = 0.0
		if local.length() > 0.001:
			_dir = _dir.slerp(local.normalized(), 1.0 - exp(-12.0 * delta)).normalized()

	var t_drop := 0.0
	var t_pitch := 0.06
	var t_prone := 0.0
	var t_slide := 0.0
	var t_air := 0.0
	var t_downed := 0.0
	match stance:
		Stance.CROUCH:
			t_drop = 0.36
			t_pitch = 0.30
		Stance.CROUCH_SPRINT:
			t_drop = 0.30
			t_pitch = 0.44
		Stance.SPRINT:
			t_drop = 0.03
			t_pitch = 0.22
		Stance.TAC_SPRINT:
			t_drop = 0.05
			t_pitch = 0.34
		Stance.SLIDE:
			t_drop = 0.60
			t_pitch = -0.42
			t_slide = 1.0
		Stance.PRONE:
			t_prone = 1.0
			t_pitch = 1.36
		Stance.DIVE:
			t_prone = 0.75
			t_pitch = 1.05
		Stance.DOWNED:
			t_drop = 0.50
			t_pitch = 0.55
			t_downed = 1.0
		Stance.AIR:
			t_air = 1.0
			t_pitch = 0.12
	if not grounded and stance != Stance.AIR:
		t_air = 1.0
	var ks: float = 1.0 - exp(-7.5 * delta)
	_drop = lerpf(_drop, t_drop, ks)
	_pitch = lerpf(_pitch, t_pitch, ks)
	_prone = lerpf(_prone, t_prone, ks)
	_slide = lerpf(_slide, t_slide, ks)
	_air = lerpf(_air, t_air, 1.0 - exp(-11.0 * delta))
	_downed = lerpf(_downed, t_downed, ks)
	_land = maxf(landing, _land - delta * 3.2)
	_mantle = clampf(mantle_t, 0.0, 1.0) if mantle_t >= 0.0 else 0.0
	# Blade the torso only while a weapon is actually being held, and never in
	# prone (there the chest's own axis points at the ground).
	var t_blade: float = blade_yaw * (1.0 - t_prone) if (hold_weapon and weapon_hold) else 0.0
	_blade = lerpf(_blade, t_blade, 1.0 - exp(-8.0 * delta))

	# Hips lag the camera yaw, then a shuffle step re-centres them.
	var yaw: float = rad_to_deg(facing_yaw)
	if not _have_yaw:
		_have_yaw = true
		_last_yaw = yaw
	var d: float = wrapf(yaw - _last_yaw, -180.0, 180.0)
	_last_yaw = yaw
	if h > 0.6:
		_hip_yaw = lerpf(_hip_yaw - d, 0.0, 1.0 - exp(-9.0 * delta))
	else:
		_hip_yaw -= d
		if absf(_hip_yaw) > hip_lag_max_deg:
			_hip_yaw = clampf(_hip_yaw, -hip_lag_max_deg, hip_lag_max_deg)
			var side: float = -signf(_hip_yaw)
			turn_step.emit(side)
			if camera_rig != null:
				camera_rig.footstep(side, 0.0, 0.55)
			_hip_yaw *= 0.35
	_hip_yaw = clampf(_hip_yaw, -hip_lag_max_deg, hip_lag_max_deg)


# ---------------------------------------------------------------------------
# Solve
# ---------------------------------------------------------------------------
func _solve() -> void:
	var hips_i: int = _b.get("Hips", -1)
	if hips_i < 0:
		return
	var rest_hips: Transform3D = _rest[hips_i]
	var ph: float = fposmod(gait_phase / TAU, 1.0)
	var run_t: float = clampf((_speed - walk_speed) / maxf(sprint_speed - walk_speed, 0.01), 0.0, 1.0)
	var spr_t: float = clampf((_speed - sprint_speed) / maxf(tac_sprint_speed - sprint_speed, 0.01), 0.0, 1.0)
	var duty: float = lerpf(lerpf(duty_walk, duty_run, run_t), duty_sprint, spr_t)
	var lift: float = lerpf(lerpf(lift_walk, lift_run, run_t), lift_sprint, spr_t) * _move_w
	# Distance covered in one full cycle, and therefore the distance a planted
	# foot travels backwards under the body: no sliding by construction.
	var cycle: float = 2.0 * maxf(stride, 0.3)
	var travel: float = duty * cycle
	# --- pelvis -------------------------------------------------------------
	var bob: float = -cos(ph * TAU * 2.0) * lerpf(0.010, 0.030, run_t) * _move_w
	var sway: float = sin(ph * TAU) * lerpf(0.012, 0.022, run_t) * _move_w
	var pelvis_yaw: float = sin(ph * TAU) * 0.09 * _move_w
	var pelvis_roll: float = sin(ph * TAU) * 0.05 * _move_w
	var breathe: float = sin(_time * 1.6) * 0.004 * (1.0 - _move_w)
	var pitch_total: float = _pitch + _land * 0.20 + sin(_mantle * PI) * 0.25

	var hips_pos: Vector3 = rest_hips.origin + Vector3(
		sway, -_drop + bob + breathe - _land * 0.16 + sin(_mantle * PI) * 0.22, 0.0)
	var hips_rot: Basis = (
		Basis(Vector3.UP, deg_to_rad(_hip_yaw) + pelvis_yaw - aim_yaw_offset * 0.10)
		* Basis(Vector3.RIGHT, pitch_total * 0.35)
		* Basis(Vector3.BACK, pelvis_roll + lean * lean_angle * 0.25))
	if _prone > 0.01:
		hips_pos = hips_pos.lerp(Vector3(rest_hips.origin.x, 0.24, rest_hips.origin.z - 0.10), _prone)
		hips_rot = hips_rot.slerp(Basis(Vector3.RIGHT, 1.42), _prone)

	# --- leg targets --------------------------------------------------------
	var leg_len: float = (_l1 + _l2) * 0.992
	# The planted foot travels `duty * cycle` under the body.  A leg of length
	# `leg_len` can only span so much of that from a given pelvis height, so cap
	# the duty factor instead of letting the pelvis sink to make an impossible
	# stride reachable: the leftover becomes flight time, which is what a real
	# run at these speeds has anyway.  No sliding, because the stance travel is
	# still exactly the distance the body covers during the stance.
	var up0: int = _b.get("LeftUpperLeg", -1)
	var joint_y: float = hips_pos.y
	if up0 >= 0:
		joint_y += (_rest[up0] as Transform3D).origin.y - rest_hips.origin.y
	var ankle_y: float = _ankle_height()
	var gap_front: float = joint_y - ankle_y
	var gap_back: float = joint_y - (ankle_y + heel_rise)
	var reach_front: float = sqrt(maxf(leg_len * leg_len - gap_front * gap_front, 0.0))
	var reach_back: float = sqrt(maxf(leg_len * leg_len - gap_back * gap_back, 0.0))
	var travel_max: float = maxf(reach_front + reach_back, 0.10)
	duty = clampf(minf(duty, travel_max / cycle), 0.08, 1.0)
	travel = duty * cycle

	var half_w: float = lerpf(idle_half_width, stance_half_width, _move_w)
	var targets: Array[Vector3] = []
	var joints: Array[Vector3] = []
	var leg_up: Array[int] = []
	for i in 2:
		var sgn: float = 1.0 if i == 0 else -1.0
		var up_i: int = _b.get("LeftUpperLeg" if i == 0 else "RightUpperLeg", -1)
		leg_up.append(up_i)
		targets.append(Vector3.ZERO)
		joints.append(Vector3.ZERO)
		if up_i < 0:
			continue
		joints[i] = hips_pos + hips_rot * ((_rest[up_i] as Transform3D).origin - rest_hips.origin)
		var foot_ph: float = fposmod(ph + (0.0 if i == 0 else 0.5), 1.0)
		var base := Vector3(sgn * half_w, 0.0, 0.0)
		# The stride offset only exists while the body is actually travelling.
		# Without the _move_w weight a standing player is left doing the splits a
		# full stride apart, which drags the pelvis down ~0.4 m to keep both feet
		# reachable.  `along` is linear in `travel`, so scaling travel is the same
		# as blending the whole gait foot back onto the neutral stance.
		var t: Vector3 = _gait_foot(foot_ph, duty, travel * _move_w, lift, base, heel_rise * _move_w)
		t = t.lerp(_stance_foot(sgn, i), _slide)
		t = t.lerp(_prone_foot(sgn), _prone)
		t = t.lerp(_air_foot(sgn, base), _air * 0.85)
		t = t.lerp(_downed_foot(sgn), _downed)
		t.y += ankle_y
		targets[i] = t

	# Drop the pelvis until both stance legs can reach their targets.
	var drop_fix: float = 0.0
	for i in 2:
		if leg_up[i] < 0:
			continue
		var rel: Vector3 = targets[i] - joints[i]
		var horiz: float = Vector2(rel.x, rel.z).length()
		if horiz < leg_len:
			var need_y: float = targets[i].y + sqrt(leg_len * leg_len - horiz * horiz)
			if joints[i].y > need_y:
				drop_fix = maxf(drop_fix, joints[i].y - need_y)
	drop_fix = minf(drop_fix, max_pelvis_fix)
	if drop_fix > 0.0:
		hips_pos.y -= drop_fix
		for i in 2:
			if leg_up[i] < 0:
				continue
			joints[i] = hips_pos + hips_rot * ((_rest[leg_up[i]] as Transform3D).origin - rest_hips.origin)

	# Anything still out of reach is pulled in rather than stretched: a foot
	# that slides a little at the very end of a stride reads far better than a
	# shin that grows.
	for i in 2:
		if leg_up[i] < 0:
			continue
		var dv2: Vector3 = targets[i] - joints[i]
		var dl: float = dv2.length()
		if dl > leg_len:
			targets[i] = joints[i] + dv2 / dl * leg_len

	# --- torso --------------------------------------------------------------
	skeleton.set_bone_global_pose(hips_i, Transform3D(hips_rot * rest_hips.basis, hips_pos))
	var acc: Basis = hips_rot
	var pos: Vector3 = hips_pos
	var parent_origin: Vector3 = rest_hips.origin
	var torso_w: Array[float] = [
		spine_pitch_weights.x, spine_pitch_weights.y, spine_pitch_weights.z, 0.10, 0.12]
	var spine_sum: float = maxf(spine_pitch_weights.x + spine_pitch_weights.y + spine_pitch_weights.z, 0.001)
	# In prone the hips already carry the whole body pitch, so the extra
	# per-vertebra lean would fold the chest into the ground.
	var torso_lean: float = pitch_total * 0.22 * (1.0 - _prone)
	var chest_acc: Basis = acc
	var chest_pos: Vector3 = pos
	for i in TORSO.size():
		var bi: int = _b.get(String(TORSO[i]), -1)
		if bi < 0:
			continue
		var rb: Transform3D = _rest[bi]
		pos = pos + acc * (rb.origin - parent_origin)
		parent_origin = rb.origin
		var w: float = torso_w[i]
		var is_head: bool = i >= 3
		# Blade the spine towards the weapon, then take it straight back out at
		# the neck so the head keeps looking where the owner looks.
		var blade_i: float = -_blade if is_head else _blade * torso_w[i] / spine_sum
		var d_rot: Basis = (
			Basis(Vector3.UP, blade_i + aim_yaw_offset * w - (0.0 if is_head else pelvis_yaw * 0.5))
			* Basis(Vector3.RIGHT, -aim_pitch * 0.55 * w + (0.0 if is_head else torso_lean))
			* Basis(Vector3.BACK, (0.0 if is_head else lean * lean_angle * w)))
		acc = acc * d_rot
		skeleton.set_bone_global_pose(bi, Transform3D(acc * rb.basis, pos))
		if i == 2:
			chest_acc = acc
			chest_pos = pos
		elif i == 4:
			solved_head = pos

	# --- legs ---------------------------------------------------------------
	for i in 2:
		var side: String = "Left" if i == 0 else "Right"
		var up_i: int = leg_up[i]
		var lo_i: int = _b.get(side + "LowerLeg", -1)
		var ft_i: int = _b.get(side + "Foot", -1)
		if up_i < 0 or lo_i < 0 or ft_i < 0:
			continue
		var pole := Vector3(0.0, 0.25, 1.0)
		var knee: Vector3 = _solve_joint(joints[i], targets[i], _l1, _l2, pole)
		_pose_limb(up_i, lo_i, ft_i, joints[i], knee, targets[i], pole)
		var foot_ph2: float = fposmod(ph + (0.0 if i == 0 else 0.5), 1.0)
		var swing: float = _foot_pitch(foot_ph2, duty) * _move_w * (1.0 - _slide) * (1.0 - _prone)
		skeleton.set_bone_global_pose(ft_i, Transform3D(Basis(Vector3.RIGHT, swing) * (_rest[ft_i] as Transform3D).basis, targets[i]))

	# --- arms ---------------------------------------------------------------
	var uc_i: int = _b.get("UpperChest", -1)
	var uc_origin: Vector3 = (_rest[uc_i] as Transform3D).origin if uc_i >= 0 else Vector3.ZERO
	var holding: bool = hold_weapon and weapon_hold
	var a_shoulder: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
	var a_target: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
	var a_hand: Array[Basis] = [Basis.IDENTITY, Basis.IDENTITY]
	for i in 2:
		var side2: String = "Left" if i == 0 else "Right"
		var sh_i: int = _b.get(side2 + "Shoulder", -1)
		var au_i: int = _b.get(side2 + "UpperArm", -1)
		if sh_i < 0 or au_i < 0 or uc_i < 0:
			continue
		var sh_rest: Transform3D = _rest[sh_i]
		var sh_pos: Vector3 = chest_pos + chest_acc * (sh_rest.origin - uc_origin)
		skeleton.set_bone_global_pose(sh_i, Transform3D(chest_acc * sh_rest.basis, sh_pos))
		var arm_rest: Transform3D = _rest[au_i]
		a_shoulder[i] = sh_pos + chest_acc * (arm_rest.origin - sh_rest.origin)
		if holding:
			continue
		var want: Vector3 = hand_l_target if i == 0 else hand_r_target
		if not hold_weapon:
			want = a_shoulder[i] + Vector3(0.10 if i == 0 else -0.10, -0.46, 0.10)
		a_target[i] = chest_pos + chest_acc * (want - uc_origin)
	if holding:
		_solve_weapon_hold(chest_pos, chest_acc, uc_origin, a_shoulder, a_target, a_hand)
	for i in 2:
		var side3: String = "Left" if i == 0 else "Right"
		var au2_i: int = _b.get(side3 + "UpperArm", -1)
		var al_i: int = _b.get(side3 + "LowerArm", -1)
		var ah_i: int = _b.get(side3 + "Hand", -1)
		if au2_i < 0 or al_i < 0 or ah_i < 0:
			continue
		var shoulder: Vector3 = a_shoulder[i]
		var target: Vector3 = a_target[i]
		var sgn2: float = 1.0 if i == 0 else -1.0
		# Elbows hang down and out; in prone they splay sideways along the ground.
		var pole2: Vector3 = Vector3(sgn2 * 0.55, -1.0, -0.30).lerp(
			Vector3(sgn2 * 1.0, -0.12, -0.45), _prone)
		# Anything out of reach is pulled in rather than letting the shoulder
		# stretch: a hand that drifts a little reads far better than a broken
		# shoulder.  The weapon itself is already kept inside both arms' reach by
		# _solve_weapon_hold, so this only ever bites on the unarmed pose.
		var reach: float = (_a1 + _a2) * arm_reach_limit
		var dv: Vector3 = target - shoulder
		if dv.length() > reach:
			target = shoulder + dv.normalized() * reach
		if i == 0:
			solved_hand_l = target
		else:
			solved_hand_r = target
		solved_chest = chest_pos
		var elbow: Vector3 = _solve_joint(shoulder, target, _a1, _a2, pole2)
		_pose_limb(au2_i, al_i, ah_i, shoulder, elbow, target, pole2)
		if holding:
			skeleton.set_bone_global_pose(ah_i, Transform3D(a_hand[i], target))
		else:
			skeleton.set_bone_global_pose(ah_i, Transform3D(chest_acc * (_rest[ah_i] as Transform3D).basis, target))

	# --- footfalls ----------------------------------------------------------
	if grip_fingers and hold_weapon:
		_grip_fingers()
	if _move_w > 0.3 and grounded and _slide < 0.5 and _prone < 0.5:
		var cur: float = fposmod(ph, 1.0)
		if cur < _step_phase:
			footstep.emit(1.0)
			if camera_rig != null:
				camera_rig.footstep(1.0, 0.0, 1.0)
		var cur_r: float = fposmod(ph + 0.5, 1.0)
		if cur_r < fposmod(_step_phase + 0.5, 1.0):
			footstep.emit(-1.0)
			if camera_rig != null:
				camera_rig.footstep(-1.0, 0.0, 1.0)
		_step_phase = cur


## Curl every finger around the held weapon.  The rig's hand bone runs +Y from
## the wrist to the knuckles with the palm facing -Z, so a finger curls with a
## negative rotation about its parent's local X, and the thumb opposes with a
## rotation about the hand's Y (mirrored for the right hand).
func _grip_fingers() -> void:
	for side in [["Left", 1.0], ["Right", -1.0]]:
		var pre: String = side[0]
		var sgn: float = side[1]
		if _b.get(pre + "Hand", -1) < 0:
			continue
		for fn in ["Index", "Middle", "Ring", "Little"]:
			_curl_bone(_b.get(pre + fn + "Proximal", -1), 1.05)
			_curl_bone(_b.get(pre + fn + "Intermediate", -1), 1.30)
			_curl_bone(_b.get(pre + fn + "Distal", -1), 0.80)
		_curl_bone(_b.get(pre + "ThumbMetacarpal", -1), -sgn * 0.55, Vector3.UP)
		_curl_bone(_b.get(pre + "ThumbProximal", -1), 0.55)
		_curl_bone(_b.get(pre + "ThumbDistal", -1), 0.60)


## Rotates a finger bone by `angle` about `axis`, expressed in its parent's
## frame (the hand, or the previous finger segment).  set_bone_pose_rotation
## replaces the rest rotation, so the rest basis is folded in here.
func _curl_bone(i: int, angle: float, axis: Vector3 = Vector3.RIGHT) -> void:
	if i < 0:
		return
	var rb: Basis = skeleton.get_bone_rest(i).basis
	skeleton.set_bone_pose_rotation(i, (Basis(axis, -angle) * rb).get_rotation_quaternion())


## Shoulders the weapon and puts both hands on it.
##
## The weapon is anchored to the body (butt in the right shoulder pocket, so it
## pivots there as the aim moves) and the hands are then driven onto the
## weapon's own grip / handguard points.  If an arm cannot reach, the weapon
## slides towards the shoulder instead of the shoulder stretching.
func _solve_weapon_hold(chest_pos: Vector3, chest_acc: Basis, uc_origin: Vector3,
		shoulder: Array[Vector3], target: Array[Vector3], hand: Array[Basis]) -> void:
	var low: float = clampf(weapon_low_ready, 0.0, 1.0)
	# Weapon forward is -Z; the model faces +Z, hence the half turn.
	var gb: Basis = (Basis(Vector3.UP, PI + weapon_aim_yaw + low * 0.42)
		* Basis(Vector3.RIGHT, weapon_aim_pitch - low * 0.50))
	var origin: Vector3 = chest_pos + chest_acc * (SHOULDER_POCKET - uc_origin) - gb * weapon_butt_local
	if _prone > 0.001:
		# Prone: the weapon lies along the ground in front of the shoulders, its
		# pistol grip level with them, so the magazine just clears the floor.
		var sh_mid: Vector3 = (shoulder[0] + shoulder[1]) * 0.5
		var prone_o := Vector3(sh_mid.x - 0.045,
			sh_mid.y - weapon_grip_local.y + 0.02, sh_mid.z + 0.20)
		origin = origin.lerp(prone_o, _prone)
	var loc: Array[Vector3] = [weapon_guard_local, weapon_grip_local]
	var in_hand: Array[Vector3] = [GUARD_IN_HAND, GRIP_IN_HAND]
	var fwd: Array[Vector3] = [GUARD_FWD, GRIP_FWD]
	var palm: Array[Vector3] = [GUARD_PALM, GRIP_PALM]
	for i in 2:
		hand[i] = _hand_frame(gb * fwd[i], gb * palm[i])
		target[i] = origin + gb * loc[i] - hand[i] * in_hand[i]
	var reach: float = (_a1 + _a2) * arm_reach_limit
	for _pass in 2:
		var shift := Vector3.ZERO
		for i in 2:
			var d: Vector3 = target[i] + shift - shoulder[i]
			var l: float = d.length()
			if l > reach:
				shift += shoulder[i] + d / l * reach - (target[i] + shift)
		if shift == Vector3.ZERO:
			break
		origin += shift
		for i in 2:
			target[i] += shift
	solved_weapon = Transform3D(gb, origin)


## Hand bone basis from the direction the wrist -> knuckles should run and the
## direction the palm should face.  +Y is the finger direction and the palm
## normal is -Z, which is true for both hands on this rig.
func _hand_frame(fwd: Vector3, palm: Vector3) -> Basis:
	var y: Vector3 = fwd.normalized()
	var z: Vector3 = palm - y * palm.dot(y)
	if z.length_squared() < 0.000001:
		z = Vector3.UP - y * y.y
	z = -z.normalized()
	return Basis(y.cross(z), y, z)


func _ankle_height() -> float:
	var ft: int = _b.get("LeftFoot", -1)
	return (_rest[ft] as Transform3D).origin.y if ft >= 0 else 0.07


func _gait_foot(ph: float, duty: float, travel: float, lift: float, base: Vector3, rise: float = 0.0) -> Vector3:
	var along: float
	var up: float = 0.0
	if ph < duty:
		along = (0.5 - ph / maxf(duty, 0.001)) * travel
		# Heel rise: the ankle climbs as the foot rolls onto the toe behind the
		# hip.  This is what lets the trailing leg reach without sinking.
		var back: float = clampf(-along / maxf(travel * 0.5, 0.001), 0.0, 1.0)
		up = rise * back * back
	else:
		var u: float = (ph - duty) / maxf(1.0 - duty, 0.001)
		along = (-0.5 + u * u * (3.0 - 2.0 * u)) * travel
		up = sin(u * PI) * lift
	var p: Vector3 = base + _dir * along
	p.y = up
	return p


func _foot_pitch(ph: float, duty: float) -> float:
	if ph < duty:
		return lerpf(-0.14, 0.16, ph / maxf(duty, 0.001))
	var u: float = (ph - duty) / maxf(1.0 - duty, 0.001)
	return lerpf(0.16, -0.14, u) + sin(u * PI) * 0.25


func _stance_foot(sgn: float, idx: int) -> Vector3:
	# Slide: lead leg straight out in front, trailing leg tucked under.
	if idx == 0:
		return Vector3(sgn * 0.10, 0.02, 0.72)
	return Vector3(sgn * 0.16, 0.10, 0.28)


func _prone_foot(sgn: float) -> Vector3:
	return Vector3(sgn * 0.20, 0.02, -0.82)


func _air_foot(sgn: float, base: Vector3) -> Vector3:
	return Vector3(base.x, 0.20 + (0.10 if sgn > 0.0 else 0.0), 0.12 if sgn > 0.0 else -0.14)


func _downed_foot(sgn: float) -> Vector3:
	return Vector3(sgn * 0.16, 0.0, 0.34 if sgn > 0.0 else 0.12)


# ---------------------------------------------------------------------------
# Two-bone IK
# ---------------------------------------------------------------------------
static func _solve_joint(a: Vector3, c: Vector3, l1: float, l2: float, pole: Vector3) -> Vector3:
	var d: Vector3 = c - a
	var dist: float = clampf(d.length(), absf(l1 - l2) + 0.002, (l1 + l2) * 0.9995)
	var dir: Vector3 = d / maxf(d.length(), 0.00001)
	var x: float = (l1 * l1 - l2 * l2 + dist * dist) / (2.0 * dist)
	var h: float = sqrt(maxf(l1 * l1 - x * x, 0.0))
	var up: Vector3 = pole - dir * pole.dot(dir)
	if up.length_squared() < 0.000001:
		up = Vector3.UP - dir * dir.y
	return a + dir * x + up.normalized() * h


static func _frame(a: Vector3, n: Vector3) -> Basis:
	var x: Vector3 = a.normalized()
	var y: Vector3 = n - x * n.dot(x)
	if y.length_squared() < 0.000001:
		y = Vector3.UP - x * x.y
	y = y.normalized()
	return Basis(x, y, x.cross(y))


## Orients the two bones of a limb so they run a -> b -> c, with `bend` as the
## direction the middle joint points (the same reference is used for the rest
## pose, so the limb keeps its natural twist).
func _pose_limb(up_i: int, lo_i: int, end_i: int, a: Vector3, b: Vector3, c: Vector3, bend: Vector3) -> void:
	var r_up: Transform3D = _rest[up_i]
	var r_lo: Transform3D = _rest[lo_i]
	var r_end: Transform3D = _rest[end_i]
	var d0a: Vector3 = r_lo.origin - r_up.origin
	var d0b: Vector3 = r_end.origin - r_lo.origin
	var d1a: Vector3 = b - a
	var d1b: Vector3 = c - b
	var ra: Basis = _frame(d1a, bend) * _frame(d0a, bend).inverse()
	var rb: Basis = _frame(d1b, bend) * _frame(d0b, bend).inverse()
	skeleton.set_bone_global_pose(up_i, Transform3D(ra * r_up.basis, a))
	skeleton.set_bone_global_pose(lo_i, Transform3D(rb * r_lo.basis, b))

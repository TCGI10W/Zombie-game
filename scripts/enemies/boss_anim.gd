extends RefCounted
class_name BossProceduralAnim
##
## Procedural animation for the five rigid-part boss models.
##
## The boss glbs have no skeleton: each is 13 nodes, six of which are pivots
## (Torso / Head / ArmL / ArmR / LegL / LegR) with a single rigid mesh under
## each. That is the whole rig, so this animator drives those six pivots (plus
## the model "Root" node that owns them, which carries the pelvis) and gets
## believable heavy-creature motion out of them:
##
##   * the gait phase advances with the distance actually travelled, so a
##     planted foot does not slide, and the stride length grows with speed;
##   * each foot is planted in WORLD space for its whole stance and the leg is
##     solved so its lowest point (heel -> sole -> toe) sits exactly on the
##     ground; the pelvis height comes from the support leg, so the body rises
##     over mid-stance and sinks into double support like an inverted pendulum;
##   * a small non-uniform scale on the leg pivot is used as a fake knee, which
##     lets the foot lift during the swing and lets the leg shorten when the
##     body dips into a step (kept inside +-8% so it reads as a bent knee);
##   * weight shift toward the planted foot, pelvis yaw with the chest counter
##     rotating against it, forward lean from speed AND acceleration, arms that
##     lag behind the chest on an under-damped spring (follow-through), and a
##     stabilised head that tracks a look-at target;
##   * authored attack (wind-up / strike / recovery), stagger and death
##     sequences that blend in and out of the locomotion pose;
##   * per-boss personality profiles, and automatic amplitude scaling by size.
##
## Optional knee / elbow joints (KneeL, KneeR, ElbowL, ElbowR) are picked up
## automatically when the model has them; the two-bone IK path is used then and
## the rigid solve is used otherwise, so the same code drives both.
##
## Typical use (see the API notes at the bottom of this header):
##     var anim := BossProceduralAnim.new()
##     anim.bind(model_instance, "gorilla", model_scale)
##     anim.footstep.connect(_on_boss_step)
##     ...
##     anim.update(delta, "walk", speed, local_vel, yaw_rate, look_local)
##
## ---------------------------------------------------------------------------
## API
## ---------------------------------------------------------------------------
## bind(model: Node3D, profile: String = "upright", size: float = 1.0) -> bool
##     Finds the six pivots under `model` (find_child, so any depth works),
##     measures the real foot/hand geometry from the meshes and builds the
##     sole profiles. `profile` is one of PROFILES; `size` is the model's
##     world scale (the owner multiplies it into the pose amplitude and slows
##     the springs down so a bigger boss moves heavier). Returns false when the
##     pivots are missing.
##
## update(delta, mode, speed, local_vel, yaw_rate, look_local) -> bool
##     Call once per rendered frame. Returns true when a foot landed this
##     frame (the same convention as ZombieRig.update, so the existing
##     footstep audio call can be reused).
##       mode       "idle" | "walk" | "run" | "stunned" | "dead"
##                  (walk/run only pick the stance fraction; the gait itself is
##                  driven by the real movement)
##       speed      ground speed in WORLD units (m/s), used as a hint when the
##                  body is not actually moving (net puppets, animating in
##                  place)
##       local_vel  velocity in the model's local frame in MODEL units, i.e.
##                  (global_basis.inverse() * velocity) / model_scale
##       yaw_rate   body yaw rate in rad/s
##       look_local look-at target in the owner's local frame, world units
##                  (the existing `to_local(player_pos + Vector3(0, 1.45, 0))`)
##                  or Vector3.ZERO for "no target"
##
## start_attack(kind := -1, length := -1.0) -> void
##     Plays an authored wind-up / strike / recovery over the upper body.
##     kind -1 uses the profile default; otherwise ATTACK_SLAM / ATTACK_SWIPE_R /
##     ATTACK_SWIPE_L / ATTACK_LUNGE / ATTACK_AIM.
##     Emits attack_windup(kind), attack_impact(kind) on the damage frame and
##     attack_finished(kind). length <= 0 uses the profile default.
##
## start_stagger(strength := 1.0, from_local := Vector3.ZERO) -> void
##     Hit reaction: the chest recoils away from the hit, a foot steps back and
##     the body recovers. Emits stagger_started(strength).
##
## start_death(kind := DEATH_FORWARD) -> void
##     Collapse sequence; emits death_impact(strength) when the body lands and
##     death_finished() at the end. The final pose is held until reset().
##
## hit(strength, from_local, region := "torso") -> void
##     Additive flinch on top of anything else. region is one of "head",
##     "torso", "arm_l", "arm_r", "leg_l", "leg_r" (the same zone names the
##     boss hurtboxes use). Cheap, call it for every bullet.
##
## reset() -> void     re-plants both feet (after a teleport / spawn).
## is_attacking() / is_dead() / get_state() for game logic and debugging.
##
## Signals: footstep(side, strength), attack_windup(kind), attack_impact(kind),
##          attack_finished(kind), stagger_started(strength),
##          death_impact(strength), death_finished().
## ---------------------------------------------------------------------------

# --- signals ---------------------------------------------------------------
signal footstep(side: int, strength: float)
signal attack_windup(kind: int)
signal attack_impact(kind: int)
signal attack_finished(kind: int)
signal stagger_started(strength: float)
signal death_impact(strength: float)
signal death_finished()

# --- constants -------------------------------------------------------------
const SIDE_L := 0
const SIDE_R := 1

const ATTACK_SLAM := 0     # both arms overhead, smash down (gorilla ground pound)
const ATTACK_SWIPE_R := 1  # right arm sweeps across
const ATTACK_SWIPE_L := 2  # left arm sweeps across
const ATTACK_LUNGE := 3    # both arms thrust forward with a body lunge
const ATTACK_AIM := 4      # weapon bosses: raise, hold, fire (impact = the shot)

const DEATH_FORWARD := 0
const DEATH_BACKWARD := 1
const DEATH_SIDEWAYS := 2

const PIVOTS := ["Torso", "Head", "ArmL", "ArmR", "LegL", "LegR"]
const LEG_NAMES := ["LegL", "LegR"]
const ARM_NAMES := ["ArmL", "ArmR"]

## Per-boss personality. All lengths are in model units (the glb space).
##   stride      min / max distance covered per full gait cycle
##   ref_speed   speed at which the max stride is reached
##   duty        stance fraction at walk / at run
##   lift        swing foot height
##   hunch       resting chest pitch (rad)
##   lean        extra chest pitch per m/s, lean_acc per m/s^2
##   bob         extra pelvis bob on top of the pendulum, dip = weight
##               acceptance dip at foot strike
##   sway        lateral weight shift, hip_yaw / chest_yaw = pelvis twist and
##               the counter rotation of the chest
##   arm_swing   arm swing amplitude, arm_lag = phase lag behind the legs
##   arm_pose    resting arm offsets (x = swing, z = outward) per arm, mirrored
##   head_stab   how much of the chest rotation the head cancels
##   look        look-at weight
##   mass        spring slowness multiplier (heavier = slower follow-through)
##   attack      default attack kind and length
const PROFILES := {
	"gorilla": {
		"stride": Vector2(0.95, 1.75), "ref_speed": 4.6, "duty": Vector2(0.66, 0.56),
		"lift": 0.13, "hunch": 0.30, "lean": 0.050, "lean_acc": 0.030,
		"bob": 0.012, "dip": 0.055, "sway": 0.085, "hip_yaw": 0.115, "chest_yaw": 0.165,
		"arm_swing": 0.42, "arm_lag": 0.10, "arm_pose": Vector3(-0.72, 0.0, 0.28),
		"head_stab": 0.55, "look": 0.85, "mass": 2.3, "attack": [ATTACK_SLAM, 1.25],
		"knuckle": true, "weapon": false, "glide": 0.0,
	},
	"upright": {
		"stride": Vector2(0.80, 1.55), "ref_speed": 4.2, "duty": Vector2(0.62, 0.52),
		"lift": 0.11, "hunch": 0.06, "lean": 0.045, "lean_acc": 0.035,
		"bob": 0.010, "dip": 0.045, "sway": 0.060, "hip_yaw": 0.105, "chest_yaw": 0.150,
		"arm_swing": 0.36, "arm_lag": 0.09, "arm_pose": Vector3(0.06, 0.0, -0.05),
		"head_stab": 0.70, "look": 0.95, "mass": 1.6, "attack": [ATTACK_SWIPE_R, 1.0],
		"knuckle": false, "weapon": false, "glide": 0.0,
	},
	"gunner": {
		"stride": Vector2(0.78, 1.45), "ref_speed": 4.0, "duty": Vector2(0.62, 0.54),
		"lift": 0.09, "hunch": 0.05, "lean": 0.030, "lean_acc": 0.030,
		"bob": 0.008, "dip": 0.035, "sway": 0.045, "hip_yaw": 0.085, "chest_yaw": 0.090,
		"arm_swing": 0.05, "arm_lag": 0.05, "arm_pose": Vector3(0.0, 0.0, 0.0),
		"head_stab": 0.80, "look": 1.0, "mass": 1.5, "attack": [ATTACK_AIM, 0.9],
		"knuckle": false, "weapon": true, "glide": 0.0,
	},
	"juggernaut": {
		"stride": Vector2(0.95, 1.65), "ref_speed": 3.4, "duty": Vector2(0.68, 0.60),
		"lift": 0.10, "hunch": 0.10, "lean": 0.040, "lean_acc": 0.025,
		"bob": 0.012, "dip": 0.060, "sway": 0.075, "hip_yaw": 0.095, "chest_yaw": 0.105,
		"arm_swing": 0.05, "arm_lag": 0.05, "arm_pose": Vector3(0.0, 0.0, 0.0),
		"head_stab": 0.75, "look": 0.9, "mass": 2.6, "attack": [ATTACK_AIM, 1.1],
		"knuckle": false, "weapon": true, "glide": 0.0,
	},
	"caster": {
		"stride": Vector2(0.70, 1.30), "ref_speed": 3.6, "duty": Vector2(0.58, 0.52),
		"lift": 0.05, "hunch": 0.04, "lean": 0.035, "lean_acc": 0.020,
		"bob": 0.006, "dip": 0.015, "sway": 0.030, "hip_yaw": 0.060, "chest_yaw": 0.085,
		"arm_swing": 0.16, "arm_lag": 0.14, "arm_pose": Vector3(0.05, 0.0, -0.12),
		"head_stab": 0.85, "look": 1.0, "mass": 1.3, "attack": [ATTACK_LUNGE, 1.15],
		"knuckle": false, "weapon": false, "glide": 0.75,
	},
	"phantom": {
		"stride": Vector2(0.95, 1.75), "ref_speed": 4.4, "duty": Vector2(0.54, 0.48),
		"lift": 0.07, "hunch": 0.12, "lean": 0.060, "lean_acc": 0.030,
		"bob": 0.006, "dip": 0.020, "sway": 0.040, "hip_yaw": 0.070, "chest_yaw": 0.120,
		"arm_swing": 0.22, "arm_lag": 0.16, "arm_pose": Vector3(0.12, 0.0, -0.22),
		"head_stab": 0.80, "look": 1.0, "mass": 1.4, "attack": [ATTACK_LUNGE, 1.0],
		"knuckle": false, "weapon": false, "glide": 0.55,
	},
}

# --- state -----------------------------------------------------------------
var nodes: Dictionary = {}
var root: Node3D = null   # parent of Torso: carries the pelvis transform
var body: Node3D = null   # parent of root: the ground-truth body frame
var profile: Dictionary = PROFILES["upright"]
var profile_name: String = "upright"
var size: float = 1.0

var rest_pos: Dictionary = {}    # pivot -> rest position in root space
var rest_basis: Dictionary = {}  # pivot -> rest basis
var hip_height: float = 0.96     # rest height of the hip pivots
var leg_len: Array[float] = [0.9, 0.9]
var leg_anchor: Array[Vector2] = [Vector2(-0.9, 0.0), Vector2(-0.9, 0.0)]
var leg_hull: Array = [[], []]   # per leg: PackedVector2Array of (y, z)
var knee_nodes: Array = [null, null]
var knee_rest: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var knee_len: Array[float] = [0.0, 0.0]
var shin_len: Array[float] = [0.0, 0.0]
var arm_tip: Array[Vector3] = [Vector3(0, -0.6, 0), Vector3(0, -0.6, 0)]
var arm_len: Array[float] = [0.6, 0.6]
var elbow_nodes: Array = [null, null]
var gun_dir: Vector3 = Vector3(0, 0, -1)

# gait
var phase: float = 0.0
var step_count: int = 0
var _legs: Array = []
var _body_prev: Transform3D = Transform3D.IDENTITY
var _has_prev: bool = false
var _vel_model: Vector3 = Vector3.ZERO
var _speed: float = 0.0
var _move_w: float = 0.0
var _idle_w: float = 1.0
var _accel: Vector3 = Vector3.ZERO
var _prev_vel_model: Vector3 = Vector3.ZERO
var _yaw_rate: float = 0.0
var _time: float = 0.0

# pelvis / torso springs
var _pelvis_drop: float = 0.0
var _pelvis_drop_v: float = 0.0
var _dip: Vector2 = Vector2.ZERO        # (value, velocity) weight-acceptance dip
var _sway: Vector2 = Vector2.ZERO
var _lean: Vector2 = Vector2.ZERO       # (pitch, roll) from acceleration
var _chest_yaw: Vector2 = Vector2.ZERO
var _arm_spring: Array[Vector2] = [Vector2.ZERO, Vector2.ZERO]
var _arm_side: Array[Vector2] = [Vector2.ZERO, Vector2.ZERO]
var _head_look: Vector2 = Vector2.ZERO  # (yaw, pitch)
var _head_hit: Vector2 = Vector2.ZERO
var _flinch: Vector3 = Vector3.ZERO     # chest flinch (pitch, yaw, roll)
var _flinch_v: Vector3 = Vector3.ZERO
var _recoil: Vector2 = Vector2.ZERO     # weapon recoil kick

# overlays
var _attack_t: float = -1.0
var _attack_len: float = 1.0
var _attack_kind: int = 0
var _attack_impact_sent: bool = false
var _attack_windup_sent: bool = false
var _stagger_t: float = -1.0
var _stagger_len: float = 0.8
var _stagger_str: float = 1.0
var _stagger_dir: Vector3 = Vector3.ZERO
var _stagger_stepped: bool = false
var _dead: bool = false
var _death_t: float = 0.0
var _death_len: float = 1.7
var _death_kind: int = 0
var _death_impact_sent: bool = false
var _death_done_sent: bool = false
var _pose_from: Dictionary = {}
var _root_from: Transform3D = Transform3D.IDENTITY
var _stun_w: float = 0.0
var _aim_w: float = 0.0
var _bound: bool = false


class LegState:
	var u: float = 0.0
	var stance: bool = true
	var plant_w: Vector3 = Vector3.ZERO
	var from_w: Vector3 = Vector3.ZERO
	var tgt_w: Vector3 = Vector3.ZERO
	var contact: Vector2 = Vector2.ZERO
	var pitch: float = 0.0
	var roll: float = 0.0
	var scale_k: float = 1.0
	var solved: bool = false
	var foot_speed: float = 0.0


# --- setup -----------------------------------------------------------------

func bind(model: Node3D, profile_name_in: String = "upright", size_in: float = 1.0) -> bool:
	nodes.clear()
	rest_pos.clear()
	rest_basis.clear()
	if model == null:
		return false
	for n in PIVOTS:
		var piv := model.find_child(n, true, false) as Node3D
		if piv == null:
			continue
		nodes[n] = piv
		rest_pos[n] = piv.position
		rest_basis[n] = piv.basis
	if not nodes.has("Torso") or not nodes.has("LegL") or not nodes.has("LegR"):
		push_warning("BossProceduralAnim.bind: model has no Torso/LegL/LegR pivots")
		return false
	root = (nodes["Torso"] as Node3D).get_parent() as Node3D
	body = root.get_parent() as Node3D if root else null
	if body == null:
		body = root
	profile_name = profile_name_in if PROFILES.has(profile_name_in) else "upright"
	profile = PROFILES[profile_name]
	size = maxf(0.2, size_in)

	hip_height = (rest_pos["LegL"] as Vector3).y
	for i in 2:
		var leg_name: String = LEG_NAMES[i]
		var piv: Node3D = nodes.get(leg_name)
		var pts := _collect_points(piv)
		var hull := _convex_hull(pts)
		if hull.size() < 3:
			hull = _aabb_hull(piv)
		leg_hull[i] = hull
		var anchor := _sole_anchor(pts, hull)
		leg_anchor[i] = anchor
		leg_len[i] = maxf(0.2, anchor.length())
		# optional knee joint (two-bone IK path)
		var kn := piv.find_child("Knee" + ("L" if i == 0 else "R"), true, false) as Node3D
		if kn == null:
			kn = piv.find_child("Knee", true, false) as Node3D
		knee_nodes[i] = kn
		if kn:
			knee_rest[i] = kn.position
			knee_len[i] = kn.position.length()
			# measure the shin from its own geometry (the sole below the knee)
			var kpts := _collect_points(kn)
			var klow := 0.0
			for q in kpts:
				klow = minf(klow, q.x)
			shin_len[i] = maxf(0.15, -klow if klow < -0.05 else leg_len[i] - knee_len[i])
			# a jointed leg can reach further than the rigid hull suggests
			leg_len[i] = maxf(leg_len[i], knee_len[i] + shin_len[i])
		else:
			knee_len[i] = 0.0
			shin_len[i] = 0.0
	for i in 2:
		var arm_name: String = ARM_NAMES[i]
		var apiv: Node3D = nodes.get(arm_name)
		if apiv == null:
			continue
		var apts := _collect_points3(apiv)
		var far := Vector3.ZERO
		var fd := 0.0
		for p in apts:
			var d := p.length()
			if d > fd:
				fd = d
				far = p
		arm_tip[i] = far if fd > 0.05 else Vector3(0, -0.6, 0)
		arm_len[i] = maxf(0.2, fd)
		elbow_nodes[i] = apiv.find_child("Elbow" + ("L" if i == 0 else "R"), true, false) as Node3D
	if nodes.has("ArmR"):
		gun_dir = arm_tip[1].normalized() if arm_tip[1].length() > 0.05 else Vector3(0, 0, -1)

	_legs.clear()
	for i in 2:
		var st := LegState.new()
		st.u = 0.0 if i == 0 else 0.5
		st.contact = leg_anchor[i]
		_legs.append(st)
	phase = 0.0
	_bound = true
	_has_prev = false
	reset()
	return true


## Re-plant both feet under the hips (call after a teleport or a spawn).
func reset() -> void:
	if not _bound:
		return
	_has_prev = false
	var bt := body.global_transform
	for i in 2:
		var st: LegState = _legs[i]
		var hip: Vector3 = rest_pos[LEG_NAMES[i]]
		st.plant_w = bt * Vector3(hip.x, 0.0, hip.z)
		st.from_w = st.plant_w
		st.tgt_w = st.plant_w
		st.stance = true
		st.u = 0.0 if i == 0 else 0.5
		st.contact = leg_anchor[i]
		st.scale_k = 1.0
		st.pitch = 0.0
		st.roll = 0.0
	_pelvis_drop = 0.0
	_pelvis_drop_v = 0.0
	_dip = Vector2.ZERO
	_sway = Vector2.ZERO
	_lean = Vector2.ZERO
	_chest_yaw = Vector2.ZERO
	_arm_spring = [Vector2.ZERO, Vector2.ZERO]
	_arm_side = [Vector2.ZERO, Vector2.ZERO]
	_head_look = Vector2.ZERO
	_flinch = Vector3.ZERO
	_flinch_v = Vector3.ZERO
	_recoil = Vector2.ZERO
	_attack_t = -1.0
	_stagger_t = -1.0
	_dead = false
	_death_t = 0.0
	_stun_w = 0.0
	_idle_w = 1.0
	_move_w = 0.0
	if root:
		root.transform = Transform3D.IDENTITY
	for n in nodes:
		var piv: Node3D = nodes[n]
		piv.transform = Transform3D(rest_basis[n], rest_pos[n])


# --- public API ------------------------------------------------------------

func is_attacking() -> bool:
	return _attack_t >= 0.0


func is_dead() -> bool:
	return _dead


func get_state() -> Dictionary:
	return {
		"profile": profile_name, "phase": phase, "speed": _speed, "move_w": _move_w,
		"pelvis_drop": _pelvis_drop, "attack_t": _attack_t, "stagger_t": _stagger_t,
		"dead": _dead, "death_t": _death_t, "steps": step_count,
		"leg_pitch": [_legs[0].pitch, _legs[1].pitch],
		"leg_k": [_legs[0].scale_k, _legs[1].scale_k],
		"knee": [knee_nodes[0] != null, knee_nodes[1] != null],
	}


func start_attack(kind: int = -1, length: float = -1.0) -> void:
	if _dead:
		return
	var def: Array = profile.get("attack", [ATTACK_SLAM, 1.1])
	_attack_kind = kind if kind >= 0 else int(def[0])
	_attack_len = length if length > 0.0 else float(def[1]) * lerpf(1.0, 1.15, clampf(size - 1.0, 0.0, 1.0))
	_attack_t = 0.0
	_attack_impact_sent = false
	_attack_windup_sent = false


func start_stagger(strength: float = 1.0, from_local: Vector3 = Vector3.ZERO) -> void:
	if _dead:
		return
	_stagger_str = clampf(strength, 0.1, 2.0)
	_stagger_dir = from_local if from_local.length() > 0.01 else Vector3(0, 0, 1)
	_stagger_dir = _stagger_dir.normalized()
	_stagger_t = 0.0
	_stagger_len = lerpf(0.55, 1.1, clampf(_stagger_str * 0.5, 0.0, 1.0)) * lerpf(1.0, 1.25, clampf(size - 1.0, 0.0, 1.0))
	_stagger_stepped = false
	stagger_started.emit(_stagger_str)


func start_death(kind: int = DEATH_FORWARD) -> void:
	if _dead:
		return
	_capture_pose()
	_dead = true
	_death_kind = kind
	_death_t = 0.0
	_death_len = 1.7 * lerpf(1.0, 1.2, clampf(size - 1.0, 0.0, 1.0)) * lerpf(1.0, float(profile.get("mass", 1.5)) / 1.8, 0.5)
	_death_impact_sent = false
	_death_done_sent = false
	_attack_t = -1.0
	_stagger_t = -1.0


## Additive flinch, cheap enough to call for every bullet.
func hit(strength: float, from_local: Vector3, region: String = "torso") -> void:
	if _dead or not _bound:
		return
	var s := clampf(strength, 0.0, 2.5) / maxf(0.6, float(profile.get("mass", 1.5)) * 0.6)
	var dir := from_local.normalized() if from_local.length() > 0.01 else Vector3(0, 0, 1)
	var side := -signf(dir.x) if absf(dir.x) > 0.05 else (1.0 if randf() > 0.5 else -1.0)
	match region:
		"head":
			_head_hit.y += 5.5 * s
			_flinch_v += Vector3(-2.2, 1.6 * side, 1.2 * side) * s
		"arm_l", "arm_r":
			_arm_spring[0 if region == "arm_l" else 1].y += 3.5 * s
			_flinch_v += Vector3(-0.8, 1.5 * side, 0.6 * side) * s
		"leg_l", "leg_r":
			_dip.y += 1.4 * s
			_flinch_v += Vector3(-1.0, 0.4 * side, 0.9 * side) * s
		_:
			_flinch_v += Vector3(-2.6, 1.0 * side, 1.4 * side) * s
			_dip.y += 0.9 * s


# --- main update -----------------------------------------------------------

func update(delta: float, mode: String = "walk", speed: float = 0.0,
		local_vel: Vector3 = Vector3.ZERO, yaw_rate: float = 0.0,
		look_local: Vector3 = Vector3.ZERO) -> bool:
	if not _bound:
		return false
	delta = clampf(delta, 0.0005, 0.1)
	_time += delta
	var stepped := false
	_yaw_rate = yaw_rate

	if _dead:
		_update_death(delta)
		return false

	# --- ground truth motion ------------------------------------------------
	var bt := body.global_transform
	var sc: float = maxf(0.05, bt.basis.get_scale().x)
	var v_world := Vector3.ZERO
	if _has_prev:
		v_world = (bt.origin - _body_prev.origin) / delta
		if v_world.length() > 25.0:
			v_world = Vector3.ZERO
			_replant(bt)
	_body_prev = bt
	_has_prev = true
	v_world.y = 0.0
	var v_model: Vector3 = (bt.basis.orthonormalized().inverse() * v_world) / sc
	if v_model.length() < 0.05:
		var hint := local_vel
		if hint.length() < 0.05 and speed > 0.05:
			hint = Vector3(0.0, 0.0, -speed / sc)
		if hint.length() >= 0.05:
			v_model = Vector3(hint.x, 0.0, hint.z)
	_vel_model = _vel_model.lerp(v_model, clampf(delta * 14.0, 0.0, 1.0))
	_speed = _vel_model.length()
	_accel = _accel.lerp((_vel_model - _prev_vel_model) / delta, clampf(delta * 8.0, 0.0, 1.0))
	_prev_vel_model = _vel_model

	# --- gait ---------------------------------------------------------------
	var stride_pair: Vector2 = profile["stride"]
	var ref_speed: float = float(profile["ref_speed"])
	var duty_pair: Vector2 = profile["duty"]
	var run_w := clampf((_speed - ref_speed * 0.55) / (ref_speed * 0.45), 0.0, 1.0)
	var stride := lerpf(stride_pair.x, stride_pair.y, clampf(_speed / ref_speed, 0.0, 1.0))
	stride *= lerpf(1.0, 1.15, clampf(size - 1.0, 0.0, 1.0))
	var duty := lerpf(duty_pair.x, duty_pair.y, run_w)
	# the rigid leg can only reach so far: never ask for a stance longer than it
	stride = minf(stride, 2.0 * leg_len[0] * 0.50 / maxf(0.3, duty))
	var turn_spd := absf(yaw_rate) * 0.32 * maxf(0.3, hip_height)
	var cad_spd := maxf(_speed, turn_spd)
	var attacking := _attack_t >= 0.0
	var staggering := _stagger_t >= 0.0
	if attacking or staggering:
		cad_spd *= 0.35
	_move_w = lerpf(_move_w, smoothstep(0.08, 0.9, cad_spd), clampf(delta * 8.0, 0.0, 1.0))
	_idle_w = lerpf(_idle_w, 1.0 - smoothstep(0.05, 0.45, cad_spd), clampf(delta * 6.0, 0.0, 1.0))
	var cadence := cad_spd / maxf(0.25, stride)
	phase = fposmod(phase + cadence * delta, 1.0)

	for i in 2:
		if _update_leg_target(i, delta, duty, stride, bt, v_world, sc):
			stepped = true

	# --- pelvis -------------------------------------------------------------
	var drop := _solve_pelvis(delta, bt, stride)
	var sway_amt: float = float(profile["sway"]) * lerpf(1.0, 1.2, clampf(size - 1.0, 0.0, 1.0))
	# the left foot is planted while phase is in [0, duty): shift the pelvis
	# over it in the middle of that stance
	var sway_target := -cos(TAU * (phase - duty * 0.5)) * sway_amt * _move_w
	_sway = _spring2(_sway, Vector2(sway_target, 0.0), 9.0, 0.75, delta)
	# pelvis twist: the left hip leads while the left foot is forward (phase 0)
	var hip_yaw := -cos(TAU * phase) * float(profile["hip_yaw"]) * _move_w
	var pelvis_roll := -cos(TAU * (phase - duty * 0.5)) * 0.035 * _move_w
	var pelvis_pitch := clampf(_speed * 0.012, 0.0, 0.08) * _move_w

	var root_basis := Basis.from_euler(Vector3(pelvis_pitch, hip_yaw, pelvis_roll))
	root.transform = Transform3D(root_basis, Vector3(_sway.x, -drop, 0.0))

	# --- legs ---------------------------------------------------------------
	var root_inv := root.global_transform.affine_inverse()
	for i in 2:
		_solve_leg(i, root_inv, bt)

	# --- upper body ---------------------------------------------------------
	_update_upper(delta, mode, sc, look_local, attacking, staggering)
	_update_overlays(delta)

	if _attack_t >= 0.0:
		_update_attack(delta)
	if _stagger_t >= 0.0:
		_update_stagger(delta)
	return stepped


# --- legs ------------------------------------------------------------------

func _update_leg_target(i: int, _delta: float, duty: float, stride: float,
		bt: Transform3D, v_world: Vector3, sc: float) -> bool:
	var st: LegState = _legs[i]
	var prev_u := st.u
	st.u = fposmod(phase + (0.0 if i == 0 else 0.5), 1.0)
	var landed := false
	var lift: float = float(profile["lift"]) * lerpf(0.55, 1.0, _move_w) * lerpf(1.0, 1.15, clampf(size - 1.0, 0.0, 1.0))
	var glide: float = float(profile.get("glide", 0.0))
	lift *= (1.0 - 0.6 * glide)
	var land := _landing_world(i, bt, v_world, stride, duty, sc)
	if st.u < duty:
		if not st.stance:
			st.stance = true
			st.plant_w = land
			landed = true
			step_count += 1
			var strength := clampf(_speed / float(profile["ref_speed"]), 0.25, 1.0)
			_dip.y += float(profile["dip"]) * 9.0 * strength
			footstep.emit(i, strength)
		st.tgt_w = st.plant_w
	else:
		if st.stance:
			st.stance = false
			st.from_w = st.plant_w
		var s := (st.u - duty) / maxf(0.05, 1.0 - duty)
		var e := s * s * (3.0 - 2.0 * s)
		st.tgt_w = st.from_w.lerp(land, e)
		st.tgt_w.y += lift * sin(PI * s) * (1.0 + 0.35 * (1.0 - s))
	# keep the plant from drifting too far from the hip (turning, shoves)
	var hip_w := bt * (rest_pos[LEG_NAMES[i]] as Vector3)
	var drift := Vector2(st.tgt_w.x - hip_w.x, st.tgt_w.z - hip_w.z).length()
	if drift > stride * 0.95 and st.stance:
		st.plant_w = land
		st.tgt_w = land
	if prev_u > st.u and st.stance and not landed:
		pass
	return landed


func _landing_world(i: int, bt: Transform3D, v_world: Vector3, stride: float,
		duty: float, sc: float) -> Vector3:
	var hip: Vector3 = rest_pos[LEG_NAMES[i]]
	var ahead := duty * stride * 0.5
	var dir := Vector3(0.0, 0.0, -1.0)
	var spd := _speed
	if spd > 0.15:
		dir = Vector3(_vel_model.x, 0.0, _vel_model.z).normalized()
	elif absf(_yaw_rate) > 0.05:
		# turning on the spot: the feet step around the body axis
		var side := 1.0 if i == 0 else -1.0
		dir = Vector3(side * signf(_yaw_rate), 0.0, 0.0)
		ahead = minf(ahead, 0.12)
	var local := Vector3(hip.x, 0.0, hip.z) + dir * ahead
	var w := bt * local
	if v_world.length() > 0.2:
		w += v_world * 0.06
	return w


func _solve_pelvis(delta: float, bt: Transform3D, _stride: float) -> float:
	var bt_inv := bt.affine_inverse()
	var h_nat := hip_height
	var any := false
	for i in 2:
		var st: LegState = _legs[i]
		if not st.stance:
			continue
		var hip: Vector3 = rest_pos[LEG_NAMES[i]]
		var foot_b: Vector3 = bt_inv * st.tgt_w
		var d := Vector2(foot_b.x - hip.x, foot_b.z - hip.z).length()
		var l := leg_len[i]
		var h := sqrt(maxf(l * l - d * d, 0.0)) + maxf(foot_b.y, 0.0)
		h_nat = maxf(h_nat, h) if not any else minf(h_nat, h)
		any = true
	if not any:
		h_nat = hip_height
	var drop := clampf(hip_height - h_nat, 0.0, hip_height * 0.35)
	# blend toward the rest height when standing still
	drop = lerpf(drop, 0.0, _idle_w * 0.85)
	var bob: float = float(profile["bob"]) * _move_w
	drop += bob * (0.5 - 0.5 * cos(TAU * 2.0 * phase))
	_dip = _spring2(_dip, Vector2.ZERO, 11.0, 0.55, delta)
	drop += maxf(0.0, _dip.x)
	_pelvis_drop = _spring1(_pelvis_drop, _pelvis_drop_v, drop, 16.0, 0.8, delta)
	return clampf(_pelvis_drop, -0.05, hip_height * 0.45)


func _solve_leg(i: int, root_inv: Transform3D, _bt: Transform3D) -> void:
	var st: LegState = _legs[i]
	var piv: Node3D = nodes.get(LEG_NAMES[i])
	if piv == null:
		return
	var hip: Vector3 = rest_pos[LEG_NAMES[i]]
	var tgt: Vector3 = root_inv * st.tgt_w
	var p := tgt - hip
	# keep the target inside the reachable shell so the solve never explodes
	var reach := leg_len[i] * 1.12
	if p.length() > reach:
		p = p * (reach / p.length())
	if p.length() < leg_len[i] * 0.45:
		p = p.normalized() * leg_len[i] * 0.45
	var contact := st.contact
	var theta := 0.0
	var phi := 0.0
	var k := 1.0
	for _it in 3:
		var cz := contact.y
		var cy := contact.x
		var y_plane := -sqrt(maxf(p.x * p.x + p.y * p.y, 0.0001))
		phi = atan2(p.x, -p.y)
		phi = clampf(phi, -0.45, 0.45)
		var z := p.z
		var a_sq := y_plane * y_plane + z * z - cz * cz
		var a := -sqrt(maxf(a_sq, 0.0004))
		theta = wrapf(atan2(z, y_plane) - atan2(cz, a), -PI, PI)
		k = a / minf(-0.05, cy)
		contact = _lowest_point(i, theta)
	st.contact = contact
	st.pitch = theta
	st.roll = phi
	st.scale_k = clampf(k, 0.86, 1.06)
	st.solved = true
	var kn: Node3D = knee_nodes[i]
	if kn:
		_apply_two_bone(i, piv, p, theta)
	else:
		var b := Basis(Vector3.BACK, phi) * Basis(Vector3.RIGHT, theta)
		b = b * Basis.from_scale(Vector3(1.0, st.scale_k, 1.0))
		piv.transform = Transform3D(b, hip)


## Two-bone IK used when the model has KneeL / KneeR nodes.
func _apply_two_bone(i: int, piv: Node3D, p: Vector3, _theta_hint: float) -> void:
	var kn: Node3D = knee_nodes[i]
	var l1 := knee_len[i]
	var l2 := shin_len[i]
	var dist := clampf(p.length(), absf(l1 - l2) + 0.02, l1 + l2 - 0.005)
	var dir := p.normalized()
	# knee bend from the law of cosines
	var cos_a := clampf((l1 * l1 + dist * dist - l2 * l2) / (2.0 * l1 * dist), -1.0, 1.0)
	var bend := acos(cos_a)
	var phi := clampf(atan2(dir.x, -dir.y), -0.45, 0.45)
	# pitch of the hip -> foot line measured from "straight down" (+ = forward)
	var theta_target := atan2(-dir.z, -dir.y)
	var thigh_pitch := theta_target + bend          # knees bend forward
	var knee_pitch := -(PI - acos(clampf((l1 * l1 + l2 * l2 - dist * dist) / (2.0 * l1 * l2), -1.0, 1.0)))
	var b := Basis(Vector3.BACK, phi) * Basis(Vector3.RIGHT, thigh_pitch)
	piv.transform = Transform3D(b, piv.position)
	kn.transform = Transform3D(Basis(Vector3.RIGHT, knee_pitch), knee_rest[i])


func _lowest_point(i: int, theta: float) -> Vector2:
	var hull: PackedVector2Array = leg_hull[i]
	if hull.is_empty():
		return leg_anchor[i]
	var c := cos(theta)
	var s := sin(theta)
	var best := Vector2.ZERO
	var best_h := 1e9
	for q in hull:
		var h := q.x * c - q.y * s
		if h < best_h:
			best_h = h
			best = q
	return best


# --- upper body ------------------------------------------------------------

func _update_upper(delta: float, mode: String, sc: float, look_local: Vector3,
		attacking: bool, staggering: bool) -> void:
	var prof := profile
	var mass: float = float(prof["mass"])
	var slow := 1.0 / maxf(0.8, mass * 0.75)
	var moving := _move_w

	# acceleration lean (spring so the chest overshoots and settles)
	var fwd_acc := -_accel.z
	var side_acc := _accel.x
	var lean_target := clampf(fwd_acc * float(prof["lean_acc"]), -0.30, 0.35)
	var roll_target := clampf(-side_acc * float(prof["lean_acc"]) * 0.8, -0.22, 0.22)
	lean_target += clampf(_speed * float(prof["lean"]), 0.0, 0.45)
	lean_target += -_yaw_rate * 0.05 * moving
	_lean = _spring2(_lean, Vector2(lean_target, roll_target), 7.0 * slow, 0.55, delta)

	# chest counter rotation against the pelvis twist
	var chest_target := cos(TAU * phase) * float(prof["chest_yaw"]) * moving
	_chest_yaw = _spring2(_chest_yaw, Vector2(chest_target, 0.0), 8.0 * slow, 0.6, delta)

	# flinch spring (hits)
	var f_acc := Vector3(-_flinch.x * 120.0 - _flinch_v.x * 14.0,
		-_flinch.y * 120.0 - _flinch_v.y * 14.0,
		-_flinch.z * 120.0 - _flinch_v.z * 14.0)
	_flinch_v += f_acc * delta
	_flinch += _flinch_v * delta
	_flinch = _flinch.limit_length(0.6)
	_head_hit = _spring2(_head_hit, Vector2.ZERO, 14.0, 0.45, delta)

	var stun := 1.0 if mode == "stunned" else 0.0
	_stun_w = lerpf(_stun_w, stun, clampf(delta * 6.0, 0.0, 1.0))

	var pitch := float(prof["hunch"]) + _lean.x + _flinch.x
	var yaw := _chest_yaw.x + _flinch.y
	var roll := _lean.y + _flinch.z - _sway.x * 1.4 * moving
	# idle breathing + weight shift so a standing boss is never frozen
	var breath := sin(_time * 1.7 / maxf(1.0, mass * 0.7))
	pitch += breath * 0.012 * (1.0 - moving)
	yaw += sin(_time * 0.53) * 0.05 * (1.0 - moving)
	roll += sin(_time * 0.61 + 1.3) * 0.018 * (1.0 - moving)
	pitch += _stun_w * 0.42
	roll += _stun_w * sin(_time * 3.1) * 0.10
	yaw += _stun_w * sin(_time * 2.3) * 0.12

	var torso: Node3D = nodes.get("Torso")
	if torso:
		var tb := Basis.from_euler(Vector3(pitch, yaw, roll)) * (rest_basis["Torso"] as Basis)
		torso.transform = Transform3D(tb, rest_pos["Torso"])

	# --- head ---------------------------------------------------------------
	var head: Node3D = nodes.get("Head")
	if head:
		var stab: float = float(prof["head_stab"])
		var look_w: float = float(prof["look"])
		var yaw_t := 0.0
		var pitch_t := 0.0
		if look_local.length() > 0.05:
			var lm := look_local / sc
			var hp: Vector3 = (rest_pos["Torso"] as Vector3) + (rest_pos["Head"] as Vector3)
			var to := lm - hp
			var flat := Vector2(to.x, to.z).length()
			if flat > 0.05:
				yaw_t = clampf(atan2(-to.x, -to.z), -1.05, 1.05) * look_w
				pitch_t = clampf(atan2(to.y, flat), -0.55, 0.55) * look_w
		if attacking or staggering:
			yaw_t *= 0.35
			pitch_t *= 0.35
		_head_look = _spring2(_head_look, Vector2(yaw_t, pitch_t), 9.0 * slow, 0.7, delta)
		var hpitch := -pitch * stab + _head_look.y + _head_hit.x * 0.2
		var hyaw := -yaw * stab + _head_look.x
		var hroll := -roll * stab + _stun_w * cos(_time * 2.7) * 0.25 + _head_hit.x * 0.12
		var hb := Basis.from_euler(Vector3(hpitch, hyaw, hroll)) * (rest_basis["Head"] as Basis)
		head.transform = Transform3D(hb, rest_pos["Head"])

	# --- arms ---------------------------------------------------------------
	var swing: float = float(prof["arm_swing"])
	var lag: float = float(prof["arm_lag"])
	var pose: Vector3 = prof["arm_pose"]
	var weapon: bool = bool(prof.get("weapon", false))
	var knuckle: bool = bool(prof.get("knuckle", false))
	_aim_w = lerpf(_aim_w, 1.0 if (weapon and not attacking and not staggering) else 0.0, clampf(delta * 5.0, 0.0, 1.0))
	_recoil = _spring2(_recoil, Vector2.ZERO, 22.0, 0.5, delta)
	for i in 2:
		var apiv: Node3D = nodes.get(ARM_NAMES[i])
		if apiv == null:
			continue
		var side := 1.0 if i == 0 else -1.0
		# contralateral swing: the arm leads forward when the opposite foot lands
		var arm_phase := phase - (0.5 if i == 0 else 0.0) - lag
		var tgt := pose.x + cos(TAU * arm_phase) * swing * moving
		var out_t := pose.z * side
		if knuckle:
			# knuckle-walker: the arms reach a little forward on every step
			tgt += 0.12 * moving
			out_t += -0.06 * side * moving
		if weapon and i == 1:
			tgt = lerpf(tgt, 0.0, _aim_w)
		_arm_spring[i] = _spring2(_arm_spring[i], Vector2(tgt, 0.0), 8.5 * slow, 0.42, delta)
		_arm_side[i] = _spring2(_arm_side[i], Vector2(out_t, 0.0), 7.0 * slow, 0.6, delta)
		var ax := _arm_spring[i].x + _flinch.x * 0.4 + _stun_w * 0.35
		var az := _arm_side[i].x + _flinch.z * 0.5 * side
		var ay := 0.0
		if weapon and i == 1:
			# aim the weapon arm at the look target
			var aim := _aim_angles(look_local, sc)
			ax = lerpf(ax, aim.x, _aim_w) + _recoil.x
			ay = lerpf(ay, aim.y, _aim_w)
		var ab := Basis.from_euler(Vector3(ax, ay, az)) * (rest_basis[ARM_NAMES[i]] as Basis)
		apiv.transform = Transform3D(ab, rest_pos[ARM_NAMES[i]])
		var el: Node3D = elbow_nodes[i]
		if el:
			var bend := clampf(0.25 + 0.35 * sin(TAU * arm_phase) * moving, -0.2, 0.9)
			el.transform = Transform3D(Basis(Vector3.RIGHT, bend), el.position)


func _aim_angles(look_local: Vector3, sc: float) -> Vector2:
	if look_local.length() < 0.05:
		return Vector2.ZERO
	var lm := look_local / sc
	var shoulder: Vector3 = (rest_pos["Torso"] as Vector3) + (rest_pos["ArmR"] as Vector3)
	var to := lm - shoulder
	if to.length() < 0.3:
		return Vector2.ZERO
	var flat := Vector2(to.x, to.z).length()
	var yaw := clampf(atan2(-to.x, -to.z), -0.75, 0.75)
	var pitch := clampf(atan2(to.y, flat), -0.5, 0.5)
	# the rest pose already points the weapon forward and slightly down
	return Vector2(pitch - 0.05, yaw)


# --- attack / stagger / death overlays -------------------------------------

func _capture_pose() -> void:
	_pose_from.clear()
	for n in nodes:
		_pose_from[n] = (nodes[n] as Node3D).transform
	if root:
		_root_from = root.transform


func _blend_pose(w: float) -> void:
	if _pose_from.is_empty():
		return
	for n in nodes:
		var piv: Node3D = nodes[n]
		var from: Transform3D = _pose_from[n]
		piv.transform = from.interpolate_with(piv.transform, w)


func _update_attack(delta: float) -> void:
	_attack_t += delta / maxf(0.2, _attack_len)
	var t := clampf(_attack_t, 0.0, 1.0)
	var wind := _seg(t, 0.0, 0.42)
	var strike := _seg(t, 0.42, 0.58)
	var rec := _seg(t, 0.58, 1.0)
	if not _attack_windup_sent and t >= 0.02:
		_attack_windup_sent = true
		attack_windup.emit(_attack_kind)
	if not _attack_impact_sent and t >= 0.54:
		_attack_impact_sent = true
		attack_impact.emit(_attack_kind)
	var w := wind * (1.0 - strike) * (1.0 - rec)
	var s := strike * (1.0 - rec)
	var torso: Node3D = nodes.get("Torso")
	var arm_l: Node3D = nodes.get("ArmL")
	var arm_r: Node3D = nodes.get("ArmR")
	var head: Node3D = nodes.get("Head")
	var root_b := Basis.from_euler(Vector3(-0.16 * w + 0.30 * s, 0.0, 0.0))
	var root_off := Vector3(0.0, 0.05 * w - 0.10 * s, -0.10 * s)
	var tl := Basis.IDENTITY
	var al := Basis.IDENTITY
	var ar := Basis.IDENTITY
	var hd := Basis.IDENTITY
	match _attack_kind:
		ATTACK_SLAM:
			tl = Basis.from_euler(Vector3(-0.42 * w + 0.62 * s, 0.0, 0.0))
			# arm pitch is relative to the chest, so the chest pitch is added on
			# top: wind-up = arms overhead, strike = hands smashed into the ground
			al = Basis.from_euler(Vector3(3.20 * w + 0.25 * s, 0.0, 0.25 * w))
			ar = Basis.from_euler(Vector3(3.20 * w + 0.25 * s, 0.0, -0.25 * w))
			hd = Basis.from_euler(Vector3(-0.25 * w + 0.35 * s, 0.0, 0.0))
			root_off = Vector3(0.0, 0.06 * w - 0.16 * s, -0.14 * s)
			root_b = Basis.from_euler(Vector3(-0.12 * w + 0.22 * s, 0.0, 0.0))
		ATTACK_SWIPE_R, ATTACK_SWIPE_L:
			var sd := -1.0 if _attack_kind == ATTACK_SWIPE_R else 1.0
			tl = Basis.from_euler(Vector3(-0.10 * w + 0.20 * s, -0.55 * sd * w + 0.75 * sd * s, 0.0))
			var sw := Basis.from_euler(Vector3(0.55 * w - 0.35 * s, 0.0, 0.0))
			# raise the arm out to the side and back, then sweep it forward/across
			var arm := Basis.from_euler(Vector3(-0.25 * w + 0.35 * s, 0.9 * sd * w - 1.3 * sd * s,
				-1.1 * sd * w + 0.2 * sd * s))
			if _attack_kind == ATTACK_SWIPE_R:
				ar = arm
				al = Basis.from_euler(Vector3(-0.3 * w, 0.0, 0.0))
			else:
				al = arm
				ar = Basis.from_euler(Vector3(-0.3 * w, 0.0, 0.0))
			var _unused := sw
			hd = Basis.from_euler(Vector3(0.0, -0.3 * sd * w + 0.35 * sd * s, 0.0))
		ATTACK_LUNGE:
			tl = Basis.from_euler(Vector3(-0.25 * w + 0.50 * s, 0.0, 0.0))
			al = Basis.from_euler(Vector3(1.95 * w + 0.55 * s, 0.0, 0.20 * w))
			ar = Basis.from_euler(Vector3(1.95 * w + 0.55 * s, 0.0, -0.20 * w))
			hd = Basis.from_euler(Vector3(-0.20 * w + 0.10 * s, 0.0, 0.0))
			root_off = Vector3(0.0, 0.02 * w - 0.10 * s, -0.22 * s)
			root_b = Basis.from_euler(Vector3(-0.08 * w + 0.18 * s, 0.0, 0.0))
		ATTACK_AIM:
			tl = Basis.from_euler(Vector3(-0.14 * w - 0.16 * s, 0.0, 0.0))
			ar = Basis.from_euler(Vector3(0.55 * w + 0.40 * s, 0.0, 0.0))
			al = Basis.from_euler(Vector3(0.25 * w + 0.15 * s, 0.0, 0.0))
			hd = Basis.from_euler(Vector3(0.10 * w, 0.0, 0.0))
			root_off = Vector3(0.0, 0.0, 0.10 * s)
			root_b = Basis.from_euler(Vector3(-0.06 * w - 0.10 * s, 0.0, 0.0))
	if torso:
		torso.transform = Transform3D(tl * torso.transform.basis, torso.transform.origin)
	if arm_l:
		arm_l.transform = Transform3D(al * arm_l.transform.basis, arm_l.transform.origin)
	if arm_r:
		arm_r.transform = Transform3D(ar * arm_r.transform.basis, arm_r.transform.origin)
	if head:
		head.transform = Transform3D(hd * head.transform.basis, head.transform.origin)
	if root:
		var rb := root_b * root.transform.basis
		root.transform = Transform3D(rb, root.transform.origin + root_off)
	if _attack_t >= 1.0:
		_attack_t = -1.0
		attack_finished.emit(_attack_kind)


func _update_stagger(delta: float) -> void:
	_stagger_t += delta / maxf(0.25, _stagger_len)
	var t := clampf(_stagger_t, 0.0, 1.0)
	var env := sin(PI * clampf(t, 0.0, 1.0))
	var kick := _seg(t, 0.0, 0.16) * (1.0 - _seg(t, 0.16, 0.55))
	var str := _stagger_str
	var dir := _stagger_dir
	var side := -signf(dir.x) if absf(dir.x) > 0.05 else 1.0
	var back := clampf(-dir.z, -1.0, 1.0)  # > 0 when hit from the front
	var torso: Node3D = nodes.get("Torso")
	var head: Node3D = nodes.get("Head")
	var arm_l: Node3D = nodes.get("ArmL")
	var arm_r: Node3D = nodes.get("ArmR")
	if torso:
		var b := Basis.from_euler(Vector3(-0.42 * kick * back * str + 0.10 * env * str,
			0.30 * side * kick * str, 0.22 * side * env * str))
		torso.transform = Transform3D(b * torso.transform.basis, torso.transform.origin)
	if head:
		head.transform = Transform3D(
			Basis.from_euler(Vector3(-0.35 * kick * back * str, 0.25 * side * kick * str, 0.0)) * head.transform.basis,
			head.transform.origin)
	for i in 2:
		var apiv: Node3D = nodes.get(ARM_NAMES[i])
		if apiv == null:
			continue
		var s := 1.0 if i == 0 else -1.0
		apiv.transform = Transform3D(
			Basis.from_euler(Vector3(0.55 * kick * str, 0.0, -0.45 * s * kick * str)) * apiv.transform.basis,
			apiv.transform.origin)
	if root:
		var off := Vector3(side * 0.05 * env * str, -0.06 * kick * str, 0.14 * back * env * str)
		var rb := Basis.from_euler(Vector3(-0.10 * kick * back * str, 0.0, 0.06 * side * env * str)) * root.transform.basis
		root.transform = Transform3D(rb, root.transform.origin + off)
	# one corrective step back on the hit side
	if not _stagger_stepped and t > 0.12:
		_stagger_stepped = true
		var idx := 1 if side > 0.0 else 0
		var st: LegState = _legs[idx]
		var bt := body.global_transform
		var hip: Vector3 = rest_pos[LEG_NAMES[idx]]
		st.plant_w = bt * (Vector3(hip.x, 0.0, hip.z) + Vector3(-dir.x, 0.0, -dir.z) * 0.22)
		st.stance = true
		st.tgt_w = st.plant_w
	if _stagger_t >= 1.0:
		_stagger_t = -1.0


func _update_overlays(delta: float) -> void:
	var _unused := delta


func _update_death(delta: float) -> void:
	_death_t += delta / maxf(0.4, _death_len)
	var t := clampf(_death_t, 0.0, 1.0)
	var recoil := _seg(t, 0.0, 0.14) * (1.0 - _seg(t, 0.14, 0.42))
	var buckle := _smooth(_seg(t, 0.10, 0.52))
	var fall_raw := _seg(t, 0.40, 0.86)
	var fall := pow(fall_raw, 2.1)
	var settle := _seg(t, 0.84, 1.0)
	var bounce := 0.0
	if t > 0.84:
		var tau := (t - 0.84) / 0.16
		bounce = exp(-4.0 * tau) * sin(tau * 9.0) * 0.06
	var pitch_fall := -1.42
	var zbias := -0.28
	match _death_kind:
		DEATH_BACKWARD:
			pitch_fall = 1.32
			zbias = 0.30
		DEATH_SIDEWAYS:
			pitch_fall = -0.35
			zbias = -0.20
	var side_fall := 0.0
	if _death_kind == DEATH_SIDEWAYS:
		side_fall = 1.25
	var hip := hip_height
	# the buckle drop is paid for by shortening the legs (the feet stay planted),
	# and the final lie-down lifts the root so the chest rests on the ground
	var root_drop := buckle * hip * 0.28 * (1.0 - fall) - 0.20 * fall - bounce * 0.4
	var root_basis := Basis.from_euler(Vector3(pitch_fall * fall - 0.10 * recoil, 0.35 * fall, side_fall * fall))
	var root_pos := Vector3(0.25 * fall * (1.0 if _death_kind == DEATH_SIDEWAYS else 0.0),
		-root_drop, 0.0)
	if root:
		root.transform = Transform3D(root_basis, root_pos)
	var leg_pitch := -0.18 * buckle * (1.0 - fall) - 0.08 * fall
	var leg_roll := 0.16 * buckle
	var leg_k := 1.0 - 0.28 * buckle * (1.0 - fall) - 0.06 * fall
	for i in 2:
		var piv: Node3D = nodes.get(LEG_NAMES[i])
		if piv == null:
			continue
		var s := 1.0 if i == 0 else -1.0
		var b := Basis.from_euler(Vector3(leg_pitch + 0.10 * recoil * s, 0.0, leg_roll * s))
		var from: Transform3D = _pose_from.get(LEG_NAMES[i], Transform3D(Basis.IDENTITY, rest_pos[LEG_NAMES[i]]))
		var tgt := Transform3D(b * Basis.from_scale(Vector3(1.0, leg_k, 1.0)), rest_pos[LEG_NAMES[i]])
		piv.transform = from.interpolate_with(tgt, clampf(_seg(t, 0.0, 0.22), 0.0, 1.0))
	var torso: Node3D = nodes.get("Torso")
	var torso_end := Basis.from_euler(Vector3(0.0, 0.30, 0.0))
	if torso:
		var tb := Basis.from_euler(Vector3(-0.38 * recoil + 0.55 * buckle * (1.0 - fall),
			0.30 * fall, 0.16 * buckle * (1.0 - fall)))
		var from: Transform3D = _pose_from.get("Torso", Transform3D(Basis.IDENTITY, rest_pos["Torso"]))
		var tgt := Transform3D(tb, rest_pos["Torso"])
		torso.transform = from.interpolate_with(tgt, clampf(_seg(t, 0.0, 0.25), 0.0, 1.0))
		torso_end = tb
	var head: Node3D = nodes.get("Head")
	if head:
		var hb := Basis.from_euler(Vector3(-0.45 * recoil + 0.30 * buckle - 0.20 * fall,
			0.45 * settle, 0.30 * settle))
		var from: Transform3D = _pose_from.get("Head", Transform3D(Basis.IDENTITY, rest_pos["Head"]))
		var tgt := Transform3D(hb, rest_pos["Head"])
		head.transform = from.interpolate_with(tgt, clampf(_seg(t, 0.0, 0.25), 0.0, 1.0))
	# arms: aim the resting arm at a point on the ground beside the body so the
	# hands land flat whatever the model's rest pose is
	var chest := root_basis * torso_end
	var chest_inv := chest.inverse()
	for i in 2:
		var apiv: Node3D = nodes.get(ARM_NAMES[i])
		if apiv == null:
			continue
		var s := 1.0 if i == 0 else -1.0
		var shoulder: Vector3 = root_basis * (rest_pos["Torso"] + torso_end * rest_pos[ARM_NAMES[i]]) + root_pos
		var alen := maxf(0.2, arm_len[i])
		var slope := clampf(shoulder.y / alen * 0.92, 0.15, 0.85)
		# ArmL sits at -X, so the outward direction is -s on X
		var want := Vector3(-s * 0.85, -slope, zbias).normalized()
		var d_rest: Vector3 = arm_tip[i].normalized() if arm_tip[i].length() > 0.05 else Vector3(0, -1, 0)
		var d_torso := (chest_inv * want).normalized()
		var arc := Basis.IDENTITY
		if d_rest.dot(d_torso) > -0.995:
			arc = Basis(Quaternion(d_rest, d_torso))
		var flail := Basis.from_euler(Vector3(0.80 * recoil + 0.35 * buckle * (1.0 - fall), 0.0,
			-0.50 * s * recoil))
		var from: Transform3D = _pose_from.get(ARM_NAMES[i], Transform3D(Basis.IDENTITY, rest_pos[ARM_NAMES[i]]))
		var tgt := Transform3D(flail * arc * (rest_basis[ARM_NAMES[i]] as Basis), rest_pos[ARM_NAMES[i]])
		apiv.transform = from.interpolate_with(tgt, clampf(_seg(t, 0.08, 0.80), 0.0, 1.0))
	if not _death_impact_sent and t >= 0.84:
		_death_impact_sent = true
		death_impact.emit(clampf(float(profile.get("mass", 1.5)) * 0.5, 0.4, 1.5))
	if _death_t >= 1.0 and not _death_done_sent:
		_death_done_sent = true
		death_finished.emit()


# --- helpers ---------------------------------------------------------------

static func _seg(t: float, a: float, b: float) -> float:
	return clampf((t - a) / maxf(0.0001, b - a), 0.0, 1.0)


static func _smooth(x: float) -> float:
	return x * x * (3.0 - 2.0 * x)


static func _spring2(state: Vector2, target: Vector2, freq: float, damp: float, delta: float) -> Vector2:
	# implicit Euler spring (stable for any dt); state = (value, velocity)
	var out := Vector2.ZERO
	var f := 1.0 + 2.0 * delta * damp * freq
	var oo := freq * freq
	var hoo := delta * oo
	var hhoo := delta * hoo
	var det := 1.0 / (f + hhoo)
	out.x = (f * state.x + delta * state.y + hhoo * target.x) * det
	out.y = (state.y + hoo * (target.x - state.x)) * det
	return out


func _spring1(x: float, v: float, target: float, freq: float, damp: float, delta: float) -> float:
	var f := 1.0 + 2.0 * delta * damp * freq
	var oo := freq * freq
	var hoo := delta * oo
	var hhoo := delta * hoo
	var det := 1.0 / (f + hhoo)
	var nx := (f * x + delta * v + hhoo * target) * det
	_pelvis_drop_v = (v + hoo * (target - x)) * det
	return nx


func _replant(bt: Transform3D) -> void:
	for i in 2:
		var st: LegState = _legs[i]
		var hip: Vector3 = rest_pos[LEG_NAMES[i]]
		st.plant_w = bt * Vector3(hip.x, 0.0, hip.z)
		st.from_w = st.plant_w
		st.tgt_w = st.plant_w
		st.stance = true


static func _collect_points(piv: Node3D) -> PackedVector2Array:
	var out := PackedVector2Array()
	if piv == null:
		return out
	var stack: Array[Node] = [piv]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var xf := mi.transform
		for s in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(s)
			if arr.is_empty():
				continue
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			for v in verts:
				var q := xf * v
				out.append(Vector2(q.y, q.z))
	return out


static func _collect_points3(piv: Node3D) -> PackedVector3Array:
	var out := PackedVector3Array()
	if piv == null:
		return out
	var stack: Array[Node] = [piv]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var xf := mi.transform
		for s in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(s)
			if arr.is_empty():
				continue
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			for v in verts:
				out.append(xf * v)
	return out


static func _aabb_hull(piv: Node3D) -> PackedVector2Array:
	var out := PackedVector2Array()
	if piv == null:
		return out
	for ch in piv.find_children("*", "MeshInstance3D", true, false):
		var mi := ch as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var a := mi.mesh.get_aabb()
		var y0 := a.position.y
		var y1 := a.position.y + a.size.y
		var z0 := a.position.z
		var z1 := a.position.z + a.size.z
		out.append(Vector2(y0, z0))
		out.append(Vector2(y0, z1))
		out.append(Vector2(y1, z0))
		out.append(Vector2(y1, z1))
	return out


static func _convex_hull(p: PackedVector2Array) -> PackedVector2Array:
	if p.size() < 3:
		return p
	var pts := p.duplicate()
	pts.sort()
	var lower := PackedVector2Array()
	for q in pts:
		while lower.size() >= 2 and _cross(lower[lower.size() - 2], lower[lower.size() - 1], q) <= 0.0:
			lower.remove_at(lower.size() - 1)
		lower.append(q)
	var upper := PackedVector2Array()
	for i in range(pts.size() - 1, -1, -1):
		var q := pts[i]
		while upper.size() >= 2 and _cross(upper[upper.size() - 2], upper[upper.size() - 1], q) <= 0.0:
			upper.remove_at(upper.size() - 1)
		upper.append(q)
	lower.remove_at(lower.size() - 1)
	upper.remove_at(upper.size() - 1)
	var hull := PackedVector2Array()
	hull.append_array(lower)
	hull.append_array(upper)
	return hull


static func _cross(a: Vector2, b: Vector2, c: Vector2) -> float:
	return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)


static func _sole_anchor(pts: PackedVector2Array, hull: PackedVector2Array) -> Vector2:
	# lowest point of the limb, biased toward the middle of the sole so the
	# first solve iteration starts from a stable contact
	var ymin := 1e9
	for q in hull:
		ymin = minf(ymin, q.x)
	var zsum := 0.0
	var n := 0
	for q in pts:
		if q.x <= ymin + 0.06:
			zsum += q.y
			n += 1
	if n == 0:
		return Vector2(ymin, 0.0)
	return Vector2(ymin, zsum / float(n))

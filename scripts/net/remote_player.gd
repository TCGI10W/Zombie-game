class_name RemotePlayer
extends CharacterBody3D
# A teammate as seen on this machine: survivor body animated by the zombie
# rig (neutral personality, rifle-ready arms), a gun, a name plate, muzzle
# flashes and shot sounds. It is also what zombies on the host chase and hit
# (damage is forwarded to the teammate's own machine), and while the
# teammate is down it is the "station" you hold [E] on to revive them.

const MODEL := "res://godot_characters/tactical_operator.glb"
const FALLBACK_MODEL := "res://assets/models/player_survivor.glb"
const REVIVE_TIME := 3.0
const GUN_LENGTH := {"pistol": 0.24, "revolver": 0.3, "smg": 0.5, "rifle": 0.86, "shotgun": 0.9, "lmg": 1.0, "sniper": 1.1, "volt": 0.62, "knife": 0.16}
## Where the third-person hands hold a weapon, as fractions of the built gun's
## own bounding box (z runs muzzle -> butt, y runs bottom -> top).  Index 0 is
## the butt that goes in the shoulder pocket, 1 the pistol grip for the right
## hand, 2 the handguard the left hand cups.  Per weapon class, because a
## pistol has no handguard and no stock.
const GUN_HOLD := {
	"pistol": [0.60, 0.90, 0.30, 0.55, 0.24, 0.42],
	"smg": [0.55, 0.90, 0.26, 0.72, 0.72, 0.36],
	"shotgun": [0.55, 0.92, 0.30, 0.70, 0.66, 0.36],
	"lmg": [0.55, 0.95, 0.30, 0.72, 0.72, 0.36],
	"sniper": [0.55, 0.95, 0.30, 0.70, 0.72, 0.36],
	"br": [0.55, 0.95, 0.30, 0.70, 0.72, 0.36],
	"launcher": [0.60, 0.95, 0.30, 0.70, 0.72, 0.36],
	"special": [0.55, 0.92, 0.30, 0.72, 0.72, 0.36],
	"wonder": [0.55, 0.92, 0.30, 0.72, 0.72, 0.36],
	"knife": [0.50, 0.60, 0.50, 0.45, 0.50, 0.45],
}
const GUN_HOLD_DEFAULT := [0.55, 1.0, 0.30, 0.72, 0.72, 0.36]

var peer_id: int = 0
var display_name: String = ""
var color: Color = Color.WHITE
var team_id: int = 0
var gg_tier: int = 0
var buffer := NetBuffer.new()

# Mirrored state (from the teammate's own machine)
var is_downed: bool = false
var is_dead: bool = false
var spectated: bool = false # this machine is watching through their eyes
var extracted: bool = false
var self_reviving: bool = false
var crouching: bool = false
var prone: bool = false
var field_perk: String = "fast_hands"
var hp_ratio: float = 1.0
var points: int = 0
var kills: int = 0
var downs: int = 0
var weapon_id: String = "pistol"
var pitch: float = 0.0
var bleed_left: float = 0.0

var interact_radius: float = 2.3
var revive_progress: float = 0.0
var _revive_hold_t: float = 0.0
var gift_progress: float = 0.0
var _gift_hold_t: float = 0.0
var _last_gift_tap: float = -10.0

var body_anim: FullBodyProceduralAnim = null
var _skeleton: Skeleton3D = null
var _hurtboxes: Array[Area3D] = []
var _hb_enabled: bool = true
var model: Node3D
var gun: Node3D
var _gun_vis: Node3D
var muzzle: Node3D
var flash_light: OmniLight3D
var nameplate: Label3D
var fire_audio: AudioStreamPlayer3D
var _yaw_rate: float = 0.0
var _prev_yaw: float = 0.0
## Smoothed 0..1 blend that drops the shouldered weapon to a low ready while
## sprinting, so the gun does not snap when the speed crosses the threshold.
var _low_ready: float = 0.0
var _flash_t: float = 0.0
var _last_sfx_t: float = 0.0
var _team_badge: MeshInstance3D


func setup(p_id: int, p_name: String, p_color: Color, p_team: int = 0) -> void:
	peer_id = p_id
	display_name = p_name
	color = p_color
	team_id = p_team
	name = "Remote%d" % p_id


func set_team_id(tid: int) -> void:
	team_id = tid
	color = GameState.pvp_team_color(tid)
	if nameplate:
		nameplate.modulate = color
	if _team_badge:
		_team_badge.material_override = MaterialLib.get_emissive(color, 1.8)
	if model:
		SkinRigAdapter.tint_operator_holo(model, color)


func head_y() -> float:
	if prone or is_downed:
		return 0.48
	return 1.38 if crouching else 1.62


const GIFT_POINTS := 500
const GIFT_TAP_WINDOW := 0.4
const GIFT_ALL_TIME := 3.0


func _ready() -> void:
	add_to_group("net_players")
	if GameState.is_pvp():
		add_to_group("pvp_combatants")
	else:
		add_to_group("wall_stations") # revive when down, give points when standing
	collision_layer = 2
	collision_mask = 0
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.35
	cap.height = 1.75
	cs.shape = cap
	cs.position.y = 0.88
	add_child(cs)

	model = Node3D.new()
	add_child(model)
	var pinfo: Dictionary = Net.players.get(peer_id, {})
	var app: Dictionary = pinfo.get("app", GameState.get_operator_appearance())
	var mpath := GameState.resolve_skin_model_path(String(app.get("skin", "ghost_assault")))
	if not ResourceLoader.exists(mpath):
		mpath = MODEL if ResourceLoader.exists(MODEL) else FALLBACK_MODEL
	if ResourceLoader.exists(mpath):
		var inst: Node3D = (load(mpath) as PackedScene).instantiate() as Node3D
		inst.rotation.y = PI
		model.add_child(inst)
		_skeleton = inst.find_child("Skeleton3D", true, false) as Skeleton3D
		if _skeleton == null:
			# Old rigid model: nothing to animate, and no bones to hang hurtboxes on.
			TacticalSkin.apply(inst)
			TacticalSkin.add_face_gear(inst, "mask")
		else:
			TacticalSkin.apply_operator_appearance(inst, app, color if GameState.is_pvp() else null)
			# The same procedural body animator the local player runs, so a
			# teammate's legs, hips and spine move with their real velocity
			# instead of being replayed from a zombie rig.
			body_anim = FullBodyProceduralAnim.new()
			body_anim.name = "BodyAnim"
			body_anim.setup(_skeleton)
			add_child(body_anim)
			# Driven explicitly from _process, after the network state is applied.
			body_anim.set_physics_process(false)
			# The animator shoulders the gun and puts both hands on it.
			body_anim.weapon_hold = true
			_hurtboxes = HitboxRig.attach_humanoid(self, _build_hitbox_anchors(_skeleton), false)
		if GameState.is_pvp():
			SkinRigAdapter.tint_operator_holo(inst, color)
	_build_gun()

	nameplate = Label3D.new()
	nameplate.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	nameplate.no_depth_test = true
	nameplate.fixed_size = true
	nameplate.pixel_size = 0.0011
	nameplate.font_size = 26
	nameplate.outline_size = 8
	nameplate.modulate = color
	nameplate.position.y = 2.15
	add_child(nameplate)

	fire_audio = AudioStreamPlayer3D.new()
	fire_audio.bus = &"SFX"
	fire_audio.unit_size = 9.0
	fire_audio.max_distance = 90.0
	fire_audio.position.y = 1.4
	add_child(fire_audio)

	if not GameState.is_pvp():
		# A coloured lamp on the shoulder so squadmates are easy to tell apart
		var tag := OmniLight3D.new()
		tag.light_color = color
		tag.light_energy = 0.35
		tag.omni_range = 1.6
		tag.position = Vector3(0, 1.6, 0.1)
		add_child(tag)
	else:
		_team_badge = MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.068, 0.022, 0.008)
		_team_badge.mesh = bm
		_team_badge.position = Vector3(0.0, 1.37, -0.165)
		_team_badge.material_override = MaterialLib.get_emissive(color, 1.15)
		model.add_child(_team_badge)


## Hurtbox anchors: one BoneAttachment3D per joint HitboxRig asks for, named
## with the alias names it uses.  Bone attachments follow the animated skeleton
## directly, so the hitboxes track the procedural pose with no proxy tree in
## between.
func _build_hitbox_anchors(sk: Skeleton3D) -> Dictionary:
	var bones := {
		"Head": "Head", "Chest": "Chest", "Spine": "Spine", "Hips": "Hips",
		"UpperArmL": "LeftUpperArm", "ForearmL": "LeftLowerArm", "HandL": "LeftHand",
		"UpperArmR": "RightUpperArm", "ForearmR": "RightLowerArm", "HandR": "RightHand",
		"ThighL": "LeftUpperLeg", "ShinL": "LeftLowerLeg", "FootL": "LeftFoot",
		"ThighR": "RightUpperLeg", "ShinR": "RightLowerLeg", "FootR": "RightFoot",
	}
	var nodes := {}
	for key in bones:
		var bone_name: String = bones[key]
		if sk.find_bone(bone_name) < 0:
			continue
		var att := BoneAttachment3D.new()
		att.name = "HB_" + String(key)
		att.bone_name = bone_name
		sk.add_child(att)
		nodes[key] = att
	# HitboxRig reads a child joint's *local* position once, at attach time, to
	# aim the limb capsules.  A bone attachment's own transform is the bone's
	# global pose, so write the rest offset in first - it is overwritten on the
	# next skeleton update, long after the capsules have been built.
	for pair in [["ForearmL", "LeftLowerArm"], ["ForearmR", "RightLowerArm"],
			["HandL", "LeftHand"], ["HandR", "RightHand"],
			["ShinL", "LeftLowerLeg"], ["ShinR", "RightLowerLeg"],
			["FootL", "LeftFoot"], ["FootR", "RightFoot"]]:
		if not nodes.has(pair[0]):
			continue
		var bi := sk.find_bone(pair[1])
		if bi < 0:
			continue
		(nodes[pair[0]] as Node3D).position = sk.get_bone_rest(bi).origin
	return nodes


func _build_gun() -> void:
	gun = Node3D.new()
	_gun_vis = Node3D.new()
	gun.add_child(_gun_vis)
	muzzle = Node3D.new()
	gun.add_child(muzzle)
	flash_light = OmniLight3D.new()
	flash_light.light_color = Color(1.0, 0.75, 0.4)
	flash_light.light_energy = 0.0
	flash_light.omni_range = 5.0
	muzzle.add_child(flash_light)
	# On the body root (the rig's joints carry import rotations); aimed in _process
	add_child(gun)
	gun.position = Vector3(0.08, 1.30, -0.25)
	_set_gun_shape("pistol")


func _set_gun_shape(w_id: String) -> void:
	if _gun_vis == null:
		return
	var mpos: Vector3 = WeaponRigBuilder.build_world_gun(_gun_vis, w_id)
	muzzle.position = mpos
	_update_gun_hold(w_id)


## Measures the built gun and tells the body animator where its butt, pistol
## grip and handguard sit, so the animator can shoulder the gun and drive both
## hands onto it.
func _update_gun_hold(w_id: String) -> void:
	if body_anim == null or _gun_vis == null:
		return
	var ab := AABB()
	var first := true
	var inv: Transform3D = _gun_vis.global_transform.affine_inverse()
	for mi in _gun_vis.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if not m.is_visible_in_tree() or m.mesh == null:
			continue
		var a: AABB = (inv * m.global_transform) * m.get_aabb()
		ab = a if first else ab.merge(a)
		first = false
	if first:
		return
	var cfg: Dictionary = GameState.WEAPONS.get(w_id, {})
	var hold: Array = GUN_HOLD.get(String(cfg.get("class", "")), GUN_HOLD_DEFAULT)
	var lo: Vector3 = ab.position
	var sz: Vector3 = ab.size
	body_anim.weapon_butt_local = Vector3(0.0, lo.y + sz.y * float(hold[0]), lo.z + sz.z * float(hold[1]))
	body_anim.weapon_grip_local = Vector3(0.0, lo.y + sz.y * float(hold[2]), lo.z + sz.z * float(hold[3]))
	body_anim.weapon_guard_local = Vector3(0.0, lo.y + sz.y * float(hold[4]), lo.z + sz.z * float(hold[5]))


# ---------------------------------------------------------------------------
# NETWORK INPUT
# ---------------------------------------------------------------------------
var _arrival_lag: float = -1.0


func apply_state(t: float, pos: Vector3, yaw: float, s: Dictionary) -> void:
	# How far behind the (estimated) host clock this teammate's states arrive;
	# follow the fastest packets quickly, ease up slowly after spikes.
	var lag := Net.host_time() - t
	if _arrival_lag < 0.0 or absf(lag - _arrival_lag) > 2.0:
		_arrival_lag = lag
	elif lag < _arrival_lag:
		_arrival_lag = lerpf(_arrival_lag, lag, 0.3)
	else:
		_arrival_lag = lerpf(_arrival_lag, lag, 0.03)
	buffer.push(t, pos, yaw, s)
	pitch = s.get("pitch", 0.0)
	_set_flashlight(s.get("light", false))
	var was_down := is_downed
	is_downed = s.get("downed", false)
	is_dead = s.get("dead", false)
	extracted = s.get("extracted", false)
	self_reviving = s.get("self_revive", false)
	crouching = s.get("crouch", false)
	prone = s.get("prone", false)
	hp_ratio = s.get("hp", 1.0)
	points = s.get("points", 0)
	bleed_left = s.get("bleed", 0.0)
	var w: String = s.get("weapon", weapon_id)
	if w != weapon_id:
		weapon_id = w
		_set_gun_shape(w)
	if not is_downed and was_down:
		revive_progress = 0.0


func play_fire(w_id: String, end_points: Array) -> void:
	_flash_t = 0.06
	var now := Time.get_ticks_msec() / 1000.0
	if now - _last_sfx_t > 0.05:
		_last_sfx_t = now
		var cfg: Dictionary = GameState.WEAPONS.get(w_id, {})
		var st := GameState.get_sfx_stream(String(cfg.get("sfx", "gun_pistol")))
		if st:
			fire_audio.stream = st
			fire_audio.pitch_scale = randf_range(0.95, 1.05)
			fire_audio.play()
	var from := muzzle.global_position
	for p in end_points:
		_tracer(from, p)


func _tracer(a: Vector3, b: Vector3) -> void:
	var d := a.distance_to(b)
	if d < 0.3:
		return
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.008
	cm.bottom_radius = 0.008
	cm.height = d
	cm.radial_segments = 4
	cm.rings = 1
	mi.mesh = cm
	mi.material_override = MaterialLib.get_emissive(Color(1.0, 0.8, 0.45), 6.0, 0.7)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	get_tree().current_scene.add_child(mi)
	var dir := (b - a).normalized()
	var up := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
	mi.global_transform = Transform3D(Basis.looking_at(dir, up), (a + b) * 0.5)
	mi.rotate_object_local(Vector3.RIGHT, PI * 0.5)
	get_tree().create_timer(0.05).timeout.connect(mi.queue_free)


# ---------------------------------------------------------------------------
# ZOMBIE-FACING API (host side)
# ---------------------------------------------------------------------------
func is_valid_target() -> bool:
	return not is_dead and not is_downed and not extracted


func take_damage(amount: float, from_pos: Vector3 = Vector3.ZERO) -> void:
	if GameState.is_pvp() or not is_valid_target():
		return
	var ng := get_tree().get_first_node_in_group("net_game")
	if ng:
		ng.hurt_peer(peer_id, amount, from_pos)


func add_camera_shake(_amount: float) -> void:
	pass


func apply_stun(_d: float) -> void:
	pass


# ---------------------------------------------------------------------------
# REVIVE + POINT SHARING (this machine's player presses [E] on a teammate)
#   downed teammate : hold [E] to revive
#   standing mate   : double-tap [E] shares 500, hold [E] 3s sends everything
# ---------------------------------------------------------------------------
func get_prompt(p: Node3D) -> String:
	if GameState.is_pvp():
		return ""
	if is_dead or extracted or p.is_downed or p.is_dead:
		return ""
	if is_downed:
		return "[HOLD E] REVIVE %s  (+150 PTS)" % display_name
	if GameState.points <= 0:
		return ""
	return "[E] x2 SHARE %d · HOLD 3s SEND ALL → %s" % [GIFT_POINTS, display_name]


func try_purchase(p: Node3D) -> void:
	if GameState.is_pvp() or is_downed or is_dead or extracted:
		return
	var now := Time.get_ticks_msec() / 1000.0
	if now - _last_gift_tap > GIFT_TAP_WINDOW:
		_last_gift_tap = now
		return
	_last_gift_tap = -10.0
	_gift(p, mini(GIFT_POINTS, GameState.points))


func interact_hold(p: Node3D, delta: float) -> void:
	if GameState.is_pvp():
		return
	if is_downed:
		_revive_hold_t = 0.15
		revive_progress += delta / REVIVE_TIME
		var ng := get_tree().get_first_node_in_group("net_game")
		if ng:
			ng.send_revive_progress(peer_id, revive_progress)
			if revive_progress >= 1.0:
				revive_progress = 0.0
				ng.send_revive(peer_id)
				# Reward for the rescue
				GameState.add_points(150)
				if is_instance_valid(p):
					p.hp = minf(p.max_hp, p.hp + 20.0)
					p.hp_changed.emit(p.hp, p.max_hp, p.overshield)
					p.status_banner_requested.emit("REVIVED %s  +150" % display_name, Color(0.4, 1.0, 0.6))
		return
	if is_dead or extracted or GameState.points <= 0:
		return
	_gift_hold_t = 0.15
	gift_progress = clampf(gift_progress + delta / GIFT_ALL_TIME, 0.0, 1.0)
	if gift_progress >= 1.0:
		gift_progress = 0.0
		_gift_hold_t = 0.0
		_send_all(p)


func _gift(p: Node3D, amount: int) -> void:
	var ng := get_tree().get_first_node_in_group("net_game")
	if ng == null or amount <= 0 or not GameState.try_pay(p, amount):
		return
	ng.send_points(peer_id, amount)
	p.status_banner_requested.emit("SENT %d POINTS TO %s" % [amount, display_name], Color(0.95, 0.85, 0.35))


# Everything you carry, split evenly between the standing mates around you.
func _send_all(p: Node3D) -> void:
	var total := GameState.points
	var mates := _standing_mates(p)
	var ng := get_tree().get_first_node_in_group("net_game")
	if total <= 0 or mates.is_empty() or ng == null or not GameState.try_pay(p, total):
		return
	var each: int = total / mates.size()
	var left: int = total - each * mates.size()
	for i in mates.size():
		var amt: int = each + (left if i == 0 else 0)
		if amt > 0:
			ng.send_points(int(mates[i]), amt)
	p.status_banner_requested.emit("SENT ALL %d POINTS TO THE SQUAD" % total, Color(0.95, 0.85, 0.35))


# The local player is a PlayerController, so the cast drops it; every avatar
# in range is a recipient, including the one you are holding [E] on.
func _standing_mates(p: Node3D) -> Array:
	var out: Array = []
	for n in get_tree().get_nodes_in_group("net_players"):
		var av := n as RemotePlayer
		if av == null or av.is_downed or av.is_dead or av.extracted:
			continue
		if p.global_position.distance_to(av.global_position) <= interact_radius * 1.5:
			out.append(av.peer_id)
	return out


# ---------------------------------------------------------------------------
# PRESENTATION
# ---------------------------------------------------------------------------
func _process(delta: float) -> void:
	if _revive_hold_t > 0.0:
		_revive_hold_t -= delta
		if _revive_hold_t <= 0.0:
			revive_progress = 0.0
	if _gift_hold_t > 0.0:
		_gift_hold_t -= delta
		if _gift_hold_t <= 0.0:
			gift_progress = 0.0
	# Dead teammates vanish; the one we're watching through is hidden too
	visible = not extracted and not is_dead and not spectated
	if _hb_enabled == is_dead:
		_hb_enabled = not is_dead
		HitboxRig.set_enabled(_hurtboxes, _hb_enabled)
	if not buffer.has_data():
		return
	var s: Array = buffer.sample(Net.host_time() - maxf(0.0, _arrival_lag) - 0.08)
	var pos: Vector3 = s[0]
	var yaw: float = s[1]
	var vel: Vector3 = s[2]
	global_position = pos
	rotation.y = yaw
	_yaw_rate = lerpf(_yaw_rate, wrapf(yaw - _prev_yaw, -PI, PI) / maxf(delta, 0.001), clampf(10.0 * delta, 0.0, 1.0))
	_prev_yaw = yaw

	var tag := display_name
	if is_dead:
		tag += "  ✖"
	elif is_downed:
		tag += "  ▼ %ds" % int(ceil(bleed_left)) if not self_reviving else "  ▼"
	nameplate.text = tag
	nameplate.modulate = Color(1.0, 0.3, 0.25) if is_downed else color
	nameplate.visible = not GameState.is_pvp() or team_id == Net.my_team

	if _flash_t > 0.0:
		_flash_t -= delta
		flash_light.light_energy = 3.0
	else:
		flash_light.light_energy = 0.0

	if body_anim == null or _skeleton == null:
		return
	var ground := Vector2(vel.x, vel.z).length()
	var stride := 0.94 if crouching else (1.44 if ground > 5.0 else 1.24)
	var walking := not is_dead and not is_downed and not prone and ground > 0.15
	if walking:
		body_anim.gait_phase += (ground * delta / stride) * PI
	body_anim.velocity = vel
	body_anim.facing_yaw = rotation.y
	body_anim.aim_pitch = clampf(pitch, -1.2, 1.2)
	body_anim.aim_yaw_offset = 0.0
	body_anim.stride = stride
	body_anim.grounded = absf(vel.y) < 2.5
	body_anim.hold_weapon = not is_dead and not is_downed
	if is_downed:
		body_anim.stance = FullBodyProceduralAnim.Stance.DOWNED
	elif prone:
		body_anim.stance = FullBodyProceduralAnim.Stance.PRONE
	elif not body_anim.grounded:
		body_anim.stance = FullBodyProceduralAnim.Stance.AIR
	elif crouching:
		body_anim.stance = FullBodyProceduralAnim.Stance.CROUCH
	elif ground > 5.0:
		body_anim.stance = FullBodyProceduralAnim.Stance.SPRINT
	else:
		body_anim.stance = FullBodyProceduralAnim.Stance.STAND
	body_anim.update_body(delta)

	# The weapon is shouldered by the animator and the hands are solved onto its
	# grip and handguard (see FullBodyProceduralAnim._solve_weapon_hold), so the
	# gun rides the body rather than floating wherever a hand happens to be.
	gun.visible = not is_dead and not is_downed
	if gun.visible:
		body_anim.weapon_aim_pitch = body_anim.aim_pitch
		var low_target: float = clampf((ground - 4.6) / 2.4, 0.0, 1.0) if not prone else 0.0
		_low_ready = lerpf(_low_ready, low_target, 1.0 - exp(-9.0 * delta))
		body_anim.weapon_low_ready = _low_ready
		body_anim.solve_now()
		var sk_xf: Transform3D = global_transform.affine_inverse() * _skeleton.global_transform
		gun.transform = sk_xf * body_anim.solved_weapon


# A teammate's flashlight: a beam from their head, where they look
var _spot: SpotLight3D


func _set_flashlight(on: bool) -> void:
	if _spot == null:
		if not on:
			return
		_spot = SpotLight3D.new()
		_spot.light_color = Color(0.95, 0.97, 1.0)
		_spot.light_energy = 5.2
		_spot.spot_range = 34.0
		_spot.spot_angle = 24.0
		_spot.spot_angle_attenuation = 1.2
		_spot.spot_attenuation = 0.9
		_spot.shadow_enabled = false
		add_child(_spot)
	_spot.position = Vector3(0.06, 0.38 if prone else (1.24 + (-0.25 if crouching else 0.0)), -0.35)
	_spot.visible = on and not is_dead and not is_downed
	_spot.rotation.x = pitch
	if is_instance_valid(_gun_vis):
		var lens := _gun_vis.find_child("FlashLens", true, false) as MeshInstance3D
		if lens and lens.material_override is StandardMaterial3D:
			(lens.material_override as StandardMaterial3D).emission_energy_multiplier = 4.0 if _spot.visible else 0.0

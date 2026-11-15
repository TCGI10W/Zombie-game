class_name BodycamWeaponFeel
extends Node3D
## Bodycam weapon feel, applied on its own pivot inside the weapon chain:
##   WeaponSwayPivot (owned by WeaponAimController sway)
##     BodycamFeelPivot  <- this script
##       WeaponRecoilPivot -> WeaponModel
## WeaponAimController writes WeaponSwayPivot.transform every frame, so this
## script lives on the child pivot directly under it and never fights it.
## Its rest transform is identity, so ADS sight alignment stays exact.
##
## Layers: free-aim deadzone lead, wall tuck (high ready), canted laser
## point-shoot stance, acceleration-driven strafe/jump/landing springs.

signal stance_changed(canted: bool)

@export_group("Nodes")
@export var body: CharacterBody3D
## Ray origin for the wall tuck (CollarbonePivot / head pivot).
@export var collarbone: Node3D
## Camera used to aim the laser at the screen-centre point.
@export var camera: Camera3D

@export_group("Free Aim")
@export var free_aim_weight: float = 0.72
@export var free_aim_max_yaw_deg: float = 7.5
@export var free_aim_max_pitch_deg: float = 5.2
@export var free_aim_roll_coupling: float = 0.62
@export var free_aim_pos_shift: Vector2 = Vector2(0.018, 0.012)
@export var free_aim_recenter: Spring3D = Spring3D.new(34.0, 9.2)

@export_group("ADS Feel")
@export var ads_sway_weight: float = 0.22
@export var ads_sway_max_yaw_deg: float = 1.75
@export var ads_sway_max_pitch_deg: float = 1.35
@export var ads_sway_roll_coupling: float = 1.30
@export var ads_sway_pos_shift: Vector2 = Vector2(0.0055, 0.0045)
@export var ads_sway_spring: Spring3D = Spring3D.new(110.0, 14.2)

@export_group("Wall Tuck")
@export var tuck_ray_length: float = 0.92
@export var tuck_full_distance: float = 0.35
@export var tuck_position: Vector3 = Vector3(0.0, 0.06, 0.18)
@export var tuck_rotation_deg: Vector3 = Vector3(36.0, -24.0, 0.0)
@export var tuck_speed: float = 12.0
@export_flags_3d_physics var tuck_collision_mask: int = 1

@export_group("Stance")
@export var read_stance_input: bool = true
@export var stance_action: StringName = &"weapon_stance"
@export var optic_ads_fov: float = 62.0
@export var canted_ads_fov: float = 76.0
## Offset from the sight-aligned ADS pose to the canted point-shoot pose.
@export var canted_position: Vector3 = Vector3(0.045, -0.05, 0.015)
@export var canted_rotation_deg: Vector3 = Vector3(0.0, 0.0, -34.0)
@export var stance_speed: float = 10.0
## Draw this script's own laser. Off when the host already has a laser
## system (the game player reuses its tac laser while canted).
@export var draw_laser: bool = true
@export var laser_color: Color = Color(0.25, 1.0, 0.35)
@export var laser_range: float = 60.0
@export_flags_3d_physics var laser_collision_mask: int = 0xFFFFFFFF

@export_group("Movement Springs")
@export var strafe_roll_deg: float = 3.6
@export var strafe_vel_roll_deg: float = 4.8
@export var strafe_vel_shift: float = 0.015
@export var strafe_shift: float = 0.014
@export var surge_shift_z: float = 0.022
@export var surge_pitch_deg: float = 3.4
## Lateral acceleration (m/s^2) that gives the full strafe pose.
@export var strafe_accel_ref: float = 24.0
@export var jump_float: float = 0.028
@export var land_drop: float = 0.056
@export var land_dip_deg: float = 6.5
## Impact speed (m/s) that gives the full landing pose.
@export var land_impact_ref: float = 9.0
@export var move_pos_spring: Spring3D = Spring3D.new(95.0, 12.5)
@export var move_rot_spring: Spring3D = Spring3D.new(85.0, 11.5)
@export_range(0.0, 1.0) var ads_movement_scale: float = 0.48

@export_group("Continuous Gait")
@export var gait_pos_amp: Vector3 = Vector3(0.011, 0.012, 0.005)
@export var gait_rot_deg: Vector3 = Vector3(1.55, 2.25, 2.40)

## --- Inputs ---
var ads_alpha: float = 0.0
var hold_breath: float = 0.0
var canted: bool = false
var enabled: bool = true
var weapon_mass: float = 1.0
var gait_phase: float = 0.0
var gait_target_weight: float = 0.0
var bob_scale: float = 1.0
## Optional: returns the muzzle Transform3D in world space (laser origin).
var muzzle_provider: Callable

## --- Outputs ---
var tuck_factor: float = 0.0
var canted_weight: float = 0.0

var tuck_ray: RayCast3D
var _laser_beam: Node3D
var _laser_dot: MeshInstance3D
var _prev_vel: Vector3 = Vector3.ZERO
var _accel_s: Vector3 = Vector3.ZERO
var _local_vel: Vector3 = Vector3.ZERO
var _gait_smooth: float = 0.0
var _free_aim_pos: Vector3 = Vector3.ZERO
var _ads_sway_pos: Vector3 = Vector3.ZERO
var _prev_ads_alpha: float = 0.0
var _ads_seated: bool = false
var _last_raw: Vector2 = Vector2.ZERO
var _have_raw: bool = false


func _ready() -> void:
	free_aim_recenter = free_aim_recenter.duplicate() as Spring3D
	ads_sway_spring = ads_sway_spring.duplicate() as Spring3D
	move_pos_spring = move_pos_spring.duplicate() as Spring3D
	move_rot_spring = move_rot_spring.duplicate() as Spring3D
	if collarbone != null:
		setup(body, collarbone, camera)


func setup(p_body: CharacterBody3D, p_collarbone: Node3D, p_camera: Camera3D) -> void:
	body = p_body
	collarbone = p_collarbone
	camera = p_camera
	_local_vel = Vector3.ZERO
	_gait_smooth = 0.0
	_free_aim_pos = Vector3.ZERO
	_ads_sway_pos = Vector3.ZERO
	_prev_ads_alpha = ads_alpha
	_ads_seated = false
	if ads_sway_spring != null:
		ads_sway_spring.reset()
	if tuck_ray == null and collarbone != null:
		tuck_ray = RayCast3D.new()
		tuck_ray.name = "WallTuckRay"
		tuck_ray.target_position = Vector3(0.0, 0.0, -tuck_ray_length)
		tuck_ray.collision_mask = tuck_collision_mask
		tuck_ray.enabled = false # forced each frame
		collarbone.add_child(tuck_ray)
		if body != null:
			tuck_ray.add_exception(body)
	if _laser_beam == null and draw_laser:
		_build_laser()


func toggle_stance() -> void:
	canted = not canted
	stance_changed.emit(canted)


## ADS FOV for the current stance blend (optic 62 <-> canted 76). Pass the
## weapon's own optic FOV to keep magnified optics.
func get_ads_fov(weapon_optic_fov: float = -1.0) -> float:
	var optic: float = weapon_optic_fov if weapon_optic_fov > 0.0 else optic_ads_fov
	return lerpf(optic, canted_ads_fov, canted_weight)


## Landing impulse, impact speed in m/s.
func on_landed(impact_speed: float) -> void:
	var k: float = clampf(impact_speed / maxf(land_impact_ref, 0.01), 0.0, 1.0)
	if k <= 0.02:
		return
	var m: float = lerpf(1.0, ads_movement_scale, ads_alpha) * clampf(weapon_mass, 0.75, 1.35)
	move_pos_spring.kick(Vector3(0.0, -land_drop * k * m, 0.0))
	move_rot_spring.kick(Vector3(-land_dip_deg * k * m, 0.0, 0.0))


## Subtle physical weapon weight transfer per footfall.
func on_footstep(side: float, intensity: float = 1.0) -> void:
	var m: float = lerpf(1.0, ads_movement_scale, ads_alpha) * clampf(weapon_mass, 0.75, 1.35) * intensity
	if m <= 0.001:
		return
	move_pos_spring.kick(Vector3(0.0022 * signf(side) * m, -0.0065 * m, 0.002 * m))
	move_rot_spring.kick(Vector3(-0.70 * m, 0.30 * signf(side) * m, -0.95 * signf(side) * m))


## Jump takeoff compression and barrel lift.
func on_jumped(intensity: float = 1.0) -> void:
	var m: float = lerpf(1.0, ads_movement_scale, ads_alpha) * clampf(weapon_mass, 0.75, 1.35) * intensity
	if m <= 0.001:
		return
	move_pos_spring.kick(Vector3(0.0, -0.022, 0.006) * m)
	move_rot_spring.kick(Vector3(-3.2, 0.6, -1.8) * m)


## Mechanical recoil thud & subtle side jitter when firing.
func on_shot_fired(intensity: float = 1.0, side_sign: float = 1.0) -> void:
	var k: float = intensity * lerpf(1.0, 0.72, ads_alpha) * clampf(weapon_mass, 0.75, 1.35)
	if k <= 0.001:
		return
	move_pos_spring.kick(Vector3(0.0016 * side_sign, 0.0028, 0.011) * k)
	move_rot_spring.kick(Vector3(1.65, 0.45 * side_sign, 1.85 * side_sign) * k)


func _unhandled_input(event: InputEvent) -> void:
	if read_stance_input and InputMap.has_action(stance_action) and event.is_action_pressed(stance_action) and not event.is_echo():
		toggle_stance()


func _physics_process(delta: float) -> void:
	update_feel(delta)


func update_feel(delta: float) -> void:
	if delta <= 0.0:
		return
	var on: float = 1.0 if enabled else 0.0
	ads_alpha = clampf(ads_alpha, 0.0, 1.0)
	canted_weight = move_toward(canted_weight, 1.0 if canted else 0.0, delta * stance_speed * 0.5)
	var c_ease: float = canted_weight * canted_weight * (3.0 - 2.0 * canted_weight)

	# 1) Free-aim deadzone: the gun leads mouse turns, then recenters.
	var lead: Vector3 = _update_free_aim(delta)

	# 2) Wall tuck (forward ray from the collarbone)
	var tuck_goal: float = 0.0
	if tuck_ray != null and tuck_ray.is_inside_tree():
		tuck_ray.force_raycast_update()
		if tuck_ray.is_colliding():
			var dist: float = tuck_ray.global_position.distance_to(tuck_ray.get_collision_point())
			tuck_goal = clampf((tuck_ray_length - dist) / maxf(tuck_ray_length - tuck_full_distance, 0.01), 0.0, 1.0)
	tuck_factor = lerpf(tuck_factor, tuck_goal * on, 1.0 - exp(-tuck_speed * delta))
	var tk: float = tuck_factor * tuck_factor * (3.0 - 2.0 * tuck_factor)

	# 3) Acceleration & steady-state velocity springs + cheek-weld seat impulse
	var mass_w: float = clampf(weapon_mass, 0.75, 1.35)
	var ads_dir: float = 1.0 if ads_alpha >= _prev_ads_alpha else -0.65
	if not _ads_seated and ads_alpha >= 0.82:
		_ads_seated = true
		if ads_alpha - _prev_ads_alpha > 0.001:
			move_pos_spring.kick(Vector3(-0.0018, -0.0035, 0.0055) * mass_w)
			move_rot_spring.kick(Vector3(0.95, -0.45, 1.35) * mass_w)
	elif _ads_seated and ads_alpha <= 0.35:
		_ads_seated = false
		if _prev_ads_alpha - ads_alpha > 0.001:
			move_pos_spring.kick(Vector3(0.0025, -0.0085, -0.003) * mass_w)
			move_rot_spring.kick(Vector3(-1.6, 0.7, 1.9) * mass_w)
	_prev_ads_alpha = ads_alpha
	_update_move_springs(delta)

	# 4) Continuous figure-8 weapon gait (retains subtle shoulder step pulse in ADS)
	_gait_smooth = lerpf(_gait_smooth, gait_target_weight, 1.0 - exp(-10.0 * delta))
	var ads_gait_k: float = lerpf(1.0, 0.30 * (1.0 - 0.65 * clampf(hold_breath, 0.0, 1.0)), ads_alpha)
	var gw: float = _gait_smooth * bob_scale * ads_gait_k * mass_w * (1.0 - tk)
	var g_pos := Vector3(cos(gait_phase) * gait_pos_amp.x, -absf(sin(gait_phase)) * gait_pos_amp.y, sin(gait_phase * 2.0) * gait_pos_amp.z) * gw
	var g_rot := Vector3(sin(gait_phase * 2.0 - 0.45) * gait_rot_deg.x, cos(gait_phase) * gait_rot_deg.y, -sin(gait_phase) * gait_rot_deg.z) * gw

	# 5) 3D shoulder-mount arc during hip <-> ADS travel (zero at both endpoints)
	var trans_arc: float = sin(ads_alpha * PI) * (1.0 - tk)
	var arc_pos := Vector3(-0.009, -0.016, 0.012) * trans_arc
	var arc_rot := Vector3(-2.6, 1.8, -5.2 * ads_dir) * trans_arc

	# 6) Compose: canted pose only while aiming, faded out by the tuck.
	var cant: float = c_ease * ads_alpha * (1.0 - tk)
	var pos: Vector3 = tuck_position * tk + canted_position * cant + move_pos_spring.position + g_pos + arc_pos + (_free_aim_pos + _ads_sway_pos) * (1.0 - tk)
	var rot_deg: Vector3 = tuck_rotation_deg * tk + canted_rotation_deg * cant + move_rot_spring.position + g_rot + arc_rot + lead * (1.0 - tk)
	pos *= on
	rot_deg *= on
	transform = Transform3D(Basis.from_euler(Vector3(deg_to_rad(rot_deg.x), deg_to_rad(rot_deg.y), deg_to_rad(rot_deg.z))), pos)
	_update_laser(cant * on)


func _raw_aim() -> Vector2:
	if collarbone == null:
		return Vector2.ZERO
	var yaw: float = rad_to_deg(body.global_rotation.y) if body != null else rad_to_deg(collarbone.global_rotation.y)
	return Vector2(rad_to_deg(collarbone.rotation.x), yaw)


func _update_free_aim(delta: float) -> Vector3:
	var raw: Vector2 = _raw_aim()
	if not _have_raw:
		_have_raw = true
		_last_raw = raw
		_free_aim_pos = Vector3.ZERO
		_ads_sway_pos = Vector3.ZERO
		return Vector3.ZERO
	var d: Vector2 = Vector2(raw.x - _last_raw.x, wrapf(raw.y - _last_raw.y, -180.0, 180.0))
	_last_raw = raw
	# Teleports / respawns are not mouse turns.
	if d.length() > 30.0:
		d = Vector2.ZERO
	var ads_c: float = clampf(ads_alpha, 0.0, 1.0)
	var hip: float = 1.0 - ads_c
	var w: float = free_aim_weight * clampf(weapon_mass, 0.85, 1.25) * hip
	var p: Vector3 = free_aim_recenter.position + Vector3(d.x, d.y, 0.0) * w
	p.x = clampf(p.x, -free_aim_max_pitch_deg, free_aim_max_pitch_deg)
	p.y = clampf(p.y, -free_aim_max_yaw_deg, free_aim_max_yaw_deg)
	free_aim_recenter.position = p
	free_aim_recenter.target = Vector3.ZERO
	free_aim_recenter.update(delta)
	var roll_z: float = free_aim_recenter.position.y * free_aim_roll_coupling
	_free_aim_pos = Vector3(
		-clampf(free_aim_recenter.position.y / maxf(free_aim_max_yaw_deg, 0.1), -1.0, 1.0) * free_aim_pos_shift.x,
		clampf(free_aim_recenter.position.x / maxf(free_aim_max_pitch_deg, 0.1), -1.0, 1.0) * free_aim_pos_shift.y,
		0.0) * hip

	# Shouldered ADS sway: optic stays anchored when still, barrel lags & stock cants during turns.
	var steady: float = 1.0 - 0.55 * clampf(hold_breath, 0.0, 1.0)
	var w_ads: float = ads_sway_weight * clampf(weapon_mass, 0.85, 1.25) * ads_c * steady
	var ap: Vector3 = ads_sway_spring.position + Vector3(-d.x, -d.y, 0.0) * w_ads
	ap.x = clampf(ap.x, -ads_sway_max_pitch_deg, ads_sway_max_pitch_deg)
	ap.y = clampf(ap.y, -ads_sway_max_yaw_deg, ads_sway_max_yaw_deg)
	ads_sway_spring.position = ap
	ads_sway_spring.target = Vector3.ZERO
	ads_sway_spring.update(delta)
	var ads_roll_z: float = -ads_sway_spring.position.y * ads_sway_roll_coupling
	_ads_sway_pos = Vector3(
		-clampf(ads_sway_spring.position.y / maxf(ads_sway_max_yaw_deg, 0.1), -1.0, 1.0) * ads_sway_pos_shift.x,
		-clampf(ads_sway_spring.position.x / maxf(ads_sway_max_pitch_deg, 0.1), -1.0, 1.0) * ads_sway_pos_shift.y,
		0.0) * ads_c

	return Vector3(free_aim_recenter.position.x, free_aim_recenter.position.y, roll_z) * hip \
		+ Vector3(ads_sway_spring.position.x, ads_sway_spring.position.y, ads_roll_z) * ads_c


func _update_move_springs(delta: float) -> void:
	var v: Vector3 = body.velocity if body != null else Vector3.ZERO
	var inv_basis: Basis = body.global_basis.inverse() if body != null else Basis.IDENTITY
	var raw_local_v: Vector3 = inv_basis * v
	var a: Vector3 = Vector3.ZERO
	if (v - _prev_vel).length() > 18.0:
		_prev_vel = v
		_accel_s = Vector3.ZERO
		_local_vel = raw_local_v
	else:
		a = (v - _prev_vel) / delta
		_prev_vel = v
		_local_vel = _local_vel.lerp(raw_local_v, 1.0 - exp(-10.0 * delta))
	var local_a: Vector3 = inv_basis * a
	_accel_s = _accel_s.lerp(local_a, 1.0 - exp(-14.0 * delta))
	var m: float = lerpf(1.0, ads_movement_scale, ads_alpha)
	var mass: float = clampf(weapon_mass, 0.75, 1.35)
	var vx: float = clampf(_local_vel.x / 4.2, -1.0, 1.0) * m * mass
	var ax: float = clampf(_accel_s.x / maxf(strafe_accel_ref, 0.01), -1.0, 1.0) * m * mass
	var az: float = clampf(_accel_s.z / maxf(strafe_accel_ref, 0.01), -1.0, 1.0) * m * mass
	var air: float = 0.0
	var air_pitch: float = 0.0
	if body != null and not body.is_on_floor():
		air = clampf(0.4 + body.velocity.y / 4.15, 0.0, 1.0)
		air_pitch = clampf(-v.y * 0.55, -2.8, 3.2) * m * mass
	move_pos_spring.target = Vector3(-vx * strafe_vel_shift - ax * strafe_shift, jump_float * air * m, -az * surge_shift_z)
	move_rot_spring.target = Vector3(-az * surge_pitch_deg + air_pitch, 0.0, -vx * strafe_vel_roll_deg - ax * strafe_roll_deg)
	move_pos_spring.update(delta)
	move_rot_spring.update(delta)


func _build_laser() -> void:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.albedo_color = Color(laser_color.r, laser_color.g, laser_color.b, 0.5)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_laser_beam = Node3D.new()
	_laser_beam.name = "LaserBeam"
	_laser_beam.top_level = true
	_laser_beam.visible = false
	add_child(_laser_beam)
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.0011
	cyl.bottom_radius = 0.0011
	cyl.height = 1.0
	cyl.radial_segments = 5
	cyl.rings = 1
	var beam := MeshInstance3D.new()
	beam.mesh = cyl
	beam.material_override = mat
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	beam.rotation = Vector3(deg_to_rad(90.0), 0.0, 0.0)
	beam.position = Vector3(0.0, 0.0, -0.5)
	_laser_beam.add_child(beam)
	var dot_mat := mat.duplicate() as StandardMaterial3D
	dot_mat.albedo_color = Color(laser_color.r, laser_color.g, laser_color.b, 0.95)
	var sph := SphereMesh.new()
	sph.radius = 0.012
	sph.height = 0.024
	sph.radial_segments = 8
	sph.rings = 4
	_laser_dot = MeshInstance3D.new()
	_laser_dot.name = "LaserDot"
	_laser_dot.mesh = sph
	_laser_dot.material_override = dot_mat
	_laser_dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_laser_dot.top_level = true
	_laser_dot.visible = false
	add_child(_laser_dot)


func _update_laser(weight: float) -> void:
	if _laser_beam == null:
		return
	var show: bool = weight > 0.25 and camera != null and is_inside_tree()
	_laser_beam.visible = show
	_laser_dot.visible = show
	if not show:
		return
	var start: Vector3 = global_position
	if muzzle_provider.is_valid():
		var mt: Variant = muzzle_provider.call()
		if mt is Transform3D:
			start = (mt as Transform3D).origin
	# Beam ends where the bullets go: the screen-centre ray from the camera.
	var cam_from: Vector3 = camera.global_position
	var cam_fwd: Vector3 = -camera.global_basis.z
	var end: Vector3 = cam_from + cam_fwd * laser_range
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var ex: Array[RID] = []
	if body != null:
		ex.append(body.get_rid())
	var q := PhysicsRayQueryParameters3D.create(cam_from, end, laser_collision_mask, ex)
	var hit: Dictionary = space.intersect_ray(q)
	var hit_n: Vector3 = Vector3.ZERO
	if not hit.is_empty():
		end = hit["position"] as Vector3
		hit_n = hit["normal"] as Vector3
	var span: Vector3 = end - start
	var length: float = span.length()
	if length < 0.05:
		_laser_beam.visible = false
		_laser_dot.visible = false
		return
	var up: Vector3 = Vector3.UP if absf(span.normalized().y) < 0.98 else Vector3.RIGHT
	_laser_beam.global_transform = Transform3D(Basis.looking_at(span, up) * Basis.from_scale(Vector3(1.0, 1.0, length)), start)
	_laser_dot.visible = not hit.is_empty()
	_laser_dot.global_position = end + hit_n * 0.004

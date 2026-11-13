class_name BallisticsManager
extends Node3D
## Hybrid hitscan / projectile ballistics with wallbangs and damage falloff.
##
## Autoload-style: drop one into a scene, or call BallisticsManager.get_or_create(node)
## which lazily adds one under the scene root. It is NOT registered as an autoload,
## so the existing game's shooting code (player_controller._fire_ray) is untouched.
##
##  - 0..25 m: instant hitscan (intersect_ray).
##  - beyond 25 m: pooled tracer projectiles swept prev_pos -> next_pos every
##    physics frame at 820 m/s with 9.8 m/s² gravity and 0.02 linear drag,
##    so long shots need lead and show drop.
##  - Wallbangs: StaticBody3D meta "penetration_resistance" (0.25 wood,
##    0.65 sheet metal, 1.0 concrete). If the weapon's penetration power beats it,
##    a reverse cast finds the exit point and the bullet continues at -45% damage.
##  - Falloff: 100% to 28 m, linear to 72% at 55 m, down to a 55% floor at 85 m+.

signal hit_registered(info: Dictionary)
signal surface_impact(point: Vector3, normal: Vector3, collider: Object, is_exit: bool)
signal projectile_finished(bullet_id: int, hits: Array)

const HITSCAN_RANGE: float = 25.0
const MUZZLE_VELOCITY: float = 820.0
const GRAVITY: float = 9.8
const DRAG: float = 0.02
const WALLBANG_DAMAGE_MULT: float = 0.55   # -45% per penetrated surface
const MAX_LIFETIME: float = 3.0
const MAX_RANGE: float = 1200.0

const RESISTANCE_WOOD: float = 0.25
const RESISTANCE_SHEET_METAL: float = 0.65
const RESISTANCE_CONCRETE: float = 1.0
const META_RESISTANCE: StringName = &"penetration_resistance"

## world (1) + hitbox areas (64) + exact ballistic world (128). Enemy capsules (4) are skipped
## so per-bone hitboxes take the hit.
@export_flags_3d_physics var collision_mask: int = 1 | 64 | 128
## Resistance used for bodies without the meta (effectively impenetrable).
@export var default_resistance: float = 10.0
## How far behind the entry point the reverse cast starts (max wall thickness).
@export var max_penetration_depth: float = 0.6
@export var tracer_pool_size: int = 48
@export var decal_pool_size: int = 64
@export var particle_pool_size: int = 16
@export var show_tracers: bool = true

static var _singleton: BallisticsManager = null


class Bullet:
	extends RefCounted
	var id: int = 0
	var pos: Vector3 = Vector3.ZERO
	var vel: Vector3 = Vector3.ZERO
	var damage: float = 0.0
	var base_damage: float = 0.0
	var pen: float = 0.0
	var headshot_mult: float = -1.0
	var traveled: float = 0.0
	var age: float = 0.0
	var is_projectile: bool = false
	var wallbang: bool = false
	var penetrations: int = 0
	var shooter: Node = null
	var exclude: Array[RID] = []
	var hits: Array = []
	var impacts: Array = []
	var tracer: MeshInstance3D = null
	var max_range: float = MAX_RANGE
	## Custom sweep: func(from: Vector3, to: Vector3) -> bool (true = stopped).
	var segment_cb: Callable = Callable()
	var done_cb: Callable = Callable()


var _bullets: Array[Bullet] = []
var _next_id: int = 1

var _tracers: Array[MeshInstance3D] = []
var _tracer_idx: int = 0
var _decals: Array[Decal] = []
var _decal_idx: int = 0
var _particles: Array[GPUParticles3D] = []
var _particle_idx: int = 0

var _hole_tex: ImageTexture = null
var _dust_mat: ParticleProcessMaterial = null
var _spark_mat: ParticleProcessMaterial = null
var _dust_mesh: QuadMesh = null
var _spark_mesh: QuadMesh = null


# ----------------------------------------------------------------- lifecycle

static func get_or_create(context: Node) -> BallisticsManager:
	if _singleton != null and is_instance_valid(_singleton):
		return _singleton
	var m := BallisticsManager.new()
	m.name = "BallisticsManager"
	# Parent to the current level so in-flight rounds die with it.
	var tree: SceneTree = context.get_tree()
	var host: Node = tree.current_scene if tree.current_scene != null else tree.root
	host.add_child.call_deferred(m)
	_singleton = m
	return m


static func get_singleton() -> BallisticsManager:
	if _singleton != null and is_instance_valid(_singleton):
		return _singleton
	return null


func _enter_tree() -> void:
	if _singleton == null or not is_instance_valid(_singleton):
		_singleton = self


func _exit_tree() -> void:
	if _singleton == self:
		_singleton = null


func _ready() -> void:
	_build_pools()


# ----------------------------------------------------------------- public API

## Damage multiplier for a given travelled distance (metres).
static func damage_falloff(distance: float) -> float:
	if distance <= 28.0:
		return 1.0
	if distance <= 55.0:
		return lerpf(1.0, 0.72, (distance - 28.0) / 27.0)
	if distance < 85.0:
		return lerpf(0.72, 0.55, (distance - 55.0) / 30.0)
	return 0.55


## Gravity drop (m) of a level shot after travelling `distance` metres (ignores drag).
static func estimate_drop(distance: float) -> float:
	if distance <= HITSCAN_RANGE:
		return 0.0
	var t: float = distance / MUZZLE_VELOCITY
	return 0.5 * GRAVITY * t * t


## Fires one round. Returns { bullet_id, mode ("hitscan"|"projectile"), hits, impacts, stopped }.
## For projectiles `hits` is filled in later (same Array instance) and projectile_finished fires.
func fire(origin: Vector3, direction: Vector3, base_damage: float,
		penetration_power: float = 0.75, shooter: Node = null,
		extra_exclude: Array[RID] = [], headshot_mult: float = -1.0) -> Dictionary:
	var dir: Vector3 = direction.normalized()
	var b := Bullet.new()
	b.id = _next_id
	_next_id += 1
	b.damage = base_damage
	b.base_damage = base_damage
	b.pen = penetration_power
	b.headshot_mult = headshot_mult
	b.shooter = shooter
	b.exclude = extra_exclude.duplicate()
	if shooter is CollisionObject3D:
		b.exclude.append((shooter as CollisionObject3D).get_rid())

	var result: Dictionary = {
		"bullet_id": b.id,
		"mode": "hitscan",
		"hits": b.hits,
		"impacts": b.impacts,
		"stopped": false,
	}
	var hitscan_end: Vector3 = origin + dir * HITSCAN_RANGE
	var stopped: bool = _trace_segment(b, origin, hitscan_end)
	if stopped:
		result["stopped"] = true
		return result

	# Hand the round over to the projectile simulation at the 25 m mark, with the
	# drop/velocity it would have accumulated during the first 25 m of flight.
	var t0: float = HITSCAN_RANGE / MUZZLE_VELOCITY
	b.is_projectile = true
	b.age = t0
	b.pos = hitscan_end + Vector3.DOWN * (0.5 * GRAVITY * t0 * t0)
	b.vel = (dir * MUZZLE_VELOCITY + Vector3.DOWN * GRAVITY * t0) * exp(-DRAG * t0)
	b.traveled = HITSCAN_RANGE
	if show_tracers:
		b.tracer = _acquire_tracer()
		_update_tracer(b)
	_bullets.append(b)
	result["mode"] = "projectile"
	return result


## Launches a projectile whose per-frame sweep is handled by the caller (e.g. the
## player's own hit logic). segment_cb(from, to) -> bool stopped; done_cb() on retire.
func launch_custom(start_pos: Vector3, direction: Vector3, already_traveled: float,
		max_range: float, segment_cb: Callable, done_cb: Callable = Callable(),
		tracer_color: Color = Color(-1, 0, 0)) -> int:
	var dir: Vector3 = direction.normalized()
	var b := Bullet.new()
	b.id = _next_id
	_next_id += 1
	b.is_projectile = true
	var t0: float = already_traveled / MUZZLE_VELOCITY
	b.age = t0
	b.pos = start_pos + Vector3.DOWN * (0.5 * GRAVITY * t0 * t0)
	b.vel = (dir * MUZZLE_VELOCITY + Vector3.DOWN * GRAVITY * t0) * exp(-DRAG * t0)
	b.traveled = already_traveled
	b.max_range = max_range
	b.segment_cb = segment_cb
	b.done_cb = done_cb
	if show_tracers and is_inside_tree():
		b.tracer = _acquire_tracer()
		if b.tracer != null and tracer_color.r >= 0.0:
			b.tracer.material_override = _tinted_tracer_material(tracer_color)
		_update_tracer(b)
	_bullets.append(b)
	return b.id


func active_projectile_count() -> int:
	return _bullets.size()


# ----------------------------------------------------------------- simulation

func _physics_process(delta: float) -> void:
	for i in range(_bullets.size() - 1, -1, -1):
		var b: Bullet = _bullets[i]
		var new_vel: Vector3 = (b.vel + Vector3.DOWN * GRAVITY * delta) * exp(-DRAG * delta)
		var next_pos: Vector3 = b.pos + (b.vel + new_vel) * 0.5 * delta
		var stopped: bool = false
		if b.segment_cb.is_valid():
			stopped = bool(b.segment_cb.call(b.pos, next_pos))
			b.traveled += b.pos.distance_to(next_pos)
		elif b.segment_cb.get_object_id() != 0:
			stopped = true  # owner freed mid-flight
		else:
			stopped = _trace_segment(b, b.pos, next_pos)
		b.pos = next_pos
		b.vel = new_vel
		b.age += delta
		if b.tracer != null:
			_update_tracer(b)
		if stopped or b.age > MAX_LIFETIME or b.traveled > b.max_range:
			_retire(i)


func _retire(index: int) -> void:
	var b: Bullet = _bullets[index]
	_bullets.remove_at(index)
	if b.tracer != null:
		b.tracer.visible = false
		b.tracer.material_override = null
		b.tracer = null
	if b.done_cb.is_valid():
		b.done_cb.call()
	projectile_finished.emit(b.id, b.hits)


## Sweeps one segment. Handles hitboxes, penetrable and solid surfaces.
## Returns true when the bullet is stopped.
func _trace_segment(b: Bullet, from: Vector3, to: Vector3) -> bool:
	var world: World3D = get_world_3d()
	if world == null:
		return true
	var space: PhysicsDirectSpaceState3D = world.direct_space_state
	var dir: Vector3 = (to - from).normalized()
	var cur: Vector3 = from
	var local_ex: Array[RID] = b.exclude.duplicate()
	for _guard in 16:
		if (to - cur).dot(dir) <= 0.0:
			return false
		var q := PhysicsRayQueryParameters3D.create(cur, to, collision_mask, local_ex)
		q.collide_with_areas = true
		q.collide_with_bodies = true
		var hit: Dictionary = space.intersect_ray(q)
		if hit.is_empty():
			b.traveled += cur.distance_to(to)
			return false
		var point: Vector3 = hit["position"]
		var normal: Vector3 = hit["normal"]
		var rid: RID = hit["rid"]
		var collider: Object = hit["collider"]
		var dist_here: float = b.traveled + cur.distance_to(point)

		if collider is HitboxComponent:
			b.traveled = dist_here
			_register_flesh_hit(b, collider as HitboxComponent, point, normal, dir, dist_here)
			return true
		if collider is Area3D:
			# Trigger volumes etc. never stop bullets.
			local_ex.append(rid)
			continue

		b.traveled = dist_here
		var resistance: float = _resistance_of(collider)
		if b.pen > resistance:
			var exit_hit: Dictionary = _find_exit(space, point, dir, rid)
			if not exit_hit.is_empty():
				var exit_pos: Vector3 = exit_hit["position"]
				var exit_normal: Vector3 = exit_hit["normal"]
				_spawn_impact(b, point, normal, collider, resistance, false)
				_spawn_impact(b, exit_pos, exit_normal, collider, resistance, true)
				b.damage *= WALLBANG_DAMAGE_MULT
				b.pen -= resistance
				b.wallbang = true
				b.penetrations += 1
				b.traveled += point.distance_to(exit_pos)
				cur = exit_pos + dir * 0.002
				continue
		_spawn_impact(b, point, normal, collider, resistance, false)
		return true
	return true


func _register_flesh_hit(b: Bullet, hb: HitboxComponent, point: Vector3, normal: Vector3,
		dir: Vector3, distance: float) -> void:
	var falloff: float = damage_falloff(distance)
	var r: Dictionary = hb.apply_ballistic_hit(b.damage * falloff, point, normal, dir, b.wallbang, b.headshot_mult)
	r["hitbox"] = hb
	r["health"] = hb.get_health_component()
	r["point"] = point
	r["normal"] = normal
	r["distance"] = distance
	r["falloff"] = falloff
	r["base_damage"] = b.base_damage
	r["wallbang"] = b.wallbang
	r["penetrations"] = b.penetrations
	r["mode"] = "projectile" if b.is_projectile else "hitscan"
	r["shooter"] = b.shooter
	r["bullet_id"] = b.id
	b.hits.append(r)
	hit_registered.emit(r)


func _resistance_of(collider: Object) -> float:
	return resistance_of(collider, default_resistance)


## Penetration resistance of a collider: explicit meta, else inferred from the game's
## "surface"/"penetrable" metas (wood 0.25, metal 0.65, everything else concrete-like).
static func resistance_of(collider: Object, fallback: float = 10.0) -> float:
	if collider == null:
		return fallback
	if collider.has_meta(META_RESISTANCE):
		var v: float = float(collider.get_meta(META_RESISTANCE))
		return v
	if bool(collider.get_meta(&"penetrable", false)):
		return RESISTANCE_WOOD
	if collider.has_meta(&"surface"):
		match String(collider.get_meta(&"surface")):
			"wood":
				return RESISTANCE_WOOD
			"metal":
				return RESISTANCE_SHEET_METAL
			"concrete", "stone", "brick", "tile", "plaster":
				return RESISTANCE_CONCRETE
	return fallback


## Static exit search usable by other shooters (e.g. the player's _fire_ray).
static func find_exit(space: PhysicsDirectSpaceState3D, entry: Vector3, dir: Vector3, rid: RID,
		mask: int, depth: float = 0.6) -> Dictionary:
	var far: Vector3 = entry + dir * depth
	var back_to: Vector3 = entry + dir * 0.001
	var ex: Array[RID] = []
	for _i in 6:
		var q := PhysicsRayQueryParameters3D.create(far, back_to, mask, ex)
		q.collide_with_areas = false
		var h: Dictionary = space.intersect_ray(q)
		if h.is_empty():
			return {}
		var hr: RID = h["rid"]
		if hr == rid:
			return h
		ex.append(hr)
	return {}


## Reverse cast from behind the surface back toward the entry point to find
## where the round leaves the same collider.
func _find_exit(space: PhysicsDirectSpaceState3D, entry: Vector3, dir: Vector3, rid: RID) -> Dictionary:
	return find_exit(space, entry, dir, rid, collision_mask, max_penetration_depth)


# ----------------------------------------------------------------- visuals

func _build_pools() -> void:
	var tracer_mat := StandardMaterial3D.new()
	tracer_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	tracer_mat.albedo_color = Color(1.0, 0.86, 0.55)
	tracer_mat.emission_enabled = true
	tracer_mat.emission = Color(1.0, 0.7, 0.35)
	tracer_mat.emission_energy_multiplier = 4.0
	var tracer_mesh := BoxMesh.new()
	tracer_mesh.size = Vector3(0.018, 0.018, 3.5)
	tracer_mesh.material = tracer_mat
	for i in tracer_pool_size:
		var t := MeshInstance3D.new()
		t.name = "Tracer%d" % i
		t.mesh = tracer_mesh
		t.top_level = true
		t.visible = false
		t.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(t)
		_tracers.append(t)

	_hole_tex = _make_hole_texture()
	for i in decal_pool_size:
		var d := Decal.new()
		d.name = "Hole%d" % i
		d.texture_albedo = _hole_tex
		d.top_level = true
		d.visible = false
		d.cull_mask = 1
		add_child(d)
		_decals.append(d)

	_dust_mat = _make_particle_material(Color(0.62, 0.56, 0.48), 1.2, 3.2, 4.0)
	_spark_mat = _make_particle_material(Color(1.0, 0.72, 0.3), 4.0, 9.0, 9.8)
	_dust_mesh = _make_particle_mesh(Color(0.6, 0.55, 0.48, 0.75), 0.06, false)
	_spark_mesh = _make_particle_mesh(Color(1.0, 0.75, 0.35), 0.018, true)
	for i in particle_pool_size:
		var p := GPUParticles3D.new()
		p.name = "ImpactFX%d" % i
		p.one_shot = true
		p.emitting = false
		p.amount = 14
		p.lifetime = 0.55
		p.explosiveness = 1.0
		p.top_level = true
		p.local_coords = false
		p.process_material = _dust_mat
		p.draw_pass_1 = _dust_mesh
		p.visibility_aabb = AABB(Vector3(-2, -2, -2), Vector3(4, 4, 4))
		add_child(p)
		_particles.append(p)


var _tint_cache: Dictionary = {}


func _tinted_tracer_material(col: Color) -> StandardMaterial3D:
	var key: String = col.to_html()
	if _tint_cache.has(key):
		return _tint_cache[key] as StandardMaterial3D
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = col
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = 4.0
	_tint_cache[key] = m
	return m


func _acquire_tracer() -> MeshInstance3D:
	if _tracers.is_empty():
		return null
	var t: MeshInstance3D = _tracers[_tracer_idx]
	_tracer_idx = (_tracer_idx + 1) % _tracers.size()
	# If a live bullet still owns it, steal it.
	for b in _bullets:
		if b.tracer == t:
			b.tracer = null
	t.visible = true
	return t


func _update_tracer(b: Bullet) -> void:
	var t: MeshInstance3D = b.tracer
	if t == null or b.vel.length_squared() < 1.0:
		return
	var d: Vector3 = b.vel.normalized()
	var up: Vector3 = Vector3.UP if absf(d.y) < 0.98 else Vector3.RIGHT
	var bas := Basis.looking_at(d, up)
	t.global_transform = Transform3D(bas, b.pos - d * 1.75)


func _spawn_impact(b: Bullet, point: Vector3, normal: Vector3, collider: Object,
		resistance: float, is_exit: bool) -> void:
	b.impacts.append({"point": point, "normal": normal, "collider": collider, "exit": is_exit})
	surface_impact.emit(point, normal, collider, is_exit)
	if not is_inside_tree():
		return
	var bas: Basis = _basis_from_normal(normal)

	if not _decals.is_empty():
		var d: Decal = _decals[_decal_idx]
		_decal_idx = (_decal_idx + 1) % _decals.size()
		var s: float = 0.16 if is_exit else 0.11
		d.size = Vector3(s, 0.2, s)
		d.modulate = Color(0.85, 0.78, 0.7) if is_exit else Color(1, 1, 1)
		d.global_transform = Transform3D(bas, point)
		d.visible = true

	if not _particles.is_empty():
		var p: GPUParticles3D = _particles[_particle_idx]
		_particle_idx = (_particle_idx + 1) % _particles.size()
		var metal: bool = resistance >= 0.4 and resistance < 0.9
		p.process_material = _spark_mat if metal else _dust_mat
		p.draw_pass_1 = _spark_mesh if metal else _dust_mesh
		p.lifetime = 0.3 if metal else 0.6
		p.global_transform = Transform3D(bas, point + normal * 0.01)
		p.restart()
		p.emitting = true


func _basis_from_normal(n: Vector3) -> Basis:
	var y: Vector3 = n.normalized()
	if y.length_squared() < 0.0001:
		y = Vector3.UP
	var helper: Vector3 = Vector3.FORWARD if absf(y.dot(Vector3.FORWARD)) < 0.95 else Vector3.RIGHT
	var x: Vector3 = helper.cross(y).normalized()
	var z: Vector3 = x.cross(y).normalized()
	var bas := Basis(x, y, z)
	return bas.rotated(y, randf() * TAU)


func _make_particle_material(col: Color, v_min: float, v_max: float, grav: float) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 38.0
	m.initial_velocity_min = v_min
	m.initial_velocity_max = v_max
	m.gravity = Vector3(0, -grav, 0)
	m.damping_min = 1.0
	m.damping_max = 3.0
	m.scale_min = 0.6
	m.scale_max = 1.4
	m.color = col
	return m


func _make_particle_mesh(col: Color, quad_size: float, emissive: bool) -> QuadMesh:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = col
	if emissive:
		mat.emission_enabled = true
		mat.emission = col
		mat.emission_energy_multiplier = 6.0
	var q := QuadMesh.new()
	q.size = Vector2(quad_size, quad_size * (3.0 if emissive else 1.0))
	q.material = mat
	return q


## Procedural bullet-hole: dark core, scorched ring, a few jagged cracks.
func _make_hole_texture() -> ImageTexture:
	var res: int = 64
	var img := Image.create(res, res, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7331
	var crack_angles: Array[float] = []
	for _i in 5:
		crack_angles.append(rng.randf() * TAU)
	var c: float = (res - 1) * 0.5
	for y in res:
		for x in res:
			var dx: float = (x - c) / c
			var dy: float = (y - c) / c
			var r: float = sqrt(dx * dx + dy * dy)
			var ang: float = atan2(dy, dx)
			var a: float = 0.0
			var shade: float = 0.0
			if r < 0.22:
				a = 1.0
				shade = 0.03
			elif r < 0.5:
				var t: float = (r - 0.22) / 0.28
				a = lerpf(0.9, 0.0, t)
				shade = lerpf(0.08, 0.25, t)
			for ca in crack_angles:
				var da: float = absf(wrapf(ang - ca, -PI, PI))
				if da < 0.06 * (1.0 - r) and r < 0.85:
					a = maxf(a, 0.8 * (1.0 - r))
					shade = 0.06
			img.set_pixel(x, y, Color(shade, shade * 0.95, shade * 0.9, a))
	return ImageTexture.create_from_image(img)

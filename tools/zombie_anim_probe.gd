extends SceneTree
# Headless probe for the zombie animation system.
#
#   godot --headless --path . -s tools/zombie_anim_probe.gd
#
# 1. samples every authored clip and asserts the poses are finite and unit
# 2. drives real zombie models through every animation state and asserts no
#    NaN / non-unit transforms and that the pose actually moves
# 3. checks the per-bone hitboxes still follow the pose (head vs torso)

const ZombieRigScript := preload("res://scripts/enemies/zombie_rig.gd")
const SkinRigAdapterScript := preload("res://scripts/enemies/skin_rig_adapter.gd")
const HitboxRigScript := preload("res://scripts/core/hitbox_rig.gd")
const RagdollScript := preload("res://scripts/enemies/ragdoll.gd")
const Anim := preload("res://scripts/enemies/zombie_anim.gd")
# hound_enemy.gd references the Net autoload, which is not registered yet when
# this script is preloaded by --script, so it is loaded lazily instead.
const HOUND_PATH := "res://scripts/enemies/hound_enemy.gd"

const MODELS := [
	"res://assets/models/zombie_walker_v2.glb",
	"res://assets/models/zombie_runner_v2.glb",
	"res://assets/models/zombie_soldier_v2.glb",
	"res://assets/models/zombie_bloater.glb",
]
const DT := 1.0 / 60.0

var _errors: int = 0
var _frames: int = 0
var _worst_unit: float = 0.0


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	print("=== zombie animation probe ===")
	# A script that failed to compile still loads as a resource, so check every
	# dependency up front instead of letting it blow up halfway through.
	for s in [ZombieRigScript, SkinRigAdapterScript, HitboxRigScript, RagdollScript, Anim]:
		if not s.can_instantiate():
			_fail("script did not compile: %s" % s.resource_path)
	if _errors > 0:
		print("=== FAIL: %d errors, %d rig frames ===" % [_errors, _frames])
		quit(1)
		return
	if not Anim.ensure_loaded():
		push_error("clip library failed to load")
		quit(1)
		return
	var names := Anim.clip_names()
	names.sort()
	print("clips (%d): %s" % [names.size(), ", ".join(names)])

	var buf := PackedFloat32Array()
	buf.resize(Anim.POSE_SIZE)
	for n in names:
		var c = Anim.clip(n)
		var steps := maxi(2, int(c.length * 30.0))
		for s in steps + 1:
			var tt: float = c.length * float(s) / float(steps)
			Anim.sample(c, tt, buf)
			if not _pose_ok(buf):
				_fail("clip %s produced a bad pose at %.3fs" % [n, tt])
				break
	print("clip sampling: ok (worst |q|-1 = %s)" % str(_worst_unit))

	for path in MODELS:
		if not ResourceLoader.exists(path):
			print("skip (missing): ", path)
			continue
		await _drive(path)

	await _hitbox_test()
	await _sync_test()
	await _ragdoll_test()
	await _hound_test()

	print("=== %s: %d errors, %d rig frames ===" % ["PASS" if _errors == 0 else "FAIL", _errors, _frames])
	quit(0 if _errors == 0 else 1)


# --- clip + rig checks ---------------------------------------------------------
func _pose_ok(p: PackedFloat32Array) -> bool:
	for j in Anim.J:
		var o := j * 4
		var x := p[o]
		var y := p[o + 1]
		var z := p[o + 2]
		var w := p[o + 3]
		if is_nan(x) or is_nan(y) or is_nan(z) or is_nan(w) or is_inf(x) or is_inf(y) or is_inf(z) or is_inf(w):
			return false
		var e := absf(sqrt(x * x + y * y + z * z + w * w) - 1.0)
		_worst_unit = maxf(_worst_unit, e)
		if e > 0.002:
			return false
	for k in range(Anim.OFF_HIPS, Anim.POSE_SIZE):
		if is_nan(p[k]) or is_inf(p[k]):
			return false
	return true


func _check_nodes(rig, tag: String) -> void:
	for j in rig.nodes:
		var n: Node3D = rig.nodes[j]
		if not is_instance_valid(n):
			_fail("%s: joint %s is invalid" % [tag, j])
			return
		var q := n.quaternion
		if is_nan(q.x) or is_nan(q.y) or is_nan(q.z) or is_nan(q.w):
			_fail("%s: joint %s quaternion is NaN" % [tag, j])
			return
		var e := absf(sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w) - 1.0)
		_worst_unit = maxf(_worst_unit, e)
		if e > 0.002:
			_fail("%s: joint %s quaternion is not unit (%.5f)" % [tag, j, e])
			return
		var p := n.position
		if is_nan(p.x) or is_nan(p.y) or is_nan(p.z):
			_fail("%s: joint %s position is NaN" % [tag, j])
			return
		if not n.is_inside_tree():
			return
		var g := n.global_transform
		if is_nan(g.origin.x) or is_nan(g.origin.y) or is_nan(g.origin.z):
			_fail("%s: joint %s global origin is NaN" % [tag, j])
			return
	_frames += 1


func _step(rig, mode: String, speed: float, count: int, extra: Dictionary) -> Dictionary:
	var steps := 0
	var head_first := Vector3.ZERO
	var head_max := 0.0
	var first := true
	for i in count:
		var e := extra.duplicate()
		if not e.has("vel"):
			e["vel"] = Vector3(0.0, 0.0, -speed)
		if rig.update(DT, mode, speed, e):
			steps += 1
		_check_nodes(rig, "%s/%s" % [mode, str(rig.last_mode)])
		var hp: Vector3 = (rig.nodes["Head"] as Node3D).global_position
		if first:
			head_first = hp
			first = false
		head_max = maxf(head_max, head_first.distance_to(hp))
	return {"footsteps": steps, "head_travel": head_max}


func _drive(path: String) -> void:
	var packed: PackedScene = load(path)
	var inst := packed.instantiate()
	var holder := Node3D.new()
	root.add_child(holder)
	holder.add_child(inst)
	var proxies = SkinRigAdapterScript.attach(inst)
	var rig = ZombieRigScript.new()
	if not rig.bind(proxies if proxies else inst):
		_fail("%s: rig.bind failed" % path)
		holder.queue_free()
		return
	print("-- %s joints=%d leg=%.3f (ref %.3f) clips=%s" % [path.get_file(), rig.nodes.size(), rig.leg_len, Anim.ref_leg_len, str(rig._use_clips)])
	if not rig._use_clips:
		_fail("%s: rig is on the procedural fallback" % path)
		holder.queue_free()
		return

	var look := {"look_local": Vector3(0.3, 1.4, -3.0), "reach_w": 0.0}
	var r := _step(rig, "idle", 0.0, 60, look)
	print("   idle        footsteps=%d head_travel=%.3f" % [r["footsteps"], r["head_travel"]])
	for spd in [0.6, 1.2, 2.0, 2.8, 4.0, 5.6]:
		r = _step(rig, "walk" if spd < 3.9 else "run", spd, 90, look)
		print("   speed %4.1f  footsteps=%d head_travel=%.3f cycle=%.3fs" % [spd, r["footsteps"], r["head_travel"], rig._cycle_len])
		if spd >= 1.2 and r["footsteps"] < 1:
			_fail("%s: no footstep at %.1f m/s" % [path, spd])

	_step(rig, "idle", 0.0, 40, look)
	for k in 3:
		rig.start_attack(0.8)
		rig.attack_kind = k
		rig._attack_clip = rig._attacks[k]
		r = _step(rig, "walk", 1.5, 60, {"look_local": Vector3(0.2, 1.3, -1.4), "reach_w": 0.7})
		print("   attack %d    head_travel=%.3f" % [k, r["head_travel"]])
		if r["head_travel"] < 0.02:
			_fail("%s: attack %d did not move the head" % [path, k])

	for region in ["head", "arm_l", "arm_r", "leg_l", "leg_r", "torso"]:
		rig.hit(1.4, Vector3(0.7, 0.0, 1.0), region)
		var st0: float = rig.stagger
		r = _step(rig, "walk", 1.5, 45, look)
		print("   hit %-7s head_travel=%.3f stagger=%.2f->%.2f" % [region, r["head_travel"], st0, rig.stagger])

	r = _step(rig, "stunned", 0.0, 90, {})
	print("   stunned     head_travel=%.3f" % r["head_travel"])
	r = _step(rig, "climb", 1.0, 90, {})
	print("   climb       head_travel=%.3f" % r["head_travel"])
	r = _step(rig, "crawl", 0.8, 90, {})
	print("   crawl       head_travel=%.3f" % r["head_travel"])
	r = _step(rig, "rise", 0.0, 160, {})
	print("   rise        head_travel=%.3f" % r["head_travel"])
	_step(rig, "idle", 0.0, 30, look)
	for kind in ["back", "forward", "crumple"]:
		rig.set_dead_pose(kind)
		r = _step(rig, "dead", 0.0, 120, {})
		print("   dead %-7s head_travel=%.3f" % [kind, r["head_travel"]])

	# render-frame extrapolation must not break anything
	_step(rig, "walk", 2.0, 30, look)
	for i in 30:
		rig.advance(1.0 / 144.0)
		_check_nodes(rig, "advance")
	_foot_test(rig, path.get_file())
	holder.queue_free()
	await process_frame


# The zombie root is moved by the game, so a planted foot has to travel
# backwards in model space at exactly the body speed; anything slower is the
# foot dragging along the ground. The ankle also has to stay above y=0 or the
# foot mesh is inside the floor.
func _foot_test(rig, tag: String) -> void:
	var feet: Array = [rig.nodes["FootL"], rig.nodes["FootR"]]
	var as_is := _foot_run(rig, feet)
	print("   feet        stride_mult=%.2f stance=%d worst slide=%.4f m/frame worst sink=%.3f m"
		% [rig.stride_mult, as_is["stance"], as_is["slide"], as_is["sink"]])
	for spd in as_is["per_speed"]:
		print("      %4.1f m/s  mean foot speed=%.2f  worst slide=%.4f" % [spd[0], spd[1], spd[2]])
	if as_is["sink"] > 0.03:
		_fail("%s: a foot went %.3f m below the floor" % [tag, as_is["sink"]])
	# stride_mult only scales the gait cycle in time, so it is exactly the
	# amount by which the feet fail to keep up with the body.
	var mult: float = rig.stride_mult
	rig.stride_mult = 1.0
	var fixed := _foot_run(rig, feet)
	rig.stride_mult = mult
	print("   feet        stride_mult=1.00 (same run) worst slide=%.4f m/frame" % fixed["slide"])
	for spd in fixed["per_speed"]:
		print("      %4.1f m/s  mean foot speed=%.2f  worst slide=%.4f" % [spd[0], spd[1], spd[2]])


func _foot_run(rig, feet: Array) -> Dictionary:
	var worst_sink := 0.0
	var worst_slide := 0.0
	var stance := 0
	var per_speed: Array = []
	for spd in [1.2, 2.8, 4.0, 5.6]:
		rig._state = ""
		var mode := "walk" if spd < 3.9 else "run"
		var prev_z := [0.0, 0.0]
		var prev_c := [0.0, 0.0]
		var spd_slide := 0.0
		var spd_sum := 0.0
		var spd_n := 0
		for i in 150:
			rig.update(DT, mode, spd, {"vel": Vector3(0.0, 0.0, -spd)})
			for f in 2:
				var c: float = rig._pose_cur[ZombieRigScript.OFF_CONTACT[f]]
				var p: Vector3 = (feet[f] as Node3D).global_position
				worst_sink = maxf(worst_sink, -p.y)
				if i > 20 and c >= 0.5 and prev_c[f] >= 0.5:
					var dz: float = p.z - prev_z[f]
					spd_slide = maxf(spd_slide, absf(dz - spd * DT))
					spd_sum += dz / DT
					spd_n += 1
					stance += 1
				prev_z[f] = p.z
				prev_c[f] = c
		worst_slide = maxf(worst_slide, spd_slide)
		per_speed.append([spd, spd_sum / maxf(1.0, float(spd_n)), spd_slide])
	return {"sink": worst_sink, "slide": worst_slide, "stance": stance, "per_speed": per_speed}


# The adapter throttles distant zombies. Prove what it actually does: count the
# frames on which the Skeleton3D pose changed, at three camera distances.
func _sync_test() -> void:
	print("-- pose sync test")
	var packed: PackedScene = load(MODELS[0])
	var inst := packed.instantiate()
	var holder := Node3D.new()
	root.add_child(holder)
	holder.add_child(inst)
	var proxies = SkinRigAdapterScript.attach(inst)
	var rig = ZombieRigScript.new()
	if not rig.bind(proxies if proxies else inst):
		_fail("sync test: bind failed")
		return
	var adapter: Node = null
	for n in holder.find_children("*", "", true, false):
		if n.get_script() == SkinRigAdapterScript:
			adapter = n
			break
	if adapter == null:
		_fail("sync test: adapter node not found")
		return
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.current = true
	for d in [5.0, 45.0, 70.0]:
		cam.global_position = Vector3(0.0, 1.4, -d)
		var prev := Quaternion.IDENTITY
		var changed := 0
		var frames := 60
		for i in frames:
			rig.update(DT, "walk", 2.0, {"vel": Vector3(0.0, 0.0, -2.0)})
			await process_frame
			var q: Quaternion = (adapter as SkinRigAdapter).skel.get_bone_pose_rotation(0)
			if i > 0 and not q.is_equal_approx(prev):
				changed += 1
			prev = q
		var expect := 59 if d < 40.0 else (30 if d < 60.0 else 20)
		print("   camera %4.0f m: skeleton pose changed on %d/%d frames (expected ~%d)" % [d, changed, frames - 1, expect])
		if d < 40.0 and changed < 59:
			_fail("near camera: pose only updated on %d of %d frames" % [changed, frames - 1])
	holder.queue_free()
	await process_frame


# --- hitboxes ------------------------------------------------------------------
func _ray_zone(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> String:
	var q := PhysicsRayQueryParameters3D.create(from, to, HitboxRigScript.HITBOX_LAYER)
	q.collide_with_areas = true
	q.collide_with_bodies = false
	var res := space.intersect_ray(q)
	if res.is_empty():
		return "<miss>"
	var a: Object = res["collider"]
	return String(a.get_meta("hit_zone", "?")) if a else "?"


func _hitbox_test() -> void:
	print("-- hitbox follow test")
	var packed: PackedScene = load(MODELS[0])
	var inst := packed.instantiate()
	var body := CharacterBody3D.new()
	root.add_child(body)
	body.add_child(inst)
	var proxies = SkinRigAdapterScript.attach(inst)
	var rig = ZombieRigScript.new()
	if not rig.bind(proxies if proxies else inst):
		_fail("hitbox test: bind failed")
		return
	var areas: Array = HitboxRigScript.attach_humanoid(body, rig.nodes, false)
	print("   hurtboxes attached: %d" % areas.size())
	for i in 40:
		rig.update(DT, "idle", 0.0, {})
	await physics_frame
	await physics_frame
	var space := body.get_world_3d().direct_space_state
	var head_node: Node3D = rig.nodes["Head"]
	var head0 := head_node.global_position
	var z_head := _ray_zone(space, head0 + Vector3(0.0, 0.12, -3.0), head0 + Vector3(0.0, 0.12, 3.0))
	var chest_node: Node3D = rig.nodes["Chest"]
	var chest0 := chest_node.global_position
	var z_chest := _ray_zone(space, chest0 + Vector3(0.0, 0.10, -3.0), chest0 + Vector3(0.0, 0.10, 3.0))
	print("   idle   head zone=%s  chest zone=%s" % [z_head, z_chest])
	if z_head != "head":
		_fail("head ray did not hit the head hurtbox (got %s)" % z_head)
	if z_chest != "torso":
		_fail("chest ray did not hit the torso hurtbox (got %s)" % z_chest)

	# Walk for a while: the hurtboxes must travel with the animated joints.
	for i in 70:
		rig.update(DT, "walk", 2.4, {"vel": Vector3(0.0, 0.0, -2.4)})
	await physics_frame
	await physics_frame
	var head1 := head_node.global_position
	var moved := head0.distance_to(head1)
	print("   walk   head hurtbox moved %.3f m" % moved)
	if moved < 0.03:
		_fail("head hurtbox did not follow the walk pose (moved %.3f)" % moved)
	var z_head2 := _ray_zone(space, head1 + Vector3(0.0, 0.12, -3.0), head1 + Vector3(0.0, 0.12, 3.0))
	print("   walk   head zone at the new head position=%s" % z_head2)
	if z_head2 != "head":
		_fail("head ray missed after the pose changed (got %s)" % z_head2)
	body.queue_free()
	await process_frame


func _ragdoll_test() -> void:
	print("-- ragdoll hand-off test")
	var packed: PackedScene = load(MODELS[0])
	var inst := packed.instantiate()
	var body := CharacterBody3D.new()
	root.add_child(body)
	body.add_child(inst)
	var proxies = SkinRigAdapterScript.attach(inst)
	var rig = ZombieRigScript.new()
	if not rig.bind(proxies if proxies else inst):
		_fail("ragdoll test: bind failed")
		return
	for i in 60:
		rig.update(DT, "run", 4.0, {"vel": Vector3(0.0, 0.0, -4.0)})
	await physics_frame
	var rd = RagdollScript.new()
	root.add_child(rd)
	var ok: bool = rd.build(rig.nodes, body.global_basis, 1.0, Vector3(0.0, 0.0, -3.0),
		body.global_position + Vector3(0.0, 1.3, 0.0), Vector3(0.0, 2.0, 6.0))
	print("   build ok=%s bodies=%d" % [str(ok), rd.bodies.size()])
	if not ok or rd.bodies.is_empty():
		_fail("ragdoll did not build from the posed rig")
		return
	var p0 := Vector3.ZERO
	var first := true
	for b in rd.bodies:
		var rb := rd.bodies[b] as RigidBody3D
		if rb == null:
			_fail("ragdoll body %s is not a RigidBody3D" % b)
			return
		if first:
			p0 = rb.global_position
			first = false
	var moved := 0.0
	for i in 40:
		await physics_frame
	var b0: RigidBody3D = rd.bodies.values()[0]
	moved = p0.distance_to(b0.global_position)
	print("   first body moved %.3f m over 40 physics frames" % moved)
	if moved < 0.02:
		_fail("ragdoll bodies did not move")
	for b in rd.bodies:
		var rb := rd.bodies[b] as RigidBody3D
		var g := rb.global_transform
		if is_nan(g.origin.x) or is_nan(g.origin.y) or is_nan(g.origin.z):
			_fail("ragdoll body %s went NaN" % b)
			return
	rd.queue_free()
	body.queue_free()
	await process_frame


func _hound_test() -> void:
	print("-- hound gallop test")
	var hs: GDScript = ResourceLoader.load(HOUND_PATH, "", ResourceLoader.CACHE_MODE_REPLACE)
	if hs == null or not hs.can_instantiate():
		_fail("hound_enemy.gd did not compile")
		return
	var h = hs.new()
	root.add_child(h)
	h.set_physics_process(false)
	h.setup_hound(1)
	await process_frame
	if h._legs.is_empty():
		_fail("hound leg geometry was not built")
		h.queue_free()
		return
	# Skip the materialise tween so the paws are measured at full size.
	h.visual_root.scale = Vector3.ONE * h.model_scale
	print("   legs built: %d  l1=%.3f l2=%.3f paw_h=%.3f" % [h._legs.size(), h._legs[0]["l1"], h._legs[0]["l2"], h._legs[0]["paw_h"]])
	var worst_slip := 0.0
	var worst_sink := 0.0
	var min_y := 99.0
	var max_y := -99.0
	var prev: Array[Vector3] = []
	var prev_contact: Array[float] = []
	var stance_frames := 0
	var expect := 7.0 * DT
	for i in 240:
		h._animate_hound(DT, 7.0, false)
		for li in h._legs.size():
			var leg: Dictionary = h._legs[li]
			var n: Node3D = leg["paw"]
			var q := n.quaternion
			if is_nan(q.x) or is_nan(q.y) or is_nan(q.z) or is_nan(q.w):
				_fail("hound paw quaternion is NaN")
				h.queue_free()
				return
			var gp := n.global_position
			if is_nan(gp.x) or is_nan(gp.y) or is_nan(gp.z):
				_fail("hound paw position is NaN")
				h.queue_free()
				return
			min_y = minf(min_y, gp.y)
			max_y = maxf(max_y, gp.y)
			# A planted paw must not slide: while it is on the ground it has to
			# travel backwards at exactly the body's speed. Only frames where
			# the paw was already planted are compared, the landing frame is
			# where the swing ends and is not a slide.
			var c := float(leg["contact"])
			if i > 30 and c > 0.5 and prev.size() == h._legs.size() and prev_contact[li] > 0.5:
				stance_frames += 1
				worst_slip = maxf(worst_slip, absf((gp.z - prev[li].z) - expect))
				worst_sink = maxf(worst_sink, absf(gp.y - float(leg["paw_h"]) * h.model_scale))
		prev.clear()
		prev_contact.clear()
		for leg in h._legs:
			prev.append((leg["paw"] as Node3D).global_position)
			prev_contact.append(float(leg["contact"]))
	print("   paw height range %.3f..%.3f m" % [min_y, max_y])
	print("   planted paws: %d stance frames, worst backward slip %.4f m/frame (body moves %.4f), worst height error %.4f m" % [stance_frames, worst_slip, expect, worst_sink])
	if min_y < -0.05 or max_y > 0.6:
		_fail("hound paws left the ground band (%.3f..%.3f)" % [min_y, max_y])
	if stance_frames == 0:
		_fail("no planted paws were observed")
	elif worst_slip > expect * 0.05:
		_fail("planted paws slide: %.4f m per frame against a %.4f m body step" % [worst_slip, expect])
	elif worst_sink > 0.02:
		_fail("planted paws leave the ground by %.4f m" % worst_sink)
	h.leap_t = 0.0
	for i in 40:
		h._animate_hound(DT, 0.0, false)
	h.leap_t = -1.0
	h.stun_timer = 1.0
	for i in 30:
		h._animate_hound(DT, 0.0, true)
	h.stun_timer = 0.0
	for i in 30:
		h._animate_hound(DT, 0.0, false)
	for nm in h.pv:
		var pn: Node3D = h.pv[nm]
		var pq := pn.quaternion
		if is_nan(pq.x) or is_nan(pq.y) or is_nan(pq.z) or is_nan(pq.w):
			_fail("hound pivot %s went NaN after the pose switch" % nm)
			h.queue_free()
			return
	print("   leap / stun / stalk poses ok")
	h.queue_free()
	await process_frame


func _fail(msg: String) -> void:
	_errors += 1
	print("   !! ", msg)

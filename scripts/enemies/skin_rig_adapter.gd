class_name SkinRigAdapter
extends Node
# Bridges skinned characters (one smooth mesh on a Skeleton3D) to the
# game's joint-based systems. It builds invisible "proxy" joint nodes that
# mirror the skeleton's rest pose (same names: Hips, Chest, ThighL...).
# Supports both legacy (-Z forward) rigs and Godot 4 SkeletonProfileHumanoid
# (+Z glTF forward, A-pose) rigs by aliasing bone names and converting the
# proxy tree to -Z forward character space.

const HUMANOID_BONE_ALIASES := {
	"LeftUpperArm": "UpperArmL",
	"LeftLowerArm": "ForearmL",
	"LeftHand": "HandL",
	"RightUpperArm": "UpperArmR",
	"RightLowerArm": "ForearmR",
	"RightHand": "HandR",
	"LeftUpperLeg": "ThighL",
	"LeftLowerLeg": "ShinL",
	"LeftFoot": "FootL",
	"RightUpperLeg": "ThighR",
	"RightLowerLeg": "ShinR",
	"RightFoot": "FootR",
}

var skel: Skeleton3D
var proxy_root: Node3D
var is_humanoid: bool = false
var _order: Array[int] = []
var _proxies: Array[Node3D] = []
var _rest: Array[Basis] = []
var _globals: Array[Transform3D] = []


# Returns the node to bind the rig to (the proxy root), or null when the
# model has no skeleton (old rigid models are used as before).
static func attach(model: Node) -> Node3D:
	var found := model.find_children("*", "Skeleton3D", true, false)
	if found.is_empty():
		return null
	var a := SkinRigAdapter.new()
	a.name = "SkinRigAdapter"
	a.process_priority = 100 # after the rig has posed the proxies
	a._setup(found[0] as Skeleton3D)
	model.add_child(a)
	return a.proxy_root


func _setup(s: Skeleton3D) -> void:
	skel = s
	is_humanoid = s.find_bone("LeftUpperLeg") >= 0
	var conv := Basis(Vector3(-1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, -1)) if is_humanoid else Basis.IDENTITY
	proxy_root = Node3D.new()
	proxy_root.name = "JointProxies"
	proxy_root.set_meta("is_humanoid", is_humanoid)
	s.get_parent().add_child(proxy_root)
	proxy_root.transform = s.transform * Transform3D(conv, Vector3.ZERO)
	var n := s.get_bone_count()
	_proxies.resize(n)
	_rest.resize(n)
	_globals.resize(n)
	var done: Array[bool] = []
	done.resize(n)
	done.fill(false)
	while _order.size() < n:
		for i in range(n):
			if done[i]:
				continue
			var par := s.get_bone_parent(i)
			if par >= 0 and not done[par]:
				continue
			var g := s.get_bone_global_rest(i)
			var bname := s.get_bone_name(i)
			var p := Node3D.new()
			p.name = String(HUMANOID_BONE_ALIASES.get(bname, bname)) if is_humanoid else bname
			var parent_node: Node3D = proxy_root if par < 0 else _proxies[par]
			var parent_origin := Vector3.ZERO if par < 0 else (conv * s.get_bone_global_rest(par).origin)
			parent_node.add_child(p)
			p.position = (conv * g.origin) - parent_origin
			_proxies[i] = p
			_rest[i] = conv * g.basis.orthonormalized()
			done[i] = true
			_order.append(i)


## Pose humanoid A-pose arms (and finger grip curl) onto held weapon, or zero legacy arms.
static func pose_tactical_arms(nodes: Dictionary, pitch: float = 0.0, sprinting: bool = false, reloading: bool = false, holo_scan_t: float = -1.0, low_ready: bool = false) -> void:
	var humanoid := false
	if nodes.has("Hips") and is_instance_valid(nodes["Hips"]):
		var cur: Node = (nodes["Hips"] as Node3D).get_parent()
		while cur != null:
			if cur.has_meta("is_humanoid"):
				humanoid = bool(cur.get_meta("is_humanoid"))
				break
			cur = cur.get_parent()
		if not humanoid and (nodes["Hips"] as Node3D).get_parent().name == "Root":
			humanoid = true

	if not humanoid:
		for arm_name in ["UpperArmR", "ForearmR", "HandR", "UpperArmL", "ForearmL", "HandL"]:
			if nodes.has(arm_name) and is_instance_valid(nodes[arm_name]):
				(nodes[arm_name] as Node3D).rotation = Vector3.ZERO
		return

	var targets: Dictionary
	if low_ready:
		targets = {
			"UpperArmR": Vector3(0.20, 0.28, -0.56),
			"ForearmR": Vector3(0.92, 0.42, 0.0),
			"HandR": Vector3(-0.10, 0.15, 0.0),
			"UpperArmL": Vector3(0.55, -0.42, 0.54),
			"ForearmL": Vector3(0.62, -0.42, 0.12),
			"HandL": Vector3(0.0, -0.15, 0.0),
		}
	else:
		var aim_p := clampf(pitch, -1.2, 1.2) * 0.65
		var sp_x := -0.24 if sprinting else 0.0
		var sp_y := 0.25 if sprinting else 0.0
		var rel_x := 0.24 if reloading else 0.0
		targets = {
			"UpperArmR": Vector3(0.46 + aim_p + sp_x, 0.34 + sp_y, -0.66),
			"ForearmR": Vector3(1.22 + rel_x, 0.28, 0.0),
			"HandR": Vector3(0.0, 0.0, 0.08),
			"UpperArmL": Vector3(1.06 + aim_p + sp_x - (0.22 if reloading else 0.0), -0.58 + sp_y * 0.6, 0.58),
			"ForearmL": Vector3(0.18 + rel_x * 1.1, -0.36, 0.08),
			"HandL": Vector3(0.0, 0.0, -0.06),
		}
	for arm_name in targets:
		if nodes.has(arm_name) and is_instance_valid(nodes[arm_name]):
			(nodes[arm_name] as Node3D).rotation = targets[arm_name]

	_pose_finger_grip(nodes.get("HandR") as Node3D, -1.0)
	_pose_finger_grip(nodes.get("HandL") as Node3D, 1.0)

	if holo_scan_t >= 0.0 and nodes.has("Head") and is_instance_valid(nodes["Head"]):
		var holo := (nodes["Head"] as Node3D).get_node_or_null("Mask_Holo_Bone") as Node3D
		if holo:
			holo.rotation = Vector3(sin(holo_scan_t * 1.7) * 0.025, sin(holo_scan_t * 0.9) * 0.035, 0.0)


static func _pose_finger_grip(hand: Node3D, side_sign: float) -> void:
	if hand == null or not is_instance_valid(hand):
		return
	var side_prefix := "Left" if side_sign > 0.0 else "Right"
	for fn in ["Index", "Middle", "Ring", "Little"]:
		var prox := hand.get_node_or_null("%s%sProximal" % [side_prefix, fn]) as Node3D
		if prox:
			prox.rotation = Vector3(0.0, 0.0, side_sign * 0.58)
			var mid := prox.get_node_or_null("%s%sIntermediate" % [side_prefix, fn]) as Node3D
			if mid:
				mid.rotation = Vector3(0.0, 0.0, side_sign * 0.68)
				var dist := mid.get_node_or_null("%s%sDistal" % [side_prefix, fn]) as Node3D
				if dist:
					dist.rotation = Vector3(0.0, 0.0, side_sign * 0.48)
	var t_meta := hand.get_node_or_null("%sThumbMetacarpal" % side_prefix) as Node3D
	if t_meta:
		t_meta.rotation = Vector3(-0.22, -side_sign * 0.68, side_sign * 0.42)
		var t_prox := t_meta.get_node_or_null("%sThumbProximal" % side_prefix) as Node3D
		if t_prox:
			t_prox.rotation = Vector3(-0.18, -side_sign * 0.32, side_sign * 0.48)


## Per-instance accent tint on the operator's MAT_Mask_Holo_Brow material (leaves Emoji Visor intact).
static func tint_operator_holo(root: Node, accent: Color) -> void:
	if root == null:
		return
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n := stack.pop_back() as Node
		for c in n.get_children():
			stack.append(c)
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for s_idx in mi.mesh.get_surface_count():
			var ov := mi.get_surface_override_material(s_idx)
			var base_mat := ov if ov != null else mi.mesh.surface_get_material(s_idx)
			if base_mat == null or base_mat.resource_name != "MAT_Mask_Holo_Brow":
				continue
			var std := (base_mat if ov != null else base_mat.duplicate()) as StandardMaterial3D
			if std == null:
				continue
			std.resource_name = "MAT_Mask_Holo_Brow"
			std.albedo_color = Color(accent.r, accent.g, accent.b, maxf(std.albedo_color.a, 0.65))
			std.emission_enabled = true
			std.emission = accent
			if ov == null:
				mi.set_surface_override_material(s_idx, std)


var _skip: int = 0
var _rig: Object = null
var _rig_checked: bool = false


func _process(delta: float) -> void:
	if not is_instance_valid(skel) or not skel.is_visible_in_tree():
		return # hidden (dead, sunk): nothing to draw
	if not _rig_checked:
		_rig_checked = true
		if proxy_root != null and proxy_root.has_meta("zombie_rig"):
			_rig = proxy_root.get_meta("zombie_rig")
	var cam := get_viewport().get_camera_3d()
	var d2 := 0.0
	var every := 1
	if cam:
		d2 = (skel.global_position - cam.global_position).length_squared()
		# Only genuinely distant zombies are throttled, and never below ~20 Hz.
		# Everything a player can actually watch is synced on every frame, so
		# nothing pops or skips.
		if d2 > 3600.0: # > 60 m
			every = 3
		elif d2 > 1600.0: # > 40 m
			every = 2
	if every > 1:
		_skip += 1
		if _skip < every:
			return
	_skip = 0
	# The rig poses the joints in physics steps (60/s). On faster displays
	# re-evaluate the pose at the current render time so the limbs stay smooth
	# instead of updating in visible 60 Hz steps.
	if delta < 0.0125 and d2 < 900.0 and _rig != null and is_instance_valid(_rig):
		_rig.advance(delta)
	sync_now()


## Copy the current proxy transforms onto the Skeleton3D immediately.
func sync_now() -> void:
	if not is_instance_valid(skel):
		return
	var inv := skel.global_transform.affine_inverse()
	for i in _order:
		var px := _proxies[i]
		if not is_instance_valid(px):
			continue
		var gp := inv * px.global_transform
		if not px.is_visible_in_tree():
			gp.basis = gp.basis.scaled(Vector3(0.001, 0.001, 0.001))
		var desired := Transform3D(gp.basis * _rest[i], gp.origin)
		_globals[i] = desired
		var par := skel.get_bone_parent(i)
		var local := desired if par < 0 else _globals[par].affine_inverse() * desired
		var sc := local.basis.get_scale()
		skel.set_bone_pose_position(i, local.origin)
		if sc.x > 0.0001 and sc.y > 0.0001 and sc.z > 0.0001:
			skel.set_bone_pose_rotation(i, local.basis.orthonormalized().get_rotation_quaternion())
		skel.set_bone_pose_scale(i, sc)

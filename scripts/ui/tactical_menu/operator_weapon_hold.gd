extends RefCounted
## Menu showcase weapon hold: places the world gun in a low-ready carry
## (stock in the right shoulder pocket, muzzle down and slightly across the
## body) and solves both arms onto it with two-bone IK on the SkinRigAdapter
## proxy joints: right palm on the pistol grip with the trigger finger along
## the frame, left palm under the handguard.
##
## Works on every operator skin (same humanoid proxy names) and every menu
## weapon: anchors are measured per world-gun model (gun space: muzzle -Z,
## up +Y, origin at the receiver).

# palm = palm-centre target for the hand; grip_dir = down the pistol grip;
# butt = rear of the stock (shoulder contact).
const ANCHORS := {
	"res://godot_characters/wpn_m4_rifle.glb": {
		"grip": Vector3(0.024, -0.060, 0.018), "grip_dir": Vector3(0.0, -1.0, 0.38),
		"support": Vector3(-0.004, 0.018, -0.285), "butt": Vector3(0.0, 0.010, 0.245)},
	"res://godot_characters/wpn_kriss_vector.glb": {
		"grip": Vector3(0.022, -0.050, -0.006), "grip_dir": Vector3(0.0, -1.0, 0.30),
		"support": Vector3(-0.004, -0.030, -0.215), "butt": Vector3(0.0, -0.030, 0.170)},
	"res://godot_characters/wpn_shotgun.glb": {
		"grip": Vector3(0.024, -0.055, 0.012), "grip_dir": Vector3(0.0, -1.0, 0.40),
		"support": Vector3(-0.004, 0.006, -0.250), "butt": Vector3(0.0, 0.0, 0.215)},
	"res://godot_characters/wpn_sniper_rifle.glb": {
		"grip": Vector3(0.022, -0.050, 0.110), "grip_dir": Vector3(0.0, -1.0, 0.35),
		"support": Vector3(-0.004, -0.030, -0.180), "butt": Vector3(0.0, 0.0, 0.370)},
}
const FALLBACK := "res://godot_characters/wpn_m4_rifle.glb"

const MUZZLE_DOWN := 0.60      # rad below horizontal
const MUZZLE_ACROSS := 0.26    # rad yawed toward the support side
const CANT := 0.16             # rad roll (top of the gun toward the body)

# Human stance layered on the rig's idle (local rotation offsets, rad):
# bladed torso (support shoulder leads), slight lean into the gun, head
# dipped toward the optic, support shoulder protracted, gun shoulder up.
const STANCE := {
	"Spine": Vector3(-0.04, -0.16, 0.0),
	"Chest": Vector3(-0.07, -0.16, 0.03),
	"Head": Vector3(-0.16, 0.20, 0.05),
}
const SHOULDER_L := Vector3(0.0, -0.22, -0.05)
const SHOULDER_R := Vector3(0.0, 0.10, 0.10)


## Call BEFORE the rig's update(): puts back the rig's own torso rotations so
## the stance offsets added in apply() never accumulate through its smoothing.
static func pre_update(nodes: Dictionary) -> void:
	for k in STANCE:
		var n := nodes.get(k) as Node3D
		if n != null and is_instance_valid(n) and n.has_meta("_hold_base"):
			n.rotation = n.get_meta("_hold_base") as Vector3


static func _stance(nodes: Dictionary, proxy_root: Node, t: float) -> void:
	var drift := Vector3(sin(t * 0.61) * 0.015, sin(t * 0.43 + 1.3) * 0.025, sin(t * 0.37) * 0.01)
	for k in STANCE:
		var n := nodes.get(k) as Node3D
		if n == null or not is_instance_valid(n):
			continue
		n.set_meta("_hold_base", n.rotation)
		var off: Vector3 = STANCE[k]
		if k == "Chest":
			off += Vector3(sin(t * 1.3) * 0.012, 0.0, 0.0) + drift * 0.5     # breathing + weight drift
		elif k == "Head":
			off += drift
		n.rotation = n.rotation + off
	var sl := proxy_root.find_child("LeftShoulder", true, false) as Node3D
	var sr := proxy_root.find_child("RightShoulder", true, false) as Node3D
	if sl:
		sl.rotation = SHOULDER_L
	if sr:
		sr.rotation = SHOULDER_R + Vector3(0.0, 0.0, sin(t * 1.3) * 0.01)


## Anchors for the gun currently built into `gun_root` by build_world_gun.
static func anchors_for(w_id: String, gun_root: Node3D) -> Dictionary:
	var cfg: Dictionary = GameState.WEAPONS.get(w_id, {})
	var cls := String(cfg.get("class", "rifle"))
	var path: String = WeaponRigBuilder._world_gun_path(cls, w_id)
	var a: Dictionary = (ANCHORS.get(path, ANCHORS[FALLBACK]) as Dictionary).duplicate()
	var sc := Vector3.ONE
	if gun_root != null and gun_root.get_child_count() > 0 and gun_root.get_child(0) is Node3D:
		sc = (gun_root.get_child(0) as Node3D).scale      # LMGs reuse the M4 scaled up
	for k in ["grip", "support", "butt"]:
		a[k] = (a[k] as Vector3) * sc
	return a


## Places `gun` and poses both arms. Call after the rig's update() and before
## the adapter's sync_now().
static func apply(nodes: Dictionary, gun: Node3D, anchors: Dictionary, t: float = 0.0) -> void:
	for k in ["UpperArmR", "ForearmR", "HandR", "UpperArmL", "ForearmL", "HandL"]:
		if not nodes.has(k) or not is_instance_valid(nodes[k]):
			return
	var proxy_root := (nodes["UpperArmR"] as Node3D).get_parent()
	while proxy_root != null and not proxy_root.has_meta("is_humanoid"):
		proxy_root = proxy_root.get_parent()
	if proxy_root == null or gun == null:
		return
	_stance(nodes, proxy_root, t)
	var r0: Basis = (proxy_root as Node3D).global_basis.orthonormalized()
	var fwd := r0 * Vector3(0, 0, -1)
	var right := r0 * Vector3(1, 0, 0)
	var up := r0 * Vector3(0, 1, 0)

	# 1) gun: stock in the right shoulder pocket, muzzle down + across
	var sh_r: Vector3 = (nodes["UpperArmR"] as Node3D).global_position
	var sh_l: Vector3 = (nodes["UpperArmL"] as Node3D).global_position
	var breath := sin(t * 1.3) * 0.006
	var pocket := sh_r - right * 0.055 + fwd * 0.060 - up * (0.065 + breath)
	# slow, slightly irregular muzzle drift: a held gun is never locked still
	var dn := MUZZLE_DOWN + sin(t * 0.71) * 0.025 + sin(t * 1.93 + 0.4) * 0.008
	var ac := MUZZLE_ACROSS + sin(t * 0.53 + 1.1) * 0.03
	var flat := (fwd * cos(ac) - right * sin(ac)).normalized()
	var muzzle := (flat * cos(dn) - up * sin(dn)).normalized()
	var g_up := (up - muzzle * up.dot(muzzle)).normalized()
	g_up = g_up.rotated(muzzle, -CANT)
	var gz := -muzzle
	var gx := g_up.cross(gz).normalized()
	var gb := Basis(gx, g_up, gz)
	var butt: Vector3 = anchors["butt"]
	var origin := pocket - gb * butt
	# keep the handguard within the support arm's reach (slide the gun back)
	var reach := _arm_len(nodes, "L") * 0.96
	var sup_w := origin + gb * (anchors["support"] as Vector3)
	var over := sup_w.distance_to(sh_l) - reach
	if over > 0.0:
		origin += (sh_l - sup_w).normalized() * over
	gun.global_transform = Transform3D(gb, origin)

	# 2) hands: frames from the gun, palms on the anchors
	var grip_dir := (gb * (anchors["grip_dir"] as Vector3)).normalized()
	# right hand: fingers wrap from the grip's right side to its left, index on top
	var fr_x := (-gx - grip_dir * (-gx).dot(grip_dir)).normalized()
	var hand_r := _hand_basis(nodes, "R", r0, fr_x, grip_dir)
	# left hand under the handguard: fingers curl up the far side, index forward
	var fl_x := (gx * 0.55 + g_up * 0.85).normalized()
	var fl_across := gz                                      # index -> little runs to the rear
	var hand_l := _hand_basis(nodes, "L", r0, fl_x, fl_across)
	var grip_w := gb * (anchors["grip"] as Vector3) + origin
	var sup_palm := gb * (anchors["support"] as Vector3) + origin
	# elbows hang loose: gun elbow down/out/back, support elbow under the gun
	_solve_arm(nodes, "R", r0, grip_w - hand_r * _palm_local(nodes, "R"), hand_r, right * 0.85 - up * 0.65 - fwd * 0.30)
	_solve_arm(nodes, "L", r0, sup_palm - hand_l * _palm_local(nodes, "L"), hand_l, -right * 0.55 - up * 0.80 + fwd * 0.05)
	_pose_fingers(nodes["HandR"] as Node3D, "Right", -1.0, true)
	_pose_fingers(nodes["HandL"] as Node3D, "Left", 1.0, false)


static func _arm_len(nodes: Dictionary, s: String) -> float:
	return (nodes["Forearm" + s] as Node3D).position.length() + (nodes["Hand" + s] as Node3D).position.length()


static func _finger(hand: Node3D, s: String, f: String) -> Node3D:
	var side := "Right" if s == "R" else "Left"
	return hand.get_node_or_null("%s%sProximal" % [side, f]) as Node3D


## Rest-frame (proxy-root space) vector from the wrist to the palm centre.
static func _palm_local(nodes: Dictionary, s: String) -> Vector3:
	var hand := nodes["Hand" + s] as Node3D
	var mid := _finger(hand, s, "Middle")
	if mid == null:
		return Vector3.ZERO
	var x := mid.position
	var idx := _finger(hand, s, "Index")
	var lit := _finger(hand, s, "Little")
	var palm_n := Vector3.ZERO
	if idx and lit:
		var across := (lit.position - idx.position).normalized()
		palm_n = _palm_normal(x.normalized(), across, s)
	return x * 0.55 + palm_n * 0.018


## Palm-facing normal from finger direction and index->little direction.
static func _palm_normal(x: Vector3, across: Vector3, s: String) -> Vector3:
	var n := x.cross(across).normalized()
	return n if s == "R" else -n


## World basis for hand `s` whose fingers point along `x_w` and whose
## index->little line runs along `across_w`.
static func _hand_basis(nodes: Dictionary, s: String, r0: Basis, x_w: Vector3, across_w: Vector3) -> Basis:
	var hand := nodes["Hand" + s] as Node3D
	var mid := _finger(hand, s, "Middle")
	var idx := _finger(hand, s, "Index")
	var lit := _finger(hand, s, "Little")
	if mid == null or idx == null or lit == null:
		return r0
	var xr := r0 * mid.position.normalized()
	var ar := r0 * (lit.position - idx.position).normalized()
	return _frame(x_w, across_w) * _frame(xr, ar).inverse() * r0


static func _frame(x: Vector3, a: Vector3) -> Basis:
	var xx := x.normalized()
	var yy := (a - xx * a.dot(xx)).normalized()
	return Basis(xx, yy, xx.cross(yy))


## Two-bone IK: wrist to `wrist_w`, elbow toward `pole_w`, hand to `hand_b`.
static func _solve_arm(nodes: Dictionary, s: String, r0: Basis, wrist_w: Vector3, hand_b: Basis, pole_w: Vector3) -> void:
	var up_n := nodes["UpperArm" + s] as Node3D
	var fo_n := nodes["Forearm" + s] as Node3D
	var ha_n := nodes["Hand" + s] as Node3D
	var l1 := fo_n.position.length()
	var l2 := ha_n.position.length()
	var sp := up_n.global_position
	var d := wrist_w - sp
	var dist := clampf(d.length(), absf(l1 - l2) + 0.01, l1 + l2 - 0.002)
	var dir := d.normalized()
	var a := (l1 * l1 - l2 * l2 + dist * dist) / (2.0 * dist)
	var h: float = sqrt(maxf(l1 * l1 - a * a, 0.0))
	var pp := (pole_w - dir * pole_w.dot(dir)).normalized()
	var elbow := sp + dir * a + pp * h
	var wrist := sp + dir * dist
	var fwd_rest := Vector3(0, 0, -1)
	# upper arm
	var d1 := fo_n.position.normalized()
	var n1 := d1.cross(fwd_rest).normalized()
	var u_dir := (elbow - sp).normalized()
	var f_dir := (wrist - elbow).normalized()
	var n_w := u_dir.cross(f_dir)
	if n_w.length() < 1e-4:
		n_w = u_dir.cross(pp.cross(u_dir))
	n_w = n_w.normalized()
	up_n.global_basis = _frame(u_dir, n_w) * _frame(r0 * d1, r0 * n1).inverse() * r0
	# forearm
	var d2 := ha_n.position.normalized()
	var n2 := d2.cross(fwd_rest).normalized()
	fo_n.global_basis = _frame(f_dir, n_w) * _frame(r0 * d2, r0 * n2).inverse() * r0
	# hand
	ha_n.global_basis = hand_b


## Wrap the fingers around the grip / handguard; right index stays straight
## along the frame (trigger discipline).
static func _pose_fingers(hand: Node3D, side: String, side_sign: float, trigger_off: bool) -> void:
	if hand == null:
		return
	for fn in ["Index", "Middle", "Ring", "Little"]:
		var straight: bool = trigger_off and fn == "Index"
		var curl: Array = [0.10, 0.12, 0.08] if straight else [0.95, 1.05, 0.65]
		var prox := hand.get_node_or_null("%s%sProximal" % [side, fn]) as Node3D
		if prox == null:
			continue
		prox.rotation = Vector3(0.0, 0.0, side_sign * curl[0])
		var mid := prox.get_node_or_null("%s%sIntermediate" % [side, fn]) as Node3D
		if mid:
			mid.rotation = Vector3(0.0, 0.0, side_sign * curl[1])
			var dist := mid.get_node_or_null("%s%sDistal" % [side, fn]) as Node3D
			if dist:
				dist.rotation = Vector3(0.0, 0.0, side_sign * curl[2])
	var t_meta := hand.get_node_or_null("%sThumbMetacarpal" % side) as Node3D
	if t_meta:
		t_meta.rotation = Vector3(-0.30, -side_sign * 0.75, side_sign * 0.50)
		var t_prox := t_meta.get_node_or_null("%sThumbProximal" % side) as Node3D
		if t_prox:
			t_prox.rotation = Vector3(-0.20, -side_sign * 0.40, side_sign * 0.55)

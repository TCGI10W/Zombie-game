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
		"grip": Vector3(0.016, -0.024, 0.014), "grip_dir": Vector3(0.0, -1.0, 0.38),
		"support": Vector3(-0.004, 0.018, -0.285), "butt": Vector3(0.0, 0.010, 0.245)},
	"res://godot_characters/wpn_kriss_vector.glb": {
		"grip": Vector3(0.015, -0.018, -0.008), "grip_dir": Vector3(0.0, -1.0, 0.30),
		"support": Vector3(-0.004, -0.030, -0.215), "butt": Vector3(0.0, -0.030, 0.170)},
	"res://godot_characters/wpn_shotgun.glb": {
		"grip": Vector3(0.016, -0.020, 0.008), "grip_dir": Vector3(0.0, -1.0, 0.40),
		"support": Vector3(-0.004, 0.006, -0.250), "butt": Vector3(0.0, 0.0, 0.215)},
	"res://godot_characters/wpn_sniper_rifle.glb": {
		"grip": Vector3(0.014, -0.018, 0.106), "grip_dir": Vector3(0.0, -1.0, 0.35),
		"support": Vector3(-0.004, -0.030, -0.180), "butt": Vector3(0.0, 0.0, 0.370)},
	# Hard-surface arsenal GLBs (origin at grip/trigger pivot, muzzle -Z)
	"res://godot_weapons/ar15_carbine.glb": {
		"grip": Vector3(0.0, -0.040, 0.015), "grip_dir": Vector3(0.0, -1.0, 0.35),
		"support": Vector3(-0.004, 0.048, -0.200), "butt": Vector3(0.0, 0.050, 0.340)},
	"res://godot_weapons/service_pistol.glb": {
		"grip": Vector3(0.0, -0.050, 0.040), "grip_dir": Vector3(0.0, -1.0, 0.25),
		"support": Vector3(-0.006, -0.058, 0.040), "butt": Vector3(0.0, 0.030, 0.020)},
	"res://godot_weapons/compact_smg.glb": {
		"grip": Vector3(0.0, -0.030, 0.020), "grip_dir": Vector3(0.0, -1.0, 0.30),
		"support": Vector3(-0.004, 0.045, -0.170), "butt": Vector3(0.0, 0.050, 0.280)},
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

	# 2) hands: palms on the anchors, oriented by palm direction
	var grip_dir := (gb * (anchors["grip_dir"] as Vector3)).normalized()
	# right hand: palm against the grip's right side, fingers forward and around
	var fr_palm := -gx
	var fr_x := gz * -1.0 - grip_dir * (-gz).dot(grip_dir)
	var hand_r := _hand_basis(nodes, "R", r0, fr_x, fr_palm)
	# left hand: palm up under the handguard, fingers to the far side, angled forward
	var fl_palm := g_up
	var fl_x := gx * 0.85 - gz * 0.35
	var hand_l := _hand_basis(nodes, "L", r0, fl_x, fl_palm)
	var grip_w := gb * (anchors["grip"] as Vector3) + origin
	var sup_palm := gb * (anchors["support"] as Vector3) + origin
	# elbows hang loose: gun elbow down/out/back, support elbow under the gun
	_solve_arm(nodes, "R", r0, grip_w - hand_r * _palm_local(nodes, "R"), hand_r, right * 0.85 - up * 0.65 - fwd * 0.30)
	_solve_arm(nodes, "L", r0, sup_palm - hand_l * _palm_local(nodes, "L"), hand_l, -right * 0.55 - up * 0.80 + fwd * 0.05)
	# fingers wrap the ~3 cm pistol grip (index straight along the frame) and
	# the ~5 cm handguard; thumbs close round the far side
	_curl_hand(nodes["HandR"] as Node3D, "R", {"Index": [0.0, 0.06, 0.04], "Middle": [1.25, 1.35, 0.75],
		"Ring": [1.30, 1.35, 0.75], "Little": [1.35, 1.30, 0.70], "Thumb": [0.55, 0.55, 0.45]})
	_aim_digit(nodes["HandR"] as Node3D, "RightIndexProximal", (-gz - gx * 0.12).normalized())
	_curl_hand(nodes["HandL"] as Node3D, "L", {"Index": [0.75, 0.85, 0.50], "Middle": [0.90, 1.00, 0.60],
		"Ring": [0.95, 1.00, 0.60], "Little": [1.00, 0.95, 0.55], "Thumb": [0.0, 0.20, 0.15]})
	_aim_digit(nodes["HandL"] as Node3D, "LeftThumbMetacarpal", (-gz * 0.75 + g_up * 0.45 - gx * 0.35).normalized())


static func _arm_len(nodes: Dictionary, s: String) -> float:
	return (nodes["Forearm" + s] as Node3D).position.length() + (nodes["Hand" + s] as Node3D).position.length()


static func _finger(hand: Node3D, s: String, f: String) -> Node3D:
	var side := "Right" if s == "R" else "Left"
	return hand.get_node_or_null("%s%sProximal" % [side, f]) as Node3D


static func _seg_child(n: Node3D) -> Node3D:
	for c in n.get_children():
		if c is Node3D:
			return c as Node3D
	return null


## Palm-facing direction of a hand in its rest frame, measured from the rig's
## own relaxed finger curl (each finger bends toward the palm at rest).
static func _rest_palm(hand: Node3D, s: String) -> Vector3:
	if hand.has_meta("_rest_palm"):
		return hand.get_meta("_rest_palm") as Vector3
	var acc := Vector3.ZERO
	for f in ["Index", "Middle", "Ring", "Little"]:
		var prox := _finger(hand, s, f)
		if prox == null:
			continue
		var inter := _seg_child(prox)
		var dist := _seg_child(inter) if inter else null
		if inter == null or dist == null:
			continue
		var v1 := inter.position.normalized()
		var v2 := dist.position
		acc += (v2 - v1 * v2.dot(v1))
	var n := acc.normalized() if acc.length() > 1e-5 else Vector3.ZERO
	if n == Vector3.ZERO:
		# fallback: straight fingers - use index/little line and handedness
		var mid := _finger(hand, s, "Middle")
		var idx := _finger(hand, s, "Index")
		var lit := _finger(hand, s, "Little")
		if mid and idx and lit:
			var x := mid.position.normalized()
			n = x.cross((lit.position - idx.position).normalized()).normalized() * (1.0 if s == "R" else -1.0)
	hand.set_meta("_rest_palm", n)
	return n


## Rest-frame vector from the wrist bone to the palm surface centre.
static func _palm_local(nodes: Dictionary, s: String) -> Vector3:
	var hand := nodes["Hand" + s] as Node3D
	var mid := _finger(hand, s, "Middle")
	if mid == null:
		return Vector3.ZERO
	return mid.position * 0.55 + _rest_palm(hand, s) * 0.016


## World basis for hand `s` whose straight fingers point along `x_w` and whose
## palm faces `palm_w`.
static func _hand_basis(nodes: Dictionary, s: String, r0: Basis, x_w: Vector3, palm_w: Vector3) -> Basis:
	var hand := nodes["Hand" + s] as Node3D
	var mid := _finger(hand, s, "Middle")
	var pn := _rest_palm(hand, s)
	if mid == null or pn == Vector3.ZERO:
		return r0
	var xr := r0 * mid.position.normalized()
	var pr := r0 * pn
	# keep x_w orthogonal to the palm direction
	var xw := (x_w - palm_w * x_w.dot(palm_w)).normalized()
	return _frame(xw, palm_w) * _frame(xr, pr).inverse() * r0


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


## Aims a digit's base segment along `want` (trigger finger along the
## receiver, support thumb forward along the handguard).
static func _aim_digit(hand: Node3D, seg_name: String, want: Vector3) -> void:
	var idx := hand.get_node_or_null(seg_name) as Node3D
	var nxt := _seg_child(idx) if idx else null
	if nxt == null:
		return
	var cur := (nxt.global_position - idx.global_position).normalized()
	var axis := cur.cross(want)
	if axis.length() < 1e-5:
		return
	var ang := cur.angle_to(want)
	idx.global_basis = Basis(axis.normalized(), ang) * idx.global_basis


## Curls each finger/thumb segment about its own axis toward the palm
## (axis = segment direction x rest palm normal), so it works on any rig.
## angles: {"Index": [prox, inter, dist], ..., "Thumb": [meta, prox, dist]}.
static func _curl_hand(hand: Node3D, s: String, angles: Dictionary) -> void:
	if hand == null:
		return
	var pn := _rest_palm(hand, s)
	if pn == Vector3.ZERO:
		return
	var side := "Right" if s == "R" else "Left"
	for f in angles:
		var start := "%s%sMetacarpal" % [side, f] if f == "Thumb" else "%s%sProximal" % [side, f]
		var seg := hand.get_node_or_null(start) as Node3D
		var ang: Array = angles[f]
		var i := 0
		while seg != null and i < ang.size():
			var child := _seg_child(seg)
			var dir := (child.position if child else seg.position).normalized()
			var axis := dir.cross(pn)
			if axis.length() > 1e-4:
				seg.basis = Basis(axis.normalized(), float(ang[i]))
			seg = child
			i += 1

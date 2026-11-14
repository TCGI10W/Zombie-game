class_name AttachmentMeshes
extends RefCounted
## Procedural attachment models, built at the same scale as WeaponBuilder's
## rifle. Local origin sits on the socket: optics grow +Y, muzzle/barrel parts
## grow +X, underbarrel/magazine parts hang -Y, stocks extend -X.

const CYAN := Color("#00E5FF")
const AMBER := Color("#FF8A00")


static func packed(style: String) -> PackedScene:
	var root := Node3D.new()
	root.name = "Attachment_" + style
	build(root, style)
	_own(root, root)
	var ps := PackedScene.new()
	ps.pack(root)
	root.free()
	return ps


static func build(root: Node3D, style: String) -> void:
	var gun := WeaponBuilder.mat(Color(0.06, 0.065, 0.07), 0.9, 0.3)
	var dark := WeaponBuilder.mat(Color(0.025, 0.027, 0.03), 0.75, 0.42)
	var poly := WeaponBuilder.mat(Color(0.12, 0.105, 0.085), 0.05, 0.68)
	var poly_dark := WeaponBuilder.mat(Color(0.035, 0.035, 0.04), 0.1, 0.62)
	var lens := WeaponBuilder.emissive(CYAN, 1.4, 0.3)
	match style:
		# ------------------------------------------------------------- OPTIC
		"optic_holo":
			WeaponBuilder.box(root, Vector3(0.09, 0.018, 0.036), Vector3(0, 0.009, 0), dark)
			WeaponBuilder.box(root, Vector3(0.1, 0.008, 0.05), Vector3(0, 0.062, 0), gun)
			WeaponBuilder.box(root, Vector3(0.1, 0.05, 0.007), Vector3(0, 0.038, 0.021), gun)
			WeaponBuilder.box(root, Vector3(0.1, 0.05, 0.007), Vector3(0, 0.038, -0.021), gun)
			WeaponBuilder.box(root, Vector3(0.004, 0.042, 0.034), Vector3(0.045, 0.038, 0), lens)
			WeaponBuilder.box(root, Vector3(0.02, 0.004, 0.002), Vector3(-0.03, 0.02, 0.0245), WeaponBuilder.emissive(AMBER, 3.0))
		"optic_4x":
			WeaponBuilder.box(root, Vector3(0.03, 0.02, 0.03), Vector3(-0.04, 0.01, 0), dark)
			WeaponBuilder.box(root, Vector3(0.03, 0.02, 0.03), Vector3(0.04, 0.01, 0), dark)
			WeaponBuilder.cyl(root, 0.021, 0.15, Vector3(0, 0.052, 0), gun)
			WeaponBuilder.cyl(root, 0.027, 0.035, Vector3(0.085, 0.052, 0), dark)
			WeaponBuilder.cyl(root, 0.023, 0.028, Vector3(-0.082, 0.052, 0), dark)
			WeaponBuilder.box(root, Vector3(0.003, 0.036, 0.036), Vector3(0.103, 0.052, 0), lens)
			WeaponBuilder.cyl(root, 0.012, 0.014, Vector3(0, 0.078, 0), dark, false, 10)   # turret
		"optic_reddot":
			WeaponBuilder.box(root, Vector3(0.05, 0.014, 0.03), Vector3(0, 0.007, 0), dark)
			WeaponBuilder.box(root, Vector3(0.046, 0.034, 0.032), Vector3(0, 0.031, 0), gun)
			WeaponBuilder.box(root, Vector3(0.003, 0.026, 0.024), Vector3(0.024, 0.031, 0), lens)
			WeaponBuilder.box(root, Vector3(0.012, 0.004, 0.002), Vector3(-0.012, 0.014, 0.017), WeaponBuilder.emissive(AMBER, 3.0))
		# ------------------------------------------------------------ MUZZLE
		"mz_supp":
			WeaponBuilder.cyl(root, 0.024, 0.16, Vector3(0.08, 0, 0), dark)
			for x in [0.03, 0.08, 0.13]:
				WeaponBuilder.cyl(root, 0.026, 0.008, Vector3(x, 0, 0), gun, true, 12)
			WeaponBuilder.cyl(root, 0.02, 0.01, Vector3(0.165, 0, 0), gun, true, 12)
			WeaponBuilder.cyl(root, 0.0245, 0.004, Vector3(0.005, 0, 0), WeaponBuilder.emissive(AMBER, 2.0), true, 12)
		"mz_comp":
			WeaponBuilder.box(root, Vector3(0.07, 0.04, 0.04), Vector3(0.035, 0, 0), gun)
			WeaponBuilder.box(root, Vector3(0.014, 0.012, 0.03), Vector3(0.025, 0.024, 0), dark)
			WeaponBuilder.box(root, Vector3(0.014, 0.012, 0.03), Vector3(0.05, 0.024, 0), dark)
			WeaponBuilder.box(root, Vector3(0.05, 0.008, 0.044), Vector3(0.035, 0, 0), poly_dark)
		"mz_brake":
			WeaponBuilder.cyl(root, 0.022, 0.09, Vector3(0.045, 0, 0), gun, true, 8)
			for x in [0.025, 0.05, 0.075]:
				WeaponBuilder.box(root, Vector3(0.008, 0.05, 0.05), Vector3(x, 0, 0), dark)
			WeaponBuilder.cyl(root, 0.016, 0.012, Vector3(0.095, 0, 0), dark, true, 8)
		# ------------------------------------------------------------ BARREL
		"brl_long":
			WeaponBuilder.cyl(root, 0.017, 0.2, Vector3(0.1, 0, 0), gun)
			WeaponBuilder.cyl(root, 0.012, 0.065, Vector3(0.232, 0, 0), dark)
			for i in 4:
				WeaponBuilder.box(root, Vector3(0.16, 0.004, 0.004), Vector3(0.1, 0.015, -0.009 + i * 0.006), dark)
			WeaponBuilder.box(root, Vector3(0.03, 0.02, 0.02), Vector3(0.19, 0.012, 0), poly_dark)   # gas block
		"brl_short":
			WeaponBuilder.cyl(root, 0.009, 0.24, Vector3(0.12, 0, 0), gun)
			WeaponBuilder.box(root, Vector3(0.025, 0.018, 0.018), Vector3(0.16, 0.01, 0), dark)
			WeaponBuilder.cyl(root, 0.013, 0.02, Vector3(0.25, 0, 0), dark, true, 10)
		"brl_heavy":
			WeaponBuilder.cyl(root, 0.016, 0.22, Vector3(0.11, 0, 0), gun)
			for i in 6:
				var a: float = i * TAU / 6.0
				WeaponBuilder.box(root, Vector3(0.18, 0.005, 0.005), Vector3(0.11, sin(a) * 0.014, cos(a) * 0.014), dark)
			WeaponBuilder.box(root, Vector3(0.1, 0.003, 0.002), Vector3(0.1, 0.017, 0.008), WeaponBuilder.emissive(CYAN, 2.2))
			WeaponBuilder.cyl(root, 0.013, 0.015, Vector3(0.252, 0, 0), dark, true, 10)
		# ------------------------------------------------------- UNDERBARREL
		"ub_grip":
			WeaponBuilder.box(root, Vector3(0.05, 0.012, 0.034), Vector3(0, -0.006, 0), dark)
			WeaponBuilder.cyl(root, 0.016, 0.09, Vector3(0, -0.057, 0), poly_dark, false, 10)
			WeaponBuilder.cyl(root, 0.019, 0.008, Vector3(0, -0.104, 0), dark, false, 10)
		"ub_angled":
			WeaponBuilder.box(root, Vector3(0.05, 0.012, 0.034), Vector3(0, -0.006, 0), dark)
			WeaponBuilder.box(root, Vector3(0.095, 0.028, 0.03), Vector3(0.01, -0.035, 0), poly, Vector3(0, 0, 0.42))
			WeaponBuilder.box(root, Vector3(0.02, 0.004, 0.002), Vector3(0.03, -0.02, 0.016), WeaponBuilder.emissive(CYAN, 2.2))
		"ub_bipod":
			WeaponBuilder.box(root, Vector3(0.05, 0.016, 0.036), Vector3(0, -0.008, 0), dark)
			for s in [-1.0, 1.0]:
				WeaponBuilder.cyl(root, 0.006, 0.12, Vector3(s * 0.032, -0.075, 0), gun, false, 8).rotation.z = s * 0.42
				WeaponBuilder.box(root, Vector3(0.02, 0.008, 0.02), Vector3(s * 0.058, -0.132, 0), poly_dark)
		# ---------------------------------------------------------- MAGAZINE
		"mag_ext":
			WeaponBuilder.box(root, Vector3(0.06, 0.16, 0.034), Vector3(0.005, -0.08, 0), poly, Vector3(0, 0, 0.08))
			WeaponBuilder.box(root, Vector3(0.06, 0.1, 0.034), Vector3(0.02, -0.2, 0), poly, Vector3(0, 0, 0.2))
			WeaponBuilder.box(root, Vector3(0.068, 0.014, 0.04), Vector3(0.032, -0.252, 0), dark, Vector3(0, 0, 0.2))
		"mag_fast":
			WeaponBuilder.box(root, Vector3(0.06, 0.12, 0.034), Vector3(0, -0.06, 0), poly_dark)
			WeaponBuilder.box(root, Vector3(0.07, 0.018, 0.042), Vector3(0, -0.128, 0), dark)
			WeaponBuilder.box(root, Vector3(0.02, 0.026, 0.006), Vector3(0, -0.148, 0.018), WeaponBuilder.emissive(AMBER, 2.4))
			WeaponBuilder.box(root, Vector3(0.062, 0.006, 0.036), Vector3(0, -0.03, 0), WeaponBuilder.emissive(CYAN, 1.8))
		"mag_drum":
			WeaponBuilder.box(root, Vector3(0.06, 0.05, 0.034), Vector3(0, -0.025, 0), dark)
			WeaponBuilder.cyl(root, 0.052, 0.046, Vector3(0.01, -0.105, 0), poly_dark, false, 20).rotation.x = PI * 0.5
			WeaponBuilder.cyl(root, 0.02, 0.05, Vector3(0.01, -0.105, 0), dark, false, 12).rotation.x = PI * 0.5
			WeaponBuilder.box(root, Vector3(0.012, 0.03, 0.004), Vector3(0.055, -0.105, 0.024), WeaponBuilder.emissive(AMBER, 2.2))
		# ------------------------------------------------------------- STOCK
		"stk_tactical":
			WeaponBuilder.cyl(root, 0.016, 0.1, Vector3(-0.05, 0, 0), dark)
			WeaponBuilder.box(root, Vector3(0.14, 0.08, 0.045), Vector3(-0.15, -0.01, 0), poly)
			WeaponBuilder.box(root, Vector3(0.1, 0.024, 0.04), Vector3(-0.14, 0.042, 0), poly_dark)
			WeaponBuilder.box(root, Vector3(0.02, 0.115, 0.05), Vector3(-0.228, -0.012, 0), poly_dark)
			WeaponBuilder.box(root, Vector3(0.03, 0.008, 0.001), Vector3(-0.15, 0.005, 0.0235), WeaponBuilder.emissive(AMBER, 3.0))
		"stk_precision":
			WeaponBuilder.cyl(root, 0.016, 0.08, Vector3(-0.04, 0, 0), dark)
			WeaponBuilder.box(root, Vector3(0.18, 0.1, 0.05), Vector3(-0.16, -0.015, 0), poly)
			WeaponBuilder.box(root, Vector3(0.11, 0.03, 0.044), Vector3(-0.15, 0.05, 0), poly_dark)
			WeaponBuilder.box(root, Vector3(0.024, 0.13, 0.054), Vector3(-0.258, -0.015, 0), poly_dark)
			WeaponBuilder.cyl(root, 0.007, 0.05, Vector3(-0.2, -0.09, 0), gun, false, 8)   # monopod
			WeaponBuilder.box(root, Vector3(0.04, 0.006, 0.002), Vector3(-0.16, 0.02, 0.026), WeaponBuilder.emissive(CYAN, 2.2))
		"stk_skeleton":
			WeaponBuilder.cyl(root, 0.016, 0.06, Vector3(-0.03, 0, 0), dark)
			WeaponBuilder.box(root, Vector3(0.16, 0.018, 0.02), Vector3(-0.11, 0.032, 0), gun)
			WeaponBuilder.box(root, Vector3(0.16, 0.018, 0.02), Vector3(-0.11, -0.042, 0), gun)
			WeaponBuilder.box(root, Vector3(0.018, 0.09, 0.02), Vector3(-0.1, -0.005, 0), gun, Vector3(0, 0, 0.35))
			WeaponBuilder.box(root, Vector3(0.02, 0.1, 0.045), Vector3(-0.198, -0.005, 0), poly_dark)


static func _own(node: Node, owner: Node) -> void:
	for c in node.get_children():
		c.owner = owner
		_own(c, owner)
class_name WeaponBuilder
extends RefCounted
## Builds the bench rifle from primitives (barrel along +X, receiver centred on
## the pedestal axis). Category-specific furniture lives under Part_* nodes so
## the gunsmith can hide the stock part when an attachment is fitted, and every
## rail hardpoint is a Socket_* Marker3D the gunsmith projects HUD pins onto.

const CYAN := Color("#00E5FF")
const AMBER := Color("#FF8A00")

const SOCKETS := {
	"OPTIC": Vector3(0.03, 0.079, 0),
	"MUZZLE": Vector3(0.735, 0.02, 0),
	"BARREL": Vector3(0.47, 0.02, 0),
	"UNDERBARREL": Vector3(0.35, -0.016, 0),
	"MAGAZINE": Vector3(0.08, -0.09, 0),
	"STOCK": Vector3(-0.28, 0.015, 0),
}


static func build_rifle() -> Node3D:
	var rifle := Node3D.new()
	rifle.name = "Rifle"
	build_into(rifle)
	return rifle


static func build_into(rifle: Node3D) -> void:
	var gun := mat(Color(0.06, 0.065, 0.07), 0.9, 0.3)
	var gun_dark := mat(Color(0.025, 0.027, 0.03), 0.75, 0.42)
	var poly := mat(Color(0.12, 0.105, 0.085), 0.05, 0.68)     # tan polymer furniture
	var poly_dark := mat(Color(0.035, 0.035, 0.04), 0.1, 0.62)
	var lens := emissive(CYAN, 1.2, 0.28)
	var reticle := emissive(AMBER, 6.0)

	var part_barrel := _part(rifle, "Barrel")
	var part_muzzle := _part(rifle, "Muzzle")
	var part_under := _part(rifle, "Underbarrel")
	var part_mag := _part(rifle, "Magazine")
	var part_stock := _part(rifle, "Stock")
	var part_optic := _part(rifle, "Optic")

	# Receivers.
	box(rifle, Vector3(0.32, 0.07, 0.055), Vector3(0, 0.02, 0), gun)
	box(rifle, Vector3(0.21, 0.05, 0.05), Vector3(-0.02, -0.035, 0), gun_dark)
	box(rifle, Vector3(0.07, 0.025, 0.003), Vector3(0.0, 0.025, 0.029), gun_dark)       # ejection port
	box(rifle, Vector3(0.03, 0.012, 0.04), Vector3(-0.15, 0.05, 0.0), gun_dark)         # charging handle
	box(rifle, Vector3(0.05, 0.004, 0.002), Vector3(-0.06, 0.0, 0.0285), emissive(CYAN, 2.0))
	# Top rail with teeth.
	box(rifle, Vector3(0.6, 0.012, 0.03), Vector3(0.13, 0.061, 0), gun_dark)
	for i in 22:
		box(rifle, Vector3(0.012, 0.008, 0.032), Vector3(-0.15 + i * 0.026, 0.071, 0), gun_dark)
	# Handguard with vents.
	box(rifle, Vector3(0.32, 0.068, 0.062), Vector3(0.32, 0.018, 0), poly)
	for v in 5:
		box(rifle, Vector3(0.035, 0.018, 0.064), Vector3(0.21 + v * 0.055, 0.02, 0), poly_dark)
	box(rifle, Vector3(0.13, 0.004, 0.002), Vector3(0.36, -0.008, 0.0315), emissive(CYAN, 2.4))
	# Barrel + muzzle brake.
	cyl(part_barrel, 0.011, 0.2, Vector3(0.57, 0.02, 0), gun)
	cyl(part_muzzle, 0.019, 0.07, Vector3(0.7, 0.02, 0), gun_dark, true, 8)
	box(part_muzzle, Vector3(0.012, 0.01, 0.042), Vector3(0.69, 0.02, 0), poly_dark)
	box(part_muzzle, Vector3(0.012, 0.01, 0.042), Vector3(0.71, 0.02, 0), poly_dark)
	# Foregrip.
	cyl(part_under, 0.016, 0.085, Vector3(0.35, -0.055, 0), poly_dark, false, 10)
	# Magazine (slight forward curve) + mag well.
	box(rifle, Vector3(0.07, 0.04, 0.054), Vector3(0.07, -0.07, 0), gun_dark)
	box(part_mag, Vector3(0.06, 0.12, 0.034), Vector3(0.075, -0.145, 0), poly, Vector3(0, 0, 0.1))
	box(part_mag, Vector3(0.06, 0.09, 0.034), Vector3(0.095, -0.245, 0), poly, Vector3(0, 0, 0.24))
	# Pistol grip + trigger guard + trigger.
	box(rifle, Vector3(0.045, 0.13, 0.04), Vector3(-0.1, -0.1, 0), poly_dark, Vector3(0, 0, -0.32))
	box(rifle, Vector3(0.075, 0.006, 0.016), Vector3(-0.045, -0.085, 0), gun_dark)
	box(rifle, Vector3(0.006, 0.026, 0.006), Vector3(-0.04, -0.07, 0), gun, Vector3(0, 0, -0.2))
	# Buffer tube + stock + butt pad.
	cyl(rifle, 0.016, 0.2, Vector3(-0.25, 0.015, 0), gun_dark)
	box(part_stock, Vector3(0.17, 0.085, 0.046), Vector3(-0.37, -0.005, 0), poly)
	box(part_stock, Vector3(0.12, 0.03, 0.048), Vector3(-0.36, -0.06, 0), poly, Vector3(0, 0, 0.12))
	box(part_stock, Vector3(0.022, 0.125, 0.052), Vector3(-0.462, -0.015, 0), poly_dark)
	box(part_stock, Vector3(0.03, 0.01, 0.001), Vector3(-0.36, 0.01, 0.0235), emissive(AMBER, 3.0))  # ammo counter
	# Holographic optic: mount, open frame, tinted window, reticle.
	box(part_optic, Vector3(0.09, 0.02, 0.036), Vector3(0.03, 0.08, 0), gun_dark)
	box(part_optic, Vector3(0.1, 0.01, 0.05), Vector3(0.03, 0.143, 0), gun)
	box(part_optic, Vector3(0.1, 0.055, 0.008), Vector3(0.03, 0.115, 0.021), gun)
	box(part_optic, Vector3(0.1, 0.055, 0.008), Vector3(0.03, 0.115, -0.021), gun)
	box(part_optic, Vector3(0.004, 0.045, 0.034), Vector3(0.07, 0.115, 0), lens)
	var dot := MeshInstance3D.new()
	var sph := SphereMesh.new()
	sph.radius = 0.0025
	sph.height = 0.005
	dot.mesh = sph
	dot.material_override = reticle
	dot.position = Vector3(0.067, 0.115, 0)
	part_optic.add_child(dot)
	# Rear flip-up sight.
	box(rifle, Vector3(0.015, 0.025, 0.02), Vector3(-0.13, 0.083, 0), gun_dark)

	for cat in SOCKETS:
		var socket := Marker3D.new()
		socket.name = "Socket_" + str(cat).capitalize()
		socket.position = SOCKETS[cat]
		rifle.add_child(socket)

	rifle.rotation = Vector3(0.0, 0.0, 0.04)


static func socket_name(category: String) -> String:
	return "Socket_" + category.capitalize()


static func part_name(category: String) -> String:
	return "Part_" + category.capitalize()


static func _part(rifle: Node3D, suffix: String) -> Node3D:
	var n := Node3D.new()
	n.name = "Part_" + suffix
	rifle.add_child(n)
	return n


static func mat(albedo: Color, metallic: float, roughness: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = albedo
	m.metallic = metallic
	m.roughness = roughness
	m.metallic_specular = 0.6
	return m


static func emissive(col: Color, energy: float, alpha: float = 1.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(col, alpha)
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = energy
	if alpha < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


static func box(parent: Node3D, size: Vector3, pos: Vector3, material: Material, rot: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = material
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi


## Cylinder along local X when `along_x`, else upright.
static func cyl(parent: Node3D, radius: float, height: float, pos: Vector3, material: Material, along_x: bool = true, sides: int = 16) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = sides
	mesh.rings = 1
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = material
	mi.position = pos
	if along_x:
		mi.rotation = Vector3(0, 0, PI * 0.5)
	parent.add_child(mi)
	return mi
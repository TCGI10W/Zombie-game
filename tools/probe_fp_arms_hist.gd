extends SceneTree

const FPArmsRig := preload("res://scripts/player/fp_arms/FPArmsRig.gd")

func _init() -> void:
	var rig := (load("res://godot_characters/fp_arms_rig.glb") as PackedScene).instantiate() as Node3D
	root.add_child(rig)
	var own: Dictionary = {}
	for s in ["L", "R"]:
		own[s] = rig.find_child("FPArm%s" % s, true, false) as MeshInstance3D
	var built := (load("res://assets/models/weapons/vm_ak47.gltf") as PackedScene).instantiate() as Node3D
	root.add_child(built)
	for side in ["L", "R"]:
		var anchor := built.find_child("Arm%s" % side, true, false) as Node3D
		var frozen := anchor.find_child("GhostArm%s" % side, true, false) as MeshInstance3D
		var mine: MeshInstance3D = own[side]
		var a: PackedVector3Array = _sleeve(frozen)
		var b: PackedVector3Array = _sleeve(mine)
		var palm_a: Vector3 = _glove_c(frozen)
		var palm_b: Vector3 = _glove_c(mine)
		var da := PackedFloat32Array()
		var db := PackedFloat32Array()
		for p in a:
			da.append(p.distance_to(palm_a))
		for p in b:
			db.append(p.distance_to(palm_b))
		da.sort()
		db.sort()
		var line := " %s  n=%d/%d\n   frozen dist quantiles:" % [side, a.size(), b.size()]
		for q in [0.0, 0.05, 0.125, 0.25, 0.5, 0.75, 0.875, 0.95, 1.0]:
			line += " %.3f" % da[int(clampf(q, 0.0, 0.9999) * da.size())]
		line += "\n   rig    dist quantiles:"
		for q in [0.0, 0.05, 0.125, 0.25, 0.5, 0.75, 0.875, 0.95, 1.0]:
			line += " %.3f" % db[int(clampf(q, 0.0, 0.9999) * db.size())]
		print(line)
	quit()


func _sleeve(mi: MeshInstance3D) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in mi.mesh.get_surface_count():
		var m := mi.mesh.surface_get_material(i)
		if m == null or not String(m.resource_name).contains("Body_CT"):
			continue
		out.append_array(mi.mesh.surface_get_arrays(i)[Mesh.ARRAY_VERTEX])
	return out


func _glove_c(mi: MeshInstance3D) -> Vector3:
	var out := PackedVector3Array()
	for i in mi.mesh.get_surface_count():
		var m := mi.mesh.surface_get_material(i)
		if m == null or not String(m.resource_name).contains("Glove"):
			continue
		out.append_array(mi.mesh.surface_get_arrays(i)[Mesh.ARRAY_VERTEX])
	var s := Vector3.ZERO
	for p in out:
		s += p
	return s / maxf(1.0, out.size())

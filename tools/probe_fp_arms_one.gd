extends SceneTree

const FPArmsRig := preload("res://scripts/player/fp_arms/FPArmsRig.gd")

func _init() -> void:
	var rig := (load("res://godot_characters/fp_arms_rig.glb") as PackedScene).instantiate() as Node3D
	root.add_child(rig)
	var own: Dictionary = {}
	for s in ["L", "R"]:
		own[s] = rig.find_child("FPArm%s" % s, true, false) as MeshInstance3D
	var path := "res://assets/models/weapons/vm_ak47.gltf"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--weapon="):
			path = a.substr(9)
	var built := (load(path) as PackedScene).instantiate() as Node3D
	root.add_child(built)
	print("weapon ", path)
	for side in ["L", "R"]:
		var anchor := built.find_child("Arm%s" % side, true, false) as Node3D
		var frozen := anchor.find_child("GhostArm%s" % side, true, false) as MeshInstance3D
		var mine: MeshInstance3D = own[side]
		var ff: Transform3D = FPArmsRig._sleeve_frame(frozen)
		var rf: Transform3D = FPArmsRig._sleeve_frame(mine)
		var align: Transform3D = (frozen.transform * ff) * (mine.transform * rf).affine_inverse()
		print(" ", side, " frozen frame o=", ff.origin, " x=", ff.basis.x, " y=", ff.basis.y)
		print(" ", side, " rig    frame o=", rf.origin, " x=", rf.basis.x, " y=", rf.basis.y)
		print(" ", side, " align=", align)
		for part in ["sleeve", "glove"]:
			var a: PackedVector3Array = _part(frozen, part)
			var b: PackedVector3Array = _part(mine, part)
			var b2 := PackedVector3Array()
			for p in b:
				b2.append(align * p)
			var worst := 0.0
			var total := 0.0
			for p in a:
				var best := 1e9
				for q in b2:
					var d := p.distance_squared_to(q)
					if d < best:
						best = d
				total += sqrt(best)
				worst = maxf(worst, sqrt(best))
			var worst_r := 0.0
			var total_r := 0.0
			var strays := 0
			for q in b2:
				var best := 1e9
				for p in a:
					var d := q.distance_squared_to(p)
					if d < best:
						best = d
				total_r += sqrt(best)
				worst_r = maxf(worst_r, sqrt(best))
				if sqrt(best) > 0.03:
					strays += 1
			print("    %-6s n=%d/%d  A->B mean=%.4f max=%.4f | B->A mean=%.4f max=%.4f strays=%d" % [
				part, a.size(), b.size(), total / maxf(1.0, a.size()), worst,
				total_r / maxf(1.0, b2.size()), worst_r, strays])
			print("           boxA=%s boxB=%s" % [_bb(a), _bb(b2)])
	quit()


func _part(mi: MeshInstance3D, which: String) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in mi.mesh.get_surface_count():
		var m := mi.mesh.surface_get_material(i)
		var nm := String(m.resource_name) if m else ""
		var is_glove := nm.contains("Glove")
		if (which == "glove") != is_glove:
			continue
		var v: PackedVector3Array = mi.mesh.surface_get_arrays(i)[Mesh.ARRAY_VERTEX]
		out.append_array(v)
	return out


func _bb(v: PackedVector3Array) -> String:
	var b := AABB(v[0], Vector3.ZERO)
	for p in v:
		b = b.expand(p)
	return "(%.3f,%.3f,%.3f)-(%.3f,%.3f,%.3f)" % [b.position.x, b.position.y, b.position.z, b.end.x, b.end.y, b.end.z]

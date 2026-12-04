extends SceneTree
# Checks which Skeleton3D pose APIs this Godot build exposes and dumps the
# skinned FP arm rig so the runtime code can be written against real data.

func _init() -> void:
	var sk := Skeleton3D.new()
	for m in ["reset_bone_poses", "set_bone_global_pose", "get_bone_global_pose", "set_bone_pose_transform", "get_bone_pose_transform", "get_bone_global_rest", "set_bone_pose_position", "set_bone_pose_scale"]:
		print("Skeleton3D.%s = %s" % [m, sk.has_method(m)])
	sk.free()

	var ps := load("res://godot_characters/fp_arms_rig.glb") as PackedScene
	if ps == null:
		print("ARMS RIG MISSING")
		quit()
		return
	var inst := ps.instantiate()
	_dump(inst, 0)
	inst.free()
	quit()


func _dump(n: Node, depth: int) -> void:
	var line := "  ".repeat(depth) + str(n.name) + " [" + n.get_class() + "]"
	if n is Node3D:
		var t := (n as Node3D).transform
		line += " pos=%s rot=%s" % [t.origin, t.basis.get_euler()]
	print(line)
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		print("  ".repeat(depth + 1) + "skin=%s skeleton=%s" % [mi.skin, mi.skeleton])
		if mi.mesh:
			for s in mi.mesh.get_surface_count():
				var arr := mi.mesh.surface_get_arrays(s)
				var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var mat := mi.mesh.surface_get_material(s)
				print("  ".repeat(depth + 2) + "surf %d mat=%s verts=%d" % [s, mat.resource_name if mat else "null", v.size()])
	if n is Skeleton3D:
		var s := n as Skeleton3D
		for b in s.get_bone_count():
			print("  ".repeat(depth + 1) + "bone %2d %-26s parent=%2d gpos=%s" % [b, s.get_bone_name(b), s.get_bone_parent(b), s.get_bone_global_rest(b).origin])
	for c in n.get_children():
		_dump(c, depth + 1)

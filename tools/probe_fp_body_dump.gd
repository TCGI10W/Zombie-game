extends SceneTree
# Dumps the Godot-side structure of godot_characters/tactical_operator.glb:
# node tree, skeleton bone indices/rest poses, mesh surfaces and vertex counts.

func _init() -> void:
	var ps := load("res://godot_characters/tactical_operator.glb") as PackedScene
	var inst := ps.instantiate()
	_dump(inst, 0)
	inst.free()
	quit()


func _dump(n: Node, depth: int) -> void:
	var line := "  ".repeat(depth) + n.name + " [" + n.get_class() + "]"
	if n is Node3D:
		var t := (n as Node3D).transform
		line += " pos=%s rot=%s scale=%s" % [t.origin, t.basis.get_euler(), t.basis.get_scale()]
	print(line)
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		line = "  ".repeat(depth + 1) + "skin=%s skeleton=%s layers=%d shadow=%d" % [mi.skin, mi.skeleton, mi.layers, mi.cast_shadow]
		print(line)
		if mi.mesh:
			var total := 0
			for s in mi.mesh.get_surface_count():
				var arr := mi.mesh.surface_get_arrays(s)
				var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
				var ntri: int = (idx.size() if idx.size() > 0 else verts.size()) / 3
				total += ntri
				var mat := mi.mesh.surface_get_material(s)
				print("  ".repeat(depth + 2) + "surf %d mat=%s verts=%d tris=%d bones=%s" % [
					s, mat.resource_name if mat else "null", verts.size(), ntri,
					"yes" if arr[Mesh.ARRAY_BONES] != null else "no"])
			print("  ".repeat(depth + 2) + "TOTAL tris=%d" % total)
	if n is Skeleton3D:
		var sk := n as Skeleton3D
		for b in sk.get_bone_count():
			var gr := sk.get_bone_global_rest(b)
			print("  ".repeat(depth + 1) + "bone %2d %-26s parent=%2d gpos=%s len=%.4f" % [
				b, sk.get_bone_name(b), sk.get_bone_parent(b), gr.origin, gr.origin.length()])
	for c in n.get_children():
		_dump(c, depth + 1)

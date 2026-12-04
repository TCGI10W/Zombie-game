extends SceneTree

const FPArmsRig := preload("res://scripts/player/fp_arms/FPArmsRig.gd")
## Verifies the FP arms alignment: the skinned rig, once aligned onto each
## weapon's frozen arm mesh, must cover the same bounding box.

func _init() -> void:
	var rig_scene := load("res://godot_characters/fp_arms_rig.glb") as PackedScene
	var rig := rig_scene.instantiate() as Node3D
	root.add_child(rig)
	var sk := rig.find_child("Skeleton3D", true, false) as Skeleton3D
	var own: Dictionary = {}
	for s in ["L", "R"]:
		var mi := rig.find_child("FPArm%s" % s, true, false) as MeshInstance3D
		own[s] = mi
		print("RIG FPArm%s xf=", s, mi.transform, " surfaces=", mi.mesh.get_surface_count())
		for i in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(i)
			var v: PackedVector3Array = mi.mesh.surface_get_arrays(i)[Mesh.ARRAY_VERTEX]
			print("   surf", i, " mat=", (m.resource_name if m else "<null>"), " verts=", v.size())
	for side in ["L", "R"]:
		var f := FPArmsRig._sleeve_frame(own[side])
		print("RIG frame ", side, " origin=", f.origin, " x=", f.basis.x, " y=", f.basis.y)

	var files: Array[String] = []
	var dir := DirAccess.open("res://assets/models/weapons")
	for f in dir.get_files():
		if f.begins_with("vm_") and (f.ends_with(".gltf") or f.ends_with(".glb")):
			files.append("res://assets/models/weapons/" + f)
	files.sort()
	var limit := 999
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--limit="):
			limit = int(a.substr(8))
	files = files.slice(0, mini(limit, files.size()))
	print("weapon files: ", files.size())
	var bad := 0
	for path in files:
		var packed := load(path) as PackedScene
		if packed == null:
			print("  SKIP ", path)
			continue
		var built := packed.instantiate() as Node3D
		if built == null:
			print("  SKIP ", path)
			continue
		root.add_child(built)
		var line := "  %-34s" % path.get_file()
		for side in ["L", "R"]:
			var anchor := built.find_child("Arm%s" % side, true, false) as Node3D
			if anchor == null:
				line += " %s:no-anchor" % side
				continue
			var frozen := anchor.find_child("GhostArm%s" % side, true, false) as MeshInstance3D
			if frozen == null or frozen.mesh == null:
				line += " %s:no-mesh" % side
				continue
			var baked := frozen.transform * FPArmsRig._sleeve_frame(frozen)
			var mine: MeshInstance3D = own[side]
			var rigf := mine.transform * FPArmsRig._sleeve_frame(mine)
			var align := baked * rigf.affine_inverse()
			var a0 := _box(frozen, frozen.transform, true)
			var a1 := _box(mine, align * mine.transform, true)
			var d := Vector3(
				maxf(absf(a0.position.x - a1.position.x), absf(a0.end.x - a1.end.x)),
				maxf(absf(a0.position.y - a1.position.y), absf(a0.end.y - a1.end.y)),
				maxf(absf(a0.position.z - a1.position.z), absf(a0.end.z - a1.end.z)))
			if d.length() > 0.02:
				bad += 1
			line += " %s:%.4f" % [side, d.length()]
		print(line)
		built.queue_free()
	print("BAD alignments: ", bad)
	quit()


func _box(mi: MeshInstance3D, xf: Transform3D, glove_only: bool = false) -> AABB:
	var first := true
	var out := AABB()
	for i in mi.mesh.get_surface_count():
		var m := mi.mesh.surface_get_material(i)
		if glove_only and (m == null or not String(m.resource_name).contains("Glove")):
			continue
		var v: PackedVector3Array = mi.mesh.surface_get_arrays(i)[Mesh.ARRAY_VERTEX]
		for p in v:
			var q := xf * p
			if first:
				out = AABB(q, Vector3.ZERO)
				first = false
			else:
				out = out.expand(q)
	return out

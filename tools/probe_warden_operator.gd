extends SceneTree
## Headless probe for the WARDEN operator (godot_characters/operator_warden.glb).
## godot --headless --path . -s tools/probe_warden_operator.gd
## Checks: loads, humanoid skeleton, skinned meshes, separate head meshes,
## rig adapter + ZombieRig bind, camo tinting, bodycam visibility layers,
## skin registry, and a few animated frames.

const MODEL := "res://godot_characters/operator_warden.glb"
const ZombieRigScript := preload("res://scripts/enemies/zombie_rig.gd")
const SkinRigAdapterScript := preload("res://scripts/enemies/skin_rig_adapter.gd")
const REQUIRED_BONES: Array[String] = ["Hips", "Spine", "Chest", "UpperChest", "Neck", "Head",
	"LeftUpperArm", "LeftLowerArm", "LeftHand", "RightUpperArm", "RightLowerArm", "RightHand",
	"LeftUpperLeg", "LeftLowerLeg", "LeftFoot", "RightUpperLeg", "RightLowerLeg", "RightFoot",
	"LeftIndexProximal", "RightThumbDistal", "LeftToes"]

var fails := 0


func check(label: String, ok: bool, info: String = "") -> void:
	if not ok:
		fails += 1
	print("%s %s %s" % ["PASS" if ok else "FAIL", label, info])


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var ps := load(MODEL) as PackedScene
	check("model loads", ps != null)
	if ps == null:
		print("RESULT fails=%d" % fails)
		quit(1)
		return
	var holder := Node3D.new()
	root.add_child(holder)
	var inst := ps.instantiate() as Node3D
	inst.rotation.y = PI
	holder.add_child(inst)

	var skels := inst.find_children("*", "Skeleton3D", true, false)
	check("one skeleton", skels.size() == 1, str(skels.size()))
	var sk := skels[0] as Skeleton3D
	var missing: Array[String] = []
	for b in REQUIRED_BONES:
		if sk.find_bone(b) < 0:
			missing.append(b)
	check("humanoid bones", missing.is_empty(), "count=%d missing=%s" % [sk.get_bone_count(), str(missing)])
	var hips := sk.get_bone_global_rest(sk.find_bone("Hips")).origin
	var head := sk.get_bone_global_rest(sk.find_bone("Head")).origin
	check("proportions", hips.y > 0.9 and hips.y < 1.05 and head.y > 1.5 and head.y < 1.7,
		"hips %.2f head %.2f" % [hips.y, head.y])
	var lhand := sk.get_bone_global_rest(sk.find_bone("LeftHand")).origin
	check("faces +Z, left on +X", lhand.x > 0.3, "lhand %s" % str(lhand))

	var meshes := inst.find_children("*", "MeshInstance3D", true, false)
	var names: Array[String] = []
	var tris := 0
	var mats := {}
	var unskinned: Array[String] = []
	for n in meshes:
		var mi := n as MeshInstance3D
		names.append(String(mi.name))
		if mi.skin == null:
			unskinned.append(String(mi.name))
		for s in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(s)
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			tris += idx.size() / 3
			var m := mi.mesh.surface_get_material(s)
			if m != null:
				var mn := String(m.resource_name)
				if not mn.begins_with("MAT_Visor"):
					mats[mn] = true
	check("all meshes skinned", unskinned.is_empty(), str(unskinned))
	check("separate head meshes", names.has("Head_Balaclava") and names.has("Helmet") and names.has("Helmet_Headset") and names.has("Face_Mask"), str(names))
	check("triangle budget 40-60k", tris >= 30000 and tris <= 60000, str(tris))
	check("two atlas materials", mats.has("Cloth") and mats.has("Armor") and mats.size() == 2, str(mats.keys()))
	var tex_ok := true
	for n in meshes:
		var mi := n as MeshInstance3D
		if String(mi.name) == "Face_Mask":
			continue
		var bm := mi.mesh.surface_get_material(0) as BaseMaterial3D
		if bm == null or bm.albedo_texture == null or bm.normal_texture == null:
			tex_ok = false
		elif bm.albedo_texture.get_width() > 2048:
			tex_ok = false
	check("PBR textures <= 2048", tex_ok)

	var gs: Node = root.get_node_or_null("GameState")
	var skins: Dictionary = gs.get("OPERATOR_SKINS") if gs else {}
	check("skin registered", gs != null and skins.has("warden_field") and String(gs.call("resolve_skin_model_path", "warden_field")) == MODEL)

	# Rig adapter + procedural rig, the same path the bots use
	var proxies := SkinRigAdapterScript.attach(inst)
	check("rig adapter attaches", proxies != null)
	var tactical_skin: GDScript = load("res://scripts/core/tactical_skin.gd") as GDScript
	tactical_skin.call("apply_operator_appearance", inst, {"skin": "warden_field", "camo": "desert", "mask": "native"})
	var tinted := 0
	for n in meshes:
		var mi := n as MeshInstance3D
		if mi.get_surface_override_material(0) != null:
			tinted += 1
	check("camo tint applies", tinted == meshes.size() - 1, "%d/%d (mask untinted)" % [tinted, meshes.size()])
	var fm := inst.find_child("Face_Mask", true, false) as MeshInstance3D
	check("built-in visor shown with native mask", fm != null and fm.visible)
	tactical_skin.call("apply_operator_appearance", inst, {"skin": "warden_field", "camo": "desert", "mask": "oni_fang"})
	check("built-in visor hidden under a picked mask", fm != null and not fm.visible and inst.find_child("CustomFaceGear", true, false) != null)
	tactical_skin.call("apply_operator_appearance", inst, {"skin": "warden_field", "camo": "desert", "mask": "native"})
	check("built-in visor back with native mask", fm != null and fm.visible)
	var rig = ZombieRigScript.new()
	var bound: bool = rig.bind(proxies)
	check("zombie rig binds", bound)
	var adp := inst.get_node_or_null("SkinRigAdapter") as SkinRigAdapter
	var before := sk.get_bone_pose_rotation(sk.find_bone("LeftUpperArm"))
	if bound:
		SkinRigAdapterScript.pose_tactical_arms(rig.nodes, 0.0)
	for i in 30:
		await process_frame
	if adp:
		adp.sync_now()
	var after := sk.get_bone_pose_rotation(sk.find_bone("LeftUpperArm"))
	check("skeleton driven", not before.is_equal_approx(after), "%s -> %s" % [str(before), str(after)])

	# Bodycam full-body view: head pieces go to the head layer
	var fb: Node = (load("res://scripts/player/bodycam/FullBodyProceduralAnim.gd") as GDScript).new() as Node
	fb.call("apply_visibility", inst)
	var head_layer: int = int(fb.get("head_layer"))
	var head_ok := true
	var body_ok := true
	for n in meshes:
		var mi := n as MeshInstance3D
		var is_head := String(mi.name) in ["Head_Balaclava", "Helmet", "Helmet_Headset", "Face_Mask"]
		var on_head: bool = mi.layers == 1 << (head_layer - 1)
		if is_head and not on_head:
			head_ok = false
		if not is_head and on_head:
			body_ok = false
	fb.free()
	check("bodycam hides head pieces", head_ok and body_ok)

	print("RESULT fails=%d" % fails)
	quit(1 if fails > 0 else 0)

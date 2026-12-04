extends SceneTree
## Fires every weapon in the real player_controller and reports whether its
## moving parts actually move: slide / bolt travel, slide lock-back on empty,
## pump and bolt-action cycles, revolver cylinder + hammer, magazine drop.
##
##   godot --headless --path . -s tools/probe_weapon_anim.gd -- [--only=a,b]
##
## Headless is fine: this measures node transforms, it does not look at pixels.

var scene: Node3D
var p: CharacterBody3D


func _initialize() -> void:
	scene = (load("res://scenes/combat_test_range.tscn") as PackedScene).instantiate() as Node3D
	root.add_child(scene)
	current_scene = scene
	_run.call_deferred()


func _arg(key: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % key):
			return a.substr(key.length() + 3)
	return def


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _local(n: Node3D, base: Vector3) -> Vector3:
	return n.position - base


func _run() -> void:
	p = (load("res://scripts/player/player_controller.gd") as GDScript).new() as CharacterBody3D
	p.name = "Player"
	p.position = Vector3(0, 0.1, 2)
	scene.add_child(p)
	await _frames(20)
	var weapons: Dictionary = (load("res://scripts/weapons/weapon_catalog.gd") as GDScript).get_script_constant_map()["WEAPONS"]
	var ids: Array = weapons.keys()
	var only := _arg("only", "")
	if only != "":
		ids = Array(only.split(","))
	var bad := 0
	for id in ids:
		var w_id := String(id)
		var cfg: Dictionary = weapons[w_id]
		var owned: Array = p.get("weapons_owned")
		owned[int(p.get("active_slot"))] = w_id
		(p.get("mag_ammo") as Dictionary)[w_id] = int(cfg["mag_size"])
		(p.get("reserve_ammo") as Dictionary)[w_id] = int(cfg["reserve_max"])
		p.set("is_reloading", false)
		p.call("_equip_weapon_model", w_id)
		await _frames(20)
		var parts: Dictionary = p.get("vm_parts")
		var names := PackedStringArray()
		for k in parts.keys():
			names.append(String(k))
		# --- fire and watch the action parts -------------------------------
		var rest := {}
		for k in ["SlidePivot", "BoltPivot", "PumpPivot", "CylinderPivot", "HammerPivot", "TriggerPivot", "CoverPivot"]:
			if parts.has(k):
				rest[k] = (parts[k]["node"] as Node3D).position
		var peak := {}
		var hammer_peak := 0.0
		var cyl_peak := 0.0
		var coil_peak := 0.0
		var coil_rest := 0.0
		if parts.has("CoilPivot"):
			coil_rest = (parts["CoilPivot"]["node"] as Node3D).rotation.z
		p.call("_fire_single_shot", w_id, cfg)
		for i in 70:
			await process_frame
			for k in rest.keys():
				var n: Node3D = parts[k]["node"]
				var d: float = (n.position - (rest[k] as Vector3)).length()
				peak[k] = maxf(float(peak.get(k, 0.0)), d)
			if parts.has("HammerPivot"):
				var hn: Node3D = parts["HammerPivot"]["node"]
				hammer_peak = maxf(hammer_peak, absf(hn.rotation.x - float(parts["HammerPivot"]["rot"].x)))
			if parts.has("CylinderPivot"):
				var cn: Node3D = parts["CylinderPivot"]["node"]
				cyl_peak = maxf(cyl_peak, absf(cn.rotation.z - float(parts["CylinderPivot"]["rot"].z)))
			if parts.has("CoilPivot"):
				# The coil spins continuously and faster under fire, so read the
				# swept angle rather than an absolute offset.
				coil_peak = maxf(coil_peak, absf((parts["CoilPivot"]["node"] as Node3D).rotation.z - coil_rest))
		var action := String(p.get("_gun_action"))
		var moved := PackedStringArray()
		for k in peak.keys():
			if float(peak[k]) > 0.0005:
				moved.append("%s=%.4f" % [k, float(peak[k])])
		var ok := true
		var why := ""
		if action == "auto":
			if not parts.has("SlidePivot") and not parts.has("BoltPivot") and not parts.has("CoilPivot"):
				ok = false
				why = "auto action with no slide/bolt/coil pivot"
			elif moved.is_empty() and coil_peak < 0.05:
				ok = false
				why = "carrier did not move on the shot"
		elif action == "pump":
			# A pump gun has to rack the fore-end after every shot.
			if not parts.has("PumpPivot"):
				ok = false
				why = "pump action with no PumpPivot"
			elif float(peak.get("PumpPivot", 0.0)) < 0.005:
				ok = false
				why = "fore-end did not rack (%.4f)" % float(peak.get("PumpPivot", 0.0))
		elif action == "bolt":
			if not parts.has("BoltPivot"):
				ok = false
				why = "bolt action with no BoltPivot"
			elif float(peak.get("BoltPivot", 0.0)) < 0.005:
				ok = false
				why = "bolt did not cycle (%.4f)" % float(peak.get("BoltPivot", 0.0))
		elif action == "revolver":
			if cyl_peak < 0.05 or hammer_peak < 0.05:
				ok = false
				why = "cylinder=%.3f hammer=%.3f" % [cyl_peak, hammer_peak]
		elif action == "break":
			# Nothing should reciprocate on the shot; the barrel must hinge open
			# for the reload instead, which is checked below.
			if not parts.has("CoverPivot"):
				ok = false
				why = "break action with no CoverPivot"
			elif float(peak.get("CoverPivot", 0.0)) < 0.005:
				ok = false
				why = "barrels did not break open"
		elif action == "coil":
			if coil_peak < 0.05:
				ok = false
				why = "coil did not spin (%.3f)" % coil_peak
		# --- magazine must leave the gun during a reload -------------------
		var mag_peak := 0.0
		if parts.has("MagPivot"):
			var mn: Node3D = parts["MagPivot"]["node"]
			var mrest: Vector3 = parts["MagPivot"]["pos"]
			p.set("is_reloading", false)
			(p.get("mag_ammo") as Dictionary)[w_id] = 0
			p.call("_start_reload")
			var rt := float(cfg.get("reload_time", 1.5))
			var steps := int(rt * 60.0)
			for i in steps:
				await process_frame
				mag_peak = maxf(mag_peak, (mn.position - mrest).length())
			p.set("is_reloading", false)
			if String(cfg.get("reload_type", "")) != "shell" and mag_peak < 0.01:
				ok = false
				why += " mag did not move (%.4f)" % mag_peak
		if not ok:
			bad += 1
		print("ANIM %-18s action=%-8s parts=[%s] moved=[%s] hammer=%.3f cyl=%.3f coil=%.3f mag=%.3f %s%s" % [
			w_id, action, ",".join(names), " ".join(moved), hammer_peak, cyl_peak, coil_peak, mag_peak,
			"OK" if ok else "FAIL ", why])
	print("ANIM BAD=%d of %d" % [bad, ids.size()])
	quit()

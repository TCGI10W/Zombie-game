extends SceneTree
## Builds the holographic map assets for the tactical menu briefing:
##   resources/maps/holo_<id>.res      merged miniature blockout (ArrayMesh)
##   assets/ui/blueprints/bp_<id>.png  overhead blueprint for the dossier card
## Run: godot --headless --path . --script res://tools/build_holo_meshes.gd
## Blockout data mirrors the arena dioramas in scripts/ui/menu_preview_gen.gd
## (terrain + architecture only; pins/spawn beacons are spawned live by
## MapBriefingController from MapData.objective_points).

const OUT_MESH := "res://resources/maps/"
const OUT_BP := "res://assets/ui/blueprints/"
const K := 1.0 / 38.0 # substation real-metre -> diorama scale

const CYAN := Color(0.0, 0.898, 1.0)
const AMBER := Color(1.0, 0.541, 0.0)
const BP_BG := Color(0.012, 0.035, 0.06, 1.0)


func _init() -> void:
	DirAccess.make_dir_recursive_absolute(OUT_MESH)
	DirAccess.make_dir_recursive_absolute(OUT_BP)
	var maps := {
		"nacht": _nacht(),
		"dockyard": _dockyard(),
		"black_site": _black_site(),
		"quarry": _quarry(),
		"substation": _substation(),
		"killhouse": _killhouse(),
		"scrapyard": _scrapyard(),
		"crossfire": _crossfire(),
		"terminal": _terminal(),
		"highway": _highway(),
		"airbase": _airbase(),
	}
	for id in maps.keys():
		var prims: Array = maps[id]
		var mesh := _merge(prims)
		var mp := OUT_MESH + "holo_%s.res" % id
		var err := ResourceSaver.save(mesh, mp)
		print("%s: %d prims -> %s (%s, %d verts)" % [id, prims.size(), mp, error_string(err), mesh.surface_get_array_len(0)])
		var bp := _blueprint(prims)
		var bp_path := OUT_BP + "bp_%s.png" % id
		print("  blueprint %s (%s)" % [bp_path, error_string(bp.save_png(bp_path))])
	quit()


# ------------------------------------------------------------------ merging

func _merge(prims: Array) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for p in prims:
		var m: Mesh
		match String(p["kind"]):
			"box":
				var bm := BoxMesh.new()
				bm.size = p["size"]
				m = bm
			"cyl":
				var cm := CylinderMesh.new()
				cm.top_radius = p["r"]
				cm.bottom_radius = p["r"]
				cm.height = p["h"]
				cm.radial_segments = 20
				m = cm
			"sph":
				var sm := SphereMesh.new()
				sm.radius = p["r"]
				sm.height = float(p["r"]) * 2.0
				m = sm
		var xf := Transform3D(Basis.from_euler(p.get("rot", Vector3.ZERO)), p["pos"])
		st.append_from(m, 0, xf)
	st.index()
	return st.commit()


# ---------------------------------------------------------------- blueprints

func _blueprint(prims: Array) -> Image:
	var img := Image.create(512, 400, false, Image.FORMAT_RGBA8)
	img.fill(BP_BG)
	for gx in range(0, 512, 32):
		img.fill_rect(Rect2i(gx, 0, 1, 400), Color(0.0, 0.45, 0.55, 0.16))
	for gy in range(0, 400, 32):
		img.fill_rect(Rect2i(0, gy, 512, 1), Color(0.0, 0.45, 0.55, 0.16))
	# Sort low -> tall so taller footprints overwrite lower ones.
	var sorted := prims.duplicate()
	sorted.sort_custom(func(a, b): return float(a.get("h", a.get("size", Vector3.ONE).y)) < float(b.get("h", b.get("size", Vector3.ONE).y)))
	for p in sorted:
		var h: float = float(p.get("h", p.get("size", Vector3.ONE).y))
		var col := BP_BG.lerp(CYAN.lerp(Color.WHITE, clampf(h / 0.6, 0.0, 0.6)), clampf(0.25 + h * 1.4, 0.25, 0.95))
		var c := _to_px(p["pos"])
		if String(p["kind"]) == "box":
			var s: Vector3 = p["size"]
			var half := Vector2(s.x, s.z) * 190.0
			img.fill_rect(Rect2i(Vector2i(c - half), Vector2i(half * 2.0)), col)
		else:
			var r: float = float(p["r"]) * 190.0
			_disc(img, c, r, col)
	# Objective + spawn markers (same local points as MapData.objective_points).
	var objs := [Vector3(-0.48, 0, -0.10), Vector3(0, 0, 0), Vector3(0.48, 0, 0.10)]
	var spawns := [Vector3(0, 0, -0.76), Vector3(0, 0, 0.76)]
	for o in objs:
		_disc(img, _to_px(o), 6.0, AMBER)
		_ring(img, _to_px(o), 10.0, AMBER)
	for s in spawns:
		_disc(img, _to_px(s), 5.0, CYAN)
		_ring(img, _to_px(s), 9.0, CYAN)
	# Frame.
	img.fill_rect(Rect2i(0, 0, 512, 2), Color(CYAN, 0.5))
	img.fill_rect(Rect2i(0, 398, 512, 2), Color(CYAN, 0.5))
	img.fill_rect(Rect2i(0, 0, 2, 400), Color(CYAN, 0.5))
	img.fill_rect(Rect2i(510, 0, 2, 400), Color(CYAN, 0.5))
	return img


func _to_px(p: Vector3) -> Vector2:
	return Vector2(256.0 + p.x * 190.0, 200.0 + p.z * 190.0)


func _disc(img: Image, c: Vector2, r: float, col: Color) -> void:
	for y in range(maxi(0, int(c.y - r)), mini(399, int(c.y + r)) + 1):
		for x in range(maxi(0, int(c.x - r)), mini(511, int(c.x + r)) + 1):
			if Vector2(x, y).distance_to(c) <= r:
				img.set_pixel(x, y, col)


func _ring(img: Image, c: Vector2, r: float, col: Color) -> void:
	for y in range(maxi(0, int(c.y - r - 1)), mini(399, int(c.y + r + 1)) + 1):
		for x in range(maxi(0, int(c.x - r - 1)), mini(511, int(c.x + r + 1)) + 1):
			var d := Vector2(x, y).distance_to(c)
			if d <= r and d >= r - 1.5:
				img.set_pixel(x, y, col)


# ------------------------------------------------------------------ blockouts

func _box(size: Vector3, pos: Vector3, rot: Vector3 = Vector3.ZERO) -> Dictionary:
	return {"kind": "box", "size": size, "pos": pos, "rot": rot}


func _cyl(r: float, h: float, pos: Vector3, rot: Vector3 = Vector3.ZERO) -> Dictionary:
	return {"kind": "cyl", "r": r, "h": h, "pos": pos, "rot": rot}


func _nacht() -> Array:
	return [
		_box(Vector3(2.35, 0.06, 1.95), Vector3(0, 0, 0)),
		_box(Vector3(2.35, 0.16, 0.07), Vector3(0, 0.10, -0.94)),
		_box(Vector3(2.35, 0.16, 0.07), Vector3(0, 0.10, 0.94)),
		_cyl(0.24, 0.04, Vector3(0, 0.04, 0)),
		_box(Vector3(0.11, 0.36, 0.11), Vector3(0, 0.21, 0)),
		_box(Vector3(0.42, 0.26, 0.52), Vector3(0.76, 0.15, 0)),
		_box(Vector3(0.16, 0.48, 0.16), Vector3(0.78, 0.26, -0.18)),
		_box(Vector3(0.38, 0.22, 0.54), Vector3(-0.76, 0.13, 0.05)),
		_box(Vector3(0.14, 0.14, 0.36), Vector3(-0.48, 0.09, -0.15)),
		_box(Vector3(0.64, 0.22, 0.34), Vector3(-0.05, 0.13, -0.64)),
		_box(Vector3(0.60, 0.20, 0.32), Vector3(0.05, 0.12, 0.64)),
	]


func _dockyard() -> Array:
	var out: Array = [
		_box(Vector3(2.40, 0.03, 2.00), Vector3(0, -0.01, 0)),
		_box(Vector3(2.26, 0.08, 1.56), Vector3(0, 0.02, 0)),
		_cyl(0.28, 0.06, Vector3(0, 0.08, -0.66)),
		_box(Vector3(0.16, 0.01, 0.04), Vector3(0, 0.115, -0.66)),
	]
	for cx in [-0.46, 0.46]:
		out.append(_box(Vector3(0.07, 0.52, 0.07), Vector3(cx, 0.30, -0.32)))
		out.append(_box(Vector3(0.07, 0.52, 0.07), Vector3(cx, 0.30, 0.32)))
		out.append(_box(Vector3(0.10, 0.06, 0.88), Vector3(cx, 0.56, 0)))
	out.append(_box(Vector3(0.28, 0.14, 0.14), Vector3(-0.32, 0.13, 0)))
	out.append(_box(Vector3(0.28, 0.14, 0.14), Vector3(0.32, 0.13, 0)))
	out.append(_box(Vector3(0.16, 0.14, 0.32), Vector3(0, 0.13, 0.38)))
	out.append(_box(Vector3(0.16, 0.14, 0.30), Vector3(-0.68, 0.13, -0.22)))
	out.append(_box(Vector3(0.16, 0.14, 0.30), Vector3(0.68, 0.13, 0.22)))
	return out


func _black_site() -> Array:
	var out: Array = [
		_box(Vector3(2.40, 0.05, 2.00), Vector3(0, 0, 0)),
		_box(Vector3(1.85, 0.04, 1.55), Vector3(0, 0.03, 0)),
		_cyl(0.30, 0.05, Vector3(0, 0.06, 0)),
		_box(Vector3(0.22, 0.26, 0.22), Vector3(0, 0.18, 0)),
		{"kind": "sph", "r": 0.22, "pos": Vector3(0, 0.18, -0.62)},
	]
	for cz in [-0.24, 0.24]:
		out.append(_cyl(0.12, 0.34, Vector3(-0.74, 0.20, cz)))
		out.append(_cyl(0.12, 0.30, Vector3(0.74, 0.18, cz)))
	return out


func _quarry() -> Array:
	var out: Array = [
		_box(Vector3(2.40, 0.05, 2.00), Vector3(0, 0, 0)),
		_box(Vector3(0.32, 0.26, 1.80), Vector3(-1.02, 0.14, 0)),
		_box(Vector3(0.32, 0.26, 1.80), Vector3(1.02, 0.14, 0)),
	]
	for rx in [-0.26, 0.26]:
		out.append(_cyl(0.11, 0.54, Vector3(rx, 0.29, -0.18)))
		out.append(_cyl(0.05, 0.12, Vector3(rx, 0.60, -0.18)))
	out.append(_box(Vector3(0.95, 0.05, 0.16), Vector3(0, 0.22, -0.18)))
	out.append(_cyl(0.04, 1.40, Vector3(0, 0.08, 0.38), Vector3(0, 0, PI * 0.5)))
	out.append(_box(Vector3(0.38, 0.20, 0.28), Vector3(-0.56, 0.12, 0.44)))
	out.append(_box(Vector3(0.38, 0.20, 0.28), Vector3(0.56, 0.12, 0.44)))
	return out


func _substation() -> Array:
	var out: Array = [
		_box(Vector3(90.0 * K, 0.05, 64.0 * K), Vector3(0, 0, 0)),
		_box(Vector3(24.0 * K, 0.02, 18.0 * K), Vector3(0, 0.03, 0)),
		_box(Vector3(6.06 * K, 2.59 * K, 2.44 * K), Vector3(-5.6 * K, 0.06, -3.7 * K), Vector3(0, deg_to_rad(22.0), 0)),
		_box(Vector3(6.06 * K, 2.59 * K, 2.44 * K), Vector3(5.6 * K, 0.06, 3.7 * K), Vector3(0, deg_to_rad(-15.0), 0)),
		_box(Vector3(37.5 * K, 0.03, 2.4 * K), Vector3(-4.05 * K, 4.2 * K + 0.03, 0)),
		_box(Vector3(9.0 * K, 4.3 * K, 36.6 * K), Vector3(-18.7 * K, 2.15 * K + 0.03, 0)),
		_box(Vector3(0.3 * K, 3.6 * K, 36.0 * K), Vector3(17.15 * K, 1.8 * K + 0.03, 0)),
	]
	for tz in [8.0, 14.0]:
		out.append(_cyl(1.5 * K, 3.8 * K, Vector3(38.5 * K, 1.9 * K + 0.03, tz * K)))
	out.append(_box(Vector3(10.0 * K, 1.2 * K, 8.0 * K), Vector3(40.0 * K, 0.6 * K + 0.03, -16.0 * K)))
	for sz in [-1.0, 1.0]:
		out.append(_box(Vector3(18.0 * K, 3.6 * K, 0.3 * K), Vector3(0, 1.8 * K + 0.03, sz * 21.85 * K)))
		out.append(_cyl(0.03, 0.05, Vector3(0, 8.0 * K, sz * 10.5 * K)))
	return out


func _killhouse() -> Array:
	var out: Array = [
		_box(Vector3(2.30, 0.05, 1.95), Vector3(0, 0, 0)),
		_box(Vector3(0.96, 0.03, 0.84), Vector3(0, 0.035, 0)),
		_box(Vector3(0.28, 0.14, 0.28), Vector3(0, 0.18, 0)),
		_box(Vector3(0.26, 0.03, 0.10), Vector3(-0.27, 0.10, -0.18), Vector3(0, 0, deg_to_rad(18.0))),
		_box(Vector3(0.26, 0.03, 0.10), Vector3(0.27, 0.10, 0.18), Vector3(0, 0, deg_to_rad(-18.0))),
		_box(Vector3(0.94, 0.14, 0.03), Vector3(0, 0.10, -0.41)),
		_box(Vector3(0.94, 0.14, 0.03), Vector3(0, 0.10, 0.41)),
		_box(Vector3(0.03, 0.14, 0.78), Vector3(-0.47, 0.10, 0)),
		_box(Vector3(0.03, 0.14, 0.78), Vector3(0.47, 0.10, 0)),
		_box(Vector3(0.26, 0.11, 0.11), Vector3(-0.30, 0.08, -0.50)),
		_box(Vector3(0.26, 0.11, 0.11), Vector3(0.30, 0.08, 0.50)),
		_box(Vector3(0.26, 0.11, 0.12), Vector3(0.76, 0.08, -0.66)),
		_box(Vector3(0.26, 0.11, 0.12), Vector3(-0.76, 0.08, 0.66)),
	]
	return out


func _scrapyard() -> Array:
	var out: Array = [
		_box(Vector3(2.36, 0.05, 1.98), Vector3(0, 0, 0)),
		_cyl(0.08, 0.54, Vector3(-0.04, 0.10, -0.17), Vector3(0, deg_to_rad(-10.0), PI * 0.5)),
		_cyl(0.08, 0.54, Vector3(0.04, 0.10, 0.17), Vector3(0, deg_to_rad(10.0), PI * 0.5)),
		_box(Vector3(0.56, 0.18, 0.14), Vector3(0, 0.14, -0.46)),
		_box(Vector3(0.22, 0.16, 0.62), Vector3(0.62, 0.10, 0)),
		_cyl(0.045, 0.18, Vector3(-0.62, 0.07, -0.15), Vector3(PI * 0.5, 0, 0)),
		_cyl(0.045, 0.18, Vector3(-0.62, 0.07, 0.15), Vector3(PI * 0.5, 0, 0)),
		_box(Vector3(0.28, 0.11, 0.22), Vector3(0.78, 0.08, -0.68)),
		_box(Vector3(0.28, 0.11, 0.22), Vector3(-0.78, 0.08, 0.68)),
	]
	return out


func _crossfire() -> Array:
	var out: Array = [
		_box(Vector3(2.40, 0.05, 1.84), Vector3(0, 0, 0)),
		_box(Vector3(0.56, 0.03, 0.50), Vector3(0, 0.04, 0)),
		_cyl(0.05, 0.18, Vector3(0, 0.12, 0)),
		_box(Vector3(0.36, 0.24, 0.34), Vector3(-0.42, 0.14, -0.34)),
		_box(Vector3(0.36, 0.24, 0.34), Vector3(0.42, 0.14, 0.34)),
		_box(Vector3(0.62, 0.14, 0.16), Vector3(0.12, 0.10, -0.49)),
		_box(Vector3(0.62, 0.13, 0.16), Vector3(-0.12, 0.09, 0.49)),
		_box(Vector3(0.08, 0.09, 0.18), Vector3(-0.70, 0.07, 0.03)),
		_box(Vector3(0.08, 0.09, 0.18), Vector3(0.70, 0.07, -0.03)),
		_box(Vector3(0.36, 0.12, 0.28), Vector3(0.74, 0.08, -0.58)),
		_box(Vector3(0.36, 0.12, 0.28), Vector3(-0.74, 0.08, 0.58)),
	]
	return out


func _terminal() -> Array:
	var out: Array = [
		_box(Vector3(2.42, 0.05, 1.84), Vector3(0, 0, 0)),
		_box(Vector3(1.30, 0.20, 0.22), Vector3(0, 0.12, -0.45)),
		_box(Vector3(1.30, 0.20, 0.22), Vector3(0, 0.12, 0.45)),
		_box(Vector3(0.30, 0.20, 0.72), Vector3(-0.50, 0.12, 0)),
		_box(Vector3(0.30, 0.20, 0.72), Vector3(0.50, 0.12, 0)),
		_box(Vector3(0.42, 0.08, 0.09), Vector3(0, 0.07, -0.11)),
		_box(Vector3(0.42, 0.08, 0.09), Vector3(0, 0.07, 0.11)),
		_box(Vector3(0.18, 0.09, 0.28), Vector3(0.84, 0.07, -0.58)),
		_box(Vector3(0.18, 0.09, 0.28), Vector3(-0.84, 0.07, 0.58)),
	]
	return out


func _highway() -> Array:
	var out: Array = [
		_box(Vector3(2.46, 0.05, 1.80), Vector3(0, 0, 0)),
		_box(Vector3(1.06, 0.05, 0.26), Vector3(0, 0.16, 0)),
		_box(Vector3(0.24, 0.04, 0.22), Vector3(-0.62, 0.09, 0), Vector3(0, 0, deg_to_rad(18.0))),
		_box(Vector3(0.24, 0.04, 0.22), Vector3(0.62, 0.09, 0), Vector3(0, 0, deg_to_rad(-18.0))),
		_box(Vector3(0.26, 0.22, 0.22), Vector3(-0.60, 0.13, -0.40)),
		_box(Vector3(0.24, 0.14, 0.24), Vector3(0.55, 0.10, 0.42)),
		_box(Vector3(0.44, 0.04, 0.22), Vector3(0, 0.04, 0.42)),
		_box(Vector3(0.46, 0.10, 0.34), Vector3(0.76, 0.08, -0.54)),
		_box(Vector3(0.46, 0.10, 0.34), Vector3(-0.76, 0.08, 0.54)),
	]
	return out


func _airbase() -> Array:
	var out: Array = [
		_box(Vector3(2.48, 0.05, 1.84), Vector3(0, 0, 0)),
		_box(Vector3(1.80, 0.02, 0.34), Vector3(0, 0.03, 0)),
		_cyl(0.14, 0.26, Vector3(-0.34, 0.12, 0), Vector3(0, 0, PI * 0.5)),
		_cyl(0.14, 0.26, Vector3(0.34, 0.12, 0), Vector3(0, 0, PI * 0.5)),
		_box(Vector3(0.26, 0.24, 0.16), Vector3(0, 0.14, -0.34)),
		_box(Vector3(0.28, 0.10, 0.28), Vector3(0.72, 0.08, -0.45)),
		_cyl(0.06, 0.16, Vector3(-0.36, 0.11, -0.58)),
		_cyl(0.06, 0.16, Vector3(0.36, 0.11, -0.58)),
		_box(Vector3(0.68, 0.03, 0.16), Vector3(0, 0.03, 0.36)),
		_box(Vector3(0.40, 0.10, 0.28), Vector3(-0.74, 0.08, 0.56)),
	]
	return out
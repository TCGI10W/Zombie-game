class_name HorrorArena
extends BunkerArena
## BLACKWATER SANATORIUM -- the HORROR-mode arena.
##
## A brand-new layout, not the shared Nacht bunker: a 3x3 block of nine
## sanatorium rooms (boiler house, chapel, laundry, west/east wards, atrium,
## yard, morgue, kitchen) under one roof, joined by open archways. Zombies come
## in through boarded windows on the outer walls only.
##
## Everything that made the old horror lighting fight itself is gone:
##   * no horror darkness baseline is applied here (the director owns the
##     Environment, once, from the difficulty)
##   * every lamp is registered with `HorrorLightGrid`; this class never
##     writes a lamp's energy again
##   * `_process` is overridden so BunkerArena's lamp writer cannot run
##
## Reuses BunkerArena's geometry / prop / navigation helpers so the wave
## manager, player, HUD and net code keep the exact same arena contract.

const LightGridScript := preload("res://scripts/horror/light_grid.gd")
const BreakerScript := preload("res://scripts/horror/breaker_box.gd")

const X0 := -40.0
const X1 := -13.0
const X2 := 13.0
const X3 := 40.0
const Z0 := -34.0
const Z1 := -11.0
const Z2 := 11.0
const Z3 := 34.0
const ROOF_Y := 5.2

## zone id -> [col, row] in the 3x3 block
const CELLS := {
	"boiler": [0, 0], "chapel": [1, 0], "laundry": [2, 0],
	"ward_w": [0, 1], "atrium": [1, 1], "ward_e": [2, 1],
	"yard": [0, 2], "morgue": [1, 2], "kitchen": [2, 2],
}

## Archways between rooms. boiler<->chapel and kitchen<->morgue are sealed so
## the corner rooms are dead ends you have to commit to.
const LINKS := [
	["boiler", "ward_w"], ["chapel", "atrium"], ["laundry", "ward_e"],
	["ward_w", "atrium"], ["atrium", "ward_e"], ["yard", "ward_w"],
	["atrium", "morgue"], ["ward_e", "kitchen"],
	["laundry", "chapel"], ["yard", "morgue"],
]

## Barricaded windows on the OUTER walls: [zone, wall "n"/"s"/"w"/"e", distance along it]
const WINDOWS := [
	["boiler", "n", 8.0], ["boiler", "n", 19.0], ["boiler", "w", 11.5],
	["chapel", "n", 7.0], ["chapel", "n", 20.0],
	["laundry", "n", 13.5], ["laundry", "e", 11.5],
	["ward_w", "w", 7.0], ["ward_w", "w", 16.0],
	["ward_e", "e", 7.0], ["ward_e", "e", 16.0],
	["yard", "w", 11.5], ["yard", "s", 13.5],
	["morgue", "s", 7.0], ["morgue", "s", 20.0],
	["kitchen", "s", 13.5], ["kitchen", "e", 11.5],
]

var light_grid: HorrorLightGrid
var breakers: Dictionary = {} # zone id -> breaker node
var zone_centers: Dictionary = {}


func _init() -> void:
	zones_open = {}
	zone_names = {}
	for z in CELLS:
		zones_open[z] = true
		zone_names[z] = String(z).to_upper().replace("_", " ")
	zone_names["ward_w"] = "WEST WARD"
	zone_names["ward_e"] = "EAST WARD"
	player_spawn = Vector3(0.0, 0.2, 3.0)
	lz_pos = Vector3(0.0, 0.0, 0.0)
	boss_points = {
		"atrium": [Vector3(0.0, 0.1, -4.0)],
		"chapel": [Vector3(0.0, 0.1, -24.0)],
		"morgue": [Vector3(0.0, 0.1, 24.0)],
		"boiler": [Vector3(-27.0, 0.1, -22.0)],
		"laundry": [Vector3(27.0, 0.1, -22.0)],
		"yard": [Vector3(-27.0, 0.1, 22.0)],
		"kitchen": [Vector3(27.0, 0.1, 22.0)],
		"ward_w": [Vector3(-27.0, 0.1, 0.0)],
		"ward_e": [Vector3(27.0, 0.1, 0.0)],
	}
	for z in CELLS:
		var c: Array = CELLS[z]
		zone_centers[z] = Vector3(_cx(int(c[0])), 0.2, _cz(int(c[1])))


static func _cx(col: int) -> float:
	return [X0, X1, X2, X3][col] * 0.5 + [X0, X1, X2, X3][col + 1] * 0.5


static func _cz(row: int) -> float:
	return [Z0, Z1, Z2, Z3][row] * 0.5 + [Z0, Z1, Z2, Z3][row + 1] * 0.5


# ---------------------------------------------------------------------------
# Overridden identity
# ---------------------------------------------------------------------------
func get_map_id() -> String:
	return "blackwater"


func get_map_title() -> String:
	return "BLACKWATER SANATORIUM"


func get_map_bounds() -> Rect2:
	return Rect2(Vector2(X0, Z0), Vector2(X3 - X0, Z3 - Z0))


func get_safe_respawn_point(from_pos: Vector3) -> Vector3:
	var anchors: Array[Vector3] = [player_spawn]
	for z in zone_centers:
		anchors.append(zone_centers[z])
	anchors.sort_custom(func(a: Vector3, b: Vector3) -> bool:
		return a.distance_squared_to(from_pos) < b.distance_squared_to(from_pos))
	for a in anchors:
		var safe := _scan_clear_ground(a, "", 0.44)
		if safe.y > -9000.0:
			return safe
	return player_spawn


# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------
func _ready() -> void:
	add_to_group("arena")
	_make_polys()
	_init_base_materials()

	light_grid = LightGridScript.new()
	light_grid.name = "LightGrid"
	add_child(light_grid)

	_build_environment()
	_build_ground()
	_build_shell()
	_build_atrium()
	_build_wards()
	_build_chapel()
	_build_morgue()
	_build_boiler()
	_build_laundry()
	_build_yard()
	_build_kitchen()
	_build_roof()
	_build_lamp_banks()
	_build_breakers()
	_build_stations()
	_window_lights()
	_assign_zone_layers()
	_bake_navigation()
	_scatter_blood.call_deferred()


func _make_polys() -> void:
	zone_polys.clear()
	for z in CELLS:
		var c: Array = CELLS[z]
		var x0: float = [X0, X1, X2, X3][int(c[0])]
		var x1: float = [X0, X1, X2, X3][int(c[0]) + 1]
		var z0: float = [Z0, Z1, Z2, Z3][int(c[1])]
		var z1: float = [Z0, Z1, Z2, Z3][int(c[1]) + 1]
		zone_polys[z] = [PackedVector2Array([Vector2(x0, z0), Vector2(x1, z0), Vector2(x1, z1), Vector2(x0, z1)])]


func _build_environment() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	world_env = env

	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.006, 0.010, 0.018)
	sky_mat.sky_horizon_color = Color(0.018, 0.024, 0.034)
	sky_mat.ground_bottom_color = Color(0.004, 0.005, 0.007)
	sky_mat.ground_horizon_color = Color(0.012, 0.016, 0.022)
	if ResourceLoader.exists("res://assets/textures/sky_night.png"):
		sky_mat.sky_cover = load("res://assets/textures/sky_night.png")
		sky_mat.sky_cover_modulate = Color(0.22, 0.26, 0.34, 1.0)
	var sky := Sky.new()
	sky.sky_material = sky_mat

	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.070, 0.086, 0.110)
	env.ambient_light_energy = 0.20
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.0
	env.glow_enabled = true
	env.glow_intensity = 0.46
	env.glow_bloom = 0.14
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	env.ssao_enabled = true
	env.ssr_enabled = false
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.030
	env.volumetric_fog_albedo = Color(0.10, 0.115, 0.135)
	env.volumetric_fog_emission = Color(0.0, 0.0, 0.0)
	env.adjustment_enabled = true
	env.adjustment_saturation = 0.80
	env.adjustment_contrast = 1.08
	we.environment = env
	add_child(we)

	var moon := DirectionalLight3D.new()
	moon.name = "Moon"
	moon.light_color = Color(0.44, 0.52, 0.70)
	moon.light_energy = 0.22
	moon.shadow_enabled = true
	moon.rotation_degrees = Vector3(-58.0, -30.0, 0.0)
	add_child(moon)


func _build_ground() -> void:
	nav_region = NavigationRegion3D.new()
	nav_region.name = "NavRegion"
	add_child(nav_region)
	# Outside ground (zombie staging) and the building slab
	_add_static_box(Vector3(0.0, -0.30, 0.0), Vector3(190.0, 0.5, 180.0),
		MaterialLib.get_world("tac_asphalt", 0.33, Color(0.60, 0.62, 0.66), 0.05, 1.0, 1.0, 0.0, true))
	var tile := MaterialLib.get_world("concrete_floor", 0.5, Color(0.50, 0.52, 0.54), 0.0, 1.0, 0.0, 0.0, true)
	for z in CELLS:
		var r := _zone_rect(z)
		_add_floor_tile(Vector3(r.get_center().x, 0.0, r.get_center().y), r.size, tile)


func _zone_rect(z: String) -> Rect2:
	var c: Array = CELLS[z]
	var xs := [X0, X1, X2, X3]
	var zs := [Z0, Z1, Z2, Z3]
	return Rect2(Vector2(xs[int(c[0])], zs[int(c[1])]), Vector2(xs[int(c[0]) + 1] - xs[int(c[0])], zs[int(c[1]) + 1] - zs[int(c[1])]))


## Outer walls with barricaded windows + inner walls with archways.
func _build_shell() -> void:
	var wall_mat := MaterialLib.get_world("tac_concrete", 0.45, Color(0.72, 0.74, 0.74), 0.0, 1.0, 0.0, 0.55)
	var brick_mat := MaterialLib.get_world("concrete", 0.6, Color(0.52, 0.40, 0.36), 0.0, 1.0, 0.0, 0.5)
	var H := ROOF_Y
	# Outer perimeter, split per zone so `_outward` resolves correctly.
	for z in CELLS:
		var r := _zone_rect(z)
		var c: Array = CELLS[z]
		if int(c[1]) == 0:
			_edge(z, r.position, Vector2(r.end.x, r.position.y), _wins(z, "n"), [], brick_mat, H)
		if int(c[1]) == 2:
			_edge(z, Vector2(r.position.x, r.end.y), r.end, _wins(z, "s"), [], brick_mat, H)
		if int(c[0]) == 0:
			_edge(z, Vector2(r.position.x, r.end.y), r.position, _wins(z, "w"), [], brick_mat, H)
		if int(c[0]) == 2:
			_edge(z, Vector2(r.end.x, r.position.y), r.end, _wins(z, "e"), [], brick_mat, H)

	# Inner walls: every cell boundary that is not a link gets a solid wall.
	for z in CELLS:
		var r := _zone_rect(z)
		var c: Array = CELLS[z]
		var col := int(c[0])
		var row := int(c[1])
		if col < 2: # wall on the east side of this cell
			var other := _cell_at(col + 1, row)
			var gaps: Array = _gap_for(z, other)
			_seg(Vector2(r.end.x, r.position.y), Vector2(r.end.x, r.end.y), gaps, wall_mat, H)
		if row < 2: # wall on the south side of this cell
			var other2 := _cell_at(col, row + 1)
			var gaps2: Array = _gap_for(z, other2)
			_seg(Vector2(r.position.x, r.end.y), Vector2(r.end.x, r.end.y), gaps2, wall_mat, H)


func _cell_at(col: int, row: int) -> String:
	for z in CELLS:
		var c: Array = CELLS[z]
		if int(c[0]) == col and int(c[1]) == row:
			return z
	return ""


func _linked(a: String, b: String) -> bool:
	for l in LINKS:
		if (l[0] == a and l[1] == b) or (l[0] == b and l[1] == a):
			return true
	return false


## `_seg` gaps are [distance, width, lintel height] measured from the wall start.
func _gap_for(a: String, b: String) -> Array:
	if b == "" or not _linked(a, b):
		return []
	var ra := _zone_rect(a)
	var rb := _zone_rect(b)
	if absf(ra.end.x - rb.position.x) < 0.01 or absf(rb.end.x - ra.position.x) < 0.01:
		# vertical wall between the two cells (shared X), run along Z
		var length := ra.size.y
		return [[length * 0.5 - DOOR_W * 0.5, DOOR_W, 3.0]]
	var length2 := ra.size.x
	return [[length2 * 0.5 - DOOR_W * 0.5, DOOR_W, 3.0]]


func _wins(z: String, wall: String) -> Array:
	var out: Array = []
	for w in WINDOWS:
		if w[0] == z and w[1] == wall:
			out.append(float(w[2]))
	return out


func _build_roof() -> void:
	var roof_mat := MaterialLib.get_world("tac_concrete", 0.5, Color(0.36, 0.37, 0.40), 0.0, 1.0, 0.0, 0.4)
	# One slab per room, not one slab for the whole building: a single ceiling
	# mesh would be touched by every lamp in the sanatorium and blow straight
	# past the renderer's per-object light limit.
	for z in CELLS:
		var r := _zone_rect(z)
		_add_static_box(Vector3(r.get_center().x, ROOF_Y + 0.25, r.get_center().y),
			Vector3(r.size.x + 0.8, 0.5, r.size.y + 0.8), roof_mat)
	# Beam ribs so the ceiling reads as a building, not a box
	var beam_mat := MaterialLib.get_world("rusted_metal", 0.5, Color(0.42, 0.40, 0.38), 0.5, 0.9, 0.0, 0.3)
	for z in CELLS:
		var r2 := _zone_rect(z)
		var cx := r2.get_center().x
		var cz := r2.get_center().y
		for k in range(3):
			var bz := r2.position.y + r2.size.y * (0.25 + 0.25 * float(k))
			_add_visual_box(Vector3(cx, ROOF_Y - 0.16, bz), Vector3(r2.size.x, 0.32, 0.35), beam_mat)
		for k in range(3):
			var bx := r2.position.x + r2.size.x * (0.25 + 0.25 * float(k))
			_add_visual_box(Vector3(bx, ROOF_Y - 0.32, cz), Vector3(0.28, 0.22, r2.size.y), beam_mat)


# ---------------------------------------------------------------------------
# Rooms
# ---------------------------------------------------------------------------
func _build_atrium() -> void:
	var c: Vector3 = zone_centers["atrium"]
	# Reception desk ring
	_add_static_box(c + Vector3(0, 0.55, -5.5), Vector3(7.0, 1.1, 0.9), m_wood)
	_add_static_box(c + Vector3(-3.9, 0.55, -3.2), Vector3(0.9, 1.1, 5.4), m_wood)
	_add_static_box(c + Vector3(3.9, 0.55, -3.2), Vector3(0.9, 1.1, 5.4), m_wood)
	_prop("prop_desk", c + Vector3(0, 0, -2.0), 180.0, Vector3(2.2, 0.9, 1.0), Vector3(0, 0.45, 0))
	_add_crate_stack(c + Vector3(-9.0, 0, 7.5), 2)
	_add_crate_stack(c + Vector3(9.2, 0, 7.0), 1)
	_add_sandbags(c + Vector3(0, 0, 8.4), 0.0)
	_barrel(c + Vector3(-10.5, 0, -8.5))
	_barrel(c + Vector3(10.6, 0, -8.0))
	_add_fire_barrel(c + Vector3(-7.5, 0, 2.5))
	# Two rows of columns
	for sx in [-1.0, 1.0]:
		for k in range(3):
			_add_static_box(Vector3(sx * 8.5, ROOF_Y * 0.5, -6.0 + float(k) * 6.0), Vector3(0.7, ROOF_Y, 0.7), m_stone)


func _build_wards() -> void:
	for z in ["ward_w", "ward_e"]:
		var c: Vector3 = zone_centers[z]
		var sgn := -1.0 if z == "ward_w" else 1.0
		# Two rows of iron beds with a central aisle
		for k in range(5):
			for row in [-1.0, 1.0]:
				var p := c + Vector3(sgn * (-9.0 + float(k) * 4.4), 0.0, row * 6.4)
				_bed(p, 0.0 if row < 0.0 else 180.0)
		# Curtain rails / privacy screens down the middle
		for k in range(3):
			_add_static_box(c + Vector3(sgn * (-6.0 + float(k) * 6.0), 0.9, 0.0), Vector3(0.12, 1.8, 3.4), m_metal)
		_add_crate_stack(c + Vector3(sgn * 11.0, 0, -9.0), 2)
		_prop("prop_gurney", c + Vector3(sgn * -3.0, 0, 2.0), 25.0 * sgn, Vector3(0.8, 0.9, 2.0), Vector3(0, 0.45, 0))
		_prop("prop_med_station", c + Vector3(sgn * 12.0, 0, 8.5), -90.0 * sgn, Vector3(1.4, 2.0, 0.8), Vector3(0, 1.0, 0))
		_barrel(c + Vector3(sgn * -11.5, 0, 9.5))


func _bed(pos: Vector3, rot_deg: float) -> void:
	var b := StaticBody3D.new()
	b.collision_layer = 1 | HitboxRig.BALLISTIC_WORLD_LAYER
	b.set_meta("surface", "metal")
	b.position = pos
	b.rotation_degrees.y = rot_deg
	var fr := MeshInstance3D.new()
	var fm := BoxMesh.new()
	fm.size = Vector3(0.95, 0.10, 2.0)
	fr.mesh = fm
	fr.material_override = m_metal
	fr.position = Vector3(0, 0.55, 0)
	b.add_child(fr)
	var mt := MeshInstance3D.new()
	var mm := BoxMesh.new()
	mm.size = Vector3(0.85, 0.14, 1.9)
	mt.mesh = mm
	mt.material_override = m_wood
	mt.position = Vector3(0, 0.66, 0)
	b.add_child(mt)
	for sx in [-0.44, 0.44]:
		var post := MeshInstance3D.new()
		var pm := BoxMesh.new()
		pm.size = Vector3(0.06, 1.05, 0.06)
		post.mesh = pm
		post.material_override = m_metal
		post.position = Vector3(sx, 0.52, -0.97)
		b.add_child(post)
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(0.95, 0.72, 2.0)
	cs.shape = bs
	cs.position = Vector3(0, 0.36, 0)
	b.add_child(cs)
	add_child(b)


func _build_chapel() -> void:
	var c: Vector3 = zone_centers["chapel"]
	# Altar
	_add_static_box(c + Vector3(0, 0.55, -9.0), Vector3(4.2, 1.1, 1.2), m_stone)
	_add_static_box(c + Vector3(0, 1.6, -9.6), Vector3(3.0, 1.2, 0.4), m_stone)
	# Pews
	for k in range(5):
		for sx in [-1.0, 1.0]:
			_add_static_box(c + Vector3(sx * 5.2, 0.42, -5.0 + float(k) * 3.0), Vector3(6.6, 0.85, 0.6), m_wood)
			_add_static_box(c + Vector3(sx * 5.2, 0.95, -5.0 + float(k) * 3.0 + 0.32), Vector3(6.6, 0.9, 0.12), m_wood)
	# Confessional booth
	_add_static_box(c + Vector3(-11.0, 1.25, 6.0), Vector3(2.6, 2.5, 2.0), m_wood)
	_add_crate_stack(c + Vector3(11.0, 0, 7.0), 1)
	_add_fire_barrel(c + Vector3(9.5, 0, -6.0))


func _build_morgue() -> void:
	var c: Vector3 = zone_centers["morgue"]
	for k in range(3):
		for sx in [-1.0, 1.0]:
			var p := c + Vector3(sx * 6.0, 0.0, -6.0 + float(k) * 5.0)
			_add_static_box(p + Vector3(0, 0.5, 0), Vector3(1.1, 1.0, 2.3), m_metal)
			_add_visual_box(p + Vector3(0, 1.03, 0), Vector3(1.0, 0.06, 2.2), MaterialLib.get_world("gunmetal", 0.5, Color(0.62, 0.66, 0.68), 0.8, 0.35, 0.0, 0.3))
	# Wall of body drawers
	_add_static_box(c + Vector3(0, 1.3, 10.2), Vector3(12.0, 2.6, 1.0), m_metal)
	for i in range(8):
		for j in range(3):
			_add_visual_box(c + Vector3(-5.25 + float(i) * 1.5, 0.7 + float(j) * 0.8, 9.66), Vector3(1.2, 0.6, 0.06), MaterialLib.get_world("rusted_metal", 0.5, Color(0.55, 0.55, 0.55), 0.7, 0.5, 0.0, 0.4))
	_prop("prop_gurney", c + Vector3(-11.0, 0, 6.0), 70.0, Vector3(0.8, 0.9, 2.0), Vector3(0, 0.45, 0))
	_prop("prop_gurney", c + Vector3(11.2, 0, -6.0), -40.0, Vector3(0.8, 0.9, 2.0), Vector3(0, 0.45, 0))
	_barrel(c + Vector3(-11.5, 0, -9.5))


func _build_boiler() -> void:
	var c: Vector3 = zone_centers["boiler"]
	# Two big boiler tanks
	for sx in [-1.0, 1.0]:
		var tank := StaticBody3D.new()
		tank.collision_layer = 1 | HitboxRig.BALLISTIC_WORLD_LAYER
		tank.set_meta("surface", "metal")
		tank.position = c + Vector3(sx * 7.0, 0.0, -6.0)
		var mi := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 1.8
		cm.bottom_radius = 1.8
		cm.height = 3.4
		cm.radial_segments = 20
		mi.mesh = cm
		mi.material_override = m_metal
		mi.position = Vector3(0, 1.7, 0)
		tank.add_child(mi)
		var cs := CollisionShape3D.new()
		var cy := CylinderShape3D.new()
		cy.radius = 1.8
		cy.height = 3.4
		cs.shape = cy
		cs.position = Vector3(0, 1.7, 0)
		tank.add_child(cs)
		add_child(tank)
	_prop("prop_generator", c + Vector3(0, 0, 6.5), 0.0, Vector3(2.2, 1.4, 1.2), Vector3(0, 0.7, 0))
	_prop("prop_fuel_tank", c + Vector3(-9.0, 0, 8.0), 90.0, Vector3(2.0, 1.6, 3.2), Vector3(0, 0.8, 0))
	_add_crate_stack(c + Vector3(10.0, 0, 8.5), 2)
	_barrel(c + Vector3(10.5, 0, -9.0))
	_barrel(c + Vector3(9.0, 0, -9.4))


func _build_laundry() -> void:
	var c: Vector3 = zone_centers["laundry"]
	for k in range(3):
		_add_static_box(c + Vector3(-8.0 + float(k) * 8.0, 0.9, -6.0), Vector3(2.4, 1.8, 2.2), m_metal)
	_add_crate_stack(c + Vector3(-10.0, 0, 8.0), 2)
	_add_crate_stack(c + Vector3(10.5, 0, 8.5), 1)
	# Hanging sheets you have to walk around
	for k in range(4):
		_add_static_box(c + Vector3(-9.0 + float(k) * 6.0, 1.4, 3.0), Vector3(3.6, 2.8, 0.08), m_fence)
	_add_fire_barrel(c + Vector3(-10.5, 0, -8.5))


func _build_yard() -> void:
	var c: Vector3 = zone_centers["yard"]
	# An enclosed airing yard: gravel, a dead tree, a well
	_add_floor_tile(c + Vector3(0, 0, 0), Vector2(X1 - X0 - 1.0, Z3 - Z2 - 1.0),
		MaterialLib.get_world("concrete", 0.35, Color(0.32, 0.34, 0.30), 0.0, 0.95, 0.3, 0.4, true))
	if ResourceLoader.exists("res://assets/models/prop_dead_tree.glb"):
		_prop("prop_dead_tree", c + Vector3(-6.0, 0, -4.0), 0.0, Vector3(0.7, 5.0, 0.7), Vector3(0, 2.5, 0))
	_add_static_box(c + Vector3(6.5, 0.5, 5.0), Vector3(2.2, 1.0, 2.2), m_stone)
	_add_sandbags(c + Vector3(0, 0, 6.5), 0.0)
	_add_sandbags(c + Vector3(-8.0, 0, 2.0), 90.0)
	_prop("prop_car_wreck", c + Vector3(8.0, 0, -6.0), 40.0, Vector3(4.4, 1.5, 2.0), Vector3(0, 0.75, 0))
	_barrel(c + Vector3(-10.5, 0, 9.0))


func _build_kitchen() -> void:
	var c: Vector3 = zone_centers["kitchen"]
	_add_static_box(c + Vector3(0, 0.5, 0), Vector3(9.0, 1.0, 1.4), m_metal)      # central prep island
	_add_static_box(c + Vector3(-11.0, 0.5, -6.0), Vector3(1.2, 1.0, 8.0), m_metal) # range
	_add_static_box(c + Vector3(11.0, 1.0, -5.0), Vector3(1.2, 2.0, 7.0), m_metal)  # fridges
	_add_crate_stack(c + Vector3(-9.0, 0, 8.5), 2)
	_prop("prop_barrel", c + Vector3(8.5, 0, 8.0), 0.0, Vector3(0.7, 1.0, 0.7), Vector3(0, 0.5, 0))
	_barrel(c + Vector3(4.0, 0, 9.5))


# ---------------------------------------------------------------------------
# Lamps: nine banks, one per room. Owned by HorrorLightGrid.
# ---------------------------------------------------------------------------
## Render-layer bit for a zone: its lamps only light geometry in that room, so
## light cannot leak through the walls AND no single mesh is ever lit by more
## than its own room's four lamps (the renderer's per-object light cap is 8).
func zone_layer(z: String) -> int:
	var i := 0
	for k in CELLS:
		if k == z:
			break
		i += 1
	return 1 << (i + 1)


func _build_lamp_banks() -> void:
	for z in CELLS:
		var c: Vector3 = zone_centers[z]
		var col: Color = Color(1.0, 0.86, 0.62) if z != "morgue" else Color(0.74, 0.92, 0.96)
		if z == "boiler" or z == "kitchen":
			col = Color(1.0, 0.72, 0.42)
		var lights: Array = []
		var fixtures: Array = []
		# Four lamps in a 2x2 grid: every room is ~26 x 22 m, and two lamps leave
		# the long walls black.
		var pts: Array[Vector3] = [
			c + Vector3(-6.5, ROOF_Y - 0.5, -5.5), c + Vector3(6.5, ROOF_Y - 0.5, -5.5),
			c + Vector3(-6.5, ROOF_Y - 0.5, 5.5), c + Vector3(6.5, ROOF_Y - 0.5, 5.5),
		]
		var mask := 1 | zone_layer(z)
		for p in pts:
			var fx := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(1.5, 0.10, 0.34)
			fx.mesh = bm
			fx.position = p + Vector3(0, 0.16, 0)
			fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			fx.layers = mask
			add_child(fx)
			fixtures.append(fx)
			var l := OmniLight3D.new()
			l.position = p
			l.light_cull_mask = mask
			add_child(l)
			lights.append(l)
		light_grid.register_bank(z, lights, fixtures, col, 2.1 if z == "atrium" else 1.7, 16.0 if z == "atrium" else 15.0)


## Put every mesh in the room it stands in on that room's render layer, so the
## per-zone lamp cull masks work. Runs once, after the whole building exists.
func _assign_zone_layers() -> void:
	for n in find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi == null or not mi.is_inside_tree():
			continue
		var z := zone_at(mi.global_position)
		if z == "" or not CELLS.has(z):
			continue
		mi.layers = 1 | zone_layer(z)


func _build_breakers() -> void:
	for z in CELLS:
		var c: Vector3 = zone_centers[z]
		var cell: Array = CELLS[z]
		# Mount on the wall nearest the middle of the block so it is never in a corner
		var off := Vector3(0, 0, 0)
		if int(cell[0]) == 0:
			off.x = 11.6
		elif int(cell[0]) == 2:
			off.x = -11.6
		if int(cell[1]) == 0:
			off.z = 9.6
		elif int(cell[1]) == 2:
			off.z = -9.6
		if off == Vector3.ZERO:
			off = Vector3(0, 0, 9.6)
		var b: Node3D = BreakerScript.new()
		b.zone_id = z
		b.title = zone_names[z]
		b.grid = light_grid
		b.position = c + off
		b.rotation_degrees.y = atan2(off.x, off.z)
		add_child(b)
		breakers[z] = b


# ---------------------------------------------------------------------------
# The parent class's per-frame lamp writer must never run here.
# ---------------------------------------------------------------------------
func _process(_delta: float) -> void:
	pass


func lamps_powered() -> bool:
	return light_grid != null and light_grid.lit_fraction() > 0.0


func set_power(on: bool) -> void:
	power_on = on
	if light_grid == null:
		return
	for z in light_grid.banks:
		light_grid.set_bank(z, on, true)


func _build_outer_clip_walls() -> void:
	pass # the sanatorium is fully enclosed: 5.2 m walls plus a roof slab


func _add_fire_barrel(bpos: Vector3) -> void:
	var fl := OmniLight3D.new()
	fl.light_color = Color(1.0, 0.56, 0.20)
	fl.light_energy = 2.0
	fl.omni_range = 8.5
	fl.position = bpos + Vector3(0, 1.5, 0)
	var fz := zone_at(bpos)
	if fz != "" and CELLS.has(fz):
		fl.light_cull_mask = 1 | zone_layer(fz)
	add_child(fl)
	fire_lights.append(fl)
	light_grid.register_fire(fl)
	# A crude fire barrel so the light has a source
	_add_static_box(bpos + Vector3(0, 0.45, 0), Vector3(0.62, 0.9, 0.62), m_metal)
	var glow := MeshInstance3D.new()
	var gm := SphereMesh.new()
	gm.radius = 0.24
	gm.height = 0.5
	glow.mesh = gm
	glow.material_override = MaterialLib.get_emissive(Color(1.0, 0.5, 0.15), 4.0)
	glow.position = bpos + Vector3(0, 1.0, 0)
	glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(glow)


## Wall stations (weapon buys) for the horror economy.
func _build_stations() -> void:
	# Atrium: the two starter buys + the mystery crate
	var ra := _zone_rect("atrium")
	_wall_buy("atrium", ra.position, Vector2(ra.end.x, ra.position.y), 6.0, "weapon", "smg", "KURZ-9 SMG", 1000, 500)
	_wall_buy("atrium", ra.position, Vector2(ra.end.x, ra.position.y), 20.0, "weapon", "rifle", "COMMANDO M14A", 1200, 600)
	_place(CrateScript, zone_centers["atrium"] + Vector3(0.0, 0.0, -8.4), 0.0)
	_place(SecondWindScript, zone_centers["atrium"] + Vector3(-10.5, 0.0, 9.0), 90.0)
	_place(FurnaceScript, zone_centers["laundry"] + Vector3(11.0, 0.0, -9.0), 180.0)

	var rw := _zone_rect("ward_w")
	_wall_buy("ward_w", rw.position, Vector2(rw.position.x, rw.end.y), 11.0, "ammo_box", "", "AMMO CACHE", 450, 0)
	var re := _zone_rect("ward_e")
	_wall_buy("ward_e", Vector2(re.end.x, re.position.y), re.end, 11.0, "ammo_box", "", "AMMO CACHE", 450, 0)
	var rc := _zone_rect("chapel")
	_wall_buy("chapel", rc.position, Vector2(rc.end.x, rc.position.y), 13.0, "weapon", "shotgun", "TRENCH-12 PUMP", 1500, 750)
	var rb := _zone_rect("boiler")
	_wall_buy("boiler", rb.position, Vector2(rb.end.x, rb.position.y), 13.5, "weapon", "lmg", "RAZORBACK LMG", 3000, 1500)
	var rm := _zone_rect("morgue")
	_wall_buy("morgue", Vector2(rm.position.x, rm.end.y), rm.end, 13.0, "weapon", "revolver", ".44 HAND CANNON", 1750, 875)
	var rk := _zone_rect("kitchen")
	_wall_buy("kitchen", Vector2(rk.position.x, rk.end.y), rk.end, 13.5, "ammo_box", "", "AMMO CACHE", 450, 0)
	_skull(zone_centers["yard"] + Vector3(-9.0, 0.0, -8.0), 0.0)
	_skull(zone_centers["chapel"] + Vector3(-11.5, 0.0, 9.0), 0.0)
	_skull(zone_centers["boiler"] + Vector3(0.0, 0.0, -9.5), 0.0)


## The dim crimson bleed outside each boarded window. Registered with the grid
## as one permanent bank so nothing else ever touches these lights either.
func _window_lights() -> void:
	var lights: Array = []
	for w in windows:
		var l := OmniLight3D.new()
		l.light_color = Color(0.75, 0.09, 0.06)
		l.light_energy = 0.0
		l.omni_range = 4.2
		l.position = w.position + w.basis.z * 2.6 + Vector3(0, 2.4, 0)
		add_child(l)
		lights.append(l)
	light_grid.register_bank("__windows__", lights, [], Color(0.75, 0.09, 0.06), 0.36, 4.2, true)
	light_grid.set_bank("__windows__", true, true)


func _scatter_blood() -> void:
	if not is_inside_tree():
		return
	for z in CELLS:
		var c: Vector3 = zone_centers[z]
		for i in range(3):
			var p := c + Vector3(randf_range(-9.0, 9.0), 0.0, randf_range(-7.5, 7.5))
			FX.blood_decal(p + Vector3(0, 0.02, 0), Vector3.UP, randf_range(1.1, 2.6))

class_name HorrorBreakerBox
extends Node3D
## A tripped breaker for one zone's lamp bank.
##
## When the director kills a room's lamps you run here and hold [E] to crank the
## breaker back on. Cranking takes HOLD_TIME and is interrupted by damage, so a
## dark room is a real objective that costs you ground, not a timer you wait out.
##
## Implements the same "wall_stations" contract as Barricade / WallStation:
## get_prompt / interact_hold / try_purchase / interact_radius.

signal relit(zone_id: String)

const HOLD_TIME := 3.2
const DECAY := 1.6

var zone_id: String = ""
var title: String = "ROOM"
var grid: HorrorLightGrid
var interact_radius: float = 3.0
## Dread consequence: at Dread >= 0.60 the director pushes this above 1.0 and
## the crank takes proportionally longer.
var crank_scale: float = 1.0

var _progress: float = 0.0
var _body: StaticBody3D
var _lamp: MeshInstance3D
var _mat_on: StandardMaterial3D
var _mat_off: StandardMaterial3D
var _mat_busy: StandardMaterial3D
var _sfx_t: float = 0.0


func _ready() -> void:
	add_to_group("wall_stations")
	_mat_on = MaterialLib.get_emissive(Color(0.35, 1.0, 0.5), 3.0)
	_mat_off = MaterialLib.get_emissive(Color(1.0, 0.16, 0.10), 3.4)
	_mat_busy = MaterialLib.get_emissive(Color(1.0, 0.72, 0.18), 3.0)

	_body = StaticBody3D.new()
	_body.collision_layer = 1 | HitboxRig.BALLISTIC_WORLD_LAYER
	_body.set_meta("surface", "metal")
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(0.9, 1.5, 0.34)
	cs.shape = bs
	cs.position = Vector3(0, 1.45, 0)
	_body.add_child(cs)
	add_child(_body)

	var box := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.9, 1.5, 0.30)
	box.mesh = bm
	box.material_override = MaterialLib.get_world("rusted_metal", 0.6, Color(0.42, 0.44, 0.42), 0.7, 0.6, 0.0, 0.5)
	box.position = Vector3(0, 1.45, 0)
	add_child(box)

	# The big throw lever
	var lever := MeshInstance3D.new()
	var lm := BoxMesh.new()
	lm.size = Vector3(0.14, 0.5, 0.10)
	lever.mesh = lm
	lever.material_override = MaterialLib.get_world("gunmetal", 0.6, Color(0.75, 0.2, 0.16), 0.4, 0.5, 0.0, 0.3)
	lever.position = Vector3(0.22, 1.5, 0.2)
	lever.name = "Lever"
	add_child(lever)

	_lamp = MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.09
	sm.height = 0.18
	_lamp.mesh = sm
	_lamp.position = Vector3(-0.22, 1.95, 0.2)
	_lamp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_lamp)
	_refresh()


func _process(delta: float) -> void:
	_sfx_t = maxf(0.0, _sfx_t - delta)
	if _progress > 0.0:
		_progress = maxf(0.0, _progress - DECAY * delta * 0.5)
	_refresh()


func _refresh() -> void:
	if _lamp == null or grid == null:
		return
	var lit := grid.is_lit(zone_id)
	if lit:
		_lamp.material_override = _mat_on
	elif _progress > 0.05:
		_lamp.material_override = _mat_busy
	else:
		_lamp.material_override = _mat_off
	var lever := get_node_or_null("Lever") as Node3D
	if lever:
		lever.rotation.x = deg_to_rad(-34.0 + 68.0 * clampf(_progress / HOLD_TIME, 0.0, 1.0))


func _needs_service() -> bool:
	return grid != null and not grid.is_lit(zone_id)


func get_prompt(_player: Node3D) -> String:
	if not _needs_service():
		return ""
	if _progress > 0.05:
		return "CRANKING %s BREAKER  %d%%" % [title, int(100.0 * _progress / HOLD_TIME)]
	if crank_scale > 1.25:
		return "HOLD [E] TO RESET THE %s BREAKER  (YOUR HANDS ARE SHAKING)" % title
	return "HOLD [E] TO RESET THE %s BREAKER" % title


func try_purchase(_player: Node3D) -> void:
	pass


func interact_hold(player: Node3D, delta: float) -> void:
	if not _needs_service():
		_progress = 0.0
		return
	var mult := 1.0
	if player != null and player.has_method("dex_mult"):
		mult = float(player.dex_mult())
	_progress += delta * mult / maxf(0.5, crank_scale)
	if _sfx_t <= 0.0:
		_sfx_t = 0.42
		GameState.play_sfx("bolt_cycle", -8.0, randf_range(0.9, 1.05))
	if _progress >= HOLD_TIME:
		_progress = 0.0
		grid.relight_bank(zone_id)
		GameState.play_sfx("power_on", -1.0, 1.0)
		GameState.add_points(150)
		relit.emit(zone_id)


## Damage interrupts the crank: the director / enemies call this through the
## player's `damaged` signal path.
func interrupt() -> void:
	_progress = maxf(0.0, _progress - HOLD_TIME * 0.55)

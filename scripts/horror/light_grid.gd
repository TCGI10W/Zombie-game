class_name HorrorLightGrid
extends Node
## THE single owner of every lamp in HORROR mode.
##
## The old build had two systems fighting: the director toggled `.visible` on
## every OmniLight3D while BunkerArena rewrote `light_energy` every frame, and
## the arena applied a horror darkness baseline that the director then
## multiplied again. Now:
##   * every lamp is registered here in a named BANK (one bank per arena zone)
##   * only this file ever writes a horror lamp's light_energy / light_color /
##     visibility or its fixture's emissive material
##   * the director only ever *requests* state changes (kill / relight / dim)
##   * the arena never darkens the environment for horror: the director sets
##     the environment once, at start, from the difficulty
##
## Bank states: LIT -> DYING (stutter) -> DARK -> WARMING (tube strike) -> LIT

signal bank_changed(zone_id: String, state: int)

enum State { LIT, DYING, DARK, WARMING }

const STUTTER_MIN := 0.06
const STUTTER_MAX := 0.16
## A dead bank keeps a cold residual pool so a dark room still has shape
## instead of going to pure black. Dread reads `level`, not energy, so the
## room still counts as dark.
const DARK_FLOOR := 0.13
const DARK_GLOW := Color(0.36, 0.44, 0.62)
## A lamp's usable floor pool is 80% of its omni_range; the outer 40% of that
## pool is a soft edge rather than a hard cut.
const POOL_REACH := 0.80
const POOL_SOFT := 0.40

## Per-bank flicker personality so no two rooms breathe the same way.
var banks: Dictionary = {}
var _time: float = 0.0
var _fires: Array[OmniLight3D] = []
var _fire_base: Array[float] = []


func register_bank(zone_id: String, lights: Array, fixtures: Array, color: Color, energy: float, rng: float, permanent: bool = false) -> void:
	var ls: Array[OmniLight3D] = []
	var rs: Array[float] = []
	for l in lights:
		var ol := l as OmniLight3D
		if ol == null:
			continue
		ol.light_color = color
		ol.light_energy = 0.0
		ol.omni_range = rng
		# Godot's omni falloff is pow(distance, -attenuation): at 1.25 the lamps
		# hung 4.9 m over the floor put ~0.13 of their energy on the ground, so a
		# room with "LAMPS 9/9" rendered black. 0.6 keeps a readable floor pool
		# under every lamp and still falls to nothing at the range edge.
		ol.omni_attenuation = 0.6
		ol.shadow_enabled = false
		ol.light_volumetric_fog_energy = 0.55
		ls.append(ol)
		rs.append(0.0)
	# One emissive material per fixture, created once. (Calling
	# MaterialLib.get_emissive() every frame with a continuously varying energy
	# made a brand-new cached material per frame per lamp.)
	var mats: Array[StandardMaterial3D] = []
	for f in fixtures:
		var fm := StandardMaterial3D.new()
		fm.albedo_color = color
		fm.emission_enabled = true
		fm.emission = color
		fm.emission_energy_multiplier = 0.0
		fm.roughness = 0.2
		var mi := f as MeshInstance3D
		if mi != null:
			mi.material_override = fm
		mats.append(fm)
	banks[zone_id] = {
		"zone": zone_id,
		"permanent": permanent,
		"lights": ls,
		"fixtures": fixtures,
		"fixture_mats": mats,
		"color": color,
		"energy": energy,
		"state": State.DARK,
		"level": 0.0,      # 0..1 smoothed brightness
		"target": 0.0,
		"dim": 0.0,        # 0..1 stolen by Gloom Wisps
		"dim_t": 0.0,
		"phase": randf() * TAU,
		"ranges": rs,
	}


func register_fire(light: OmniLight3D) -> void:
	if light == null:
		return
	_fires.append(light)
	_fire_base.append(light.light_energy)


# ---------------------------------------------------------------------------
# Requests (the only entry points the director uses)
# ---------------------------------------------------------------------------
func set_bank(zone_id: String, lit: bool, instant: bool = false) -> void:
	if not banks.has(zone_id):
		return
	var b: Dictionary = banks[zone_id]
	var want: int = State.LIT if lit else State.DARK
	if instant:
		b["state"] = want
		b["target"] = 1.0 if lit else 0.0
		b["level"] = b["target"]
		b["dim"] = 0.0
		_apply_bank(b, 0.0)
		bank_changed.emit(zone_id, want)
		return
	if b["state"] == want:
		return
	b["state"] = State.WARMING if lit else State.DYING
	b["target"] = 1.0 if lit else 0.0
	b["t"] = 0.0
	bank_changed.emit(zone_id, b["state"])


func kill_bank(zone_id: String, instant: bool = false) -> void:
	set_bank(zone_id, false, instant)


func relight_bank(zone_id: String, instant: bool = false) -> void:
	set_bank(zone_id, true, instant)


## Relight every switchable bank that is not already lit or striking.
## Round start uses this instead of `dark_zones()` so a bank that is still
## stuttering out (DYING) when the round flips cannot be skipped and stay dark
## for the whole next round.
func relight_all(instant: bool = false) -> void:
	for z in banks:
		if bool(banks[z]["permanent"]):
			continue
		var st: int = banks[z]["state"]
		if st == State.LIT or st == State.WARMING:
			continue
		set_bank(z, true, instant)


## How many switchable banks there are (the HUD's "LAMPS x/y" denominator).
## Counting only lit + dark made the readout read "LAMPS 0/0" for the ~1.4 s
## after every round start, while every bank was still striking (WARMING).
func bank_count() -> int:
	var n := 0
	for z in banks:
		if not bool(banks[z]["permanent"]):
			n += 1
	return n


## Gloom Wisps drink a bank: it sags for `seconds` and then recovers by itself.
func drain_bank(zone_id: String, amount: float, seconds: float) -> void:
	if not banks.has(zone_id):
		return
	var b: Dictionary = banks[zone_id]
	b["dim"] = clampf(float(b["dim"]) + amount, 0.0, 0.85)
	b["dim_t"] = maxf(float(b["dim_t"]), seconds)


func is_lit(zone_id: String) -> bool:
	if not banks.has(zone_id):
		return false
	return int(banks[zone_id]["state"]) == State.LIT


func is_dark(zone_id: String) -> bool:
	if not banks.has(zone_id):
		return true
	return int(banks[zone_id]["state"]) == State.DARK


func lit_zones() -> Array[String]:
	var out: Array[String] = []
	for z in banks:
		if bool(banks[z]["permanent"]):
			continue
		if int(banks[z]["state"]) == State.LIT:
			out.append(z)
	return out


func dark_zones() -> Array[String]:
	var out: Array[String] = []
	for z in banks:
		if bool(banks[z]["permanent"]):
			continue
		if int(banks[z]["state"]) == State.DARK:
			out.append(z)
	return out


func lit_fraction() -> float:
	var n := 0
	var lit := 0
	for z in banks:
		if bool(banks[z]["permanent"]):
			continue
		n += 1
		if int(banks[z]["state"]) == State.LIT:
			lit += 1
	if n == 0:
		return 0.0
	return float(lit) / float(n)


## True when `pos` stands inside the usable pool of a lit lamp.
func is_pos_lit(pos: Vector3, reach: float = 0.62) -> bool:
	for z in banks:
		var b: Dictionary = banks[z]
		if bool(b["permanent"]):
			continue # the crimson window bleed is not light you can stand in
		if float(b["level"]) < 0.35:
			continue
		var ls: Array = b["lights"]
		for i in range(ls.size()):
			var l: OmniLight3D = ls[i]
			if not is_instance_valid(l):
				continue
			if l.light_energy < 0.15:
				continue
			if _pool_distance(l, pos) < l.omni_range * reach:
				return true
	return false


## Lamps hang ~3.7 m above head height, so a raw 3D distance makes the middle
## of a fully lit room read as "0.19 light" and Dread climbs forever. Weigh the
## vertical offset right down and measure the pool on the floor instead.
func _pool_distance(l: OmniLight3D, pos: Vector3) -> float:
	var off := l.global_position - pos
	return Vector3(off.x, off.y * 0.30, off.z).length()


## How much usable light is on `pos`, 0..1 (used for Dread decay).
## Full value inside the plateau, then a soft edge, then nothing.
func light_at(pos: Vector3) -> float:
	var best := 0.0
	for z in banks:
		var b: Dictionary = banks[z]
		if bool(b["permanent"]):
			continue
		var lv := float(b["level"])
		if lv < 0.05:
			continue
		var stolen := float(b["dim"])
		var ls: Array = b["lights"]
		for i in range(ls.size()):
			var l: OmniLight3D = ls[i]
			if not is_instance_valid(l):
				continue
			var reach := maxf(1.0, l.omni_range * POOL_REACH)
			var d := _pool_distance(l, pos)
			var k := clampf((reach - d) / (reach * POOL_SOFT), 0.0, 1.0)
			best = maxf(best, k * lv * (1.0 - stolen * 0.6))
	for f in _fires:
		if is_instance_valid(f):
			var off2 := f.global_position - pos
			var d2 := Vector3(off2.x, off2.y * 0.30, off2.z).length()
			var k2 := clampf(1.0 - d2 / maxf(1.0, f.omni_range * 0.6), 0.0, 1.0)
			best = maxf(best, k2)
	return best


## The zone whose bank is closest to `pos` (used to pick what to kill next).
func nearest_bank(pos: Vector3) -> String:
	var best := ""
	var best_d := INF
	for z in banks:
		if bool(banks[z]["permanent"]):
			continue
		var ls: Array = banks[z]["lights"]
		for l in ls:
			var ol := l as OmniLight3D
			if ol == null:
				continue
			var d := ol.global_position.distance_to(pos)
			if d < best_d:
				best_d = d
				best = z
	return best


# ---------------------------------------------------------------------------
# The only place lamp energy is written
# ---------------------------------------------------------------------------
func _process(delta: float) -> void:
	_time += delta
	for z in banks:
		var b: Dictionary = banks[z]
		_step_bank(b, delta)
		_apply_bank(b, delta)
	for i in range(_fires.size()):
		var f := _fires[i]
		if is_instance_valid(f):
			f.light_energy = _fire_base[i] * (0.86 + 0.16 * sin(_time * 9.0 + float(i) * 1.9) + 0.08 * cos(_time * 21.0 + float(i)))


func _step_bank(b: Dictionary, delta: float) -> void:
	var st: int = b["state"]
	var t: float = float(b.get("t", 0.0)) + delta
	b["t"] = t
	var lv := float(b["level"])
	var tgt := float(b["target"])
	match st:
		State.DYING:
			# Tube stutter: on/off at random, mean brightness collapsing
			if t > 2.2:
				b["state"] = State.DARK
				b["target"] = 0.0
				bank_changed.emit(String(b["zone"]), State.DARK)
			lv = move_toward(lv, 0.0, delta * 0.45)
		State.WARMING:
			if t > 1.4:
				b["state"] = State.LIT
				b["target"] = 1.0
			lv = move_toward(lv, 1.0, delta * 0.8)
		State.LIT:
			lv = move_toward(lv, 1.0, delta * 2.0)
		State.DARK:
			lv = move_toward(lv, 0.0, delta * 3.0)
	b["level"] = lv
	if float(b["dim_t"]) > 0.0:
		b["dim_t"] = float(b["dim_t"]) - delta
	else:
		b["dim"] = move_toward(float(b["dim"]), 0.0, delta * 0.12)


func _apply_bank(b: Dictionary, _delta: float) -> void:
	var st: int = b["state"]
	var lv := float(b["level"])
	var dim := float(b["dim"])
	var col: Color = b["color"]
	var base: float = b["energy"]
	var ph: float = b["phase"]
	var k := lv * (1.0 - dim)
	match st:
		State.DYING:
			# hard stutter
			var gate := 1.0 if fposmod(_time * 9.0 + ph, 1.0) > 0.45 else 0.08
			k *= gate
		State.WARMING:
			var gate2 := 0.25 if fposmod(_time * 13.0 + ph, 1.0) > 0.55 else 1.0
			k *= gate2
		State.LIT:
			# slow mains hum; the odd brown-out dip
			k *= 0.94 + 0.06 * sin(_time * 2.3 + ph)
			if sin(_time * 0.31 + ph * 3.0) > 0.985:
				k *= 0.45
	var ls: Array = b["lights"]
	var fx: Array = b["fixtures"]
	var mats: Array = b["fixture_mats"]
	for i in range(ls.size()):
		var l: OmniLight3D = ls[i]
		if not is_instance_valid(l):
			continue
		l.light_energy = base * maxf(k, DARK_FLOOR)
		l.light_color = col if k > 0.05 else DARK_GLOW
	for i in range(fx.size()):
		var f: MeshInstance3D = fx[i]
		if not is_instance_valid(f) or i >= mats.size():
			continue
		var fm: StandardMaterial3D = mats[i]
		if k > 0.05:
			fm.albedo_color = col
			fm.emission = col
			fm.emission_energy_multiplier = 2.6 * k + 0.2
		else:
			fm.albedo_color = Color(0.45, 0.10, 0.07)
			fm.emission = Color(0.45, 0.10, 0.07)
			fm.emission_energy_multiplier = 0.5

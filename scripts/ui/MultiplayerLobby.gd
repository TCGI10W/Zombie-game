extends Control
## Multiplayer playlist browser + pre-match lobby (scenes/MultiplayerLobby.tscn).
##
## Early-2010s near-future military ops terminal: three glass columns over a
## live 3D holographic map table. Left = playlist browser, centre-bottom =
## matchmaking telemetry + map vote, right = 12-slot operator roster. The
## roster ships with simulated operators so the lobby feels alive offline;
## real peers plug in through upsert_peer() / remove_peer() (Net /
## MultiplayerSpawner hooks at the bottom). Deploying hands off to the game's
## real PvP flow, or emits deploy_requested when deploy_enabled is false.

signal deploy_requested(mode_id: String, map_id: String)
signal back_requested

enum State { BROWSE, LOBBY }
enum Phase { IDLE, SEARCHING, BALANCING, COUNTDOWN, DEPLOYING }

const AMBER := Color("#FF8A00")
const CYAN := Color("#00E5FF")
const GREEN := Color(0.32, 0.95, 0.56)
const RED := Color(1.0, 0.27, 0.22)
const YELLOW := Color(1.0, 0.8, 0.25)
const PURPLE := Color(0.76, 0.4, 1.0)
const GLASS := Color(0.04, 0.06, 0.09, 0.78)
const SOLID := Color(0.03, 0.05, 0.08, 0.96)
const SOLID_HI := Color(0.07, 0.10, 0.14, 0.97)
const TEXT := Color(0.92, 0.95, 1.0, 0.96)
const DIM := Color(0.66, 0.73, 0.8, 0.85)

const ROW_SCENE := preload("res://scenes/LobbyPlayerRow.tscn")
const HOLO_SHADER := preload("res://scenes/tactical_menu/holo_surface.gdshader")

const LOBBY_CAP := 12

var PLAYLISTS: Array[Dictionary] = [
	{"id": "tdm", "name": "CORE // TEAM DEATHMATCH", "desc": "First to 100 kills. Fast-paced infantry combat.", "online": 14210, "mode": "tdm", "accent": AMBER},
	{"id": "dom", "name": "DOMINATION", "desc": "Capture and hold objectives A, B, and C to score.", "online": 8940, "mode": "dom", "accent": CYAN},
	{"id": "hardpoint", "name": "HARDPOINT", "desc": "Secure rotating tactical zones every 60 seconds.", "online": 6120, "mode": "dom", "accent": GREEN},
	{"id": "snd", "name": "SEARCH & DESTROY", "desc": "No respawns. Defend or detonate tactical objectives.", "online": 5430, "mode": "snd", "accent": RED},
	{"id": "custom", "name": "CUSTOM GAMES", "desc": "Direct map & bot-count configurator. Private operations.", "online": 0, "mode": "", "accent": PURPLE},
]

const VOTE_MAPS: Array[Dictionary] = [
	{"id": "substation", "label": "SUBSTATION 04", "short": "SUBSTATION", "mode": "TDM · DOM · HP", "game_map": "substation"},
	{"id": "docks", "label": "CARGO DOCKS", "short": "CARGO DOCKS", "mode": "ALL MODES", "game_map": "dockyard"},
	{"id": "random", "label": "CLASSIFIED // RANDOM MAP", "short": "CLASSIFIED", "mode": "ENCRYPTED", "game_map": "random"},
]

const SIM_PLAYERS: Array[Dictionary] = [
	{"name": "SPECTRE", "clan": "VPR", "level": 55, "prestige": 2, "latency": 24},
	{"name": "HAVOC-9", "clan": "7th", "level": 48, "prestige": 1, "latency": 31},
	{"name": "iiTz_VIPER", "clan": "eXt", "level": 39, "prestige": 0, "latency": 44},
	{"name": "NOMAD", "clan": "RGN", "level": 52, "prestige": 3, "latency": 58},
	{"name": "FROSTBITE", "clan": "WLF", "level": 27, "prestige": 0, "latency": 72},
	{"name": "REAPER_07", "clan": "KGB", "level": 61, "prestige": 4, "latency": 83},
	{"name": "xX_KRAKEN_Xx", "clan": "NOVA", "level": 18, "prestige": 0, "latency": 96},
	{"name": "TALON", "clan": "TFO", "level": 44, "prestige": 1, "latency": 110},
	{"name": "DRIFTER", "clan": "", "level": 12, "prestige": 0, "latency": 132},
]
const JOIN_POOL: Array[String] = ["ECHO", "PHOENIX", "ONYX", "JACKAL", "COBALT", "SABLE"]
const CARD_ACCENTS: Array[Color] = [CYAN, AMBER, GREEN, PURPLE, RED, Color(0.3, 1.0, 0.85), YELLOW, Color(0.55, 0.8, 1.0), Color(1.0, 0.45, 0.75)]
const SIM_PRIMARIES: Array[String] = ["m4_carbine", "ak47", "scar_h", "mp5_sd", "vector_45", "benelli_m4", "m249_saw", "awm_magnum", "aug_a3", "p90_pdw"]
const SIM_SECONDARIES: Array[String] = ["deagle_50", "usp_tactical", "glock18_auto", "rpg7", "m79_thumper"]

# Map layouts on a 32x20 grid: one source of truth for both the 3D hologram
# and the 2D vote thumbnails.
const MAP_LAYOUTS := {
	"substation": {
		"buildings": [Rect2(3, 3, 6, 4), Rect2(12, 2, 8, 5), Rect2(23, 3, 6, 4), Rect2(4, 11, 5, 6), Rect2(13, 10, 7, 7), Rect2(23, 11, 6, 6), Rect2(2, 16, 4, 2), Rect2(27, 16, 3, 2)],
		"roads": [Rect2(0, 8, 32, 1), Rect2(10, 0, 1, 20), Rect2(21, 0, 1, 20)],
		"markers": [Vector2(16, 4), Vector2(6, 14), Vector2(26, 14)],
		"water": -1.0,
	},
	"docks": {
		"buildings": [Rect2(3, 3, 3, 2), Rect2(7, 3, 3, 2), Rect2(11, 3, 3, 2), Rect2(3, 6, 3, 2), Rect2(7, 6, 3, 2), Rect2(11, 6, 3, 2), Rect2(22, 2, 8, 6), Rect2(24, 10, 5, 3), Rect2(4, 11, 6, 3)],
		"roads": [Rect2(0, 9, 32, 1), Rect2(20, 0, 1, 16), Rect2(15, 10, 1, 6)],
		"markers": [Vector2(8, 4), Vector2(26, 5), Vector2(16, 13)],
		"water": 16.0,
	},
	"killhouse": {
		"buildings": [Rect2(5, 3, 7, 5), Rect2(14, 7, 4, 6), Rect2(20, 3, 7, 5), Rect2(5, 12, 7, 5), Rect2(20, 12, 7, 5)],
		"roads": [Rect2(0, 9, 32, 2), Rect2(15, 0, 2, 20)],
		"markers": [Vector2(8, 10), Vector2(16, 10), Vector2(24, 10)],
		"water": -1.0,
	},
	"scrapyard": {
		"buildings": [Rect2(4, 3, 7, 4), Rect2(21, 3, 7, 4), Rect2(11, 7, 10, 6), Rect2(4, 13, 7, 4), Rect2(21, 13, 7, 4)],
		"roads": [Rect2(9, 0, 2, 20), Rect2(21, 0, 2, 20), Rect2(0, 9, 32, 2)],
		"markers": [Vector2(7, 10), Vector2(16, 10), Vector2(25, 10)],
		"water": -1.0,
	},
	"crossfire": {
		"buildings": [Rect2(2, 2, 9, 6), Rect2(21, 2, 9, 6), Rect2(2, 12, 9, 6), Rect2(21, 12, 9, 6), Rect2(14, 7, 4, 6)],
		"roads": [Rect2(0, 8, 32, 4), Rect2(12, 0, 2, 20), Rect2(18, 0, 2, 20)],
		"markers": [Vector2(6, 10), Vector2(16, 10), Vector2(26, 10)],
		"water": -1.0,
	},
	"terminal": {
		"buildings": [Rect2(3, 2, 26, 5), Rect2(6, 12, 8, 5), Rect2(19, 11, 9, 4)],
		"roads": [Rect2(0, 8, 32, 3), Rect2(14, 7, 2, 13)],
		"markers": [Vector2(8, 9), Vector2(16, 9), Vector2(24, 9)],
		"water": -1.0,
	},
	"highway": {
		"buildings": [Rect2(4, 2, 7, 4), Rect2(21, 2, 7, 4), Rect2(4, 14, 7, 4), Rect2(21, 14, 7, 4), Rect2(13, 7, 6, 6)],
		"roads": [Rect2(0, 8, 32, 4), Rect2(15, 0, 2, 20)],
		"markers": [Vector2(6, 10), Vector2(16, 10), Vector2(26, 10)],
		"water": -1.0,
	},
	"airbase": {
		"buildings": [Rect2(3, 2, 8, 5), Rect2(13, 2, 6, 4), Rect2(21, 2, 8, 5), Rect2(12, 8, 8, 4), Rect2(4, 14, 6, 4), Rect2(22, 14, 6, 4)],
		"roads": [Rect2(0, 12, 32, 3), Rect2(15, 6, 2, 14)],
		"markers": [Vector2(7, 13), Vector2(16, 10), Vector2(25, 13)],
		"water": -1.0,
	},
}

@export var deploy_enabled: bool = true
@export_file("*.tscn") var return_scene: String = "res://scenes/main_menu.tscn"

var state: State = State.BROWSE
var phase: Phase = Phase.IDLE
var selected_playlist: int = -1
var local_ready: bool = false
var local_vote: int = -1
var votes: Array[int] = [4, 3, 2]

var _players: Array[Dictionary] = []
var _rows: Dictionary = {}
var _next_peer := 100
var _join_pool_idx := 0

# Online sessions are driven by Net's host-authoritative lobby state; the
# simulated operators, votes and joins below only run when offline.
var _online := false
var _mirroring := false
var _prev_votes: Dictionary = {}
var _prev_ready: Dictionary = {}

var _font_ui: FontVariation
var _font_mono: FontVariation
var _time := 0.0
var _phase_t := 0.0
var _countdown := 0.0
var _last_tick_sec := -1
var _telemetry_t := 0.0
var _latency := 24.0
var _online_t := 0.0
var _sim_t := 0.0
var _vote_t := 3.0
var _join_t := 8.0
var _all_ready_checked := false
var _leaving := false

# World / hologram
var _rig: Node3D
var _camera: Camera3D
var _table_root: Node3D
var _city: Node3D
var _holo_map_id: String = ""
var _markers: Array[Node3D] = []
var _glitch_blocks: Array[Node3D] = []
var _glitch_t := 0.0
var _parallax := Vector2.ZERO
var _cam_push := 0.0
var _cam_push_cur := 0.0
var _swap_tween: Tween
var _pending_city: Node3D

# UI refs
var _title: Label
var _subtitle: Label
var _rank: Label
var _clock: Label
var _lat_label: Label
var _lat_bars: Control
var _region_label: Label
var _snd_btn: Button
var _playlist_cards: Array[Button] = []
var _playlist_foot: Label
var _online_labels: Array[Label] = []
var _status_label: Label
var _status_dots: Label
var _status_bar: ProgressBar
var _status_sub: Label
var _vote_labels: Array[Label] = []
var _vote_cards: Array[Button] = []
var _vote_tags: Array[Label] = []
var _vote_tally: Label
var _roster_count: Label
var _roster_sub: Label
var _row_list: VBoxContainer
var _roster_scroll: ScrollContainer
var _feed_labels: Array[Label] = []
var _feed: Array[String] = []
var _ready_btn: Button
var _ready_label: Label
var _back_label: Label
var _modal_layer: Control
var _scrim: Button
var _modal_stack: Array[Control] = []
var _context_card: PanelContainer
var _context_peer := 0
var _context_view := "overview"
var _custom_panel: PanelContainer
var _custom_map := "nacht"
var _custom_mode := "tdm"
var _custom_bots := 7
var _loadout_panel: PanelContainer
var _fade: ColorRect
var _fade_label: Label
var _sfx_player: AudioStreamPlayer
var _static_stream: AudioStreamWAV
var _thumb_cache: Dictionary = {}


func _ready() -> void:
	_online = Net.is_online()
	_make_fonts()
	_setup_audio()
	_build_world()
	_build_scrim()
	_build_header()
	_build_playlists()
	_build_center()
	_build_roster()
	_build_bottom_bar()
	_build_modals()
	_seed_players()
	_rebuild_roster()
	_set_state(State.BROWSE, true)
	_link_focus()
	_playlist_cards[0].grab_focus.call_deferred()
	_push_feed("OPS TERMINAL ONLINE // RELAY 07 HANDSHAKE OK")
	if _online:
		_push_feed("%s SESSION // %s" % [Net.transport.to_upper(), "YOU ARE THE HOST" if Net.is_host() else "LINKED TO %s" % Net.player_name(1)])
		_sync_lobby_from_net()
	Net.lobby_changed.connect(_on_net_lobby_changed)
	Net.lobby_state_changed.connect(_on_net_lobby_state_changed)


func _exit_tree() -> void:
	if Net.lobby_changed.is_connected(_on_net_lobby_changed):
		Net.lobby_changed.disconnect(_on_net_lobby_changed)
	if Net.lobby_state_changed.is_connected(_on_net_lobby_state_changed):
		Net.lobby_state_changed.disconnect(_on_net_lobby_state_changed)
	# Leaving the terminal must not strand clients on a countdown nobody drives.
	if _online and Net.is_host() and not Net.in_game:
		Net.lobby_reset()


func _local_id() -> int:
	return Net.my_id() if _online else 1


func _is_authority() -> bool:
	return not _online or Net.is_host()


func _cap() -> int:
	return Net.active_max_players() if _online else LOBBY_CAP


# ================================================================== per-frame

func _process(delta: float) -> void:
	_time += delta
	_update_camera(delta)
	_update_hologram(delta)
	_update_telemetry(delta)
	_update_online_counts(delta)
	_update_sim_life(delta)
	_update_matchmaking(delta)
	_update_status_dots()


func _update_camera(delta: float) -> void:
	var vp := get_viewport_rect().size
	var target := Vector2.ZERO
	if vp.x > 0.0 and vp.y > 0.0:
		var m := get_viewport().get_mouse_position()
		target = ((m / vp) * 2.0 - Vector2.ONE).clamp(Vector2(-1, -1), Vector2(1, 1))
	_parallax = _parallax.lerp(target, clampf(4.0 * delta, 0.0, 1.0))
	_cam_push_cur = lerpf(_cam_push_cur, _cam_push, clampf(3.0 * delta, 0.0, 1.0))
	_camera.position = Vector3(_parallax.x * 0.07 + sin(_time * 0.23) * 0.03, -_parallax.y * 0.05 + sin(_time * 0.31) * 0.02, -_cam_push_cur)
	_camera.rotation = Vector3(-_parallax.y * 0.022, -_parallax.x * 0.028, 0.0)


func _update_hologram(delta: float) -> void:
	if _city:
		_city.rotate_y(0.14 * delta)
	for i in _markers.size():
		var mk := _markers[i]
		if is_instance_valid(mk):
			mk.rotate_y(1.8 * delta)
			mk.position.y = 0.42 + sin(_time * 2.2 + i * 2.1) * 0.035
	if _holo_map_id == "random":
		_glitch_t -= delta
		if _glitch_t <= 0.0:
			_glitch_t = 0.09
			for b in _glitch_blocks:
				if is_instance_valid(b):
					b.visible = randf() > 0.22
					b.position.x = float(b.get_meta("base_x", b.position.x)) + randf_range(-0.02, 0.02)


func _update_telemetry(delta: float) -> void:
	_telemetry_t -= delta
	if _telemetry_t > 0.0:
		return
	_telemetry_t = 0.6
	_clock.text = "SYS %s  //  UTC%s" % [Time.get_time_string_from_system(), _utc_offset()]
	if _online:
		var real := Net.lobby_ping_of(_local_id())
		var ping_txt := "HOST // LOCAL" if Net.is_host() else ("PING %03dms" % real if real >= 0 else "PING ---")
		_lat_label.text = "%s  //  %s" % [ping_txt, Net.transport.to_upper()]
		_lat_label.add_theme_color_override("font_color", CYAN if Net.is_host() or (real >= 0 and real < 60) else AMBER)
		_region_label.text = "%s  //  %d PEERS  //  %s" % [
			("HOST AUTHORITY" if Net.is_host() else "CLIENT"), Net.players.size(),
			Net.player_name(1) if not Net.is_host() else "PORT %d" % Net.PORT]
		_lat_bars.queue_redraw()
		if state == State.LOBBY and (phase == Phase.SEARCHING or phase == Phase.BALANCING):
			_status_sub.text = _net_sub()
		return
	_latency = clampf(_latency + randf_range(-5.0, 5.0), 14.0, 96.0)
	if randf() < 0.04:
		_latency = randf_range(70.0, 110.0)
	_lat_label.text = "LAT %03dms  //  RELAY 07" % int(_latency)
	_lat_label.add_theme_color_override("font_color", CYAN if _latency < 60.0 else AMBER)
	_lat_bars.queue_redraw()


func _update_online_counts(delta: float) -> void:
	_online_t -= delta
	if _online_t > 0.0:
		return
	_online_t = 1.4
	for i in PLAYLISTS.size():
		if i == PLAYLISTS.size() - 1:
			continue
		var pl: Dictionary = PLAYLISTS[i]
		pl["online"] = maxi(1000, int(pl["online"]) + randi_range(-38, 52))
		_online_labels[i].text = "%s ONLINE" % _commas(int(pl["online"]))


func _update_status_dots() -> void:
	if phase == Phase.SEARCHING or phase == Phase.BALANCING:
		_status_dots.text = ".".repeat(1 + int(_time * 2.5) % 3)
	else:
		_status_dots.text = ""


func _update_matchmaking(delta: float) -> void:
	if state != State.LOBBY or phase == Phase.IDLE or phase == Phase.DEPLOYING:
		return
	if _online:
		_update_net_matchmaking()
		return
	_phase_t -= delta
	match phase:
		Phase.SEARCHING:
			_status_bar.value = clampf(1.0 - _phase_t / 5.0, 0.0, 1.0) * 0.45
			if _phase_t <= 0.0:
				_advance_phase(Phase.BALANCING, 3.2)
			elif _others_ready() and local_ready and not _all_ready_checked:
				_all_ready_checked = true
				_push_feed("ALL OPERATORS READY // ADVANCING DEPLOYMENT")
				_advance_phase(Phase.COUNTDOWN, 10.0)
		Phase.BALANCING:
			_status_bar.value = 0.45 + clampf(1.0 - _phase_t / 3.2, 0.0, 1.0) * 0.35
			if _phase_t <= 0.0:
				_advance_phase(Phase.COUNTDOWN, 10.0)
		Phase.COUNTDOWN:
			_countdown -= delta
			_status_bar.value = 0.8 + clampf(1.0 - _countdown / 10.0, 0.0, 1.0) * 0.2
			_tick_countdown(_countdown)
			if _countdown <= 0.0:
				_sfx("kill_confirm", -4.0, 1.1)
				_deploy(false)


# Online: the host owns every transition, clients only render the shared clock.
func _update_net_matchmaking() -> void:
	var remain := Net.lobby_seconds_left()
	match phase:
		Phase.SEARCHING:
			_status_bar.value = clampf(1.0 - remain / 5.0, 0.0, 1.0) * 0.45
		Phase.BALANCING:
			_status_bar.value = 0.45 + clampf(1.0 - remain / 3.2, 0.0, 1.0) * 0.35
		Phase.COUNTDOWN:
			_countdown = remain
			_status_bar.value = 0.8 + clampf(1.0 - remain / 10.0, 0.0, 1.0) * 0.2
			_tick_countdown(remain)
	if not Net.is_host():
		return
	match phase:
		Phase.SEARCHING:
			if Net.lobby_all_ready() and not _all_ready_checked:
				_all_ready_checked = true
				_push_feed("ALL OPERATORS READY // ADVANCING DEPLOYMENT")
				_advance_phase(Phase.COUNTDOWN, 10.0)
			elif remain <= 0.0:
				_advance_phase(Phase.BALANCING, 3.2)
		Phase.BALANCING:
			if remain <= 0.0:
				_advance_phase(Phase.COUNTDOWN, 10.0)
		Phase.COUNTDOWN:
			if remain <= 0.0:
				_sfx("kill_confirm", -4.0, 1.1)
				_deploy(false)


func _tick_countdown(left: float) -> void:
	var sec := int(ceil(left))
	_status_label.text = "MATCH STARTING IN 0:%02d" % maxi(0, sec)
	if sec == _last_tick_sec:
		return
	_last_tick_sec = sec
	if sec <= 5 and sec >= 1:
		_sfx("low_ammo_tick", -6.0, 1.0 + (5 - sec) * 0.08)
		_status_label.add_theme_color_override("font_color", AMBER if sec <= 3 else TEXT)


# ================================================================== sim life

func _update_sim_life(delta: float) -> void:
	_sim_t -= delta
	if _sim_t > 0.0:
		return
	_sim_t = 0.5
	if _online:
		_update_real_life()
		return
	for p in _players:
		if bool(p.get("is_local", false)):
			continue
		var row: Button = _rows.get(int(p["peer_id"]))
		if row == null or not is_instance_valid(row):
			continue
		# Latency random walk around each operator's base ping.
		var base := int(p.get("latency", 40))
		row.call("set_latency", clampi(base + randi_range(-9, 11), 8, 220))
		# Voice chatter.
		if bool(p.get("talking", false)):
			p["talk_left"] = float(p.get("talk_left", 0.0)) - 0.5
			if float(p["talk_left"]) <= 0.0:
				p["talking"] = false
				row.call("set_talking", false)
		elif not bool(p.get("muted", false)) and randf() < (0.10 if int(p.get("team", 0)) == 0 else 0.03):
			p["talking"] = true
			p["talk_left"] = randf_range(0.8, 2.6)
			row.call("set_talking", true)
		# Simulated operators ready up while matchmaking runs.
		if state == State.LOBBY and (phase == Phase.SEARCHING or phase == Phase.BALANCING) and not bool(p.get("ready", false)):
			if randf() < 0.22:
				p["ready"] = true
				row.call("set_ready", true)
	# Simulated map votes.
	if state == State.LOBBY:
		_vote_t -= delta
		if _vote_t <= 0.0:
			_vote_t = randf_range(2.0, 4.0)
			_sim_vote()
		_join_t -= delta
		if _join_t <= 0.0:
			_join_t = randf_range(7.0, 14.0)
			_sim_join_leave()


# Real operators: every value on the row comes off the wire, nothing is invented.
func _update_real_life() -> void:
	for p in _players:
		var id := int(p["peer_id"])
		var row: Button = _rows.get(id)
		if row == null or not is_instance_valid(row):
			continue
		var ping := Net.lobby_ping_of(id)
		if int(p.get("latency", -1)) != ping:
			p["latency"] = ping
			row.call("set_latency", ping)
		var r := Net.lobby_ready_of(id)
		if bool(p.get("ready", false)) != r:
			p["ready"] = r
			row.call("set_ready", r)


func _sim_vote() -> void:
	var sims: Array[Dictionary] = []
	for p in _players:
		if not bool(p.get("is_local", false)):
			sims.append(p)
	if sims.is_empty():
		return
	var p: Dictionary = sims[randi() % sims.size()]
	var old := int(p.get("vote", randi() % 3))
	var new_i := randi() % 3
	if new_i == old:
		new_i = (old + 1) % 3
	p["vote"] = new_i
	votes[old] = maxi(0, votes[old] - 1)
	votes[new_i] += 1
	_refresh_vote_ui()
	if randf() < 0.4:
		_push_feed("%s VOTED %s" % [String(p["name"]), String(VOTE_MAPS[new_i]["label"])])


func _sim_join_leave() -> void:
	var sim_count := _players.size() - 1
	if sim_count < LOBBY_CAP - 1 and (_join_pool_idx < JOIN_POOL.size() or sim_count < 9) and randf() < 0.65:
		var nm: String = JOIN_POOL[_join_pool_idx % JOIN_POOL.size()]
		_join_pool_idx += 1
		var d := _make_sim(nm, _next_peer)
		_next_peer += 1
		_players.append(d)
		_rebuild_roster()
		_recount_votes()
		_refresh_vote_ui()
		var nr: Button = _rows.get(int(d["peer_id"]))
		if nr and is_instance_valid(nr):
			nr.modulate.a = 0.0
			create_tween().tween_property(nr, "modulate:a", 1.0 if state == State.LOBBY else 0.75, 0.4)
		_push_feed("%s JOINED THE LOBBY" % nm)
		_sfx("radio_beep", -14.0, 1.3)
	elif sim_count > 8 and randf() < 0.4:
		for i in range(_players.size() - 1, 0, -1):
			if not bool(_players[i].get("is_local", false)):
				var gone: Dictionary = _players.pop_at(i)
				_rebuild_roster()
				_recount_votes()
				_refresh_vote_ui()
				_push_feed("%s LEFT THE LOBBY" % String(gone["name"]))
				break


func _others_ready() -> bool:
	if _online:
		return Net.lobby_all_ready()
	for p in _players:
		if not bool(p.get("is_local", false)) and not bool(p.get("ready", false)):
			return false
	return true


# ================================================================== input

func _input(event: InputEvent) -> void:
	if _leaving:
		return
	var ek := event as InputEventKey
	if ek == null or not ek.pressed or ek.echo:
		return
	if ek.physical_keycode == KEY_TAB:
		_toggle_loadout_panel()
		get_viewport().set_input_as_handled()
	elif ek.physical_keycode == KEY_SPACE and state == State.LOBBY and _modal_stack.is_empty():
		var f := get_viewport().gui_get_focus_owner()
		var on_map_card := false
		for c in _vote_cards:
			if f == c:
				on_map_card = true
		if not on_map_card:
			_toggle_ready()
			get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if _leaving:
		return
	if event.is_action_pressed("ui_cancel"):
		if not _modal_stack.is_empty():
			_close_modal()
		else:
			_leave_lobby()
		get_viewport().set_input_as_handled()


# ================================================================== states

func _set_state(s: State, instant: bool = false) -> void:
	state = s
	var lobby := s == State.LOBBY
	_title.text = "PRE-MATCH LOBBY" if lobby else "PLAYLIST SELECT"
	if lobby:
		var pl: Dictionary = PLAYLISTS[selected_playlist]
		_subtitle.text = "%s  //  %s" % [String(pl["name"]), "HOSTED SESSION" if _online else "SERVER SEARCH ACTIVE"]
		_roster_sub.text = "%s  //  %s" % [String(pl["name"]), ("HOST // %s" % Net.transport.to_upper()) if _online and Net.is_host() else ("LINKED // %s" % Net.transport.to_upper() if _online else "RANKED LOBBY")]
	else:
		_subtitle.text = "HOST IS SELECTING A PLAYLIST" if _online and not Net.is_host() else "SELECT A PLAYLIST TO BEGIN MATCHMAKING"
		_roster_sub.text = "LIVE SESSION // STANDBY" if _online else "STANDBY // AWAITING PLAYLIST"
		phase = Phase.IDLE
		_status_label.text = "AWAITING PLAYLIST SELECTION"
		_status_sub.text = _browse_hint()
		_status_bar.value = 0.0
		if not _online:
			local_ready = false
		_all_ready_checked = false
	_refresh_ready_btn()
	_refresh_playlist_marks()
	_refresh_roster_dim()
	# Smooth column transition: centre widget rises, camera pushes to the table.
	var tween := create_tween().set_parallel(true).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	var cw: Control = $HUD/CenterWidget
	tween.tween_property(cw, "modulate:a", 1.0 if lobby else 0.55, 0.3 if not instant else 0.0)
	_cam_push = 0.55 if lobby else 0.0
	if lobby and not _online:
		_advance_phase(Phase.SEARCHING, randf_range(4.2, 5.8))


func _browse_hint() -> String:
	if not _online:
		return "SELECT A PLAYLIST ON THE LEFT TO OPEN A LOBBY"
	if Net.is_host():
		return "YOU ARE THE HOST // PICK A PLAYLIST TO OPEN THE LOBBY"
	return "WAITING FOR %s TO PICK A PLAYLIST" % Net.player_name(1)


# Presentation only. Timers and the network push live in _advance_phase so a
# mirrored state update can never bounce back out as a new host command.
func _set_phase(p: Phase) -> void:
	phase = p
	_last_tick_sec = -1
	match p:
		Phase.SEARCHING:
			_status_label.add_theme_color_override("font_color", TEXT)
			if _online:
				_status_label.text = "LOBBY OPEN // MUSTERING OPERATORS"
				_status_sub.text = _net_sub()
				_push_feed("LOBBY OPEN // %d OPERATORS CONNECTED" % Net.players.size())
			else:
				_status_label.text = "SEARCHING FOR DEDICATED SERVER (LESS THAN 35ms)"
				_status_sub.text = "REGION EU-WEST  //  MAX LATENCY 35ms  //  QOS PROBE ACTIVE"
				_push_feed("MATCHMAKING // SEARCHING FOR DEDICATED SERVER")
		Phase.BALANCING:
			_status_label.text = "BALANCING TEAMS"
			_status_label.add_theme_color_override("font_color", TEXT)
			_status_sub.text = _net_sub() if _online else "SERVER FOUND // FRA-07 DEDICATED  //  21ms  //  SORTING SQUADS"
			_push_feed("BALANCING TEAMS // %d OPERATORS" % _players.size())
			_sfx("radio_beep", -8.0, 1.1)
			_flash_team_headers()
		Phase.COUNTDOWN:
			_status_label.text = "MATCH STARTING IN 0:10"
			_status_label.add_theme_color_override("font_color", TEXT)
			_status_sub.text = "VOTE FOR THE NEXT MAP  //  DEPLOY ON ZERO"
			_push_feed("MATCH STARTING // CAST YOUR MAP VOTE")
		Phase.DEPLOYING:
			_status_label.text = "DEPLOYING"
			_status_bar.value = 1.0


func _net_sub() -> String:
	return "%s  //  %d/%d OPERATORS  //  %d READY" % [
		Net.transport.to_upper(), _players.size(), _cap(), Net.lobby_ready.size()]


func _advance_phase(p: Phase, secs: float) -> void:
	_phase_t = secs
	if p == Phase.COUNTDOWN:
		_countdown = secs
	_set_phase(p)
	if _online and Net.is_host() and not _mirroring:
		Net.lobby_set_phase(int(p), secs)


func _enter_lobby(idx: int) -> void:
	if idx == PLAYLISTS.size() - 1:
		if not _is_authority():
			_deny("ONLY THE HOST CAN CONFIGURE CUSTOM GAMES")
			return
		_open_custom_panel()
		return
	if _online:
		if not Net.is_host():
			_deny("HOST CONTROLS THE PLAYLIST // STANDING BY")
			return
		_all_ready_checked = false
		Net.lobby_set_playlist(idx)
		Net.lobby_set_phase(Net.LobbyPhase.SEARCHING, 5.0)
		_sfx("radio_beep", -6.0, 1.0)
		return
	selected_playlist = idx
	local_vote = -1
	votes = [4, 3, 2]
	for p in _players:
		if not bool(p.get("is_local", false)):
			p["ready"] = false
			var row: Button = _rows.get(int(p["peer_id"]))
			if row and is_instance_valid(row):
				row.call("set_ready", false)
	_distribute_sim_votes()
	_refresh_vote_ui()
	_set_state(State.LOBBY)
	_sfx("radio_beep", -6.0, 1.0)
	_push_feed("PLAYLIST LOCKED // %s" % String(PLAYLISTS[idx]["name"]))


func _deny(msg: String) -> void:
	_push_feed(msg)
	_sfx("dry_fire", -8.0, 1.0)


func _toggle_ready() -> void:
	if _online:
		if Net.lobby_playlist < 0:
			_deny("WAITING FOR THE HOST TO OPEN A LOBBY")
			return
		_sfx("kill_confirm" if not local_ready else "radio_beep", -8.0, 1.0 if not local_ready else 0.75)
		Net.lobby_set_ready(not local_ready)
		return
	local_ready = not local_ready
	for p in _players:
		if bool(p.get("is_local", false)):
			p["ready"] = local_ready
	var row: Button = _rows.get(_local_id())
	if row and is_instance_valid(row):
		row.call("set_ready", local_ready)
	_refresh_ready_btn()
	_sfx("kill_confirm" if local_ready else "radio_beep", -8.0, 1.0 if local_ready else 0.75)
	_push_feed("YOU ARE %s" % ("READY // STAND BY FOR DEPLOY" if local_ready else "NOT READY"))


func _refresh_ready_btn() -> void:
	if _ready_label == null:
		return
	if state == State.LOBBY:
		_ready_label.text = "CANCEL READY" if local_ready else "READY UP"
	elif _online and not Net.is_host():
		_ready_label.text = "REJOIN LOBBY" if Net.lobby_playlist >= 0 else "HOST SELECTING"
	else:
		_ready_label.text = "SELECT PLAYLIST"
	_back_label.text = "LEAVE LOBBY" if state == State.LOBBY else "BACK"


# ESC inside a live lobby: the host aborts matchmaking for everyone, a client
# just steps back to the ops menu (the host's lobby keeps running).
func _leave_lobby() -> void:
	if state != State.LOBBY:
		_go_back()
		return
	if _online:
		if Net.is_host():
			Net.lobby_reset()
			_push_feed("MATCHMAKING ABORTED // LOBBY CLOSED FOR EVERYONE")
		else:
			_go_back()
			return
	else:
		_set_state(State.BROWSE)
		_push_feed("MATCHMAKING ABORTED // RETURNED TO PLAYLISTS")
	_sfx("radio_beep", -8.0, 0.8)


func _go_back() -> void:
	back_requested.emit()
	GameState.return_to_mp_page = true
	_fade_to(return_scene, "RETURNING TO OPS MENU")


# ================================================================== deploy

func _deploy(from_custom: bool) -> void:
	if phase == Phase.DEPLOYING:
		return
	if _online and not Net.is_host():
		return # only the host may start the match; clients wait for _c_start_game
	_set_phase(Phase.DEPLOYING)
	if _online:
		Net.lobby_set_phase(Net.LobbyPhase.DEPLOYING, 0.0)
	var mode_id: String
	var map_id: String
	if from_custom:
		mode_id = _custom_mode
		map_id = _custom_map
		if _custom_bots <= 0:
			GameState.pvp_bot_skill = 0
		else:
			GameState.pvp_bot_skill = maxi(1, GameState.pvp_bot_skill)
			var want: int = _custom_bots + 1
			for cap in GameState.PVP_LOBBY_CAPS:
				if cap >= want:
					GameState.pvp_player_cap = cap
					break
			GameState.pvp_player_cap = maxi(GameState.pvp_player_cap, mini(want, GameState.MAX_PVP_PLAYERS))
		GameState.team_preset = 2
	else:
		var pl: Dictionary = PLAYLISTS[selected_playlist]
		mode_id = String(pl["mode"])
		var win := 0
		for i in votes.size():
			if votes[i] > votes[win]:
				win = i
		map_id = String(VOTE_MAPS[win]["game_map"])
	GameState.game_mode = "pvp"
	GameState.pvp_mode = mode_id
	GameState.pvp_map = map_id
	var resolved := GameState.resolve_pvp_map()
	var map_name := String(GameState.pvp_map_info(resolved)["name"])
	_status_label.text = "DEPLOYING TO %s" % map_name
	_status_sub.text = "%s  //  %s  //  GOOD HUNTING" % [String(GameState.PVP_MODES.get(mode_id, {}).get("short", mode_id)), map_name]
	_push_feed("DEPLOYING // %s // %s" % [mode_id.to_upper(), map_name])
	deploy_requested.emit(mode_id, map_id)
	if not deploy_enabled:
		return
	if Net.is_online():
		if Net.is_host():
			Net.sync_match_config()
			Net.start_game(false)
		return
	GameState.reset_run()
	GameState.run_id = GameState.new_run_id()
	GameState.pending_resume = false
	GameState.late_join = false
	GameState.write_save()
	_fade_to("res://scenes/game.tscn", "DEPLOYING TO %s" % map_name)


func _fade_to(scene_path: String, text: String) -> void:
	if _leaving:
		return
	_leaving = true
	_fade.visible = true
	_fade_label.text = text + "  ..."
	var t := create_tween()
	t.tween_property(_fade, "color:a", 1.0, 0.55).set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_IN)
	t.tween_interval(0.2)
	t.tween_callback(func() -> void: get_tree().change_scene_to_file(scene_path))


# ================================================================== map vote

func _cast_vote(i: int) -> void:
	if state != State.LOBBY:
		_deny("SELECT A PLAYLIST BEFORE VOTING")
		return
	if _online:
		var withdraw := local_vote == i
		_sfx("flashlight_click", -4.0, 1.0)
		_sfx("radio_beep", -10.0, 0.7 if withdraw else 1.35)
		Net.lobby_set_vote(-1 if withdraw else i)
		return
	if local_vote == i:
		local_vote = -1
		votes[i] = maxi(0, votes[i] - 1)
		_push_feed("VOTE WITHDRAWN")
		_sfx("radio_beep", -10.0, 0.7)
	else:
		if local_vote >= 0:
			votes[local_vote] = maxi(0, votes[local_vote] - 1)
		local_vote = i
		votes[i] += 1
		_sfx("flashlight_click", -4.0, 1.0)
		_sfx("radio_beep", -10.0, 1.35)
		_push_feed("YOU VOTED %s" % String(VOTE_MAPS[i]["label"]))
	_refresh_vote_ui()
	_swap_holo_map(String(VOTE_MAPS[i]["id"]))


func _leading_vote() -> int:
	var win := 0
	for i in votes.size():
		if votes[i] > votes[win]:
			win = i
	return win


func _refresh_vote_ui() -> void:
	var lead := _leading_vote()
	var total := 0
	for v in votes:
		total += v
	for i in _vote_cards.size():
		_vote_labels[i].text = str(votes[i])
		var card := _vote_cards[i]
		var mine := local_vote == i
		var sb := card.get_theme_stylebox("normal") as StyleBoxFlat
		if sb:
			sb.border_color = AMBER if mine else Color(CYAN, 0.35)
			sb.border_width_left = 5 if mine else 1
			sb.bg_color = Color(0.20, 0.11, 0.02, 0.97) if mine else SOLID
		var tied := total > 0 and votes.count(votes[lead]) > 1
		_vote_tags[i].text = "YOUR VOTE" if mine else ("" if total == 0 or i != lead else ("TIED" if tied else "LEADING"))
		_vote_tags[i].add_theme_color_override("font_color", AMBER if mine else (YELLOW if tied else GREEN))
		_vote_tags[i].visible = _vote_tags[i].text != ""
		# Badge pop.
		var badge: Control = _vote_labels[i].get_parent()
		badge.scale = Vector2(1.25, 1.25)
		var t := create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		t.tween_property(badge, "scale", Vector2.ONE, 0.22)
	_vote_tally.text = "VOTES %d  //  YOU: %s" % [total, String(VOTE_MAPS[local_vote]["short"]) if local_vote >= 0 else "—"]
	# Online the table is shared: everyone watches the map that is actually winning.
	if _online or local_vote < 0:
		_swap_holo_map(String(VOTE_MAPS[lead]["id"]))


# ================================================================== roster

func _seed_players() -> void:
	_players.clear()
	if _online:
		_sync_real_peers()
		return
	var local := {
		"peer_id": 1, "name": Net.my_name if Net.my_name != "" else "OPERATOR",
		"clan": "DPC", "level": GameState.career_level(), "prestige": mini(4, GameState.career_level() / 15),
		"latency": int(_latency), "is_local": true, "team": 0, "ready": false, "muted": false,
		"card_seed": 9001, "vote": -1,
	}
	_players.append(local)
	for i in SIM_PLAYERS.size():
		var d := _make_sim(String(SIM_PLAYERS[i]["name"]), 10 + i)
		d.merge(SIM_PLAYERS[i], true)
		d["team"] = (i + 1) % 2
		_players.append(d)
	_distribute_sim_votes()


# Keep the badge tallies honest: 9 sims split 4 / 3 / 2 across the three maps.
func _distribute_sim_votes() -> void:
	var idx := 0
	for p in _players:
		if bool(p.get("is_local", false)):
			continue
		p["vote"] = (0 if idx < 4 else (1 if idx < 7 else 2))
		idx += 1


func _recount_votes() -> void:
	if _online:
		votes = Net.lobby_tally(VOTE_MAPS.size())
		return
	votes = [0, 0, 0]
	for p in _players:
		var v := int(p.get("vote", -1))
		if v >= 0 and v < 3:
			votes[v] += 1
	if local_vote >= 0 and local_vote < 3:
		votes[local_vote] += 1


func _make_sim(nm: String, pid: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = pid * 7919 + 17
	return {
		"peer_id": pid, "name": nm, "clan": "", "level": rng.randi_range(8, 65),
		"prestige": rng.randi_range(0, 4), "latency": rng.randi_range(18, 130),
		"is_local": false, "team": rng.randi_range(0, 1), "ready": false, "muted": false,
		"talking": false, "talk_left": 0.0, "card_seed": pid * 7 + 13, "vote": rng.randi() % 3,
	}


func _rebuild_roster() -> void:
	for c in _row_list.get_children():
		_row_list.remove_child(c)
		c.queue_free()
	_rows.clear()
	var first_row: Button = null
	var team_count := 2
	for t in team_count:
		var header := _team_header(t)
		_row_list.add_child(header)
		for p in _players:
			if int(p.get("team", 0)) != t:
				continue
			var row: Button = ROW_SCENE.instantiate()
			_row_list.add_child(row)
			var accent: Color = CARD_ACCENTS[int(p["peer_id"]) % CARD_ACCENTS.size()]
			p["accent"] = accent
			row.call("setup", p, _font_ui, _font_mono)
			row.connect("activated", _on_row_activated)
			row.connect("hovered", _on_row_hovered)
			_rows[int(p["peer_id"])] = row
			if first_row == null:
				first_row = row
	_roster_count.text = "%d / %d" % [_players.size(), _cap()]
	_refresh_roster_dim()
	# Gamepad bridge between the map-vote column and the roster.
	if first_row and not _vote_cards.is_empty():
		_vote_cards[2].focus_neighbor_right = _vote_cards[2].get_path_to(first_row)
		first_row.focus_neighbor_left = first_row.get_path_to(_vote_cards[2])


func _team_header(t: int) -> Control:
	var h := Control.new()
	h.custom_minimum_size = Vector2(0, 30)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bar := ColorRect.new()
	bar.color = GameState.pvp_team_color(t)
	bar.position = Vector2(0, 8)
	bar.size = Vector2(4, 14)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(bar)
	var l := Label.new()
	l.name = "TeamLabel"
	l.position = Vector2(12, 4)
	l.add_theme_font_override("font", _font_mono)
	l.add_theme_font_size_override("font_size", 13)
	l.add_theme_color_override("font_color", GameState.pvp_team_color(t))
	var count := 0
	for p in _players:
		if int(p.get("team", 0)) == t:
			count += 1
	l.text = "%s  //  %02d OPERATORS" % [GameState.pvp_team_name(t), count]
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(l)
	return h


func _flash_team_headers() -> void:
	for c in _row_list.get_children():
		var l: Label = c.get_node_or_null("TeamLabel")
		if l:
			var t := create_tween()
			l.modulate = Color(3, 3, 3, 1)
			t.tween_property(l, "modulate", Color.WHITE, 0.6)


func _refresh_roster_dim() -> void:
	var target := 1.0 if state == State.LOBBY else 0.75
	for pid in _rows:
		var row: Button = _rows[pid]
		if is_instance_valid(row):
			row.modulate.a = target


func _on_row_hovered(_pid: int) -> void:
	_play_static()


func _on_row_activated(pid: int) -> void:
	_sfx("radio_beep", -8.0, 1.15)
	_open_context_card(pid)


# ================================================================== context card

func _open_context_card(pid: int) -> void:
	_context_peer = pid
	_context_view = "overview"
	_fill_context_card()
	var row: Button = _rows.get(pid)
	var pos := Vector2(get_viewport_rect().size.x * 0.5 - 160, 220)
	if row and is_instance_valid(row):
		pos = row.global_position + Vector2(-344, -40)
	pos.x = clampf(pos.x, 12.0, get_viewport_rect().size.x - 344.0)
	pos.y = clampf(pos.y, 90.0, get_viewport_rect().size.y - 300.0)
	_context_card.position = pos
	_open_modal(_context_card)


func _player_data(pid: int) -> Dictionary:
	for p in _players:
		if int(p["peer_id"]) == pid:
			return p
	return {}


func _fill_context_card() -> void:
	for c in _context_card.get_children():
		_context_card.remove_child(c)
		c.queue_free()
	var p := _player_data(_context_peer)
	if p.is_empty():
		_close_modal()
		return
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 7)
	_context_card.add_child(v)
	var head := HBoxContainer.new()
	v.add_child(head)
	var title := _label("OPERATOR FILE", 13, CYAN)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var close := _mini_button("X", func() -> void: _close_modal())
	head.add_child(close)
	v.add_child(_label("%s%s" % [("[%s] " % String(p["clan"])) if String(p["clan"]) != "" else "", String(p["name"])], 19, TEXT, false))
	v.add_child(_label("LVL %d  //  PRESTIGE %d  //  %s" % [int(p["level"]), int(p["prestige"]), GameState.pvp_team_name(int(p.get("team", 0)))], 12, AMBER))
	var rule := ColorRect.new()
	rule.custom_minimum_size = Vector2(0, 1)
	rule.color = Color(CYAN, 0.25)
	v.add_child(rule)

	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 4)
	body.custom_minimum_size = Vector2(0, 96)
	v.add_child(body)
	var rng := RandomNumberGenerator.new()
	rng.seed = int(p["peer_id"]) * 31 + 7
	match _context_view:
		"loadout":
			var pri: String
			var sec: String
			if bool(p.get("is_local", false)):
				var lo := GameState.get_active_loadout()
				pri = String(lo.get("primary", "m4_carbine"))
				sec = String(lo.get("secondary", "deagle_50"))
			else:
				pri = SIM_PRIMARIES[rng.randi() % SIM_PRIMARIES.size()]
				sec = SIM_SECONDARIES[rng.randi() % SIM_SECONDARIES.size()]
			var op_keys: Array = GameState.CHARACTERS.keys()
			var op: String = String(GameState.CHARACTERS[op_keys[rng.randi() % op_keys.size()]]["name"]) if not bool(p.get("is_local", false)) else String(GameState.CHARACTERS[GameState.selected_character]["name"])
			body.add_child(_label("OPERATOR  //  %s" % op, 12, TEXT))
			body.add_child(_label("PRIMARY   //  %s" % _weapon_name(pri), 12, CYAN))
			body.add_child(_label("SECONDARY //  %s" % _weapon_name(sec), 12, CYAN))
			body.add_child(_label("LETHAL    //  %s   TACTICAL //  %s" % ["FRAG GRENADE", "FLASHBANG"], 12, DIM))
			body.add_child(_label("PERK      //  %s" % ["FAST HANDS", "FLAK JACKET", "SCAVENGER"][rng.randi() % 3], 12, DIM))
		"record":
			if bool(p.get("is_local", false)):
				body.add_child(_label("LIFETIME KILLS   //  %s" % _commas(GameState.life_kills), 12, TEXT))
				body.add_child(_label("OPERATIONS RUN   //  %d" % GameState.life_runs, 12, TEXT))
				body.add_child(_label("BEST ROUND       //  %d" % GameState.best_round, 12, TEXT))
				body.add_child(_label("CAREER XP        //  %s" % _commas(GameState.career_xp), 12, CYAN))
				body.add_child(_label("SERVICE RECORD SYNCED FROM LOCAL CORE", 11, DIM))
			else:
				var kills := rng.randi_range(800, 24000)
				var deaths := maxi(1, int(kills / randf_range(0.6, 2.4)))
				body.add_child(_label("K / D            //  %.2f  (%s / %s)" % [float(kills) / deaths, _commas(kills), _commas(deaths)], 12, TEXT))
				body.add_child(_label("WINS / LOSSES    //  %d / %d" % [rng.randi_range(40, 900), rng.randi_range(30, 700)], 12, TEXT))
				body.add_child(_label("SCORE / MIN      //  %d" % rng.randi_range(180, 640), 12, TEXT))
				body.add_child(_label("ACCURACY         //  %d%%   HS%% %d%%" % [rng.randi_range(14, 38), rng.randi_range(8, 30)], 12, CYAN))
				body.add_child(_label("COMBAT RECORD // SEASON 07 ARCHIVE", 11, DIM))
		_:
			body.add_child(_label("STATUS    //  %s" % ("READY" if bool(p.get("ready", false)) else "STANDBY"), 12, GREEN if bool(p.get("ready", false)) else DIM))
			body.add_child(_label("LATENCY   //  %dms  //  RELAY 07" % int(p.get("latency", 30)), 12, TEXT))
			body.add_child(_label("VOICE     //  %s" % ("MUTED" if bool(p.get("muted", false)) else "OPEN CHANNEL"), 12, TEXT))
			body.add_child(_label("SQUAD     //  %s" % ("YOU" if bool(p.get("is_local", false)) else "CONNECTED"), 12, DIM))
			body.add_child(_label("SELECT AN ACTION BELOW TO INSPECT", 11, DIM))

	var b1 := _action_button("INSPECT OPERATOR & LOADOUT", func() -> void:
		_context_view = "loadout"
		_fill_context_card())
	var b2 := _action_button("VIEW COMBAT RECORD", func() -> void:
		_context_view = "record"
		_fill_context_card())
	var b3 := _action_button("TOGGLE MUTE  //  %s" % ("UNMUTE" if bool(p.get("muted", false)) else "MUTE"), func() -> void:
		_toggle_mute(_context_peer))
	v.add_child(b1)
	v.add_child(b2)
	v.add_child(b3)
	_refocus_modal(_context_card)


func _toggle_mute(pid: int) -> void:
	var p := _player_data(pid)
	if p.is_empty():
		return
	p["muted"] = not bool(p.get("muted", false))
	if bool(p["muted"]):
		p["talking"] = false
	var row: Button = _rows.get(pid)
	if row and is_instance_valid(row):
		row.call("set_muted", bool(p["muted"]))
	_sfx("flashlight_click", -6.0, 0.9 if bool(p["muted"]) else 1.2)
	_push_feed("%s %s" % [String(p["name"]), "MUTED" if bool(p["muted"]) else "UNMUTED"])
	if _context_peer == pid and not _modal_stack.is_empty() and _modal_stack.back() == _context_card:
		_fill_context_card()


# ================================================================== custom games

func _open_custom_panel() -> void:
	_fill_custom_panel()
	_open_modal(_custom_panel)
	_sfx("radio_beep", -6.0, 1.0)


func _fill_custom_panel() -> void:
	for c in _custom_panel.get_children():
		_custom_panel.remove_child(c)
		c.queue_free()
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 9)
	_custom_panel.add_child(v)
	var head := HBoxContainer.new()
	v.add_child(head)
	var title := _label("CUSTOM GAMES  //  PRIVATE MATCH CONFIGURATOR", 16, AMBER, false)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	head.add_child(_mini_button("X", func() -> void: _close_modal()))
	v.add_child(_rule())

	v.add_child(_label("01 // ARENA", 13, CYAN))
	var mg := GridContainer.new()
	mg.columns = 3
	mg.add_theme_constant_override("h_separation", 6)
	mg.add_theme_constant_override("v_separation", 6)
	v.add_child(mg)
	for mid in GameState.PVP_MAP_ORDER:
		var mi: Dictionary = GameState.PVP_MAPS[mid]
		var b := _chip(String(mi["short"]), _custom_map == mid, func() -> void:
			_custom_map = mid
			_fill_custom_panel(), CYAN, 13, 170)
		mg.add_child(b)
	mg.add_child(_chip("RANDOM", _custom_map == "random", func() -> void:
		_custom_map = "random"
		_fill_custom_panel(), CYAN, 13, 170))

	v.add_child(_label("02 // MODE", 13, CYAN))
	var mdg := GridContainer.new()
	mdg.columns = 2
	mdg.add_theme_constant_override("h_separation", 6)
	mdg.add_theme_constant_override("v_separation", 6)
	v.add_child(mdg)
	for pid in GameState.PVP_MODES.keys():
		var md: Dictionary = GameState.PVP_MODES[pid]
		mdg.add_child(_chip(String(md["short"]), _custom_mode == pid, func() -> void:
			_custom_mode = pid
			_fill_custom_panel(), AMBER, 13, 260))

	v.add_child(_label("03 // BOT COUNT  (FILLS EMPTY SLOTS)", 13, CYAN))
	var br := HBoxContainer.new()
	br.add_theme_constant_override("separation", 8)
	v.add_child(br)
	var minus := _mini_button("−", func() -> void:
		_custom_bots = maxi(0, _custom_bots - 1)
		_fill_custom_panel())
	minus.custom_minimum_size = Vector2(44, 38)
	br.add_child(minus)
	var count := _label("%02d" % _custom_bots, 26, TEXT, false)
	count.custom_minimum_size = Vector2(64, 0)
	count.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	br.add_child(count)
	var plus := _mini_button("+", func() -> void:
		_custom_bots = mini(31, _custom_bots + 1)
		_fill_custom_panel())
	plus.custom_minimum_size = Vector2(44, 38)
	br.add_child(plus)
	br.add_child(_label("YOU + %d BOTS  //  %d SLOT LOBBY  //  2 TEAMS" % [_custom_bots, _custom_bots + 1], 12, DIM))

	v.add_child(_rule())
	var deploy := _action_button("DEPLOY CUSTOM MATCH  >", func() -> void:
		_close_modal()
		_deploy(true))
	deploy.custom_minimum_size = Vector2(0, 48)
	v.add_child(deploy)
	_refocus_modal(_custom_panel)


# ================================================================== loadout drawer

func _toggle_loadout_panel() -> void:
	if not _modal_stack.is_empty() and _modal_stack.back() == _loadout_panel:
		_close_modal()
		return
	if not _modal_stack.is_empty():
		_close_modal()
	_fill_loadout_panel()
	_open_modal(_loadout_panel)
	_sfx("radio_beep", -8.0, 1.2)


func _fill_loadout_panel() -> void:
	for c in _loadout_panel.get_children():
		_loadout_panel.remove_child(c)
		c.queue_free()
	GameState.get_active_loadout()
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	_loadout_panel.add_child(v)
	var head := HBoxContainer.new()
	v.add_child(head)
	var title := _label("EDIT LOADOUT  //  SELECT KIT", 16, AMBER, false)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	head.add_child(_mini_button("X", func() -> void: _close_modal()))
	v.add_child(_rule())
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 300)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)
	_style_scrollbar(scroll.get_v_scroll_bar())
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 6)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	for i in GameState.custom_loadouts.size():
		var lo: Dictionary = GameState.custom_loadouts[i]
		var equipped := i == GameState.active_loadout_index
		var b := Button.new()
		b.focus_mode = Control.FOCUS_ALL
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.custom_minimum_size = Vector2(0, 52)
		b.add_theme_stylebox_override("normal", _glass_sb(Color(AMBER, 0.8) if equipped else Color(CYAN, 0.25), 4 if equipped else 1))
		b.add_theme_stylebox_override("hover", _glass_sb(AMBER, 4))
		b.add_theme_stylebox_override("focus", _glass_sb(AMBER, 4))
		b.add_theme_stylebox_override("pressed", _glass_sb(AMBER, 4))
		var bv := VBoxContainer.new()
		bv.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bv.set_anchors_preset(Control.PRESET_FULL_RECT)
		bv.offset_left = 12
		bv.offset_top = 6
		b.add_child(bv)
		var nm := _label(("▸ " if equipped else "   ") + String(lo.get("name", "KIT %d" % i)), 15, TEXT if equipped else DIM, false)
		bv.add_child(nm)
		bv.add_child(_label("%s  +  %s" % [_weapon_name(String(lo.get("primary", ""))), _weapon_name(String(lo.get("secondary", "")))], 11, CYAN if equipped else DIM))
		b.pressed.connect(func() -> void:
			GameState.set_active_loadout(i)
			_sfx("kill_confirm", -8.0, 1.0)
			_push_feed("LOADOUT EQUIPPED // %s" % String(lo.get("name", "")))
			_fill_loadout_panel())
		b.mouse_entered.connect(_play_static)
		list.add_child(b)
	v.add_child(_label("[TAB] CLOSE  //  KITS SYNC TO YOUR OPERATOR ON DEPLOY", 11, DIM))
	_refocus_modal(_loadout_panel)


# ================================================================== modals

func _open_modal(c: Control) -> void:
	if not _modal_stack.is_empty() and _modal_stack.back() == c:
		return
	_modal_stack.append(c)
	_scrim.visible = true
	_scrim.modulate.a = 0.0
	var t := create_tween()
	t.tween_property(_scrim, "modulate:a", 1.0, 0.18)
	c.visible = true
	c.modulate.a = 0.0
	c.scale = Vector2(0.96, 0.96)
	(func() -> void: c.pivot_offset = c.size * 0.5).call_deferred()
	var t2 := create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	t2.tween_property(c, "modulate:a", 1.0, 0.18)
	t2.tween_property(c, "scale", Vector2.ONE, 0.2)
	var f := _first_focusable(c)
	if f:
		f.grab_focus.call_deferred()


func _refocus_modal(c: Control) -> void:
	if c.visible and not _modal_stack.is_empty() and _modal_stack.back() == c:
		var f := _first_focusable(c)
		if f:
			f.grab_focus.call_deferred()


func _close_modal() -> void:
	if _modal_stack.is_empty():
		return
	var c: Control = _modal_stack.pop_back()
	c.visible = false
	if _modal_stack.is_empty():
		_scrim.visible = false
		var idx := clampi(selected_playlist, 0, _playlist_cards.size() - 1)
		_playlist_cards[idx].grab_focus.call_deferred()
	_sfx("radio_beep", -12.0, 0.7)


func _first_focusable(n: Node) -> Control:
	for c in n.get_children():
		if c is Button and (c as Button).focus_mode != Control.FOCUS_NONE and not (c as Button).disabled and (c as Control).visible:
			return c
		var deeper := _first_focusable(c)
		if deeper:
			return deeper
	return null


# ================================================================== header / columns UI

func _build_scrim() -> void:
	var hud: Control = $HUD
	var edge := _scrim_rect(PackedFloat32Array([0.0, 0.26, 0.34, 0.66, 0.74, 1.0]),
		PackedFloat32Array([0.78, 0.42, 0.0, 0.0, 0.42, 0.78]), true)
	var vert := _scrim_rect(PackedFloat32Array([0.0, 0.14, 0.52, 1.0]),
		PackedFloat32Array([0.55, 0.0, 0.0, 0.72]), false)
	hud.add_child(edge)
	hud.add_child(vert)
	hud.move_child(vert, 0)
	hud.move_child(edge, 0)


func _scrim_rect(offsets: PackedFloat32Array, alphas: PackedFloat32Array, horizontal: bool) -> TextureRect:
	var g := Gradient.new()
	var cols := PackedColorArray()
	for a in alphas:
		cols.append(Color(0.008, 0.016, 0.03, a))
	g.offsets = offsets
	g.colors = cols
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.width = 512 if horizontal else 4
	tex.height = 4 if horizontal else 512
	tex.fill_to = Vector2(1, 0) if horizontal else Vector2(0, 1)
	var r := TextureRect.new()
	r.texture = tex
	r.set_anchors_preset(Control.PRESET_FULL_RECT)
	r.stretch_mode = TextureRect.STRETCH_SCALE
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


func _build_header() -> void:
	var header: Control = $HUD/Header
	var kicker := _label("// DEAD PROTOCOL  ::  MULTIPLAYER OPS NODE 07", 13, Color(CYAN, 0.8))
	kicker.position = Vector2(0, 0)
	header.add_child(kicker)
	_title = _label("PLAYLIST SELECT", 34, AMBER, false)
	_title.position = Vector2(0, 18)
	header.add_child(_title)
	_subtitle = _label("SELECT A PLAYLIST TO BEGIN MATCHMAKING", 13, DIM)
	_subtitle.position = Vector2(0, 60)
	header.add_child(_subtitle)

	var badge := PanelContainer.new()
	badge.add_theme_stylebox_override("panel", _glass_sb(AMBER, 3))
	badge.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	badge.offset_left = -320
	badge.offset_right = -110
	badge.offset_top = 0
	badge.offset_bottom = 86
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(badge)
	var bv := VBoxContainer.new()
	bv.add_theme_constant_override("separation", 3)
	badge.add_child(bv)
	_rank = _label("RANK // LVL %d" % GameState.career_level(), 16, AMBER, false)
	bv.add_child(_rank)
	_clock = _label("SYS 00:00:00", 12, TEXT)
	bv.add_child(_clock)
	var lat_row := HBoxContainer.new()
	lat_row.add_theme_constant_override("separation", 8)
	bv.add_child(lat_row)
	_lat_bars = Control.new()
	_lat_bars.custom_minimum_size = Vector2(34, 14)
	_lat_bars.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_lat_bars.draw.connect(_draw_latency_bars)
	lat_row.add_child(_lat_bars)
	_lat_label = _label("LAT 024ms  //  RELAY 07", 12, CYAN)
	lat_row.add_child(_lat_label)
	_region_label = _label("REGION EU-WEST  //  DEDICATED QOS", 11, DIM)
	bv.add_child(_region_label)

	_snd_btn = Button.new()
	_snd_btn.text = "SND ON"
	_snd_btn.focus_mode = Control.FOCUS_ALL
	_snd_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_snd_btn.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_snd_btn.offset_left = -96
	_snd_btn.offset_right = 0
	_snd_btn.offset_top = 0
	_snd_btn.offset_bottom = 34
	_snd_btn.add_theme_font_override("font", _font_mono)
	_snd_btn.add_theme_font_size_override("font_size", 12)
	_style_chip_button(_snd_btn, CYAN)
	_snd_btn.pressed.connect(func() -> void:
		GameState.menu_sound = not GameState.menu_sound
		GameState.write_save()
		_refresh_snd_btn()
		if GameState.menu_sound:
			_sfx("radio_beep", -6.0, 1.2))
	_snd_btn.mouse_entered.connect(_play_static)
	header.add_child(_snd_btn)
	_refresh_snd_btn()


func _refresh_snd_btn() -> void:
	_snd_btn.text = "SND ON" if GameState.menu_sound else "SND OFF"
	_snd_btn.add_theme_color_override("font_color", CYAN if GameState.menu_sound else DIM)


func _draw_latency_bars() -> void:
	var ms := _latency
	if _online:
		ms = 0.0 if Net.is_host() else float(maxi(0, Net.lobby_ping_of(_local_id())))
	var lit := 4 if ms < 40 else (3 if ms < 60 else (2 if ms < 85 else 1))
	var c := CYAN if lit >= 3 else AMBER
	if _online and not Net.is_host() and Net.lobby_ping_of(_local_id()) < 0:
		lit = 0
		c = DIM
	var h := _lat_bars.size.y
	for i in 4:
		var bh := h * (0.35 + 0.65 * float(i + 1) / 4.0)
		_lat_bars.draw_rect(Rect2(Vector2(i * 8.0, h - bh), Vector2(5.0, bh)), c if i < lit else Color(c, 0.18))


func _build_playlists() -> void:
	var col: Control = $HUD/LeftColumn
	var head := _label("PLAYLIST BROWSER  //  %d MODES" % PLAYLISTS.size(), 13, CYAN)
	head.position = Vector2(0, 0)
	col.add_child(head)
	var list := VBoxContainer.new()
	list.position = Vector2(0, 28)
	list.size = Vector2(340, 560)
	list.add_theme_constant_override("separation", 10)
	col.add_child(list)
	for i in PLAYLISTS.size():
		var pl: Dictionary = PLAYLISTS[i]
		var card := Button.new()
		card.name = "Playlist_%s" % String(pl["id"])
		card.flat = true
		card.focus_mode = Control.FOCUS_ALL
		card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		card.custom_minimum_size = Vector2(340, 108 if i < 4 else 72)
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var empty := StyleBoxEmpty.new()
		for s: String in ["normal", "hover", "pressed", "disabled", "hover_pressed"]:
			card.add_theme_stylebox_override(s, empty)
		var focus := StyleBoxFlat.new()
		focus.bg_color = Color(0, 0, 0, 0)
		focus.border_color = Color(AMBER, 0.8)
		focus.set_border_width_all(1)
		card.add_theme_stylebox_override("focus", focus)
		list.add_child(card)

		var bg := ColorRect.new()
		bg.name = "Bg"
		bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bg.set_anchors_preset(Control.PRESET_FULL_RECT)
		bg.color = Color(0.03, 0.05, 0.08, 0.82)
		card.add_child(bg)
		var bar := ColorRect.new()
		bar.name = "AccentBar"
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.anchor_bottom = 1.0
		bar.offset_top = 8.0
		bar.offset_bottom = -8.0
		bar.offset_right = 0.0
		bar.color = pl["accent"]
		card.add_child(bar)
		var idx := _label("0%d" % (i + 1), 12, Color(CYAN, 0.6))
		idx.position = Vector2(14, 8)
		card.add_child(idx)
		var nm := _label(String(pl["name"]), 17, TEXT, false)
		nm.name = "Name"
		nm.position = Vector2(14, 26)
		card.add_child(nm)
		if i < 4:
			var desc := _label(String(pl["desc"]), 10, DIM)
			desc.position = Vector2(14, 50)
			desc.custom_minimum_size = Vector2(312, 0)
			desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			card.add_child(desc)
			desc.size = Vector2(312, 30)
			var on := _label("%s ONLINE" % _commas(int(pl["online"])), 12, GREEN)
			on.name = "Online"
			on.position = Vector2(14, 86)
			card.add_child(on)
			_online_labels.append(on)
		else:
			_online_labels.append(null)
			var cfg := _label("MAP + BOT CONFIGURATOR  >", 12, PURPLE)
			cfg.position = Vector2(14, 50)
			card.add_child(cfg)
		var active := _label("ACTIVE", 11, AMBER)
		active.name = "ActiveTag"
		active.set_anchors_preset(Control.PRESET_TOP_RIGHT)
		active.offset_left = -70
		active.offset_top = 8
		active.offset_right = -12
		active.visible = false
		card.add_child(active)

		card.mouse_entered.connect(_on_playlist_hover.bind(i, true))
		card.mouse_exited.connect(_on_playlist_hover.bind(i, false))
		card.focus_entered.connect(_on_playlist_hover.bind(i, true))
		card.focus_exited.connect(_on_playlist_hover.bind(i, false))
		card.pressed.connect(_enter_lobby.bind(i))
		_playlist_cards.append(card)
	var foot := _label("LIVE COUNTS REFRESH EVERY 1.4s  //  SIMULATED FEED", 10, Color(DIM, 0.6))
	foot.position = Vector2(0, 596)
	col.add_child(foot)
	_playlist_foot = foot


func _on_playlist_hover(i: int, on: bool) -> void:
	var card := _playlist_cards[i]
	var bar: ColorRect = card.get_node("AccentBar")
	var nm: Label = card.get_node("Name")
	var bg: ColorRect = card.get_node("Bg")
	var t := create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	t.tween_property(bar, "offset_right", 7.0 if on else 0.0, 0.15)
	t.tween_property(nm, "position:x", 26.0 if on else 14.0, 0.15)
	t.tween_property(bg, "color", Color(0.07, 0.1, 0.14, 0.92) if on else Color(0.03, 0.05, 0.08, 0.82), 0.15)
	t.tween_property(nm, "theme_override_colors/font_color", Color.WHITE if on else TEXT, 0.15)
	if on:
		_play_static()
		if not card.has_focus() and _modal_stack.is_empty():
			card.grab_focus()


func _refresh_playlist_marks() -> void:
	var locked := _online and not Net.is_host()
	for i in _playlist_cards.size():
		var card := _playlist_cards[i]
		var tag: Label = card.get_node("ActiveTag")
		tag.visible = state == State.LOBBY and i == selected_playlist
		# Darken rather than fade: alpha here would let the hologram bleed
		# through the card and swallow the description text. The ACTIVE tag
		# stays at full brightness so the live playlist is still findable.
		for child in card.get_children():
			if child != tag:
				(child as CanvasItem).modulate = Color(0.52, 0.56, 0.62, 1.0) if locked else Color.WHITE
	if _playlist_foot:
		_playlist_foot.text = "PLAYLIST CONTROL // %s" % Net.player_name(1) if locked else ("HOST CONTROL // PICK A PLAYLIST FOR EVERYONE" if _online else "LIVE COUNTS REFRESH EVERY 1.4s  //  SIMULATED FEED")
		_playlist_foot.add_theme_color_override("font_color", Color(AMBER, 0.8) if _online else Color(DIM, 0.6))


func _build_center() -> void:
	var cw: Control = $HUD/CenterWidget
	var status := PanelContainer.new()
	status.add_theme_stylebox_override("panel", _glass_sb(CYAN, 3, SOLID))
	status.position = Vector2(0, 0)
	status.size = Vector2(460, 86)
	status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cw.add_child(status)
	var sv := VBoxContainer.new()
	sv.add_theme_constant_override("separation", 5)
	status.add_child(sv)
	var sr := HBoxContainer.new()
	sv.add_child(sr)
	_status_label = _label("AWAITING PLAYLIST SELECTION", 13, TEXT)
	_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_label.clip_text = true
	sr.add_child(_status_label)
	_status_dots = _label("", 13, AMBER)
	_status_dots.custom_minimum_size = Vector2(24, 0)
	sr.add_child(_status_dots)
	_status_bar = ProgressBar.new()
	_status_bar.custom_minimum_size = Vector2(0, 6)
	_status_bar.show_percentage = false
	_status_bar.max_value = 1.0
	_status_bar.value = 0.0
	var sb_bg := StyleBoxFlat.new()
	sb_bg.bg_color = Color(0.02, 0.03, 0.05, 0.9)
	sb_bg.border_color = Color(CYAN, 0.3)
	sb_bg.set_border_width_all(1)
	var sb_fill := StyleBoxFlat.new()
	sb_fill.bg_color = AMBER
	_status_bar.add_theme_stylebox_override("background", sb_bg)
	_status_bar.add_theme_stylebox_override("fill", sb_fill)
	sv.add_child(_status_bar)
	_status_sub = _label("SELECT A PLAYLIST ON THE LEFT TO OPEN A LOBBY", 11, DIM)
	_status_sub.clip_text = true
	sv.add_child(_status_sub)

	var vote_head := HBoxContainer.new()
	vote_head.position = Vector2(0, 98)
	vote_head.size = Vector2(460, 20)
	vote_head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cw.add_child(vote_head)
	var vh := _label("MAP VOTE  //  NEXT ROTATION", 13, CYAN)
	vh.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vote_head.add_child(vh)
	_vote_tally = _label("", 11, DIM)
	vote_head.add_child(_vote_tally)

	var row := HBoxContainer.new()
	row.position = Vector2(0, 124)
	row.size = Vector2(460, 168)
	row.add_theme_constant_override("separation", 10)
	cw.add_child(row)
	for i in VOTE_MAPS.size():
		var mp: Dictionary = VOTE_MAPS[i]
		var card := Button.new()
		card.name = "Map_%s" % String(mp["id"])
		card.focus_mode = Control.FOCUS_ALL
		card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		card.custom_minimum_size = Vector2(146, 168)
		card.add_theme_stylebox_override("normal", _glass_sb(Color(CYAN, 0.35), 1, SOLID))
		card.add_theme_stylebox_override("hover", _glass_sb(AMBER, 3, SOLID_HI))
		card.add_theme_stylebox_override("focus", _glass_sb(AMBER, 3, SOLID_HI))
		card.add_theme_stylebox_override("pressed", _glass_sb(AMBER, 5, SOLID_HI))
		row.add_child(card)
		var thumb := TextureRect.new()
		thumb.texture = _map_thumb(String(mp["id"]))
		thumb.position = Vector2(6, 6)
		thumb.size = Vector2(134, 84)
		thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		thumb.stretch_mode = TextureRect.STRETCH_SCALE
		thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(thumb)
		if String(mp["id"]) == "random":
			var lock := ColorRect.new()
			lock.position = Vector2(6, 6)
			lock.size = Vector2(134, 84)
			lock.color = Color(0.01, 0.02, 0.03, 0.55)
			lock.mouse_filter = Control.MOUSE_FILTER_IGNORE
			card.add_child(lock)
			var enc := _label("// ENCRYPTED //", 11, AMBER)
			enc.position = Vector2(6, 40)
			enc.size = Vector2(134, 20)
			enc.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			card.add_child(enc)
		var nm := _label(String(mp["label"]), 12, TEXT, false)
		nm.position = Vector2(8, 96)
		nm.custom_minimum_size = Vector2(132, 0)
		nm.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		card.add_child(nm)
		nm.size = Vector2(132, 30)
		var md := _label(String(mp["mode"]), 10, DIM)
		md.position = Vector2(8, 128)
		card.add_child(md)
		var tag := _label("", 10, AMBER)
		tag.position = Vector2(8, 148)
		tag.visible = false
		card.add_child(tag)
		_vote_tags.append(tag)
		var badge := PanelContainer.new()
		var bsb := StyleBoxFlat.new()
		bsb.bg_color = Color(0.02, 0.03, 0.05, 0.96)
		bsb.border_color = AMBER
		bsb.set_border_width_all(1)
		bsb.content_margin_left = 6
		bsb.content_margin_right = 6
		bsb.content_margin_top = 1
		bsb.content_margin_bottom = 1
		badge.add_theme_stylebox_override("panel", bsb)
		badge.set_anchors_preset(Control.PRESET_TOP_RIGHT)
		badge.offset_left = -44
		badge.offset_right = -8
		badge.offset_top = 10
		badge.offset_bottom = 34
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(badge)
		var vl := _label("0", 14, AMBER)
		vl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		badge.add_child(vl)
		_vote_labels.append(vl)
		card.pressed.connect(_cast_vote.bind(i))
		card.mouse_entered.connect(_play_static)
		_vote_cards.append(card)
	_refresh_vote_ui()


func _build_roster() -> void:
	var col: Control = $HUD/RightColumn
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _glass_sb(CYAN, 3))
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	panel.add_child(v)
	var head := HBoxContainer.new()
	v.add_child(head)
	var title := _label("LOBBY ROSTER", 16, TEXT, false)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	_roster_count = _label("10 / 12", 16, AMBER)
	head.add_child(_roster_count)
	_roster_sub = _label("STANDBY // AWAITING PLAYLIST", 11, DIM)
	v.add_child(_roster_sub)
	var rule := ColorRect.new()
	rule.custom_minimum_size = Vector2(0, 1)
	rule.color = Color(CYAN, 0.25)
	v.add_child(rule)
	_roster_scroll = ScrollContainer.new()
	_roster_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_roster_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_roster_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_RESERVE
	v.add_child(_roster_scroll)
	_style_scrollbar(_roster_scroll.get_v_scroll_bar())
	_row_list = VBoxContainer.new()
	_row_list.add_theme_constant_override("separation", 6)
	_row_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_roster_scroll.add_child(_row_list)
	var foot := _label("CLICK AN OPERATOR TO INSPECT  //  VOICE + SIGNAL LIVE", 10, Color(DIM, 0.7))
	v.add_child(foot)


func _build_bottom_bar() -> void:
	var bar: Control = $HUD/BottomBar
	var rule := ColorRect.new()
	rule.color = Color(CYAN, 0.18)
	rule.anchor_right = 1.0
	rule.offset_bottom = 1.0
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_child(rule)
	# Intel feed (left).
	var feed_clip := Control.new()
	feed_clip.clip_contents = true
	feed_clip.position = Vector2(0, 10)
	feed_clip.size = Vector2(560, 60)
	feed_clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_child(feed_clip)
	for i in 3:
		var fl := _label("", 11, Color(DIM, 0.9))
		fl.position = Vector2(0, i * 20)
		fl.clip_text = true
		fl.custom_minimum_size = Vector2(560, 0)
		feed_clip.add_child(fl)
		_feed_labels.append(fl)
	# Actions (right).
	var actions := HBoxContainer.new()
	actions.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	actions.offset_left = -672
	actions.offset_right = 0
	actions.offset_top = 12
	actions.offset_bottom = 62
	actions.add_theme_constant_override("separation", 12)
	bar.add_child(actions)
	var back := _key_action("ESC", "BACK", _leave_lobby)
	_back_label = back.find_child("ActionLabel", true, false) as Label
	actions.add_child(back)
	actions.add_child(_key_action("TAB", "EDIT LOADOUT", _toggle_loadout_panel))
	var ready := _key_action("SPACE", "SELECT PLAYLIST", func() -> void:
		if state == State.LOBBY:
			_toggle_ready()
			return
		if _online and not Net.is_host():
			if Net.lobby_playlist >= 0:
				_sync_lobby_from_net()
			else:
				_deny("WAITING FOR %s TO PICK A PLAYLIST" % Net.player_name(1))
			return
		var f := get_viewport().gui_get_focus_owner()
		for i in _playlist_cards.size():
			if f == _playlist_cards[i]:
				_enter_lobby(i)
				return
		_enter_lobby(0))
	_ready_btn = ready
	_ready_label = ready.find_child("ActionLabel", true, false) as Label
	actions.add_child(ready)


func _key_action(key: String, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.flat = true
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size = Vector2(216, 50)
	var empty := StyleBoxEmpty.new()
	for s: String in ["normal", "hover", "pressed", "disabled", "hover_pressed"]:
		b.add_theme_stylebox_override(s, empty)
	b.add_theme_stylebox_override("focus", _glass_sb(AMBER, 2))
	var h := HBoxContainer.new()
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.set_anchors_preset(Control.PRESET_FULL_RECT)
	h.offset_left = 10
	h.add_theme_constant_override("separation", 10)
	b.add_child(h)
	var cap := PanelContainer.new()
	cap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var cap_sb := StyleBoxFlat.new()
	cap_sb.bg_color = Color(0.08, 0.1, 0.14, 0.95)
	cap_sb.border_color = Color(AMBER, 0.7)
	cap_sb.set_border_width_all(1)
	cap_sb.border_width_bottom = 3
	cap_sb.set_corner_radius_all(2)
	cap_sb.content_margin_left = 8
	cap_sb.content_margin_right = 8
	cap_sb.content_margin_top = 4
	cap_sb.content_margin_bottom = 4
	cap.add_theme_stylebox_override("panel", cap_sb)
	cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(cap)
	var kl := _label(key, 13, AMBER)
	cap.add_child(kl)
	var al := _label(text, 14, TEXT, false)
	al.name = "ActionLabel"
	al.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(al)
	b.pressed.connect(cb)
	b.mouse_entered.connect(_play_static)
	return b


func _build_modals() -> void:
	_modal_layer = $ModalLayer
	_scrim = Button.new()
	_scrim.flat = true
	_scrim.focus_mode = Control.FOCUS_NONE
	_scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_scrim.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	var sc := ColorRect.new()
	sc.set_anchors_preset(Control.PRESET_FULL_RECT)
	sc.color = Color(0.01, 0.02, 0.035, 0.62)
	sc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scrim.add_child(sc)
	_scrim.visible = false
	_scrim.pressed.connect(_close_modal)
	_modal_layer.add_child(_scrim)

	_context_card = PanelContainer.new()
	_context_card.add_theme_stylebox_override("panel", _glass_sb(AMBER, 4, SOLID))
	_context_card.custom_minimum_size = Vector2(320, 0)
	_context_card.visible = false
	_modal_layer.add_child(_context_card)

	_custom_panel = PanelContainer.new()
	_custom_panel.add_theme_stylebox_override("panel", _glass_sb(PURPLE, 4, SOLID))
	_custom_panel.custom_minimum_size = Vector2(560, 0)
	_custom_panel.set_anchors_preset(Control.PRESET_CENTER)
	_custom_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_custom_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	_custom_panel.visible = false
	_modal_layer.add_child(_custom_panel)

	_loadout_panel = PanelContainer.new()
	_loadout_panel.add_theme_stylebox_override("panel", _glass_sb(CYAN, 4, SOLID))
	_loadout_panel.custom_minimum_size = Vector2(480, 0)
	_loadout_panel.set_anchors_preset(Control.PRESET_CENTER)
	_loadout_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_loadout_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	_loadout_panel.visible = false
	_modal_layer.add_child(_loadout_panel)

	_fade = ColorRect.new()
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fade.color = Color(0.027, 0.039, 0.059, 0.0)
	_fade.mouse_filter = Control.MOUSE_FILTER_STOP
	_fade.visible = false
	_modal_layer.add_child(_fade)
	_fade_label = _label("", 28, AMBER, false)
	_fade_label.set_anchors_preset(Control.PRESET_CENTER)
	_fade_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_fade_label.grow_vertical = Control.GROW_DIRECTION_BOTH
	_fade.add_child(_fade_label)


func _link_focus() -> void:
	for i in _playlist_cards.size():
		var c := _playlist_cards[i]
		if i > 0:
			c.focus_neighbor_top = c.get_path_to(_playlist_cards[i - 1])
		if i < _playlist_cards.size() - 1:
			c.focus_neighbor_bottom = c.get_path_to(_playlist_cards[i + 1])
		c.focus_neighbor_right = c.get_path_to(_vote_cards[0])
	for i in _vote_cards.size():
		var c := _vote_cards[i]
		if i > 0:
			c.focus_neighbor_left = c.get_path_to(_vote_cards[i - 1])
		if i < _vote_cards.size() - 1:
			c.focus_neighbor_right = c.get_path_to(_vote_cards[i + 1])
		c.focus_neighbor_top = c.get_path_to(_playlist_cards[0])
	_vote_cards[0].focus_neighbor_left = _vote_cards[0].get_path_to(_playlist_cards[0])


# ================================================================== feed

func _push_feed(text: String) -> void:
	_feed.append("[%s] %s" % [Time.get_time_string_from_system(), text])
	if _feed.size() > 3:
		_feed.pop_front()
	for i in _feed_labels.size():
		var idx := _feed.size() - _feed_labels.size() + i
		_feed_labels[i].text = _feed[idx] if idx >= 0 else ""
		_feed_labels[i].modulate.a = 0.55 + 0.45 * float(i + 1) / _feed_labels.size()


# ================================================================== audio

func _setup_audio() -> void:
	_sfx_player = $Sfx
	_static_stream = _make_static()


func _make_static() -> AudioStreamWAV:
	var rate := 22050
	var n := int(rate * 0.07)
	var data := PackedByteArray()
	data.resize(n * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	for i in n:
		var t := float(i) / n
		var gate := 1.0 if fmod(t * 9.0, 1.0) < 0.55 else 0.25
		var env := pow(1.0 - t, 2.2) * (0.35 + 0.65 * gate)
		var v := rng.randf_range(-1.0, 1.0) * env * 0.5
		data.encode_s16(i * 2, int(clampf(v, -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = rate
	w.stereo = false
	w.data = data
	return w


func _sound_on() -> bool:
	return GameState.menu_sound


func _play_static() -> void:
	if not _sound_on() or _static_stream == null:
		return
	_sfx_player.stream = _static_stream
	_sfx_player.volume_db = -21.0
	_sfx_player.pitch_scale = randf_range(0.9, 1.15)
	_sfx_player.play()


func _sfx(name: String, vol: float = -8.0, pitch: float = 1.0) -> void:
	if _sound_on():
		GameState.play_sfx(name, vol, pitch)


# ================================================================== 3D hologram table

func _build_world() -> void:
	var world: Node3D = $SubViewportContainer/SubViewport/LobbyWorld3D
	_rig = world.get_node("CameraRig")
	_camera = _rig.get_node("MainCamera")
	_table_root = world.get_node("MapTableRoot")
	_rig.position = Vector3(0, 3.0, 4.4)
	_rig.look_at(Vector3(0, 0.35, 0), Vector3.UP)
	var key: SpotLight3D = world.get_node("KeyLight_Cyan")
	key.look_at(Vector3(0, 0.9, 0), Vector3.UP)
	var rim: SpotLight3D = world.get_node("RimLight_Amber")
	rim.look_at(Vector3(0, 0.9, 0), Vector3.UP)

	var steel := _mat(Color(0.07, 0.08, 0.095), 0.85, 0.4)
	var dark := _mat(Color(0.03, 0.035, 0.045), 0.6, 0.6)
	var floor_mat := _mat(Color(0.04, 0.045, 0.055), 0.1, 0.9)
	_plane(world, Vector2(26, 26), Vector3.ZERO, floor_mat)
	_box(world, Vector3(10, 4, 0.3), Vector3(0, 2, -4.4), dark)
	_box(world, Vector3(0.14, 3.4, 0.14), Vector3(-3.4, 1.7, -3.6), steel)
	_box(world, Vector3(0.14, 3.4, 0.14), Vector3(3.4, 1.7, -3.6), steel)
	_box(world, Vector3(9.6, 0.03, 0.03), Vector3(0, 2.9, -4.2), _emissive(CYAN, 1.8))
	_box(world, Vector3(9.6, 0.02, 0.02), Vector3(0, 0.5, -4.2), _emissive(AMBER, 1.6))

	# Table.
	_box(_table_root, Vector3(3.3, 0.8, 2.25), Vector3(0, 0.4, 0), dark)
	_box(_table_root, Vector3(3.45, 0.06, 2.4), Vector3(0, 0.83, 0), steel)
	_box(_table_root, Vector3(3.42, 0.014, 0.014), Vector3(0, 0.862, 1.2), _emissive(AMBER, 2.2))
	_box(_table_root, Vector3(3.42, 0.014, 0.014), Vector3(0, 0.862, -1.2), _emissive(CYAN, 2.0))
	_plane(_table_root, Vector2(3.24, 2.16), Vector3(0, 0.868, 0), _holo(0, CYAN, Vector2(32, 20), 0.5))
	_plane(_table_root, Vector2(2.5, 2.5), Vector3(0, 0.872, 0), _holo(3, CYAN, Vector2(1, 1), 0.65))
	var glow := OmniLight3D.new()
	glow.light_color = CYAN
	glow.light_energy = 0.7
	glow.omni_range = 2.6
	glow.position = Vector3(0, 1.4, 0)
	_table_root.add_child(glow)


func _swap_holo_map(id: String, instant: bool = false) -> void:
	if id == _holo_map_id:
		return
	_holo_map_id = id
	if _swap_tween and _swap_tween.is_valid():
		_swap_tween.kill()
		_swap_tween = null
	if _pending_city and is_instance_valid(_pending_city):
		_pending_city.queue_free()
	_pending_city = null
	if _city and is_instance_valid(_city) and not instant:
		var old := _city
		_city = null
		_pending_city = old
		_swap_tween = create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		_swap_tween.tween_property(old, "scale:y", 0.02, 0.2)
		_swap_tween.tween_callback(func() -> void:
			old.queue_free()
			_pending_city = null
			var c := _build_city(id)
			c.scale.y = 0.02
			_swap_tween = create_tween().set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
			_swap_tween.tween_property(c, "scale:y", 1.0, 0.35))
	else:
		if _city and is_instance_valid(_city):
			_city.queue_free()
		_build_city(id)


func _build_city(id: String) -> Node3D:
	_markers.clear()
	_glitch_blocks.clear()
	_city = Node3D.new()
	_city.name = "HoloCity"
	_city.position = Vector3(0, 0.88, 0)
	_table_root.add_child(_city)
	var layout: Dictionary = _layout_for(id)
	var tint := CYAN
	var alt := AMBER
	if id == "random":
		tint = AMBER
		alt = RED
	var wire := _wire_mat(tint)
	var wire_alt := _wire_mat(alt)
	var fill := _emissive(tint, 0.5, 0.05)
	var s := 0.09
	var off := Vector3(-16 * s, 0, -10 * s)
	var rng := RandomNumberGenerator.new()
	rng.seed = 777
	var buildings: Array = layout["buildings"]
	for i in buildings.size():
		var r: Rect2 = buildings[i]
		var h := 0.1 + rng.randf() * 0.34
		var pos := off + Vector3((r.position.x + r.size.x * 0.5) * s, h * 0.5, (r.position.y + r.size.y * 0.5) * s)
		var size := Vector3(r.size.x * s * 0.92, h, r.size.y * s * 0.92)
		var wb := _wire_box(size, wire_alt if i % 5 == 4 else wire)
		wb.position = pos
		_city.add_child(wb)
		var fb := _box(_city, size, pos, fill)
		if id == "random":
			wb.set_meta("base_x", wb.position.x)
			fb.set_meta("base_x", fb.position.x)
			_glitch_blocks.append(wb)
			_glitch_blocks.append(fb)
	for r in layout["roads"]:
		var rp := off + Vector3((r.position.x + r.size.x * 0.5) * s, 0.006, (r.position.y + r.size.y * 0.5) * s)
		_box(_city, Vector3(r.size.x * s, 0.008, r.size.y * s), rp, _emissive(alt, 0.7 if id == "random" else 1.2, 0.35 if id == "random" else 0.5))
	var water := float(layout["water"])
	if water >= 0.0:
		var wp := off + Vector3(16 * s, 0.004, (water + (20.0 - water) * 0.5) * s)
		_box(_city, Vector3(32 * s, 0.006, (20.0 - water) * s), wp, _emissive(CYAN, 0.8, 0.12))
	var markers: Array = layout["markers"]
	for i in markers.size():
		var m: Vector2 = markers[i]
		var mk := _box(_city, Vector3(0.05, 0.05, 0.05), off + Vector3(m.x * s, 0.42, m.y * s), _emissive(AMBER, 3.0))
		mk.rotation = Vector3(0.6, 0.8, 0.6)
		_markers.append(mk)
		var lab := Label3D.new()
		lab.text = ["A", "B", "C"][i % 3]
		lab.font_size = 32
		lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lab.no_depth_test = true
		lab.modulate = AMBER
		lab.position = off + Vector3(m.x * s, 0.52, m.y * s)
		_city.add_child(lab)
	if id == "random":
		var q := Label3D.new()
		q.text = "?"
		q.font_size = 96
		q.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		q.no_depth_test = true
		q.modulate = Color(RED, 0.55)
		q.position = Vector3(0, 0.5, 0)
		_city.add_child(q)
	return _city


func _layout_for(id: String) -> Dictionary:
	if MAP_LAYOUTS.has(id):
		return MAP_LAYOUTS[id]
	# CLASSIFIED: deterministic scrambled block field.
	var rng := RandomNumberGenerator.new()
	rng.seed = 1337
	var buildings: Array = []
	for i in 14:
		buildings.append(Rect2(rng.randi_range(1, 27), rng.randi_range(1, 16), rng.randi_range(2, 5), rng.randi_range(2, 4)))
	return {"buildings": buildings, "roads": [Rect2(0, 10, 32, 1)], "markers": [], "water": -1.0}


func _map_thumb(id: String) -> ImageTexture:
	if _thumb_cache.has(id):
		return _thumb_cache[id]
	var w := 192
	var h := 120
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var bg := Color(0.02, 0.035, 0.055)
	var grid := Color(0.05, 0.15, 0.19)
	var bld := Color(0.07, 0.30, 0.36)
	var bld_edge := Color(0.16, 0.74, 0.84)
	var road := Color(0.52, 0.31, 0.07)
	var layout: Dictionary = _layout_for(id)
	if id == "random":
		var rng := RandomNumberGenerator.new()
		rng.seed = 99
		for y in h:
			for x in w:
				var n := rng.randf()
				var c := Color(0.03 + n * 0.05, 0.02 + n * 0.03, 0.02 + n * 0.02)
				if (x + y) % 24 < 5:
					c = Color(0.17 + n * 0.10, 0.10 + n * 0.06, 0.02 + n * 0.03)
				img.set_pixel(x, y, c)
	else:
		for y in h:
			for x in w:
				var c := bg
				if x % 6 == 0 or y % 6 == 0:
					c = grid
				img.set_pixel(x, y, c)
		var water := float(layout["water"])
		if water >= 0.0:
			for y in range(int(water * 6), h):
				for x in w:
					img.set_pixel(x, y, Color(0.02, 0.12, 0.16, 1.0))
		for r in layout["roads"]:
			_img_rect(img, Rect2(r.position.x * 6, r.position.y * 6, r.size.x * 6, r.size.y * 6), road)
		for i in layout["buildings"].size():
			var r: Rect2 = layout["buildings"][i]
			var rc := Rect2(r.position.x * 6, r.position.y * 6, r.size.x * 6, r.size.y * 6)
			_img_rect(img, rc, bld if i % 5 != 4 else Color(0.40, 0.23, 0.05))
			_img_rect_outline(img, rc, bld_edge if i % 5 != 4 else Color(0.95, 0.55, 0.10))
		for m in layout["markers"]:
			_img_dot(img, Vector2(m.x * 6, m.y * 6), 3.0, AMBER)
	var tex := ImageTexture.create_from_image(img)
	_thumb_cache[id] = tex
	return tex


func _img_rect(img: Image, r: Rect2, c: Color) -> void:
	for y in range(maxi(0, int(r.position.y)), mini(img.get_height(), int(r.end.y))):
		for x in range(maxi(0, int(r.position.x)), mini(img.get_width(), int(r.end.x))):
			img.set_pixel(x, y, c)


func _img_rect_outline(img: Image, r: Rect2, c: Color) -> void:
	for x in range(maxi(0, int(r.position.x)), mini(img.get_width(), int(r.end.x))):
		img.set_pixel(x, maxi(0, int(r.position.y)), c)
		img.set_pixel(x, mini(img.get_height() - 1, int(r.end.y) - 1), c)
	for y in range(maxi(0, int(r.position.y)), mini(img.get_height(), int(r.end.y))):
		img.set_pixel(maxi(0, int(r.position.x)), y, c)
		img.set_pixel(mini(img.get_width() - 1, int(r.end.x) - 1), y, c)


func _img_dot(img: Image, p: Vector2, rad: float, c: Color) -> void:
	for y in range(maxi(0, int(p.y - rad)), mini(img.get_height(), int(p.y + rad + 1))):
		for x in range(maxi(0, int(p.x - rad)), mini(img.get_width(), int(p.x + rad + 1))):
			if Vector2(x, y).distance_to(p) <= rad:
				img.set_pixel(x, y, c)


# ================================================================== 3D helpers

func _mat(albedo: Color, metallic: float, roughness: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = albedo
	m.metallic = metallic
	m.roughness = roughness
	return m


func _emissive(col: Color, energy: float, alpha: float = 1.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(col, alpha)
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = energy
	if alpha < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


func _holo(mode: int, tint: Color, cells: Vector2, intensity: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = HOLO_SHADER
	m.set_shader_parameter("mode", mode)
	m.set_shader_parameter("tint", tint)
	m.set_shader_parameter("alt_tint", AMBER)
	m.set_shader_parameter("cells", cells)
	m.set_shader_parameter("intensity", intensity)
	return m


func _wire_mat(col: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(col, 0.85)
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = 1.6
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	return m


func _wire_box(size: Vector3, mat: Material) -> MeshInstance3D:
	var h := size * 0.5
	var corners: Array[Vector3] = [
		Vector3(-h.x, -h.y, -h.z), Vector3(h.x, -h.y, -h.z), Vector3(h.x, -h.y, h.z), Vector3(-h.x, -h.y, h.z),
		Vector3(-h.x, h.y, -h.z), Vector3(h.x, h.y, -h.z), Vector3(h.x, h.y, h.z), Vector3(-h.x, h.y, h.z)]
	var edges := PackedInt32Array([0, 1, 1, 2, 2, 3, 3, 0, 4, 5, 5, 6, 6, 7, 7, 4, 0, 4, 1, 5, 2, 6, 3, 7])
	var verts := PackedVector3Array()
	for e in edges:
		verts.append(corners[e])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


func _plane(parent: Node3D, size: Vector2, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mesh := PlaneMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


# ================================================================== widgets / style

func _make_fonts() -> void:
	var sans := SystemFont.new()
	sans.font_names = PackedStringArray(["Bahnschrift", "Eurostile", "Segoe UI", "Roboto", "DejaVu Sans"])
	sans.font_weight = 600
	_font_ui = FontVariation.new()
	_font_ui.base_font = sans
	_font_ui.spacing_glyph = 2
	var mono := SystemFont.new()
	mono.font_names = PackedStringArray(["Consolas", "Cascadia Mono", "Lucida Console", "DejaVu Sans Mono", "monospace"])
	_font_mono = FontVariation.new()
	_font_mono.base_font = mono
	_font_mono.spacing_glyph = 1


func _label(text: String, size: int, col: Color, mono: bool = true) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", _font_mono if mono else _font_ui)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _glass_sb(edge: Color, left: int = 3, bg: Color = GLASS) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = edge
	sb.border_width_left = left
	sb.border_width_top = 1
	sb.border_width_right = 1
	sb.border_width_bottom = 1
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	sb.corner_detail = 1
	return sb


func _rule() -> ColorRect:
	var r := ColorRect.new()
	r.custom_minimum_size = Vector2(0, 1)
	r.color = Color(CYAN, 0.25)
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


func _style_chip_button(b: Button, accent: Color) -> void:
	b.add_theme_stylebox_override("normal", _glass_sb(Color(accent, 0.5), 2))
	b.add_theme_stylebox_override("hover", _glass_sb(accent, 4))
	b.add_theme_stylebox_override("focus", _glass_sb(accent, 4))
	b.add_theme_stylebox_override("pressed", _glass_sb(accent, 4))
	b.add_theme_color_override("font_color", TEXT)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_focus_color", Color.WHITE)


func _chip(text: String, selected: bool, cb: Callable, accent: Color, size: int = 14, min_w: float = 0.0) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size = Vector2(min_w, 36)
	b.clip_text = true
	b.add_theme_font_override("font", _font_ui)
	b.add_theme_font_size_override("font_size", size)
	_style_chip_button(b, accent)
	var sb := b.get_theme_stylebox("normal") as StyleBoxFlat
	if selected:
		sb.bg_color = Color(accent, 0.22)
		sb.border_color = accent
		sb.border_width_left = 5
	b.add_theme_color_override("font_color", Color.WHITE if selected else DIM)
	b.pressed.connect(func() -> void:
		_sfx("radio_beep", -8.0, 1.1)
		cb.call())
	b.mouse_entered.connect(_play_static)
	return b


func _mini_button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size = Vector2(30, 26)
	b.add_theme_font_override("font", _font_mono)
	b.add_theme_font_size_override("font_size", 13)
	_style_chip_button(b, AMBER)
	b.add_theme_color_override("font_color", DIM)
	b.pressed.connect(func() -> void:
		_sfx("flashlight_click", -8.0, 1.0)
		cb.call())
	b.mouse_entered.connect(_play_static)
	return b


func _action_button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size = Vector2(0, 36)
	b.add_theme_font_override("font", _font_ui)
	b.add_theme_font_size_override("font_size", 13)
	_style_chip_button(b, AMBER)
	b.add_theme_color_override("font_color", TEXT)
	b.pressed.connect(func() -> void:
		_sfx("radio_beep", -8.0, 1.15)
		cb.call())
	b.mouse_entered.connect(_play_static)
	return b


func _style_scrollbar(sb: VScrollBar) -> void:
	sb.custom_minimum_size = Vector2(10, 0)
	var track := StyleBoxFlat.new()
	track.bg_color = Color(0.02, 0.03, 0.05, 0.9)
	track.border_color = Color(CYAN, 0.22)
	track.border_width_left = 1
	track.set_corner_radius_all(2)
	track.content_margin_left = 5
	track.content_margin_right = 5
	var thumb := StyleBoxFlat.new()
	thumb.bg_color = Color(AMBER, 0.45)
	thumb.set_corner_radius_all(2)
	var thumb_hot := StyleBoxFlat.new()
	thumb_hot.bg_color = AMBER
	thumb_hot.set_corner_radius_all(2)
	sb.add_theme_stylebox_override("scroll", track)
	sb.add_theme_stylebox_override("grabber", thumb)
	sb.add_theme_stylebox_override("grabber_highlight", thumb_hot)
	sb.add_theme_stylebox_override("grabber_pressed", thumb_hot)


func _weapon_name(id: String) -> String:
	if WeaponCatalog.WEAPONS.has(id):
		return String(WeaponCatalog.WEAPONS[id].get("name", id))
	return id.to_upper()


func _commas(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	while s.length() > 3:
		out = "," + s.right(3) + out
		s = s.left(s.length() - 3)
	return ("-" if n < 0 else "") + s + out


func _utc_offset() -> String:
	var bias := int(Time.get_time_zone_from_system().get("bias", 0))
	var sgn := "+" if bias >= 0 else "-"
	return "%s%02d" % [sgn, int(absi(bias) / 60.0)]


# ================================================================== real peer hooks
# Net / MultiplayerSpawner integration: call upsert_peer() when a peer joins
# (or its state changes) and remove_peer() when it leaves. Simulated operators
# only fill in while offline; real peers always take precedence.

func upsert_peer(peer_id: int, pname: String, opts: Dictionary = {}) -> void:
	for p in _players:
		if int(p["peer_id"]) == peer_id:
			p.merge(opts, true)
			p["name"] = pname
			var row: Button = _rows.get(peer_id)
			if row and is_instance_valid(row):
				row.call("setup", p, _font_ui, _font_mono)
			return
	var d := _make_sim(pname, peer_id)
	d.merge(opts, true)
	d["name"] = pname
	_players.append(d)
	_rebuild_roster()
	_push_feed("%s CONNECTED" % pname)


func remove_peer(peer_id: int) -> void:
	for i in range(_players.size() - 1, -1, -1):
		if int(_players[i]["peer_id"]) == peer_id:
			var gone: Dictionary = _players.pop_at(i)
			_rebuild_roster()
			_push_feed("%s DISCONNECTED" % String(gone["name"]))
			return


func _sync_real_peers() -> void:
	var me := _local_id()
	var real_ids := {}
	for pid in Net.players:
		real_ids[int(pid)] = true
	# Real peers take precedence: drop simulated operators that aren't connected.
	for i in range(_players.size() - 1, -1, -1):
		if not real_ids.has(int(_players[i]["peer_id"])):
			_players.pop_at(i)
	for pid in Net.players:
		var id := int(pid)
		var info: Dictionary = Net.players[pid]
		var found := false
		for p in _players:
			if int(p["peer_id"]) == id:
				p.merge(_real_state(id, info, me), true)
				p["name"] = String(info.get("name", "OPERATOR"))
				found = true
				break
		if not found:
			_players.append(_real_entry(id, info, me))
	_rebuild_roster()
	_recount_votes()
	_refresh_vote_ui()


func _real_state(id: int, info: Dictionary, me: int) -> Dictionary:
	var lvl := clampi(int(info.get("level", 1)), 1, 999)
	return {
		"team": int(info.get("team", 0)), "is_bot": false, "is_local": id == me,
		"level": lvl, "prestige": clampi(lvl / 15, 0, 4),
		"latency": Net.lobby_ping_of(id),
		"ready": Net.lobby_ready_of(id), "vote": Net.lobby_vote_of(id),
	}


func _real_entry(id: int, info: Dictionary, me: int) -> Dictionary:
	var d := {
		"peer_id": id, "name": String(info.get("name", "OPERATOR")), "clan": "",
		"muted": false, "talking": false, "talk_left": 0.0, "card_seed": id * 7 + 13,
	}
	d.merge(_real_state(id, info, me), true)
	return d


func _on_net_lobby_changed() -> void:
	if _online:
		_sync_real_peers()
		_sync_lobby_from_net()


func _on_net_lobby_state_changed() -> void:
	if _online:
		_sync_lobby_from_net()


# Adopt the host's lobby wholesale: playlist, phase, every vote and every ready
# flag. Runs on the host too, so both sides render from one source of truth.
func _sync_lobby_from_net() -> void:
	if not _online or _leaving:
		return
	_mirroring = true
	var me := _local_id()
	var was_ready := local_ready
	var was_vote := local_vote
	local_ready = Net.lobby_ready_of(me)
	local_vote = Net.lobby_vote_of(me)
	_announce_lobby_diff(me, was_ready, was_vote)

	var pl := Net.lobby_playlist
	if pl >= 0 and pl < PLAYLISTS.size():
		if state != State.LOBBY or selected_playlist != pl:
			selected_playlist = pl
			_all_ready_checked = false
			_set_state(State.LOBBY)
			_push_feed("PLAYLIST LOCKED // %s" % String(PLAYLISTS[pl]["name"]))
			_sfx("radio_beep", -6.0, 1.0)
		if int(Net.lobby_phase) != int(phase):
			_set_phase(Net.lobby_phase as Phase)
	elif state == State.LOBBY:
		_set_state(State.BROWSE)

	for p in _players:
		var id := int(p["peer_id"])
		p["ready"] = Net.lobby_ready_of(id)
		p["vote"] = Net.lobby_vote_of(id)
		var row: Button = _rows.get(id)
		if row and is_instance_valid(row):
			row.call("set_ready", bool(p["ready"]))
	_recount_votes()
	_refresh_vote_ui()
	_refresh_ready_btn()
	if state == State.LOBBY and (phase == Phase.SEARCHING or phase == Phase.BALANCING):
		_status_sub.text = _net_sub()
	_mirroring = false


# Call out what changed on the wire so remote votes and ready-ups are audible
# and readable, not just a number silently ticking up.
func _announce_lobby_diff(me: int, was_ready: bool, was_vote: int) -> void:
	if local_ready != was_ready:
		_push_feed("YOU ARE %s" % ("READY // STAND BY FOR DEPLOY" if local_ready else "NOT READY"))
	if local_vote != was_vote:
		if local_vote >= 0:
			_push_feed("YOU VOTED %s" % String(VOTE_MAPS[local_vote]["label"]))
		elif was_vote >= 0:
			_push_feed("VOTE WITHDRAWN")
	for pid in Net.players:
		var id := int(pid)
		if id == me:
			continue
		var nm := Net.player_name(id)
		var v := Net.lobby_vote_of(id)
		if int(_prev_votes.get(id, -1)) != v and v >= 0:
			_push_feed("%s VOTED %s" % [nm, String(VOTE_MAPS[v]["label"])])
		var r := Net.lobby_ready_of(id)
		if bool(_prev_ready.get(id, false)) != r:
			_push_feed("%s IS %s" % [nm, "READY" if r else "NOT READY"])
			_sfx("radio_beep", -16.0, 1.2 if r else 0.8)
	_prev_votes = Net.lobby_votes.duplicate()
	_prev_ready = Net.lobby_ready.duplicate()
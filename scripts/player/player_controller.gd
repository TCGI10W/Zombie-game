class_name PlayerController
extends CharacterBody3D

signal hp_changed(hp: float, max_hp: float, overshield: float)
signal ammo_changed(weapon_name: String, mag: int, reserve: int, is_reloading: bool, pap_active: bool)
signal hitmarker_triggered(is_headshot: bool, is_kill: bool, is_ability: bool)
signal shield_hitmarker_triggered()
signal status_banner_requested(text: String, color: Color)
signal interact_prompt_changed(prompt_text: String)
signal player_died()
signal damaged(from_pos: Vector3)
signal stats_changed()
signal kill_streak(count: int)
signal enemy_killed(z: ZombieEnemy, headshot: bool)
signal downed_changed(is_downed: bool)
signal tac_sprint_changed(active: bool)
signal footstep_triggered(intensity: float)
signal landed(impact_speed: float)

const FragGrenadeScript := preload("res://scripts/player/frag_grenade.gd")

const MOUSE_SENS := 0.0022
const GRAVITY := 17.8
const JUMP_VEL := 4.15
const STAND_HEAD := 1.65
const CROUCH_HEAD := 0.92
const CROUCH_SPRINT_HEAD := 1.04
const SLIDE_HEAD := 0.78
const PRONE_HEAD := 0.42
# Realistic human movement tuning (MW4 x BF6 x Bodycam convergence).
# Speeds remain multiples of walk speed (~4.20 m/s) so character, stat and
# weapon speed modifiers still apply: sprint ~6.38, tac ~7.81, crouch ~2.18,
# crouch-sprint ~4.12, prone ~1.18.
const SPRINT_MULT := 1.52
const TAC_MULT := 1.86
const CROUCH_MULT := 0.52
const CROUCH_SPRINT_MULT := 0.98
const PRONE_MULT := 0.28
const SLIDE_MIN_MULT := 1.26
const SPRINT_MAX_ANGLE_DEG := 45.0
# Ground accel / decel / directional gait live in bodycam_tuning.
const AIR_CONTROL_ACCEL := 2.6
const COYOTE_TIME := 0.12
const JUMP_BUFFER_TIME := 0.12
const TAC_DURATION := 2.4
const TAC_RECHARGE := 3.5
const SLIDE_BOOST := 0.45
const SLIDE_MAX_SPEED := 9.2
const SLIDE_DECAY_TIME := 0.72
const STAND_CAPSULE := 1.80
const CROUCH_CAPSULE := 1.00
const CROUCH_SPRINT_CAPSULE := 1.15
const SLIDE_CAPSULE := 0.90
const PRONE_CAPSULE := 0.80
const CROUCH_LERP_SPEED := 12.0
const PRONE_LERP_SPEED := 7.5
const CANCEL_RECOVER_SPEED := 14.5
const SPRINT_FOV_ADD := 3.5
const TAC_FOV_ADD := 6.5
const SLIDE_FOV_ADD := 4.5
const LAND_DIP_Y := 0.08
const LAND_PITCH_DEG := 2.2
const LAND_IMPACT_REF := 7.0
const HIP_POS := Vector3(0.155, -0.162, -0.335)
const RELOAD_FRAMING := Vector3(-0.045, 0.05, 0.0) # extra offset while the reload clip cants the gun
var base_fov: float = 94.0 # set from the FOV setting
const KNIFE_DAMAGE := 150.0
const MAX_GRENADES := 4
const VIEWMODEL_LAYER := 4 # render layer 3
const WORLD_NO_VM_MASK: int = 0xFFFFF & ~VIEWMODEL_LAYER

var char_id: String = "ravager"
var base_max_hp: float = 130.0
var max_hp: float = 130.0
var hp: float = 130.0
var overshield: float = 0.0
var base_move_speed: float = 4.2
var regen_delay_timer: float = 0.0
var is_dead: bool = false
var team_id: int = 0
var pvp_knife_only: bool = false
var last_fire_msec: int = 0


func head_y() -> float:
	if is_prone or is_diving or is_downed:
		return 0.48
	if is_crouching or is_sliding:
		return 1.26 if is_crouch_sprinting else 1.18
	return 1.62

# Last stand: with a Second Wind charge, lethal damage knocks you down instead
# of killing you, and you get back up a few seconds later.
const DOWNED_TIME := 5.5
const BLEEDOUT_TIME := 30.0 # co-op: time for a teammate to reach you
var self_reviving: bool = false # down with a Second Wind charge ticking
var bleedout_timer: float = 0.0
var _head_rest_y: float = 0.0
var _ng: Node = null
var revives: int = 0
var revives_bought: int = 0
var is_downed: bool = false
var downed_timer: float = 0.0
var revive_invuln: float = 0.0

# Extraction: hoisted into the helicopter and carried away
var extracted: bool = false
var _extract_node: Node3D

# Stats bought at the Augment Furnace: stat id -> points burned
var stat_burned: Dictionary = {}

# Movement state
var stamina: float = 1.0 # 0..1
var stamina_regen_delay: float = 0.0
var is_sprinting: bool = false
var winded: bool = false
var is_crouching: bool = false
var is_sliding: bool = false
var slide_timer: float = 0.0
var slide_dir: Vector3 = Vector3.ZERO
var slide_speed: float = 0.0
var slide_cd: float = 0.0
var sprint_out: float = 0.0
var sprint_t: float = 0.0
var was_on_floor: bool = true
var land_dip: float = 0.0
var head_height: float = STAND_HEAD
var _head_height_vel: float = 0.0
var step_dist: float = 0.0
var step_index: int = 0
var strafe_input: float = 0.0
var col_shape: CollisionShape3D
var capsule: CapsuleShape3D

# Loadout (up to 2 weapons)
var weapons_owned: Array[String] = ["pistol"]
var active_slot: int = 0
var mag_ammo: Dictionary = {}
var reserve_ammo: Dictionary = {}
var upgraded: Dictionary = {} # w_id -> true once forged
var weapon_mods: Dictionary = {} # w_id -> Array[String] from Mystery Crate rolls or Loadout
var weapon_camos: Dictionary = {} # w_id -> camo id from custom loadout

# Horror & weapon state
var sensor_flash: float = 0.0
var stress: float = 0.0
var _breath_cd: float = 0.0
var _stress_beat_cd: float = 0.0
var _flash_hit_flicker: float = 0.0
var flash_pivot: Node3D
var flashlight_spill: SpotLight3D
var flashlight_bounce: OmniLight3D
var _death_tween: Tween
var _oob_t: float = 0.0
var tac_laser_beam: MeshInstance3D
var tac_laser_dot: MeshInstance3D
var fire_cooldown: float = 0.0
var is_reloading: bool = false
var reload_timer: float = 0.0
var reload_total: float = 1.0
var is_ads: bool = false
var ads_t: float = 0.0
var bloom: float = 0.0
var swap_state: int = 0 # 0 idle, 1 lowering, 2 raising
var swap_timer: float = 0.0
var swap_dur: float = 0.2
var pending_slot: int = 0
var knife_timer: float = 0.0
var grenades: int = 2
var grenade_cd: float = 0.0
var tactical_count: int = 2
var tactical_cd: float = 0.0
var equipped_lethal: String = "frag"
var equipped_tactical: String = "flashbang"
var equipped_perk: String = "fast_hands"
var flashbang_t: float = 0.0
var concuss_t: float = 0.0
var _burst_left: int = 0
var _burst_gap: float = 0.0
var _burst_w_id: String = ""
var _scav_kills: int = 0
var _dry_fired: bool = false
var _hurt_sfx_cd: float = 0.0

# Ability States
# 1. Ravager (Monster Transformation + 2 Monster Skills)
var is_monster_form: bool = false
var monster_timer: float = 0.0
var monster_duration: float = 18.0
var monster_cd: float = 0.0
var monster_cd_max: float = 60.0
var monster_rend_cd: float = 0.0
var monster_slam_cd: float = 0.0
var monster_slam_cd_max: float = 8.0
var human_lunge_cd: float = 0.0

# 2. Alchemist (Pain Drug Producer for Round Bosses + Stim)
var pain_drug_charges: int = 2
var pain_drug_max: int = 3
var pain_drug_synth_progress: float = 0.0
var pain_drug_synth_time: float = 15.0
var stim_timer: float = 0.0
var stim_cd: float = 0.0
var stim_cd_max: float = 20.0

# 3. Warden (Tesla Charge + Arc Overcharge)
var tesla_cd: float = 0.0
var tesla_cd_max: float = 13.0
var pap_timer: float = 0.0
var pap_cd: float = 0.0
var pap_cd_max: float = 24.0

# Camera & Viewmodel Rig
var head_pivot: Node3D
var camera: Camera3D
var gun_rig: Node3D
var gun_model: Node3D
# WeaponHolder (WeaponAimController) under gun_rig: ADS alignment, camera recoil
# pattern, per-shot kick, mouse sway, breath and spread. gun_rig stays the pose layer.
var aim_ctrl: WeaponAimController
var _vm_model_root: Node3D
var _hip_fov_smooth: float = 75.0
var _cam_extra_applied: Vector2 = Vector2.ZERO
var grenade_rig: Node3D

# Viewmodel moving parts (from the gun GLB): name -> {node, pos, rot}
const VM_PARTS := ["SlidePivot", "BoltPivot", "PumpPivot", "MagPivot", "CylinderPivot", "CoverPivot", "HammerPivot", "TriggerPivot", "ArmL", "ArmR", "CoilPivot"]
# Arsenal GLBs name their moving parts after the part instead of a pivot.
const VM_PART_ALIASES := {
	"SlidePivot": ["SlidePivot", "Slide"],
	"BoltPivot": ["BoltPivot", "Bolt_Carrier"],
	"MagPivot": ["MagPivot", "Magazine"],
	"TriggerPivot": ["TriggerPivot", "Trigger"],
}
var vm_parts: Dictionary = {}
# Arsenal models are authored barrel-down and wrapped in a node rotated 180 deg
# about Y, so their local X / Z are mirrored: offsets are flipped per axis.
var _part_flip: Vector3 = Vector3.ONE
# Recoil spring that drives the slide / bolt carrier. x is rearward travel in
# metres, v rearward velocity in m/s; the spring pulls it back into battery.
var _rec_x: float = 0.0
var _rec_v: float = 0.0
var _rec_m: float = 0.6
var _rec_k: float = 4200.0
var _rec_c: float = 40.0
var _rec_j: float = 0.0
var _rec_travel: float = 0.0
var _rec_lock: bool = false
var _gun_action: String = "auto"
var _cyl_angle: float = 0.0
var _cyl_vel: float = 0.0
var _cyl_offset: float = 0.0
var _cyl_reload_turned: bool = false
var _hammer_t: float = 9.0
var _trigger_t: float = 9.0
var _eject_delay: float = -1.0
var _eject_shell: bool = false
var _eject_w_id: String = ""
# mass (kg), recoil spring rate (N/m), damping ratio and the drive factor that
# scales the gas impulse so the carrier just reaches its rearward stop.
const GUN_SPRING := {
	"pistol": {"travel": 0.032, "mass": 0.36, "k": 4000.0, "zeta": 0.30, "drive": 1.62},
	"smg": {"travel": 0.030, "mass": 0.46, "k": 3600.0, "zeta": 0.32, "drive": 1.62},
	"rifle": {"travel": 0.030, "mass": 0.64, "k": 4200.0, "zeta": 0.30, "drive": 1.62},
	"br": {"travel": 0.030, "mass": 0.70, "k": 4400.0, "zeta": 0.32, "drive": 1.62},
	"shotgun": {"travel": 0.030, "mass": 0.58, "k": 3300.0, "zeta": 0.34, "drive": 1.62},
	"lmg": {"travel": 0.030, "mass": 0.95, "k": 5200.0, "zeta": 0.32, "drive": 1.62},
	"sniper": {"travel": 0.030, "mass": 0.55, "k": 3600.0, "zeta": 0.36, "drive": 1.62},
}
# Weapons whose action is not a plain self-loading cycle.
const GUN_ACTION := {
	"shotgun": "pump", "spas12": "pump", "benelli_m4": "pump",
	"sniper": "bolt", "awm_magnum": "bolt", "kar98k_marksman": "bolt",
	"revolver": "revolver",
}
const PUMP_TIME := 0.34
const BOLT_TIME := 0.62
var _gun_anim: AnimationPlayer
var fire_anim_t: float = 9.0
var pump_t: float = 9.0
var pump_eject: bool = false
var bolt_t: float = 9.0
var shots_fired: int = 0
var reload_was_empty: bool = false
var _mag_out_played: bool = false
var _mag_in_played: bool = false
var _bolt_rel_played: bool = false
# Baked Blender clips (ViewmodelAnimLib): MagPivot-parent -> ArmL-parent space, gun body rest
var _mag_to_arm_parent: Transform3D = Transform3D.IDENTITY
var _gun_model_base_pos: Vector3 = Vector3.ZERO
var _vm_stock_len: float = 0.0 # how far the stock reaches behind the grip (m)
var grenade_anim_t: float = -1.0
var grenade_spawn_t: float = -1.0
var knife_rig: Node3D
var monster_claw_rig: Node3D
var claw_arm_l: Node3D
var claw_arm_r: Node3D
var muzzle_light: OmniLight3D
var muzzle_flash: MeshInstance3D
var muzzle_flash_timer: float = 0.0
var bob_phase: float = 0.0
var recoil_kick: Vector3 = Vector3.ZERO
var recoil_view: Vector2 = Vector2.ZERO
var recoil_view_vel: Vector2 = Vector2.ZERO
# Spring state for the weapon and camera (inertia, overshoot, impacts)
var vm_vel: Vector3 = Vector3.ZERO
var vm_rot_vel: Vector3 = Vector3.ZERO
var cam_spring: Vector3 = Vector3.ZERO
var cam_spring_vel: Vector3 = Vector3.ZERO
var _vm_time: float = 0.0
var camera_shake: float = 0.0
# 0..1, set by the horror director: shaky aim, trembling view, panic breathing
var fear: float = 0.0
var sway: Vector2 = Vector2.ZERO
var hurt_roll: float = 0.0
## Incoming-fire camera punch (pitch, yaw, roll radians) fed by CombatHUDFeedback's spring.
var hit_punch: Vector3 = Vector3.ZERO
var _hit_punch_roll_applied: float = 0.0
var nearby_station: Node = null
var _computed_ads_pos: Vector3 = Vector3(0.0, -0.075, -0.32)
var _computed_ads_valid: bool = false
var _player_hb: Dictionary = {}
var _hurtboxes: Array[Area3D] = []
var is_holding_breath: bool = false
var breath_stamina: float = 1.0
var _post_fire_settle: float = 0.0
var _coyote_t: float = 0.0
var _jump_buf_t: float = 0.0
var is_tac_sprinting: bool = false
var is_crouch_sprinting: bool = false
var is_prone: bool = false
var is_diving: bool = false
var tac_sprint_t: float = 0.0
var tac_stamina: float = 1.0
var _last_sprint_tap_s: float = -99.0
var _move_clock: float = 0.0 # game-time clock for double-tap detection
var _sprint_latched: bool = false
var _tac_left: float = 0.0
var _tac_recharge_t: float = 0.0
var _slide_on_flat: bool = false
var _slide_decay_rate: float = 0.0
var _crouch_block_release: bool = false
var _cancel_recover_t: float = 0.0
var _land_pitch: float = 0.0
var _ceiling_shape: CylinderShape3D
var _ads_latched: bool = false
var _mantle_active: bool = false
var _mantle_t: float = 0.0
var _mantle_dur: float = 0.30
var _mantle_start: Vector3 = Vector3.ZERO
var _mantle_apex: Vector3 = Vector3.ZERO
var _mantle_end: Vector3 = Vector3.ZERO
var _mantle_vault: bool = false # low obstacle: hop over; otherwise climb up
var _mantle_rise: float = 1.0
var _mantle_entry_speed: float = 0.0
var _dive_timer: float = 0.0
var _dive_dir: Vector3 = Vector3.ZERO
var _dive_speed: float = 0.0
var _crouch_hold_t: float = 0.0
var _crouch_hold_consumed: bool = false
var _crouch_was_crouching_on_press: bool = false
var _takeoff_h_speed: float = 0.0
var _jump_fatigue_t: float = 0.0
var _jump_chain: int = 0
var _land_slow_t: float = 0.0
var _land_slow_mult: float = 1.0
var _stance_trans_t: float = 0.0
var _exertion_breath_cd: float = 0.0
var _inspect_t: float = -1.0
var _inspect_click2: bool = false
var _wall_tuck_t: float = 0.0
# Bodycam layer (scripts/player/bodycam): pivots between head_pivot and camera,
# a feel pivot inside the weapon chain, shared movement tuning and a lens pass.
const BODYCAM_LENS_LAYER := -2 # under PostFX (-1), HorrorFX (0) and the HUD
var bodycam_tuning: BodycamMovementTuning = BodycamMovementTuning.new()
var bodycam_rig: BodycamCameraRig
var bodycam_feel: BodycamWeaponFeel
# Own body: the real skinned operator (legs + shadow) and the skinned FP arms.
var fp_body: FPBody
var fp_arms: FPArmsRig
var _body_land: float = 0.0
var _fp_stress_t: float = 0.0
var _bodycam_lens: CanvasLayer
var _bodycam_lens_mat: ShaderMaterial
var _prev_stance_id: int = 0
var _shot_side_sign: float = 1.0


func _ready() -> void:
	add_to_group("player")
	if not InputMap.has_action("borrowed_skill"):
		InputMap.add_action("borrowed_skill")
		var ev := InputEventKey.new()
		ev.physical_keycode = KEY_X
		InputMap.action_add_event("borrowed_skill", ev)
	for pair in [["throw_c4", KEY_T], ["place_mine", KEY_B]]:
		if not InputMap.has_action(pair[0]):
			InputMap.add_action(pair[0])
			var ek := InputEventKey.new()
			ek.physical_keycode = pair[1]
			InputMap.action_add_event(pair[0], ek)
	if not InputMap.has_action("borrowed_skill_2"):
		InputMap.add_action("borrowed_skill_2")
		var ev2 := InputEventKey.new()
		ev2.physical_keycode = KEY_Z
		InputMap.action_add_event("borrowed_skill_2", ev2)
	add_to_group("net_players")
	if GameState.is_pvp():
		add_to_group("pvp_combatants")
		team_id = Net.my_team if Net.is_online() else GameState.pvp_selected_team
	if GameState.has_unlock("grenade"):
		grenades += 1
	if GameState.has_unlock("second_wind"):
		revives += 1
	if GameState.has_unlock("start_smg") and not weapons_owned.has("smg"):
		weapons_owned.append("smg")
		mag_ammo["smg"] = GameState.WEAPONS["smg"]["mag_size"]
		reserve_ammo["smg"] = GameState.WEAPONS["smg"]["reserve_max"]
	collision_layer = 2
	collision_mask = 1 | 4 | 16 # World + Enemies + Window blockers

	col_shape = CollisionShape3D.new()
	capsule = CapsuleShape3D.new()
	capsule.radius = 0.40
	capsule.height = STAND_CAPSULE
	col_shape.shape = capsule
	col_shape.position = Vector3(0, STAND_CAPSULE * 0.5, 0)
	add_child(col_shape)

	base_fov = GameState.fov_setting
	char_id = GameState.selected_character
	var cdata: Dictionary = GameState.CHARACTERS.get(char_id, GameState.CHARACTERS["ravager"])
	base_max_hp = cdata["max_hp"]
	max_hp = base_max_hp
	hp = max_hp
	if GameState.is_pvp():
		base_max_hp = 100.0
		max_hp = 100.0
		hp = 100.0
	base_move_speed = float(cdata["move_speed"]) * 0.656 # ~4.20 m/s realistic combat walk pace

	for w_id in GameState.WEAPONS:
		mag_ammo[w_id] = 0
		reserve_ammo[w_id] = 0
	var p_cfg: Dictionary = GameState.WEAPONS["pistol"]
	mag_ammo["pistol"] = p_cfg["mag_size"]
	reserve_ammo["pistol"] = p_cfg["reserve_max"]

	_build_camera_and_viewmodels()
	_player_hb = HitboxRig.attach_local_player(self)
	_hurtboxes.assign(_player_hb.get("areas", []))
	var active_set := GameState.get_active_loadout()
	equipped_lethal = String(active_set.get("lethal", "frag"))
	equipped_tactical = String(active_set.get("tactical", "flashbang"))
	equipped_perk = String(active_set.get("perk", "fast_hands"))
	if GameState.pve_use_custom_loadout and not GameState.is_pvp():
		apply_custom_loadout()
	else:
		_equip_weapon_model(get_current_weapon_id())
		hp_changed.emit(hp, max_hp, overshield)
		_emit_ammo()
	if not GameState.appearance_changed.is_connected(_on_appearance_changed):
		GameState.appearance_changed.connect(_on_appearance_changed)


func _on_appearance_changed() -> void:
	if is_instance_valid(gun_model):
		TacticalSkin.apply_viewmodel_sleeves(gun_model, GameState.selected_camo)
	if is_instance_valid(fp_arms) and fp_arms.ready_to_draw:
		TacticalSkin.apply_viewmodel_sleeves(fp_arms, GameState.selected_camo)
	if is_instance_valid(fp_body) and fp_body.is_built():
		TacticalSkin.apply_viewmodel_sleeves(fp_body.model, GameState.selected_camo)
	if is_instance_valid(knife_rig):
		TacticalSkin.apply_viewmodel_sleeves(knife_rig, GameState.selected_camo)
	if is_instance_valid(grenade_rig):
		TacticalSkin.apply_viewmodel_sleeves(grenade_rig, GameState.selected_camo)


func _build_camera_and_viewmodels() -> void:
	head_pivot = Node3D.new()
	head_pivot.position = Vector3(0, STAND_HEAD, 0)
	add_child(head_pivot)

	camera = Camera3D.new()
	camera.fov = base_fov
	camera.near = 0.025
	camera.far = 180.0
	camera.current = true
	head_pivot.add_child(camera)
	# head_pivot is the collarbone pivot: LeanPivot -> AngularInertiaPivot ->
	# HandheldNoisePivot -> camera. The player keeps its own head height blend.
	bodycam_rig = BodycamCameraRig.new()
	bodycam_rig.name = "BodycamCameraRig"
	bodycam_rig.manage_height = false
	bodycam_rig.read_lean_input = false
	bodycam_rig.lean_collision_mask = 1
	add_child(bodycam_rig)
	bodycam_rig.setup(self, head_pivot, camera)
	_build_bodycam_lens()

	gun_rig = Node3D.new()
	gun_rig.position = HIP_POS
	camera.add_child(gun_rig)
	_build_weapon_aim()

	# Subtle fill light so the viewmodel reads dimly without glowing in pitch black
	var fill := OmniLight3D.new()
	fill.light_color = Color(0.72, 0.78, 0.90)
	fill.light_energy = 0.24
	fill.omni_range = 1.0
	fill.position = Vector3(0.1, 0.25, 0.1)
	fill.light_cull_mask = VIEWMODEL_LAYER # only lights the gun & hands, not zombies in your face
	camera.add_child(fill)

	flash_pivot = Node3D.new()
	flash_pivot.position = Vector3(0.15, -0.13, -0.08)
	camera.add_child(flash_pivot)

	flashlight = SpotLight3D.new()
	flashlight.light_color = Color(0.95, 0.97, 1.0)
	flashlight.light_energy = FLASH_ENERGY
	flashlight.spot_range = 42.0
	flashlight.spot_angle = 23.0
	flashlight.spot_angle_attenuation = 1.15
	flashlight.spot_attenuation = 0.85
	flashlight.shadow_enabled = true
	flashlight.shadow_bias = 0.035
	flashlight.shadow_blur = 1.4
	# The legs (BODY_LAYER) must be lit or they are pitch black in the dark, but
	# the shadows-only body (BODY_SHADOW_LAYER) must never cast into the beam.
	flashlight.light_cull_mask = WORLD_NO_VM_MASK
	flashlight.shadow_caster_mask = WORLD_NO_VM_MASK & ~FullBodyProceduralAnim.BODY_SHADOW_LAYER
	flashlight.light_volumetric_fog_energy = 0.45
	flashlight.visible = true
	flash_pivot.add_child(flashlight)

	flashlight_spill = SpotLight3D.new()
	flashlight_spill.light_color = Color(0.84, 0.90, 1.0)
	flashlight_spill.light_energy = 0.95
	flashlight_spill.spot_range = 14.0
	flashlight_spill.spot_angle = 58.0
	flashlight_spill.spot_angle_attenuation = 1.9
	flashlight_spill.spot_attenuation = 1.25
	flashlight_spill.shadow_enabled = false
	flashlight_spill.light_cull_mask = WORLD_NO_VM_MASK
	flashlight_spill.light_volumetric_fog_energy = 0.15
	flashlight_spill.visible = true
	flash_pivot.add_child(flashlight_spill)

	flashlight_bounce = OmniLight3D.new()
	flashlight_bounce.light_color = Color(0.94, 0.96, 1.0)
	flashlight_bounce.light_energy = 0.0
	flashlight_bounce.omni_range = 4.2
	flashlight_bounce.omni_attenuation = 1.35
	flashlight_bounce.shadow_enabled = false
	flashlight_bounce.light_cull_mask = WORLD_NO_VM_MASK
	flashlight_bounce.visible = false
	flash_pivot.add_child(flashlight_bounce)
	flashlight_on = not GameState.is_pvp() and not GameState.is_overdrive()

	# Own body: real skinned operator (visible legs + full shadow) and the
	# skinned first-person arms that replace the frozen viewmodel arm meshes.
	fp_body = FPBody.new()
	fp_body.name = "OwnBody"
	add_child(fp_body)
	fp_body.build(bodycam_rig)
	fp_arms = FPArmsRig.new()
	fp_arms.name = "FPArms"
	camera.add_child(fp_arms)
	if fp_body.is_built():
		TacticalSkin.apply_viewmodel_sleeves(fp_body.model, GameState.selected_camo)

	tac_laser_beam = MeshInstance3D.new()
	var lbm := CylinderMesh.new()
	lbm.top_radius = 0.0025
	lbm.bottom_radius = 0.0025
	lbm.height = 1.0
	tac_laser_beam.mesh = lbm
	tac_laser_beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var lmat := StandardMaterial3D.new()
	lmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	lmat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	lmat.albedo_color = Color(0.25, 1.0, 0.38, 0.35)
	tac_laser_beam.material_override = lmat
	tac_laser_beam.visible = false
	camera.add_child(tac_laser_beam)

	tac_laser_dot = MeshInstance3D.new()
	var ldm := SphereMesh.new()
	ldm.radius = 0.022
	ldm.height = 0.044
	tac_laser_dot.mesh = ldm
	tac_laser_dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	tac_laser_dot.material_override = MaterialLib.get_emissive(Color(0.3, 1.0, 0.45), 3.2, 0.95)
	tac_laser_dot.visible = false
	# deferred: the scene may still be adding its children (player built in its _ready)
	get_tree().current_scene.add_child.call_deferred(tac_laser_dot)

	muzzle_light = OmniLight3D.new()
	muzzle_light.light_color = Color(1.0, 0.72, 0.30)
	muzzle_light.light_energy = 5.2
	muzzle_light.omni_range = 11.5
	muzzle_light.visible = false
	_vm_model_root.add_child(muzzle_light)

	muzzle_flash = MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(0.22, 0.22)
	muzzle_flash.mesh = q
	var fm := StandardMaterial3D.new()
	fm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fm.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	fm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	fm.albedo_color = Color(1.0, 0.75, 0.35)
	if ResourceLoader.exists("res://assets/textures/fx_muzzle_flash.png"):
		fm.albedo_texture = load("res://assets/textures/fx_muzzle_flash.png")
	elif ResourceLoader.exists("res://assets/textures/soft_particle.png"):
		fm.albedo_texture = load("res://assets/textures/soft_particle.png")
	muzzle_flash.material_override = fm
	muzzle_flash.visible = false
	_vm_model_root.add_child(muzzle_flash)

	grenade_rig = Node3D.new()
	grenade_rig.visible = false
	camera.add_child(grenade_rig)
	if ResourceLoader.exists("res://assets/models/vm_grenade_hand.glb"):
		grenade_rig.add_child((load("res://assets/models/vm_grenade_hand.glb") as PackedScene).instantiate())
		TacticalSkin.apply_viewmodel_sleeves(grenade_rig, GameState.selected_camo)

	knife_rig = Node3D.new()
	knife_rig.visible = false
	camera.add_child(knife_rig)
	if ResourceLoader.exists("res://assets/models/vm_knife.glb"):
		knife_rig.add_child((load("res://assets/models/vm_knife.glb") as PackedScene).instantiate())
		TacticalSkin.apply_viewmodel_sleeves(knife_rig, GameState.selected_camo)

	monster_claw_rig = Node3D.new()
	monster_claw_rig.position = Vector3(0.0, -0.18, -0.36)
	monster_claw_rig.visible = false
	camera.add_child(monster_claw_rig)

	if ResourceLoader.exists("res://assets/models/vm_monster_claws.glb"):
		var packed: PackedScene = load("res://assets/models/vm_monster_claws.glb")
		var claws := packed.instantiate()
		monster_claw_rig.add_child(claws)
		_mark_viewmodel(claws)
		claw_arm_l = claws.find_child("ClawArmL", true, false)
		claw_arm_r = claws.find_child("ClawArmR", true, false)
	_mark_viewmodel(knife_rig)
	_mark_viewmodel(grenade_rig)


func _build_weapon_aim() -> void:
	aim_ctrl = WeaponAimController.new()
	aim_ctrl.name = "WeaponHolder"
	aim_ctrl.camera_path = NodePath("../..")
	aim_ctrl.read_input = false
	aim_ctrl.hip_fov = base_fov
	aim_ctrl.move_spread_scale = 0.6
	aim_ctrl.parent_rest_in_camera = Transform3D(Basis.IDENTITY, HIP_POS)
	aim_ctrl.strafe_roll_deg = 0.0 # strafe roll comes from the bodycam feel springs
	aim_ctrl.sway_rotation_per_dps = 0.0 # BodycamFeelPivot owns rotational free-aim so it isn't canceled out
	aim_ctrl.sway_position_per_dps = 0.000095
	aim_ctrl.sway_position_spring = Spring3D.new(78.0, 11.8)
	aim_ctrl.ads_sway_scale = 0.48
	aim_ctrl.kick_position_spring = Spring3D.new(260.0, 20.5)
	aim_ctrl.kick_rotation_spring = Spring3D.new(215.0, 18.0)
	aim_ctrl.breath_sway_amplitude_deg = Vector2(0.18, 0.13)
	aim_ctrl.breath_sway_frequency = 0.36
	var sway_pivot := Node3D.new()
	sway_pivot.name = "WeaponSwayPivot"
	aim_ctrl.add_child(sway_pivot)
	# aim_ctrl owns WeaponSwayPivot's transform, so the bodycam feel gets its
	# own identity-rest pivot under it (ADS alignment stays exact).
	bodycam_feel = BodycamWeaponFeel.new()
	bodycam_feel.name = "BodycamFeelPivot"
	bodycam_feel.read_stance_input = false
	bodycam_feel.draw_laser = false # the canted stance reuses the tac laser
	sway_pivot.add_child(bodycam_feel)
	bodycam_feel.setup(self, head_pivot, camera)
	aim_ctrl.recoil_pivot_path = ^"WeaponSwayPivot/BodycamFeelPivot/WeaponRecoilPivot"
	aim_ctrl.model_path = ^"WeaponSwayPivot/BodycamFeelPivot/WeaponRecoilPivot/WeaponModel"
	var recoil_pivot := Node3D.new()
	recoil_pivot.name = "WeaponRecoilPivot"
	bodycam_feel.add_child(recoil_pivot)
	_vm_model_root = Node3D.new()
	_vm_model_root.name = "WeaponModel"
	recoil_pivot.add_child(_vm_model_root)
	gun_rig.add_child(aim_ctrl)
	_hip_fov_smooth = base_fov
	bodycam_rig.aim_controller = aim_ctrl
	bodycam_feel.muzzle_provider = aim_ctrl.get_muzzle_transform


## Gentle bodycam lens (barrel, edge CA, corner vignette). Horror mode already
## has its own bodycam look, so the pass stays off there.
func _build_bodycam_lens() -> void:
	if GameState.is_horror_mode():
		return
	_bodycam_lens = CanvasLayer.new()
	_bodycam_lens.name = "BodycamLens"
	_bodycam_lens.layer = BODYCAM_LENS_LAYER
	add_child(_bodycam_lens)
	var rect := ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = load("res://assets/shaders/bodycam_lens.gdshader")
	rect.material = mat
	_bodycam_lens_mat = mat
	_bodycam_lens.add_child(rect)


## Per-frame inputs for the bodycam rig + weapon feel (after movement/aim).
func _update_bodycam(_delta: float) -> void:
	if bodycam_rig == null or bodycam_feel == null:
		return
	var can_lean: bool = not (is_dead or is_downed or is_monster_form or is_sliding or is_diving or is_prone or is_crouch_sprinting or is_sprinting or is_tac_sprinting or _input_blocked())
	var lean_in: float = 0.0
	if can_lean and InputMap.has_action("lean_left") and InputMap.has_action("lean_right"):
		lean_in = Input.get_action_strength("lean_right") - Input.get_action_strength("lean_left")
	bodycam_rig.lean_input = lean_in
	bodycam_rig.enabled = not is_dead
	bodycam_rig.ads_weight = aim_ctrl.ads_weight
	bodycam_rig.hold_breath = aim_ctrl.hold_breath_weight
	bodycam_rig.bob_scale = GameState.viewmodel_bob
	bodycam_rig.is_crouching = is_crouching
	bodycam_rig.is_sliding = is_sliding
	bodycam_rig.is_diving = is_diving
	bodycam_rig.is_prone = is_prone
	bodycam_rig.sprint_fatigue = clampf(maxf(maxf(1.0 - stamina, tac_sprint_t * 0.55), fear * 0.6), 0.0, 1.0)
	var h_speed: float = Vector2(velocity.x, velocity.z).length()
	var gait_w: float = 0.0
	if is_on_floor() and not is_sliding and not is_diving and not is_dead and h_speed > 0.12:
		var stance_mult: float = 0.42 if is_prone else (0.58 if is_crouching else (0.88 if is_crouch_sprinting else (1.82 if is_tac_sprinting else (1.42 if is_sprinting else 1.0))))
		gait_w = clampf(h_speed / maxf(base_move_speed, 0.1), 0.0, 1.0) * stance_mult
	bodycam_rig.gait_auto = false
	bodycam_rig.gait_phase = bob_phase
	bodycam_rig.gait_target_weight = gait_w
	if InputMap.has_action("weapon_stance") and Input.is_action_just_pressed("weapon_stance") and not _input_blocked() and not is_monster_form:
		bodycam_feel.toggle_stance()
	var w_cfg := get_weapon_cfg(get_current_weapon_id())
	var w_mult: float = 1.0 if is_monster_form else float(w_cfg.get("move_mult", 1.0))
	bodycam_feel.weapon_mass = 1.0 / clampf(w_mult, 0.82, 1.08)
	bodycam_feel.enabled = not is_monster_form and not is_dead
	bodycam_feel.ads_alpha = aim_ctrl.ads_weight
	bodycam_feel.hold_breath = aim_ctrl.hold_breath_weight
	bodycam_feel.gait_phase = bob_phase
	bodycam_feel.gait_target_weight = gait_w
	bodycam_feel.bob_scale = GameState.viewmodel_bob
	var fat: float = bodycam_rig.sprint_fatigue
	aim_ctrl.breath_sway_amplitude_deg = Vector2(0.16, 0.12) * lerpf(1.0, 2.35, fat)
	aim_ctrl.breath_sway_frequency = lerpf(0.35, 0.62, fat)
	var stance_id: int = 3 if (is_prone or is_diving) else (2 if is_sliding else (1 if (is_crouching or is_crouch_sprinting) else 0))
	if stance_id != _prev_stance_id:
		var down: float = 1.0 if stance_id > _prev_stance_id else -1.0
		_prev_stance_id = stance_id
		var m_s: float = lerpf(1.0, 0.52, aim_ctrl.ads_weight) * clampf(bodycam_feel.weapon_mass, 0.75, 1.35)
		bodycam_feel.move_pos_spring.kick(Vector3(0.004 * down, -0.014 * down, 0.004) * m_s)
		bodycam_feel.move_rot_spring.kick(Vector3(-1.8 * down, 0.8 * down, -2.2 * down) * m_s)
		bodycam_rig.add_landing(0.10)
	if is_instance_valid(_bodycam_lens_mat):
		_bodycam_lens_mat.set_shader_parameter("strength", lerpf(1.0, 0.42, aim_ctrl.ads_weight))
	_update_own_body(_delta)
	_update_fp_hands(_delta)


## Feeds the procedural body animator from the real movement state.
func _update_own_body(delta: float) -> void:
	if not is_instance_valid(fp_body) or not fp_body.is_built():
		return
	var a: FullBodyProceduralAnim = fp_body.anim
	if a == null:
		return
	var show: bool = not is_dead and not extracted and not is_monster_form
	fp_body.visible = show
	if not show:
		return
	a.velocity = velocity
	a.facing_yaw = global_rotation.y
	a.aim_pitch = head_pivot.rotation.x
	a.aim_yaw_offset = 0.0
	a.grounded = is_on_floor()
	a.gait_phase = bob_phase
	a.stride = 1.56 if is_tac_sprinting else (1.44 if is_sprinting else (1.16 if is_crouch_sprinting else (0.94 if is_crouching else (0.72 if is_prone else 1.24))))
	a.lean = bodycam_rig.lean_amount if bodycam_rig != null else 0.0
	a.landing = _body_land
	a.mantle_t = clampf(_mantle_t / maxf(_mantle_dur, 0.01), 0.0, 1.0) if _mantle_active else -1.0
	a.hold_weapon = not (knife_timer > 0.0 or grenade_anim_t >= 0.0)
	if is_downed:
		a.stance = FullBodyProceduralAnim.Stance.DOWNED
	elif is_prone:
		a.stance = FullBodyProceduralAnim.Stance.PRONE
	elif is_diving:
		a.stance = FullBodyProceduralAnim.Stance.DIVE
	elif is_sliding:
		a.stance = FullBodyProceduralAnim.Stance.SLIDE
	elif not is_on_floor():
		a.stance = FullBodyProceduralAnim.Stance.AIR
	elif is_tac_sprinting:
		a.stance = FullBodyProceduralAnim.Stance.TAC_SPRINT
	elif is_crouch_sprinting:
		a.stance = FullBodyProceduralAnim.Stance.CROUCH_SPRINT
	elif is_sprinting:
		a.stance = FullBodyProceduralAnim.Stance.SPRINT
	elif is_crouching:
		a.stance = FullBodyProceduralAnim.Stance.CROUCH
	else:
		a.stance = FullBodyProceduralAnim.Stance.STAND
	a.update_body(delta)


## Drives the skinned first-person hands: trigger finger, and the support hand
## actually carrying the magazine through a reload.
func _update_fp_hands(delta: float) -> void:
	if not is_instance_valid(fp_arms) or not fp_arms.is_attached():
		return
	fp_arms.visible = gun_rig != null and gun_rig.visible and not is_dead and not is_monster_form
	fp_arms.set_trigger(clampf(1.0 - fire_anim_t / 0.09, 0.0, 1.0))
	# Right hand stays wrapped on the grip; the index only moves with the trigger.
	fp_arms.set_curl("R", -1, FPArmsRig.REST_CURL)
	fp_arms.set_curl("R", 0, FPArmsRig.REST_TRIGGER_CURL)
	var left_curl: float = FPArmsRig.REST_CURL
	var carry := Vector3.ZERO
	var carry_rot := Vector3.ZERO
	if is_reloading:
		var pr: float = 1.0 - clampf(reload_timer / maxf(0.01, reload_total), 0.0, 1.0)
		# Reach for the magazine, squeeze it, pull it out and away, come back.
		var grab: float = smoothstep(0.08, 0.20, pr) * (1.0 - smoothstep(0.80, 0.94, pr))
		left_curl = lerpf(FPArmsRig.REST_CURL, 0.96, grab)
		var out: float = smoothstep(0.16, 0.30, pr) * (1.0 - smoothstep(0.60, 0.74, pr))
		carry = Vector3(-0.012, -0.085, 0.045) * out
		carry_rot = Vector3(-0.30, 0.0, 0.35) * out
	elif _inspect_t >= 0.0:
		var iw: float = sin(clampf(_inspect_t / 2.65, 0.0, 1.0) * PI)
		left_curl = lerpf(FPArmsRig.REST_CURL, 0.55, iw)
	elif swap_state != 0:
		left_curl = FPArmsRig.REST_CURL * 0.8
	fp_arms.set_curl("L", -1, left_curl)
	fp_arms.set_hand_offset("L", Transform3D(Basis.from_euler(carry_rot, EULER_ORDER_XYZ), carry))
	var _unused: float = delta


## Per-weapon recoil pattern (deterministic per weapon id) and kick weight.
func _configure_aim_for_weapon(w_id: String, cfg: Dictionary) -> void:
	var rp: float = float(cfg["recoil_pitch"])
	var ry: float = float(cfg["recoil_yaw"])
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(w_id)
	var pattern: Array[Vector2] = []
	var drift: float = 0.0
	for i in 24:
		var ramp: float = lerpf(0.8, 1.15, minf(float(i) / 6.0, 1.0))
		drift = clampf(drift + rng.randf_range(-0.6, 0.6), -1.0, 1.0)
		pattern.append(Vector2(rp * ramp, ry * drift))
	aim_ctrl.recoil_pattern = pattern
	aim_ctrl.recoil_variance = Vector2(rp * 0.12, ry * 0.3)
	var heavy: float = clampf(rp / 2.0, 0.6, 2.2)
	aim_ctrl.kick_position = Vector3(0.0, 0.006, 0.025) * heavy
	aim_ctrl.kick_pitch_deg = 3.2 * heavy
	aim_ctrl.kick_roll_deg = 1.4 * heavy
	aim_ctrl.camera_breath_scale = 0.5 if bool(cfg.get("scoped", false)) else 0.0


func _unhandled_input(event: InputEvent) -> void:
	if is_dead:
		return

	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var zoom_scale := 1.0
		if is_ads and not is_monster_form and is_scoped():
			zoom_scale = lerpf(1.0, camera.fov / base_fov, 0.85)
		# x0.55 in ADS from the aim controller; the ADS sensitivity setting (default 0.85) scales around it
		var ads_scale: float = lerpf(1.0, GameState.ads_sens_mult / 0.85, ads_t) * aim_ctrl.get_look_sensitivity_multiplier()
		var sens := MOUSE_SENS * GameState.mouse_sens_mult * zoom_scale * ads_scale
		rotate_y(-event.relative.x * sens * bodycam_tuning.yaw_multiplier_for(is_tac_sprinting, is_sliding, is_prone, is_diving))
		var dy: float = -event.relative.y if GameState.invert_y else event.relative.y
		head_pivot.rotation.x = clampf(head_pivot.rotation.x - dy * sens, deg_to_rad(-86.0), deg_to_rad(86.0))

	elif event is InputEventMouseButton and event.pressed:
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		if not is_monster_form and weapons_owned.size() > 1:
			if event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				_begin_swap((active_slot + 1) % weapons_owned.size())


func _physics_process(delta: float) -> void:
	if is_dead:
		return
	if extracted:
		if is_instance_valid(_extract_node) and _extract_node.get_meta("riding", false):
			global_position = _extract_node.global_position + Vector3(0, 0.6, 0)
		return
	_update_timers(delta)
	_update_stress(delta)
	_handle_movement(delta)
	_check_out_of_bounds(delta)
	_handle_combat_inputs(delta)
	_animate_viewmodels(delta)
	_update_tac_laser()
	var ct := 1.85 if (is_prone or is_diving or is_downed) else (0.90 if is_sliding else (0.58 if is_crouch_sprinting else (0.78 if is_crouching else 0.0)))
	HitboxRig.update_local_player(_player_hb, ct, not is_dead)
	# Hold breath: Shift while aiming (sprint is blocked in ADS)
	aim_ctrl.set_aiming(is_ads and not is_monster_form)
	aim_ctrl.set_hold_breath(Input.is_action_pressed("sprint"))
	is_holding_breath = aim_ctrl.hold_breath_weight > 0.5
	breath_stamina = aim_ctrl.breath_remaining / maxf(aim_ctrl.hold_breath_max_time, 0.01)
	_update_bodycam(delta)


# ---------------------------------------------------------------------------
# STATS (Augment Furnace)
# ---------------------------------------------------------------------------
func stat_level(id: String) -> int:
	return GameState.stat_progress(int(stat_burned.get(id, 0)))["level"]


func stat_eff(id: String) -> float:
	return GameState.stat_eff(id, stat_level(id))


func stat_room(id: String) -> int:
	return maxi(0, GameState.stat_total_cost() - int(stat_burned.get(id, 0)))


# Burns points into a stat. Returns how many levels were gained.
func burn_into_stat(id: String, amount: int) -> int:
	var before := stat_level(id)
	stat_burned[id] = int(stat_burned.get(id, 0)) + amount
	var after := stat_level(id)
	_apply_stats()
	stats_changed.emit()
	return after - before


func _apply_stats() -> void:
	if GameState.is_pvp():
		base_max_hp = 100.0
		max_hp = 100.0
		hp = clampf(hp, 0.0, max_hp)
		hp_changed.emit(hp, max_hp, overshield)
		return
	var new_max := base_max_hp + 15.0 * stat_eff("endurance") + (60.0 if has_perk("titan") else 0.0)
	if GameState.is_overdrive():
		new_max += 35.0 * float(od_mut_stacks("titan_plated")) + 50.0 * float(od_mut_stacks("phoenix_core"))
	if new_max > max_hp:
		hp += new_max - max_hp
	max_hp = new_max
	hp = minf(hp, max_hp)
	GameState.points_mult = (1.0 + 0.06 * stat_eff("fortune")) * (1.2 if has_perk("banker") else 1.0)
	hp_changed.emit(hp, max_hp, overshield)


func dmg_mult() -> float:
	var m := (1.0 + 0.08 * stat_eff("strength")) * (1.06 if GameState.has_unlock("damage") else 1.0)
	if has_perk("hollow"):
		m *= 1.15
	if has_perk("mastery"):
		m *= 1.35
	if GameState.is_overdrive():
		m *= 1.0 + 0.06 * float(od_rank_index())
		if _od_has_mutator("glass_cannon"):
			m *= 1.45
		m *= 1.0 + 0.15 * float(od_mut_stacks("crit_surge"))
	return m


func speed_mult() -> float:
	var m := (1.0 + 0.04 * stat_eff("speed")) * (1.3 if adrenaline_timer > 0.0 else 1.0) * (0.5 if trap_slow_t > 0.0 else 1.0)
	if concuss_t > 0.0:
		m *= 0.62
	if GameState.is_overdrive():
		m *= 1.0 + 0.045 * float(od_rank_index())
		if _od_has_mutator("low_grav"):
			m *= 1.12
	return m


func dex_mult() -> float:
	var m := (1.0 + 0.07 * stat_eff("dexterity")) * (1.25 if has_perk("hands") else 1.0) * (1.2 if adrenaline_timer > 0.0 else 1.0) * (1.1 if GameState.has_unlock("reload") else 1.0)
	if equipped_perk == "fast_hands":
		m *= 1.25
	if GameState.is_overdrive():
		m *= 1.0 + 0.08 * float(od_rank_index())
		if _od_has_mutator("hyper_mag"):
			m *= 1.40
		m *= 1.0 + 0.25 * float(od_mut_stacks("quick_hands"))
	return m


func stamina_duration() -> float:
	return 3.4 * (1.0 + 0.2 * stat_eff("stamina"))


func stamina_recover_time() -> float:
	return 2.6 / (1.0 + 0.12 * stat_eff("stamina"))


# ---------------------------------------------------------------------------
# TIMERS
# ---------------------------------------------------------------------------
func _update_timers(delta: float) -> void:
	_update_flashlight(delta)
	sensor_flash = move_toward(sensor_flash, 0.0, delta * 2.6)
	fire_cooldown = maxf(0.0, fire_cooldown - delta)
	monster_rend_cd = maxf(0.0, monster_rend_cd - delta)
	monster_slam_cd = maxf(0.0, monster_slam_cd - delta)
	human_lunge_cd = maxf(0.0, human_lunge_cd - delta)
	monster_cd = maxf(0.0, monster_cd - delta)
	stim_cd = maxf(0.0, stim_cd - delta)
	tesla_cd = maxf(0.0, tesla_cd - delta)
	pap_cd = maxf(0.0, pap_cd - delta)
	slide_cd = maxf(0.0, slide_cd - delta)
	sprint_out = maxf(0.0, sprint_out - delta)
	grenade_cd = maxf(0.0, grenade_cd - delta)
	tactical_cd = maxf(0.0, tactical_cd - delta)
	flashbang_t = maxf(0.0, flashbang_t - delta)
	concuss_t = maxf(0.0, concuss_t - delta)
	if _burst_left > 0:
		_burst_gap -= delta
		if _burst_gap <= 0.0:
			var bw := get_current_weapon_id()
			if bw == _burst_w_id and not is_dead and not is_downed and int(mag_ammo.get(bw, 0)) > 0:
				_burst_left -= 1
				var b_cfg := get_weapon_cfg(bw)
				_burst_gap = float(b_cfg.get("burst_interval", 0.055))
				mag_ammo[bw] = maxi(0, int(mag_ammo[bw]) - 1)
				_emit_ammo()
				_fire_single_shot(bw, b_cfg)
			else:
				_burst_left = 0
	_hurt_sfx_cd = maxf(0.0, _hurt_sfx_cd - delta)
	revive_invuln = maxf(0.0, revive_invuln - delta)
	borrowed_cd = maxf(0.0, borrowed_cd - delta)
	borrowed_cd2 = maxf(0.0, borrowed_cd2 - delta)
	_phoenix_cd = maxf(0.0, _phoenix_cd - delta)
	if GameState.is_overdrive():
		var wm := get_parent().get_node_or_null("WaveManager") if get_parent() else null
		var paused_combo := wm != null and bool(wm.get("in_intermission"))
		if not paused_combo:
			if od_overdrive_t > 0.0:
				od_overdrive_t = maxf(0.0, od_overdrive_t - delta)
			elif od_combo > 0:
				od_combo_t = maxf(0.0, od_combo_t - delta)
				if od_combo_t <= 0.0:
					od_combo = 0
		var extra_cd := delta * ((1.2 if _od_has_mutator("turbo_cd") else 0.0) + (0.5 if od_rank_index() >= 5 else 0.0))
		if extra_cd > 0.0:
			monster_rend_cd = maxf(0.0, monster_rend_cd - extra_cd)
			monster_slam_cd = maxf(0.0, monster_slam_cd - extra_cd)
			human_lunge_cd = maxf(0.0, human_lunge_cd - extra_cd)
			monster_cd = maxf(0.0, monster_cd - extra_cd)
			stim_cd = maxf(0.0, stim_cd - extra_cd)
			tesla_cd = maxf(0.0, tesla_cd - extra_cd)
			pap_cd = maxf(0.0, pap_cd - extra_cd)
			grenade_cd = maxf(0.0, grenade_cd - extra_cd)
			borrowed_cd = maxf(0.0, borrowed_cd - extra_cd)
			borrowed_cd2 = maxf(0.0, borrowed_cd2 - extra_cd)
	if pending_skill_t > 0.0:
		pending_skill_t -= delta
		if pending_skill_t <= 0.0:
			status_banner_requested.emit("KEPT YOUR SKILLS", Color(0.7, 0.7, 0.75))
	if is_downed:
		if self_reviving:
			downed_timer -= delta
			if downed_timer <= 0.0:
				_second_wind_revive()
		else:
			bleedout_timer -= delta
			if bleedout_timer <= 0.0:
				die()
	bloom = maxf(0.0, bloom - delta * 7.0)

	if knife_timer > 0.0:
		knife_timer -= delta
		if knife_timer <= 0.0:
			knife_rig.visible = pvp_knife_only and not is_dead

	if grenade_spawn_t > 0.0:
		grenade_spawn_t -= delta
		if grenade_spawn_t <= 0.0:
			_release_grenade()

	if muzzle_flash_timer > 0.0:
		muzzle_flash_timer -= delta
		if muzzle_flash_timer <= 0.0:
			muzzle_light.visible = false
			muzzle_flash.visible = false

	if is_monster_form:
		monster_timer -= delta
		if monster_timer <= 0.0:
			_exit_monster_form()

	if char_id == "alchemist" and pain_drug_charges < pain_drug_max:
		pain_drug_synth_progress += delta
		if pain_drug_synth_progress >= pain_drug_synth_time:
			pain_drug_synth_progress = 0.0
			pain_drug_charges += 1
			status_banner_requested.emit("NOCICEPT-X PAIN DRUG SYNTHESIZED (%d/%d)" % [pain_drug_charges, pain_drug_max], Color(0.16, 0.95, 0.82))

	if stim_timer > 0.0:
		stim_timer = maxf(0.0, stim_timer - delta)
	if adrenaline_timer > 0.0:
		adrenaline_timer = maxf(0.0, adrenaline_timer - delta)
	if trap_slow_t > 0.0:
		trap_slow_t = maxf(0.0, trap_slow_t - delta)
	if last_stand_cd > 0.0:
		last_stand_cd = maxf(0.0, last_stand_cd - delta)
	if pap_timer > 0.0:
		pap_timer = maxf(0.0, pap_timer - delta)
		if pap_timer <= 0.0:
			_emit_ammo()

	# Weapon swap: lower the old gun, then raise the new one
	if swap_state == 1:
		swap_timer -= delta
		if swap_timer <= 0.0:
			active_slot = pending_slot
			_equip_weapon_model(get_current_weapon_id())
			_emit_ammo()
			swap_state = 2
			swap_dur = 0.26 / dex_mult()
			swap_timer = swap_dur
	elif swap_state == 2:
		swap_timer -= delta
		if swap_timer <= 0.0:
			swap_state = 0

	if is_reloading:
		reload_timer -= delta
		if reload_timer <= 0.0:
			_reload_step()

	# Health regen (PvP regen is driven authoritatively by Host PvpDirector)
	if not GameState.is_pvp():
		var vit := stat_eff("vitality")
		if regen_delay_timer > 0.0:
			regen_delay_timer -= delta
		elif hp < max_hp and not is_downed:
			hp = minf(max_hp, hp + 26.0 * (1.0 + 0.15 * vit) * GameState.diff("regen") * delta)
			hp_changed.emit(hp, max_hp, overshield)

	if overshield > 0.0 and stim_timer <= 0.0:
		overshield = maxf(0.0, overshield - 6.0 * delta)
		hp_changed.emit(hp, max_hp, overshield)


# ---------------------------------------------------------------------------
# MOVEMENT: walk, stamina sprint, crouch, slide, jump, landing
# ---------------------------------------------------------------------------
func _handle_movement(delta: float) -> void:
	if _mantle_active:
		_mantle_t = minf(1.0, _mantle_t + delta / maxf(0.12, _mantle_dur))
		var s: float = smoothstep(0.0, 1.0, _mantle_t)
		var u: float = clampf(s + 0.08 * sin(s * TAU), 0.0, 1.0) if not _mantle_vault else 1.0 - pow(1.0 - _mantle_t, 2.0)
		var omt: float = 1.0 - u
		global_position = _mantle_start * (omt * omt) + _mantle_apex * (2.0 * omt * u) + _mantle_end * (u * u)
		velocity = Vector3.ZERO
		is_sprinting = false
		is_crouch_sprinting = false
		_set_tac(false)
		is_crouching = false
		is_sliding = false
		is_prone = false
		is_diving = false
		sprint_t = move_toward(sprint_t, 0.0, delta * 10.0)
		tac_sprint_t = move_toward(tac_sprint_t, 0.0, delta * 10.0)
		head_height = lerpf(head_height, STAND_HEAD, clampf(12.0 * delta, 0.0, 1.0))
		land_dip = sin(_mantle_t * PI) * (0.08 if _mantle_vault else 0.16)
		head_pivot.position.y = head_height - land_dip
		capsule.height = STAND_CAPSULE
		col_shape.position.y = capsule.height * 0.5
		if _mantle_t >= 1.0:
			_mantle_active = false
			var m_fwd: Vector3 = Vector3(_mantle_end.x - _mantle_start.x, 0.0, _mantle_end.z - _mantle_start.z)
			if m_fwd.length_squared() > 0.001:
				m_fwd = m_fwd.normalized()
			var exit_spd: float = clampf(_mantle_entry_speed * 0.72, 3.0, 5.2) if _mantle_vault else 2.2
			velocity = m_fwd * exit_spd
			# Feet hit the top: landing settle on bodycam rig and head spring
			cam_spring_vel.y -= 0.6 if _mantle_vault else 0.35
			if bodycam_rig != null:
				bodycam_rig.add_landing(0.28 if _mantle_vault else 0.18)
			if bodycam_feel != null:
				bodycam_feel.on_landed(2.8 if _mantle_vault else 1.8)
			GameState.play_sfx("player_step_1", -5.0, 0.75)
		was_on_floor = true
		return

	_move_clock += delta
	_jump_fatigue_t = maxf(0.0, _jump_fatigue_t - delta)
	if _jump_fatigue_t <= 0.0:
		_jump_chain = 0
	_land_slow_t = maxf(0.0, _land_slow_t - delta)
	if _land_slow_t <= 0.0:
		_land_slow_mult = 1.0
	_stance_trans_t = maxf(0.0, _stance_trans_t - delta)
	_exertion_breath_cd = maxf(0.0, _exertion_breath_cd - delta)

	var on_floor := is_on_floor()
	var blocked := _input_blocked()
	var inp := Vector2.ZERO if blocked else Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	strafe_input = inp.x
	var wish := transform.basis * Vector3(inp.x, 0, inp.y)
	wish.y = 0.0
	wish = wish.normalized() if wish.length_squared() > 0.001 else Vector3.ZERO

	var cfg := get_weapon_cfg(get_current_weapon_id())
	var weapon_mult: float = 1.0 if is_monster_form else float(cfg.get("move_mult", 1.0))
	var walk_speed := base_move_speed * speed_mult() * weapon_mult
	if stim_timer > 0.0:
		walk_speed *= 1.15
	var sprint_speed := walk_speed * SPRINT_MULT
	var crouch_speed := walk_speed * CROUCH_MULT
	var crouch_sprint_speed := walk_speed * CROUCH_SPRINT_MULT
	var prone_speed := walk_speed * PRONE_MULT

	# --- Coyote time & jump input buffer ---
	_coyote_t = COYOTE_TIME if on_floor else maxf(0.0, _coyote_t - delta)
	if not blocked and Input.is_action_just_pressed("jump"):
		_jump_buf_t = JUMP_BUFFER_TIME
	else:
		_jump_buf_t = maxf(0.0, _jump_buf_t - delta)
	_cancel_recover_t = maxf(0.0, _cancel_recover_t - delta)
	if not Input.is_action_pressed("crouch"):
		_crouch_block_release = false

	# --- Sprint, Tactical Sprint & BF6 Crouch-Sprint ---
	var was_sprinting := is_sprinting
	var was_crouch_sprinting := is_crouch_sprinting
	var was_tac := is_tac_sprinting
	var fwd_ok := _sprint_dir_ok(inp)
	if is_tac_sprinting:
		_tac_left -= delta
		if _tac_left <= 0.0:
			_set_tac(false)
	else:
		_tac_recharge_t = maxf(0.0, _tac_recharge_t - delta)
	tac_stamina = (_tac_left / TAC_DURATION) if is_tac_sprinting else (1.0 - _tac_recharge_t / TAC_RECHARGE)
	var tac_ready := not is_tac_sprinting and _tac_recharge_t <= 0.0
	var tac_request := false
	if blocked:
		_sprint_latched = false
		_set_tac(false)
	else:
		if Input.is_action_just_pressed("sprint"):
			if _move_clock - _last_sprint_tap_s <= 0.3 and tac_ready and fwd_ok:
				tac_request = true
				_sprint_latched = true
				_last_sprint_tap_s = -99.0
			else:
				if GameState.sprint_mode == 1:
					_sprint_latched = not _sprint_latched
				_last_sprint_tap_s = _move_clock
		if not fwd_ok:
			_sprint_latched = false
		elif GameState.sprint_mode == 2 and tac_ready and not Input.is_action_pressed("fire") and not is_ads and not is_reloading and not is_crouching and not is_sliding and not is_prone and not is_diving:
			tac_request = true

	var sprint_held: bool = false
	if not blocked:
		if GameState.sprint_mode == 0:
			sprint_held = Input.is_action_pressed("sprint")
		elif GameState.sprint_mode == 1:
			sprint_held = _sprint_latched
		else:
			sprint_held = inp.y < -0.35

	var aiming_now: bool = is_ads or (GameState.ads_mode == 0 and Input.is_action_pressed("aim")) or (GameState.ads_mode == 1 and Input.is_action_just_pressed("aim"))
	if not blocked and Input.is_action_just_pressed("aim"):
		_sprint_latched = false
	# Explicit sprint press while prone pushes up to sprint/crouch-sprint (auto-sprint W keeps crawling).
	if is_prone and not is_diving and not blocked and not is_monster_form and not is_downed:
		if Input.is_action_just_pressed("sprint") and fwd_ok and not aiming_now and not Input.is_action_pressed("fire"):
			if _can_stand_up():
				is_prone = false
				is_crouching = false
				_stance_trans_t = 0.28
			elif _can_crouch_up():
				is_prone = false
				is_crouching = true
				_stance_trans_t = 0.24

	var want_sprint := sprint_held and fwd_ok and not Input.is_action_pressed("fire") \
		and not aiming_now and knife_timer <= 0.0 and not is_sliding and not is_diving \
		and not is_prone and not is_monster_form and not is_downed
	if winded and stamina >= 0.35:
		winded = false
	var can_sprint := want_sprint and not winded and stamina > 0.0
	var explicit_crouch_sprint: bool = (GameState.sprint_mode != 2) or Input.is_action_pressed("sprint") or _sprint_latched
	if can_sprint and is_crouching:
		if tac_request and _can_stand_up() and not is_reloading:
			is_crouching = false
			is_crouch_sprinting = false
			is_sprinting = true
			_set_tac(true)
		elif explicit_crouch_sprint or not _can_stand_up():
			is_sprinting = false
			is_crouch_sprinting = true
			_set_tac(false)
		else:
			is_sprinting = false
			is_crouch_sprinting = false
			_set_tac(false)
	else:
		is_crouch_sprinting = false
		is_sprinting = can_sprint

	if is_sprinting:
		if tac_request and not is_reloading:
			_set_tac(true)
		if is_tac_sprinting:
			sprint_speed = walk_speed * TAC_MULT
			stamina -= delta * 1.18 / stamina_duration() * (1.0 + 0.7 * fear) # panic burns your breath
		else:
			stamina -= delta / stamina_duration() * (1.0 + 0.7 * fear)
		stamina_regen_delay = 0.7
		if stamina <= 0.0:
			stamina = 0.0
			winded = true
			is_sprinting = false
			_set_tac(false)
			_sprint_latched = false
	elif is_crouch_sprinting:
		_set_tac(false)
		stamina -= delta * 0.55 / stamina_duration() * (1.0 + 0.7 * fear)
		stamina_regen_delay = 0.65
		if stamina <= 0.0:
			stamina = 0.0
			winded = true
			is_crouch_sprinting = false
			_sprint_latched = false
	else:
		_set_tac(false)
		stamina_regen_delay -= delta
		if stamina_regen_delay <= 0.0:
			stamina = minf(1.0, stamina + delta / stamina_recover_time())
	if (was_sprinting and not is_sprinting and not is_crouch_sprinting) or (was_crouch_sprinting and not is_crouch_sprinting and not is_sprinting):
		var mass_scale_out: float = 1.0 / clampf(weapon_mult, 0.82, 1.08)
		sprint_out = maxf(sprint_out, (0.20 if was_tac else 0.14) * mass_scale_out / dex_mult())

	# --- Prone / Combat Dive / Crouch / Slide / Slide-Cancel ---
	if not blocked and not is_monster_form and not is_downed:
		if InputMap.has_action("prone") and Input.is_action_just_pressed("prone"):
			if not is_diving:
				if (is_sprinting or is_sliding) and on_floor and not is_prone:
					var dive_v := Vector3(velocity.x, 0.0, velocity.z)
					if dive_v.length() < walk_speed:
						dive_v = (wish if wish != Vector3.ZERO else -global_basis.z) * walk_speed
					_start_dive(dive_v, dive_v.length())
				elif is_prone:
					if _can_stand_up():
						is_prone = false
						is_crouching = false
						_stance_trans_t = 0.28
					elif _can_crouch_up():
						is_prone = false
						is_crouching = true
						_stance_trans_t = 0.24
				else:
					is_sliding = false
					is_sprinting = false
					is_crouch_sprinting = false
					_set_tac(false)
					is_crouching = false
					is_prone = true
					_stance_trans_t = 0.32
					GameState.play_sfx("slide", -11.0, 0.72)
					if bodycam_rig != null:
						bodycam_rig.add_landing(0.24)

		if Input.is_action_just_pressed("crouch"):
			var flat_v := Vector3(velocity.x, 0.0, velocity.z)
			if on_floor and slide_cd <= 0.0 and not is_sliding and not is_diving and not is_prone and flat_v.length() > walk_speed * SLIDE_MIN_MULT:
				_start_slide(flat_v, flat_v.length(), crouch_speed)
				if GameState.is_horror_mode() and is_inside_tree():
					ZombieEnemy.broadcast_sound(get_tree(), global_position, 12.5, true, "slide")
			elif is_prone and not is_diving:
				if _can_crouch_up():
					is_prone = false
					is_crouching = true
					_crouch_hold_consumed = true
					_crouch_was_crouching_on_press = false
					_stance_trans_t = 0.24
			elif not is_sliding and not is_diving:
				if GameState.crouch_mode == 0:
					_crouch_hold_t = 0.0
					_crouch_hold_consumed = false
					_crouch_was_crouching_on_press = is_crouching
					if not is_crouching:
						is_crouching = true
						_set_tac(false)
		if GameState.crouch_mode == 0 and not is_sliding and not is_diving:
			if Input.is_action_pressed("crouch"):
				_crouch_hold_t += delta
				if not _crouch_hold_consumed and _crouch_hold_t >= 0.28 and on_floor and not is_prone:
					_crouch_hold_consumed = true
					is_crouching = false
					is_crouch_sprinting = false
					is_sprinting = false
					_set_tac(false)
					is_prone = true
					_stance_trans_t = 0.32
					GameState.play_sfx("slide", -11.0, 0.72)
					if bodycam_rig != null:
						bodycam_rig.add_landing(0.22)
			elif Input.is_action_just_released("crouch"):
				if _crouch_was_crouching_on_press and not _crouch_hold_consumed and not is_prone and _can_stand_up():
					is_crouching = false
					is_crouch_sprinting = false
		if GameState.crouch_mode == 1 and not is_sliding and not is_diving and not is_prone:
			var want_c: bool = Input.is_action_pressed("crouch") and not _crouch_block_release
			if want_c:
				is_crouching = true
			elif is_crouching and _can_stand_up():
				is_crouching = false
				is_crouch_sprinting = false
		# Slide cancel via ADS or Sprint after brief commit
		if is_sliding and slide_timer > 0.16 and (Input.is_action_just_pressed("aim") or Input.is_action_just_pressed("sprint")):
			_slide_cancel()

	# --- Ledge mantle / vault (only when you press Space at a ledge), stance rise, or coyote-buffered jump ---
	if not blocked and not is_downed and not is_diving:
		if _jump_buf_t > 0.0 and is_prone:
			_jump_buf_t = 0.0
			_coyote_t = 0.0
			if _can_stand_up():
				is_prone = false
				is_crouching = false
				_stance_trans_t = 0.28
			elif _can_crouch_up():
				is_prone = false
				is_crouching = true
				_stance_trans_t = 0.24
		else:
			var jump_want: bool = _jump_buf_t > 0.0 or (not on_floor and Input.is_action_pressed("jump") and inp.y < -0.25 and velocity.y > -4.5)
			if not is_prone and jump_want and _try_start_mantle(wish):
				_jump_buf_t = 0.0
				_coyote_t = 0.0
				return
			if _jump_buf_t > 0.0 and is_sliding and on_floor:
				# Slide-cancel: jump pops you back up to stand instead of launching horizontally
				_slide_cancel()
			elif _jump_buf_t > 0.0 and _coyote_t > 0.0:
				_jump_buf_t = 0.0
				_coyote_t = 0.0
				# A crouched jump leaves the ground low and lands low, so it also
				# works under a ceiling you could not stand up in.
				var keep_crouch: bool = is_crouching and not is_sliding
				_jump_chain = mini(4, _jump_chain + 1) if _jump_fatigue_t > 0.0 else 1
				_jump_fatigue_t = 1.15
				var fatigue_mult: float = 1.0 - 0.14 * float(_jump_chain - 1)
				velocity.y = JUMP_VEL * fatigue_mult * (1.42 if _od_has_mutator("low_grav") else 1.0)
				GameState.play_sfx("player_jump", -12.0, randf_range(0.94, 1.08))
				_takeoff_h_speed = maxf(Vector2(velocity.x, velocity.z).length(), walk_speed * 0.65)
				stamina = maxf(0.0, stamina - 0.08)
				stamina_regen_delay = maxf(stamina_regen_delay, 0.5)
				is_crouch_sprinting = false
				is_crouching = keep_crouch
				if GameState.is_horror_mode() and is_inside_tree():
					ZombieEnemy.broadcast_sound(get_tree(), global_position, 11.0, true, "jump")
				vm_vel.y -= 0.32
				cam_spring_vel.y -= 0.25
				if bodycam_feel != null:
					bodycam_feel.on_jumped(fatigue_mult)
				if bodycam_rig != null:
					bodycam_rig.on_jumped(fatigue_mult)
				if is_sliding:
					is_sliding = false
					is_crouching = false
					slide_cd = 0.45

	if not on_floor:
		if was_on_floor and velocity.y <= 0.5:
			_takeoff_h_speed = maxf(Vector2(velocity.x, velocity.z).length(), walk_speed * 0.55)
		velocity.y -= GRAVITY * (0.52 if _od_has_mutator("low_grav") else 1.0) * delta
		air_grace = 0.2
	else:
		air_grace = maxf(0.0, air_grace - delta)

	if is_diving:
		_dive_timer += delta
		if wish != Vector3.ZERO and not on_floor:
			_dive_dir = _dive_dir.slerp(wish, clampf(0.45 * delta, 0.0, 1.0)).normalized()
		if not on_floor:
			_dive_speed = maxf(prone_speed, _dive_speed - 1.8 * delta)
		elif _dive_timer > 0.14:
			_dive_speed = move_toward(_dive_speed, prone_speed, 16.0 * delta)
		velocity.x = _dive_dir.x * _dive_speed
		velocity.z = _dive_dir.z * _dive_speed
		if (on_floor and _dive_timer > 0.22 and _dive_speed <= prone_speed + 0.35) or _dive_timer >= 0.95:
			is_diving = false
			is_prone = true
			sprint_out = maxf(sprint_out, 0.22 / dex_mult())
			_stance_trans_t = 0.30
	elif is_sliding:
		# Realistic knee-slide: mild +0.45 m/s entry tuck, downhill momentum, flat decay over 0.72 s.
		slide_timer += delta
		if wish != Vector3.ZERO:
			slide_dir = slide_dir.slerp(wish, clampf(0.9 * delta, 0.0, 1.0)).normalized()
		if on_floor:
			var n := get_floor_normal()
			var slope_sin := Vector2(n.x, n.z).length()
			var align := 0.0
			if slope_sin > sin(deg_to_rad(3.0)):
				align = slide_dir.dot(Vector3(n.x, 0.0, n.z).normalized())
			if align > 0.25:
				_slide_on_flat = false
				if slide_speed < SLIDE_MAX_SPEED:
					slide_speed = minf(slide_speed + GRAVITY * slope_sin * align * delta, SLIDE_MAX_SPEED)
			else:
				if not _slide_on_flat:
					_slide_on_flat = true
					_slide_decay_rate = maxf(slide_speed - crouch_speed, 0.0) / SLIDE_DECAY_TIME
				var uphill := GRAVITY * slope_sin * -align if align < -0.25 else 0.0
				slide_speed -= (_slide_decay_rate + uphill) * delta
		else:
			slide_speed -= _slide_decay_rate * 0.25 * delta # sliding off a ledge loses some air speed
		velocity.x = slide_dir.x * slide_speed
		velocity.z = slide_dir.z * slide_speed
		bob_phase += delta * 2.0
		if GameState.is_overdrive():
			var ss := od_mut_stacks("shock_slide")
			if ss > 0 and not _slide_shock_fired:
				_slide_shock_fired = true
				_volt_burst(global_position + Vector3(0.0, 0.55, 0.0), 55.0 * float(ss) * dmg_mult(), 3.8)
			var now_s := Time.get_ticks_msec() / 1000.0
			var hit_dmg: float = (38.0 + 22.0 * float(od_rank_index())) * dmg_mult()
			for node in get_tree().get_nodes_in_group("enemies"):
				var z := node as ZombieEnemy
				if z == null or z.is_dead:
					continue
				if z.global_position.distance_to(global_position) <= 1.75 and now_s - float(z.get_meta("od_slide_t", -5.0)) > 0.55:
					z.set_meta("od_slide_t", now_s)
					z.apply_stun(0.95, false)
					var sres: Dictionary = z.take_damage(hit_dmg, z.global_position + Vector3(0, 0.9, 0), false, "melee")
					if sres.get("killed", false):
						_on_enemy_killed_by_player(z, false)
		if slide_speed <= crouch_speed + 0.001:
			is_sliding = false
			is_crouching = true # the slide settles into a crouch
			_crouch_block_release = Input.is_action_pressed("crouch") and GameState.crouch_mode == 0
			slide_cd = 0.28 if GameState.is_overdrive() else 0.55
	else:
		var speed := walk_speed
		if is_monster_form:
			speed = base_move_speed * speed_mult() * 1.45
		elif is_sprinting:
			speed = sprint_speed
		elif is_crouch_sprinting:
			speed = crouch_sprint_speed
		elif is_prone:
			speed = prone_speed
		elif is_crouching:
			speed = crouch_speed
		elif is_ads:
			var ads_mob: float = clampf(lerpf(0.54, 0.74, (weapon_mult - 0.85) / 0.20), 0.52, 0.76)
			speed = walk_speed * ads_mob
		if is_downed:
			speed = walk_speed * 0.24 # dragging yourself along the ground
		if not is_monster_form and not is_downed:
			speed *= bodycam_tuning.directional_multiplier(inp, is_sprinting or is_crouch_sprinting)
		if _land_slow_t > 0.0:
			speed *= _land_slow_mult
		var mass_scale := 1.0 / clampf(weapon_mult, 0.82, 1.08)
		if on_floor:
			var hv := Vector3(velocity.x, 0.0, velocity.z)
			var target_hv := wish * speed if wish != Vector3.ZERO else Vector3.ZERO
			hv = bodycam_tuning.step_ground_velocity(hv, target_hv, wish != Vector3.ZERO, delta, is_sprinting or is_crouch_sprinting, mass_scale)
			velocity.x = hv.x
			velocity.z = hv.z
		else:
			_air_accelerate(wish, walk_speed, delta)

	if on_floor and velocity.y <= 0.5 and not is_diving:
		var stepped_h: float = StepHelper.try_step_up(self, Vector3(velocity.x, 0.0, velocity.z), delta, 0.34)
		if stepped_h > 0.0:
			land_dip = clampf(land_dip + stepped_h * 0.72, 0.0, 0.26)

	var fall_speed := -velocity.y
	move_and_slide()
	if is_sliding:
		# Hitting a wall or a zombie eats the momentum
		var real := get_real_velocity()
		slide_speed = minf(slide_speed, Vector3(real.x, 0.0, real.z).length() + 0.5)
	elif is_diving:
		var real_d := get_real_velocity()
		_dive_speed = minf(_dive_speed, Vector3(real_d.x, 0.0, real_d.z).length() + 0.3)

	# Landing dip, knee-compression slow, & thud (scaled by impact speed)
	var now_floor := is_on_floor()
	var hard_land_impact := false
	if now_floor and not was_on_floor:
		var impact := maxf(fall_speed, 0.0)
		landed.emit(impact)
		var k := clampf(impact / LAND_IMPACT_REF, 0.0, 1.0)
		land_dip = maxf(land_dip, LAND_DIP_Y * k)
		_land_pitch = maxf(_land_pitch, k)
		if impact > 2.8 and not is_sliding and not is_diving:
			_land_slow_t = maxf(_land_slow_t, lerpf(0.14, 0.30, k))
			_land_slow_mult = minf(_land_slow_mult, lerpf(0.78, 0.56, k))
		# Gun drop + muzzle dip come from the bodycam feel springs, shake from the rig
		if bodycam_feel != null:
			bodycam_feel.on_landed(impact)
		if bodycam_rig != null:
			bodycam_rig.add_landing(k)
		_body_land = maxf(_body_land, k)
		if impact > 3.0:
			hard_land_impact = impact > 5.0
			cam_spring_vel.y -= clampf(impact * 0.09, 0.2, 1.1)
			# Real landing thud on whatever we just hit, plus gear rattle
			var land_surf := _surface_under_feet()
			GameState.play_footstep(land_surf, -5.0, randf_range(0.88, 0.98))
			GameState.play_sfx("player_land", -6.0, randf_range(0.92, 1.06))
			GameState.play_sfx("gear_rustle", -13.0, randf_range(0.9, 1.1))
			footstep_triggered.emit(clampf(impact / LAND_IMPACT_REF, 0.3, 1.5))
			if GameState.is_horror_mode() and is_inside_tree() and impact > 4.5:
				ZombieEnemy.broadcast_sound(get_tree(), global_position, 12.5, true, "land")
	was_on_floor = now_floor
	_body_land = maxf(0.0, _body_land - delta * 4.0)
	_land_pitch = lerpf(_land_pitch, 0.0, 1.0 - exp(-9.0 * delta))

	# Subtle exertion breathing cue when winded or after a heavy impact
	if not is_dead and not is_monster_form and not is_downed:
		if (winded or stamina < 0.18 or hard_land_impact) and _exertion_breath_cd <= 0.0:
			_exertion_breath_cd = 2.1 if winded else 1.6
			GameState.play_sfx("breath_panic", -15.0 if winded else -17.0, randf_range(0.92, 1.05))

	# Footsteps & realistic human stride cadence (bob_phase locks to PI per footstep)
	var h_speed := Vector2(velocity.x, velocity.z).length()
	var stride := 1.56 if is_tac_sprinting else (1.44 if is_sprinting else (1.16 if is_crouch_sprinting else (0.94 if is_crouching else (0.72 if is_prone else 1.24))))
	if now_floor and h_speed > 0.15 and not is_sliding and not is_diving:
		bob_phase += (h_speed * delta / stride) * PI
	if now_floor and h_speed > 0.65 and not is_sliding and not is_diving:
		step_dist += h_speed * delta
		if step_dist >= stride:
			step_dist = fmod(step_dist, stride)
			step_index += 1
			var side := 1.0 if step_index % 2 == 0 else -1.0
			var stance_scale := 0.35 if is_prone else (0.75 if is_crouch_sprinting else (0.55 if is_crouching else 1.0))
			if bodycam_rig != null:
				bodycam_rig.footstep(-side, tac_sprint_t, stance_scale)
			if bodycam_feel != null:
				bodycam_feel.on_footstep(side, (1.25 if is_sprinting else stance_scale) * GameState.viewmodel_bob)
			footstep_triggered.emit(clampf(h_speed / maxf(sprint_speed, 0.1), 0.2, 1.3) * stance_scale)
			var vol := -16.0 if is_prone else (-10.5 if is_crouch_sprinting else (-13.0 if is_crouching else (-8.0 if is_sprinting else -11.0)))
			# Surface-aware step: concrete / metal / wood / gravel / dirt
			var surf := _surface_under_feet()
			GameState.play_footstep(surf, vol, randf_range(0.9, 1.1))
			if step_index % 3 == 0:
				GameState.play_sfx("gear_rustle", -17.0 if is_crouching else -13.0, randf_range(0.9, 1.12))
			if GameState.is_horror_mode() and is_inside_tree():
				var step_rad := 1.0 if is_prone else (4.2 if is_crouch_sprinting else (1.8 if is_crouching else (14.5 if is_sprinting else 6.5)))
				ZombieEnemy.broadcast_sound(get_tree(), global_position, step_rad, is_sprinting, "step")

	# Head height & collision capsule across standing / crouch-sprint / crouch / slide / prone
	if not (is_crouching or is_sliding or is_prone or is_diving or is_downed):
		if capsule.height < STAND_CAPSULE - 0.02 and not _can_stand_up():
			is_crouching = true # no room to stand up yet
	elif is_crouching and not is_prone and not is_diving and not is_downed:
		if capsule.height < CROUCH_CAPSULE - 0.02 and not _can_crouch_up():
			is_prone = true
			is_crouching = false
	if is_crouch_sprinting and not (is_crouching or is_sliding):
		is_crouch_sprinting = false

	var target_h := STAND_HEAD
	var cap_target := STAND_CAPSULE
	if is_downed:
		target_h = 0.42
		cap_target = PRONE_CAPSULE
	elif is_prone or is_diving:
		target_h = PRONE_HEAD
		cap_target = PRONE_CAPSULE
	elif is_sliding:
		target_h = SLIDE_HEAD
		cap_target = SLIDE_CAPSULE
	elif is_crouch_sprinting:
		target_h = CROUCH_SPRINT_HEAD
		cap_target = CROUCH_SPRINT_CAPSULE
	elif is_crouching:
		target_h = CROUCH_HEAD
		cap_target = CROUCH_CAPSULE

	var trans_speed := CANCEL_RECOVER_SPEED if _cancel_recover_t > 0.0 else (PRONE_LERP_SPEED if (is_prone or is_diving or _stance_trans_t > 0.0) else CROUCH_LERP_SPEED)
	var omega_h: float = trans_speed * 1.35
	var step_h: float = minf(delta, 0.05)
	_head_height_vel += ((target_h - head_height) * (omega_h * omega_h) - _head_height_vel * (2.0 * omega_h * 0.86)) * step_h
	head_height += _head_height_vel * step_h
	if absf(target_h - head_height) < 0.0005 and absf(_head_height_vel) < 0.005:
		head_height = target_h
		_head_height_vel = 0.0
	var cap_h := lerpf(capsule.height, cap_target, 1.0 - exp(-trans_speed * delta))
	capsule.height = cap_target if absf(cap_h - cap_target) < 0.002 else cap_h
	col_shape.position.y = capsule.height * 0.5
	land_dip = lerpf(land_dip, 0.0, clampf(9.0 * delta, 0.0, 1.0))
	head_pivot.position.y = head_height - land_dip

	sprint_t = lerpf(sprint_t, 1.0 if is_sprinting else 0.0, 1.0 - exp(-8.5 * delta))
	tac_sprint_t = lerpf(tac_sprint_t, 1.0 if is_tac_sprinting else 0.0, 1.0 - exp(-9.5 * delta))

	# Field of view
	var target_fov := base_fov
	if is_monster_form:
		target_fov = 92.0
	elif is_sliding or is_diving:
		target_fov = base_fov + SLIDE_FOV_ADD
	elif is_tac_sprinting:
		target_fov = base_fov + TAC_FOV_ADD
	elif is_sprinting:
		target_fov = base_fov + SPRINT_FOV_ADD
	elif is_crouch_sprinting:
		target_fov = base_fov + 2.0
	var ads_fov: float = cfg.get("ads_fov", 60.0)
	var opt_k := String(gun_model.get_meta("optic_kind", "")) if is_instance_valid(gun_model) else ""
	if opt_k == "acog":
		ads_fov = minf(ads_fov, 40.0)
	elif opt_k in ["red_dot", "holo", "volt_holo"]:
		ads_fov = minf(ads_fov, 56.0)
	# The aim controller blends hip -> ADS FOV (and the hold-breath zoom)
	_hip_fov_smooth = lerpf(_hip_fov_smooth, target_fov, 1.0 - exp(-8.0 * delta))
	aim_ctrl.hip_fov = _hip_fov_smooth
	aim_ctrl.ads_fov = bodycam_feel.get_ads_fov(ads_fov) if bodycam_feel != null else ads_fov


## Sprint only counts when the move input is within SPRINT_MAX_ANGLE of forward.
func _sprint_dir_ok(inp: Vector2) -> bool:
	if inp.y > -0.2:
		return false
	return absf(atan2(inp.x, -inp.y)) <= deg_to_rad(SPRINT_MAX_ANGLE_DEG) + 0.001


func _set_tac(on: bool) -> void:
	if on == is_tac_sprinting:
		return
	is_tac_sprinting = on
	if on:
		_tac_left = TAC_DURATION
	else:
		_tac_left = 0.0
		_tac_recharge_t = TAC_RECHARGE
	tac_sprint_changed.emit(on)


## Realistic ballistic air control: slight trajectory adjustment capped at takeoff
## speed so players cannot accelerate mid-air via bunny-hop strafing.
func _air_accelerate(wish: Vector3, walk_speed: float, delta: float) -> void:
	if wish == Vector3.ZERO:
		return
	var hv := Vector3(velocity.x, 0.0, velocity.z)
	var cap: float = maxf(_takeoff_h_speed, walk_speed * 0.65)
	hv += wish * (AIR_CONTROL_ACCEL * delta)
	if hv.length() > cap:
		hv = hv.normalized() * cap
	velocity.x = hv.x
	velocity.z = hv.z


func _slide_cancel() -> void:
	is_sliding = false
	slide_cd = 0.45
	_jump_buf_t = 0.0
	_cancel_recover_t = 0.25
	_crouch_block_release = Input.is_action_pressed("crouch")
	is_crouching = not _can_stand_up()
	is_crouch_sprinting = false
	cam_spring_vel.y += 0.3 # crisp pop back up


## What is under the player's boots?  One cheap downward ray per step/landing.
func _surface_under_feet() -> String:
	if not is_inside_tree() or get_world_3d() == null:
		return "concrete"
	return GameState.surface_under(get_world_3d().direct_space_state, global_position + Vector3(0.0, 0.35, 0.0), [get_rid()])


func _start_slide(dir: Vector3, entry_speed: float, crouch_speed: float) -> void:
	is_sliding = true
	is_sprinting = false
	is_crouch_sprinting = false
	is_prone = false
	is_diving = false
	_set_tac(false)
	is_crouching = false
	_slide_shock_fired = false
	slide_timer = 0.0
	slide_dir = Vector3(dir.x, 0.0, dir.z).normalized()
	slide_speed = minf(entry_speed + SLIDE_BOOST, SLIDE_MAX_SPEED)
	if GameState.is_overdrive():
		slide_speed = minf(slide_speed * (1.14 + 0.06 * float(mini(3, od_mut_stacks("shock_slide")))), SLIDE_MAX_SPEED * 1.15)
	_slide_on_flat = false
	_slide_decay_rate = maxf(slide_speed - crouch_speed, 0.0) / SLIDE_DECAY_TIME
	stamina = maxf(0.0, stamina - 0.10)
	stamina_regen_delay = maxf(stamina_regen_delay, 0.55)
	if bodycam_rig != null:
		bodycam_rig.add_landing(0.18)
	GameState.play_sfx("slide", -4.0, randf_range(0.95, 1.05))


func _start_dive(dir: Vector3, entry_speed: float) -> void:
	is_diving = true
	is_prone = true
	is_sliding = false
	is_sprinting = false
	is_crouch_sprinting = false
	_set_tac(false)
	is_crouching = false
	is_ads = false
	_ads_latched = false
	is_reloading = false
	_inspect_t = -1.0
	_dive_timer = 0.0
	slide_cd = 0.75
	_dive_dir = Vector3(dir.x, 0.0, dir.z).normalized()
	_dive_speed = clampf(entry_speed * 1.06, 5.2, 8.2)
	velocity.y = maxf(velocity.y, 2.35)
	stamina = maxf(0.0, stamina - 0.16)
	stamina_regen_delay = maxf(stamina_regen_delay, 0.85)
	if bodycam_rig != null:
		bodycam_rig.add_landing(0.35)
	GameState.play_sfx("slide", -6.0, 0.82)
	if GameState.is_horror_mode() and is_inside_tree():
		ZombieEnemy.broadcast_sound(get_tree(), global_position, 10.5, true, "dive")


func _ease_ads() -> float:
	if aim_ctrl:
		return aim_ctrl.ads_weight
	return ads_t * ads_t * (3.0 - 2.0 * ads_t)


func is_scoped() -> bool:
	if bodycam_feel != null and bodycam_feel.canted:
		return false
	return not is_monster_form and bool(get_weapon_cfg(get_current_weapon_id()).get("scoped", false)) and ads_t > 0.92


# ---------------------------------------------------------------------------
# COMBAT INPUT
# ---------------------------------------------------------------------------
func _handle_combat_inputs(delta: float) -> void:
	if _input_blocked():
		return
	if is_downed:
		nearby_station = null
		interact_prompt_changed.emit("")
	else:
		_scan_interactables()
	if is_instance_valid(nearby_station):
		if Input.is_action_just_pressed("interact"):
			nearby_station.try_purchase(self)
			return
		if Input.is_action_pressed("interact") and nearby_station.has_method("interact_hold"):
			nearby_station.interact_hold(self, delta)

	var in_gungame: bool = GameState.is_pvp() and GameState.pvp_mode == "gungame"
	if not is_monster_form and not in_gungame:
		if Input.is_action_just_pressed("weapon_1"):
			_begin_swap(0)
		elif Input.is_action_just_pressed("weapon_2"):
			_begin_swap(1)

	# --- MONSTER FORM CONTROLS (Viktor) ---
	if is_monster_form:
		is_ads = false
		ads_t = 0.0
		if Input.is_action_pressed("fire") and monster_rend_cd <= 0.0:
			_perform_monster_rend()
		if (Input.is_action_just_pressed("aim") or Input.is_action_just_pressed("skill_1")) and monster_slam_cd <= 0.0:
			_perform_monster_seismic_slam()
		return

	if Input.is_action_just_pressed("melee") and knife_timer <= 0.0 and swap_state == 0 and not is_downed:
		_do_knife()
	if pvp_knife_only:
		is_ads = false
		ads_t = 0.0
		if Input.is_action_pressed("fire") and knife_timer <= 0.0 and not is_downed:
			_do_knife()
		return
	if not in_gungame and Input.is_action_just_pressed("grenade") and grenades > 0 and grenade_cd <= 0.0 and knife_timer <= 0.0 and not is_downed:
		_throw_grenade()
	if not in_gungame and Input.is_action_just_pressed("tactical") and tactical_count > 0 and tactical_cd <= 0.0 and knife_timer <= 0.0 and not is_downed:
		_use_tactical()

	var w_id := get_current_weapon_id()
	var w_cfg := get_weapon_cfg(w_id)

	# --- Aim down sights (Hold or Toggle) ---
	var can_ads: bool = not is_sprinting and not is_diving and swap_state == 0 and knife_timer <= 0.0 \
		and not (is_reloading and w_cfg["reload_type"] == "mag") and not _mantle_active
	if not can_ads:
		_ads_latched = false
	elif GameState.ads_mode == 1:
		if Input.is_action_just_pressed("aim"):
			_ads_latched = not _ads_latched
	else:
		_ads_latched = Input.is_action_pressed("aim")
	is_ads = _ads_latched and can_ads
	var ads_speed := lerpf(1.0, dex_mult(), 0.55) / maxf(float(w_cfg.get("ads_time", 0.24)), 0.08)
	ads_t = move_toward(ads_t, 1.0 if is_ads else 0.0, delta * ads_speed)
	aim_ctrl.ads_time = 1.0 / maxf(ads_speed, 0.01)

	# --- Weapon Inspect [I] ---
	if Input.is_action_just_pressed("inspect_weapon") and not is_reloading and not is_sprinting and not is_diving and not is_ads and knife_timer <= 0.0 and swap_state == 0 and grenade_anim_t < 0.0 and not _mantle_active:
		if _inspect_t >= 0.0:
			_inspect_t = -1.0
		else:
			_inspect_t = 0.0
			_inspect_click2 = false
			GameState.play_sfx("flashlight_click", -12.0, 0.88)

	# --- Fire ---
	var trigger := Input.is_action_pressed("fire") if w_cfg["automatic"] else Input.is_action_just_pressed("fire")
	if is_ads or is_reloading or is_sprinting or knife_timer > 0.0 or swap_state != 0 or grenade_anim_t >= 0.0 or trigger:
		_inspect_t = -1.0
	if not Input.is_action_pressed("fire"):
		_dry_fired = false
	if trigger:
		# Firing interrupts a shell-by-shell reload if there is a round loaded
		if is_reloading and w_cfg["reload_type"] == "shell" and int(mag_ammo[w_id]) > 0:
			is_reloading = false
			_emit_ammo()
		_try_fire_weapon(w_id, w_cfg)

	if Input.is_action_just_pressed("reload"):
		_start_reload()

	if Input.is_action_just_pressed("skill_1") and not is_downed:
		_trigger_skill_q()
	if Input.is_action_just_pressed("skill_2") and not is_downed:
		_trigger_skill_f()
	# Explosives: tap [T] to toss C4, hold [T] to set it all off; [B] drops a mine
	if Input.is_action_pressed("throw_c4") and not is_downed:
		_c4_hold_t += delta
		if _c4_hold_t >= 0.4 and not _c4_fired:
			_c4_fired = true
			_detonate_c4()
	elif _c4_hold_t > 0.0:
		if not _c4_fired and c4_count > 0:
			_throw_charge("c4")
		_c4_hold_t = 0.0
		_c4_fired = false
	if Input.is_action_just_pressed("place_mine") and mines > 0 and not is_downed:
		_throw_charge("mine")
	if pending_skill_t > 0.0:
		if Input.is_action_just_pressed("borrowed_skill"):
			_place_pending_skill(1)
		elif Input.is_action_just_pressed("borrowed_skill_2") and GameState.has_unlock("skill_slot"):
			_place_pending_skill(2)
	elif Input.is_action_just_pressed("borrowed_skill") and not is_downed:
		_use_borrowed_skill(1)
	elif Input.is_action_just_pressed("borrowed_skill_2") and not is_downed:
		_use_borrowed_skill(2)


func _can_shoot() -> bool:
	return not is_sprinting and not is_diving and sprint_out <= 0.0 and swap_state == 0 and knife_timer <= 0.0 and fire_cooldown <= 0.0 and grenade_anim_t < 0.0


func current_spread_deg() -> float:
	var cfg := get_weapon_cfg(get_current_weapon_id())
	# Movement / airborne / crouch / ADS spread comes from the aim controller
	aim_ctrl.base_spread_deg = float(cfg["spread_deg"])
	aim_ctrl.ads_spread_deg = float(cfg["ads_spread_deg"])
	var ads_e := _ease_ads()
	var sp: float = aim_ctrl.compute_spread_deg(velocity, is_on_floor(), is_crouching or is_prone, ads_e)
	if is_prone:
		sp *= lerpf(0.65, 0.55, ads_e)
	return sp + bloom * lerpf(1.0, 0.25, ads_e) + fear * lerpf(1.6, 0.9, ads_e) # shaking hands


func _try_fire_weapon(w_id: String, w_cfg: Dictionary) -> void:
	if not _can_shoot() or (is_reloading and w_cfg["reload_type"] == "mag") or _mantle_active:
		return

	last_fire_msec = Time.get_ticks_msec()
	if GameState.is_pvp() and GameState.pvp_mode == "gungame":
		reserve_ammo[w_id] = maxi(int(reserve_ammo.get(w_id, 0)), int(w_cfg["mag_size"]) * 4)
	if GameState.is_pvp():
		var pvp_dir := get_tree().get_first_node_in_group("pvp_director")
		if pvp_dir and pvp_dir.has_method("report_gunfire_ping"):
			pvp_dir.report_gunfire_ping(global_position, bool(w_cfg.get("suppressed", false)))

	var free_mag := pap_timer > 0.0 or (GameState.is_overdrive() and od_rank_index() >= 5)
	var cur_mag: int = mag_ammo[w_id]
	if cur_mag <= 0 and not free_mag:
		if reserve_ammo[w_id] > 0:
			_start_reload()
		elif not _dry_fired:
			_dry_fired = true
			GameState.play_sfx("dry_fire", -4.0, 1.0)
		return

	var rate_mult := 1.0 + 0.04 * stat_eff("reflexes")
	if stim_timer > 0.0:
		rate_mult *= 1.35
	if pap_timer > 0.0:
		rate_mult *= 1.20
	if adrenaline_timer > 0.0:
		rate_mult *= 1.2
	if has_perk("mastery"):
		rate_mult *= 1.15
	if GameState.is_overdrive():
		rate_mult *= 1.0 + 0.06 * float(od_rank_index())
		if _od_has_mutator("hyper_mag"):
			rate_mult *= 1.65
		rate_mult *= 1.0 + 0.20 * float(od_mut_stacks("quick_hands"))

	fire_cooldown = float(w_cfg["fire_rate"]) / rate_mult
	var burst_n: int = int(w_cfg.get("burst_count", 1))
	if burst_n > 1:
		_burst_left = mini(burst_n - 1, maxi(0, cur_mag - 1))
		_burst_gap = float(w_cfg.get("burst_interval", 0.055))
		_burst_w_id = w_id
	_last_shot_heavy = float(w_cfg.get("damage", 0.0)) >= 150.0 or String(w_cfg.get("class", "")) in ["sniper", "shotgun", "launcher"]
	if not free_mag:
		mag_ammo[w_id] = maxi(0, cur_mag - 1)
		var left: int = int(mag_ammo[w_id])
		var low_at: int = maxi(2, ceili(float(w_cfg["mag_size"]) * 0.25))
		if left <= low_at:
			GameState.play_sfx("low_ammo_tick", -8.0 + 3.0 * (1.0 - float(left) / float(low_at)), 1.0 + 0.5 * (1.0 - float(left) / float(low_at)))
	_emit_ammo()
	_fire_single_shot(w_id, w_cfg)

	if mag_ammo[w_id] <= 0 and reserve_ammo[w_id] > 0 and pap_timer <= 0.0:
		_start_reload()


func _fire_single_shot(w_id: String, w_cfg: Dictionary) -> void:
	var pitch_s := randf_range(0.95, 1.05) * float(w_cfg.get("sfx_pitch", 1.0))
	if pap_timer > 0.0:
		pitch_s *= 1.2
	elif upgraded.has(w_id):
		pitch_s *= 0.9
	# Layered fire: body recording + mechanical action + indoor/outdoor tail.
	GameState.play_gun_fire(w_cfg, pitch_s, -2.0)
	fire_anim_t = 0.0
	_play_gun_clip(String(w_cfg.get("anim_fire", "")))
	shots_fired += 1
	# The shot is what arms the moving parts: hammer falls, trigger is held back,
	# and the gas impulse drives the carrier rearward against its spring.
	_hammer_t = 0.0
	_trigger_t = 0.0
	if _gun_action == "auto" and not _rec_lock and _rec_travel > 0.0:
		_rec_v += _rec_j / _rec_m
	# Key the manual actions off GUN_ACTION rather than an id list: benelli_m4 is
	# a pump gun that used to sit in the table and never cycle because the shot
	# only armed shotgun/spas12 by name.
	if _gun_action == "pump":
		pump_t = -0.14
		pump_eject = true
	elif _gun_action == "bolt":
		bolt_t = -0.22
	elif String(w_cfg.get("projectile", "")) == "" and _gun_action != "revolver" and w_id != "volt":
		# Queue it: the brass should leave once the port has actually opened.
		_queue_eject(false, 0.022)

	# Muzzle flash & gunshot wake signal
	var flash_col := Color(1.0, 0.72, 0.30)
	if pap_timer > 0.0 or upgraded.has(w_id):
		flash_col = Color(0.8, 0.4, 1.0)
	if w_cfg["class"] == "wonder":
		flash_col = Color(0.4, 0.8, 1.0)
	var muz_mult: float = float(w_cfg.get("muzzle_scale", 1.0))
	muzzle_light.light_color = flash_col
	muzzle_light.light_energy = 5.2 * muz_mult
	muzzle_light.omni_range = 11.5 if muz_mult > 0.5 else 3.5
	muzzle_light.visible = true
	muzzle_flash.visible = not is_scoped() and muz_mult > 0.05
	(muzzle_flash.material_override as StandardMaterial3D).albedo_color = flash_col
	muzzle_flash.scale = Vector3.ONE * randf_range(0.8, 1.3) * (1.6 if w_cfg["class"] in ["shotgun", "sniper", "lmg", "launcher"] else 1.0) * muz_mult
	muzzle_flash.rotation.z = randf() * TAU
	muzzle_flash_timer = 0.045
	if muz_mult > 0.5:
		sensor_flash = minf(1.0, sensor_flash + (0.45 if _last_shot_heavy else 0.26))
	else:
		sensor_flash = minf(1.0, sensor_flash + 0.05)
	if GameState.is_horror_mode() and is_inside_tree():
		var shot_rad := 8.5 if (muz_mult <= 0.5 or w_cfg.get("proj", "") == "arrow") else (42.0 if _last_shot_heavy else 34.0)
		ZombieEnemy.broadcast_sound(get_tree(), global_position, shot_rad, true, "gunshot")

	# Recoil
	# Camera recoil pattern + viewmodel kick springs (WeaponAimController)
	var stance_recoil := 0.62 if is_prone else (0.75 if is_crouching else 1.0)
	aim_ctrl.camera_recoil_scale = lerpf(1.0, 0.6, _ease_ads()) * stance_recoil
	aim_ctrl.fire()
	var shot_k: float = clampf(float(w_cfg.get("recoil_pitch", 1.5)) / 1.8, 0.55, 1.75) * stance_recoil
	_shot_side_sign = -_shot_side_sign if randf() < 0.72 else _shot_side_sign
	if bodycam_feel != null:
		bodycam_feel.on_shot_fired(shot_k, _shot_side_sign)
	if bodycam_rig != null:
		bodycam_rig.on_shot_fired(shot_k, _shot_side_sign)
	_post_fire_settle = 0.16

	var spread_deg := current_spread_deg()
	bloom = minf(bloom + float(w_cfg["bloom"]), 4.5)

	var base_dmg: float = float(w_cfg["damage"]) * dmg_mult() * (2.2 if pap_timer > 0.0 else 1.0)
	var cam_xf := camera.global_transform
	var cam_origin := cam_xf.origin
	var cam_fwd := -cam_xf.basis.z
	var muzzle_world := aim_ctrl.get_muzzle_transform().origin
	if Net.is_online() and _net_game():
		_ng.local_shot(w_id, cam_origin + cam_fwd * 42.0)

	var proj_kind := String(w_cfg.get("projectile", ""))
	if proj_kind != "":
		var ang_p := randf() * TAU
		var rp := sqrt(randf()) * deg_to_rad(spread_deg * 0.45)
		var dir_p := (cam_fwd + cam_xf.basis.x * cos(ang_p) * rp + cam_xf.basis.y * sin(ang_p) * rp).normalized()
		var proj := LaunchedProjectile.new()
		var p_speed := float(w_cfg.get("proj_speed", 44.0))
		var blast_r := float(w_cfg.get("blast_radius", 5.0))
		var pvp_dmg := float(GameState.PVP_WEAPON_DAMAGE.get(w_id, 120.0))
		proj.setup(proj_kind, cam_origin + cam_fwd * 0.75, dir_p, p_speed, base_dmg, pvp_dmg, blast_r, self, w_id, team_id if GameState.is_pvp() else -1)
		get_tree().current_scene.add_child(proj)
		return

	var pellets: int = w_cfg["pellets"]
	var any_hit := false
	var any_hs := false
	var any_kill := false
	var any_shield := false
	for i in range(pellets):
		var ang := randf() * TAU
		var r := sqrt(randf()) * deg_to_rad(spread_deg)
		var dir := (cam_fwd + cam_xf.basis.x * cos(ang) * r + cam_xf.basis.y * sin(ang) * r).normalized()
		var res := _fire_ray(cam_origin, dir, w_cfg, base_dmg, i == 0)
		any_hit = any_hit or res["hit"]
		any_hs = any_hs or res["headshot"]
		any_kill = any_kill or res["killed"]
		any_shield = any_shield or bool(res.get("shield", false))
		if i == 0 and float(w_cfg.get("blast_radius", 0.0)) > 0.1:
			FX.scorch(res["end"], 1.1)
			var br := float(w_cfg["blast_radius"])
			for znode in get_tree().get_nodes_in_group("enemies"):
				var ze := znode as ZombieEnemy
				if ze != null and not ze.is_dead and ze.global_position.distance_to(res["end"]) <= br:
					ze.take_damage(float(w_cfg.get("blast_damage", 65.0)) * dmg_mult(), res["end"], false, "explosive")
		if pellets == 1 or i % 2 == 0:
			var t_col := Color(1.0, 0.82, 0.38)
			if pap_timer > 0.0:
				t_col = Color(0.92, 0.28, 1.0)
			elif upgraded.has(w_id):
				t_col = Color(0.62, 0.42, 1.0)
			if w_cfg["class"] == "wonder":
				t_col = Color(0.4, 0.85, 1.0)
			_spawn_bullet_tracer(muzzle_world, res["end"], t_col, 0.03 if w_cfg["class"] == "wonder" else 0.012)

	if any_hit:
		hitmarker_triggered.emit(any_hs, any_kill, false)
	elif any_shield:
		shield_hitmarker_triggered.emit()


# Player bullet state shared between the 0-25 m hitscan and the projectile phase.
class ShotTrace:
	extends RefCounted
	var cfg: Dictionary = {}
	var dmg: float = 0.0
	var dmg_now: float = 0.0
	var give_points: bool = false
	var pierces_left: int = 1
	var exclude: Array[RID] = []
	var hit_owners: Array = []
	var out: Dictionary = {}
	var traveled: float = 0.0
	var pen_power: float = 0.0
	var use_falloff: bool = true
	var wallbangs: int = 0
	var hit_events: int = 0
	var hit_events_at_launch: int = 0


# One bullet. Instant hitscan for the first 25 m (BallisticsManager.HITSCAN_RANGE); past that the
# round becomes a dropping projectile swept each physics frame by BallisticsManager, reusing the
# same hit logic (_trace_shot_segment). Passes through up to `penetration` enemies using per-bone
# hurtboxes and exact trimesh world geometry; wallbangs use surface penetration resistance.
func _fire_ray(origin: Vector3, dir: Vector3, cfg: Dictionary, dmg: float, give_points: bool) -> Dictionary:
	var max_range: float = cfg["range"]
	var exclude: Array[RID] = [get_rid()]
	for shb in _hurtboxes:
		if is_instance_valid(shb):
			exclude.append(shb.get_rid())
	var is_pvp_mode: bool = GameState.is_pvp()
	if is_pvp_mode:
		for c in get_tree().get_nodes_in_group("pvp_combatants"):
			if c is CollisionObject3D and "team_id" in c and int(c.team_id) == team_id:
				exclude.append((c as CollisionObject3D).get_rid())
				var hbs: Variant = c.get("_hurtboxes")
				if hbs is Array:
					for hb in hbs:
						if is_instance_valid(hb):
							exclude.append((hb as CollisionObject3D).get_rid())
	var st := ShotTrace.new()
	st.cfg = cfg
	st.dmg = dmg
	st.dmg_now = dmg
	st.give_points = give_points
	st.pierces_left = int(cfg.get("penetration", 0)) + 1
	st.exclude = exclude
	st.out = {"hit": false, "headshot": false, "killed": false, "shield": false, "end": origin + dir * max_range}
	st.pen_power = _weapon_pen_power(cfg)
	st.use_falloff = String(cfg.get("class", "")) != "wonder"
	var ballistic: bool = _uses_ballistic_projectile(cfg)
	var hitscan_len: float = minf(max_range, BallisticsManager.HITSCAN_RANGE) if ballistic else max_range
	var seg_end: Vector3 = origin + dir * hitscan_len
	var stopped: bool = _trace_shot_segment(origin, seg_end, st)
	if not stopped and ballistic and max_range > hitscan_len:
		st.out["end"] = seg_end
		st.out["pending"] = true
		st.hit_events_at_launch = st.hit_events
		var mgr: BallisticsManager = BallisticsManager.get_or_create(self)
		mgr.launch_custom(seg_end, dir, hitscan_len, max_range, _trace_shot_segment.bind(st), _on_shot_projectile_done.bind(st))
	return st.out


# Hitscan only for explosive / chain / wonder weapons (they need the end point immediately).
func _uses_ballistic_projectile(cfg: Dictionary) -> bool:
	if String(cfg.get("class", "")) == "wonder":
		return false
	if float(cfg.get("blast_radius", 0.0)) > 0.1 or int(cfg.get("chain", 0)) > 0:
		return false
	return true


# Wallbang power: 0.45 base, +0.15 per enemy-pierce level (pistol 0.45 = wood, pen 2 = sheet metal, sniper = concrete).
func _weapon_pen_power(cfg: Dictionary) -> float:
	if cfg.has("pen_power"):
		return float(cfg["pen_power"])
	var p: float = 0.45 + 0.15 * float(int(cfg.get("penetration", 0)))
	if int(cfg.get("pellets", 1)) > 1:
		p = minf(p, 0.3)
	return p


func _shot_falloff(st: ShotTrace, seg_from: Vector3, pt: Vector3) -> float:
	if not st.use_falloff:
		return 1.0
	return BallisticsManager.damage_falloff(st.traveled + seg_from.distance_to(pt))


func _on_shot_projectile_done(st: ShotTrace) -> void:
	if st.hit_events > st.hit_events_at_launch:
		hitmarker_triggered.emit(bool(st.out["headshot"]), bool(st.out["killed"]), false)
	elif bool(st.out["shield"]):
		shield_hitmarker_triggered.emit()


# Sweeps one bullet segment (hitscan or one projectile frame). Returns true when the bullet stopped.
func _trace_shot_segment(seg_from: Vector3, to_pt: Vector3, st: ShotTrace) -> bool:
	if not is_inside_tree():
		return true
	var space := get_world_3d().direct_space_state
	var cfg: Dictionary = st.cfg
	var dmg: float = st.dmg
	var give_points: bool = st.give_points
	var exclude: Array[RID] = st.exclude
	var hit_owners: Array = st.hit_owners
	var out: Dictionary = st.out
	var pierces_left: int = st.pierces_left
	var dmg_now: float = st.dmg_now
	var is_pvp_mode: bool = GameState.is_pvp()
	var dir: Vector3 = (to_pt - seg_from).normalized()
	var from := seg_from
	var reached_end := false
	while pierces_left > 0:
		var q := PhysicsRayQueryParameters3D.create(from, to_pt, HitboxRig.BULLET_MASK)
		q.collide_with_areas = true
		q.collide_with_bodies = true
		q.exclude = exclude
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			reached_end = true
			break
		var pt: Vector3 = hit["position"]
		var nrm: Vector3 = hit.get("normal", -dir)
		out["end"] = pt
		var collider: Object = hit["collider"]
		# Combat-module targets (HitboxComponent under a HealthComponent owner).
		if collider is HitboxComponent:
			var hc_res: Dictionary = (collider as HitboxComponent).apply_ballistic_hit(
				dmg_now * _shot_falloff(st, seg_from, pt), pt, nrm, dir, st.wallbangs > 0,
				float(cfg.get("headshot_mult", -1.0)))
			out["hit"] = true
			st.hit_events += 1
			if bool(hc_res["headshot"]):
				out["headshot"] = true
			if bool(hc_res["killed"]):
				out["killed"] = true
			if give_points:
				GameState.add_points(10)
			break
		var hb_info: Dictionary = HitboxRig.resolve_hit(collider)
		var zone: String = String(hb_info.get("zone", ""))

		if zone != "":
			var owner_obj: Object = hb_info.get("owner", null)
			var mult: float = float(hb_info.get("dmg_mult", 1.0))
			if owner_obj == null or owner_obj in hit_owners:
				if collider is CollisionObject3D:
					exclude.append((collider as CollisionObject3D).get_rid())
				from = pt + dir * 0.01
				continue

			# Shield ricochet intercept
			if zone == "shield":
				out["shield"] = true
				FX.surface_impact(get_parent(), pt, nrm, "metal")
				GameState.play_sfx("ricochet", -9.0, randf_range(0.95, 1.2))
				if owner_obj is ZombieEnemy:
					(owner_obj as ZombieEnemy).take_damage(dmg_now * 0.12, pt, pap_timer > 0.0, "shield", "shield")
				break

			# If ray grazes a reaching arm/leg first, check 0.48m behind for the same enemy's head/torso so dead-center shots aren't robbed
			if zone.begins_with("arm_") or zone.begins_with("leg_"):
				var check_ex: Array[RID] = exclude.duplicate()
				if collider is CollisionObject3D:
					check_ex.append((collider as CollisionObject3D).get_rid())
				var q_cont := PhysicsRayQueryParameters3D.create(pt + dir * 0.01, pt + dir * 0.48, HitboxRig.HITBOX_LAYER | HitboxRig.BALLISTIC_WORLD_LAYER)
				q_cont.collide_with_areas = true
				q_cont.collide_with_bodies = true
				q_cont.exclude = check_ex
				var c_hit := space.intersect_ray(q_cont)
				if not c_hit.is_empty():
					var c_info := HitboxRig.resolve_hit(c_hit["collider"])
					var c_zone := String(c_info.get("zone", ""))
					if c_zone != "" and c_info.get("owner") == owner_obj:
						if c_zone in ["head", "weakpoint", "torso"]:
							zone = c_zone
							mult = float(c_info.get("dmg_mult", 1.0))
							pt = c_hit["position"]
							nrm = c_hit.get("normal", -dir)
							out["end"] = pt

			hit_owners.append(owner_obj)
			var owner_hbs: Variant = owner_obj.get("_hurtboxes")
			if owner_hbs is Array:
				for ohb in owner_hbs:
					if is_instance_valid(ohb):
						exclude.append((ohb as CollisionObject3D).get_rid())
			if owner_obj is CollisionObject3D:
				exclude.append((owner_obj as CollisionObject3D).get_rid())

			if is_pvp_mode and owner_obj is Node3D and (owner_obj as Node3D).is_in_group("pvp_combatants") and owner_obj != self:
				var hit_node := owner_obj as Node3D
				var pvp_dir := get_tree().get_first_node_in_group("pvp_director")
				if pvp_dir:
					var tkey: String = pvp_dir.node_to_key(hit_node)
					if tkey != "" and pvp_dir.roster.has(tkey) and not bool(pvp_dir.roster[tkey]["dead"]):
						var is_hs := (zone == "head")
						var wep_id: String = get_current_weapon_id()
						var zone_mult := 1.6 if is_hs else (0.82 if (zone.begins_with("arm_") or zone.begins_with("leg_")) else 1.0)
						var pvp_dmg: float = GameState.pvp_weapon_damage(wep_id) * zone_mult * _shot_falloff(st, seg_from, pt)
						if Net.is_online() and _net_game():
							_net_game().request_pvp_hit(tkey, pvp_dmg, is_hs, wep_id, global_position)
						else:
							pvp_dir.apply_pvp_hit("peer_%d" % Net.my_id(), tkey, pvp_dmg, is_hs, wep_id, global_position)
						var killed_now: bool = bool(pvp_dir.roster.get(tkey, {}).get("dead", false))
						out["hit"] = true
						st.hit_events += 1
						out["headshot"] = is_hs
						out["killed"] = killed_now
				_spawn_impact_spark(pt, true)
				break
			elif owner_obj is ZombieEnemy:
				var z: ZombieEnemy = owner_obj as ZombieEnemy
				var is_crit := (zone == "head" or zone == "weakpoint") and not z.is_crawler
				var final_dmg := dmg_now * _shot_falloff(st, seg_from, pt) * (float(cfg["headshot_mult"]) if zone == "head" and not z.is_crawler else mult)
				if is_crit and GameState.is_overdrive():
					if _od_has_mutator("headhunter"):
						final_dmg *= 1.50
					final_dmg *= 1.0 + 0.30 * float(od_mut_stacks("crit_surge"))
				var res := z.take_damage(final_dmg, pt, pap_timer > 0.0, "bullet", zone)
				if res["dealt"] > 0.0:
					out["hit"] = true
					st.hit_events += 1
					if float(cfg.get("stagger_mult", 1.0)) > 1.0 and not z.is_dead and not z.is_boss and z.rig != null:
						z.rig.stagger = minf(1.0, z.rig.stagger + 0.35)
					if give_points:
						GameState.add_points(10)
					if res["headshot"]:
						out["headshot"] = true
					if GameState.is_overdrive():
						if z.is_boss and od_combo > 0:
							od_combo_t = od_combo_max_t
						if res["headshot"] and (od_rank_index() >= 4 or _od_has_mutator("headhunter")):
							_volt_burst(pt, dmg * 0.45)
						var exp_stacks := od_mut_stacks("explosive_rounds")
						if exp_stacks > 0:
							_od_hit_count += 1
							if _od_hit_count % 4 == 0:
								_trigger_explosive_payload(pt, 65.0 * float(exp_stacks) * dmg_mult())
					if res["killed"]:
						out["killed"] = true
						_on_enemy_killed_by_player(z, res["headshot"])
				var chain_cnt := int(cfg.get("chain", 0))
				if chain_cnt > 0:
					var c_stacks := od_mut_stacks("chain_master")
					_chain_lightning(z, chain_cnt + c_stacks, dmg * 0.6 * (1.0 + 0.35 * float(c_stacks)))
					break
				elif GameState.is_overdrive() and (od_rank_index() >= 5 or od_mut_stacks("chain_master") > 0):
					var od_jumps := (2 if od_rank_index() >= 5 else 0) + od_mut_stacks("chain_master")
					_chain_lightning(z, od_jumps, dmg * (0.45 + 0.15 * float(od_mut_stacks("chain_master"))))
				pierces_left -= 1
				dmg_now *= 0.72
				from = pt + dir * 0.02
				continue
			elif owner_obj != null and owner_obj.has_method("take_bullet_hit"):
				var hres: Dictionary = owner_obj.take_bullet_hit(dmg_now * _shot_falloff(st, seg_from, pt), pt, self)
				if bool(hres.get("hit", false)):
					out["hit"] = true
					st.hit_events += 1
					if bool(hres.get("killed", false)):
						out["killed"] = true
				if pierces_left > 1 and collider is CollisionObject3D:
					exclude.append((collider as CollisionObject3D).get_rid())
					pierces_left -= 1
					dmg_now *= 0.85
					from = pt + dir * 0.02
					continue
				break
			else:
				break
		else:
			var surf := String(hb_info.get("surface", "concrete"))
			_spawn_impact_spark(pt, false)
			FX.surface_impact(get_parent(), pt, nrm, surf)
			if surf == "metal" or randf() < 0.12:
				GameState.play_sfx("ricochet", -14.0 if surf == "metal" else -17.0, randf_range(0.85, 1.3))
			if collider and collider.has_method("on_shot"):
				collider.on_shot(self)
			if cfg.get("chain", 0) > 0:
				_volt_burst(pt, dmg * 0.4)
			# Wallbang: weapon penetration power vs surface resistance, exit found by reverse cast.
			var resist: float = BallisticsManager.resistance_of(collider, 10.0)
			if st.pen_power > resist and collider is CollisionObject3D:
				var exit_hit: Dictionary = BallisticsManager.find_exit(space, pt, dir, (collider as CollisionObject3D).get_rid(), HitboxRig.BULLET_MASK, 0.6)
				if not exit_hit.is_empty():
					var exit_pt: Vector3 = exit_hit["position"]
					var exit_nrm: Vector3 = exit_hit.get("normal", dir)
					FX.surface_impact(get_parent(), exit_pt, exit_nrm, surf)
					st.pen_power -= resist
					st.wallbangs += 1
					dmg_now *= BallisticsManager.WALLBANG_DAMAGE_MULT
					from = exit_pt + dir * 0.005
					continue
			var penetrable := bool(hb_info.get("penetrable", false))
			if penetrable and pierces_left > 1 and collider is CollisionObject3D:
				exclude.append((collider as CollisionObject3D).get_rid())
				pierces_left -= 1
				dmg_now *= 0.82
				from = pt + dir * 0.03
				continue
			break
	st.pierces_left = pierces_left
	st.dmg_now = dmg_now
	st.traveled += seg_from.distance_to(to_pt)
	return not reached_end


# Volt Cannon: arcs from the first target to nearby zombies.
func _chain_lightning(first: ZombieEnemy, jumps: int, dmg: float) -> void:
	var hit_set := {first: true}
	var cur: Node3D = first
	for i in range(jumps):
		var best: ZombieEnemy = null
		var best_d := 7.0
		for node in get_tree().get_nodes_in_group("enemies"):
			var z := node as ZombieEnemy
			if z and not z.is_dead and not hit_set.has(z):
				var d := z.global_position.distance_to(cur.global_position)
				if d < best_d:
					best_d = d
					best = z
		if best == null:
			break
		hit_set[best] = true
		var a := cur.global_position + Vector3(0, 1.2, 0)
		var b := best.global_position + Vector3(0, 1.2, 0)
		_spawn_bullet_tracer(a, b, Color(0.45, 0.85, 1.0), 0.025)
		var res := best.take_damage(dmg, b, true, "electric")
		best.apply_stun(1.2)
		if res["killed"]:
			_on_enemy_killed_by_player(best, false)
		cur = best
		dmg *= 0.85
	_spawn_aoe_ring(first.global_position, 2.5, Color(0.4, 0.85, 1.0))


func _volt_burst(pt: Vector3, dmg: float, radius: float = 3.2) -> void:
	_spawn_aoe_ring(pt, radius, Color(0.4, 0.85, 1.0))
	for node in get_tree().get_nodes_in_group("enemies"):
		var z := node as ZombieEnemy
		if z and not z.is_dead and z.global_position.distance_to(pt) < radius:
			var res := z.take_damage(dmg, z.global_position + Vector3(0, 1.0, 0), true, "electric")
			if res["killed"]:
				_on_enemy_killed_by_player(z, false)


func _trigger_explosive_payload(pt: Vector3, blast_dmg: float) -> void:
	_spawn_aoe_ring(pt, 3.2, Color(1.0, 0.52, 0.16))
	GameState.play_sfx("grenade_explode", -11.0, 1.55)
	for node in get_tree().get_nodes_in_group("enemies"):
		var z := node as ZombieEnemy
		if z and not z.is_dead and z.global_position.distance_to(pt) <= 3.2:
			var res := z.take_damage(blast_dmg, pt, true, "explosive")
			if res["killed"]:
				_on_enemy_killed_by_player(z, false)


# ---------------------------------------------------------------------------
# RELOAD & SWAP
# ---------------------------------------------------------------------------
func _start_reload() -> void:
	if is_reloading or is_monster_form or swap_state != 0:
		return
	var w_id := get_current_weapon_id()
	var w_cfg := get_weapon_cfg(w_id)
	if mag_ammo[w_id] >= w_cfg["mag_size"] or reserve_ammo[w_id] <= 0:
		return
	is_reloading = true
	is_ads = false
	reload_was_empty = int(mag_ammo[w_id]) == 0
	_mag_out_played = false
	_mag_in_played = false
	_bolt_rel_played = false
	var speed := dex_mult() * (1.35 if stim_timer > 0.0 else 1.0)
	if w_cfg["reload_type"] == "shell":
		reload_total = 0.3 / speed # bring the gun up to the loading port
	else:
		var empty_mult := 1.18 if int(mag_ammo[w_id]) == 0 else 1.0
		reload_total = float(w_cfg["reload_time"]) * empty_mult / speed
		GameState.play_foley("cloth", String(w_cfg.get("class", "rifle")), -6.0, clampf(speed, 0.8, 1.6))
	reload_timer = reload_total
	var r_clip := String(w_cfg.get("anim_reload_empty" if reload_was_empty else "anim_reload", ""))
	if r_clip != "":
		_play_gun_clip(r_clip, _gun_clip_speed(r_clip, reload_total))
	_emit_ammo()


func _reload_step() -> void:
	var w_id := get_current_weapon_id()
	var w_cfg := get_weapon_cfg(w_id)
	if w_cfg["reload_type"] == "shell":
		if int(mag_ammo[w_id]) < int(w_cfg["mag_size"]) and int(reserve_ammo[w_id]) > 0:
			mag_ammo[w_id] += 1
			reserve_ammo[w_id] -= 1
			GameState.play_foley("shell", String(w_cfg.get("class", "shotgun")), -3.0, randf_range(0.95, 1.05))
			recoil_kick.z -= 0.03
		if int(mag_ammo[w_id]) >= int(w_cfg["mag_size"]) or int(reserve_ammo[w_id]) <= 0:
			is_reloading = false
			if reload_was_empty:
				pump_t = 0.0
				pump_eject = false
		else:
			var speed := dex_mult() * (1.35 if stim_timer > 0.0 else 1.0)
			reload_total = float(w_cfg["reload_time"]) / speed
			reload_timer = reload_total
		_emit_ammo()
		return
	is_reloading = false
	var needed: int = int(w_cfg["mag_size"]) - int(mag_ammo[w_id])
	var take: int = mini(needed, int(reserve_ammo[w_id]))
	mag_ammo[w_id] += take
	reserve_ammo[w_id] -= take
	_emit_ammo()


func _begin_swap(new_slot: int) -> void:
	if new_slot == active_slot or new_slot < 0 or new_slot >= weapons_owned.size() or swap_state != 0:
		return
	pending_slot = new_slot
	swap_state = 1
	swap_dur = 0.16 / dex_mult()
	swap_timer = swap_dur
	is_reloading = false
	if is_instance_valid(_gun_anim):
		_gun_anim.stop()
	is_ads = false
	GameState.play_foley("cloth", String(get_weapon_cfg(get_current_weapon_id()).get("class", "rifle")), -5.0, 1.0)


# ---------------------------------------------------------------------------
# KNIFE & GRENADES
# ---------------------------------------------------------------------------
func _do_knife() -> void:
	knife_timer = 0.5 / dex_mult()
	is_reloading = false
	is_ads = false
	GameState.play_sfx("knife_swing", -2.0, randf_range(0.95, 1.1))

	knife_rig.visible = true
	knife_rig.position = Vector3(0.35, -0.2, -0.3)
	knife_rig.rotation = Vector3(deg_to_rad(-10), deg_to_rad(40), deg_to_rad(-70))
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(knife_rig, "position", Vector3(-0.2, -0.16, -0.42), 0.16).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(knife_rig, "rotation", Vector3(deg_to_rad(-20), deg_to_rad(-30), deg_to_rad(-100)), 0.16)

	if GameState.is_pvp():
		var best_c: Node3D = null
		var best_cd: float = 2.75
		var fwd_dir: Vector3 = -camera.global_transform.basis.z
		var eye_pos: Vector3 = camera.global_position
		for c in get_tree().get_nodes_in_group("pvp_combatants"):
			var n := c as Node3D
			if n == null or n == self or not is_instance_valid(n):
				continue
			if ("is_dead" in n and n.is_dead) or ("team_id" in n and int(n.team_id) == team_id):
				continue
			var center: Vector3 = n.global_position + Vector3(0.0, 1.25, 0.0)
			var delta_v: Vector3 = center - eye_pos
			var dist_v: float = delta_v.length()
			if dist_v <= best_cd and (dist_v < 0.8 or fwd_dir.dot(delta_v / dist_v) > 0.35):
				best_cd = dist_v
				best_c = n
		if best_c:
			var pvp_dir := get_tree().get_first_node_in_group("pvp_director")
			if pvp_dir:
				var tkey: String = pvp_dir.node_to_key(best_c)
				if tkey != "":
					var knife_dmg: float = 110.0 if GameState.pvp_mode == "gungame" else GameState.pvp_weapon_damage("knife")
					if Net.is_online() and _net_game():
						_net_game().request_pvp_hit(tkey, knife_dmg, false, "knife", global_position)
					else:
						pvp_dir.apply_pvp_hit("peer_%d" % Net.my_id(), tkey, knife_dmg, false, "knife", global_position)
					var killed_k: bool = bool(pvp_dir.roster.get(tkey, {}).get("dead", false))
					GameState.play_sfx("knife_hit", -1.0, randf_range(0.9, 1.1))
					add_camera_shake(0.12)
					hitmarker_triggered.emit(false, killed_k, false)
		return
	if GameState.is_horror_mode() and is_inside_tree():
		ZombieEnemy.broadcast_sound(get_tree(), global_position, 5.0, false, "knife")
	var target := _find_single_melee_target(2.6, 0.55)
	if target == null and is_inside_tree():
		# Allow knife to pop CarrionCrows or CarrionSporeSacs in HORROR mode
		var cam_pos := camera.global_position if camera else global_position + Vector3(0, 1.5, 0)
		var cam_fwd := -camera.global_transform.basis.z if camera else -global_transform.basis.z
		for hnode in get_tree().get_nodes_in_group("shootable_horror"):
			if hnode is Node3D and is_instance_valid(hnode) and hnode.has_method("take_bullet_hit"):
				var to_h := (hnode as Node3D).global_position - cam_pos
				var dist_h := to_h.length()
				if dist_h <= 2.9 and (dist_h < 0.7 or cam_fwd.dot(to_h / maxf(dist_h, 0.01)) > 0.45):
					var hres: Dictionary = hnode.take_bullet_hit(KNIFE_DAMAGE * dmg_mult(), (hnode as Node3D).global_position, self)
					GameState.play_sfx("knife_hit", -2.0, randf_range(0.95, 1.15))
					hitmarker_triggered.emit(false, bool(hres.get("killed", false)), false)
					return
	if target == null:
		# Lunge at a zombie a bit further away, like a classic knife lunge
		target = _find_single_melee_target(4.2, 0.8)
		if target:
			var to_t := target.global_position - global_position
			to_t.y = 0.0
			var d := to_t.normalized() * 10.0
			velocity.x = d.x
			velocity.z = d.z
	if target:
		var hit_pt := target.global_position + Vector3(0, 1.2 * target.model_scale, 0)
		var res := target.take_damage(KNIFE_DAMAGE * dmg_mult(), hit_pt, false, "melee")
		GameState.play_sfx("knife_hit", -1.0, randf_range(0.9, 1.1))
		add_camera_shake(0.12)
		if res["dealt"] > 0.0:
			GameState.add_points(10)
		if res["killed"]:
			GameState.add_points(70) # knife kill bonus
			_on_enemy_killed_by_player(target, false)
		hitmarker_triggered.emit(false, res["killed"], false)


func _throw_grenade() -> void:
	grenades -= 1
	grenade_cd = 0.7
	GameState.play_sfx("grenade_pin", -3.0, 1.0)
	grenade_anim_t = 0.0
	grenade_spawn_t = 0.2
	is_reloading = false


func _release_grenade() -> void:
	var g: RigidBody3D = FragGrenadeScript.new()
	if g.has_method("setup"):
		g.setup(equipped_lethal, self)
	else:
		g.thrower = self
	get_tree().current_scene.add_child(g)
	var fwd := -camera.global_transform.basis.z
	g.global_position = camera.global_position + fwd * 0.5 + camera.global_transform.basis.x * 0.15
	g.linear_velocity = fwd * 15.0 + Vector3.UP * 3.5 + Vector3(velocity.x, 0, velocity.z) * 0.5
	g.angular_velocity = Vector3(randf_range(-8, 8), randf_range(-8, 8), randf_range(-8, 8))
	recoil_kick.z += 0.05


func _use_tactical() -> void:
	tactical_count = maxi(0, tactical_count - 1)
	tactical_cd = 0.8
	if equipped_tactical == "stim":
		flashbang_t = 0.0
		concuss_t = 0.0
		stamina = 1.0
		stim_timer = maxf(stim_timer, 3.0)
		if GameState.is_pvp() and Net.is_online() and not Net.is_host() and _net_game():
			_ng.request_pvp_heal(55.0)
		elif GameState.is_pvp():
			var pvp_dir := get_tree().get_first_node_in_group("pvp_director")
			if pvp_dir and pvp_dir.has_method("apply_pvp_heal"):
				pvp_dir.apply_pvp_heal("peer_%d" % Net.my_id(), 55.0)
			else:
				hp = minf(max_hp, hp + 55.0)
		else:
			hp = minf(max_hp, hp + 55.0)
		hp_changed.emit(hp, max_hp, overshield)
		GameState.play_sfx("perk_drink", -2.0, 1.15)
		status_banner_requested.emit("STIM INJECTED  +55 HP · STATUS CLEARED", Color(0.32, 0.92, 0.58))
		return
	GameState.play_sfx("grenade_pin", -3.0, 1.15)
	grenade_anim_t = 0.0
	is_reloading = false
	var fwd := -camera.global_transform.basis.z
	var spawn_p := camera.global_position + fwd * 0.55 + camera.global_transform.basis.x * 0.14
	var throw_v := fwd * 16.0 + Vector3.UP * 3.0 + Vector3(velocity.x, 0, velocity.z) * 0.45
	if Net.is_online() and _net_game():
		_ng.broadcast_tactical(equipped_tactical, spawn_p, throw_v)
	var tg := TacticalGrenade.new()
	tg.setup(equipped_tactical, self, team_id if GameState.is_pvp() else -1)
	get_tree().current_scene.add_child(tg)
	tg.global_position = spawn_p
	tg.linear_velocity = throw_v
	tg.angular_velocity = Vector3(randf_range(-9, 9), randf_range(-9, 9), randf_range(-9, 9))
	recoil_kick.z += 0.04


func apply_flashbang(dur: float) -> void:
	var k := 0.35 if equipped_perk == "tactical_mask" else 1.0
	flashbang_t = maxf(flashbang_t, dur * k)


func apply_concussion(dur: float) -> void:
	var k := 0.35 if equipped_perk == "tactical_mask" else 1.0
	concuss_t = maxf(concuss_t, dur * k)


func has_flak_jacket() -> bool:
	return equipped_perk == "flak_jacket"


func on_scavenger_resupply() -> void:
	if equipped_perk != "scavenger":
		return
	var w_id := get_current_weapon_id()
	var cfg := get_weapon_cfg(w_id)
	reserve_ammo[w_id] = mini(int(cfg["reserve_max"]), int(reserve_ammo.get(w_id, 0)) + maxi(1, ceili(float(cfg["mag_size"]) * 0.5)))
	_scav_kills += 1
	if _scav_kills % 2 == 0:
		grenades = mini(MAX_GRENADES, grenades + 1)
		tactical_count = mini(2, tactical_count + 1)
	_emit_ammo()


func add_grenades(n: int) -> void:
	grenades = mini(MAX_GRENADES, grenades + n)


# ---------------------------------------------------------------------------
# HERO SKILLS
# ---------------------------------------------------------------------------
func _trigger_skill_q() -> void:
	match char_id:
		"ravager":
			if human_lunge_cd <= 0.0:
				human_lunge_cd = 6.5
				_perform_human_feral_slash()
		"alchemist":
			_fire_pain_drug_dart()
		"warden":
			if tesla_cd <= 0.0:
				tesla_cd = tesla_cd_max
				_fire_tesla_charge()


func _trigger_skill_f() -> void:
	match char_id:
		"ravager":
			if not is_monster_form and monster_cd <= 0.0:
				_enter_monster_form()
		"alchemist":
			if stim_cd <= 0.0:
				stim_cd = stim_cd_max
				stim_timer = 10.0
				hp = max_hp
				overshield = 50.0
				pain_drug_charges = mini(pain_drug_max, pain_drug_charges + 1)
				hp_changed.emit(hp, max_hp, overshield)
				GameState.play_sfx("pain_drug", 0.0, 1.25)
				status_banner_requested.emit("ADRENALINE STIM ACTIVE! FULL HP +50 SHIELD & +1 PAIN DRUG!", Color(0.16, 0.96, 0.80))
		"warden":
			if pap_cd <= 0.0:
				pap_cd = pap_cd_max
				pap_timer = 12.0
				is_reloading = false
				var w_id := get_current_weapon_id()
				mag_ammo[w_id] = get_weapon_cfg(w_id)["mag_size"]
				_emit_ammo()
				GameState.play_sfx("buy_ching", 0.0, 0.85)
				status_banner_requested.emit("ARC OVERCHARGE! 2.2x PLASMA DMG & INFINITE CLIP (12s)!", Color(0.92, 0.38, 1.0))


# --- VIKTOR: MONSTER TRANSFORMATION & 2 MONSTER SKILLS ---
func _enter_monster_form() -> void:
	is_monster_form = true
	is_reloading = false
	is_ads = false
	is_sprinting = false
	_set_tac(false)
	is_crouch_sprinting = false
	is_sliding = false
	is_crouching = false
	is_prone = false
	is_diving = false
	monster_timer = monster_duration
	monster_cd = monster_cd_max
	gun_rig.visible = false
	knife_rig.visible = false
	monster_claw_rig.visible = true
	add_camera_shake(0.35)
	GameState.play_sfx("monster_roar", 1.5, 0.95)
	status_banner_requested.emit("RAVAGER MONSTER UNLEASHED! [LMB] 1-TARGET 480 DMG | [RMB / Q] AOE STUN (1s + 0.2s PER ENEMY)", Color(1.0, 0.25, 0.14))


func _exit_monster_form() -> void:
	is_monster_form = false
	monster_claw_rig.visible = false
	gun_rig.visible = true
	status_banner_requested.emit("HUMAN FORM RESTORED — BEAST BLOOD RECHARGES IN 60s", Color(0.85, 0.65, 0.55))


func _perform_monster_rend() -> void:
	monster_rend_cd = 0.52
	GameState.play_sfx("monster_rend", 0.5, randf_range(0.92, 1.08))

	if claw_arm_l and claw_arm_r:
		var use_right := (int(Time.get_ticks_msec() / 100) % 2 == 0)
		var arm := claw_arm_r if use_right else claw_arm_l
		var tw := create_tween()
		tw.tween_property(arm, "position:z", -0.34, 0.09)
		tw.parallel().tween_property(arm, "rotation:x", deg_to_rad(-32.0), 0.09)
		tw.tween_property(arm, "position:z", 0.0, 0.18)
		tw.parallel().tween_property(arm, "rotation:x", 0.0, 0.18)

	var fwd := -transform.basis.z
	velocity.x += fwd.x * 5.2
	velocity.z += fwd.z * 5.2

	var best_enemy: ZombieEnemy = _find_single_melee_target(5.0, 0.42)
	if best_enemy:
		var hit_pt := best_enemy.global_position + Vector3(0, 1.25, 0)
		var res := best_enemy.take_damage(480.0 * dmg_mult(), hit_pt, true, "melee")
		_spawn_slash_burst(hit_pt, Color(1.0, 0.16, 0.10))
		hp = minf(max_hp, hp + 12.0)
		hp_changed.emit(hp, max_hp, overshield)
		GameState.add_points(20)
		if res["killed"]:
			_on_enemy_killed_by_player(best_enemy, false)
		hitmarker_triggered.emit(true, res["killed"], true)


func _perform_monster_seismic_slam() -> void:
	monster_slam_cd = monster_slam_cd_max
	GameState.play_sfx("monster_slam", 1.5, 1.0)
	add_camera_shake(0.50)

	if claw_arm_l and claw_arm_r:
		var tw := create_tween()
		tw.set_parallel(true)
		tw.tween_property(claw_arm_l, "rotation:x", deg_to_rad(-48.0), 0.12)
		tw.tween_property(claw_arm_r, "rotation:x", deg_to_rad(-48.0), 0.12)
		tw.chain().set_parallel(true)
		tw.tween_property(claw_arm_l, "rotation:x", 0.0, 0.25)
		tw.tween_property(claw_arm_r, "rotation:x", 0.0, 0.25)

	_spawn_aoe_ring(global_position, 8.0, Color(1.0, 0.65, 0.12))

	var caught: Array[ZombieEnemy] = []
	var any_kill := false
	for node in get_tree().get_nodes_in_group("enemies"):
		var z_node := node as ZombieEnemy
		if z_node and not z_node.is_dead and global_position.distance_to(z_node.global_position) <= 8.0:
			var res: Dictionary = z_node.take_damage(35.0 * dmg_mult(), z_node.global_position + Vector3(0, 1.0, 0), true)
			if res["killed"]:
				any_kill = true
				_on_enemy_killed_by_player(z_node, false)
			elif not z_node.is_boss:
				caught.append(z_node)
	# Stun grows with the crowd: 1 s base + 0.2 s for each enemy stunned
	var stun := 1.0 + 0.2 * float(caught.size())
	for z_node in caught:
		z_node.apply_stun(stun)

	if not caught.is_empty() or any_kill:
		GameState.add_points(caught.size() * 15)
		hitmarker_triggered.emit(false, any_kill, true)
	if not caught.is_empty():
		status_banner_requested.emit("SEISMIC SLAM! %d STUNNED FOR %.1f s" % [caught.size(), stun], Color(1.0, 0.78, 0.18))


func _perform_human_feral_slash() -> void:
	GameState.play_sfx("monster_rend", -1.0, 1.15)
	recoil_kick.z -= 0.12
	var target := _find_single_melee_target(4.2, 0.45)
	if target:
		var res := target.take_damage(175.0 * dmg_mult(), target.global_position + Vector3(0, 1.2, 0), true)
		_spawn_slash_burst(target.global_position + Vector3(0, 1.2, 0), Color(1.0, 0.25, 0.15))
		if res["killed"]:
			_on_enemy_killed_by_player(target, false)
		hitmarker_triggered.emit(true, res["killed"], true)


func _find_single_melee_target(max_dist: float, min_dot: float) -> ZombieEnemy:
	var cam_pos := camera.global_position
	var cam_fwd := -camera.global_transform.basis.z
	var best: ZombieEnemy = null
	var best_score := -999.0
	for node in get_tree().get_nodes_in_group("enemies"):
		var z_node := node as ZombieEnemy
		if z_node and not z_node.is_dead:
			var center: Vector3 = z_node.global_position + Vector3(0, 1.1 * z_node.model_scale, 0)
			var to_e := center - cam_pos
			var dist := to_e.length()
			if dist <= max_dist:
				var d_dot := cam_fwd.dot(to_e.normalized())
				if d_dot >= min_dot:
					var score := d_dot * 4.0 - dist * 0.35 + (0.6 if z_node.is_boss else 0.0)
					if score > best_score:
						best_score = score
						best = z_node
	return best


# --- DR. ELENA VANCE: PAIN DRUG DART FOR ROUND BOSSES ---
func _fire_pain_drug_dart() -> void:
	if pain_drug_charges <= 0:
		status_banner_requested.emit("SYNTHESIZING PAIN DRUG... (%ds)" % ceili(pain_drug_synth_time - pain_drug_synth_progress), Color(0.95, 0.45, 0.35))
		return

	pain_drug_charges -= 1
	GameState.play_sfx("pain_drug", 0.5, 1.0)
	recoil_kick.z += 0.06

	var origin := camera.global_position
	var fwd := -camera.global_transform.basis.z
	var end_pt := origin + fwd * 52.0

	var hit_boss: ZombieEnemy = null
	var best_dot := 0.94
	for node in get_tree().get_nodes_in_group("enemies"):
		var z_node := node as ZombieEnemy
		if z_node and not z_node.is_dead and z_node.is_boss:
			var b_center: Vector3 = z_node.global_position + Vector3(0, 1.35 * z_node.model_scale, 0)
			var to_b := b_center - origin
			if to_b.length() <= 52.0:
				var d := fwd.dot(to_b.normalized())
				if d > best_dot:
					best_dot = d
					hit_boss = z_node

	if hit_boss:
		end_pt = hit_boss.global_position + Vector3(0, 1.35 * hit_boss.model_scale, 0)
		hit_boss.apply_pain_drug(12.0)
		hit_boss.take_damage(85.0, end_pt, true)
		_spawn_aoe_ring(hit_boss.global_position, 3.2, Color(0.14, 0.98, 0.82))
		hitmarker_triggered.emit(true, false, true)
		GameState.add_points(75)
		status_banner_requested.emit(
			"PAIN DRUG GIVEN TO %s! (-55%% ATK | -45%% SPD | +60%% VULN - 12s)" % hit_boss.display_name,
			Color(0.15, 0.98, 0.82)
		)
	else:
		var space := get_world_3d().direct_space_state
		var q := PhysicsRayQueryParameters3D.create(origin, end_pt, 1 | 4)
		q.exclude = [get_rid()]
		var hit := space.intersect_ray(q)
		if not hit.is_empty():
			end_pt = hit["position"]
			_spawn_aoe_ring(end_pt, 4.2, Color(0.14, 0.98, 0.82))
			var affected := 0
			for node in get_tree().get_nodes_in_group("enemies"):
				var z_node := node as ZombieEnemy
				if z_node and not z_node.is_dead:
					if z_node.global_position.distance_to(end_pt) <= 4.5:
						z_node.apply_pain_drug(12.0 if z_node.is_boss else 7.5)
						z_node.take_damage(65.0, end_pt, true)
						affected += 1
			if affected > 0:
				hitmarker_triggered.emit(false, false, true)
				status_banner_requested.emit("NOCICEPT-X SEDATIVE CLOUD HIT %d TARGETS!" % affected, Color(0.15, 0.98, 0.82))

	_spawn_bullet_tracer(aim_ctrl.get_muzzle_transform().origin, end_pt, Color(0.14, 1.0, 0.82), 0.014)


# --- SGT. MARCUS COLE: TESLA CONCUSSION CHARGE ---
func _fire_tesla_charge() -> void:
	GameState.play_sfx("monster_slam", -1.0, 1.45)
	var origin := camera.global_position
	var fwd := -camera.global_transform.basis.z
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(origin, origin + fwd * 36.0, 1 | 4)
	q.exclude = [get_rid()]
	var hit := space.intersect_ray(q)
	var blast_pt := origin + fwd * 14.0
	if not hit.is_empty():
		blast_pt = hit["position"]

	_spawn_bullet_tracer(aim_ctrl.get_muzzle_transform().origin, blast_pt, Color(0.35, 0.82, 1.0), 0.02)
	_spawn_aoe_ring(blast_pt, 6.0, Color(0.35, 0.82, 1.0))

	var hit_cnt := 0
	var any_kill := false
	for node in get_tree().get_nodes_in_group("enemies"):
		var z_node := node as ZombieEnemy
		if z_node and not z_node.is_dead:
			if z_node.global_position.distance_to(blast_pt) <= 6.2:
				var res: Dictionary = z_node.take_damage(150.0 * dmg_mult(), z_node.global_position + Vector3(0, 1.1, 0), true, "electric")
				z_node.apply_stun(1.0 if z_node.is_boss else 2.5, true)
				hit_cnt += 1
				if res["killed"]:
					any_kill = true
					_on_enemy_killed_by_player(z_node, false)
	if hit_cnt > 0:
		hitmarker_triggered.emit(false, any_kill, true)
		status_banner_requested.emit("TESLA ARC SHOCKED %d HOSTILES!" % hit_cnt, Color(0.42, 0.85, 1.0))


# ---------------------------------------------------------------------------
# DAMAGE, REWARDS & LOADOUT
# ---------------------------------------------------------------------------
func _on_enemy_killed_by_player(z: ZombieEnemy, was_headshot: bool) -> void:
	var pts := z.point_reward + ((120 if GameState.round_event == "dead_fog" else 40) if was_headshot else 0)
	if GameState.is_overdrive():
		pts = int(round(float(pts) * (1.0 + 0.10 * float(od_rank_index()) + 0.25 * float(od_mut_stacks("magnet_core")))))
	GameState.add_points(pts)
	enemy_killed.emit(z, was_headshot)
	GameState.total_kills += 1
	var now := Time.get_ticks_msec() / 1000.0
	_streak = _streak + 1 if now - _streak_t < 1.6 else 1
	_streak_t = now
	if _streak >= 2:
		GameState.add_points(25 * (_streak - 1))
		kill_streak.emit(_streak)
	if GameState.is_overdrive():
		od_combo += 1
		od_combo_max_t = GameState.diff("combo_window") + 1.0 * float(od_mut_stacks("magnet_core"))
		od_combo_t = od_combo_max_t
		if od_combo >= 25:
			if od_overdrive_t <= 0.0:
				GameState.play_sfx("level_up", -1.5, 1.18)
				status_banner_requested.emit("★ OVERDRIVE ENGAGED — BOTTOMLESS MAG & ARC ROUNDS! ★", Color(1.0, 0.86, 0.22))
			od_overdrive_t = 10.0
		var heal_amt := (4.0 if _od_has_mutator("vamp_surge") else 0.0) + 5.0 * float(od_mut_stacks("vampiric"))
		var sh_amt := 3.0 if _od_has_mutator("vamp_surge") else 0.0
		if heal_amt > 0.0 or sh_amt > 0.0:
			hp = minf(max_hp, hp + heal_amt)
			overshield = minf(100.0, overshield + sh_amt)
			hp_changed.emit(hp, max_hp, overshield)
		if _od_has_mutator("pinata") and not _in_pinata and z != null and is_instance_valid(z):
			_in_pinata = true
			_volt_burst(z.global_position + Vector3(0.0, 0.9, 0.0), 55.0 * dmg_mult())
			_in_pinata = false
		var od_dir := _od()
		if od_dir != null and od_dir.has_method("notify_enemy_killed") and z != null and is_instance_valid(z):
			od_dir.notify_enemy_killed(z.global_position, self)
	if z.is_boss:
		hit_stop(0.14, 0.1)
	elif was_headshot and _last_shot_heavy and now - _last_hit_stop > 2.0:
		_last_hit_stop = now
		hit_stop(0.04, 0.3)
	if has_perk("vampire") and not is_dead and not is_downed:
		hp = minf(max_hp, hp + 4.0)
		hp_changed.emit(hp, max_hp, overshield)
	if was_headshot:
		GameState.headshots += 1
		GameState.play_sfx("headshot_crunch", -1.5, randf_range(0.92, 1.08))
		GameState.play_sfx("skull_shatter", -5.0, randf_range(0.90, 1.10))
	if char_id == "alchemist" and pain_drug_charges < pain_drug_max:
		pain_drug_synth_progress += 1.6
	on_scavenger_resupply()


func take_damage(amount: float, _from_pos: Vector3 = Vector3.ZERO) -> void:
	if is_dead or is_downed or revive_invuln > 0.0:
		return
	if bodycam_rig != null:
		bodycam_rig.add_suppression(clampf(amount / 40.0, 0.15, 0.8))
	if GameState.is_pvp():
		var pvp_dir := get_tree().get_first_node_in_group("pvp_director")
		if pvp_dir != null:
			var my_key := "peer_%d" % Net.my_id()
			if Net.is_online() and not Net.is_host():
				if _net_game():
					_ng.request_pvp_hit(my_key, amount, false, "hazard", _from_pos, my_key)
				return
			elif pvp_dir.has_method("apply_pvp_hit"):
				pvp_dir.apply_pvp_hit(my_key, my_key, amount, false, "hazard", _from_pos)
				return
	var dmg := amount * (1.0 - minf(0.6, 0.025 * stat_eff("endurance")))
	if is_monster_form:
		dmg *= 0.60
	if stim_timer > 0.0:
		dmg *= 0.65
	if has_perk("kevlar"):
		dmg *= 0.85
	if _od_has_mutator("glass_cannon"):
		dmg *= 1.25

	regen_delay_timer = maxf(1.2, 3.8 - 0.22 * stat_eff("vitality"))
	add_camera_shake(0.20)
	hurt_roll = randf_range(-1.0, 1.0) * deg_to_rad(4.5)
	_flash_hit_flicker = 0.32
	damaged.emit(_from_pos)
	if _hurt_sfx_cd <= 0.0:
		_hurt_sfx_cd = 0.6
		GameState.play_sfx("player_hurt", -3.0, randf_range(0.9, 1.1))

	if overshield > 0.0:
		var absorbed := minf(overshield, dmg)
		overshield -= absorbed
		dmg -= absorbed

	hp = maxf(0.0, hp - dmg)
	var ph_stacks := od_mut_stacks("phoenix_core")
	if ph_stacks > 0 and _phoenix_cd <= 0.0 and hp <= max_hp * 0.40:
		_phoenix_cd = 18.0
		hp = maxf(hp, max_hp * 0.28)
		overshield = minf(100.0, overshield + 40.0 * float(ph_stacks))
		_volt_burst(global_position + Vector3(0.0, 0.8, 0.0), 140.0 * dmg_mult(), 5.5)
		GameState.play_sfx("electrocute", -2.0, 1.15)
		status_banner_requested.emit("PHOENIX CORE ERUPTED — EMERGENCY SHIELD!", Color(1.0, 0.62, 0.18))
	if hp <= 0.0 and has_perk("laststand") and last_stand_cd <= 0.0:
		hp = 1.0
		revive_invuln = 3.0
		last_stand_cd = 120.0
		status_banner_requested.emit("LAST STAND!  3s INVULNERABLE", Color(1.0, 0.82, 0.3))
		GameState.play_sfx("level_up", 0.0, 0.7)
	hp_changed.emit(hp, max_hp, overshield)

	if hp <= 0.0:
		if GameState.is_pvp():
			die()
		elif revives > 0:
			_go_down(true)
		elif Net.is_online() and _net_game() and _net_game().any_teammate_standing():
			_go_down(false)
		else:
			die()


func apply_pvp_damage(amount: float, from_pos: Vector3, fatal: bool) -> void:
	if is_dead:
		return
	if not fatal and revive_invuln > 0.0:
		return
	regen_delay_timer = 3.2
	add_camera_shake(0.18)
	hurt_roll = randf_range(-1.0, 1.0) * deg_to_rad(4.0)
	_flash_hit_flicker = 0.28
	damaged.emit(from_pos)
	if _hurt_sfx_cd <= 0.0:
		_hurt_sfx_cd = 0.5
		GameState.play_sfx("player_hurt", -3.0, randf_range(0.9, 1.1))
	hp = 0.0 if fatal else maxf(1.0, hp - amount)
	hp_changed.emit(hp, max_hp, overshield)
	if fatal or hp <= 0.0:
		die()


# Climb the ladder into the chopper and ride out with it.
func extract_to(heli: Node3D) -> void:
	extracted = true
	revive_invuln = 9999.0
	is_ads = false
	is_downed = false
	gun_rig.visible = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_extract_node = heli
	var dest := heli.global_position + Vector3(0, 0.6, 0) if heli else global_position + Vector3(0, 4.0, 0)
	var tw := create_tween()
	tw.tween_property(self, "global_position", dest, 2.0).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tw.parallel().tween_property(head_pivot, "rotation:x", deg_to_rad(-25.0), 2.0)
	tw.tween_callback(func():
		if is_instance_valid(heli):
			heli.set_meta("riding", true)
	)


func die() -> void:
	if is_dead:
		return
	is_dead = true
	is_downed = false
	self_reviving = false
	_head_rest_y = head_pivot.position.y
	if GameState.is_pvp():
		collision_layer = 0
		HitboxRig.set_enabled(_hurtboxes, false)
		gun_rig.visible = false
		knife_rig.visible = false
		GameState.pvp_kills_life = 0
	else:
		var ng := _net_game()
		if Net.is_online() and ng and not ng.game_over:
			collision_layer = 0 # spectating: zombies and bullets ignore the body
			HitboxRig.set_enabled(_hurtboxes, false)
		else:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_play_death_camera()
	player_died.emit()


func _go_down(self_revive: bool = true) -> void:
	if self_revive:
		revives -= 1
	self_reviving = self_revive
	is_downed = true
	GameState.downs += 1
	downed_timer = DOWNED_TIME
	bleedout_timer = BLEEDOUT_TIME
	if is_monster_form:
		_exit_monster_form()
	is_sprinting = false
	_set_tac(false)
	is_crouch_sprinting = false
	is_sliding = false
	is_crouching = false
	is_prone = false
	is_diving = false
	hp = 0.0
	add_camera_shake(0.5)
	hurt_roll = deg_to_rad(18.0)
	GameState.play_sfx("player_downed", 0.0, 1.0)
	if self_revive:
		status_banner_requested.emit("DOWNED! HOLD ON — SECOND WIND IN %ds" % int(DOWNED_TIME), Color(1.0, 0.3, 0.25))
	else:
		status_banner_requested.emit("DOWNED! KEEP SHOOTING — A TEAMMATE CAN REVIVE YOU", Color(1.0, 0.3, 0.25))
	downed_changed.emit(true)
	hp_changed.emit(hp, max_hp, overshield)


func _second_wind_revive() -> void:
	is_downed = false
	self_reviving = false
	hp = max_hp * 0.6
	revive_invuln = 2.5
	regen_delay_timer = 0.0
	GameState.play_sfx("second_wind", 0.0, 1.0)
	# A shockwave throws back and stuns everything close by
	for node in get_tree().get_nodes_in_group("enemies"):
		var z := node as ZombieEnemy
		if z == null or z.is_dead:
			continue
		var off := z.global_position - global_position
		off.y = 0.0
		if off.length() < 5.5:
			if not z.is_boss:
				z.apply_stun(1.6)
			z.velocity += off.normalized() * (7.0 if not z.is_boss else 2.0)
	_spawn_aoe_ring(global_position, 5.5, Color(0.35, 1.0, 0.6))
	add_camera_shake(0.4)
	status_banner_requested.emit("SECOND WIND! BACK ON YOUR FEET", Color(0.35, 1.0, 0.6))
	downed_changed.emit(false)
	hp_changed.emit(hp, max_hp, overshield)
	stats_changed.emit()


func has_weapon_mod(w_id: String, mod_id: String) -> bool:
	return (weapon_mods.get(w_id, []) as Array).has(mod_id)


func grant_or_refill_weapon(w_id: String, mods: Array = []) -> void:
	if weapons_owned.has(w_id):
		if not mods.is_empty():
			weapon_mods[w_id] = mods.duplicate()
		var cfg := get_weapon_cfg(w_id)
		mag_ammo[w_id] = cfg["mag_size"]
		reserve_ammo[w_id] = cfg["reserve_max"]
		active_slot = weapons_owned.find(w_id)
	else:
		if weapons_owned.size() < 2:
			weapons_owned.append(w_id)
			active_slot = weapons_owned.size() - 1
		else:
			var dropped: String = weapons_owned[active_slot]
			upgraded.erase(dropped)
			weapon_mods.erase(dropped)
			weapons_owned[active_slot] = w_id
		if not mods.is_empty():
			weapon_mods[w_id] = mods.duplicate()
		else:
			weapon_mods.erase(w_id)
		var cfg2 := get_weapon_cfg(w_id)
		mag_ammo[w_id] = cfg2["mag_size"]
		reserve_ammo[w_id] = cfg2["reserve_max"]
	is_reloading = false
	swap_state = 2
	swap_dur = 0.3 / dex_mult()
	swap_timer = swap_dur
	_equip_weapon_model(get_current_weapon_id())
	_emit_ammo()


func refill_all_ammo() -> void:
	for w_id in weapons_owned:
		var cfg := get_weapon_cfg(w_id)
		mag_ammo[w_id] = cfg["mag_size"]
		reserve_ammo[w_id] = cfg["reserve_max"]
	is_reloading = false
	grenades = MAX_GRENADES
	_emit_ammo()
	status_banner_requested.emit("MAX AMMO! ALL WEAPONS & GRENADES REFILLED!", Color(1.0, 0.85, 0.25))


func grant_blitz_weapon_boost() -> String:
	var w_id := get_current_weapon_id()
	var cur_mods: Array = (weapon_mods.get(w_id, []) as Array).duplicate()
	var pool: Array[String] = []
	var w_cls: String = String(GameState.WEAPONS.get(w_id, {}).get("class", ""))
	for k in GameState.WEAPON_ATTACHMENTS.keys():
		var ks := String(k)
		if cur_mods.has(ks):
			continue
		if (w_cls == "wonder" or w_id == "volt") and (ks == "suppressor" or ks == "overpressured"):
			continue
		if w_id == "revolver" and ks == "suppressor":
			continue
		pool.append(ks)
	if cur_mods.size() < 3 and not pool.is_empty():
		var picked: String = pool[randi() % pool.size()]
		cur_mods.append(picked)
		weapon_mods[w_id] = cur_mods
		var cfg := get_weapon_cfg(w_id)
		mag_ammo[w_id] = cfg["mag_size"]
		reserve_ammo[w_id] = cfg["reserve_max"]
		_emit_ammo()
		return "+%s MOD" % String(GameState.WEAPON_ATTACHMENTS[picked]["tag"])
	if not upgraded.has(w_id):
		upgraded[w_id] = true
		var cfg2 := get_weapon_cfg(w_id)
		mag_ammo[w_id] = cfg2["mag_size"]
		reserve_ammo[w_id] = cfg2["reserve_max"]
		_equip_weapon_model(w_id)
		_emit_ammo()
		return "%s FORGED MK-II" % String(GameState.WEAPONS.get(w_id, {}).get("name", w_id)).to_upper()
	GameState.points += 500
	GameState.points_changed.emit(GameState.points, 500)
	return "+500 BONUS PTS"


# Returns the weapon's stats with Mystery Crate attachments and any forge upgrade applied.
func get_weapon_cfg(w_id: String) -> Dictionary:
	var base: Dictionary = GameState.WEAPONS[w_id]
	var mods: Array = weapon_mods.get(w_id, [])
	var is_cur := (w_id == get_current_weapon_id())
	if not upgraded.has(w_id) and mag_lv == 0 and reserve_lv == 0 and mods.is_empty() and not (is_cur and _computed_ads_valid):
		return base
	var cfg := base.duplicate()
	var dmg_k := 1.0
	var spr_k := 1.0
	var ads_spr_k := 1.0
	var rec_k := 1.0
	var rel_k := 1.0
	var rng_k := 1.0
	var mod_mag_k := 1.0
	var muz_k := 1.0
	var stag_k := 1.0
	var ads_sp_k := 1.0
	for m in mods:
		var m_id := String(m)
		var info: Dictionary = GameState.WEAPON_ATTACHMENTS.get(m_id, {})
		if info.is_empty():
			continue
		dmg_k *= float(info.get("dmg", 1.0))
		spr_k *= float(info.get("spread", 1.0))
		ads_spr_k *= float(info.get("spread", 1.0))
		rec_k *= float(info.get("recoil", 1.0))
		rel_k *= float(info.get("reload", 1.0))
		rng_k *= float(info.get("range", 1.0))
		mod_mag_k *= float(info.get("mag", 1.0))
		muz_k *= float(info.get("muzzle", 1.0))
		ads_sp_k *= float(info.get("ads_speed", 1.0))
		stag_k = maxf(stag_k, float(info.get("stagger", 1.0)))
		if info.has("sfx"):
			cfg["sfx"] = info["sfx"]
		if bool(info.get("laser", false)):
			cfg["has_laser"] = true
	cfg["attachments"] = mods
	cfg["camo"] = String(weapon_camos.get(w_id, "factory"))
	if bool(base.get("suppressed", false)) or ("suppressor" in mods):
		cfg["suppressed"] = true
	if muz_k < 0.99:
		cfg["muzzle_scale"] = muz_k
	if stag_k > 1.01:
		cfg["stagger_mult"] = stag_k
	cfg["damage"] = float(base["damage"]) * dmg_k
	cfg["spread_deg"] = float(base["spread_deg"]) * spr_k
	cfg["ads_spread_deg"] = float(base["ads_spread_deg"]) * ads_spr_k
	cfg["recoil_pitch"] = float(base["recoil_pitch"]) * rec_k
	cfg["recoil_yaw"] = float(base["recoil_yaw"]) * rec_k
	cfg["reload_time"] = float(base["reload_time"]) * rel_k
	cfg["ads_time"] = clampf(float(base.get("ads_time", 0.20)) * 1.28, 0.18, 0.46) / maxf(0.5, ads_sp_k)
	cfg["range"] = float(base["range"]) * rng_k
	if is_cur and _computed_ads_valid:
		cfg["ads_pos"] = _computed_ads_pos
	var style_d: Dictionary = base.get("style", {})
	var opt_id := String(style_d.get("optic", ""))
	if "red_dot" in mods and opt_id == "":
		opt_id = "red_dot"
	if opt_id == "acog":
		cfg["ads_fov"] = minf(float(base.get("ads_fov", 56.0)), 40.0)
	elif opt_id in ["red_dot", "holo", "volt_holo"]:
		cfg["ads_fov"] = minf(float(base.get("ads_fov", 60.0)), 56.0)

	var mk := 1.5 if upgraded.has(w_id) else 1.0
	var rk := 2.0 if upgraded.has(w_id) else 1.0
	# Supply Depot ammo upgrades: each level adds +50% of the base size
	cfg["mag_size"] = int(ceil(float(base["mag_size"]) * mod_mag_k * mk * (1.0 + 0.5 * float(mag_lv))))
	cfg["reserve_max"] = int(ceil(float(base["reserve_max"]) * rk * (1.0 + 0.5 * float(reserve_lv))))
	var tag_str := GameState.format_attachment_tags(mods)
	var disp_name: String = String(base["name"])
	if tag_str != "":
		disp_name = "%s %s" % [disp_name, tag_str]
	cfg["name"] = disp_name
	if not upgraded.has(w_id):
		return cfg
	cfg["name"] = "%s  MK-II" % disp_name
	cfg["damage"] = float(cfg["damage"]) * 2.1
	cfg["reload_time"] = float(cfg["reload_time"]) * 0.85
	cfg["penetration"] = int(base.get("penetration", 0)) + 1
	return cfg


func can_upgrade_weapon() -> bool:
	return not is_monster_form and not upgraded.has(get_current_weapon_id())


func upgrade_current_weapon() -> void:
	var w_id := get_current_weapon_id()
	upgraded[w_id] = true
	var cfg := get_weapon_cfg(w_id)
	mag_ammo[w_id] = cfg["mag_size"]
	reserve_ammo[w_id] = cfg["reserve_max"]
	is_reloading = false
	_equip_weapon_model(w_id)
	_emit_ammo()
	add_camera_shake(0.25)
	status_banner_requested.emit("FORGED: %s! 2.1x DAMAGE, BIGGER MAGS, EXTRA PIERCE" % cfg["name"], Color(0.78, 0.45, 1.0))


func get_current_weapon_id() -> String:
	if pvp_knife_only:
		return "knife"
	return weapons_owned[clampi(active_slot, 0, weapons_owned.size() - 1)]


func _equip_weapon_model(w_id: String) -> void:
	if is_instance_valid(fp_arms):
		fp_arms.detach_weapon()
	if is_instance_valid(gun_model):
		gun_model.get_parent().remove_child(gun_model)
		gun_model.queue_free()
		gun_model = null
	_gun_anim = null
	_computed_ads_valid = false
	var cfg := get_weapon_cfg(w_id)
	var path: String = cfg["model"]
	var built := WeaponRigBuilder.instantiate_weapon(path)
	if built != null:
		gun_model = built
		_vm_model_root.add_child(gun_model)
		_cache_gun_animation()
		vm_parts.clear()
		for pn in VM_PARTS:
			var names: Array = VM_PART_ALIASES.get(pn, [pn])
			for cand in names:
				var n := gun_model.find_child(cand, true, false) as Node3D
				if n:
					vm_parts[pn] = {"node": n, "pos": n.position, "rot": n.rotation}
					break
		_part_flip = Vector3.ONE
		if gun_model.get_node_or_null("ArsenalOrient") != null or gun_model.name == "ArsenalWeapon":
			_part_flip = Vector3(-1.0, 1.0, -1.0)
		_setup_gun_action(w_id, cfg)
		_gun_model_base_pos = gun_model.position
		_mag_to_arm_parent = Transform3D.IDENTITY
		if vm_parts.has("ArmL") and vm_parts.has("MagPivot"):
			var arm_p := (vm_parts["ArmL"]["node"] as Node3D).get_parent() as Node3D
			var mag_p := (vm_parts["MagPivot"]["node"] as Node3D).get_parent() as Node3D
			if arm_p and mag_p and arm_p != mag_p:
				_mag_to_arm_parent = arm_p.global_transform.affine_inverse() * mag_p.global_transform
		WeaponRigBuilder.decorate_viewmodel(gun_model, w_id, cfg)
		_vm_stock_len = _measure_stock_len(gun_model)
		TacticalSkin.apply_viewmodel_sleeves(gun_model, GameState.selected_camo)
		_mark_viewmodel(gun_model)
		if is_instance_valid(fp_arms):
			fp_arms.attach_weapon(gun_model)
			TacticalSkin.apply_viewmodel_sleeves(fp_arms, GameState.selected_camo)
		var base_ads: Vector3 = cfg.get("ads_pos", Vector3(0.0, -0.075, -0.32))
		var sight_anchor := gun_model.find_child("SightAnchor", true, false) as Node3D
		if is_instance_valid(sight_anchor):
			var anchor_in_rig: Vector3 = gun_model.scale * sight_anchor.position
			var ads_z: float = base_ads.z
			if String(gun_model.get_meta("optic_kind", "")) == "acog":
				ads_z = maxf(ads_z, -0.22)
			ads_z = minf(ads_z, -0.18 - anchor_in_rig.z)
			_computed_ads_pos = Vector3(-anchor_in_rig.x, -anchor_in_rig.y, ads_z)
			_computed_ads_valid = true
		# Markers for the aim controller: the optic centre and the muzzle
		var optic_mk := Marker3D.new()
		optic_mk.name = "OpticSightPoint"
		if is_instance_valid(sight_anchor):
			sight_anchor.add_child(optic_mk)
			aim_ctrl.ads_eye_distance = -(_computed_ads_pos.z + gun_model.scale.z * sight_anchor.position.z)
		else:
			gun_model.add_child(optic_mk)
			optic_mk.position = gun_model.transform.affine_inverse() * Vector3(-base_ads.x, -base_ads.y, 0.0)
			aim_ctrl.ads_eye_distance = -base_ads.z
		var muzzle_mk := Marker3D.new()
		muzzle_mk.name = "MuzzlePoint"
		gun_model.add_child(muzzle_mk)
		var mz: Vector2 = cfg["muzzle"]
		muzzle_mk.position = gun_model.transform.affine_inverse() * Vector3(0.0, mz.x, -mz.y)
		aim_ctrl.refresh_weapon_points()
		_configure_aim_for_weapon(w_id, cfg)
		if upgraded.has(w_id):
			var sheen := MaterialLib.get_emissive(Color(0.55, 0.25, 1.0), 1.6, 0.28)
			for m in gun_model.find_children("*", "MeshInstance3D", true, false):
				(m as MeshInstance3D).material_overlay = sheen
	var muzzle: Vector2 = cfg["muzzle"]
	muzzle_flash.position = Vector3(0, muzzle.x, -muzzle.y - 0.04)
	muzzle_light.position = muzzle_flash.position
	bloom = 0.0


func _cache_gun_animation() -> void:
	_gun_anim = null
	if not is_instance_valid(gun_model):
		return
	for n in gun_model.find_children("*", "AnimationPlayer", true, false):
		var ap := n as AnimationPlayer
		if ap != null:
			_gun_anim = ap
			break


func _play_gun_clip(clip: String, speed: float = 1.0) -> void:
	if clip == "" or not is_instance_valid(_gun_anim) or not _gun_anim.has_animation(clip):
		return
	_gun_anim.speed_scale = speed
	_gun_anim.play(clip, 0.04)


func _gun_clip_speed(clip: String, target_len: float) -> float:
	if not is_instance_valid(_gun_anim) or not _gun_anim.has_animation(clip):
		return 1.0
	var clip_len: float = _gun_anim.get_animation(clip).length
	return clampf(clip_len / maxf(0.05, target_len), 0.6, 2.4)


func _emit_ammo() -> void:
	if pvp_knife_only:
		ammo_changed.emit("COMBAT KNIFE", 1, 0, false, false)
		return
	var w_id := get_current_weapon_id()
	var cfg := get_weapon_cfg(w_id)
	ammo_changed.emit(cfg["name"], mag_ammo[w_id], reserve_ammo[w_id], is_reloading, pap_timer > 0.0)


func apply_custom_loadout(set_idx: int = -1) -> void:
	var idx := GameState.active_loadout_index if set_idx < 0 else clampi(set_idx, 0, WeaponCatalog.DEFAULT_LOADOUTS.size() - 1)
	if set_idx >= 0:
		GameState.set_active_loadout(idx)
	var data: Dictionary = GameState.get_loadout(idx)
	var pri := String(data.get("primary", "m4_carbine"))
	var sec := String(data.get("secondary", "rpg7"))
	var atts: Array = data.get("attachments", [])
	var sec_atts: Array = data.get("sec_attachments", [])
	equipped_lethal = String(data.get("lethal", "frag"))
	equipped_tactical = String(data.get("tactical", "flashbang"))
	equipped_perk = String(data.get("perk", "fast_hands"))

	pvp_knife_only = false
	if knife_rig:
		knife_rig.visible = false
	if gun_rig:
		gun_rig.visible = not is_dead
	var owned: Array[String] = [pri]
	if sec != pri and GameState.WEAPONS.has(sec):
		owned.append(sec)
	weapons_owned = owned
	weapon_mods.clear()
	weapon_camos.clear()
	if not atts.is_empty():
		var arr: Array[String] = []
		for a in atts:
			arr.append(String(a))
		weapon_mods[pri] = arr
	if sec != pri and not sec_atts.is_empty():
		var sarr: Array[String] = []
		for a in sec_atts:
			sarr.append(String(a))
		weapon_mods[sec] = sarr
	weapon_camos[pri] = String(data.get("pri_camo", "factory"))
	if sec != pri:
		weapon_camos[sec] = String(data.get("sec_camo", "factory"))
	active_slot = 0
	for w_id in GameState.WEAPONS:
		var c := get_weapon_cfg(w_id)
		mag_ammo[w_id] = int(c["mag_size"])
		reserve_ammo[w_id] = int(c["reserve_max"])
	grenades = 2
	tactical_count = 2
	flashbang_t = 0.0
	concuss_t = 0.0
	_burst_left = 0
	is_reloading = false
	fire_cooldown = 0.0
	_equip_weapon_model(get_current_weapon_id())
	_emit_ammo()
	stats_changed.emit()


func set_pvp_loadout(primary_id: String = "") -> void:
	var active_data := GameState.get_active_loadout()
	if primary_id == "" or primary_id == String(active_data.get("primary", "")):
		apply_custom_loadout()
		return
	var pid: String = primary_id if GameState.WEAPONS.has(primary_id) else "m4_carbine"
	pvp_knife_only = false
	if knife_rig:
		knife_rig.visible = false
	if gun_rig:
		gun_rig.visible = not is_dead
	var sec := String(active_data.get("secondary", "rpg7"))
	var owned: Array[String] = [pid]
	if sec != pid and GameState.WEAPONS.has(sec):
		owned.append(sec)
	weapons_owned = owned
	weapon_mods.clear()
	weapon_camos.clear()
	weapon_camos[pid] = String(active_data.get("pri_camo", "factory"))
	var sec_atts: Array = active_data.get("sec_attachments", [])
	if sec != pid and not sec_atts.is_empty():
		var sarr: Array[String] = []
		for a in sec_atts:
			sarr.append(String(a))
		weapon_mods[sec] = sarr
	if sec != pid:
		weapon_camos[sec] = String(active_data.get("sec_camo", "factory"))
	equipped_lethal = String(active_data.get("lethal", "frag"))
	equipped_tactical = String(active_data.get("tactical", "flashbang"))
	equipped_perk = String(active_data.get("perk", "fast_hands"))
	active_slot = 0
	for w_id in GameState.WEAPONS:
		var c := get_weapon_cfg(w_id)
		mag_ammo[w_id] = int(c["mag_size"])
		reserve_ammo[w_id] = int(c["reserve_max"])
	grenades = 2
	tactical_count = 2
	is_reloading = false
	fire_cooldown = 0.0
	_equip_weapon_model(get_current_weapon_id())
	_emit_ammo()
	stats_changed.emit()


func set_gungame_weapon(wid: String) -> void:
	is_reloading = false
	fire_cooldown = 0.0
	grenades = 0
	swap_state = 0
	if wid == "knife":
		pvp_knife_only = true
		if gun_rig:
			gun_rig.visible = false
		if knife_rig:
			knife_rig.visible = not is_dead
			knife_rig.position = Vector3(0.24, -0.22, -0.42)
			knife_rig.rotation = Vector3(deg_to_rad(-14.0), deg_to_rad(28.0), deg_to_rad(-18.0))
	else:
		pvp_knife_only = false
		var w: String = wid if GameState.WEAPONS.has(wid) else "pistol"
		var g_owned: Array[String] = [w]
		weapons_owned = g_owned
		active_slot = 0
		var c: Dictionary = GameState.WEAPONS[w]
		mag_ammo[w] = int(c["mag_size"])
		reserve_ammo[w] = int(c["mag_size"]) * 4
		if knife_rig:
			knife_rig.visible = false
		if gun_rig:
			gun_rig.visible = not is_dead
		_equip_weapon_model(w)
	_emit_ammo()
	stats_changed.emit()


func _scan_interactables() -> void:
	var found: Node = null
	var best_d := 99.0
	for st in get_tree().get_nodes_in_group("wall_stations"):
		var st_node := st as Node3D
		if st_node == null or not st_node.is_inside_tree():
			continue
		var radius: float = st_node.get("interact_radius") if "interact_radius" in st_node else 3.1
		var d := global_position.distance_to(st_node.global_position)
		if d < radius and d < best_d:
			# Skip things with nothing to offer right now (e.g. a fully boarded window)
			if st_node.has_method("get_prompt") and st_node.get_prompt(self) == "":
				continue
			best_d = d
			found = st_node
	nearby_station = found
	if nearby_station and nearby_station.has_method("get_prompt"):
		interact_prompt_changed.emit(nearby_station.get_prompt(self))
	else:
		interact_prompt_changed.emit("")


# ---------------------------------------------------------------------------
# VIEWMODEL & CAMERA ANIMATION
# ---------------------------------------------------------------------------
func _animate_viewmodels(delta: float) -> void:
	var cfg := get_weapon_cfg(get_current_weapon_id())
	var ads_e := _ease_ads()
	_vm_time += delta
	recoil_kick = recoil_kick.lerp(Vector3.ZERO, clampf(14.0 * delta, 0.0, 1.0))
	# View recoil settles smoothly back to aim center after burst ends
	_post_fire_settle = maxf(0.0, _post_fire_settle - delta)

	var vm_h_speed := Vector2(velocity.x, velocity.z).length()
	var move_amt := clampf(vm_h_speed / 5.0, 0.0, 1.35) if is_on_floor() and not is_sliding and not is_diving else 0.0
	var bob_scale: float = GameState.viewmodel_bob
	var bob_amp := (1.0 - ads_e) * move_amt * bob_scale
	var raw_bob_x := cos(bob_phase * 0.5) * bob_amp
	var raw_bob_y := absf(sin(bob_phase)) * bob_amp
	# BodycamWeaponFeel drives 6-DOF figure-8 weapon gait; keep only a whisper on gun_rig.
	var bob_x := raw_bob_x * 0.0015
	var bob_y := raw_bob_y * 0.0020

	var lib_ok := ViewmodelAnimLib.is_ready()
	var cam_anim_pos := Vector3.ZERO
	var cam_anim_rot := Vector3.ZERO
	# Hip <-> ADS placement lives in aim_ctrl (WeaponHolder); gun_rig only adds poses
	var target_pos := HIP_POS + Vector3(bob_x, -bob_y, 0.0)
	var target_rot := Vector3.ZERO
	target_rot.z += sin(ads_e * PI) * -0.11

	# Sprint pose: standard low sweep vs Tactical Sprint elevated high-port pose
	var reg_sprint_w: float = maxf(0.0, sprint_t - tac_sprint_t) * (1.0 - ads_e)
	var tac_w: float = tac_sprint_t * (1.0 - ads_e)
	target_pos += Vector3(-0.05, -0.05, 0.05) * reg_sprint_w
	target_rot += Vector3(-0.32, 0.75, 0.32) * reg_sprint_w
	if lib_ok and tac_w > 0.0:
		# VM_Tactical_Sprint: one clip = two footsteps = one TAU of bob_phase.
		# The clip's own base cant is far stronger than these models are framed
		# for, so keep the game's high-port pose and layer the clip's motion
		# (step impacts, rebounds, yaw swing, camera roll) on top of it.
		var clip := ViewmodelAnimLib.SPRINT
		var ss := ViewmodelAnimLib.sample(clip, fposmod(bob_phase, TAU) / TAU * ViewmodelAnimLib.length(clip), true)
		var sb := ViewmodelAnimLib.sample(clip, 9.0 / ViewmodelAnimLib.FPS) # step impact: base cant, no swing
		var base_pos := ViewmodelAnimLib.pos(sb, "Weapon_Root") + Vector3(0.0, 0.018, 0.0)
		target_pos += (Vector3(-0.07, 0.075, 0.03) + (ViewmodelAnimLib.pos(ss, "Weapon_Root") - base_pos) * bob_scale) * tac_w
		target_rot += (Vector3(0.44, 0.36, -0.34) + (ViewmodelAnimLib.rot(ss, "Weapon_Root") - ViewmodelAnimLib.rot(sb, "Weapon_Root")) * bob_scale) * tac_w
		cam_anim_rot += ViewmodelAnimLib.rot(ss, "Camera_Bone") * tac_w * bob_scale
	else:
		target_pos += Vector3(-0.07, 0.075 + sin(bob_phase) * 0.010 * bob_scale, 0.03) * tac_w
		target_rot += Vector3(0.44 + cos(bob_phase * 2.0) * 0.04 * bob_scale, 0.36, -0.34) * tac_w

	# Crouch-sprint: low-ready tuck behind cover
	if is_crouch_sprinting:
		var cs_w: float = (1.0 - ads_e) * clampf(vm_h_speed / 4.0, 0.0, 1.0)
		target_pos += Vector3(-0.04, -0.045, 0.04) * cs_w
		target_rot += Vector3(-0.22, 0.48, 0.24) * cs_w

	# Sliding tilt
	if is_sliding:
		target_rot.z += 0.25 * (1.0 - ads_e)

	# Combat Dive / Prone crawl poses
	if is_diving:
		target_pos += Vector3(0.02, -0.09, 0.07)
		target_rot += Vector3(-0.42, 0.22, -0.35)
	elif is_prone:
		var crawl_w: float = clampf(vm_h_speed / 1.1, 0.0, 1.0) * (1.0 - ads_e)
		target_pos += Vector3(-0.025, -0.035, 0.02) * crawl_w
		target_rot += Vector3(-0.14, 0.35, 0.22 + sin(bob_phase * 0.5) * 0.05 * bob_scale) * crawl_w

	# Wall tuck (high ready, 0.92 -> 0.35 m) lives on the bodycam feel pivot.
	_wall_tuck_t = bodycam_feel.tuck_factor if bodycam_feel != null else 0.0
	# Compressed chest-ready bodycam posture at hipfire (zeroes cleanly in ADS/sprint/tuck)
	var hip_ready_w: float = (1.0 - ads_e) * (1.0 - _wall_tuck_t) * (1.0 - clampf(sprint_t, 0.0, 1.0))
	target_rot += Vector3(deg_to_rad(1.0), deg_to_rad(2.6), deg_to_rad(5.2)) * hip_ready_w

	# Weapon Inspect [I] choreography
	if _inspect_t >= 0.0:
		_inspect_t += delta
		if not _inspect_click2 and _inspect_t >= 1.25:
			_inspect_click2 = true
			GameState.play_sfx("flashlight_click", -14.0, 1.15)
		if _inspect_t >= 2.65:
			_inspect_t = -1.0
		else:
			var w_left: float = smoothstep(0.0, 0.42, _inspect_t) * (1.0 - smoothstep(1.05, 1.40, _inspect_t))
			var w_right: float = smoothstep(1.15, 1.55, _inspect_t) * (1.0 - smoothstep(2.15, 2.65, _inspect_t))
			target_pos += Vector3(-0.075, 0.055, -0.04) * w_left + Vector3(0.05, 0.035, -0.02) * w_right
			target_rot += Vector3(0.08, 0.44, 0.56) * w_left + Vector3(0.16, -0.32, -0.48) * w_right

	# Parkour: its own animation for the gun and the view
	if _mantle_active:
		var mt: float = _mantle_t
		if _mantle_vault:
			# One-handed hop: gun swings out to the right side and rolls while the
			# free hand plants on the obstacle; the view leans into the hop.
			var w_side: float = smoothstep(0.0, 0.22, mt) * (1.0 - smoothstep(0.62, 1.0, mt))
			target_pos += Vector3(0.12, -0.17, 0.09) * w_side
			target_rot += Vector3(-0.35, -0.75, -1.05) * w_side
			cam_anim_rot.x += -0.13 * smoothstep(0.0, 0.2, mt) * (1.0 - smoothstep(0.25, 0.7, mt))
			cam_anim_rot.z += 0.11 * sin(mt * PI)
			cam_anim_pos.y += 0.05 * sin(mt * PI)
		else:
			# Climb: look down at the ledge and drop the gun out of view (both hands
			# on the edge), pull up, then push over and bring the gun back up.
			var w_down: float = smoothstep(0.0, 0.22, mt) * (1.0 - smoothstep(0.66, 0.96, mt))
			target_pos += Vector3(0.05, -0.36, 0.12) * w_down
			target_rot += Vector3(-1.0, 0.3, 0.45) * w_down
			var look_down: float = smoothstep(0.0, 0.26, mt) * (1.0 - smoothstep(0.34, 0.82, mt))
			cam_anim_rot.x += -0.26 * look_down * clampf(_mantle_rise / 1.4, 0.7, 1.15)
			# Pull: the body twists a little as one arm takes the weight, then the other
			cam_anim_rot.z += 0.07 * sin(mt * TAU) * (1.0 - mt)
			cam_anim_rot.y += 0.04 * sin(mt * PI)
			# Push over the top: a small forward nod
			cam_anim_rot.x += -0.06 * smoothstep(0.62, 0.8, mt) * (1.0 - smoothstep(0.8, 1.0, mt))
			cam_anim_pos.y += -0.04 * sin(mt * PI)

	# Reload: dip and roll the gun
	if _reload_clip_active(cfg):
		var sr := ViewmodelAnimLib.sample(ViewmodelAnimLib.RELOAD, _reload_clip_time())
		var wr_pos := ViewmodelAnimLib.pos(sr, "Weapon_Root")
		target_pos += wr_pos
		target_rot += ViewmodelAnimLib.rot(sr, "Weapon_Root")
		# The game's hip pose sits low-right; while canted, frame the mag well
		# higher and nearer the center so the swap stays on screen.
		target_pos += RELOAD_FRAMING * clampf(wr_pos.y / 0.025, 0.0, 1.0)
		# Long stocks swing into the lens while canted: ease the gun forward.
		target_pos.z -= 0.7 * maxf(0.0, _vm_stock_len - 0.2) * clampf(wr_pos.y / 0.025, 0.0, 1.0)
		cam_anim_pos += ViewmodelAnimLib.pos(sr, "Camera_Bone")
		cam_anim_rot += ViewmodelAnimLib.rot(sr, "Camera_Bone")
	elif is_reloading:
		var p := 1.0 - clampf(reload_timer / maxf(0.01, reload_total), 0.0, 1.0)
		var dip := sin(p * PI)
		if cfg["reload_type"] == "shell":
			dip = 0.6
		target_pos += Vector3(0.03, -0.12, 0.05) * dip
		target_rot += Vector3(-0.35, 0.15, 0.55) * dip

	# Swap & knife: lower the gun out of view
	var lower := 0.0
	if swap_state == 1:
		lower = 1.0 - swap_timer / maxf(0.01, swap_dur)
	elif swap_state == 2:
		lower = swap_timer / maxf(0.01, swap_dur)
	if knife_timer > 0.0:
		lower = maxf(lower, 0.85)
	target_pos += Vector3(0, -0.3, 0.05) * lower
	target_rot += Vector3(-0.9, 0, 0) * lower


	if grenade_anim_t >= 0.0:
		lower = maxf(lower, 0.9)
		target_pos += Vector3(0, -0.3 * 0.9, 0)

	# Hip idle breathing (ADS breath sway and strafe roll come from aim_ctrl)
	var breathe := 1.0 - ads_e
	if lib_ok:
		var si := ViewmodelAnimLib.sample(ViewmodelAnimLib.IDLE, _vm_time, true)
		target_pos += ViewmodelAnimLib.pos(si, "Weapon_Root") * breathe
		target_rot += ViewmodelAnimLib.rot(si, "Weapon_Root") * breathe
	else:
		target_pos += Vector3(sin(_vm_time * 0.9) * 0.0016, sin(_vm_time * 1.8) * 0.0022, 0.0) * breathe

	_animate_gun_parts(delta, cfg)
	_animate_grenade_hand(delta)
	# Weapon rides on a weighty mass-scaled spring: real rifle inertia & follow-through
	var mass_k: float = clampf(bodycam_feel.weapon_mass if bodycam_feel != null else 1.0, 0.8, 1.25)
	var k_spring := lerpf(115.0 / mass_k, 235.0 / mass_k, ads_e)
	var d_spring := 2.0 * sqrt(k_spring) * lerpf(0.66, 0.76, ads_e)
	var want_pos := target_pos + Vector3(0, 0, recoil_kick.z)
	var want_rot := target_rot + Vector3(recoil_kick.x, 0, 0)
	vm_vel += ((want_pos - gun_rig.position) * k_spring - vm_vel * d_spring) * delta
	gun_rig.position += vm_vel * delta
	vm_rot_vel += ((want_rot - gun_rig.rotation) * k_spring - vm_rot_vel * d_spring) * delta
	gun_rig.rotation += vm_rot_vel * delta
	if pvp_knife_only and not is_dead and knife_timer <= 0.0 and knife_rig:
		knife_rig.visible = true
		knife_rig.position = Vector3(0.24 + raw_bob_x * 0.0056, -0.22 - raw_bob_y * 0.006, -0.42)
		knife_rig.rotation = Vector3(deg_to_rad(-14.0), deg_to_rad(28.0), deg_to_rad(-18.0))
	gun_rig.visible = not is_monster_form and not is_scoped()

	if is_monster_form:
		monster_claw_rig.position = Vector3(raw_bob_x * 0.0056, -0.18 - raw_bob_y * 0.006, -0.36)

	# Camera: recoil, hurt roll, spring / clip deltas, shake (BodycamCameraRig handles locomotion tilt & step bob)
	hurt_roll = lerpf(hurt_roll, 0.0, clampf(7.0 * delta, 0.0, 1.0))
	var roll_k := 1.0 - exp(-(CANCEL_RECOVER_SPEED if _cancel_recover_t > 0.0 else 10.0) * delta)
	# camera.rotation.x/y also carry aim_ctrl's recoil pattern + scope breath (applied as deltas),
	# so the clip / landing / hit-punch offsets are applied as deltas too and reported to aim_ctrl
	# so it doesn't mistake them for the player pulling against recoil.
	_bake_camera_residual()
	var cam_extra := Vector2(cam_anim_rot.x - deg_to_rad(LAND_PITCH_DEG) * _land_pitch + hit_punch.x, cam_anim_rot.y + hit_punch.y)
	# Fear (horror director): the view trembles and drifts like a panicked breath
	if fear > 0.05:
		var fk := fear * fear
		cam_extra.x += (sin(_vm_time * 2.9 + 0.7) * 0.004 + cos(_vm_time * 19.0) * 0.0012) * fk
		cam_extra.y += (sin(_vm_time * 1.7) * 0.004 + sin(_vm_time * 23.0) * 0.0012) * fk
	var cam_extra_d := cam_extra - _cam_extra_applied
	_cam_extra_applied = cam_extra
	camera.rotation.x += cam_extra_d.x
	camera.rotation.y += cam_extra_d.y
	aim_ctrl.notify_scripted_view_delta(rad_to_deg(cam_extra_d.x), -rad_to_deg(cam_extra_d.y))
	# hit_punch (incoming-fire camera punch) is added on top, outside the roll lerp, so it can't drift.
	camera.rotation.z = lerpf(camera.rotation.z - _hit_punch_roll_applied, hurt_roll + cam_spring.x * 0.5 + cam_anim_rot.z, roll_k) + hit_punch.z
	_hit_punch_roll_applied = hit_punch.z
	var cam_off := Vector3.ZERO
	if camera_shake > 0.0:
		camera_shake = maxf(0.0, camera_shake - delta * 1.8)
		cam_off += Vector3(randf_range(-0.06, 0.06), randf_range(-0.06, 0.06), 0.0) * camera_shake
	# Footfalls and landings jolt the head on a spring
	cam_spring_vel += (-cam_spring * 150.0 - cam_spring_vel * 15.0) * delta
	cam_spring += cam_spring_vel * delta
	camera.position = cam_off + Vector3(cam_spring.x * 0.3, cam_spring.y * 0.35, 0.0) + cam_anim_pos


# camera.rotation.x/y must only hold the temporary offsets (aim_ctrl recoil +
# breath, clip/landing/hit-punch/fear). When the player pulls against recoil,
# aim_ctrl drops that recoil from its books without turning the camera back, so
# the rest would stay on the camera for good: a yaw left on the camera under a
# pitched head tilts the horizon, and it built up spray after spray. Move any
# such leftover into the body yaw / head pitch, where mouse look lives; the view
# itself stays put.
func _bake_camera_residual() -> void:
	var off: Vector2 = aim_ctrl.get_camera_view_offset()
	var want := Vector2(deg_to_rad(off.x) + _cam_extra_applied.x, -deg_to_rad(off.y) + _cam_extra_applied.y)
	var res := Vector2(camera.rotation.x, camera.rotation.y) - want
	if res.length_squared() < 1e-10:
		return
	var pitch: float = clampf(head_pivot.rotation.x + res.x, deg_to_rad(-86.0), deg_to_rad(86.0))
	var moved_x: float = pitch - head_pivot.rotation.x
	head_pivot.rotation.x = pitch
	rotate_y(res.y)
	camera.rotation.x -= moved_x
	camera.rotation.y -= res.y


# Mag reloads (except volt/revolver) play the baked VM_Reload_Tactical_Empty clip.
func _reload_clip_active(cfg: Dictionary) -> bool:
	return is_reloading and cfg["reload_type"] != "shell" and ViewmodelAnimLib.is_ready() \
		and not get_current_weapon_id() in ["volt", "revolver"]


# Clip time for the current reload progress. A non-empty reload skips the
# bolt release (frames 91-112) and goes straight from the slam to the settle.
func _reload_clip_time() -> float:
	var pr := 1.0 - clampf(reload_timer / maxf(0.01, reload_total), 0.0, 1.0)
	var f: float = pr * 126.0
	if not reload_was_empty:
		f = pr * 104.0
		if f > 90.0:
			f = 113.0 + (f - 90.0) * (13.0 / 14.0)
	return f / ViewmodelAnimLib.FPS


# 0 at hip, 1 at the sights; follows the clip's ease and overshoots slightly.
func _ads_clip_progress() -> float:
	var clip := ViewmodelAnimLib.ADS_IN
	var len_s := ViewmodelAnimLib.length(clip)
	var a0 := ViewmodelAnimLib.pos(ViewmodelAnimLib.sample(clip, 0.0), "Weapon_Root")
	var a1 := ViewmodelAnimLib.pos(ViewmodelAnimLib.sample(clip, len_s), "Weapon_Root")
	var p := ViewmodelAnimLib.pos(ViewmodelAnimLib.sample(clip, ads_t * len_s), "Weapon_Root")
	var span := a1 - a0
	return (p - a0).dot(span) / maxf(span.length_squared(), 0.000001)


# ArmL offset that puts the left hand where the clip's IK_Hand_L is, measured
# against this weapon's own MagPivot (so every gun's mag is reached).
func _hand_clip_offset(hand_off: Vector3) -> Vector3:
	var arm: Dictionary = _part("ArmL")
	var mag: Dictionary = _part("MagPivot")
	if arm.is_empty() or mag.is_empty():
		return hand_off
	var rel: Vector3 = ViewmodelAnimLib.hand_rest_from_mag + hand_off
	var mag_rest := Transform3D(Basis.from_euler(mag["rot"] as Vector3), mag["pos"] as Vector3)
	var target: Vector3 = _mag_to_arm_parent * (mag_rest * rel)
	var w := smoothstep(0.0, 0.06, hand_off.length())
	return (target - (arm["pos"] as Vector3)) * w


# Rear extent of the gun meshes (arms excluded), in the model's own space.
func _measure_stock_len(model: Node3D) -> float:
	var back := 0.0
	for m in model.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi.mesh == null or WeaponRigBuilder._is_arm_or_hand(mi):
			continue
		var xf := model.global_transform.affine_inverse() * mi.global_transform if mi.is_inside_tree() else mi.transform
		var b: AABB = xf * mi.get_aabb()
		back = maxf(back, b.end.z)
	return back


func _mark_viewmodel(n: Node) -> void:
	for m in n.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.layers = VIEWMODEL_LAYER


## Where spent brass leaves the gun: the model's Spec_Eject empty when it has
## one, otherwise a point derived from the muzzle socket (arsenal GLBs), and
## finally the old hard-coded rig-space point for the legacy viewmodels.
func _eject_origin() -> Vector3:
	var fallback := _vm_model_root.to_global(Vector3(0.035, 0.045, -0.06))
	if not is_instance_valid(gun_model) or not gun_model.is_inside_tree():
		return fallback
	var ej := gun_model.find_child("Spec_Eject", true, false) as Node3D
	if ej != null:
		return ej.global_position
	var mz := gun_model.find_child("Socket_Muzzle", true, false) as Node3D
	if mz != null:
		var m := gun_model.global_transform.affine_inverse() * mz.global_position
		return gun_model.to_global(Vector3(0.030, m.y + 0.010, m.z * 0.52))
	return fallback


func _eject_casing(is_shell: bool) -> void:
	if not is_instance_valid(gun_rig) or not gun_rig.visible:
		return
	var origin := _eject_origin()
	FX.casing(origin, _vm_model_root.global_basis.x, _vm_model_root.global_basis.y, is_shell)


## Queue a casing so it leaves the gun when the port is actually open instead of
## on the same frame as the shot.
func _queue_eject(is_shell: bool, delay: float) -> void:
	_eject_delay = delay
	_eject_shell = is_shell
	_eject_w_id = get_current_weapon_id()


func _part(name: String) -> Dictionary:
	return vm_parts.get(name, {})


func _set_part(name: String, pos_off: Vector3, rot_off: Vector3) -> void:
	var d: Dictionary = vm_parts.get(name, {})
	if d.is_empty() or not is_instance_valid(d["node"]):
		return
	var n: Node3D = d["node"]
	n.position = d["pos"] + pos_off * _part_flip
	n.rotation = d["rot"] + rot_off * _part_flip


## Pick the action type and the recoil-spring constants for the weapon that was
## just equipped.  Heavier carriers and softer springs cycle more slowly.
func _setup_gun_action(w_id: String, cfg: Dictionary) -> void:
	_gun_action = String(GUN_ACTION.get(w_id, "auto"))
	var cls := String(cfg.get("class", "rifle"))
	var sp: Dictionary = GUN_SPRING.get(cls, GUN_SPRING["rifle"])
	_rec_travel = float(sp["travel"])
	_rec_m = float(sp["mass"])
	_rec_k = float(sp["k"])
	var omega := sqrt(_rec_k / _rec_m)
	_rec_c = 2.0 * float(sp["zeta"]) * sqrt(_rec_k * _rec_m)
	_rec_j = float(sp["drive"]) * _rec_travel * _rec_m * omega
	# Only a model that actually has a slide or bolt carrier can reciprocate.
	if not vm_parts.has("SlidePivot") and not vm_parts.has("BoltPivot"):
		_rec_travel = 0.0
		_rec_j = 0.0
	if vm_parts.has("SlidePivot"):
		_rec_travel = minf(_rec_travel, 0.032)
	else:
		_rec_travel = minf(_rec_travel, 0.030)
	_rec_x = 0.0
	_rec_v = 0.0
	_rec_lock = false
	# shots_fired is global, so start the cylinder already indexed to it rather
	# than letting the spring spin it through every chamber fired on other guns.
	_cyl_offset = 0.0
	_cyl_reload_turned = false
	_cyl_angle = float(shots_fired) * PI / 3.0
	_cyl_vel = 0.0
	_hammer_t = 9.0
	_trigger_t = 9.0
	_eject_delay = -1.0


## Integrate the recoil spring.  Sub-stepped so the stiff springs stay stable
## at low frame rates.  x is clamped at 0 (battery) and at full travel (rear
## stop), with a small bounce off the stop.
func _step_recoil_spring(delta: float) -> void:
	if _rec_travel <= 0.0:
		_rec_x = 0.0
		_rec_v = 0.0
		return
	if _rec_lock:
		_rec_x = move_toward(_rec_x, _rec_travel * 0.96, delta * 2.6)
		_rec_v = 0.0
		return
	var steps := maxi(1, int(ceil(delta / 0.002)))
	var h := delta / float(steps)
	for i in steps:
		_rec_v += (-_rec_k * _rec_x - _rec_c * _rec_v) / _rec_m * h
		_rec_x += _rec_v * h
		if _rec_x <= 0.0:
			_rec_x = 0.0
			_rec_v = 0.0
		elif _rec_x >= _rec_travel:
			_rec_x = _rec_travel
			if _rec_v > 0.0:
				_rec_v = -_rec_v * 0.22


## Critically damped-ish spring used for the revolver cylinder indexing.
func _step_cyl_spring(target: float, delta: float) -> void:
	var steps := maxi(1, int(ceil(delta / 0.004)))
	var h := delta / float(steps)
	for i in steps:
		_cyl_vel += ((target - _cyl_angle) * 1300.0 - _cyl_vel * 58.0) * h
		_cyl_angle += _cyl_vel * h


static func _ease_out(t: float) -> float:
	var u := 1.0 - clampf(t, 0.0, 1.0)
	return 1.0 - u * u * u


static func _ease_in(t: float) -> float:
	var u := clampf(t, 0.0, 1.0)
	return u * u * u


# Slides, bolts, pumps, cylinders, magazines and the left hand.
func _animate_gun_parts(delta: float, cfg: Dictionary) -> void:
	if vm_parts.is_empty():
		return
	var w_id := get_current_weapon_id()
	fire_anim_t += delta
	var empty := int(mag_ammo[w_id]) <= 0 and pap_timer <= 0.0
	var has_slide := vm_parts.has("SlidePivot")
	var has_bolt := vm_parts.has("BoltPivot")
	var lockable := _gun_action == "auto" and String(cfg.get("class", "rifle")) in ["pistol", "smg", "rifle", "br", "lmg"]

	var slide_off := Vector3.ZERO
	var bolt_off := Vector3.ZERO
	var bolt_rot := Vector3.ZERO
	var mag_off := Vector3.ZERO
	var mag_rot := Vector3.ZERO
	var recv_off := Vector3.ZERO
	var clip_reload := false
	var mag_hidden := false
	var arm_l_off := Vector3.ZERO
	var arm_l_rot := Vector3.ZERO
	var pump_off := Vector3.ZERO
	var cyl_off := Vector3.ZERO
	var cover_rot := Vector3.ZERO
	var hold_open := false # bolt catch holding the carrier back during a reload
	var driven_x := -1.0 # reload clip drives the carrier directly

	# Hammer: the models sit cocked at rest, so a shot swings the spur FORWARD
	# onto the firing pin (negative X), holds, then the action re-cocks it.
	_hammer_t += delta
	var h_fall := smoothstep(0.0, 0.012, _hammer_t)
	var h_recock := smoothstep(0.055, 0.130, _hammer_t)
	var hammer_rot := Vector3(-0.52 * h_fall * (1.0 - h_recock), 0, 0)
	_trigger_t += delta
	var trigger_rot := Vector3(-0.30 * clampf(1.0 - _trigger_t / 0.10, 0.0, 1.0), 0, 0)

	# Pump-action cycle: fast rearward stroke, short dwell, forward stroke that
	# accelerates into battery (a hard stop, not a sine wave).
	var prev_pump := pump_t
	pump_t += delta
	if pump_t >= 0.0 and pump_t <= PUMP_TIME:
		var b := pump_t / PUMP_TIME
		var back := _ease_out(b / 0.34)
		var fwd := _ease_in((b - 0.42) / 0.44)
		pump_off.z = 0.085 * (back - fwd)
		pump_off.y = -0.006 * (back - fwd)
	if prev_pump < 0.0 and pump_t >= 0.0:
		GameState.play_foley("pump", "shotgun", -4.0, 1.0)
	if prev_pump < 0.16 and pump_t >= 0.16 and pump_eject:
		pump_eject = false
		_eject_casing(true)
	if prev_pump < PUMP_TIME * 0.84 and pump_t >= PUMP_TIME * 0.84:
		vm_vel.z -= 0.06
		vm_rot_vel.x -= 0.5
	# The bolt rides the fore-end on a pump gun
	if _gun_action == "pump" and has_bolt:
		bolt_off.z = maxf(bolt_off.z, pump_off.z * 0.85)

	# Bolt-action cycle: lift (hand hits the stop), pull, push into battery, lock.
	var prev_bolt := bolt_t
	bolt_t += delta
	if bolt_t >= 0.0 and bolt_t <= BOLT_TIME:
		var b := bolt_t / BOLT_TIME
		var lift := _ease_out(b / 0.16) * (1.0 - _ease_out((b - 0.70) / 0.14))
		var pull := smoothstep(0.18, 0.40, b) * (1.0 - _ease_in((b - 0.46) / 0.24))
		var settle := sin(clampf((b - 0.70) / 0.30, 0.0, 1.0) * PI) * 0.06
		bolt_rot.z = 1.1 * lift
		bolt_off.z += 0.09 * pull
		bolt_off.y = -0.004 * lift
		bolt_rot.z += settle
	if prev_bolt < 0.0 and bolt_t >= 0.0:
		GameState.play_foley("bolt", "sniper", -4.0, 1.0)
	if prev_bolt < 0.28 and bolt_t >= 0.28:
		_eject_casing(false)

	# Reload choreography
	if is_reloading:
		var pr := 1.0 - clampf(reload_timer / maxf(0.01, reload_total), 0.0, 1.0)
		if cfg["reload_type"] == "shell":
			# Left hand travels from the pump to the loading port for each shell
			var reach := sin(pr * PI)
			arm_l_off = Vector3(0.01, -0.045, 0.3) * reach
			arm_l_rot = Vector3(0.0, 0.0, -0.5) * reach
		elif _reload_clip_active(cfg):
			# Baked VM_Reload_Tactical_Empty: eject, fetch, slam, bolt release
			clip_reload = true
			var rt := _reload_clip_time()
			var rf := rt * ViewmodelAnimLib.FPS
			var sr := ViewmodelAnimLib.sample(ViewmodelAnimLib.RELOAD, rt)
			mag_off = ViewmodelAnimLib.pos(sr, "Magazine")
			mag_rot = ViewmodelAnimLib.rot(sr, "Magazine")
			recv_off = ViewmodelAnimLib.pos(sr, "Receiver")
			mag_hidden = rf >= 45.0 and rf < 51.0 # old mag gone, fresh one still in the pouch
			var hand_off := ViewmodelAnimLib.pos(sr, "IK_Hand_L")
			arm_l_off = _hand_clip_offset(hand_off)
			arm_l_rot = ViewmodelAnimLib.rot(sr, "IK_Hand_L") * 0.5
			if reload_was_empty:
				# Rig bolt travel is -0.068 on Y; in the game the carrier locks back along +Z
				var back := clampf(-ViewmodelAnimLib.pos(sr, "Bolt_Carrier").z / 0.068, 0.0, 1.0)
				driven_x = back * _rec_travel
				hold_open = rf < 102.0
			if w_id == "lmg":
				cover_rot.x = 0.75 * smoothstep(5.0, 18.0, rf) * (1.0 - smoothstep(92.0, 112.0, rf))
			if not _mag_out_played and rf >= 34.0:
				_mag_out_played = true
				GameState.play_foley("cyl" if w_id == "revolver" else "mag_out", String(cfg.get("class", "rifle")), -4.0, randf_range(0.95, 1.05))
			if not _mag_in_played and rf >= 83.0:
				_mag_in_played = true
				GameState.play_foley("cyl" if w_id == "revolver" else "mag_in", String(cfg.get("class", "rifle")), -3.0, randf_range(0.95, 1.05))
			if reload_was_empty and not _bolt_rel_played and rf >= 102.0:
				_bolt_rel_played = true
				GameState.play_foley("bolt", String(cfg.get("class", "rifle")), -5.0, 1.32)
		else:
			# Generic reload: the magazine is released and falls under gravity, a
			# fresh one is driven up the well and stops dead when it seats.
			var t_out := clampf((pr - 0.12) / 0.22, 0.0, 1.0)
			var u_in := clampf((pr - 0.46) / 0.22, 0.0, 1.0)
			var fall := -0.30 * t_out * t_out
			var rise := -0.30 * (1.0 - u_in * u_in)
			var drop := fall if pr < 0.44 else rise
			var tilt := t_out * (1.0 - u_in)
			var hand := smoothstep(0.1, 0.38, pr) * (1.0 - smoothstep(0.62, 0.85, pr))
			if w_id == "volt":
				mag_off = Vector3(0, -0.06, 0.16) * (drop / -0.30)
			elif w_id == "revolver":
				cyl_off = Vector3(-0.045, 0, 0) * smoothstep(0.08, 0.2, pr) * (1.0 - smoothstep(0.8, 0.92, pr))
			else:
				mag_off = Vector3(0, drop, 0.02 * (1.0 - u_in))
				mag_rot = Vector3(0.20 * tilt, 0.0, 0.10 * tilt)
			arm_l_off = Vector3(-0.03, -0.17, 0.12) * hand
			arm_l_rot = Vector3(-0.4, 0.0, 0.3) * hand
			if w_id == "lmg":
				cover_rot.x = 0.75 * smoothstep(0.04, 0.14, pr) * (1.0 - smoothstep(0.84, 0.94, pr))
			if not _mag_out_played and pr >= 0.15:
				_mag_out_played = true
				GameState.play_foley("cyl" if w_id == "revolver" else "mag_out", String(cfg.get("class", "rifle")), -4.0, randf_range(0.95, 1.05))
			if not _mag_in_played and pr >= 0.68:
				_mag_in_played = true
				vm_vel.y += 0.22
				vm_rot_vel.x += 1.6
				GameState.play_foley("cyl" if w_id == "revolver" else "mag_in", String(cfg.get("class", "rifle")), -3.0, randf_range(0.95, 1.05))
			if reload_was_empty and lockable:
				# The bolt catch keeps the carrier open until the hand releases it
				hold_open = pr < 0.80
				if not hold_open and not _bolt_rel_played:
					_bolt_rel_played = true
					vm_rot_vel.x -= 1.4
					vm_vel.z += 0.15
					GameState.play_foley("bolt", String(cfg.get("class", "rifle")), -5.0, 1.32)
	elif _inspect_t >= 0.0:
		var iw: float = sin(clampf(_inspect_t / 2.65, 0.0, 1.0) * PI)
		arm_l_off = Vector3(-0.025, -0.06, 0.05) * iw
		arm_l_rot = Vector3(0.18, 0.25, 0.14) * iw

	# --- recoil spring: battery, bolt catch and the reload clip ---------------
	if driven_x >= 0.0:
		_rec_x = driven_x
		_rec_v = 0.0
		_rec_lock = false
	else:
		_rec_lock = hold_open or (empty and not is_reloading and lockable)
		_step_recoil_spring(delta)
	var k_fire := clampf(_rec_x / maxf(_rec_travel, 0.0001), 0.0, 1.0)
	if has_slide:
		slide_off.z = _rec_x
	if has_bolt:
		bolt_off.z = maxf(bolt_off.z, _rec_x)

	# A queued casing leaves once the port has actually opened
	if _eject_delay >= 0.0:
		_eject_delay -= delta
		if _eject_delay <= 0.0 or (has_slide or has_bolt) and _rec_x > _rec_travel * 0.35:
			_eject_delay = -1.0
			if _eject_w_id == w_id:
				_eject_casing(_eject_shell)

	_set_part("SlidePivot", slide_off, Vector3.ZERO)
	_set_part("BoltPivot", bolt_off, bolt_rot)
	_set_part("MagPivot", mag_off, mag_rot)
	if is_instance_valid(gun_model):
		gun_model.position = _gun_model_base_pos + recv_off
	_set_part("PumpPivot", pump_off, Vector3.ZERO)
	_set_part("ArmL", arm_l_off, arm_l_rot)
	_set_part("CoverPivot", Vector3.ZERO, cover_rot)
	_set_part("HammerPivot", Vector3.ZERO, hammer_rot)
	_set_part("TriggerPivot", Vector3.ZERO, trigger_rot)
	var cyl: Dictionary = _part("CylinderPivot")
	if not cyl.is_empty():
		var n: Node3D = cyl["node"]
		n.position = cyl["pos"] + cyl_off
		# One chamber per shot, indexed on a spring so it clicks round instead of
		# ramping; a reload adds a permanent full turn for the swing-out.
		if is_reloading and not _cyl_reload_turned:
			_cyl_reload_turned = true
			_cyl_offset += TAU
		elif not is_reloading:
			_cyl_reload_turned = false
		_step_cyl_spring(float(shots_fired) * PI / 3.0 + _cyl_offset, delta)
		n.rotation = cyl["rot"] + Vector3(0.0, 0.0, _cyl_angle)
	var coil: Dictionary = _part("CoilPivot")
	if not coil.is_empty():
		(coil["node"] as Node3D).rotation.z += delta * (1.5 + 25.0 * k_fire)
	var mag: Dictionary = _part("MagPivot")
	if not mag.is_empty():
		(mag["node"] as Node3D).visible = not mag_hidden if clip_reload else mag_off.y > -0.27
	if is_instance_valid(gun_model):
		var rocket_node := gun_model.find_child("RocketWarhead", true, false) as Node3D
		if rocket_node:
			rocket_node.visible = int(mag_ammo.get(w_id, 0)) > 0 and not is_reloading
		var rotary_node := gun_model.find_child("RotaryCluster", true, false) as Node3D
		if rotary_node:
			rotary_node.rotation.z += delta * (26.0 * k_fire + (8.0 if Input.is_action_pressed("fire") and not is_reloading else 0.0))


func _animate_grenade_hand(delta: float) -> void:
	if grenade_anim_t < 0.0:
		return
	grenade_anim_t += delta
	var a := grenade_anim_t / 0.5
	grenade_rig.visible = a < 1.0
	if a >= 1.0:
		grenade_anim_t = -1.0
		return
	var low := Vector3(-0.22, -0.5, -0.25)
	var cocked := Vector3(-0.2, -0.12, -0.32)
	var thrown := Vector3(-0.05, -0.08, -0.7)
	var pos: Vector3
	var rot: Vector3
	if a < 0.38:
		var k := smoothstep(0.0, 0.38, a)
		pos = low.lerp(cocked, k)
		rot = Vector3(0.6 * k, 0.3, 0)
	else:
		var k2 := smoothstep(0.38, 0.62, a)
		pos = cocked.lerp(thrown, k2)
		rot = Vector3(0.6 - 1.6 * k2, 0.3, 0)
	grenade_rig.position = pos
	grenade_rig.rotation = rot
	# The grenade leaves the hand on release
	var nade := grenade_rig.find_child("NadeBody", true, false) as Node3D
	if nade:
		var holding := a < 0.42
		nade.visible = holding
		for nm in ["Fuze", "Lever", "Pin"]:
			var part := grenade_rig.find_child(nm, true, false) as Node3D
			if part:
				part.visible = holding


func _play_death_camera() -> void:
	gun_rig.visible = false
	monster_claw_rig.visible = false
	knife_rig.visible = false
	if is_instance_valid(tac_laser_beam):
		tac_laser_beam.visible = false
	if is_instance_valid(tac_laser_dot):
		tac_laser_dot.visible = false
	camera.position = Vector3.ZERO
	var drop_side := -1.0 if randf() < 0.5 else 1.0
	if _death_tween and _death_tween.is_valid():
		_death_tween.kill()
	_death_tween = create_tween()
	var tw := _death_tween
	tw.set_parallel(true)
	tw.tween_property(head_pivot, "position:y", 0.16, 0.85).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	tw.tween_property(camera, "rotation:z", deg_to_rad(84.0 * drop_side), 0.72).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(camera, "rotation:x", deg_to_rad(-8.0), 0.65).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


func set_hit_punch(offset: Vector3) -> void:
	hit_punch = offset


func add_camera_shake(amount: float) -> void:
	camera_shake = minf(1.0, camera_shake + amount * GameState.screen_shake)


func _spawn_bullet_tracer(from_pt: Vector3, to_pt: Vector3, col: Color, radius: float = 0.012) -> void:
	var dist := from_pt.distance_to(to_pt)
	if dist < 0.3:
		return
	var beam := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = dist
	cm.radial_segments = 6
	beam.mesh = cm
	beam.material_override = MaterialLib.get_emissive(col, 5.5, 0.82)
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	get_tree().current_scene.add_child(beam)
	beam.global_position = (from_pt + to_pt) * 0.5
	beam.look_at(to_pt, Vector3.UP if absf((to_pt - from_pt).normalized().y) < 0.99 else Vector3.RIGHT)
	beam.rotate_object_local(Vector3.RIGHT, deg_to_rad(90.0))
	var tw := beam.create_tween()
	tw.tween_interval(0.05)
	tw.tween_callback(beam.queue_free)


func _spawn_impact_spark(pt: Vector3, is_blood: bool) -> void:
	var s := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.11 if is_blood else 0.06
	sm.height = sm.radius * 2.0
	s.mesh = sm
	var col := Color(0.85, 0.08, 0.08) if is_blood else Color(1.0, 0.78, 0.30)
	s.material_override = MaterialLib.get_emissive(col, 4.0, 0.85)
	get_tree().current_scene.add_child(s)
	s.global_position = pt
	var tw := s.create_tween()
	tw.tween_property(s, "scale", Vector3.ZERO, 0.14)
	tw.tween_callback(s.queue_free)


func _spawn_slash_burst(pt: Vector3, col: Color) -> void:
	var arc := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(1.5, 0.08, 0.25)
	arc.mesh = bm
	arc.material_override = MaterialLib.get_emissive(col, 6.5, 0.88)
	get_tree().current_scene.add_child(arc)
	arc.global_position = pt
	arc.rotation = Vector3(0, rotation.y, deg_to_rad(-28.0))
	var tw := arc.create_tween()
	tw.tween_property(arc, "scale", Vector3(1.4, 0.1, 1.4), 0.16)
	tw.tween_callback(arc.queue_free)


func _spawn_aoe_ring(center: Vector3, max_radius: float, col: Color) -> void:
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.78
	tm.outer_radius = 1.0
	ring.mesh = tm
	ring.material_override = MaterialLib.get_emissive(col, 6.5, 0.85)
	get_tree().current_scene.add_child(ring)
	ring.global_position = Vector3(center.x, center.y + 0.14, center.z)
	ring.scale = Vector3(0.25, 1.0, 0.25)
	var tw := ring.create_tween()
	tw.tween_property(ring, "scale", Vector3(max_radius, 1.0, max_radius), 0.28).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_callback(ring.queue_free)


# ---------------------------------------------------------------------------
# CO-OP
# ---------------------------------------------------------------------------
func _net_game() -> Node:
	if not is_instance_valid(_ng):
		_ng = get_tree().get_first_node_in_group("net_game")
	return _ng


# Zombies go after players who are standing.
func is_valid_target() -> bool:
	return not is_dead and not is_downed and not extracted


# Online, the game keeps running behind the pause menu: just stop acting.
func _input_blocked() -> bool:
	return Net.is_online() and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED


func revive_by_teammate(by_name: String) -> void:
	if not is_downed or is_dead:
		return
	is_downed = false
	self_reviving = false
	hp = max_hp * 0.5
	revive_invuln = 2.0
	regen_delay_timer = 0.0
	GameState.play_sfx("second_wind", -3.0, 1.15)
	status_banner_requested.emit("REVIVED BY %s — BACK ON YOUR FEET" % by_name, Color(0.4, 1.0, 0.6))
	downed_changed.emit(false)
	hp_changed.emit(hp, max_hp, overshield)


# Co-op: back in at the start of the next round.
func _reset_for_respawn(pos: Vector3, invuln: float) -> void:
	if _death_tween and _death_tween.is_valid():
		_death_tween.kill()
	_death_tween = null
	_oob_t = 0.0
	_mantle_active = false
	is_dead = false
	is_downed = false
	self_reviving = false
	extracted = false
	hp = max_hp
	overshield = 0.0
	revive_invuln = invuln
	regen_delay_timer = 0.0
	flashbang_t = 0.0
	concuss_t = 0.0
	stim_timer = 0.0
	adrenaline_timer = 0.0
	trap_slow_t = 0.0
	_burst_left = 0
	is_reloading = false
	reload_timer = 0.0
	fire_cooldown = 0.0
	is_ads = false
	ads_t = 0.0
	is_sprinting = false
	is_tac_sprinting = false
	is_crouch_sprinting = false
	is_prone = false
	is_diving = false
	_dive_timer = 0.0
	_dive_speed = 0.0
	_crouch_hold_t = 0.0
	_crouch_hold_consumed = false
	_crouch_was_crouching_on_press = false
	_takeoff_h_speed = 0.0
	_jump_fatigue_t = 0.0
	_jump_chain = 0
	_land_slow_t = 0.0
	_land_slow_mult = 1.0
	_stance_trans_t = 0.0
	_exertion_breath_cd = 0.0
	_mantle_entry_speed = 0.0
	_tac_left = 0.0
	_tac_recharge_t = 0.0
	_cancel_recover_t = 0.0
	_crouch_block_release = false
	_prev_stance_id = 0
	_land_pitch = 0.0
	is_crouching = false
	is_sliding = false
	capsule.height = STAND_CAPSULE
	col_shape.position.y = STAND_CAPSULE * 0.5
	stamina = 1.0
	recoil_view = Vector2.ZERO
	recoil_kick = Vector3.ZERO
	vm_vel = Vector3.ZERO
	vm_rot_vel = Vector3.ZERO
	hurt_roll = 0.0
	camera_shake = 0.0
	cam_spring = Vector3.ZERO
	cam_spring_vel = Vector3.ZERO
	sway = Vector2.ZERO
	bob_phase = 0.0
	was_on_floor = true
	land_dip = 0.0
	head_height = STAND_HEAD
	_head_height_vel = 0.0
	collision_layer = 2
	HitboxRig.set_enabled(_hurtboxes, true)
	global_position = pos
	velocity = Vector3.ZERO
	_head_rest_y = STAND_HEAD
	head_pivot.position.y = STAND_HEAD
	head_pivot.rotation = Vector3.ZERO
	camera.rotation = Vector3.ZERO
	camera.position = Vector3.ZERO
	camera.fov = base_fov
	_hip_fov_smooth = base_fov
	_cam_extra_applied = Vector2.ZERO
	if aim_ctrl:
		aim_ctrl.reset_state()
	if bodycam_feel:
		bodycam_feel.move_pos_spring.reset()
		bodycam_feel.move_rot_spring.reset()
		bodycam_feel.ads_sway_spring.reset()
		bodycam_feel.free_aim_recenter.reset()
		bodycam_feel._ads_seated = false
		bodycam_feel._prev_ads_alpha = 0.0
	camera.current = true
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func net_respawn(pos: Vector3) -> void:
	_reset_for_respawn(pos, 3.0)
	if gun_rig:
		gun_rig.visible = true
	refill_all_ammo()
	GameState.play_sfx("second_wind", -2.0, 0.9)
	status_banner_requested.emit("BACK IN THE FIGHT!", Color(0.4, 1.0, 0.6))
	downed_changed.emit(false)
	hp_changed.emit(hp, max_hp, overshield)


func pvp_respawn(pos: Vector3, yaw: float) -> void:
	_reset_for_respawn(pos, 1.5)
	rotation.y = yaw
	if gun_rig:
		gun_rig.visible = not pvp_knife_only
	if knife_rig:
		knife_rig.visible = pvp_knife_only
	refill_all_ammo()
	if GameState.pvp_mode == "gungame" or pvp_knife_only:
		grenades = 0
		tactical_count = 0
	else:
		grenades = 2
		tactical_count = 2
	downed_changed.emit(false)
	hp_changed.emit(hp, max_hp, overshield)
	_emit_ammo()
# ---------------------------------------------------------------------------
# Skills of the other operators a relic can lend you (used with [X]).
const BORROWED_SKILLS := {
	"feral_slash": {"name": "FERAL LUNGE SLASH", "owner": "ravager", "cd": 8.0},
	"pain_dart": {"name": "PAIN DRUG DART", "owner": "alchemist", "cd": 14.0},
	"stim": {"name": "ADRENALINE STIM", "owner": "alchemist", "cd": 45.0},
	"tesla": {"name": "TESLA CHARGE", "owner": "warden", "cd": 12.0},
	"overcharge": {"name": "ARC OVERCHARGE", "owner": "warden", "cd": 40.0},
}
var borrowed_skill: String = ""
var borrowed_cd: float = 0.0
var borrowed_cd_max: float = 0.0
var borrowed_skill2: String = "" # second slot [Z], a career unlock
var borrowed_cd2: float = 0.0
var borrowed_cd_max2: float = 0.0
var pending_skill: String = ""
var pending_mult: float = 1.0
var pending_skill_t: float = 0.0


# Raise a stat by whole levels (as if that many points went into the furnace).
func grant_stat_levels(id: String, levels: int) -> int:
	var gained := 0
	for i in range(levels):
		var prog: Dictionary = GameState.stat_progress(int(stat_burned.get(id, 0)))
		if int(prog["level"]) >= GameState.STAT_MAX_LEVEL:
			break
		gained += burn_into_stat(id, int(prog["need"]) - int(prog["into"]))
	return gained


func can_borrow(skill_id: String) -> bool:
	return BORROWED_SKILLS.has(skill_id) and BORROWED_SKILLS[skill_id]["owner"] != char_id


func grant_borrowed_skill(skill_id: String, cd_mult: float) -> void:
	var sk_name: String = BORROWED_SKILLS[skill_id]["name"]
	if borrowed_skill == "" or borrowed_skill == skill_id:
		_set_slot(1, skill_id, cd_mult)
		status_banner_requested.emit("NEW SKILL [X]: %s" % sk_name, Color(0.75, 0.5, 1.0))
	elif GameState.has_unlock("skill_slot") and (borrowed_skill2 == "" or borrowed_skill2 == skill_id):
		_set_slot(2, skill_id, cd_mult)
		status_banner_requested.emit("NEW SKILL [Z]: %s" % sk_name, Color(0.75, 0.5, 1.0))
	else:
		# Slots full: let the player choose (8 seconds, ignore to keep)
		pending_skill = skill_id
		pending_mult = cd_mult
		pending_skill_t = 8.0
		var choice := "[X] REPLACE %s" % BORROWED_SKILLS[borrowed_skill]["name"]
		if GameState.has_unlock("skill_slot"):
			choice += "   [Z] REPLACE %s" % BORROWED_SKILLS[borrowed_skill2]["name"]
		status_banner_requested.emit("NEW SKILL: %s — %s — OR IGNORE TO KEEP" % [sk_name, choice], Color(0.75, 0.5, 1.0))


func _set_slot(slot: int, skill_id: String, cd_mult: float) -> void:
	if slot == 1:
		borrowed_skill = skill_id
		borrowed_cd_max = float(BORROWED_SKILLS[skill_id]["cd"]) * cd_mult
		borrowed_cd = 0.0
	else:
		borrowed_skill2 = skill_id
		borrowed_cd_max2 = float(BORROWED_SKILLS[skill_id]["cd"]) * cd_mult
		borrowed_cd2 = 0.0
	stats_changed.emit()


func _place_pending_skill(slot: int) -> void:
	_set_slot(slot, pending_skill, pending_mult)
	status_banner_requested.emit("SKILL %s: %s" % ["[X]" if slot == 1 else "[Z]", BORROWED_SKILLS[pending_skill]["name"]], Color(0.75, 0.5, 1.0))
	pending_skill = ""
	pending_skill_t = 0.0


func _use_borrowed_skill(slot: int = 1) -> void:
	var skill := borrowed_skill if slot == 1 else borrowed_skill2
	var cd := borrowed_cd if slot == 1 else borrowed_cd2
	if skill == "" or cd > 0.0 or is_monster_form:
		return
	if slot == 1:
		borrowed_cd = borrowed_cd_max
	else:
		borrowed_cd2 = borrowed_cd_max2
	match skill:
		"feral_slash":
			_perform_human_feral_slash()
		"pain_dart":
			pain_drug_charges = maxi(pain_drug_charges, 1)
			_fire_pain_drug_dart()
		"stim":
			stim_timer = 10.0
			hp = max_hp
			overshield = 50.0
			hp_changed.emit(hp, max_hp, overshield)
			GameState.play_sfx("pain_drug", 0.0, 1.25)
			status_banner_requested.emit("ADRENALINE STIM! FULL HP +50 SHIELD", Color(0.16, 0.96, 0.80))
		"tesla":
			_fire_tesla_charge()
		"overcharge":
			pap_timer = 12.0
			is_reloading = false
			var w_id := get_current_weapon_id()
			mag_ammo[w_id] = get_weapon_cfg(w_id)["mag_size"]
			_emit_ammo()
			GameState.play_sfx("buy_ching", 0.0, 0.85)
			status_banner_requested.emit("ARC OVERCHARGE! 2.2x DAMAGE & INFINITE CLIP (12s)!", Color(0.92, 0.38, 1.0))


# ---------------------------------------------------------------------------
# RUN SAVE
# ---------------------------------------------------------------------------
func export_state() -> Dictionary:
	return {
		"run_id": GameState.run_id, "char": char_id, "points": GameState.points,
		"kills": GameState.total_kills, "headshots": GameState.headshots, "bosses": GameState.bosses_slain,
		"weapons": Array(weapons_owned), "slot": active_slot, "mag": mag_ammo.duplicate(),
		"reserve": reserve_ammo.duplicate(), "upgraded": upgraded.duplicate(), "mods": weapon_mods.duplicate(true), "stats": stat_burned.duplicate(),
		"revives": revives, "grenades": grenades, "c4": c4_count, "mines": mines, "perks": perks.duplicate(), "mag_lv": mag_lv, "reserve_lv": reserve_lv,
		"skill1": borrowed_skill, "skill1_cd": borrowed_cd_max, "skill2": borrowed_skill2, "skill2_cd": borrowed_cd_max2,
		"od_mutations": od_mutations.duplicate(),
	}


func import_state(d: Dictionary) -> void:
	if d.is_empty() or String(d.get("char", char_id)) != char_id:
		return
	GameState.points = int(d.get("points", GameState.points))
	GameState.total_kills = int(d.get("kills", 0))
	GameState.headshots = int(d.get("headshots", 0))
	GameState.bosses_slain = int(d.get("bosses", 0))
	GameState.points_changed.emit(GameState.points, 0)
	var ws: Array[String] = []
	for w in d.get("weapons", ["pistol"]):
		if GameState.WEAPONS.has(String(w)):
			ws.append(String(w))
	if not ws.is_empty():
		weapons_owned = ws
	mag_ammo = d.get("mag", mag_ammo)
	reserve_ammo = d.get("reserve", reserve_ammo)
	upgraded = d.get("upgraded", upgraded)
	weapon_mods = d.get("mods", {}).duplicate(true)
	stat_burned = d.get("stats", stat_burned)
	revives = int(d.get("revives", revives))
	grenades = int(d.get("grenades", grenades))
	c4_count = int(d.get("c4", 0))
	mines = int(d.get("mines", 0))
	perks = d.get("perks", {})
	mag_lv = int(d.get("mag_lv", 0))
	reserve_lv = int(d.get("reserve_lv", 0))
	borrowed_skill = String(d.get("skill1", ""))
	borrowed_cd_max = float(d.get("skill1_cd", 0.0))
	borrowed_skill2 = String(d.get("skill2", ""))
	borrowed_cd_max2 = float(d.get("skill2_cd", 0.0))
	od_mutations = d.get("od_mutations", {}).duplicate()
	active_slot = clampi(int(d.get("slot", 0)), 0, weapons_owned.size() - 1)
	_apply_stats()
	hp = max_hp
	_equip_weapon_model(get_current_weapon_id())
	_emit_ammo()
	stats_changed.emit()
	hp_changed.emit(hp, max_hp, overshield)
	status_banner_requested.emit("RUN RESTORED — YOUR LOADOUT IS BACK", Color(0.55, 0.9, 1.0))


# ---------------------------------------------------------------------------
# EXPLOSIVES (Supply Depot)
# ---------------------------------------------------------------------------
const ExplosiveScript := preload("res://scripts/player/explosive_charge.gd")
var c4_count: int = 0
# Supply Depot perks (permanent for the run) and timed boosts
var perks: Dictionary = {}
var adrenaline_timer: float = 0.0
var trap_slow_t: float = 0.0 # standing in a zombie trap
var air_grace: float = 0.0 # counts as in the air (dodging ground attacks) a moment after landing
var mag_lv: int = 0 # Supply Depot: bigger magazines
var reserve_lv: int = 0 # Supply Depot: more spare ammo
var last_stand_cd: float = 0.0


var _streak: int = 0
var _streak_t: float = -10.0
var od_combo: int = 0
var od_combo_t: float = 0.0
var od_combo_max_t: float = 5.5
var od_overdrive_t: float = 0.0
var od_mutations: Dictionary = {}
var _in_pinata: bool = false
var _slide_shock_fired: bool = false
var _od_hit_count: int = 0
var _phoenix_cd: float = 0.0


func _od() -> Node:
	var p := get_parent()
	if p != null:
		var n := p.get_node_or_null("Overdrive")
		if n != null:
			return n
	return get_tree().get_first_node_in_group("overdrive")


func od_mut_stacks(id: String) -> int:
	return int(od_mutations.get(id, 0)) if GameState.is_overdrive() else 0


func _od_has_mutator(id: String) -> bool:
	var d := _od()
	return d != null and d.has_method("has_mutator") and bool(d.has_mutator(id))


func od_rank_index() -> int:
	if not GameState.is_overdrive():
		return 0
	if od_overdrive_t > 0.0 or od_combo >= 25:
		return 5
	if od_combo >= 20:
		return 4
	if od_combo >= 13:
		return 3
	if od_combo >= 7:
		return 2
	if od_combo >= 3:
		return 1
	return 0


func od_rank_label() -> String:
	const NAMES := ["", "C", "B", "A", "S", "★ OVERDRIVE ★"]
	return NAMES[od_rank_index()]
var _last_shot_heavy: bool = false
var _hit_stop_on: bool = false
var _last_hit_stop: float = -10.0


# A tiny slow-motion beat on big kills. Solo only (co-op can't slow the world).
func hit_stop(dur: float, scale: float) -> void:
	if Net.is_online() or _hit_stop_on:
		return
	_hit_stop_on = true
	Engine.time_scale = scale
	# Node-bound so freeing the player cancels the wait instead of resuming it
	var t := create_tween()
	t.set_ignore_time_scale(true)
	t.tween_interval(dur)
	await t.finished
	Engine.time_scale = 1.0
	_hit_stop_on = false


func _exit_tree() -> void:
	Engine.time_scale = 1.0
	if is_instance_valid(tac_laser_dot):
		tac_laser_dot.queue_free()


func _can_fit_height(target_capsule_h: float) -> bool:
	if not is_inside_tree() or get_world_3d() == null or capsule == null:
		return true
	var gap: float = target_capsule_h - capsule.height - 0.02
	if gap <= 0.02:
		return true
	if _ceiling_shape == null:
		_ceiling_shape = CylinderShape3D.new()
		_ceiling_shape.radius = 0.36
	_ceiling_shape.height = gap
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = _ceiling_shape
	q.transform = Transform3D(Basis(), global_position + Vector3(0.0, capsule.height + gap * 0.5, 0.0))
	q.collision_mask = 1 | 16
	q.exclude = [get_rid()]
	return get_world_3d().direct_space_state.intersect_shape(q, 1).is_empty()


func _can_stand_up() -> bool:
	return _can_fit_height(STAND_CAPSULE)


func _can_crouch_up() -> bool:
	return _can_fit_height(CROUCH_CAPSULE)


func _try_start_mantle(wish: Vector3) -> bool:
	if _mantle_active or is_diving or is_monster_form or is_downed or not is_inside_tree() or get_world_3d() == null:
		return false
	var fwd := wish if wish.length_squared() > 0.04 else -global_basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.001:
		return false
	fwd = fwd.normalized()

	var space := get_world_3d().direct_space_state
	var feet := global_position
	var ex: Array[RID] = [get_rid()]
	var near: float = 99.0
	var wall_hit_pos := Vector3.ZERO
	for h in [0.42, 0.92]:
		var q := PhysicsRayQueryParameters3D.create(feet + Vector3(0.0, float(h), 0.0), feet + Vector3(0.0, float(h), 0.0) + fwd * 1.42, 1 | 16, ex)
		var r: Dictionary = space.intersect_ray(q)
		if not r.is_empty() and absf((r["normal"] as Vector3).y) < 0.55:
			var d: float = (r["position"] as Vector3 - feet).length()
			if d < near:
				near = d
				wall_hit_pos = r["position"] as Vector3
	if near > 1.42:
		return false

	# Reject walls, ceilings, AND layer-16 window blockers!
	var qh := PhysicsRayQueryParameters3D.create(feet + Vector3(0.0, 2.08, 0.0), feet + Vector3(0.0, 2.08, 0.0) + fwd * (near + 0.65), 1 | 16, ex)
	if not space.intersect_ray(qh).is_empty():
		return false

	var flat_hit := Vector3(wall_hit_pos.x, feet.y, wall_hit_pos.z)
	var land_xz := flat_hit + fwd * 0.45
	var qd := PhysicsRayQueryParameters3D.create(land_xz + Vector3(0.0, 2.25, 0.0), land_xz + Vector3(0.0, 0.25, 0.0), 1 | 16, ex)
	var top_hit: Dictionary = space.intersect_ray(qd)
	if top_hit.is_empty() or (top_hit["normal"] as Vector3).y < 0.72:
		return false

	var top_y: float = (top_hit["position"] as Vector3).y
	var rise: float = top_y - feet.y
	if rise < 0.52 or rise > 1.85:
		return false

	# Headroom check at landing spot (checks world + window blockers)
	var qhead := PhysicsRayQueryParameters3D.create(Vector3(land_xz.x, top_y + 0.16, land_xz.z), Vector3(land_xz.x, top_y + 1.88, land_xz.z), 1 | 16, ex)
	if not space.intersect_ray(qhead).is_empty():
		return false

	# Reject any mantle destination outside playable bounds or inside a locked zone
	var land_pos := Vector3(land_xz.x, top_y + 0.04, land_xz.z)
	var arena := get_tree().get_first_node_in_group("arena")
	if arena != null and arena.has_method("is_point_in_playable_bounds"):
		if not arena.is_point_in_playable_bounds(land_pos, false):
			return false

	_mantle_active = true
	_mantle_t = 0.0
	_mantle_rise = rise
	_mantle_vault = rise < 1.15
	_mantle_entry_speed = Vector2(velocity.x, velocity.z).length()
	_mantle_start = feet
	_mantle_end = land_pos
	if _mantle_vault:
		# Hop over in an arc; faster approach carries through quicker
		_mantle_dur = lerpf(0.36, 0.44, clampf((rise - 0.52) / 0.63, 0.0, 1.0))
		if _mantle_entry_speed > 5.0:
			_mantle_dur *= 0.88
		_mantle_apex = _mantle_start.lerp(_mantle_end, 0.5) + Vector3(0.0, rise * 0.75 + 0.18, 0.0)
	else:
		# Climb: chest haul then leg-over onto the ledge
		_mantle_dur = lerpf(0.60, 0.80, clampf((rise - 1.15) / 0.7, 0.0, 1.0))
		_mantle_apex = _mantle_start.lerp(_mantle_end, 0.12) + Vector3(0.0, rise * 1.05 + 0.12, 0.0)
	stamina = maxf(0.0, stamina - (0.09 if _mantle_vault else 0.18))
	stamina_regen_delay = maxf(stamina_regen_delay, 0.65)
	is_reloading = false
	_inspect_t = -1.0
	is_sliding = false
	is_diving = false
	is_prone = false
	is_crouching = false
	is_crouch_sprinting = false
	is_sprinting = false
	_set_tac(false)
	vm_vel.y -= 0.45
	cam_spring_vel.y -= 0.35
	GameState.play_sfx("slide", -9.0, 1.35)
	if GameState.is_horror_mode() and is_inside_tree():
		ZombieEnemy.broadcast_sound(get_tree(), global_position, 10.5, true, "mantle")
	return true


func _check_out_of_bounds(delta: float) -> void:
	if is_dead or extracted or _mantle_active or not is_inside_tree():
		_oob_t = 0.0
		return
	var arena := get_tree().get_first_node_in_group("arena")
	if arena == null or not arena.has_method("is_point_in_playable_bounds"):
		return
	var void_fall: bool = global_position.y < -2.2
	var in_bounds: bool = arena.is_point_in_playable_bounds(global_position, false)
	if not void_fall and in_bounds:
		_oob_t = 0.0
		return
	_oob_t += delta
	if void_fall or _oob_t >= 0.28:
		_oob_t = 0.0
		_mantle_active = false
		velocity = Vector3.ZERO
		var safe_pt: Vector3 = arena.get_safe_respawn_point(global_position) if arena.has_method("get_safe_respawn_point") else Vector3(0.0, 0.2, 9.0)
		global_position = safe_pt
		status_banner_requested.emit("OUT OF BOUNDS — REDEPLOYED TO ARENA", Color(1.0, 0.72, 0.28))


func has_perk(id: String) -> bool:
	return perks.has(id)


var mines: int = 0
var _c4_hold_t: float = 0.0
var _c4_fired: bool = false


func placed_c4() -> int:
	var n := 0
	for c in get_tree().get_nodes_in_group("placed_charges"):
		if c.thrower == self and c.mode == "c4":
			n += 1
	return n


func _throw_charge(mode: String) -> void:
	var g: RigidBody3D = ExplosiveScript.new()
	g.mode = mode
	g.thrower = self
	get_tree().current_scene.add_child(g)
	var fwd := -camera.global_transform.basis.z
	if mode == "c4":
		c4_count -= 1
		g.global_position = camera.global_position + fwd * 0.5
		g.linear_velocity = fwd * 9.0 + Vector3.UP * 2.0 + Vector3(velocity.x, 0, velocity.z) * 0.5
		GameState.play_sfx("grenade_pin", -4.0, 1.3)
	else:
		mines -= 1
		var flat := Vector3(fwd.x, 0, fwd.z).normalized()
		g.global_position = Vector3(global_position.x, 0.04, global_position.z) + flat * 0.9
		GameState.play_sfx("mag_in", -2.0, 0.8)
		status_banner_requested.emit("MINE ARMING...", Color(1.0, 0.6, 0.3))
	stats_changed.emit()


func _detonate_c4() -> void:
	var any := false
	for c in get_tree().get_nodes_in_group("placed_charges"):
		if c.thrower == self and c.mode == "c4":
			c.detonate()
			any = true
	if any:
		GameState.play_sfx("radio_beep", -2.0, 1.4)


# ---------------------------------------------------------------------------
# FLASHLIGHT: toggle with [L] or the middle mouse button. The battery drains
# while it is on and recharges while it is off; it flickers when nearly empty.
# An Overlord's psychic scream knocks it out for a few seconds.
# ---------------------------------------------------------------------------
const FLASH_ENERGY := 7.5
const FLASH_DRAIN := 1.0 / 180.0 # full battery lasts 180 s
const FLASH_CHARGE := 1.0 / 45.0
var flashlight: SpotLight3D
var flashlight_on: bool = true
var flash_battery: float = 1.0
var flash_jam: float = 0.0


func jam_flashlight(seconds: float) -> void:
	flash_jam = maxf(flash_jam, seconds)
	if flashlight_on:
		status_banner_requested.emit("YOUR FLASHLIGHT DIES...", Color(0.75, 0.3, 1.0))


func flashlight_lit() -> bool:
	return flashlight != null and flashlight.visible


func _update_flashlight(delta: float) -> void:
	if flashlight == null:
		return
	if Input.is_action_just_pressed("flashlight") and not _input_blocked() and not is_dead:
		if flashlight_on:
			flashlight_on = false
			GameState.play_sfx("flashlight_click", -3.0, 0.88)
		elif flash_battery > 0.12:
			flashlight_on = true
			GameState.play_sfx("flashlight_click", -3.0, 1.05)
		else:
			status_banner_requested.emit("FLASHLIGHT BATTERY IS RECHARGING", Color(1.0, 0.8, 0.3))
	flash_jam = maxf(0.0, flash_jam - delta)
	_flash_hit_flicker = maxf(0.0, _flash_hit_flicker - delta)
	if flashlight_on:
		flash_battery = maxf(0.0, flash_battery - FLASH_DRAIN * delta)
		if flash_battery <= 0.0:
			flashlight_on = false
			GameState.play_sfx("flashlight_click", -3.0, 0.75)
			status_banner_requested.emit("FLASHLIGHT BATTERY EMPTY — IT RECHARGES WHILE OFF", Color(1.0, 0.5, 0.3))
	else:
		flash_battery = minf(1.0, flash_battery + FLASH_CHARGE * delta)
	var lit := flashlight_on and not is_dead and not is_monster_form
	var e := FLASH_ENERGY
	if flash_jam > 0.0:
		e *= 0.0 if randf() < 0.85 else 0.5
	elif _flash_hit_flicker > 0.0:
		e *= 0.08 if randf() < 0.55 else 0.78
	elif flash_battery < 0.2:
		e *= (0.35 + 0.65 * flash_battery / 0.2) * (0.3 if randf() < 0.12 else 1.0)
	elif fear > 0.6 and randf() < 0.05 * fear:
		e *= 0.12 # your hand shakes, the bulb stutters
	flashlight.visible = lit
	flashlight.light_energy = e
	if flashlight_spill:
		flashlight_spill.visible = lit
		flashlight_spill.light_energy = e * 0.13

	# Wall proximity pullback + bounced illumination
	var hit_dist: float = 8.0
	if lit and is_inside_tree() and get_world_3d() != null and camera != null:
		var fwd := -camera.global_basis.z
		var q := PhysicsRayQueryParameters3D.create(camera.global_position, camera.global_position + fwd * 8.0, 1, [get_rid()])
		var r: Dictionary = get_world_3d().direct_space_state.intersect_ray(q)
		if not r.is_empty():
			hit_dist = camera.global_position.distance_to(r["position"] as Vector3)
	if flash_pivot:
		var pull: float = clampf((0.65 - hit_dist) / 0.65, 0.0, 1.0) if hit_dist < 0.65 else 0.0
		var want_pos := Vector3(0.15 * (1.0 - 0.55 * pull), -0.13, lerpf(-0.08, 0.10, pull))
		flash_pivot.position = flash_pivot.position.lerp(want_pos, clampf(16.0 * delta, 0.0, 1.0))
	if flashlight_bounce:
		var show_bounce := lit and hit_dist < 2.8 and e > 0.4
		flashlight_bounce.visible = show_bounce
		if show_bounce:
			flashlight_bounce.position = Vector3(0.0, 0.0, -maxf(0.12, hit_dist - 0.16))
			flashlight_bounce.light_energy = clampf((2.8 - hit_dist) / 2.8, 0.0, 1.0) * 1.15 * (e / FLASH_ENERGY)

	# Sync 1st-person gun rail FlashLens emissive state
	if is_instance_valid(gun_model):
		var lens := gun_model.find_child("FlashLens", true, false) as MeshInstance3D
		if lens and lens.material_override is StandardMaterial3D:
			(lens.material_override as StandardMaterial3D).emission_energy_multiplier = (4.5 * (e / FLASH_ENERGY)) if lit else 0.0

	# Spring-lag tactical weapon light so beam trails mouse whip & dips on reload/sprint
	if flash_pivot and is_instance_valid(gun_rig):
		var want_rx: float = gun_rig.rotation.x * 0.42 - sway.y * 0.45
		var want_ry: float = gun_rig.rotation.y * 0.36 - sway.x * 0.55
		var want_rz: float = gun_rig.rotation.z * 0.30
		flash_pivot.rotation.x = lerpf(flash_pivot.rotation.x, want_rx, clampf(14.0 * delta, 0.0, 1.0))
		flash_pivot.rotation.y = lerpf(flash_pivot.rotation.y, want_ry, clampf(14.0 * delta, 0.0, 1.0))
		flash_pivot.rotation.z = lerpf(flash_pivot.rotation.z, want_rz, clampf(12.0 * delta, 0.0, 1.0))


func _update_stress(delta: float) -> void:
	if not GameState.is_horror_mode() or is_dead or extracted:
		stress = move_toward(stress, 0.0, delta * 0.5)
		return
	var cam_xf := camera.global_transform
	var fwd := -cam_xf.basis.z
	var near_d := 99.0
	var close_n := 0
	var unseen_close := false
	var boss_near := false
	for node in get_tree().get_nodes_in_group("enemies"):
		var z := node as ZombieEnemy
		if z == null or z.is_dead:
			continue
		var off := z.global_position - global_position
		off.y = 0.0
		var d := off.length()
		if d < 10.5:
			near_d = minf(near_d, d)
			if d < 8.0:
				close_n += 1
				if d < 7.5 and fwd.dot(off / maxf(d, 0.01)) < 0.25:
					unseen_close = true
		if (z.is_boss or z.tier >= 3) and d < 16.0:
			boss_near = true
	var target := clampf((9.8 - near_d) / 8.2, 0.0, 0.70)
	if unseen_close:
		target += 0.18
	if close_n > 1:
		target += 0.10 * float(mini(close_n - 1, 3))
	if boss_near:
		target += 0.14
	if hp < max_hp * 0.35:
		target += 0.14 * clampf(1.0 - hp / maxf(1.0, max_hp * 0.35), 0.0, 1.0)
	if not flashlight_lit() and not is_monster_form:
		target += 0.14
	var horror_node := get_tree().current_scene.get_node_or_null("Horror") if get_tree().current_scene else null
	if horror_node and horror_node.get("blackout") == true:
		target += 0.18
	target = maxf(target, fear * 0.95) # the horror director's fear meter
	if is_downed:
		target = maxf(target, 0.85)
	target = clampf(target, 0.0, 1.0)
	if target > stress:
		stress = lerpf(stress, target, clampf(2.4 * delta, 0.0, 1.0))
	else:
		stress = move_toward(stress, target, delta * 0.18)

	if stress > 0.32:
		_breath_cd -= delta
		if _breath_cd <= 0.0:
			_breath_cd = lerpf(2.9, 1.55, stress)
			GameState.play_sfx("breath_panic", lerpf(-16.0, -5.5, stress), lerpf(0.94, 1.12, stress))
	else:
		_breath_cd = minf(_breath_cd, 0.35)

	if stress > 0.48 or is_downed:
		_stress_beat_cd -= delta
		if _stress_beat_cd <= 0.0:
			_stress_beat_cd = lerpf(0.92, 0.42, stress)
			GameState.play_sfx("heartbeat", lerpf(-13.0, -2.5, stress), lerpf(0.95, 1.15, stress))
			if horror_node and horror_node.has_method("pulse"):
				horror_node.pulse() # the fear tunnel throbs with the beat
	else:
		_stress_beat_cd = minf(_stress_beat_cd, 0.25)


func _update_tac_laser() -> void:
	if tac_laser_beam == null or tac_laser_dot == null:
		return
	var cfg := get_weapon_cfg(get_current_weapon_id())
	var active := not is_dead and not is_monster_form and gun_rig != null and gun_rig.visible and (bool(cfg.get("has_laser", false)) or (bodycam_feel != null and bodycam_feel.canted_weight * ads_t > 0.25))
	if not active:
		tac_laser_beam.visible = false
		tac_laser_dot.visible = false
		return
	var lens := gun_model.find_child("LaserLens", true, false) as Node3D if is_instance_valid(gun_model) else null
	var start_pt: Vector3 = lens.global_position if is_instance_valid(lens) else muzzle_light.global_position
	var dir: Vector3 = -camera.global_basis.z
	var end_pt: Vector3 = start_pt + dir * 28.0
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(camera.global_position, camera.global_position + dir * 28.0, HitboxRig.BULLET_MASK)
	q.collide_with_areas = true
	q.collide_with_bodies = true
	var ex: Array[RID] = [get_rid()]
	for shb in _hurtboxes:
		if is_instance_valid(shb):
			ex.append(shb.get_rid())
	q.exclude = ex
	var hit := space.intersect_ray(q)
	if not hit.is_empty():
		end_pt = hit["position"]
		tac_laser_dot.global_position = end_pt - dir * 0.03
		tac_laser_dot.visible = true
	else:
		tac_laser_dot.visible = false
	var span := start_pt.distance_to(end_pt)
	if span > 0.08:
		tac_laser_beam.visible = true
		var mid := (start_pt + end_pt) * 0.5
		tac_laser_beam.global_position = mid
		tac_laser_beam.look_at(end_pt, Vector3.UP)
		tac_laser_beam.rotate_object_local(Vector3.RIGHT, PI * 0.5)
		tac_laser_beam.scale = Vector3(1.0, span, 1.0)
	else:
		tac_laser_beam.visible = false

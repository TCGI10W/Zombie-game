# Bodycam layer: node and layer setup

This is a "50% bodycam / 50% tactical FPS" layer. It sits on top of the
existing player systems (`WeaponAimController`, tac sprint, slide, landing
pitch) and does not replace them.

## Files
| File | What it does |
|---|---|
| `BodycamCameraRig.gd` | Pivot chain, turn inertia, handheld noise, lean, footstep impulses |
| `BodycamWeaponFeel.gd` | Free-aim lead, wall tuck, optic/canted stance, acceleration springs |
| `FullBodyProceduralAnim.gd` | Own-body layers, spine pitch spread, hip lag and turn step, stride footsteps |
| `BodycamMovementTuning.gd` | Ground accel/decel and per-state yaw sensitivity (Resource) |
| `assets/shaders/bodycam_lens.gdshader` | Barrel 0.038, edge CA 0.0014, vignette 0.22 |
| `probe_bodycam.gd` | Headless probe on the real game player |

## Camera chain
```
CharacterBody3D              mouse yaw
  CollarbonePivot            mouse pitch (game: head_pivot)
    LeanPivot                +-0.26 m X, +-10.5 deg roll, speed 11, ShapeCast r 0.16
      AngularInertiaPivot    turn lag (k 310, c 28, clamp 3.2 yaw / 2.4 pitch) + step roll/drop
        HandheldNoisePivot   0.38 Hz breath + 3.6 Hz jitter, 0.18-0.55 deg, 0.002 m
          MainCamera         FOV 84 standalone; the game keeps the player's FOV setting
```
- Standalone: call `rig.setup(body, collarbone)` and leave `manage_height` on
  (1.56 m standing, 0.88 m crouched). Turn on `handle_mouse_look` for a
  self-contained look.
- Game player: `_build_camera_and_viewmodels()` calls
  `setup(self, head_pivot, camera)`. The camera is moved under
  `HandheldNoisePivot`. `manage_height` stays off, because the player keeps its
  own crouch/slide head blend (1.65 / 0.92).
- Camera rule: the rig never writes `camera.rotation`. Every pivot is rebuilt
  absolutely each frame, so nothing builds up. The view change the pivots cause
  is reported through `aim_ctrl.notify_scripted_view_delta()`, so recoil
  compensation and sway ignore it.

## Weapon chain
```
WeaponHolder (WeaponAimController: ADS alignment, recoil, sway)
  WeaponSwayPivot            written by aim_ctrl every frame
    BodycamFeelPivot         BodycamWeaponFeel (identity rest)
      WeaponRecoilPivot
        WeaponModel
```
Set `aim_ctrl.recoil_pivot_path` / `model_path` to the paths that include
`BodycamFeelPivot`. ADS alignment is calculated from rest transforms, so it
stays exact.

## Own-body layers (FullBodyProceduralAnim)
- Torso, arms, gloves and legs go on render layer 2, which the main camera sees.
- Head, helmet, mask and visor meshes go on layer 3 with `SHADOWS_ONLY`. They
  cast shadows but never show in your own view. Meshes are matched by name
  keyword (`head_mesh_keywords`).
- In this game, layer 3 (value 4) is also `VIEWMODEL_LAYER`. Shadows-only
  meshes are never drawn, so this does not collide. To keep layer 3 for
  viewmodels only, set `head_layer` to a spare layer.
- The spine bones resolve as `Spine` / `Chest` / `UpperChest`, falling back to
  Mixamo `Spine` / `Spine1` / `Spine2`. If the model faces +Z, flip
  `pitch_sign`.
- The game player has no first-person body mesh yet, so this module is not
  attached there. `probe_bodycam.gd` shows how to hang `player_survivor.glb`
  under the player with it.

## Inputs (GameState._setup_input_map, all rebindable)
| Action | Default | Why |
|---|---|---|
| `lean_left` / `lean_right` | Mouse side buttons (X1 / X2) | Q is `skill_1` and E is `interact` |
| `weapon_stance` | H | V is `melee` |

## What changed in the existing player
- Ground accel/decel: 42/38 -> 24/32 m/s², via `bodycam_tuning`.
- Yaw sensitivity: x0.82 in tac sprint, x0.65 in slide.
- Wall tuck: the old camera ray and pose are replaced by the feel pivot
  (0.92 -> 0.35 m, high ready).
- Landing: the old viewmodel landing kick is replaced by the feel spring
  (-0.048 m, 5.2° dip), plus rig tremor.
- Footsteps: the old `cam_spring` side roll is replaced by the rig's
  asymmetric ±0.9° roll (1.0x walk -> 2.2x tac sprint).
- Strafe roll: `aim_ctrl.strafe_roll_deg` is set to 0, and the feel spring's
  ±4.2° roll / ∓0.016 m takes over.
- Canted stance: ADS FOV 76 (the optic stance keeps the weapon's own ADS FOV),
  the existing tac laser turns on, and the scope overlay turns off.
- Lens: a CanvasLayer at -2 (under PostFX -1, HorrorFX 0 and the HUD). It is
  skipped in horror mode, which has its own bodycam look.

"""Procedural first-person viewmodel animations for Dead Protocol (60 FPS).

Run it on a rig to bake 4 Actions and push them onto NLA tracks so one .glb
export carries all of them into Godot 4. The game reads
assets/animations/viewmodel_anims.glb through
scripts/player/viewmodel_anim_lib.gd (import it at 60 FPS); re-export there
after changing anything below.

    VM_Idle_Breath            0-180  seamless loop
    VM_Tactical_Sprint        0-36   seamless 2-step cycle
    VM_Reload_Tactical_Empty  0-126
    VM_ADS_In                 0-14

Rig: -Y forward (barrel down -Y), +Z up, +X right. Bones: Root, Camera_Bone,
Weapon_Root, Receiver, Magazine, Bolt_Carrier, IK_Hand_L, IK_Hand_R. With no
armature active, a fallback armature is built; missing bones are added as
dummies, so the script never fails. Fallback bones point along +Y with zero
roll, so bone-local axes match the rig axes above.

Euler convention for keys (degrees, XYZ): X = pitch, Y = roll (around the
forward axis), Z = yaw.

Usage (PowerShell):
    & 'D:\\blender.exe' rig.blend --python tools\\generate_viewmodel_anims.py
    & 'D:\\blender.exe' -b --factory-startup --python tools\\generate_viewmodel_anims.py -- --export C:\\temp\\vm_test.glb

Works on Blender 4.4+ / 5.x (layered actions: slots + channelbags) and falls
back to the legacy action.fcurves API on older 4.x builds.
"""

import math
import sys

import bpy
from mathutils import Euler, Matrix, Quaternion, Vector

FPS = 60

BONES = (
    "Root", "Camera_Bone", "Weapon_Root", "Receiver",
    "Magazine", "Bolt_Carrier", "IK_Hand_L", "IK_Hand_R",
)

# Fallback rig: name -> (parent, head in armature space). Tails are head + 5 cm +Y.
FALLBACK_LAYOUT = {
    "Root":         (None,          (0.0, 0.0, 0.0)),
    "Camera_Bone":  ("Root",        (0.0, 0.0, 0.0)),
    "Weapon_Root":  ("Camera_Bone", (0.10, -0.30, -0.14)),
    "Receiver":     ("Weapon_Root", (0.10, -0.35, -0.12)),
    "Magazine":     ("Receiver",    (0.10, -0.43, -0.15)),
    "Bolt_Carrier": ("Receiver",    (0.10, -0.33, -0.10)),
    "IK_Hand_L":    ("Weapon_Root", (0.08, -0.47, -0.22)),
    "IK_Hand_R":    ("Weapon_Root", (0.10, -0.24, -0.20)),
}

# Points in Magazine-local space used by the reload.
MAG_BASE = Vector((0.0, 0.0, -0.11))         # palm contact under the mag
MAG_HIP_POUCH = Vector((-0.14, -0.08, -0.36))
MAG_WELL_ENTRY = Vector((0.0, 0.0, -0.055))
BOLT_PADDLE = Vector((-0.032, 0.035, 0.015))  # left side, behind the mag well

# --------------------------------------------------------------------------
# Rig setup
# --------------------------------------------------------------------------


def _select_only(obj):
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj


def _add_bones(arm_obj, names):
    """Add dummy bones (edit mode) for each missing name."""
    _select_only(arm_obj)
    bpy.ops.object.mode_set(mode='EDIT')
    ebones = arm_obj.data.edit_bones
    for name in BONES:  # BONES order guarantees parents are created first
        if name not in names:
            continue
        parent, head = FALLBACK_LAYOUT[name]
        eb = ebones.new(name)
        eb.head = Vector(head)
        eb.tail = Vector(head) + Vector((0.0, 0.05, 0.0))
        eb.roll = 0.0
        if parent and parent in ebones:
            eb.parent = ebones[parent]
    bpy.ops.object.mode_set(mode='OBJECT')


def get_or_build_armature():
    obj = bpy.context.view_layer.objects.active
    if bpy.context.object and bpy.context.object.mode != 'OBJECT':
        bpy.ops.object.mode_set(mode='OBJECT')
    if obj is None or obj.type != 'ARMATURE':
        data = bpy.data.armatures.new("VM_Rig_Fallback")
        obj = bpy.data.objects.new("VM_Rig_Fallback", data)
        bpy.context.scene.collection.objects.link(obj)
        print("[vm_anims] No active armature: built fallback 'VM_Rig_Fallback'")
        _add_bones(obj, set(BONES))
    else:
        missing = [b for b in BONES if b not in obj.data.bones]
        if missing:
            print("[vm_anims] Adding missing dummy bones:", ", ".join(missing))
            _add_bones(obj, set(missing))
    _select_only(obj)
    for pb in obj.pose.bones:
        pb.rotation_mode = 'QUATERNION'
    return obj


# --------------------------------------------------------------------------
# Version-safe F-curve access (layered actions on 4.4+/5.x, legacy below)
# --------------------------------------------------------------------------

LAYERED = "layers" in bpy.types.Action.bl_rna.properties and bpy.app.version >= (4, 4, 0)

_ARM = None            # armature object being animated
_FC_CACHE = {}         # (action name, data_path, index) -> FCurve
_LAST_QUAT = {}        # (action name, bone) -> Quaternion for sign continuity
_KEYED = {}            # action name -> set of keyed bones


def _channelbag(action):
    slot = action.slots[0] if len(action.slots) else action.slots.new(
        id_type='OBJECT', name=_ARM.name)
    layer = action.layers[0] if len(action.layers) else action.layers.new("Layer")
    strip = layer.strips[0] if len(layer.strips) else layer.strips.new(type='KEYFRAME')
    return strip.channelbag(slot, ensure=True)


def _fcurve(action, data_path, index, group):
    key = (action.name, data_path, index)
    fc = _FC_CACHE.get(key)
    if fc is not None:
        return fc
    if LAYERED:
        bag = _channelbag(action)
        fc = bag.fcurves.find(data_path, index=index)
        if fc is None:
            fc = bag.fcurves.new(data_path, index=index, group_name=group)
    else:
        fc = action.fcurves.find(data_path, index=index)
        if fc is None:
            fc = action.fcurves.new(data_path, index=index, action_group=group)
    _FC_CACHE[key] = fc
    return fc


def all_fcurves(action):
    if LAYERED:
        return list(_channelbag(action).fcurves)
    return list(action.fcurves)


def _insert(action, bone_name, prop, values, frame, handle_type, interpolation):
    path = 'pose.bones["%s"].%s' % (bone_name, prop)
    for i, v in enumerate(values):
        fc = _fcurve(action, path, i, bone_name)
        kp = fc.keyframe_points.insert(frame, float(v), options={'FAST'})
        kp.interpolation = interpolation
        kp.handle_left_type = handle_type
        kp.handle_right_type = handle_type


def set_key(action, bone_name, frame, loc=None, euler_deg=None,
            handle_type='AUTO_CLAMPED', interpolation='BEZIER'):
    """Key location and/or rotation on a pose bone.

    euler_deg is XYZ degrees, stored as a quaternion (kept sign-continuous
    with the previous key so slerp never takes the long way round).
    handle_type: 'AUTO_CLAMPED' for smooth ease, 'VECTOR' for sharp impacts.
    """
    _KEYED.setdefault(action.name, set()).add(bone_name)
    if loc is not None:
        _insert(action, bone_name, "location", loc, frame, handle_type, interpolation)
    if euler_deg is not None:
        q = Euler([math.radians(a) for a in euler_deg], 'XYZ').to_quaternion()
        prev = _LAST_QUAT.get((action.name, bone_name))
        if prev is not None:
            q.make_compatible(prev)
        _LAST_QUAT[(action.name, bone_name)] = q.copy()
        _insert(action, bone_name, "rotation_quaternion", q, frame, handle_type, interpolation)


def new_action(name, start, end):
    old = bpy.data.actions.get(name)
    if old is not None:
        bpy.data.actions.remove(old)
    act = bpy.data.actions.new(name)
    act.use_fake_user = True
    act.use_frame_range = True
    act.frame_start = start
    act.frame_end = end
    if LAYERED:
        _channelbag(act)
    return act


def finish_action(action, start, end):
    """Hold every untouched bone at rest so clips fully own the pose in Godot."""
    for b in BONES:
        if b not in _KEYED.get(action.name, set()):
            for f in (start, end):
                set_key(action, b, f, loc=(0, 0, 0), euler_deg=(0, 0, 0))
    for fc in all_fcurves(action):
        fc.update()


# --------------------------------------------------------------------------
# Helpers
# --------------------------------------------------------------------------


def lerp(a, b, t):
    return tuple(x + (y - x) * t for x, y in zip(a, b))


def exp_settle(t, k=5.0):
    """1 -> 0 over t in [0, 1], exponential, hitting exactly 0 at t = 1."""
    return (math.exp(-k * t) - math.exp(-k)) / (1.0 - math.exp(-k))


def mag_point_to_hand_loc(mag_loc, mag_euler_deg, mag_point):
    """IK_Hand_L pose location that puts the hand on a point of the posed mag.

    Assumes Magazine and IK_Hand_L share Weapon_Root as posed ancestor (the
    small Receiver kicks are ignored). Works for any bone rest orientation.
    """
    bones = _ARM.data.bones
    mag_rest = bones["Magazine"].matrix_local
    hand_rest = bones["IK_Hand_L"].matrix_local
    q = Euler([math.radians(a) for a in mag_euler_deg], 'XYZ').to_quaternion()
    p_mag = Vector(mag_loc) + q @ Vector(mag_point)
    p_arm = mag_rest @ p_mag
    delta = hand_rest.to_3x3().inverted() @ (p_arm - hand_rest.translation)
    return tuple(delta)


# --------------------------------------------------------------------------
# 1. VM_Idle_Breath (0-180, seamless)
# --------------------------------------------------------------------------


def build_idle():
    start, end = 0, 180
    act = new_action("VM_Idle_Breath", start, end)
    loop_s = (end - start) / FPS  # 3.0 s
    # Frequencies are snapped to whole cycles per loop so frame 180 == frame 0.
    # Z breath: 0.33 Hz -> 1 cycle (0.333 Hz). The X figure-eight runs at
    # half the breath rate (0.165 Hz) in the brief, which needs a 6 s loop; in
    # a 3 s loop the 1:2 Lissajous eight is kept by putting X on the 2nd
    # harmonic of the breath instead.
    z_cycles = max(1, round(0.33 * loop_s))
    x_cycles = 2 * z_cycles
    for f in range(start, end + 1, 3):
        ph = 2.0 * math.pi * (f - start) / (end - start)
        z = 0.0022 * math.sin(z_cycles * ph)
        x = 0.0014 * math.sin(x_cycles * ph)
        roll = 0.45 * math.sin(z_cycles * ph + math.pi / 3.0)
        pitch = 0.18 * math.sin(z_cycles * ph - math.pi / 2.0)  # breath tilt
        set_key(act, "Weapon_Root", f, loc=(x, 0.0, z), euler_deg=(pitch, roll, 0.0))
    finish_action(act, start, end)
    return act


# --------------------------------------------------------------------------
# 2. VM_Tactical_Sprint (0-36, seamless 2-step cycle)
# --------------------------------------------------------------------------


def build_sprint():
    start, end = 0, 36
    act = new_action("VM_Tactical_Sprint", start, end)
    bx, by, bz = -0.065, -0.035, 0.048
    brx, bry, brz = 36.0, -44.0, 26.0
    # frame: (dx, dz, yaw offset, handle)
    beats = [
        (0,  0.003,  0.006, -3.5, 'AUTO_CLAMPED'),   # airborne, swinging left->right
        (9,  0.000, -0.018,  0.0, 'VECTOR'),         # left foot impact
        (15, -0.003, 0.012,  5.5, 'AUTO_CLAMPED'),   # rebound + yaw swing
        (18, -0.003, 0.006,  3.5, 'AUTO_CLAMPED'),
        (27, 0.000, -0.018,  0.0, 'VECTOR'),         # right foot impact
        (33, 0.003,  0.012, -5.5, 'AUTO_CLAMPED'),   # rebound + yaw swing
        (36, 0.003,  0.006, -3.5, 'AUTO_CLAMPED'),   # == frame 0
    ]
    for f, dx, dz, yaw, ht in beats:
        set_key(act, "Weapon_Root", f, loc=(bx + dx, by, bz + dz),
                euler_deg=(brx, bry, brz + yaw), handle_type=ht)
    # Camera roll synced to footsteps (Y = roll around the forward axis).
    for f, roll, ht in [(0, 0.0, 'AUTO_CLAMPED'), (9, 0.8, 'VECTOR'),
                        (18, 0.0, 'AUTO_CLAMPED'), (27, -0.8, 'VECTOR'),
                        (36, 0.0, 'AUTO_CLAMPED')]:
        set_key(act, "Camera_Bone", f, loc=(0, 0, 0), euler_deg=(0.0, roll, 0.0),
                handle_type=ht)
    finish_action(act, start, end)
    return act


# --------------------------------------------------------------------------
# 3. VM_Reload_Tactical_Empty (0-126)
# --------------------------------------------------------------------------


def build_reload():
    start, end = 0, 126
    act = new_action("VM_Reload_Tactical_Empty", start, end)
    cant_rot = (14.0, -34.0, 12.0)
    cant_loc = (0.0, 0.0, 0.025)

    # --- Weapon_Root: cant in, react to eject / slam / bolt, settle out.
    wr = [
        (0,   (0, 0, 0),            (0, 0, 0),           'AUTO_CLAMPED'),
        (18,  cant_loc,             cant_rot,            'AUTO_CLAMPED'),
        (34,  (0, 0, 0.025),        cant_rot,            'AUTO_CLAMPED'),
        (37,  (0, 0, 0.029),        (15.2, -34, 12),     'AUTO_CLAMPED'),  # eject jolt
        (44,  cant_loc,             cant_rot,            'AUTO_CLAMPED'),
        (66,  (0.004, 0, 0.021),    (12.0, -36, 10.5),   'AUTO_CLAMPED'),  # tilt to meet mag
        (82,  (0.002, 0, 0.022),    (12.5, -35, 11),     'AUTO_CLAMPED'),
        (84,  (0.002, 0, 0.031),    (16.0, -35, 11),     'VECTOR'),        # slam push
        (90,  cant_loc,             cant_rot,            'AUTO_CLAMPED'),
        (102, cant_loc,             cant_rot,            'AUTO_CLAMPED'),
        (104, (0.003, 0, 0.022),    (13.0, -33, 12.5),   'VECTOR'),        # bolt drop
        (112, cant_loc,             cant_rot,            'AUTO_CLAMPED'),
    ]
    for f, loc, rot, ht in wr:
        set_key(act, "Weapon_Root", f, loc=loc, euler_deg=rot, handle_type=ht)
    # 113-126 exponential settle to rest.
    for f in (113, 115, 117, 119, 122, 126):
        s = exp_settle((f - 113) / (126 - 113))
        set_key(act, "Weapon_Root", f,
                loc=tuple(v * s for v in cant_loc),
                euler_deg=tuple(v * s for v in cant_rot))

    # --- Magazine: eject (33-48), fetch arc (49-78), slam (79-83).
    rest = ((0, 0, 0), (0, 0, 0))
    mag = [
        (0,  (0, 0, 0),           (0, 0, 0),      'AUTO_CLAMPED', 'BEZIER'),
        (33, (0, 0, 0),           (0, 0, 0),      'VECTOR',       'BEZIER'),
        (36, (0, 0, -0.018),      (3, 0, 0),      'AUTO_CLAMPED', 'BEZIER'),
        (41, (0, -0.01, -0.09),   (10, 0, 0),     'AUTO_CLAMPED', 'BEZIER'),
        (48, (0, -0.03, -0.32),   (22, 0, 0),     'VECTOR',       'CONSTANT'),  # gone
        (49, tuple(MAG_HIP_POUCH), (-25, 10, 35), 'AUTO_CLAMPED', 'BEZIER'),    # fresh mag
    ]
    # Fetch arc: quadratic Bezier hip pouch -> raised midpoint -> well entry.
    p0, p2 = Vector(MAG_HIP_POUCH), Vector(MAG_WELL_ENTRY)
    p1 = (p0 + p2) * 0.5 + Vector((0.02, -0.06, 0.12))
    r0, r2 = (-25.0, 10.0, 35.0), (8.0, 0.0, 0.0)
    for f in (55, 61, 67, 73):
        t = (f - 49) / (78 - 49)
        e = t * t * (3 - 2 * t)  # smoothstep timing
        p = (1 - e) ** 2 * p0 + 2 * (1 - e) * e * p1 + e * e * p2
        mag.append((f, tuple(p), lerp(r0, r2, e), 'AUTO_CLAMPED', 'BEZIER'))
    mag += [
        (78, tuple(MAG_WELL_ENTRY), r2,         'AUTO_CLAMPED', 'BEZIER'),
        (79, (0, 0, -0.052),        (7, 0, 0),  'AUTO_CLAMPED', 'BEZIER'),
        (83, (0, 0, 0),             (0, 0, 0),  'VECTOR',       'BEZIER'),  # seated
        (126, (0, 0, 0),            (0, 0, 0),  'AUTO_CLAMPED', 'BEZIER'),
    ]
    for f, loc, rot, ht, ip in mag:
        set_key(act, "Magazine", f, loc=loc, euler_deg=rot, handle_type=ht,
                interpolation=ip)

    # --- IK_Hand_L: reach, follow eject, fetch with the mag, slam, bolt release.
    def hand_on_mag(loc, rot, point=MAG_BASE):
        return mag_point_to_hand_loc(loc, rot, point)

    hand_rot_grip = (-10.0, 0.0, 15.0)
    hand = [
        (0,  (0, 0, 0),                                   (0, 0, 0),      'AUTO_CLAMPED'),
        (19, (0, 0, 0),                                   (0, 0, 0),      'AUTO_CLAMPED'),
        (30, hand_on_mag((0, 0, 0), (0, 0, 0)),           hand_rot_grip,  'AUTO_CLAMPED'),
        (32, hand_on_mag((0, 0, 0), (0, 0, 0)),           hand_rot_grip,  'AUTO_CLAMPED'),
        (35, hand_on_mag((0, 0, -0.01), (2, 0, 0)),       hand_rot_grip,  'AUTO_CLAMPED'),
        (42, lerp(hand_on_mag((0, 0, 0), (0, 0, 0)),
                  hand_on_mag(tuple(MAG_HIP_POUCH), (-25, 10, 35)), 0.55),
             (-20.0, 5.0, 25.0), 'AUTO_CLAMPED'),
        (49, hand_on_mag(tuple(MAG_HIP_POUCH), (-25, 10, 35)), (-30, 10, 35), 'AUTO_CLAMPED'),
    ]
    for f, loc, rot, _ht, _ip in mag:
        if 49 < f <= 83:
            hand.append((f, hand_on_mag(loc, rot), lerp((-30, 10, 35), hand_rot_grip,
                                                         min(1.0, (f - 49) / 29)),
                         'VECTOR' if f == 83 else 'AUTO_CLAMPED'))
    paddle = hand_on_mag((0, 0, 0), (0, 0, 0), BOLT_PADDLE)
    hover = (paddle[0] - 0.015, paddle[1] + 0.01, paddle[2] - 0.01)
    hand += [
        (90,  hand_on_mag((0, 0, 0), (0, 0, 0)),     hand_rot_grip,     'AUTO_CLAMPED'),
        (97,  hover,                                  (0, -20, 30),      'AUTO_CLAMPED'),
        (102, paddle,                                 (0, -25, 32),      'VECTOR'),  # strike
        (106, lerp(paddle, hover, 1.4),               (0, -18, 28),      'AUTO_CLAMPED'),
        (112, lerp(hover, (0, 0, 0), 0.5),            (0, -9, 14),       'AUTO_CLAMPED'),
    ]
    for f, loc, rot, ht in hand:
        set_key(act, "IK_Hand_L", f, loc=loc, euler_deg=rot, handle_type=ht)
    h_loc, h_rot = hand[-1][1], hand[-1][2]
    for f in (113, 116, 119, 122, 126):
        s = exp_settle((f - 112) / (126 - 112))
        set_key(act, "IK_Hand_L", f, loc=tuple(v * s for v in h_loc),
                euler_deg=tuple(v * s for v in h_rot))

    # --- Receiver: eject kick and slam spring (Z).
    for f, z, ht in [(0, 0, 'AUTO_CLAMPED'), (34, 0, 'AUTO_CLAMPED'),
                     (35, 0.007, 'VECTOR'), (39, 0, 'AUTO_CLAMPED'),
                     (83, 0, 'VECTOR'), (84, 0.015, 'VECTOR'),
                     (87, -0.004, 'AUTO_CLAMPED'), (90, 0, 'AUTO_CLAMPED'),
                     (126, 0, 'AUTO_CLAMPED')]:
        set_key(act, "Receiver", f, loc=(0, 0, z), euler_deg=(0, 0, 0), handle_type=ht)

    # --- Bolt_Carrier: locked back (empty), snaps home 102 -> 105.
    for f, y in [(0, -0.068), (102, -0.068), (105, 0.0), (126, 0.0)]:
        set_key(act, "Bolt_Carrier", f, loc=(0, y, 0), euler_deg=(0, 0, 0),
                handle_type='VECTOR')

    # --- Camera_Bone: slam pitch kick, bolt roll punch + X shake.
    cam = [
        (0,   (0, 0, 0),       (0, 0, 0),    'AUTO_CLAMPED'),
        (83,  (0, 0, 0),       (0, 0, 0),    'AUTO_CLAMPED'),
        (85,  (0, 0, 0),       (1.3, 0, 0),  'VECTOR'),
        (92,  (0, 0, 0),       (0, 0, 0),    'AUTO_CLAMPED'),
        (102, (0, 0, 0),       (0, 0, 0),    'AUTO_CLAMPED'),
        (104, (0.004, 0, 0),   (0, -1.1, 0), 'VECTOR'),
        (107, (-0.0015, 0, 0), (0, 0.35, 0), 'AUTO_CLAMPED'),
        (112, (0, 0, 0),       (0, 0, 0),    'AUTO_CLAMPED'),
        (126, (0, 0, 0),       (0, 0, 0),    'AUTO_CLAMPED'),
    ]
    for f, loc, rot, ht in cam:
        set_key(act, "Camera_Bone", f, loc=loc, euler_deg=rot, handle_type=ht)

    finish_action(act, start, end)
    return act


# --------------------------------------------------------------------------
# 4. VM_ADS_In (0-14)
# --------------------------------------------------------------------------


def build_ads_in():
    start, end = 0, 14
    act = new_action("VM_ADS_In", start, end)
    hip_loc, hip_rot = (0.082, 0.0, -0.064), (1.5, -2.0, 1.2)
    ads_loc, ads_rot = (0.0, 0.045, -0.024), (0.0, 0.0, 0.0)
    set_key(act, "Weapon_Root", 0, loc=hip_loc, euler_deg=hip_rot)
    # Fast ease-out: 72% of the travel done by frame 5.
    set_key(act, "Weapon_Root", 5, loc=lerp(hip_loc, ads_loc, 0.72),
            euler_deg=lerp(hip_rot, ads_rot, 0.72))
    set_key(act, "Weapon_Root", 11, loc=ads_loc, euler_deg=ads_rot)
    set_key(act, "Weapon_Root", 12, loc=(ads_loc[0] - 0.002, ads_loc[1], ads_loc[2]),
            euler_deg=ads_rot)
    set_key(act, "Weapon_Root", 14, loc=ads_loc, euler_deg=ads_rot)
    finish_action(act, start, end)
    return act


# --------------------------------------------------------------------------
# NLA + export
# --------------------------------------------------------------------------


def push_to_nla(obj, actions):
    ad = obj.animation_data or obj.animation_data_create()
    ad.action = None
    names = {a.name for a in actions}
    for tr in list(ad.nla_tracks):
        if tr.name in names:
            ad.nla_tracks.remove(tr)
    for act in actions:
        tr = ad.nla_tracks.new()
        tr.name = act.name
        tr.mute = False
        strip = tr.strips.new(act.name, int(act.frame_range[0]), act)
        if LAYERED and hasattr(strip, "action_slot") and strip.action_slot is None \
                and len(act.slots):
            strip.action_slot = act.slots[0]
        strip.action_frame_start, strip.action_frame_end = act.frame_range
        strip.extrapolation = 'NOTHING'
        strip.mute = False


def export_glb(path):
    bpy.ops.export_scene.gltf(
        filepath=path,
        export_format='GLB',
        use_selection=False,
        export_animations=True,
        export_animation_mode='ACTIONS',
        export_force_sampling=True,
        export_frame_range=False,
        export_nla_strips=True,
    )
    print("[vm_anims] Exported", path)


def main():
    global _ARM
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    export_path = argv[argv.index("--export") + 1] if "--export" in argv else None

    scene = bpy.context.scene
    scene.render.fps = FPS
    scene.render.fps_base = 1.0

    _ARM = get_or_build_armature()
    _ARM.animation_data_create()
    _FC_CACHE.clear()
    _LAST_QUAT.clear()
    _KEYED.clear()

    actions = [build_idle(), build_sprint(), build_reload(), build_ads_in()]
    push_to_nla(_ARM, actions)
    scene.frame_start, scene.frame_end = 0, 180
    for a in actions:
        print("[vm_anims] Built action %s frames %d-%d" % (
            a.name, a.frame_range[0], a.frame_range[1]))
    if export_path:
        export_glb(export_path)


if __name__ == "__main__":
    main()

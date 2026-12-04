"""Hand-authored zombie animation clips.

Each clip is a function ``sample(t) -> pose`` built from key poses (see
``Track``) rather than from sine waves: the pelvis, spine, chest, head and arms
are keyed at the eight classic gait phases (contact / loading / mid-stance /
late stance, for each leg) and evaluated with Catmull-Rom splines, with a
per-joint phase lag so the upper body drags behind the hips (overlapping
action).  Legs are solved with two-bone IK against an authored foot path, so
the planted foot does not slide.

Pose dictionary returned by ``sample``:
    hips_off   np.array(3)   hips translation from rest, Godot space, metres
    rot        {joint: (x, y, z)}  parent-relative Euler deltas (Godot YXZ)
    foot_g     {"FootL": (x,y,z), "FootR": (x,y,z)}  foot orientation in
               character space (so feet stay flat on the ground)
    leg        {"L": (ankle, knee_pole), "R": ...}  character space, metres
    leg_w      {"L": float, "R": float}  1 = drive the leg from the IK target,
               0 = use the Euler deltas in ``rot``
    contact    {"L": float, "R": float}  1 = foot is planted on the ground
"""

import math

import numpy as np

from zombie_anim_lib import (JOINTS, Track, V, keys, lerp, loop_keys, phase_keys,
                             smoothstep)

PI = math.pi
TAU = math.pi * 2.0

# Reference geometry of assets/models/zombie_walker.glb (filled in by the
# exporter so the clip definitions stay readable).
GEOM = {"ankle_h": 0.1209, "hip_h": 0.9286, "leg": 0.8524, "hips_y": 0.9586}


def set_geom(g):
    GEOM.update(g)


def P(joint, x=0.0, y=0.0, z=0.0):
    return (joint, (x, y, z))


# ---------------------------------------------------------------------------
# Locomotion foot path
# ---------------------------------------------------------------------------
def gait_foot(u, duty, fwd, back, lift, heel, side, ankle_h,
              strike_pitch=0.30, toe_pitch=0.62, drag=0.0, toe_out=0.0):
    """Foot path for one leg over a normalised cycle (u = 0 at heel strike).

    ``fwd``/``back`` are how far ahead of / behind the hip the ankle sits at
    heel strike / toe-off; ``fwd + back`` must equal ``duty * stride`` so the
    planted foot travels exactly as far as the body does.
    """
    u = u % 1.0
    edge = 0.07
    if u < duty:
        s = u / duty
        f = fwd + (-back - fwd) * s
        hl = heel * smoothstep(0.55, 1.0, s)
        y = ankle_h + hl
        pitch = strike_pitch * (1.0 - smoothstep(0.0, 0.2, s)) - toe_pitch * smoothstep(0.5, 1.0, s)
        c = min(1.0, s / edge)
    else:
        s = (u - duty) / (1.0 - duty)
        e = smoothstep(0.0, 1.0, s)
        f = -back + (fwd + back) * e
        y = ankle_h + heel * (1.0 - smoothstep(0.0, 0.35, s)) \
            + lift * math.sin(PI * s) * (1.0 - drag)
        pitch = -toe_pitch * (1.0 - smoothstep(0.0, 0.45, s)) + strike_pitch * smoothstep(0.7, 1.0, s)
        c = max(0.0, 1.0 - s / edge)
    # a dragged foot never really leaves the ground
    if drag > 0.0:
        y = ankle_h + (y - ankle_h) * (1.0 - 0.75 * drag)
        c = max(c, 0.35 * drag)
    return np.array([side, y, -f]), c, pitch, toe_out


def body_from_phase(tracks, u):
    """Evaluate a dict of phase tracks with per-joint lag already applied."""
    out = {}
    for name, (trk, lag) in tracks.items():
        out[name] = trk(u - lag)
    return out


def build_gait(name, length, speed, legs, body, arms, head_extra=None, jaw=None,
               stride=None, note=""):
    """Assemble a looping locomotion clip from per-leg and per-body key data."""
    stride = stride if stride is not None else speed * length

    def sample(t):
        u = (t / length) % 1.0
        pose = {"rot": {}, "foot_g": {}, "leg": {}, "leg_w": {}, "contact": {}}
        for side, sfx, off in (("L", "L", 0.0), ("R", "R", 0.5)):
            lp = legs[sfx]
            uu = (u + off) % 1.0
            ankle, c, pitch, toe_out = gait_foot(
                uu, lp["duty"], lp["fwd"], lp["back"], lp["lift"], lp["heel"],
                lp["side"], GEOM["ankle_h"], lp.get("strike_pitch", 0.30),
                lp.get("toe_pitch", 0.62), lp.get("drag", 0.0))
            pole = np.array([lp["side"] * lp.get("knee_out", 1.0), lp.get("pole_y", 0.52),
                             -lp.get("pole_fwd", 0.9)])
            pose["leg"][side] = (ankle, pole)
            pose["leg_w"][side] = 1.0
            pose["contact"][side] = c
            pose["foot_g"]["Foot" + sfx] = np.array([pitch, lp.get("foot_yaw", 0.0) + toe_out, 0.0])
        b = body_from_phase(body, u)
        pose["hips_off"] = b["hips_off"]
        for j in JOINTS:
            pose["rot"][j] = b.get(j, np.zeros(3))
        a = body_from_phase(arms, u)
        for j, v in a.items():
            pose["rot"][j] = v
        if jaw is not None:
            pose["rot"]["Jaw"] = np.array([jaw(u), 0.0, 0.0])
        if head_extra is not None:
            pose["rot"]["Head"] = pose["rot"]["Head"] + head_extra(t)
        return pose

    return dict(name=name, length=length, loop=True, speed=speed, stride=stride,
                sample=sample, kind="locomotion", note=note)


# ---------------------------------------------------------------------------
# Shared upper-body helpers
# ---------------------------------------------------------------------------
def eight(a, b, c, d, e, f, g, h):
    return [a, b, c, d, e, f, g, h]


def vec8(*vals):
    return [tuple(v) for v in vals]


# ---------------------------------------------------------------------------
# 1. idle_a - heavy breathing, slow weight shift, arms half raised
# ---------------------------------------------------------------------------
def idle_a():
    L = 5.2

    def sample(t):
        b = math.sin(t * TAU / L * 2.0)          # breathing, 2 breaths per loop
        shift = math.sin(t * TAU / L)            # weight shift, 1 per loop
        sway = math.sin(t * TAU / L + 1.1)
        pose = {"rot": {}, "foot_g": {}, "leg": {}, "leg_w": {}, "contact": {}}
        for side, sfx, sx in (("L", "L", -1.0), ("R", "R", 1.0)):
            load = shift * sx
            ankle = np.array([sx * 0.135, GEOM["ankle_h"], -0.02 - 0.03 * sx * 0.5 + 0.02 * load])
            pole = np.array([sx * 0.16, 0.52, -0.9])
            pose["leg"][side] = (ankle, pole)
            pose["leg_w"][side] = 1.0
            pose["contact"][side] = 1.0
            pose["foot_g"]["Foot" + sfx] = np.array([0.0, sx * 0.16, 0.0])
        pose["hips_off"] = np.array([0.032 * shift, -0.035 + 0.006 * b, 0.01 * sway])
        pose["rot"]["Hips"] = np.array([-0.03, -0.05 * shift, -0.045 * shift])
        pose["rot"]["Spine"] = np.array([-0.20 + 0.035 * b, 0.03 * shift, 0.03 * shift])
        pose["rot"]["Chest"] = np.array([-0.14 + 0.03 * b, 0.04 * sway, 0.02 * shift])
        pose["rot"]["Head"] = np.array([0.16 - 0.03 * b + 0.04 * math.sin(t * 1.7),
                                        0.16 * math.sin(t * 0.9), 0.18 + 0.07 * math.sin(t * 1.3)])
        pose["rot"]["Jaw"] = np.array([-0.10 - 0.12 * max(0.0, math.sin(t * 2.1)), 0.0, 0.0])
        pose["rot"]["UpperArmL"] = np.array([0.72 + 0.05 * b + 0.05 * sway, 0.0, -0.16])
        pose["rot"]["ForearmL"] = np.array([0.52 + 0.06 * math.sin(t * 1.4), 0.0, 0.0])
        pose["rot"]["HandL"] = np.array([-0.22 + 0.14 * math.sin(t * 2.7), 0.0, 0.0])
        pose["rot"]["UpperArmR"] = np.array([0.42 - 0.04 * b - 0.06 * sway, 0.0, 0.20])
        pose["rot"]["ForearmR"] = np.array([0.66 + 0.05 * math.sin(t * 1.1 + 1.0), 0.0, 0.0])
        pose["rot"]["HandR"] = np.array([-0.10 + 0.12 * math.sin(t * 2.3 + 0.6), 0.0, 0.0])
        return pose

    return dict(name="idle_a", length=L, loop=True, speed=0.0, sample=sample, kind="idle")


# ---------------------------------------------------------------------------
# 2. idle_b - head lolls, one arm dangles and twitches
# ---------------------------------------------------------------------------
def idle_b():
    L = 6.4

    def sample(t):
        b = math.sin(t * TAU / L * 3.0)
        roll = math.sin(t * TAU / L)
        twitch = 0.0
        ph = (t / L * 3.0) % 1.0
        if ph < 0.06:
            twitch = math.sin(ph / 0.06 * PI)
        pose = {"rot": {}, "foot_g": {}, "leg": {}, "leg_w": {}, "contact": {}}
        for side, sfx, sx in (("L", "L", -1.0), ("R", "R", 1.0)):
            ankle = np.array([sx * 0.15, GEOM["ankle_h"], 0.03 * sx])
            pose["leg"][side] = (ankle, np.array([sx * 0.18, 0.52, -0.9]))
            pose["leg_w"][side] = 1.0
            pose["contact"][side] = 1.0
            pose["foot_g"]["Foot" + sfx] = np.array([0.0, sx * 0.22, 0.0])
        pose["hips_off"] = np.array([0.045 * roll, -0.05 + 0.005 * b, 0.0])
        pose["rot"]["Hips"] = np.array([-0.02, 0.04 * roll, -0.06 * roll])
        pose["rot"]["Spine"] = np.array([-0.16 + 0.03 * b, -0.05 * roll, 0.09 * roll])
        pose["rot"]["Chest"] = np.array([-0.10 + 0.025 * b, -0.04 * roll, 0.07 * roll])
        pose["rot"]["Head"] = np.array([0.05 + 0.06 * math.sin(t * 0.8),
                                        0.28 * math.sin(t * 0.55) + 0.5 * twitch,
                                        -0.34 + 0.12 * math.sin(t * 0.7) + 0.3 * twitch])
        pose["rot"]["Jaw"] = np.array([-0.16 - 0.2 * max(0.0, math.sin(t * 1.7)), 0.0, 0.0])
        pose["rot"]["UpperArmL"] = np.array([0.10 + 0.06 * b + 0.25 * twitch, 0.0, -0.10])
        pose["rot"]["ForearmL"] = np.array([0.20 + 0.05 * math.sin(t * 1.9), 0.0, 0.0])
        pose["rot"]["HandL"] = np.array([0.10 + 0.2 * twitch, 0.0, 0.0])
        pose["rot"]["UpperArmR"] = np.array([1.05 + 0.06 * b, 0.0, 0.12])
        pose["rot"]["ForearmR"] = np.array([0.34 + 0.07 * math.sin(t * 1.3), 0.0, 0.0])
        pose["rot"]["HandR"] = np.array([-0.28 + 0.16 * math.sin(t * 3.1), 0.0, 0.0])
        return pose

    return dict(name="idle_b", length=L, loop=True, speed=0.0, sample=sample, kind="idle")


# ---------------------------------------------------------------------------
# 3. idle_c - doubled over, slow torso turn, jaw working
# ---------------------------------------------------------------------------
def idle_c():
    L = 4.4

    def sample(t):
        b = math.sin(t * TAU / L * 2.0)
        turn = math.sin(t * TAU / L)
        pose = {"rot": {}, "foot_g": {}, "leg": {}, "leg_w": {}, "contact": {}}
        for side, sfx, sx in (("L", "L", -1.0), ("R", "R", 1.0)):
            ankle = np.array([sx * 0.12, GEOM["ankle_h"], -0.05 * sx])
            pose["leg"][side] = (ankle, np.array([sx * 0.15, 0.52, -0.9]))
            pose["leg_w"][side] = 1.0
            pose["contact"][side] = 1.0
            pose["foot_g"]["Foot" + sfx] = np.array([0.0, sx * 0.10, 0.0])
        pose["hips_off"] = np.array([0.02 * turn, -0.09 + 0.006 * b, -0.03])
        pose["rot"]["Hips"] = np.array([-0.14, 0.10 * turn, -0.03 * turn])
        pose["rot"]["Spine"] = np.array([-0.34 + 0.04 * b, 0.08 * turn, 0.04 * turn])
        pose["rot"]["Chest"] = np.array([-0.26 + 0.03 * b, 0.12 * turn, 0.0])
        pose["rot"]["Head"] = np.array([0.34 + 0.05 * math.sin(t * 1.5), 0.22 * turn, 0.24])
        pose["rot"]["Jaw"] = np.array([-0.12 - 0.26 * abs(math.sin(t * 2.6)), 0.0, 0.0])
        pose["rot"]["UpperArmL"] = np.array([0.36 + 0.05 * b, 0.0, -0.14])
        pose["rot"]["ForearmL"] = np.array([0.42, 0.0, 0.0])
        pose["rot"]["HandL"] = np.array([-0.12 + 0.1 * math.sin(t * 2.9), 0.0, 0.0])
        pose["rot"]["UpperArmR"] = np.array([0.30 + 0.05 * b, 0.0, 0.16])
        pose["rot"]["ForearmR"] = np.array([0.48, 0.0, 0.0])
        pose["rot"]["HandR"] = np.array([-0.16 + 0.1 * math.sin(t * 2.4 + 1.0), 0.0, 0.0])
        return pose

    return dict(name="idle_c", length=L, loop=True, speed=0.0, sample=sample, kind="idle")


# ---------------------------------------------------------------------------
# 4. walk_a - the classic shamble (left leg sound, right leg dragging)
# ---------------------------------------------------------------------------
def walk_a():
    L = 1.15
    speed = 1.2
    stride = speed * L                      # 1.38 m per two-step cycle
    legs = {
        "L": dict(duty=0.66, fwd=0.35, back=0.56, lift=0.11, heel=0.09, side=-0.13, knee_out=1.1),
        "R": dict(duty=0.55, fwd=0.29, back=0.47, lift=0.05, heel=0.07, side=0.15, knee_out=1.3,
                  drag=0.6, toe_pitch=0.35, strike_pitch=0.08),
    }
    # phase keys: u=0 left heel strike, 0.5 right heel strike
    body = {
        "hips_off": (phase_keys(vec8(
            (0.000, -0.072, 0.000), (-0.034, -0.084, -0.004), (-0.052, -0.050, -0.004),
            (-0.030, -0.034, 0.000), (0.006, -0.078, 0.004), (0.036, -0.094, 0.006),
            (0.054, -0.056, 0.004), (0.030, -0.036, 0.000))), 0.0),
        "Hips": (phase_keys(vec8(
            (-0.07, -0.10, 0.000), (-0.07, -0.06, -0.055), (-0.06, 0.00, -0.095),
            (-0.06, 0.06, -0.055), (-0.07, 0.11, 0.000), (-0.08, 0.06, 0.065),
            (-0.07, 0.00, 0.100), (-0.07, -0.06, 0.060))), 0.0),
        "Spine": (phase_keys(vec8(
            (-0.26, 0.06, 0.02), (-0.28, 0.03, 0.04), (-0.25, -0.02, 0.05),
            (-0.24, -0.05, 0.03), (-0.27, -0.07, -0.02), (-0.30, -0.03, -0.05),
            (-0.27, 0.02, -0.06), (-0.25, 0.05, -0.03))), 0.03),
        "Chest": (phase_keys(vec8(
            (-0.16, 0.09, 0.02), (-0.18, 0.05, 0.03), (-0.15, 0.00, 0.04),
            (-0.14, -0.05, 0.02), (-0.17, -0.10, -0.02), (-0.20, -0.05, -0.04),
            (-0.16, 0.00, -0.05), (-0.15, 0.05, -0.02))), 0.06),
        "Head": (phase_keys(vec8(
            (0.22, -0.06, 0.20), (0.20, -0.03, 0.24), (0.16, 0.02, 0.26),
            (0.15, 0.05, 0.22), (0.18, 0.08, 0.14), (0.22, 0.04, 0.10),
            (0.20, -0.02, 0.12), (0.22, -0.05, 0.17))), 0.10),
    }
    arms = {
        # left arm reaches out and gropes; it lags the legs noticeably
        "UpperArmL": (phase_keys(vec8(
            (1.24, 0.0, -0.14), (1.30, 0.0, -0.16), (1.34, 0.0, -0.18),
            (1.30, 0.0, -0.17), (1.22, 0.0, -0.14), (1.16, 0.0, -0.12),
            (1.18, 0.0, -0.12), (1.22, 0.0, -0.13))), 0.12),
        "ForearmL": (phase_keys(vec8(
            (0.30, 0, 0), (0.24, 0, 0), (0.18, 0, 0), (0.22, 0, 0),
            (0.32, 0, 0), (0.40, 0, 0), (0.42, 0, 0), (0.36, 0, 0))), 0.14),
        "HandL": (phase_keys(vec8(
            (-0.28, 0, 0), (-0.20, 0, 0), (-0.34, 0, 0), (-0.24, 0, 0),
            (-0.16, 0, 0), (-0.30, 0, 0), (-0.22, 0, 0), (-0.32, 0, 0))), 0.16),
        # right arm hangs and swings with the step
        "UpperArmR": (phase_keys(vec8(
            (0.20, 0.0, 0.10), (0.10, 0.0, 0.11), (-0.06, 0.0, 0.12),
            (-0.16, 0.0, 0.11), (-0.18, 0.0, 0.10), (-0.06, 0.0, 0.10),
            (0.12, 0.0, 0.10), (0.24, 0.0, 0.10))), 0.10),
        "ForearmR": (phase_keys(vec8(
            (0.16, 0, 0), (0.20, 0, 0), (0.28, 0, 0), (0.34, 0, 0),
            (0.36, 0, 0), (0.30, 0, 0), (0.22, 0, 0), (0.16, 0, 0))), 0.13),
        "HandR": (phase_keys(vec8(
            (0.10, 0, 0), (0.02, 0, 0), (-0.10, 0, 0), (-0.06, 0, 0),
            (0.06, 0, 0), (0.12, 0, 0), (0.04, 0, 0), (0.10, 0, 0))), 0.16),
    }

    def jaw(u):
        return -0.12 - 0.22 * max(0.0, math.sin(u * TAU * 2.0))

    def head_extra(t):
        return np.array([0.03 * math.sin(t * 3.1), 0.0, 0.04 * math.sin(t * 2.3)])

    return build_gait("walk_a", L, speed, legs, body, arms, head_extra, jaw, stride,
                      note="shamble, right leg drags")


# ---------------------------------------------------------------------------
# 5. walk_limp - heavier limp, torso folded over the bad side
# ---------------------------------------------------------------------------
def walk_limp():
    L = 1.05
    speed = 1.6
    stride = speed * L
    legs = {
        "L": dict(duty=0.62, fwd=0.40, back=0.64, lift=0.13, heel=0.11, side=-0.12, knee_out=1.0),
        "R": dict(duty=0.50, fwd=0.30, back=0.54, lift=0.03, heel=0.05, side=0.16, knee_out=1.5,
                  drag=0.85, toe_pitch=0.25, strike_pitch=0.0),
    }
    body = {
        "hips_off": (phase_keys(vec8(
            (0.000, -0.060, 0.000), (-0.030, -0.075, -0.006), (-0.045, -0.040, -0.006),
            (-0.026, -0.028, 0.000), (0.010, -0.105, 0.010), (0.046, -0.135, 0.014),
            (0.064, -0.070, 0.010), (0.034, -0.036, 0.002))), 0.0),
        "Hips": (phase_keys(vec8(
            (-0.05, -0.13, 0.000), (-0.05, -0.08, -0.050), (-0.04, 0.00, -0.085),
            (-0.04, 0.08, -0.050), (-0.06, 0.15, 0.020), (-0.10, 0.08, 0.115),
            (-0.08, 0.00, 0.150), (-0.06, -0.08, 0.085))), 0.0),
        "Spine": (phase_keys(vec8(
            (-0.22, 0.07, -0.03), (-0.24, 0.04, -0.02), (-0.22, -0.01, 0.00),
            (-0.21, -0.06, -0.02), (-0.28, -0.09, -0.12), (-0.36, -0.04, -0.20),
            (-0.32, 0.02, -0.20), (-0.26, 0.06, -0.12))), 0.03),
        "Chest": (phase_keys(vec8(
            (-0.14, 0.10, -0.03), (-0.16, 0.05, -0.02), (-0.13, 0.00, 0.00),
            (-0.12, -0.05, -0.02), (-0.18, -0.11, -0.10), (-0.24, -0.05, -0.16),
            (-0.19, 0.01, -0.15), (-0.16, 0.06, -0.09))), 0.06),
        "Head": (phase_keys(vec8(
            (0.16, -0.08, -0.06), (0.14, -0.04, -0.08), (0.10, 0.01, -0.08),
            (0.10, 0.05, -0.06), (0.02, 0.10, -0.22), (0.06, 0.06, -0.32),
            (0.12, 0.00, -0.30), (0.16, -0.06, -0.18))), 0.10),
    }
    arms = {
        "UpperArmL": (phase_keys(vec8(
            (0.34, 0.0, -0.16), (0.22, 0.0, -0.17), (0.06, 0.0, -0.18),
            (-0.10, 0.0, -0.17), (-0.16, 0.0, -0.15), (-0.04, 0.0, -0.15),
            (0.16, 0.0, -0.15), (0.32, 0.0, -0.16))), 0.10),
        "ForearmL": (phase_keys(vec8(
            (0.30, 0, 0), (0.36, 0, 0), (0.44, 0, 0), (0.50, 0, 0),
            (0.52, 0, 0), (0.46, 0, 0), (0.38, 0, 0), (0.32, 0, 0))), 0.13),
        "HandL": (phase_keys(vec8(
            (0.06, 0, 0), (-0.04, 0, 0), (-0.12, 0, 0), (-0.08, 0, 0),
            (0.02, 0, 0), (0.10, 0, 0), (0.04, 0, 0), (0.08, 0, 0))), 0.16),
        "UpperArmR": (phase_keys(vec8(
            (1.06, 0.0, 0.20), (1.14, 0.0, 0.22), (1.20, 0.0, 0.24),
            (1.14, 0.0, 0.22), (1.02, 0.0, 0.18), (0.94, 0.0, 0.16),
            (0.96, 0.0, 0.17), (1.02, 0.0, 0.19))), 0.12),
        "ForearmR": (phase_keys(vec8(
            (0.36, 0, 0), (0.28, 0, 0), (0.22, 0, 0), (0.28, 0, 0),
            (0.40, 0, 0), (0.48, 0, 0), (0.50, 0, 0), (0.42, 0, 0))), 0.14),
        "HandR": (phase_keys(vec8(
            (-0.30, 0, 0), (-0.22, 0, 0), (-0.34, 0, 0), (-0.26, 0, 0),
            (-0.18, 0, 0), (-0.28, 0, 0), (-0.24, 0, 0), (-0.30, 0, 0))), 0.16),
    }

    def jaw(u):
        return -0.20 - 0.25 * max(0.0, math.sin(u * TAU * 2.0 + 0.6))

    return build_gait("walk_limp", L, speed, legs, body, arms, None, jaw, stride,
                      note="heavy limp, folded over the bad side")


# ---------------------------------------------------------------------------
# 6. walk_b - the fast lurching walk the game actually uses at ~2.8 m/s
# ---------------------------------------------------------------------------
def walk_b():
    L = 0.72
    speed = 2.8
    stride = speed * L
    legs = {
        "L": dict(duty=0.50, fwd=0.44, back=0.52, lift=0.15, heel=0.12, side=-0.115, knee_out=1.0),
        "R": dict(duty=0.46, fwd=0.42, back=0.51, lift=0.12, heel=0.11, side=0.125, knee_out=1.1),
    }
    body = {
        "hips_off": (phase_keys(vec8(
            (0.000, -0.085, 0.000), (-0.026, -0.105, -0.006), (-0.040, -0.062, -0.006),
            (-0.022, -0.046, 0.000), (0.004, -0.088, 0.006), (0.028, -0.110, 0.008),
            (0.042, -0.064, 0.006), (0.022, -0.048, 0.000))), 0.0),
        "Hips": (phase_keys(vec8(
            (-0.16, -0.16, 0.000), (-0.16, -0.10, -0.045), (-0.14, 0.00, -0.075),
            (-0.14, 0.10, -0.045), (-0.16, 0.17, 0.000), (-0.17, 0.10, 0.050),
            (-0.15, 0.00, 0.080), (-0.15, -0.10, 0.045))), 0.0),
        "Spine": (phase_keys(vec8(
            (-0.34, 0.10, 0.02), (-0.37, 0.06, 0.03), (-0.33, 0.00, 0.04),
            (-0.31, -0.07, 0.02), (-0.35, -0.11, -0.02), (-0.38, -0.06, -0.04),
            (-0.34, 0.00, -0.05), (-0.32, 0.07, -0.02))), 0.03),
        "Chest": (phase_keys(vec8(
            (-0.20, 0.14, 0.02), (-0.23, 0.08, 0.03), (-0.19, 0.00, 0.04),
            (-0.17, -0.08, 0.02), (-0.21, -0.15, -0.02), (-0.24, -0.08, -0.04),
            (-0.20, 0.00, -0.05), (-0.18, 0.08, -0.02))), 0.06),
        "Head": (phase_keys(vec8(
            (0.34, -0.10, 0.16), (0.30, -0.05, 0.20), (0.24, 0.02, 0.22),
            (0.22, 0.07, 0.18), (0.28, 0.12, 0.10), (0.34, 0.06, 0.06),
            (0.30, -0.02, 0.08), (0.32, -0.08, 0.13))), 0.10),
    }
    arms = {
        "UpperArmL": (phase_keys(vec8(
            (1.10, 0.0, -0.16), (1.30, 0.0, -0.20), (1.44, 0.0, -0.22),
            (1.36, 0.0, -0.20), (1.14, 0.0, -0.16), (0.96, 0.0, -0.13),
            (0.94, 0.0, -0.13), (1.02, 0.0, -0.15))), 0.10),
        "ForearmL": (phase_keys(vec8(
            (0.50, 0, 0), (0.36, 0, 0), (0.22, 0, 0), (0.26, 0, 0),
            (0.46, 0, 0), (0.62, 0, 0), (0.66, 0, 0), (0.58, 0, 0))), 0.12),
        "HandL": (phase_keys(vec8(
            (-0.26, 0, 0), (-0.16, 0, 0), (-0.34, 0, 0), (-0.24, 0, 0),
            (-0.12, 0, 0), (-0.28, 0, 0), (-0.20, 0, 0), (-0.30, 0, 0))), 0.14),
        "UpperArmR": (phase_keys(vec8(
            (0.94, 0.0, 0.13), (0.78, 0.0, 0.13), (0.82, 0.0, 0.14),
            (1.00, 0.0, 0.16), (1.24, 0.0, 0.20), (1.42, 0.0, 0.22),
            (1.38, 0.0, 0.20), (1.18, 0.0, 0.16))), 0.10),
        "ForearmR": (phase_keys(vec8(
            (0.66, 0, 0), (0.60, 0, 0), (0.50, 0, 0), (0.38, 0, 0),
            (0.26, 0, 0), (0.22, 0, 0), (0.30, 0, 0), (0.48, 0, 0))), 0.12),
        "HandR": (phase_keys(vec8(
            (-0.20, 0, 0), (-0.28, 0, 0), (-0.14, 0, 0), (-0.24, 0, 0),
            (-0.32, 0, 0), (-0.18, 0, 0), (-0.26, 0, 0), (-0.16, 0, 0))), 0.14),
    }

    def jaw(u):
        return -0.22 - 0.34 * max(0.0, math.sin(u * TAU * 2.0 + 0.4))

    return build_gait("walk_b", L, speed, legs, body, arms, None, jaw, stride,
                      note="fast lurching walk")


# ---------------------------------------------------------------------------
# 7. run - rabid lurch, arms clawing forward
# ---------------------------------------------------------------------------
def run():
    L = 0.60
    speed = 4.0
    stride = speed * L
    legs = {
        "L": dict(duty=0.35, fwd=0.32, back=0.52, lift=0.26, heel=0.14, side=-0.10, knee_out=0.9,
                  strike_pitch=0.12, toe_pitch=0.75),
        "R": dict(duty=0.35, fwd=0.32, back=0.52, lift=0.26, heel=0.14, side=0.10, knee_out=0.9,
                  strike_pitch=0.12, toe_pitch=0.75),
    }
    body = {
        "hips_off": (phase_keys(vec8(
            (0.000, -0.075, 0.000), (-0.016, -0.105, -0.008), (-0.024, -0.060, -0.008),
            (-0.012, -0.030, 0.000), (0.004, -0.078, 0.008), (0.018, -0.108, 0.010),
            (0.026, -0.062, 0.008), (0.012, -0.032, 0.000))), 0.0),
        "Hips": (phase_keys(vec8(
            (-0.24, -0.20, 0.000), (-0.25, -0.12, -0.035), (-0.22, 0.00, -0.055),
            (-0.21, 0.12, -0.035), (-0.24, 0.21, 0.000), (-0.26, 0.12, 0.040),
            (-0.23, 0.00, 0.060), (-0.22, -0.12, 0.035))), 0.0),
        "Spine": (phase_keys(vec8(
            (-0.40, 0.13, 0.02), (-0.44, 0.08, 0.03), (-0.38, 0.00, 0.03),
            (-0.36, -0.09, 0.02), (-0.41, -0.14, -0.02), (-0.45, -0.08, -0.03),
            (-0.39, 0.00, -0.04), (-0.37, 0.09, -0.02))), 0.03),
        "Chest": (phase_keys(vec8(
            (-0.22, 0.18, 0.02), (-0.26, 0.10, 0.03), (-0.20, 0.00, 0.03),
            (-0.18, -0.10, 0.02), (-0.23, -0.19, -0.02), (-0.27, -0.10, -0.03),
            (-0.21, 0.00, -0.04), (-0.19, 0.10, -0.02))), 0.06),
        "Head": (phase_keys(vec8(
            (0.52, -0.14, 0.10), (0.48, -0.08, 0.14), (0.42, 0.02, 0.16),
            (0.40, 0.09, 0.12), (0.46, 0.16, 0.04), (0.52, 0.08, 0.00),
            (0.48, -0.02, 0.02), (0.50, -0.10, 0.07))), 0.09),
    }
    arms = {
        "UpperArmL": (phase_keys(vec8(
            (0.90, 0.0, -0.20), (1.30, 0.0, -0.26), (1.62, 0.0, -0.28),
            (1.52, 0.0, -0.24), (1.10, 0.0, -0.18), (0.70, 0.0, -0.14),
            (0.58, 0.0, -0.14), (0.72, 0.0, -0.17))), 0.08),
        "ForearmL": (phase_keys(vec8(
            (0.80, 0, 0), (0.55, 0, 0), (0.30, 0, 0), (0.34, 0, 0),
            (0.66, 0, 0), (0.98, 0, 0), (1.06, 0, 0), (0.92, 0, 0))), 0.10),
        "HandL": (phase_keys(vec8(
            (-0.30, 0, 0), (-0.12, 0, 0), (-0.40, 0, 0), (-0.26, 0, 0),
            (-0.10, 0, 0), (-0.34, 0, 0), (-0.22, 0, 0), (-0.36, 0, 0))), 0.12),
        "UpperArmR": (phase_keys(vec8(
            (0.62, 0.0, 0.14), (0.74, 0.0, 0.15), (0.92, 0.0, 0.18),
            (1.24, 0.0, 0.24), (1.60, 0.0, 0.28), (1.56, 0.0, 0.26),
            (1.20, 0.0, 0.20), (0.86, 0.0, 0.16))), 0.08),
        "ForearmR": (phase_keys(vec8(
            (1.04, 0, 0), (0.94, 0, 0), (0.76, 0, 0), (0.52, 0, 0),
            (0.30, 0, 0), (0.32, 0, 0), (0.58, 0, 0), (0.86, 0, 0))), 0.10),
        "HandR": (phase_keys(vec8(
            (-0.22, 0, 0), (-0.34, 0, 0), (-0.12, 0, 0), (-0.28, 0, 0),
            (-0.40, 0, 0), (-0.24, 0, 0), (-0.14, 0, 0), (-0.30, 0, 0))), 0.12),
    }

    def jaw(u):
        return -0.34 - 0.42 * max(0.0, math.sin(u * TAU * 2.0))

    return build_gait("run", L, speed, legs, body, arms, None, jaw, stride,
                      note="rabid lurch, clawing")


# ---------------------------------------------------------------------------
# 8. sprint - full-tilt charge, body pitched hard forward
# ---------------------------------------------------------------------------
def sprint():
    L = 0.48
    speed = 5.6
    stride = speed * L
    legs = {
        "L": dict(duty=0.30, fwd=0.36, back=0.45, lift=0.30, heel=0.15, side=-0.085, knee_out=0.8,
                  strike_pitch=0.05, toe_pitch=0.85),
        "R": dict(duty=0.30, fwd=0.36, back=0.45, lift=0.30, heel=0.15, side=0.085, knee_out=0.8,
                  strike_pitch=0.05, toe_pitch=0.85),
    }
    body = {
        "hips_off": (phase_keys(vec8(
            (0.000, -0.085, 0.000), (-0.012, -0.115, -0.010), (-0.018, -0.066, -0.010),
            (-0.008, -0.030, 0.000), (0.004, -0.088, 0.010), (0.014, -0.118, 0.012),
            (0.020, -0.068, 0.010), (0.008, -0.032, 0.000))), 0.0),
        "Hips": (phase_keys(vec8(
            (-0.34, -0.24, 0.000), (-0.36, -0.14, -0.030), (-0.32, 0.00, -0.045),
            (-0.30, 0.14, -0.030), (-0.34, 0.25, 0.000), (-0.37, 0.14, 0.035),
            (-0.33, 0.00, 0.050), (-0.31, -0.14, 0.030))), 0.0),
        "Spine": (phase_keys(vec8(
            (-0.46, 0.15, 0.02), (-0.50, 0.09, 0.03), (-0.44, 0.00, 0.03),
            (-0.42, -0.10, 0.02), (-0.47, -0.16, -0.02), (-0.51, -0.09, -0.03),
            (-0.45, 0.00, -0.04), (-0.43, 0.10, -0.02))), 0.03),
        "Chest": (phase_keys(vec8(
            (-0.24, 0.21, 0.02), (-0.28, 0.12, 0.03), (-0.22, 0.00, 0.03),
            (-0.20, -0.12, 0.02), (-0.25, -0.22, -0.02), (-0.29, -0.12, -0.03),
            (-0.23, 0.00, -0.04), (-0.21, 0.12, -0.02))), 0.06),
        "Head": (phase_keys(vec8(
            (0.70, -0.16, 0.06), (0.66, -0.09, 0.10), (0.60, 0.02, 0.12),
            (0.58, 0.10, 0.08), (0.64, 0.18, 0.00), (0.70, 0.09, -0.04),
            (0.66, -0.02, -0.02), (0.68, -0.12, 0.03))), 0.09),
    }
    arms = {
        "UpperArmL": (phase_keys(vec8(
            (0.40, 0.0, -0.22), (0.86, 0.0, -0.30), (1.30, 0.0, -0.34),
            (1.36, 0.0, -0.30), (0.90, 0.0, -0.22), (0.34, 0.0, -0.16),
            (0.10, 0.0, -0.16), (0.20, 0.0, -0.19))), 0.08),
        "ForearmL": (phase_keys(vec8(
            (1.10, 0, 0), (0.86, 0, 0), (0.56, 0, 0), (0.48, 0, 0),
            (0.80, 0, 0), (1.18, 0, 0), (1.30, 0, 0), (1.22, 0, 0))), 0.10),
        "HandL": (phase_keys(vec8(
            (-0.30, 0, 0), (-0.10, 0, 0), (-0.42, 0, 0), (-0.28, 0, 0),
            (-0.08, 0, 0), (-0.36, 0, 0), (-0.22, 0, 0), (-0.38, 0, 0))), 0.12),
        "UpperArmR": (phase_keys(vec8(
            (0.14, 0.0, 0.16), (0.22, 0.0, 0.18), (0.44, 0.0, 0.22),
            (0.88, 0.0, 0.30), (1.32, 0.0, 0.34), (1.34, 0.0, 0.30),
            (0.86, 0.0, 0.22), (0.38, 0.0, 0.16))), 0.08),
        "ForearmR": (phase_keys(vec8(
            (1.28, 0, 0), (1.20, 0, 0), (1.06, 0, 0), (0.84, 0, 0),
            (0.54, 0, 0), (0.48, 0, 0), (0.80, 0, 0), (1.10, 0, 0))), 0.10),
        "HandR": (phase_keys(vec8(
            (-0.22, 0, 0), (-0.36, 0, 0), (-0.10, 0, 0), (-0.30, 0, 0),
            (-0.42, 0, 0), (-0.26, 0, 0), (-0.12, 0, 0), (-0.32, 0, 0))), 0.12),
    }

    def jaw(u):
        return -0.45 - 0.40 * max(0.0, math.sin(u * TAU * 2.0))

    return build_gait("sprint", L, speed, legs, body, arms, None, jaw, stride,
                      note="full-tilt charge")


# ---------------------------------------------------------------------------
# Standing base pose used by the one-shot clips
# ---------------------------------------------------------------------------
def stand_base():
    return {
        "hips_off": np.array([0.0, -0.045, 0.0]),
        "Hips": np.array([-0.05, 0.0, 0.0]),
        "Spine": np.array([-0.24, 0.0, 0.0]),
        "Chest": np.array([-0.16, 0.0, 0.0]),
        "Head": np.array([0.22, 0.0, 0.16]),
        "Jaw": np.array([-0.14, 0.0, 0.0]),
        "UpperArmL": np.array([0.62, 0.0, -0.16]),
        "ForearmL": np.array([0.46, 0.0, 0.0]),
        "HandL": np.array([-0.18, 0.0, 0.0]),
        "UpperArmR": np.array([0.50, 0.0, 0.18]),
        "ForearmR": np.array([0.54, 0.0, 0.0]),
        "HandR": np.array([-0.14, 0.0, 0.0]),
    }


def planted_legs(pose, l_z=0.0, r_z=0.0, l_x=-0.135, r_x=0.135):
    pose["leg"] = {
        "L": (np.array([l_x, GEOM["ankle_h"], l_z]), np.array([l_x * 1.2, 0.52, -0.9])),
        "R": (np.array([r_x, GEOM["ankle_h"], r_z]), np.array([r_x * 1.2, 0.52, -0.9])),
    }
    pose["leg_w"] = {"L": 1.0, "R": 1.0}
    pose["contact"] = {"L": 1.0, "R": 1.0}
    pose["foot_g"] = {"FootL": np.array([0.0, -0.14, 0.0]), "FootR": np.array([0.0, 0.14, 0.0])}


def make_one_shot(name, length, joint_tracks, hips_track=None, kind="oneshot",
                  additive=False, mask=None, leg_w_track=None, note=""):
    """One-shot clip: every joint gets its own key track, started/ended on the
    standing base pose so it cross-fades cleanly out of locomotion."""
    base = stand_base()

    def sample(t):
        tn = min(1.0, max(0.0, t / length))
        pose = {"rot": {}, "foot_g": {}, "leg": {}, "leg_w": {}, "contact": {}}
        planted_legs(pose)
        for j in JOINTS:
            trk = joint_tracks.get(j)
            pose["rot"][j] = trk(tn) if trk is not None else base.get(j, np.zeros(3)).copy()
        pose["hips_off"] = hips_track(tn) if hips_track is not None else base["hips_off"].copy()
        if leg_w_track is not None:
            w = float(leg_w_track(tn))
            pose["leg_w"] = {"L": w, "R": w}
        return pose

    return dict(name=name, length=length, loop=False, speed=0.0, sample=sample,
                kind=kind, additive=additive, mask=mask, note=note)


def K(base_val, *pts):
    """Key track that starts and ends on ``base_val``."""
    v = tuple(base_val) if not isinstance(base_val, (int, float)) else (base_val,)
    return keys((0.0, v), *pts, (1.0, v))


# ---------------------------------------------------------------------------
# 9-11. Attacks (authored full body; the runtime masks them to the upper body)
# ---------------------------------------------------------------------------
def attack_slam():
    b = stand_base()
    L = 0.95
    tr = {
        "Spine": keys((0.0, tuple(b["Spine"])), (0.30, (-0.05, 0.0, 0.0)), (0.42, (0.10, 0.0, 0.0)),
                      (0.52, (-0.62, 0.0, 0.0)), (0.70, (-0.50, 0.0, 0.0)), (1.0, tuple(b["Spine"]))),
        "Chest": keys((0.0, tuple(b["Chest"])), (0.30, (0.06, 0.0, 0.0)), (0.42, (0.20, 0.0, 0.0)),
                      (0.52, (-0.30, 0.0, 0.0)), (0.70, (-0.22, 0.0, 0.0)), (1.0, tuple(b["Chest"]))),
        "Head": keys((0.0, tuple(b["Head"])), (0.30, (0.45, 0.0, 0.0)), (0.42, (0.60, 0.0, 0.0)),
                     (0.52, (0.05, 0.0, 0.0)), (0.70, (0.10, 0.0, 0.0)), (1.0, tuple(b["Head"]))),
        "Jaw": keys((0.0, tuple(b["Jaw"])), (0.30, (-0.30, 0, 0)), (0.45, (-0.75, 0, 0)),
                    (0.60, (-0.55, 0, 0)), (1.0, tuple(b["Jaw"]))),
        "UpperArmL": keys((0.0, tuple(b["UpperArmL"])), (0.28, (2.10, 0.0, -0.40)),
                          (0.40, (2.62, 0.0, -0.50)), (0.50, (1.00, 0.0, 0.20)),
                          (0.58, (0.62, 0.0, 0.30)), (0.74, (0.70, 0.0, 0.10)),
                          (1.0, tuple(b["UpperArmL"]))),
        "UpperArmR": keys((0.0, tuple(b["UpperArmR"])), (0.28, (2.06, 0.0, 0.40)),
                          (0.40, (2.58, 0.0, 0.50)), (0.50, (1.00, 0.0, -0.20)),
                          (0.58, (0.62, 0.0, -0.30)), (0.74, (0.70, 0.0, -0.10)),
                          (1.0, tuple(b["UpperArmR"]))),
        "ForearmL": keys((0.0, tuple(b["ForearmL"])), (0.28, (1.10, 0, 0)), (0.40, (0.90, 0, 0)),
                         (0.50, (0.20, 0, 0)), (0.58, (0.34, 0, 0)), (0.74, (0.50, 0, 0)),
                         (1.0, tuple(b["ForearmL"]))),
        "ForearmR": keys((0.0, tuple(b["ForearmR"])), (0.28, (1.10, 0, 0)), (0.40, (0.90, 0, 0)),
                         (0.50, (0.20, 0, 0)), (0.58, (0.34, 0, 0)), (0.74, (0.50, 0, 0)),
                         (1.0, tuple(b["ForearmR"]))),
        "HandL": keys((0.0, tuple(b["HandL"])), (0.28, (0.30, 0, 0)), (0.40, (0.45, 0, 0)),
                      (0.50, (-0.55, 0, 0)), (0.60, (-0.35, 0, 0)), (1.0, tuple(b["HandL"]))),
        "HandR": keys((0.0, tuple(b["HandR"])), (0.28, (0.30, 0, 0)), (0.40, (0.45, 0, 0)),
                      (0.50, (-0.55, 0, 0)), (0.60, (-0.35, 0, 0)), (1.0, tuple(b["HandR"]))),
        "Hips": keys((0.0, tuple(b["Hips"])), (0.30, (0.05, 0.0, 0.0)), (0.42, (0.10, 0.0, 0.0)),
                     (0.52, (-0.22, 0.0, 0.0)), (0.70, (-0.16, 0.0, 0.0)), (1.0, tuple(b["Hips"]))),
    }
    hips = keys((0.0, tuple(b["hips_off"])), (0.30, (0.0, -0.020, 0.020)), (0.42, (0.0, 0.010, 0.030)),
                (0.52, (0.0, -0.130, -0.070)), (0.70, (0.0, -0.110, -0.050)), (1.0, tuple(b["hips_off"])))
    return make_one_shot("attack_slam", L, tr, hips, kind="attack", note="two-arm overhead slam")


def attack_hook():
    b = stand_base()
    L = 0.85
    tr = {
        "Spine": keys((0.0, tuple(b["Spine"])), (0.30, (-0.10, 0.30, 0.0)), (0.42, (-0.06, 0.36, 0.0)),
                      (0.52, (-0.42, -0.36, 0.0)), (0.66, (-0.36, -0.28, 0.0)), (1.0, tuple(b["Spine"]))),
        "Chest": keys((0.0, tuple(b["Chest"])), (0.30, (-0.02, 0.42, 0.0)), (0.42, (0.02, 0.50, 0.0)),
                      (0.52, (-0.24, -0.56, 0.0)), (0.66, (-0.20, -0.44, 0.0)), (1.0, tuple(b["Chest"]))),
        "Head": keys((0.0, tuple(b["Head"])), (0.30, (0.30, -0.40, 0.10)), (0.42, (0.34, -0.48, 0.10)),
                     (0.52, (0.20, 0.42, 0.0)), (0.66, (0.18, 0.32, 0.0)), (1.0, tuple(b["Head"]))),
        "Jaw": keys((0.0, tuple(b["Jaw"])), (0.30, (-0.25, 0, 0)), (0.50, (-0.70, 0, 0)),
                    (0.66, (-0.45, 0, 0)), (1.0, tuple(b["Jaw"]))),
        "UpperArmR": keys((0.0, tuple(b["UpperArmR"])), (0.26, (1.20, -0.55, 0.95)),
                          (0.40, (1.36, -0.72, 1.30)), (0.50, (1.30, 0.80, -0.40)),
                          (0.58, (1.02, 0.98, -0.62)), (0.74, (0.80, 0.60, -0.30)),
                          (1.0, tuple(b["UpperArmR"]))),
        "ForearmR": keys((0.0, tuple(b["ForearmR"])), (0.26, (1.50, 0, 0)), (0.40, (1.70, 0, 0)),
                         (0.50, (0.55, 0, 0)), (0.58, (0.30, 0, 0)), (0.74, (0.50, 0, 0)),
                         (1.0, tuple(b["ForearmR"]))),
        "HandR": keys((0.0, tuple(b["HandR"])), (0.26, (0.30, 0, 0)), (0.40, (0.40, 0, 0)),
                      (0.50, (-0.50, 0, 0)), (0.60, (-0.30, 0, 0)), (1.0, tuple(b["HandR"]))),
        "UpperArmL": keys((0.0, tuple(b["UpperArmL"])), (0.30, (0.80, 0.0, -0.40)),
                          (0.50, (0.40, 0.0, -0.55)), (0.70, (0.55, 0.0, -0.40)),
                          (1.0, tuple(b["UpperArmL"]))),
        "ForearmL": keys((0.0, tuple(b["ForearmL"])), (0.30, (1.10, 0, 0)), (0.50, (0.80, 0, 0)),
                         (0.70, (0.60, 0, 0)), (1.0, tuple(b["ForearmL"]))),
        "Hips": keys((0.0, tuple(b["Hips"])), (0.30, (-0.02, 0.16, 0.0)), (0.42, (0.0, 0.22, 0.0)),
                     (0.52, (-0.14, -0.22, 0.0)), (0.66, (-0.12, -0.16, 0.0)), (1.0, tuple(b["Hips"]))),
    }
    hips = keys((0.0, tuple(b["hips_off"])), (0.30, (0.030, -0.040, 0.020)), (0.42, (0.040, -0.030, 0.030)),
                (0.52, (-0.050, -0.090, -0.060)), (0.66, (-0.040, -0.080, -0.040)),
                (1.0, tuple(b["hips_off"])))
    return make_one_shot("attack_hook", L, tr, hips, kind="attack", note="right-arm hook")


def attack_lunge():
    b = stand_base()
    L = 1.05
    tr = {
        "Spine": keys((0.0, tuple(b["Spine"])), (0.22, (-0.12, 0.0, 0.0)), (0.42, (-0.60, 0.0, 0.0)),
                      (0.56, (-0.66, 0.0, 0.0)), (0.72, (-0.52, 0.0, 0.0)), (1.0, tuple(b["Spine"]))),
        "Chest": keys((0.0, tuple(b["Chest"])), (0.22, (-0.06, 0.0, 0.0)), (0.42, (-0.30, 0.0, 0.0)),
                      (0.56, (-0.34, 0.0, 0.0)), (0.72, (-0.24, 0.0, 0.0)), (1.0, tuple(b["Chest"]))),
        "Head": keys((0.0, tuple(b["Head"])), (0.22, (0.10, 0.0, 0.10)), (0.42, (0.50, 0.0, 0.20)),
                     (0.54, (0.86, 0.0, 0.26)), (0.66, (0.60, 0.0, 0.18)), (0.80, (0.30, 0.0, 0.10)),
                     (1.0, tuple(b["Head"]))),
        "Jaw": keys((0.0, tuple(b["Jaw"])), (0.22, (-0.20, 0, 0)), (0.42, (-0.45, 0, 0)),
                    (0.52, (-0.95, 0, 0)), (0.62, (-0.85, 0, 0)), (0.74, (-0.20, 0, 0)),
                    (1.0, tuple(b["Jaw"]))),
        "UpperArmL": keys((0.0, tuple(b["UpperArmL"])), (0.22, (1.10, 0.0, -0.30)),
                          (0.42, (1.72, 0.0, 0.10)), (0.56, (1.66, 0.0, 0.16)),
                          (0.72, (1.20, 0.0, 0.0)), (1.0, tuple(b["UpperArmL"]))),
        "UpperArmR": keys((0.0, tuple(b["UpperArmR"])), (0.22, (1.10, 0.0, 0.30)),
                          (0.42, (1.72, 0.0, -0.10)), (0.56, (1.66, 0.0, -0.16)),
                          (0.72, (1.20, 0.0, 0.0)), (1.0, tuple(b["UpperArmR"]))),
        "ForearmL": keys((0.0, tuple(b["ForearmL"])), (0.22, (1.00, 0, 0)), (0.42, (0.30, 0, 0)),
                         (0.56, (0.62, 0, 0)), (0.72, (0.90, 0, 0)), (1.0, tuple(b["ForearmL"]))),
        "ForearmR": keys((0.0, tuple(b["ForearmR"])), (0.22, (1.00, 0, 0)), (0.42, (0.30, 0, 0)),
                         (0.56, (0.62, 0, 0)), (0.72, (0.90, 0, 0)), (1.0, tuple(b["ForearmR"]))),
        "HandL": keys((0.0, tuple(b["HandL"])), (0.22, (0.30, 0, 0)), (0.42, (-0.60, 0, 0)),
                      (0.56, (-0.70, 0, 0)), (0.72, (-0.30, 0, 0)), (1.0, tuple(b["HandL"]))),
        "HandR": keys((0.0, tuple(b["HandR"])), (0.22, (0.30, 0, 0)), (0.42, (-0.60, 0, 0)),
                      (0.56, (-0.70, 0, 0)), (0.72, (-0.30, 0, 0)), (1.0, tuple(b["HandR"]))),
        "Hips": keys((0.0, tuple(b["Hips"])), (0.22, (-0.02, 0.0, 0.0)), (0.42, (-0.30, 0.0, 0.0)),
                     (0.56, (-0.34, 0.0, 0.0)), (0.72, (-0.20, 0.0, 0.0)), (1.0, tuple(b["Hips"]))),
    }
    hips = keys((0.0, tuple(b["hips_off"])), (0.22, (0.0, -0.060, 0.030)), (0.42, (0.0, -0.110, -0.180)),
                (0.56, (0.0, -0.120, -0.230)), (0.72, (0.0, -0.090, -0.140)), (1.0, tuple(b["hips_off"])))
    return make_one_shot("attack_lunge", L, tr, hips, kind="attack", note="grab and bite")


# ---------------------------------------------------------------------------
# 12-15. Additive hit reactions (identity = no change; the runtime composes
#        them on top of whatever the body is doing)
# ---------------------------------------------------------------------------
def _additive(name, length, tracks, note=""):
    def sample(t):
        tn = min(1.0, max(0.0, t / length))
        pose = {"rot": {}, "foot_g": {}, "leg": {}, "leg_w": {}, "contact": {}}
        for j in JOINTS:
            trk = tracks.get(j)
            pose["rot"][j] = trk(tn) if trk is not None else np.zeros(3)
        pose["hips_off"] = tracks["hips_off"](tn) if "hips_off" in tracks else np.zeros(3)
        pose["leg"] = {"L": (np.array([0.0, 0.0, 0.0]), np.array([0.0, 0.0, -1.0])),
                       "R": (np.array([0.0, 0.0, 0.0]), np.array([0.0, 0.0, -1.0]))}
        pose["leg_w"] = {"L": 0.0, "R": 0.0}
        pose["contact"] = {"L": 0.0, "R": 0.0}
        pose["foot_g"] = {"FootL": np.zeros(3), "FootR": np.zeros(3)}
        return pose

    return dict(name=name, length=length, loop=False, speed=0.0, sample=sample,
                kind="hit", additive=True, mask=None, note=note)


def hit_head():
    L = 0.60
    tr = {
        "Head": keys((0.0, (0, 0, 0)), (0.10, (0.50, 0.20, 0.10)), (0.26, (-0.36, -0.16, -0.06)),
                     (0.44, (0.16, 0.08, 0.02)), (0.70, (-0.05, -0.03, 0.0)), (1.0, (0, 0, 0))),
        "Chest": keys((0.0, (0, 0, 0)), (0.14, (0.14, 0.08, 0.0)), (0.32, (-0.10, -0.06, 0.0)),
                      (0.56, (0.04, 0.02, 0.0)), (1.0, (0, 0, 0))),
        "Spine": keys((0.0, (0, 0, 0)), (0.16, (0.10, 0.06, 0.0)), (0.36, (-0.08, -0.04, 0.0)),
                      (0.60, (0.03, 0.02, 0.0)), (1.0, (0, 0, 0))),
        "Jaw": keys((0.0, (0, 0, 0)), (0.12, (-0.55, 0, 0)), (0.34, (-0.20, 0, 0)), (1.0, (0, 0, 0))),
        "UpperArmL": keys((0.0, (0, 0, 0)), (0.16, (-0.30, 0.0, -0.30)), (0.40, (0.14, 0.0, 0.10)),
                          (1.0, (0, 0, 0))),
        "UpperArmR": keys((0.0, (0, 0, 0)), (0.18, (-0.26, 0.0, 0.30)), (0.42, (0.12, 0.0, -0.10)),
                          (1.0, (0, 0, 0))),
        "ForearmL": keys((0.0, (0, 0, 0)), (0.18, (0.40, 0, 0)), (0.44, (-0.10, 0, 0)), (1.0, (0, 0, 0))),
        "ForearmR": keys((0.0, (0, 0, 0)), (0.20, (0.36, 0, 0)), (0.46, (-0.10, 0, 0)), (1.0, (0, 0, 0))),
        "hips_off": keys((0.0, (0, 0, 0)), (0.16, (0.0, -0.02, 0.03)), (0.38, (0.0, 0.01, -0.01)),
                         (1.0, (0, 0, 0))),
    }
    return _additive("hit_head", L, tr, "head snap")


def hit_left():
    L = 0.62
    tr = {
        "Spine": keys((0.0, (0, 0, 0)), (0.12, (-0.10, 0.34, 0.16)), (0.30, (0.06, -0.16, -0.08)),
                      (0.52, (-0.02, 0.06, 0.03)), (1.0, (0, 0, 0))),
        "Chest": keys((0.0, (0, 0, 0)), (0.14, (-0.08, 0.44, 0.22)), (0.34, (0.05, -0.20, -0.10)),
                      (0.56, (-0.02, 0.08, 0.04)), (1.0, (0, 0, 0))),
        "Head": keys((0.0, (0, 0, 0)), (0.18, (0.10, 0.30, 0.34)), (0.40, (-0.06, -0.14, -0.12)),
                     (0.66, (0.02, 0.05, 0.04)), (1.0, (0, 0, 0))),
        "Jaw": keys((0.0, (0, 0, 0)), (0.14, (-0.45, 0, 0)), (0.36, (-0.15, 0, 0)), (1.0, (0, 0, 0))),
        "UpperArmL": keys((0.0, (0, 0, 0)), (0.14, (-0.50, 0.0, -0.70)), (0.36, (0.24, 0.0, 0.30)),
                          (0.60, (-0.08, 0.0, -0.10)), (1.0, (0, 0, 0))),
        "ForearmL": keys((0.0, (0, 0, 0)), (0.16, (0.60, 0, 0)), (0.40, (-0.14, 0, 0)), (1.0, (0, 0, 0))),
        "HandL": keys((0.0, (0, 0, 0)), (0.16, (0.50, 0, 0)), (0.42, (-0.12, 0, 0)), (1.0, (0, 0, 0))),
        "UpperArmR": keys((0.0, (0, 0, 0)), (0.16, (0.24, 0.0, -0.26)), (0.42, (-0.10, 0.0, 0.12)),
                          (1.0, (0, 0, 0))),
        "hips_off": keys((0.0, (0, 0, 0)), (0.14, (0.05, -0.03, 0.02)), (0.36, (-0.03, 0.01, -0.01)),
                         (1.0, (0, 0, 0))),
    }
    return _additive("hit_left", L, tr, "left-side flinch")


def hit_right():
    L = 0.62
    tr = {
        "Spine": keys((0.0, (0, 0, 0)), (0.12, (-0.10, -0.34, -0.16)), (0.30, (0.06, 0.16, 0.08)),
                      (0.52, (-0.02, -0.06, -0.03)), (1.0, (0, 0, 0))),
        "Chest": keys((0.0, (0, 0, 0)), (0.14, (-0.08, -0.44, -0.22)), (0.34, (0.05, 0.20, 0.10)),
                      (0.56, (-0.02, -0.08, -0.04)), (1.0, (0, 0, 0))),
        "Head": keys((0.0, (0, 0, 0)), (0.18, (0.10, -0.30, -0.34)), (0.40, (-0.06, 0.14, 0.12)),
                     (0.66, (0.02, -0.05, -0.04)), (1.0, (0, 0, 0))),
        "Jaw": keys((0.0, (0, 0, 0)), (0.14, (-0.45, 0, 0)), (0.36, (-0.15, 0, 0)), (1.0, (0, 0, 0))),
        "UpperArmR": keys((0.0, (0, 0, 0)), (0.14, (-0.50, 0.0, 0.70)), (0.36, (0.24, 0.0, -0.30)),
                          (0.60, (-0.08, 0.0, 0.10)), (1.0, (0, 0, 0))),
        "ForearmR": keys((0.0, (0, 0, 0)), (0.16, (0.60, 0, 0)), (0.40, (-0.14, 0, 0)), (1.0, (0, 0, 0))),
        "HandR": keys((0.0, (0, 0, 0)), (0.16, (0.50, 0, 0)), (0.42, (-0.12, 0, 0)), (1.0, (0, 0, 0))),
        "UpperArmL": keys((0.0, (0, 0, 0)), (0.16, (0.24, 0.0, 0.26)), (0.42, (-0.10, 0.0, -0.12)),
                          (1.0, (0, 0, 0))),
        "hips_off": keys((0.0, (0, 0, 0)), (0.14, (-0.05, -0.03, 0.02)), (0.36, (0.03, 0.01, -0.01)),
                         (1.0, (0, 0, 0))),
    }
    return _additive("hit_right", L, tr, "right-side flinch")


def hit_stagger():
    L = 0.95
    tr = {
        "Hips": keys((0.0, (0, 0, 0)), (0.12, (0.18, 0.10, 0.0)), (0.34, (-0.10, -0.12, 0.06)),
                     (0.58, (0.06, 0.06, -0.03)), (0.80, (-0.02, -0.02, 0.0)), (1.0, (0, 0, 0))),
        "Spine": keys((0.0, (0, 0, 0)), (0.14, (0.26, 0.14, 0.06)), (0.36, (-0.20, -0.14, -0.08)),
                      (0.60, (0.10, 0.07, 0.04)), (0.82, (-0.04, -0.03, 0.0)), (1.0, (0, 0, 0))),
        "Chest": keys((0.0, (0, 0, 0)), (0.16, (0.22, 0.20, 0.10)), (0.40, (-0.18, -0.18, -0.10)),
                      (0.64, (0.08, 0.09, 0.05)), (0.84, (-0.03, -0.03, 0.0)), (1.0, (0, 0, 0))),
        "Head": keys((0.0, (0, 0, 0)), (0.20, (0.34, 0.26, 0.24)), (0.44, (-0.30, -0.22, -0.16)),
                     (0.68, (0.14, 0.10, 0.08)), (0.86, (-0.05, -0.04, 0.0)), (1.0, (0, 0, 0))),
        "Jaw": keys((0.0, (0, 0, 0)), (0.16, (-0.70, 0, 0)), (0.42, (-0.25, 0, 0)), (1.0, (0, 0, 0))),
        "UpperArmL": keys((0.0, (0, 0, 0)), (0.18, (0.60, 0.0, -0.90)), (0.44, (-0.34, 0.0, 0.30)),
                          (0.70, (0.16, 0.0, -0.16)), (1.0, (0, 0, 0))),
        "UpperArmR": keys((0.0, (0, 0, 0)), (0.20, (0.50, 0.0, 0.80)), (0.46, (-0.30, 0.0, -0.26)),
                          (0.72, (0.14, 0.0, 0.14)), (1.0, (0, 0, 0))),
        "ForearmL": keys((0.0, (0, 0, 0)), (0.20, (0.70, 0, 0)), (0.48, (-0.16, 0, 0)), (1.0, (0, 0, 0))),
        "ForearmR": keys((0.0, (0, 0, 0)), (0.22, (0.60, 0, 0)), (0.50, (-0.14, 0, 0)), (1.0, (0, 0, 0))),
        "hips_off": keys((0.0, (0, 0, 0)), (0.14, (0.03, -0.05, 0.10)), (0.36, (-0.03, -0.09, 0.04)),
                         (0.60, (0.01, -0.04, -0.02)), (0.82, (0.0, -0.01, 0.0)), (1.0, (0, 0, 0))),
    }
    return _additive("hit_stagger", L, tr, "full-body stagger")


# ---------------------------------------------------------------------------
# 16-18. Deaths (one-shot, legs authored with FK so the body can fold)
# ---------------------------------------------------------------------------
def _death(name, length, tracks, note=""):
    def sample(t):
        tn = min(1.0, max(0.0, t / length))
        pose = {"rot": {}, "foot_g": {}, "leg": {}, "leg_w": {}, "contact": {}}
        for j in JOINTS:
            trk = tracks.get(j)
            pose["rot"][j] = trk(tn) if trk is not None else np.zeros(3)
        pose["hips_off"] = tracks["hips_off"](tn)
        pose["leg"] = {"L": (np.array([0.0, 0.0, 0.0]), np.array([0.0, 0.0, -1.0])),
                       "R": (np.array([0.0, 0.0, 0.0]), np.array([0.0, 0.0, -1.0]))}
        pose["leg_w"] = {"L": 0.0, "R": 0.0}
        pose["contact"] = {"L": 0.0, "R": 0.0}
        pose["foot_g"] = {"FootL": tracks.get("FootL", lambda _t: np.zeros(3))(tn),
                          "FootR": tracks.get("FootR", lambda _t: np.zeros(3))(tn)}
        return pose

    return dict(name=name, length=length, loop=False, speed=0.0, sample=sample,
                kind="death", additive=False, mask=None, note=note)


def death_back():
    L = 1.6
    tr = {
        "Hips": keys((0.0, (-0.05, 0.0, 0.0)), (0.16, (0.22, 0.0, 0.04)), (0.38, (0.60, 0.0, 0.08)),
                     (0.62, (1.24, 0.0, 0.06)), (0.80, (1.50, 0.0, 0.04)), (1.0, (1.55, 0.0, 0.03))),
        "Spine": keys((0.0, (-0.24, 0, 0)), (0.16, (0.20, 0, 0)), (0.38, (0.30, 0, 0)),
                      (0.62, (0.10, 0, 0)), (0.82, (-0.06, 0, 0)), (1.0, (-0.08, 0, 0))),
        "Chest": keys((0.0, (-0.16, 0, 0)), (0.18, (0.16, 0, 0)), (0.40, (0.24, 0, 0)),
                      (0.64, (0.06, 0, 0)), (0.84, (-0.06, 0, 0)), (1.0, (-0.08, 0, 0))),
        "Head": keys((0.0, (0.22, 0, 0.16)), (0.16, (0.40, 0, 0.10)), (0.40, (0.50, 0.1, 0.0)),
                     (0.64, (0.10, 0.2, -0.10)), (0.84, (-0.20, 0.3, -0.16)), (1.0, (-0.24, 0.34, -0.18))),
        "Jaw": keys((0.0, (-0.14, 0, 0)), (0.20, (-0.80, 0, 0)), (0.60, (-0.45, 0, 0)), (1.0, (-0.50, 0, 0))),
        "UpperArmL": keys((0.0, (0.62, 0, -0.16)), (0.18, (1.40, 0, -0.80)), (0.42, (1.90, 0, -1.10)),
                          (0.66, (1.10, 0, -1.20)), (0.84, (0.40, 0, -1.05)), (1.0, (0.30, 0, -1.00))),
        "UpperArmR": keys((0.0, (0.50, 0, 0.18)), (0.20, (1.30, 0, 0.70)), (0.44, (1.70, 0, 0.95)),
                          (0.68, (0.90, 0, 1.10)), (0.86, (0.30, 0, 0.95)), (1.0, (0.22, 0, 0.92))),
        "ForearmL": keys((0.0, (0.46, 0, 0)), (0.20, (0.90, 0, 0)), (0.44, (0.50, 0, 0)),
                         (0.68, (0.80, 0, 0)), (0.86, (0.40, 0, 0)), (1.0, (0.36, 0, 0))),
        "ForearmR": keys((0.0, (0.54, 0, 0)), (0.22, (0.80, 0, 0)), (0.46, (0.40, 0, 0)),
                         (0.70, (0.90, 0, 0)), (0.88, (0.50, 0, 0)), (1.0, (0.44, 0, 0))),
        "HandL": keys((0.0, (-0.18, 0, 0)), (0.40, (0.40, 0, 0)), (0.86, (-0.20, 0, 0)), (1.0, (-0.24, 0, 0))),
        "HandR": keys((0.0, (-0.14, 0, 0)), (0.42, (0.36, 0, 0)), (0.88, (-0.16, 0, 0)), (1.0, (-0.20, 0, 0))),
        "ThighL": keys((0.0, (0.10, 0, -0.06)), (0.20, (0.50, 0, -0.10)), (0.44, (0.80, 0, -0.14)),
                       (0.66, (0.30, 0, -0.20)), (0.84, (0.05, 0, -0.22)), (1.0, (0.02, 0, -0.24))),
        "ThighR": keys((0.0, (0.06, 0, 0.06)), (0.22, (0.36, 0, 0.10)), (0.46, (0.60, 0, 0.16)),
                       (0.68, (0.16, 0, 0.24)), (0.86, (-0.04, 0, 0.28)), (1.0, (-0.06, 0, 0.30))),
        "ShinL": keys((0.0, (-0.16, 0, 0)), (0.20, (-0.90, 0, 0)), (0.44, (-0.60, 0, 0)),
                      (0.66, (-0.30, 0, 0)), (0.84, (-0.12, 0, 0)), (1.0, (-0.10, 0, 0))),
        "ShinR": keys((0.0, (-0.14, 0, 0)), (0.22, (-0.70, 0, 0)), (0.46, (-0.90, 0, 0)),
                      (0.68, (-0.40, 0, 0)), (0.86, (-0.16, 0, 0)), (1.0, (-0.12, 0, 0))),
        "hips_off": keys((0.0, (0.0, -0.045, 0.0)), (0.16, (0.0, -0.06, 0.10)), (0.38, (0.0, -0.24, 0.30)),
                         (0.62, (0.0, -0.62, 0.44)), (0.80, (0.0, -0.80, 0.50)), (1.0, (0.0, -0.82, 0.52))),
        "FootL": keys((0.0, (0, -0.14, 0)), (0.40, (0.5, -0.3, 0)), (1.0, (0.7, -0.4, 0))),
        "FootR": keys((0.0, (0, 0.14, 0)), (0.40, (0.5, 0.3, 0)), (1.0, (0.7, 0.4, 0))),
    }
    return _death("death_back", L, tr, "blown backwards onto the back")


def death_fwd():
    L = 1.5
    tr = {
        "Hips": keys((0.0, (-0.05, 0.0, 0.0)), (0.14, (-0.20, 0.0, 0.0)), (0.34, (-0.50, 0.0, -0.05)),
                     (0.56, (-1.00, 0.0, -0.08)), (0.76, (-1.38, 0.0, -0.04)), (1.0, (-1.48, 0.0, 0.0))),
        "Spine": keys((0.0, (-0.24, 0, 0)), (0.14, (-0.44, 0, 0)), (0.34, (-0.60, 0, 0)),
                      (0.56, (-0.30, 0, 0)), (0.78, (0.06, 0, 0)), (1.0, (0.10, 0, 0))),
        "Chest": keys((0.0, (-0.16, 0, 0)), (0.16, (-0.34, 0, 0)), (0.36, (-0.46, 0, 0)),
                      (0.58, (-0.20, 0, 0)), (0.80, (0.06, 0, 0)), (1.0, (0.08, 0, 0))),
        "Head": keys((0.0, (0.22, 0, 0.16)), (0.16, (-0.30, 0, 0.10)), (0.36, (-0.44, 0, 0.0)),
                     (0.58, (0.20, 0.2, 0.0)), (0.80, (0.40, 0.5, -0.10)), (1.0, (0.44, 0.56, -0.12))),
        "Jaw": keys((0.0, (-0.14, 0, 0)), (0.18, (-0.60, 0, 0)), (0.60, (-0.30, 0, 0)), (1.0, (-0.36, 0, 0))),
        "UpperArmL": keys((0.0, (0.62, 0, -0.16)), (0.16, (0.30, 0, -0.40)), (0.36, (0.60, 0, -0.60)),
                          (0.58, (1.50, 0, -0.90)), (0.80, (2.10, 0, -1.00)), (1.0, (2.20, 0, -1.05))),
        "UpperArmR": keys((0.0, (0.50, 0, 0.18)), (0.18, (0.20, 0, 0.40)), (0.38, (0.50, 0, 0.60)),
                          (0.60, (1.20, 0, 0.80)), (0.82, (1.70, 0, 0.85)), (1.0, (1.80, 0, 0.88))),
        "ForearmL": keys((0.0, (0.46, 0, 0)), (0.18, (0.70, 0, 0)), (0.38, (1.00, 0, 0)),
                         (0.60, (0.80, 0, 0)), (0.82, (0.50, 0, 0)), (1.0, (0.44, 0, 0))),
        "ForearmR": keys((0.0, (0.54, 0, 0)), (0.20, (0.80, 0, 0)), (0.40, (1.10, 0, 0)),
                         (0.62, (0.90, 0, 0)), (0.84, (0.70, 0, 0)), (1.0, (0.64, 0, 0))),
        "ThighL": keys((0.0, (0.10, 0, -0.06)), (0.16, (0.50, 0, -0.10)), (0.36, (1.10, 0, -0.12)),
                       (0.58, (0.60, 0, -0.14)), (0.80, (0.10, 0, -0.16)), (1.0, (0.04, 0, -0.18))),
        "ThighR": keys((0.0, (0.06, 0, 0.06)), (0.18, (0.40, 0, 0.10)), (0.38, (0.90, 0, 0.12)),
                       (0.60, (0.40, 0, 0.16)), (0.82, (0.00, 0, 0.20)), (1.0, (-0.06, 0, 0.22))),
        "ShinL": keys((0.0, (-0.16, 0, 0)), (0.16, (-1.10, 0, 0)), (0.36, (-1.90, 0, 0)),
                      (0.58, (-1.20, 0, 0)), (0.80, (-0.40, 0, 0)), (1.0, (-0.24, 0, 0))),
        "ShinR": keys((0.0, (-0.14, 0, 0)), (0.18, (-0.90, 0, 0)), (0.38, (-1.60, 0, 0)),
                      (0.60, (-0.90, 0, 0)), (0.82, (-0.30, 0, 0)), (1.0, (-0.18, 0, 0))),
        "hips_off": keys((0.0, (0.0, -0.045, 0.0)), (0.14, (0.0, -0.10, -0.05)), (0.34, (0.0, -0.36, -0.14)),
                         (0.56, (0.0, -0.66, -0.30)), (0.76, (0.0, -0.80, -0.40)), (1.0, (0.0, -0.83, -0.44))),
        "FootL": keys((0.0, (0, -0.14, 0)), (0.40, (-0.4, -0.2, 0)), (1.0, (-0.6, -0.3, 0))),
        "FootR": keys((0.0, (0, 0.14, 0)), (0.40, (-0.4, 0.2, 0)), (1.0, (-0.6, 0.3, 0))),
    }
    return _death("death_fwd", L, tr, "knees buckle, pitches forward")


def death_side():
    L = 1.6
    tr = {
        "Hips": keys((0.0, (-0.05, 0.0, 0.0)), (0.14, (0.10, 0.30, 0.20)), (0.36, (0.26, 0.60, 0.60)),
                     (0.58, (0.40, 0.90, 1.10)), (0.78, (0.44, 1.10, 1.40)), (1.0, (0.46, 1.18, 1.50))),
        "Spine": keys((0.0, (-0.24, 0, 0)), (0.16, (-0.10, 0.20, 0.20)), (0.38, (0.10, 0.30, 0.34)),
                      (0.60, (0.16, 0.20, 0.24)), (0.80, (0.10, 0.10, 0.14)), (1.0, (0.08, 0.06, 0.10))),
        "Chest": keys((0.0, (-0.16, 0, 0)), (0.18, (-0.04, 0.26, 0.24)), (0.40, (0.10, 0.34, 0.36)),
                      (0.62, (0.14, 0.22, 0.26)), (0.82, (0.08, 0.10, 0.16)), (1.0, (0.06, 0.06, 0.12))),
        "Head": keys((0.0, (0.22, 0, 0.16)), (0.20, (0.10, 0.20, 0.40)), (0.42, (-0.10, 0.30, 0.50)),
                     (0.64, (-0.06, 0.10, 0.30)), (0.84, (0.04, -0.10, 0.16)), (1.0, (0.06, -0.14, 0.12))),
        "Jaw": keys((0.0, (-0.14, 0, 0)), (0.20, (-0.70, 0, 0)), (0.60, (-0.40, 0, 0)), (1.0, (-0.44, 0, 0))),
        "UpperArmL": keys((0.0, (0.62, 0, -0.16)), (0.20, (0.90, 0, -0.60)), (0.42, (1.20, 0, -1.10)),
                          (0.64, (1.50, 0, -1.30)), (0.84, (1.20, 0, -1.10)), (1.0, (1.10, 0, -1.05))),
        "UpperArmR": keys((0.0, (0.50, 0, 0.18)), (0.22, (0.60, 0, 0.30)), (0.44, (0.90, 0, 0.50)),
                          (0.66, (1.30, 0, 0.30)), (0.86, (1.00, 0, 0.10)), (1.0, (0.94, 0, 0.06))),
        "ForearmL": keys((0.0, (0.46, 0, 0)), (0.22, (0.90, 0, 0)), (0.44, (0.60, 0, 0)),
                         (0.66, (0.90, 0, 0)), (0.86, (0.60, 0, 0)), (1.0, (0.56, 0, 0))),
        "ForearmR": keys((0.0, (0.54, 0, 0)), (0.24, (0.80, 0, 0)), (0.46, (1.00, 0, 0)),
                         (0.68, (0.70, 0, 0)), (0.88, (0.50, 0, 0)), (1.0, (0.46, 0, 0))),
        "ThighL": keys((0.0, (0.10, 0, -0.06)), (0.20, (0.40, 0, -0.16)), (0.42, (0.70, 0, -0.30)),
                       (0.64, (0.80, 0, -0.26)), (0.84, (0.60, 0, -0.18)), (1.0, (0.56, 0, -0.16))),
        "ThighR": keys((0.0, (0.06, 0, 0.06)), (0.22, (0.20, 0, 0.10)), (0.44, (0.30, 0, 0.06)),
                       (0.66, (0.44, 0, -0.10)), (0.86, (0.50, 0, -0.16)), (1.0, (0.52, 0, -0.18))),
        "ShinL": keys((0.0, (-0.16, 0, 0)), (0.20, (-0.80, 0, 0)), (0.42, (-1.30, 0, 0)),
                      (0.64, (-1.10, 0, 0)), (0.84, (-0.80, 0, 0)), (1.0, (-0.74, 0, 0))),
        "ShinR": keys((0.0, (-0.14, 0, 0)), (0.22, (-0.50, 0, 0)), (0.44, (-0.70, 0, 0)),
                      (0.66, (-0.90, 0, 0)), (0.86, (-0.70, 0, 0)), (1.0, (-0.66, 0, 0))),
        "hips_off": keys((0.0, (0.0, -0.045, 0.0)), (0.14, (0.06, -0.08, 0.02)), (0.36, (0.20, -0.26, 0.06)),
                         (0.58, (0.36, -0.58, 0.10)), (0.78, (0.46, -0.78, 0.12)), (1.0, (0.50, -0.82, 0.13))),
        "FootL": keys((0.0, (0, -0.14, 0)), (0.44, (0.4, -0.4, 0)), (1.0, (0.5, -0.6, 0))),
        "FootR": keys((0.0, (0, 0.14, 0)), (0.44, (0.3, 0.2, 0)), (1.0, (0.4, 0.3, 0))),
    }
    return _death("death_side", L, tr, "spins and drops on its side")


# ---------------------------------------------------------------------------
# 19. rise - claws up out of the ground
# ---------------------------------------------------------------------------
def rise():
    L = 2.3
    tr = {
        "Hips": keys((0.0, (-1.42, 0.0, 0.0)), (0.20, (-1.30, 0.0, 0.05)), (0.42, (-0.90, 0.0, 0.08)),
                     (0.62, (-0.50, 0.0, 0.04)), (0.82, (-0.20, 0.0, 0.0)), (1.0, (-0.06, 0.0, 0.0))),
        "Spine": keys((0.0, (0.20, 0, 0)), (0.20, (0.10, 0, 0.05)), (0.42, (-0.30, 0, 0.06)),
                      (0.62, (-0.50, 0, 0.03)), (0.82, (-0.36, 0, 0)), (1.0, (-0.24, 0, 0))),
        "Chest": keys((0.0, (0.14, 0, 0)), (0.22, (0.20, 0, 0.04)), (0.44, (-0.10, 0, 0.05)),
                      (0.64, (-0.30, 0, 0.02)), (0.84, (-0.22, 0, 0)), (1.0, (-0.16, 0, 0))),
        "Head": keys((0.0, (1.00, 0, 0.10)), (0.20, (0.80, 0, 0.16)), (0.42, (0.50, 0, 0.20)),
                     (0.64, (0.10, 0, 0.16)), (0.84, (0.20, 0, 0.12)), (1.0, (0.22, 0, 0.16))),
        "Jaw": keys((0.0, (-0.30, 0, 0)), (0.30, (-0.70, 0, 0)), (0.60, (-0.50, 0, 0)),
                    (0.85, (-0.20, 0, 0)), (1.0, (-0.14, 0, 0))),
        "UpperArmL": keys((0.0, (2.50, 0, -0.36)), (0.14, (2.80, 0, -0.30)), (0.30, (2.40, 0, -0.40)),
                          (0.46, (1.20, 0, -0.50)), (0.62, (0.70, 0, -0.40)), (0.82, (0.50, 0, -0.24)),
                          (1.0, (0.62, 0, -0.16))),
        "UpperArmR": keys((0.0, (2.46, 0, 0.36)), (0.18, (2.76, 0, 0.30)), (0.34, (2.30, 0, 0.42)),
                          (0.50, (1.10, 0, 0.50)), (0.66, (0.60, 0, 0.40)), (0.84, (0.44, 0, 0.24)),
                          (1.0, (0.50, 0, 0.18))),
        "ForearmL": keys((0.0, (0.60, 0, 0)), (0.14, (0.30, 0, 0)), (0.30, (1.00, 0, 0)),
                         (0.46, (0.90, 0, 0)), (0.62, (0.60, 0, 0)), (0.82, (0.50, 0, 0)),
                         (1.0, (0.46, 0, 0))),
        "ForearmR": keys((0.0, (0.60, 0, 0)), (0.18, (0.30, 0, 0)), (0.34, (1.10, 0, 0)),
                         (0.50, (0.90, 0, 0)), (0.66, (0.66, 0, 0)), (0.84, (0.56, 0, 0)),
                         (1.0, (0.54, 0, 0))),
        "HandL": keys((0.0, (-0.40, 0, 0)), (0.14, (0.30, 0, 0)), (0.30, (-0.60, 0, 0)),
                      (0.60, (-0.30, 0, 0)), (1.0, (-0.18, 0, 0))),
        "HandR": keys((0.0, (-0.40, 0, 0)), (0.18, (0.30, 0, 0)), (0.34, (-0.60, 0, 0)),
                      (0.64, (-0.30, 0, 0)), (1.0, (-0.14, 0, 0))),
        "ThighL": keys((0.0, (-0.10, 0, -0.10)), (0.30, (0.30, 0, -0.12)), (0.50, (1.30, 0, -0.16)),
                       (0.70, (1.00, 0, -0.10)), (0.86, (0.50, 0, -0.08)), (1.0, (0.12, 0, -0.06))),
        "ThighR": keys((0.0, (-0.06, 0, 0.10)), (0.34, (0.20, 0, 0.12)), (0.56, (1.10, 0, 0.14)),
                       (0.76, (0.80, 0, 0.10)), (0.90, (0.36, 0, 0.08)), (1.0, (0.08, 0, 0.06))),
        "ShinL": keys((0.0, (-0.10, 0, 0)), (0.30, (-0.60, 0, 0)), (0.50, (-1.90, 0, 0)),
                      (0.70, (-1.50, 0, 0)), (0.86, (-0.70, 0, 0)), (1.0, (-0.18, 0, 0))),
        "ShinR": keys((0.0, (-0.08, 0, 0)), (0.34, (-0.50, 0, 0)), (0.56, (-1.70, 0, 0)),
                      (0.76, (-1.20, 0, 0)), (0.90, (-0.50, 0, 0)), (1.0, (-0.16, 0, 0))),
        "hips_off": keys((0.0, (0.0, -0.80, -0.10)), (0.20, (0.0, -0.74, -0.08)), (0.42, (0.0, -0.56, -0.04)),
                         (0.62, (0.0, -0.36, 0.00)), (0.82, (0.0, -0.14, 0.00)), (1.0, (0.0, -0.045, 0.0))),
    }
    base = stand_base()
    legw = keys((0.0, 0.0), (0.60, 0.0), (0.86, 1.0), (1.0, 1.0))
    clip = make_one_shot("rise", L, tr, tr["hips_off"], kind="rise", leg_w_track=legw,
                         note="claws up out of the ground")
    return clip


# ---------------------------------------------------------------------------
# 20. climb - hauling itself over a barrier
# ---------------------------------------------------------------------------
def climb():
    L = 1.25

    def sample(t):
        u = (t / L) % 1.0
        s = math.sin(u * TAU)
        c = math.cos(u * TAU)
        pose = {"rot": {}, "foot_g": {}, "leg": {}, "leg_w": {}, "contact": {}}
        pose["leg"] = {"L": (np.array([0.0, 0.0, 0.0]), np.array([0.0, 0.0, -1.0])),
                       "R": (np.array([0.0, 0.0, 0.0]), np.array([0.0, 0.0, -1.0]))}
        pose["leg_w"] = {"L": 0.0, "R": 0.0}
        pose["contact"] = {"L": 0.0, "R": 0.0}
        pose["foot_g"] = {"FootL": np.array([0.25, -0.1, 0.0]), "FootR": np.array([0.25, 0.1, 0.0])}
        pose["hips_off"] = np.array([0.02 * s, -0.10 + 0.03 * math.sin(u * TAU * 2.0), -0.06])
        pose["rot"]["Hips"] = np.array([-0.30, 0.06 * s, 0.05 * s])
        pose["rot"]["Spine"] = np.array([-0.46 + 0.05 * c, -0.08 * s, -0.08 * s])
        pose["rot"]["Chest"] = np.array([-0.22, -0.12 * s, 0.0])
        pose["rot"]["Head"] = np.array([0.50 + 0.06 * s, 0.10 * c, 0.10])
        pose["rot"]["Jaw"] = np.array([-0.30 - 0.30 * max(0.0, s), 0.0, 0.0])
        pose["rot"]["UpperArmL"] = np.array([1.50 + 0.36 * s, 0.0, -0.22])
        pose["rot"]["UpperArmR"] = np.array([1.50 - 0.36 * s, 0.0, 0.22])
        pose["rot"]["ForearmL"] = np.array([0.50 - 0.40 * max(0.0, s), 0.0, 0.0])
        pose["rot"]["ForearmR"] = np.array([0.50 - 0.40 * max(0.0, -s), 0.0, 0.0])
        pose["rot"]["HandL"] = np.array([-0.45 * max(0.0, s), 0.0, 0.0])
        pose["rot"]["HandR"] = np.array([-0.45 * max(0.0, -s), 0.0, 0.0])
        pose["rot"]["ThighL"] = np.array([max(0.0, s) * 1.35, 0.0, -0.06])
        pose["rot"]["ThighR"] = np.array([max(0.0, -s) * 1.35, 0.0, 0.06])
        pose["rot"]["ShinL"] = np.array([-max(0.0, s) * 1.55 - 0.12, 0.0, 0.0])
        pose["rot"]["ShinR"] = np.array([-max(0.0, -s) * 1.55 - 0.12, 0.0, 0.0])
        pose["rot"]["FootL"] = np.zeros(3)
        pose["rot"]["FootR"] = np.zeros(3)
        return pose

    return dict(name="climb", length=L, loop=True, speed=0.0, sample=sample, kind="climb",
                note="hauling over a barrier")


# ---------------------------------------------------------------------------
# 21. crawl - face-down drag, arms reach and pull
# ---------------------------------------------------------------------------
def crawl():
    L = 1.7

    def sample(t):
        u = (t / L) % 1.0
        s = math.sin(u * TAU)
        c = math.cos(u * TAU)
        s2 = math.sin(u * TAU * 2.0)
        pose = {"rot": {}, "foot_g": {}, "leg": {}, "leg_w": {}, "contact": {}}
        pose["leg"] = {"L": (np.array([0.0, 0.0, 0.0]), np.array([0.0, 0.0, -1.0])),
                       "R": (np.array([0.0, 0.0, 0.0]), np.array([0.0, 0.0, -1.0]))}
        pose["leg_w"] = {"L": 0.0, "R": 0.0}
        pose["contact"] = {"L": 0.0, "R": 0.0}
        pose["foot_g"] = {"FootL": np.array([-0.7, -0.3, 0.0]), "FootR": np.array([-0.7, 0.3, 0.0])}
        pose["hips_off"] = np.array([0.03 * s, -0.80 + 0.012 * s2, 0.0])
        pose["rot"]["Hips"] = np.array([-1.44, 0.10 * s, 0.07 * s])
        pose["rot"]["Spine"] = np.array([0.20 + 0.04 * s2, 0.14 * s, -0.07 * s])
        pose["rot"]["Chest"] = np.array([0.14, 0.18 * s, 0.0])
        pose["rot"]["Head"] = np.array([1.00 + 0.06 * s2, 0.24 * math.sin(u * TAU + 0.6), 0.12])
        pose["rot"]["Jaw"] = np.array([-0.20 - 0.34 * max(0.0, math.sin(u * TAU * 2.0 + 0.5)), 0.0, 0.0])
        # arms reach, plant, then drag the body forward
        pose["rot"]["UpperArmL"] = np.array([2.42 + 0.55 * s, 0.0, -0.36])
        pose["rot"]["UpperArmR"] = np.array([2.42 - 0.55 * s, 0.0, 0.36])
        pose["rot"]["ForearmL"] = np.array([0.24 + 0.72 * max(0.0, c), 0.0, 0.0])
        pose["rot"]["ForearmR"] = np.array([0.24 + 0.72 * max(0.0, -c), 0.0, 0.0])
        pose["rot"]["HandL"] = np.array([-0.45 * max(0.0, c), 0.0, 0.0])
        pose["rot"]["HandR"] = np.array([-0.45 * max(0.0, -c), 0.0, 0.0])
        pose["rot"]["ThighL"] = np.array([-0.14 + 0.10 * max(0.0, -s), 0.0, -0.12])
        pose["rot"]["ThighR"] = np.array([-0.10 + 0.10 * max(0.0, s), 0.0, 0.12])
        pose["rot"]["ShinL"] = np.array([-0.20 - 0.40 * max(0.0, -s), 0.0, 0.0])
        pose["rot"]["ShinR"] = np.array([-0.16 - 0.40 * max(0.0, s), 0.0, 0.0])
        pose["rot"]["FootL"] = np.zeros(3)
        pose["rot"]["FootR"] = np.zeros(3)
        return pose

    return dict(name="crawl", length=L, loop=True, speed=0.0, sample=sample, kind="crawl",
                note="face-down drag")


# ---------------------------------------------------------------------------
# 22. stunned - knees buckled, swaying, head rolling
# ---------------------------------------------------------------------------
def stunned():
    L = 2.6

    def sample(t):
        u = (t / L) % 1.0
        sw = math.sin(u * TAU)
        sw2 = math.sin(u * TAU * 2.0)
        c = math.cos(u * TAU)
        pose = {"rot": {}, "foot_g": {}, "leg": {}, "leg_w": {}, "contact": {}}
        pose["leg"] = {
            "L": (np.array([-0.16, GEOM["ankle_h"], -0.03]), np.array([-0.20, 0.50, -0.9])),
            "R": (np.array([0.17, GEOM["ankle_h"], 0.02]), np.array([0.22, 0.50, -0.9])),
        }
        pose["leg_w"] = {"L": 1.0, "R": 1.0}
        pose["contact"] = {"L": 1.0, "R": 1.0}
        pose["foot_g"] = {"FootL": np.array([0.0, -0.22, 0.0]), "FootR": np.array([0.0, 0.22, 0.0])}
        pose["hips_off"] = np.array([0.045 * sw, -0.175 + 0.022 * sw2, 0.02 * c])
        pose["rot"]["Hips"] = np.array([-0.10, 0.05 * sw, -0.05 * sw])
        pose["rot"]["Spine"] = np.array([-0.44 + 0.05 * sw2, 0.10 * sw, 0.14 * sw])
        pose["rot"]["Chest"] = np.array([-0.22, 0.06 * sw, 0.08 * sw])
        pose["rot"]["Head"] = np.array([-0.55 + 0.08 * sw2, 0.30 * math.sin(u * TAU + 0.9),
                                        0.36 * c])
        pose["rot"]["Jaw"] = np.array([-0.36 - 0.20 * max(0.0, sw2), 0.0, 0.0])
        pose["rot"]["UpperArmL"] = np.array([0.12 + 0.12 * sw, 0.0, -0.06])
        pose["rot"]["UpperArmR"] = np.array([0.12 - 0.12 * sw, 0.0, 0.06])
        pose["rot"]["ForearmL"] = np.array([0.22 + 0.10 * sw2, 0.0, 0.0])
        pose["rot"]["ForearmR"] = np.array([0.22 - 0.10 * sw2, 0.0, 0.0])
        pose["rot"]["HandL"] = np.array([0.10 * sw, 0.0, 0.0])
        pose["rot"]["HandR"] = np.array([-0.10 * sw, 0.0, 0.0])
        return pose

    return dict(name="stunned", length=L, loop=True, speed=0.0, sample=sample, kind="stunned",
                note="knees buckled, swaying")


# ---------------------------------------------------------------------------
def all_clips():
    return [idle_a(), idle_b(), idle_c(),
            walk_a(), walk_limp(), walk_b(), run(), sprint(),
            attack_slam(), attack_hook(), attack_lunge(),
            hit_head(), hit_left(), hit_right(), hit_stagger(),
            death_back(), death_fwd(), death_side(),
            rise(), climb(), crawl(), stunned()]

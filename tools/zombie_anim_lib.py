"""Math, key-spline and leg-IK helpers shared by the zombie clip authoring tool.

Everything in this module works in *Godot character space*:
    +X = the character's right, +Y = up, +Z = behind (forward is -Z)
which is exactly the space the runtime rig (`scripts/enemies/zombie_rig.gd`)
poses the joint proxies in.  Blender conversion happens only in the exporter.

Angles are Godot Euler triples (x, y, z) applied in YXZ order, i.e. the same
convention as ``Node3D.rotation``:

    +X  pitches a hanging limb forward / tilts an upright bone backwards
    +Y  yaws to the character's left... no: +Y yaws the LEFT side backwards
    +Z  rolls a hanging limb toward +X (right) and the top of an upright bone
        toward -X (left)
"""

import json
import math
import struct

import numpy as np

# ---------------------------------------------------------------------------
# Skeleton layout (matches tools/build_mw_zombies.py)
# ---------------------------------------------------------------------------
JOINTS = [
    "Hips", "Spine", "Chest", "Head", "Jaw",
    "UpperArmL", "ForearmL", "HandL", "UpperArmR", "ForearmR", "HandR",
    "ThighL", "ShinL", "FootL", "ThighR", "ShinR", "FootR",
]
PARENT = {
    "Hips": None, "Spine": "Hips", "Chest": "Spine", "Head": "Chest", "Jaw": "Head",
    "UpperArmL": "Chest", "ForearmL": "UpperArmL", "HandL": "ForearmL",
    "UpperArmR": "Chest", "ForearmR": "UpperArmR", "HandR": "ForearmR",
    "ThighL": "Hips", "ShinL": "ThighL", "FootL": "ShinL",
    "ThighR": "Hips", "ShinR": "ThighR", "FootR": "ShinR",
}
# Bake order: parents before children.
ORDER = ["Hips", "Spine", "Chest", "Head", "Jaw",
         "UpperArmL", "ForearmL", "HandL", "UpperArmR", "ForearmR", "HandR",
         "ThighL", "ShinL", "FootL", "ThighR", "ShinR", "FootR"]


# ---------------------------------------------------------------------------
# Small math helpers
# ---------------------------------------------------------------------------
def Rx(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[1.0, 0.0, 0.0], [0.0, c, -s], [0.0, s, c]])


def Ry(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, 0.0, s], [0.0, 1.0, 0.0], [-s, 0.0, c]])


def Rz(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, -s, 0.0], [s, c, 0.0], [0.0, 0.0, 1.0]])


def euler_mat(v):
    """Godot YXZ Euler triple -> 3x3 rotation matrix."""
    return Ry(float(v[1])) @ Rx(float(v[0])) @ Rz(float(v[2]))


def mat_to_quat(m):
    """3x3 rotation -> (x, y, z, w)."""
    t = m[0, 0] + m[1, 1] + m[2, 2]
    if t > 0.0:
        s = math.sqrt(t + 1.0) * 2.0
        w = 0.25 * s
        x = (m[2, 1] - m[1, 2]) / s
        y = (m[0, 2] - m[2, 0]) / s
        z = (m[1, 0] - m[0, 1]) / s
    elif m[0, 0] > m[1, 1] and m[0, 0] > m[2, 2]:
        s = math.sqrt(1.0 + m[0, 0] - m[1, 1] - m[2, 2]) * 2.0
        w = (m[2, 1] - m[1, 2]) / s
        x = 0.25 * s
        y = (m[0, 1] + m[1, 0]) / s
        z = (m[0, 2] + m[2, 0]) / s
    elif m[1, 1] > m[2, 2]:
        s = math.sqrt(1.0 + m[1, 1] - m[0, 0] - m[2, 2]) * 2.0
        w = (m[0, 2] - m[2, 0]) / s
        x = (m[0, 1] + m[1, 0]) / s
        y = 0.25 * s
        z = (m[1, 2] + m[2, 1]) / s
    else:
        s = math.sqrt(1.0 + m[2, 2] - m[0, 0] - m[1, 1]) * 2.0
        w = (m[1, 0] - m[0, 1]) / s
        x = (m[0, 2] + m[2, 0]) / s
        y = (m[1, 2] + m[2, 1]) / s
        z = 0.25 * s
    q = np.array([x, y, z, w], dtype=float)
    return q / max(1e-9, np.linalg.norm(q))


def quat_to_mat(q):
    x, y, z, w = q
    return np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
    ])


def qlerp(a, b, t):
    """Shortest-path normalised lerp."""
    d = float(np.dot(a, b))
    if d < 0.0:
        b = -b
        d = -d
    q = a * (1.0 - t) + b * t
    n = np.linalg.norm(q)
    return q / n if n > 1e-9 else np.array([0.0, 0.0, 0.0, 1.0])


def smoothstep(e0, e1, x):
    if e1 == e0:
        return 1.0 if x >= e1 else 0.0
    t = min(1.0, max(0.0, (x - e0) / (e1 - e0)))
    return t * t * (3.0 - 2.0 * t)


def lerp(a, b, t):
    return a + (b - a) * t


def V(*a):
    return np.array(a, dtype=float)


# ---------------------------------------------------------------------------
# Key spline: Catmull-Rom on non-uniform keys (allows overshoot, which reads
# as follow-through).  Supports looping tracks and clamped one-shots.
# ---------------------------------------------------------------------------
class Track:
    def __init__(self, pts, loop=None, tension=1.0):
        """pts: iterable of (time, value).  value may be a scalar or a tuple."""
        pts = sorted(pts, key=lambda p: p[0])
        self.t = [float(p[0]) for p in pts]
        self.v = [np.atleast_1d(np.array(p[1], dtype=float)) for p in pts]
        self.loop = loop
        self.tension = tension
        self.scalar = np.ndim(pts[0][1]) == 0
        if loop is not None and loop > 0.0:
            # wrap-around neighbours so the spline closes seamlessly
            self.t = [self.t[-1] - loop] + self.t + [self.t[0] + loop]
            self.v = [self.v[-1]] + self.v + [self.v[0]]

    def _tangent(self, i):
        n = len(self.t)
        if i <= 0 or i >= n - 1:
            if self.loop is None:
                if i <= 0:
                    return (self.v[1] - self.v[0]) / max(1e-6, self.t[1] - self.t[0])
                return (self.v[-1] - self.v[-2]) / max(1e-6, self.t[-1] - self.t[-2])
        a = max(0, i - 1)
        b = min(n - 1, i + 1)
        dt = self.t[b] - self.t[a]
        if dt < 1e-6:
            return np.zeros_like(self.v[i])
        return (self.v[b] - self.v[a]) / dt * self.tension

    def __call__(self, t):
        n = len(self.t)
        if self.loop is not None and self.loop > 0.0:
            t = math.fmod(t, self.loop)
            if t < 0.0:
                t += self.loop
            # shift into the wrapped range
            t = t + (self.t[1] if n > 2 else 0.0)
            t = min(max(t, self.t[0]), self.t[-1])
        else:
            t = min(max(t, self.t[0]), self.t[-1])
        # find segment
        i = 0
        while i < n - 2 and t > self.t[i + 1]:
            i += 1
        i = min(max(i, 0), n - 2)
        h = self.t[i + 1] - self.t[i]
        if h < 1e-9:
            out = self.v[i]
        else:
            s = (t - self.t[i]) / h
            s2, s3 = s * s, s * s * s
            h00 = 2 * s3 - 3 * s2 + 1
            h10 = s3 - 2 * s2 + s
            h01 = -2 * s3 + 3 * s2
            h11 = s3 - s2
            m0 = self._tangent(i)
            m1 = self._tangent(i + 1)
            out = h00 * self.v[i] + h10 * h * m0 + h01 * self.v[i + 1] + h11 * h * m1
        return float(out[0]) if self.scalar else out


def keys(*pts):
    """Shorthand for a non-looping Track."""
    return Track(pts)


def loop_keys(length, *pts):
    return Track(pts, loop=length)


def phase_keys(vals, loop=1.0):
    """Evenly spaced keys over a normalised 0..1 phase."""
    n = len(vals)
    return Track([(i / n, v) for i, v in enumerate(vals)], loop=loop)


# ---------------------------------------------------------------------------
# Reference skeleton, read straight out of the shipped zombie GLB
# ---------------------------------------------------------------------------
def read_glb_json(path):
    with open(path, "rb") as f:
        f.read(12)
        clen, _ctype = struct.unpack("<II", f.read(8))
        return json.loads(f.read(clen))


class RefSkeleton:
    def __init__(self, path):
        js = read_glb_json(path)
        nodes = js["nodes"]
        parent = {}
        for i, n in enumerate(nodes):
            for c in n.get("children", []):
                parent[c] = i
        skin = js["skins"][0]
        joint_set = {nodes[j]["name"]: j for j in skin["joints"]}

        def local(i):
            n = nodes[i]
            M = np.eye(4)
            M[:3, :3] = quat_to_mat(n.get("rotation", [0, 0, 0, 1])) * np.array(n.get("scale", [1, 1, 1]), dtype=float)
            M[:3, 3] = n.get("translation", [0, 0, 0])
            return M

        def glob(i):
            M = local(i)
            while i in parent:
                i = parent[i]
                M = local(i) @ M
            return M

        self.pos = {}
        self.basis = {}
        for name in JOINTS:
            G = glob(joint_set[name])
            self.pos[name] = G[:3, 3].copy()
            self.basis[name] = G[:3, :3].copy()
        self.off = {}
        for name in JOINTS:
            p = PARENT[name]
            self.off[name] = self.pos[name] - (self.pos[p] if p else np.zeros(3))

        self.thigh_len = float(np.linalg.norm(self.off["ShinL"]))
        self.shin_len = float(np.linalg.norm(self.off["FootL"]))
        self.leg_len = self.thigh_len + self.shin_len
        self.ankle_h = float(self.pos["FootL"][1])
        self.hip_h = float(self.pos["ThighL"][1])
        self.upper_arm_len = float(np.linalg.norm(self.off["ForearmL"]))
        self.forearm_len = float(np.linalg.norm(self.off["HandL"]))
        # rest frames used by the leg solver
        d_thigh = self.off["ShinL"] / np.linalg.norm(self.off["ShinL"])
        d_shin = self.off["FootL"] / np.linalg.norm(self.off["FootL"])
        n0 = np.cross(d_thigh, d_shin)
        self.leg_normal = n0 / np.linalg.norm(n0)
        self.f_thigh = _frame(d_thigh, self.leg_normal)
        self.f_shin = _frame(d_shin, self.leg_normal)


def _frame(direction, normal):
    """Orthonormal basis with +Y along `direction` and +X as close to `normal` as possible."""
    y = direction / max(1e-9, np.linalg.norm(direction))
    x = normal - y * float(np.dot(normal, y))
    nx = np.linalg.norm(x)
    if nx < 1e-6:
        x = np.array([1.0, 0.0, 0.0]) - y * y[0]
        nx = np.linalg.norm(x)
    x = x / nx
    z = np.cross(x, y)
    return np.stack([x, y, z], axis=1)


def solve_leg(hip, ankle, pole, l1, l2, max_ext=0.995):
    """Analytic two-bone solve.  Returns (knee, ankle, thigh_dir, shin_dir, plane_normal)."""
    v = ankle - hip
    d = float(np.linalg.norm(v))
    dmax = (l1 + l2) * max_ext
    dmin = abs(l1 - l2) + 0.03
    if d > dmax:
        v = v * (dmax / d)
        d = dmax
        ankle = hip + v
    elif d < dmin:
        if d < 1e-6:
            v = np.array([0.0, -1.0, 0.0]) * dmin
        else:
            v = v * (dmin / d)
        d = dmin
        ankle = hip + v
    axis = v / d
    a = (l1 * l1 - l2 * l2 + d * d) / (2.0 * d)
    h = math.sqrt(max(0.0, l1 * l1 - a * a))
    pv = pole - hip
    pp = pv - axis * float(np.dot(pv, axis))
    n = float(np.linalg.norm(pp))
    if n < 1e-5:
        pp = np.array([0.0, 0.0, -1.0]) - axis * (-axis[2])
        n = float(np.linalg.norm(pp))
        if n < 1e-5:
            pp = np.array([0.0, 0.0, -1.0])
            n = 1.0
    pp = pp / n
    knee = hip + axis * a + pp * h
    thigh_dir = (knee - hip) / l1
    shin_dir = (ankle - knee) / l2
    normal = np.cross(pp, axis)
    normal = normal / max(1e-9, np.linalg.norm(normal))
    return knee, ankle, thigh_dir, shin_dir, normal

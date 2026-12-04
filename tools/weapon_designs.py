"""Original weapon designs for build_weapon_models.py (one function per gun).

Every design is built around the posed hands of its base viewmodel:
  rifle/shotgun/lmg/sniper: right hand on a grip whose top sits near
  (y=-0.04, z=0), left hand under the fore-end near y=0.29..0.36.
  smg: right grip y=-0.03, left hand y=0.25 z=-0.03 (fore-end or vertical grip).
  pistol/revolver: grip top near (y=-0.02..-0.05, z=0).
Returns spec points (Blender coords): muzzle, rail (centre top of optic rail),
iron (line-of-sight point at the front sight).
"""

import math

DESIGNS = {}


def design(wid, base):
    def deco(fn):
        DESIGNS[wid] = {"base": base, "fn": fn}
        return fn
    return deco


# ------------------------------------------------------------------ shared bits

def rifle_lower(K, y_grip=-0.035, z=0.0, rake=20.0, grip_role="grip", width=0.03):
    K.pistol_grip("Grip", y_grip, z + 0.004, 0.098, 0.036, 0.029, rake, grip_role)
    K.trigger_group(y_grip + 0.006, z + 0.002)


def irons(K, y_rear, y_front, z_base_rear, z_base_front, los):
    K.rear_aperture(y_rear, z_base_rear, los)
    K.front_sight_post(y_front, z_base_front, los)


# ================================================================== RIFLES

@design("ak47", "rifle")
def ak47(K):
    """Long-stroke battle carbine: stamped receiver, wood furniture, banana mag."""
    bore = 0.036
    K.prof("Receiver", [(-0.115, 0.002), (0.165, 0.002), (0.165, 0.050), (0.150, 0.058), (-0.085, 0.060), (-0.115, 0.052)], 0.032, "primary", chamfer=0.005, chamfer_bot=0.003)
    K.prof("DustCover", [(-0.110, 0.052), (0.150, 0.056), (0.150, 0.064), (0.120, 0.068), (-0.080, 0.066), (-0.110, 0.060)], 0.028, "primary", bevel=0.003, chamfer=0.009, chamfer_bot=0.0)
    K.box("CoverRib", (0.004, 0.18, 0.004), (0, 0.02, 0.069), "primary", 0.001)
    K.rivets("Rv", [(-0.09, 0.012), (0.12, 0.012), (0.14, 0.04), (-0.07, 0.04)], 0.0162)
    K.box("Selector", (0.003, 0.11, 0.012), (0.0175, 0.05, 0.044), "dark", 0.001)
    K.box("MagWell", (0.034, 0.05, 0.012), (0, 0.085, 0.002), "primary", 0.0015)
    K.text_mark("MarkL", "VNG-7  7.62x39", (-0.0172, 0.02, 0.025), 0.0045, "L")
    K.text_mark("MarkR", "N0 2417", (0.0172, -0.06, 0.02), 0.004, "R")
    # wood
    K.prof("LowerGuard", [(0.170, 0.000), (0.355, 0.004), (0.36, 0.030), (0.35, 0.044), (0.175, 0.046), (0.165, 0.030)], 0.044, "wood", bevel=0.004, chamfer=0.012, chamfer_bot=0.008)
    K.slots(K._PARTS[-1][0], 0.20, 0.33, 0.012, 3, (0.06, 0.03, 0.006))
    K.prof("UpperGuard", [(0.17, 0.048), (0.33, 0.048), (0.335, 0.062), (0.30, 0.072), (0.19, 0.072), (0.17, 0.064)], 0.034, "wood", bevel=0.004, chamfer=0.01, chamfer_bot=0.002)
    K.barrel("Barrel", 0.16, 0.565, bore, 0.0085, "barrel", "body", 18)
    K.tube("GasTube", 0.007, 0.33, 0.40, "barrel", 14, 0, 0.060)
    K.box("GasBlock", (0.02, 0.03, 0.036), (0, 0.40, 0.048), "dark", 0.002)
    K.prof("FSBase", [(0.47, 0.026), (0.51, 0.026), (0.51, 0.050), (0.495, 0.060), (0.485, 0.060), (0.47, 0.046)], 0.018, "dark", bevel=0.0015)
    K.lathe("SlantBrake", [(0.565, 0.0105), (0.57, 0.0115), (0.615, 0.0115), (0.618, 0.009)], "dark", 16, 0, bore)
    K.box("BrakeCut", (0.014, 0.012, 0.004), (0.0, 0.605, bore + 0.011), "dark", 0.0)
    K.stock_fixed("Stock", -0.112, 0.056, 0.235, 0.05, 0.10, 0.028, "wood", 0.036)
    K.curved_mag("Mag", 0.085, 0.002, 0.165, 0.040, 0.024, 34.0, "accent")
    K.box("ChargeHandle", (0.014, 0.012, 0.01), (0.022, 0.13, 0.05), "barrel", 0.002, "bolt")
    rifle_lower(K, -0.035, 0.0, 22.0, "accent")
    irons(K, 0.17, 0.495, 0.064, 0.060, 0.0755)
    return {"muzzle": (0, 0.618, bore), "rail": (0, 0.03, 0.070), "iron": (0, 0.495, 0.0755)}


def bpy_last(K):
    return K._PARTS[-1][0]


# ================================================================== PISTOLS

@design("revolver", "revolver")
def revolver(K):
    """.44 hand cannon: heavy frame, full-lug ventilated-rib barrel, fluted six-shot cylinder."""
    cyl_z = 0.028
    bore = cyl_z + 0.0125
    K.prof("Frame", [(-0.045, 0.004), (0.012, 0.004), (0.016, 0.010), (0.075, 0.012), (0.075, 0.060), (0.0, 0.062), (-0.03, 0.064), (-0.05, 0.05), (-0.055, 0.03)], 0.022, "primary", bevel=0.002, chamfer=0.003, chamfer_bot=0.0)
    K.prof("TopStrap", [(0.008, 0.050), (0.08, 0.050), (0.08, 0.061), (0.008, 0.063)], 0.016, "primary", bevel=0.0015, chamfer=0.004, chamfer_bot=0.0)
    K.prof("Shroud", [(0.075, 0.018), (0.16, 0.022), (0.215, 0.026), (0.215, 0.058), (0.075, 0.061)], 0.020, "primary", bevel=0.0025, seg=3, chamfer=0.007, chamfer_bot=0.006)
    K.box("VentRib", (0.008, 0.14, 0.005), (0, 0.145, 0.0625), "primary", 0.001)
    for i in range(6):
        K.box("RibCut%d" % i, (0.0085, 0.008, 0.002), (0, 0.09 + i * 0.022, 0.065), "dark", 0.0)
    K.tube("Crown", 0.0065, 0.212, 0.217, "dark", 14, 0, bore)
    K.box("EjectorRod", (0.008, 0.05, 0.008), (0, 0.10, 0.017), "barrel", 0.002)
    K.pistol_grip("Grip", -0.035, 0.010, 0.088, 0.034, 0.030, 20.0, "grip")
    K.prof("TriggerGuard", [(0.02, 0.006), (0.024, -0.024), (-0.02, -0.03), (-0.026, -0.024), (0.014, -0.019), (0.012, 0.006)], 0.008, "primary", bevel=0.001)
    K.prof("Trigger", [(0.002, 0.006), (0.006, -0.008), (0.0, -0.018), (-0.004, -0.014), (-0.002, 0.006)], 0.005, "barrel", bevel=0.0006)
    K.box("Latch", (0.004, 0.012, 0.008), (-0.0125, 0.0, 0.036), "barrel", 0.001)
    K.text_mark("Mark", "NACHT .44 MAG", (0.0102, 0.145, 0.04), 0.0045, "R")
    K.text_mark("MarkL", "6-SHOT", (-0.0112, 0.04, 0.007), 0.003, "L")
    # cylinder: rotates about its own axis (CylinderPivot at the axis)
    K.lathe("Cyl", [(0.014, 0.0165), (0.017, 0.0195), (0.068, 0.0195), (0.071, 0.017)], "primary", 32, 0, cyl_z, "cyl")
    cyl = K.last()
    for i in range(6):
        a = i * math.tau / 6 + math.tau / 12
        K.cut_cyl_y(cyl, 0.0052, 0.030, 0.075, math.cos(a) * 0.0215, cyl_z + math.sin(a) * 0.0215, 14)
        # chamber mouths on the front face + ratchet star at the rear
        K.cut_cyl_y(cyl, 0.0050, 0.062, 0.080, math.cos(a - math.tau / 12) * 0.0118, cyl_z + math.sin(a - math.tau / 12) * 0.0118, 12)
    K.lathe("CylStar", [(0.008, 0.0085), (0.0145, 0.0085)], "dark", 12, 0, cyl_z, "cyl")
    K.cyl_x("CylStop", 0.0022, -0.0195, -0.016, 0.058, cyl_z + 0.004, "dark", 10, "cyl")
    K.box("Crane", (0.010, 0.03, 0.006), (0, 0.020, 0.012), "primary", 0.0015)
    K.box("CraneYoke", (0.016, 0.008, 0.022), (0, 0.008, 0.024), "primary", 0.002)
    K.box("EjectorRod", (0.008, 0.05, 0.008), (0, 0.10, 0.017), "barrel", 0.002)
    K.knurl_ring("EjectorKnob", 0.118, 0.017, 0.0055, 0.008, 14, "barrel")
    K.screw("FrameScrewA", (0.0112, 0.02, 0.03), 0.0022, 0.0008, "X", 1, "barrel")
    K.screw("FrameScrewB", (0.0112, -0.02, 0.012), 0.0022, 0.0008, "X", 1, "barrel")
    K.screw("FrameScrewC", (-0.0112, 0.02, 0.03), 0.0022, 0.0008, "X", -1, "barrel")
    K.box("Hammer", (0.007, 0.014, 0.018), (0, -0.036, 0.056), "dark", 0.002, "hammer", rot=(math.radians(-30), "X"))
    K.box("HammerSpur", (0.009, 0.012, 0.004), (0, -0.044, 0.065), "dark", 0.001, "hammer")
    K.serrations(K._PARTS[-1][0], -0.050, -0.038, 0.062, 0.068, 0.0045, 5, 0.0006)
    K.prof("RearSight", [(0.0, 0.062), (0.010, 0.062), (0.010, 0.068), (0.004, 0.0695), (0.0, 0.0695)], 0.016, "dark", bevel=0.0006, rnd=0.0008)
    K.cut_box(K.last(), (0.0035, 0.02, 0.004), (0, 0.005, 0.070))
    K.box("FrontPost", (0.004, 0.012, 0.010), (0, 0.205, 0.068), "red", 0.0008)
    return {"muzzle": (0, 0.217, bore), "rail": (0, 0.10, 0.066), "iron": (0, 0.205, 0.0705), "pivots": {"cyl": (0, 0.042, cyl_z), "hammer": (0, -0.045, 0.06)}}

# design modules register themselves on import (keep at bottom: they import helpers above)
import wd_rifles  # noqa: E402,F401
import wd_compact  # noqa: E402,F401
import wd_heavy  # noqa: E402,F401
import wd_legacy_long  # noqa: E402,F401
import wd_legacy_compact  # noqa: E402,F401

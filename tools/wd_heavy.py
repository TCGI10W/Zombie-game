"""Shotgun / LMG / sniper / launcher designs (see weapon_designs.py)."""

import math

from weapon_designs import design, irons, rifle_lower


# ================================================================== SHOTGUNS
# shotgun base: PumpPivot (0, 0.35, 0.012) carries ArmL; bore ~0.044.

def sg_receiver(K, y0=-0.10, y1=0.12, z_top=0.062, role="primary", width=0.034):
    K.prof("Receiver", [(y0, 0.0), (y1, 0.0), (y1, z_top - 0.004), (y1 - 0.01, z_top), (y0 + 0.02, z_top), (y0, z_top - 0.012)], width, role, bevel=0.003, chamfer=0.005, chamfer_bot=0.003)
    rc = K.last()
    # loading port in the belly, ejection port on the right flank
    K.cut_slot(rc, 0.07, 0.016, (0.0, (y0 + y1) * 0.5 + 0.02, -0.004), depth=0.02, axis="Z", seg=5)
    K.box("LoadPort", (0.016, 0.066, 0.0012), (0.0, (y0 + y1) * 0.5 + 0.02, 0.0042), "dark", 0.0)
    K.port(rc, (y0 + y1) * 0.5 + 0.03, 0.036, 0.05, 0.018, width * 0.5)
    K.pin("SgPinA", y0 + 0.02, 0.012, width * 0.5, 0.0026)
    K.pin("SgPinB", y1 - 0.02, 0.012, width * 0.5, 0.0026)
    K.serrations(rc, y0 + 0.012, y0 + 0.06, 0.012, 0.046, width * 0.5, 7, 0.0009)
    K.box("BoltRelease", (0.003, 0.012, 0.008), (-width * 0.5 - 0.001, y1 - 0.04, 0.02), "dark", 0.001)
    return rc


@design("benelli_m4", "shotgun")
def benelli_m4(K):
    """Gas-operated combat shotgun: ghost-ring irons, telescoping stock, tube mag."""
    bore = 0.044
    sg_receiver(K, -0.10, 0.12, 0.064)
    K.rail("Rail", -0.08, 0.11, 0.064)
    K.barrel("Barrel", 0.12, 0.56, bore, 0.0105, "barrel", "body", 18)
    K.tube("MagTube", 0.0115, 0.12, 0.50, "primary", 16, 0, 0.016)
    K.lathe("MagCap", [(0.50, 0.012), (0.52, 0.0125), (0.525, 0.009)], "dark", 16, 0, 0.016)
    K.box("BarrelClamp", (0.02, 0.016, 0.05), (0, 0.48, 0.030), "dark", 0.003)
    K.prof("Forend", [(0.13, -0.004), (0.40, -0.004), (0.40, 0.040), (0.13, 0.044)], 0.044, "accent", bevel=0.005, seg=3, chamfer=0.012, chamfer_bot=0.012)
    f = K._PARTS[-1][0]
    K.slots(f, 0.16, 0.38, 0.018, 5, (0.05, 0.02, 0.008))
    K.stock_buffer("Stock", -0.10, 0.056, 0.21, "accent")
    K.box("ChargeHandle", (0.014, 0.012, 0.01), (0.024, 0.04, 0.04), "barrel", 0.002, "bolt")
    K.text_mark("Mark", "M-14 TACT 12GA", (-0.0172, 0.0, 0.02), 0.0045, "L")
    rifle_lower(K, -0.035, 0.0, 18.0, "grip")
    K.rear_aperture(-0.02, 0.064, 0.080, ring=0.006)
    K.front_sight_post(0.54, bore + 0.01, 0.080, hooded=False)
    return {"muzzle": (0, 0.56, bore), "rail": (0, 0.01, 0.0695), "iron": (0, 0.54, 0.080)}


@design("aa12_auto", "shotgun")
def aa12_auto(K):
    """Automatic drum shotgun: long box receiver, carry rail, perforated shroud, 20-rd drum."""
    bore = 0.042
    K.prof("Receiver", [(-0.24, -0.004), (0.22, -0.004), (0.22, 0.066), (-0.20, 0.066), (-0.24, 0.05)], 0.044, "primary", bevel=0.005, seg=3, chamfer=0.005, chamfer_bot=0.003)
    r = K._PARTS[-1][0]
    K.slots(r, -0.18, -0.04, 0.03, 2, (0.05, 0.05, 0.02))
    K.carry_handle(-0.12, 0.10, 0.066, 0.03, role="primary")
    K.rail("Rail", -0.10, 0.08, 0.096, 0.020)
    K.heat_shield("Shroud", 0.22, 0.48, bore, 0.020, 6)
    K.barrel("Barrel", 0.46, 0.52, bore, 0.0105, "barrel", "body", 16)
    K.lathe("Brake", [(0.52, 0.014), (0.56, 0.014), (0.562, 0.011)], "dark", 16, 0, bore)
    K.box("Butt", (0.05, 0.016, 0.11), (0, -0.25, 0.0), "grip", 0.005)
    K.drum("Drum", 0.10, -0.06, 0.07, 0.05, "dark")
    K.box("DrumNeck", (0.032, 0.05, 0.03), (0, 0.10, -0.004), "dark", 0.003, "mag")
    K.box("ChargeHandle", (0.012, 0.03, 0.012), (0, 0.16, 0.072), "dark", 0.002, "bolt")
    K.vgrip("Foregrip", 0.35, 0.022, 0.07, 0.012, "grip")
    K.text_mark("Mark", "AUTO-12 DRUM", (-0.0232, -0.02, 0.03), 0.0055, "L")
    rifle_lower(K, -0.035, -0.004, 16.0, "grip")
    irons(K, -0.10, 0.10, 0.096, 0.096, 0.108)
    return {"muzzle": (0, 0.562, bore), "rail": (0, -0.01, 0.1015), "iron": (0, 0.10, 0.108), "pivots": {"mag": (0, 0.10, -0.03)}}


@design("double_barrel", "shotgun")
def double_barrel(K):
    """Side-by-side break-action: engraved action, splinter fore-end, walnut stock."""
    bore = 0.044
    K.prof("Action", [(-0.06, 0.006), (0.06, 0.006), (0.06, 0.054), (-0.04, 0.054), (-0.06, 0.046)], 0.044, "barrel", bevel=0.004, seg=3, chamfer=0.005, chamfer_bot=0.005)
    act = K.last()
    # engraved side plates, cross-bolts and a hinge pin
    for side in (-1, 1):
        K.box("SidePlate%d" % side, (0.0012, 0.07, 0.03), (side * 0.0222, 0.0, 0.03), "accent", 0.0005)
        K.screw("ActionScrew%d" % side, (side * 0.0222, -0.03, 0.02), 0.003, 0.001, "X", side, "barrel")
        K.screw("ActionScrewB%d" % side, (side * 0.0222, 0.035, 0.04), 0.003, 0.001, "X", side, "barrel")
        K.serrations(act, -0.045, 0.045, 0.008, 0.014, 0.0222, 14, 0.0007)
    K.pin("HingePin", 0.055, 0.012, 0.022, 0.0034, "barrel")
    for side in (-1, 1):
        K.barrel("Barrel%d" % side, 0.06, 0.62, bore, 0.0125, "primary", "body", 24)
        K.tube("Bore%d" % side, 0.0095, 0.618, 0.622, "dark", 16, side * 0.0125, bore)
    K.box("Rib", (0.008, 0.56, 0.004), (0, 0.34, bore + 0.012), "primary", 0.001)
    K.box("LowerRib", (0.008, 0.48, 0.006), (0, 0.32, bore - 0.012), "primary", 0.001)
    for i in range(6):
        K.box("RibPost%d" % i, (0.006, 0.004, 0.003), (0, 0.10 + i * 0.09, bore + 0.0105), "primary", 0.0006)
    K.prof("Forend", [(0.20, 0.016), (0.42, 0.020), (0.42, 0.034), (0.20, 0.034)], 0.040, "wood", bevel=0.006, seg=3, chamfer=0.012, chamfer_bot=0.012)
    fe = K.last()
    K.box("ForendIron", (0.044, 0.012, 0.022), (0, 0.196, 0.026), "barrel", 0.002)
    K.pin("ForendPin", 0.202, 0.026, 0.021, 0.0026, "barrel")
    K.checker("ForendChk", [(0.22, 0.018), (0.40, 0.021), (0.40, 0.033), (0.22, 0.033)], 0.0200, 0.0045, 0.0009, "wood", "body", margin=0.004)
    K.box("Lever", (0.006, 0.03, 0.006), (0, -0.04, 0.058), "dark", 0.002, rot=(math.radians(20), "Z"))
    K.box("Hammer0", (0.006, 0.016, 0.014), (0.012, -0.03, 0.058), "dark", 0.002)
    K.box("Hammer1", (0.006, 0.016, 0.014), (-0.012, -0.03, 0.058), "dark", 0.002)
    K.box("HammerSpur0", (0.007, 0.008, 0.004), (0.012, -0.04, 0.064), "dark", 0.001)
    K.box("HammerSpur1", (0.007, 0.008, 0.004), (-0.012, -0.04, 0.064), "dark", 0.001)
    K.stock_fixed("Stock", -0.06, 0.046, 0.27, 0.04, 0.11, 0.045, "wood", 0.038)
    K.box("ButtPlate", (0.040, 0.006, 0.115), (0, -0.336, -0.008), "barrel", 0.002)
    K.pistol_grip("Grip", -0.03, 0.006, 0.06, 0.036, 0.028, 32.0, "wood", fingers=False)
    K.trigger_group(-0.03, 0.006)
    for i in range(2):
        K.prof("Trigger%d" % i, [(-0.012 + i * 0.016, 0.006), (-0.008 + i * 0.016, -0.008), (-0.012 + i * 0.016, -0.02), (-0.016 + i * 0.016, -0.018), (-0.014 + i * 0.016, 0.006)],
               0.005, "barrel", bevel=0.0006, rnd=0.001)
    K.text_mark("Mark", "OLYMPIA", (0.0222, 0.0, 0.03), 0.006, "R")
    K.text_mark("MarkL", "12 GA", (-0.0222, 0.0, 0.03), 0.005, "L")
    K.lathe("Bead", [(0.60, 0.0), (0.602, 0.0022), (0.606, 0.0)], "brass", 12, 0, bore + 0.016)
    K.box("RearSight", (0.010, 0.004, 0.004), (0, 0.06, bore + 0.016), "dark", 0.0006)
    K.sling_loop(-0.20, -0.02, 0.019)
    K.sling_loop(0.40, 0.018, -0.021)
    return {"muzzle": (0, 0.622, bore), "rail": (0, 0.0, 0.058), "iron": (0, 0.60, bore + 0.018)}


@design("spas12", "shotgun")
def spas12(K):
    """Dual-mode breaching shotgun: perforated heat shield, ribbed pump, top-folding stock."""
    bore = 0.046
    sg_receiver(K, -0.10, 0.12, 0.066, "primary", 0.036)
    K.heat_shield("Shield", 0.12, 0.48, bore, 0.016, 7)
    K.barrel("Barrel", 0.46, 0.53, bore, 0.0105, "barrel", "body", 16)
    K.tube("MagTube", 0.012, 0.12, 0.46, "primary", 16, 0, 0.016)
    K.lathe("MagCap", [(0.46, 0.0125), (0.48, 0.0125), (0.485, 0.008)], "dark", 16, 0, 0.016)
    K.lathe("Pump", [(0.28, 0.020), (0.285, 0.024), (0.42, 0.024), (0.425, 0.020)], "accent", 20, 0, 0.014, "pump")
    for i in range(7):
        K.lathe("PumpRib%d" % i, [(0.30 + i * 0.017, 0.0245), (0.306 + i * 0.017, 0.0245)], "accent", 20, 0, 0.014, "pump", cap=False)
    K.stock_skeleton("Stock", -0.10, 0.06, 0.22, 0.10, "dark", tube_r=0.006)
    K.box("Hook", (0.03, 0.014, 0.02), (0, -0.30, -0.035), "dark", 0.002)
    K.text_mark("Mark", "BREACHER-12", (-0.0182, 0.0, 0.02), 0.005, "L")
    rifle_lower(K, -0.035, 0.0, 18.0, "accent")
    irons(K, -0.06, 0.47, 0.066, bore + 0.016, 0.080)
    return {"muzzle": (0, 0.53, bore), "rail": (0, 0.01, 0.0715), "iron": (0, 0.47, 0.080)}


# ================================================================== LMGs
# lmg base: grip y -0.085, left hand y 0.36, CoverPivot (0,-0.1,0.086), bore 0.04.

def lmg_cover(K, y0=-0.10, y1=0.10, z=0.084, w=0.05):
    K.prof("Cover", [(y0, z), (y1, z), (y1, z + 0.010), (y0 + 0.02, z + 0.016), (y0, z + 0.014)], w, "primary", bevel=0.003, group="cover")
    K.box("CoverLatch", (0.03, 0.012, 0.008), (0, y0 + 0.006, z + 0.012), "dark", 0.002, "cover")


@design("m249_saw", "lmg")
def m249_saw(K):
    """Belt-fed squad weapon: box receiver, polymer box mag on left, heat shield, bipod."""
    bore = 0.040
    K.prof("Receiver", [(-0.13, -0.012), (0.17, -0.012), (0.17, 0.084), (-0.13, 0.084)], 0.052, "primary", bevel=0.004, seg=3, chamfer=0.005, chamfer_bot=0.003)
    rc = K.last()
    K.port(rc, 0.04, 0.03, 0.08, 0.03, 0.026)
    K.pin("SawPinA", -0.11, 0.01, 0.026, 0.003)
    K.pin("SawPinB", 0.15, 0.01, 0.026, 0.003)
    K.pin("SawPinC", 0.15, 0.07, 0.026, 0.003)
    K.serrations(rc, -0.12, -0.06, 0.0, 0.07, 0.026, 8, 0.001)
    lmg_cover(K, -0.10, 0.12, 0.084, 0.054)
    K.rail("CoverRail", -0.08, 0.10, 0.100, 0.020)
    K.heat_shield("Shield", 0.17, 0.40, bore + 0.004, 0.021, 5)
    K.barrel("Barrel", 0.40, 0.62, bore, 0.0105, "barrel", "body", 16)
    K.flash_hider("Muzzle", 0.62, bore, 0.012, 0.05)
    K.box("CarryHandle", (0.012, 0.10, 0.03), (0.0, 0.25, 0.075), "dark", 0.004)
    K.bipod(0.50, bore - 0.012, 0.16)
    K.prof("Stock", [(-0.13, 0.07), (-0.13, -0.004), (-0.32, -0.04), (-0.34, -0.03), (-0.34, 0.07), (-0.15, 0.08)], 0.04, "accent", bevel=0.005, seg=3, chamfer=0.009, chamfer_bot=0.009)
    K.top_prof("Box", [(-0.075, -0.0), (-0.026, -0.0), (-0.026, 0.12), (-0.075, 0.12)], -0.13, -0.01, "accent", group="mag")
    K.box("BoxLatch", (0.052, 0.02, 0.008), (-0.05, 0.06, -0.134), "dark", 0.002, "mag")
    K.box("Belt", (0.03, 0.08, 0.006), (-0.035, 0.06, 0.06), "brass", 0.002, "mag")
    K.box("ChargeHandle", (0.014, 0.016, 0.014), (0.032, 0.12, 0.04), "dark", 0.002, "bolt")
    K.text_mark("Mark", "SAW-249 5.56", (0.0262, -0.08, 0.04), 0.005, "R")
    rifle_lower(K, -0.085, -0.012, 16.0, "grip")
    irons(K, -0.07, 0.56, 0.10, bore + 0.012, 0.112)
    return {"muzzle": (0, 0.67, bore), "rail": (0, 0.01, 0.105), "iron": (0, 0.56, 0.112), "pivots": {"mag": (-0.05, 0.06, -0.03)}}


@design("pkm_heavy", "lmg")
def pkm_heavy(K):
    """7.62 GPMG: slim milled receiver, skeleton wood stock, fluted barrel, 100-rd can."""
    bore = 0.040
    K.prof("Receiver", [(-0.14, 0.0), (0.16, 0.0), (0.16, 0.082), (-0.12, 0.082), (-0.14, 0.07)], 0.040, "primary", bevel=0.003, chamfer=0.005, chamfer_bot=0.003)
    K.rivets("Rv", [(-0.12, 0.012), (0.14, 0.012), (0.14, 0.07), (-0.10, 0.07)], 0.0202)
    lmg_cover(K, -0.12, 0.12, 0.082, 0.042)
    K.barrel("Barrel", 0.16, 0.64, bore, 0.0115, "barrel", "body", 16)
    for i in range(5):
        K.box("Flute%d" % i, (0.024, 0.03, 0.002), (0, 0.20 + i * 0.05, bore + 0.0115), "dark", 0.0)
    K.tube("GasTube", 0.008, 0.16, 0.42, "barrel", 12, 0, bore - 0.022)
    K.box("GasBlk", (0.02, 0.03, 0.04), (0, 0.42, bore - 0.01), "dark", 0.003)
    K.muzzle_brake("Brake", 0.64, bore, 0.0135, 0.05, "dark", 2)
    K.prof("CarryHandle", [(0.18, bore + 0.012), (0.24, bore + 0.012), (0.23, bore + 0.05), (0.19, bore + 0.05)], 0.012, "wood", bevel=0.003)
    K.prof("Stock", [(-0.14, 0.07), (-0.14, 0.0), (-0.20, -0.03), (-0.33, -0.05), (-0.35, -0.04), (-0.35, 0.06), (-0.16, 0.078)], 0.036, "wood", bevel=0.005, seg=3, chamfer=0.009, chamfer_bot=0.009)
    st = K._PARTS[-1][0]
    K.slots(st, -0.31, -0.18, 0.01, 1, (0.05, 0.12, 0.05))
    K.top_prof("Can", [(-0.09, -0.02), (-0.024, -0.02), (-0.024, 0.12), (-0.09, 0.12)], -0.14, -0.005, "primary", group="mag")
    K.box("CanLid", (0.07, 0.15, 0.008), (-0.057, 0.05, -0.001), "dark", 0.002, "mag")
    K.box("Belt", (0.028, 0.08, 0.006), (-0.03, 0.04, 0.06), "brass", 0.002, "mag")
    K.box("ChargeHandle", (0.014, 0.016, 0.014), (0.024, 0.10, 0.03), "dark", 0.002, "bolt")
    K.bipod(0.52, bore - 0.014, 0.17)
    K.text_mark("Mark", "SOVEREIGN 7.62", (0.0202, -0.06, 0.04), 0.0045, "R")
    rifle_lower(K, -0.085, 0.0, 22.0, "wood")
    irons(K, -0.06, 0.60, 0.096, bore + 0.012, 0.108)
    return {"muzzle": (0, 0.69, bore), "rail": (0, 0.0, 0.100), "iron": (0, 0.60, 0.108), "pivots": {"mag": (-0.057, 0.05, -0.03)}}


@design("minigun_vulcan", "lmg")
def minigun_vulcan(K):
    """Hand-held rotary cannon: six spinning barrels, motor housing, feed chute, carry handle."""
    axis_z = 0.028
    K.prof("Housing", [(-0.22, -0.03), (0.08, -0.03), (0.10, -0.01), (0.10, 0.085), (-0.20, 0.09), (-0.22, 0.07)], 0.07, "primary", bevel=0.008, seg=3, chamfer=0.016, chamfer_bot=0.012)
    K.cyl_x("Motor", 0.03, 0.035, 0.07, -0.12, 0.02, "dark", 20)
    K.box("CarryHandle", (0.018, 0.22, 0.012), (0, -0.06, 0.13), "grip", 0.004)
    K.box("HandlePost0", (0.014, 0.014, 0.04), (0, -0.16, 0.11), "dark", 0.002)
    K.box("HandlePost1", (0.014, 0.014, 0.04), (0, 0.04, 0.11), "dark", 0.002)
    K.top_prof("Chute", [(-0.08, -0.08), (-0.035, -0.08), (-0.035, 0.06), (-0.08, 0.06)], -0.11, 0.0, "dark", group="mag")
    K.box("ChuteBelt", (0.03, 0.1, 0.006), (-0.06, -0.01, 0.004), "brass", 0.002, "mag")
    # rotor
    K.lathe("RotorHub", [(0.10, 0.034), (0.16, 0.034), (0.165, 0.028)], "dark", 24, 0, axis_z, "coil")
    for i in range(6):
        a = i * math.tau / 6
        K.tube("Barrel%d" % i, 0.0072, 0.16, 0.62, "barrel", 12, math.cos(a) * 0.022, axis_z + math.sin(a) * 0.022, "coil")
    for yy in (0.32, 0.58):
        K.lathe("Clamp%d" % int(yy * 100), [(yy, 0.034), (yy + 0.02, 0.034)], "accent", 24, 0, axis_z, "coil")
    K.vgrip("FrontGrip", 0.36, -0.01, 0.07, 0.013, "grip")
    K.box("FrontGripArm", (0.018, 0.02, 0.03), (0, 0.36, 0.0), "dark", 0.002)
    K.text_mark("Mark", "VULCAN-6", (0.0352, -0.06, 0.05), 0.008, "R")
    rifle_lower(K, -0.085, -0.03, 10.0, "grip")
    K.rail("Rail", -0.15, 0.02, 0.136, 0.018)
    irons(K, -0.13, 0.015, 0.141, 0.141, 0.152)
    return {"muzzle": (0, 0.62, axis_z), "rail": (0, -0.07, 0.1415), "iron": (0, 0.015, 0.152), "pivots": {"coil": (0, 0.0, axis_z), "mag": (-0.06, -0.01, -0.05)}}


# ================================================================== SNIPERS
# sniper base: grip y -0.10, left hand y 0.29 z -0.017, bolt on right at y -0.05.

def bolt_assembly(K, y_handle=-0.05, bore=0.04, knob_x=0.034, length=0.10):
    K.tube("BoltBody", 0.0085, y_handle - 0.02, y_handle + length, "barrel", 16, 0, bore + 0.006, "bolt")
    K.box("BoltArm", (knob_x, 0.008, 0.007), (knob_x * 0.5, y_handle, bore + 0.006), "barrel", 0.002, "bolt", rot=(math.radians(-12), "Y"))
    K.lathe("BoltKnob", [(y_handle - 0.008, 0.0), (y_handle - 0.006, 0.006), (y_handle + 0.006, 0.006), (y_handle + 0.008, 0.0)], "dark", 14, knob_x, bore - 0.002, "bolt")


@design("sniper", "sniper")
def sniper_longshot(K):
    """LONGSHOT .50: chassis bolt gun, long fluted barrel, big brake, 5-16x scope."""
    bore = 0.040
    K.prof("Chassis", [(-0.13, -0.01), (0.30, -0.006), (0.30, 0.050), (-0.13, 0.056)], 0.05, "primary", bevel=0.005, seg=3, chamfer=0.009, chamfer_bot=0.007)
    ch = K._PARTS[-1][0]
    K.slots(ch, 0.10, 0.29, 0.02, 4, (0.06, 0.025, 0.012))
    K.prof("Action", [(-0.10, 0.03), (0.12, 0.03), (0.12, 0.066), (-0.10, 0.066)], 0.034, "barrel", bevel=0.004, chamfer=0.005, chamfer_bot=0.005)
    K.rail("Rail", -0.10, 0.28, 0.066)
    K.barrel("Barrel", 0.30, 0.76, bore, 0.012, "barrel", "body", 18)
    for i in range(6):
        K.box("Flute%d" % i, (0.026, 0.05, 0.0015), (0, 0.34 + i * 0.065, bore + 0.012), "dark", 0.0)
    K.muzzle_brake("Brake", 0.76, bore, 0.019, 0.07, "dark", 3)
    K.prof("Stock", [(-0.13, 0.05), (-0.13, -0.01), (-0.20, -0.03), (-0.42, -0.07), (-0.44, -0.06), (-0.44, 0.07), (-0.16, 0.06)], 0.042, "accent", bevel=0.006, seg=3, chamfer=0.009, chamfer_bot=0.009)
    st = K._PARTS[-1][0]
    K.slots(st, -0.38, -0.20, 0.01, 2, (0.06, 0.07, 0.04))
    K.cheek_riser(-0.40, -0.20, 0.064, 0.016, 0.034)
    K.box("Monopod", (0.012, 0.012, 0.05), (0, -0.39, -0.08), "dark", 0.002)
    K.straight_mag("Mag", 0.05, -0.006, 0.08, 0.075, 0.03, "dark", tilt=0.0)
    bolt_assembly(K, -0.06, bore + 0.006, 0.04, 0.12)
    K.bipod(0.26, -0.004, 0.18)
    K.scope("Scope", -0.08, 0.22, 0.104, 0.0127, 0.026, 0.02)
    K.scope_rings([-0.02, 0.14], 0.072, 0.104)
    K.text_mark("Mark", "LONGSHOT .50 BMG", (-0.0252, 0.12, 0.02), 0.0055, "L")
    K.pistol_grip("Grip", -0.10, 0.0, 0.095, 0.036, 0.03, 12.0, "grip")
    K.trigger_group(-0.095, 0.0)
    return {"muzzle": (0, 0.83, bore), "rail": (0, 0.06, 0.0715), "iron": (0, 0.14, 0.104), "scope": (0, 0.07, 0.104),
            "pivots": {"bolt": (0, -0.06, bore + 0.006), "mag": (0, 0.05, -0.02)}}


@design("awm_magnum", "sniper")
def awm_magnum(K):
    """Arctic .338 chassis rifle: thumbhole stock, suppressor-ready muzzle, side folding."""
    bore = 0.040
    K.prof("Stock", [(-0.44, -0.06), (-0.40, -0.075), (-0.24, -0.03), (-0.16, -0.06), (-0.12, -0.02), (0.30, -0.006), (0.30, 0.046),
                     (-0.12, 0.05), (-0.20, 0.064), (-0.42, 0.07), (-0.44, 0.06)], 0.046, "primary", bevel=0.007, seg=3)
    st = K._PARTS[-1][0]
    K.slots(st, -0.25, -0.13, -0.008, 1, (0.06, 0.09, 0.05))
    K.prof("Action", [(-0.10, 0.03), (0.12, 0.03), (0.12, 0.066), (-0.10, 0.066)], 0.034, "barrel", bevel=0.004, chamfer=0.005, chamfer_bot=0.005)
    K.rail("Rail", -0.10, 0.20, 0.066)
    K.barrel("Barrel", 0.30, 0.70, bore, 0.0115, "barrel", "body", 18)
    K.muzzle_brake("Brake", 0.70, bore, 0.016, 0.06, "dark", 2)
    K.box("ButtPad", (0.05, 0.014, 0.15), (0, -0.445, -0.002), "grip", 0.005)
    K.cheek_riser(-0.40, -0.22, 0.070, 0.012, 0.04)
    K.straight_mag("Mag", 0.05, -0.006, 0.07, 0.07, 0.03, "dark")
    bolt_assembly(K, -0.06, bore + 0.006, 0.038, 0.12)
    K.bipod(0.24, -0.004, 0.18)
    K.scope("Scope", -0.07, 0.20, 0.102, 0.0127, 0.023, 0.019)
    K.scope_rings([-0.02, 0.13], 0.072, 0.102)
    K.text_mark("Mark", "ARCTIC .338", (-0.0232, 0.16, 0.02), 0.0055, "L")
    K.trigger_group(-0.095, -0.02)
    return {"muzzle": (0, 0.76, bore), "rail": (0, 0.05, 0.0715), "iron": (0, 0.13, 0.102), "scope": (0, 0.065, 0.102),
            "pivots": {"bolt": (0, -0.06, bore + 0.006), "mag": (0, 0.05, -0.02)}}


@design("barrett_amr", "sniper")
def barrett_amr(K):
    """Semi-auto anti-materiel rifle: huge stamped receiver, arrowhead brake, 10-rd box."""
    bore = 0.042
    K.prof("Upper", [(-0.20, 0.03), (0.32, 0.03), (0.32, 0.074), (-0.18, 0.080), (-0.20, 0.07)], 0.05, "primary", bevel=0.004, seg=3, chamfer=0.006, chamfer_bot=0.002)
    up = K._PARTS[-1][0]
    K.slots(up, 0.14, 0.31, 0.052, 4, (0.06, 0.024, 0.018))
    K.prof("Lower", [(-0.24, -0.02), (0.14, -0.02), (0.14, 0.03), (-0.24, 0.03)], 0.046, "primary", bevel=0.004, chamfer=0.004, chamfer_bot=0.004)
    K.rail("Rail", -0.16, 0.30, 0.080)
    K.barrel("Barrel", 0.32, 0.72, bore, 0.0135, "barrel", "body", 18)
    K.prof("ArrowBrake", [(0.72, bore - 0.016), (0.80, bore - 0.02), (0.82, bore), (0.80, bore + 0.02), (0.72, bore + 0.016)], 0.06, "dark", bevel=0.003)
    K.box("BrakePort", (0.062, 0.02, 0.014), (0, 0.765, bore), "dark", 0.0)
    K.prof("Stock", [(-0.24, 0.03), (-0.24, -0.02), (-0.44, -0.04), (-0.46, -0.03), (-0.46, 0.08), (-0.42, 0.09), (-0.26, 0.08)], 0.046, "accent", bevel=0.006, seg=3, chamfer=0.009, chamfer_bot=0.009)
    K.box("ButtPad", (0.05, 0.016, 0.13), (0, -0.465, 0.02), "grip", 0.005)
    K.straight_mag("Mag", 0.07, -0.02, 0.10, 0.085, 0.04, "dark")
    K.box("ChargeHandle", (0.02, 0.02, 0.016), (0.034, -0.06, 0.06), "barrel", 0.003, "bolt")
    K.bipod(0.28, 0.031, 0.2)
    K.scope("Scope", -0.10, 0.20, 0.118, 0.015, 0.028, 0.021)
    K.scope_rings([-0.04, 0.14], 0.086, 0.118, 0.015)
    K.text_mark("Mark", "AMR-82  .50", (-0.0252, 0.0, 0.05), 0.008, "L")
    K.pistol_grip("Grip", -0.10, -0.02, 0.09, 0.038, 0.032, 14.0, "grip")
    K.trigger_group(-0.095, -0.02)
    return {"muzzle": (0, 0.82, bore), "rail": (0, 0.05, 0.0855), "iron": (0, 0.14, 0.118), "scope": (0, 0.05, 0.118),
            "pivots": {"bolt": (0.034, -0.06, 0.06), "mag": (0, 0.07, -0.03)}}


@design("kar98k_marksman", "sniper")
def kar98k(K):
    """Classic bolt carbine: full wood stock, bent bolt, short side-mounted scope."""
    bore = 0.040
    K.prof("Stock", [(-0.44, -0.07), (-0.40, -0.075), (-0.16, -0.04), (-0.12, -0.012), (0.42, 0.016), (0.43, 0.040), (0.12, 0.044),
                     (-0.12, 0.042), (-0.30, 0.04), (-0.44, 0.05)], 0.040, "wood", bevel=0.006, seg=3)
    K.checker("StockChk", [(-0.10, -0.006), (0.06, 0.006), (0.06, 0.034), (-0.10, 0.032)], 0.0200, 0.0042, 0.0009, "wood", "body", margin=0.004)
    K.prof("Action", [(-0.10, 0.03), (0.12, 0.03), (0.12, 0.062), (-0.10, 0.062)], 0.028, "barrel", bevel=0.004, chamfer=0.005, chamfer_bot=0.005)
    ac = K.last()
    K.cut_slot(ac, 0.07, 0.012, (0.014, 0.03, 0.048), depth=0.012, axis="X", seg=4)
    K.box("BoltShroud", (0.022, 0.03, 0.022), (0, -0.115, 0.046), "barrel", 0.004, "bolt")
    K.box("SafetyFlag", (0.004, 0.014, 0.012), (0, -0.125, 0.062), "dark", 0.001, "bolt")
    K.barrel("Barrel", 0.12, 0.68, bore, 0.0095, "barrel", "body", 20)
    K.lathe("Band0", [(0.30, 0.016), (0.301, 0.0172), (0.315, 0.0172), (0.316, 0.016)], "barrel", 24, 0, 0.03, cap=False)
    K.lathe("Band1", [(0.40, 0.016), (0.401, 0.0172), (0.411, 0.0172), (0.412, 0.016)], "barrel", 24, 0, 0.03, cap=False)
    for yy in (0.308, 0.406):
        K.screw("BandScrew%d" % int(yy * 1000), (0.0172, yy, 0.030), 0.0026, 0.001, "X", 1, "barrel")
        K.screw("BandScrewL%d" % int(yy * 1000), (-0.0172, yy, 0.030), 0.0026, 0.001, "X", -1, "barrel")
    K.tube("CleaningRod", 0.0022, 0.30, 0.665, "barrel", 10, 0, bore - 0.014)
    K.box("ButtPlate", (0.042, 0.008, 0.12), (0, -0.445, -0.012), "barrel", 0.003)
    for i in range(2):
        K.screw("ButtScrew%d" % i, (0, -0.449, -0.045 + i * 0.065), 0.003, 0.001, "Y", -1, "barrel")
    K.sling_loop(-0.36, -0.055, 0.0)
    K.sling_loop(0.405, 0.012, 0.0)
    K.box("Floorplate", (0.024, 0.08, 0.008), (0, 0.04, -0.008), "barrel", 0.002, "mag")
    K.screw("FloorScrew", (0, 0.085, -0.0125), 0.003, 0.001, "Z", -1, "barrel", "mag")
    bolt_assembly(K, -0.06, bore + 0.004, 0.04, 0.12)
    K.prof("FSHood", [(0.64, bore + 0.006), (0.67, bore + 0.006), (0.67, bore + 0.03), (0.64, bore + 0.03)], 0.018, "dark", bevel=0.002)
    K.cut_cyl_y(K.last(), 0.008, 0.63, 0.68, 0, bore + 0.018, 16)
    K.prof("RearLadder", [(0.15, bore + 0.009), (0.20, bore + 0.009), (0.20, bore + 0.026), (0.15, bore + 0.030)], 0.020, "dark", bevel=0.001)
    K.cut_box(K.last(), (0.008, 0.06, 0.010), (0, 0.175, bore + 0.022))
    K.text_mark("Mark", "K-98 MARKSMAN", (-0.0142, 0.03, 0.045), 0.004, "L")
    K.text_mark("MarkR", "MOD 98", (0.0142, 0.03, 0.045), 0.004, "R")
    K.trigger_group(-0.095, -0.03)
    for side in (-1, 1):
        K.box("RearEar" + (".001" if side > 0 else ""), (0.004, 0.008, 0.012), (side * 0.006, 0.175, bore + 0.036), "dark", 0.0006)
    K.box("RearSight", (0.008, 0.008, 0.003), (0, 0.175, bore + 0.0315), "dark", 0.0005)
    K.prof("FrontRamp", [(0.635, bore + 0.006), (0.67, bore + 0.006), (0.67, bore + 0.026), (0.645, bore + 0.026)], 0.010, "dark", bevel=0.001)
    K.box("FrontPost", (0.003, 0.004, 0.014), (0, 0.655, bore + 0.031), "dark", 0.0005)
    return {"muzzle": (0, 0.68, bore), "rail": (0, 0.05, 0.062), "iron": (0, 0.655, bore + 0.038),
            "pivots": {"bolt": (0, -0.06, bore + 0.004), "mag": (0, 0.04, -0.01)}}


@design("vss_vintorez", "sniper")
def vss(K):
    """Integrally-suppressed marksman rifle: skeleton wood stock, fat can, short scope."""
    bore = 0.040
    K.prof("Receiver", [(-0.12, 0.0), (0.12, 0.0), (0.12, 0.06), (-0.10, 0.064), (-0.12, 0.054)], 0.032, "primary", bevel=0.003, chamfer=0.005, chamfer_bot=0.003)
    K.rivets("Rv", [(-0.10, 0.01), (0.10, 0.01)], 0.0162)
    K.prof("Guard", [(0.12, 0.004), (0.24, 0.008), (0.24, 0.05), (0.12, 0.054)], 0.042, "wood", bevel=0.006, seg=3, chamfer=0.011, chamfer_bot=0.011)
    K.suppressor("Can", 0.20, bore, 0.023, 0.40, "dark")
    K.prof("Stock", [(-0.12, 0.054), (-0.12, 0.0), (-0.18, -0.02), (-0.40, -0.06), (-0.42, -0.05), (-0.42, 0.06), (-0.14, 0.064)], 0.036, "wood", bevel=0.006, seg=3, chamfer=0.009, chamfer_bot=0.009)
    st = K._PARTS[-1][0]
    K.slots(st, -0.36, -0.18, 0.01, 1, (0.05, 0.14, 0.05))
    K.straight_mag("Mag", 0.06, -0.0, 0.08, 0.05, 0.026, "dark", tilt=-6.0)
    K.box("ChargeHandle", (0.014, 0.012, 0.01), (0.022, -0.04, 0.045), "barrel", 0.002, "bolt")
    K.scope("Scope", -0.06, 0.14, 0.094, 0.011, 0.019, 0.018, "dark", turrets=True)
    K.box("SideMount", (0.012, 0.10, 0.03), (-0.02, 0.04, 0.072), "dark", 0.003)
    K.text_mark("Mark", "VINTO 9x39", (-0.0162, 0.0, 0.03), 0.0045, "L")
    K.pistol_grip("Grip", -0.10, 0.0, 0.09, 0.034, 0.028, 18.0, "grip")
    K.trigger_group(-0.095, 0.0)
    return {"muzzle": (0, 0.60, bore), "rail": (0, 0.04, 0.064), "iron": (0, 0.10, 0.094), "scope": (0, 0.04, 0.094),
            "pivots": {"mag": (0, 0.06, -0.02), "bolt": (0.022, -0.04, 0.045)}}


# ================================================================== LAUNCHERS

@design("rpg7", "sniper")
def rpg7(K):
    """Recoilless rocket launcher: steel tube, wood heat guards, flared venturi, PG warhead."""
    tz = 0.040
    K.lathe("Tube", [(-0.36, 0.034), (-0.30, 0.028), (-0.26, 0.022), (0.46, 0.022), (0.47, 0.024), (0.48, 0.024)], "primary", 24, 0, tz)
    K.lathe("Venturi", [(-0.42, 0.046), (-0.40, 0.046), (-0.33, 0.030)], "dark", 24, 0, tz)
    K.lathe("Guard0", [(-0.06, 0.026), (-0.055, 0.031), (0.12, 0.031), (0.125, 0.026)], "wood", 24, 0, tz)
    for yy in (-0.05, 0.11):
        K.lathe("GuardBand%d" % int(yy * 100), [(yy, 0.0315), (yy + 0.008, 0.0315)], "barrel", 24, 0, tz, cap=False)
    K.pistol_grip("Grip", -0.10, tz - 0.022, 0.09, 0.036, 0.028, 10.0, "accent")
    K.trigger_group(-0.095, tz - 0.022)
    K.pistol_grip("FrontGrip", 0.05, tz - 0.022, 0.07, 0.034, 0.026, 4.0, "accent", fingers=False)
    K.box("SightBlock", (0.026, 0.03, 0.012), (-0.03, 0.0, tz + 0.026), "dark", 0.003)
    K.box("OpticMount", (0.01, 0.06, 0.02), (-0.028, 0.0, tz + 0.012), "dark", 0.002)
    sx = -0.040  # sights ride on the left of the tube so the warhead stays out of the sight line
    for side in (-1, 1):
        K.box("RearEar" + (".001" if side > 0 else ""), (0.004, 0.006, 0.03), (sx + side * 0.008, 0.0, tz + 0.04), "dark", 0.0006)
    K.box("RearSight", (0.012, 0.006, 0.004), (sx, 0.0, tz + 0.034), "dark", 0.0006)
    K.box("RearArm", (0.03, 0.02, 0.008), (sx * 0.5 - 0.004, 0.0, tz + 0.03), "dark", 0.001)
    K.box("FrontSight", (0.03, 0.012, 0.01), (sx * 0.5 - 0.004, 0.40, tz + 0.03), "dark", 0.001)
    K.box("FrontPost", (0.003, 0.006, 0.03), (sx, 0.40, tz + 0.044), "dark", 0.0006)
    # warhead (mag group so it drops on reload)
    K.lathe("WarheadBody", [(0.47, 0.018), (0.50, 0.040), (0.60, 0.044), (0.64, 0.034), (0.70, 0.010), (0.72, 0.004)], "accent", 32, 0, tz, "mag")
    K.lathe("WarheadTip", [(0.72, 0.004), (0.735, 0.006), (0.74, 0.0)], "barrel", 16, 0, tz, "mag")
    K.lathe("WarheadBand", [(0.53, 0.0445), (0.55, 0.0445)], "red", 32, 0, tz, "mag", cap=False)
    K.lathe("WarheadNeck", [(0.475, 0.0205), (0.478, 0.0225), (0.492, 0.0225), (0.495, 0.0205)], "barrel", 24, 0, tz, "mag", cap=False)
    for i in range(6):
        a = i * math.tau / 6
        K.box("WarheadFin%d" % i, (0.0016, 0.05, 0.014), (math.cos(a) * 0.036, 0.545, tz + math.sin(a) * 0.036), "accent", 0.0005, "mag", rot=(a, "Y"))
    K.box("Sling", (0.004, 0.24, 0.004), (0.024, 0.10, tz - 0.026), "grip", 0.001)
    for yy in (-0.20, 0.30):
        K.lathe("TubeRib%d" % int(yy * 100), [(yy, 0.0232), (yy + 0.001, 0.0245), (yy + 0.007, 0.0245), (yy + 0.008, 0.0232)], "barrel", 32, 0, tz, cap=False)
    K.knurl_ring("VenturiKnurl", -0.415, tz, 0.0462, 0.012, 36, "dark")
    K.sling_loop(0.30, tz - 0.03, 0.0)
    K.text_mark("Mark", "RL-7  PG", (-0.0315, 0.30, tz), 0.008, "L")
    return {"muzzle": (0, 0.74, tz), "rail": (0, 0.0, tz + 0.036), "iron": (sx, 0.40, tz + 0.058),
            "pivots": {"mag": (0, 0.47, tz)}}


@design("m79_thumper", "shotgun")
def m79(K):
    """Break-open 40 mm launcher: fat barrel, ladder sight, wood stock with rubber pad."""
    bz = 0.040
    K.prof("Receiver", [(-0.08, 0.004), (0.06, 0.004), (0.06, 0.064), (-0.06, 0.066), (-0.08, 0.05)], 0.046, "barrel", bevel=0.004, seg=3, chamfer=0.005, chamfer_bot=0.003)
    rc = K.last()
    K.cut_slot(rc, 0.06, 0.02, (0, -0.02, 0.066), depth=0.02, axis="Z", seg=5)
    K.barrel("Barrel", 0.06, 0.405, bz, 0.026, "primary", "body", 32, bore=0.0205)
    K.lathe("BarrelBand", [(0.36, 0.0268), (0.362, 0.0282), (0.374, 0.0282), (0.376, 0.0268)], "barrel", 32, 0, bz, cap=False)
    K.prof("Forend", [(0.18, -0.002), (0.40, 0.004), (0.40, 0.024), (0.18, 0.024)], 0.048, "wood", bevel=0.007, seg=3, chamfer=0.012, chamfer_bot=0.012)
    K.checker("ForendChk", [(0.20, 0.002), (0.38, 0.006), (0.38, 0.022), (0.20, 0.022)], 0.0240, 0.0045, 0.0009, "wood", "body", margin=0.004)
    K.stock_fixed("Stock", -0.08, 0.054, 0.24, 0.05, 0.11, 0.04, "wood", 0.04)
    K.pistol_grip("Grip", -0.035, 0.004, 0.06, 0.036, 0.03, 30.0, "wood", fingers=False)
    K.trigger_group(-0.03, 0.004)
    K.box("Latch", (0.008, 0.02, 0.012), (0, -0.04, 0.07), "dark", 0.002)
    K.pin("HingePin", 0.055, 0.006, 0.023, 0.003, "barrel")
    for side in (-1, 1):
        K.box("LadderPost%d" % side, (0.003, 0.006, 0.03), (side * 0.01, 0.12, bz + 0.04), "dark", 0.0005)
        K.screw("LadderScrew%d" % side, (side * 0.0115, 0.12, bz + 0.028), 0.002, 0.0008, "X", side, "barrel")
    K.box("RearSight", (0.022, 0.006, 0.003), (0, 0.12, bz + 0.052), "dark", 0.0005)
    for i in range(4):
        K.box("LadderTick%d" % i, (0.02, 0.0012, 0.0012), (0.0, 0.12, bz + 0.032 + i * 0.006), "mark", 0.0)
    K.box("FrontPost", (0.004, 0.006, 0.014), (0, 0.38, bz + 0.032), "dark", 0.0006)
    K.box("FrontBase", (0.010, 0.014, 0.006), (0, 0.38, bz + 0.026), "dark", 0.001)
    K.sling_loop(-0.20, -0.03, 0.021)
    K.sling_loop(0.30, 0.0, -0.025)
    K.text_mark("Mark", "THUMPER 40", (0.0262, 0.25, bz), 0.008, "R")
    return {"muzzle": (0, 0.406, bz), "rail": (0, 0.0, 0.066), "iron": (0, 0.38, bz + 0.046)}


@design("m32_rotary", "shotgun")
def m32(K):
    """Six-shot revolving grenade launcher: big cylinder, short barrel, tube stock, front grip."""
    bz = 0.044
    K.prof("Frame", [(-0.10, 0.02), (0.18, 0.02), (0.18, 0.09), (-0.10, 0.09)], 0.02, "primary", bevel=0.003, chamfer=0.003, chamfer_bot=0.0)
    K.lathe("Cylinder", [(-0.04, 0.05), (-0.035, 0.058), (0.12, 0.058), (0.125, 0.05)], "accent", 30, 0, bz, "mag")
    for i in range(6):
        a = i * math.tau / 6
        K.box("CylFlute%d" % i, (0.006, 0.12, 0.006), (math.cos(a) * 0.058, 0.04, bz + math.sin(a) * 0.058), "dark", 0.001, "mag")
    K.barrel("Barrel", 0.125, 0.36, bz, 0.025, "primary", "body", 24)
    K.tube("BarrelBore", 0.021, 0.358, 0.362, "dark", 20, 0, bz)
    K.rail("TopRail", 0.13, 0.33, bz + 0.025, 0.018)
    K.box("Spine", (0.02, 0.30, 0.016), (0, 0.04, bz + 0.064), "primary", 0.003)
    K.box("Riser", (0.022, 0.16, 0.034), (0, 0.0, bz + 0.089), "primary", 0.003)
    K.rail("SightRail", -0.07, 0.07, bz + 0.106, 0.020)
    K.stock_buffer("Stock", -0.10, 0.06, 0.21, "accent")
    K.vgrip("FrontGrip", 0.33, bz - 0.025, 0.07, 0.013, "grip")
    K.rear_aperture(-0.05, bz + 0.111, bz + 0.124)
    K.front_sight_post(0.06, bz + 0.111, bz + 0.124)
    K.text_mark("Mark", "MGL-6 40MM", (0.0102, -0.05, 0.05), 0.006, "R")
    rifle_lower(K, -0.035, 0.02, 16.0, "grip")
    return {"muzzle": (0, 0.362, bz), "rail": (0, 0.0, bz + 0.1115), "iron": (0, 0.06, bz + 0.124),
            "pivots": {"mag": (0, 0.04, bz)}}

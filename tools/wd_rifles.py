"""Rifle / battle-rifle / crossbow designs (see weapon_designs.py)."""

import math

from weapon_designs import design, irons, rifle_lower


def ar_upper(K, y0, y1, z_top=0.062, role="primary", width=0.030, name="Upper"):
    """Flat-top upper receiver with forward assist, brass deflector and ejection port."""
    K.prof(name, [(y0, 0.026), (y1, 0.026), (y1, z_top - 0.004), (y1 - 0.006, z_top), (y0 + 0.006, z_top), (y0, z_top - 0.006)], width, role, chamfer=0.005, chamfer_bot=0.0)
    up = K.last()
    py = (y0 + y1) * 0.5 + 0.01
    K.port(up, py, 0.040, 0.05, 0.014, width * 0.5)
    K.box(name + "Assist", (0.012, 0.03, 0.014), (width * 0.5 + 0.004, y0 + 0.03, 0.046), role, 0.003)
    K.lathe(name + "AssistBtn", [(y0 + 0.018, 0.0062), (y0 + 0.024, 0.0062), (y0 + 0.026, 0.0052)], "barrel", 14, width * 0.5 + 0.004, 0.046, axis="Y")
    K.box(name + "Deflector", (0.008, 0.012, 0.014), (width * 0.5 + 0.003, py - 0.034, 0.042), role, 0.002, rot=(math.radians(-22), "Z"))
    K.box(name + "DustCover", (0.0022, 0.056, 0.016), (width * 0.5 + 0.0012, py + 0.002, 0.0265), "accent", 0.0008, rot=(math.radians(-24), "Y"))
    K.pin(name + "_pinF", y1 - 0.02, 0.031, width * 0.5, 0.0024, "barrel")
    K.pin(name + "_pinR", y0 + 0.012, 0.031, width * 0.5, 0.0024, "barrel")
    K.serrations(up, y0 + 0.012, y0 + 0.04, 0.030, 0.05, width * 0.5, 6, 0.0009)
    return up


def ar_lower(K, y0, y1, role="primary", width=0.031, magwell_y=0.085):
    K.prof("Lower", [(y0, 0.026), (y0, 0.0), (y0 + 0.03, -0.006), (magwell_y + 0.03, -0.006), (y1, 0.010), (y1, 0.026)], width, role, chamfer=0.004, chamfer_bot=0.004)
    lo = K.last()
    K.prof("MagWell", [(magwell_y - 0.028, 0.002), (magwell_y + 0.030, 0.002), (magwell_y + 0.034, -0.022), (magwell_y - 0.03, -0.022)], width + 0.003, role, bevel=0.002, chamfer=0.002, chamfer_bot=0.0)
    mw = K.last()
    K.mag_well(mw, magwell_y - 0.022, magwell_y + 0.024, 0.004, -0.022, width - 0.006)
    K.selector_lever("Selector", width * 0.5 + 0.0002, y0 + 0.045, 0.014, 1)
    K.box("MagRelease", (0.004, 0.008, 0.008), (width * 0.5 + 0.001, magwell_y - 0.03, 0.006), "dark", 0.001)
    K.box("BoltCatch", (0.003, 0.008, 0.016), (-width * 0.5 - 0.001, magwell_y - 0.036, 0.020), "dark", 0.001)
    K.pin("LowerPinF", y1 - 0.012, 0.018, width * 0.5, 0.0026, "barrel")
    K.pin("LowerPinR", y0 + 0.016, 0.016, width * 0.5, 0.0026, "barrel")
    K.serrations(lo, y0 + 0.03, y0 + 0.075, 0.002, 0.022, width * 0.5, 9, 0.0008)
    return lo


def mlok_guard(K, y0, y1, z_bot=0.004, z_top=0.062, width=0.040, role="primary", n=5, name="Handguard"):
    K.prof(name, [(y0, z_bot + 0.004), (y0 + 0.004, z_bot), (y1 - 0.004, z_bot), (y1, z_bot + 0.004),
                  (y1, z_top - 0.006), (y1 - 0.004, z_top), (y0 + 0.004, z_top), (y0, z_top - 0.006)], width, role, bevel=0.003, seg=3, chamfer=0.008, chamfer_bot=0.006)
    g = K._PARTS[-1][0]
    zc = (z_bot + z_top) * 0.5 - 0.002
    K.slots(g, y0 + 0.02, y1 - 0.02, zc, n, (width + 0.01, (y1 - y0 - 0.04) / n * 0.55, 0.008))
    # 45-degree lightening cuts on the upper flats + barrel-nut clamp screws
    for side in (-1, 1):
        for i in range(max(2, n - 1)):
            yy = y0 + 0.03 + (y1 - y0 - 0.06) * (i + 0.5) / max(1, n - 1)
            K.cut_slot(g, 0.018, 0.005, (side * width * 0.5, yy, z_top - 0.012), depth=0.012, axis="X", rot=(math.radians(side * 45), "Y"), seg=4)
        for yy in (y0 + 0.012, y1 - 0.012):
            K.screw("%s_sc%d_%d" % (name, side, int(yy * 1000)), (side * width * 0.5, yy, z_bot + 0.012), 0.0024, 0.001, "X", side, "barrel")
    return g


@design("m4_carbine", "rifle")
def m4_carbine(K):
    """Short special-ops carbine: free-float slotted rail, crane stock, birdcage."""
    bore = 0.036
    ar_upper(K, -0.10, 0.11, 0.062)
    ar_lower(K, -0.10, 0.07, "primary")
    K.rail("UpperRail", -0.095, 0.105, 0.062)
    mlok_guard(K, 0.11, 0.38, 0.006, 0.062, 0.040, "primary", 5)
    K.rail("GuardRail", 0.115, 0.375, 0.062)
    K.barrel("Barrel", 0.38, 0.47, bore, 0.0085, "barrel", "body", 16)
    K.box("GasBlk", (0.018, 0.018, 0.022), (0, 0.395, bore + 0.006), "dark", 0.002)
    K.flash_hider("Muzzle", 0.47, bore, 0.0105, 0.05)
    K.stock_buffer("Stock", -0.10, 0.06, 0.205, "accent")
    K.box("StockLatch", (0.008, 0.03, 0.01), (0, -0.20, 0.008), "dark", 0.002)
    K.straight_mag("Mag", 0.085, -0.004, 0.15, 0.036, 0.022, "dark", tilt=-9.0)
    K.box("ChargeHandle", (0.03, 0.012, 0.008), (0, -0.098, 0.058), "dark", 0.0015, "bolt")
    K.vgrip("Foregrip", 0.31, 0.006, 0.06, 0.0115, "grip", angle=-12)
    K.text_mark("Mark", "DP CARBINE 5.56", (-0.0158, 0.0, 0.012), 0.004, "L")
    rifle_lower(K, -0.04, 0.0, 18.0, "grip")
    irons(K, -0.07, 0.36, 0.067, 0.067, 0.081)
    return {"muzzle": (0, 0.52, bore), "rail": (0, 0.02, 0.0675), "iron": (0, 0.36, 0.081)}


@design("scar_h", "rifle")
def scar_h(K):
    """Monolithic-upper battle rifle, folding stock, straight 7.62 mag."""
    bore = 0.038
    K.prof("Upper", [(-0.11, 0.024), (0.30, 0.024), (0.30, 0.040), (0.33, 0.044), (0.33, 0.060), (0.30, 0.066), (-0.11, 0.066)], 0.042, "primary", bevel=0.004, seg=3, chamfer=0.006, chamfer_bot=0.002)
    up = K._PARTS[-1][0]
    K.slots(up, 0.16, 0.30, 0.034, 3, (0.05, 0.025, 0.012))
    K.rail("TopRail", -0.105, 0.325, 0.066)
    K.rail("SideRail", 0.17, 0.29, 0.036, 0.017, 0.024)
    K.prof("Lower", [(-0.10, 0.026), (-0.10, 0.004), (0.12, -0.004), (0.12, 0.026)], 0.036, "accent", chamfer=0.004, chamfer_bot=0.004)
    K.prof("MagWell", [(0.045, 0.002), (0.115, 0.002), (0.118, -0.026), (0.045, -0.026)], 0.038, "accent", bevel=0.002, chamfer=0.002, chamfer_bot=0.0)
    K.box("ChargeHandle", (0.012, 0.02, 0.01), (-0.026, 0.20, 0.052), "dark", 0.002, "bolt")
    K.barrel("Barrel", 0.33, 0.50, bore, 0.0095, "barrel", "body", 16)
    K.muzzle_brake("Brake", 0.50, bore, 0.0125, 0.055, "dark", 3)
    K.box("GasRegulator", (0.02, 0.024, 0.02), (0, 0.345, bore + 0.012), "dark", 0.002)
    K.prof("Stock", [(-0.11, 0.064), (-0.11, 0.010), (-0.17, 0.0), (-0.32, -0.04), (-0.335, -0.03), (-0.335, 0.064), (-0.32, 0.07), (-0.13, 0.07)], 0.034, "accent", bevel=0.004, seg=3, chamfer=0.009, chamfer_bot=0.009)
    st = K._PARTS[-1][0]
    K.slots(st, -0.30, -0.16, 0.035, 2, (0.05, 0.05, 0.03))
    K.cheek_riser(-0.31, -0.17, 0.07, 0.008)
    K.box("StockHinge", (0.04, 0.02, 0.04), (0, -0.11, 0.045), "dark", 0.003)
    K.straight_mag("Mag", 0.08, -0.02, 0.12, 0.044, 0.026, "dark", tilt=-4.0)
    K.text_mark("Mark", "HVY-17  7.62 NATO", (-0.0212, 0.08, 0.045), 0.0042, "L")
    rifle_lower(K, -0.04, -0.004, 16.0, "grip")
    irons(K, -0.08, 0.31, 0.071, 0.071, 0.084)
    return {"muzzle": (0, 0.555, bore), "rail": (0, 0.03, 0.0715), "iron": (0, 0.31, 0.084)}


@design("famas_burst", "rifle")
def famas_burst(K):
    """Bullpup burst rifle: long top carry-handle rail, mag behind the grip."""
    bore = 0.034
    K.prof("Body", [(-0.30, 0.0), (0.12, -0.004), (0.20, 0.010), (0.25, 0.012), (0.25, 0.052), (0.08, 0.058), (-0.25, 0.058), (-0.30, 0.050)], 0.044, "primary", bevel=0.005, seg=3, chamfer=0.012, chamfer_bot=0.008)
    K.prof("Butt", [(-0.33, -0.05), (-0.30, -0.05), (-0.30, 0.058), (-0.33, 0.056)], 0.046, "grip", bevel=0.004)
    K.prof("Handle", [(-0.22, 0.058), (0.16, 0.058), (0.18, 0.064), (0.13, 0.092), (-0.18, 0.094), (-0.22, 0.08)], 0.022, "primary", bevel=0.004, seg=3, chamfer=0.006, chamfer_bot=0.0)
    h = K._PARTS[-1][0]
    K.slots(h, -0.16, 0.10, 0.073, 2, (0.04, 0.10, 0.018))
    K.rail("HandleRail", -0.15, 0.10, 0.094, 0.020)
    K.prof("Guard", [(0.12, -0.004), (0.25, 0.012), (0.25, -0.018), (0.12, -0.03)], 0.040, "accent", bevel=0.004, chamfer=0.011, chamfer_bot=0.011)
    K.barrel("Barrel", 0.25, 0.44, bore, 0.0085, "barrel", "body", 16)
    K.flash_hider("Muzzle", 0.44, bore, 0.0115, 0.045)
    K.box("Cheek", (0.046, 0.14, 0.012), (0, -0.22, 0.064), "grip", 0.004)
    K.straight_mag("Mag", -0.13, 0.0, 0.13, 0.034, 0.022, "dark", tilt=-6.0)
    K.box("ChargeHandle", (0.01, 0.018, 0.01), (0, 0.02, 0.09), "dark", 0.002, "bolt")
    K.prof("GripGuard", [(-0.06, 0.0), (0.06, -0.004), (0.065, -0.10), (0.045, -0.104), (0.04, -0.03), (-0.04, -0.028)], 0.024, "accent", bevel=0.003)
    K.pistol_grip("Grip", -0.035, 0.0, 0.098, 0.034, 0.028, 16.0, "grip")
    K.text_mark("Mark", "BRST-2", (-0.0222, -0.12, 0.03), 0.006, "L")
    irons(K, -0.14, 0.11, 0.094, 0.094, 0.104)
    return {"muzzle": (0, 0.485, bore), "rail": (0, -0.03, 0.0995), "iron": (0, 0.11, 0.104)}


@design("aug_a3", "rifle")
def aug_a3(K):
    """Bullpup with smooth polymer shell, enclosed trigger guard and folding grip."""
    bore = 0.034
    K.prof("Shell", [(-0.33, -0.045), (-0.18, -0.06), (-0.06, -0.03), (0.02, -0.02), (0.10, 0.004), (0.10, 0.050), (-0.10, 0.056), (-0.30, 0.052), (-0.335, 0.03)], 0.048, "accent", bevel=0.008, seg=4, chamfer=0.014, chamfer_bot=0.011)
    K.box("Receiver", (0.036, 0.26, 0.022), (0, -0.02, 0.062), "primary", 0.003)
    K.rail("Rail", -0.13, 0.10, 0.073)
    K.prof("GuardLoop", [(-0.07, -0.025), (0.06, -0.012), (0.075, -0.11), (0.05, -0.115), (0.045, -0.04), (-0.07, -0.04)], 0.03, "accent", bevel=0.004)
    K.tube("BarrelJacket", 0.016, 0.10, 0.25, "primary", 20, 0, bore)
    K.barrel("Barrel", 0.25, 0.42, bore, 0.0085, "barrel", "body", 16)
    K.flash_hider("Muzzle", 0.42, bore, 0.011, 0.04)
    K.vgrip("FoldGrip", 0.25, bore - 0.014, 0.07, 0.012, "grip", angle=-18)
    K.straight_mag("Mag", -0.15, -0.02, 0.12, 0.034, 0.022, "dark", tilt=-8.0)
    K.box("ChargeHandle", (0.008, 0.014, 0.012), (-0.024, 0.07, 0.06), "dark", 0.002, "bolt")
    K.pistol_grip("Grip", -0.03, 0.0, 0.095, 0.034, 0.028, 14.0, "grip")
    K.text_mark("Mark", "STG-3", (-0.0245, -0.22, 0.01), 0.008, "L")
    irons(K, -0.10, 0.08, 0.077, 0.077, 0.087)
    return {"muzzle": (0, 0.46, bore), "rail": (0, -0.03, 0.078), "iron": (0, 0.08, 0.087)}


@design("honey_badger", "rifle")
def honey_badger(K):
    """Integrally-suppressed PDW-rifle with skeleton stock."""
    bore = 0.036
    ar_upper(K, -0.10, 0.11, 0.062)
    ar_lower(K, -0.10, 0.07, "primary")
    K.rail("UpperRail", -0.095, 0.105, 0.062)
    mlok_guard(K, 0.11, 0.33, 0.004, 0.062, 0.044, "primary", 4)
    K.rail("GuardRail", 0.115, 0.325, 0.062)
    K.suppressor("Can", 0.24, bore, 0.020, 0.29, "dark")
    K.stock_skeleton("Stock", -0.10, 0.058, 0.19, 0.10, "dark")
    K.straight_mag("Mag", 0.085, -0.004, 0.13, 0.036, 0.022, "dark", tilt=-12.0)
    K.box("ChargeHandle", (0.03, 0.012, 0.008), (0, -0.098, 0.058), "dark", 0.0015, "bolt")
    K.text_mark("Mark", "QUIET .300", (-0.016, 0.0, 0.012), 0.004, "L")
    rifle_lower(K, -0.04, 0.0, 18.0, "grip")
    irons(K, -0.07, 0.31, 0.067, 0.067, 0.081)
    return {"muzzle": (0, 0.53, bore), "rail": (0, 0.03, 0.0675), "iron": (0, 0.31, 0.081)}


@design("crossbow_fury", "rifle")
def crossbow_fury(K):
    """Tactical compound crossbow: stock + rail, recurve limbs with cams, bolt."""
    K.prof("Stock", [(-0.33, -0.02), (-0.30, -0.06), (-0.12, -0.02), (-0.06, 0.0), (0.12, 0.0), (0.12, 0.034), (-0.32, 0.05)], 0.036, "accent", bevel=0.006, seg=3, chamfer=0.009, chamfer_bot=0.009)
    st = K._PARTS[-1][0]
    K.slots(st, -0.28, -0.14, 0.008, 2, (0.05, 0.05, 0.03))
    K.prof("Barrel", [(0.10, 0.012), (0.52, 0.018), (0.52, 0.038), (0.10, 0.040)], 0.03, "primary", bevel=0.003)
    b = K._PARTS[-1][0]
    K.slots(b, 0.15, 0.48, 0.022, 4, (0.05, 0.05, 0.01))
    K.box("FlightGroove", (0.006, 0.42, 0.003), (0, 0.31, 0.0405), "dark", 0.0)
    K.rail("TopRail", -0.06, 0.12, 0.05)
    K.box("Riser", (0.03, 0.18, 0.012), (0, 0.03, 0.044), "primary", 0.002)
    K.box("LimbPocket", (0.06, 0.04, 0.03), (0, 0.52, 0.028), "dark", 0.003)
    for side in (-1, 1):
        K.box("Limb%d" % side, (0.22, 0.016, 0.009), (side * 0.13, 0.50, 0.028), "dark", 0.003, rot=(math.radians(side * -14), "Z"))
        K.cyl_x("CamAxle%d" % side, 0.003, side * 0.235 - 0.012, side * 0.235 + 0.012, 0.47, 0.028, "barrel", 10)
        K.box("Cam%d" % side, (0.008, 0.036, 0.036), (side * 0.235, 0.47, 0.028), "brass", 0.006)
        sl = math.hypot(0.235, 0.31)
        K.box("String%d" % side, (0.0018, sl, 0.0018), (side * 0.1175, 0.315, 0.040), "dark", 0.0, rot=(-side * math.atan2(0.235, 0.31), "Z"))
    K.tube("Bolt", 0.0035, 0.10, 0.52, "accent", 8, 0, 0.044)
    K.lathe("BoltTip", [(0.52, 0.004), (0.53, 0.007), (0.56, 0.0005)], "red", 10, 0, 0.044)
    K.box("Vane", (0.0012, 0.04, 0.008), (0, 0.12, 0.049), "red", 0.0)
    K.vgrip("Foregrip", 0.31, 0.012, 0.065, 0.012, "grip")
    K.text_mark("Mark", "FURY 185", (0.0182, -0.2, 0.01), 0.006, "R")
    rifle_lower(K, -0.04, 0.0, 22.0, "grip")
    irons(K, -0.03, 0.40, 0.052, 0.040, 0.066)
    return {"muzzle": (0, 0.56, 0.044), "rail": (0, 0.03, 0.056), "iron": (0, 0.40, 0.066)}


@design("mk14_ebr", "rifle")
def mk14_ebr(K):
    """Chassis-stocked DMR: long slotted chassis, adjustable stock, 20-rd box."""
    bore = 0.036
    K.prof("Chassis", [(-0.12, 0.0), (0.40, 0.0), (0.40, 0.060), (-0.12, 0.062)], 0.046, "primary", bevel=0.004, seg=3, chamfer=0.009, chamfer_bot=0.007)
    ch = K._PARTS[-1][0]
    K.slots(ch, 0.12, 0.38, 0.03, 5, (0.06, 0.03, 0.014))
    K.box("Receiver", (0.03, 0.2, 0.02), (0, 0.0, 0.07), "barrel", 0.003)
    K.rail("TopRail", -0.10, 0.39, 0.062)
    K.barrel("Barrel", 0.40, 0.60, bore, 0.0095, "barrel", "body", 16)
    K.muzzle_brake("Brake", 0.60, bore, 0.012, 0.05, "dark", 3)
    K.tube("StockTube", 0.012, -0.30, -0.12, "dark", 16, 0, 0.034)
    K.tube("StockTube2", 0.009, -0.29, -0.12, "dark", 12, 0, 0.0)
    K.prof("Butt", [(-0.33, -0.06), (-0.29, -0.06), (-0.29, 0.06), (-0.33, 0.062)], 0.036, "accent", bevel=0.004)
    K.box("Cheek", (0.03, 0.10, 0.018), (0, -0.24, 0.06), "grip", 0.004)
    K.straight_mag("Mag", 0.07, 0.0, 0.10, 0.05, 0.026, "dark", tilt=-4.0)
    K.box("OpRod", (0.008, 0.02, 0.012), (0.026, 0.13, 0.05), "barrel", 0.002, "bolt")
    K.bipod(0.36, 0.0, 0.17)
    K.text_mark("Mark", "EBR-14 DMR", (-0.0232, 0.25, 0.03), 0.005, "L")
    rifle_lower(K, -0.04, 0.0, 14.0, "grip")
    irons(K, -0.08, 0.38, 0.067, 0.067, 0.081)
    return {"muzzle": (0, 0.65, bore), "rail": (0, 0.05, 0.0675), "iron": (0, 0.38, 0.081)}


@design("fal_osw", "rifle")
def fal_osw(K):
    """Paratrooper battle rifle: tall receiver, carry handle, folding tube stock."""
    bore = 0.036
    K.prof("Receiver", [(-0.11, -0.004), (0.13, -0.004), (0.13, 0.058), (0.10, 0.066), (-0.08, 0.068), (-0.11, 0.06)], 0.034, "primary", bevel=0.003, chamfer=0.005, chamfer_bot=0.003)
    rc = K.last()
    K.port(rc, 0.04, 0.045, 0.06, 0.016, -0.017)
    K.pin("RecvPinA", -0.085, 0.012, 0.0172, 0.0026)
    K.pin("RecvPinB", 0.11, 0.012, 0.0172, 0.0026)
    K.serrations(rc, -0.09, -0.03, 0.02, 0.058, 0.0172, 7, 0.0009)
    K.carry_handle(-0.02, 0.09, 0.068, 0.022)
    K.prof("Guard", [(0.13, 0.002), (0.34, 0.006), (0.35, 0.058), (0.13, 0.062)], 0.042, "accent", bevel=0.004, seg=3, chamfer=0.011, chamfer_bot=0.011)
    g = K._PARTS[-1][0]
    K.slots(g, 0.16, 0.33, 0.04, 4, (0.05, 0.02, 0.006))
    K.barrel("Barrel", 0.34, 0.53, bore, 0.009, "barrel", "body", 16)
    K.box("GasBlk", (0.024, 0.03, 0.028), (0, 0.36, bore + 0.012), "dark", 0.002)
    K.muzzle_brake("Brake", 0.53, bore, 0.013, 0.06, "dark", 4)
    K.stock_skeleton("Stock", -0.11, 0.058, 0.22, 0.10, "dark", tube_r=0.009)
    K.straight_mag("Mag", 0.07, -0.004, 0.11, 0.05, 0.026, "dark", tilt=-6.0)
    K.box("ChargeHandle", (0.01, 0.014, 0.02), (-0.021, 0.10, 0.04), "dark", 0.002, "bolt")
    K.text_mark("Mark", "PARA .308", (0.0172, -0.05, 0.02), 0.0045, "R")
    rifle_lower(K, -0.04, -0.004, 20.0, "accent")
    irons(K, -0.06, 0.37, 0.068, 0.062, 0.082)
    return {"muzzle": (0, 0.59, bore), "rail": (0, 0.03, 0.090), "iron": (0, 0.37, 0.082)}


@design("g3_auto", "rifle")
def g3_auto(K):
    """Roller-delayed battle rifle: tubular cocking housing, ribbed guard, fixed stock."""
    bore = 0.034
    K.prof("Receiver", [(-0.10, -0.004), (0.14, -0.004), (0.14, 0.050), (-0.10, 0.052)], 0.034, "primary", bevel=0.003, chamfer=0.005, chamfer_bot=0.003)
    K.tube("CockTube", 0.013, 0.0, 0.40, "primary", 16, 0, 0.062)
    K.box("TubeWeld", (0.02, 0.40, 0.012), (0, 0.20, 0.052), "primary", 0.002)
    K.box("CockHandle", (0.03, 0.01, 0.008), (-0.028, 0.32, 0.064), "dark", 0.002, "bolt", rot=(math.radians(-20), "Z"))
    K.prof("Guard", [(0.14, 0.004), (0.33, 0.006), (0.34, 0.046), (0.14, 0.048)], 0.046, "accent", bevel=0.006, seg=3, chamfer=0.011, chamfer_bot=0.011)
    for i in range(6):
        K.box("GuardRib%d" % i, (0.048, 0.006, 0.03), (0, 0.16 + i * 0.03, 0.026), "accent", 0.002)
    K.barrel("Barrel", 0.33, 0.53, bore, 0.0085, "barrel", "body", 16)
    K.flash_hider("Muzzle", 0.53, bore, 0.011, 0.05)
    K.prof("FSHood", [(0.42, 0.040), (0.45, 0.040), (0.45, 0.075), (0.42, 0.075)], 0.022, "dark", bevel=0.002)
    K.stock_fixed("Stock", -0.10, 0.05, 0.23, 0.05, 0.11, 0.02, "accent", 0.038)
    K.curved_mag("Mag", 0.075, -0.004, 0.12, 0.044, 0.026, 12.0, "dark")
    K.rivets("Rv", [(-0.08, 0.01), (0.12, 0.01), (0.12, 0.04)], 0.0172)
    K.text_mark("Mark", "RD-3  7.62", (-0.0172, 0.02, 0.022), 0.0045, "L")
    rifle_lower(K, -0.04, -0.004, 18.0, "accent")
    irons(K, -0.07, 0.435, 0.052, 0.075, 0.088)
    return {"muzzle": (0, 0.58, bore), "rail": (0, 0.06, 0.080), "iron": (0, 0.435, 0.088)}

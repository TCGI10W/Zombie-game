"""SMG / PDW / pistol designs (see weapon_designs.py)."""

import math

from weapon_designs import design, irons


def smg_lower(K, y_grip=-0.03, rake=16.0, role="grip"):
    K.pistol_grip("Grip", y_grip, 0.004, 0.092, 0.034, 0.028, rake, role)
    K.trigger_group(y_grip + 0.008, 0.002)


# ================================================================== SMGs

@design("smg", "smg")
def smg(K):
    """KURZ-9: compact stamped 9mm SMG, side-folding wire stock, short shroud."""
    bore = 0.035
    K.prof("Receiver", [(-0.08, 0.0), (0.16, 0.0), (0.16, 0.050), (0.14, 0.058), (-0.06, 0.058), (-0.08, 0.050)], 0.032, "primary", bevel=0.003, chamfer=0.005, chamfer_bot=0.003)
    rc = K.last()
    K.port(rc, 0.05, 0.040, 0.045, 0.013, 0.016)
    K.pin("SmgPinA", -0.06, 0.012, 0.0162, 0.0024)
    K.pin("SmgPinB", 0.14, 0.012, 0.0162, 0.0024)
    K.serrations(rc, -0.07, -0.02, 0.012, 0.046, 0.0162, 6, 0.0009)
    K.rail("Rail", -0.06, 0.15, 0.058)
    K.prof("Shroud", [(0.16, 0.012), (0.27, 0.016), (0.27, 0.052), (0.16, 0.056)], 0.036, "accent", bevel=0.004, seg=3, chamfer=0.007, chamfer_bot=0.006)
    sh = K._PARTS[-1][0]
    K.slots(sh, 0.17, 0.26, 0.034, 3, (0.05, 0.018, 0.008))
    K.barrel("Barrel", 0.27, 0.31, bore, 0.0075, "barrel", "body", 14)
    K.lathe("Nut", [(0.27, 0.011), (0.285, 0.011)], "dark", 12, 0, bore)
    K.prof("MagWell", [(0.06, 0.002), (0.13, 0.002), (0.13, -0.028), (0.07, -0.03)], 0.028, "primary", bevel=0.002, chamfer=0.002, chamfer_bot=0.0)
    K.straight_mag("Mag", 0.10, -0.01, 0.15, 0.026, 0.020, "dark", tilt=-4.0)
    K.stock_skeleton("Stock", -0.08, 0.05, 0.20, 0.085, "dark", tube_r=0.005)
    K.box("ChargeHandle", (0.008, 0.012, 0.014), (-0.02, 0.12, 0.05), "dark", 0.002, "bolt")
    K.vgrip("Handstop", 0.23, 0.013, 0.035, 0.011, "grip")
    K.text_mark("Mark", "KURZ-9", (-0.0162, -0.01, 0.022), 0.006, "L")
    smg_lower(K, -0.03, 16.0)
    irons(K, -0.04, 0.25, 0.063, 0.052, 0.073)
    return {"muzzle": (0, 0.31, bore), "rail": (0, 0.05, 0.0635), "iron": (0, 0.25, 0.073)}


@design("mp5_sd", "smg")
def mp5_sd(K):
    """Integrally-suppressed roller-delayed SMG: fat can, cocking tube, curved mag."""
    bore = 0.035
    K.prof("Receiver", [(-0.09, 0.0), (0.12, 0.0), (0.12, 0.050), (-0.09, 0.052)], 0.032, "primary", bevel=0.003, chamfer=0.005, chamfer_bot=0.003)
    K.tube("CockTube", 0.011, 0.0, 0.18, "primary", 16, 0, 0.058)
    K.box("TubeWeld", (0.016, 0.18, 0.01), (0, 0.09, 0.050), "primary", 0.002)
    K.box("CockHandle", (0.026, 0.008, 0.008), (-0.024, 0.16, 0.06), "dark", 0.002, "bolt", rot=(math.radians(-20), "Z"))
    K.prof("Guard", [(0.12, 0.004), (0.22, 0.006), (0.22, 0.046), (0.12, 0.048)], 0.042, "accent", bevel=0.006, seg=3, chamfer=0.011, chamfer_bot=0.011)
    K.suppressor("Can", 0.16, bore, 0.021, 0.22, "dark")
    K.curved_mag("Mag", 0.09, -0.0, 0.15, 0.026, 0.021, 22.0, "dark")
    K.prof("MagWell", [(0.06, 0.002), (0.12, 0.002), (0.12, -0.02), (0.065, -0.022)], 0.03, "primary", bevel=0.002, chamfer=0.002, chamfer_bot=0.0)
    K.stock_skeleton("Stock", -0.09, 0.05, 0.19, 0.08, "dark", tube_r=0.006)
    K.prof("RearDrum", [(-0.02, 0.05), (0.02, 0.05), (0.02, 0.08), (-0.02, 0.08)], 0.02, "dark", bevel=0.003)
    K.rivets("Rv", [(-0.07, 0.01), (0.10, 0.01)], 0.0162)
    K.text_mark("Mark", "SD-6  9x19", (-0.0162, 0.02, 0.02), 0.0045, "L")
    smg_lower(K, -0.03, 18.0, "accent")
    irons(K, 0.0, 0.14, 0.08, 0.066, 0.088)
    return {"muzzle": (0, 0.38, bore), "rail": (0, 0.06, 0.071), "iron": (0, 0.14, 0.088)}


@design("p90_pdw", "smg")
def p90_pdw(K):
    """Bullpup PDW: sculpted one-piece shell, thumbhole grip, top-mounted magazine."""
    bore = 0.035
    K.prof("Shell", [(-0.28, -0.04), (-0.24, -0.075), (-0.12, -0.08), (-0.07, -0.02), (0.06, -0.02), (0.10, -0.075), (0.15, -0.08), (0.20, -0.02),
                     (0.24, 0.0), (0.24, 0.05), (-0.25, 0.05), (-0.29, 0.02)], 0.05, "primary", bevel=0.008, seg=4)
    sh = K._PARTS[-1][0]
    K.slots(sh, -0.06, 0.06, -0.045, 1, (0.08, 0.10, 0.042))
    K.top_prof("MagBody", [(-0.022, -0.10), (0.022, -0.10), (0.022, 0.16), (-0.022, 0.16)], 0.05, 0.072, "accent")
    K.box("MagFollower", (0.012, 0.22, 0.004), (0, 0.03, 0.074), "dark", 0.001, "mag")
    K.box("MagGlass", (0.046, 0.24, 0.018), (0, 0.03, 0.062), "accent", 0.004, "mag")
    K.rail("Rail", -0.08, 0.14, 0.074, 0.018)
    K.barrel("Barrel", 0.24, 0.30, bore, 0.0085, "barrel", "body", 14)
    K.flash_hider("Muzzle", 0.30, bore, 0.0105, 0.03)
    K.box("ChargeHandle", (0.008, 0.012, 0.01), (0.026, 0.18, 0.024), "dark", 0.002, "bolt")
    K.box("Butt", (0.052, 0.012, 0.08), (0, -0.29, 0.0), "grip", 0.004)
    K.text_mark("Mark", "TR-50  5.7", (-0.0252, -0.18, 0.02), 0.006, "L")
    K.trigger_group(-0.03, -0.02)
    irons(K, -0.09, 0.13, 0.074, 0.074, 0.086)
    return {"muzzle": (0, 0.33, bore), "rail": (0, 0.02, 0.0745), "iron": (0, 0.13, 0.086), "pivots": {"mag": (0, 0.03, 0.065)}}


@design("ump45", "smg")
def ump45(K):
    """Polymer .45 SMG: chunky receiver, straight mag, side-folding solid stock."""
    bore = 0.036
    K.prof("Receiver", [(-0.09, -0.006), (0.18, -0.006), (0.20, 0.010), (0.22, 0.014), (0.22, 0.054), (-0.07, 0.060), (-0.09, 0.052)], 0.038, "primary", bevel=0.005, seg=3, chamfer=0.005, chamfer_bot=0.003)
    r = K._PARTS[-1][0]
    K.slots(r, 0.14, 0.21, 0.03, 2, (0.05, 0.015, 0.01))
    K.rail("Rail", -0.07, 0.20, 0.06)
    K.rail("UnderRail", 0.15, 0.21, -0.012, 0.018)
    K.barrel("Barrel", 0.22, 0.27, bore, 0.0085, "barrel", "body", 14)
    K.lathe("Muzzle", [(0.27, 0.0115), (0.30, 0.0115), (0.302, 0.009)], "dark", 14, 0, bore)
    K.straight_mag("Mag", 0.10, -0.01, 0.16, 0.032, 0.024, "dark", tilt=-10.0)
    K.prof("Stock", [(-0.09, 0.05), (-0.09, -0.004), (-0.28, -0.03), (-0.30, -0.02), (-0.30, 0.05), (-0.11, 0.058)], 0.03, "accent", bevel=0.004, seg=3, chamfer=0.009, chamfer_bot=0.009)
    st = K._PARTS[-1][0]
    K.slots(st, -0.27, -0.12, 0.016, 2, (0.05, 0.06, 0.028))
    K.box("ChargeHandle", (0.01, 0.014, 0.014), (-0.022, 0.12, 0.05), "dark", 0.002, "bolt")
    K.vgrip("Foregrip", 0.18, -0.012, 0.05, 0.0115, "grip")
    K.text_mark("Mark", "UMP-45", (-0.0192, 0.04, 0.025), 0.006, "L")
    smg_lower(K, -0.03, 14.0)
    irons(K, -0.05, 0.20, 0.064, 0.064, 0.077)
    return {"muzzle": (0, 0.302, bore), "rail": (0, 0.06, 0.0655), "iron": (0, 0.20, 0.077)}


@design("mp7_pdw", "smg")
def mp7_pdw(K):
    """Tiny PDW: mag inside the grip, folding front grip, collapsing wire stock."""
    bore = 0.038
    K.prof("Receiver", [(-0.09, 0.006), (0.15, 0.0), (0.17, 0.016), (0.17, 0.056), (-0.07, 0.062), (-0.09, 0.054)], 0.036, "primary", bevel=0.005, seg=3, chamfer=0.005, chamfer_bot=0.003)
    K.rail("Rail", -0.07, 0.15, 0.062)
    K.barrel("Barrel", 0.17, 0.22, bore, 0.008, "barrel", "body", 14)
    K.flash_hider("Muzzle", 0.22, bore, 0.0095, 0.035)
    K.pistol_grip("Grip", -0.03, 0.008, 0.10, 0.040, 0.032, 10.0, "grip", fingers=False)
    K.straight_mag("Mag", -0.03, -0.06, 0.12, 0.028, 0.020, "dark", tilt=-10.0)
    K.trigger_group(-0.02, 0.004)
    K.vgrip("FoldGrip", 0.195, 0.027, 0.06, 0.012, "grip", angle=-20)
    for side in (-1, 1):
        K.tube("StockRod%d" % side, 0.0035, -0.24, -0.09, "dark", 8, side * 0.012, 0.03)
    K.box("Butt", (0.04, 0.012, 0.06), (0, -0.245, 0.02), "grip", 0.003)
    K.box("ChargeHandle", (0.03, 0.01, 0.008), (0, -0.088, 0.058), "dark", 0.0015, "bolt")
    K.text_mark("Mark", "PDW-7 4.6", (0.0182, 0.06, 0.03), 0.005, "R")
    irons(K, -0.06, 0.14, 0.066, 0.066, 0.078)
    return {"muzzle": (0, 0.255, bore), "rail": (0, 0.04, 0.0675), "iron": (0, 0.14, 0.078), "pivots": {"mag": (0, -0.04, -0.03)}}


# ================================================================== PISTOLS
# pistol base: grip top (y=-0.015, z=0.012), slide z 0.022..0.064, bore 0.042


def pistol_frame(K, y0, y1, role="primary", rail=True, width=0.024):
    K.prof("Frame", [(y0, 0.020), (y0, 0.010), (y1 - 0.015, 0.010), (y1, 0.016), (y1, 0.026), (y0, 0.026)], width, role, bevel=0.002, chamfer=0.003, chamfer_bot=0.0, rnd=0.0018)
    fr = K.last()
    if rail:
        # accessory rail: real dovetail + cross slots
        K.section_y("FrameRail", [(-width * 0.5 - 0.0012, 0.011), (width * 0.5 + 0.0012, 0.011), (width * 0.5 + 0.0012, 0.0155),
                                   (-width * 0.5 - 0.0012, 0.0155)], y1 - 0.045, y1 - 0.004, role, 0.0006)
        rr = K.last()
        for i in range(3):
            K.cut_box(rr, (width + 0.01, 0.0045, 0.003), (0, y1 - 0.040 + i * 0.012, 0.0155))
    # slide stop, takedown lever, magazine release, grip safety
    K.box("SlideStop", (0.003, 0.022, 0.005), (width * 0.5 + 0.0008, 0.03, 0.0245), "dark", 0.0009)
    K.cyl_x("SlideStopPin", 0.0022, width * 0.5 - 0.002, width * 0.5 + 0.0022, 0.022, 0.0245, "barrel", 10)
    K.box("Takedown", (0.003, 0.010, 0.006), (-width * 0.5 - 0.0008, 0.06, 0.022), "dark", 0.0009)
    K.cyl_x("MagRelease", 0.0035, -width * 0.5 - 0.003, -width * 0.5 + 0.001, 0.004, 0.014, "dark", 12)
    K.box("GripSafety", (0.012, 0.008, 0.03), (0, y0 - 0.002, 0.004), role, 0.002)
    K.pin("FramePinA", 0.05, 0.018, width * 0.5, 0.0016, "barrel")
    K.pin("FramePinB", y0 + 0.03, 0.016, width * 0.5, 0.0016, "barrel")
    K.serrations(fr, y1 - 0.03, y1 - 0.008, 0.012, 0.024, width * 0.5, 5, 0.0006)
    K.prof("TriggerGuard", [(0.03, 0.012), (0.045, 0.006), (0.04, -0.018), (-0.005, -0.022), (-0.008, -0.016), (0.034, -0.012), (0.036, 0.012)], 0.009, role, bevel=0.0012, rnd=0.002)
    K.prof("Trigger", [(0.012, 0.012), (0.016, 0.0), (0.012, -0.010), (0.008, -0.008), (0.009, 0.012)], 0.005, "barrel", bevel=0.0006, rnd=0.001)
    return fr


def pistol_slide(K, y0, y1, z_top=0.064, role="primary", width=0.023, serr=True, name="Slide"):
    K.prof(name, [(y0, 0.024), (y1, 0.024), (y1, z_top - 0.006), (y1 - 0.006, z_top), (y0 + 0.004, z_top), (y0, z_top - 0.008)], width, role, bevel=0.0018, group="slide", chamfer=0.005, chamfer_bot=0.0, rnd=0.0016)
    sl = K.last()
    if serr:
        K.serrations(sl, y0 + 0.006, y0 + 0.042, 0.030, z_top - 0.008, width * 0.5, 8, 0.0010, angle=-12.0)
        K.serrations(sl, y1 - 0.03, y1 - 0.008, 0.030, z_top - 0.008, width * 0.5, 5, 0.0010, angle=-12.0)
    K.port(sl, y0 + (y1 - y0) * 0.55, z_top - 0.012, 0.028, 0.012, width * 0.5, depth=0.0035, group="slide")
    # extractor, striker plate and the barrel hood visible through the port
    K.box(name + "Extractor", (0.002, 0.018, 0.004), (width * 0.5 + 0.0002, y0 + (y1 - y0) * 0.55 - 0.022, z_top - 0.012), "barrel", 0.0006, "slide")
    K.box(name + "StrikerPlate", (width - 0.002, 0.003, z_top - 0.028), (0, y0 - 0.0008, (0.026 + z_top) * 0.5 - 0.002), "accent", 0.0006, "slide")
    K.pin(name + "_pin", y0 + 0.014, 0.031, width * 0.5, 0.0018, "barrel", "slide")
    return sl


@design("pistol", "pistol")
def pistol_1911(K):
    """Service .45 single-stack: slim slide, beavertail, checkered wood grips."""
    bore = 0.042
    pistol_frame(K, -0.045, 0.18, "primary", rail=False)
    pistol_slide(K, -0.05, 0.19, 0.062)
    K.lathe("Bushing", [(0.19, 0.009), (0.195, 0.009)], "barrel", 14, 0, bore, "slide")
    K.tube("Bore", 0.0055, 0.188, 0.196, "dark", 12, 0, bore, "slide")
    K.pistol_grip("Grip", -0.018, 0.016, 0.085, 0.034, 0.025, 14.0, "primary", fingers=False)
    K.pistol_grip("GripPanels", -0.019, 0.006, 0.07, 0.026, 0.028, 14.0, "wood", fingers=False)
    K.box("Beavertail", (0.022, 0.03, 0.008), (0, -0.05, 0.024), "primary", 0.003, rot=(math.radians(15), "X"))
    K.box("Hammer", (0.008, 0.012, 0.016), (0, -0.052, 0.04), "dark", 0.002, "slide")
    K.box("SafetyLever", (0.003, 0.02, 0.006), (-0.0135, -0.025, 0.03), "dark", 0.001)
    K.straight_mag("Mag", -0.018, 0.012, 0.094, 0.028, 0.018, "dark", tilt=14.0)
    K.text_mark("Mark", "DP-1911 .45 ACP", (0.0118, 0.09, 0.04), 0.0035, "R")
    K.box("RearSight", (0.016, 0.006, 0.007), (0, -0.04, 0.0655), "dark", 0.0006, "slide")
    K.box("FrontPost", (0.003, 0.006, 0.007), (0, 0.18, 0.0655), "dark", 0.0006, "slide")
    return {"muzzle": (0, 0.196, bore), "rail": (0, 0.06, 0.062), "iron": (0, 0.18, 0.0685)}


@design("glock18_auto", "pistol")
def glock18(K):
    """Polymer machine pistol: blocky slide with comp cuts, extended stick mag."""
    bore = 0.042
    pistol_frame(K, -0.045, 0.165, "accent", rail=True, width=0.026)
    pistol_slide(K, -0.05, 0.175, 0.064, "primary", 0.024)
    K.box("CompCut0", (0.008, 0.006, 0.004), (0, 0.15, 0.064), "dark", 0.0)
    K.box("CompCut1", (0.008, 0.006, 0.004), (0, 0.162, 0.064), "dark", 0.0)
    K.tube("Bore", 0.0055, 0.172, 0.178, "dark", 12, 0, bore, "slide")
    K.pistol_grip("Grip", -0.018, 0.016, 0.085, 0.036, 0.027, 18.0, "accent", fingers=True)
    K.box("Selector", (0.006, 0.01, 0.006), (-0.012, -0.045, 0.05), "red", 0.001, "slide")
    K.straight_mag("Mag", -0.018, 0.012, 0.15, 0.028, 0.019, "dark", tilt=18.0)
    K.text_mark("Mark", "G-18 AUTO 9x19", (0.0122, 0.07, 0.04), 0.0035, "R")
    K.box("RearSight", (0.016, 0.006, 0.007), (0, -0.04, 0.0675), "dark", 0.0006, "slide")
    K.box("FrontPost", (0.003, 0.006, 0.007), (0, 0.165, 0.0675), "dark", 0.0006, "slide")
    return {"muzzle": (0, 0.178, bore), "rail": (0, 0.06, 0.064), "iron": (0, 0.165, 0.0705)}


@design("usp_tactical", "pistol")
def usp(K):
    """.45 tactical pistol: rounded slide, threaded barrel with compact can."""
    bore = 0.042
    pistol_frame(K, -0.045, 0.17, "accent", rail=True, width=0.026)
    pistol_slide(K, -0.05, 0.18, 0.064, "primary", 0.024)
    K.box("SlideRound", (0.016, 0.22, 0.006), (0, 0.065, 0.064), "primary", 0.003, "slide")
    K.tube("Thread", 0.0065, 0.18, 0.20, "barrel", 12, 0, bore)
    K.suppressor("Can", 0.20, bore, 0.0155, 0.15, "dark")
    K.pistol_grip("Grip", -0.018, 0.016, 0.088, 0.036, 0.027, 16.0, "accent", fingers=False)
    K.box("Decocker", (0.003, 0.014, 0.006), (0.0135, -0.03, 0.03), "dark", 0.001)
    K.straight_mag("Mag", -0.018, 0.012, 0.097, 0.028, 0.019, "dark", tilt=16.0)
    K.text_mark("Mark", "TAC-45", (0.0122, 0.08, 0.04), 0.0045, "R")
    K.box("RearSight", (0.016, 0.006, 0.011), (0, -0.04, 0.0685), "dark", 0.0006, "slide")
    K.box("FrontPost", (0.003, 0.006, 0.011), (0, 0.17, 0.0685), "dark", 0.0006, "slide")
    return {"muzzle": (0, 0.35, bore), "rail": (0, 0.06, 0.064), "iron": (0, 0.17, 0.0735)}

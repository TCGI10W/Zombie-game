"""Compact guns that still used a shared or arsenal viewmodel (see weapon_designs.py).

Designs registered here: vector_45, deagle_50, ar15_carbine, service_pistol,
compact_smg.
Each one replaces a legacy ``assets/models/vm_*.glb`` or
``godot_weapons/*.glb`` with a model on the procedural pipeline, so it must keep
the base viewmodel's hand positions and pivot names (see the base-class notes
in weapon_designs.py).

Everything is built from this file alone (plus weapon_kit / weapon_designs
helpers) so the other design modules can change without breaking these guns.
"""

import math

from weapon_designs import design, irons, rifle_lower


# ------------------------------------------------------------------ shared bits

def smg_lower(K, y_grip=-0.03, rake=16.0, role="grip", height=0.092, width=0.028):
    K.pistol_grip("Grip", y_grip, 0.004, height, 0.034, width, rake, role)
    K.trigger_group(y_grip + 0.008, 0.002)


def pistol_trigger(K, role, y_front=0.050, y_rear=-0.016, z_frame=0.010, z_bar=-0.019, thick=0.005, trig_y=0.018,
                   width=0.010):
    """Squared trigger guard whose bottom bar runs back into the grip (so the
    loop is really closed) plus a curved trigger blade."""
    K.prof("TriggerGuard", [(y_front, z_frame + 0.004), (y_front, z_bar - thick + 0.004), (y_front - 0.004, z_bar - thick),
                            (y_rear, z_bar - thick), (y_rear, z_bar), (y_front - thick, z_bar),
                            (y_front - thick, z_frame + 0.004)], width, role, bevel=0.0012, rnd=0.002)
    zt, zb = z_frame + 0.004, z_bar + 0.005
    h = zt - zb
    t = trig_y
    K.prof("Trigger", [(t + 0.003, zt), (t + 0.0075, zt - 0.35 * h), (t + 0.0065, zt - 0.70 * h), (t + 0.003, zb),
                       (t + 0.0005, zb + 0.12 * h), (t + 0.0035, zt - 0.45 * h), (t - 0.001, zt)], 0.006, "dark",
           bevel=0.0006, rnd=0.001)


def pistol_mag(K, top_y, top_z, length, depth, width, rake, role="dark", group="mag"):
    """Stick magazine raked in the same frame as ``pistol_grip`` so its floor
    plate sits square on the grip butt instead of twisting out of it."""
    r = math.radians(rake)

    def P(y, z):
        return (top_y + y * math.cos(r) + z * math.sin(r), top_z + z * math.cos(r) - y * math.sin(r))

    hw = depth * 0.5
    K.prof("Mag", [P(-hw, 0.006), P(-hw, -length), P(hw, -length), P(hw, 0.006)], width, role, bevel=0.0012,
           group=group, rnd=0.0012)
    K.prof("MagPlate", [P(-hw - 0.004, -length + 0.001), P(-hw - 0.004, -length - 0.007),
                        P(hw + 0.006, -length - 0.007), P(hw + 0.006, -length + 0.001)], width + 0.004, "accent",
           bevel=0.0015, group=group, rnd=0.0015)
    for k in range(3):
        y, z = P(-hw, -length * (0.30 + 0.22 * k))
        K.lathe("MagWit%d" % k, [(y - 0.0006, 0.0016), (y + 0.0006, 0.0016)], "barrel", 8, 0.0, z, group)
    return K.last()


def notch_sight(K, y, z_base, group, height=0.007, width=0.018, length=0.008, notch=0.004):
    """Blade rear sight with a real notch cut (name must stay ``RearSight``)."""
    K.box("RearSight", (width, length, height), (0, y, z_base + height * 0.5), "dark", 0.0006, group)
    K.cut_box(K.last(), (notch, length * 3.0, height * 0.55), (0, y, z_base + height * 0.80))
    return K.last()


# ================================================================== SMGs

@design("vector_45", "smg")
def vector_45(K):
    """Deep-block .45 SMG: tall one-piece receiver with a full-length top rail,
    the recoil-mitigation housing hanging down ahead of the trigger guard, a
    long forward-raked stick magazine, short slotted handguard with an
    under-rail and a collapsed stock."""
    bore = 0.035
    w = 0.036
    K.prof("Receiver", [(-0.105, 0.010), (-0.105, 0.050), (-0.094, 0.060), (0.172, 0.060), (0.172, 0.010)], w, "primary",
           bevel=0.003, chamfer=0.006, chamfer_bot=0.003)
    rc = K.last()
    K.port(rc, 0.095, 0.040, 0.045, 0.013, w * 0.5)
    K.serrations(rc, -0.095, -0.050, 0.016, 0.050, w * 0.5, 6, 0.0009)
    K.cut_slot(rc, 0.085, 0.008, (-w * 0.5, 0.105, 0.045), depth=0.008, axis="X", seg=4)
    K.pin("VecPinA", -0.088, 0.018, w * 0.5, 0.0024)
    K.pin("VecPinB", 0.160, 0.018, w * 0.5, 0.0024)
    K.rail("Rail", -0.098, 0.262, 0.060)
    # deep recoil-mitigation housing: the Vector's signature block
    K.prof("Housing", [(0.030, 0.012), (0.030, -0.042), (0.048, -0.088), (0.150, -0.088), (0.176, -0.050), (0.176, 0.012)],
           0.034, "primary", bevel=0.003, seg=3, chamfer=0.004, chamfer_bot=0.006)
    hs = K.last()
    K.mag_well(hs, 0.086, 0.140, 0.004, -0.088, 0.026)
    K.box("MagPaddle", (0.004, 0.012, 0.016), (-0.0175, 0.062, -0.070), "dark", 0.001)
    K.box("BoltRelease", (0.004, 0.014, 0.010), (-0.0175, 0.150, -0.030), "dark", 0.001)
    K.text_mark("MarkH", "SUPER-V  BLOCK", (-0.0172, 0.110, -0.020), 0.0038, "L")
    # short handguard + under-rail + handstop (left hand sits at y~0.25)
    K.prof("Handguard", [(0.172, 0.008), (0.172, 0.060), (0.262, 0.060), (0.280, 0.046), (0.280, 0.018), (0.268, 0.006),
                         (0.172, 0.006)], 0.040, "accent", bevel=0.003, seg=3, chamfer=0.007, chamfer_bot=0.006)
    hg = K.last()
    K.slots(hg, 0.186, 0.252, 0.033, 2, (0.05, 0.020, 0.009))
    K.rail("UnderRail", 0.184, 0.262, -0.003, 0.018)
    K.vgrip("Handstop", 0.245, -0.003, 0.030, 0.011, "grip")
    K.barrel("Barrel", 0.255, 0.305, bore, 0.0085, "barrel", "body", 14)
    K.lathe("Muzzle", [(0.300, 0.0115), (0.326, 0.0115), (0.328, 0.0092)], "dark", 14, 0, bore)
    K.straight_mag("Mag", 0.108, -0.046, 0.155, 0.034, 0.024, "dark", tilt=-10.0)
    # collapsed stock on a rear end cap
    K.box("EndCap", (0.034, 0.014, 0.044), (0, -0.110, 0.030), "dark", 0.003)
    K.prof("Stock", [(-0.116, 0.052), (-0.116, 0.014), (-0.180, 0.006), (-0.196, 0.012), (-0.196, 0.056), (-0.186, 0.062),
                     (-0.130, 0.062)], 0.030, "accent", bevel=0.004, seg=3, chamfer=0.007, chamfer_bot=0.006)
    st = K.last()
    K.slots(st, -0.180, -0.130, 0.034, 1, (0.05, 0.034, 0.020))
    K.box("ButtPad", (0.032, 0.012, 0.060), (0, -0.200, 0.033), "grip", 0.003)
    K.box("ChargeHandle", (0.012, 0.016, 0.012), (-0.024, 0.105, 0.045), "dark", 0.002, "bolt")
    K.selector_lever("Selector", w * 0.5 + 0.0002, -0.050, 0.022, -1)
    K.text_mark("MarkL", "VX-45", (-w * 0.5 - 0.0002, 0.060, 0.030), 0.006, "L")
    K.text_mark("MarkR", ".45 ACP  33", (w * 0.5 + 0.0002, 0.060, 0.026), 0.0042, "R")
    smg_lower(K, -0.03, 12.0)
    irons(K, -0.088, 0.250, 0.0685, 0.0685, 0.082)
    return {"muzzle": (0, 0.328, bore), "rail": (0, 0.06, 0.0655), "iron": (0, 0.250, 0.082),
            "eject": (0.024, 0.095, 0.042), "pivots": {"mag": (0, 0.112, -0.085)}}


@design("compact_smg", "smg")
def compact_smg(K):
    """Compact 9 mm SMG: short boxy receiver and barrel, short 20-round stick
    just ahead of the trigger guard, stubby side-folding skeleton stock."""
    bore = 0.035
    w = 0.034
    K.prof("Receiver", [(-0.085, 0.004), (-0.085, 0.048), (-0.076, 0.056), (0.160, 0.056), (0.160, 0.004)], w, "primary",
           bevel=0.003, chamfer=0.005, chamfer_bot=0.003)
    rc = K.last()
    K.port(rc, 0.085, 0.036, 0.040, 0.012, w * 0.5)
    K.serrations(rc, -0.078, -0.040, 0.012, 0.046, w * 0.5, 5, 0.0009)
    K.cut_slot(rc, 0.075, 0.008, (-w * 0.5, 0.095, 0.042), depth=0.008, axis="X", seg=4)
    K.pin("CmpPinA", -0.070, 0.014, w * 0.5, 0.0022)
    K.pin("CmpPinB", 0.145, 0.014, w * 0.5, 0.0022)
    K.rail("Rail", -0.080, 0.250, 0.056)
    K.prof("MagWell", [(0.050, 0.004), (0.100, 0.004), (0.102, -0.026), (0.052, -0.028)], 0.028, "primary", bevel=0.002,
           chamfer=0.002, chamfer_bot=0.0)
    K.straight_mag("Mag", 0.076, -0.006, 0.105, 0.026, 0.020, "dark", tilt=-6.0)
    K.prof("Handguard", [(0.160, 0.006), (0.160, 0.056), (0.252, 0.056), (0.266, 0.042), (0.266, 0.016), (0.256, 0.006)],
           0.038, "accent", bevel=0.003, seg=3, chamfer=0.007, chamfer_bot=0.006)
    hg = K.last()
    K.slots(hg, 0.172, 0.240, 0.031, 2, (0.05, 0.018, 0.008))
    K.rail("UnderRail", 0.170, 0.248, -0.003, 0.018)
    K.vgrip("Handstop", 0.245, -0.003, 0.030, 0.011, "grip")
    K.barrel("Barrel", 0.240, 0.292, bore, 0.008, "barrel", "body", 14)
    K.lathe("Muzzle", [(0.288, 0.0105), (0.310, 0.0105), (0.312, 0.0085)], "dark", 14, 0, bore)
    K.stock_skeleton("Stock", -0.085, 0.050, 0.115, 0.070, "dark", tube_r=0.005)
    K.box("ChargeHandle", (0.010, 0.014, 0.012), (-0.021, 0.095, 0.042), "dark", 0.002, "bolt")
    K.selector_lever("Selector", w * 0.5 + 0.0002, -0.045, 0.020, -1)
    K.text_mark("MarkL", "K9-C", (-w * 0.5 - 0.0002, 0.020, 0.030), 0.006, "L")
    K.text_mark("MarkR", "9x19  N0 7712", (w * 0.5 + 0.0002, 0.020, 0.024), 0.004, "R")
    smg_lower(K, -0.03, 15.0)
    irons(K, -0.070, 0.240, 0.0645, 0.0645, 0.078)
    return {"muzzle": (0, 0.312, bore), "rail": (0, 0.05, 0.0615), "iron": (0, 0.240, 0.078),
            "eject": (0.024, 0.085, 0.038), "pivots": {"mag": (0, 0.076, -0.006)}}


# ================================================================== PISTOLS

@design("deagle_50", "pistol")
def deagle_50(K):
    """Large-frame .50 hand cannon: fixed triangular-section barrel, tall slide
    flush with it, heavy frame with a squared guard and a big raked grip."""
    bore = 0.040
    # heavy frame: tall trigger housing and a dust cover that runs up under the barrel
    K.prof("Frame", [(-0.055, 0.026), (-0.055, 0.006), (-0.042, 0.000), (0.062, 0.000), (0.078, 0.005), (0.168, 0.005),
                     (0.212, 0.020), (0.212, 0.026)], 0.030, "primary", bevel=0.002, chamfer=0.003, chamfer_bot=0.0,
           rnd=0.002)
    K.box("SlideStop", (0.003, 0.024, 0.005), (0.0158, 0.030, 0.022), "dark", 0.0009)
    K.cyl_x("MagRelease", 0.0040, -0.0158, -0.0128, 0.006, 0.010, "dark", 12)
    K.pin("FramePinA", 0.060, 0.018, 0.015, 0.0018, "barrel")
    K.pin("FramePinB", -0.030, 0.016, 0.015, 0.0018, "barrel")
    # fixed barrel: triangular section, narrow flat rib on top
    sec = [(-0.0135, 0.026), (0.0135, 0.026), (0.0155, 0.031), (0.0155, 0.047), (0.0048, 0.066), (-0.0048, 0.066),
           (-0.0155, 0.047), (-0.0155, 0.031)]
    K.section_y("Barrel", sec, 0.060, 0.240, "barrel", 0.0008)
    K.barrel("Bore", 0.200, 0.2405, bore, 0.0072, "barrel", "body", 14)
    K.box("FrontPost", (0.004, 0.014, 0.007), (0, 0.222, 0.0695), "dark", 0.0006)
    K.text_mark("MarkL", ".50 AE", (-0.0157, 0.150, 0.039), 0.0055, "L")
    K.text_mark("MarkR", "N0 50817", (0.0157, 0.150, 0.039), 0.004, "R")
    # slide: same section one step larger, rides back over the fixed barrel
    ssec = [(-0.0150, 0.027), (0.0150, 0.027), (0.0172, 0.032), (0.0172, 0.048), (0.0055, 0.0678), (-0.0055, 0.0678),
            (-0.0172, 0.048), (-0.0172, 0.032)]
    K.section_y("Slide", ssec, -0.058, 0.105, "primary", 0.0008, "slide")
    sl = K.last()
    K.serrations(sl, -0.050, -0.010, 0.033, 0.047, 0.0172, 7, 0.0010)
    K.port(sl, 0.035, 0.040, 0.030, 0.011, 0.0172, depth=0.003, group="slide")
    K.box("SlideSafety", (0.004, 0.020, 0.007), (-0.0185, -0.030, 0.040), "dark", 0.001, "slide")
    K.box("Extractor", (0.002, 0.018, 0.004), (0.0174, 0.012, 0.040), "barrel", 0.0006, "slide")
    notch_sight(K, -0.045, 0.0678, "slide", height=0.007, width=0.018, length=0.010)
    # spur hammer, seated on the tang right behind the slide (stays with the frame)
    K.prof("Hammer", [(-0.059, 0.020), (-0.074, 0.020), (-0.081, 0.036), (-0.083, 0.052), (-0.075, 0.064),
                      (-0.067, 0.058), (-0.062, 0.046), (-0.059, 0.040)], 0.008, "dark", bevel=0.0015, rnd=0.002)
    # grip, tang, guard, trigger, magazine
    K.pistol_grip("Grip", -0.018, 0.016, 0.108, 0.042, 0.030, 15.0, "grip", fingers=False)
    K.box("Tang", (0.024, 0.036, 0.010), (0, -0.066, 0.018), "primary", 0.004, rot=(math.radians(14), "X"))
    K.screw("GripScrewA", (0.0152, -0.030, -0.022), 0.0026, 0.001, "X", 1, "barrel")
    K.screw("GripScrewB", (-0.0152, -0.030, -0.022), 0.0026, 0.001, "X", -1, "barrel")
    pistol_trigger(K, "primary", y_front=0.052, y_rear=-0.014, z_frame=0.000, z_bar=-0.020, thick=0.006, trig_y=0.020,
                   width=0.012)
    pistol_mag(K, -0.018, 0.016, 0.114, 0.032, 0.020, 15.0)
    return {"muzzle": (0, 0.2405, bore), "rail": (0, 0.03, 0.0678), "iron": (0, 0.222, 0.0745),
            "eject": (0.024, 0.035, 0.045)}


@design("service_pistol", "pistol")
def service_pistol(K):
    """Striker-fired polymer service pistol: squared slide with front and rear
    serrations, accessory rail, undercut guard, 17-round stick."""
    bore = 0.042
    w = 0.026
    K.prof("Frame", [(-0.052, 0.026), (-0.052, 0.010), (0.170, 0.010), (0.180, 0.016), (0.180, 0.026)], w, "accent",
           bevel=0.002, chamfer=0.003, chamfer_bot=0.0, rnd=0.0018)
    fr = K.last()
    K.section_y("FrameRail", [(-w * 0.5 - 0.0012, 0.0062), (w * 0.5 + 0.0012, 0.0062), (w * 0.5 + 0.0012, 0.0108),
                              (-w * 0.5 - 0.0012, 0.0108)], 0.128, 0.176, "accent", 0.0006)
    rr = K.last()
    for i in range(4):
        K.cut_box(rr, (w + 0.01, 0.0042, 0.003), (0, 0.136 + i * 0.011, 0.0108))
    K.serrations(fr, 0.146, 0.172, 0.012, 0.024, w * 0.5, 4, 0.0006)
    K.box("SlideStop", (0.003, 0.022, 0.005), (w * 0.5 + 0.0008, 0.030, 0.0245), "dark", 0.0009)
    K.cyl_x("SlideStopPin", 0.0022, w * 0.5 - 0.002, w * 0.5 + 0.0022, 0.022, 0.0245, "barrel", 10)
    K.box("Takedown", (0.003, 0.010, 0.006), (-w * 0.5 - 0.0008, 0.062, 0.021), "dark", 0.0009)
    K.cyl_x("MagRelease", 0.0035, -w * 0.5 - 0.003, -w * 0.5 + 0.001, 0.004, 0.014, "dark", 12)
    K.pin("FramePinA", 0.055, 0.018, w * 0.5, 0.0016, "barrel")
    K.pin("FramePinB", -0.020, 0.016, w * 0.5, 0.0016, "barrel")
    pistol_trigger(K, "accent", y_front=0.050, y_rear=-0.020, z_frame=0.010, z_bar=-0.019, thick=0.005, trig_y=0.018,
                   width=0.010)
    K.pistol_grip("Grip", -0.018, 0.016, 0.092, 0.036, 0.028, 18.0, "accent", fingers=True)
    K.box("Beavertail", (0.024, 0.026, 0.008), (0, -0.052, 0.022), "accent", 0.003, rot=(math.radians(14), "X"))
    pistol_mag(K, -0.018, 0.016, 0.096, 0.030, 0.020, 18.0)
    # fixed barrel: the slide retracts over it, so the muzzle never moves
    K.barrel("Barrel", 0.070, 0.186, bore, 0.0058, "barrel", "body", 12)
    # slide
    K.prof("Slide", [(-0.055, 0.024), (0.184, 0.024), (0.184, 0.058), (0.178, 0.064), (-0.049, 0.064), (-0.055, 0.058)],
           0.025, "primary", bevel=0.0018, group="slide", chamfer=0.004, chamfer_bot=0.0, rnd=0.0016)
    sl = K.last()
    K.serrations(sl, -0.049, -0.012, 0.030, 0.056, 0.0125, 8, 0.0010, angle=-12.0)
    K.serrations(sl, 0.150, 0.176, 0.030, 0.056, 0.0125, 5, 0.0010, angle=-12.0)
    K.port(sl, 0.060, 0.050, 0.030, 0.012, 0.0125, depth=0.0035, group="slide")
    K.box("TopRib", (0.012, 0.150, 0.002), (0, 0.055, 0.0648), "primary", 0.0006, "slide")
    K.box("Extractor", (0.002, 0.018, 0.004), (0.0127, 0.038, 0.050), "barrel", 0.0006, "slide")
    K.box("StrikerPlate", (0.023, 0.003, 0.034), (0, -0.0558, 0.042), "accent", 0.0006, "slide")
    K.pin("SlidePin", -0.040, 0.031, 0.0125, 0.0018, "barrel", "slide")
    notch_sight(K, -0.042, 0.064, "slide")
    K.box("FrontPost", (0.0035, 0.008, 0.007), (0, 0.172, 0.0675), "dark", 0.0006, "slide")
    K.text_mark("MarkL", "SP-9  9x19", (-0.0127, 0.090, 0.040), 0.0038, "L", group="slide")
    K.text_mark("MarkR", "N0 44812", (0.0127, 0.090, 0.040), 0.0032, "R", group="slide")
    return {"muzzle": (0, 0.186, bore), "rail": (0, 0.05, 0.064), "iron": (0, 0.172, 0.071),
            "eject": (0.026, 0.060, 0.052)}


# ================================================================== RIFLES

def ar15_upper(K, y0, y1, z_top=0.062, role="primary", width=0.030, name="Upper"):
    """Flat-top upper receiver: forward assist, brass deflector, dust cover, port."""
    K.prof(name, [(y0, 0.026), (y1, 0.026), (y1, z_top - 0.004), (y1 - 0.006, z_top), (y0 + 0.006, z_top), (y0, z_top - 0.006)],
           width, role, chamfer=0.005, chamfer_bot=0.0)
    up = K.last()
    py = (y0 + y1) * 0.5 + 0.01
    K.port(up, py, 0.040, 0.05, 0.014, width * 0.5)
    K.box(name + "Assist", (0.012, 0.03, 0.014), (width * 0.5 + 0.004, y0 + 0.03, 0.046), role, 0.003)
    K.lathe(name + "AssistBtn", [(y0 + 0.018, 0.0062), (y0 + 0.024, 0.0062), (y0 + 0.026, 0.0052)], "barrel", 14,
            width * 0.5 + 0.004, 0.046, axis="Y")
    K.box(name + "Deflector", (0.008, 0.012, 0.014), (width * 0.5 + 0.003, py - 0.034, 0.042), role, 0.002,
          rot=(math.radians(-22), "Z"))
    K.box(name + "DustCover", (0.0022, 0.056, 0.016), (width * 0.5 + 0.0012, py + 0.002, 0.0265), "accent", 0.0008,
          rot=(math.radians(-24), "Y"))
    K.pin(name + "_pinF", y1 - 0.02, 0.031, width * 0.5, 0.0024, "barrel")
    K.pin(name + "_pinR", y0 + 0.012, 0.031, width * 0.5, 0.0024, "barrel")
    K.serrations(up, y0 + 0.012, y0 + 0.04, 0.030, 0.05, width * 0.5, 6, 0.0009)
    return up


def ar15_lower(K, y0, y1, role="primary", width=0.031, magwell_y=0.085):
    """Lower receiver with a real magazine well, selector, bolt catch and pins."""
    K.prof("Lower", [(y0, 0.026), (y0, 0.0), (y0 + 0.03, -0.006), (magwell_y + 0.03, -0.006), (y1, 0.010), (y1, 0.026)],
           width, role, chamfer=0.004, chamfer_bot=0.004)
    lo = K.last()
    K.prof("MagWell", [(magwell_y - 0.028, 0.002), (magwell_y + 0.030, 0.002), (magwell_y + 0.034, -0.022),
                       (magwell_y - 0.030, -0.022)], width + 0.003, role, bevel=0.002, chamfer=0.002, chamfer_bot=0.0)
    mw = K.last()
    K.mag_well(mw, magwell_y - 0.022, magwell_y + 0.024, 0.004, -0.022, width - 0.006)
    K.selector_lever("Selector", width * 0.5 + 0.0002, y0 + 0.045, 0.014, 1)
    K.box("MagRelease", (0.004, 0.008, 0.008), (width * 0.5 + 0.001, magwell_y - 0.03, 0.006), "dark", 0.001)
    K.box("BoltCatch", (0.003, 0.008, 0.016), (-width * 0.5 - 0.001, magwell_y - 0.036, 0.020), "dark", 0.001)
    K.pin("LowerPinF", y1 - 0.012, 0.018, width * 0.5, 0.0026, "barrel")
    K.pin("LowerPinR", y0 + 0.016, 0.016, width * 0.5, 0.0026, "barrel")
    K.serrations(lo, y0 + 0.03, y0 + 0.075, 0.002, 0.022, width * 0.5, 9, 0.0008)
    return lo


def m4_guard(K, y0, y1, z_bot=0.004, z_top=0.062, width=0.044, role="primary", holes=6, name="Handguard"):
    """Round M4-style polymer handguard: octagonal section, oval vent holes."""
    K.prof(name, [(y0, z_bot + 0.004), (y0 + 0.004, z_bot), (y1 - 0.004, z_bot), (y1, z_bot + 0.004),
                  (y1, z_top - 0.006), (y1 - 0.004, z_top), (y0 + 0.004, z_top), (y0, z_top - 0.006)], width, role,
           bevel=0.003, seg=3, chamfer=0.011, chamfer_bot=0.011)
    g = K._PARTS[-1][0]
    zc = (z_bot + z_top) * 0.5 + 0.001
    step = (y1 - y0 - 0.03) / holes
    for i in range(holes):
        K.cut_slot(g, step * 0.60, 0.012, (0, y0 + 0.015 + step * (i + 0.5), zc), depth=width + 0.02, axis="X", seg=5)
    for side in (-1, 1):
        K.screw("%s_sc%d" % (name, side), (side * width * 0.5, y0 + 0.012, z_bot + 0.014), 0.0024, 0.001, "X", side, "barrel")
    return g


def m4_stock(K, y_front, z_top, length=0.205, role="accent"):
    """Collapsible M4 stock: buffer tube, castle nut, waffle body, butt pad."""
    zc = z_top - 0.022
    K.tube("StockTube", 0.0145, y_front - length + 0.02, y_front, "dark", 24, 0, zc)
    yb = y_front - length
    pts = [(yb + 0.105, z_top - 0.004), (yb + 0.105, z_top - 0.046), (yb + 0.050, z_top - 0.098),
           (yb, z_top - 0.108), (yb, z_top + 0.002), (yb + 0.030, z_top + 0.006)]
    ob = K.prof("Stock", list(reversed(pts)), 0.032, role, bevel=0.004, seg=3, chamfer=0.007, chamfer_bot=0.007, rnd=0.005)
    K.box("StockPad", (0.036, 0.012, 0.114), (0, yb - 0.004, z_top - 0.052), "grip", 0.003)
    K.lathe("StockNut", [(y_front - 0.012, 0.0185), (y_front - 0.011, 0.0195), (y_front - 0.003, 0.0195),
                         (y_front - 0.002, 0.0185)], "barrel", 16, 0, zc)
    K.box("StockLatch", (0.010, 0.042, 0.008), (0, yb + 0.078, z_top - 0.047), "dark", 0.002)
    K.cut_cyl_x(ob, 0.006, -0.03, 0.03, yb + 0.032, z_top - 0.080, 14)
    K.cut_slot(ob, 0.030, 0.008, (0, yb + 0.050, z_top - 0.030), depth=0.06, axis="X", seg=4)
    return ob


@design("ar15_carbine", "rifle")
def ar15_carbine(K):
    """Standard patrol carbine: flat-top upper with a full optic rail, round
    M4-style handguard, A-frame front sight tower, collapsible stock and a
    30-round curved magazine."""
    bore = 0.036
    ar15_upper(K, -0.10, 0.11, 0.062)
    ar15_lower(K, -0.10, 0.07, "primary", magwell_y=0.085)
    K.rail("UpperRail", -0.095, 0.105, 0.062)
    m4_guard(K, 0.11, 0.372, 0.004, 0.062, 0.044, "primary", 6)
    K.rail("GuardRail", 0.115, 0.368, 0.062)
    K.barrel("Barrel", 0.11, 0.470, bore, 0.0085, "barrel", "body", 16)
    K.box("GasBlk", (0.018, 0.018, 0.022), (0, 0.395, bore + 0.006), "dark", 0.002)
    # A-frame front sight tower on the barrel, ahead of the handguard
    K.prof("FSB", [(0.384, 0.026), (0.416, 0.026), (0.416, 0.056), (0.404, 0.076), (0.396, 0.076), (0.384, 0.056)],
           0.018, "dark", bevel=0.002, rnd=0.0015)
    K.box("FrontPost", (0.0028, 0.005, 0.009), (0, 0.400, 0.0805), "dark", 0.0003)
    K.prof("FrontSight", [(0.392, 0.076), (0.408, 0.076), (0.406, 0.088), (0.394, 0.088)], 0.014, "dark", bevel=0.0006,
           rnd=0.0008)
    K.cut_box(K.last(), (0.006, 0.030, 0.010), (0, 0.400, 0.086))
    K.box("BayonetLug", (0.012, 0.016, 0.010), (0, 0.420, 0.024), "dark", 0.002)
    K.flash_hider("Muzzle", 0.470, bore, 0.0105, 0.045)
    m4_stock(K, -0.10, 0.060, 0.205, "primary")
    K.sling_loop(-0.30, 0.020)
    K.curved_mag("Mag", 0.085, -0.004, 0.155, 0.036, 0.022, 16.0, "dark")
    K.box("ChargeHandle", (0.030, 0.012, 0.008), (0, -0.098, 0.058), "dark", 0.0015, "bolt")
    K.box("BoltCarrier", (0.012, 0.050, 0.012), (0.012, 0.020, 0.040), "barrel", 0.0015, "bolt")
    K.text_mark("MarkL", "PATROL CARBINE 5.56", (-0.0158, 0.0, 0.012), 0.004, "L")
    K.text_mark("MarkR", "N0 118356", (0.0158, -0.03, 0.012), 0.0038, "R")
    rifle_lower(K, -0.04, 0.0, 18.0, "grip")
    K.rear_aperture(-0.075, 0.0705, 0.085)
    return {"muzzle": (0, 0.515, bore), "rail": (0, 0.02, 0.0675), "iron": (0, 0.400, 0.085),
            "eject": (0.034, 0.055, 0.042)}

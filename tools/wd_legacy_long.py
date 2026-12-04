"""Long guns that still used the shared legacy viewmodels (see weapon_designs.py).

Designs registered here: rifle, shotgun, lmg, volt.
Each one replaces a legacy ``assets/models/vm_<id>.glb`` with a model on the
procedural pipeline, so it must keep the base viewmodel's hand positions and
pivot names (see the base-class notes in weapon_designs.py).

Measured hand positions of the four bases (Blender coords, world space):
  rifle   : right hand y=-0.07 z=-0.04 (grip top ~ y=-0.04, z=0), left hand y=0.34
  shotgun : right hand y=-0.07 z=-0.04, left hand y=0.35 on PumpPivot (0, 0.35, 0.012)
  lmg     : right hand y=-0.105 z=-0.055, left hand y=0.36
  volt    : right hand y=-0.035 z=-0.065, left hand y=0.17 (low: fore-end bottom ~ z=-0.02)
"""

import math

from weapon_designs import design, irons, rifle_lower


# ================================================================== RIFLE

@design("rifle", "rifle")
def commando_m14a(K):
    """M14-family battle rifle: walnut stock and fore-end, long barrel with a
    slotted flash hider, 20-round box magazine, exposed op-rod and bolt handle."""
    bore = 0.036
    los = 0.074
    # --- receiver: milled steel block, rear sight bridge, ejection port -------
    K.prof("Receiver", [(-0.115, 0.002), (0.150, 0.002), (0.150, 0.050), (0.132, 0.058), (-0.085, 0.060), (-0.115, 0.050)],
           0.034, "primary", bevel=0.003, chamfer=0.005, chamfer_bot=0.003)
    rc = K.last()
    K.port(rc, 0.052, 0.041, 0.064, 0.016, 0.017)
    K.pin("RecvPinA", -0.098, 0.014, 0.0172, 0.0026)
    K.pin("RecvPinB", 0.128, 0.014, 0.0172, 0.0026)
    K.serrations(rc, -0.108, -0.062, 0.018, 0.052, 0.0172, 6, 0.0009)
    K.selector_lever("Safety", 0.0172, -0.030, 0.030, 1)
    K.box("SightBridge", (0.030, 0.050, 0.008), (0, -0.062, 0.061), "primary", 0.002)
    K.rail("TopRail", -0.030, 0.125, 0.0585)
    # stamped receiver rib, rivets and a windage knob on the sight bridge
    K.box("RecvRibL", (0.0016, 0.150, 0.005), (-0.0172, 0.035, 0.047), "primary", 0.0006)
    K.rivets("RecvRivet", [(-0.070, 0.010), (-0.010, 0.008), (0.142, 0.010)], 0.0172, 0.0022, "primary")
    K.cyl_x("WindageKnob", 0.0045, -0.020, -0.014, -0.062, 0.062, "dark", 12)
    K.cyl_x("WindageKnobR", 0.0030, 0.014, 0.020, -0.062, 0.062, "dark", 12)
    # --- magazine well + 20-round box ----------------------------------------
    K.prof("MagWell", [(0.046, 0.004), (0.124, 0.004), (0.127, -0.016), (0.043, -0.016)], 0.036, "primary",
           bevel=0.002, chamfer=0.002, chamfer_bot=0.0)
    K.box("MagCatch", (0.004, 0.010, 0.010), (0.019, 0.050, -0.006), "dark", 0.001)
    K.straight_mag("Mag", 0.085, 0.002, 0.096, 0.070, 0.026, "dark", tilt=-5.0)
    # --- walnut stock --------------------------------------------------------
    K.stock_fixed("Stock", -0.115, 0.056, 0.200, 0.050, 0.110, 0.020, "wood", 0.036)
    K.checker("StockChk", [(-0.195, 0.012), (-0.125, 0.014), (-0.125, 0.046), (-0.195, 0.044)],
              0.0180, 0.0045, 0.0009, "wood", "body", margin=0.004)
    # --- fore-end, hand guard and barrel ------------------------------------
    K.prof("ForeEnd", [(0.150, 0.000), (0.420, 0.000), (0.440, 0.012), (0.440, 0.030), (0.150, 0.034)],
           0.042, "wood", bevel=0.004, chamfer=0.010, chamfer_bot=0.010)
    K.prof("HandGuard", [(0.152, 0.046), (0.400, 0.046), (0.406, 0.055), (0.390, 0.064), (0.180, 0.064), (0.152, 0.056)],
           0.032, "wood", bevel=0.003, chamfer=0.008, chamfer_bot=0.002)
    K.box("Ferrule", (0.046, 0.010, 0.034), (0, 0.428, 0.017), "barrel", 0.002)
    K.barrel("Barrel", 0.150, 0.600, bore, 0.0085, "barrel", "body", 18)
    # gas cylinder + barrel band carrying the front sight
    K.tube("GasCyl", 0.0075, 0.440, 0.508, "barrel", 14, 0, bore - 0.017)
    K.prof("BarrelBand", [(0.452, bore - 0.027), (0.480, bore - 0.027), (0.480, bore + 0.014), (0.452, bore + 0.014)],
           0.028, "dark", bevel=0.002)
    K.pin("BandPin", 0.466, bore - 0.010, 0.014, 0.0022, "barrel")
    K.box("BayonetLug", (0.010, 0.018, 0.008), (0, 0.470, bore - 0.030), "dark", 0.0015)
    # --- op-rod + bolt handle (slide back on the recoil spring) ---------------
    K.box("OpRod", (0.007, 0.290, 0.009), (0.0215, 0.300, 0.037), "barrel", 0.002, "bolt")
    K.box("OpRodLug", (0.012, 0.016, 0.016), (0.020, 0.452, 0.030), "barrel", 0.002, "bolt")
    K.box("BoltHandle", (0.016, 0.018, 0.014), (0.026, 0.105, 0.043), "barrel", 0.003, "bolt")
    K.knurl_ring("BoltKnob", 0.096, 0.043, 0.0085, 0.018, 14, "barrel", "bolt", x=0.034)
    # --- markings and furniture ----------------------------------------------
    K.text_mark("MarkL", "M14A  7.62 NATO", (-0.0172, 0.030, 0.027), 0.0042, "L")
    K.text_mark("MarkR", "SER 0471", (0.0172, -0.020, 0.020), 0.0035, "R")
    K.sling_loop(-0.250, -0.045, 0.019)
    K.sling_loop(0.405, 0.004, -0.022)
    rifle_lower(K, -0.040, 0.0, 18.0, "grip")
    irons(K, -0.062, 0.466, 0.065, bore + 0.014, los)
    return {"muzzle": (0, 0.652, bore), "rail": (0, 0.045, 0.067), "iron": (0, 0.466, los),
            "eject": (0.020, 0.052, 0.042),
            "pivots": {"mag": (0, 0.085, 0.0), "bolt": (0.026, 0.105, 0.043)}}


# ================================================================== SHOTGUN

@design("shotgun", "shotgun")
def trench_pump(K):
    """Trench pump gun: perforated barrel shroud with a bayonet lug, tube
    magazine, ribbed walnut pump (group pump) and a brass bead sight."""
    bore = 0.044
    los = bore + 0.021
    # --- receiver: loading port in the belly, ejection port on the right -----
    K.prof("Receiver", [(-0.100, 0.0), (0.160, 0.0), (0.160, 0.060), (0.150, 0.064), (-0.080, 0.064), (-0.100, 0.052)],
           0.036, "primary", bevel=0.003, chamfer=0.005, chamfer_bot=0.003)
    rc = K.last()
    K.cut_slot(rc, 0.075, 0.016, (0.0, 0.050, -0.004), depth=0.02, axis="Z", seg=5)
    K.box("LoadPort", (0.016, 0.070, 0.0012), (0.0, 0.050, 0.0042), "dark", 0.0)
    K.port(rc, 0.045, 0.036, 0.055, 0.018, 0.018)
    K.pin("SgPinA", -0.080, 0.012, 0.018, 0.0026)
    K.pin("SgPinB", 0.140, 0.012, 0.018, 0.0026)
    K.serrations(rc, 0.090, 0.145, 0.010, 0.048, 0.018, 6, 0.0009)
    K.box("BoltSlide", (0.003, 0.045, 0.014), (0.0165, 0.045, 0.036), "barrel", 0.001)
    K.box("ActionRelease", (0.003, 0.012, 0.008), (-0.019, 0.120, 0.020), "dark", 0.001)
    K.rivets("SgRivet", [(-0.062, 0.054), (0.004, 0.054)], 0.018, 0.0022, "primary")
    # --- barrel, trench shroud, magazine tube --------------------------------
    K.barrel("Barrel", 0.160, 0.600, bore, 0.0105, "barrel", "body", 18)
    K.heat_shield("Shroud", 0.190, 0.550, bore, 0.0175, 8)
    K.tube("MagTube", 0.0125, 0.160, 0.520, "primary", 16, 0, 0.016)
    K.lathe("MagCap", [(0.520, 0.0135), (0.540, 0.0135), (0.546, 0.009)], "dark", 16, 0, 0.016)
    K.box("BarrelClamp", (0.030, 0.018, 0.066), (0, 0.500, 0.030), "dark", 0.003)
    K.box("BayonetLug", (0.012, 0.022, 0.010), (0, 0.505, -0.006), "dark", 0.0015)
    K.box("BayonetStud", (0.008, 0.010, 0.012), (0, 0.470, -0.004), "barrel", 0.001)
    # --- pump fore-end (moves with PumpPivot, which carries the left arm) ----
    K.prof("PumpForend", [(0.270, -0.004), (0.430, -0.004), (0.436, 0.006), (0.436, 0.034), (0.270, 0.036)],
           0.046, "wood", bevel=0.005, seg=3, chamfer=0.012, chamfer_bot=0.012, group="pump")
    for i in range(6):
        K.box("PumpRib%d" % i, (0.048, 0.007, 0.030), (0, 0.292 + i * 0.024, 0.016), "wood", 0.002, "pump")
    K.box("ActionBar", (0.005, 0.150, 0.008), (0.0155, 0.200, 0.014), "barrel", 0.001, "pump")
    K.box("ActionBarL", (0.005, 0.150, 0.008), (-0.0155, 0.200, 0.014), "barrel", 0.001, "pump")
    K.box("PumpCollar", (0.030, 0.012, 0.030), (0, 0.268, 0.014), "barrel", 0.002, "pump")
    # --- walnut stock --------------------------------------------------------
    K.stock_fixed("Stock", -0.100, 0.058, 0.205, 0.052, 0.110, 0.028, "wood", 0.038)
    K.checker("StockChk", [(-0.190, 0.014), (-0.118, 0.016), (-0.118, 0.048), (-0.190, 0.046)],
              0.0190, 0.0045, 0.0009, "wood", "body", margin=0.004)
    K.sling_loop(-0.240, -0.040, 0.020)
    # --- sights ---------------------------------------------------------------
    K.lathe("Bead", [(0.535, 0.0), (0.537, 0.0024), (0.541, 0.0)], "brass", 12, 0, bore + 0.0175)
    K.box("BeadBase", (0.008, 0.014, 0.004), (0, 0.538, bore + 0.0165), "dark", 0.0006)
    K.box("RearSight", (0.014, 0.006, 0.005), (0, 0.020, 0.0665), "dark", 0.0006)
    K.cut_box(K.last(), (0.004, 0.02, 0.004), (0, 0.020, 0.0685))
    K.text_mark("MarkL", "TRENCH-12  12GA", (-0.0182, 0.030, 0.030), 0.0045, "L")
    K.text_mark("MarkR", "PUMP  6RD", (0.0182, -0.040, 0.022), 0.0035, "R")
    rifle_lower(K, -0.035, 0.0, 20.0, "wood")
    return {"muzzle": (0, 0.600, bore), "rail": (0, 0.020, 0.064), "iron": (0, 0.538, los),
            "eject": (0.022, 0.045, 0.038)}


# ================================================================== LMG

@design("lmg", "lmg")
def razorback_lmg(K):
    """Belt-fed squad machine gun: hinged feed cover, 100-round box on the left
    with a visible belt, perforated barrel jacket, carry handle and bipod stub."""
    bore = 0.040
    los = 0.118
    # --- receiver -------------------------------------------------------------
    K.prof("Receiver", [(-0.140, -0.012), (0.180, -0.012), (0.180, 0.084), (-0.120, 0.084), (-0.140, 0.068)],
           0.050, "primary", bevel=0.004, seg=3, chamfer=0.005, chamfer_bot=0.003)
    rc = K.last()
    K.port(rc, 0.040, 0.040, 0.080, 0.024, 0.025)
    K.pin("LmgPinA", -0.120, 0.010, 0.025, 0.003)
    K.pin("LmgPinB", 0.160, 0.010, 0.025, 0.003)
    K.pin("LmgPinC", 0.160, 0.070, 0.025, 0.003)
    K.serrations(rc, -0.130, -0.070, 0.000, 0.070, 0.025, 7, 0.001)
    K.box("FeedTray", (0.058, 0.070, 0.010), (0, 0.060, 0.080), "dark", 0.002)
    # --- feed cover (hinged at the rear, group cover) -------------------------
    K.prof("Cover", [(-0.100, 0.084), (0.120, 0.084), (0.120, 0.094), (0.100, 0.100), (-0.080, 0.100), (-0.100, 0.096)],
           0.054, "primary", bevel=0.003, group="cover")
    K.box("CoverLatch", (0.030, 0.012, 0.010), (0, 0.118, 0.090), "dark", 0.002, "cover")
    K.box("CoverHinge", (0.050, 0.012, 0.010), (0, -0.104, 0.088), "barrel", 0.002, "cover")
    K.rail("CoverRail", -0.020, 0.110, 0.100, 0.020)
    # --- barrel group: jacket, hand guard, heavy barrel, brake ---------------
    K.heat_shield("Jacket", 0.180, 0.440, bore + 0.004, 0.021, 6)
    K.prof("HandGuard", [(0.180, 0.004), (0.420, 0.004), (0.432, 0.014), (0.432, 0.030), (0.180, 0.032)],
           0.046, "accent", bevel=0.004, seg=3, chamfer=0.010, chamfer_bot=0.010)
    hg = K.last()
    K.slots(hg, 0.210, 0.400, 0.018, 4, (0.06, 0.028, 0.007))
    K.barrel("Barrel", 0.180, 0.600, bore, 0.0105, "barrel", "body", 16)
    K.muzzle_brake("Brake", 0.600, bore, 0.0135, 0.055, "dark", 2)
    K.prof("FrontTower", [(0.476, bore + 0.002), (0.524, bore + 0.002), (0.512, bore + 0.062), (0.488, bore + 0.062)],
           0.022, "dark", bevel=0.002)
    K.lathe("TowerCollar", [(0.470, 0.0135), (0.480, 0.0165), (0.490, 0.0165), (0.498, 0.0135)], "dark", 16, 0, bore)
    # --- carry handle + bipod stub -------------------------------------------
    K.box("HandlePost0", (0.012, 0.012, 0.030), (0, 0.205, 0.076), "dark", 0.002)
    K.box("HandlePost1", (0.012, 0.012, 0.030), (0, 0.305, 0.076), "dark", 0.002)
    K.box("CarryHandle", (0.016, 0.128, 0.012), (0, 0.255, 0.094), "grip", 0.004)
    K.bipod(0.440, bore - 0.012, 0.120)
    # --- stock ----------------------------------------------------------------
    K.prof("Stock", [(-0.140, 0.070), (-0.140, -0.006), (-0.200, -0.030), (-0.330, -0.046), (-0.335, -0.036),
                     (-0.335, 0.066), (-0.160, 0.078)], 0.040, "accent", bevel=0.005, seg=3, chamfer=0.009, chamfer_bot=0.009)
    st = K.last()
    K.cut_slot(st, 0.090, 0.030, (0.0, -0.258, 0.014), depth=0.06, axis="X", seg=6)
    K.box("ShoulderPlate", (0.046, 0.010, 0.120), (0, -0.338, 0.012), "barrel", 0.003)
    K.cheek_riser(-0.320, -0.200, 0.070, 0.012, 0.034)
    # --- 100-round box + belt (group mag) ------------------------------------
    K.top_prof("Box", [(-0.080, 0.000), (-0.026, 0.000), (-0.026, 0.130), (-0.080, 0.130)], -0.140, -0.014, "accent", group="mag")
    K.box("BoxLid", (0.058, 0.134, 0.008), (-0.053, 0.065, -0.012), "dark", 0.002, "mag")
    K.box("BoxLatch", (0.052, 0.020, 0.008), (-0.053, 0.065, -0.144), "dark", 0.002, "mag")
    for i in range(3):
        K.box("BoxRib%d" % i, (0.004, 0.120, 0.010), (-0.080, 0.065, -0.040 - i * 0.030), "dark", 0.001, "mag")
    for i in range(6):
        t = i / 5.0
        K.tube("Round%d" % i, 0.0056, 0.040, 0.090, "brass", 10, -0.052 + 0.020 * t, -0.004 + 0.070 * t, "mag")
    K.box("Chute", (0.022, 0.060, 0.014), (-0.030, 0.065, 0.072), "dark", 0.002)
    # --- charging handle (group bolt) -----------------------------------------
    K.charging_handle("ChargeHandle", 0.031, 0.120, 0.040, (0.014, 0.018, 0.014), "dark", "bolt")
    K.box("BoltCarrier", (0.004, 0.090, 0.018), (0.0265, 0.090, 0.040), "barrel", 0.001, "bolt")
    K.text_mark("MarkL", "RAZORBACK 7.62", (-0.0252, 0.020, 0.045), 0.005, "L")
    K.text_mark("MarkR", "BELT 100", (0.0252, -0.080, 0.045), 0.004, "R")
    rifle_lower(K, -0.085, -0.012, 16.0, "grip")
    irons(K, -0.075, 0.500, 0.100, bore + 0.062, los)
    return {"muzzle": (0, 0.655, bore), "rail": (0, 0.045, 0.1085), "iron": (0, 0.500, los),
            "eject": (0.030, 0.040, 0.042),
            "pivots": {"mag": (-0.053, 0.065, -0.060), "bolt": (0.031, 0.120, 0.040), "cover": (0, -0.100, 0.086)}}


# ================================================================== WONDER

@design("volt", "volt")
def volt_cannon(K):
    """Arc cannon: rear power cell (group mag), spinning coil stack with an
    emissive core (group coil, role glow), finned emitter and real iron sights."""
    axis = 0.058
    los = 0.102
    # --- receiver -------------------------------------------------------------
    K.prof("Body", [(-0.060, 0.008), (0.220, 0.008), (0.240, 0.024), (0.240, 0.070), (0.200, 0.078), (-0.040, 0.078), (-0.060, 0.066)],
           0.040, "primary", bevel=0.004, seg=3, chamfer=0.006, chamfer_bot=0.004)
    bd = K.last()
    K.slots(bd, -0.030, 0.180, 0.030, 4, (0.06, 0.030, 0.010))
    K.rail("Rail", -0.020, 0.150, 0.078, 0.020)
    K.box("SightBlock", (0.026, 0.030, 0.010), (0, 0.180, 0.080), "primary", 0.002)
    for side in (-1, 1):
        K.tube("Conduit%d" % side, 0.0050, 0.010, 0.235, "glow", 12, side * 0.0225, 0.052)
        K.box("ConduitClamp%d" % side, (0.008, 0.012, 0.014), (side * 0.0225, 0.120, 0.052), "dark", 0.001)
    K.prof("FrontTower", [(0.482, axis + 0.008), (0.518, axis + 0.008), (0.512, axis + 0.030), (0.488, axis + 0.030)],
           0.016, "dark", bevel=0.002)
    # --- fore-end (left hand) -------------------------------------------------
    K.prof("ForeEnd", [(0.090, -0.022), (0.260, -0.022), (0.275, -0.006), (0.275, 0.040), (0.090, 0.044)],
           0.048, "accent", bevel=0.005, seg=3, chamfer=0.012, chamfer_bot=0.012)
    fe = K.last()
    K.slots(fe, 0.120, 0.250, 0.010, 3, (0.06, 0.026, 0.008))
    K.box("ForeEndCap", (0.050, 0.010, 0.050), (0, 0.276, 0.016), "barrel", 0.002)
    # --- emitter barrel + heat sink ------------------------------------------
    K.tube("Emitter", 0.0125, 0.200, 0.540, "barrel", 20, 0, axis, bore=0.008)
    for i in range(5):
        K.lathe("Fin%d" % i, [(0.250 + i * 0.006, 0.020), (0.253 + i * 0.006, 0.020)], "dark", 20, 0, axis, cap=False)
    K.lathe("EmitterTip", [(0.510, 0.014), (0.525, 0.020), (0.540, 0.018), (0.544, 0.013)], "dark", 20, 0, axis)
    K.lathe("TipGlow", [(0.538, 0.0125), (0.542, 0.0125)], "glow", 20, 0, axis, cap=False)
    # --- coil stack (spins about the bore axis on CoilPivot) ------------------
    K.tube("CoilCore", 0.0150, 0.290, 0.470, "glow", 20, 0, axis, "coil")
    for i in range(5):
        y = 0.300 + i * 0.034
        K.lathe("Coil%d" % i, [(y, 0.019), (y + 0.004, 0.028), (y + 0.018, 0.028), (y + 0.022, 0.019)],
                "glow", 24, 0, axis, "coil", cap=False)
    for i in range(3):
        a = i * math.tau / 3
        K.tube("Cage%d" % i, 0.0035, 0.285, 0.475, "dark", 10, math.cos(a) * 0.031, axis + math.sin(a) * 0.031, "coil")
    for yy in (0.288, 0.466):
        K.lathe("CageRing%d" % int(yy * 100), [(yy, 0.030), (yy + 0.006, 0.030)], "dark", 24, 0, axis, "coil", cap=False)
    # --- stock + rear power cell (group mag) ---------------------------------
    K.prof("Stock", [(-0.060, 0.040), (-0.060, 0.010), (-0.110, 0.000), (-0.290, -0.024), (-0.300, -0.014),
                     (-0.300, 0.036), (-0.280, 0.044)], 0.036, "accent", bevel=0.005, seg=3, chamfer=0.008, chamfer_bot=0.008)
    K.box("ButtPad", (0.040, 0.012, 0.074), (0, -0.304, 0.008), "grip", 0.004)
    K.prof("Cell", [(-0.200, 0.044), (-0.090, 0.044), (-0.090, 0.088), (-0.200, 0.088)], 0.050, "accent",
           bevel=0.004, group="mag", chamfer=0.008, chamfer_bot=0.008)
    K.box("CellBand", (0.052, 0.010, 0.030), (0, -0.145, 0.066), "glow", 0.0, "mag")
    K.box("CellLatch", (0.022, 0.030, 0.006), (0, -0.145, 0.090), "dark", 0.002, "mag")
    K.box("CellCradle", (0.044, 0.020, 0.014), (0, -0.082, 0.050), "dark", 0.002)
    K.text_mark("MarkL", "VOLT CANNON", (-0.0202, 0.060, 0.060), 0.0055, "L")
    K.text_mark("MarkR", "CELL 6", (0.0202, 0.060, 0.060), 0.004, "R")
    rifle_lower(K, -0.030, 0.006, 16.0, "grip")
    irons(K, 0.180, 0.500, 0.085, axis + 0.030, los)
    return {"muzzle": (0, 0.544, axis), "rail": (0, 0.060, 0.0865), "iron": (0, 0.500, los),
            "eject": (0.024, 0.060, 0.050),
            "pivots": {"mag": (0, -0.145, 0.066), "coil": (0, 0.380, axis)}}

"""Compact guns that still used a shared or arsenal viewmodel (see weapon_designs.py).

Designs registered here: vector_45, deagle_50, ar15_carbine, service_pistol,
compact_smg.
Each one replaces a legacy ``assets/models/vm_*.glb`` or
``godot_weapons/*.glb`` with a model on the procedural pipeline, so it must keep
the base viewmodel's hand positions and pivot names (see the base-class notes
in weapon_designs.py).
"""

import math

from weapon_designs import design, irons

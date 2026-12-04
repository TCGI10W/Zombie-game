"""Long guns that still used the shared legacy viewmodels (see weapon_designs.py).

Designs registered here: rifle, shotgun, lmg, volt.
Each one replaces a legacy ``assets/models/vm_<id>.glb`` with a model on the
procedural pipeline, so it must keep the base viewmodel's hand positions and
pivot names (see the base-class notes in weapon_designs.py).
"""

import math

from weapon_designs import design, irons, rifle_lower

"""The Phase 3A/B test package.

This module exists so the suite can be run three interchangeable ways:

    python -m backend.tests.run_all      (the documented command)
    python -m unittest backend.tests.test_01_valid_attempt
    python -m pytest backend/tests        (if pytest is ever installed)

All three import `test_*` modules as `backend.tests.test_*`, which imports this
file first. Putting BOTH this directory and its parent (the package root that
holds `app`) on `sys.path` here means every test module can say
`from conftest import ...` and `from app import ...` in either order, whichever
runner is used - without each test having to repeat the path manipulation, and
without one test passing only because an earlier one happened to set it up.
"""

from __future__ import annotations

import sys
from pathlib import Path

_HERE = str(Path(__file__).resolve().parent)
_ROOT = str(Path(__file__).resolve().parents[1])

for _entry in (_HERE, _ROOT):
    if _entry not in sys.path:
        sys.path.insert(0, _entry)

#!/usr/bin/env python3
"""LOCAL end-to-end rehearsal of the Worker API against the LOCAL D1.

    python cloudflare/scripts/local-rehearsal.py

LOCAL ONLY. It talks to a worker started with the bank overridden at runtime:

    node cloudflare/node_modules/wrangler/bin/wrangler.js dev --port 8787 --var BANK_VERSION:v2-official-150

Everything it creates is synthetic - a throwaway teacher, class, window and
learner, with test-only credentials generated for the run - and it prints no
secret. It is a rehearsal, not a test suite: the suite is "npm test", which
runs against a throwaway in-memory D1. This one runs against the REAL local
D1, so it proves that the local database, the local worker and the approved
bank fit together.

The MATRIX lives in `rehearsal.py`, which runs the same checks against either
the local D1 or a deployed one. This file is the local entry point, kept
because it is the command the audit report and the release procedure name.
"""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from rehearsal import main  # noqa: E402

if __name__ == "__main__":
    sys.exit(main(["--target", "local"] + sys.argv[1:]))

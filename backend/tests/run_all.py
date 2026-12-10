"""Run the whole Phase 3A + 3B suite and print honest, per-suite results.

`python -m backend.tests.run_all`

Each test file is run as its own suite so a failure can be attributed to one
acceptance criterion rather than to a wall of assertions. The runner never stops
early on purpose: a suite to skip is a suite to let go stale.

Tests 1-18 are the Phase 3A acceptance criteria and are unchanged. Tests 19-25
are Phase 3B: teacher authentication, class ownership, enrollment, the HTTP
endpoints themselves, identity linking and duplicate enrollment. Test 26 is
Phase 3C: the queued ingestion route an enrolled device syncs through. Tests
27-30 are Phase 1: teacher-managed classroom assessment windows, PIN
authorization and grants, protected official attempt ingestion, and migration
006 against an already-populated database.
"""

from __future__ import annotations

import importlib
import os
import sys
import time
import traceback
import unittest
from pathlib import Path

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    sys.stderr.reconfigure(encoding="utf-8", errors="replace")
except AttributeError:
    pass

# Set before anything imports backend.app.config, which reads the iteration count
# once at import. See conftest for why the tests run at a reduced cost.
os.environ.setdefault("NP_PBKDF2_ITERATIONS", "1000")

SUITES = [
    ("test_01_valid_attempt", "1. A valid official attempt is verified and stored"),
    ("test_02_score_computation", "2. Score is computed from the answers"),
    ("test_03_tampered_claims", "3. Tampered score claims are rejected"),
    ("test_04_question_sets", "4. Missing / duplicate / unknown / extra questions rejected"),
    ("test_05_answer_values", "5. Invalid selected-answer values rejected"),
    ("test_06_mapping", "6. Session/law mapping (and the structure drift guard)"),
    ("test_07_empty_sessions", "7. A session with no seeded questions is refused"),
    ("test_08_batch", "8. Batch size enforced; a batch stores its records"),
    ("test_09_idempotency_and_conflict", "9-10. Retry is a duplicate; a different payload conflicts"),
    ("test_11_concurrent", "11. Concurrent identical submissions create at most one row"),
    ("test_12_mixed_batch", "12. A mixed batch reports per-record outcomes"),
    ("test_13_receipt_time", "13. Server receipt time is independent of the client clock"),
    ("test_14_practice", "14. Practice-shaped requests rejected"),
    ("test_15_transactions", "15. Answers and score stay transactionally consistent"),
    ("test_16_rollback", "16. A failed transaction leaves no partial official attempt"),
    ("test_17_malformed", "17. Malformed and oversized requests refused"),
    ("test_18_isolation", "18. The suite runs on isolated data only"),
    # ---- Phase 3B: teacher accounts, classes, roster, enrollment ------------
    ("test_19_teacher_auth", "19. Teacher authentication"),
    ("test_20_class_ownership", "20. Class management and teacher ownership"),
    ("test_21_enrollment", "21. Enrollment, incorrect PINs, and repeated attempts"),
    ("test_22_endpoints", "22. The teacher and enrollment endpoints over HTTP"),
    ("test_23_teacher_isolation", "23. One teacher cannot reach another's data"),
    ("test_24_identity_linking", "24. Identity linking and attempt attribution"),
    ("test_25_duplicate_enrollment", "25. Duplicate enrollment and endpoint behaviour"),
    # ---- Phase 3C: queued attempt synchronization --------------------------
    ("test_26_sync_route", "26. The queued ingestion route over HTTP"),
    # ---- Phase 1: classroom windows, PIN grants, protected ingestion ---------
    ("test_27_classroom_sessions", "27. Teacher classroom assessment windows and PIN lifecycle"),
    ("test_28_authorization", "28. Assessment authorization and grant issuance"),
    ("test_29_protected_ingestion", "29. Protected official attempt ingestion"),
    ("test_30_migration_upgrade", "30. Migration 006 against an existing populated database"),
    ("test_31_client_contract", "31. The Godot client's contract, against the real server"),
      ("test_32_http_isolation", "32. HTTP servers cannot reach each other's database"),
      ("test_33_identity_attribution", "33. A spoofed dev-identity header is not stored"),
      ("test_34_dashboard_scope", "34. Teacher dashboard reads and their isolation"),
      ("test_35_dashboard_workflow", "35. The teacher-to-student workflow, end to end"),
      ("test_36_login_regressions", "36. Dashboard login regressions"),
      ("test_37_dashboard_browsed", "37. Dashboard regressions a browser found - and the one-time PIN toast"),
    # ---- Phase 2B.1: the private-LAN TLS proxy ------------------------------
    ("test_39_lan_proxy", "39. The LAN TLS proxy: allowlist, framing, relay and redaction"),
      # ---- Cloud preparation phase 1: teacher self-registration is closed ------
      ("test_40_registration_control", "40. Teacher self-registration is closed by default"),
      # ---- Cloud preparation phase 2: rate limiting --------------------------
      ("test_41_rate_limit", "41. Rate limiting the CPU-expensive unauthenticated routes"),
      # ---- Cloud deployment preparation: the public surface -----------------
      ("test_42_public_surface", "42. Public health answer, dashboard headers, bootstrap teacher"),
      # ---- The teacher's own account -------------------------------------------
      ("test_43_account_password", "43. The teacher changes their own password"),
      # ---- The student directory and the student profile ----------------------
      ("test_44_student_directory", "44. The student directory and the student profile"),
      # ---- The dashboard's presentation ----------------------------------------
      ("test_45_dashboard_presentation", "45. The dashboard's branding and its responsive layout"),
      ("test_46_open_registration", "46. Open student registration (no class/PIN), record route, dashboard visibility"),
]

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

def _clean_test_tmp() -> None:
    # Recursive, and by pattern rather than by known name: tests 22 and 23 build
    # their own throwaway database outside this directory, and a future suite will
    # too. Sweeping only `*.sqlite` in one folder would leave their data behind
    # and quietly accumulate it on a developer's machine.
    from ..app import config

    if config.TEST_TMP.exists():
        for leftover in sorted(config.TEST_TMP.rglob("*.sqlite")):
            try:
                leftover.unlink()
            except OSError:
                # Windows can hold a handle briefly past close(). Leaving one
                # file behind must not turn a passing suite into a failing one,
                # and the directory is gitignored regardless.
                pass


def main() -> int:
    _clean_test_tmp()
    total_passed = 0
    total_failed = 0
    total_skipped = 0
    failures: list[str] = []

    print("=" * 74)
    print("PHASE 3A + 3B + 3C AUTOMATED SUITE")
    print("=" * 74)

    started = time.time()
    for module_name, label in SUITES:
        # Qualified on purpose: importing `backend.tests.X` runs the package's
        # __init__, which puts this directory on sys.path so `from conftest
        # import ...` works. A bare `import test_X` would not.
        try:
            module = importlib.import_module("backend.tests." + module_name)
        except Exception:
            print("\n[SKIP] %s" % module_name)
            traceback.print_exc()
            failures.append(module_name)
            total_failed += 1
            continue

        suite = unittest.defaultTestLoader.loadTestsFromModule(module)
        result = unittest.TextTestRunner(verbosity=0, stream=open(
            __import__("os").devnull, "w")).run(suite)
        passed = result.testsRun - len(result.failures) - len(result.errors) - len(
            result.skipped)
        failed = len(result.failures) + len(result.errors)
        skipped = len(result.skipped)

        marker = "PASS" if failed == 0 else "FAIL"
        print("\n[%s] %s" % (marker, label))
        print("       %d passed, %d failed, %d skipped"
              % (passed, failed, skipped))
        for case, reason in result.failures + result.errors:
            summary = reason.strip().splitlines()
            # The last line is the assertion; the first is the useless
            # "Traceback (most recent call last):". Show both ends.
            headline = summary[-1] if len(summary) > 1 else summary[0]
            print("       - %s" % headline)
            failures.append("%s :: %s" % (module_name, headline))
        for case, reason in result.skipped:
            print("       - skipped: %s" % reason.strip().splitlines()[0])

        total_passed += passed
        total_failed += failed
        total_skipped += skipped

    _clean_test_tmp()
    elapsed = time.time() - started

    print("\n" + "=" * 74)
    print("TOTAL: %d passed, %d failed, %d skipped  (%.1fs)"
          % (total_passed, total_failed, total_skipped, elapsed))
    print("=" * 74)
    if failures:
        print("\nFailures:")
        for line in failures:
            print("  " + line.split("\n")[0])
        return 1
    print("\nAll Phase 3A, 3B, 3C and Phase 1 checks passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

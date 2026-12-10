# Emergency Test Commands

Copy-paste commands for a live debugging session. Run everything from the
project root:

```powershell
cd Z:\Projects\physics_learning_appthisisit_client_update_dev
```

The Godot binary on this machine is `C:\dev\godot\Godot_console.exe` (the gate
runner uses `C:\dev\godot\Godot.exe`). If Godot is elsewhere, substitute the
path.

## 0. The 10-second sanity check

```powershell
Test-Path C:\dev\godot\Godot_console.exe   # True
Test-Path project.godot                   # True
```

## 1. Fast smoke (after any file move or rename)

```powershell
# Re-import; a missing/moved resource shows up here
C:\dev\godot\Godot_console.exe --headless --path . --import

# One short harness that exercises the whole flow statically
C:\dev\godot\Godot_console.exe --headless --path . --test-flow
```

Expected: import exits 0; `--test-flow` ends with `PASSED: 2713` (the count
grows as checks are added - the verdict matters, not the exact number).

## 2. The one harness per problem area

```powershell
$G = 'C:\dev\godot\Godot_console.exe'

# Physics / simulations
& $G --headless --path . --verify-sim

# Client-update labs (Sessions 3-8, FBD, Interaction Check)
& $G --headless --path . --client-verify

# Navigation, content, localisation, static rules
& $G --headless --path . --test-flow

# Runtime behaviour, persistence, screen flow
& $G --headless --path . --runtime-verify

# Student profile, login/session, sync
& $G --headless --path . --profile-sync-verify

# Credential protection (SecureStore; no Android device needed)
& $G --headless --path . --keystore-verify

# Layout at every supported resolution
& $G --headless --path . --layout-check

# Touch targets / hit-testing
& $G --headless --path . --input-diag

# Audio dispatch on real lab scenes
& $G --headless --path . --audio-verify

# Every speakable string has a voice clip
& $G --headless --path . --voice-verify

# Follow-camera maths
& $G --headless --path . --camera-verify

# Interaction abuse / leaks of every simulation
& $G --headless --path . --sim-stress
```

The full flag catalogue is in [`TESTING_GUIDE.md`](TESTING_GUIDE.md).

## 3. Debug a single screen or sim

```powershell
$G = 'C:\dev\godot\Godot_console.exe'

# Open one scene interactively
& $G --path . res://scenes/law_select/law_select.tscn

# Control-tree geometry of one scene (no window)
& $G --headless --path . --measure=res://scenes/quiz/quiz.tscn

# One stability-audit cell (replace the cell name as needed)
& $G --headless --path . --audit-cell=first:sim

# Simulation lifecycle logging
& $G --headless --path . --verify-sim --sim-log

# Collider overlay (needs a window)
& $G --path . --physics-debug res://scenes/sim_second/sim_second.tscn

# Frame timings (needs a window)
& $G --path . --perf-probe --perf-label=before
```

## 4. Full regression (the release gates)

```powershell
powershell -ExecutionPolicy Bypass -File tools\run_all_gates.ps1
```

Writes one log per gate plus `summary.txt` to `audit_reports\_gates\`.

The same Godot gates are what CI runs (`.github/workflows/ci.yml`): test-flow,
runtime-verify, verify-sim, layout-check, input-diag.

The stability audit (crash hunter, one cell per process):

```powershell
powershell -File tools\audit_driver.ps1 -Project . -OutDir "$env:TEMP\npaudit"
```

## 5. Python suites

```powershell
python -m backend.tests.run_all                    # local backend prototype
python scripts/pipeline/checks/apk_audit_test.py   # packaging rules
python scripts/pipeline/checks/localization_arity_test.py
python scripts/pipeline/content/content_source_audit.py   # needs the source DOCX
python scripts/pipeline/content/content_source_audit_test.py
cd cloudflare; npm test; cd ..                     # Cloudflare Worker contract
```

The content parity gate reads the source DOCX from the repository root (or
`documents/client_specs/` on older layouts) and expects its name to contain
`PLAYGROUND`. The combined source document is not in this checkout; the client
documents that exist are kept in the DEV support folder
(`Z:\Projects\_physics_learning_appthisisit_dev_support\historical_documents\client_specs\`).

## 6. Current baseline (2026-12-09, pre-reorganization)

Use this to separate a pre-existing failure from one you just caused. The
preserved logs are in `audit_reports\_gates_baseline_20261209\`.

| Gate | Result | Status |
|---|---|---|
| `--verify-sim` | 354 passed, 0 failed | green |
| `--test-flow` | 2713 passed | green |
| `--layout-check` | 5459 checks, 0 failures | green |
| `--audio-verify` | 106 checks, 0 failures | green |
| `--runtime-verify` | 927 passed, 0 failed | green |
| `--input-diag` | 165 checks, 2 failures | KNOWN - harness expects the old login flow |
| `content_source_audit` | exit 2 - DOCX not found | KNOWN - source DOCX absent from this checkout |
| `localization_arity_test` | 1 failure | KNOWN - `sim_second.gd` placeholder count |
| `apk_audit_test` | 2 failures, 6 skipped | KNOWN - asserts against an older APK candidate |
| `seed_artifact_audit_test` | 1 failure | KNOWN - seed bank missing session 1 |
| `notification_static_check` | 39 checks, 0 failed | green |
| `reminder_schedule_rule_test` | green | green |
| `content_source_audit_test` | green | green |

Last recorded values for the extra harnesses (see `TESTING_GUIDE.md`; counts
grow): `--client-verify` 53/0, `--profile-sync-verify` 127/0,
`--camera-verify` 42/0, `--sim-stress` 15/15.

If a gate fails that is not in this table, it is new - start from its log in
`audit_reports\_gates\` and follow
[`COMMON_ERRORS_AND_FIXES.md`](COMMON_ERRORS_AND_FIXES.md).

## 7. Where the logs land

| Runner | Output |
|---|---|
| `tools\run_all_gates.ps1` | `audit_reports\_gates\<gate>.log` (+ `.err`) and `summary.txt` |
| Preserved baseline | `audit_reports\_gates_baseline_20261209\` |
| Stability audit | the `-OutDir` you pass (e.g. `%TEMP%\npudit`) |
| Harness run directly | stdout/stderr in your terminal |
| Cloudflare | `cloudflare\test\` output from `npm test` |

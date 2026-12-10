# Testing Guide

Every Godot harness is loaded on demand by `DevTools` (`scripts/core/dev_tools.gd`)
from a command-line flag. In a normal run no flag is present and the harness code
is never loaded. Harnesses run inside the real app tree and isolate all user
data, so they never touch a real student's files.

Harness scripts are being separated from runtime code under `scripts/qa/`
(`verify/` - now including the main suites - plus `capture/`, `probes/`,
`stress/`, `audit/`; `support/` and the Python pipeline follow in later
batches). The migration does not change any flag: `DevTools.HARNESSES` in
`scripts/core/dev_tools.gd` remains the authoritative flag-to-path map.

Run one like this:

```powershell
C:\dev\godot\Godot_console.exe --headless --path . --test-flow
```

Read the harness's own summary line (`passed: N failed: M`, `PASSED/FAILED`,
`AUDIT_RESULT`, `SIM_STRESS_SUMMARY`, ...) - that is the verdict, not whether the
process merely started.

## The registered flags

**Main regression suites**

| Flag | Harness | Covers |
|---|---|---|
| `--test-flow` | `flow_test.gd` | Content, flow, localisation, navigation, static rules |
| `--runtime-verify` | `runtime_verify.gd` | Runtime behaviour, progression, persistence, screens, lecture nav |
| `--verify-sim` | `sim_verify.gd` | The physics laboratories behaviourally (real solver runs) |
| `--sim-stress` (+ `--sim-stress-low`, `--sim-stress-only=`, `--sim-stress-size=`) | `sim_stress.gd` | Interaction abuse of every sim: all controls, transport cycles, rapid taps, Back, completion board, overlapping labs, reopen/memory, Router lifecycle, long runs, orphan check |
| `--client-verify` | `client_update_verify.gd` | The client-update activities (playground, sessions 6-8, FBD, Interaction Check) |
| `--profile-sync-verify` | `profile_sync_verify.gd` | Student profile, login/session and sync logic |
| `--audio-verify` | `audio_verify.gd` | Simulation sound design on real lab scenes |
| `--camera-verify` | `camera_verify.gd` | Follow-camera maths at multiple widths |
| `--verify-visuals` | `visual_verify.gd` | Visual rules |
| `--layout-check` | `layout_check.gd` | No clipping/overlap across the supported resolutions |
| `--voice-verify` | `voice_verify.gd` | Every speakable string has a bundled voice clip |
| `--font-verify` | `font_scale_verify.gd` | Font-size setting and dynamic controls |
| `--game-ui-verify` | `game_ui_verify.gd` | Game UI layer at phone and short-stress viewports |
| `--input-diag` | `input_diag.gd` | Touch targets and hit-testing |

**Tools and probes**

`--capture-qa`, `--capture-scene <res://...> <options>` (screenshots; needs a window),
`--audit-cell=<cell>` (stability audit, one cell per process),
`--measure=<scene>` (control-tree geometry), `--perf-probe` (desktop frame times),
`--quiz-question-probe`, `--motion-record`, `--keystore-verify`,
`--profile-sync-live`, `--client-capture`, `--voice-export`,
`--qnvoice-verify`, `--filipino-voice-verify`, `--filipino-manifest`,
`--filipino-vocab-coverage`, `--filipino-audio-verify`,
`--audio-mixing-verify`, `--tl-button-hotfix-verify`.

## Batch runners

```powershell
# Six gates into audit_reports/_gates (needs C:\dev\godot\Godot.exe)
powershell -File tools\run_all_gates.ps1

# Stability audit, one cell per process (PASS / FAIL / CRASH / HANG / WARN)
powershell -File tools\audit_driver.ps1 -Project . -OutDir "$env:TEMP\npaudit"
```

## Python suites

```powershell
python -m backend.tests.run_all                 # backend prototype
python scripts/core/apk_audit_test.py           # packaging rules
python scripts/core/localization_arity_test.py  # localisation keys
python scripts/core/content_source_audit.py     # content parity (needs the source DOCX)
cd cloudflare; npm test                        # Cloudflare Worker contract
```

## CI

`.github/workflows/ci.yml` runs the Godot harnesses (`--test-flow`,
`--runtime-verify`, `--verify-sim`, `--layout-check`, `--input-diag`), the Python
origin suite, packaging/localisation/content-parity tests, the Cloudflare Worker
tests and a release preflight. It deliberately does not build, sign or deploy an
APK.

## Last recorded results (2026-12-09, v15 build)

`--verify-sim` 354/0 · `--sim-stress` 15/15 · `--sim-stress --sim-stress-low` 15/15 ·
`--test-flow` 2713/0 · `--runtime-verify` 927/0 · `--profile-sync-verify` 127/0 ·
`--verify-visuals` 0 failures · `--layout-check` 0 failures · `--voice-verify` PASSED ·
`--client-verify` 53/0 · `--audio-verify` 106 checks/0 failures · `--camera-verify` 42/0.

Counts grow as checks are added; use the summary line of your own run.

## Diagnostics

- Simulation lifecycle logging (`SIM_OPENED`, `SIM_STARTED`, `SIM_ERROR`, ...) is
  on in debug builds and with `--sim-log`.
- `--physics-debug` draws the collider overlay.
- `--perf-probe` reports real frame times (needs a window).
- The stability audit is the crash hunter: it distinguishes a harness failure
  from a process that died (no `AUDIT_RESULT` line).

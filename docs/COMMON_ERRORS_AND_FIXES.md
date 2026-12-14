# Common Errors and Fixes

What the messages this project actually prints mean, and what to do about each.
Where a problem is already known and recorded in the baseline, that is said
plainly instead of being hidden.

## Exit codes (Godot harness runs)

| Code | Meaning |
|---|---|
| `0` | The harness ran and its checks passed |
| `1` | The harness ran and at least one check failed - read its `--- failures ---` section |
| `2` | `DevTools` could not load the harness (wrong path in `HARNESSES`, or the script does not compile). This is not a test failure; it is a broken harness |
| anything else / no summary line | The process died. Treat as a crash, not a failure |

The verdict is always the harness's own summary line (`passed: N failed: M`,
`PASSED`, `AUDIT_RESULT`, `SIM_STRESS_SUMMARY`), not merely the exit code.

## Messages you can ignore (cosmetic, not failures)

**`ERROR: N RID allocations of type '...' were leaked at exit.`**
Printed by Godot while shutting down after some harnesses (e.g. `--test-flow`).
It is a cleanup diagnostic, the run still exits 0. Do not chase it during a
debugging session; only investigate if the same run also fails a check.

**`WARNING: Virtual keyboard not supported by this display server.`**
Appears in headless runs of `scenes/student_info/student_info.gd`
(`_effective_kb_lift`). Headless has no keyboard, by definition. Harmless.

**`WARNING: Detected another project.godot at res://experimental/... The folder will be ignored.`**
The vendored custom-engine source contains Godot's own GDScript test projects.
Godot finds their `project.godot`, warns, and ignores them. Expected.

**`WARNING: ... did not parse as a JSON object`** (SaveStore)
A save file on disk is corrupt or from another format. `SaveStore` recovers
from its backup when it can. To inspect: open the `user://` directory (see
[`DEBUGGING_QUICK_REFERENCE.md`](DEBUGGING_QUICK_REFERENCE.md)) and look at the
offending file. Never delete a learner's file to silence the warning - move it
aside and keep it.

**`ConceptBook.write_json() refuses to write the official concept pool ...`**
This refusal is a feature: `data/word_of_day/concepts.json` is extracted from
the curriculum document and must not be regenerated. Nothing to fix.

## Messages that mean something is actually wrong

**`DevTools: could not load harness 'res://scripts/qa/...'` (exit 2)**
The flag-to-path map in `scripts/core/dev_tools.gd` (`HARNESSES`) points at a
file that does not exist, or the harness has a parse error.
Fix: check the path exists; run
`C:\dev\godot\Godot_console.exe --headless --path . --import` and read the
parse errors; correct the file or the map entry.

**`DevTools: harness '...' does not compile` (exit 2)**
A GDScript parse error inside the harness. The import output or the harness
run lists file and line. Fix the script.

**`Failed to load resource` / `res://... does not exist` / `Invalid UID`**
A `.tscn`, `.tres` or `.gd` references a resource that was moved or deleted.
Search for the path in `scenes/` and `scripts/`; if it was renamed, update the
reference; if it was deleted, restore it from the DEV support folder
(`Z:\Projects\_physics_learning_appthisisit_dev_support\backups\`) or the original
project. Then re-import.

**`Failed to instantiate autoload` / autoload named in an error**
`project.godot` `[autoload]` lists a script that fails to compile or load.
Open the named script in `scripts/core/` (or `scripts/audio/audio_manager.gd`).
Autoload order matters: `Router` is first and later autoloads may assume it.

**`Parse Error: ... at line N`**
Read the file:line. Most often a moved constant or a renamed method. Use
`rg -n "old_name" scripts scenes` to find the stale use.

**`SCRIPT ERROR: Invalid call. Nonexistent function 'x' in 'y'`**
The receiver is not the type the caller expects - check what the scene
assigned and whether an autoload was replaced during a test.

**A layout check failure (`--layout-check`)**
The log has a `--- failures ---` section naming the scene, resolution and
control rect. Open that scene at that size:
`--measure=res://scenes/<screen>/<screen>.tscn` prints the whole control tree.

**A hit-test failure (`--input-diag`)**
The log names the control and the expected screen. Check the control's
`mouse_filter`, its position and any overlay on top of it.

**A simulation failure (`--verify-sim`)**
It prints the expected and measured value. The physics lives in the lab's own
`_simulate(delta)`; shared bodies and units are in `scripts/simulation/`.
Re-run with `--sim-log` for lifecycle detail.

## Known baseline failures (pre-existing, 2026-12-09)

These fail on an untouched checkout and are NOT caused by a structural change.
Compare against them before blaming a cleanup or a fix:

| Gate | Baseline result | Nature |
|---|---|---|
| `--input-diag` | 165 checks, 0 failures (2026-12-14) | Previously 2 failures: the harness encoded the older login flow (START reaches `concept_day` where it expected `student_info`). Updated since; a failure here is now a new regression |
| `content_source_audit` | exit 2, `DOCX not found` | The combined source DOCX is not in this checkout; when present it must be at the repo root (or `documents/client_specs/` on older layouts) |
| `localization_arity_test` | 1 failure | `scenes/sim_second/sim_second.gd` supplies 4 values to `fma_run_row` / `trials_correct`, which have 1 placeholder |
| `apk_audit_test` | 2 failures, 6 skipped | Asserts against an existing APK candidate that predates current content (`questions=150` not found) |
| `seed_artifact_audit_test` | 1 failure | The seed bank is missing session 1 rows |

If a run shows one of these plus a new failure, only the new one is yours.

## Recovery rules

- Never delete `assets/audio/**`, `data/*.json`, `cloudflare/` secret files or
  learner data to make an error go away. The APK candidates and backups are
  protected history in `Z:\Projects\_physics_learning_appthisisit_dev_support\`.
- Prefer moving a suspect file into the DEV support folder's `retired_tools/`
  over deleting it.
- Nothing in the support folder is loaded by the app.
- After any file move, re-run
  `C:\dev\godot\Godot_console.exe --headless --path . --import` and the narrowest
  harness that covers the touched subsystem.

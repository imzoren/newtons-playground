# Project Structure

Newton's Playground is one repository holding several concerns. This page is
the map; sizes are from the 2026-12 structure audit (kept in the DEV support folder, `Z:\Projects\_physics_learning_appthisisit_dev_support\reports\client_updates\`).

## Top level

| Path | What it is | Authored or generated |
|---|---|---|
| `project.godot` | Godot project (main scene, autoloads, display, rendering) | Authored - keep at root |
| `export_presets.cfg` | Android export presets incl. the DEV preset and signing settings | Authored - keep at root |
| `scenes/` | 33 `.tscn` screens (one folder per screen) + their scripts | Authored |
| `scripts/` | All GDScript, plus Python content/audit pipeline in `scripts/core/` | Authored |
| `assets/` | Audio (incl. the voice corpus), avatars, branding, fonts, theme | Authored assets |
| `data/` | Curriculum and voice JSON loaded at runtime by `ContentDB` | Authored content |
| `docs/` | Developer documentation (this folder) | Authored |
| `backend/` | Phase 3A Python backend prototype |
| `cloudflare/` | Cloudflare Worker + D1 backend (staging) |
| `tools/` | Build, gate and release scripts; `tools/tts_research/` holds the VoxCPM2 voice models the desktop runtime loads |
| `android/build/` | Godot Android build template (~1.8 GB) - required by the Gradle-based presets | Generated - gitignored |
| `reports/` | Workspace reports written by this workspace (historical client reports were moved out) | Authored |
| `documents/` | Client source material: `client_specs/` (DOCX/PPTX curriculum documents) and `design_reference/` (all-screens HTML preview) | Authored - not runtime |
| `archive/` | Retired material kept for recovery: old console logs, scratch captures, an unused legacy Node config, temporary voice index | Historical - never loaded |
| `.godot/` | Godot import cache | Generated - gitignored |

Everything that is not application source lives **outside** the project, in the
DEV support folder `Z:\Projects\_physics_learning_appthisisit_dev_support\`:
`builds/` (APK candidates v2-v15), `backups/`, `screenshots/`, `reports/`
(historical client reports), `qa_artifacts/` (audit archives and gate logs),
`historical_documents/` (client DOCX/PPTX, design reference, app reports,
engine class XML) and `engine_source/` (the forked Godot source and the
`modules/`, `platform/` fragments). `retired_tools/` holds archived scripts,
scratch captures and the legacy Node config.

## `scripts/`

| Folder | Contents |
|---|---|
| `scripts/core/` | Runtime services and autoloads (`router`, `save_store`, `profiles`, `game_state`, `attempt_store`, `learning_activity_store`, `sync_queue`, `localization`, `quality`, `secure_store`, `profile_store`, `api_client`, `dev_tools`) |
| `scripts/qa/` | QA harnesses separated out of runtime code: `verify/`, `capture/`, `probes/`, `stress/`, `audit/`, `support/` |
| `scripts/pipeline/` | The Python content/audit pipeline: `checks/` and `content/` |
| `scripts/ui/` | UI kit and theme, world/backdrop art, drawers and presenters, FBD editor, lecture presentation |
| `scripts/simulation/` | `simulation_base.gd`, rigid bodies (`lab_bus`, `lab_passenger`, `lab_cart`, `lab_spring_cart`), world/units, drawers |
| `scripts/audio/` | `audio_manager.gd`, `music_director.gd`, `sim_audio.gd`, voice runtime |
| `scripts/data/` | `content_db.gd` and content data modules |
| `scripts/quiz/` | Quiz engine |
| `scripts/voice/` | Voice corpus tooling |
| `scripts/ops/` | Live staging operations: query, cleanup, learner provisioning, pipeline verification, backup verification, dashboard branding |

## `scenes/`

One folder per screen (`splash`, `opening`, `student_login`, `student_info`, `concept_day`,
`law_select`, `session_select`, `choices`, `discussion`, `quiz`, `quiz_results`, `progress`,
`settings`, `student_profile`, `badges`, `definitions`, `practice_*`, `wrong_answers`, the
nine simulation screens `sim_*`/`physics_lab`, and `components/` for shared scene pieces).
Each folder holds the `.tscn`, its `.gd`, and a `.uid`.

## Generated vs authored

Never treat generated output as source: `.godot/`, `android/build/`,
`cloudflare/node_modules/`, `__pycache__/`, and the logs the gate runners write
are all regenerable. Historical outputs (old builds, backups, QA archives,
screenshots, client reports) are not regenerable, so they are preserved in the
DEV support folder instead of the application project.

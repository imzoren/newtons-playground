# System Dependency Map

How the pieces of Newton's Playground depend on each other, from the boot file
down to a single lab body. Use this to answer "if I change this, what else can
feel it?".

## 1. Boot chain

```
project.godot
  main_scene = res://scenes/splash/splash.tscn
  [autoload]  Router, SaveStore, Profiles, GameState, AttemptStore,
              LearningActivityStore, SyncQueue, AudioManager, Localization, DevTools
        |
        v
  splash -> opening -> student_login / student_info -> concept_day
        -> law_select -> session_select -> choices
        -> activity (terms | quiz | discussion | simulation)
        -> quiz_results / progress -> choices
```

The `Router` autoload is the only screen switcher. No scene owns the next
screen; it asks `Router.goto(...)` with route parameters.

## 2. Autoloads and their edges

| Autoload | Script | Depends on (verified) |
|---|---|---|
| `Router` | `scripts/core/router.gd` | Screens loaded by path; owns popup layer |
| `SaveStore` | `scripts/core/save_store.gd` | `user://savegame.json`, `user://settings.json` |
| `Profiles` | `scripts/core/profiles.gd` | `SaveStore`, `ProfileStore`, `ApiClient` (`api_client.gd`), `SecureStore` (`secure_store.gd`) |
| `GameState` | `scripts/core/game_state.gd` | `SaveStore` (persistence), `identity.json` |
| `AttemptStore` | `scripts/core/attempt_store.gd` | `user://attempts.json` |
| `LearningActivityStore` | `scripts/core/learning_activity_store.gd` | Per-activity completion records |
| `SyncQueue` | `scripts/core/sync_queue.gd` | `ApiClient` (`api_client.gd`), attempt records, profile credentials |
| `AudioManager` | `scripts/audio/audio_manager.gd` | `assets/audio/{music,sfx,voice}`, `MusicDirector`, `SimAudio`, `VoiceText` |
| `Localization` | `scripts/core/localization.gd` | English/Filipino tables, `data/voice_*` |
| `DevTools` | `scripts/core/dev_tools.gd` | Isolates `SaveStore`/`ProfileStore`/`GameState`, loads a QA harness from `HARNESSES` |

`ContentDB` (`scripts/data/content_db.gd`) is not an autoload: it is a global
class (`class_name ContentDB`) that maps law/session -> activities and ->
simulation scene path. The same pattern applies to the other `class_name`
helpers (`ProfileStore`, `Quality`, `LabUnits`, `SimulationBase`, the UI kit).

## 3. Screens -> shared code

| Scene family (`scenes/`) | Shared scripts it leans on |
|---|---|
| `splash`, `opening` | `scripts/ui/splash_*.gd`, `opening_drawer.gd`, `intro_*.gd` |
| `student_login`, `student_info`, `student_profile` | `scripts/core/profiles.gd`, `profile_store.gd`, `secure_store.gd`, `api_client.gd` |
| `concept_day`, `law_select`, `law_hub`, `session_select`, `choices` | `scripts/data/content_db.gd`, `scripts/ui/adventure_*.gd`, `law_island_card.gd`, `session_select_world.gd` |
| `quiz`, `quiz_results`, `wrong_answers`, `practice_*` | `scripts/quiz/quiz_engine.gd`, `scripts/ui/quiz_scene*.gd`, `question_visual*.gd` |
| `discussion`, `definitions`, `progress`, `badges`, `settings` | `scripts/ui/lecture_presentation.gd`, `cards.gd`, `popups.gd`, `theme_factory.gd` |
| `sim_*`, `physics_lab` | `scripts/simulation/` (see next section) + `scripts/ui/gameplay_shell.gd`, `adventure_hud.gd`, `stage_sketch.gd` |
| `components/` | Shared scene pieces used by several screens |

## 4. Simulation stack

```
scripts/simulation/simulation_base.gd      LabState machine, _simulate(delta),
                                           pause, completion edge, HUD hooks
   |-- lab_world.gd / lab_units.gd         world + unit conversion
   |-- lab_bus / lab_passenger / lab_cart / lab_spring_cart / lab_spring / lab_equipment
   |-- follow_camera.gd                    camera maths
   |-- *_drawer.gd                        force/inertia/reaction/scenario/playground art
   |-- physics_debug.gd                    collider overlay (--physics-debug)

scenes/sim_first, sim_second, sim_third, sim_playground, sim_lab,
        sim_motion, sim_third_six, sim_fbd, physics_lab
        each: <scene>.tscn + <scene>.gd (+ stage painters)
```

Routing from session to lab lives in `ContentDB.SIM_SCENE_BY_SESSION`
(`scripts/data/content_db.gd`). Session 6 -> `sim_third_six`, session 8 ->
`sim_fbd`, sessions 3-5 -> `sim_motion`, session 7 -> the Interaction Check in
`sim_lab`.

## 5. Data -> consumers

| Source | Consumer |
|---|---|
| `data/lessons.json`, `questions.json`, `terms.json`, `challenge_questions.json` | `ContentDB`, quiz and lecture screens |
| `data/question_visuals.json` | `QuestionVisualData`, `QuestionVisual` |
| `data/educ_overlay/*.json` | Lecture presentation and content-build pipeline |
| `data/word_of_day/concepts.json` | `ConceptBook` (extracted, never regenerated) |
| `data/voice_corpus.json`, `voice_manifest.json`, `voice_pronunciation*.json` | `Localization`, `VoiceCorpus`, QA voice harnesses |
| `assets/official/**` | Lecture images (`data/educ_overlay/lecture_images.json` points at them) |
| `assets/audio/{music,sfx,voice}` | `AudioManager`, `SimAudio`, `VoiceText` |

## 6. QA harness -> subsystem mapping

Flags are mapped in `scripts/core/dev_tools.gd`. Harnesses live in
`scripts/qa/`.

| Harness | Covers |
|---|---|
| `verify/flow_test.gd` (`--test-flow`) | Content, flow, localisation, navigation, static rules |
| `verify/runtime_verify.gd` (`--runtime-verify`) | Runtime behaviour, progression, persistence, screens, lecture nav |
| `verify/sim_verify.gd` (`--verify-sim`) | Physics labs, real solver runs |
| `verify/client_update_verify.gd` (`--client-verify`) | Client-update activities (Sessions 3-8, FBD, Interaction Check) |
| `verify/profile_sync_verify.gd` (`--profile-sync-verify`) | Profile, login/session, sync logic |
| `verify/keystore_verify.gd` (`--keystore-verify`) | Credential protection (`SecureStore`), not Android signing |
| `verify/camera_verify.gd` (`--camera-verify`) | Follow-camera maths at multiple widths |
| `verify/layout_check.gd` (`--layout-check`) | Clipping/overlap at supported resolutions |
| `verify/input_diag.gd` (`--input-diag`) | Touch targets and hit-testing |
| `verify/audio_verify.gd` (`--audio-verify`) | Simulation sound dispatch on real lab scenes |
| `verify/voice_verify.gd`, `filipino_*_verify.gd` | Voice clip coverage, Filipino narration |
| `verify/font_scale_verify.gd`, `game_ui_verify.gd`, `visual_verify.gd` | UI scale, game UI layer, visual rules |
| `stress/sim_stress.gd` (`--sim-stress`) | Interaction abuse of every sim, leaks, reopen cycles |
| `audit/stability_audit.gd` (`--audit-cell=`) | One cell per process; crash vs failure |
| `capture/*`, `probes/*`, `support/data_guard.gd` | Screenshots, measurements, data protection |

## 7. Supporting trees

| Tree | Role | Runtime? |
|---|---|---|
| `backend/` | Local Python mirror of the API (Phase 3A/3B prototype) | No - tests only |
| `cloudflare/` | Canonical Worker + D1 backend for accounts & teacher dashboard | Deployed separately |
| `scripts/pipeline/` | Content build/check pipeline (Python) | No |
| `scripts/ops/` | Live staging operations (query, cleanup, provision, verify) | No |
| `scripts/ops/` | Live staging operations (query, cleanup, provisioning, verification) | No |
| `Z:\Projects\_physics_learning_appthisisit_dev_support\` | Everything outside the app: builds, backups, screenshots, QA archives, client reports, client documents, engine source, retired tools | No |
| `modules/`, `platform/`, `experimental/custom-engine/` | Custom engine source fragments and fork | Build time |
| `tools/` | Build, gate and release scripts (`tts_research/` is the VoxCPM2 model data the desktop voice loads) | No |
| `android/` | Godot Android build template required by the Gradle-based export presets | Build time |
| `certs/` | LAN TLS certificate included by the Release preset | No |

## 8. "I changed X, so re-run Y"

| Change | Minimum re-run |
|---|---|
| A lab scene or `scripts/simulation/` | `--verify-sim`, then `--sim-stress` |
| `scripts/core/router.gd`, navigation | `--test-flow`, `--runtime-verify` |
| Profiles, login, `secure_store.gd` | `--profile-sync-verify`, `--keystore-verify`, `--runtime-verify` |
| Persistence (`save_store.gd`, stores) | `--runtime-verify` |
| `api_client.gd`, `sync_queue.gd` | `--profile-sync-verify`, then backend tests |
| `localization.gd` or voice data | `--voice-verify`, `--test-flow`, `python scripts/pipeline/checks/localization_arity_test.py` |
| UI layout of any screen | `--layout-check`, `--input-diag` |
| `content_db.gd` routes | `--test-flow`, `--client-verify` |
| A moved/renamed file | `--import`, grep for the old path, then the subsystem's harness |
| Anything at all before a release | `tools/run_all_gates.ps1` (see [`EMERGENCY_TEST_COMMANDS.md`](EMERGENCY_TEST_COMMANDS.md)) |

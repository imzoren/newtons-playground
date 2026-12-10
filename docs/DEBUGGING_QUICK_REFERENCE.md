# Debugging Quick Reference

Where to look when something breaks, and how to trace an error from a screen to
its script and dependencies. The detailed architecture is in
[`SYSTEM_ARCHITECTURE.md`](SYSTEM_ARCHITECTURE.md); the exact test commands are in
[`EMERGENCY_TEST_COMMANDS.md`](EMERGENCY_TEST_COMMANDS.md).

## The shape of the app in one paragraph

`project.godot` starts `res://scenes/splash/splash.tscn`. Ten **autoloads** are
alive for the whole run (`Router`, `SaveStore`, `Profiles`, `GameState`,
`AttemptStore`, `LearningActivityStore`, `SyncQueue`, `AudioManager`,
`Localization`, `DevTools`). The `Router` swaps one `Control` screen scene at a
time. Screens live in `scenes/<screen>/` next to their own `.gd`. Shared code
lives in `scripts/`.

## If X is broken, look here first

| Symptom | Primary place to look | Then check |
|---|---|---|
| App does not boot / black screen | `scenes/splash/splash.tscn`, `splash_loader.gd`, `scripts/core/router.gd` | Autoload errors in the console; `project.godot` `[autoload]` |
| Navigation, Back button, wrong screen | `scripts/core/router.gd` | `scripts/data/content_db.gd` routes; the screen's own `.gd` |
| Login, PIN, profile list | `scripts/core/profiles.gd`, `profile_store.gd`, `scenes/student_login/`, `scenes/student_info/`, `scenes/student_profile/` | `secure_store.gd` for credentials; `--profile-sync-verify` |
| Progress, XP, unlocks, badges | `scripts/core/game_state.gd` | `attempt_store.gd`, `learning_activity_store.gd`; `--runtime-verify` |
| A saved setting or score is lost | `scripts/core/save_store.gd` | `user://` files (see below); `--runtime-verify` |
| Quiz / results / wrong answers | `scripts/quiz/quiz_engine.gd`, `scenes/quiz/`, `scenes/quiz_results/`, `scenes/wrong_answers/` | `data/questions.json`; `--test-flow` |
| A simulation behaves wrong | the lab scene in `scenes/sim_*/` | `scripts/simulation/simulation_base.gd` + shared bodies; `--verify-sim` |
| Physics numbers look wrong | the lab's own `_simulate()` in its scene script | `scripts/simulation/lab_units.gd`, `lab_world.gd`; `--verify-sim` |
| Upload / sync / network | `scripts/core/api_client.gd`, `sync_queue.gd` | `project.godot` `config/np_api_base_url`; `--profile-sync-verify` |
| Audio or voice missing | `scripts/audio/audio_manager.gd`, `music_director.gd`, `sim_audio.gd`, `voice_text.gd` | `assets/audio/{music,sfx,voice}`; `--audio-verify`, `--voice-verify` |
| Lecture / discussion content | `scripts/ui/lecture_presentation.gd`, `scenes/discussion/`, `scenes/definitions/` | `data/lessons.json`, `data/educ_overlay/`; `--runtime-verify` |
| Text clipped, overlapping, off-screen | that screen's `.tscn`/`.gd` | `--layout-check` prints the failing control |
| A tap does nothing | the control's `.gd` handler | `--input-diag` prints the hit-test result |
| Translation key wrong / missing | `scripts/core/localization.gd` | `data/voice_manifest.json`; `--voice-verify`, `python scripts/pipeline/checks/localization_arity_test.py` |
| Android export fails | `export_presets.cfg`, `tools/build_release.ps1` | `docs/BUILD_AND_EXPORT_GUIDE.md` |
| Teacher dashboard / backend API | `cloudflare/src/` (canonical) or `backend/app/` (local mirror) | respective test suites |

## Trace an error: scene -> script -> dependency

1. **Read the console line literally.** Godot errors carry `res://` paths and a
   GDScript backtrace, for example:

   ```
   WARNING: Virtual keyboard not supported by this display server.
   GDScript backtrace (most recent call first):
       [0] _effective_kb_lift (res://scenes/student_info/student_info.gd:215)
   ```

   `[0]` is the innermost frame: open that file at that line first.

2. **A scene is a text file.** Open the `.tscn` and read its `[ext_resource]`
   lines: every script, texture and sub-scene it loads is listed by `res://`
   path. If a resource moved or was deleted, the path here is what fails.

3. **Scripts reference each other by path.** Search for the failing symbol:

   ```powershell
   # scripts/ is the only GDScript home; scenes carry their own screen scripts
   rg -n "preload\(|load\(" scripts scenes | rg "the_file_name"
   ```

   Beware dynamic paths: the project resolves some resources by format string
   (`assets/audio/voice/tl_%s.ogg`, `scenes/%s/%s.tscn`). "No static reference"
   is not proof that a file is unused.

4. **Autoloads are global singletons.** If the error mentions
   `Router`, `SaveStore`, `Profiles`, `GameState`, `AttemptStore`,
   `LearningActivityStore`, `SyncQueue`, `AudioManager`, `Localization` or
   `DevTools`, the instance lives in `project.godot` `[autoload]` and the code
   is `scripts/core/` (or `scripts/audio/` for `AudioManager`).

5. **Reproduce with the narrowest harness**, then widen:
   `--verify-sim` for one lab family, `--test-flow` for content/navigation,
   `--runtime-verify` for persistence and screens. See
   [`EMERGENCY_TEST_COMMANDS.md`](EMERGENCY_TEST_COMMANDS.md).

## Where runtime state lives (`user://`)

On Windows this is under `%APPDATA%\Godot\app_userdata\Newton's Playground\`.

| File | Owner | What it holds |
|---|---|---|
| `savegame.json` | `SaveStore` -> `GameState` | Progress, XP, unlocks, badges |
| `settings.json` | `SaveStore` | Language, quality, font size, music |
| `student_profile.json` | `ProfileStore` | Active student profile |
| profile index | `Profiles` | All students on the device + logged-in id |
| `attempts.json` | `AttemptStore` | Assessment history |
| `identity.json` | `GameState` | Device-scoped pseudonymous uid |
| credential store | `SecureStore` | Sealed student credentials |

Reset-progress deliberately keeps `identity.json` and `attempts.json`. Test
harnesses isolate these paths first (`SaveStore.begin_isolated()` and friends),
so a harness run never touches real learner data - do not "fix" isolation
warnings by deleting them.

## Simulation logging

- `--sim-log` turns on lifecycle logging in a debug build. Markers include
  `SIM_OPENED`, `SIM_STARTED`, `SIM_ERROR`, `SIM_EXITED`, `SIM_CLEANUP`,
  `SIM_INITIALIZED`.
- `--physics-debug` draws the collider overlay.
- `--sim-stress` hammers every lab's controls and prints `SIM_STRESS_SUMMARY`.

## Related documents

- [`COMMON_ERRORS_AND_FIXES.md`](COMMON_ERRORS_AND_FIXES.md) - what specific messages mean
- [`SYSTEM_DEPENDENCY_MAP.md`](SYSTEM_DEPENDENCY_MAP.md) - which module depends on which
- [`TESTING_GUIDE.md`](TESTING_GUIDE.md) - the full flag catalogue
- [`PROJECT_STRUCTURE.md`](PROJECT_STRUCTURE.md) - the directory map

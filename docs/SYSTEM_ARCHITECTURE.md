# System Architecture

High level, from the actual code. Details live in the source comments.

## App shape

A Godot 4.7.2 app on the **Compatibility** renderer, built almost entirely from
`Control` nodes. Screens are `.tscn` scenes swapped by the `Router` autoload;
there is no persistent "world" node between screens other than the autoloads.

## Boot and navigation

```
splash -> opening -> student_login (or student_info on first run)
       -> concept_day -> law_select -> session_select -> choices
       -> activity: terms | quiz | discussion | simulation
       -> results -> choices
```

- `Router` (`scripts/core/router.gd`) is the only screen switcher. It owns
  `nav_params` (the route query, e.g. `?law=second&session=3`), transitions,
  Back destinations (`PARENT_OF`, dynamic returns, origin history) and the popup
  layer.
- The login gate at boot is deliberate: a restart never silently resumes the
  previous student. Only an authenticated session goes straight to the concept.
- `ContentDB` maps law/session to activities and to the simulation scene.

## Autoloads

| Autoload | Responsibility |
|---|---|
| `Router` | Screen navigation, transitions, back stack, popups |
| `SaveStore` | `savegame.json` + `settings.json` (atomic writes, backup recovery) |
| `Profiles` | Student profile index, local credentials, logged-in session |
| `GameState` | Progress, XP, unlocks, current law/session, badges |
| `AttemptStore` | `attempts.json` - assessment history |
| `LearningActivityStore` | Per-activity completion records |
| `SyncQueue` | Offline-first upload queue of completed records |
| `AudioManager` | Music beds, SFX pool, voice/speech |
| `Localization` | English/Filipino strings and formatting |
| `DevTools` | Loads a QA harness on demand from a command-line flag |

## Content and localisation

- `data/lessons.json`, `questions.json`, `terms.json`, `challenge_questions.json`,
  `question_visuals.json`, voice manifests/corpora are the curriculum source read
  by `ContentDB` and the quiz/lecture screens.
- `Localization` holds the UI strings in both languages; the voice corpus mirrors
  the speakable ones.

## Persistence

All under `user://`:

| File | Owner | Contents |
|---|---|---|
| `savegame.json` | `SaveStore` -> `GameState` | Progress, XP, unlocks, badges |
| `settings.json` | `SaveStore` | Language, quality, font size, music |
| `student_profile.json` | `ProfileStore` | Active student's profile |
| profile index | `Profiles` | All students on the device + logged-in id |
| `attempts.json` | `AttemptStore` | Assessment history |
| `identity.json` | `GameState` | Device-scoped pseudonymous uid |

Reset-progress deliberately preserves the identity file and the attempt log.
Harnesses isolate all of these paths before running.

## Student accounts and synchronization

- A profile holds a six-digit PIN verified **locally** (credential stored sealed
  through `SecureStore`); the account can additionally be enrolled with the
  server.
- `api_client.gd` is the single network gate: address rules (`https` for remote,
  `http` only for loopback), timeouts, payload shape, and what may be logged.
  The server address comes from a debug override, the build's project setting,
  or a teacher-entered device setting - in that order.
- `sync_queue.gd` is the offline-first upload queue: an attempt is saved on the
  device first and uploaded later. States are `pending`, `syncing`, `synced`,
  `failed`, `local_only`; `syncing` is persisted before the request so an
  interrupted upload becomes `pending` again on the next launch.
- The staging API base URL is `config/np_api_base_url` in `project.godot`.

## Simulations

- `simulation_base.gd` is the contract for every lab: a `LabState` machine
  (`IDLE`, `RUNNING`, `PAUSED`, `COMPLETE`), `_simulate(delta)` on the **fixed
  physics tick**, pause by freezing bodies (never the scene tree), completion as
  an edge, and a completion reward paid once per law/session. There is no MARK
  COMPLETE button: the lab's own completion condition records the result and
  opens the completion board by itself.
- Each lab extends it (`sim_first`, `sim_second`, `sim_third`, `sim_lab`,
  `sim_playground`, `sim_motion`, `sim_fbd`, `sim_third_six`) and adds its own
  bodies, drawer and controls. `scripts/simulation/` holds the shared bodies
  (`lab_bus`, `lab_passenger`, `lab_cart`, `lab_spring_cart`), world and units.
- Sessions route to different labs (`ContentDB.SIM_SCENE_BY_SESSION`), e.g.
  session 8 is the FBD lab and session 6 the Third Law Six lab.

## QA architecture

`DevTools` maps command-line flags to harness scripts (see
[`TESTING_GUIDE.md`](TESTING_GUIDE.md)). Harnesses run inside the real tree,
isolate user data, and print their own verdict line. The stability audit runs
one cell per process so a killed process is distinguishable from a failed check.

## Backend

- `backend/` - Phase 3A local Python prototype: server-side scoring of official
  attempts, schema, tests, docs. Not deployed and not wired into the app.
- `cloudflare/` - the Worker + D1 implementation used by the account/sync
  features and the teacher dashboard (staging environment), with migrations,
  seeds and its own test suite.

# Newton's Playground

**An interactive Newton's Laws learning adventure for Grade 9 physics - simulations you can
push, pull and measure, a full set of learning activities, student accounts, and an
offline-first design so a lesson never stops because the Wi-Fi did.**

![Newton's Playground intro screen with the character](docs/images/01_splash.jpg)

**⬇ [Download Latest Pilot APK](https://github.com/imzoren/newtons-playground/releases/tag/v1.1-pilot.1)** — Newton's Playground v1.1.1, Updated Pilot Build (Build 31), Android `arm64-v8a`. Pilot APKs are distributed as GitHub Release assets only; no APK binary is committed to this repository.

Newton's Playground is a 2D educational application built with Godot 4.7.2. It covers
Newton's three laws across eight curriculum sessions, in English and Filipino, with
hands-on physics laboratories, quizzes, lectures, progress tracking and badges.

---

## Table of contents

- [Screenshots](#screenshots)
- [Educational objectives](#educational-objectives)
- [Key features](#key-features)
- [Technologies](#technologies)
- [Architecture](#architecture)
- [Project structure](#project-structure)
- [Installation and setup](#installation-and-setup)
- [Development](#development)
- [Testing](#testing)
- [Pilot APK](#pilot-apk)
- [License and attribution](#license-and-attribution)
- [Project status](#project-status)

## Screenshots

| | |
|---|---|
| ![Opening screen](docs/images/02_opening.png) Opening screen | ![Law selection](docs/images/05_lawselect.png) Choose a law |
| ![Concept of the day](docs/images/06_conceptday.png) Concept of the day | ![Activity choices](docs/images/08_choices.png) Session activities |
| ![Quiz](docs/images/11_quiz.png) Progress Check quiz | ![Quiz results](docs/images/12_quizresults.png) Results |
| ![Progress](docs/images/19_progress.png) Progress | ![Badges](docs/images/20_badges.png) Badges |
| ![First Law lab](docs/images/16_simfirst.png) First Law lab | ![Second Law lab](docs/images/17_simsecond.png) Second Law lab |
| ![Motion lab](docs/images/sim_motion_car_motion.png) Car motion (sessions 3-5) | ![Third Law tug of war](docs/images/sim_third_six_tug_of_war.png) Action and reaction |
| ![Free body diagram editor](docs/images/sim_fbd_cart_draw_forces.png) Free-body diagram editor | ![Independent FBD challenge](docs/images/sim_fbd_independent_challenge.png) Independent challenge |
| ![Interaction check](docs/images/session_7_interaction_check.png) Session 7 Interaction Check | ![Filipino quiz](docs/images/26_quiz_tagalog.png) Filipino localization |

## Educational objectives

Newton's Playground teaches the Grade 9 Newton's Laws curriculum (eight sessions) by
letting students see and cause the physics instead of only reading about it. Each session
combines a short illustrated lecture, a vocabulary set with spoken English and Filipino
pronunciation, a hands-on simulation lab, and a Progress Check quiz. The design goals are:

- **Understand, don't memorise** - change a force, mass or friction value in a lab and
  watch the motion (and the formula read-out) respond immediately.
- **Bilingual from the start** - every lesson, term and quiz exists in English and Filipino,
  with a consistent bundled teacher voice per language and fully offline narration.
- **Work without a network** - a whole class can run the app airplane-mode; progress is
  stored on the device and only ever uploads later, when a server is configured.
- **Visible progress** - XP, session levels, badges and best scores make completion and
  locks obvious to students and teachers without inventing new data.

## Key features

- **Newton's Laws curriculum** - eight sessions for Grade 9, covering inertia, `F = ma`,
  action-reaction pairs, friction, balanced forces, circular motion and free-body diagrams.
- **Nine physics simulation screens** - built on a shared lab contract
  (`simulation_base.gd`): fixed-tick simulation, pause/resume, completion tracking with a
  completion modal whose CONTINUE action advances to the next session for all three laws.
  The labs include a playground of interactive experiments, the Third Law scenarios,
  and an interactive free-body-diagram editor with an independent challenge mode.
- **Interactive controls** - forces, masses, friction and scenario selectors you can change
  and observe, with live formula read-outs.
- **Learning activities** - illustrated lectures/discussions, a glossary of terms,
  Progress Check quizzes with feedback and wrong-answer review, practice mode, and a
  word of the day.
- **Student accounts** - multiple student profiles per device, a locally verified
  six-digit PIN, and credentials kept in a protected store.
- **Progress and scores** - XP, unlocks, badges (with an interactive badge-detail view),
  per-session completion and assessment history, persisted locally. Students can edit their
  profile (name, grade, section, avatar) from Settings.
- **Offline-first** - every learning activity works with no connection. Finished attempts
  queue locally and upload later when a server is configured; nothing in the learning
  path waits for the network.
- **Local persistence** - JSON state under Godot's per-user data directory, written
  atomically with backup recovery.
- **Synchronization (optional)** - an offline-first upload queue talks to a Cloudflare
  Worker + D1 backend when a server address is configured; an empty address means the
  app does nothing network-shaped and says so.
- **Audio and voice** - music beds, synthesized sound effects, and a bundled English and
  Filipino voice corpus for narration.
- **Android support** - Android export presets (including a DEV package id), designed for
  phones in landscape.

## Technologies

| Technology | Role | Evidence |
|---|---|---|
| **Godot Engine 4.7.2** | Application engine (Compatibility renderer) | `project.godot` (`config/features`, rendering section) |
| **GDScript** | Application and simulation code | `scripts/`, `scenes/` |
| **Python 3.12+** | Content/audit pipeline and local backend prototype | `scripts/pipeline/`, `backend/` |
| **Cloudflare Workers + D1** | Canonical backend for accounts, sync and the teacher dashboard | `cloudflare/` |
| **Android SDK / JDK / Gradle** | Android export | `export_presets.cfg`, `android/` (generated locally) |
| **Node.js 22+** | Cloudflare Worker test suite | `cloudflare/package.json` |

The student app itself has **no runtime dependency on Node or Python** - it is a Godot
application.

## Architecture

### Frontend (the student app)

A single Godot 4.7.2 project. `scenes/` holds one folder per screen;
`scripts/core/` holds the autoloads every screen shares (Router navigation,
GameState/profiles, SaveStore persistence, sync queue, localisation).
Simulations sit on a shared contract in `scripts/simulation/`
(`simulation_base.gd`: fixed-tick physics, pause/resume, completion rules),
with per-lab scenes on top. UI is composed from shared kits
(`scripts/ui/`: RefKit/RefUI for the reference screens, AdventureHud plates
for the learning-hub world, Popups for modals). The boot flow is
splash -> opening -> student login/create -> Concept of the Day ->
Select Laws -> Session Select -> Choices (Vocabulary / Lecture / Simulation /
Progress Check / Challenge) -> activity. Back navigation is Router-owned;
screen history and "where Back goes" rules live in `router.gd`, not in
individual screens.

### Backend

Two implementations of the same API shape live in this repository:

- **`cloudflare/` (canonical)** - a Cloudflare Worker with a D1 (SQLite)
  database: student enrolment, teacher accounts, attempt upload/sync, and the
  teacher Admin Dashboard. Migrations under `cloudflare/migrations/`,
  Node test suite under `cloudflare/test/`.
- **`backend/` (local prototype)** - a dependency-light Python implementation
  of the same API with its own dashboard copy and an extensive pytest suite.
  It exists so the API contract can be developed and tested locally without
  Cloudflare; it is not the deployment target.

### Database

- **On device:** per-student JSON state in Godot's `user://` directory
  (profiles index, per-profile progress, settings, attempt store), written
  atomically with backup recovery. No database engine runs on the phone.
- **Server:** Cloudflare D1 (SQLite) behind the Worker - students, teachers,
  classes and learning-activity attempts. Schema evolves through numbered
  migrations in `cloudflare/migrations/` (the Python prototype mirrors them
  under `backend/schema/`).

### Offline-first behaviour and synchronization

Offline-first is a hard rule, not a fallback: every learning activity,
simulation, quiz and the full bilingual voice corpus work with no network.
Narration uses bundled OGG clips (English Kokoro `am_michael`; Filipino
QnVoice VoxCPM2 bank) - no cloud TTS, no runtime model download. When a
finished attempt is recorded it is saved locally first; if a server address
is configured (`config/np_api_base_url` or the teacher device setting), the
sync queue uploads it when connectivity allows and the results screen states
the outcome honestly (synced / waiting / failed / local-only). With no server
configured the app makes no network calls at all. Synchronization is
implemented and covered by automated tests; validating it against a school's
live deployment is part of pilot setup, not claimed here as already proven in
the field.

### Admin Dashboard

The teacher dashboard (in `cloudflare/`, mirrored in the Python prototype)
lets teachers provision student accounts, reset PINs, manage classes and
students in bulk, and view learning-activity attempts. Teacher accounts are
provisioned separately by the school/deployer - no credentials are stored in
this repository, and the dashboard is never reachable from the student app's
learning path.

## Project structure

```
newtons-playground/
|-- project.godot            Godot project (main scene, autoloads, display)
|-- export_presets.cfg       Android export presets
|-- scenes/                  One folder per screen (incl. 9 simulation labs) + shared components
|-- scripts/
|   |-- core/                Autoloads: router, save/profiles/game state, sync queue, ...
|   |-- simulation/          Shared lab contract, bodies, world and units
|   |-- ui/                  UI kit, theme, drawers, presenters, FBD editor
|   |-- audio/               Audio manager, music director, voice runtime
|   |-- data/                Content database and data modules
|   |-- quiz/                Quiz engine
|   |-- qa/                  Automated test harnesses
|   |-- pipeline/            Content build/check pipeline (Python)
|   `-- ops/                 Staging operations (Python)
|-- assets/                  Art, audio, voice corpus, branding, fonts, theme
|-- data/                    Curriculum, quiz and voice JSON loaded at runtime
|-- backend/                 Local Python prototype of the API (tests only)
|-- cloudflare/              Canonical Worker + D1 backend source and tests
|-- docs/                    Developer documentation and README screenshots
`-- tools/                   Build, gate and release scripts
```

Start reading at [`docs/PROJECT_STRUCTURE.md`](docs/PROJECT_STRUCTURE.md) and
[`docs/SYSTEM_ARCHITECTURE.md`](docs/SYSTEM_ARCHITECTURE.md).

## Installation and setup

### 1. Install Godot 4.7.2

Download Godot **4.7.2** (standard, not .NET) from <https://godotengine.org/download>.
No other engine build is used by this project.

### 2. Clone

```bash
git clone https://github.com/imzoren/newtons-playground.git
cd newtons-playground
```

### 3. Open the project

Open `project.godot` with Godot 4.7.2. The project uses the **Compatibility** renderer.

### 4. Import resources

Godot imports automatically on first open. To import from the command line:

```bash
godot --headless --path . --import
```

### 5. Run

Press **F5** in the editor, or:

```bash
godot --path .
```

The main scene is `res://scenes/splash/splash.tscn`; the boot flow is
splash -> opening -> student login (or account creation) -> concept of the day ->
select laws -> session -> activity.

### 6. Optional backend services

The app is offline-first and runs fully without a backend. To use synchronization you
need a server address - set `config/np_api_base_url` in `project.godot` or enter it as a
teacher device setting. **Never commit real credentials, tokens or a keystore.**

### 7. Export an Android build (when prerequisites are available)

Requirements: Android SDK, JDK, and a signing keystore kept **outside** the repository.
The documented DEV procedure is in
[`docs/BUILD_AND_EXPORT_GUIDE.md`](docs/BUILD_AND_EXPORT_GUIDE.md):

```powershell
powershell -ExecutionPolicy Bypass -File tools\build_release.ps1 `
  -Preset Android `
  -Output 'builds\NewtonPlayground-dev.apk'
```

The `android/` build template is generated by Godot when exporting and is not committed.

## Development

- Read [`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md) before changing anything: it lists the
  protected files and the safe rules.
- Keep `project.godot`, `export_presets.cfg`, the autoload list and the Android
  configuration consistent.
- The original audio corpus must stay byte-identical; do not replace assets.
- Do not treat "unreferenced" as "unused" - the app resolves resources dynamically.
- Debugging guides: [`docs/DEBUGGING_QUICK_REFERENCE.md`](docs/DEBUGGING_QUICK_REFERENCE.md),
  [`docs/COMMON_ERRORS_AND_FIXES.md`](docs/COMMON_ERRORS_AND_FIXES.md),
  [`docs/SYSTEM_DEPENDENCY_MAP.md`](docs/SYSTEM_DEPENDENCY_MAP.md).
- Pilot deployment status and checklist: [`docs/PILOT_READINESS.md`](docs/PILOT_READINESS.md).
- Software Engineering II project documentation (requirements, design, diagrams, evaluation): [`docs/software-engineering/README.md`](docs/software-engineering/README.md).

## Testing

All commands run from the repository root. The complete catalogue is in
[`docs/TESTING_GUIDE.md`](docs/TESTING_GUIDE.md) and
[`docs/EMERGENCY_TEST_COMMANDS.md`](docs/EMERGENCY_TEST_COMMANDS.md).

```powershell
# The main Godot harnesses
godot --headless --path . --test-flow
godot --headless --path . --runtime-verify
godot --headless --path . --verify-sim
godot --headless --path . --client-verify   # client-update labs
godot --headless --path . --profile-sync-verify
godot --headless --path . --layout-check
godot --headless --path . --input-diag

# Every gate at once
powershell -ExecutionPolicy Bypass -File tools\run_all_gates.ps1

# Python
python -m backend.tests.run_all
python scripts/pipeline/checks/apk_audit_test.py
python scripts/pipeline/checks/localization_arity_test.py

# Cloudflare Worker
cd cloudflare; npm test
```

**Current results on this tree** (Godot 4.7.2 headless, re-verified 2026-12-14):
flow 2,714 passed / 0 failed, runtime 932 / 0, simulation 354 / 0, layout
5,359 checks / 0 failures, input 165 / 0, audio 106 / 0, font 45 / 0,
vocabulary coverage 852/852 rows bundled, Filipino audio 962/962 clips.

**Known limitations** (documented in
[`docs/COMMON_ERRORS_AND_FIXES.md`](docs/COMMON_ERRORS_AND_FIXES.md) and
[`docs/PILOT_READINESS.md`](docs/PILOT_READINESS.md)): some optional pipeline
gates need files that are deliberately not in this repository (the combined
source DOCX for content parity; an existing APK candidate for the APK audit),
and a small number of older pipeline/backend presentation expectations are
recorded there as pre-existing. A new failure in the core harnesses above is
the one to investigate.

No Android device or emulator is required for any of the automated tests, and passing
them does **not** by itself constitute physical Android acceptance. Separately, the
project owner has confirmed that a DEV APK was installed and accepted on an Android
device (see [`docs/PILOT_READINESS.md`](docs/PILOT_READINESS.md)); the specific tested
APK build is not recorded in the repository.

## Pilot APK

Pilot APKs are built from this source with the Android export preset (see
[`docs/BUILD_AND_EXPORT_GUIDE.md`](docs/BUILD_AND_EXPORT_GUIDE.md)) and distributed
**separately from this repository** - no APK, keystore or signing credential is
committed here (`.gitignore` blocks them, and the preset's keystore fields ship
empty). The DEV package id is `com.nemrutagbina.newtonsplayground.dev`.

**Latest pilot APK:** [Newton's Playground v1.1.1 – Updated Pilot Build (Build 31)](https://github.com/imzoren/newtons-playground/releases/tag/v1.1-pilot.1)
(`NewtonPlayground-PILOT.apk`, 152,736,357 bytes, SHA-256
`fbf24feb068c824308ce7f9eed1aafb023f1b851f61f8c5cc6d69e8b1d99bbf1`, published as a
GitHub Release asset on tag `v1.1-pilot.1` targeting the source commit it was built
from). Physical device validation of this specific build remains pending; see
[`docs/PILOT_READINESS.md`](docs/PILOT_READINESS.md).
Before a pilot, confirm the approved build (file name + SHA-256), participating
devices, account provisioning and connectivity with the checklist in
[`docs/PILOT_READINESS.md`](docs/PILOT_READINESS.md).

## License and attribution

**No license has been declared for this repository yet.** Without a license file, the
default is all rights reserved - please ask the project owner before redistributing the
application or its assets.

Third-party assets keep their own licenses and are credited in
[`AUDIO_CREDITS.md`](AUDIO_CREDITS.md) and [`assets/ATTRIBUTIONS.md`](assets/ATTRIBUTIONS.md)
(audio, avatars, fonts, illustrations). The VoxCPM2 neural-voice model weights used by the
optional desktop voice runtime are **not** distributed with this repository.

## Project status

**Pilot Testing Ready**

Newton's Playground is a completed and validated educational application prepared
for controlled school pilot testing. Its core learning activities, interactive physics
simulations, quizzes, student accounts, progress tracking, and offline-first
functionality have undergone project validation and user-confirmed APK acceptance.

The application is ready for its controlled school pilot, subject to the school's final
deployment configuration and approval.

| Validation Area | Status |
|---|---|
| Application functionality | Validated |
| Automated regression testing | Passing, with documented pre-existing failures |
| Android APK acceptance | Confirmed by project owner |
| Controlled school pilot readiness | Ready |
| Institutional approval | Subject to school approval |
| General production release | Not claimed |

The pilot covers the tested devices and configurations; other Android versions, devices
and network conditions are not guaranteed to behave identically. Version 1.1
(client simulation update). Details and the deployment checklist are in
[`docs/PILOT_READINESS.md`](docs/PILOT_READINESS.md).

---

Made with care for Grade 9 physics. *Learn. Explore. Accelerate.*

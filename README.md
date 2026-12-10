# Newton's Playground

**An interactive Newton's Laws learning adventure for Grade 9 physics - simulations you can
push, pull and measure, a full set of learning activities, student accounts, and an
offline-first design so a lesson never stops because the Wi-Fi did.**

![Newton's Playground splash screen](docs/images/01_splash.png)

Newton's Playground is a 2D educational application built with Godot 4.7.2. It covers
Newton's three laws across eight curriculum sessions, in English and Filipino, with
hands-on physics laboratories, quizzes, lectures, progress tracking and badges.

---

## Table of contents

- [Screenshots](#screenshots)
- [Key features](#key-features)
- [Technologies](#technologies)
- [Project structure](#project-structure)
- [Installation and setup](#installation-and-setup)
- [Development](#development)
- [Testing](#testing)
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

## Key features

- **Newton's Laws curriculum** - eight sessions for Grade 9, covering inertia, `F = ma`,
  action-reaction pairs, friction, balanced forces, circular motion and free-body diagrams.
- **Nine physics simulation screens** - built on a shared lab contract
  (`simulation_base.gd`): fixed-tick simulation, pause/resume, completion tracking.
  The labs include a playground of interactive experiments, the Third Law scenarios,
  and an interactive free-body-diagram editor with an independent challenge mode.
- **Interactive controls** - forces, masses, friction and scenario selectors you can change
  and observe, with live formula read-outs.
- **Learning activities** - illustrated lectures/discussions, a glossary of terms,
  Progress Check quizzes with feedback and wrong-answer review, practice mode, and a
  word of the day.
- **Student accounts** - multiple student profiles per device, a locally verified
  six-digit PIN, and credentials kept in a protected store.
- **Progress and scores** - XP, unlocks, badges, per-session completion and assessment
  history, persisted locally.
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
git clone <this-repository-url> newtons-playground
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

**Known limitations and baseline failures** (documented in
[`docs/COMMON_ERRORS_AND_FIXES.md`](docs/COMMON_ERRORS_AND_FIXES.md)): the `--input-diag`
harness still encodes the older login flow (2 failures), the content-parity gate needs the
combined source DOCX which is not part of this repository, `localization_arity_test`
reports two placeholder mismatches in `sim_second.gd`, the APK audit and seed audit have
expectations from older content, and two backend dashboard presentation tests fail. These
are pre-existing and recorded - a new failure is the one to investigate.

No Android device or emulator is required for any of the automated tests, and passing
them does **not** by itself constitute physical Android acceptance. Separately, the
project owner has confirmed that a DEV APK was installed and accepted on an Android
device (see [`docs/PILOT_READINESS.md`](docs/PILOT_READINESS.md)); the specific tested
APK build is not recorded in the repository.

## License and attribution

**No license has been declared for this repository yet.** Without a license file, the
default is all rights reserved - please ask the project owner before redistributing the
application or its assets.

Third-party assets keep their own licenses and are credited in
[`AUDIO_CREDITS.md`](AUDIO_CREDITS.md) and [`assets/ATTRIBUTIONS.md`](assets/ATTRIBUTIONS.md)
(audio, avatars, fonts, illustrations). The VoxCPM2 neural-voice model weights used by the
optional desktop voice runtime are **not** distributed with this repository.

## Project status

**Pilot testing ready.** Newton's Playground is an educational Android application
built with Godot 4.7.2 for Grade 9 physics learning. The application has undergone
automated regression testing and user-confirmed APK acceptance testing on an Android
device. The project is ready for a controlled school pilot, subject to the pilot's
final deployment configuration and school approval.

How to read that, precisely:

| Level | Status |
|---|---|
| Development validation (desktop/headless harnesses) | Passing - see the baselines in [`docs/PILOT_READINESS.md`](docs/PILOT_READINESS.md) |
| Automated regression testing | Passing, with the documented pre-existing failures |
| User-confirmed physical APK acceptance | Confirmed by the project owner; the exact APK build and device details were not recorded |
| Controlled pilot readiness | **Yes** - pending deployment configuration and school approval |
| Full production release | **No** - not certified, not institutionally approved, not a general release |

It is not a released product: APIs, content and UI may still change, and future device,
Android-version and network conditions have not all been tested. Version 1.1
(client simulation update).

---

Made with care for Grade 9 physics. *Learn. Explore. Accelerate.*

# Development

## Environment and required tools

| Tool | Used for | Notes |
|---|---|---|
| Godot 4.7.2 (console build) | Running the app and every Godot harness | This machine: `C:\dev\godot\Godot_console.exe` |
| Python 3.12+ | Content/audit scripts, backend prototype, `scripts/core/*_test.py` | CI uses 3.12 |
| Node 22 + npm | `cloudflare/` Worker and its tests | `npm ci` inside `cloudflare/` |
| Android SDK / JDK | DEV APK builds | This machine: `C:\dev\android-sdk`; Gradle handles the rest |
| DEV release keystore | Signing builds | Lives **outside** the repository (see below) |

## Running the project

```powershell
# Windowed
C:\dev\godot\Godot_console.exe --path .

# Import assets only (what CI does before its harnesses)
C:\dev\godot\Godot_console.exe --headless --path . --import
```

The main scene is `res://scenes/splash/splash.tscn`; the boot flow is
splash → opening → student login (or account creation) → concept of the day →
select laws → session select → choices → activity. See
[`SYSTEM_ARCHITECTURE.md`](SYSTEM_ARCHITECTURE.md).

## Where state lives

The app writes to Godot's per-user data directory (`user://`): `savegame.json`,
`settings.json`, `attempts.json`, `student_profile.json`, the profile index and
`identity.json`. The Android development package is
`com.nemrutagbina.newtonsplayground.dev`.

Every test harness calls the isolation helpers (`SaveStore.begin_isolated()`,
`ProfileStore.begin_isolated()`, `GameState.begin_isolated()`), so a harness run
cannot read or damage a developer's or student's real data. `scripts/qa/support/data_guard.gd`
documents the one mechanism that protects real files during ad-hoc runs.

## Protected files and safe development rules

- **Never modify the original project** at `Z:\Projects\physics_learning_appthisisit`.
  Work only in this DEV workspace.
- Never delete or overwrite `assets/audio/**`
  (all 1,802 original OGGs must stay byte-identical), `data/*.json`, or student
  data. The APK candidates and backups are protected history in
  `Z:\Projects\_physics_learning_appthisisit_dev_support\`.
- Do not treat "unreferenced" as "unused": the code resolves resources dynamically
  (e.g. `assets/audio/voice/tl_%s.ogg`, `scenes/%s/%s.tscn`).
- Keep `project.godot`, `export_presets.cfg`, the autoload list and the Android
  configuration consistent; do not edit them for cosmetic reasons.
- Signing credentials are environment/CLI inputs, never project files. The
  keystore and password file live outside the repo; `.dev.vars`, `.teacher-secret.local`
  and database backups under `cloudflare/` are local secrets and must not be
  moved, deleted, or exposed.
- Do not run formatters or broad search-and-replace across the project.
- Do not deploy anything, and do not touch Attendance Sync.

## Where to look next

- Tests and QA commands: [`TESTING_GUIDE.md`](TESTING_GUIDE.md)
- Android builds: [`BUILD_AND_EXPORT_GUIDE.md`](BUILD_AND_EXPORT_GUIDE.md)
- Architecture: [`SYSTEM_ARCHITECTURE.md`](SYSTEM_ARCHITECTURE.md)

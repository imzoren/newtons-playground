# Build and Export Guide (Android DEV)

## Prerequisites

- Godot 4.7.2 console build (`C:\dev\godot\Godot_console.exe` on this machine).
- Android SDK/JDK (`C:\dev\android-sdk` here) - the export preset drives Gradle.
- The **DEV** release keystore, kept *outside* the repository:
  - `%USERPROFILE%\keys\newtons-playground-release.jks`
  - `%USERPROFILE%\keys\newtons-playground-release.password.txt`
  - key alias `newtons-playground`

`tools/build_release.ps1` reads the keystore and password file, exports them to
the child Godot process as `GODOT_ANDROID_KEYSTORE_RELEASE_PATH/USER/PASSWORD`,
and removes them from its own environment afterwards. **Never put credentials in
`export_presets.cfg` or any tracked file, and never print them.**

## Version policy

The DEV package is `com.nemrutagbina.newtonsplayground.dev`. Each new candidate
gets the next `version/code` in the Dev preset of `export_presets.cfg` (v15 =
30), while `version/name` stays `1.1` and the candidate number lives in the
filename - the convention every existing candidate follows. Never reuse or lower
a versionCode, and never overwrite an existing candidate.

## Build

```powershell
powershell -ExecutionPolicy Bypass -File tools\build_release.ps1 `
  -Preset Android `
  -Output 'builds\client_update_candidates\NewtonPlayground-student-accounts-dev-<YYYYMMDD>-v<NN>.apk'
```

The script fails loudly if the keystore or password file is missing, exports,
aligns and signs the APK, and prints `built: <path>`. Judge success by the
artifact plus the post-build checks below, not by the exit code alone.

## Post-build verification

```powershell
$apk = 'builds\client_update_candidates\<candidate>.apk'
$bt  = 'C:\dev\android-sdk\build-tools\36.0.0'

# Signature (v2/v3) and the DEV certificate identity
& "$bt\apksigner.bat" verify --verbose --print-certs $apk

# Package id, versionCode and versionName
& "$bt\aapt.exe" dump badging $apk | Select-String '^package:'

# Integrity, size and hash
python -c "import zipfile; z=zipfile.ZipFile(r'$apk'); print('bad entry:', z.testzip(), 'entries:', len(z.namelist()))"
(Get-Item $apk).Length
(Get-FileHash $apk -Algorithm SHA256).Hash
```

Also confirm the voice corpus is packaged (2,003 voice `.import` entries =
846 Tagalog + 1,157 English), that all earlier candidates are still preserved
(they were moved to `Z:\Projects\_physics_learning_appthisisit_dev_support\builds\client_update_candidates\`
in the 2026-12 application-only cleanup), and that the 1,802 original OGGs are
unchanged (`python scripts/...` audio check or the project's own audio verify).

## Export configuration notes

- `export_filter="all_resources"` with a long exclude list: anything new that is
  not excluded ships in the APK. Add new harnesses or large non-runtime files to
  the exclude filter deliberately.
- The Release preset includes `certs/*.crt`; the DEV preset does not.
- Presets, signing keys and production artifacts are protected: do not edit
  them for a DEV build, and never deploy or publish a candidate.

## Physical acceptance

An APK that builds and verifies has **not** been tested on Android hardware.
Installation, touch/multitouch, the system back gesture, lifecycle and
low-memory behaviour remain a separate acceptance step.

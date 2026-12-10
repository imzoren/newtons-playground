# Release signing and build instructions — Newton's Playground

**Status: the signed release must NOT be built yet.** One gate is open (the
release keystore) and two approvals are outstanding (the production D1
migration and the credential rotation). This document is the *procedure*, so
that when the approvals arrive the build is a checklist, not an adventure.

Everything here is reproducible from a clean checkout, and every step has a
check that fails loudly rather than quietly.

> **Structure note (2026-12-09).** The application-only cleanup moved
> non-application material out of the project into
> `Z:\Projects\_physics_learning_appthisisit_dev_support\` (`builds/`,
> `backups/`, `audit_reports/`, `screenshots/`, client reports and documents,
> engine source). Where this document mentions those folders, read them as
> their pre-cleanup in-project locations; new exports still write to the
> project's own `builds/` folder. The preflight below now lives under
> `scripts/pipeline/checks/`.

---

## 0. The one-command gate

```powershell
python scripts\pipeline\checks\release_preflight.py `
    --preset Android `
    --keystore "$env:USERPROFILE\keys\newtons-playground-release.jks" `
    --fingerprint <SHA256 of the release certificate>
```

The preflight **never builds**. It answers one question: if the release were
built right now, would the result be releasable?

| Gate | What it checks | State on 2026-10-21 |
|---|---|---|
| G1 | nothing that may not ship is in the tree (it walks the tree against the preset's own exclude filter, and models what Godot actually imports) | **PASS** |
| G2 | the approved curriculum is what would ship (the five content hashes) | **PASS** |
| G3 | the release preset, its exclusions, and a **new** output path | **PASS** |
| G4 | the version code is strictly greater than every shipped build (read from each APK's own manifest) | **PASS** (3 > 2) |
| G5 | a release keystore exists **outside** the repository, and the expected fingerprint is known | **PASS** (the key was created on 2026-10-21) |
| G6 | the Godot release export templates are installed, **including `android_release.apk`** | **PASS** (4.7.2.stable) |

`--keystore` and `--fingerprint` may also be supplied as the environment
variables `NP_RELEASE_KEYSTORE` and `NP_RELEASE_FINGERPRINT`. On a CI runner,
`--without-keystore` reports G5 as not-applicable rather than as closed — a CI
runner has no business holding a release credential, and the preflight says so
rather than pretending the gate is done.

### The content gate — run this too

The preflight checks that the **approved** curriculum would ship (G2). The
content audit checks that the approved curriculum is still **the source's**:

```powershell
python scripts\core\content_source_audit.py
```

It parses the authoritative DOCX directly — no converter, no third-party
parser — and compares every shipped question, option, answer letter,
explanation, solution, lesson line, glossary definition and official image with
it. It exits non-zero the moment one of them stops matching, and it is the
tool that produced `audit_reports/CONTENT_SOURCE_CHECKLIST_2026-10-21.md` and
`audit_reports/EDUC_CONTENT_APPROVALS_2026-10-21.md`. Its own tests:

```powershell
python scripts\core\content_source_audit_test.py
```

A release is not built against a tree where this fails.

### The assessment server address

The official Progress Check is authorized and recorded by a server, and the app
refuses to pretend otherwise: with no address configured, `Enrollment` reports
the assessment as unavailable rather than pointing at an address that would
silently fail on a phone. The address is therefore written into the build by a
script, not by hand:

```powershell
python scripts\core\inject_api_url.py --url https://<the deployed worker>
python scripts\core\inject_api_url.py --show   # what the build is configured with
```

The script refuses anything that is not `https`, except on loopback, where
plain HTTP never leaves the device; it leaves the rest of `project.godot`
byte-identical; and it prints the project's SHA-256 afterwards, so the build log
carries the evidence of what the shipped app was configured with. It chooses
no address of its own — there is no default and no fallback.

Its own tests: `python scripts\core\inject_api_url_test.py`.

---

## 1. The release candidate that was built (and what it proves)

A **signed release** was built on 2026-10-21 with the release key, and it
passes the package audit with **zero** violations:

```
builds\NewtonPlayground-release-20261021-v4.apk        89 MB
  sha256   1baa8cf3ab665340f4882eb3e07430f7b03b4140dc5c552e8e29302fc36d51f8
  signer   META-INF/NEWTONS-.RSA   (the release key)
  cert     29:79:C6:5E:3A:18:64:4B:03:58:17:F5:F9:7A:C5:25:13:40:19:F1:EF:6C:8C:1E:D7:BB:4D:7F:E6:0F:DF:73
  audit    PASS - 0 violations
```

Earlier the same day an **unsigned candidate** was built to prove the export
path end to end — without a keystore and without a signing-key assumption:

```
builds\NewtonPlayground-rc-unsigned-20261021.apk        230 MB
```

It is built by the `Android-unsigned-RC` preset, which is the release preset
with **signing switched off** (`package/signed=false`) and the gradle export
path (the only Android path that honours that switch; the plain APK path signs
unconditionally and fails without a release keystore).

**It is UNSIGNED, so it cannot be installed and cannot be mistaken for a
release.** Its audit result:

```
APK audit: builds\NewtonPlayground-rc-unsigned-20261021.apk
  note  545 entries
  note  debuggable=None allowBackup=False versionCode=3
  note  questions=150  challenge=280  terms=92  concepts=57  lessons=8
  note  source_images=26
  FAIL  1 violation(s):
    F006  the package carries no signature block [META-INF]
```

**One violation, and it is the expected one.** Everything else is proved by a
real package: the right package name, version code 3, not debuggable, no
backup, the whole approved curriculum, all 26 official source images, and **no
development directory, no database, no fixture, no certificate and no harness
anywhere in it**.

The 2026-10-17 package, by contrast, still fails with **147 violations**.

### The Android build template

The gradle path needs the template in the project, exactly as the editor's
*Project > Install Android Build Template* installs it:

```
android/.build_version        the template identifier (4.7.2.stable)
android/build/.gdignore       so the importer skips the directory
android/build/**              the contents of android_source.zip
```

`/android/` is already in `.gitignore`. The template came from
`%APPDATA%\Godot\export_templates\4.7.2.stable\android_source.zip`, which is
part of the installed export templates.

---

## 2. Creating the release keystore (the client's step)

The keystore is a **credential**. It is created outside the repository, it is
never committed, and its password never appears in a report, a log, a command
line that is pasted anywhere, or a chat message.

```powershell
# 1. Make the folder OUTSIDE the repository.
New-Item -ItemType Directory -Force "$env:USERPROFILE\keys"

# 2. Create the key. Godot 4 expects a PKCS#12 (.p12 / .jks) keystore.
keytool -genkeypair -v `
    -keystore "$env:USERPROFILE\keys\newtons-playground-release.jks" `
    -alias newtons-playground `
    -keyalg RSA -keysize 4096 -validity 10000

# 3. Record the CERTIFICATE fingerprint (not the key, not the password).
keytool -list -v -keystore "$env:USERPROFILE\keys\newtons-playground-release.jks" `
    -alias newtons-playground | Select-String "SHA256:"
```

**Where Godot reads it from — and where it does NOT.** This was written
wrongly once, and it cost two failed builds, so it is worth being exact.

For a **headless** export, Godot 4.7 does **not** read the release signing
settings from the editor settings. `EditorExportPlatformAndroid::_get_keystore_path()`
looks at the **preset's** `keystore/release` and then at the **environment**:

```
GODOT_ANDROID_KEYSTORE_RELEASE_PATH
GODOT_ANDROID_KEYSTORE_RELEASE_USER
GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD
```

and the environment **overrides** the preset. The editor settings
(`export/android/release_keystore` and its two siblings in
`%APPDATA%\Godot\editor_settings-4.7.tres`) are what the *editor's export
dialog* and a GUI build use; they are not consulted by the headless export.

The preset is not an option either: `export_presets.cfg` lives in the
repository, so a password there would be a password in the repository.

**So the release build takes the credential from the environment**, and
`tools/build_release.ps1` does exactly that: it reads the password from the
file outside the repository, hands it to the export process through the
environment only, and clears the environment when the export ends. The secret
never appears in a command line, in the project, or in a log.

> As of 2026-10-21 the release key exists at
> `%USERPROFILE%\keys\newtons-playground-release.jks` (alias
> `newtons-playground`, RSA 4096, SHA384withRSA, valid 10000 days), and the
> editor settings also carry its path, alias and password so the GUI export
> dialog is configured. The certificate's SHA-256 fingerprint is the public
> value the preflight and the package audit check against.

**Rules for the key**

* One key, one alias, used for every release. A new key means a new app
  identity: Android will not install the release over the builds signed with
  the old one, so every device must be re-enrolled.
* Validity 10000 days (≈ 27 years) so the key does not expire mid-classroom.
* The keystore and its password live **only** on the build machine and in the
  client's secret store. `*.keystore`, `*.jks`, `*.p12` and `*.pfx` are in
  `.gitignore`, and `certs/*` is already excluded from the package.
* The **fingerprint** is safe to publish: it is in every public certificate.
  The **password** is not, and never goes into a report.

---

## 3. The build (only after G1–G6 all pass)

```powershell
# 0. The gate. It must print "Every gate is closed."
python scripts\core\release_preflight.py --preset Android `
    --keystore "$env:USERPROFILE\keys\newtons-playground-release.jks" `
    --fingerprint <SHA256>

# 1. The output path. The preset already points at
#    builds/NewtonPlayground-release-20261021.apk - a path that does not
#    exist yet, so no shipped package can be overwritten. A second release
#    needs a new name; the preflight refuses an output path that exists.

# 2. Build. The script refuses to overwrite an existing package, hands the
#    signing credential to the export through its environment only, and clears
#    that environment afterwards. The export does NOT deploy, and it does not
#    touch the Worker or D1.
powershell -ExecutionPolicy Bypass -File tools\build_release.ps1 `
    -Output "Z:\Projects\physics_learning_appV2\builds\NewtonPlayground-release-20261021.apk"

# 3. Audit the result. This is the gate that says "this package is safe to
#    distribute". The flag is --expect-signer-fingerprint, and it accepts the
#    colon-separated form that keytool and Android print.
python scripts\core\apk_audit.py `
    "builds\NewtonPlayground-release-20261021.apk" `
    --expect-signer-fingerprint <SHA256> --min-version-code 3

# 4. The audit output goes into the release log, with the fingerprint. Never
#    with the password.
```

**What the build must never do**

* overwrite an existing APK — the preflight refuses an output path that exists;
* be signed with the debug key — the audit rejects it (F006);
* declare `android:debuggable="true"` — the audit rejects it (F007);
* declare `android:allowBackup="true"` — the audit rejects it (F008);
* carry a database, a dump, a keystore, a private key, a `.local.json`, a
  fixture, a source backup, a nested APK, the source document or a
  development harness — the audit rejects each of those (F001–F004, F009);
* be deployed anywhere by the build step itself. **Deployment is a separate,
  separately-approved action.**

---

## 4. The package audit — what it checks

`scripts/core/apk_audit.py` reads the APK's binary `AndroidManifest.xml`
directly (no `aapt` needed) and fails closed. Its own suite is
`scripts/core/apk_audit_test.py` — **32 tests, 0 failures** on 2026-10-21.

| Rule | What it refuses |
|---|---|
| F001 | a development directory in the package (`backend/`, `cloudflare/`, `certs/`, `tools/`, `doc/`, `node_modules/`) |
| F002 | a development path fragment (`/test/`, `/tests/`, `/fixtures/`, `/__pycache__/`) |
| F003 | a secret, key, database, backup, nested package or the source document (`.keystore`, `.jks`, `.p12`, `.pem`, `.key`, `.db`, `.sqlite`, `.dump`, `.env`, `.local.json`, `.bak`, `.dbak`, `.apk`, `.docx`) |
| F004 | a fixture, seed, mock, dummy or snapshot artefact |
| F005 | the wrong amount of curriculum (150 questions, 280 challenge items, 92 terms, 57 concepts, 8 lessons) |
| F006 | the debug key, an unexpected key, or an unreadable certificate |
| F007 | `android:debuggable="true"`, or a manifest that cannot be parsed |
| F008 | `android:allowBackup="true"` |
| F009 | a development harness in the package |
| F010 | a version code that has not moved |
| R001…R006 | missing curriculum, missing source images, wrong counts |

**One rule was wrong and has been fixed.** R002 looked for
`assets/official/source_images/*.jpg` — a path **no Godot export has ever
produced**: the project's own `assets/` folder is nested under the package's
`assets/`, and an imported image ships as its *imported* form. So the rule
reported "0 of 26" for a package that carried all twenty-six — a false
failure that hid the rule's real job. It now requires the `.import` reference
**and** the imported texture it points at, which is a stronger check than the
one it replaces.

---

## 5. The exclusions, and why each one is there

Every preset excludes `backend/*`, `cloudflare/*`, `tools/*` and `doc/*`; the
two official presets and the release candidate also exclude `certs/*`. The
LAN-dev preset keeps `certs/*.crt` because that build needs the development
TLS bundle to talk to the LAN server — it is a developer build and is never
distributed.

Excluded on 2026-10-21:

| Excluded | Why |
|---|---|
| `scripts/core/e2e_verify.gd` | a development harness |
| `scripts/core/phase2_verify.gd` | a development harness |
| `scripts/core/selfjoin_verify.gd` | a development harness |
| `scripts/core/sync_verify.gd` | a development harness |
| `scripts/core/*.py` | the packaging and localisation development tools |
| `*.bak`, `*.dbak` | a backup of a source file — the 213 KB stale copy of `runtime_verify.gd` was shipping in the tree |

`backend/`, `cloudflare/` and `doc/` also carry a `.gdignore` file so the
importer never sees them. `certs/` deliberately does **not**: a `.gdignore`
there would break the LAN-dev export.

**What Godot actually packages** was measured, not assumed: the 2026-10-17
package carried `assets/cloudflare/node_modules/**/package.json` and
`assets/cloudflare/.e2e-fixtures.local.json` — both `.json`, both imported by
Godot — and it carried **no** `.md`, **no** `.apk` and **no** `.docx`, because
Godot does not import those. The preflight models that rule exactly.

---

## 6. What still has to happen before the release is real

1. **The release keystore** (section 2) — the client's step, and the only open
   preflight gate.
2. **The production D1 migration and seed** — the production database still
   holds the old 60-question content. It needs an approved migration and seed
   of the official bank, then the Cloudflare suite and a read-only live check.
3. **The credential rotation** — the PINs and device credentials exposed by
   the 2026-10-17 package must be rotated and the exposed devices revoked
   (`audit_reports/SECURITY_CONTAINMENT_PLAN_2026-10-20.md`).
4. **The device acceptance run** — `doc/physical-device-acceptance.md` has
   never been executed. A package that passes every automated gate has still
   never been tapped on a real handset.
5. **The curriculum rulings** that change the shipped content (the 18
   answer-key conflicts, the 115 generated explanations) must land **before**
   the build, not after: a build is a snapshot of the content, and rebuilding
   means a new signed package and a new device roll-out.

---

## 7. The roll-out order (for the record)

```
preflight  →  build (new dated path)  →  package audit  →  install on the
pilot devices  →  the 9-step device acceptance  →  the ~100-learner rehearsal
→  the classroom roll-out
```

Nothing in this document deploys anything. The build produces a file; the
deployment is a separate, explicit, approved action.

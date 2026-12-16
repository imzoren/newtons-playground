# Pilot Readiness

**Status: Pilot Testing Ready** - the owner has confirmed APK acceptance on an Android
device; controlled pilot deployment is subject to the school's configuration and approval.

Status of Newton's Playground for a controlled school pilot. This document is a
statement of verified capability and of what is still the pilot's responsibility -
it is not a production certification.

## A. Project overview

| | |
|---|---|
| Project | **Newton's Playground** |
| Purpose | Grade 9 physics education: Newton's three laws taught through interactive simulations, lectures, quizzes and progress tracking |
| Target learners | **Grade 9** students (English and Filipino) |
| Platform | **Android** (the Godot application also runs on desktop for development) |
| Engine | **Godot 4.7.2** (Compatibility renderer) |
| Application version | **1.1** (`config/version` in `project.godot`) |
| Android package (DEV build) | `com.nemrutagbina.newtonsplayground.dev` |

## B. Pilot readiness status

**The project owner has confirmed that the Android APK was installed, tested and accepted
on a physical Android device, and considers the application ready for pilot testing.**
This is user-confirmed acceptance, recorded here as such.

**The exact tested APK is not identifiable from the repository records.** The APK
candidates are kept outside the repository in the DEV support folder; the most recent one
is `NewtonPlayground-student-accounts-dev-20261209-v15.apk` (versionCode 30, versionName
1.1, package `com.nemrutagbina.newtonsplayground.dev`, SHA-256
`CB24F3BC53A9BC0C2458B01E7F6D8632F40E980FEAB138392EBDF4FD13B39B54`, signed by
`CN=Newton's Playground, OU=Release, O=Newton's Playground, C=PH`). It is the newest
candidate, **but it is not hereby declared the tested build** - no record ties a device
test to a specific file. If the pilot needs an exact build pinned, the owner must identify
it.

What is and is not established:

| Claim | Evidence |
|---|---|
| Automated regression suite passes (with documented exceptions) | Repository harnesses - see section D |
| An APK was accepted on a physical Android device | **User-confirmed**; device model, Android version and test duration are not documented |
| Specific APK build tested | **Not recorded** |
| School/institution approval | **Not established** |
| Production readiness | **Not claimed** |

**Latest published pilot APK:** Newton's Playground v1.1.1 – Updated Pilot Build
(Build 31) is published as a GitHub Release asset on
[`v1.1-pilot.1`](https://github.com/imzoren/newtons-playground/releases/tag/v1.1-pilot.1)
(`NewtonPlayground-PILOT.apk`, 152,736,357 bytes, SHA-256
`fbf24feb068c824308ce7f9eed1aafb023f1b851f61f8c5cc6d69e8b1d99bbf1`, versionName 1.1 /
versionCode 31, `arm64-v8a`, same signing certificate as the previous pilot APK).
This supersedes the Build 30 APK previously attached to the `v1.1-pilot` release
(that asset has been removed; the old release and tag are preserved and now point
here). The APK itself stays out of the repository. Physical Android validation of
this specific build is still pending — acceptance claims above refer to the
earlier owner-reported device test.

## C. Functional areas

Implemented in the application and covered by automated harnesses (physical-test depth is
not individually documented - see the caveat above):

| Area | State |
|---|---|
| Student account creation and login | Implemented: profiles, locally verified 6-digit PIN, protected credential store, optional server enrolment |
| Student profiles | Implemented: multiple students per device, profile index, picker |
| Physics lessons | Implemented: 8 sessions of Newton's Laws content, English/Filipino |
| Newton's Laws simulations | Implemented: 9 lab screens (playground, first/second/third law, sessions 3-5 motion, session 6 action-reaction, session 7 Interaction Check, session 8 FBD) |
| Learning activities and quizzes | Implemented: lectures/discussion, definitions, Progress Check, practice mode, wrong-answer review, word of the day |
| Student progress and scores | Implemented: XP, unlocks, badges, per-session completion, attempt history |
| Local persistence | Implemented: atomic JSON writes under `user://` with backup recovery |
| Offline-first behaviour | Implemented: the whole learning path works with no connection |
| Background synchronization | Implemented: offline-first upload queue, active only when a server address is configured |
| Audio and voice | Implemented: music beds, synthesized SFX, bundled English/Filipino voice corpus |
| Settings and navigation | Implemented: language, quality, font size, music; Router-owned navigation |

## D. Validation evidence

The established regression baselines (Godot 4.7.2, desktop/headless harnesses).
Core rows were re-verified on the current tree on 2026-12-14; the remaining
rows are the 2026-12-09/10 recordings:

| Harness | Result |
|---|---|
| Flow (`--test-flow`) | **2714 passed, 0 failed** (2026-12-14) |
| Simulation physics (`--verify-sim`) | **354 passed, 0 failed** (2026-12-14) |
| Layout (`--layout-check`) | **5359 checks, 0 failures** (2026-12-14) |
| Runtime (`--runtime-verify`) | **932 passed, 0 failed** (2026-12-14) |
| Input diagnostics (`--input-diag`) | **165 checks, 0 failures** (2026-12-14; previously 2 failures against the older login flow) |
| Audio (`--audio-verify`) | **106 passed, 0 failures** (2026-12-14) |
| Vocabulary coverage (`--vocab-voice-probe`, `--filipino-audio-verify`) | **852/852 rows bundled; 962/962 Filipino clips** (2026-12-14) |
| Client update (`--client-verify`) | **53 passed, 0 failed** (2026-12-09/10 recording) |
| Profile synchronization (`--profile-sync-verify`) | **127 passed, 0 failed** (2026-12-09/10 recording) |
| Camera (`--camera-verify`) | **42 passed, 0 failed** (2026-12-09/10 recording) |
| Credential protection (`--keystore-verify`) | **59 passed, 0 failed** (2026-12-09/10 recording) |
| Simulation stress (`--sim-stress`) | **15 passed, 0 failures** (2026-12-09/10 recording) |

**Known pre-existing failures** (documented in `docs/COMMON_ERRORS_AND_FIXES.md`; they
predate and are unrelated to the 2026-12 cleanups):
- Content parity (`content_source_audit`): exit 2 - the combined source DOCX is not part
  of this repository, so the gate cannot run.
- Localization arity: **1 failure** - two placeholder mismatches in `sim_second.gd`.
- APK audit: **2 failures**, 6 skipped - assertions against an older APK candidate.
- Seed artifact audit: **1 failure** - the seed bank is missing session 1 rows.
- Backend dashboard tests: **2 failures** (`test_37`, `test_45`) - dashboard markup
  expectations.

None of these is a pilot blocker by itself, but they are open and must be understood
before a production release.

## E. Pilot limitations

Pilot readiness is **not** an unrestricted production release. Known limitations:

- **School deployment configuration** - server address, device enrolment and deployment
  choices are the pilot's, not the repository's.
- **Backend credentials and service availability** - synchronization needs a reachable
  server and correct credentials; the app works offline without them.
- **Network availability** - classroom connectivity determines whether uploads happen
  during the pilot; records stay queued locally until then.
- **Device and Android-version coverage** - one acceptance was reported; other devices and
  Android versions are untested.
- **Teacher/admin access** - dashboard accounts must be provisioned separately.
- **Data protection and student consent** - the school is responsible for consent,
  retention and privacy procedures; the app stores data locally per device and uploads
  only when configured.
- **Remaining automated failures** - listed in section D.

## F. Pilot deployment checklist

- [ ] Confirm the approved APK (record its file name and SHA-256)
- [ ] Confirm participating Android devices (model, Android version)
- [ ] Confirm student account provisioning
- [ ] Confirm teacher/admin access to the dashboard
- [ ] Confirm backend connectivity if synchronization is enabled
- [ ] Verify offline learning on each device
- [ ] Verify score persistence across an app restart
- [ ] Verify synchronization when connectivity returns
- [ ] Confirm data privacy procedures and consent
- [ ] Collect teacher and student feedback
- [ ] Record and classify pilot issues (blocker / major / minor)

## G. Acceptance and sign-off

| Role | Name | Signature | Date |
|---|---|---|---|
| Project representative | | | |
| Instructor / adviser | | | |
| Pilot coordinator | | | |

**Final pilot approval:** ____________________

*No names, signatures or approval dates are filled in here: they are not established.*

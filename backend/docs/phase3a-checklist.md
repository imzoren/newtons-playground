# Phase 3A completion checklist

> Historical record: this is the Phase 3A acceptance list as it stood when 3A
> finished. The rows below marked "Phase 3B" have since been built — see
> `phase3b-dependencies.md` for what shipped and what deliberately did not. The
> Phase 3A tests (1–18) are unchanged and still pass.

## Verified done, with evidence

| # | Acceptance criterion | Evidence |
|---|---|---|
| 1 | The local prototype starts using documented commands | `powershell -ExecutionPolicy Bypass -File backend\run_local.ps1` completes end to end |
| 2 | The schema can be created and rolled back in an isolated database | `python -m backend.tools init_db` applies 001, 002 (003 skipped, Postgres-only); `down_db` rolls both back; re-`init_db` re-applies |
| 3 | A valid attempt is independently scored and stored | test 1 — server-computed 10/10, 100, perfect |
| 4 | An identical retry returns `duplicate` and creates zero rows | test 9 |
| 5 | A conflicting reuse of an attempt id returns a conflict and preserves the original | test 10, including the stored row compared before and after |
| 6 | A tampered score is rejected | test 3, including `pct`, `total`, `perfect` and `correct` |
| 7 | Invalid sessions and invalid question sets are rejected | tests 4 and 7 |
| 8 | A mixed batch returns correct per-record outcomes | test 12, and a real 5-record batch through the route path |
| 9 | Server receipt time is independent of client time | test 13, including ordering against inverted, equal and absent clocks |
| 10 | Automated tests pass and are reproducible | **122 passed, 0 failed, 0 skipped**, twice |
| 11 | No student app files, permissions, APKs, accounts, databases or billing changed | hashes compared before and after — see the report |

## Verified source facts

- The bank holds **60 questions across six sessions** — 1, 2, 3, 4, 6, 7 — exactly
  ten each. Sessions **5 and 8** are empty.
- Session→law mapping is read from `ContentDB.SESSIONS` and **test 6 fails if the
  backend's copy drifts** from `scripts/data/content_db.gd`.
- **6** (`third` law) is noted because the original brief listed it under the
  Second Law. The source is authoritative; the brief was wrong.

## Not done, deliberately

| Item | Why |
|---|---|
| Deployment of any kind | Out of scope. Loopback only. |
| Real authentication / authorisation | **Done in 3B for teachers.** `auth_dev.py` is still a labelled stub for *students* — the device credential is optional. |
| Row-level security | Migration 003 is written and documented, no-op on SQLite. Its tables now exist, but it has **never run against a real Postgres**. |
| Enrollment, class codes, student PINs | **Done in 3B.** |
| Teacher login and dashboard routes | Login **done** in 3B. The dashboard remains Phase 3E. |
| Student-app networking | Phase 3D. No import permission, no HTTP, no sync in the Godot project. |
| Supabase account, project or billing | Not created, not enabled, not verified. See `supabase-vs-selfhosted.md`. |
| Android durability, interrupted writes, low storage | Not testable without hardware. Remains a Phase 2 open risk. |

## Known limitations carried forward

1. The answer key is in the APK. Server-side verification is authoritative for
   integrity, not against a determined user. See `security-limitations.md`.
2. `correct` is a client assertion until per-question answers are scored against
   a bank the client cannot alter — Phase 3A does exactly that, but the key
   still ships with the app.
3. ~~Identity is a pseudonymous uid with no class binding. No enrollment exists.~~
   Resolved in 3B — but only for *teachers*. A student still asserts
   `X-Dev-Student-UID`, and the device credential that binds an installation to a
   roster record is optional rather than mandatory.
4. SQLite is not a production database for concurrent writes. The schema and the
   transaction rules port; the engine does not.
5. New in 3B: a teacher-visible name now exists in the roster. That is the first
   personal data this system stores, and no retention or erasure policy exists
   for it yet.

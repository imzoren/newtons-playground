# Phase 3B backend prototype

A **local-only** prototype covering two things:

- **Phase 3A** — official assessment attempts are verified on the server from
  their answers, rather than trusting the client's score.
- **Phase 3B** — teacher accounts, class management, student rosters, and
  class-code + PIN enrollment with server-side identity linking.

It is not a deployed service, not fully authenticated, and not connected to the
student app. Read
[`docs/security-limitations.md`](docs/security-limitations.md) before assuming
anything about what it guarantees — in particular, `X-Dev-Student-UID` is still a
development stub, and Phase 3B did not change that.

## Canonical backend

The deployed canonical implementation is the **Cloudflare** backend
(`cloudflare/`). This Python backend is a local mirror kept for the core
student workflow: it implements registration (`POST /v1/students/register`,
open/class-free, plus class enrollment), identity (device credentials and
server-assigned student uids), `POST /v1/attempts:record` (credential-only
official attempt ingestion with server-side rescoring), scoring/verification,
and the dashboard directory/results/profile/summary reads — including
open-registration students — to match the Cloudflare contracts.

**Not implemented in Python** (Cloudflare-only; do not expect parity here):
learning-activity ingestion and reads, CSV export, the attempt-detail
endpoint, enroll/join (`/v1/enroll/join`), assessments/enter
(`/v1/assessments/enter`), and the attempt enrichment columns
(`activity_type`, `attempt_number`, `completion_status`, `xp_earned`).

## Run it

```powershell
cd Z:\Projects\physics_learning_appV2
powershell -ExecutionPolicy Bypass -File backend\run_local.ps1
```

That checks the runtime, creates an isolated database, applies the migrations,
**rolls them back to prove the down-migrations work**, re-applies them, seeds the
bank from the app's own verified `data/questions.json`, and runs the suite.

Individual steps:

```powershell
python -m backend.tools init_db      # apply migrations
python -m backend.tools down_db       # roll them back
python -m backend.tools seed_db       # load the bank
python -m backend.tools reset_db      # all three, in order
python -m backend.tools check_db      # print what is in the database
python -m backend.tests.run_all       # the automated suite
python -m backend.app                 # serve on 127.0.0.1:8765
```

No dependencies are installed. Everything runs on the Python 3.11+ standard
library.

## Requirements

- Python 3.11 or newer. Verified on 3.13.
- Nothing else. `pip` is never invoked.

## Isolated data

- The working database is `backend/tmp/phase3a.db`, disposable by design.
- Override it with `NP_DB_PATH` before starting the process.
- The bank source is `NP_BANK_SOURCE`, defaulting to `data/questions.json`,
  which is **read-only** to this prototype.
- Every test uses its own fresh database under `backend/tmp/test/`.
- Tests 22 and 23 run a real server on port 0 with `NP_DB_PATH` pointed at a
  fresh temp directory, so they never touch the working database or collide with
  a development server you may already have running.
- Nothing here touches the Godot `user://` directory. Test 18 asserts it.

## Layout

```
backend/
  run_local.ps1          the one-command setup
  tools.py               init / down / seed / reset / check
  app/                   the prototype itself
    dashboard.py         teacher-scoped reads for the web dashboard
    static/dashboard/    the dashboard itself (no build step, no dependency)
  schema/                001-002, 004-007 applied; 003 is Postgres-only
  seed/synthetic/        synthetic test banks, clearly labelled as such
  tests/                 35 suites, 426 checks
  docs/                  architecture, api, portability, security, roadmap
```

## The teacher dashboard

Served from this same origin, so there is one server, one origin and one bearer
token - no CORS, and nothing to get wrong about a token crossing origins.

```powershell
$env:NP_DB_PATH = "$env:TEMP\dashboard.db"
python -m backend.tools init_db
python -m backend.tools seed_db
python -m backend.app
```

Then open **<http://127.0.0.1:8765/>**.

Register a teacher through the sign-in screen's sibling route, or seed one:

```powershell
Invoke-RestMethod -Uri http://127.0.0.1:8765/v1/teacher/register -Method Post `
  -ContentType application/json -Body '{"email":"you@example.edu",` +
  '"display_name":"You","password":"a-long-enough-password"}'
```

Seven real pages: login, home (counts from the database, never invented), class
list, class detail (roster + classroom sessions), official results, class
leaderboard, and the per-class bundle that feeds the detail page.

No framework, no build step, no bundler, no `node_modules` - the same
dependency-free constraint the rest of this backend is written under. It is
vanilla HTML/CSS/JS served straight from `app/static/dashboard/`.

### The endpoints it added

```
GET  /                                     the dashboard shell
GET  /static/{path}                        its assets, traversal-checked
GET  /v1/dashboard/summary                 home-screen counts
GET  /v1/classes/{id}/detail               class + roster + windows + results
GET  /v1/classes/{id}/results              official attempts, newest first
GET  /v1/classes/{id}/results/leaderboard  per-student totals
```

All five require a teacher session and are scoped by walking
`classes.teacher_id` down to the attempt. None of them accepts an attempt id, a
student id or a roster id from the caller, so there is nothing to enumerate.
Naming another teacher's class returns the same 404 a nonexistent class does.

## The endpoints

```
POST /v1/attempts:batch                 RETIRED -> 410. Accepted unbound attempts.
POST /v1/attempts:sync                  X-Device-Credential: <credential> REQUIRED
POST /v1/attempts:submit                X-Device-Credential + assessment grant REQUIRED

POST /v1/teacher/register               open self-registration (development only)
POST /v1/teacher/login                  -> bearer token
POST /v1/teacher/logout                 Authorization: Bearer <token>

GET  POST        /v1/classes
GET  PATCH       /v1/classes/{id}
GET  POST        /v1/classes/{id}/roster
PATCH DELETE     /v1/classes/{id}/roster/{roster_id}
POST             /v1/classes/{id}/roster/{roster_id}/release-device
POST             /v1/classes/{id}/roster/{roster_id}/reissue-pin

GET  POST        /v1/classes/{id}/classroom-sessions
GET  PATCH DELETE /v1/classes/{id}/classroom-sessions/{sid}
POST             /v1/classes/{id}/classroom-sessions/{sid}/rotate-pin

POST /v1/enroll/link                    class_code + roster_ref + PIN
POST /v1/assessments/authorize          device credential + classroom PIN -> grant
GET  /v1/healthz
```

See [`docs/api.md`](docs/api.md) for the full contract with synthetic examples,
and [`docs/classroom-sessions.md`](docs/classroom-sessions.md) for the PIN and
grant lifecycles. In short: submit the answers and get the score computed for
you; a teacher owns their classes and nothing else; enrollment binds an
installation to exactly one roster record, refusing every failure with the same
answer; the queued route refuses any attempt without a live device credential;
and the official route additionally requires a teacher-authorized, single-use
grant.

**A shared classroom PIN is not proof of attendance.** See
[`docs/security-limitations.md`](docs/security-limitations.md).

See [`docs/sync.md`](docs/sync.md) for the offline queue design, the four sync
states, and how an installation recovers its identity after a reinstall.

## Session and law structure

Verified against `scripts/data/content_db.gd`:

| Session | Law | Questions |
|---|---|---|
| 1 | first | 10 |
| 2 | first | 10 |
| 3 | second | 10 |
| 4 | second | 10 |
| 5 | second | **0 — always refused** |
| 6 | **third** | 10 |
| 7 | **third** | 10 |
| 8 | third | **0 — always refused** |

Test 6 fails if the backend's copy of this table ever drifts from the app's.

## Identity, in one table

| Identifier | Scope | Chosen by | Meaning |
|---|---|---|---|
| `student_uid` | one attempt | the app | Phase 3A development pseudonym, **unchanged** |
| `device_uid` | one installation | the app | A claim, never a proof. Never used to join records |
| `student_id` | one roster record | **the server** | Resolved from the device credential, not from a request field |

Two devices reporting the same `device_uid` are never merged. Attribution runs
only through enrollment.

## Where this stops

Phase 3C stops here. The queue and the ingestion route are built and tested.
**Not done:** automatic sync scheduling (nothing calls `sync_now()` yet), a sync
status UI, an enrolment screen, Android networking (`permissions/internet` is
still `false` and no APK was rebuilt), the teacher dashboard, the results read
side, RLS on a live Postgres instance, an audit log of teacher reads, and all
privacy/retention work — which is blocked on the school, not on the code.

See [`docs/phase3b-dependencies.md`](docs/phase3b-dependencies.md) for what 3B
built and decided, [`docs/sync.md`](docs/sync.md) for the sync design, and
[`docs/phase3c-dependencies.md`](docs/phase3c-dependencies.md) for the ordered
list of what stands in the way.

## The Godot side

The device-side queue lives in the app, not here:
`scripts/core/sync_queue.gd` (the queue) and `scripts/core/attempt_store.gd`
(the durable log it reads). Its harness is a separate command:

```powershell
godot --path . --headless --sync-verify        # Phase 3C queue, 52 checks
godot --path . --headless --runtime-verify     # Phase 2 persistence, 539 checks
```

No APK was rebuilt, no Android permission was added, and no real student data was
collected.

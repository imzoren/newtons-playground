# Architecture — Phase 3A, 3B and 3C

**Phase 3A** answers one question: **can an official assessment attempt be
verified on the server, from the answers themselves, rather than trusting the
client's score?**

**Phase 3B** answers the next one: **can a teacher be identified, own a class,
and see which roster records the attempts belong to — without trusting the
device's claim about who it is?**

**Phase 3C** answers: **can an attempt taken with no connection reach that server
exactly once, without ever being lost and without ever being marked done on
trust?**

It is a local prototype, not a service. Nothing here is deployed.

## Data flow

```
   Android student app                 (Phase 3A: unchanged, offline-only)
   ───────────────────────────────────────────────────────────────────────
   learner taps answers
        │
        ▼
   quiz_engine._answer_current(index)     shuffled display index
        │
        ▼
   attempt written to user://attempts.json   ← the ONLY official record today
        │
        ▼
   (Phase 3D would queue it for upload)      existing syc_status = "pending"
        │
        ▼
   ┌───────────────────────────────────────────────────────────────────────┐
   │  Phase 3A backend  (this prototype, local only, 127.0.0.1:8765)       │
   │                                                                       │
   │  POST /v1/attempts:batch                                              │
   │    1. parse and structurally validate            payload.py           │
   │    2. compute the semantic hash                 semantic.py            │
   │    3. is this attempt_id already stored?         store.py              │
   │         same hash  → duplicate   (no second row, ever)                 │
   │         diff hash  → 409 ATTEMPT_ID_CONFLICT  (original untouched)     │
   │    4. verify the answers against the bank       verify.py              │
   │         - session/law mapping must match                             │
   │         - exactly the ten approved questions, no more, no fewer      │
   │         - every choice a legal option index                          │
   │         - recompute correct / total / pct / perfect                  │
   │         - any client claim that disagrees → rejected                 │
   │    5. insert attempt + answers in ONE transaction  store.py            │
   │         UNIQUE(attempt_id) + BEGIN IMMEDIATE                          │
   │         server stamps server_received_at itself                       │
   └───────────────────────────────────────────────────────────────────────┘
        │
        ▼
SQLite database (isolated, disposable; portable schema for Postgres)
         │
         ▼
    (Phase 3E teacher dashboard reads it — class-scoped, RLS-enforced)
```

## Phase 3B: identity and enrollment

```
    ┌───────────────────────────────────────────────────────────────────────┐
    │  Teacher (browser, Phase 3C)                                          │
    │                                                                       │
    │  POST /v1/teacher/register   → PBKDF2(password), one-time result       │
    │  POST /v1/teacher/login      → 256-bit token, stored as SHA-256       │
    │  Authorization: Bearer <token> on every class/roster route            │
    │                                                                       │
    │  POST /v1/classes                    → class_code (public identifier)│
    │  POST /v1/classes/{id}/roster        → roster_ref + PIN, shown ONCE   │
    │  GET/PATCH/DELETE /v1/classes/{id}/...                               │
    │      every query re-checks teacher_id — in the route AND the SQL       │
    └───────────────────────────────────────────────────────────────────────┘
         │
         ▼
    ┌───────────────────────────────────────────────────────────────────────┐
    │  Student device (Godot app — NOT yet networked; Phase 3C)             │
    │                                                                       │
    │  POST /v1/enroll/link   class_code + roster_ref + PIN + device_uid    │
    │      → student_id created ONCE, device bound, credential returned     │
    │      → every failure is one answer: 403 ENROLLMENT_REFUSED            │
    │                                                                       │
    │  POST /v1/attempts:batch                                              │
    │      X-Dev-Student-UID: <uid>          (still a stub — Phase 3A)      │
    │      X-Device-Credential: <credential>  (optional; adds attribution)  │
    │      → student_id resolved SERVER-SIDE from the credential            │
    └───────────────────────────────────────────────────────────────────────┘
```

## The three identifiers

They are deliberately separate, and this is the central design decision of 3B:

| | Scope | Who chooses it | Notes |
|---|---|---|---|
| `student_uid` | one attempt | the app | Phase 3A. **Unchanged**, kept as-is |
| `device_uid` | one installation | the app | A claim, not a proof. Never used to join records |
| `student_id` | one roster record | **the server** | Resolved from the device credential, never from a request field |

Two consequences follow, and both are enforced in code:

- **A bound device cannot name another student.** A `device_uid` or
  `student_uid` that disagrees with the binding is rejected
  (`IDENTITY_MISMATCH`), and `student_id` is taken from the binding regardless of
  what the request said.
- **Matching device identifiers never merge two students.** `student_uid` and
  `device_uid` are the *client's* identifiers, so they are attacker-controllable.
  Attribution runs only through enrollment. A client that copies another
  installation's identity file inherits nothing.

## Why the order matters

Step 3 runs **before** step 4 on purpose. An attempt id that is already in the
store is someone writing an official record again, and that is worth saying
whether or not the new payload would have passed validation. Checking the
conflict only afterwards would let a malformed retry masquerade as an ordinary
rejection instead of a conflict — which is exactly the distinction the
idempotency key exists to make.

## Components

| Module | Responsibility |
|---|---|
| `app/config.py` | Paths, limits, version labels. No secrets. |
| `app/db.py` | Connections, pragmas, transactions, migration up/down. |
| `app/structure.py` | The session→law table. Duplicated from the app's GDScript **and continuously checked by test 6**. |
| `app/semantic.py` | Canonical payload and its hash — the idempotency rule. |
| `app/verify.py` | Answer-set validation and independent score computation. |
| `app/payload.py` | Request parsing and structural validation. |
| `app/store.py` | The durable sink: conflict resolution and the insert transaction. |
| `app/records.py` | Response envelopes and the 200/207/422/409 convention. |
| `app/errors.py` | Stable error codes and their HTTP mapping. |
| `app/auth_dev.py` | The development-only identity stub. Not authentication. |
| `app/seed.py` | Loads the bank from `data/questions.json`. Read-only. |
| `app/server.py` | stdlib HTTP server. Loopback by default. |
| `app/identity.py` | **3B.** PBKDF2 hashing, token generation, PIN and code formats. The only path to a credential. |
| `app/directory.py` | **3B.** Teachers, sessions, classes, roster, enrollment. Every query carries `teacher_id`. |
| `app/logging.py` | **3B.** Request logging restricted to an allow-list of fields. |
| `app/sync.py` | **3C.** Queued ingestion. Requires a live credential; resolves `student_id` from it. |

## Phase 3C: the offline queue

The device side lives in the app (`scripts/core/sync_queue.gd` and
`scripts/core/attempt_store.gd`); the server side is one route.

```
  quiz run ends ──> AttemptStore.record(...)          synchronous, local, offline
                        │
                        ├── local_status = "saved"     is the RECORD on this device?
                        └── sync_status  = "pending"  does the SERVER have it?
                        │
                        ▼
                 user://attempts.json                durable, atomic, .bak recoverable
                        │
              launch ──> recover_interrupted()       stale `syncing` -> `pending`
                        │
                        ▼
                SyncQueue.sync_now()
                        │  syncing written BEFORE the request leaves
                        ▼
        POST /v1/attempts:sync     X-Device-Credential: <credential>
                        │
        ┌───────────────┴───────────────┐
        │ credential dead / absent     │ live
        ▼                               ▼
   401 ENROLLMENT_REQUIRED      stored / duplicate ──> synced
   (refused; stays queued)       rejected (permanent) ─> failed
                                 rejected (transient) ─> pending
                                 not mentioned        ─> pending
```

Two rules make retry safe, and both live on the server:

1. `attempt_id` is the client's stable idempotency key, so a retry after a lost
   response resolves to `duplicate` and returns the **original**
   `server_received_at`.
2. `student_id` is resolved from the credential, never read from the request.

`apply_response` is deliberately a pure function of `(ids, status, body)` so the
whole state machine — including a response lost after the server committed, which
a real socket cannot be made to reproduce — is testable without a network.

## The transaction rule

An attempt and its answers are written in one `BEGIN IMMEDIATE` transaction. A
locked database, an integrity error, or any other exception unwinds both. There
is no code path that leaves a score without its evidence.

Migration files are applied statement-by-statement, **not** with
`executescript`, which commits as a side effect and would quietly defeat the
transaction guarantee.

## Ownership is checked twice, on purpose

A class-management request is authorised in **two** independent places:

1. the router resolves the teacher from the session token, and
2. every `directory.py` method takes `teacher_id` and filters on it in the SQL.

There is no `get_class_for_admin`. The second check is the one that matters,
because the failure mode it prevents is the natural one: a new query added later
that reads a class by id and forgets the teacher. Checked only at the route, that
would pass every existing test and leak a roster.

On Postgres, migration 003's RLS policies are a **third** layer. SQLite has no
row-level security, so migration 003 is skipped there — which means the prototype
has two layers, not three, and is correspondingly less safe than a real
deployment.

## One-active-device, enforced by the database

A roster entry can hold at most one live installation. This is enforced twice as
well: in `Directory.enroll`, and by a partial unique index
(`ux_devices_one_active_per_student`) on `devices`. The index exists because a
service-layer check alone is a check on one code path.

The reason it matters: an official assessment must never silently transfer to a
new device. A second installation presenting valid credentials is **refused**, and
the existing binding is left untouched. Recovery is a teacher action
(`release-device`), never an automatic move.

## What Phase 3A / 3B / 3C are not

- Not deployed. It binds to loopback and opens no port by default.
- Not a real student authentication on the batch route. `X-Dev-Student-UID` is
  still a trusted header; the **sync** route does require a live credential, but
  the older route still does not, and that must be closed before deployment.
- Not connected to the student app on a device. Nothing in the Godot project
  changed except the queue, no Android permission was added, and no APK was
  rebuilt. `SyncQueue` performs no network I/O in any shipped build.
- Not using real student data. Every test uses synthetic records on
  `example.invalid`.
- Not a proof of durability on Android. That remains unverified on hardware.
- Not a teacher dashboard, results read side, or any production deployment.
  Those are later phases.

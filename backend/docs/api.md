# API contract — Phase 3A and 3B

Phase 3A implements one endpoint. Phase 3B adds teacher authentication, class
management, the roster, and class-code + PIN enrollment. Everything below is
implemented unless marked **[PROPOSED]**.

| Route | Session | Phase |
|---|---|---|
| `GET /v1/healthz` | none | 3A |
| `POST /v1/attempts:batch` | — | **410 RETIRED in Phase 1** |
| `POST /v1/attempts:sync` | **live device credential required** | 3C |
| `POST /v1/attempts:submit` | **device credential + assessment grant** | 1 |
| `POST /v1/assessments/authorize` | **live device credential required** | 1 |
| `POST /v1/teacher/register` | none | 3B |
| `POST /v1/teacher/login` | none | 3B |
| `POST /v1/teacher/logout` | bearer | 3B |
| `GET`/`POST /v1/classes` | bearer | 3B |
| `GET`/`PATCH /v1/classes/{id}` | bearer | 3B |
| `GET`/`POST /v1/classes/{id}/roster` | bearer | 3B |
| `PATCH`/`DELETE /v1/classes/{id}/roster/{rid}` | bearer | 3B |
| `POST /v1/classes/{id}/roster/{rid}/release-device` | bearer | 3B |
| `POST /v1/classes/{id}/roster/{rid}/reissue-pin` | bearer | 3B |
| `GET`/`POST /v1/classes/{id}/classroom-sessions` | bearer | 1 |
| `GET`/`PATCH`/`DELETE /v1/classes/{id}/classroom-sessions/{sid}` | bearer | 1 |
| `POST /v1/classes/{id}/classroom-sessions/{sid}/rotate-pin` | bearer | 1 |
| `POST /v1/enroll/link` | none | 3B |

All examples below are **synthetic**. `example.invalid` is a reserved TLD that
cannot resolve, and no real learner's name, PIN or identifier appears anywhere in
this repository.

## `POST /v1/attempts:batch`

### Authentication — development only

Send `X-Dev-Student-UID: <uid>`.

> **This is not authentication.** It is a header the server trusts completely.
> It exists so the prototype can be exercised end to end. Anyone who can reach
> the server can claim any identity. It is **unsuitable for deployment**, and it
> is one of the reasons the server binds to loopback only. See
> `security-limitations.md`.

A device that has enrolled may ADDITIONALLY send
`X-Device-Credential: <credential>`. When present, the server resolves which
roster record the installation is bound to and stamps `student_id` on the attempt.
The credential changes attribution only — it never grants the right to score an
attempt, which is always recomputed from the answers.

## Request

```json
{
  "attempts": [
    {
      "attempt_id": "a1b2c3d4e5f6a7b8c9d0e1f2:s1:1760000000000:0f1e2d3c4b5a6978",
      "session": 1,
      "law_id": "first",
      "app_version": "1.1",
      "device_uid": "9f8e7d6c5b4a39281706f5e4d3c2b1a09",
      "client_taken_at_ms": 1760000000000,
      "answers": [
        { "qid": "s1q1", "choice": 1 },
        { "qid": "s1q2", "choice": 0 }
      ],
      "claims": { "correct": 9, "total": 10, "pct": 90, "perfect": 0 }
    }
  ]
}
```

| Field | Required | Meaning |
|---|---|---|
| `attempt_id` | yes | The client's stable idempotency key. `<uid>:s<session>:<ms>:<16 hex>` |
| `session` | yes | 1–8. **5 and 8 carry no questions and are always refused.** |
| `law_id` | yes | `first` / `second` / `third`, and it must own the session |
| `answers` | yes | Exactly ten, one per question in that session |
| `answers[].qid` | yes | A question id from the bank, e.g. `s1q1` |
| `answers[].choice` | yes | **Zero-based index into the question's ORIGINAL option array** |
| `app_version` | no | Diagnostic only |
| `device_uid` | no | Attribution metadata. Not part of the semantic hash |
| `client_taken_at_ms` | no | UNTRUSTED. Stored, never used to order |
| `claims` | no | The client's own figures. Compared, never trusted |

> **`choice` is the original bank index, not a display position.** The app
> shuffles options on screen (Fisher–Yates, stable per question id). Submitting
> a display position would be meaningless to a server that never saw the
> shuffle. Submitting the option's original index keeps the payload
> language-independent too, since Tagalog and English option arrays are the same
> length.

A batch holds at most **50** attempts.

## Response conventions

| Status | Meaning |
|---|---|
| `200` | Every attempt stored, or was a duplicate |
| `207` | **Mixed** — at least one stored/duplicate and at least one rejected |
| `422` | Nothing stored; every attempt was rejected |
| `409` | The whole request is refused: an `attempt_id` conflicts |
| `400` / `413` | The body could not be understood / is too large |
| `401` | No development identity supplied |

Mixed batches use 207 rather than forcing a single status, because 200 would lie
about a rejected record and 422 would lie about a stored one.

## Response

```json
{
  "received": 2,
  "stored": 1,
  "duplicates": 1,
  "rejected": 0,
  "results": [
    {
      "attempt_id": "…s1:1760000000000:0f1e…",
      "status": "stored",
      "server_received_at": "2026-10-11T10:01:23.425Z"
    },
    {
      "attempt_id": "…s2:1760000000001:9a8b…",
      "status": "duplicate",
      "server_received_at": "2026-10-11T10:01:23.425Z"
    }
  ]
}
```

Rejected record:

```json
{
  "attempt_id": "…",
  "status": "rejected",
  "code": "SESSION_NOT_ASSESSABLE",
  "detail": "session 5 has no approved questions"
}
```

## Error codes

| Code | Status | When |
|---|---|---|
| `MALFORMED_JSON` | 400 | The body is not JSON |
| `NOT_AN_OBJECT` | 400 | The body is not a JSON object |
| `BODY_TOO_LARGE` | 413 | Over 256 KB |
| `BATCH_TOO_LARGE` | 422 | Over 50 attempts |
| `EMPTY_BATCH` | 422 | `attempts: []` |
| `MISSING_FIELD` | 422 | A required field is absent or the wrong shape |
| `INVALID_ATTEMPT_ID` | 422 | Missing, empty or over-long id |
| `SESSION_NOT_ASSESSABLE` | 422 | Session 5 or 8, or a bank session that is not ten questions |
| `UNKNOWN_SESSION` | 422 | Outside 1–8 |
| `LAW_MISMATCH` | 422 | The law does not own that session |
| `QUESTION_SET_INCOMPLETE` | 422 | A required question is missing |
| `QUESTION_ID_DUPLICATE` | 422 | The same question answer twice |
| `QUESTION_ID_UNKNOWN` | 422 | A question not in that session's bank |
| `QUESTION_ID_EXTRA` | 422 | Defensive: more answers than the approved set |
| `ANSWER_VALUE_INVALID` | 422 | Not an integer, or outside the question's option range |
| `CLAIMS_DISAGREE` | 422 | A client claim differs from the recomputed value |
| `PRACTICE_PAYLOAD` | 422 | Practice-shaped request |
| `UNKNOWN_BANK_VERSION` | 422 | The version label is not loaded |
| `ATTEMPT_ID_CONFLICT` | **409** | The id is already stored with a different payload |
| `NO_DEV_IDENTITY` | 401 | Missing `X-Dev-Student-UID` |
| `IDENTITY_MISMATCH` | 422 (per record) | A bound device reported a `device_uid`/`student_uid` that is not its own |
| `DEVICE_NOT_BOUND` | 403 | `X-Device-Credential` is unknown or the device was released |

## Idempotency

- **Same `attempt_id`, same semantic hash** → `duplicate`, zero new rows.
- **Same `attempt_id`, different semantic hash** → `409 ATTEMPT_ID_CONFLICT`.
  The stored row is left exactly as it is. An official record is never rewritten.
- **Concurrent identical submissions** → at most one row. `UNIQUE(attempt_id)`
  plus `BEGIN IMMEDIATE`.

The semantic payload is `{session, law_id, assessment_version, answers, claims}`,
with answers sorted by question id.

**Excluded from the hash, with justification:**
- `client_taken_at_ms` — the learner's clock is explicitly not authoritative;
  including it would manufacture a conflict out of clock drift.
- `app_version`, `device_uid` — diagnostic and attribution metadata, not content.

**Included:** the client's own claims. If a client's reported figures change
between two submissions of one id, that difference is surfaced as a conflict
rather than hidden behind "duplicate".

## Not implemented in Phase 3A

Enrolment, teacher login, status-checking endpoints, class summaries, student
detail, CSV export, and any networking in the student app. See
`phase3b-dependencies.md`.

---

# Phase 3C — `POST /v1/attempts:sync`

The route a queued device syncs through.

## Why it is a separate route, not a flag

`/v1/attempts:batch` is Phase 3A's contract and is **unchanged**: it accepts an
unbound request attributed to whatever `student_uid` the caller claims, because
Phase 3A had no identity to check against and its tests depend on that.

`/v1/attempts:sync` is the Phase 3C contract, and the difference is the point:

> An attempt ingested here **must** arrive with a live device credential.

An unbound request is **refused**, not downgraded to a weaker guarantee. A
silently-unattributed official record is worse than one that waits in the
learner's queue until they enrol — and a queue that quietly accepted unbound
writes would make `student_id` decorative.

## Authentication

```
X-Device-Credential: <credential from POST /v1/enroll/link>
X-Dev-Student-UID:   <uid>          (still the Phase 3A development pseudonym)
```

`student_id` is resolved **server-side** from the credential. A body field named
`student_id` is ignored entirely, and a per-record `student_uid` that disagrees
with the header is a per-record rejection.

A credential whose device has been **released** by a teacher is refused too
(`is_active = 1`), so a queue that was already populated cannot spend a revoked
credential later.

## Request

```json
{ "attempts": [
    { "attempt_id": "tst-sync-a1",
      "session": 1,
      "law_id": "first",
      "app_version": "1.1",
      "client_taken_at_ms": 1760000000000,
      "student_uid": "tst-dev-uid-0000000000000001",
      "answers": [
        { "qid": "s1q1", "choice": 1 },
        { "qid": "s1q2", "choice": 0 }
      ] }
] }
```

`choice` is the **ORIGINAL bank index**, never a shuffled display position. The
device shuffles each question's options for display and the server has never
seen that shuffle, so a display position would be scored against the wrong key —
recorded as a confidently wrong answer rather than rejected.

## Response

Identical in shape to the batch route, plus one field:

```json
{ "received": 2, "stored": 1, "duplicates": 0, "rejected": 1,
  "acknowledged": 1,
  "results": [
    { "attempt_id": "tst-sync-a1", "status": "stored",
      "server_received_at": "2026-10-12T09:00:00.000Z" },
    { "attempt_id": "tst-sync-a2", "status": "rejected",
      "code": "SESSION_NOT_ASSESSABLE",
      "detail": "session 5 has no approved questions" }
  ] }
```

`acknowledged` is `stored + duplicates`: the number of ids the server has
confirmed. **A client must never infer it from the status code** — 207 is a
mixed batch and 200 covers a whole-batch duplicate, so neither identifies which
ids are safe to forget.

`duplicate` counts as acknowledged. It is the answer to "is my attempt in the
store?", and yes it is — which is exactly what makes a retry converge.

## Retry safety

A client cannot distinguish "the server committed and the reply was lost" from
"the request never arrived". Retry is therefore the normal path, and it is safe
because `attempt_id` is the client's stable idempotency key:

| Situation | Result |
|---|---|
| First submission | `stored` |
| Retry, identical payload | `duplicate`, **the ORIGINAL `server_received_at`** |
| Same id, different payload | `409 ATTEMPT_ID_CONFLICT`, stored row untouched |
| Concurrent retries | At most one row (`UNIQUE(attempt_id)` + `BEGIN IMMEDIATE`) |

Returning the **original** receipt time is what keeps server time
authoritative: a retry does not become a new event, so how flaky a learner's
connection was cannot reorder their history.

## Partial batches

One bad record never discards the others. A batch where nine store and one is
refused answers `207`, `acknowledged: 9`, and the client marks exactly those
nine. A record the response does not mention at all is **not** acknowledged —
silence is not confirmation.

## Error codes

| Code | Status | When |
|---|---|---|
| `ENROLLMENT_REQUIRED` | 401 | No credential, unknown credential, or a released device. **The whole request is refused** |
| `IDENTITY_MISMATCH` | 422 per record | A `device_uid` that is not the bound one, or a `student_uid` disagreeing with the header |
| everything else | as in Phase 3A/3B | Per record, inside the batch |

Practice-shaped payloads are refused per record with `PRACTICE_PAYLOAD`, as on
the batch route.

---

# Phase 3B — teachers, classes, roster, enrollment

## Development-only boundaries

Read this before treating any of the below as production authentication. The full
list is in `security-limitations.md`; the short version:

| Component | Status | Production still requires |
|---|---|---|
| Password hashing | **Real** (PBKDF2-HMAC-SHA256, per-secret salt) | Replace with argon2id/bcrypt — PBKDF2 is not memory-hard |
| Session token | **Real** (256-bit random, stored only as SHA-256, expiring, revocable) | Refresh-token rotation; a shared signing key or a real IdP |
| `POST /v1/teacher/register` | **Development only** — open self-registration | Closed provisioning by a school administrator, or SSO |
| `X-Dev-Student-UID` | **Development only** — a trusted header, still not authentication | A device credential as the only identity |
| Transport | Loopback only, plain HTTP | TLS everywhere |
| Rate limiting | In-process counters | Shared store, per-IP and per-device limits |

## Teacher registration

### `POST /v1/teacher/register`

```json
{ "email": "teacher@example.invalid",
  "display_name": "Ms Reyes",
  "password": "a-sufficiently-long-password" }
```

`201`:

```json
{ "teacher": { "id": 1, "email": "teacher@example.invalid",
               "display_name": "Ms Reyes",
               "created_at": "2026-10-11T10:00:00.000Z" } }
```

The password hash is never returned, and no session is issued — registration and
login are deliberately separate. A duplicate address answers `409 TEACHER_TAKEN`,
whose detail does not confirm that the address exists.

### `POST /v1/teacher/login`

```json
{ "email": "teacher@example.invalid", "password": "a-sufficiently-long-password" }
```

`200`:

```json
{ "access_token": "<43-char base64url token>",
  "expires_at": "2026-10-11T18:00:00.000Z",
  "teacher_id": 1,
  "teacher": { "id": 1, "email": "teacher@example.invalid", "…": "…" } }
```

Send it as `Authorization: Bearer <access_token>`.

| Code | Status | When |
|---|---|---|
| `BAD_CREDENTIALS` | 401 | Wrong password, unknown address, or a disabled account |
| `LOGIN_LOCKED` | 429 | 5 failures within the lockout window (default 15 min) |
| `INVALID_EMAIL` | 422 | No `@` |
| `WEAK_PASSWORD` | 422 | Under 12 or over 128 characters |

An unknown address and a wrong password return the **same** code, status and
detail. So does a disabled account — that check runs only after the password is
known good, so it cannot be used to probe which accounts exist.

After `LOGIN_LOCKOUT_ATTEMPTS` failures the account locks. The lockout is
deliberately checked **before** the password is examined, so a locked account and
a wrong password are indistinguishable to the caller.

### `POST /v1/teacher/logout`

Bearer required. `200 {"revoked": true}`. Revocation takes effect immediately.

## Classes

### `POST /v1/classes`

```json
{ "display_name": "9-Zinnia" }
```

`201`:

```json
{ "class": { "id": 1, "class_code": "CLS-K7M2QD",
              "display_name": "9-Zinnia", "enrollment_status": "open",
              "is_archived": 0, "created_at": "2026-10-11T10:02:00.000Z" } }
```

The **class code is a public identifier, not a credential.** A teacher writes it
on the board. Enrolling also requires the roster reference and the PIN, and link
attempts are rate-limited per roster entry.

### `GET /v1/classes`

Returns only the caller's own, unarchived classes, with a `roster_size`.

### `GET /v1/classes/{id}` · `PATCH /v1/classes/{id}`

`PATCH` accepts any subset of `display_name`, `enrollment_status`
(`open`/`closed`), `is_archived`.

Archiving never deletes a class: attempts reference the roster it held, and a
record that cannot be re-earned must not disappear because a teacher tidied up.

**Ownership is enforced on every one of these.** A class belonging to another
teacher answers `404 NOT_FOUND` — not `403`. A 403 would confirm the class exists
and turn the endpoint into an oracle for enumerating class ids. Test 23 asserts
that "someone else's class" and "a class that does not exist" answer *byte for
byte identically*.

## Roster

### `POST /v1/classes/{id}/roster`

```json
{ "display_name": "Ana Reyes" }
```

`201`:

```json
{ "roster_entry": { "id": 1, "roster_ref": "R-4417", "display_name": "Ana Reyes",
                    "link_blocked": 0, "created_at": "…",
                    "pin": "7391826450",
                    "class_code": "CLS-K7M2QD" } }
```

**The PIN is shown exactly once, here.** It is stored as PBKDF2-HMAC-SHA256 and
is unrecoverable afterwards — not by the server, and not by the teacher. A
teacher who loses it reissues.

`display_name` is a **roster fact**: something the teacher typed. It is never
derived from `savegame.json`, and the student's locally stored name is never
uploaded by this prototype.

### `GET /v1/classes/{id}/roster`

Lists entries with `link_attempts`, `link_blocked`, `student_id` and
`active_device_count`. It does **not** return the PIN.

### `PATCH` / `DELETE /v1/classes/{id}/roster/{roster_id}`

`PATCH` renames the entry, and updates the linked student's name to match.

`DELETE` sets `students.roster_id` to `NULL` rather than cascading. The student
record and every attempt they made survive: what is removed is the teacher's
record of who this is, not the learner's history.

### `POST /v1/classes/{id}/roster/{roster_id}/reissue-pin`

`201 {"pin": "…", "refreshed": true, "roster_ref": "R-4417"}`. Issues a new PIN
**and** clears any link block, in one transaction.

### `POST /v1/classes/{id}/roster/{roster_id}/release-device`

`200 {"released": 1, "roster_ref": "R-4417"}`. Deactivates the live device but
does **not** delete the student — this is the documented recovery path for a
reinstall (see below).

## Enrollment

### `POST /v1/enroll/link`

The only route a student device calls, and the only one that requires no session.

```json
{ "class_code": "CLS-K7M2QD",
  "roster_ref": "R-4417",
  "pin": "7391826450",
  "device_uid": "9f8e7d6c5b4a39281706f5e4d3c2b1a09",
  "app_version": "1.1" }
```

`200`:

```json
{ "credential": "<opaque device credential>",
  "teacher_id": 1, "class_id": 1, "class_code": "CLS-K7M2QD",
  "student_id": 1, "roster_ref": "R-4417" }
```

The credential is stored only as a SHA-256 digest, so a database leak yields no
usable device credentials. The PIN is never returned and never logged.

**Every failure is one answer.** Unknown class, unknown roster reference, wrong
PIN, blocked entry, closed enrollment, and "already held by another device" all
return `403 ENROLLMENT_REFUSED` with an identical detail. So do missing or empty
fields. A response that distinguished them would let a caller walk a roster by
error message.

**What a credential cannot do.** An enrollment credential binds an installation to
*one* roster record and cannot silently move it:

| Situation | Result |
|---|---|
| Valid, entry has no live device | Bound. The `student_id` is created once and reused forever after |
| Valid, entry already held by a live **different** device | **Refused.** The existing binding is untouched |
| Valid, the **same** device re-presents them | Idempotent — this is an app restart, not a takeover |
| Valid, the device was teacher-released | Bound to the **same** `student_id` as before |

`LINK_LOCKOUT_ATTEMPTS` (default 5) bad PINs block that roster entry until a
teacher reissues it. The counter is per entry, so guessing is bounded and a
teacher has a remedy.

### Reinstall and cleared app data — the recovery contract

This is the decision `phase3b-dependencies.md` left open, and it is now made:

- A reinstall or an app-data clear **destroys the device credential** and the
  device's own `device_uid`. Nothing on the device can recover it.
- The learner, or the teacher, re-enrolls with the **same class code, roster
  reference and PIN**. No backup code exists, and none is issued.
- If the old device is still recorded as live, the new install is **refused**.
  That is intentional: it is what stops one learner's official history silently
  transferring to whoever now holds the device. A teacher resolves it with
  `release-device`, which frees the entry without touching the history.
- After release, the new installation is bound to the **same `student_id`**, so
  earlier attempts remain the learner's own.

**Known limitation.** Because a PIN is reusable, anyone who learns a learner's PIN
*and* their roster reference can enroll after a release. That is accepted for a
classroom prototype with a teacher in the room; a production build should pair
this with the one-time backup code or an IdP issued per learner. See
`security-limitations.md`.

## Identity model

Three identifiers that never collapse into one another:

| Identifier | Scope | Source | Meaning |
|---|---|---|---|
| `student_uid` | attempt | client header | The Phase 3A **development** pseudonym, retained unchanged |
| `device_uid` | installation | client field | Which install this was. Unique per installation |
| `student_id` | roster record | **server, from the device credential** | The durable, roster-linked identity attempts are attributed to |

`student_id` is never read from a request body. A bound installation that reports
a `device_uid` or `student_uid` that is not its own gets `IDENTITY_MISMATCH` and
nothing is written.

The link is: `roster_entries` → `students` → `devices`. One roster entry holds at
most one **live** device, enforced by a partial unique index
(`ux_devices_one_active_per_student`) as well as by the service.

**Identical `device_uid` values are not merged.** Two students whose devices
happen to report the same installation identifier stay two students, because
`student_uid` and `device_uid` are never used to join records. Attempts are
attributed only through the enrollment binding.

## Phase 3B error codes

| Code | Status | When |
|---|---|---|
| `NOT_AUTHENTICATED` | 401 | No, malformed, revoked, or unrecognised session |
| `SESSION_EXPIRED` | 401 | The session passed `expires_at` |
| `BAD_CREDENTIALS` | 401 | Wrong password / unknown address / disabled |
| `LOGIN_LOCKED` | 429 | Too many failed logins |
| `TEACHER_TAKEN` | 409 | That email address is already registered |
| `INVALID_EMAIL` / `WEAK_PASSWORD` | 422 | Registration validation |
| `NOT_FOUND` | 404 | No such class, roster entry, or route — **including another teacher's** |
| `INVALID_STATUS` | 422 | `enrollment_status` other than `open`/`closed` |
| `ENROLLMENT_REFUSED` | 403 | **Every** enrollment failure, without distinction |
| `DEVICE_NOT_BOUND` | 403 | Unknown or released device credential |
| `IDENTITY_MISMATCH` | 422 per record | A bound device named identifiers that are not its own |

## Not implemented in Phase 3B

Synchronization from the student app, the teacher dashboard, the results read
side, CSV export, audit logging of teacher reads, refresh-token rotation, RLS on
a Postgres deployment, and anything Android. See `phase3c-dependencies.md`.

---

# Phase 3C — not implemented

The queue and the ingestion route exist. These do not:

- **An enrolment screen.** The device credential is currently provisioned
  out of band; a learner cannot enter a class code, roster reference and PIN
  from the app yet.
- **Android networking.** `permissions/internet` is still `false` and no APK was
  rebuilt. `SyncQueue` performs no network I/O in any shipped build.
- **A sync status UI.** States are queryable (`AttemptStore.sync_state_counts`,
  `SyncQueue.status_line`) but nothing renders them for a learner.
- **Automatic sync scheduling.** `sync_now()` is called by nothing but the test
  harness.
- **Teacher results, dashboard, deployment.** Unchanged from Phase 3B.

---

# Phase 1 - classroom assessment sessions and protected ingestion

Teacher-managed assessment **windows**, a **PIN** that authorizes one, a
single-use **grant** issued against that PIN, and the one official-attempt
route that requires it. The lifecycle reasoning is in `classroom-sessions.md`.

## Route summary

| Route | Session | Phase |
|---|---|---|
| `GET`/`POST /v1/classes/{id}/classroom-sessions` | bearer | 1 |
| `GET`/`PATCH`/`DELETE /v1/classes/{id}/classroom-sessions/{sid}` | bearer | 1 |
| `POST /v1/classes/{id}/classroom-sessions/{sid}/rotate-pin` | bearer | 1 |
| `POST /v1/assessments/authorize` | **device credential** | 1 |
| `POST /v1/attempts:submit` | **device credential + grant** | 1 |
| `POST /v1/attempts:batch` | none | **410 RETIRED** |

Teacher routes require `Authorization: Bearer <token>`. Student routes require
`X-Device-Credential: <credential>` **and** `X-Dev-Student-UID: <uid>` (the
latter remains the pseudonymous handle recorded on the attempt; it decides
nothing).

All examples are synthetic. No real learner, PIN or identifier appears here.

## `POST /v1/classes/{class_id}/classroom-sessions`

Opens a window and mints its PIN. `201`:

```json
{
  "classroom_session": {
    "id": 7,
    "class_id": 3,
    "label": "Period 3 - Tuesday",
    "assessment_version": "v1-verified",
    "content_session_no": 1,
    "question_count": 10,
    "opens_at": "2026-10-12T09:00:00.000Z",
    "closes_at": "2026-10-12T10:00:00.000Z",
    "status": "active",
    "pin_generation": 1,
    "effective_status": "active",
    "throttled_students": 0,
    "created_at": "2026-10-12T08:55:00.000Z",
    "updated_at": "2026-10-12T08:55:00.000Z",
    "pin": "418302"
  }
}
```

| Field | Required | Notes |
|---|---|---|
| `label` | yes | What the teacher reads on a dashboard |
| `content_session_no` | yes | 1-4 or 6-7. **5 and 8 are refused** |
| `opens_at` | no | Defaults to now |
| `closes_at` | no | Defaults to `opens_at` + 3600s |

`pin` appears **in this response only**. No read path ever returns it, a PIN
hash, or a grant token - the status route uses an explicit column list precisely
so a future column cannot start leaking.

Refusals: `SESSION_NOT_ASSESSABLE` (422) for an empty or unknown content
session, `MISSING_FIELD` (422) when `closes_at` is not after `opens_at`,
`NOT_FOUND` (404) for a class the caller does not own.

**One window authorizes exactly one content session.** See
`classroom-sessions.md` for why, and what a many-to-many version would cost.

## `GET /v1/classes/{class_id}/classroom-sessions[/{sid}]`

List or read status. Ownership is re-checked, and an ownership failure is
`404 NOT_FOUND` rather than `403` - "it exists but is not yours" is an answer
about another teacher's schedule.

`throttled_students` counts how many of the class's learners are currently
throttled. It carries no name, no roster reference and no student id.

## `PATCH /v1/classes/{class_id}/classroom-sessions/{sid}`

```json
{ "label": "Period 3 - Tuesday", "status": "closed" }
```

`status` is `active`, `closed` or `revoked`. Both fields optional.

**`revoked` is terminal.** Reopening a revoked window is `422 INVALID_STATUS`:
revocation is the response to "this PIN is on a public channel", and a status
that could be un-set makes that response undoable. Reopening is a new window
with a new PIN.

Closing or revoking also clears every throttle for the window - the condition
that produced a block is gone, and a block outliving its cause would be an
outage of the teacher's own making.

`DELETE` on the same path is **revocation, not deletion**: it is the same
operation as `PATCH {"status":"revoked"}`, kept as a verb for clients that think
in verbs. The row survives, because grants reference it and it is evidence.

## `POST /v1/classes/{class_id}/classroom-sessions/{sid}/rotate-pin`

`200`:

```json
{
  "classroom_session": { "...": "no pin field here either" },
  "pin": "775190",
  "pin_generation": 2
}
```

Three effects, in one transaction, because one without the others is a bug:

1. the new PIN replaces the old verifier, so the old PIN stops verifying;
2. `pin_generation` increments, so **every grant already issued stops being
   spendable** - including one already in a student's pocket;
3. every throttle for this window is cleared.

Outstanding grants are **not deleted**. They remain readable as evidence; they
are simply no longer usable.

## `POST /v1/assessments/authorize`

Exchange a live device credential plus the classroom PIN for a single-use grant.
`201`:

**Request**
```json
{
  "classroom_session_id": 7,
  "pin": "418302"
}
```

**Response**
```json
{
  "grant": {
    "grant_id": 12,
    "grant_token": "kQ7d0m1Zx4nJ8sT2vB6cH9fL3pR5wY8aE1gU4iO7jK2mN5pQ8",
    "expires_at": "2026-10-12T09:30:00.000Z",
    "classroom_session_id": 7,
    "content_session_no": 1,
    "law_id": "first",
    "student_id": 41,
    "single_use": true
  },
  "student_uid": "tst-dev-uid-0000000000000001"
}
```

`grant_token` is returned **once**. Only its SHA-256 is stored. `expires_at` is
the earlier of the grant TTL (default 1800s) and the window's own `closes_at`, so
a grant can never outlive the window it was minted for.

Nothing about the caller is taken from the body. `student_id`, `class_id` and
`roster_ref` in a request are ignored; the device credential decided all of it.

### Refusals

| Code | Status | When |
|---|---|---|
| `ENROLLMENT_REQUIRED` | 401 | No credential, unknown credential, released device, or a student detached from their roster |
| `AUTHORIZATION_REFUSED` | 403 | **Everything else** |
| `PIN_ATTEMPTS_BLOCKED` | 429 | This (student, window) exhausted its attempts |

`AUTHORIZATION_REFUSED` is deliberately ONE code with ONE message for a wrong
PIN, an unknown window, another teacher's window, a closed window, an expired
window, a revoked window, a window that has not opened yet, and a mismatched bank
revision. A response that separated them would let a stranger enumerate a
teacher's assessment schedule - effectively a timetable for when a room is
occupied. Test 28 asserts that all of those responses are byte-identical.

`PIN_ATTEMPTS_BLOCKED` is the one distinguishable outcome, and only for a caller
who already holds a live device credential, so it cannot be used to probe for
valid enrollments. The throttle is per `(window, student)`: one learner's
mistakes never block another. See `classroom-sessions.md`.

## `POST /v1/attempts:submit`

The only route that creates an official attempt under a teacher's authorization.
**One attempt per request** - a grant authorizes exactly one attempt, so a
ten-record batch would be a request nine-tenths guaranteed to fail.

**Request**
```json
{
  "grant_token": "kQ7d0m1Zx4nJ8sT2vB6cH9fL3pR5wY8aE1gU4iO7jK2mN5pQ8",
  "attempt": {
    "attempt_id": "a1b2c3d4e5f6a7b8c9d0e1f2:s1:1760000000000:0f1e2d3c4b5a6978",
    "session": 1,
    "law_id": "first",
    "app_version": "1.1",
    "device_uid": "9f8e7d6c5b4a39281706f5e4d3c2b1a09",
    "client_taken_at_ms": 1760000000000,
    "answers": [{ "qid": "s1q1", "choice": 1 }],
    "claims": { "correct": 7, "total": 10, "pct": 70, "perfect": 0 }
  }
}
```

**Response** - the same envelope every other ingestion route returns:

```json
{
  "received": 1, "stored": 1, "duplicates": 0, "rejected": 0,
  "acknowledged": 1,
  "results": [
    { "attempt_id": "a1b2...", "status": "stored",
      "server_received_at": "2026-10-12T09:12:33.401Z" }
  ]
}
```

### Check order, and why it is that order

1. **Parse, hash, resolve idempotency.** A retry of an already-stored attempt is
   recognised as a duplicate (or refused as a `409 ATTEMPT_ID_CONFLICT`) before
   anything is spent or checked.
2. **Resolve the device credential** to the student and device.
3. **Validate the grant**: unspent, unexpired, bound to *this* student and *this*
   device, minted under the current `pin_generation`, and the window still live
   **at this moment**.
4. **Verify and rescore** the attempt from the bank. `correct_count`, `total_count`,
   `pct` and `perfect` are recomputed; a `claims` disagreement is a rejection, not
   a correction.
5. **Store, spending the grant inside the same transaction.**

Step 1 first is the retry story. A client that never saw a response resends the
identical payload and gets the **original** `server_received_at` back with its
grant untouched. A retry therefore also succeeds after the grant has expired,
because the grant is never consulted. Steps 4 before 5 mean a rejected attempt -
tampered claim, partial answer set, practice-shaped payload - leaves the grant
**unspent**, so the learner can fix the problem and retry.

### Grant-related refusals

| Code | Status | When |
|---|---|---|
| `ENROLLMENT_REQUIRED` | 401 | No/unknown/released device credential |
| `MISSING_FIELD` | 422 | `grant_token` or `attempt` absent |
| `GRANT_NOT_USABLE` | 403 | Unknown, expired, already spent, bound to another student or device, issued under a rotated PIN, or the window closed/revoked/expired |
| `GRANT_SCOPE_MISMATCH` | 422 | The attempt is not the grant's content session or law |
| `IDENTITY_MISMATCH` | 403 | The attempt named a `device_uid` that is not this installation's |
| `ATTEMPT_ID_CONFLICT` | 409 | Same `attempt_id`, different payload |

Content validation failures are returned **per record** inside the envelope, with
the usual `stored`/`duplicates`/`rejected`/`acknowledged` counts - the contract
every other ingestion route already follows, so a client queue needs no new
handling.

### Guarantees

- **Single use.** `consumed_at` moves exactly once, via a conditional UPDATE
  that only matches an unspent row, inside the attempt's transaction. Two
  submissions racing on one grant produce one winner; the loser's insert is
  rolled back. No attempt can exist whose grant was left spendable.
- **One attempt per grant**, named by `consumed_attempt_id`.
- **Server-side scoring.** Never the client's figures.
- **Practice stays out.** A practice-shaped payload is rejected before a score is
  computed, and consumes nothing.
- **Server timestamps are authoritative.** `client_taken_at_ms` is stored and
  never read back.

## `POST /v1/attempts:batch` - RETIRED

`410` with `ROUTE_RETIRED`. It accepted an official attempt attributed to a
`student_uid` the caller merely claimed, with no device credential and no teacher
authorization.

It is refused before the body is read, and refused for every caller including one
with a valid device credential - the retirement is about the route, not the
caller.

No live client is broken: the only Godot caller of an ingestion route targets
`/v1/attempts:sync`, and `SyncQueue.sync_now()` is not called from anywhere in
the running app. See `classroom-sessions.md`.

# Security and privacy limitations

Read this before assuming anything about Phase 3A or Phase 3B guarantees, and
before assuming either is deployable.

## The one that matters most: the answer key is in the app

**The approved answer key ships inside the APK.**

```
assets/data/questions.json   49,491 bytes   present in every built APK
```

A technically capable user can open the package and read which option is correct
for every question. No server-side scheme changes that for an offline-first app:
the app must be able to score a run with no connection, so the key has to be on
the device.

### What this means

Server-side verification is **not** a guarantee against a determined user. It is
authoritative for things that matter anyway:

- **Integrity of aggregation.** A learner cannot edit their history after the
  fact, inflate a total, or rewrite a past record — the API recomputes and the
  database enforces uniqueness.
- **Audit and ordering.** `server_received_at` is trustworthy in a way a device
  clock never is.
- **The casual lie.** Hardcoding `total: 10` without answering the questions
  produces a payload the server rejects outright.
- **A real bug.** A client that reports a number it did not derive exposes itself.

### What it does not mean

No claim is made that a determined learner cannot produce a perfectly answered
payload. If a school needs assessments that resist inspection, that requires
server-issued assessments and per-instance key material — a significant change
to the offline-first model, and a decision for the school, not something to
pretend is solved.

## Student identity is still a stub

`X-Dev-Student-UID` is trusted outright. There is no signature and no expiry.
Phase 3B did not change this, and neither did Phase 3C.

**Phase 3C added a second, stricter route.** `POST /v1/attempts:sync` refuses
any attempt that does not arrive with a **live device credential**, and resolves
`student_id` server-side from it.

**Phase 1 closed the remaining hole.** `POST /v1/attempts:batch` accepted an
official attempt attributed to a `student_uid` the caller merely claimed, with no
device credential and no teacher authorization — so anyone who could reach the
server could file a scored official record under any identity. It is now
**retired** and answers `410 ROUTE_RETIRED`.

That was the last public official-ingestion path that could accept an unbound
attempt. `POST /v1/attempts:submit` requires a live device credential **and** a
single-use assessment grant, and every attempt it accepts is attributable to an
enrolled student and authorized by a teacher.

The credential in `identity.json` is the whole of a device's authority to write
official attempts, and a reinstall or data clear destroys it. That is documented
in `sync.md`; the recovery path is re-enrolment, and there is no enrolment screen
yet.

## A shared classroom PIN is NOT proof of attendance

**Anyone who knows a class's PIN can submit an assessment for that class.**

This is the single most important limitation of Phase 1, and it is a property of
the requirement rather than a bug in the implementation. A PIN is written on a
board and typed by every learner, so it is *designed* to be shared. Possession of
it proves nothing about who is holding the device.

What authorization therefore does **not** establish:

- that the student is in the room;
- that the student is the enrolled learner (a device may be passed around);
- that the work was not copied from a neighbour.

What it does establish, and this is real:

- the attempt came from **a device enrolled to a named student** in that class;
- a **teacher** opened that window, and it was live at the moment of submission;
- exactly **one** attempt could be written with that authorization, and it is
  permanently attributable.

Proving attendance needs a different mechanism — proctoring, or per-learner codes
verified in person — and that is a decision for the school, not something to
pretend is solved. **No claim of cryptographic attendance verification is made
anywhere in this system.**

### The classroom PIN is the weakest secret stored here

Six digits: twenty bits. It is weaker than the ten-digit enrollment PIN on
purpose, because thirty learners typing it in one lesson makes a long secret more
mistyped than guessed.

It is acceptable only because four other things surround it: a **short** window,
a **revocable** window, a **single-use** grant, and a **per-device** attempt
throttle. Remove any one of them and twenty bits stops being sufficient. That
coupling is the design, not a coincidence — see `classroom-sessions.md`.

### What the throttle does and does not stop

Failed PIN attempts are counted per `(window, student)` and block that one learner
for a short window. This stops one device grinding through a space, and it
deliberately does **not** lock out a class — a shared counter would let any single
student lock every learner out of their own assessment.

It does **not** stop distributed guessing: a determined caller with the PIN can
authorize from any number of separate enrollments across separate devices, and
each gets its own counter. That is the accepted cost of not locking out a
classroom.

## Teacher authentication: what is real and what is not

| Component | Status |
|---|---|
| Password hashing | **Real.** PBKDF2-HMAC-SHA256, per-secret salt, constant-time compare |
| Session tokens | **Real.** 256 bits from `secrets`, stored only as SHA-256, with expiry and revocation |
| Lockout on repeated logins | **Real** in-process counters |
| Ownership enforcement | **Real.** Checked on every query, not just at the route |
| Uniform refusals | **Real.** Login and enrollment failures are indistinguishable by design |

The gaps:

- **PBKDF2 is not memory-hard.** Argon2id or bcrypt is the right choice; PBKDF2 was
  picked because the standard library has it and this prototype installs no
  dependencies. A stolen hash table is cheaper to attack with PBKDF2.
- **Self-registration is open.** Anyone who can reach the server can create a
  teacher account. Production needs closed provisioning or SSO.
- **Lockout is per-account and in-process.** It stops a password-guessing loop,
  not a distributed one, and it is not an abuse control.
- **No refresh-token rotation, no second factor, no recovery flow.** A lost
  password means an administrator intervenes out of band.

## Enrollment: what a PIN is and is not worth

A 10-digit PIN is about 33 bits. The protections around it are: five attempts per
roster entry before a teacher must reissue, uniform refusals so the roster cannot
be walked, and one live device per entry.

**The accepted weakness.** The PIN is reusable, so anyone who learns a learner's
PIN *and* their roster reference can enroll after a teacher releases a device —
and would then write official attempts under that learner's identity. A one-time
backup code would close this; it was deferred rather than built. For a supervised
classroom prototype this is tolerable. Beyond one, it is not.

**Enumeration is still possible in bulk.** `roster_ref` is four digits and the
class code is six, both drawn from a 30-character alphabet. Uniform error responses
stop a caller from distinguishing failures, but the space is small enough that a
determined caller with no rate limit between IP addresses could enumerate. Per-IP
limits belong in Phase 3C.

## Roster names are a teacher's assertions

A roster `display_name` is whatever the teacher typed. It is not verified against
the learner, and the student's own `student_name` in `savegame.json` is never
uploaded. Two records can therefore disagree about who a learner is, and the
roster is what a dashboard would show. Deliberate — the teacher is the authority
on their own class — but it means a teacher-visible name is an unverified claim.

## What the server legitimately verifies

| Field | Verdict |
|---|---|
| `total` | **Verified** against the bank: ten questions for sessions 1–4, 6–7 |
| `law_id` / `session` | **Verified** against the mapping |
| `pct`, `perfect` | **Recomputed**; a mismatch is a rejection |
| The question set | **Verified**: exactly the ten, no missing, duplicate, foreign or extra |
| Each `choice` | **Verified** to be a legal option index |
| `correct` | **Client assertion.** Verified only insofar as the submitted answers imply it |
| `client_taken_at_ms` | **Stored, never trusted.** Not read back for anything |
| The grant's law/session | **Verified** against the classroom window the grant was issued for |
| Grant single use | **Enforced transactionally** with the attempt insert |

**Phase 1 adds one more thing that must not be skipped:** the score is recomputed
exactly as before, *after* the grant is validated. Authorization decides whether
an attempt may exist; it never contributes to its score.

## Identity and privacy

Phase 3A records `student_uid` — a random 24-hex-character value derived from
nothing personal. It stores no name, no section, and no grade.

**Phase 3B adds identity, and therefore adds data.** A teacher-visible
`display_name` now exists in `roster_entries`, and `students.display_name` copies
it. That is the first time this system stores anything resembling a person, and
it is real personal data under the Philippine Data Privacy Act of 2012.

The student app **does** store a real learner name in `savegame.json`
(`student_name`). Nothing in the prototype reads or uploads it — a
teacher-visible name comes from the teacher-managed roster instead. That decision
belongs to the school under the Data Privacy Act; this document is technical
analysis, not legal advice.

No real student information has been collected. Every test uses synthetic records
on `example.invalid` addresses.

Deleting a roster entry detaches the student (`roster_id` becomes `NULL`) but
keeps their attempts. That is correct for assessment integrity — a record that
cannot be re-earned should not be deleted by a tidy-up — but it means **a
"deleted" student's results still exist** and still need a lawful basis. An
erasure request has to be reconciled against that, which is Phase 3C work with
the school, not a code change.

## Logging

The logger accepts an allow-list of field names only, and nothing resembling a
PIN, token, password or refresh token can pass it. Request answers and client
claims are never logged.

## Local isolation

- Every test runs against its own temporary SQLite database under
  `backend/tmp/`, created from the real migrations.
- Test 18 asserts that no path the prototype uses points at the Godot
  `user://` directory, and that the question bank is never written.
- No test opens the configured default database.
- Tests 22, 23 and 26 bind port 0 and point `NP_DB_PATH` at a fresh temp directory,
  so they never collide with a development server or the working database.
- The server binds to `127.0.0.1` by default and must never be exposed.

## Not assessed here

- Android behaviour under interruption, low storage, or low memory.
- Recovery of the real `attempts.json` on hardware.
- Load, denial-of-service resistance, or abuse limits beyond batch size and the
  in-process lockout counters.
- **The PBKDF2 iteration cost under real load.** It is tuned for a single
  developer machine, and a login burst will be CPU-bound by design.
- Row-level security. Migration 003 is Postgres-only and has never been executed
  against a live Postgres instance.
- Any production deployment concern.

## Reporting a security problem

The project has no published security policy or disclosure path. If this
prototype is ever exposed beyond loopback, that must be fixed first.

## What Phase 1 did NOT connect, and what will change for the app

**Nothing in the Godot app was changed in Phase 1.** No scripts, no scenes, no
question content, no APK, no Android Internet permission. The app is still fully
offline and behaves exactly as it did.

The backend is ready for a client; the client is not yet built.

### The behaviour a future app integration will produce

When the app is connected to this backend, the **official Progress Check will
require online authorization before it can start**:

1. The learner opens the official Progress Check.
2. The app calls `POST /v1/assessments/authorize` with the device credential and
   the classroom PIN.
3. On success it holds a single-use grant and the Progress Check becomes
   available.
4. On submission the app calls `POST /v1/attempts:submit`.

**Without an Internet connection, or without valid authorization, the official
Progress Check will be unavailable.** It must not start, and it must not fall
back to storing the attempt locally for later "official" reporting, because an
attempt that was never teacher-authorized cannot honestly be recorded as one.

Everything else stays available offline:

| Feature | Offline |
|---|---|
| Ordinary lessons and simulations | **Yes** |
| Vocabulary | **Yes** |
| Practice Mode | **Yes** — and practice is never official |
| Navigation, settings, progression state | **Yes** |
| Official Progress Check | **No** — requires authorization |

This is the intended trade. The answer key already ships in the APK (see the
first section), so keeping the official assessment online buys **authorization
and attribution**, not secrecy about the answers. It does not claim more than
that.

### The progression contract is unchanged

Phase 1 touched no gameplay rule. When the client is connected:

- completing all valid questions completes a session **regardless of score**;
- the recorded score remains the actual score;
- empty sessions cannot complete or earn rewards;
- session and law unlocking follows the existing required-session rules;
- the question bank and answer keys remain fixed in the APK.

A learner who cannot get authorization loses the *official* record of a run, not
the ability to learn. Any future design that blocked lessons offline to protect
assessment integrity would be a worse product and is not proposed here.

## Not implemented in Phase 1

- **No Godot integration.** Nothing in the app calls any of these routes.
- **No enrolment screen, no authorization screen.** A learner cannot enter a
  class code, roster reference, classroom PIN or handle a grant yet.
- **No teacher dashboard.** Window management is HTTP and `curl` only. A teacher
  gets a PIN printed in a JSON response.
- **No Android networking.** `permissions/internet` is still `false` and no APK
  was rebuilt.
- **No grant refresh or re-authorization UX.** A grant is short-lived and
  single-use; the client must re-authorize. What that looks like to a learner is
  undecided.
- **No attendance, and no claim of any.** See the section above.
- **No per-IP rate limiting.** Throttling is per `(window, student)`, which does
  not bound a distributed guessing run.
- **No refresh-token rotation, no second factor.** Unchanged from Phase 3B.

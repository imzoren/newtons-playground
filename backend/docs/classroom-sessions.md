# Classroom assessment sessions, PINs and grants

Phase 1 of the backend integration. This file explains the two lifecycles it
introduces and the decisions behind them. The API surface is in `api.md`; the
security properties and their limits are in `security-limitations.md`.

## The two things that are easy to confuse

**A content session** is a fixed unit of Newton's Laws content. Numbered 1-8.
Sessions 1-4 and 6-7 hold ten approved questions each. Sessions **5 and 8 are
empty placeholders** and can never be assessed. It is defined by the bank
(`assessment_sessions`) and does not change.

**A classroom session** is a teacher's assessment WINDOW: "Period 3, Tuesday,
First Law Session 1", open 09:00 to 10:00, revocable at any moment, with a PIN
on the board. It exists in `classroom_sessions`, and it changes every lesson.

Every column and field name in the code uses one of `content_session_no` or
`classroom_session_id`, never a bare "session", so the two cannot be read as the
same thing.

### One window authorizes exactly one content session

Deliberate, and there is no compatibility reason to deviate.

A window spanning two content sessions would need a many-to-many grant. One PIN
would then authorize two independent ten-question sets, and the grant would
either cover both — so spending it on the first silently consumed the second —
or neither, forcing two grants from one PIN. A teacher who wants two sessions
measured opens two windows, which they can already do, and which reads correctly
on a dashboard: "Period 3 measured First Law Session 1" rather than "Period 3
measured two things".

## The PIN lifecycle

A PIN is **shared by an entire class**. It is written on a board and typed by
every learner. That single fact drives most of the design below.

```
teacher creates window
        |
        v
  PIN generated (6 digits)  --> returned ONCE in the create response, never again
        |
        |  stored: PBKDF2-HMAC-SHA256, per-window salt, in pin_hash
        v
  window ACTIVE, pin_generation = 1
        |
        +---- rotate-pin ----> new PIN, pin_generation += 1
        |                       old PIN no longer verifies
        |                       every outstanding grant is now unspendable
        |                       every throttle for this window is cleared
        |
        +---- PATCH closed ---> no NEW grants; existing grants stop working
        |
        +---- PATCH revoked --> terminal: cannot be reopened
        |
        +---- window's close time passes --> effectively expired
                (same effect as closed, decided by the server clock)
```

**Status versus effective status.** The stored `status` is the teacher's intent;
`effective_status` is what the server clock says about it. A window marked
`active` whose close time has passed reports `expired`, and one whose open time
has not arrived reports `not_yet_open`. Authorization reads the clock, never the
stored status alone.

**Rotation is a generation counter, not a delete.** `pin_generation` increments,
and every grant records the generation it was minted under. That is what
invalidates outstanding grants. Overwriting `pin_hash` alone would leave a grant
— already in a student's pocket — that could still write an attempt afterwards.
Grants are never deleted by rotation; they are evidence of what was authorized,
and they remain readable.

### What a PIN is not

**Possession of a shared classroom PIN is not proof of attendance.** Anyone told
the PIN can submit an attempt from anywhere. This design does not pretend
otherwise and makes no such claim; see `security-limitations.md` for what
actually would.

A PIN is six digits — twenty bits, the weakest secret this system stores. That is
adequate only because of the four things that surround it: a short window, a
revocable window, a single-use grant, and a per-device attempt throttle. None of
the four is optional.

### Failed attempts are counted per (window, student), not per window

The obvious place to count wrong PINs is on the window. It is wrong in the worst
possible direction. The PIN is shared, so a window-level counter counts the
whole class's mistakes together, and ten wrong guesses from one confused tablet
lock out every learner at the board. The rate limiter becomes the attack.

That is what the first implementation did, and a test caught it — but only after
the test itself was written to match reality. Ana misfires ten times; Bela
authorizes fine and *resets the counter on the way out*; the naive test passed.
The bug only appears in the production order: Ana misfires, and **then** Bela
arrives. The fix is structural: one row per `(window, student)` in
`classroom_pin_attempts`, so "Bela is unaffected by Ana" is true by construction
rather than by a code path nobody remembered to scope.

Thresholds live in `config.py` (`NP_PIN_ATTEMPTS`, `NP_PIN_BLOCK_SECONDS`).
A successful authorization clears **that student's** counter only. Rotating or
closing the window clears **every** student's, because the teacher intervening is
exactly the remedy for the student who was locked out.

## The grant lifecycle

```
POST /v1/assessments/authorize
  device credential + classroom PIN
        |
        |  server checks, in this order:
        |    1. the credential is a LIVE enrollment        -> else 401
        |    2. the window belongs to the caller's class  -> else 403 (uniform)
        |    3. the window is active and inside its times -> else 403 (uniform)
        |    4. the bank revision matches                 -> else 403 (uniform)
        |    5. this (student, window) is not throttled   -> else 429
        |    6. the PIN verifies against pin_hash         -> else 403 (uniform)
        v
  grant issued
    - grant_token: opaque 256-bit token, returned ONCE, stored only as SHA-256
    - expires_at  : min(now + GRANT_TTL, the window's own closes_at)
    - bound to    : student_id, device_id, classroom_session_id, pin_generation
    - single use  : consumed_at moves from NULL exactly once
```

Then:

```
POST /v1/attempts:submit   (one attempt per request)
        |
        |  1. parse, hash, resolve idempotency  <-- FIRST, deliberately
        |  2. resolve the device credential
        |  3. validate the grant
        |  4. verify + RESCORE the attempt from the bank
        |  5. store the attempt, SPENDING the grant, in one transaction
        v
  official_attempts row
```

### Why idempotency is resolved before the grant is touched

The client cannot know whether its request reached the server. A timeout after
the server committed is indistinguishable, from the client's side, from a timeout
before it did. **Retry is the normal case, not an error path.**

So step 1 comes first. A retried attempt converges on exactly one row, returns
the ORIGINAL `server_received_at`, and never reaches the grant — meaning the
grant is not burned twice by a request that did no new work. This also means a
retry still succeeds after the grant has expired, because the grant is not
consulted.

### Single use, and what "atomic" means here

`consumed_at` moves from NULL exactly once. The move is a conditional UPDATE:

```sql
UPDATE assessment_grants SET consumed_at = ?, consumed_attempt_id = ?
 WHERE id = ? AND consumed_at IS NULL
```

It only matches an unspent row, and it runs inside the same transaction as the
attempt insert, immediately before it. That gives three properties that a
check-then-write implementation would not have:

- **Two submissions racing on one grant produce one winner.** The loser matches
  zero rows, raises, and its attempt insert is rolled back with the transaction.
- **No attempt can exist whose grant was left spendable**, and no grant can be
  burned by a submission that then failed to store.
- **A rejected attempt leaves the grant untouched.** Verification happens before
  `register`, so a tampered claim or a partial answer set can be fixed and
  retried with the same grant.

`consumed_attempt_id` records which attempt closed the grant, which is what lets
the lost-response retry be recognised as the same attempt rather than refused as
a reuse.

### What a grant is bound to

| Bound to | Consequence |
|---|---|
| `student_id` | resolved from the credential; another student's device cannot spend it |
| `device_id` | one learner with two installations; releasing one kills its grants |
| `classroom_session_id` | a different window cannot use it |
| `pin_generation` | rotation invalidates it immediately |
| `expires_at` | never later than the window's own close time |

The student's identity is **never** read from the request body. A body naming a
`student_id`, a `class_id` or a `roster_ref` is ignored; the credential decided.

### The window must be live at SUBMIT time, not only at issue time

A grant issued at 09:59 for a window closing at 10:00 stops working at 10:00.
A teacher who revokes thirty seconds after a learner authorized must not find the
attempt arrive afterwards. Revocation and expiry are re-checked at the moment of
submission, which is what makes them mean anything.

## What changed for existing clients

**`POST /v1/attempts:batch` is RETIRED. It now returns `410 ROUTE_RETIRED`.**

It accepted an official attempt attributed to whatever `student_uid` the caller
claimed, with no device credential and no teacher authorization. Anyone who could
reach the server could file a scored official record under any identity. Phase
3C had added a stricter route beside it but deliberately left this one open; Phase
1 closes it, because a better door next to an open one is not a locked entrance.

It is answered 410 Gone rather than deleted, so a client that knew the route gets
a code it can recognise instead of a bare "no such route" it would read as a typo.

**No live client is broken.** The only Godot code that posts an attempt is
`scripts/core/sync_queue.gd`, which targets `/v1/attempts:sync` — an unchanged
route — and `SyncQueue.sync_now()` is never called anywhere in the running app,
so no upload path is currently active at all. The Phase 3A service layer
(`conftest.submit`) is untouched, so tests 1-18 assert exactly what they did
before.

Replacements:

| Need | Route |
|---|---|
| One authorized official attempt | `POST /v1/attempts:submit` — credential + grant |
| A queued batch, unbound-credential-proof but not teacher-authorized | `POST /v1/attempts:sync` — unchanged |

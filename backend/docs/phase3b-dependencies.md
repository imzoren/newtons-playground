# Phase 3B dependencies

Phase 3A proves scoring and idempotency. Everything below needs Phase 3B, and
Phase 3A does **not** stub its way past any of it.

## 1. Teacher authentication

**Status: not implemented.** `app/auth_dev.py` is a development stub that trusts a
header outright.

Required before any real data:
- A credential format with an expiry, and a signature that a client cannot forge.
- Refresh-token rotation, and a way to revoke a compromised one.
- Password or magic-link recovery for teachers.
- The mapping from an authenticated identity to a `teachers` row, done
  **server-side from a verified claim**, never from a request field.

Migration 003's `teachers` policies expect `auth_user_id` to be the verified
identity, and the teacher-read policy to be derived from it.

## 2. Class management

**Status: not implemented.** No `classes` or `class_enrollments` tables exist.

Required:
- A teacher creating, naming, archiving and deactivating a class.
- A class code that identifies a class without being a credential by itself.
- A roster the teacher controls, so a teacher-visible name is a roster fact
  rather than something the device asserts.
- Archiving that preserves attempts and their attribution.

## 3. Student PIN enrollment

**Status: not implemented, approved in principle.** Requires:
- A per-student PIN issued by the teacher, entered once, and exchanged for a
  durable `student_id` and a device credential.
- Rate limiting and lockout on PIN attempts.
- No reusable secret in the APK. The class code is public; the PIN is
  per-student and human-short, which means lockout and expiry matter.

**Decide before building:** how a learner re-attaches after a reinstall or an
app-data clear. Options: the PIN again (reusable, riskier), a one-time backup
code shown once at enrollment (simpler, more to get right), or accepting that a
fresh install is a fresh profile with the old attempts staying attributed to the
original one.

## 4. Identity linking

**Status: not implemented; the shape is designed.**
- `students` holds the durable identity. `devices` holds a per-installation
  `device_uid`. An attempt references `student_id`.
- The Phase 3A `student_uid` column is the **development** stand-in and must be
  replaced by a real `student_id` reference. The column's meaning is documented
  as "development identity only" so the change is deliberate.
- Class membership is established only by a `class_enrollments` row created
  server-side.

## 5. Production authorization

**Status: not implemented.** Required:
- Every teacher route, and every database query, re-checking that the class
  belongs to that teacher. **Both**, not one — migration 003 supplies the second.
- Row-level security enabled and the Phase 3B identity tables present.
- An access audit log for teacher reads.
- Rate limits per device and per class.

## 6. Data privacy and retention

**Status: open, needs school/DPO input.**
- A lawful basis for processing, and whether the school is controller or processor.
- Data residency requirements, which may force self-hosting over Supabase.
- Retention period, and how an erasure request interacts with assessment
  records that must be retained.
- Whether a learner name is stored at all, and if so where.

## 7. Operational readiness

- Managed backups, and a **restore rehearsal** that has actually run.
- Monitoring and alerting for a failed sync path.
- A runbook for a database outage.
- Idle-pause behaviour verified for whatever hosting is chosen.

## Suggested Phase 3B order

1. Schema and migrations for `teachers`, `classes`, `class_enrollments`,
   `students`, `devices` — with `student_id` wired into `official_attempts`.
2. Real authentication, then the teacher class-scoping rules in both the route
   and RLS.
3. Class-code generation and the enrollment endpoint, with PIN handling.
4. Identity linking and the reconciliation endpoint.
5. Privacy and audit work with the school.

---

# Phase 3B status: implemented

Items 1-4 above are done in this prototype. Item 5 is not, and still needs the
school. Read this section as "what is built", not "what is production".

| # | Item | Status |
|---|---|---|
| 1 | Migrations 004 (identity) and 005 (attempt attribution) | Done, with rollbacks |
| 2a | Password hashing, sessions, login lockout | Done (see `security-limitations.md` for what is dev-only) |
| 2b | Teacher class-scoping in **every** route | Done, and asserted by test 23 |
| 3 | Class codes, roster, PIN enrollment with rate limiting | Done |
| 4a | Identity linking (`student_uid` / `device_uid` / `student_id`) | Done |
| 4b | A **reconciliation endpoint** | **Not done** — see below |
| 5 | Privacy, audit, retention | **Not done** — needs the school |

## The decisions Phase 3B had to make

**3 above, "decide before building".** Recovery after a reinstall is the PIN
again, re-entered by the learner or teacher. No one-time backup code is issued.

The reasoning: the backup code is strictly more machinery (a second secret, a
display-once path, a reissue flow, a new failure mode) and it protects against an
attack — someone who has the PIN *and* the roster reference — that a classroom
prototype with a teacher present does not face. It is a real weakness, not a
solved problem, and it is recorded as such in `security-limitations.md`. If this
ships beyond a supervised classroom, revisit it before assuming it is fine.

**The open question in §4, "replace `student_uid`".** Not replaced, on purpose.
The column stays exactly as Phase 3A wrote it. `student_id` was added alongside
it (migration 005, nullable) and is resolved server-side from the device
credential. Renaming or repurposing the Phase 3A column would have rewritten the
meaning of every stored attempt.

**§2, "archiving that preserves attempts".** Archiving is a flag on the class,
never a delete. `DELETE` on a roster entry nulls `students.roster_id` and leaves
the student and their attempts intact.

**§5, "every query re-checking ownership".** Both layers are present in the
prototype: the router resolves the teacher from the session and the directory
takes `teacher_id` on every query. RLS is the *third* layer and is still
Postgres-only (migration 003) because SQLite has no row-level security.

## Why there is no reconciliation endpoint

§4 asked for one. It is not built, and the reason matters more than the omission.

The natural design — "this device claims to be the same installation as one that
enrolled before, so let it have the old student" — is the exact hazard the
identity model exists to prevent. `device_uid` is chosen by the client and
persisted in an app file, so it is a claim, not a proof. An endpoint that merged
two records because their device identifiers matched would let anyone who copies
that file inherit another learner's official history, and would be invisible
afterwards.

So merging is refused, not deferred. The only sanctioned ways an installation
becomes linked to a roster record are:
1. class code + roster reference + PIN, with no live device on the entry, or
2. a teacher explicitly releasing the binding, after which the PIN re-links to
   the **same** student.

If Phase 3C needs legitimate re-linking across a device change, the answer is a
teacher-mediated action with an audit record — not inference from device
identifiers.

## What Phase 3C inherits

Tracked in full in **`phase3c-dependencies.md`**. The short version:

1. **The device credential is still optional.** Enrollment proves a mechanism but
   does not yet enforce a control — an unbound attempt is accepted and attributed
   to the `student_uid` it claims. This is the most important gap.
2. The Android app has no networking. Enrollment cannot be driven from a device yet.
3. Sync does not exist, and neither does the results read side — a teacher cannot
   see a learner's results at all, which is the actual goal.
4. No audit log of teacher reads, so "who looked at this child's results" is
   not answerable.
5. RLS is untested — migration 003 has never run against a real Postgres instance.
6. Privacy work (§6) is blocked on the school, not on us.

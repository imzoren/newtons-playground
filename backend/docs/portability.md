# Portability — SQLite today, Postgres/MariaDB later

The schema is written so that moving to a hosted PostgreSQL (Supabase) or a
self-hosted Postgres/MariaDB is a re-run of the migrations, not a redesign. The
differences are enumerated here rather than discovered later.

## What is portable as written

- Table and column names, and their meaning.
- Every `NOT NULL`, `CHECK` and `UNIQUE` constraint — these are standard SQL and
  behave identically.
- The foreign keys, and `ON DELETE CASCADE / RESTRICT / SET NULL`.
- All indexes.
- The ten tables, their relationships, and the absence of a practice table.

## Differences by target

| Concern | SQLite (this prototype) | PostgreSQL / MariaDB |
|---|---|---|
| `server_received_at` | `TEXT` ISO-8601 UTC with milliseconds, via `strftime(...)` in a `DEFAULT` | `timestamptz DEFAULT now()`. **Preferred**: it is a real instant rather than a formatted string, and it cannot be affected by a session timezone. |
| `INTEGER PRIMARY KEY AUTOINCREMENT` | Supported, bumps the allocated id even after a delete | `bigint GENERATED ALWAYS AS IDENTITY` (Postgres 10+) or `SERIAL` / `AUTO_INCREMENT` (MariaDB) |
| Composite foreign key on `assessment_questions(version, session_no)` | Supported | Supported. MariaDB additionally needs the referenced columns to be a `KEY`/index — the primary key already is. |
| `CHECK (law_id IN (...))` | Supported | Supported. Postgres may prefer an `ENUM` or a lookup table; a lookup table is easier to extend. |
| `PRAGMA foreign_keys` | Per connection, must be set | Always on; nothing to remember |
| **Partial unique index** — `ux_devices_one_active_per_student ON devices(student_id) WHERE is_active = 1` | Supported. This is what makes "one live installation per student" a database fact rather than a service-layer promise. | Supported by Postgres 8.0+ and MariaDB 10.2+. **Keep it** — it is the constraint that stops an official record silently moving to a new device. |
| `BEGIN IMMEDIATE` | Takes the write lock at the start of the transaction | `SELECT … FOR UPDATE` or a unique index serialise inserts the same way. The `UNIQUE(attempt_id)` constraint carries the guarantee on both. |
| Migration 003, row-level security | **No-op.** SQLite has no RLS. | Active. Requires the Phase 3B identity tables. |

## What must change when moving

1. Replace the `server_received_at` default with `now()`, and widen the column to
   `timestamptz`.
2. Replace the identity column syntax.
3. Apply migration 003, after the Phase 3B tables exist — **this is now
   possible.** It has been waiting on `teachers`, `classes` and `students`, which
   migration 004 supplies.
4. Decide the timezone story. Everything here is UTC by construction; keep it
   that way, and convert for display only in the dashboard.
5. Re-point the password hashing. PBKDF2 is in the standard library and is
   portable as-is, but a production target should use argon2id — which means a
   dependency, and a migration path for existing `password_hash` values. Note
   that the stored format already carries its own iteration count, so the
   verifier can be upgraded and re-hashed on next successful login.

## What must not change

- The `UNIQUE` constraint on `attempt_id`. It is the whole idempotency guarantee.
- The partial unique index on active devices per student.
- `ON DELETE SET NULL` from `students` to `roster_entries`. Cascading there would
  silently delete a learner's history on a roster tidy-up.
- `server_received_at` being server-generated and the only ordering key.
- The absence of a practice table.
- Storing `client_taken_at_ms` as untrusted metadata.
- `student_id` being resolved server-side and never read from a request body.

## Verifying a port

1. Run the migrations against the target database with no data.
2. Run the seed loader against it.
3. Re-run the suite pointing `NP_DB_PATH` at the new database, with the
   SQLite-specific statements adapted.
4. Confirm the duplicate/conflict tests still pass — they exercise
   `UNIQUE(attempt_id)` and the transaction, which is the part that must behave
   identically.
5. With RLS enabled (migration 003), confirm tests 20 and 23 still pass. **This
   has never been run.** RLS is the third authorisation layer, and if the policies
   in migration 003 do not match what `directory.py` enforces, one of the two is
   wrong — most likely the policies, since they have never executed.

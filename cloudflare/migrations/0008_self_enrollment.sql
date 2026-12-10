-- Newton's Playground - Cloudflare D1 schema, migration 8.
--
-- Self-enrollment: the student joins with a CLASS PIN, not a per-student roster PIN.
--
-- WHY THIS EXISTS
--
-- Until now a teacher had to press "New student" for every learner, and each one
-- got a ten-digit roster PIN that had to be written down and typed in by that one
-- child. That is a per-learner secret, carried by a per-learner process, on the
-- first morning of every new class: exactly the workflow that fails at 35 students.
--
-- This adds a CLASS-level enrollment PIN. The teacher creates one, writes it on
-- the board once, and every learner in the room joins with it plus the profile
-- they already typed on the Student Information screen. The server then finds or
-- makes that learner's roster entry. The teacher no longer creates students.
--
-- THE TWO PINS ARE NOT INTERCHANGEABLE
--
--   class enrollment PIN   (this migration)  10 digits, one per class, shared,
--                                            joins the roster. Enters a learner.
--   roster PIN             (0003, unchanged)  10 digits, one per learner, entered
--                                            by that learner. Still works, and is
--                                            how a teacher pre-creates a student.
--   classroom session PIN  (0005, unchanged)  6 digits, one per assessment window,
--                                            unlocks an official Progress Check.
--
-- Only the class PIN enrolls. A session PIN cannot and does not.
--
-- FORWARD ONLY
--
-- Every statement below is additive. `enrollment_pin_hash` is NULL for every
-- class that already exists, which is the state that means "this class has no
-- self-enrollment PIN yet": such a class keeps working through its per-learner
-- roster PINs exactly as before, and the teacher can turn self-enrollment on for
-- it with one rotation. No existing row is rewritten and no existing attempt,
-- roster entry, student or device is touched.

ALTER TABLE classes ADD COLUMN enrollment_pin_hash TEXT NULL;
ALTER TABLE classes ADD COLUMN enrollment_pin_generation INTEGER NOT NULL DEFAULT 1;
ALTER TABLE classes ADD COLUMN enrollment_pin_attempts INTEGER NOT NULL DEFAULT 0;
ALTER TABLE classes ADD COLUMN enrollment_pin_blocked INTEGER NOT NULL DEFAULT 0;

-- The learner's own words, carried from the app's Student Information screen.
--
-- Stored on BOTH the roster entry and the student row. The roster entry is the
-- teacher's record of who is expected in the room; the student row is the
-- learner's record of who they are. They are written together in one batch and
-- the student row is the one attempts are attributed to, so a teacher renaming a
-- roster entry after the fact does not rewrite what a learner declared.
ALTER TABLE roster_entries ADD COLUMN grade TEXT NULL;
ALTER TABLE roster_entries ADD COLUMN section TEXT NULL;
ALTER TABLE students ADD COLUMN grade TEXT NULL;
ALTER TABLE students ADD COLUMN section TEXT NULL;

-- 1 when this roster entry was created by a learner joining with the class PIN
-- rather than by the teacher. It changes nothing about authority - a teacher can
-- still release the device, rotate the PIN or delete the entry - and it exists so
-- the dashboard can tell a teacher which entries are real enrolments rather than
-- names typed into a form.
ALTER TABLE roster_entries ADD COLUMN auto_created INTEGER NOT NULL DEFAULT 0;

-- The dashboard reads the roster in classroom order: grade, then section, then
-- name. "Bela Ortiz, 9-A" belongs next to "Ana Reyes, 9-A", not below a grade 11
-- who enrolled first.
CREATE INDEX IF NOT EXISTS ix_roster_class_order
    ON roster_entries (class_id, grade, section, display_name);

-- One live student per (class, name, grade, section) lookup is the hot path of a
-- join, and it joins students to roster entries to find an entry to link to.
CREATE INDEX IF NOT EXISTS ix_roster_lookup
    ON roster_entries (class_id, display_name, grade, section);
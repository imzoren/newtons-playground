-- ===========================================================================
-- Phase 2.5 migration 007: a server-assigned student pseudonymous handle.
--
-- ## THE DEFECT THIS FIXES
--
-- `official_attempts.student_uid` was written from the client-supplied
-- `X-Dev-Student-UID` header, while `official_attempts.student_id` was resolved
-- server-side from the device credential. Both were stored, in different
-- columns, and nothing reconciled them - so one official record could name two
-- different students at once. Proven, not theorised: a device holding a valid
-- credential for one student submitted with a header naming another, and the
-- row was accepted with 200 and stored the header's value.
--
-- Migration 005 fixed the *authoritative* identity by adding `student_id` and
-- resolving it from the credential. What it did not do was stop trusting the
-- header for the pseudonym that is also persisted, read back, and reported on.
--
-- ## THE FIX
--
-- The server now assigns `students.student_uid` at enrollment and stores THAT
-- in `official_attempts.student_uid`. The client's own handle is still received
-- and still used for request correlation, but it no longer decides, or
-- survives into, an official record.
--
-- ## WHY A NEW COLUMN RATHER THAN OVERWRITING THE OLD ONE
--
-- `official_attempts` is append-only by design and an official record is never
-- rewritten by a later submission. Existing rows keep whatever pseudonym they
-- were given; they are not silently re-attributed, because that would be a
-- guess about history. New rows are correct from here on. The data migration in
-- `db.py` backfills the LINK (`student_uid` from `student_id`) only where that
-- link is already server-resolved, which is exactly the set of rows where the
-- two columns cannot legitimately disagree.
--
-- ## NULLABLE
--
-- Same reasoning as 005: a student that predates this migration has no
-- assigned handle yet, and inventing one is not back-filling, it is fabricating
-- an identity. The column is filled in on the next enrollment and by the data
-- migration for students that already exist.
-- ===========================================================================

ALTER TABLE students
    ADD COLUMN student_uid TEXT NULL;

-- Unique, but only among the rows that actually have a value: several NULLs
-- must coexist for students that predate the migration.
CREATE UNIQUE INDEX IF NOT EXISTS ux_students_student_uid
    ON students (student_uid)
    WHERE student_uid IS NOT NULL;

-- Read pattern: one student's attempts, newest first, resolved through the
-- assigned handle rather than through a client-supplied string.
CREATE INDEX IF NOT EXISTS ix_oa_student_uid_session
    ON official_attempts (student_uid, session_no, server_received_at DESC);
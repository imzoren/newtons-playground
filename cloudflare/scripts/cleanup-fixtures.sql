-- Fixture cleanup, 2026-10-16 (THIRD batch: the board-number and visible-PIN work).
--
-- Removes ONLY the fifteen classes created by this repository's own
-- verification scripts during this session, and every record that hangs off them.
-- Nothing else in the database is touched.
--
-- ## HOW THE SCOPE IS PROVEN, NOT ASSUMED
--
-- The 15 class ids below are exactly the rows whose display_name matches one of
-- the templates those scripts emit:
--
--     "Live Verify <ms>"     verify-live.mjs
--     "Live Entry <ms>"      verify-live.mjs   (the one-PIN entry checks)
--     "E2E Harness <ms>"     make-e2e-fixtures.mjs
--     "Live Board <ms>"      verify-live.mjs   (the number-on-the-board checks)
--     "Probe Adopt <ms>"     a throwaway probe of the cross-session credential path,
--                            since deleted from the repository
--
-- A query for classes NOT matching those templates returns exactly one row:
-- id 3, "Grade 9 Cloud Test" - the teacher's own class, whose roster entry is
-- "Juan Test" and whose classroom session is "First Law Session 1". Neither name
-- is produced by any script in this repository. It is preserved, and so are its
-- roster entry and its session.
--
-- Two earlier batches today (class ids 1, 2, 4-15, then 16-27) already ran and are recorded
-- in the git history of this file; those rows are gone.
--
-- ## WHY THIS ORDER
--
-- Children before parents, so no statement depends on a cascade and no row is
-- left orphaned by a half-applied file:
--
--     answers -> attempts -> grants -> pin counters -> windows
--             -> devices -> students -> roster entries -> classes
--
-- `students` is deleted BEFORE `roster_entries` deliberately: that key is ON
-- DELETE SET NULL, so removing the roster entry first would detach the student and
-- leave a real student row with no class - the one outcome that would actually
-- damage the teacher's data.
--
-- `classroom_pin_attempts_device` (migration 0009) is new since the first batch and
-- is deleted explicitly rather than relying on its CASCADE.
--
-- ## EVERY STATEMENT IS SCOPED BY THE SAME CLASS LIST
--
-- Each DELETE re-derives its rows from `class_id IN (...)` rather than from
-- hardcoded child ids, so the set cannot drift from the class list, and the final
-- DELETE additionally re-checks the name templates. There is no statement that
-- touches a teacher, a teacher session, a password hash, the assessment bank, a
-- migration record or a rate-limit bucket.
--
-- A local copy of every deleted row is in
-- cloudflare/.fixture-backup-20261016-120500.local.txt (gitignored) in case
-- anything here is found to have been misidentified.

-- 1. Per-answer rows for fixture attempts. The key is `attempt_pk`.
DELETE FROM official_attempt_answers
 WHERE attempt_pk IN (
   SELECT o.id FROM official_attempts o
     JOIN students s ON s.id = o.student_id
     JOIN roster_entries r ON r.id = s.roster_id
    WHERE r.class_id IN (28,29,30,31,32,33,34,35,36,37,38,39,40,41,42));

-- 2. The official attempts themselves.
DELETE FROM official_attempts
 WHERE student_id IN (
   SELECT s.id FROM students s
     JOIN roster_entries r ON r.id = s.roster_id
    WHERE r.class_id IN (28,29,30,31,32,33,34,35,36,37,38,39,40,41,42));

-- 3. Assessment grants issued against fixture classroom windows.
DELETE FROM assessment_grants
 WHERE classroom_session_id IN (
   SELECT id FROM classroom_sessions
    WHERE class_id IN (28,29,30,31,32,33,34,35,36,37,38,39,40,41,42));

-- 4. Failed-PIN counters for those windows, on both keys: the per-student table
--    (pre-existing) and the per-device one added in migration 0009.
DELETE FROM classroom_pin_attempts
 WHERE classroom_session_id IN (
   SELECT id FROM classroom_sessions
    WHERE class_id IN (28,29,30,31,32,33,34,35,36,37,38,39,40,41,42));

DELETE FROM classroom_pin_attempts_device
 WHERE classroom_session_id IN (
   SELECT id FROM classroom_sessions
    WHERE class_id IN (28,29,30,31,32,33,34,35,36,37,38,39,40,41,42));

-- 5. The classroom sessions themselves.
DELETE FROM classroom_sessions
 WHERE class_id IN (28,29,30,31,32,33,34,35,36,37,38,39,40,41,42);

-- 6. Device credentials bound to fixture students.
DELETE FROM devices
 WHERE student_id IN (
   SELECT s.id FROM students s
     JOIN roster_entries r ON r.id = s.roster_id
    WHERE r.class_id IN (28,29,30,31,32,33,34,35,36,37,38,39,40,41,42));

-- 7. Students. Before their roster entries, because that key is SET NULL.
DELETE FROM students
 WHERE roster_id IN (
   SELECT id FROM roster_entries
    WHERE class_id IN (28,29,30,31,32,33,34,35,36,37,38,39,40,41,42));

-- 8. Roster entries.
DELETE FROM roster_entries
 WHERE class_id IN (28,29,30,31,32,33,34,35,36,37,38,39,40,41,42);

-- 9. The fixture classes. The name templates are re-checked here as a second
--    gate: a class id that reached this file by mistake still cannot be deleted
--    unless its name is one of the templates the scripts emit.
DELETE FROM classes
 WHERE id IN (28,29,30,31,32,33,34,35,36,37,38,39,40,41,42)
   AND (display_name LIKE 'Live Verify %'
     OR display_name LIKE 'Live Entry %'
     OR display_name LIKE 'Live Board %'
     OR display_name LIKE 'E2E Harness %'
     OR display_name LIKE 'Probe Adopt %');
-- Rollback for migration 008.
--
-- SQLite 3.35+ can DROP COLUMN, but only when no other object depends on it.
-- Dropping the index first, then the columns, is what makes that true (the
-- same pattern as 005_attempt_attribution_down.sql).

DROP INDEX IF EXISTS ux_students_profile_id;
ALTER TABLE students DROP COLUMN grade;
ALTER TABLE students DROP COLUMN section;
ALTER TABLE students DROP COLUMN profile_id;
ALTER TABLE students DROP COLUMN registration_source;
ALTER TABLE roster_entries DROP COLUMN grade;
ALTER TABLE roster_entries DROP COLUMN section;

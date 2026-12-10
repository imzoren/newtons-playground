-- Phase 3B rollback for migration 005.
--
-- SQLite 3.35+ can DROP COLUMN, but only when no other object depends on it.
-- Dropping the index first, then the column, is what makes that true; the try
-- below is replaced by any environment that reports an older SQLite.

DROP INDEX IF EXISTS ix_oa_student_session;
ALTER TABLE official_attempts DROP COLUMN student_id;

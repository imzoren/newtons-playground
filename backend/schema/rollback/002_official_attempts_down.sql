-- Phase 3A rollback for migration 002.
--
-- ON DELETE CASCADE on official_attempt_answers means dropping the attempts
-- table removes its answers, so order is safe.

DROP INDEX IF EXISTS ux_oaa_once_per_question;
DROP TABLE IF EXISTS official_attempt_answers;
DROP INDEX IF EXISTS ix_oa_received;
DROP INDEX IF EXISTS ix_oa_student_session;
DROP TABLE IF EXISTS official_attempts;

-- Phase 1 rollback for migration 006.
--
-- `assessment_grants` first: it references `classroom_sessions`, and SQLite will
-- not drop a table another table's foreign key points at.
--
-- This destroys teacher-created assessment windows and any unspent grants. That
-- is the intended shape of a rollback for this feature - there is no historical
-- data to preserve, because a window is configuration and a grant is a
-- capability, unlike `official_attempts`, which is a record and is never
-- dropped by any rollback here.

DROP INDEX IF EXISTS ix_ag_student_session;
DROP INDEX IF EXISTS ix_ag_token;
DROP TABLE IF EXISTS assessment_grants;

DROP INDEX IF EXISTS ix_cpa_lookup;
DROP TABLE IF EXISTS classroom_pin_attempts;

DROP INDEX IF EXISTS ix_cs_content_session;
DROP INDEX IF EXISTS ix_cs_class;
DROP TABLE IF EXISTS classroom_sessions;

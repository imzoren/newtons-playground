-- Phase 3A rollback for migration 001.
--
-- Applied in reverse order (003 down, 002 down, 001 down). Drops are ordered so
-- no foreign key is left dangling. ON DELETE RESTRICT on the bank version means
-- an attempt still referencing a bank version blocks its removal - so on a
-- database with real attempts, 001 down must be run after 002 down.

DROP INDEX IF EXISTS ix_aq_session;
DROP TABLE IF EXISTS assessment_questions;
DROP TABLE IF EXISTS assessment_sessions;
DROP TABLE IF EXISTS assessment_versions;

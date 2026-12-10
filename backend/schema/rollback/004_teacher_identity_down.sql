-- Phase 3B rollback for migration 004.
--
-- Dropped in reverse dependency order: devices reference students, students
-- reference roster_entries, roster_entries reference classes, classes reference
-- teachers. Dropping them in any other order leaves a dangling foreign key.

DROP TABLE IF EXISTS devices;
DROP TABLE IF EXISTS students;
DROP TABLE IF EXISTS roster_entries;
DROP TABLE IF EXISTS classes;
DROP TABLE IF EXISTS teacher_sessions;
DROP INDEX IF EXISTS ix_teachers_created_at;
DROP INDEX IF EXISTS ux_teachers_email_lower;
DROP INDEX IF EXISTS ix_sessions_teacher;
DROP INDEX IF EXISTS ix_sessions_token;
DROP INDEX IF EXISTS ix_classes_teacher;
DROP INDEX IF EXISTS ix_roster_class;
DROP TABLE IF EXISTS teachers;

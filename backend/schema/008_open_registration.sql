-- ===========================================================================
-- Migration 008: open (class-free) student registration.
--
-- Mirrors the deployed Cloudflare backend: a learner may register with a
-- persistent profile_id, a display name, grade/section and a device_uid,
-- without a class code or PIN. Such a student has roster_id NULL and is
-- distinguished by profile_id IS NOT NULL / registration_source = 'open'.
-- Class students keep registration_source = 'class' (the default).
-- ===========================================================================

ALTER TABLE students
    ADD COLUMN grade TEXT NULL;

ALTER TABLE students
    ADD COLUMN section TEXT NULL;

ALTER TABLE students
    ADD COLUMN profile_id TEXT NULL;

ALTER TABLE students
    ADD COLUMN registration_source TEXT NOT NULL DEFAULT 'class';

ALTER TABLE roster_entries
    ADD COLUMN grade TEXT NULL;

ALTER TABLE roster_entries
    ADD COLUMN section TEXT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS ux_students_profile_id
    ON students (profile_id)
    WHERE profile_id IS NOT NULL;

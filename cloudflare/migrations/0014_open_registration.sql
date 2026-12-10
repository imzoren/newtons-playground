-- Open student registration (no class code/PIN). Idempotent by profile_id.
ALTER TABLE students ADD COLUMN profile_id TEXT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS ux_students_profile_id ON students(profile_id) WHERE profile_id IS NOT NULL;
ALTER TABLE students ADD COLUMN registration_source TEXT NOT NULL DEFAULT 'class';

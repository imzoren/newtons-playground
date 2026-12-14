-- Roll back 009_teacher_usernames.
DROP INDEX IF EXISTS ux_teachers_username_lower;

ALTER TABLE teachers DROP COLUMN username;

-- Teacher usernames: additive, nullable, case-insensitive unique.
-- Existing teachers keep email login working (API accepts email or username);
-- a username is assigned explicitly (e.g. administrator provisioning) and is
-- never derived from an email address automatically.

ALTER TABLE teachers ADD COLUMN username TEXT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS ux_teachers_username_lower
    ON teachers (lower(username)) WHERE username IS NOT NULL;

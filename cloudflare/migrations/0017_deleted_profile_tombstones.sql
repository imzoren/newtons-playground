-- Permanent profile-id tombstones.
--
-- When a student account is permanently deleted, its client-generated
-- profile_id is tombstoned here in the SAME atomic batch as the deletion
-- (see dashboard.deleteStudent). Open registration refuses any replay of a
-- tombstoned profile_id, so a deleted account can never be silently
-- recreated by a pending-registration retry or a replayed request.
--
-- Minimum data only: the profile_id itself (a random client-generated
-- lookup key, never displayed to students) and the deletion timestamp.
-- No names, grades, PIN material or credentials are retained. Rows are
-- write-once: no code path updates or deletes them.
CREATE TABLE IF NOT EXISTS deleted_profile_tombstones (
    profile_id TEXT PRIMARY KEY,
    deleted_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);

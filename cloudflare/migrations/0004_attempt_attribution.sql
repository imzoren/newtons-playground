-- Newton's Playground - Cloudflare D1 schema, migration 4.
--
-- Attempt attribution. Ported from backend/schema/005_attempt_attribution.sql.
--
-- `student_id` is the roster-linked student resolved server-side from the device
-- credential. It is NEVER read from the request. `student_uid` above it holds the
-- server-assigned handle; the value the client declared is not persisted.
--
-- The local schema names this index ix_oa_student_session, which migration 2 has
-- already taken on (student_uid, ...). Creating it a second time with
-- IF NOT EXISTS is a no-op on SQLite, so in the local database the name ends up
-- on the (student_id, ...) version. Naming them correctly here means this schema
-- ends up with the same two indexes the local one actually has.

ALTER TABLE official_attempts
    ADD COLUMN student_id INTEGER NULL REFERENCES students(id);

CREATE INDEX IF NOT EXISTS ix_oa_student_session
    ON official_attempts (student_id, session_no, server_received_at DESC);
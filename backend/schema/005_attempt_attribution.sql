-- ===========================================================================
-- Phase 3A migration 005: attribute an attempt to a roster-linked student.
--
-- This ADDS a nullable column. Every Phase 3A field, its type, its constraints
-- and its meaning are unchanged, so every attempt already recorded remains
-- exactly as valid after this migration as before it, and a request that carries
-- no device credential stores `student_id = NULL` precisely as Phase 3A did.
--
-- ## WHY NULLABLE RATHER THAN NOT-NULL
--
-- Phase 3A attempts have no roster link - they predate enrollment, and they must
-- not be back-filled or guessed at. Making the column NOT NULL would either have
-- to invent a student for them or refuse to load them, and both would be a
-- silent rewrite of records that cannot be re-earned.
--
-- ## WHY IT IS NOT DERIVED FROM THE REQUEST
--
-- `student_uid` and `device_uid` come from the client; `student_id` does not.
-- It is resolved server-side from the device credential presented with the
-- request, so a bound installation cannot attribute its attempts to a student it
-- is not linked to. See app/server.py.
-- ===========================================================================

ALTER TABLE official_attempts
    ADD COLUMN student_id INTEGER NULL REFERENCES students(id);

-- The dashboard read pattern: one student's attempts for one session, newest
-- received first.
CREATE INDEX IF NOT EXISTS ix_oa_student_session
    ON official_attempts (student_id, session_no, server_received_at DESC);

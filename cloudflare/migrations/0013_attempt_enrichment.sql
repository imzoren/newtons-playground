-- Newton's Playground - D1 schema, migration 13: attempt enrichment.
--
-- WHY THESE COLUMNS EXIST (Phase 1, approved 2026-11-11)
--
-- The teacher dashboard must be able to answer "what did this learner do, and
-- when, and in which activity" without guessing from the attempt id or the
-- client's own numbers. The server already stores the authoritative score; these
-- four columns store the provenance and ordering facts around it:
--
--   activity_type     - what kind of activity produced the row. V1 synchronizes
--                       official Progress Checks ONLY (practice/challenge/
--                       simulation stay device-local by decision), so every row
--                       this migration can ever see is 'progress_check'; the
--                       column and its CHECK exist so a later phase has a place
--                       to record a second activity without another migration.
--                       The value is FIXED server-side; a client cannot choose it.
--   xp_earned         - the device's own XP award for the run, recorded as
--                       ADVISORY metadata. The server never recomputes, ranks or
--                       trusts it; a missing value is NULL, never zero, because
--                       "no XP recorded" and "zero XP" are different facts.
--   attempt_number    - 1-based ordinal of this attempt within
--                       (student, law, session). Computed by the server at
--                       insert; never accepted from the client. NULL for rows
--                       written before this column existed.
--   completion_status - whether the run was finished. V1 records only completed
--                       Progress Checks, so the default is 'completed'; the CHECK
--                       leaves room for an explicit 'abandoned' record later
--                       without a schema change.
--
-- ADDITIVE AND NON-DESTRUCTIVE: four ADD COLUMNs (two with defaults that every
-- existing row satisfies) and two indexes. No table is dropped, renamed or
-- rebuilt; no existing column, row or attempt id is touched. Historical rows
-- keep their meaning: activity_type reads 'progress_check' (true - every row
-- was an official Progress Check), attempt_number stays NULL until backfilled
-- by a future, separately-approved pass, and xp_earned/completion_status take
-- their defaults.

ALTER TABLE official_attempts
    ADD COLUMN activity_type TEXT NOT NULL DEFAULT 'progress_check'
        CONSTRAINT official_attempts_activity_known
        CHECK (activity_type IN ('progress_check', 'practice', 'simulation',
                                 'lesson', 'discussion'));

ALTER TABLE official_attempts
    ADD COLUMN xp_earned INTEGER NULL;

ALTER TABLE official_attempts
    ADD COLUMN attempt_number INTEGER NULL;

ALTER TABLE official_attempts
    ADD COLUMN completion_status TEXT NOT NULL DEFAULT 'completed'
        CONSTRAINT official_attempts_completion_known
        CHECK (completion_status IN ('completed', 'abandoned'));

-- Filtering the results table by activity type (the dashboard's activity
-- filter) without a scan.
CREATE INDEX IF NOT EXISTS ix_oa_activity
    ON official_attempts (activity_type);

-- The per-student attempt counter's read pattern, and the dashboard's
-- "one learner's attempts over time" query.
CREATE INDEX IF NOT EXISTS ix_oa_student_v
    ON official_attempts (student_id, law_id, session_no, server_received_at);

-- Separate Learning Activity Performance. NOT official Progress Check.
-- Official `official_attempts` remains untouched. Student identity is
-- server-resolved `student_id`; client identity fields are not authority.
--
-- SCHEMA RECONCILIATION (2026-12-10): this file previously declared an
-- `attempt_id`-shaped table that the Worker write path never matched:
-- `store.js` has always written the `activity_id` shape below, which is
-- also the shape deployed staging carries (applied there out-of-band as
-- `0014_learning_activity_attempts.sql`, a file that never existed in this
-- repo). A database built solely from the old text of this migration
-- therefore failed every learning-activity insert at the first SELECT.
-- The deployed/Worker shape is now the canonical repo schema, so fresh
-- databases build the table the Worker actually writes. Dashboard reads
-- (`dashboard.js` normalizeLearningRow) stay dual-shape tolerant, and
-- deployed databases need no change: staging already carries this shape.
-- One deliberate widening vs the deployed staging DDL: session_no accepts
-- 0..8 here to match `payload.parseLearningActivity` (the deployed table
-- restricts to 1..8; tightening an existing database is a separate,
-- separately-approved change).
CREATE TABLE IF NOT EXISTS learning_activity_attempts (
    id                 INTEGER   PRIMARY KEY AUTOINCREMENT,
    activity_id        TEXT      NOT NULL UNIQUE
                       CONSTRAINT laa_id_shape CHECK (length(activity_id) > 0),
    student_id         INTEGER   NOT NULL REFERENCES students(id) ON DELETE CASCADE,
    student_uid        TEXT      NULL,
    class_id           INTEGER   NULL REFERENCES classes(id) ON DELETE SET NULL,
    device_id          INTEGER   NULL,
    device_uid         TEXT      NULL,
    law_id             TEXT      NOT NULL
                       CONSTRAINT laa_law_known
                       CHECK (law_id IN ('first','second','third','mixed')),
    session_no         INTEGER   NULL
                       CONSTRAINT laa_session_range
                       CHECK (session_no IS NULL OR session_no BETWEEN 0 AND 8),
    activity_type      TEXT      NOT NULL
                       CONSTRAINT laa_activity_known
                       CHECK (activity_type IN (
                           'simulation','discussion','practice','challenge',
                           'progress_check','lesson','vocabulary','other')),
    activity_name      TEXT      NULL,
    scoring            TEXT      NOT NULL
                       CONSTRAINT laa_scoring_known
                       CHECK (scoring IN ('scored','completion_only')),
    score              REAL      NULL CHECK (score IS NULL OR score >= 0),
    max_score          REAL      NULL CHECK (max_score IS NULL OR max_score > 0),
    percentage         REAL      NULL CHECK (percentage IS NULL OR percentage BETWEEN 0 AND 100),
    points             REAL      NULL CHECK (points IS NULL OR points >= 0),
    max_points         REAL      NULL CHECK (max_points IS NULL OR max_points >= 0),
    completed          INTEGER   NOT NULL DEFAULT 1 CHECK (completed IN (0,1)),
    completed_at_ms    INTEGER   NULL CHECK (completed_at_ms IS NULL OR completed_at_ms >= 0),
    client_taken_at_ms INTEGER   NULL CHECK (client_taken_at_ms IS NULL OR client_taken_at_ms >= 0),
    server_received_at TEXT      NOT NULL
                       DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ','now')),
    app_version        TEXT      NULL,
    sync_status        TEXT      NOT NULL DEFAULT 'synced'
                       CONSTRAINT laa_sync_known CHECK (sync_status IN ('synced','pending','failed')),
    payload_hash       TEXT      NOT NULL
                       CONSTRAINT laa_hash_shape CHECK (length(payload_hash) = 64),
    details            TEXT      NULL,
    -- a scored row must carry a real score + maximum; a completion row must not
    CONSTRAINT laa_scored_shape CHECK (
        scoring <> 'scored' OR (score IS NOT NULL AND max_score IS NOT NULL AND score <= max_score)
    ),
    CONSTRAINT laa_completion_shape CHECK (
        scoring <> 'completion_only'
        OR (score IS NULL AND max_score IS NULL AND percentage IS NULL
            AND points IS NULL AND max_points IS NULL)
    )
);

CREATE INDEX IF NOT EXISTS ix_laa_received
    ON learning_activity_attempts (server_received_at DESC);
CREATE INDEX IF NOT EXISTS ix_laa_student
    ON learning_activity_attempts (student_id, server_received_at DESC);
CREATE INDEX IF NOT EXISTS ix_laa_class
    ON learning_activity_attempts (class_id, server_received_at DESC);
CREATE INDEX IF NOT EXISTS ix_laa_law_session
    ON learning_activity_attempts (law_id, session_no);
CREATE INDEX IF NOT EXISTS ix_laa_activity
    ON learning_activity_attempts (activity_type);
CREATE INDEX IF NOT EXISTS ix_laa_student_law_session
    ON learning_activity_attempts (student_id, law_id, session_no, server_received_at);

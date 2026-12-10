-- Separate Learning Activity Performance. NOT official Progress Check.
-- Official `official_attempts` remains untouched. Student identity is
-- server-resolved `student_id`; client identity fields are not authority.
CREATE TABLE IF NOT EXISTS learning_activity_attempts (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    attempt_id TEXT NOT NULL UNIQUE CHECK (length(attempt_id) > 0),
    student_id INTEGER NULL REFERENCES students(id),
    student_uid TEXT NULL,
    device_uid TEXT NULL,
    profile_local_id TEXT NULL,
    law_id TEXT NOT NULL CHECK (law_id IN ('first','second','third')),
    session_no INTEGER NOT NULL CHECK (session_no BETWEEN 0 AND 8),
    activity_name TEXT NOT NULL CHECK (length(activity_name) > 0),
    activity_type TEXT NOT NULL DEFAULT 'other' CHECK (length(activity_type) > 0),
    not_scored INTEGER NOT NULL DEFAULT 1 CHECK (not_scored IN (0,1)),
    score_earned REAL NULL CHECK (score_earned IS NULL OR score_earned >= 0),
    max_score REAL NULL CHECK (max_score IS NULL OR max_score > 0),
    pct INTEGER NULL CHECK (pct IS NULL OR (pct BETWEEN 0 AND 100)),
    correct_count INTEGER NULL CHECK (correct_count IS NULL OR correct_count >= 0),
    incorrect_count INTEGER NULL CHECK (incorrect_count IS NULL OR incorrect_count >= 0),
    completion_status TEXT NOT NULL DEFAULT 'completed',
    started_at_ms INTEGER NULL CHECK (started_at_ms IS NULL OR started_at_ms >= 0),
    completed_at_ms INTEGER NULL CHECK (completed_at_ms IS NULL OR completed_at_ms >= 0),
    client_taken_at_ms INTEGER NULL CHECK (client_taken_at_ms IS NULL OR client_taken_at_ms >= 0),
    server_received_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ','now')),
    app_version TEXT NULL,
    xp_earned INTEGER NULL,
    payload_hash TEXT NOT NULL CHECK (length(payload_hash) = 64),
    metadata TEXT NOT NULL DEFAULT '{}',
    CHECK (score_earned IS NULL OR max_score IS NULL OR score_earned <= max_score),
    CHECK ((not_scored = 1 AND score_earned IS NULL AND max_score IS NULL AND pct IS NULL)
        OR (not_scored = 0 AND score_earned IS NOT NULL AND max_score IS NOT NULL))
);

CREATE INDEX IF NOT EXISTS ix_laa_student ON learning_activity_attempts(student_id, server_received_at DESC);
CREATE INDEX IF NOT EXISTS ix_laa_class ON learning_activity_attempts(student_id, law_id, session_no);
CREATE INDEX IF NOT EXISTS ix_laa_law_session ON learning_activity_attempts(law_id, session_no);
CREATE INDEX IF NOT EXISTS ix_laa_received ON learning_activity_attempts(server_received_at DESC);
CREATE INDEX IF NOT EXISTS ix_laa_attempt ON learning_activity_attempts(attempt_id);

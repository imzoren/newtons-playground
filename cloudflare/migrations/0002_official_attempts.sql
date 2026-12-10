-- Newton's Playground - Cloudflare D1 schema, migration 2.
--
-- Official attempts. Ported from backend/schema/002_official_attempts.sql.
--
-- D1 NOTE: the local schema creates `ix_oa_student_session` here on
-- (student_uid, ...) and then creates it AGAIN in migration 4 on
-- (student_id, ...). Both use IF NOT EXISTS, so on SQLite the second is silently
-- ignored and the index that survives under that name is the (student_id, ...)
-- one. Migration 5 below names them correctly instead, so the indexes the local
-- database actually ends up with are the indexes this one ends up with. The
-- resulting index set is identical.

CREATE TABLE IF NOT EXISTS official_attempts (
    id                   INTEGER   PRIMARY KEY AUTOINCREMENT,
    attempt_id           TEXT      NOT NULL UNIQUE
                         CONSTRAINT official_attempts_id_shape CHECK (length(attempt_id) > 0),
    student_uid          TEXT      NOT NULL
                         CONSTRAINT official_attempts_uid_shape CHECK (length(student_uid) > 0),
    device_uid           TEXT      NULL,
    law_id               TEXT      NOT NULL
                         CONSTRAINT official_attempts_law_known CHECK (law_id IN ('first','second','third')),
    session_no           INTEGER   NOT NULL CHECK (session_no BETWEEN 1 AND 8),
    correct_count        INTEGER   NOT NULL CHECK (correct_count >= 0),
    total_count          INTEGER   NOT NULL CHECK (total_count > 0),
    pct                  INTEGER   NOT NULL CHECK (pct BETWEEN 0 AND 100),
    perfect              INTEGER   NOT NULL CHECK (perfect IN (0, 1)),
    assessment_version   TEXT      NOT NULL REFERENCES assessment_versions(version)
                              ON DELETE RESTRICT ON UPDATE CASCADE,
    client_taken_at_ms   INTEGER   NULL
                         CONSTRAINT official_attempts_taken_unsigned
                             CHECK (client_taken_at_ms IS NULL OR client_taken_at_ms >= 0),
    server_received_at   TEXT      NOT NULL
                         DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    app_version          TEXT      NULL,
    payload_hash         TEXT      NOT NULL
                         CONSTRAINT official_attempts_hash_shape CHECK (length(payload_hash) = 64),
    claim_correct        INTEGER   NULL CHECK (claim_correct >= 0),
    claim_total          INTEGER   NULL CHECK (claim_total >= 0),
    claim_pct            INTEGER   NULL CHECK (claim_pct BETWEEN 0 AND 100),
    claim_perfect        INTEGER   NULL CHECK (claim_perfect IN (0, 1)),
    CONSTRAINT official_attempts_score_in_range CHECK (correct_count <= total_count)
);

CREATE INDEX IF NOT EXISTS ix_oa_received
    ON official_attempts (server_received_at DESC);

CREATE TABLE IF NOT EXISTS official_attempt_answers (
    attempt_pk      INTEGER   NOT NULL REFERENCES official_attempts(id)
                        ON DELETE CASCADE ON UPDATE CASCADE,
    qid             TEXT      NOT NULL,
    q_index         INTEGER   NOT NULL CHECK (q_index >= 0),
    selected_idx    INTEGER   NOT NULL CHECK (selected_idx >= 0),
    is_correct      INTEGER   NOT NULL CHECK (is_correct IN (0, 1)),
    PRIMARY KEY (attempt_pk, qid)
);

CREATE UNIQUE INDEX IF NOT EXISTS ux_oaa_once_per_question
    ON official_attempt_answers (attempt_pk, q_index);
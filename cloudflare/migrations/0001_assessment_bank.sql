-- Newton's Playground - Cloudflare D1 schema, migration 1.
--
-- The authoritative question bank. Ported verbatim from
-- backend/schema/001_assessment_bank.sql.
--
-- WHAT IS STORED: a question's id, its session, its law, its position in the
-- session, its option count and its correct option index. No question text, no
-- option text, no explanation: the server needs none of those to verify an
-- answer, and duplicating them would create a second place for the approved
-- material to drift.

CREATE TABLE IF NOT EXISTS assessment_versions (
    version         TEXT     PRIMARY KEY,
    source_file     TEXT     NOT NULL,
    question_count  INTEGER  NOT NULL CHECK (question_count >= 0),
    session_count   INTEGER  NOT NULL CHECK (session_count >= 0),
    loaded_at       TEXT     NOT NULL
        DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);

CREATE TABLE IF NOT EXISTS assessment_sessions (
    version         TEXT     NOT NULL REFERENCES assessment_versions(version)
                        ON DELETE RESTRICT ON UPDATE CASCADE,
    session_no      INTEGER  NOT NULL CHECK (session_no BETWEEN 1 AND 8),
    law_id          TEXT     NOT NULL
                    CONSTRAINT assessment_sessions_law_known
                        CHECK (law_id IN ('first', 'second', 'third')),
    question_count  INTEGER  NOT NULL CHECK (question_count >= 0),
    PRIMARY KEY (version, session_no)
);

CREATE TABLE IF NOT EXISTS assessment_questions (
    version         TEXT     NOT NULL REFERENCES assessment_versions(version)
                        ON DELETE RESTRICT ON UPDATE CASCADE,
    qid             TEXT     NOT NULL,
    session_no      INTEGER  NOT NULL CHECK (session_no BETWEEN 1 AND 8),
    law_id          TEXT     NOT NULL,
    q_index         INTEGER  NOT NULL CHECK (q_index >= 0),
    option_count    INTEGER  NOT NULL CHECK (option_count >= 2),
    correct_idx     INTEGER  NOT NULL CHECK (correct_idx >= 0),
    PRIMARY KEY (version, qid),
    CONSTRAINT assessment_questions_correct_in_range CHECK (correct_idx < option_count),
    CONSTRAINT assessment_questions_qid_shape CHECK (length(qid) > 0),
    FOREIGN KEY (version, session_no)
        REFERENCES assessment_sessions (version, session_no)
        ON DELETE CASCADE ON UPDATE CASCADE
);

CREATE INDEX IF NOT EXISTS ix_aq_session
    ON assessment_questions (version, session_no, q_index);
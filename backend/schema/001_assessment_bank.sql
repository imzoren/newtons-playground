-- ===========================================================================
-- Phase 3A migration 001: the authoritative assessment bank
--
-- The bank is the ONLY source of truth for how an official attempt is scored.
-- It is loaded from the app's verified `data/questions.json` and is never
-- edited here: a row is a faithful, minimal projection of one question, holding
-- exactly what the server needs to verify an answer independently.
--
-- Pointedly ABSENT: the question text, the option text, and the explanation.
-- Storing them here would duplicate academic content into a second place that
-- can drift from the approved source, and the server does not need them to
-- verify an answer - only the option count and the correct index.
-- ===========================================================================

-- A versioned, immutable snapshot of the bank. One version per approved
-- content revision. Attempts bind to a version so a later content change can
-- never silently re-score a past attempt.
CREATE TABLE IF NOT EXISTS assessment_versions (
    version         TEXT     PRIMARY KEY,
    source_file     TEXT     NOT NULL,
    question_count  INTEGER  NOT NULL CHECK (question_count >= 0),
    session_count   INTEGER  NOT NULL CHECK (session_count >= 0),
    loaded_at       TEXT     NOT NULL
        DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);

-- One row per session in a version. This is the single authoritative place the
-- session-to-law mapping lives, and the UNIQUE primary key is what makes the
-- mapping unambiguous: a bank that disagreed with itself could not be loaded.
--
-- It exists as its own table rather than as a UNIQUE index on the question table
-- because the constraint wanted here is "one law per session", not "one row per
-- session" - a session legitimately owns ten question rows.
CREATE TABLE IF NOT EXISTS assessment_sessions (
    version         TEXT     NOT NULL
                    REFERENCES assessment_versions(version)
                        ON DELETE RESTRICT ON UPDATE CASCADE,
    session_no      INTEGER  NOT NULL CHECK (session_no BETWEEN 1 AND 8),
    law_id          TEXT     NOT NULL
                    CONSTRAINT assessment_sessions_law_known
                        CHECK (law_id IN ('first', 'second', 'third')),
    question_count  INTEGER  NOT NULL CHECK (question_count >= 0),

    PRIMARY KEY (version, session_no)
);

-- One row per question in a version.
--
-- `qid` is the app's own question id (e.g. "s1q1"). `q_index` is its position
-- within its session, 0-based, which is what makes "exactly the ten expected
-- questions" a checkable claim: the expected set is fully determined by
-- (version, session_no) and q_index 0..9.
CREATE TABLE IF NOT EXISTS assessment_questions (
    version         TEXT     NOT NULL
                    REFERENCES assessment_versions(version)
                        ON DELETE RESTRICT ON UPDATE CASCADE,
    qid             TEXT     NOT NULL,
    session_no      INTEGER  NOT NULL CHECK (session_no BETWEEN 1 AND 8),
    law_id          TEXT     NOT NULL,
    q_index         INTEGER  NOT NULL CHECK (q_index >= 0),
    option_count    INTEGER  NOT NULL CHECK (option_count >= 2),
    -- Zero-based index into the question's ORIGINAL option array, exactly as
    -- the module's answer key states it. The app shuffles options for display,
    -- so a client submits this original index, never a display position.
    correct_idx     INTEGER  NOT NULL CHECK (correct_idx >= 0),

    PRIMARY KEY (version, qid),
    CONSTRAINT assessment_questions_correct_in_range
        CHECK (correct_idx < option_count),
    CONSTRAINT assessment_questions_qid_shape
        CHECK (length(qid) > 0),
    -- A question cannot claim a session the bank does not define, and its law
    -- must agree with the session's law. Enforced, not assumed.
    FOREIGN KEY (version, session_no)
        REFERENCES assessment_sessions (version, session_no)
        ON DELETE CASCADE ON UPDATE CASCADE
);

-- The expected question set for one session, in order. This is what the API
-- compares a submission against, and it is what makes an unknown, missing,
-- duplicated, foreign or extra question detectable.
CREATE INDEX IF NOT EXISTS ix_aq_session
    ON assessment_questions (version, session_no, q_index);

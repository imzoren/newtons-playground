-- Newton's Playground - Cloudflare D1 schema, migration 5.
--
-- Classroom assessment windows, PIN throttles and assessment grants. Ported from
-- backend/schema/006_classroom_sessions.sql.
--
-- WHY A GRANT AND NOT THE PIN ITSELF
--
-- The classroom PIN is shared by an entire class, so it is replayable: whoever
-- holds it could otherwise write unlimited official attempts, from any device,
-- for any student, for as long as the window lasted. The grant converts a shared
-- secret into a scoped capability:
--
--   bound to the student  resolved server-side from the device credential
--   bound to the device   so a released device cannot spend it
--   bound to the window   so a different window cannot use it
--   short-lived           never outlives the window's own close time
--   single-use            consumed atomically with the attempt it permits
--   generation-stamped   rotating the PIN invalidates it immediately
--
-- Rotation is why `pin_generation` exists rather than simply overwriting
-- `pin_hash`. A grant records the generation it was minted under, so a rotation
-- invalidates every outstanding grant WITHOUT deleting the row - the record of
-- who authorized what, and when, is evidence and has to survive.

CREATE TABLE IF NOT EXISTS classroom_sessions (
    id                   INTEGER   PRIMARY KEY AUTOINCREMENT,
    class_id             INTEGER   NOT NULL REFERENCES classes(id)
                             ON DELETE CASCADE ON UPDATE CASCADE,
    label                TEXT      NOT NULL
                             CONSTRAINT classroom_sessions_label_shape CHECK (length(label) > 0),
    assessment_version   TEXT      NOT NULL,
    content_session_no   INTEGER   NOT NULL
                             CONSTRAINT classroom_sessions_session_range
                                 CHECK (content_session_no BETWEEN 1 AND 8),
    question_count       INTEGER   NOT NULL
                             CONSTRAINT classroom_sessions_has_questions CHECK (question_count > 0),
    opens_at             TEXT      NOT NULL,
    closes_at            TEXT      NOT NULL,
    status               TEXT      NOT NULL DEFAULT 'active'
                             CONSTRAINT classroom_sessions_status_known
                                 CHECK (status IN ('active', 'closed', 'revoked')),
    pin_hash             TEXT      NOT NULL,
    pin_generation       INTEGER   NOT NULL DEFAULT 1
                             CONSTRAINT classroom_sessions_generation_positive CHECK (pin_generation >= 1),
    created_at           TEXT      NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    updated_at           TEXT      NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    CONSTRAINT classroom_sessions_window_ordered CHECK (opens_at < closes_at),
    FOREIGN KEY (assessment_version, content_session_no)
        REFERENCES assessment_sessions (version, session_no)
            ON DELETE RESTRICT ON UPDATE CASCADE
);

-- WHY FAILED PIN ATTEMPTS ARE COUNTED PER (STUDENT, WINDOW)
--
-- The obvious place to count a wrong PIN is on the window. In a classroom that
-- is a disaster: one mistyped PIN would lock out all thirty learners at the board
-- at once, turning the rate limiter into a weapon aimed at the teacher's own
-- lesson. So this table is keyed on the PAIR, derived from the device credential
-- rather than from anything the client sent. One confused tablet is slowed down;
-- thirty learners each mistyping once are not affected.
CREATE TABLE IF NOT EXISTS classroom_pin_attempts (
    classroom_session_id INTEGER NOT NULL REFERENCES classroom_sessions(id)
                             ON DELETE CASCADE ON UPDATE CASCADE,
    student_id           INTEGER NOT NULL REFERENCES students(id)
                             ON DELETE CASCADE ON UPDATE CASCADE,
    failed_attempts      INTEGER NOT NULL DEFAULT 0
                             CONSTRAINT classroom_pin_attempts_nonneg CHECK (failed_attempts >= 0),
    blocked_until        TEXT    NULL,
    updated_at           TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    PRIMARY KEY (classroom_session_id, student_id)
);
CREATE INDEX IF NOT EXISTS ix_cpa_lookup ON classroom_pin_attempts (classroom_session_id, student_id);
CREATE INDEX IF NOT EXISTS ix_cs_class ON classroom_sessions (class_id, created_at DESC);
CREATE INDEX IF NOT EXISTS ix_cs_content_session
    ON classroom_sessions (assessment_version, content_session_no, status);

CREATE TABLE IF NOT EXISTS assessment_grants (
    id                   INTEGER   PRIMARY KEY AUTOINCREMENT,
    grant_token_hash     TEXT      NOT NULL UNIQUE
                             CONSTRAINT assessment_grants_hash_shape CHECK (length(grant_token_hash) = 64),
    classroom_session_id INTEGER   NOT NULL REFERENCES classroom_sessions(id)
                             ON DELETE CASCADE ON UPDATE CASCADE,
    student_id           INTEGER   NOT NULL REFERENCES students(id)
                             ON DELETE CASCADE ON UPDATE CASCADE,
    device_id            INTEGER   NOT NULL REFERENCES devices(id)
                             ON DELETE CASCADE ON UPDATE CASCADE,
    pin_generation       INTEGER   NOT NULL
                             CONSTRAINT assessment_grants_generation_positive CHECK (pin_generation >= 1),
    issued_at            TEXT      NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    expires_at           TEXT      NOT NULL,
    consumed_at          TEXT      NULL,
    consumed_attempt_id  TEXT      NULL,
    CONSTRAINT assessment_grants_single_use
        CHECK ((consumed_at IS NULL AND consumed_attempt_id IS NULL)
               OR (consumed_at IS NOT NULL AND consumed_attempt_id IS NOT NULL))
);
CREATE INDEX IF NOT EXISTS ix_ag_token          ON assessment_grants (grant_token_hash);
CREATE INDEX IF NOT EXISTS ix_ag_student_session
    ON assessment_grants (student_id, classroom_session_id, issued_at DESC);
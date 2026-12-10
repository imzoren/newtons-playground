-- ===========================================================================
-- Phase 1 migration 006: teacher-managed classroom assessment sessions, and
-- the single-use assessment grants they authorize.
--
-- ## "CLASSROOM SESSION" IS NOT A CONTENT SESSION
--
-- This is the single most important naming decision in the file, and the two
-- things are deliberately kept apart:
--
--   content_session_no   a unit of Newton's Laws content. Sessions 1-4 and 6-7
--                        hold ten approved questions each; 5 and 8 are
--                        structural placeholders that hold none. It exists in
--                        `assessment_sessions` and is fixed by the bank.
--
--   classroom_session    a TEACHER'S assessment WINDOW: "Period 3, Tuesday,
--                        Newton's First Law Session 1", open from 09:00 to
--                        10:00 and revocable at any moment. It exists in the
--                        table below and changes every lesson.
--
-- A classroom session REFERENCES a content session and authorizes exactly ONE
-- of them. It never becomes one, and it never carries questions of its own.
--
-- ## WHY EXACTLY ONE CONTENT SESSION
--
-- One window = one content session, deliberately. A window spanning two content
-- sessions would need a many-to-many grant: one PIN authorizing two independent
-- ten-question sets, and one grant either covering both (so spending it on the
-- first silently consumed the second) or neither (so the client had to request
-- two grants with one PIN). Both are worse than a teacher opening two windows,
-- which they can already do, and which reads correctly on a dashboard: "Period 3
-- measured First Law Session 1" rather than "Period 3 measured two things".
--
-- ## WHY `law_id` IS NOT A COLUMN HERE
--
-- The law that owns a content session is already an authoritative fact in
-- `assessment_sessions`, and `verify_attempt` reads it from there. Storing a
-- second copy on the classroom session would create exactly the drift this
-- codebase refuses elsewhere (see app/structure.py, which duplicates the app's
-- session table *on purpose* so a test can police it). So it is derived by
-- joining the bank, and the "law/session mismatch" class of bug cannot be
-- represented in the first place.
--
-- ## WHY `question_count > 0` IS A CHECK CONSTRAINT
--
-- Sessions 5 and 8 must never be assessable, and `verify_attempt` already
-- refuses them. Repeating that here makes the guarantee structural rather than
-- dependent on a code path staying called: `question_count` is copied from the
-- bank at creation, so a session that holds no questions cannot even be created.
-- The foreign key below is the other half - it refuses any (version, session)
-- pair the bank does not define at all.
--
-- ## NO PLAINTEXT PINS, NO PLAINTEXT GRANTS
--
-- `pin_hash` is PBKDF2-HMAC-SHA256 with a per-session salt, exactly like a
-- roster entry's. `grant_token_hash` is a SHA-256 digest of an opaque token, so
-- a database leak yields neither a usable PIN nor a usable grant.
--
-- ## PIN ROTATION IS A GENERATION COUNTER, NOT A DELETE
--
-- `pin_generation` increments on every rotation and every grant records the
-- generation it was issued under. A grant therefore cannot outlive the PIN that
-- authorized it: rotating the PIN invalidates every grant already outstanding,
-- for new assessments, without deleting the rows - the audit trail of who
-- authorized what, and when, has to survive.
-- ===========================================================================

CREATE TABLE IF NOT EXISTS classroom_sessions (
    id                   INTEGER   PRIMARY KEY AUTOINCREMENT,

    -- Ownership. Derived through the class, exactly as `roster_entries` does:
    -- a classroom session belongs to a teacher *through their class*, and
    -- storing a second `teacher_id` here would be a second source of truth that
    -- could disagree with `classes.teacher_id`.
    class_id             INTEGER   NOT NULL
                         REFERENCES classes(id)
                             ON DELETE CASCADE ON UPDATE CASCADE,

    -- What a teacher reads on a dashboard: "Period 3 - Tuesday".
    label                TEXT      NOT NULL
                         CONSTRAINT classroom_sessions_label_shape
                             CHECK (length(label) > 0),

    -- The bank revision this window assesses against. Stored so a content
    -- revision cannot retroactively change what an open window means, and
    -- checked against the configured version when a grant is issued.
    assessment_version   TEXT      NOT NULL,

    -- Exactly one content session. See the header note on why it is not a list.
    content_session_no   INTEGER   NOT NULL
                         CONSTRAINT classroom_sessions_session_range
                             CHECK (content_session_no BETWEEN 1 AND 8),

    -- Copied from `assessment_sessions.question_count` at creation. The
    -- `> 0` check is what makes Sessions 5 and 8 unrepresentable here.
    question_count       INTEGER   NOT NULL
                         CONSTRAINT classroom_sessions_has_questions
                             CHECK (question_count > 0),

    -- Server-side ISO-8601 UTC, string-comparable. These are the ONLY times
    -- that decide anything: a client's clock is not read here, anywhere.
    opens_at             TEXT      NOT NULL,
    closes_at            TEXT      NOT NULL,

    -- 'active'  the window authorizes new assessments
    -- 'closed'  the teacher ended it early; existing history is untouched
    -- 'revoked' authorization was withdrawn; cannot be reopened
    status               TEXT      NOT NULL DEFAULT 'active'
                         CONSTRAINT classroom_sessions_status_known
                             CHECK (status IN ('active', 'closed', 'revoked')),

    -- PBKDF2-HMAC-SHA256 of the PIN, per-session salt. Never the PIN.
    pin_hash             TEXT      NOT NULL,

    -- Bumped on rotation. See the header note.
    pin_generation       INTEGER   NOT NULL DEFAULT 1
                         CONSTRAINT classroom_sessions_generation_positive
                             CHECK (pin_generation >= 1),

    created_at           TEXT      NOT NULL
                         DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    updated_at           TEXT      NOT NULL
                         DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),

    -- A window with no end, or an end before its start, is not a window.
    CONSTRAINT classroom_sessions_window_ordered
        CHECK (opens_at < closes_at),

    -- The database's half of "a classroom session must reference a valid,
    -- populated content session". A (version, session) pair the bank does not
    -- define cannot be created at all.
    FOREIGN KEY (assessment_version, content_session_no)
        REFERENCES assessment_sessions (version, session_no)
            ON DELETE RESTRICT ON UPDATE CASCADE
);

-- ---------------------------------------------------------------------------
-- Failed classroom-PIN attempts, PER (window, student).
--
-- ## WHY THIS IS A TABLE AND NOT A COLUMN
--
-- The obvious design puts a failure counter on `classroom_sessions`. It is
-- wrong, and wrong in the worst possible direction: the PIN is SHARED by the
-- whole class, so a counter on the window counts the class's mistakes together,
-- and ten wrong guesses from one confused tablet lock out every learner at the
-- board. The rate limiter becomes the attack.
--
-- This started out that way. A test caught it: Ana mistypes ten times, Bela
-- authorizes fine and the counter RESETS, so the naive test passed while the
-- actual production order - Ana misfires, Bela then arrives - would have
-- refused her. The fix is structural: one row per (window, student) is the
-- only shape in which "Bela is unaffected by Ana" is true by construction
-- rather than by a code path nobody remembered to scope.
--
-- Keyed on `student_id`, not `device_id`, because the threat is one LEARNER
-- guessing, and because the student is the durable identity across a reinstall.
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS classroom_pin_attempts (
    classroom_session_id INTEGER NOT NULL
                         REFERENCES classroom_sessions(id)
                             ON DELETE CASCADE ON UPDATE CASCADE,
    student_id           INTEGER NOT NULL
                         REFERENCES students(id)
                             ON DELETE CASCADE ON UPDATE CASCADE,
    failed_attempts      INTEGER NOT NULL DEFAULT 0
                         CONSTRAINT classroom_pin_attempts_nonneg
                             CHECK (failed_attempts >= 0),
    blocked_until        TEXT    NULL,
    updated_at           TEXT    NOT NULL
                         DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),

    PRIMARY KEY (classroom_session_id, student_id)
);

-- The throttle read: one student's record for one window.
CREATE INDEX IF NOT EXISTS ix_cpa_lookup
    ON classroom_pin_attempts (classroom_session_id, student_id);

-- The teacher's list of their own windows for one class.
CREATE INDEX IF NOT EXISTS ix_cs_class
    ON classroom_sessions (class_id, created_at DESC);


-- Authorization looks a window up by the class a student is enrolled in.
CREATE INDEX IF NOT EXISTS ix_cs_content_session
    ON classroom_sessions (assessment_version, content_session_no, status);

-- ---------------------------------------------------------------------------
-- Assessment grants: short-lived, single-use permission to write ONE official
-- attempt, bound to a student, a device and a window.
--
-- ## WHY A GRANT EXISTS AT ALL
--
-- A shared classroom PIN is not proof of anything on its own: whoever holds it
-- could replay it from anywhere, indefinitely. The grant converts that shared
-- secret into a scoped, expiring capability tied to an already-authenticated
-- device, so that a stolen PIN on a stolen phone still cannot write an
-- official attempt for a different student, cannot write two attempts, and
-- cannot write one after the teacher closes the window.
--
-- ## WHAT "SINGLE USE" MEANS HERE
--
-- `consumed_at` moves from NULL exactly once. `consume_grant` performs that
-- move with a conditional UPDATE and requires it to affect one row, inside the
-- SAME transaction as the attempt insert - so a second attempt built on the
-- same grant cannot be written even if two requests arrive simultaneously.
--
-- ## RETRY IS NOT REUSE
--
-- A client that never received a response cannot tell whether its attempt was
-- stored. The route therefore resolves idempotency BEFORE it touches the grant,
-- so the retry converges on the original receipt time and the grant is not
-- spent twice. `consumed_attempt_id` records which attempt closed the grant so
-- that a retry of *that* attempt is recognisable.
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS assessment_grants (
    id                   INTEGER   PRIMARY KEY AUTOINCREMENT,

    -- SHA-256 of an opaque 256-bit token. Only the digest is stored.
    grant_token_hash     TEXT      NOT NULL UNIQUE
                         CONSTRAINT assessment_grants_hash_shape
                             CHECK (length(grant_token_hash) = 64),

    classroom_session_id INTEGER   NOT NULL
                         REFERENCES classroom_sessions(id)
                             ON DELETE CASCADE ON UPDATE CASCADE,

    -- Bound to the ROSTER-LINKED student, resolved server-side from the device
    -- credential. Never read from the request.
    student_id           INTEGER   NOT NULL
                         REFERENCES students(id)
                             ON DELETE CASCADE ON UPDATE CASCADE,

    -- Bound to the installation as well as the student: one learner with two
    -- live devices must not let either write on behalf of the other, and a
    -- teacher who releases a device must not leave a spendable grant behind.
    device_id            INTEGER   NOT NULL
                         REFERENCES devices(id)
                             ON DELETE CASCADE ON UPDATE CASCADE,

    -- The PIN generation this grant was issued under. See the header note on
    -- rotation.
    pin_generation       INTEGER   NOT NULL
                         CONSTRAINT assessment_grants_generation_positive
                             CHECK (pin_generation >= 1),

    issued_at            TEXT      NOT NULL
                         DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),

    -- Never later than the window's own close time, so a grant cannot outlive
    -- the window it was minted for.
    expires_at           TEXT      NOT NULL,

    consumed_at          TEXT      NULL,
    consumed_attempt_id  TEXT      NULL,

    CONSTRAINT assessment_grants_single_use
        CHECK ((consumed_at IS NULL AND consumed_attempt_id IS NULL)
               OR (consumed_at IS NOT NULL AND consumed_attempt_id IS NOT NULL))
);

-- Authorization resolves a token straight to its grant.
CREATE INDEX IF NOT EXISTS ix_ag_token
    ON assessment_grants (grant_token_hash);

-- The dashboard question "what did this student authorize in this window".
CREATE INDEX IF NOT EXISTS ix_ag_student_session
    ON assessment_grants (student_id, classroom_session_id, issued_at DESC);

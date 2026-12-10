-- ===========================================================================
-- Phase 3B migration 004: teachers, classes, roster, students, devices
--
-- ## THREE IDENTITIES, DELIBERATELY DISTINCT
--
-- Phase 3A stored one thing: a pseudonymous `student_uid` on each attempt.
-- Phase 3B must attribute attempts to a roster record without changing what
-- Phase 3A recorded, so identity splits into entities that never collapse into
-- one another:
--
--   teachers        a human who signs in and owns classes
--   classes         a teacher's class, named, with enrollment status
--   roster_entries  what the TEACHER knows: a class, a display name, a PIN
--   students        the durable ROSTER-LINKED identity, created at enrollment
--   devices         an INSTALLATION, bound to exactly one student
--
-- ## WHY THE BINDING LIVES ON `devices`
--
-- The natural question - "which installation holds this roster entry?" - is
-- answered "the one ACTIVE device belonging to the student whose roster_id is
-- this entry", and `ux_devices_one_active_per_student` makes that at most one.
--
-- Putting an `active_device_id` column on `roster_entries` instead would create
-- a foreign-key cycle (roster -> device -> student -> roster), which SQLite is
-- willing to create but not to keep straight. The cycle also had a second cost:
-- it would let "the device bound to this entry" and "the student from this
-- entry" disagree about each other. There is one direction now, and one place.
--
-- ## NO PLAINTEXT CREDENTIALS
--
-- Passwords and PINs are stored as PBKDF2-HMAC-SHA256 with per-secret salts.
-- The columns are named `*_hash` and no code path writes anything else to them.
-- See app/identity.py and docs/security-limitations.md.
-- ===========================================================================

CREATE TABLE IF NOT EXISTS teachers (
    id             INTEGER   PRIMARY KEY AUTOINCREMENT,
    email          TEXT      NOT NULL UNIQUE,
    display_name   TEXT      NOT NULL,
    password_hash  TEXT      NOT NULL,
    is_disabled    INTEGER   NOT NULL DEFAULT 0 CHECK (is_disabled IN (0, 1)),
    -- Login throttling. A counter and a timestamp, so a lockout costs no schema.
    failed_logins  INTEGER   NOT NULL DEFAULT 0 CHECK (failed_logins >= 0),
    last_failed_at TEXT      NULL,
    created_at     TEXT      NOT NULL
                   DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);

-- Lowercased on write so two rows differing only in case cannot both exist.
-- Without it `Teacher@school.ph` and `teacher@school.ph` are two accounts.
CREATE UNIQUE INDEX IF NOT EXISTS ux_teachers_email_lower
    ON teachers (lower(email));

CREATE INDEX IF NOT EXISTS ix_teachers_created_at
    ON teachers (created_at);

CREATE TABLE IF NOT EXISTS teacher_sessions (
    id           INTEGER   PRIMARY KEY AUTOINCREMENT,
    teacher_id   INTEGER   NOT NULL
                 REFERENCES teachers(id) ON DELETE CASCADE ON UPDATE CASCADE,
    -- The SHA-256 of an opaque token, never the token. A database leak then
    -- yields no usable sessions, and the token is never written anywhere else.
    token_hash   TEXT      NOT NULL UNIQUE,
    created_at   TEXT      NOT NULL
                 DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    expires_at   TEXT      NOT NULL,
    revoked_at   TEXT      NULL
);

CREATE INDEX IF NOT EXISTS ix_sessions_teacher
    ON teacher_sessions (teacher_id, created_at DESC);
-- The only query a request performs: find a live session by its token digest.
CREATE INDEX IF NOT EXISTS ix_sessions_token
    ON teacher_sessions (token_hash);

-- ---------------------------------------------------------------------------
-- Classes. `teacher_id` is the ownership column and EVERY class-management
-- query re-checks it. The class code is a public identifier, not a secret.
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS classes (
    id                INTEGER   PRIMARY KEY AUTOINCREMENT,
    teacher_id        INTEGER   NOT NULL
                      REFERENCES teachers(id)
                          ON DELETE CASCADE ON UPDATE CASCADE,
    class_code        TEXT      NOT NULL UNIQUE,
    display_name      TEXT      NOT NULL,
    -- 'open' accepts enrollment; 'closed' suspends it. Archiving a class never
    -- deletes it, because attempts reference the roster it held.
    enrollment_status TEXT      NOT NULL
                      CONSTRAINT classes_status_known
                          CHECK (enrollment_status IN ('open', 'closed')),
    is_archived       INTEGER   NOT NULL DEFAULT 0
                      CHECK (is_archived IN (0, 1)),
    created_at        TEXT      NOT NULL
                      DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);

CREATE INDEX IF NOT EXISTS ix_classes_teacher
    ON classes (teacher_id, created_at DESC);

-- ---------------------------------------------------------------------------
-- The roster. What the TEACHER knows about a class, and the only place a
-- teacher-visible student name lives. Nothing here is derived from a device.
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS roster_entries (
    id                INTEGER   PRIMARY KEY AUTOINCREMENT,
    class_id          INTEGER   NOT NULL
                      REFERENCES classes(id)
                          ON DELETE CASCADE ON UPDATE CASCADE,
    -- Short, unique within the class, read aloud to the student.
    roster_ref        TEXT      NOT NULL,
    -- The teacher-visible name. NEVER taken from savegame.json and never
    -- uploaded by the app: the learner's own student_name is not sent anywhere.
    display_name      TEXT      NOT NULL,
    -- PBKDF2-HMAC-SHA256 of the PIN. Never the PIN.
    pin_hash          TEXT      NOT NULL,
    -- Enrollment throttling: one counter, capped by the application. A capped
    -- entry needs a teacher to reset it, so guessing is not free.
    link_attempts     INTEGER   NOT NULL DEFAULT 0 CHECK (link_attempts >= 0),
    link_blocked      INTEGER   NOT NULL DEFAULT 0 CHECK (link_blocked IN (0, 1)),
    created_at        TEXT      NOT NULL
                      DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),

    -- One roster reference per class: two entries cannot both be `R-1234`.
    UNIQUE (class_id, roster_ref)
);

CREATE INDEX IF NOT EXISTS ix_roster_class
    ON roster_entries (class_id, created_at);

-- ---------------------------------------------------------------------------
-- Students: the durable, roster-linked identity. Created at enrollment, and
-- the thing an attempt is attributed to.
--
-- `roster_id` is SET NULL when a roster entry is deleted, so removing someone
-- from a class leaves their student record - and every attempt they made -
-- intact. History cannot be re-earned.
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS students (
    id             INTEGER   PRIMARY KEY AUTOINCREMENT,
    roster_id      INTEGER   NULL UNIQUE
                   REFERENCES roster_entries(id)
                       ON DELETE SET NULL ON UPDATE CASCADE,
    display_name   TEXT      NOT NULL,
    created_at     TEXT      NOT NULL
                   DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);

-- ---------------------------------------------------------------------------
-- Devices: one installation, identified by its own pseudonymous device_uid.
--
-- `device_uid` is generated by the app and persisted in its identity file. It is
-- an INSTALLATION identifier, not a student identifier, and it is deliberately
-- NOT the same field as the Phase 3A attempt's `student_uid` - a device moving
-- between students must not rewrite history.
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS devices (
    id             INTEGER   PRIMARY KEY AUTOINCREMENT,
    student_id     INTEGER   NOT NULL
                   REFERENCES students(id)
                       ON DELETE CASCADE ON UPDATE CASCADE,
    device_uid     TEXT      NOT NULL UNIQUE,
    -- The SHA-256 of the enrollment credential handed to the installation, and
    -- the ONLY thing that authorises a device to attribute attempts. Storing the
    -- digest means a database leak yields no usable device credentials.
    credential_hash TEXT     NULL UNIQUE,
    app_version    TEXT      NULL,
    -- The CURRENT binding. At most one active device per student, enforced below.
    is_active      INTEGER   NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
    first_seen_at  TEXT      NOT NULL
                   DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    last_seen_at   TEXT      NOT NULL
                   DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);

-- The database's half of "a roster entry can hold at most one live
-- installation". A partial unique index, so inactive devices cost nothing and a
-- bug cannot quietly create two live bindings for one student.
CREATE UNIQUE INDEX IF NOT EXISTS ux_devices_one_active_per_student
    ON devices (student_id) WHERE is_active = 1;

CREATE INDEX IF NOT EXISTS ix_devices_student
    ON devices (student_id, last_seen_at DESC);

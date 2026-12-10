-- Newton's Playground - Cloudflare D1 schema, migration 3.
--
-- Teacher identity, classes, rosters, students and devices. Ported from
-- backend/schema/004_teacher_identity.sql.
--
-- NOTE ON MIGRATION NUMBERING: the local schema numbers this file 004, because
-- 003 is PostgreSQL-only RLS policy DDL that SQLite deliberately skips. D1 has no
-- PostgreSQL mode, so that file has no meaning here and is not applied at all -
-- the Worker enforces every scope rule in SQL WHERE clauses and in the service
-- layer, which is where the local backend enforced them too. The local file is
-- left untouched in backend/schema/; it simply has no Cloudflare counterpart.

CREATE TABLE IF NOT EXISTS teachers (
    id             INTEGER   PRIMARY KEY AUTOINCREMENT,
    email          TEXT      NOT NULL UNIQUE,
    display_name   TEXT      NOT NULL,
    password_hash  TEXT      NOT NULL,
    is_disabled    INTEGER   NOT NULL DEFAULT 0 CHECK (is_disabled IN (0, 1)),
    failed_logins  INTEGER   NOT NULL DEFAULT 0 CHECK (failed_logins >= 0),
    last_failed_at TEXT      NULL,
    created_at     TEXT      NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);

CREATE UNIQUE INDEX IF NOT EXISTS ux_teachers_email_lower ON teachers (lower(email));
CREATE INDEX IF NOT EXISTS ix_teachers_created_at ON teachers (created_at);

CREATE TABLE IF NOT EXISTS teacher_sessions (
    id           INTEGER   PRIMARY KEY AUTOINCREMENT,
    teacher_id   INTEGER   NOT NULL REFERENCES teachers(id) ON DELETE CASCADE ON UPDATE CASCADE,
    token_hash   TEXT      NOT NULL UNIQUE,
    created_at   TEXT      NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    expires_at   TEXT      NOT NULL,
    revoked_at   TEXT      NULL
);
CREATE INDEX IF NOT EXISTS ix_sessions_teacher ON teacher_sessions (teacher_id, created_at DESC);
CREATE INDEX IF NOT EXISTS ix_sessions_token   ON teacher_sessions (token_hash);

CREATE TABLE IF NOT EXISTS classes (
    id                INTEGER   PRIMARY KEY AUTOINCREMENT,
    teacher_id        INTEGER   NOT NULL REFERENCES teachers(id)
                          ON DELETE CASCADE ON UPDATE CASCADE,
    class_code        TEXT      NOT NULL UNIQUE,
    display_name      TEXT      NOT NULL,
    enrollment_status TEXT      NOT NULL CONSTRAINT classes_status_known
                          CHECK (enrollment_status IN ('open', 'closed')),
    is_archived       INTEGER   NOT NULL DEFAULT 0 CHECK (is_archived IN (0, 1)),
    created_at        TEXT      NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);
CREATE INDEX IF NOT EXISTS ix_classes_teacher ON classes (teacher_id, created_at DESC);

CREATE TABLE IF NOT EXISTS roster_entries (
    id                INTEGER   PRIMARY KEY AUTOINCREMENT,
    class_id          INTEGER   NOT NULL REFERENCES classes(id)
                          ON DELETE CASCADE ON UPDATE CASCADE,
    roster_ref        TEXT      NOT NULL,
    display_name      TEXT      NOT NULL,
    pin_hash          TEXT      NOT NULL,
    link_attempts     INTEGER   NOT NULL DEFAULT 0 CHECK (link_attempts >= 0),
    link_blocked      INTEGER   NOT NULL DEFAULT 0 CHECK (link_blocked IN (0, 1)),
    created_at        TEXT      NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    UNIQUE (class_id, roster_ref)
);
CREATE INDEX IF NOT EXISTS ix_roster_class ON roster_entries (class_id, created_at);

CREATE TABLE IF NOT EXISTS students (
    id             INTEGER   PRIMARY KEY AUTOINCREMENT,
    roster_id      INTEGER   NULL UNIQUE
                   REFERENCES roster_entries(id)
                       ON DELETE SET NULL ON UPDATE CASCADE,
    display_name   TEXT      NOT NULL,
    created_at     TEXT      NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);

CREATE TABLE IF NOT EXISTS devices (
    id              INTEGER   PRIMARY KEY AUTOINCREMENT,
    student_id      INTEGER   NOT NULL REFERENCES students(id) ON DELETE CASCADE ON UPDATE CASCADE,
    device_uid      TEXT      NOT NULL UNIQUE,
    credential_hash TEXT      NULL UNIQUE,
    app_version     TEXT      NULL,
    is_active       INTEGER   NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
    first_seen_at   TEXT      NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    last_seen_at    TEXT      NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);

-- The one-live-device-per-student guarantee. A partial unique index, and it is
-- load-bearing: enrollment relies on it to refuse a second installation without
-- a read-then-write race.
CREATE UNIQUE INDEX IF NOT EXISTS ux_devices_one_active_per_student
    ON devices (student_id) WHERE is_active = 1;
CREATE INDEX IF NOT EXISTS ix_devices_student ON devices (student_id, last_seen_at DESC);
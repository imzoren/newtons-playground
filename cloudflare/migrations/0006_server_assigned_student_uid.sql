-- Newton's Playground - Cloudflare D1 schema, migration 6.
--
-- Server-assigned student handle. Ported from
-- backend/schema/007_server_assigned_student_uid.sql.
--
-- WHY THE HANDLE IS MINTED HERE AND NOT TAKEN FROM THE REQUEST
--
-- A handle used to be accepted from the client, in a request header, and stored
-- on the official attempt. That made it attacker-controlled: a device holding its
-- own valid credential could name any student, and the row ended up carrying the
-- header's value in one column and the credential's student in another. The
-- client still sends its own handle and it is still honoured for request
-- correlation - but the value that is PERSISTED is this one, so it cannot be
-- chosen by whoever is making the request.
--
-- A DATA BACKFILL NOTE: the local runner backfills this column with a Python
-- function after applying the migration. There is no such function here, and
-- there does not need to be one: this database is created empty by
-- `wrangler d1 migrations apply`, so there are no pre-007 students to
-- re-attribute. If a database were ever migrated across from the local backend,
-- the backfill would have to be reimplemented before any attempt is written -
-- see cloudflare/README.md, "Moving an existing database".

ALTER TABLE students ADD COLUMN student_uid TEXT NULL;

-- Partial unique index, so two students can never share a handle and a NULL
-- (unattributed) student is still allowed.
CREATE UNIQUE INDEX IF NOT EXISTS ux_students_student_uid
    ON students (student_uid) WHERE student_uid IS NOT NULL;

CREATE INDEX IF NOT EXISTS ix_oa_student_uid_session
    ON official_attempts (student_uid, session_no, server_received_at DESC);
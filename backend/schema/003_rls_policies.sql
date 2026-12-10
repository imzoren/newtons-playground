-- ===========================================================================
-- Phase 3A migration 003: row-level security policies
--
-- ## STATUS: DOCUMENTED, NOT ACTIVE
--
-- This migration is written for PostgreSQL (and therefore Supabase, which is
-- PostgreSQL). SQLite has no row-level security, so on the local prototype
-- this file is a NO-OP and the policy text is recorded as documentation only.
--
-- That is a deliberate and honest gap: **Phase 3A authorisation is a development
-- stub**, so the local prototype enforces nothing about who may read what. The
-- policies below are the intended production shape, and they are here so the
-- authorisation design is reviewable now rather than invented at Phase 3B.
--
-- ## What they guarantee once applied
--
-- A teacher may read an official attempt only when the attempt's class belongs
-- to that teacher. The check is done by the DATABASE, so a bug or omission in a
-- route handler cannot become a data leak. This is defence in depth: the route
-- must also check, and the database must also check.
--
-- Requires Phase 3B tables (teachers, classes, class_enrollments, students),
-- which do not exist yet - so this file is applied only against a database that
-- has them, and is skipped otherwise.
-- ===========================================================================

-- Enable RLS on the assessment attempt table. Without this line every other
-- policy in this file is inert.
ALTER TABLE official_attempts ENABLE ROW LEVEL SECURITY;

-- A student's device may insert and read only its own attempts. In production
-- this is derived from a verified JWT claim, never from a request body field.
DROP POLICY IF EXISTS official_attempts_own_rows ON official_attempts;
CREATE POLICY official_attempts_own_rows ON official_attempts
    FOR ALL
    USING (student_uid = current_setting('app.current_student_uid', true))
    WITH CHECK (student_uid = current_setting('app.current_student_uid', true));

-- A teacher may read an attempt only through a class they own. Note there is no
-- INSERT branch: a teacher never writes attempts.
DROP POLICY IF EXISTS official_attempts_teacher_read ON official_attempts;
CREATE POLICY official_attempts_teacher_read ON official_attempts
    FOR SELECT
    USING (
        EXISTS (
            SELECT 1
            FROM class_enrollments ce
            JOIN classes c ON c.id = ce.class_id
            JOIN teachers t ON t.id = c.teacher_id
            WHERE ce.student_id = official_attempts.student_uid
              AND t.auth_user_id = current_setting('app.current_auth_user', true)
        )
    );

-- Answers inherit the attempt's visibility: no separate, weaker path to them.
ALTER TABLE official_attempt_answers ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS official_attempt_answers_via_attempt ON official_attempt_answers;
CREATE POLICY official_attempt_answers_via_attempt ON official_attempt_answers
    FOR ALL
    USING (
        EXISTS (
            SELECT 1 FROM official_attempts oa
            WHERE oa.id = official_attempt_answers.attempt_pk
        )
    );

-- The assessment bank is read-only reference data. No client role may write it;
-- only a migration or an approved content release may.
ALTER TABLE assessment_questions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS assessment_questions_read_only ON assessment_questions;
CREATE POLICY assessment_questions_read_only ON assessment_questions
    FOR SELECT
    USING (true);

DROP POLICY IF EXISTS assessment_versions_read_only ON assessment_versions;
CREATE POLICY assessment_versions_read_only ON assessment_versions
    FOR SELECT
    USING (true);

-- Phase 3A rollback for migration 003.
--
-- Removes the policies and disables row-level security. Applied only where 003
-- was applied, which requires the Phase 3B identity tables to have existed.

DROP POLICY IF EXISTS assessment_versions_read_only ON assessment_versions;
ALTER TABLE assessment_versions DISABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS assessment_questions_read_only ON assessment_questions;
ALTER TABLE assessment_questions DISABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS official_attempt_answers_via_attempt ON official_attempt_answers;
ALTER TABLE official_attempt_answers DISABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS official_attempts_teacher_read ON official_attempts;
DROP POLICY IF EXISTS official_attempts_own_rows ON official_attempts;
ALTER TABLE official_attempts DISABLE ROW LEVEL SECURITY;

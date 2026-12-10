-- Student management: archive/restore + administrative audit log.
--
-- Archiving is a visibility flag only: archived_at/by are set, every other
-- column (identity, credentials via devices, attempts, learning records,
-- registration details) is preserved untouched. Restoring clears the flag.
-- The audit log deliberately has NO foreign key on student_id, so the record
-- of a deletion survives the deletion itself.
ALTER TABLE students ADD COLUMN archived_at TEXT NULL;
ALTER TABLE students ADD COLUMN archived_by INTEGER NULL REFERENCES teachers(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS ix_students_archived ON students(archived_at) WHERE archived_at IS NOT NULL;

CREATE TABLE IF NOT EXISTS admin_audit_log (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  teacher_id INTEGER NULL REFERENCES teachers(id) ON DELETE SET NULL,
  action TEXT NOT NULL,
  student_id INTEGER NULL,
  detail TEXT NULL,
  created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);
CREATE INDEX IF NOT EXISTS ix_admin_audit_student ON admin_audit_log(student_id);

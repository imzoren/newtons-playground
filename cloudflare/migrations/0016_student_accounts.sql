-- Student accounts: permanent human-readable Student IDs, six-digit PIN
-- login credentials, per-account PIN lockout, and per-device credential
-- activation (one active credential per (student, device) instead of per
-- student).
--
-- Additive and reversible: every statement preserves existing rows and
-- attempt ownership. Existing students keep their ids, credentials and
-- attempts; new columns start NULL (no PIN yet) and are filled lazily by
-- the Worker (register / login / set-pin / teacher reset) or by the
-- deterministic backfill below.
--
-- Rollback: deploy the previous Worker version. The columns are inert for
-- old code (it never reads them); the device index swap is the only
-- behavioral piece, and restoring the old index is a one-line follow-up
-- migration if ever required. No data is destroyed by rolling back.

ALTER TABLE students ADD COLUMN student_code TEXT NULL;
ALTER TABLE students ADD COLUMN pin_hash TEXT NULL;
ALTER TABLE students ADD COLUMN pin_failed_attempts INTEGER NOT NULL DEFAULT 0;
ALTER TABLE students ADD COLUMN pin_locked_until_ms INTEGER NULL;
ALTER TABLE students ADD COLUMN pin_generation INTEGER NOT NULL DEFAULT 0;

-- Deterministic Student ID backfill: 'NP-' + 6 characters from the
-- 32-character unambiguous alphabet (ABCDEFGHJKLMNPQRSTUVWXYZ23456789),
-- permuted from the autoincrement id. The multiplier is odd, hence a
-- bijection modulo 2^30, so distinct ids never collide during backfill.
-- New registrations use the same alphabet with CSPRNG generation plus
-- unique-index retry in the Worker.
-- (Division/modulo extraction, not bit shifts: in SQLite `+` binds tighter
-- than `>>`, which silently corrupts a shift-based spelling of this.)
UPDATE students SET student_code =
    'NP-'
    || substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', (((id * 2654435761) % 1073741824) / 33554432 % 32) + 1, 1)
    || substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', (((id * 2654435761) % 1073741824) / 1048576 % 32) + 1, 1)
    || substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', (((id * 2654435761) % 1073741824) / 32768 % 32) + 1, 1)
    || substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', (((id * 2654435761) % 1073741824) / 1024 % 32) + 1, 1)
    || substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', (((id * 2654435761) % 1073741824) / 32 % 32) + 1, 1)
    || substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', (((id * 2654435761) % 1073741824) % 32) + 1, 1)
WHERE student_code IS NULL;

CREATE UNIQUE INDEX ux_students_student_code
    ON students (student_code) WHERE student_code IS NOT NULL;

-- Per-device activation: a student may hold one live credential per device.
-- device_uid is already globally unique, so this index states the pairing
-- rule explicitly and replaces the one-live-device-per-student rule.
DROP INDEX IF EXISTS ux_devices_one_active_per_student;
CREATE UNIQUE INDEX ux_devices_one_active_per_student_device
    ON devices (student_id, device_uid) WHERE is_active = 1;

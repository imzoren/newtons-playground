-- Newton's Playground - Cloudflare D1 schema, migration 9.
--
-- One PIN: the classroom session PIN now also enrols the learner.
--
-- ## WHY
--
-- The student-first flow asks a learner for ONE thing - the PIN their teacher
-- put on the board - and expects it to both put them on the class roster and open
-- the Progress Check. Doing that in one request means the PIN is verified BEFORE
-- any learner record exists, so there is no `student_id` to hang a failed-attempt
-- counter on: the throttle used by `authorize` is keyed by (window, student_id),
-- and an unenrolled device has none.
--
-- So the counter is keyed by the DEVICE instead, which every caller has whether
-- or not they are enrolled. It is the same shape and the same behaviour as the
-- existing table, deliberately: same columns, same atomic CASE-on-threshold
-- upsert, same "blocked" answer. One learner guessing at a board PIN is throttled
-- exactly as before; what changes is that the throttle now works before the
-- learner exists.
--
-- This does not weaken the existing throttle: `authorize` still uses
-- `classroom_pin_attempts`, and the credential-holding path is unchanged. A
-- device that is already enrolled can keep presenting its credential and is
-- throttled exactly as it was.
--
-- ## FORWARD ONLY
--
-- One new table. Nothing is altered, nothing is dropped, nothing is recomputed.

CREATE TABLE IF NOT EXISTS classroom_pin_attempts_device (
    classroom_session_id INTEGER NOT NULL
                              REFERENCES classroom_sessions(id)
                                  ON DELETE CASCADE ON UPDATE CASCADE,
    device_uid          TEXT    NOT NULL,
    failed_attempts     INTEGER NOT NULL DEFAULT 0 CHECK (failed_attempts >= 0),
    blocked_until       TEXT    NULL,
    updated_at          TEXT    NOT NULL
                              DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    PRIMARY KEY (classroom_session_id, device_uid)
);

-- The sweep in classroom.js clears expired rows; this index makes that a range
-- scan instead of a scan of every device that ever mistyped a PIN.
CREATE INDEX IF NOT EXISTS ix_cpad_blocked ON classroom_pin_attempts_device (blocked_until);
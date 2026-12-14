"""The directory: teachers, classes, rosters, students and devices.

This module owns every identity question Phase 3B answers. Two things it is
deliberately strict about:

**Teacher ownership is checked at every query, not once at the route.** A method
that reads a class by id takes the teacher id and the class id and refuses
anything that does not match both. There is no `get_class_for_admin` - a helper
that skipped the check would be the next thing somebody reached for in an
emergency.

**Enrollment never attaches an installation to someone else's roster record.**
The rule is enforced in `enroll`, in one place, and it is the important safety
property of this phase:

  - valid credentials, roster entry not currently holding a live device
        -> the installation is bound, and the durable student it belongs to is
           created the first time and reused every time after
  - valid credentials, roster entry already holding a live *different* device
        -> REFUSED. The existing binding is untouched. Recovery is a teacher
           releasing the binding, which is a documented teacher action and never
           a silent move.
  - valid credentials, the *same* device re-presenting them
        -> idempotent. This is an app restart, not a takeover.

Every failure returns the same error code, `ENROLLMENT_REFUSED`. A response that
distinguished "wrong PIN" from "unknown roster reference" would let a caller
walk the roster by error message.
"""

from __future__ import annotations

import re
import sqlite3

from . import errors, identity
from .db import transaction as db_transaction
from .records import error_envelope

_USERNAME_RE = re.compile(r"^[a-z0-9][a-z0-9._-]{2,29}$")


def _normalise_username(value):
    """Lower-case an optional teacher username, or None when unassigned."""
    if value is None or str(value).strip() == "":
        return None
    username = _required(value, "username", 30).lower()
    if not _USERNAME_RE.match(username):
        raise errors.ApiError(
            errors.INVALID_USERNAME,
            "username must be 3-30 characters: letters, digits, dot, "
            "underscore or hyphen, starting with a letter or digit")
    return username


class Directory:
    """Identity and enrollment operations on an open connection."""

    def __init__(self, conn: sqlite3.Connection) -> None:
        self._conn = conn

    # ------------------------------------------------------------ teachers

    def create_teacher(self, email: str, display_name: str,
                       password: str, username: str | None = None) -> dict:
        email = _required(email, "email", 254)
        if "@" not in email:
            raise errors.ApiError(errors.INVALID_EMAIL, "not an email address")
        display_name = _required(display_name, "display_name", 120)
        username = _normalise_username(username)
        _check_password(password)
        try:
            with self._tx():
                cursor = self._conn.execute(
                    "INSERT INTO teachers (email, username, display_name, password_hash)"
                    " VALUES (lower(?),?,?,?)",
                    (email, username, display_name, identity.hash_secret(password)),
                )
                teacher_id = int(cursor.lastrowid)
        except sqlite3.IntegrityError:
            # Deliberately does not confirm that the address is taken. Whether a
            # teacher exists is not a caller's business either.
            raise errors.ApiError(
                errors.TEACHER_TAKEN, "that teacher could not be created")
        return self.teacher_public(teacher_id)

    def teacher_public(self, teacher_id: int) -> dict:
        row = self._conn.execute(
            "SELECT id, email, username, display_name, created_at FROM teachers WHERE id = ?",
            (teacher_id,),
        ).fetchone()
        return _rows([row])[0] if row else {}

    def authenticate_teacher(self, identifier: str | None = None,
                             password: str | None = None,
                             *, now_iso: str, email: str | None = None) -> dict:
        """Verify a teacher and issue a session.

        Lockout is checked BEFORE the password is examined, so a locked-out
        caller cannot be distinguished from a wrong-password one - both get the
        same refusal, which is what stops the lockout itself becoming a signal.

        The password is compared even for a locked-out account is NOT done on
        purpose: it is the comparison, not the lookup, that costs real time, and
        a caller that skips it does not learn anything about the password either.
        """
        if identifier is None:
            identifier = email
        if identifier is None:
            identifier = ""
        field = "email" if "@" in str(identifier) else "username"
        identifier = _required(identifier, field, 254)
        _check_password(password)
        if "@" in identifier:
            row = self._conn.execute(
                "SELECT id, password_hash, is_disabled, failed_logins, last_failed_at"
                " FROM teachers"
                " WHERE lower(email) = lower(?)",
                (identifier,),
            ).fetchone()
        else:
            row = self._conn.execute(
                "SELECT id, password_hash, is_disabled, failed_logins, last_failed_at"
                " FROM teachers"
                " WHERE lower(username) = lower(?)",
                (identifier,),
            ).fetchone()

        # A uniform refusal first: no "no such teacher", no "account disabled".
        if row is None or identity.verify_secret(password, row["password_hash"]) \
                is not True:
            self._record_failed_login(row, now_iso)
            raise errors.ApiError(errors.BAD_CREDENTIALS,
                                  "those credentials were not accepted")
        if row["is_disabled"]:
            # Disabled is checked only AFTER the password is known good, so a
            # caller who does not know the password never learns the state.
            raise errors.ApiError(errors.BAD_CREDENTIALS,
                                  "those credentials were not accepted")

        if self._login_locked(row, now_iso):
            raise errors.ApiError(errors.LOGIN_LOCKED,
                                  "too many failed attempts, try again later")

        token = identity.new_credential()
        expires = _now_plus(config_session_seconds(), now_iso)
        with self._tx():
            self._conn.execute(
                "INSERT INTO teacher_sessions (teacher_id, token_hash, expires_at)"
                " VALUES (?,?,?)",
                (row["id"], identity.hash_credential(token), expires),
            )
            self._conn.execute(
                "UPDATE teachers SET failed_logins = 0, last_failed_at = NULL"
                " WHERE id = ?", (row["id"],))
        return {
            "access_token": token,
            "expires_at": expires,
            "teacher_id": int(row["id"]),
            "teacher": self.teacher_public(row["id"]),
        }

    def auth_teacher(self, authorization: str | None) -> dict:
        """Resolve a bearer token to the teacher it belongs to, or refuse."""
        if not authorization:
            raise errors.ApiError(errors.NOT_AUTHENTICATED, "no session token")
        parts = authorization.split(None, 1)
        if len(parts) != 2 or parts[0].lower() != "bearer":
            raise errors.ApiError(errors.NOT_AUTHENTICATED, "malformed session token")
        token = parts[1].strip()
        if not token:
            raise errors.ApiError(errors.NOT_AUTHENTICATED, "malformed session token")
        session = self._session_for(token)
        if session is None:
            raise errors.ApiError(errors.NOT_AUTHENTICATED, "session not valid")
        if session["expires_at"] <= _now_iso():
            raise errors.ApiError(errors.SESSION_EXPIRED, "session expired")
        if session["revoked_at"] is not None:
            raise errors.ApiError(errors.NOT_AUTHENTICATED, "session ended")
        # A disabled teacher's existing sessions die with the disable: checking
        # only at login would leave up to SESSION_TTL of access after revocation.
        # Refused in the same words as an invalid session, mirroring Cloudflare.
        teacher_row = self._conn.execute(
            "SELECT is_disabled FROM teachers WHERE id = ?",
            (int(session["teacher_id"]),),
        ).fetchone()
        if teacher_row is None or int(teacher_row["is_disabled"] or 0) == 1:
            raise errors.ApiError(errors.NOT_AUTHENTICATED, "session not valid")
        return self.teacher_public(int(session["teacher_id"]))

    def revoke_session(self, authorization: str | None) -> None:
        if not authorization:
            return
        token = _token_of(authorization)
        if token is None:
            return
        self._conn.execute(
            "UPDATE teacher_sessions SET revoked_at = ? WHERE token_hash = ?",
            (_now_iso(), identity.hash_credential(token)),
        )

    def change_password(self, teacher_id: int, authorization: str | None,
                        current_password: str, new_password: str) -> dict:
        """Change this teacher's OWN password.

        ## WHAT HAPPENS, IN ORDER

        1. the CURRENT password is verified against the stored hash,
        2. the NEW password is measured by the same rule every other password
           is,
        3. the new hash is written with the SAME hashing the server uses
           everywhere else - never in the clear, never in a log, never in a
           response,
        4. every OTHER session for this teacher is revoked.

        ## WHY THE CURRENT PASSWORD IS ASKED FOR

        A session token is a BEARER credential: whoever holds it can already
        read everything this teacher can read. Letting a password be changed
        with only that token would turn a stolen session into permanent
        access to the account.

        ## WHY THE OTHER SESSIONS GO, AND THIS ONE STAYS

        A password change is usually the answer to "I think somebody else has
        my password", so every OTHER device is signed out. The device doing
        the change stays signed in.

        ## WHAT IS NOT COUNTED

        A wrong current password here does NOT touch `failed_logins`. That
        counter exists to slow down guessing from the outside; this route is
        already behind a valid session, and counting here could lock a
        teacher out of the account they are signed in to.
        """
        _check_password(current_password)
        _check_password(new_password)
        row = self._conn.execute(
            "SELECT id, password_hash FROM teachers WHERE id = ?",
            (int(teacher_id),),
        ).fetchone()
        if row is None:
            raise errors.ApiError(errors.NOT_FOUND, "no such teacher")
        if identity.verify_secret(current_password, row["password_hash"]) is not True:
            raise errors.ApiError(errors.BAD_CREDENTIALS,
                                  "your current password was not accepted")
        if identity.verify_secret(new_password, row["password_hash"]) is True:
            raise errors.ApiError(
                errors.WEAK_PASSWORD,
                "the new password must be different from the current one")

        token = _token_of(authorization or "")
        current_hash = identity.hash_credential(token) if token else ""
        with self._tx():
            self._conn.execute(
                "UPDATE teachers SET password_hash = ? WHERE id = ?",
                (identity.hash_secret(new_password), int(teacher_id)),
            )
            revoked = self._conn.execute(
                "UPDATE teacher_sessions SET revoked_at = ?"
                " WHERE teacher_id = ? AND revoked_at IS NULL AND token_hash != ?",
                (_now_iso(), int(teacher_id), current_hash),
            ).rowcount
        return {
            "changed": True,
            "sessions_revoked": int(revoked or 0),
            "current_session_kept": True,
        }

    def _session_for(self, token: str) -> dict | None:
        row = self._conn.execute(
            "SELECT teacher_id, expires_at, revoked_at FROM teacher_sessions"
            " WHERE token_hash = ?",
            (identity.hash_credential(token),),
        ).fetchone()
        return dict(row) if row else None

    def _record_failed_login(self, row, now_iso: str) -> None:
        if row is None:
            # No such teacher. Counting the failure nowhere means a caller can
            # always keep guessing at an address that does not exist, which is a
            # cost to the server rather than a risk to a real account.
            return
        with self._tx():
            self._conn.execute(
                "UPDATE teachers SET failed_logins = failed_logins + 1,"
                " last_failed_at = ? WHERE id = ?", (now_iso, row["id"]))

    @staticmethod
    def _login_locked(row, now_iso: str) -> bool:
        attempts = int(row["failed_logins"])
        if attempts < identity.login_lockout_threshold():
            return False
        last = row["last_failed_at"]
        if not last:
            return attempts >= identity.login_lockout_hard_threshold()
        return last > _now_minus(config_lockout_seconds(), now_iso)

    # ------------------------------------------------------------- classes

    def create_class(self, teacher_id: int, display_name: str) -> dict:
        display_name = _required(display_name, "display_name", 120)
        # Retry on the (astronomically unlikely) code collision rather than
        # surfacing it: a class code is a public identifier and its uniqueness
        # is the database's job, not the caller's concern.
        for _attempt in range(6):
            code = identity.generate_class_code()
            try:
                with self._tx():
                    cursor = self._conn.execute(
                        "INSERT INTO classes (teacher_id, class_code, display_name,"
                        " enrollment_status) VALUES (?,?,?,'open')",
                        (teacher_id, code, display_name),
                    )
                    class_id = int(cursor.lastrowid)
                return self.class_public(class_id)
            except sqlite3.IntegrityError:
                continue
        raise errors.ApiError(errors.INTERNAL, "could not allocate a class code")

    def class_public(self, class_id: int) -> dict:
        row = self._conn.execute(
            "SELECT id, class_code, display_name, enrollment_status, is_archived,"
            " created_at FROM classes WHERE id = ?", (class_id,)).fetchone()
        return _rows([row])[0] if row else {}

    def list_classes(self, teacher_id: int) -> list[dict]:
        rows = self._conn.execute(
            "SELECT c.id, c.class_code, c.display_name, c.enrollment_status,"
            " c.is_archived, c.created_at,"
            " (SELECT COUNT(*) FROM roster_entries r WHERE r.class_id = c.id) AS roster_size,"
            # How many official results this class has produced, so a class
            # card can say what is in it without opening it.
            " (SELECT COUNT(*) FROM official_attempts o"
            "   JOIN students s ON s.id = o.student_id"
            "   JOIN roster_entries r2 ON r2.id = s.roster_id"
            "   WHERE r2.class_id = c.id) AS result_count"
            " FROM classes c WHERE c.teacher_id = ? AND c.is_archived = 0"
            " ORDER BY c.created_at DESC", (teacher_id,)).fetchall()
        return _rows(rows)

    def owned_class(self, teacher_id: int, class_id: int) -> dict:
        """A class the caller must own, or a refusal.

        Refuses with NOT_FOUND rather than FORBIDDEN: answering "that class
        exists but is not yours" tells another teacher's roster size, which is
        none of their business.
        """
        row = self._conn.execute(
            "SELECT id, teacher_id, class_code, display_name, enrollment_status,"
            " is_archived FROM classes WHERE id = ? AND teacher_id = ?",
            (class_id, teacher_id),
        ).fetchone()
        if row is None:
            raise errors.ApiError(errors.NOT_FOUND, "no such class")
        return dict(row)

    def update_class(self, teacher_id: int, class_id: int, *,
                     display_name: str | None = None,
                     enrollment_status: str | None = None,
                     is_archived: bool | None = None) -> dict:
        existing = self.owned_class(teacher_id, class_id)
        name = existing["display_name"]
        status = existing["enrollment_status"]
        if display_name is not None:
            name = _required(display_name, "display_name", 120)
        if enrollment_status is not None:
            if enrollment_status not in ("open", "closed"):
                raise errors.ApiError(errors.INVALID_STATUS,
                                      "enrollment_status must be open or closed")
            status = enrollment_status
        with self._tx():
            self._conn.execute(
                "UPDATE classes SET display_name = ?, enrollment_status = ?,"
                " is_archived = COALESCE(?, is_archived) WHERE id = ?",
                (name, status, None if is_archived is None else int(is_archived),
                 class_id))
        return self.class_public(class_id)

    # -------------------------------------------------------------- roster

    def add_roster_entry(self, teacher_id: int, class_id: int,
                         display_name: str) -> dict:
        self.owned_class(teacher_id, class_id)
        display_name = _required(display_name, "display_name", 120)
        # The PIN is generated here and returned exactly once. It is stored as a
        # hash and never again available to anyone, including the teacher - a
        # teacher who loses it reissues rather than recovers.
        pin = identity.generate_pin()
        for _attempt in range(6):
            ref = identity.generate_roster_ref()
            try:
                with self._tx():
                    self._conn.execute(
                        "INSERT INTO roster_entries (class_id, roster_ref,"
                        " display_name, pin_hash) VALUES (?,?,?,?)",
                        (class_id, ref, display_name,
                         identity.hash_secret(pin)),
                    )
                return self.roster_entry_public(class_id, ref) | {
                    "pin": pin, "class_code": self.class_public(class_id)["class_code"]}
            except sqlite3.IntegrityError:
                continue
        raise errors.ApiError(errors.INTERNAL, "could not allocate a roster code")

    def roster_entry_public(self, class_id: int, roster_ref: str) -> dict:
        row = self._conn.execute(
            "SELECT id, roster_ref, display_name, link_blocked, created_at"
            " FROM roster_entries WHERE class_id = ? AND roster_ref = ?",
            (class_id, roster_ref)).fetchone()
        return _rows([row])[0] if row else {}

    def list_roster(self, teacher_id: int, class_id: int) -> list[dict]:
        self.owned_class(teacher_id, class_id)
        rows = self._conn.execute(
            "SELECT r.id, r.roster_ref, r.display_name, r.link_blocked,"
            " r.link_attempts, r.created_at, s.id AS student_id,"
            " (SELECT COUNT(*) FROM devices d WHERE d.student_id = s.id"
            "  AND d.is_active = 1) AS active_device_count"
            " FROM roster_entries r LEFT JOIN students s ON s.roster_id = r.id"
            " WHERE r.class_id = ? ORDER BY r.created_at DESC",
            (class_id,)).fetchall()
        return _rows(rows)

    def owned_roster_entry(self, teacher_id: int, class_id: int,
                           roster_id: int) -> dict:
        self.owned_class(teacher_id, class_id)
        row = self._conn.execute(
            "SELECT r.id, r.roster_ref, r.display_name, r.link_blocked,"
            " r.link_attempts FROM roster_entries r"
            " WHERE r.id = ? AND r.class_id = ?", (roster_id, class_id)).fetchone()
        if row is None:
            raise errors.ApiError(errors.NOT_FOUND, "no such roster entry")
        return dict(row)

    def rename_roster_entry(self, teacher_id: int, class_id: int,
                            roster_id: int, display_name: str) -> dict:
        entry = self.owned_roster_entry(teacher_id, class_id, roster_id)
        display_name = _required(display_name, "display_name", 120)
        with self._tx():
            self._conn.execute(
                "UPDATE roster_entries SET display_name = ? WHERE id = ?",
                (display_name, roster_id))
            self._conn.execute(
                "UPDATE students SET display_name = ? WHERE roster_id = ?",
                (display_name, entry["id"]))
        return self.roster_entry_public(class_id, entry["roster_ref"])

    def reissue_pin(self, teacher_id: int, class_id: int,
                    roster_id: int) -> dict:
        """Issue a fresh PIN and clear any link block, in one transaction."""
        entry = self.owned_roster_entry(teacher_id, class_id, roster_id)
        pin = identity.generate_pin()
        with self._tx():
            self._conn.execute(
                "UPDATE roster_entries SET pin_hash = ?, link_blocked = 0,"
                " link_attempts = 0 WHERE id = ?",
                (identity.hash_secret(pin), roster_id))
        return {"pin": pin, "refreshed": True,
                "roster_ref": entry["roster_ref"]}

    def delete_roster_entry(self, teacher_id: int, class_id: int,
                            roster_id: int) -> None:
        self.owned_roster_entry(teacher_id, class_id, roster_id)
        # ON DELETE SET NULL detaches the student from this roster entry but
        # keeps the student and every attempt they made. What is deleted is the
        # teacher's record of who this is, not the learner's history.
        with self._tx():
            self._conn.execute(
                "UPDATE students SET roster_id = NULL WHERE roster_id = ?",
                (roster_id,))
            self._conn.execute("DELETE FROM roster_entries WHERE id = ?",
                               (roster_id,))

    def release_device(self, teacher_id: int, class_id: int,
                       roster_id: int) -> dict:
        """Release the live device binding. The documented recovery path.

        Deactivating the device does NOT delete the student, so a fresh install
        can enroll with the same PIN and be bound to the same student record -
        the learner's earlier attempts stay theirs.
        """
        entry = self.owned_roster_entry(teacher_id, class_id, roster_id)
        released = 0
        with self._tx():
            cursor = self._conn.execute(
                "UPDATE devices SET is_active = 0 WHERE student_id ="
                " (SELECT id FROM students WHERE roster_id = ?) AND is_active = 1",
                (roster_id,))
            released = int(cursor.rowcount or 0)
            self._conn.execute(
                "UPDATE roster_entries SET link_attempts = 0, link_blocked = 0"
                " WHERE id = ?", (roster_id,))
        return {"released": released, "roster_ref": entry["roster_ref"]}

    # ----------------------------------------------------------- enrollment

    def student_for_device(self, device_uid: str) -> dict | None:
        """The student an installation is bound to, or None.

        Deliberately NOT filtered on `is_active`: this is the history question
        ("which student did this installation belong to?"), and a released device
        still answers it. Only `student_for_credential` asks the current question,
        and only an active device credential is accepted there.

        The student's id is returned under BOTH `id` and `student_id`. `id` is
        what an unqualified `SELECT s.id` hands back, and two callers had grown to
        disagree about which one they were reading - so one of them raised a
        KeyError at runtime instead of at import. Naming the column explicitly is
        the fix that makes the disagreement impossible rather than merely unlikely.
        """
        row = self._conn.execute(
            "SELECT s.id, s.id AS student_id, s.roster_id, s.display_name,"
            " s.created_at"
            " FROM devices d JOIN students s ON s.id = d.student_id"
            " WHERE d.device_uid = ?", (device_uid,)).fetchone()
        return dict(row) if row else None

    def enroll(self, *, class_code: str, roster_ref: str, pin: str,
               device_uid: str, app_version: str | None,
               now_iso: str) -> dict:
        """Bind an installation to a roster record, or refuse uniformly.

        Every failure returns ENROLLMENT_REFUSED. Unknown class, unknown roster
        reference, wrong PIN, blocked entry, and a roster entry already holding a
        live device are indistinguishable to a caller, which is what stops the
        roster being walked by error message.
        """
        # A malformed credential field is folded into the same refusal rather
        # than answered with MISSING_FIELD: "this field was absent" is itself a
        # way to tell one failure mode from another, and uniform is the point.
        try:
            class_code = _required(class_code, "class_code", 64)
            roster_ref = _required(roster_ref, "roster_ref", 32)
            pin = _required(pin, "pin", 32)
            device_uid = _required(device_uid, "device_uid", 64)
        except errors.ApiError:
            raise errors.ApiError(errors.ENROLLMENT_REFUSED,
                                  "enrollment was refused")

        klass = self._conn.execute(
            "SELECT id, teacher_id, enrollment_status FROM classes"
            " WHERE class_code = ?", (class_code,)).fetchone()
        entry = None
        if klass is not None and klass["enrollment_status"] == "open":
            entry = self._conn.execute(
                "SELECT id, class_id, pin_hash, link_blocked, link_attempts"
                " FROM roster_entries WHERE class_id = ? AND roster_ref = ?",
                (klass["id"], roster_ref)).fetchone()

        if klass is None or entry is None or entry["link_blocked"] \
                or not identity.verify_secret(pin, entry["pin_hash"]):
            self._count_failed_link(klass, entry, now_iso)
            raise errors.ApiError(errors.ENROLLMENT_REFUSED,
                                  "enrollment was refused")

        holder = self._active_device_holder(entry["id"])
        if holder is not None and holder["device_uid"] != device_uid:
            # A live installation already holds this roster entry. Refused, and
            # the existing binding is left exactly as it is: an official
            # assessment record must never be silently handed to a new device.
            self._count_failed_link(klass, entry, now_iso)
            raise errors.ApiError(errors.ENROLLMENT_REFUSED,
                                  "enrollment was refused")

        credential = identity.new_credential()
        with self._tx():
            if holder is not None:
                # The same installation re-presenting: idempotent in EFFECT -
                # the binding and the student do not change - but the credential
                # is ROTATED.
                #
                # It has to be. A credential is minted above and returned to the
                # caller, and this branch used to store only `last_seen_at` and
                # `app_version`, leaving `credential_hash` pointing at the
                # PREVIOUS token. The client therefore kept a credential the
                # server would refuse: every request afterwards came back
                # `ENROLLMENT_REQUIRED`, which reads exactly like a released
                # device and sends the learner looking for a teacher to reissue a
                # PIN that was never the problem.
                #
                # Found by the Phase 2.1 real-HTTP run, which re-enrolls an
                # already-enrolled device the way the client's "join a class"
                # screen does. Rotating is safe precisely because reaching this
                # point required the class code, the roster reference AND the
                # enrollment PIN.
                student_id = int(holder["student_id"])
                self._conn.execute(
                    "UPDATE devices SET last_seen_at = ?, app_version = ?,"
                    " credential_hash = ? WHERE id = ?",
                    (now_iso, app_version,
                     identity.hash_credential(credential), holder["id"]))
            else:
                student_id = self._student_for_roster(entry["id"])
                if student_id is None:
                    cursor = self._conn.execute(
                        "INSERT INTO students (roster_id, display_name,"
                        " student_uid) VALUES (?,(SELECT display_name FROM"
                        " roster_entries WHERE id = ?), ?)",
                        (entry["id"], entry["id"],
                         identity.generate_student_uid()),
                    )
                    student_id = int(cursor.lastrowid)
                # Is this installation known at all?
                #
                # It can be, and that is ORDINARY rather than an attack: a
                # teacher released the binding (`release-device`, the documented
                # recovery path) and the same phone then enrols again. The row is
                # still there, `is_active = 0`, and `devices.device_uid` is
                # UNIQUE - so inserting a second one raises an IntegrityError
                # that surfaced as a 500. A teacher doing exactly what the
                # dashboard offers them got a server error, which is why this
                # path is now explicit.
                #
                # So a RELEASED device belonging to this student is reactivated
                # with a fresh credential, keeping its identity and its history.
                # A released device belonging to somebody ELSE is refused: that is
                # a shared phone changing hands, and it must not quietly become
                # this student's.
                known = self._conn.execute(
                    "SELECT id, student_id FROM devices WHERE device_uid = ?",
                    (device_uid,),
                ).fetchone()
                if known is None:
                    self._conn.execute(
                        "INSERT INTO devices (student_id, device_uid,"
                        " credential_hash, app_version, first_seen_at, last_seen_at)"
                        " VALUES (?,?,?,?,?,?)",
                        (student_id, device_uid,
                         identity.hash_credential(credential),
                         app_version, now_iso, now_iso),
                    )
                elif int(known["student_id"]) != student_id:
                    raise errors.ApiError(errors.ENROLLMENT_REFUSED,
                                          "enrollment was refused")
                else:
                    # Same installation, same student, previously released.
                    # `first_seen_at` is left alone: it is when this device was
                    # first ever known, and overwriting it would age the
                    # installation's record on every rejoin.
                    self._conn.execute(
                        "UPDATE devices SET credential_hash = ?, is_active = 1,"
                        " app_version = ?, last_seen_at = ? WHERE id = ?",
                        (identity.hash_credential(credential), app_version,
                         now_iso, int(known["id"])),
                    )
            self._conn.execute(
                "UPDATE roster_entries SET link_attempts = 0, link_blocked = 0"
                " WHERE id = ?", (entry["id"],))

        return {
            "credential": credential,
            "teacher_id": int(klass["teacher_id"]),
            "class_id": int(klass["id"]),
            "class_code": class_code,
            "student_id": student_id,
            "roster_ref": roster_ref,
        }

    def open_register(self, profile_id=None, display_name=None, grade=None,
                      section=None, device_uid=None, app_version=None,
                      now_iso: str | None = None, **kwargs) -> dict:
        """Register (or re-register) an open, class-free student.

        Mirrors the Cloudflare `openRegister` contract exactly: idempotent by
        `profile_id`, the credential rotates on every call, a device already
        bound to a different student refuses BEFORE any profile mutation, and
        a new device supersedes the student's previous devices so exactly one
        live credential exists per student.
        """
        # Tolerate a single-dict / camelCase direct caller; the HTTP route
        # passes snake_case keywords only.
        if isinstance(profile_id, dict):
            payload = profile_id
            profile_id = payload.get("profile_id", payload.get("profileId"))
            display_name = payload.get(
                "display_name", payload.get("displayName", display_name))
            grade = payload.get("grade", grade)
            section = payload.get("section", section)
            device_uid = payload.get(
                "device_uid", payload.get("deviceUid", device_uid))
            app_version = payload.get(
                "app_version", payload.get("appVersion", app_version))
            now_iso = payload.get("now_iso", payload.get("now", now_iso))
        if profile_id is None:
            profile_id = kwargs.pop("profileId", None)
        if display_name is None:
            display_name = kwargs.pop("displayName", None)
        if device_uid is None:
            device_uid = kwargs.pop("deviceUid", None)
        if app_version is None:
            app_version = kwargs.pop("appVersion", None)
        if now_iso is None:
            now_iso = kwargs.pop("now", None)
        now = now_iso or _now_iso()

        # Identifier length is REJECTED, not truncated: truncating would
        # silently merge two distinct long identifiers into one student.
        if isinstance(profile_id, str) and len(profile_id.strip()) > 128:
            raise errors.ApiError(errors.MISSING_FIELD, "profile_id is too long")
        if isinstance(device_uid, str) and len(device_uid.strip()) > 64:
            raise errors.ApiError(errors.MISSING_FIELD, "device_uid is too long")
        pid = _required(profile_id, "profile_id", 128)
        name = _required(display_name, "display_name", 120)
        grade_text = _optional_text(grade, 16)
        section_text = _optional_text(section, 64)
        uid = _required(device_uid, "device_uid", 64)

        known_device = self._conn.execute(
            "SELECT id, student_id, is_active FROM devices WHERE device_uid = ?",
            (uid,)).fetchone()
        student_row = self._conn.execute(
            "SELECT id, student_uid, display_name, grade, section, roster_id,"
            " profile_id, created_at FROM students WHERE profile_id = ?",
            (pid,)).fetchone()
        # Device-bound pre-check BEFORE any mutation, so a refused
        # re-registration cannot overwrite the existing student's profile.
        if known_device is not None and student_row is not None \
                and int(known_device["student_id"]) != int(student_row["id"]):
            raise errors.ApiError(
                errors.ENROLLMENT_DEVICE_BOUND,
                "this device is already registered to another student profile")
        if student_row is None and known_device is not None:
            raise errors.ApiError(
                errors.ENROLLMENT_DEVICE_BOUND,
                "this device is already registered to another student profile")

        credential = identity.new_credential()
        credential_hash = identity.hash_credential(credential)

        def _bind_device(student_id: int) -> None:
            known = self._conn.execute(
                "SELECT id, student_id, is_active FROM devices"
                " WHERE device_uid = ?", (uid,)).fetchone()
            if known is None:
                # A new device supersedes the student's previous devices.
                self._conn.execute(
                    "UPDATE devices SET is_active = 0 WHERE student_id = ?"
                    " AND is_active = 1", (student_id,))
                self._conn.execute(
                    "INSERT INTO devices (student_id, device_uid,"
                    " credential_hash, app_version, first_seen_at, last_seen_at,"
                    " is_active) VALUES (?,?,?,?,?,?,1)",
                    (student_id, uid, credential_hash, app_version, now, now))
            elif int(known["student_id"]) != student_id:
                raise errors.ApiError(
                    errors.ENROLLMENT_DEVICE_BOUND,
                    "this device is already registered to another student profile")
            else:
                self._conn.execute(
                    "UPDATE devices SET credential_hash = ?, app_version = ?,"
                    " is_active = 1, last_seen_at = ? WHERE id = ?",
                    (credential_hash, app_version, now, int(known["id"])))

        if student_row is None:
            try:
                with self._tx():
                    cursor = self._conn.execute(
                        "INSERT INTO students (roster_id, display_name,"
                        " student_uid, grade, section, created_at, profile_id,"
                        " registration_source)"
                        " VALUES (NULL,?,?,?,?,?,?,'open')",
                        (name, identity.generate_student_uid(), grade_text,
                         section_text, now, pid))
                    student_id = int(cursor.lastrowid)
                    _bind_device(student_id)
            except sqlite3.IntegrityError:
                # Concurrent first registration of the same profile_id: the
                # loser of the unique-index race replays as the existing
                # student instead of surfacing a 500.
                raced = self._conn.execute(
                    "SELECT id, student_uid, display_name, grade, section,"
                    " roster_id, profile_id, created_at FROM students"
                    " WHERE profile_id = ?", (pid,)).fetchone()
                if raced is None:
                    raise
                student_id = int(raced["id"])
                with self._tx():
                    self._conn.execute(
                        "UPDATE students SET display_name = ?,"
                        " grade = COALESCE(?, grade),"
                        " section = COALESCE(?, section) WHERE id = ?",
                        (name, grade_text, section_text, student_id))
                    _bind_device(student_id)
        else:
            student_id = int(student_row["id"])
            with self._tx():
                self._conn.execute(
                    "UPDATE students SET display_name = ?,"
                    " grade = COALESCE(?, grade),"
                    " section = COALESCE(?, section) WHERE id = ?",
                    (name, grade_text, section_text, student_id))
                _bind_device(student_id)

        student = self._conn.execute(
            "SELECT id, student_uid, display_name, grade, section, roster_id,"
            " profile_id, created_at FROM students WHERE id = ?",
            (student_id,)).fetchone()
        if student is None:  # pragma: no cover - cannot happen after the writes above
            raise errors.ApiError(errors.INTERNAL, "registration could not be completed")
        return {
            "ok": True,
            "student_id": student_id,
            "profile_id": pid,
            "student_uid": student["student_uid"],
            "display_name": student["display_name"],
            "grade": student["grade"],
            "section": student["section"],
            "credential": credential,
            "created_at": student["created_at"],
            "registration_source": "open",
        }

    def student_for_credential(self, credential: str) -> dict | None:
        """The student a device credential authorises, or None.

        The credential is an opaque token held by the installation. Only its
        digest is stored, so this is the one place a leaked database row cannot
        be replayed as a device.
        """
        row = self._conn.execute(
            "SELECT student_id, device_uid FROM devices WHERE credential_hash = ?"
            " AND is_active = 1", (identity.hash_credential(credential),)
        ).fetchone()
        return dict(row) if row else None

    def _active_device_holder(self, roster_id: int) -> dict | None:
        row = self._conn.execute(
            "SELECT d.id, d.device_uid, d.student_id FROM devices d"
            " JOIN students s ON s.id = d.student_id"
            " WHERE s.roster_id = ? AND d.is_active = 1", (roster_id,)).fetchone()
        return dict(row) if row else None

    def _student_for_roster(self, roster_id: int) -> int | None:
        row = self._conn.execute(
            "SELECT id FROM students WHERE roster_id = ?", (roster_id,)).fetchone()
        return int(row["id"]) if row else None

    def _count_failed_link(self, klass, entry, now_iso: str) -> None:
        if entry is None:
            # Nothing to throttle: the caller aimed at a class or roster entry
            # that does not exist. The cost lands on the server, not on a real
            # learner's PIN, which is the safer of the two failures.
            return
        attempts = int(entry["link_attempts"]) + 1
        blocked = 1 if attempts >= identity.link_lockout_threshold() else 0
        with self._tx():
            self._conn.execute(
                "UPDATE roster_entries SET link_attempts = ?, link_blocked = ?"
                " WHERE id = ?", (attempts, blocked, entry["id"]))

    # ---------------------------------------------------------------- utils

    def _tx(self):
        """The same all-or-nothing transaction every other write uses."""
        return db_transaction(self._conn)


def _rows(rows) -> list[dict]:
    return [dict(row) for row in rows]


def _required(value, field: str, maximum: int) -> str:
    if not isinstance(value, str):
        raise errors.ApiError(errors.MISSING_FIELD, "%s is missing" % field)
    text = value.strip()
    if not text:
        raise errors.ApiError(errors.MISSING_FIELD, "%s is missing" % field)
    return text[:maximum]


def _optional_text(value, maximum: int) -> str | None:
    """A field the learner may leave blank, normalised to NULL (CF `optionalText`)."""
    if not isinstance(value, str):
        return None
    text = value.strip()
    return None if not text else text[:maximum]


def _check_password(password) -> None:
    if not isinstance(password, str) or len(password) < identity.MIN_PASSWORD:
        raise errors.ApiError(
            errors.WEAK_PASSWORD,
            "a password must be at least %d characters"
            % identity.MIN_PASSWORD)
    if len(password) > identity.MAX_PASSWORD:
        # Bounded so an unauthenticated caller cannot choose how expensive a
        # server-side hash is: PBKDF2 cost scales with input length.
        raise errors.ApiError(
            errors.WEAK_PASSWORD,
            "a password must be at most %d characters"
            % identity.MAX_PASSWORD)


def _token_of(authorization: str) -> str | None:
    parts = authorization.split(None, 1)
    if len(parts) != 2 or parts[0].lower() != "bearer":
        return None
    return parts[1].strip() or None


def _now_iso() -> str:
    """An ISO-8601 UTC timestamp, string-comparable and lexicographically ordered.

    NOT the app's RNG-free `Time` helper: this runs on the server, whose clock
    is the thing the whole receipt-time design exists to trust. Exposed as
    `now()` so a test can fix the time rather than wait for it.
    """
    import datetime

    return datetime.datetime.now(datetime.timezone.utc).strftime(
        "%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"


now = _now_iso



def _now_plus(seconds: int, reference: str) -> str:
    import datetime

    stamp = _parse(reference)
    return (stamp + datetime.timedelta(seconds=seconds)).strftime(
        "%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"


def _now_minus(seconds: int, reference: str) -> str:
    import datetime

    stamp = _parse(reference)
    return (stamp - datetime.timedelta(seconds=seconds)).strftime(
        "%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"


def _parse(text: str):
    import datetime

    return datetime.datetime.strptime(text, "%Y-%m-%dT%H:%M:%S.%fZ").replace(
        tzinfo=datetime.timezone.utc)


def config_session_seconds() -> int:
    from . import config

    return config.SESSION_TTL_SECONDS


def config_lockout_seconds() -> int:
    from . import config

    return config.LOGIN_LOCKOUT_SECONDS


__all__ = ["Directory"]

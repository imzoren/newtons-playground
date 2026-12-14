"""Shared fixtures for the Phase 3A suite.

Every test gets its own temporary SQLite database in `backend/tmp/`, created from
the real migrations. Nothing here reads or writes the Godot `user://` directory,
and `test_17_isolation` asserts that the suite never even touches such a path.
"""

from __future__ import annotations

import json
import os
import shutil
import sqlite3
import sys
import tempfile
import threading
import unittest
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer
from pathlib import Path

# PBKDF2 costs ~0.2s per call at the production iteration count, and a suite that
# hashes several hundred passwords and PINs would take minutes. Lower the COUNT for
# the tests only: the algorithm, the per-secret salt, the stored format and the
# constant-time comparison are all still the real ones, so every property the tests
# assert about them still holds. A test that wanted the real cost would set
# NP_PBKDF2_ITERATIONS itself; `setdefault` keeps that possible.
#
# config reads this at import time, so it has to be set BEFORE app.config is
# imported below.
os.environ.setdefault("NP_PBKDF2_ITERATIONS", "1000")

# Teacher self-registration is CLOSED by default in a deployed server
# (config.teacher_registration_enabled). The harness stands in for a deployment
# whose operator has explicitly opened registration, so the suites that exercise
# "register, then use the session" as a FLOW keep testing that flow.
#
# This is `setdefault` for the same reason as above: a test that wants to assert
# the closed default sets the variable to "0" itself, and restores it afterwards.
# Nothing here weakens the production default - it is set per test process, and
# the server's own default stays closed.
os.environ.setdefault("NP_ALLOW_TEACHER_REGISTRATION", "1")

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app import config, db, errors, payload, records, semantic, seed, store, verify  # noqa: E402
from app import directory as directory_mod  # noqa: E402
from app.directory import Directory  # noqa: E402
from app.structure import SESSION_TO_LAW  # noqa: E402

SYNTHETIC = Path(__file__).resolve().parents[1] / "seed" / "synthetic"

# The bank version most recently loaded on a connection, so a test body can call
# submit(...) without restating the label its setUp used. An explicit version=
# always overrides it. Keyed by connection identity because two tests' fixtures
# must not be able to alias each other.
_LAST_VERSION: dict[int, str] = {}

DEV_UID = "tst-dev-uid-0000000000000001"
DEV_DEVICE = "tst-device-0000000000000001"


def make_db(name: str) -> tuple[sqlite3.Connection, Path]:
    """A fresh, migrated database of our own. Never the configured default."""
    path = config.TEST_TMP / name
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists():
        path.unlink()
    conn = db.connect(path)
    db.up(conn)
    return conn, path


def _normalise(rows: list[dict]) -> list[dict]:
    """Present fixture rows in one shape, whatever the file's own field names.

    A synthetic fixture stores the app's own field names (`id`, `session`,
    `correct`, `a_en`). The tests - and the rest of this module - work with
    `qid`, so the translation happens once here instead of at every call site,
    where it would be easy to get subtly wrong.
    """
    out = []
    for row in rows:
        options = row.get("a_en") or []
        out.append({
            "qid": row["id"],
            "session": int(row["session"]),
            "correct": int(row.get("correct", 0)),
            "a_en": options,
            "_law_id": row.get("_law_id"),
        })
    return out


def _validate_fixture(questions: list[dict]) -> None:
    """A structural check for a SYNTHETIC fixture.

    The real bank's validator asserts the full six-session shape, which a
    single-session fixture deliberately does not have. What must still hold for
    every fixture is that it is internally possible: known sessions, no
    duplicate ids, non-empty options, and a correct index that exists.
    """
    seen: set[int] = set()
    seen_ids: set[str] = set()
    for row in questions:
        session = row["session"]
        if session not in SESSION_TO_LAW:
            raise AssertionError("fixture uses an unknown session %r" % (session,))
        seen.add(session)
        if row["id"] in seen_ids:
            raise AssertionError("fixture repeats a question id %r" % row["id"])
        seen_ids.add(row["id"])
        options = row.get("a_en") or []
        if len(options) < 2:
            raise AssertionError("fixture question %s has too few options"
                                 % row["id"])
        if not (0 <= int(row.get("correct", 0)) < len(options)):
            raise AssertionError("fixture question %s has an out-of-range key"
                                 % row["id"])


def load_synthetic(conn, fixture: str, version: str) -> list[dict]:
    """Load a synthetic fixture into the bank under our own version label."""
    path = SYNTHETIC / fixture
    raw = seed.read_bank(path)
    # Validate first: the validator speaks the fixture's own field names.
    _validate_fixture(raw)
    questions = _normalise(raw)
    with conn:
        conn.execute(
            "INSERT OR REPLACE INTO assessment_versions ("
            "  version, source_file, question_count, session_count, loaded_at"
            ") VALUES (?,?,?,?,strftime('%Y-%m-%dT%H:%M:%fZ','now'))",
            (
                version,
                str(path),
                len(questions),
                len({row["session"] for row in questions}),
            ),
        )
        # One row per session, so the session-to-law mapping is a checked fact
        # rather than an inference from ten separate question rows.
        sessions: dict[int, dict] = {}
        for row in questions:
            bucket = sessions.setdefault(
                row["session"],
                {"law_id": row.get("_law_id") or SESSION_TO_LAW[row["session"]],
                 "count": 0},
            )
            bucket["count"] += 1
        conn.executemany(
            "INSERT OR REPLACE INTO assessment_sessions ("
            "  version, session_no, law_id, question_count) VALUES (?,?,?,?)",
            [(version, s, v["law_id"], v["count"])
             for s, v in sorted(sessions.items())],
        )
        conn.executemany(
            "INSERT OR REPLACE INTO assessment_questions ("
            "  version, qid, session_no, law_id, q_index, option_count, correct_idx"
            ") VALUES (?,?,?,?,?,?,?)",
            [
                (
                    version,
                    row["qid"],
                    row["session"],
                    row.get("_law_id") or SESSION_TO_LAW[row["session"]],
                    index,
                    len(row.get("a_en") or []),
                    int(row.get("correct", 0)),
                )
                for index, row in enumerate(questions)
            ],
        )
    # Remember the version so a test body can simply say submit(...) without
    # repeating the label it used in setUp. Explicit `version=` still wins.
    _LAST_VERSION[id(conn)] = version
    return questions


def submit(conn, entry: dict, *, version: str | None = None,
           uid: str = DEV_UID, credential: str | None = None):
    """Parse, verify and register one attempt. The same path the route takes.

    Returns a per-record result, exactly as a batch does. A record that fails
    validation is REJECTED rather than raised, because that is what the API
    returns for it - a client that could not store one record still needs to
    learn what happened to its colleagues in the same batch.

    The one exception that propagates is ATTEMPT_ID_CONFLICT, which is a 409 for
    the whole request rather than a per-record rejection.

    Pass `credential` to exercise the Phase 3B attribution path: the roster-
    linked `student_id` is resolved from the device binding exactly as the route
    resolves it, and the same identity checks apply.
    """
    parsed = payload.parse_attempt(entry)
    resolved = version or _LAST_VERSION.get(id(conn))
    if resolved is None:
        raise AssertionError(
            "no bank version given and none loaded on this connection")

    bound = None
    if credential:
        bound = Directory(conn).student_for_credential(credential)
        if bound is None:
            raise errors.ApiError(errors.DEVICE_NOT_BOUND,
                                  "that device credential is not linked")

    # The semantic hash is built from the request's own values, and the conflict
    # check runs BEFORE validation - the same order the route uses, so a
    # conflicting retry is a conflict even if its payload would not have passed.
    canonical = semantic.canonical_payload(
        session=parsed["session"],
        law_id=parsed["law_id"],
        assessment_version=resolved,
        answers=_raw_answers(parsed),
        claims=parsed["claims"],
    )
    digest = semantic.hash_payload(canonical)
    register = store.Register(conn)
    already = register.resolve_existing(parsed["attempt_id"], digest)
    if already is not None:
        return already

    # A bound installation may only report its OWN device, and never names the
    # roster link itself: student_id comes from the binding, not the request.
    student_id = None
    if bound is not None:
        if parsed["device_uid"] and parsed["device_uid"] != bound["device_uid"]:
            return records.record_rejected(
                parsed["attempt_id"], errors.IDENTITY_MISMATCH,
                "the installation's device does not match its binding")
        student_id = int(bound["student_id"])

    try:
        verified = verify.verify_attempt(conn, parsed, resolved)
    except errors.ApiError as exc:
        if exc.code == errors.ATTEMPT_ID_CONFLICT:
            raise
        return records.record_rejected(parsed["attempt_id"], exc.code, exc.detail)

    register = store.Register(conn)
    return register.register(
        verified,
        student_uid=uid,
        device_uid=parsed["device_uid"],
        app_version=parsed["app_version"],
        client_taken_at_ms=parsed["client_taken_at_ms"],
        assessment_version=resolved,
        payload_hash=digest,
        claims=parsed["claims"],
        student_id=student_id,
    )


def _raw_answers(parsed: dict) -> list[tuple[str, int]]:
    """The submitted answers as (qid, choice) pairs, ignoring unusable entries."""
    out: list[tuple[str, int]] = []
    for answer in parsed.get("answers") or []:
        if not isinstance(answer, dict):
            continue
        qid = answer.get("qid")
        choice = answer.get("choice")
        if isinstance(qid, str) and isinstance(choice, int) and not isinstance(
                choice, bool):
            out.append((qid.strip(), choice))
    return out


def answers_all(version_questions: list[dict], *, correct_every: bool = True) -> list[dict]:
    """A valid answer set for a synthetic bank, all right or all wrong."""
    out = []
    for row in version_questions:
        option_count = len(row.get("a_en") or [])
        if correct_every:
            choice = int(row["correct"])
        else:
            choice = (int(row["correct"]) + 1) % option_count if option_count > 1 else 0
        out.append({"qid": row["qid"], "choice": choice})
    return out


def entry(*, attempt_id: str, answers: list[dict], session: int = 1,
          law_id: str = "first", claims: dict | None = None,
          **extra) -> dict:
    """A well-formed attempt entry. Callers override individual fields."""
    base = {
        "attempt_id": attempt_id,
        "session": session,
        "law_id": law_id,
        "app_version": "1.1",
        "answers": answers,
    }
    if claims is not None:
        base["claims"] = claims
    base.update(extra)
    return base


class Phase3ACase(unittest.TestCase):
    """Base case with its own database, torn down afterwards."""

    def setUp(self) -> None:
        self._counter = 0
        self.conn, self.db_path = make_db("%s.sqlite" % self.id().split(".")[-1])

    def tearDown(self) -> None:
        try:
            self.conn.close()
        finally:
            if self.db_path.exists():
                self.db_path.unlink()

    def count_rows(self, table: str) -> int:
        return int(self.conn.execute("SELECT COUNT(*) AS n FROM %s" % table).fetchone()["n"])


# ---------------------------------------------------------------------------
# Phase 3B fixtures. Synthetic teachers, classes and roster entries only.
# ---------------------------------------------------------------------------

TEACHER_EMAIL = "teacher@example.invalid"
TEACHER_PASSWORD = "a-sufficiently-long-password"
SECOND_TEACHER_EMAIL = "other@example.invalid"


def make_teacher(conn, *, email: str = TEACHER_EMAIL,
                 display_name: str = "Test Teacher",
                 password: str = TEACHER_PASSWORD,
                 username: str | None = None) -> dict:
    """Register a teacher and return their live session.

    Registration and login are deliberately two calls here. Folding them into one
    helper meant a test that wanted "a failed login" got the registration error
    instead, and never reached the authentication path at all - which is how a
    lockout test passed without ever exercising a lockout.
    """
    directory = Directory(conn)
    teacher = directory.create_teacher(email, display_name, password,
                                       username=username)
    session = directory.authenticate_teacher(username or email, password,
                                             now_iso=directory_mod.now())
    session["teacher"] = teacher
    return session


def login(conn, *, email: str = TEACHER_EMAIL,
          password: str = TEACHER_PASSWORD,
          username: str | None = None) -> dict:
    """Authenticate and return a fresh session, without registering anything."""
    directory = Directory(conn)
    session = directory.authenticate_teacher(
        username or email, password, now_iso=directory_mod.now())
    session["teacher"] = directory.teacher_public(session["teacher_id"])
    return session


def make_class(conn, teacher_id: int, display_name: str = "9-Zinnia") -> dict:
    return Directory(conn).create_class(teacher_id, display_name)


def make_roster_entry(conn, teacher_id: int, class_id: int,
                      display_name: str = "Student One") -> dict:
    """A roster entry plus the ONE-TIME plaintext PIN the teacher would be shown."""
    return Directory(conn).add_roster_entry(teacher_id, class_id, display_name)


def enroll(conn, *, class_code: str, roster_ref: str, pin: str,
           device_uid: str, app_version: str = "1.1") -> dict:
    return Directory(conn).enroll(
        class_code=class_code, roster_ref=roster_ref, pin=pin,
        device_uid=device_uid, app_version=app_version,
        now_iso=directory_mod.now())


def roster_id_for_ref(conn, teacher_id: int, class_id: int,
                     roster_ref: str) -> int:
    """Resolve a roster entry by its reference, deterministically.

    Why not `list_roster(...)[0]["id"]`: the entries are created at the same
    instant in a test, and `ORDER BY created_at` on equal timestamps is not
    stable - it returned the second entry first, which made a release target
    the wrong learner. The reference is the identifier the teacher reads
    aloud, so it is what every release and enrollment should be keyed on.
    """
    from app import directory as d
    d.Directory(conn).owned_class(teacher_id, class_id)
    row = conn.execute(
        "SELECT id FROM roster_entries WHERE class_id = ? AND roster_ref = ?",
        (class_id, roster_ref)).fetchone()
    if row is None:
        raise AssertionError("no roster entry with reference %r" % roster_ref)
    return int(row["id"])


class Phase3BCase(Phase3ACase):
    """Base case with one teacher, one class and one roster entry ready."""

    def setUp(self) -> None:
        super().setUp()
        self.session = make_teacher(self.conn)
        self.teacher = self.session["teacher"]
        self.klass = make_class(self.conn, self.teacher["id"])
        self.roster = make_roster_entry(self.conn, self.teacher["id"],
                                        self.klass["id"])
        # `roster` carries the one-time PIN; drop it so a test cannot
        # accidentally assert on a value that would have leaked.
        self.pin = self.roster.pop("pin")
        self.class_code = self.roster.pop("class_code")
        self.roster_ref = self.roster["roster_ref"]


# ---------------------------------------------------------------------------
# An in-process HTTP harness.
#
# Tests 22 and 23 exercise the ROUTES, not the service layer. That is a
# deliberate second layer on top of 19-21 and 24-25: the service tests prove the
# rules hold, and only a real request proves the rules are actually wired to the
# paths a caller can reach. A rule enforced in the directory but not called by
# the router passes every service test and protects nothing.
# ---------------------------------------------------------------------------

class HttpCase(unittest.TestCase):
    """A real server on a real socket, against its own throwaway database.

    The database is INJECTED into the server instance (`httpd.db_path`), not
    pointed at by mutating `NP_DB_PATH`.

    That distinction is the whole point. `config.db_path()` reads the
    PROCESS-GLOBAL environment at call time, and `ThreadingHTTPServer` serves
    each request on its own thread, so a server still draining a request could
    resolve whatever another test had just set that global to - and quietly read
    or write the wrong database. That showed up as an intermittent failure in
    an unrelated test roughly one run in twenty.

    Binding the path to the server removes the shared mutable state entirely, so
    two HTTP servers alive in one process cannot address each other's data no
    matter how their threads interleave.

    Binding port 0 lets the OS pick a free port, so these tests never collide
    with a development server someone has left running on 8765.
    """

    def setUp(self) -> None:
        # Inside TEST_TMP, not the system temp directory: the suite's own sweep
        # then owns these files, so a crashed run cannot leave a database behind
        # in a place nothing cleans.
        self._tmp = Path(tempfile.mkdtemp(prefix="http-", dir=str(config.TEST_TMP)))
        self.db_path = self._tmp / "http.sqlite"

        from app import server as server_mod

        self.server = server_mod
        self.conn = db.connect(self.db_path)
        db.up(self.conn)
        # Under `config.BANK_VERSION`, not a label of our own: the attempt route
        # verifies against the configured version, so seeding under anything else
        # would fail every batch with UNKNOWN_BANK_VERSION and prove nothing
        # about attribution.
        self.questions = load_synthetic(self.conn, "bank_ok.json",
                                        config.BANK_VERSION)

        self.httpd = ThreadingHTTPServer(("127.0.0.1", 0), server_mod.Handler)
        # The injection point. Read per request by `Handler._server_db_path`.
        self.httpd.db_path = str(self.db_path)
        self.port = self.httpd.server_address[1]
        self._thread = threading.Thread(target=self.httpd.serve_forever,
                                        daemon=True)
        self._thread.start()

    def tearDown(self) -> None:
        self.httpd.shutdown()
        self.httpd.server_close()
        # Wait for the accept loop to actually finish, and assert it did. A
        # silent timeout here is exactly what let a previous test's thread keep
        # running into the next one, so it is treated as a failure instead of
        # being absorbed into a generous timeout.
        self._thread.join(timeout=10)
        if self._thread.is_alive():
            self.fail("HTTP server thread did not stop within 10s")
        # Drop the binding before the database is removed, so a later server
        # cannot be handed a path to a file that no longer exists.
        self.httpd.db_path = None
        self.conn.close()
        # `ignore_errors` because on Windows a handle can outlive close(); an
        # unremovable temp directory is untidy, not a test failure. The suite's
        # own sweep clears anything left behind.
        shutil.rmtree(self._tmp, ignore_errors=True)

    # -- requests ------------------------------------------------------------
    def request(self, method: str, path: str, body=None, headers=None,
                token: str | None = None):
        """Perform a request. Returns (status, decoded_json).

        An HTTP error is a normal outcome for most of these tests, so the
        urllib HTTPError is unwrapped rather than propagated.
        """
        data = None
        sent = dict(headers or {})
        if body is not None:
            data = json.dumps(body).encode("utf-8")
            sent["Content-Type"] = "application/json"
        if token is not None:
            sent["Authorization"] = "Bearer %s" % token
        request = urllib.request.Request(
            "http://127.0.0.1:%d%s" % (self.port, path),
            data=data, method=method, headers=sent)
        try:
            with urllib.request.urlopen(request, timeout=10) as response:
                raw = response.read()
                status = response.status
        except urllib.error.HTTPError as exc:
            raw = exc.read()
            status = exc.code
        return status, (json.loads(raw.decode("utf-8")) if raw else {})

    def error_code(self, response) -> str:
        return response[1].get("error", {}).get("code", "")

    # -- fixtures ------------------------------------------------------------
    def teacher_token_after_registering(self) -> str:
        """Register the standard synthetic teacher, then log in.

        Two calls on purpose. Registration returns no token, so a test that only
        registered would have nothing to send as a session and would quietly
        stop testing the thing it came to test.
        """
        status, body = self.request("POST", "/v1/teacher/register", {
            "email": TEACHER_EMAIL, "display_name": "HTTP Teacher",
            "password": TEACHER_PASSWORD,
        })
        assert status == 201, body
        return self.teacher_token()

    def teacher_token(self, email: str = TEACHER_EMAIL,
                      password: str = TEACHER_PASSWORD) -> str:
        status, body = self.request("POST", "/v1/teacher/login",
                                    {"email": email, "password": password})
        assert status == 200, body
        return body["access_token"]

    def set_up_class(self, token: str, display_name: str = "9-Zinnia") -> dict:
        status, body = self.request("POST", "/v1/classes",
                                    {"display_name": display_name}, token=token)
        assert status == 201, body
        return body["class"]

    def set_up_roster(self, token: str, class_id: int,
                      display_name: str = "Student One") -> dict:
        status, body = self.request(
            "POST", "/v1/classes/%d/roster" % class_id,
            {"display_name": display_name}, token=token)
        assert status == 201, body
        return body["roster_entry"]

    def batch_body(self, attempt_id: str = "tst-http-attempt-0001",
                   session: int = 1, correct: bool = True) -> dict:
        return {"attempts": [entry(
            attempt_id=attempt_id,
            answers=answers_all(self.questions, correct_every=correct),
            session=session,
            law_id=SESSION_TO_LAW[session],
        )]}

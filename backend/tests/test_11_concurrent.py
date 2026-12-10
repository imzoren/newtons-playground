"""Acceptance test 11: concurrent identical submissions create at most one row.

The mechanism is UNIQUE(attempt_id) plus BEGIN IMMEDIATE. This test exercises the
real thing - many threads through the real register against one file database -
rather than simulating it, because a simulation of a race is not a race.
"""

from __future__ import annotations

import sqlite3
import threading
import unittest

from conftest import DEV_UID, Phase3ACase, entry, load_synthetic, submit

V = "tst-concurrent"


class TestConcurrentDuplicates(Phase3ACase):
    def setUp(self) -> None:
        super().setUp()
        self.questions = load_synthetic(self.conn, "bank_ok.json", V)
        self.correct = [
            {"qid": q["qid"], "choice": int(q["correct"])} for q in self.questions
        ]
        # Close the fixture's connection so each worker owns its own: SQLite
        # connections are per-thread, and sharing one would serialise the test
        # into nothing.
        self.conn.close()

    def tearDown(self) -> None:
        self.conn = sqlite3.connect(str(self.db_path))
        self.conn.row_factory = sqlite3.Row
        super().tearDown()

    def test_twelve_threads_leave_one_row(self) -> None:
        path = self.db_path
        versions = [None] * 12
        errors_seen: list[str] = []
        start = threading.Event()

        def worker(index: int) -> None:
            from app import db, payload, records, semantic, store, verify
            conn = db.connect(path)
            try:
                entry_dict = entry(attempt_id="tst-att-race", answers=self.correct)
                parsed = payload.parse_attempt(entry_dict)
                verified = verify.verify_attempt(conn, parsed, V)
                parsed["_session"] = verified["session_no"]
                parsed["_version"] = V
                parsed["_answers"] = [
                    {"qid": a["qid"], "choice": a["selected_idx"]}
                    for a in verified["answers"]
                ]
                canonical = semantic.canonical_payload(
                    session=verified["session_no"], law_id=parsed["law_id"],
                    assessment_version=V,
                    answers=[(a["qid"], a["choice"]) for a in parsed["_answers"]],
                    claims=parsed["claims"],
                )
                start.wait(5.0)
                result = store.Register(conn).register(
                    verified,
                    student_uid=DEV_UID,
                    device_uid=None,
                    app_version="1.1",
                    client_taken_at_ms=1,
                    assessment_version=V,
                    payload_hash=semantic.hash_payload(canonical),
                    claims=parsed["claims"],
                )
                versions[index] = result["status"]
            except Exception as exc:  # pragma: no cover - reported below
                errors_seen.append("%s: %s" % (type(exc).__name__, exc))
            finally:
                conn.close()

        threads = [threading.Thread(target=worker, args=(i,)) for i in range(12)]
        for t in threads:
            t.start()
        start.set()
        for t in threads:
            t.join(timeout=20.0)

        self.assertEqual(errors_seen, [], "concurrent workers raised: %s" % errors_seen)
        stored = [v for v in versions if v == "stored"]
        duplicated = [v for v in versions if v == "duplicate"]
        # Exactly one write wins; the rest are recognised duplicates.
        self.assertEqual(len(stored), 1, versions)
        self.assertEqual(len(duplicated), 11, versions)

        conn = sqlite3.connect(str(path))
        conn.row_factory = sqlite3.Row
        try:
            n = conn.execute("SELECT COUNT(*) AS n FROM official_attempts"
                             ).fetchone()["n"]
            a = conn.execute("SELECT COUNT(*) AS n FROM official_attempt_answers"
                             ).fetchone()["n"]
        finally:
            conn.close()
        self.assertEqual(n, 1)
        # Exactly one answer set, not twelve interleaved into one attempt.
        self.assertEqual(a, 10)


if __name__ == "__main__":
    unittest.main()

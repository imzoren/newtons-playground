"""Acceptance test 8: batch sizing and multi-attempt batches.

The batch limit is a transport guard, not a security feature: without it a single
request could hold an unbounded payload. The interesting behaviour is that a batch
is processed per record, so one bad entry cannot take down a colleague's good one.
"""

from __future__ import annotations

import json
import unittest

from app import errors, payload

from conftest import Phase3ACase, entry, load_synthetic, submit

V = "tst-batch"


def entries(count: int, prefix: str, answers) -> list[dict]:
    return [
        entry(attempt_id="%s-%03d" % (prefix, i), answers=answers)
        for i in range(count)
    ]


class TestBatch(Phase3ACase):
    def setUp(self) -> None:
        super().setUp()
        self.questions = load_synthetic(self.conn, "bank_ok.json", V)
        self.correct = [
            {"qid": q["qid"], "choice": int(q["correct"])} for q in self.questions
        ]

    # ---- the transport guard -------------------------------------------
    def test_at_the_limit_is_accepted(self) -> None:
        body = json.dumps({"attempts": entries(50, "tst-b", self.correct)}).encode()
        request = payload.parse_body(body)
        self.assertEqual(len(request.attempts), 50)

    def test_over_the_limit_is_refused(self) -> None:
        body = json.dumps({"attempts": entries(51, "tst-b", self.correct)}).encode()
        with self.assertRaises(errors.ApiError) as ctx:
            payload.parse_body(body)
        self.assertEqual(ctx.exception.code, "BATCH_TOO_LARGE")

    def test_an_empty_batch_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            payload.parse_body(b'{"attempts": []}')
        self.assertEqual(ctx.exception.code, "EMPTY_BATCH")

    def test_a_missing_attempts_key_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError):
            payload.parse_body(b"{}")

    def test_a_batch_of_one_is_accepted(self) -> None:
        body = json.dumps({"attempts": entries(1, "tst-b", self.correct)}).encode()
        request = payload.parse_body(body)
        self.assertEqual(len(request.attempts), 1)

    # ---- the per-record behaviour --------------------------------------
    def test_twenty_valid_attempts_all_store(self) -> None:
        results = [submit(self.conn, e) for e in entries(20, "tst-b", self.correct)]
        for r in results:
            self.assertEqual(r["status"], "stored", r)
        self.assertEqual(self.count_rows("official_attempts"), 20)
        self.assertEqual(self.count_rows("official_attempt_answers"), 200)

    def test_a_valid_attempt_beside_an_invalid_one_still_stores(self) -> None:
        # This is the property that makes a mixed batch tolerable: the good
        # record is not held hostage by the bad one.
        good = entry(attempt_id="tst-b-good", answers=self.correct)
        bad = entry(attempt_id="tst-b-bad", answers=self.correct[:-1])
        r1 = submit(self.conn, good)
        r2 = submit(self.conn, bad)
        self.assertEqual(r1["status"], "stored")
        self.assertEqual(r2["status"], "rejected")
        self.assertEqual(self.count_rows("official_attempts"), 1)

    def test_each_attempt_carries_its_own_answers(self) -> None:
        submit(self.conn, entry(attempt_id="tst-b-001", answers=self.correct))
        submit(self.conn, entry(attempt_id="tst-b-002", answers=self.correct))
        rows = self.conn.execute(
            "SELECT attempt_pk, COUNT(*) AS n FROM official_attempt_answers"
            " GROUP BY attempt_pk"
        ).fetchall()
        self.assertEqual([row["n"] for row in rows], [10, 10])


if __name__ == "__main__":
    unittest.main()

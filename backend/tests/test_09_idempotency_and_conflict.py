"""Acceptance tests 9, 10: a retry is a duplicate, a different payload is a conflict.

The distinction is the whole point of the idempotency key. A retry must be free -
a learner on a flaky connection resends and gets no second row - while a
different payload wearing the same id must be refused, because the official
record it would overwrite is not ours to rewrite.
"""

from __future__ import annotations

import unittest

from conftest import Phase3ACase, entry, load_synthetic, submit
from app import errors, semantic

V = "tst-idem"


class TestIdempotencyAndConflict(Phase3ACase):
    def setUp(self) -> None:
        super().setUp()
        self.questions = load_synthetic(self.conn, "bank_ok.json", V)
        self.correct = [
            {"qid": q["qid"], "choice": int(q["correct"])} for q in self.questions
        ]

    def _one(self, attempt_id: str = "tst-att-001", **kw) -> dict:
        return entry(attempt_id=attempt_id, answers=self.correct, **kw)

    # ---- 9: a retry is a duplicate -------------------------------------
    def test_a_retry_returns_duplicate_and_stores_nothing_new(self) -> None:
        first = submit(self.conn, self._one())
        second = submit(self.conn, self._one())
        self.assertEqual(first["status"], "stored")
        self.assertEqual(second["status"], "duplicate")
        self.assertEqual(self.count_rows("official_attempts"), 1)

    def test_a_duplicate_never_adds_answers(self) -> None:
        submit(self.conn, self._one())
        submit(self.conn, self._one())
        self.assertEqual(self.count_rows("official_attempt_answers"), 10)

    def test_a_duplicate_does_not_change_the_original(self) -> None:
        submit(self.conn, self._one())
        before = dict(self.conn.execute("SELECT * FROM official_attempts").fetchone())
        submit(self.conn, self._one())
        after = dict(self.conn.execute("SELECT * FROM official_attempts").fetchone())
        for key in ("attempt_id", "correct_count", "server_received_at",
                    "client_taken_at_ms", "payload_hash"):
            self.assertEqual(before[key], after[key], key)

    def test_a_retry_with_a_differently_ordered_answer_list_is_a_duplicate(self) -> None:
        # Submission order is not content: the same answers in a different
        # sequence are the same run, so this must not become a conflict.
        first = submit(self.conn, self._one())
        reordered = entry(attempt_id="tst-att-001",
                          answers=list(reversed(self.correct)))
        second = submit(self.conn, reordered)
        self.assertEqual(first["status"], "stored")
        self.assertEqual(second["status"], "duplicate")

    def test_a_duplicate_returns_the_original_receipt_time(self) -> None:
        submit(self.conn, self._one())
        original = self.conn.execute(
            "SELECT server_received_at FROM official_attempts"
        ).fetchone()["server_received_at"]
        second = submit(self.conn, self._one())
        self.assertEqual(second["server_received_at"], original)

    # ---- 10: a different payload is a conflict ---------------------------
    def test_different_answers_on_the_same_id_is_a_conflict(self) -> None:
        submit(self.conn, self._one(attempt_id="tst-att-001"))
        other = [dict(a) for a in self.correct]
        other[0]["choice"] = (other[0]["choice"] + 1) % 3
        with self.assertRaises(errors.ApiError) as ctx:
            submit(self.conn, entry(attempt_id="tst-att-001", answers=other))
        self.assertEqual(ctx.exception.code, "ATTEMPT_ID_CONFLICT")

    def test_a_conflict_leaves_the_original_untouched(self) -> None:
        submit(self.conn, self._one(attempt_id="tst-att-001"))
        before = dict(self.conn.execute("SELECT * FROM official_attempts").fetchone())
        other = [dict(a) for a in self.correct]
        other[0]["choice"] = (other[0]["choice"] + 1) % 3
        try:
            submit(self.conn, entry(attempt_id="tst-att-001", answers=other))
        except errors.ApiError:
            pass
        after = dict(self.conn.execute("SELECT * FROM official_attempts").fetchone())
        self.assertEqual(before["payload_hash"], after["payload_hash"])
        self.assertEqual(before["correct_count"], after["correct_count"])
        self.assertEqual(before["server_received_at"], after["server_received_at"])

    def test_a_different_attempt_id_is_a_second_record_not_a_conflict(self) -> None:
        # The idempotency key is the attempt id, so a genuinely different id is
        # simply a second official attempt - which is exactly how a retry of a
        # run the learner took again should be stored.
        submit(self.conn, self._one(attempt_id="tst-att-001"))
        second = submit(self.conn, self._one(attempt_id="tst-att-002"))
        self.assertEqual(second["status"], "stored")
        self.assertEqual(self.count_rows("official_attempts"), 2)

    def test_changed_claims_on_a_retry_is_a_conflict(self) -> None:
        submit(self.conn, self._one(attempt_id="tst-att-001",
                                    claims={"correct": 10, "total": 10,
                                            "pct": 100, "perfect": 1}))
        # The answers are identical, but the client changed its own reported
        # figures. That difference is worth surfacing, not hiding.
        with self.assertRaises(errors.ApiError) as ctx:
            submit(self.conn, self._one(
                attempt_id="tst-att-001",
                claims={"correct": 10, "total": 10, "pct": 100, "perfect": 0}))
        self.assertEqual(ctx.exception.code, "ATTEMPT_ID_CONFLICT")

    def test_the_hash_ignores_the_answer_submission_order(self) -> None:
        answers = [(a["qid"], a["choice"]) for a in self.correct]
        forward = semantic.canonical_payload(
            session=1, law_id="first", assessment_version=V,
            answers=answers, claims=None)
        backward = semantic.canonical_payload(
            session=1, law_id="first", assessment_version=V,
            answers=list(reversed(answers)), claims=None)
        self.assertEqual(semantic.hash_payload(forward),
                         semantic.hash_payload(backward))

    def test_the_hash_ignores_the_client_clock(self) -> None:
        answers = [(a["qid"], a["choice"]) for a in self.correct]
        base = semantic.canonical_payload(
            session=1, law_id="first", assessment_version=V,
            answers=answers, claims=None)
        # The canonical form carries no client timestamp at all, so there is
        # nothing for a clock change to affect.
        self.assertNotIn("taken_at", str(sorted(base)))


if __name__ == "__main__":
    unittest.main()

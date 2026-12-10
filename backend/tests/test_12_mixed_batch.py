"""Acceptance test 12: a mixed batch reports per-record outcomes.

This is the batch contract in miniature, exercised through the same code path the
HTTP route uses, so what is tested is what would actually be served.
"""

from __future__ import annotations

import unittest

from conftest import Phase3ACase, entry, load_synthetic, submit
from app import payload, records

V = "tst-mixed"


class TestMixedBatch(Phase3ACase):
    def setUp(self) -> None:
        super().setUp()
        self.questions = load_synthetic(self.conn, "bank_ok.json", V)
        self.correct = [
            {"qid": q["qid"], "choice": int(q["correct"])} for q in self.questions
        ]

    def _outcomes(self, results: list[dict]) -> list[str]:
        return [r["status"] for r in results]

    def test_a_mixed_batch_reports_each_record(self) -> None:
        good = entry(attempt_id="tst-m-001", answers=self.correct)
        tampered = entry(attempt_id="tst-m-002", answers=self.correct,
                         claims={"correct": 9, "total": 10, "pct": 90, "perfect": 0})
        incomplete = entry(attempt_id="tst-m-003", answers=self.correct[:-1])
        foreign = entry(attempt_id="tst-m-004", answers=self.correct[:-1] + [
            {"qid": "tst_s2q01", "choice": 0}])
        empty_session = entry(attempt_id="tst-m-005", answers=self.correct,
                              session=5, law_id="second")

        results = [submit(self.conn, e) for e in
                   (good, tampered, incomplete, foreign, empty_session)]

        self.assertEqual(self._outcomes(results),
                         ["stored", "rejected", "rejected", "rejected", "rejected"])
        self.assertEqual(results[1]["code"], "CLAIMS_DISAGREE")
        self.assertEqual(results[2]["code"], "QUESTION_SET_INCOMPLETE")
        self.assertEqual(results[3]["code"], "QUESTION_ID_UNKNOWN")
        self.assertEqual(results[4]["code"], "SESSION_NOT_ASSESSABLE")
        self.assertEqual(self.count_rows("official_attempts"), 1)
        self.assertEqual(self.count_rows("official_attempt_answers"), 10)

    def test_a_mixed_batch_envelope_reports_the_counts(self) -> None:
        from app import records as rec
        results = [
            rec.record_stored("a", "t"),
            rec.record_rejected("b", "CLAIMS_DISAGREE", "x"),
            rec.record_duplicate("c", "t"),
        ]
        status, body = rec.batch_envelope(results)
        self.assertEqual(status, 207)
        self.assertEqual(body["stored"], 1)
        self.assertEqual(body["duplicates"], 1)
        self.assertEqual(body["rejected"], 1)
        self.assertEqual(body["received"], 3)

    def test_an_all_good_batch_is_200(self) -> None:
        from app import records as rec
        status, _ = rec.batch_envelope([
            rec.record_stored("a", "t"), rec.record_stored("b", "t")])
        self.assertEqual(status, 200)

    def test_an_all_bad_batch_is_422(self) -> None:
        from app import records as rec
        status, _ = rec.batch_envelope([
            rec.record_rejected("a", "CLAIMS_DISAGREE", "x")])
        self.assertEqual(status, 422)

    def test_an_all_duplicate_batch_is_200(self) -> None:
        from app import records as rec
        status, _ = rec.batch_envelope([rec.record_duplicate("a", "t")])
        self.assertEqual(status, 200)

    def test_an_empty_batch_is_refused_before_any_record_is_processed(self) -> None:
        from app import errors
        with self.assertRaises(errors.ApiError) as ctx:
            payload.parse_body(b'{"attempts": []}')
        self.assertEqual(ctx.exception.code, "EMPTY_BATCH")


if __name__ == "__main__":
    unittest.main()

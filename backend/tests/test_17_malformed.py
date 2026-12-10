"""Acceptance test 17: malformed and oversized requests are refused.

Each case is a way a request can be nonsense. What matters is that nonsense is
refused with a STABLE code rather than half-processed: a client that can tell
"your body was truncated" from "your attempt id is missing" can fix its own bug,
and one that gets an empty 500 in both cases cannot.
"""

from __future__ import annotations

import json
import unittest

from app import config, errors, payload
from conftest import Phase3ACase, entry, load_synthetic, submit

V = "tst-malformed"


class TestMalformed(Phase3ACase):
    def setUp(self) -> None:
        super().setUp()
        self.questions = load_synthetic(self.conn, "bank_ok.json", V)
        self.correct = [
            {"qid": q["qid"], "choice": int(q["correct"])} for q in self.questions
        ]

    # ---- the body ---------------------------------------------------------
    def test_truncated_json_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            payload.parse_body(b'{"attempts": [')
        self.assertEqual(ctx.exception.code, "MALFORMED_JSON")

    def test_plain_text_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            payload.parse_body(b"this is not json at all")
        self.assertEqual(ctx.exception.code, "MALFORMED_JSON")

    def test_an_empty_body_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            payload.parse_body(b"")
        self.assertEqual(ctx.exception.code, "MALFORMED_JSON")

    def test_a_top_level_array_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            payload.parse_body(b"[1,2,3]")
        self.assertEqual(ctx.exception.code, "NOT_AN_OBJECT")

    def test_a_null_body_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            payload.parse_body(b"null")
        self.assertEqual(ctx.exception.code, "NOT_AN_OBJECT")

    def test_a_scalar_body_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            payload.parse_body(b"42")
        self.assertEqual(ctx.exception.code, "NOT_AN_OBJECT")

    # ---- the batch --------------------------------------------------------
    def test_an_empty_attempts_list_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            payload.parse_body(b'{"attempts": []}')
        self.assertEqual(ctx.exception.code, "EMPTY_BATCH")

    def test_a_missing_attempts_key_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError):
            payload.parse_body(b"{}")

    def test_a_non_list_attempts_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError):
            payload.parse_body(b'{"attempts": {"a": 1}}')

    def test_an_overlarge_batch_is_refused(self) -> None:
        ids = ["tst-%03d" % i for i in range(51)]
        body = json.dumps({"attempts": [
            entry(attempt_id=i, answers=self.correct) for i in ids]}).encode()
        with self.assertRaises(errors.ApiError) as ctx:
            payload.parse_body(body)
        self.assertEqual(ctx.exception.code, "BATCH_TOO_LARGE")

    def test_an_oversized_body_is_refused(self) -> None:
        huge = b'{"attempts":[' + b'x' * (config.MAX_BODY_BYTES + 16) + b']}'
        with self.assertRaises(errors.ApiError) as ctx:
            payload.parse_body(huge)
        self.assertEqual(ctx.exception.code, "BODY_TOO_LARGE")

    # ---- the attempt ------------------------------------------------------
    def test_a_non_object_entry_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError):
            payload.parse_attempt("not an object")

    def test_a_missing_attempt_id_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            payload.parse_attempt({"session": 1, "answers": []})
        self.assertEqual(ctx.exception.code, "INVALID_ATTEMPT_ID")

    def test_a_whitespace_attempt_id_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            payload.parse_attempt({"attempt_id": "   ", "session": 1,
                                   "answers": []})
        self.assertEqual(ctx.exception.code, "INVALID_ATTEMPT_ID")

    def test_an_overlong_attempt_id_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            payload.parse_attempt({"attempt_id": "x" * 257, "session": 1,
                                   "answers": []})
        self.assertEqual(ctx.exception.code, "INVALID_ATTEMPT_ID")

    def test_a_missing_session_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            payload.parse_attempt({"attempt_id": "a", "answers": []})
        self.assertEqual(ctx.exception.code, "MISSING_FIELD")

    def test_a_non_list_answers_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError):
            payload.parse_attempt({"attempt_id": "a", "session": 1,
                                   "answers": "none"})

    def test_a_bad_claims_object_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError):
            payload.parse_attempt({"attempt_id": "a", "session": 1,
                                   "answers": [], "claims": 5})

    def test_a_non_numeric_claim_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError):
            payload.parse_attempt({"attempt_id": "a", "session": 1,
                                   "answers": [],
                                   "claims": {"correct": "nine"}})

    # ---- nothing is written for any of them -------------------------------
    def test_no_malformed_request_ever_writes(self) -> None:
        for body in (b"", b"[]", b"null", b'{"attempts": []}', b'{"attempts": "x"}',
                     b"[1,"):
            try:
                request = payload.parse_body(body)
            except errors.ApiError:
                continue
            for entry_obj in request.attempts:
                try:
                    submit(self.conn, entry_obj)
                except errors.ApiError:
                    pass
        self.assertEqual(self.count_rows("official_attempts"), 0)
        self.assertEqual(self.count_rows("official_attempt_answers"), 0)


if __name__ == "__main__":
    unittest.main()

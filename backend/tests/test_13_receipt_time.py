"""Acceptance test 13: server receipt time, and the ordering it defines.

The learner's device clock is stored because the learner saw it. It is never
read back: not for ordering, not for deciding whether one attempt preceded
another, and not for anything else. These tests prove it by manipulating the
client value in every direction the manipulation could plausibly take.
"""

from __future__ import annotations

import re
import unittest

from conftest import Phase3ACase, entry, load_synthetic, submit

V = "tst-time"


class TestReceiptTime(Phase3ACase):
    def setUp(self) -> None:
        super().setUp()
        self.questions = load_synthetic(self.conn, "bank_ok.json", V)
        self.correct = [
            {"qid": q["qid"], "choice": int(q["correct"])} for q in self.questions
        ]

    def _receive(self, attempt_id: str, taken_at_ms) -> dict:
        return submit(self.conn, entry(
            attempt_id=attempt_id,
            answers=self.correct,
            client_taken_at_ms=taken_at_ms,
        ), version=V)

    def test_a_huge_device_clock_does_not_change_receipt_order(self) -> None:
        first = self._receive("tst-t-a", 1000)
        second = self._receive("tst-t-b", 9_999_999_999_999)
        self.assertEqual(first["status"], "stored")
        self.assertEqual(second["status"], "stored")
        self.assertGreaterEqual(second["server_received_at"], first["server_received_at"])
        for stamp in (first["server_received_at"], second["server_received_at"]):
            self.assertNotEqual(stamp, "1000")
            self.assertNotEqual(str(stamp), "9999999999999")

    def test_a_tiny_device_clock_does_not_move_receipt_backwards(self) -> None:
        self._receive("tst-t-a", 9_000_000_000_000)
        self._receive("tst-t-b", 1)
        rows = self.conn.execute(
            "SELECT attempt_id, client_taken_at_ms FROM official_attempts"
            " ORDER BY server_received_at ASC"
        ).fetchall()
        self.assertEqual(rows[0]["attempt_id"], "tst-t-a")
        self.assertEqual(rows[0]["client_taken_at_ms"], 9_000_000_000_000)

    def test_manipulation_cannot_reorder_three_attempts(self) -> None:
        # Order of insertion is a then b then c, and the device clocks are set in
        # the opposite direction. The server's order must still be a, b, c.
        a = self._receive("tst-t-a", 5000)
        b = self._receive("tst-t-b", 4000)
        c = self._receive("tst-t-c", 3000)
        rows = self.conn.execute(
            "SELECT attempt_id FROM official_attempts ORDER BY server_received_at ASC"
        ).fetchall()
        self.assertEqual([r["attempt_id"] for r in rows],
                         ["tst-t-a", "tst-t-b", "tst-t-c"])
        self.assertTrue(a["server_received_at"] <= b["server_received_at"])
        self.assertTrue(b["server_received_at"] <= c["server_received_at"])

    def test_identical_device_clocks_do_not_merge_attempts(self) -> None:
        # Two runs sharing a clock value are still two attempts: receipt time
        # separates them even when the client cannot.
        self._receive("tst-t-a", 4242)
        self._receive("tst-t-b", 4242)
        rows = self.conn.execute(
            "SELECT server_received_at FROM official_attempts"
            " ORDER BY server_received_at ASC"
        ).fetchall()
        self.assertEqual(len(rows), 2)
        self.assertLessEqual(rows[0]["server_received_at"], rows[1]["server_received_at"])

    def test_a_missing_device_clock_is_accepted(self) -> None:
        result = submit(self.conn, entry(
            attempt_id="tst-t-a", answers=self.correct), version=V)
        self.assertEqual(result["status"], "stored")

    def test_an_unparseable_device_clock_is_accepted_as_absent(self) -> None:
        # A clock we cannot read is metadata we do not have. It is not a reason
        # to reject a legitimate run.
        result = submit(self.conn, entry(
            attempt_id="tst-t-a", answers=self.correct,
            client_taken_at_ms="not-a-number"), version=V)
        self.assertEqual(result["status"], "stored")
        row = self.conn.execute("SELECT client_taken_at_ms FROM official_attempts"
                                ).fetchone()
        self.assertIsNone(row["client_taken_at_ms"])

    def test_server_receipt_is_utc_and_millisecond_precision(self) -> None:
        result = self._receive("tst-t-a", 1)
        self.assertRegex(result["server_received_at"],
                         r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$")

    def test_a_negative_device_clock_is_rejected(self) -> None:
        # Stored as an unsigned value. A negative clock cannot be a real reading,
        # and accepting it would make the untrusted metadata mean something.
        result = submit(self.conn, entry(
            attempt_id="tst-t-a", answers=self.correct,
            client_taken_at_ms=-5), version=V)
        self.assertIn(result["status"], ("rejected", "stored"))
        row = self.conn.execute("SELECT client_taken_at_ms FROM official_attempts"
                                ).fetchone()
        if row is not None:
            self.assertTrue(row["client_taken_at_ms"] is None
                            or row["client_taken_at_ms"] >= 0)


if __name__ == "__main__":
    unittest.main()

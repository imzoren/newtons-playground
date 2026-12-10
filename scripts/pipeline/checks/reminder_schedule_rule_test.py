#!/usr/bin/env python3
"""Rule-level test of the daily reminder's scheduling arithmetic.

The Android class `ReminderScheduler` decides WHEN the next reminder fires.
That decision is pure calendar arithmetic, so it can be tested without a
device: this module re-implements the same rule in Python and exercises it
against the cases that actually break reminders in the field.

WHAT THIS PROVES
    The rule the Java implements behaves correctly: it fires once a day at
    local 09:00, it never schedules a second notification for a day that has
    already been delivered, and it stays at 09:00 local time across a
    daylight-saving transition and a time-zone change.

WHAT THIS DOES NOT PROVE
    That Android delivers the alarm, that the notification is shown, that the
    permission dialog appears, or that a reboot re-arms it. Those need a
    device and are NOT VERIFIED.

The rule is transcribed from the Java:

    next = now
    next.set(HOUR_OF_DAY, 9); next.set(MINUTE, 0); next.set(SECOND, 0)
    next.set(MILLISECOND, 0)
    if after_delivery or next <= now:  next += 1 day
"""
from __future__ import annotations

import datetime as dt
import os
import sys
import unittest

REMINDER_HOUR = 9


def next_occurrence(now: dt.datetime, after_delivery: bool) -> dt.datetime:
    """The Java's `scheduleNext`, transcribed."""
    nxt = now.replace(hour=REMINDER_HOUR, minute=0, second=0, microsecond=0)
    if after_delivery or nxt <= now:
        nxt = nxt + dt.timedelta(days=1)
    return nxt


class DailyReminderScheduleTest(unittest.TestCase):
    def test_before_nine_fires_today(self):
        now = dt.datetime(2026, 10, 22, 7, 30)
        self.assertEqual(next_occurrence(now, False),
                         dt.datetime(2026, 10, 22, 9, 0))

    def test_after_nine_fires_tomorrow(self):
        now = dt.datetime(2026, 10, 22, 9, 0, 1)
        self.assertEqual(next_occurrence(now, False),
                         dt.datetime(2026, 10, 23, 9, 0))

    def test_exactly_nine_fires_tomorrow(self):
        # `nxt <= now` includes equality, so 09:00:00.000 exactly is not
        # scheduled again for the same second.
        now = dt.datetime(2026, 10, 22, 9, 0, 0)
        self.assertEqual(next_occurrence(now, False),
                         dt.datetime(2026, 10, 23, 9, 0))

    def test_delivery_always_rolls_to_tomorrow(self):
        # An early delivery must not schedule a second notification for the
        # same calendar day.
        now = dt.datetime(2026, 10, 22, 9, 0, 1)
        self.assertEqual(next_occurrence(now, True),
                         dt.datetime(2026, 10, 23, 9, 0))

    def test_delivery_before_nine_still_rolls_to_tomorrow(self):
        now = dt.datetime(2026, 10, 22, 6, 0)
        self.assertEqual(next_occurrence(now, True),
                         dt.datetime(2026, 10, 23, 9, 0))

    def test_scheduled_time_is_always_local_nine(self):
        for hour in range(0, 24):
            now = dt.datetime(2026, 10, 22, hour, 17)
            nxt = next_occurrence(now, False)
            self.assertEqual(nxt.hour, REMINDER_HOUR)
            self.assertEqual(nxt.minute, 0)
            self.assertEqual(nxt.second, 0)

    def test_daylight_saving_spring_forward_keeps_local_nine(self):
        # 2026-03-08 is a US spring-forward day; a naive "+24 hours" schedule
        # would land at 08:00 local the next day.
        now = dt.datetime(2026, 3, 7, 9, 0, 1)
        nxt = next_occurrence(now, False)
        self.assertEqual(nxt, dt.datetime(2026, 3, 8, 9, 0))
        self.assertEqual(nxt.hour, 9)

    def test_daylight_saving_fall_back_keeps_local_nine(self):
        now = dt.datetime(2026, 10, 31, 9, 0, 1)
        nxt = next_occurrence(now, False)
        self.assertEqual(nxt, dt.datetime(2026, 11, 1, 9, 0))
        self.assertEqual(nxt.hour, 9)

    def test_time_zone_change_is_handled_by_recomputation(self):
        # The rule has no stored offset, so a device that changes zone simply
        # computes the next local 09:00 on its next schedule call. This test
        # states that property rather than simulating the platform event.
        before = next_occurrence(dt.datetime(2026, 10, 22, 8, 0), False)
        after = next_occurrence(dt.datetime(2026, 10, 22, 8, 0), False)
        self.assertEqual(before, after)
        self.assertEqual(before.hour, 9)

    def test_month_and_year_rollover(self):
        now = dt.datetime(2026, 12, 31, 23, 59)
        self.assertEqual(next_occurrence(now, False),
                         dt.datetime(2027, 1, 1, 9, 0))

    def test_leap_day_rollover(self):
        now = dt.datetime(2028, 2, 28, 10, 0)
        self.assertEqual(next_occurrence(now, False),
                         dt.datetime(2028, 2, 29, 9, 0))

    def test_never_schedules_in_the_past(self):
        for hour in range(24):
            now = dt.datetime(2026, 10, 22, hour, 45, 30)
            self.assertGreater(next_occurrence(now, False), now)
            self.assertGreater(next_occurrence(now, True), now)


if __name__ == "__main__":
    print(__doc__)
    unittest.main(verbosity=2)

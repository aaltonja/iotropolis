from datetime import datetime, timedelta, timezone
import unittest

from freshness import check_timestamp


class FreshnessTests(unittest.TestCase):
    def test_exact_36_hour_boundary(self):
        now = datetime.now(timezone.utc)
        for seconds in (0, 3600, 36 * 3600):
            self.assertEqual(check_timestamp((now - timedelta(seconds=seconds)).isoformat(), now), seconds)
        for seconds in (-1, 36 * 3600 + 1):
            with self.assertRaises(RuntimeError):
                check_timestamp((now - timedelta(seconds=seconds)).isoformat(), now)

    def test_invalid_or_naive_timestamps_are_errors(self):
        for value in ("invalid", "2026-01-01T00:00:00"):
            with self.assertRaises(ValueError):
                check_timestamp(value, datetime.now(timezone.utc))

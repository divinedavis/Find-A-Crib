#!/usr/bin/env python3
"""The alerts welcome email (owner, 2026-11-29: "this should be more modern
with less wording"): the alert-card look, one line of what, three tiles,
the map, and the legal footer."""
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)
sys.path.insert(0, os.path.join(ROOT, "pipeline"))
import lottery_alerts as la  # noqa: E402
from growth import emailkit  # noqa: E402

SUB = {"boroughs": ["Bk", "Q"], "kinds": ["lottery", "rerental"], "email": "renter@example.com",
       "token": "tok-123", "id": 1}


class Welcome(unittest.TestCase):
    def setUp(self):
        self.subject, self.html, self.text, self.post = la.render_welcome(dict(SUB), emailkit)

    def test_short(self):
        above_footer = self.text.split("—")[0]
        self.assertLessEqual(len(above_footer.split()), 45, above_footer)

    def test_says_what_where_and_when(self):
        self.assertEqual(self.subject, "Find A Crib alerts: Brooklyn and Queens")
        for words in ("You're on the list", "New lotteries and re-rentals in Brooklyn and Queens.",
                      "8 AM", "daily email", "Instant", "with Plus", "round-up", "Open the map"):
            self.assertIn(words, self.text)

    def test_filters_are_mentioned_only_when_set(self):
        _, _, t, _ = la.render_welcome(dict(SUB, max_rent=2500), emailkit)
        self.assertIn("that fit your filters", t)
        self.assertNotIn("that fit your filters", self.text)

    def test_footer_keeps_the_law(self):
        # CAN-SPAM: who it went to, unsubscribe, a postal address.
        self.assertIn("renter@example.com", self.text)
        self.assertIn("Unsubscribe", self.text)
        self.assertIn(emailkit.postal_text(), self.text)
        self.assertTrue(self.post)

    def test_never_says_free(self):
        self.assertNotRegex(self.text.lower(), r"\bfree\b")


if __name__ == "__main__":
    unittest.main()

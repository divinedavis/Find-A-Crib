#!/usr/bin/env python3
"""The lottery and re-rental alerts banner on Search and Lotteries (owner,
2026-11-29: the slim banner from three mock-ups). The simulator tests tap it
(testSearchShowsLotteryAlertsLink, testLotteriesTabSignupScreenThenListsForSubscribers)
and the audit checks it; these hold the wiring and the words."""
import json
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(ROOT, "ios", "FindACrib")


def read(rel):
    with open(os.path.join(APP, rel), encoding="utf-8") as f:
        return f.read()


class AlertsBanner(unittest.TestCase):
    def setUp(self):
        self.src = read("Features/Lotteries/AlertsBanner.swift")

    def test_both_places_use_the_one_banner(self):
        self.assertIn('AlertsBanner(buttonID: "lotteries-signup", dismissID: "lotteries-signup-dismiss") { promptSignup() }', read("Features/Lotteries/LotteriesView.swift"))
        search = read("Features/Search/SearchHomeView.swift")
        self.assertIn('AlertsBanner(buttonID: "search-lottery-alerts", dismissID: "search-lottery-alerts-dismiss")', search)
        self.assertNotIn('Text("Sign up for lottery alerts")', search, "the old link is gone")
        # Only where alerts exist and are off: New York, not yet subscribed.
        # Only once alerts are KNOWN off (2026-12-01: no cold-start flash).
        self.assertIn("if store.city.isNYC {", search)
        self.assertIn("offersAlerts: LotteryFeed.shared.offersAlertsSignup", search)
        # Signed in without Plus, Get Plus takes its place (2026-12-03).
        self.assertIn('PlusBanner(buttonID: "search-plus", dismissID: "search-plus-dismiss") { showPlus = true }', search)
        self.assertIn('PlusBanner(buttonID: "lotteries-plus", dismissID: "lotteries-plus-dismiss")', read("Features/Lotteries/LotteriesView.swift"))
        # Search: first thing under the header, above City (owner, 2026-11-29).
        self.assertLess(search.index('AlertsBanner(buttonID: "search-lottery-alerts", dismissID:'),
                        search.index('SEFieldLabel(text: String(localized: "City"))'))
        self.assertGreater(search.index('AlertsBanner(buttonID: "search-lottery-alerts", dismissID:'), search.index("HeroBanner("))

    def test_the_words(self):
        self.assertIn('String(localized: "Lottery & re-rental alerts")', self.src)
        self.assertIn('"New ones in your boroughs, 8 AM daily"', self.src)
        self.assertIn('"New ones in your boroughs, the minute they open"', self.src, "Plus members get them instantly")
        self.assertIn('String(localized: "Turn on")', self.src)
        for literal in re.findall(r'"((?:[^"\\]|\\.)*)"', self.src):
            self.assertNotRegex(literal, r"(?i)\bfree\b", literal)

    def test_one_big_button(self):
        self.assertIn(".accessibilityElement(children: .ignore)", self.src)
        self.assertIn(".accessibilityIdentifier(buttonID)", self.src)
        self.assertIn(".frame(minHeight: 44)", self.src, "the Turn on pill is a full tap target")

    def test_the_sign_up_look(self):
        self.assertIn("PlusBackdrop(fade: 0.95, glow: 0, deep: true)", self.src)
        self.assertIn("PaywallView.nightInk", self.src)

    def test_the_words_are_translated(self):
        with open(os.path.join(ROOT, "ios", "Shared", "Localizable.xcstrings"), encoding="utf-8") as f:
            cat = json.load(f)["strings"]
        for key in ("Lottery & re-rental alerts", "New ones in your boroughs, 8 AM daily",
                    "New ones in your boroughs, the minute they open", "Turn on"):
            self.assertIn(key, cat, key)
            for lang in ("es", "ko", "zh-Hans", "zh-Hant"):
                unit = cat[key].get("localizations", {}).get(lang, {}).get("stringUnit", {})
                self.assertTrue(unit.get("value"), f"{key!r} in {lang}")
                self.assertEqual(unit.get("state"), "translated", f"{key!r} in {lang} was reviewed")


if __name__ == "__main__":
    unittest.main()

#!/usr/bin/env python3
"""The pest page in plain words (owner, 2026-11-29, mock 1 of 5), the
building page's sign-ins as slim banners, and the one-time rating ask for
everyone. Simulator tests cover the taps; these hold the wiring."""
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(ROOT, "ios", "FindACrib")


def read(rel):
    with open(os.path.join(APP, rel), encoding="utf-8") as f:
        return f.read()


class PestPage(unittest.TestCase):
    def setUp(self):
        self.src = read("Features/Detail/HPDRecordsView.swift")

    def test_summary_card_and_plain_rows(self):
        self.assertIn("PestSummaryCard(summary: p)", self.src)
        self.assertIn("ForEach(violations) { PestRow(violation: $0) }", self.src)
        self.assertIn('"pest-summary-open"', self.src)
        # HPD's wording is still there, a tap away.
        self.assertIn("HPDRecords.trimNotice(violation.novdescription)", self.src)
        self.assertIn('"pest-row-wording"', self.src)

    def test_other_record_pages_keep_their_rows(self):
        self.assertIn("ForEach(violations) { violationRow($0) }", self.src, "Violations keeps its rows")

    def test_nothing_is_called_free(self):
        start = self.src.index("// MARK: - Pest page pieces")
        for literal in re.findall(r'"((?:[^"\\]|\\.)*)"', self.src[start:]):
            self.assertNotRegex(literal, r"(?i)\bfree\b", literal)


class BuildingSignIns(unittest.TestCase):
    def test_both_are_slim_banners_with_their_ids(self):
        src = read("Features/Detail/BuildingDetailView.swift")
        self.assertIn('buttonID: "agent-sign-in") { showAgentSignIn = true }', src)
        self.assertIn('buttonID: "hpd-sign-in") { showRecordsSignIn = true }', src)
        self.assertNotIn('SEOutlineButton(title: String(localized: "Sign in to see', src)

    def test_alerts_banner_uses_the_same_banner(self):
        src = read("Features/Lotteries/AlertsBanner.swift")
        self.assertIn("struct SlimBanner: View", src)
        self.assertIn('SlimBanner(icon: "bell.fill"', src)


class RatingAsk(unittest.TestCase):
    def test_everyone_once_comes_first_in_record(self):
        src = read("Services/ReviewPrompt.swift")
        body = src[src.index("func record(_ moment: Moment) {"):]
        self.assertLess(body.index("everyoneOnceDue"), body.index("guard isEligible"))
        self.assertIn('defaults.set(true, forKey: "review.everyoneOnce")', body)


if __name__ == "__main__":
    unittest.main()

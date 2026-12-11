#!/usr/bin/env python3
"""The Lotteries tab's three section names stand alone (owner, 2026-12-11:
"Remove the number beside the section headers"). They read "HC (17)",
"Re-rentals (52)", "Vouchers (507)"; each pane's own first line already says
how many it holds. testFilterPicksBoroughsForEveryPane reads the labels on a
simulator; these hold the words and that the counts are still shown below."""
import json
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
IOS = os.path.join(ROOT, "ios")


def read(rel):
    with open(os.path.join(IOS, rel), encoding="utf-8") as f:
        return f.read()


class Tabs(unittest.TestCase):
    def setUp(self):
        self.src = read("FindACrib/Features/Lotteries/LotteriesView.swift")
        start = self.src.index("SEUnderlineTabs(options:")
        self.tabs = self.src[start:self.src.index("selection: $pane)", start)]

    def test_the_three_names_carry_no_number(self):
        self.assertEqual(re.findall(r'String\(localized: "([^"]*)"\)', self.tabs), ["HC", "Re-rentals", "Vouchers"])
        self.assertNotIn("count", self.tabs)

    def test_each_pane_still_says_how_many_it_holds(self):
        self.assertIn("Text(countLine)", self.src, "Housing Connect: '17 open'")
        self.assertIn('Text("\\(rerentals.count) available")', self.src)
        self.assertIn('"\\(vouchers.count) taking vouchers in \\(boroughNames)"', self.src)

    def test_the_counted_labels_left_the_string_catalog(self):
        strings = json.loads(read("Shared/Localizable.xcstrings"))["strings"]
        for key in ("Re-rentals (%lld)", "NYC (%lld)", "HC (%lld)", "Vouchers (%lld)"):
            self.assertNotIn(key, strings)
        for key in ("Re-rentals", "Vouchers"):
            self.assertIn(key, strings, "the plain name is translated")


if __name__ == "__main__":
    unittest.main()

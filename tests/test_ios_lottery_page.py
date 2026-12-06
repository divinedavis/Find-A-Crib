#!/usr/bin/env python3
"""A Housing Connect lottery's own page (owner, 2026-11-29: "when I touch a
building it should go to a more detailed view like the rerentals have").
testTappingALotteryOpensItsPage taps through it on a simulator; these hold
the wiring and the words."""
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(ROOT, "ios", "FindACrib")


def read(rel):
    with open(os.path.join(APP, rel), encoding="utf-8") as f:
        return f.read()


class LotteryPage(unittest.TestCase):
    def setUp(self):
        self.src = read("Features/Lotteries/LotteryDetailView.swift")

    def test_the_card_opens_it(self):
        lot = read("Features/Lotteries/LotteriesView.swift")
        self.assertIn('nav.push(.lottery(l))', lot)
        self.assertIn('.onTapGesture { openPage(l) }', lot, "the photo opens it")
        # The shared card (2026-12-05) sets the name button's id from titleID.
        self.assertIn('titleID: "lottery-card-open", onOpen: { openPage(l) }', lot, "the name opens it")
        self.assertIn("case lottery(LotteryFeed.Lottery)", read("App/FindACribApp.swift"))
        root = read("App/RootView.swift")
        self.assertIn("case .lottery(let l): LotteryDetailView(lottery: l)", root)
        self.assertIn("(.lotteries, _, .lottery?)", root, "the tab bar hides on the page")
        self.assertIn("struct Lottery: Decodable, Identifiable, Hashable", read("Services/LotteryFeed.swift"))

    def test_it_shows_what_the_feed_has(self):
        for ident in ("lottery-page", "lottery-page-name", "lottery-page-rent", "lottery-page-income",
                      "lottery-page-verdict", "lottery-page-who", "lottery-page-how", "lottery-page-apply",
                      "lottery-page-calendar", "lottery-page-photos"):
            self.assertIn(f'"{ident}"', self.src, ident)

    def test_who_can_apply_is_split_by_household_size(self):
        self.assertIn("if let bands = lottery.bands, !bands.isEmpty {", self.src)
        self.assertIn("bands.first(where: { $0.household == hh })", self.src, "the verdict uses the household's own band")
        feed = read("Services/LotteryFeed.swift")
        self.assertIn("var bands: [Band]? = nil", feed)

    def test_apply_only_opens_web_links(self):
        self.assertIn('["http", "https"].contains(url.scheme?.lowercased() ?? "")', self.src)

    def test_nothing_is_called_free(self):
        for literal in re.findall(r'"((?:[^"\\]|\\.)*)"', self.src):
            self.assertNotRegex(literal, r"(?i)\bfree\b", literal)


if __name__ == "__main__":
    unittest.main()

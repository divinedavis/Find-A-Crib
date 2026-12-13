#!/usr/bin/env python3
"""The year of the DHCR building list is said the same everywhere.

The site is built from one yearly list, and its year is printed on every
building page, in the site's footer and in the app's source note. When the
2025 list was taken on 2026-12-13 those three were found by grep. This holds
them to the files actually in data/dhcr/, so next year's list cannot go out
with last year's year on it, and the monthly check stops asking for a list the
site already has."""
import json
import os
import re
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "pipeline"))
import build_seo  # noqa: E402
import check_dhcr_list  # noqa: E402
import parse_pdfs  # noqa: E402


def read(rel):
    with open(os.path.join(ROOT, rel), encoding="utf-8") as f:
        return f.read()


class Year(unittest.TestCase):
    def setUp(self):
        self.year = parse_pdfs.list_year()

    def test_the_parser_and_the_monthly_check_read_the_same_year(self):
        self.assertEqual(check_dhcr_list.have_year(), self.year)

    def test_the_building_pages_say_it(self):
        self.assertEqual(build_seo.DHCR_LIST_YEAR, self.year)
        self.assertIn(f"NYC DHCR {self.year} rent-stabilized building files", build_seo.NYC_FOOTER)
        src = read("pipeline/build_seo.py")
        self.assertIn('f"State DHCR {DHCR_LIST_YEAR} rent-stabilized building files{where}.', src)
        self.assertEqual(re.findall(r"DHCR 20\d\d rent-stabilized", src), [], "the year is the constant, never typed")

    def test_the_site_footer_says_it(self):
        self.assertEqual(re.findall(r"Rent Guidelines Board / DHCR (20\d\d)", read("web/index.html")), [str(self.year)])

    def test_the_app_says_it_in_every_language(self):
        swift = read("ios/FindACrib/Models/City.swift")
        self.assertEqual(re.findall(r"as rent stabilized \((20\d\d) building file\)", swift), [str(self.year)])
        self.assertEqual(re.findall(r"NYS HCR (20\d\d) rent-stabilized building file", swift), [str(self.year)])
        strings = json.loads(read("ios/Shared/Localizable.xcstrings"))["strings"]
        keys = [k for k in strings if "building file" in k and ("NYS HCR" in k or "Homes and Community Renewal" in k)]
        self.assertEqual(len(keys), 2)
        for k in keys:
            self.assertIn(str(self.year), k)
            for lang, loc in strings[k].get("localizations", {}).items():
                value = loc["stringUnit"]["value"]
                self.assertIn(str(self.year), value, lang)
                self.assertNotIn(str(self.year - 1), value, lang)

    def test_the_two_programs_the_2025_list_added_are_explained(self):
        codes = {s for b in json.loads(read("data/buildings.min.json")) for s in b.get("s") or []}
        page = read("web/index.html")
        for code in ("485-X", "467-M"):
            self.assertIn(code, codes, "in the list")
            self.assertIn(f"'{code}': ['", page, "explained on the building sheet")
            self.assertIn(code, build_seo.DHCR_STATUS_CODES, "named on the building page")
        for shell in ("la", "sf", "dc", "westchester"):
            self.assertIn("'485-X': ['", read(f"web/{shell}/index.html"), "the city pages are generated from the same file")


if __name__ == "__main__":
    unittest.main()

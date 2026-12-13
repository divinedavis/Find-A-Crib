#!/usr/bin/env python3
"""Reading DHCR's yearly building list (pipeline/parse_pdfs.py, geocode.py).

The 2025 files reached the Rent Guidelines Board through a spreadsheet that
read Queens house numbers as dates and half numbers as decimals: "10-31
NEILSON ST" printed as "10/31/2026 NEILSON ST", "11-38 31ST DR" as "11/1/2038
31ST DR", "168 1/2 DELANCEY ST" as "168.5 DELANCEY ST". 166 first addresses,
5 second addresses and 27 half numbers; none in the 2024 files. The repair was
checked against the same lots in the 2024 list on 2026-12-13: 181 of the
repaired addresses were letter for letter what 2024 had, and the other 11
were lots where the 2024 file was the spoiled one ("1131 47TH RD")."""
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "pipeline"))
import assign_nta  # noqa: E402
import geocode  # noqa: E402
import parse_pdfs as pp  # noqa: E402


class HouseNumbers(unittest.TestCase):
    def test_a_day_date_is_the_two_parts_of_a_queens_number(self):
        for spoiled, real in (("10/31/2026 NEILSON ST", "10-31 NEILSON ST"), ("5/14/2026 50TH AVE", "5-14 50TH AVE"),
                              ("10/4/2026 47TH RD", "10-04 47TH RD"), ("12/1/2026 30TH AVE", "12-01 30TH AVE")):
            self.assertEqual(pp.fix_house_number(spoiled, "queens", 2026), real)

    def test_a_month_and_year_date_is_a_number_no_month_has_a_day_for(self):
        for spoiled, real in (("11/1/2038 31ST DR", "11-38 31ST DR"), ("11/1/1953 44TH DR", "11-53 44TH DR"),
                              ("11/1/2031 47TH RD", "11-31 47TH RD"), ("9/1/1953 WYCKOFF AVE", "9-53 WYCKOFF AVE")):
            self.assertEqual(pp.fix_house_number(spoiled, "queens", 2026), real)

    def test_outside_queens_the_second_part_is_written_as_it_is_said(self):
        self.assertEqual(pp.fix_house_number("2/6/2026 COLUMBIA PL", "brooklyn", 2026), "2-6 COLUMBIA PL")
        self.assertEqual(pp.fix_house_number("1/17/2026 NAGLE AVE", "manhattan", 2026), "1-17 NAGLE AVE")

    def test_a_half_number(self):
        self.assertEqual(pp.fix_house_number("168.5 DELANCEY ST", "manhattan", 2026), "168 1/2 DELANCEY ST")
        self.assertEqual(pp.fix_house_number("7.5 JANE ST", "manhattan", None), "7 1/2 JANE ST")

    def test_an_ordinary_address_is_not_touched(self):
        for a in ("246 10TH AVE", "10-26 TO 10-30 JACKSON AVE", "37-06 80TH ST", "168 1/2 DELANCEY ST", "285R DEVOE ST",
                  "801 TO 825 BOYNTON AVE", "1 5TH AVE", "", None):
            self.assertEqual(pp.fix_house_number(a, "queens", 2026), a)

    def test_a_date_it_cannot_explain_is_left_for_the_check_to_stop_on(self):
        # Not the saved year and not the 1st: no spreadsheet reading makes this.
        left = pp.fix_house_number("10/31/2019 NEILSON ST", "queens", 2026)
        self.assertEqual(left, "10/31/2019 NEILSON ST")
        self.assertTrue(pp.ODD_NUMBER.match(left))
        self.assertTrue(pp.ODD_NUMBER.match("37.25 ALLEN ST"))
        for fine in ("10-31 NEILSON ST", "168 1/2 DELANCEY ST", "246 10TH AVE"):
            self.assertIsNone(pp.ODD_NUMBER.match(fine), fine)

    def test_the_saved_year_is_the_one_the_day_dates_carry(self):
        rows = ["10/31/2026 NEILSON ST", "5/14/2026 50TH AVE", "11/1/2038 31ST DR", "11/1/1953 44TH DR", "246 10TH AVE", None]
        self.assertEqual(pp.saved_year(rows), 2026)
        self.assertIsNone(pp.saved_year(["246 10TH AVE", "11/1/2038 31ST DR"]), "a month-and-year date says nothing about it")


class Files(unittest.TestCase):
    def test_the_newest_year_in_the_folder_is_the_one_read(self):
        with tempfile.TemporaryDirectory() as d:
            self.assertIsNone(pp.list_year(Path(d)))
            for name in ("2024-DHCR-Bldg-File-Bronx.pdf", "2025-DHCR-Bldg-File-Bronx.pdf", "notes.pdf"):
                (Path(d) / name).write_bytes(b"")
            self.assertEqual(pp.list_year(Path(d)), 2025)

    def test_the_repo_holds_all_five_boroughs_of_one_year(self):
        year = pp.list_year()
        self.assertIsNotNone(year)
        names = sorted(p.name for p in pp.DHCR.glob("*-DHCR-Bldg-File-*.pdf"))
        self.assertEqual(names, sorted(f"{year}-DHCR-Bldg-File-{b}.pdf" for _, b in pp.BOROUGH_FILES),
                         "one year's five files and no others: last year's are in git history")

    def test_a_missing_borough_stops_the_parse(self):
        with tempfile.TemporaryDirectory() as d:
            (Path(d) / "2031-DHCR-Bldg-File-Bronx.pdf").write_bytes(b"")
            with mock.patch.object(pp, "DHCR", Path(d)), self.assertRaises(SystemExit) as stop:
                pp.main()
            self.assertIn("incomplete", str(stop.exception))

    def test_the_published_file_has_no_spoiled_house_number(self):
        with open(os.path.join(ROOT, "data", "buildings.min.json")) as f:
            blds = json.load(f)
        self.assertEqual([b["a"] for b in blds if pp.ODD_NUMBER.match(b.get("a") or "")], [])
        self.assertEqual(len({b["bbl"] for b in blds}), len(blds), "one record per lot")
        # build_seo.py writes the neighborhood into every building page's prose.
        self.assertEqual([b["bbl"] for b in blds if not b.get("nb")], [], "every building has a neighborhood")


class Neighborhoods(unittest.TestCase):
    """A point just outside every boundary takes the nearest neighborhood."""

    def setUp(self):
        from shapely.geometry import Point, box
        from shapely.strtree import STRtree
        self.Point = Point
        self.geoms = [box(0, 0, 1, 1), box(2, 0, 3, 1)]
        self.tree = STRtree(self.geoms)

    def where(self, x, y):
        return assign_nta.locate(self.Point(x, y), self.geoms, self.tree)

    def test_inside_just_outside_and_far_away(self):
        self.assertEqual(self.where(0.5, 0.5), 0)
        self.assertEqual(self.where(2.5, 0.5), 1)
        self.assertEqual(self.where(1.002, 0.5), 0, "two thousandths of a degree off the shore: the nearest one")
        self.assertEqual(self.where(1.997, 0.5), 1)
        self.assertIsNone(self.where(1.5, 0.5), "half a degree from anything is a wrong coordinate, not a neighbor")
        self.assertLessEqual(assign_nta.NEAR_DEG, 0.01)


class Coordinates(unittest.TestCase):
    """A lot PLUTO has dropped keeps the coordinates the last run found."""

    def run_geocode(self, records, prior, rows):
        with tempfile.TemporaryDirectory() as d:
            src, out = Path(d) / "buildings.json", Path(d) / "buildings_geo.json"
            src.write_text(json.dumps(records))
            if prior is not None:
                out.write_text(json.dumps(prior))
            with mock.patch.object(geocode, "SRC", src), mock.patch.object(geocode, "OUT", out), \
                    mock.patch.object(geocode, "fetch_batch", lambda bbls: rows), mock.patch("builtins.print"):
                geocode.main()
            return json.loads(out.read_text())

    def test_kept_from_the_last_run_when_pluto_has_no_row(self):
        records = [{"bbl": "1000010001", "address": "1 A ST"}, {"bbl": "1000010002", "address": "2 A ST"}, {"bbl": "1000010003", "address": "3 A ST"}]
        prior = [{"bbl": "1000010002", "address": "OLD", "lat": 40.7, "lon": -74.0, "unitsres": "8", "yearbuilt": "1920"}]
        rows = [{"bbl": "1000010001.00000000", "latitude": "40.71", "longitude": "-74.01", "unitsres": "6"}]
        out = {r["bbl"]: r for r in self.run_geocode(records, prior, rows)}
        self.assertEqual(sorted(out), ["1000010001", "1000010002"], "a lot never placed stays off the map")
        self.assertEqual((out["1000010002"]["lat"], out["1000010002"]["lon"], out["1000010002"]["unitsres"]), (40.7, -74.0, "8"))
        self.assertEqual(out["1000010002"]["address"], "2 A ST", "this year's address, last run's place")
        self.assertEqual(out["1000010001"]["lat"], 40.71, "PLUTO's own answer wins when it has one")

    def test_a_first_run_has_nothing_to_keep(self):
        out = self.run_geocode([{"bbl": "1000010001", "address": "1 A ST"}], None, [])
        self.assertEqual(out, [])


if __name__ == "__main__":
    unittest.main()

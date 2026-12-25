#!/usr/bin/env python3
"""Our copy of the pest, bedbug and rat records (owner, 2026-12-02: "This
data takes too long to load")."""
import os
import sys
import tempfile
import time
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "pipeline"))
import records_mirror as rm  # noqa: E402

B = "3020750001"


class Mirror(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.db = rm.open_db(os.path.join(self.dir, "r.sqlite"))

    def test_full_copy_keeps_our_buildings_newest_first_and_resumes(self):
        pages = [[{":id": "a", "bbl": B, "inspection_date": "2023-12-12T00:00:00", "result": "Failed for Rat Activity"},
                  {":id": "b", "bbl": "1000000001", "inspection_date": "2024-01-01T00:00:00", "result": "Passed"},
                  {":id": "c", "bbl": "3020750001.0", "inspection_date": "2024-11-22T00:00:00", "result": "Passed"}], []]
        calls = []
        def fetch(ds, params):
            calls.append(params.get("$where"))
            return pages[len(calls) - 1]
        old = rm.PAGE; rm.PAGE = 3
        try:
            rm.full_copy(self.db, "rodents", {B}, time.time() + 60, fetch=fetch)
        finally:
            rm.PAGE = old
        self.assertIn(":id > 'c'", calls[1], "the next page starts after the last row")
        rows, ready = rm.records_for(self.db, B)
        self.assertEqual([r["inspection_date"][:10] for r in rows["rodents"]], ["2024-11-22", "2023-12-12"])
        self.assertTrue(ready["rodents"])
        self.assertEqual(rm.records_for(self.db, "1000000001")[0]["rodents"], [], "buildings off our map are not kept")

    def test_pests_go_a_month_at_a_time_when_a_year_times_out(self):
        seen = []
        def fetch(ds, params):
            seen.append(params["$where"])
            if "-01-01' AND novissueddate < '2027-01-01'" in params["$where"] and "2026-01-01" in params["$where"]:
                raise RuntimeError("Timeout")
            return []
        rm.full_copy(self.db, "pests", {B}, time.time() + 0.5, fetch=fetch)
        self.assertTrue(any("2026-03-01" in w for w in seen), "split into months after the year timed out")

    def test_changes_ask_only_for_what_moved(self):
        rm._save_state(self.db, "bedbugs", full_done=True, updated_at="2026-12-01T00:00:00")
        got = []
        def fetch(ds, params):
            got.append(params["$where"]); return [{":id": "z", "bbl": B, "filing_date": "2026-12-01T00:00:00"}]
        self.assertEqual(rm.changes(self.db, "bedbugs", {B}, fetch=fetch), 1)
        self.assertIn(":updated_at > '2026-11-30T00:00:00'", got[0], "a day's overlap")



class OffTheMap(unittest.TestCase):
    """The copy holds the buildings on the map and nothing else. Since
    2026-12-25 the site opens the City's records for any typed address, and
    an empty list from our copy would read as "none on record" there."""
    ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

    def test_the_api_holds_no_kind_for_a_lot_off_the_map(self):
        src = open(os.path.join(self.ROOT, "api/api_server.py")).read()
        route = src[src.index('@app.route("/records/<bbl>")'):]
        route = route[:route.index("\n@app.route", 10)]
        self.assertIn("if bbl not in BY_BBL:", route)
        self.assertLess(route.index("if bbl not in BY_BBL:"), route.index("sqlite3.connect"))
        self.assertIn("records={}", route)

    def test_the_page_asks_the_city_for_a_lot_off_the_map(self):
        page = open(os.path.join(self.ROOT, "web/index.html")).read()
        self.assertIn("const ours = OUR_KINDS.has(kind) && recByBbl.has(bbl);", page)


if __name__ == "__main__":
    unittest.main()

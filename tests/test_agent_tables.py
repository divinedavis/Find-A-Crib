#!/usr/bin/env python3
"""A re-rental's unit table from the agent's own record (owner, 2026-12-08:
"I need to see starting ranges too for rerentals and lotteries").

2337 Bedford Ave 5F read "Up to $199k" and "up to $154,440" in the app: the
page reader had the ceilings and no floor, while iAfford's own record for the
listing had income_min 79394 on every row. The record is now the table."""
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "pipeline"))
import flyer_reader as fr  # noqa: E402
import rerental_feeds as rf  # noqa: E402

# The record's shape as iAfford served it for 2337 Bedford Ave on 2026-12-08.
BEDFORD = {"data": {"record": {"id": "2156930", "ami_grid": {"130": [{
    "households": [{"income_max": 154440, "income_min": 79394, "size": 1},
                   {"income_max": 176410, "income_min": 79394, "size": 2},
                   {"income_max": 198510, "income_min": 79394, "size": 3}],
    "monthly_rent": 2125.64, "unit_count": 1, "unit_size": "1 Bedroom"}]}}}}
HREF = "https://iaffordny.com/re-rentals/2156930"


def record(groups, pct="130"):
    return {"ami_grid": {pct: groups}}


class Units(unittest.TestCase):
    def test_every_household_row_carries_its_floor_and_ceiling(self):
        rows = rf.iafford_units(BEDFORD["data"]["record"])
        self.assertEqual([(r["household_size_min"], r["household_size_max"], r["income_min"], r["income_max"]) for r in rows],
                         [(1, 1, 79394, 154440), (2, 2, 79394, 176410), (3, 3, 79394, 198510)])
        self.assertEqual({(r["beds"], r["rent"], r["units_available"], r["ami_percent"]) for r in rows}, {(1, 2126, 1, 130)},
                         "one bedroom, the rent to the whole dollar, one apartment, 130% AMI")

    def test_studio_and_plural_bedrooms(self):
        g = lambda size: {"households": [{"size": 1, "income_min": 1, "income_max": 2}], "monthly_rent": 2000, "unit_count": 1, "unit_size": size}
        beds = [rf.iafford_units(record([g(s)]))[0]["beds"] for s in ("Studio", "3 Bedrooms", "2 bedroom", "Loft", None)]
        self.assertEqual(beds, [0, 3, 2, None, None], "a size it cannot name stays unnamed, never guessed")

    def test_a_row_that_makes_no_sense_is_left_out_not_repaired(self):
        hh = [{"size": 1, "income_min": 90000, "income_max": 80000},     # floor above ceiling
              {"size": None, "income_min": 1, "income_max": 2},           # no household size
              {"size": 2, "income_min": None, "income_max": None},        # no income at all
              {"size": True, "income_min": 1, "income_max": 2},           # a bool is not a size
              {"size": 99, "income_min": 1, "income_max": 2},             # no such household
              "not a row",
              {"size": 3, "income_min": "70000", "income_max": 198510},   # text is not a number: floor unknown
              {"size": 4, "income_min": float("nan"), "income_max": 220480}]
        rows = rf.iafford_units(record([{"households": hh, "monthly_rent": 2000, "unit_count": 1, "unit_size": "1 Bedroom"}]))
        self.assertEqual([(r["household_size_min"], r["income_min"], r["income_max"]) for r in rows],
                         [(3, None, 198510), (4, None, 220480)])

    def test_anything_that_is_not_a_grid_is_no_table(self):
        for rec in (None, [], {}, {"ami_grid": None}, {"ami_grid": []}, {"ami_grid": {"130": "x"}}, {"ami_grid": {"130": [7, None]}}):
            self.assertEqual(rf.iafford_units(rec), [], rec)

    def test_odd_rent_count_and_percent_become_unknown(self):
        r = rf.iafford_units(record([{"households": [{"size": 1, "income_min": 1, "income_max": 2}],
                                      "monthly_rent": -5, "unit_count": 0, "unit_size": "Studio"}], pct="130; drop"))[0]
        self.assertEqual((r["rent"], r["units_available"], r["ami_percent"]), (None, None, None))

    def test_a_runaway_grid_is_capped(self):
        hh = [{"size": 1 + i % 12, "income_min": 1, "income_max": 2} for i in range(150)]
        g = {"households": hh, "monthly_rent": 2000, "unit_count": 1, "unit_size": "Studio"}
        self.assertEqual(len(rf.iafford_units(record([g, g, g]))), 200)


class Link(unittest.TestCase):
    def test_only_an_iafford_listing_link_is_looked_up(self):
        self.assertEqual(rf.IAFFORD_HREF.match(HREF).group(1), "2156930")
        self.assertTrue(rf.IAFFORD_HREF.match(HREF + "/"))
        for bad in ("http://iaffordny.com/re-rentals/2156930", "https://iaffordny.com.example.com/re-rentals/1",
                    "https://example.com/?u=https://iaffordny.com/re-rentals/1", "https://iaffordny.com/re-rentals/",
                    "https://iaffordny.com/re-rentals/12/../../admin", "https://iaffordny.com/re-rentals/1?x=1",
                    "https://iaffordny.com/re-rentals/1\nhttps://example.com", "https://iaffordny.com/re-rentals/1\n", "https://iaffordny.com/re-rentals"):
            self.assertIsNone(rf.IAFFORD_HREF.match(bad), bad)

    def test_the_lookup_takes_digits_only_and_one_fixed_host(self):
        asked = []
        rec = rf.iafford_detail("2156930", fetch=lambda url: asked.append(url) or BEDFORD)
        self.assertEqual(asked, ["https://api.iafford.webaryco.com/v2/projects/mini_lotteries/2156930/"])
        self.assertEqual(rec["id"], "2156930")
        for bad in ("12/../x", "", "abc", "1?x"):
            with self.assertRaises(rf.FeedError):
                rf.iafford_detail(bad, fetch=lambda url: self.fail("asked for " + url))
        for body in (None, [], {"data": None}, {"data": {"record": "x"}}, {"message": "Token is missing !"}):
            with self.assertRaises(rf.FeedError):
                rf.iafford_detail("1", fetch=lambda url: body)


class Pass(unittest.TestCase):
    def table(self):
        # What the app was served for 2337 Bedford on 2026-12-08: ceilings only.
        read = [{"beds": 1, "rent": 2126, "income_max": cap, "income_min": None, "ami_percent": 130, "units_available": None,
                 "household_size_max": n, "household_size_min": n} for n, cap in ((1, 154440), (2, 176410), (3, 198510))]
        return {HREF: {"units": read, "verified": True, "first_come_first_served": True, "deadline": None,
                       "how_to_apply": "Submit a completed and signed application.", "flags": []},
                "https://example.com/flyer.pdf": {"units": [{"beds": 0, "rent": 1900, "income_min": None, "income_max": 95000}], "verified": False}}

    def test_the_record_replaces_the_read_rows_and_keeps_the_readers_words(self):
        t = self.table()
        self.assertEqual(fr.agent_tables(t, fetch=lambda url: BEDFORD), 1)
        e = t[HREF]
        self.assertEqual([u["income_min"] for u in e["units"]], [79394, 79394, 79394])
        self.assertEqual(e["units_source"], "iafford_record")
        self.assertEqual((e["first_come_first_served"], e["how_to_apply"]), (True, "Submit a completed and signed application."))
        other = t["https://example.com/flyer.pdf"]
        self.assertEqual(other, self.table()["https://example.com/flyer.pdf"], "another agent's listing is not touched")
        self.assertEqual(fr.agent_tables(t, fetch=lambda url: BEDFORD), 0, "a second pass changes nothing")

    def test_a_failed_or_empty_record_keeps_the_reading(self):
        def down(url):
            raise rf.FeedError("HTTP 503")
        for fetch in (down, lambda url: {"data": {"record": {"ami_grid": {}}}}, lambda url: {"message": "Token is missing !"}):
            t = self.table()
            self.assertEqual(fr.agent_tables(t, fetch=fetch), 0)
            self.assertEqual(t, self.table())

    def test_no_request_for_other_agents_and_a_cap_on_requests(self):
        asked = []
        t = {f"https://iaffordny.com/re-rentals/{i}": {"units": []} for i in range(1, 8)}
        t["https://residenewyork.com/property/x/"] = {"units": []}
        fr.agent_tables(t, fetch=lambda url: asked.append(url) or BEDFORD, limit=3)
        self.assertEqual(len(asked), 3)
        self.assertTrue(all(u.startswith("https://api.iafford.webaryco.com/v2/projects/mini_lotteries/") for u in asked))

    def test_the_nightly_job_runs_it_before_the_file_is_written(self):
        with open(os.path.join(ROOT, "pipeline", "flyer_reader.py")) as f:
            src = f.read()
        main = src[src.index("def main():"):]
        self.assertIn("agent_tables(table)", main)
        self.assertLess(main.index("agent_tables(table)"), main.index("ami_limits.split_table(table)"))
        self.assertLess(main.index("agent_tables(table)"), main.index('"featured_units.json"'))
        self.assertNotIn("cf.client()", src[src.index("def agent_tables"):src.index("def whole_dollars")], "no model in this pass")


if __name__ == "__main__":
    unittest.main()

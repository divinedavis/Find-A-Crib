#!/usr/bin/env python3
"""ami_limits: HPD's 2026 income limits and splitting a "1–3 people" row
(owner, 2026-11-29: the re-rental page told one person they could earn up
to the 3-person limit)."""
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "pipeline"))
import ami_limits as A  # noqa: E402

# Printed on HPD's 2026 AMI page (read 2026-11-29), column by column.
HPD_PRINTED = {
    (20, 1): 23760, (30, 3): 45810, (40, 2): 54280, (50, 4): 84800, (60, 6): 118080,
    (80, 1): 95040, (80, 3): 122160, (100, 3): 152700, (120, 2): 162840,
    (130, 1): 154440, (130, 2): 176410, (130, 3): 198510, (130, 4): 220480,
    (165, 8): 369435, (175, 12): 486850,
}


class Limits(unittest.TestCase):
    def test_every_printed_value(self):
        for (pct, size), want in HPD_PRINTED.items():
            self.assertEqual(A.limit(pct, size), want, f"{pct}% for {size}")

    def test_unknown_sizes_and_percents(self):
        self.assertIsNone(A.limit(130, 13))
        self.assertIsNone(A.limit(None, 2))


class Split(unittest.TestCase):
    ROW = {"beds": 1, "rent": 3100, "income_min": 115691, "income_max": 198510, "ami_percent": 130,
           "units_available": 1, "household_size_min": 1, "household_size_max": 3}

    def test_285_east_163_street(self):
        rows = A.split_rows([dict(self.ROW)])
        self.assertEqual([(r["household_size_min"], r["household_size_max"], r["income_min"], r["income_max"]) for r in rows],
                         [(1, 1, 115691, 154440), (2, 2, 115691, 176410), (3, 3, 115691, 198510)])
        self.assertTrue(all(r["max_source"] == "hpd_ami_2026" for r in rows))
        self.assertTrue(all(r["rent"] == 3100 and r["beds"] == 1 for r in rows))

    def test_idempotent(self):
        once = A.split_rows([dict(self.ROW)])
        self.assertEqual(A.split_rows(once), once)

    def test_rows_that_do_not_match_hpd_stay_as_printed(self):
        odd = dict(self.ROW, income_max=190000)            # not HPD's 3-person cap
        self.assertEqual(A.split_rows([odd]), [odd])
        no_pct = dict(self.ROW, income_max=190000); no_pct.pop("ami_percent")   # no percent, no column match
        self.assertEqual(A.split_rows([no_pct]), [no_pct])
        one = dict(self.ROW, household_size_max=1, income_max=154440)
        self.assertEqual(A.split_rows([one]), [one])

    def test_unstated_percent_is_read_from_hpds_own_column(self):
        # Jasper Hunters Point: no AMI on the flyer, 198,510 for 3 = 130%.
        row = dict(self.ROW); row.pop("ami_percent")
        rows = A.split_rows([row])
        self.assertEqual([r["income_max"] for r in rows], [154440, 176410, 198510])
        self.assertTrue(all(r["ami_percent"] == 130 for r in rows))
        # Last year's 130% (189,540 for 3) matches no 2026 column: left alone.
        old = dict(self.ROW, income_max=189540)
        self.assertEqual(A.split_rows([old]), [old])

    def test_a_size_that_cannot_qualify_is_left_out(self):
        # A minimum above the 1-person cap: only 2 and 3 can apply.
        rows = A.split_rows([dict(self.ROW, income_min=160000)])
        self.assertEqual([r["household_size_min"] for r in rows], [2, 3])

    def test_split_table(self):
        t = {"a": {"units": [dict(self.ROW)]}, "b": {"units": [dict(self.ROW, income_max=1)]}}
        self.assertEqual(A.split_table(t), 1)
        self.assertEqual(len(t["a"]["units"]), 3)
        self.assertEqual(A.split_table(t), 0, "a second pass changes nothing")

    def test_flyer_reader_splits_before_writing(self):
        with open(os.path.join(ROOT, "pipeline", "flyer_reader.py"), encoding="utf-8") as f:
            src = f.read()
        self.assertLess(src.index("ami_limits.split_table(table)"), src.index('"featured_units.json")\n        with open'))



class LotteryBands(unittest.TestCase):
    def test_housing_connect_lottery_gets_one_band_per_size(self):
        import housing_connect as hc
        rec = {"minIncome": 102343, "maxIncome": 198510, "minHouseholdSize": 1, "maxHouseholdSize": 3}
        got = hc.bands(rec)
        self.assertEqual(got, [{"household": 1, "income_min": 102343, "income_max": 154440},
                               {"household": 2, "income_min": 102343, "income_max": 176410},
                               {"household": 3, "income_min": 102343, "income_max": 198510}])
        self.assertIsNone(hc.bands(dict(rec, maxIncome=190000)), "no exact HPD match: no bands")
        self.assertIsNone(hc.bands(dict(rec, maxHouseholdSize=1, maxIncome=154440)), "one size: nothing to split")

if __name__ == "__main__":
    unittest.main()

#!/usr/bin/env python3
"""Saved-building alerts read violations, pests and rat inspections live
(owner, 2026-11-29: "Get alerts for this building" on the record sheets)."""
import datetime
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "pipeline"))
import saved_alerts as sa  # noqa: E402

B = "3020750001"
REC = {"bbl": B, "a": "65 WILLOUGHBY AVE"}
BASE = {"vo": 11, "co": 0, "s": "", "u": 29, "s8n": 0, "s8p": None}


def fake_get(calls, vio=11, pests=(), rats=(), fail=False):
    def get(ds, params):
        calls.append((ds, params))
        if fail:
            raise OSError("down")
        if ds == "p937-wjvj":
            return list(rats)
        if "count(*)" in params["$select"]:
            return [{"bbl": B, "n": str(vio)}]
        return list(pests)
    return get


class Live(unittest.TestCase):
    def test_reads_three_things_per_batch_and_never_a_bad_bbl(self):
        calls = []
        out = sa.live_records([B, "x'; drop", "123"], get=fake_get(calls, rats=[{"bbl": "3020750001.0", "inspection_date": "2024-11-22T00:00:00", "inspection_type": "Compliance", "result": "Passed"}]),
                              today=datetime.date(2026, 11, 29))
        self.assertEqual(list(out), [B])
        self.assertEqual(len(calls), 3)
        self.assertNotIn("drop", " ".join(str(c) for c in calls))
        self.assertEqual(out[B]["vl"], 11)
        self.assertEqual(out[B]["rat"], ["2024-11-22", "Compliance", "Passed"])

    def test_a_failed_read_leaves_the_building_out(self):
        self.assertEqual(sa.live_records([B], get=fake_get([], fail=True)), {})

    def test_pest_words(self):
        self.assertEqual(sa.pest_words("ABATE THE INFESTATION CONSISTING OF MICE AND ROACHES"), ["roaches", "mice"])


class Diff(unittest.TestCase):
    def test_new_pest_violation_alerts(self):
        prev = dict(BASE, vl=11, pest_ids=["1"], rat=None)
        cur = dict(BASE, vl=11, pests=[["2", "2026-11-20", ["mice"], "B1"], ["1", "2024-11-06", ["roaches"], "B1"]], rat=None)
        c = [x for x in sa.diff_building(REC, prev, cur, {}) if x["kind"] == "pests"]
        self.assertEqual(len(c), 1)
        self.assertIn("a new pest violation (mice) in apt B1, Nov 20, 2026", c[0]["text"])

    def test_first_run_with_pest_data_only_seeds(self):
        prev = dict(BASE)                      # seen before, no pest data yet
        cur = dict(BASE, vl=11, pests=[["9", "2026-11-20", ["mice"], ""]], rat=["2026-11-01", "Initial", "Failed for Rat Activity"])
        self.assertEqual([x["kind"] for x in sa.diff_building(REC, prev, cur, {})], [])

    def test_failed_rat_inspection_alerts_once(self):
        prev = dict(BASE, vl=11, pest_ids=[], rat=["2024-11-22", "Compliance", "Passed"])
        cur = dict(prev, pests=[], rat=["2026-11-25", "Initial", "Failed for Rat Activity"])
        self.assertEqual([x["kind"] for x in sa.diff_building(REC, prev, cur, {})], ["rats"])
        again = dict(prev, rat=cur["rat"])
        self.assertEqual([x["kind"] for x in sa.diff_building(REC, again, dict(cur), {})], [])

    def test_passed_rat_inspection_is_quiet(self):
        prev = dict(BASE, vl=11, pest_ids=[], rat=None)
        cur = dict(prev, pests=[], rat=["2026-11-25", "Initial", "Passed"])
        self.assertEqual(sa.diff_building(REC, prev, cur, {}), [])

    def test_violations_compare_like_with_like(self):
        # weekly count 11 -> live count 9: a source switch, not a change
        self.assertEqual(sa.diff_building(REC, dict(BASE), dict(BASE, vl=9, pests=[], rat=None), {}), [])
        up = sa.diff_building(REC, dict(BASE, vl=9, pest_ids=[], rat=None), dict(BASE, vl=11, pests=[], rat=None), {})
        self.assertEqual([(x["kind"], x["n"]) for x in up], [("violations", 2)])

    def test_email_pieces_exist_for_the_new_kinds(self):
        for k in ("pests", "rats"):
            self.assertIn(k, sa.CARD); self.assertIn(k, sa.HOME_CARD); self.assertIn(k, sa.COOLDOWN)


if __name__ == "__main__":
    unittest.main()

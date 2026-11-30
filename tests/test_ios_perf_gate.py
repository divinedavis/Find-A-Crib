#!/usr/bin/env python3
"""ios/scripts/perf_gate.py's verdict on one metric (2026-11-30, when the
results-fling test gained XCTHitchMetric): the 1.5x tolerance, the memory
floor, and the hitch floor that keeps a hitch-free baseline from failing on
one stray frame."""
import importlib.util
import os
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
spec = importlib.util.spec_from_file_location("perf_gate", os.path.join(ROOT, "ios", "scripts", "perf_gate.py"))
pg = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pg)


def m(median, unit="s", smaller=True):
    return {"median": median, "unit": unit, "smaller": smaller}


class PerfGateVerdict(unittest.TestCase):
    def test_time_fails_past_one_and_a_half_times(self):
        self.assertFalse(pg.regressed("PerformanceTests/testLaunch() :: Duration", m(1.4), 1.0))
        self.assertTrue(pg.regressed("PerformanceTests/testLaunch() :: Duration", m(1.6), 1.0))

    def test_memory_needs_five_megabytes_too(self):
        key = "PerformanceTests/testResultsScroll() :: Memory Physical"
        self.assertFalse(pg.regressed(key, m(852, "kB"), 344), "1.5x of a tiny number is noise")
        self.assertTrue(pg.regressed(key, m(500000, "kB"), 300000))

    def test_hitches_from_a_zero_baseline_need_a_real_jump(self):
        key = "PerformanceTests/testResultsScroll() :: Hitch Time Ratio"
        self.assertFalse(pg.regressed(key, m(4.0, "ms per s"), 0.0), "one stray frame")
        self.assertTrue(pg.regressed(key, m(9.0, "ms per s"), 0.0))
        count = "PerformanceTests/testResultsScroll() :: Hitch Count"
        self.assertFalse(pg.regressed(count, m(2, "hitches"), 0))
        self.assertTrue(pg.regressed(count, m(5, "hitches"), 0))
        total = "PerformanceTests/testResultsScroll() :: Hitch Total Duration"
        self.assertFalse(pg.regressed(total, m(40, "ms"), 0))
        self.assertTrue(pg.regressed(total, m(80, "ms"), 0))

    def test_new_metric_and_bigger_is_better(self):
        self.assertFalse(pg.regressed("x :: y", m(5), None))
        self.assertTrue(pg.regressed("x :: fps", m(25, "fps", smaller=False), 60))
        self.assertFalse(pg.regressed("x :: fps", m(55, "fps", smaller=False), 60))

    def test_the_results_fling_measures_hitches(self):
        with open(os.path.join(ROOT, "ios", "FindACribUITests", "PerformanceTests.swift"), encoding="utf-8") as f:
            src = f.read()
        self.assertIn("XCTHitchMetric(application: app)", src)
        self.assertIn("#available(iOS 26.0, *)", src, "the metric is iOS 26+")


if __name__ == "__main__":
    unittest.main()

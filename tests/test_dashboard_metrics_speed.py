#!/usr/bin/env python3
"""Owner dashboard metrics outgrew PostgREST's 8 s (owner, 2026-12-02: "My
dashboard isn't updating on refresh").

dashboard_metrics took 5-11 s with events at 647k rows; 3m, 6m and all-time
were cancelled at 8 s and the page kept the previous window's numbers.
db/0082 gives the function its own 30 s limit, api_server waits 35 s for it,
and the memo serves a computed answer for six hours while it refreshes."""
import os
import threading
import time
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(*p):
    with open(os.path.join(ROOT, *p)) as f:
        return f.read()


def load_memo():
    """The memo block from api_server.py, run on its own."""
    src = read("api", "api_server.py")
    block = src[src.index("_MEMO = {}"):src.index("def _dashboard_auth")]
    ns = {"threading": threading, "time": time}
    exec(block, ns)
    return ns


class MetricsTimeout(unittest.TestCase):
    def test_the_function_gets_its_own_limit(self):
        sql = read("db", "0082_dashboard_metrics_timeout.sql")
        self.assertIn("alter function public.dashboard_metrics(text, text[]) set statement_timeout = '30s'", sql)
        self.assertIn("events_ios_created_idx", sql)
        self.assertIn("where (props->>'platform') = 'ios'", sql)

    def test_the_call_waits_longer_than_the_function_may_run(self):
        src = read("api", "api_server.py")
        self.assertIn("def rpc(name, body, timeout=15):", src)
        body = src[src.index("def _fac_metrics_rpc("):]
        body = body[:body.index("\ndef ")]
        self.assertIn("timeout=35", body)
        self.assertIn("@_memo(60, stale=FAC_METRICS_STALE)\ndef _fac_metrics_rpc", src)
        self.assertIn("FAC_METRICS_STALE = 6 * 3600", src)


class MemoStaleWindow(unittest.TestCase):
    def test_an_old_answer_is_served_while_a_new_one_is_made(self):
        ns = load_memo()
        calls = []

        @ns["_memo"](0.01, stale=60)
        def slow(x):
            calls.append(x)
            return {"n": len(calls)}

        self.assertEqual(slow("a"), {"n": 1})          # cold: paid in the foreground
        time.sleep(0.05)                               # past the ttl, inside the stale window
        self.assertEqual(slow("a"), {"n": 1}, "the old answer comes back at once")
        for _ in range(50):
            if len(calls) == 2:
                break
            time.sleep(0.02)
        self.assertEqual(len(calls), 2, "and a background refresh ran")
        self.assertEqual(slow("a"), {"n": 2})

    def test_past_the_stale_window_it_computes_again(self):
        ns = load_memo()
        calls = []

        @ns["_memo"](0.01, stale=0.02)
        def f(x):
            calls.append(x)
            return {"n": len(calls)}

        f("a")
        time.sleep(0.08)
        self.assertEqual(f("a"), {"n": 2}, "too old to serve: computed in the foreground")

    def test_a_failure_is_not_kept(self):
        ns = load_memo()
        out = iter([{}, {"ok": 1}])

        @ns["_memo"](60, stale=60)
        def g():
            return next(out)

        self.assertEqual(g(), {})
        self.assertEqual(g(), {"ok": 1}, "an empty answer is retried, not served for an hour")


if __name__ == "__main__":
    unittest.main()

#!/usr/bin/env python3
"""The error report stops mailing the owner every day (2026-12-16: "I get
daily emails of errors, I don't want this anymore").

A run on his Mac reads the report each morning with --no-email, fixes what it
finds and writes to him once a week. The hourly cron mails only for an
outage. The digest cron is the fallback: silent while those reads keep
coming, back after three days without one."""
import contextlib
import datetime
import io
import json
import os
import sys
import tempfile
import unittest
from collections import Counter
from pathlib import Path
from unittest import mock

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "pipeline"))
sys.path.insert(0, ROOT)
import error_report as E  # noqa: E402

REAL = {"event": "js_error", "props": {"msg": "TypeError: undefined is not an object (evaluating 'b.price')",
                                       "kind": "error", "at": "https://findacrib.com/:4410"},
        "visitor_id": "v1", "path": "/", "created_at": "2026-12-16T01:26:45Z"}


def hourly(**kw):
    args = dict(js={}, new_msgs=set(), crash={}, app={}, five={}, tracebacks={}, stale=[], crons={}, claims={})
    args.update(kw)
    return E.worth_emailing(False, **args)


class TheHourlyRunMailsOnlyForAnOutage(unittest.TestCase):
    def test_the_site_breaking_now_still_mails(self):
        self.assertTrue(hourly(tracebacks=Counter({"KeyError: 'x'": 1})))
        self.assertTrue(hourly(five=Counter({"500 /api/x": 5})))
        self.assertTrue(hourly(crash={"grid:done": {"n": 10}}))

    def test_what_can_wait_for_the_morning_run_does(self):
        js = E.js_errors([REAL])
        self.assertFalse(hourly(js=js, new_msgs=set(js)), "a new JavaScript message")
        self.assertFalse(hourly(stale=["hc.json"]), "a feed that stopped")
        self.assertFalse(hourly(app={"purchase": {"n": 9}}), "app failures")
        self.assertFalse(hourly(five=Counter({"500 /api/x": 4})), "a few 5xx")
        self.assertFalse(hourly(crash={"grid:done": {"n": 9}}))
        self.assertFalse(hourly())


class Run(unittest.TestCase):
    """main() with the network, the logs and the mailbox stood in for."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.state = Path(self.tmp.name) / "state.json"
        self.sent = []

    def run_main(self, *argv, rows=(REAL,), state=None):
        if state is not None:
            self.state.write_text(json.dumps(state))
        from growth import emailkit
        out = io.StringIO()
        patches = [mock.patch.object(E, "STATE", self.state), mock.patch.object(E, "service_key", lambda: "k"),
                   mock.patch.object(E, "events", lambda *a, **k: list(rows)), mock.patch.object(E, "live_build", lambda: None),
                   mock.patch.object(E, "nginx_5xx", lambda m: Counter()), mock.patch.object(E, "api_tracebacks", lambda m: Counter()),
                   mock.patch.object(E, "stale_feeds", lambda: {}), mock.patch.object(E, "dead_crons", lambda: {}),
                   mock.patch.object(E, "stale_claims", lambda: {}),
                   mock.patch.object(emailkit, "send", lambda *a, **k: self.sent.append((a, k))),
                   mock.patch.object(sys, "argv", ["error_report.py", "--email", "owner@example.com", *argv])]
        with contextlib.ExitStack() as stack:
            for p in patches:
                stack.enter_context(p)
            with contextlib.redirect_stdout(out):
                E.main()
        return out.getvalue()

    def saved(self):
        return json.loads(self.state.read_text())

    def ago(self, days):
        return (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=days)).isoformat()

    def test_a_read_prints_the_report_sends_nothing_and_remembers(self):
        out = self.run_main("--hours", "26", "--digest", "--no-email", state={"known_js": [], "last_sent": "2026-12-15T13:10:04+00:00"})
        self.assertEqual(self.sent, [])
        self.assertIn("TypeError: undefined is not an object", out)
        self.assertIn("[read, not emailed]", out)
        s = self.saved()
        self.assertEqual(len(s["known_js"]), 1, "what the run has read is not new tomorrow")
        self.assertEqual(s["last_sent"], "2026-12-15T13:10:04+00:00", "the rest of the state is kept")
        self.assertLess(E.unread_days(s, datetime.datetime.now(datetime.timezone.utc)), 0.01)

    def test_a_read_of_a_quiet_day_says_so_and_still_counts_as_a_read(self):
        out = self.run_main("--hours", "26", "--digest", "--no-email", rows=())
        self.assertIn("nothing to report", out)
        self.assertEqual(self.sent, [])
        self.assertIn("last_read", self.saved())

    def test_a_dry_run_read_writes_nothing(self):
        self.run_main("--digest", "--no-email", "--dry-run")
        self.assertFalse(self.state.exists())

    def test_the_digest_cron_is_silent_while_the_reads_keep_coming(self):
        out = self.run_main("--hours", "24", "--digest", "--quiet-if-read", "3", state={"known_js": [], "last_read": self.ago(0.9)})
        self.assertEqual(self.sent, [])
        self.assertIn("read by the daily fix run 0.9 days ago; nothing sent", out)

    def test_the_digest_comes_back_when_nobody_has_read_for_three_days(self):
        self.run_main("--hours", "24", "--digest", "--quiet-if-read", "3", state={"known_js": [], "last_read": self.ago(3.2)})
        self.assertEqual(len(self.sent), 1)
        (to, subject, html, text), _ = self.sent[0]
        self.assertEqual(to, "owner@example.com")
        self.assertTrue(subject.startswith("Find A Crib errors: "))
        self.assertTrue(text.startswith("The daily fix run has not read these errors for 3 days, so this email is back until it does."))
        self.assertIn("The daily fix run has not read these errors for 3 days", html)

    def test_never_read_at_all_means_the_digest_still_sends(self):
        for state in ({"known_js": []}, {"known_js": [], "last_read": "not a date"}, ["junk"]):
            self.sent.clear()
            self.run_main("--hours", "24", "--digest", "--quiet-if-read", "3", state=state)
            self.assertEqual(len(self.sent), 1, state)
            self.assertTrue(self.sent[0][0][3].startswith("The daily fix run has not read these errors, so"))

    def test_a_quiet_day_sends_nothing_however_long_unread(self):
        self.run_main("--hours", "24", "--digest", "--quiet-if-read", "3", rows=(), state={"known_js": [], "last_read": self.ago(9)})
        self.assertEqual(self.sent, [])

    def test_the_hourly_run_does_not_mail_a_new_message_any_more(self):
        out = self.run_main("--hours", "1", state={"known_js": []})
        self.assertEqual(self.sent, [])
        self.assertIn("nothing to report", out)


class TheCron(unittest.TestCase):
    def test_the_digest_line_is_the_fallback_and_the_hourly_line_is_as_it_was(self):
        with open(os.path.join(ROOT, "deploy", "cron-rentmap-errors")) as f:
            lines = [ln for ln in f.read().splitlines() if ln and not ln.startswith("#") and "error_report.py" in ln]
        self.assertEqual(len(lines), 2)
        hourly_line, digest = sorted(lines, key=lambda ln: "--digest" in ln)
        self.assertIn("--hours 24 --digest --quiet-if-read 3 >>", digest)
        self.assertNotIn("--no-email", digest + hourly_line, "the reads come from the owner's Mac, not from cron")
        self.assertIn("error_report.py --hours 1 >>", hourly_line)


if __name__ == "__main__":
    unittest.main()

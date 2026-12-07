"""Bots out of the visitor counts (owner, 2026-12-03: "remove bots from our
dashboard if there are any"). 11 of 41 counted visitors that day were not
people. Two halves: the database drops browser-sent visits from bot user
agents and scanner networks (db/0083), and the pages record a visit only once
the reader scrolls, taps, clicks or types."""
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(*p):
    with open(os.path.join(ROOT, *p), encoding="utf-8") as f:
        return f.read()


class DatabaseGuard(unittest.TestCase):
    sql = read("db", "0083_visit_bot_guard.sql")

    def test_only_browser_sent_rows_are_judged(self):
        self.assertIn("if role not in ('anon', 'authenticated') then return new; end if;", self.sql)
        self.assertIn("create trigger visits_bot_guard before insert on public.visits", self.sql)
        self.assertIn("return null;", self.sql, "a bot's visit is not stored")

    def test_what_it_drops_is_counted_not_the_address(self):
        self.assertIn("insert into bot_visit_drops (day, reason, n)", self.sql)
        self.assertNotRegex(self.sql, r"insert into bot_visit_drops[^;]*ip", "no address is stored")
        for t in ("bot_networks", "bot_visit_drops"):
            self.assertIn(f"alter table public.{t} enable row level security;", self.sql)
            self.assertIn(f"revoke all on public.{t} from anon, authenticated;", self.sql)

    def test_the_bots_seen_on_the_day(self):
        ua = re.search(r"ua ~\* '\(([^']+)\)'", self.sql).group(1)
        rx = re.compile(ua.replace(r"\M", r"\b"), re.I)
        for bad in ("Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 HeadlessChrome/145.0.7632.6 Safari/537.36",
                    "TLM-Audit-Scanner/2.0", "Mozilla/5.0 (compatible; InternetData.io/1.0; +https://internetdata.io/scan)",
                    "facebookexternalhit/1.1", "Verity/1.1 (https://gumgum.com/verity)"):
            self.assertTrue(rx.search(bad), bad)
        for person in ("Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.6 Mobile/15E148 Safari/604.1",
                       "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/158.0.0.0 Mobile Safari/537.36",
                       "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36"):
            self.assertFalse(rx.search(person), person)
        self.assertIn("('172.253.0.0/16', 'google')", self.sql, "the Gmail link scanner's network")
        self.assertIn("('72.14.192.0/18', 'google')", self.sql)


class NotAnRpcEndpoint(unittest.TestCase):
    """Supabase's weekly check, 2026-12-07: the trigger function could be
    called through /rest/v1/rpc. A new function is executable by everyone
    until that is taken away; the trigger fires without it (db/0084)."""
    sql = read("db", "0084_visit_bot_guard_no_rpc.sql")

    def test_neither_function_can_be_called_from_outside(self):
        for fn in ("visits_bot_guard()", "visit_bot_reason(text, text)"):
            self.assertIn(f"revoke execute on function public.{fn} from public, anon, authenticated;", self.sql)

    def test_the_guard_still_runs_as_its_owner(self):
        guard = read("db", "0083_visit_bot_guard.sql")
        self.assertIn("returns trigger language plpgsql security definer set search_path = public", guard,
                      "as owner it can still call visit_bot_reason and write bot_visit_drops")


class CountedOnceTouched(unittest.TestCase):
    def test_main_page(self):
        s = read("web", "index.html")
        i = s.index("const recordVisit = () =>")
        block = s[i - 600:i + 900]
        self.assertIn("['pointerdown', 'keydown', 'wheel', 'touchstart', 'scroll']", block)
        self.assertIn("supaClient.from('visits').insert(", block)
        self.assertIn("path: arrival.path", block, "the arrival's path, not wherever the page has moved to")
        self.assertEqual(s.count("supaClient.from('visits').insert("), 1)

    def test_generated_pages(self):
        s = read("pipeline", "build_seo.py")
        snip = s[s.index('TRACK_SNIPPET = """'):]
        snip = snip[:snip.index('</script>"""')]
        self.assertIn("evs=['pointerdown','keydown','wheel','touchstart','scroll']", snip)
        self.assertLess(snip.index("function go(){"), snip.index("/rest/v1/visits"), "the beacon sits inside go()")


if __name__ == "__main__":
    unittest.main()

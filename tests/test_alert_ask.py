"""The alert card over the map, and the email-only sign-up behind it
(owner, 2026-12-08).

Of 2,050 people who found the website in the 30 days before, 4.5% came back
the next day and about 3% signed up for alerts: the sign-up sat behind an
account. The card asks for an email address and nothing else, once a search
has landed somewhere.

An address typed by someone with no session is unverified, so the route it
goes to may only ever ADD a subscription. These pin that, offline: the route
is run for real against a stand-in for Flask and the database.
"""
import hashlib
import os
import re
import threading
import time
import unittest
from collections import defaultdict, deque

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(*p):
    with open(os.path.join(ROOT, *p)) as f:
        return f.read()


class Req:
    def __init__(self, body, is_json=True):
        self._body, self.is_json = body, is_json

    def get_json(self, silent=False):
        return self._body


class Route(unittest.TestCase):
    """alerts_quick itself, lifted out of api_server.py and run."""

    def setUp(self):
        api = read("api", "api_server.py")
        src = api[api.index('@app.route("/alerts/quick"'):]
        src = src[:src.index("\ndef _session_user():")]
        self.src = src
        self.calls, self.limited, self.rpc_reply = [], False, {"ok": True}

        class App:
            @staticmethod
            def route(path, **kw):
                return lambda f: f

        def rpc(name, args):
            self.calls.append((name, args))
            if isinstance(self.rpc_reply, Exception):
                raise self.rpc_reply
            return self.rpc_reply

        self.ns = {
            "app": App, "rpc": rpc, "hashlib": hashlib, "time": time,
            "defaultdict": defaultdict, "deque": deque, "_RL_LOCK": threading.Lock(),
            "EMAIL_RE": re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$"),
            "ALERT_BOROS": ("M", "Bk", "Q", "Bx", "SI"),
            "rate_limited": lambda *a: self.limited,
            "_too_many": lambda: ({"error": "rate_limited"}, 429),
            "jsonify": lambda **kw: kw,
        }
        exec(src, self.ns)

    def post(self, body, is_json=True):
        self.ns["request"] = Req(body, is_json)
        out = self.ns["alerts_quick"]()
        return out if isinstance(out, tuple) else (out, 200)

    def test_a_sign_up_adds_the_address_and_says_only_ok(self):
        body, status = self.post({"email": "  Renter@Example.com ", "boroughs": ["Bx", "Bx", "NJ", 7]})
        self.assertEqual((body, status), ({"ok": True}, 200))
        self.assertEqual(self.calls, [("lottery_alerts_subscribe_new",
                                       {"p_email": "renter@example.com", "p_boroughs": ["Bx"]})])

    def test_it_can_only_add_never_change_someone_already_on_the_list(self):
        # The account route's function rewrites a row and clears its
        # unsubscribe; an unverified address must never reach it.
        self.assertNotIn('"lottery_alerts_subscribe"', self.src)
        self.assertNotIn("lottery_alerts_set_", self.src)
        self.assertNotIn("_session_email", self.src)
        sql = read("db", "0085_alert_quick_signup.sql")
        fn = sql[sql.index("create or replace function public.lottery_alerts_subscribe_new"):]
        self.assertIn("on conflict (email) do nothing", fn)
        self.assertNotIn("do update", fn)
        self.assertNotIn("unsubscribed_at", fn)

    def test_the_account_route_still_takes_only_the_session_address(self):
        api = read("api", "api_server.py")
        sub = api[api.index("def alerts_subscribe():"):api.index('@app.route("/alerts/quick"')]
        self.assertIn("email = _session_email()", sub)
        self.assertNotRegex(sub, r"body\.get\(.email")

    def test_a_bad_address_or_no_borough_is_refused_before_the_database(self):
        for email in ("", "nope", "a@b", "two words@example.com", None, 5, ["a@example.com"], "x" * 250 + "@example.com"):
            self.assertEqual(self.post({"email": email, "boroughs": ["Bk"]}), ({"error": "invalid_email"}, 400), email)
        self.assertEqual(self.post({"email": "renter@example.com", "boroughs": ["Hoboken"]}), ({"error": "no_borough"}, 400))
        self.assertEqual(self.post({"email": "renter@example.com"}), ({"error": "no_borough"}, 400))
        self.assertEqual(self.post(["renter@example.com"])[1], 400)
        self.assertEqual(self.calls, [])

    def test_a_form_post_is_refused(self):
        self.assertEqual(self.post({"email": "renter@example.com", "boroughs": ["Bk"]}, is_json=False),
                         ({"error": "json_required"}, 415))
        self.assertEqual(self.calls, [])

    def test_a_filled_hidden_field_is_told_ok_and_stores_nothing(self):
        self.assertEqual(self.post({"email": "renter@example.com", "boroughs": ["Bk"], "website": "http://spam.example"}),
                         ({"ok": True}, 200))
        self.assertEqual(self.calls, [])

    def test_one_address_gets_three_tries_a_day_whoever_asks(self):
        for _ in range(3):
            self.assertEqual(self.post({"email": "renter@example.com", "boroughs": ["Bk"]}), ({"ok": True}, 200))
        # The fourth looks the same from outside and never reaches the database.
        self.assertEqual(self.post({"email": "RENTER@example.com", "boroughs": ["Q"]}), ({"ok": True}, 200))
        self.assertEqual(len(self.calls), 3)
        self.assertEqual(self.post({"email": "other@example.com", "boroughs": ["Q"]}), ({"ok": True}, 200))
        self.assertEqual(len(self.calls), 4)
        # Only a hash of the address is held.
        self.assertFalse(any("@" in k for k in self.ns["_QUICK_EMAIL_HITS"]))

    def test_the_connection_limit_comes_first(self):
        self.limited = True
        self.assertEqual(self.post({"email": "renter@example.com", "boroughs": ["Bk"]})[1], 429)
        self.assertEqual(self.calls, [])
        self.assertIn('rate_limited("alerts_quick", 4, 3600)', self.src)

    def test_the_days_cap_and_an_outage_are_reported_as_such(self):
        self.rpc_reply = {"ok": False, "reason": "signup_cap"}
        self.assertEqual(self.post({"email": "a@example.com", "boroughs": ["Bk"]}), ({"error": "signup_cap"}, 429))
        self.rpc_reply = RuntimeError("database away")
        self.assertEqual(self.post({"email": "b@example.com", "boroughs": ["Bk"]}), ({"error": "temporarily_unavailable"}, 503))

    def test_the_reply_never_says_whether_the_address_was_new(self):
        replies = re.findall(r"return jsonify\((.*?)\)", self.src)
        for r in replies:
            self.assertNotRegex(r, r"exists|already|subscribed|boroughs|email=", r)


class Sql(unittest.TestCase):
    def setUp(self):
        self.sql = read("db", "0085_alert_quick_signup.sql")

    def test_the_function_is_service_role_only(self):
        sig = "lottery_alerts_subscribe_new(text, text[], text)"
        self.assertIn(f"revoke all on function public.{sig} from public, anon, authenticated;", self.sql)
        self.assertIn(f"grant execute on function public.{sig} to service_role;", self.sql)
        self.assertIn("security definer set search_path to 'public'", self.sql)

    def test_unverified_sign_ups_have_their_own_daily_cap(self):
        self.assertIn("where created_at >= current_date and source is not null;", self.sql)
        self.assertIn("if v_today >= 300 then", self.sql)

    def test_every_row_it_adds_is_marked(self):
        self.assertIn("add column if not exists source text", self.sql)
        self.assertIn("'card')", self.sql)


class Page(unittest.TestCase):
    """The card in web/index.html. tests/journeys.py (alert_ask) drives it in
    a browser; these are the rules a browser run cannot see."""

    def setUp(self):
        page = read("web", "index.html")
        self.page = page
        self.card = page[page.index("// ---------- alert sign-up card (2026-12-08) ----------"):
                         page.index("// ---------- NYC Housing Connect lotteries ----------")]

    def test_it_is_offered_only_after_a_search_lands(self):
        offers = re.findall(r"alertAsk\.offer\(", self.page)
        self.assertEqual(len(offers), 6)   # five kinds of picked suggestion, and a typed search
        # A typed search offers only when it settled on a place with results.
        self.assertIn("if (['area', 'exact', 'street'].includes(searchState.tier) && filtered.length) alertAsk.offer(boroOf(filtered));",
                      self.page)
        # Nothing calls it at boot: every call sits in a search or pick handler.
        boot = self.page[self.page.index("  applyFilters();\n  syncHeaderHeight();\n  offerResume();"):]
        self.assertNotIn("alertAsk.offer(", boot[:6000])

    def test_closing_it_holds_it_back_and_signing_up_ends_it(self):
        self.assertIn("const SNOOZE_MS = 14 * 864e5;", self.card)
        self.assertIn("return s === 'done' || (+s > 0 && Date.now() - +s < SNOOZE_MS);", self.card)
        self.assertIn("if (ALERT_SUB && ALERT_SUB.subscribed) return true;", self.card)
        self.assertIn("if (!IS_NYC || favActive() || sharedFolder) return true;", self.card)

    def test_the_address_is_never_logged(self):
        for call in re.findall(r"track\('alert_ask_[a-z]+', \{[^}]*\}", self.card):
            self.assertNotIn("email", call, call)

    def test_what_it_says(self):
        self.assertNotRegex(self.card.split("const alertAsk")[1], r"(?i)\bfree\b")
        self.assertIn("at 8 AM on days one opens", self.card)
        self.assertIn("Plus a Tuesday round-up. One tap stops it.", self.card)
        self.assertIn('href="/privacy/"', self.card)

    def test_the_card_uses_the_email_only_route_and_nothing_else(self):
        self.assertIn("fetch('/api/alerts/quick'", self.card)
        self.assertNotIn("/api/alerts/subscribe", self.card)

    def test_the_privacy_page_names_the_card(self):
        row = read("web", "privacy", "index.html")
        self.assertIn("or in the alert card on the map (there, an email address and a borough only)", row)

    def test_the_city_pages_carry_no_stale_copy(self):
        # build_city_pages.py regenerates these from index.html; a deploy runs it.
        for city in ("sf", "la", "dc", "westchester"):
            self.assertIn("const alertAsk = (() => {", read("web", city, "index.html"), city)


if __name__ == "__main__":
    unittest.main()

#!/usr/bin/env python3
"""Live Activities (owner, 2026-12-28: "implement all live activities"), the
parts outside the iPhone app's own tests: the push that starts a card from
the server, the one job allowed to send it, the API routes that file a
phone's start token, and the wiring an ActivityKit card silently fails
without.

The owner's rule, 2026-12-26: "Only show show homes they saved or on thier
own home". Several tests here hold that line from the server side.
"""
import json
import os
import re
import sys
import unittest
from unittest import mock

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "pipeline"))
import apns            # noqa: E402
import saved_alerts    # noqa: E402


def read(*p):
    with open(os.path.join(ROOT, *p)) as f:
        return f.read()


SWIFT = read("ios", "Shared", "CribLive.swift")
CFG = {"APNS_KEY_PATH": "/nonexistent.p8", "APNS_KEY_ID": "K", "APNS_TEAM_ID": "T", "APNS_TOPIC": "com.example.app"}
REC = {"a": "12 EXAMPLE AVE", "b": "Bk", "nb": "Exampleville"}
ITEM = {"bbl": "3999990010", "kind": "rerental", "url": "https://agent.example/listing?id=7&x=y"}


def attributes():
    return saved_alerts.live_card("3999990010", REC, ITEM, "en", 1_798_000_000)[0]


class StartPayload(unittest.TestCase):
    def test_server_sends_every_property_the_swift_struct_stores(self):
        # Swift's decoder needs each stored property present; a default in
        # the struct does not stand in for a missing key.
        body = SWIFT[SWIFT.index("struct CribActivityAttributes"):SWIFT.index("var start: Date")]
        body = body[body.index("static let applySteps"):]
        stored = re.findall(r"^    var (\w+): ", body, re.M)
        self.assertEqual(sorted(set(stored) - {"lang"}), sorted(apns.LIVE_FIELDS))
        self.assertEqual(sorted(k for k in attributes() if k != "lang"), sorted(apns.LIVE_FIELDS))

    def test_kind_is_one_the_app_knows(self):
        kinds = re.findall(r"case (\w+)$", SWIFT[SWIFT.index("enum Kind"):SWIFT.index("struct ContentState")], re.M)
        self.assertIn(attributes()["kind"], kinds)
        self.assertEqual(apns.LIVE_ATTRIBUTES_TYPE, "CribActivityAttributes")
        self.assertIn("struct CribActivityAttributes: ActivityAttributes", SWIFT)

    def test_payload_is_a_start_with_an_alert_and_plain_unix_seconds(self):
        p = apns.live_start_payload(attributes(), "title", "body", now=1_798_000_000)["aps"]
        self.assertEqual(p["event"], "start")
        self.assertEqual(p["attributes-type"], "CribActivityAttributes")
        self.assertEqual(p["alert"], {"title": "title", "body": "body"}, "Apple refuses a start with no alert")
        self.assertEqual(p["content-state"], {"step": 1})
        self.assertEqual(p["timestamp"], 1_798_000_000)
        self.assertEqual(p["stale-date"], 1_798_000_000 + 8 * 3600, "a card lives eight hours")
        self.assertIsInstance(p["attributes"]["endEpoch"], float)
        self.assertLess(len(json.dumps({"aps": p})), 3900)

    def test_a_missing_field_is_refused_before_it_is_sent(self):
        a = attributes()
        del a["temps"]
        with self.assertRaises(ValueError):
            apns.live_start_payload(a, "t", "b")

    def test_it_goes_out_as_a_live_activity_on_its_own_topic(self):
        seen = {}

        def run(cmd, **kw):
            seen["cmd"] = cmd
            return mock.Mock(stdout="\n200")

        with mock.patch.object(apns, "provider_token", return_value="tok"), mock.patch.object(apns.subprocess, "run", run):
            r = apns.send_live_start("ab" * 64, "production", attributes(), "t", "b", cfg=CFG)
        self.assertTrue(r["ok"])
        cmd = " ".join(seen["cmd"])
        self.assertIn("apns-topic: com.example.app.push-type.liveactivity", cmd)
        self.assertIn("apns-push-type: liveactivity", cmd)
        self.assertTrue(seen["cmd"][-1].startswith("https://api.push.apple.com/3/device/"))

    def test_an_ordinary_alert_keeps_its_own_topic_and_type(self):
        seen = {}

        def run(cmd, **kw):
            seen["cmd"] = cmd
            return mock.Mock(stdout="\n200")

        with mock.patch.object(apns, "provider_token", return_value="tok"), mock.patch.object(apns.subprocess, "run", run):
            apns.send("ab" * 32, "production", "t", "b", cfg=CFG)
        cmd = " ".join(seen["cmd"])
        self.assertIn("apns-topic: com.example.app -H", cmd)
        self.assertIn("apns-push-type: alert", cmd)

    def test_a_token_apple_says_is_gone_is_marked_for_removal(self):
        with mock.patch.object(apns, "provider_token", return_value="tok"), \
             mock.patch.object(apns.subprocess, "run", lambda cmd, **kw: mock.Mock(stdout='{"reason":"Unregistered"}\n410')):
            r = apns.send_live_start("ab" * 64, "production", attributes(), "t", "b", cfg=CFG)
        self.assertFalse(r["ok"])
        self.assertTrue(r["remove"])


class CardForASavedBuilding(unittest.TestCase):
    def test_the_card_names_the_building_and_opens_the_listing(self):
        a, title, body = saved_alerts.live_card("3999990010", REC, ITEM, "en", 1_798_000_000)
        self.assertEqual(a["kind"], "rerental")
        self.assertEqual(a["key"], "3999990010", "keyed by the saved building, so unsaving it ends the card")
        self.assertEqual(a["title"], "12 Example Ave")
        self.assertEqual(a["subtitle"], "Exampleville · first come, first served")
        self.assertEqual(a["link"], "findacrib://rerental?href=https%3A%2F%2Fagent.example%2Flisting%3Fid%3D7%26x%3Dy")
        self.assertEqual(a["endEpoch"] - a["startEpoch"], 8 * 3600)
        self.assertEqual(body, "12 Example Ave")
        self.assertIn("you saved", title)
        self.assertNotIn("lang", a, "English is the card's own language")

    def test_no_listing_link_falls_back_to_the_building(self):
        a, _, _ = saved_alerts.live_card("3999990010", REC, {"kind": "rerental", "url": None}, "en", 0)
        self.assertEqual(a["link"], "findacrib://building/3999990010")
        a, _, _ = saved_alerts.live_card("3999990010", REC, {"kind": "rerental", "url": "javascript:alert(1)"}, "en", 0)
        self.assertEqual(a["link"], "findacrib://building/3999990010", "only an https link is passed on")

    def test_the_card_speaks_the_apps_language(self):
        a, title, _ = saved_alerts.live_card("3999990010", REC, ITEM, "es", 0)
        self.assertEqual(a["lang"], "es")
        self.assertIn("por orden de llegada", a["subtitle"])
        self.assertIn("re-alquiler", title)
        a, title, _ = saved_alerts.live_card("3999990010", REC, ITEM, "xx", 0)
        self.assertNotIn("lang", a)
        self.assertIn("you saved", title, "an unknown language reads in English")

    def test_never_the_word_free(self):
        for title, served in saved_alerts.LIVE_TEXT.values():
            self.assertNotRegex((title + " " + served).lower(), r"\bfree\b|gratis|免费|免費|무료")


class OnlyWhatTheySaved(unittest.TestCase):
    """The rule from the server side."""
    TOKENS = {"u1": [{"token": "ab" * 64, "env": "production", "lang": "en"}]}
    BUILDINGS = {"3999990010": REC}

    def run_cards(self, pending, result=None, tokens=None, uid="u1"):
        sent, rpcs = [], []
        result = result or {"ok": True, "refile": None, "remove": False, "status": 200, "reason": ""}

        def send(token, env, attributes, title, body, **kw):
            sent.append(attributes)
            return result

        with mock.patch.object(saved_alerts.apns, "send_live_start", send), \
             mock.patch.object(saved_alerts.la, "rpc", lambda name, body, key: rpcs.append((name, body))):
            n = saved_alerts.start_live_cards(uid, pending, self.BUILDINGS, self.TOKENS if tokens is None else tokens, 1_798_000_000, "key")
        return n, sent, rpcs

    def test_a_re_rental_at_a_saved_building_starts_one_card(self):
        n, sent, _ = self.run_cards([dict(ITEM)])
        self.assertEqual(n, 1)
        self.assertEqual(sent[0]["key"], "3999990010")

    def test_no_other_kind_of_news_starts_a_card(self):
        for kind in ("lottery", "s8", "violations", "price", "registration"):
            n, sent, _ = self.run_cards([{"bbl": "3999990010", "kind": kind, "url": "https://x.example"}])
            self.assertEqual((n, sent), (0, []), kind)

    def test_only_the_accounts_own_phones(self):
        n, sent, _ = self.run_cards([dict(ITEM)], uid="someone-else")
        self.assertEqual((n, sent), (0, []))

    def test_a_dead_token_is_removed_and_a_misfiled_one_refiled(self):
        _, _, rpcs = self.run_cards([dict(ITEM)], {"ok": False, "remove": True, "refile": None, "status": 410, "reason": "Unregistered"})
        self.assertEqual(rpcs, [("live_start_token_remove", {"p_token": "ab" * 64})])
        _, _, rpcs = self.run_cards([dict(ITEM)], {"ok": True, "remove": False, "refile": "sandbox", "status": 200, "reason": ""})
        self.assertEqual(rpcs, [("live_start_token_refile", {"p_token": "ab" * 64, "p_env": "sandbox"})])

    def test_a_push_that_blows_up_never_costs_an_email(self):
        def boom(*a, **k):
            raise RuntimeError("network")
        with mock.patch.object(saved_alerts.apns, "send_live_start", boom):
            self.assertEqual(saved_alerts.start_live_cards("u1", [dict(ITEM)], self.BUILDINGS, self.TOKENS, 0, "key"), 0)

    def test_the_job_starts_cards_only_after_its_email_went_out(self):
        src = read("pipeline", "saved_alerts.py")
        loop = src[src.index("# ---- send: one email per person"):]
        self.assertLess(loop.index("emailkit.send(u[\"email\"]"), loop.index("live_started += start_live_cards("))
        self.assertLess(loop.index("live_started += start_live_cards("), loop.index("marks.append("),
                        "the cooldown marks cover the card: one per building per 60 days")

    def test_nothing_else_in_the_pipeline_can_start_a_card(self):
        users = []
        for name in sorted(os.listdir(os.path.join(ROOT, "pipeline"))):
            if name.endswith(".py") and name != "apns.py" and "send_live_start" in read("pipeline", name):
                users.append(name)
        self.assertEqual(users, ["saved_alerts.py"], "a Live Activity is not an ad or an alert match: only the saved-building job sends one")
        for name in ("api_server.py",):
            self.assertNotIn("send_live_start", read("api", name))


class StartTokenRoutes(unittest.TestCase):
    def setUp(self):
        self.api = read("api", "api_server.py")
        self.sql = read("db", "0086_live_start_tokens.sql")

    def fn(self, name):
        body = self.api[self.api.index(f"def {name}():"):]
        return body[:body.index("\n\n\n")]

    def test_filing_a_token_needs_a_session_and_takes_the_account_from_it(self):
        fn = self.fn("push_live_start")
        self.assertIn("u = _session_user()", fn)
        self.assertIn('return jsonify(error="sign_in_required"), 401', fn)
        self.assertIn('"p_user_id": u["id"]', fn)
        self.assertNotRegex(fn, r'body\.get\("user', "never an account id from the body")
        self.assertIn("rate_limited(", fn)
        self.assertIn('rpc("live_start_token_remove_own", {"p_token": token, "p_user_id": u["id"]})', fn)

    def test_only_a_hex_token_of_a_sane_length_is_accepted(self):
        m = re.search(r'LIVE_START_RE = re\.compile\(r"(.+?)"\)', self.api)
        rx = re.compile(m.group(1))
        self.assertTrue(rx.match("ab" * 80))
        for bad in ("ab" * 16, "zz" * 80, "ab" * 300, "ab" * 80 + "; drop table", ""):
            self.assertFalse(rx.match(bad), bad[:20])

    def test_a_signed_out_phone_can_only_remove_its_own_token(self):
        fn = self.fn("push_live_forget")
        self.assertNotIn("_session_user()", fn)
        self.assertIn('rpc("live_start_token_remove", {"p_token": token})', fn)
        self.assertNotIn("upsert", fn)
        self.assertIn("rate_limited(", fn)

    def test_the_table_is_closed_to_everyone_but_the_server(self):
        self.assertIn("alter table public.live_start_tokens enable row level security;", self.sql)
        self.assertIn("revoke all on public.live_start_tokens from public, anon, authenticated;", self.sql)
        self.assertIn("grant select, insert, update, delete on public.live_start_tokens to service_role;", self.sql)
        fns = re.findall(r"create or replace function public\.(\w+)\(", self.sql)
        self.assertEqual(len(fns), 5)
        for f in fns:
            self.assertRegex(self.sql, rf"revoke all on function public\.{f}\(.*\) from public, anon, authenticated;")
            self.assertRegex(self.sql, rf"grant execute on function public\.{f}\(.*\) to service_role;")
        self.assertIn("where token = p_token and user_id = p_user_id", self.sql)
        self.assertIn("on delete cascade", self.sql, "deleting an account deletes its tokens")


class AppWiring(unittest.TestCase):
    def test_the_app_declares_live_activities_where_ios_looks(self):
        yml = read("ios", "project.yml")
        app = yml[yml.index("  FindACrib:\n"):yml.index("  FindACribWidgets:\n")]
        self.assertIn("NSSupportsLiveActivities: true", app, "in the app's Info.plist; without it no card ever appears")
        self.assertNotIn("NSSupportsLiveActivities", yml[yml.index("  FindACribWidgets:\n"):])

    def test_the_widget_extension_draws_the_card(self):
        self.assertIn("CribLiveActivity()", read("ios", "FindACribWidgets", "LotteryWidget.swift"))
        self.assertIn("ActivityConfiguration(for: CribActivityAttributes.self)", read("ios", "FindACribWidgets", "CribLiveActivity.swift"))

    def test_the_app_starts_cards_only_from_saved_things_and_your_crib(self):
        src = read("ios", "FindACrib", "Services", "LiveActivities.swift")
        refresh = src[src.index("    func refresh(store: DataStore"):src.index("    /// The Apply button on a lottery's page.")]
        self.assertIn("where savedLotteries.contains(String(l.id))", refresh)
        self.assertIn("for bbl in activity.saved", refresh)
        self.assertIn("activity.isSaved(v.bbl)", refresh)
        self.assertIn("place != nil", refresh, "heat watch needs a home in Your Crib")
        applying = src[src.index("    func applying("):src.index("    // MARK: Started by our server")]
        self.assertIn("guard SavedListings.shared.isSaved(.lottery, String(l.id)) else { return }", applying)

    def test_the_start_token_leaves_the_server_on_sign_out_and_switch_off(self):
        src = read("ios", "FindACrib", "Services", "LiveActivities.swift")
        self.assertIn('"live-forget" : "live-start"', src)
        self.assertIn("enabled && rerentalOn && signedIn", src)
        auth = read("ios", "FindACrib", "Services", "AuthService.swift")
        body = auth[auth.index("func signOut() async {"):]
        self.assertLess(body.index("LiveActivities.shared.signingOut()"), body.index("auth.signOut()"),
                        "taking the token back needs the session")

    def test_the_weather_call_carries_nothing_about_the_person(self):
        src = read("ios", "FindACrib", "Services", "LiveActivities.swift")
        heat = src[src.index("enum HeatForecast"):]
        self.assertIn('"https://api.weather.gov/gridpoints/OKX/34,45/forecast/hourly"', heat)
        self.assertNotRegex(heat, r"place\.|\.lat\b|\.lng\b|accessToken", "one fixed point for everybody")

    def test_no_card_text_says_free(self):
        for path in (("ios", "Shared", "CribLiveCards.swift"), ("ios", "FindACrib", "Features", "Live", "LiveSettingsView.swift"),
                     ("ios", "FindACrib", "Services", "LiveActivities.swift")):
            strings = re.findall(r'"((?:[^"\\]|\\.)*)"', read(*path))
            for s in strings:
                self.assertNotRegex(s, r"(?i)\bfree\b", f"{path[-1]}: {s}")


if __name__ == "__main__":
    unittest.main()

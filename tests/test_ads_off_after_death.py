#!/usr/bin/env python3
"""A phone sitting whose page died gets no ad stack again (2026-12-14).

The digest of 2026-12-14 had an iPhone that died 0.75 s after "ads:load idle",
as its visitor tapped the search box: the sixth phone death within 2.4 s of the
tag in 45 days, out of fifteen. Safari reloaded the page at once and the reload
brought the ad stack back twenty seconds later; on 12/6 one iPhone died three
times in six minutes that way. The loader in <head> now recognises the reload
(same tab, within 30 s of a page that never said goodbye) and holds the tag
back for the rest of the sitting.

The loader is run for real here, in Node with a fake page and a fake clock;
the phone `ads_off_after_a_death` journey drives it in a browser.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "pipeline"))
import error_report as er  # noqa: E402

CITIES = ("", "dc", "la", "sf", "westchester")
START = 1_797_227_291_000          # the reload's clock, ms
SID = "smxmupr4222pe91"


def loader(city=""):
    with open(os.path.join(ROOT, "web", city, "index.html"), encoding="utf-8") as f:
        h = f.read()
    m = re.search(r"\(function \(\) \{\n  try \{ if \(localStorage\.getItem\('fac\.noads'\).*?\n\}\)\(\);\n", h, re.S)
    assert m, f"web/{city}: the ad loader is gone"
    return m.group(0)


HARNESS = r"""
const cfg = JSON.parse(process.argv[process.argv.length - 1]);
let now = cfg.start;
Date.now = () => now;
const timers = [];
globalThis.setTimeout = (fn, ms) => { timers.push({ at: now + (ms || 0), fn }); return timers.length; };
const store = (init) => { const m = new Map(Object.entries(init || {}));
  return { getItem: k => m.has(k) ? m.get(k) : null, setItem: (k, v) => { m.set(k, String(v)); }, removeItem: k => { m.delete(k); },
           get length() { return m.size; }, key: i => [...m.keys()][i] ?? null, dump: () => Object.fromEntries(m) }; };
globalThis.localStorage = store(cfg.ls);
globalThis.sessionStorage = store(cfg.ss);
const scripts = [], steps = [], skipped = [], reasons = [];
globalThis.window = globalThis;
Object.defineProperty(globalThis, 'navigator', { value: { userAgent: cfg.ua || '' }, configurable: true });
globalThis.document = { visibilityState: 'visible', activeElement: null, head: { appendChild: s => scripts.push(s.src) },
                        createElement: () => ({ setAttribute() {} }) };
globalThis.screen = { width: 430, height: 932 };
globalThis.matchMedia = () => ({ matches: cfg.phone !== false });
globalThis.addEventListener = () => {};
globalThis.facTrace = s => steps.push([now - cfg.start, s]);
globalThis.facAdsSkipped = (w, why) => { skipped.push(w); reasons.push(why); };
LOADER
// A live tab ticks: its trace changes once a second.
if (cfg.liveKey) for (let t = 1000; t <= 60000; t += 1000) timers.push({ at: cfg.start + t, fn: () => localStorage.setItem(cfg.liveKey, 'tick ' + t) });
const end = cfg.start + 60000;
for (;;) {
  const due = timers.filter(t => !t.done && t.at <= end).sort((a, b) => a.at - b.at)[0];
  if (!due) break;
  now = Math.max(now, due.at); due.done = true; due.fn();
}
console.log(JSON.stringify({ scripts: scripts.length, loaded: window.__mvLoaded || null, skipped: window.__mvSkipped || null,
                             steps, logged: skipped, reasons, flag: sessionStorage.getItem('fac.died') }));
"""


def dead_trace(last_ago_ms=1250, sid=SID, steps=None, booted_ago_ms=18_000):
    """The trace a page leaves when it is killed: no pagehide, on screen."""
    steps = steps or ["boot", "tick", "ads:load idle", "vv-resize 338 la0 ad0 img18 v0", "tick", "win-resize 430x687"]
    t = (START - last_ago_ms) % 10_000_000
    return json.dumps({"at": START - booted_ago_ms, "sid": sid,
                       "s": [[(t - 1000 * (len(steps) - 1 - i)) % 10_000_000, s] for i, s in enumerate(steps)]})


@unittest.skipUnless(shutil.which("node"), "needs node to run the loader")
class TheLoaderRuns(unittest.TestCase):
    def run_loader(self, ls=None, ss=None, **cfg):
        cfg = dict({"start": START, "ls": ls or {}, "ss": {"fac_sid": SID} if ss is None else ss}, **cfg)
        js = HARNESS.replace("LOADER", loader())
        out = subprocess.run(["node", "-e", js, json.dumps(cfg)], capture_output=True, text=True, timeout=30)
        self.assertEqual(out.returncode, 0, out.stderr[-600:])
        return json.loads(out.stdout)

    def assertLoads(self, r, why="idle"):
        self.assertEqual((r["scripts"], (r["loaded"] or {}).get("why"), r["skipped"], r["flag"]), (1, why, None, None), r)

    def assertHeldBack(self, r):
        self.assertEqual(r["scripts"], 0, r)
        self.assertIsNone(r["loaded"])
        self.assertEqual((r["skipped"]["why"], r["skipped"]["would"]), ("died", "idle"))
        self.assertEqual(r["flag"], "1", "the rest of the sitting has to know")
        self.assertEqual([s for _, s in r["steps"]], ["ads:skip died"], "one step, where the tag would have gone in")
        self.assertGreaterEqual(r["steps"][0][0], 8000, "never among the boot steps: the report reads those as a shape")
        self.assertEqual(r["logged"], ["idle"], "counted once, so the cost in ads can be read off the events")
        self.assertEqual(r["reasons"], ["died"])

    def test_a_phone_with_no_history_loads_ads_as_before(self):
        self.assertLoads(self.run_loader())

    def test_the_reload_after_a_death_gets_no_ads(self):
        """2026-12-14: last step 1.25 s before the reload booted."""
        self.assertHeldBack(self.run_loader(ls={"fac.trace.p.dead": dead_trace()}))

    def test_a_page_killed_between_two_steps_counts_too(self):
        """In the same tab a missing goodbye is the signal, whatever the last step was."""
        r = self.run_loader(ls={"fac.trace.p.dead": dead_trace(800, steps=["boot", "grid:done", "tick", "tick"])})
        self.assertHeldBack(r)

    def test_the_steps_clock_wrapping_between_death_and_reload(self):
        start = 1_797_230_000_300                      # 300 ms past a wrap of the 1e7 clock
        self.assertEqual(start % 10_000_000, 300)
        rec = json.dumps({"at": start - 20_000, "sid": SID, "s": [[9_998_900, "tick"], [9_999_500, "grid:later"]]})
        self.assertHeldBack(self.run_loader(ls={"fac.trace.p.dead": rec}, start=start))

    def test_the_next_page_of_that_sitting_gets_none_either(self):
        r = self.run_loader(ss={"fac_sid": SID, "fac.died": "1"})
        self.assertEqual((r["scripts"], r["skipped"]["why"]), (0, "died"))

    def test_a_page_that_said_goodbye_is_not_a_death(self):
        steps = ["boot", "tick", "grid:done", "pagehide", "vis hidden"]
        self.assertLoads(self.run_loader(ls={"fac.trace.p.old": dead_trace(steps=steps)}))
        self.assertLoads(self.run_loader(ls={"fac.trace.p.old": dead_trace(steps=["boot", "pagehide", "tick", "grid:done"])}))

    def test_a_tab_taken_back_in_the_background_is_not_a_death(self):
        self.assertLoads(self.run_loader(ls={"fac.trace.p.old": dead_trace(steps=["boot", "tick", "vis hidden", "grid:feeds", "grid:done"])}))
        self.assertLoads(self.run_loader(ls={"fac.trace.p.old": dead_trace(steps=["boot hidden", "grid:feeds", "grid:done"])}))
        back = self.run_loader(ls={"fac.trace.p.dead": dead_trace(steps=["boot", "vis hidden", "tick", "vis visible", "grid:done"])})
        self.assertHeldBack(back)

    def test_another_sitting_or_an_old_trace_is_not_this_pages_business(self):
        self.assertLoads(self.run_loader(ls={"fac.trace.p.x": dead_trace(sid="someone-else")}))
        self.assertLoads(self.run_loader(ls={"fac.trace.p.x": dead_trace(sid=None)}))
        self.assertLoads(self.run_loader(ls={"fac.trace.p.x": dead_trace(last_ago_ms=40_000, booted_ago_ms=90_000)}))
        self.assertLoads(self.run_loader(ls={"fac.trace.p.x": dead_trace(booted_ago_ms=10_000_000 + 5_000)}),
                         )
        self.assertLoads(self.run_loader(ls={"fac.trace.p.x": dead_trace()}, ss={}))

    def test_a_live_tab_with_the_same_sitting_id_is_not_a_death(self):
        """A link opened in a new tab copies sessionStorage: the first page is alive and ticking."""
        self.assertLoads(self.run_loader(ls={"fac.trace.p.live": dead_trace(300)}, liveKey="fac.trace.p.live"))

    def test_junk_in_storage_never_stops_the_loader(self):
        junk = {"fac.trace.p.a": "not json", "fac.trace.p.b": "null", "fac.trace.p.c": json.dumps({"at": START, "sid": SID, "s": "x"}),
                "fac.trace.p.d": json.dumps({"at": START, "sid": SID, "s": []}), "fac.trace.p.e": json.dumps({"sid": SID, "s": [[1, "tick"]]}),
                "other": "1"}
        self.assertLoads(self.run_loader(ls=junk))

    def test_desktop_and_ipad_are_untouched(self):
        self.assertLoads(self.run_loader(ls={"fac.trace.p.dead": dead_trace()}, phone=False), why="now")

    # Safari on iOS 26 says "iPhone OS 18_7" whatever the phone runs.
    SAFARI = ("Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) "
              "Version/%s Mobile/15E148 Safari/604.1")

    def test_an_iphone_on_safari_26_5_gets_no_ad_stack(self):
        """Owner, 2026-12-15: "do what you think is best". Five of the seven
        deaths at the tag were this Safari, a tenth of the iPhone visits."""
        for version in ("26.5", "26.5.2", "26.5.1"):
            r = self.run_loader(ua=self.SAFARI % version)
            self.assertEqual((r["scripts"], r["loaded"]), (0, None), version)
            self.assertEqual((r["skipped"]["why"], r["skipped"]["would"]), ("safari26.5", "idle"), version)
            self.assertEqual([s for _, s in r["steps"]], ["ads:skip safari26.5"], "one step, where the tag would have gone in")
            self.assertGreaterEqual(r["steps"][0][0], 8000, "never among the boot steps")
            self.assertEqual((r["logged"], r["reasons"]), (["idle"], ["safari26.5"]), "counted once, with its own reason")
            self.assertIsNone(r["flag"], "nothing died: the sitting is not marked")

    def test_a_death_on_that_safari_is_still_called_a_death(self):
        r = self.run_loader(ua=self.SAFARI % "26.5.2", ls={"fac.trace.p.dead": dead_trace()})
        self.assertEqual((r["scripts"], r["skipped"]["why"], r["reasons"], r["flag"]), (0, "died", ["died"], "1"))

    def test_every_other_phone_keeps_its_ads(self):
        others = [self.SAFARI % v for v in ("26.6", "26.6.1", "26.4", "27.2", "27.0.1", "26.50", "26.51.2", "126.5", "18.7.5")] + [
            # The browser the journeys drive: its ads have to keep loading, or the tests stop testing the loader.
            self.SAFARI.replace("18_7", "16_0") % "26.5",
            "Mozilla/5.0 (iPhone; CPU iPhone OS 26_5_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/158.0.8127.35 Mobile/15E148 Safari/604.1",
            "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/158.0.0.0 Mobile Safari/537.36",
            ""]
        for ua in others:
            self.assertLoads(self.run_loader(ua=ua))

    def test_an_ipad_or_a_mac_on_that_safari_is_untouched(self):
        self.assertLoads(self.run_loader(ua=self.SAFARI % "26.5", phone=False), why="now")

    def test_plus_still_loads_nothing(self):
        r = self.run_loader(ls={"fac.noads": "1"})
        self.assertEqual((r["scripts"], r["loaded"], r["skipped"]), (0, None, None))


class ThePage(unittest.TestCase):
    def test_every_city_page_has_the_same_loader(self):
        js = loader()
        self.assertIn("var DIED_KEY = 'fac.died', REBOOT_MS = 30000, CONFIRM_MS = 1500", js)
        for c in CITIES[1:]:
            self.assertEqual(loader(c), js, f"web/{c}/index.html drifted")

    def test_the_page_logs_the_skip_and_the_loader_reads_the_pages_own_keys(self):
        with open(os.path.join(ROOT, "web", "index.html"), encoding="utf-8") as f:
            h = f.read()
        self.assertIn("window.facAdsSkipped = function (would, why) { track('ads_skipped', "
                      "{ why: why === 'safari26.5' ? why : 'died', would: would }); };", h)
        self.assertIn("risky = /iPhone OS 18_7 .*Version\\/26\\.5(\\.\\d+)* /.test(navigator.userAgent || '')", loader())
        self.assertIn("const TRACE_PREFIX = 'fac.trace.p.';", h)
        self.assertIn("sessionStorage.getItem('fac_sid')", loader(), "the sitting id the page's own sessionId() keeps")
        self.assertIn("try { SID = sessionStorage.getItem('fac_sid'); } catch (e) {}", h)
        self.assertIn("localStorage.setItem(TRACE_KEY, JSON.stringify({ at: TRACE_AT, sid: TRACE_SID, s: TR }));", h,
                      "the loader reads at / sid / s out of this record")


def trace(steps, vid="v1"):
    return {"event": "crash_trace", "visitor_id": vid, "created_at": "2026-12-14T05:48:15+00:00",
            "props": {"booted": "2026-12-14T05:47:53.000Z", "ua": "iPhone", "steps": steps}}


TODAY = [[7289078, "tick"], [7289519, "ads:load idle"], [7289866, "vv-resize 338 la0 ad0 img18 v0"],
         [7290081, "tick"], [7290265, "win-resize 430x687"]]


class TheEmailSaysSo(unittest.TestCase):
    def crashes(self, *rows):
        return er.crashes(list(rows), None, kept_going=lambda *a: None)

    def test_time_since_the_ad_tag(self):
        self.assertEqual(er.since_ad_tag(TODAY), 746)
        self.assertIsNone(er.since_ad_tag([[1, "tick"], [2, "grid:done"]]))
        self.assertEqual(er.since_ad_tag([[9_999_900, "ads:load max"], [200, "grid:same"]]), 300, "the steps' clock wraps")
        self.assertEqual(er.since_ad_tag([[1, "ads:load idle"], [5, "tick"], [900, "ads:load late"], [1000, "x"]]), 100, "the last tag")
        for junk in ([], [["x", "ads:load idle"], [2, "y"]], [None, "ads:load idle"], "ads:load"):
            self.assertIsNone(er.since_ad_tag(junk), junk)

    def test_a_death_right_after_the_tag_is_labelled(self):
        out = self.crashes(trace(TODAY))
        e = out["win-resize 430x687"]
        self.assertEqual((e["n"], e["ad_ms"], e["no_ads"]), (1, [746], 0))
        self.assertEqual(er.ads_note(e), "0.7 s after the ad tag went in")
        html, text = er.build("last 24 hours", {}, out, {}, er.Counter(), er.Counter(), {}, set())
        self.assertIn("1x  1 people  win-resize 430x687  (0.7 s after the ad tag went in)", text)
        self.assertIn("0.7 s after the ad tag went in</td>", html)

    def test_a_death_long_after_the_tag_is_not(self):
        late = [[1000, "ads:load idle"], [1000 + er.AD_BOOT_MS + 1, "la:mount 1/0"]]
        e = self.crashes(trace(late))["la:mount 1/0"]
        self.assertEqual((e["ad_ms"], er.ads_note(e)), ([], ""))
        html, text = er.build("last 24 hours", {}, {"la:mount 1/0": e}, {}, er.Counter(), er.Counter(), {}, set())
        self.assertIn("1 people  la:mount 1/0\n", text + "\n")
        self.assertNotIn("ad tag", text)

    def test_a_death_with_ads_held_back_says_that(self):
        """If these keep coming, ads were not what killed the page."""
        steps = [[1000, "tick"], [9000, "ads:skip died"], [12000, "tick"], [12500, "grid:done"]]
        e = self.crashes(trace(steps))["grid:done"]
        self.assertEqual((e["ad_ms"], e["no_ads"], er.ads_note(e)), ([], 1, "ads were held back on this page"))

    def test_a_group_of_deaths_says_how_many(self):
        other = [[1, "tick"], [50, "win-resize 430x687"]]
        e = self.crashes(trace(TODAY), trace(other, "v2"))["win-resize 430x687"]
        self.assertEqual(er.ads_note(e), "0.7 s after the ad tag went in (1 of 2)")


class QuietAboutTheKnownDeath(unittest.TestCase):
    """Owner, 2026-12-15, on leaving phone ads alone, cutting them or dropping
    them: "do what you think is best". They stay, so a lone death at the ad
    tag is no longer a morning email; more of them than usual still is."""
    OTHER = [[1, "tick"], [50, "grid:done"]]
    AT_THE_TAG = [[1000, "tick"], [5000, "ads:load idle"]]        # 2026-12-15: "0.0 s after the ad tag went in"

    def crashes(self, *rows):
        return er.crashes(list(rows), None, kept_going=lambda *a: None)

    def digest(self, crash, lately=None, **kw):
        args = dict(js={}, new_msgs=set(), crash=crash, app={}, five={}, tracebacks={}, stale=[], crons={}, claims={})
        args.update(kw)
        return er.worth_emailing(True, ad_lately=lately, **args)

    def test_one_death_at_the_tag_sends_nothing(self):
        for steps in (TODAY, self.AT_THE_TAG):
            crash = self.crashes(trace(steps))
            self.assertEqual((sum(v["n"] for v in crash.values()), er.ad_deaths(crash)), (1, 1), steps)
            self.assertFalse(self.digest(crash))
            self.assertFalse(self.digest(crash, lately=er.AD_DEATHS_LOUD - 1))

    def test_any_other_death_still_sends(self):
        self.assertTrue(self.digest(self.crashes(trace(self.OTHER))))
        self.assertTrue(self.digest(self.crashes(trace(TODAY), trace(self.OTHER, "v2"))), "one of each")
        held = [[1000, "tick"], [9000, "ads:skip died"], [12000, "tick"], [12500, "grid:done"]]
        self.assertTrue(self.digest(self.crashes(trace(held))), "a death with the ads held back is not the ads")
        late = [[1000, "ads:load idle"], [1000 + er.AD_BOOT_MS + 1, "la:mount 1/0"]]
        self.assertTrue(self.digest(self.crashes(trace(late))))

    def test_more_than_usual_still_sends(self):
        two = self.crashes(trace(TODAY), trace(self.AT_THE_TAG, "v2"))
        self.assertEqual(er.ad_deaths(two), er.AD_DEATHS_A_DAY)
        self.assertTrue(self.digest(two), "two in a day: twice from one phone would mean the hold-back failed")
        self.assertTrue(self.digest(self.crashes(trace(TODAY)), lately=er.AD_DEATHS_LOUD))

    def test_everything_else_in_the_digest_is_untouched(self):
        one = self.crashes(trace(TODAY))
        self.assertTrue(self.digest(one, stale=["hc.json"]))
        self.assertTrue(self.digest(one, app={"purchase": {"n": 1}}))
        self.assertFalse(self.digest({}))
        hourly = dict(js={}, new_msgs=set(), app={}, five={}, tracebacks={}, stale=[], crons={}, claims={})
        self.assertFalse(er.worth_emailing(False, crash=one, **hourly), "the hourly run never mailed one death")
        ten = {"x": {"n": 10, "ad_ms": [700] * 10}}
        self.assertTrue(er.worth_emailing(False, crash=ten, **hourly), "a burst is a burst, tag or not")

    def test_the_fortnight_count_reads_only_traces_that_end_at_the_tag(self):
        asked = []
        rows = [trace(TODAY), trace(self.AT_THE_TAG, "v2"), trace(self.OTHER, "v3"),
                trace([[1000, "ads:load idle"], [1000 + er.AD_BOOT_MS + 1, "grid:done"]], "v4"),
                {"event": "crash_trace", "visitor_id": "v5", "created_at": "x", "props": None}, "junk", None,
                # Safari 26.5 loads no ads now: its deaths are answered, and stay out of the count.
                dict(trace(TODAY, "v6"), props=dict(trace(TODAY)["props"], ua=TheLoaderRuns.SAFARI % "26.5.2")),
                dict(trace(TODAY, "v7"), props=dict(trace(TODAY)["props"], ua=TheLoaderRuns.SAFARI % "26.6.1"))]
        seen = []

        def fetch(since, key, event):
            asked.append((since, key, event))
            return rows

        def rules(key, visitor, booted):
            seen.append(visitor)

        now = er.datetime.datetime(2026, 12, 15, 13, 10, tzinfo=er.datetime.timezone.utc)
        self.assertEqual(er.ad_deaths_lately("k", fetch=fetch, now=now, kept_going=rules), 3)
        self.assertEqual(asked, [("2026-12-01T13:10:00Z", "k", "crash_trace")])
        self.assertNotIn("v3", seen, "a trace nowhere near the tag costs no lookup")

    def test_the_digest_and_the_page_mean_the_same_safari(self):
        self.assertIn("risky = /" + er.AD_HELD_UA.pattern.replace("/", "\\/") + "/.test(navigator.userAgent || '')", loader())
        self.assertTrue(er.AD_HELD_UA.search(TheLoaderRuns.SAFARI % "26.5"))
        self.assertFalse(er.AD_HELD_UA.search(TheLoaderRuns.SAFARI % "26.6"))

    def test_a_count_that_cannot_be_read_is_none_and_the_day_is_judged_alone(self):
        def down(since, key, event):
            raise OSError("no route")
        self.assertIsNone(er.ad_deaths_lately("k", fetch=down))
        self.assertFalse(self.digest(self.crashes(trace(TODAY)), lately=None))

    def test_events_can_ask_for_one_kind(self):
        urls = []

        class Reply:
            def __enter__(self): return self
            def __exit__(self, *a): return False
            def read(self): return b"[]"

        def urlopen(req, timeout=0):
            urls.append(req.full_url)
            return Reply()

        real, er.urllib.request.urlopen = er.urllib.request.urlopen, urlopen
        try:
            er.events("2026-12-01T00:00:00Z", "k", "crash_trace")
            er.events("2026-12-01T00:00:00Z", "k")
        finally:
            er.urllib.request.urlopen = real
        self.assertIn("event=eq.crash_trace", urls[0])
        self.assertNotIn("event=", urls[1].split("?", 1)[1].replace("select=event", ""))

    def test_the_email_puts_the_ad_deaths_in_proportion(self):
        crash = self.crashes(trace(TODAY), trace(self.OTHER, "v2"))
        html, text = er.build("last 24 hours", {}, crash, {}, er.Counter(), er.Counter(), {}, set(), ad_lately=3)
        line = "At the ad tag: 3 in the last 14 days, leaving out Safari 26.5, which loads no ads now. " \
               "The page Safari reloads loads none either. This email is sent for 2 in a day or 5 in 14 days."
        self.assertIn("  " + line, text)
        self.assertIn(line + "</p>", html)
        html, text = er.build("last 24 hours", {}, self.crashes(trace(self.OTHER)), {}, er.Counter(), er.Counter(), {}, set(), ad_lately=3)
        self.assertNotIn("At the ad tag", text + html, "no ad death today, no sentence")
        html, text = er.build("last 24 hours", {}, crash, {}, er.Counter(), er.Counter(), {}, set())
        self.assertNotIn("At the ad tag", text + html, "no count, no sentence")

    def test_the_morning_run_counts_once_and_only_on_a_day_with_one(self):
        with open(os.path.join(ROOT, "pipeline", "error_report.py"), encoding="utf-8") as f:
            main = f.read().split("def main():")[1]
        self.assertIn("ad_lately = ad_deaths_lately(service_key()) if a.digest and ad_deaths(crash) else None", main)
        self.assertEqual(main.count("ad_deaths_lately("), 1)


if __name__ == "__main__":
    unittest.main()

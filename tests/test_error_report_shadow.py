"""error_report.crashes: a sub-second shadow page is not a death when its
visitor kept using the site, and still is when they did not."""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import error_report as er  # noqa: E402

NOW = "2026-09-28T15:00:12+00:00"


def trace(vid, steps, booted="2026-09-28T13:49:51.410Z"):
    return {"event": "crash_trace", "visitor_id": vid, "created_at": NOW,
            "props": {"booted": booted, "ua": "iPhone", "steps": [[i, s] for i, s in enumerate(steps)]}}


SHADOW = ["boot", "grid:done", "map-resize 678", "auth INITIAL_SESSION", "adoptHome"]


def test_shadow_page_with_active_visitor_is_dropped():
    out = er.crashes([trace("v1", SHADOW)], key="k", kept_going=lambda *a: True)
    assert not out


def test_quiet_shadow_page_is_dropped():
    # 2026-10-26: signed-in shadow pages die before their first tick whether
    # or not the visitor carries on; one with no later activity is not news.
    out = er.crashes([trace("v1", SHADOW)], key="k", kept_going=lambda *a: False)
    assert not out


def test_three_quiet_shadow_pages_from_one_visitor_report():
    rows = [trace("v1", SHADOW, booted=f"2026-09-28T13:4{i}:51.410Z") for i in range(3)]
    out = er.crashes(rows, key="k", kept_going=lambda *a: False)
    assert out["adoptHome"]["n"] == 3


def test_quiet_death_elsewhere_in_boot_still_reports():
    steps = ["boot", "grid:done", "map-resize 678", "vv-resize 714 la0 ad0 img14 v0"]
    out = er.crashes([trace("v1", steps)], key="k", kept_going=lambda *a: False)
    assert out["vv-resize 714 la0 ad0 img14 v0"]["n"] == 1


def test_unknown_activity_keeps_the_trace():
    out = er.crashes([trace("v1", SHADOW)], key="k", kept_going=lambda *a: None)
    assert out["adoptHome"]["n"] == 1


def test_page_that_lived_past_a_tick_is_never_looked_up():
    calls = []
    steps = ["boot", "tick", "tick", "grid:build 200", "la:mount 1/0"]
    out = er.crashes([trace("v1", steps)], key="k", kept_going=lambda *a: calls.append(a) or True)
    assert out["la:mount 1/0"]["n"] == 1 and not calls


def test_a_page_born_hidden_and_never_shown_is_not_a_death():
    # 2026-10-20 digest: "adoptHome" / "vv-resize ad0" 0.4 s after boot, no tick.
    hidden = ["boot hidden", "grid:done", "auth INITIAL_SESSION", "adoptHome"]
    assert not er.crashes([trace("v1", hidden)], key="k", kept_going=lambda *a: False)


def test_a_page_born_hidden_that_was_then_shown_still_counts():
    shown = ["boot hidden", "vis visible", "tick", "grid:build 200", "la:mount 1/0"]
    assert er.crashes([trace("v1", shown)], key="k", kept_going=lambda *a: False)["la:mount 1/0"]["n"] == 1


def test_a_page_that_ended_hidden_is_not_a_death_whatever_ran_there():
    # 2026-10-22 digest: feeds refreshed in a hidden Chrome tab, then a photo timed out.
    steps = ["boot", "tick", "openDetail", "la:mount 1/0", "vis hidden", "grid:feeds",
             "grid:build 200", "grid:done", "tick", "la:fail:timeout 1"]
    assert not er.crashes([trace("v1", steps)], key="k", kept_going=lambda *a: False)


def test_hidden_then_shown_again_still_counts():
    steps = ["boot", "tick", "vis hidden", "vis visible", "tick", "la:mount 2/1"]
    assert er.crashes([trace("v1", steps)], key="k", kept_going=lambda *a: False)["la:mount 2/1"]["n"] == 1


def test_one_lone_boot_is_not_news_but_a_repeat_is():
    assert not er.crashes([trace("v1", ["boot"])], key="k", kept_going=lambda *a: False)
    out = er.crashes([trace("v1", ["boot"]), trace("v1", ["boot"]), trace("v2", ["boot"])],
                     key="k", kept_going=lambda *a: False)
    assert out["boot"]["n"] == 2 and out["boot"]["people"] == {"v1"}


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"):
            fn(); print("ok", name)


def test_trace_without_boot_stamp_is_history():
    # Pages from before 2026-09-24 carry no "booted"; their report is old news.
    out = er.crashes([trace("v1", ["boot", "grid:done"], booted=None)], key="k", kept_going=lambda *a: False)
    assert not out


def test_plain_text_hides_browser_noise():
    """2026-10-16: the text part listed 62 ad-script "Load failed" rows that
    the HTML part correctly folded into one noise line."""
    import error_report as R
    from collections import Counter
    js = {"Load failed": {"n": 62, "people": {"a"}, "paths": Counter(), "last": "", "noise": True},
          "Real bug": {"n": 2, "people": {"b"}, "paths": Counter(), "last": "", "noise": False}}
    out = R.build("last 24 hours", js, {}, {}, Counter(), Counter(), {}, set())
    text = next(p for p in (out if isinstance(out, (tuple, list)) else [out]) if isinstance(p, str) and "Find A Crib errors —" in p)
    assert "Real bug" in text
    assert "Load failed" not in text
    assert "62 browser-noise" in text


def _censused(steps, sw=390):
    t = trace("v1", steps, booted="2026-09-28T14:59:00Z")
    t["props"]["sw"] = sw
    return t


TAB_GRID = ["boot", "tick", "la:ready 3", "tick",
            "win-resize 383x574", "vv-resize 574 la3 ad12 img26 v0",
            "win-resize 246x390", "vv-resize 390 la3 ad12 img26 v0",
            "win-resize 157x267", "vv-resize 267 la3 ad12 img26 v0",
            "vv-resize 252 la3 ad12 img26 v0"]


def test_page_shrunk_to_a_tab_grid_thumbnail_is_not_a_death():
    # 2026-11-03 digest: the window narrowed 390 -> 157 (Safari's tab grid),
    # then the page was gone. The visitor left; nothing died on them.
    assert not er.crashes([_censused(TAB_GRID)], key="k", kept_going=lambda *a: False)


def test_full_width_resize_death_still_reports():
    steps = ["boot", "tick", "win-resize 390x618", "vv-resize 618 la3 ad11 img26 v0"]
    out = er.crashes([_censused(steps)], key="k", kept_going=lambda *a: False)
    assert out["vv-resize 618 la3 ad11 img26 v0"]["n"] == 1


def test_work_after_the_shrink_still_reports():
    steps = TAB_GRID + ["grid:build 40"]
    out = er.crashes([_censused(steps)], key="k", kept_going=lambda *a: False)
    assert out["grid:build 40"]["n"] == 1


def test_no_screen_width_keeps_the_trace():
    t = trace("v1", TAB_GRID, booted="2026-09-28T14:59:00Z")
    out = er.crashes([t], key="k", kept_going=lambda *a: False)
    assert out["vv-resize 252 la3 ad12 img26 v0"]["n"] == 1


def test_shadow_page_ending_on_a_viewport_resize_is_dropped():
    # 2026-11-08 digest: the signed-in shadow, then Safari's toolbar resized
    # the viewport at 0.4 s; the visitor's real page carried on.
    steps = SHADOW + ["vv-resize 796 la0 ad0 img14 v0"]
    assert not er.crashes([trace("v1", steps)], key="k", kept_going=lambda *a: False)


def test_work_after_adopt_home_still_reports():
    steps = SHADOW + ["vv-resize 796 la0 ad0 img14 v0", "openDetail"]
    out = er.crashes([trace("v1", steps)], key="k", kept_going=lambda *a: False)
    assert out["openDetail"]["n"] == 1


def test_three_resize_shadows_from_one_visitor_report():
    steps = SHADOW + ["vv-resize 796 la0 ad0 img14 v0"]
    rows = [trace("v1", steps, booted=f"2026-09-28T13:4{i}:51.410Z") for i in range(3)]
    out = er.crashes(rows, key="k", kept_going=lambda *a: False)
    assert out["vv-resize 796 la0 ad0 img14 v0"]["n"] == 3


FEED_SHADOW = SHADOW + ["win-resize 430x699", "vv-resize 739 la0 ad0 img14 v0",
                        "grid:feeds", "grid 12", "grid:build 200", "grid:done"]


def test_shadow_page_ending_on_the_boot_feeds_redraw_is_dropped():
    # 2026-11-11 digest: the shadow lived 0.55 s, long enough for the boot
    # feeds to redraw the list once; no tick, the visitor back 45 min later.
    assert not er.crashes([trace("v1", FEED_SHADOW)], key="k", kept_going=lambda *a: False)


def test_work_after_the_boot_feeds_redraw_still_reports():
    out = er.crashes([trace("v1", FEED_SHADOW + ["la:mount 1/1"])], key="k", kept_going=lambda *a: False)
    assert out["la:mount 1/1"]["n"] == 1


def test_three_feed_shadows_from_one_visitor_report():
    rows = [trace("v1", FEED_SHADOW, booted=f"2026-09-28T13:4{i}:51.410Z") for i in range(3)]
    out = er.crashes(rows, key="k", kept_going=lambda *a: False)
    assert out["grid:done"]["n"] == 3


def test_feeds_redraw_without_adopt_home_still_reports():
    steps = ["boot", "grid:done", "grid:feeds", "grid 12", "grid:build 200", "grid:done"]
    out = er.crashes([trace("v1", steps)], key="k", kept_going=lambda *a: False)
    assert out["grid:done"]["n"] == 1


def test_shadow_page_ending_on_a_waiting_feeds_redraw_is_dropped():
    # Since 2026-11-22 a phone with the list sheet shut does not redraw the
    # list when the boot feeds land; the same shadow now ends on grid:later.
    steps = SHADOW + ["win-resize 430x699", "grid:feeds", "grid 12", "grid:later"]
    assert not er.crashes([trace("v1", steps)], key="k", kept_going=lambda *a: False)


def timed(vid, steps, booted="2026-11-25T02:16:10.103Z"):
    """A trace whose steps carry their own clock, as [ms, label] pairs."""
    return {"event": "crash_trace", "visitor_id": vid, "created_at": "2026-11-25T03:43:41+00:00",
            "props": {"booted": booted, "ua": "Android", "steps": [list(s) for s in steps]}}


# 2026-11-25 digest: an Android tab stopped ticking, then heard a sign-in and
# two profile saves from the visitor's other tab, and never ticked again.
ECHO = [(1000, "tick"), (2000, "tick"), (3000, "tick"), (17616, "auth SIGNED_IN"), (17617, "adoptHome"),
        (40415, "auth USER_UPDATED"), (40416, "adoptHome"), (44935, "auth USER_UPDATED"), (44936, "adoptHome")]


def test_a_background_tab_that_only_heard_another_tabs_sign_in_is_not_a_death():
    assert not er.crashes([timed("v1", ECHO)], key="k", kept_going=lambda *a: False)


def test_one_late_auth_echo_is_enough():
    assert not er.crashes([timed("v1", ECHO[:5])], key="k", kept_going=lambda *a: False)


def test_the_echo_rule_survives_the_step_clock_wrapping():
    wrapped = [(9998000, "tick"), (9999000, "tick"), (4000, "auth SIGNED_IN"), (4001, "adoptHome")]
    assert not er.crashes([timed("v1", wrapped)], key="k", kept_going=lambda *a: False)


def test_a_sign_in_on_a_ticking_page_still_reports():
    """The same last steps on a page whose timer was running: it was in front
    of its visitor, so dying there is a death."""
    live = [(1000, "tick"), (2000, "tick"), (2400, "auth SIGNED_IN"), (2401, "adoptHome")]
    out = er.crashes([timed("v1", live)], key="k", kept_going=lambda *a: False)
    assert out["adoptHome"]["n"] == 1


def test_real_work_after_the_ticks_stopped_still_reports():
    """A page that hung for seconds and then built its list was working, not
    asleep in the background; only auth steps are an echo."""
    hung = [(1000, "tick"), (2000, "tick"), (9000, "auth SIGNED_IN"), (9001, "adoptHome"),
            (9100, "grid:build 200"), (9200, "grid:done")]
    out = er.crashes([timed("v1", hung)], key="k", kept_going=lambda *a: False)
    assert out["grid:done"]["n"] == 1
    hung2 = [(1000, "tick"), (2000, "tick"), (9100, "grid:build 200"), (9200, "auth SIGNED_IN"), (9201, "adoptHome")]
    out = er.crashes([timed("v2", hung2)], key="k", kept_going=lambda *a: False)
    assert out["adoptHome"]["n"] == 1


def test_a_trace_with_broken_step_times_is_kept():
    odd = [["x", "tick"], [None, "auth SIGNED_IN"], [None, "adoptHome"]]
    out = er.crashes([timed("v1", odd)], key="k", kept_going=lambda *a: False)
    assert out["adoptHome"]["n"] == 1


def test_share_link_shadow_ending_on_its_sheet_opening_is_dropped():
    # 2026-12-10 digest: a /?rr= tab from the day before, reloaded by Safari at
    # midnight. The list sheet opens as part of that boot; no tick, nobody back
    # for ten hours.
    steps = SHADOW + ["grid:feeds", "grid 12", "grid:later", "sheet-transitionend"]
    assert not er.crashes([trace("v1", steps)], key="k", kept_going=lambda *a: False)
    out = er.crashes([trace("v1", steps + ["openDetail"])], key="k", kept_going=lambda *a: False)
    assert out["openDetail"]["n"] == 1


# ---- a trace cut short by the browser going away (2026-12-10) ----
# The Android page of that digest: booted 12:15:54.862, saved trace ending
# 3.9 s later on setPins, reported by the visitor's next page at 14:54:38.

def _cut(now=True, tsid="s-dead", booted="2026-12-09T12:15:54.862Z"):
    boot_ms = int(er._ts(booted).timestamp() * 1000) % er.TRACE_WRAP_MS
    steps = [[boot_ms + 20, "boot"], [boot_ms + 3100, "tick"], [boot_ms + 3800, "applyFilters "],
             [boot_ms + 3890, "af:collected 47165 all"], [(boot_ms + 3900) % er.TRACE_WRAP_MS, "setPins 47165"]]
    props = {"booted": booted, "ua": "Android", "steps": steps, "sid": "s-reporter", "last": "setPins 47165"}
    if tsid:
        props["tsid"] = tsid
    if now:
        props.update(rboot="2026-12-09T14:54:34.300Z", now="2026-12-09T14:54:38.300Z")
    return {"event": "crash_trace", "visitor_id": "v-android", "created_at": "2026-12-09T14:54:38.401+00:00", "props": props}


def _asked(monkey):
    """Run page_went_on with the network replaced; returns (answer, the query it sent)."""
    import io, json, urllib.parse
    seen = {}

    def fake(req, timeout=0):
        seen.update(urllib.parse.parse_qs(urllib.parse.urlsplit(req.full_url).query))
        return io.BytesIO(json.dumps(monkey["rows"]).encode())
    real = er.urllib.request.urlopen
    er.urllib.request.urlopen = fake
    try:
        return er.page_went_on("k", monkey["row"]), seen
    finally:
        er.urllib.request.urlopen = real


def test_trace_end_is_the_boot_plus_the_last_steps_offset():
    row = _cut()
    end = er._trace_end(row["props"], row["props"]["steps"], er._ts(row["props"]["rboot"]))
    assert end.isoformat().startswith("2026-12-09T12:15:58.762"), end
    # It still holds its boot step, so however late the report comes, the end does not move.
    late = er._trace_end(row["props"], row["props"]["steps"], er._ts("2026-12-09T20:00:00Z"))
    assert late.isoformat().startswith("2026-12-09T12:15:58.762"), late
    # A trace that lost its start (a long visit): of the moments 2.8 h apart, the last before the report.
    tail = row["props"]["steps"][1:]
    late = er._trace_end(row["props"], tail, er._ts("2026-12-09T20:00:00Z"))
    assert late.isoformat().startswith("2026-12-09T17:49:18.762"), late
    assert er._trace_end(row["props"], row["props"]["steps"], er._ts("2026-12-09T12:15:55Z")) is None


def test_the_dead_pages_own_later_event_means_the_trace_was_cut_short():
    got, q = _asked({"row": _cut(), "rows": [{"id": 1}]})
    assert got is True
    assert q["visitor_id"] == ["eq.v-android"] and q["props->>sid"] == ["eq.s-dead"] and q["limit"] == ["1"]
    lo, hi = q["and"][0].strip("()").split(",")
    # From 2.5 s after the last step to the reporting page's boot, moved onto
    # the server's clock (it reads 0.101 s ahead of the phone's here).
    assert lo.startswith("created_at.gt.2026-12-09T12:16:01.363") and hi.startswith("created_at.lt.2026-12-09T14:54:34.401"), (lo, hi)
    assert _asked({"row": _cut(), "rows": []})[0] is False


def test_an_older_trace_is_matched_to_any_sitting_but_the_reporting_one():
    got, q = _asked({"row": _cut(now=False, tsid=None), "rows": [{"id": 1}]})
    assert got is True and q["props->>sid"] == ["neq.s-reporter"]
    lo, hi = q["and"][0].strip("()").split(",")
    assert lo.startswith("created_at.gt.2026-12-09T12:16:01.262") and hi.startswith("created_at.lt.2026-12-09T14:54:34.401"), (lo, hi)


def test_what_cannot_be_told_keeps_the_trace():
    row = _cut()
    assert er.page_went_on(None, row) is None                       # no key: offline
    row["props"]["now"] = "2026-12-09T09:00:00Z"                     # a clock five hours out
    assert er.page_went_on("k", row) is None
    nosid = _cut(now=False, tsid=None); nosid["props"].pop("sid")
    assert er.page_went_on("k", nosid) is None
    # The page was reloaded within the gap: nothing to look for, so no network and it counts.
    quick = _cut(); quick["props"]["rboot"] = "2026-12-09T12:16:00.000Z"; quick["props"]["now"] = "2026-12-09T12:16:04.000Z"
    quick["created_at"] = "2026-12-09T12:16:04.101+00:00"
    assert er.page_went_on("k", quick) is False


def test_crashes_drops_a_cut_short_trace_and_counts_the_rest():
    row = _cut()
    assert not er.crashes([row], key="k", kept_going=lambda *a: False, cut_short=lambda key, r: True)
    out = er.crashes([row], key="k", kept_going=lambda *a: False, cut_short=lambda key, r: False)
    assert out["setPins 47165"]["n"] == 1
    assert er.crashes([row], key="k", kept_going=lambda *a: False, cut_short=lambda key, r: None)["setPins 47165"]["n"] == 1
    # Standing in for one lookup turns the other off too: the tests stay offline.
    def boom(*a, **k):
        raise AssertionError("network in a unit test")
    real = er.urllib.request.urlopen
    er.urllib.request.urlopen = boom
    try:
        assert er.crashes([row], key="k", kept_going=lambda *a: False)["setPins 47165"]["n"] == 1
    finally:
        er.urllib.request.urlopen = real



def test_shadow_page_ending_on_its_own_answer_to_a_resize_is_dropped():
    # 2026-12-11 digest ("map-resize 690"): iPhone Chrome, 0.2 s, no tick, no
    # visit row, the visitor's real page showing ads for an hour afterwards.
    steps = SHADOW + ["vv-resize 606 la0 ad0 img14 v0", "hdr 236", "moveend", "pins 12", "pins:done 33",
                      "grid 12", "grid:same", "map-resize 690"]
    assert not er.crashes([trace("v1", steps)], key="k", kept_going=lambda *a: False)
    rows = [trace("v1", steps, booted=f"2026-09-28T13:4{i}:51.410Z") for i in range(3)]
    assert er.crashes(rows, key="k", kept_going=lambda *a: False)["map-resize 690"]["n"] == 3
    out = er.crashes([trace("v1", steps + ["openDetail"])], key="k", kept_going=lambda *a: False)
    assert out["openDetail"]["n"] == 1


# 2026-12-18 scan ("map-resize 550"): a signed-out iPhone Safari tab that came
# back at 10 PM, ran its boot in 0.16 s and was gone; the visitor's next page
# booted eleven hours later.
UNSEEN = ["boot", "vv-resize 699 la0 ad0 img14 v0", "applyFilters ", "af:collected 47981 all", "setPins 47981",
          "pins 12", "pins:done 27", "af:pins", "grid 12", "grid:build 200", "grid:done", "hdr 189", "moveend",
          "pins 12", "pins:done 27", "grid 12", "grid:same", "map-resize 550"]


def unseen(steps=UNSEEN, booted="2026-12-18T03:11:01.700Z", rboot="2026-12-18T13:49:35.794Z", vid="v1"):
    row = trace(vid, steps, booted=booted)
    row["created_at"] = "2026-12-18T13:49:39+00:00"
    if rboot:
        row["props"]["rboot"] = rboot
    return row


def test_a_signed_out_boot_nobody_came_back_to_is_dropped():
    assert not er.crashes([unseen()], key="k", kept_going=lambda *a: False)


def test_a_boot_death_that_safari_reloaded_at_once_still_reports():
    # A page that dies in front of its visitor is reloaded within seconds.
    out = er.crashes([unseen(rboot="2026-12-18T03:11:08.600Z")], key="k", kept_going=lambda *a: False)
    assert out["map-resize 550"]["n"] == 1
    setpins = ["boot", "applyFilters ", "af:collected 47165 all", "setPins 47165"]     # 2026-12-15, Android
    out = er.crashes([unseen(setpins, rboot="2026-12-18T03:11:08.600Z")], key="k", kept_going=lambda *a: False)
    assert out["setPins 47165"]["n"] == 1


def test_an_unseen_boot_needs_the_reporters_boot_time():
    # Traces from before 2026-12-10 carry no rboot: nothing says how long the gap was.
    assert er.crashes([unseen(rboot=None)], key="k", kept_going=lambda *a: False)["map-resize 550"]["n"] == 1


def test_an_unseen_boot_with_anything_the_visitor_started_still_reports():
    for step in ("openDetail", "la:mount 1/0", "af:frame", "ads:load idle", "trackSearch"):
        out = er.crashes([unseen(UNSEEN + [step])], key="k", kept_going=lambda *a: False)
        assert out[step]["n"] == 1, step


def test_three_unseen_boots_from_one_visitor_report():
    rows = [unseen(booted=f"2026-12-18T03:1{i}:01.700Z") for i in range(3)]
    assert er.crashes(rows, key="k", kept_going=lambda *a: False)["map-resize 550"]["n"] == 3


def test_an_unseen_boot_is_kept_when_the_visitors_activity_cannot_be_read():
    assert er.crashes([unseen()], key="k", kept_going=lambda *a: None)["map-resize 550"]["n"] == 1

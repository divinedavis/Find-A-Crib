#!/usr/bin/env python3
"""The page-side fixes from the 2026-12-10 error digest ("4 page deaths").

Each of these is a few lines in web/index.html that a later tidy-up could
undo without any test noticing, because what they prevent only shows on a
real phone: a list that holds every photo it has scrolled past, an event
thrown away before the events client exists, a trace that cannot say which
sitting wrote it. tests/journeys.py (rerentals_pages) drives the list in a
browser; this pins the wiring."""
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
with open(os.path.join(ROOT, "web", "index.html")) as f:
    SRC = f.read()


def body(name):
    """The text of `function name(...) { ... }` up to the next top-level function."""
    i = SRC.index(f"  function {name}(")
    j = SRC.index("\n  function ", i + 10)
    return SRC[i:j]


class RerentalsList(unittest.TestCase):
    def test_a_phone_gets_the_list_a_page_at_a_time(self):
        self.assertIn("const RR_PHONE = window.matchMedia('(max-width: 900px)').matches;", SRC)
        self.assertRegex(SRC, r"const RR_PAGE = 30;")
        r = body("rrRender")
        self.assertIn("rrUnwatch();", r, "a re-render lets go of the last list's observers")
        self.assertIn("cards.slice(0, RR_PAGE)", r)
        self.assertIn("rrRest = cards.slice(RR_PAGE)", r)
        self.assertNotIn("list.map(f => featuredCardHtml(f, -1)).join('')", r, "never the whole list in one go on a phone")

    def test_no_scroller_means_no_paging_and_no_release(self):
        # A wrong observer root would unload photos the moment they left the screen.
        r = body("rrRender")
        self.assertIn("RR_PHONE && 'IntersectionObserver' in window ? rrScroller() : null", r)
        self.assertIn("if (root && cards.length > RR_PAGE)", r)
        self.assertIn("if (root) rrWatchPhotos(root);", r)

    def test_a_released_photo_keeps_its_address(self):
        w = body("rrWatchPhotos")
        self.assertIn("im.dataset.rrSrc = im.getAttribute('src'); im.removeAttribute('src');", w)
        self.assertIn("im.setAttribute('src', im.dataset.rrSrc); delete im.dataset.rrSrc;", w)
        self.assertIn("im.complete && im.naturalWidth", w, "only a photo that finished loading is given back")

    def test_closing_the_list_drops_its_observers(self):
        self.assertIn("rrModal.hidden = true; rrUnwatch(); rrGrid.innerHTML = '';", SRC)


class EarlyEvents(unittest.TestCase):
    def test_an_event_before_the_client_exists_waits_for_it(self):
        t = body("track")
        self.assertIn("if (!supaClient) { if (trackEarly.length < 20) trackEarly.push([event, props, location.pathname + location.search]); return; }", t)
        self.assertLess(t.index("if (isBot()) return;"), t.index("trackEarly.push"), "a bot's events are never queued")
        made = SRC.index("supaClient = window.supabase.createClient(")
        flush = SRC.index("trackEarly.splice(0).forEach(([event, props, path]) => track(event, props, path));")
        self.assertLess(made, flush)
        self.assertLess(flush - made, 200, "the queue is sent as soon as the client is made")

    def test_the_digest_link_is_read_before_the_client_is_made(self):
        # Which is why its click was lost until the queue existed.
        self.assertLess(SRC.index("track('realtime_upsell_click', { src: p.get('src') || 'link' })"),
                        SRC.index("supaClient = window.supabase.createClient("))


class Trace(unittest.TestCase):
    def test_the_trace_names_its_sitting_and_the_report_carries_its_clock(self):
        self.assertIn("JSON.stringify({ at: TRACE_AT, sid: TRACE_SID, s: TR })", SRC)
        self.assertIn("if (!TRACE_SID) { try { TRACE_SID = sessionId(); } catch (_) {} }", SRC)
        self.assertRegex(SRC, r"tsid: rec\.sid \|\| null, rboot: new Date\(TRACE_AT\)\.toISOString\(\), now: new Date\(\)\.toISOString\(\)")


class PinIndex(unittest.TestCase):
    def test_a_filter_change_lets_go_of_the_last_index_first(self):
        s = body("setPins")
        self.assertRegex(s, r"sc = null;[^\n]*\n\s*sc = recs\.length \? buildIndex\(recs\) : null;")

    def test_point_objects_are_made_once_per_building(self):
        self.assertIn("const FEATURES = new WeakMap();", SRC)
        self.assertRegex(SRC, r"let f = FEATURES\.get\(rec\);\s*if \(!f\) \{ f = \{ type: 'Feature'")


if __name__ == "__main__":
    unittest.main()

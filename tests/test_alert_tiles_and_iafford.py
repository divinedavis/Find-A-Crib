#!/usr/bin/env python3
"""An alert's address opens the listing in the app (owner, 2026-12-03: "When
I touch on a listing it doesn't open the exact listing in the app").

Two causes: the alert went out ~10 minutes after the 1:45 AM sweep, while the
tiles pass that adds the listing ran another 20+ minutes; and iAfford's DOM
pass missed 2337 Bedford Ave, so its tile never existed."""
import datetime
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "pipeline"))
sys.path.insert(0, ROOT)
import lottery_alerts as la  # noqa: E402
import rerental_feeds as rf  # noqa: E402

NOW = datetime.datetime(2026, 12, 3, 7, 0, tzinfo=datetime.timezone.utc)


def item(agent, text, url, key):
    return {"id": f"rr:{agent}|{key}", "kind": "rerental", "agent": agent, "text": text, "url": url}


class HoldForTiles(unittest.TestCase):
    feed = [{"agent": "Reside New York LLC", "key": "237 ralph 3a", "seen_at": "2026-12-03T06:53:00+00:00"},
            {"agent": "iAfford NY", "key": "2337 bedford 5f", "seen_at": "2026-12-03T04:30:00+00:00"},
            {"agent": "MNS", "key": "65 dupont 202", "seen_at": "2026-12-03T06:55:00+00:00"}]
    items = [item("Reside New York LLC", "237 Ralph Ave Apartment – Unit 3A", "https://residenewyork.com/property/237-ralph/", "237 ralph 3a"),
             item("iAfford NY", "2337 Bedford Avenue Unit 5F 1226", "https://iaffordny.com/re-rentals", "2337 bedford 5f"),
             item("MNS", "65 Dupont ST 202", "https://www.mns.com/details/240777", "65 dupont 202")]

    def test_waits_until_its_listing_is_in_the_app(self):
        featured = [{"address": "65 Dupont St, Brooklyn, NY 11222", "href": "https://www.mns.com/details/240777/"}]
        out = la.hold_for_tiles(self.items, self.feed, featured, now=NOW)
        ids = [i["id"] for i in out]
        self.assertIn("rr:MNS|65 dupont 202", ids, "its tile is there: sent")
        self.assertNotIn("rr:Reside New York LLC|237 ralph 3a", ids, "seen 7 minutes ago, no tile yet: held")
        self.assertIn("rr:iAfford NY|2337 bedford 5f", ids, "held 2.5 hours: sent anyway, never lost")

    def test_matched_by_street_when_the_links_differ(self):
        featured = [{"address": "237 Ralph Ave, Brooklyn, NY 11233", "href": "https://residenewyork.com/property/other/"}]
        out = la.hold_for_tiles(self.items[:1], self.feed, featured, now=NOW)
        self.assertEqual(len(out), 1)

    def test_no_seen_time_is_not_held(self):
        out = la.hold_for_tiles([item("X", "1 Main St", "https://x.test/", "1 main")], [], [], now=NOW)
        self.assertEqual(len(out), 1)

    def test_the_morning_run_refreshes_new_agents_first(self):
        sh = open(os.path.join(ROOT, "pipeline", "rerental_daily.sh")).read()
        loop = sh.index("done < rerental_new_agents.txt")
        self.assertLess(loop, sh.index('if [ "${RERENTAL_FEATURED:-1}" = 0 ]; then'), "every run, not only intraday")
        self.assertLess(loop, sh.index("pipeline/featured_rerentals.py --apply --out"), "before the full pass")


class DetailsRightAfter(unittest.TestCase):
    def test_new_listings_get_their_details_in_the_same_run(self):
        sh = open(os.path.join(ROOT, "pipeline", "rerental_daily.sh")).read()
        tiles = sh.index("done < rerental_new_agents.txt")
        details = sh.index('pipeline/flyer_reader.py --docroot "$GROWTH_DOCROOT" --limit 10')
        self.assertLess(tiles, details, "after the new agents' tiles")
        self.assertLess(details, sh.index('if [ "${RERENTAL_FEATURED:-1}" = 0 ]; then'), "every run, intraday too")
        cron = open(os.path.join(ROOT, "deploy", "cron-rentmap-rerentals")).read()
        self.assertEqual(cron.count("fac-run typesafe,supabase,anthropic --"), 2, "both cron lines carry the reader's key")


class IaffordFeed(unittest.TestCase):
    rows = [{"id": "2156930", "address": "2337 BEDFORD AVENUE, BROOKLYN, NY 11226", "borough_title": "Brooklyn",
             "rent_min": "2125.64", "rent_max": "2125.64", "bedrooms_min": 1, "bedrooms_max": 1, "units": 1,
             "title": "2337 Bedford Avenue Unit 5F 1226", "image": "https://a806-housingconnectapi.nyc.gov/x.png"},
            {"id": "4394771", "address": "2510 Bedford Avenue, Brooklyn, NY 11226 ", "borough_title": "Brooklyn",
             "rent_min": "2500", "rent_max": "3000", "bedrooms_min": 1, "bedrooms_max": 2, "units": 3, "title": "x"},
            {"id": "2278330", "address": "1420 stebbins avenue bronx ny 10459", "borough_title": "Bronx",
             "rent_min": "4061", "rent_max": "4061", "bedrooms_min": 3, "bedrooms_max": 3, "units": 2, "title": "y"},
            {"id": "", "address": "no id", "rent_min": "1"}]

    def test_every_listing_with_its_own_link_rent_and_size(self):
        recs = rf.iafford_records(self.rows, "iAfford NY", "https://iaffordny.com/re-rentals")
        self.assertEqual(len(recs), 3, "a row with no id is skipped")
        b = recs[0]
        self.assertEqual((b["href"], b["href_kind"]), ("https://iaffordny.com/re-rentals/2156930", "listing"))
        self.assertEqual((b["money_kind"], b["money_low"], b["beds"], b["units"], b["borough"]), ("rent", 2126, "1", 1, "Brooklyn"))
        self.assertEqual((recs[1]["money_low"], recs[1]["money_high"], recs[1]["beds"]), (2500, 3000, "1-2"))
        self.assertTrue(recs[2]["address"].startswith("1420 Stebbins Avenue, Bronx, NY 10459"), recs[2]["address"])

    def test_tiles_only_the_alert_check_still_reads_the_page(self):
        import json
        pages = json.load(open(os.path.join(ROOT, "data", "rerental_pages.json")))["pages"]
        self.assertEqual(pages["iAfford NY"].get("tiles_feed"), "iafford")
        self.assertNotIn("feed", pages["iAfford NY"], "a 'feed' key would re-key the alert check")


if __name__ == "__main__":
    unittest.main()

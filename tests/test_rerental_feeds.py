#!/usr/bin/env python3
"""Unit tests for the JSON re-rental sources (rerental_feeds.py) and the
rerental_daily / featured_rerentals changes that carry them. No network: HDC
responses come from tests/fixtures/hdc_re_rentals.json (trimmed real rows plus
two marked synthetic ones).

    python3 tests/test_rerental_feeds.py
"""
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
import featured_rerentals as fr  # noqa: E402
import rerental_daily as rd  # noqa: E402
import rerental_feeds as F  # noqa: E402

FIXTURE = json.loads((ROOT / "tests" / "fixtures" / "hdc_re_rentals.json").read_text())
AGENT = "NYC Housing Development Corporation (HDC)"


def fake_fetch(url):
    page = int(url.rsplit("=", 1)[1])
    return FIXTURE[f"page{page}"]


def records():
    return F.hdc_records(F.hdc_fetch(fetch=fake_fetch), AGENT)


class HdcFetch(unittest.TestCase):
    def test_follows_page_count(self):
        seen = []
        rows = F.hdc_fetch(fetch=lambda u: (seen.append(u), fake_fetch(u))[1])
        self.assertEqual(len(seen), 2)
        self.assertEqual(len(rows), 7)

    def test_page_count_is_bounded(self):
        runaway = {"json": [], "pagination": {"page-count": 500}}
        calls = []
        F.hdc_fetch(max_pages=3, fetch=lambda u: (calls.append(u), runaway)[1])
        self.assertEqual(len(calls), 3)

    def test_bad_shape_is_a_feed_error(self):
        with self.assertRaises(F.FeedError):
            F.hdc_fetch(fetch=lambda u: {"error": "maintenance"})


class HdcRecords(unittest.TestCase):
    def setUp(self):
        self.recs = records()
        self.by_key = {r["_key"]: r for r in self.recs}

    def test_rows_without_an_id_are_dropped(self):
        self.assertEqual(len(self.recs), 6)
        self.assertNotIn("SYNTHETIC NO ID", [r["title"] for r in self.recs])

    def test_rent_range_is_rent_with_cents_rounded(self):
        # Rounded since 2026-12-01, as the unit tables are (flyer_reader
        # whole_dollars): "$2,188.83" was $2,188 on a tile, $2,189 in its table.
        r = self.by_key["hdc 8767"]                       # "$1,614.52 - $2,085.19"
        self.assertEqual((r["money_kind"], r["money_low"], r["money_high"]), ("rent", 1615, 2085))
        single = self.by_key["hdc 8779"]                  # "$2,214.04"
        self.assertEqual((single["money_low"], single["money_high"]), (2214, 2214))

    def test_no_rent_is_no_price_not_a_guess(self):
        r = self.by_key["hdc 9001"]
        self.assertIsNone(r["money_kind"])
        self.assertIsNone(r["money_low"])

    def test_a_figure_that_cannot_be_a_rent_is_not_printed(self):
        row = dict(FIXTURE["page1"]["json"][0], nid="9100", rent_range="$154")
        (r,) = F.hdc_records([row], AGENT)
        self.assertIsNone(r["money_kind"])
        row = dict(row, rent_range="$98,366 - $176,410")  # an income band, never rent
        (r,) = F.hdc_records([row], AGENT)
        self.assertEqual(r["money_kind"], "income")

    def test_a_range_keeps_its_low_end(self):
        # Bronx Commons, 2026-12-07: "$372 - $3,760" published as "$3,760".
        row = dict(FIXTURE["page1"]["json"][0], nid="9101", rent_range="$372 - $3,760")
        (r,) = F.hdc_records([row], AGENT)
        self.assertEqual((r["money_kind"], r["money_low"], r["money_high"]), ("rent", 372, 3760))
        row = dict(row, rent_range="$154 - $3,760")       # too low even for a range's bottom
        (r,) = F.hdc_records([row], AGENT)
        self.assertEqual((r["money_low"], r["money_high"]), (3760, 3760))

    def test_borough_names_match_the_rest_of_the_feed(self):
        self.assertEqual(self.by_key["hdc 8767"]["borough"], "Bronx")   # "The Bronx"
        self.assertEqual(self.by_key["hdc 9001"]["borough"], "Staten Island")

    def test_shouting_is_tidied_and_mixed_case_left_alone(self):
        r = self.by_key["hdc 8763"]
        self.assertEqual(r["title"], "Nehemiah Spring Creek 4B-2")
        self.assertTrue(r["address"].startswith("1115, 1117 & 1123 Ashford Street, 516 Schroeders Ave"))
        self.assertIn("NY 11239", r["address"])
        self.assertNotIn("*", r["address"])
        self.assertEqual(self.by_key["hdc 8779"]["title"], "Nehemiah Spring Creek 4B1")
        self.assertEqual(F.tidy_case("OCEANHILL II"), "Oceanhill II")
        self.assertEqual(F.tidy_case("126-43 39TH AVENUE"), "126-43 39th Avenue")

    def test_beds_only_when_there_is_one_size(self):
        self.assertEqual(self.by_key["hdc 8779"]["beds"], "2")
        self.assertIsNone(self.by_key["hdc 8777"]["beds"])       # 1-, 2-bed and studio
        self.assertEqual(self.by_key["hdc 9001"]["beds"], "studio")

    def test_link_is_the_flyer_or_the_board_and_says_so(self):
        # 2026-10-01: each development's own flyer is the listing; the board
        # only when a row has no flyer (9001 is synthetic, without one).
        for r in self.recs:
            self.assertEqual(r["agent_page"], F.HDC_PAGE)
            if r["_key"] == "hdc 9001":
                self.assertEqual((r["href"], r["href_kind"]), (F.HDC_PAGE, "agent_page"))
            else:
                self.assertTrue(r["href"].startswith(F.HDC_HOST + "/sites/") and r["href"].endswith(".pdf"), r["href"])
                self.assertEqual(r["href_kind"], "flyer")

    def test_flyer_only_from_hdc(self):
        self.assertIsNone(F.hdc_flyer({"pdf": "https://evil.example/x.pdf"}))
        self.assertIsNone(F.hdc_flyer({"pdf": "/sites/default/files/x.docx"}))
        self.assertIsNone(F.hdc_flyer({"pdf": None}))
        self.assertEqual(F.hdc_flyer({"pdf": "/sites/a%20b.pdf"}), F.HDC_HOST + "/sites/a%20b.pdf")

    def test_photo_only_from_hdc(self):
        self.assertTrue(self.by_key["hdc 8779"]["image_src"].startswith("https://www.nychdc.com/"))
        self.assertIsNone(self.by_key["hdc 9001"]["image_src"])  # points off-site

    def test_zip_and_missing_zip(self):
        self.assertEqual(self.by_key["hdc 8779"]["zip"], "11239")
        self.assertIsNone(self.by_key["hdc 8619"]["zip"])        # "Hunter's Point South"

    def test_record_shape_matches_featured_json(self):
        published = {"agent", "agent_page", "title", "address", "borough", "zip", "money_kind",
                     "money_low", "money_high", "income_1p_max", "units", "beds", "href",
                     "href_kind", "image_src"}
        for r in self.recs:
            self.assertEqual({k for k in r if not k.startswith("_")}, published)
            for k in ("money_low", "money_high", "units"):
                self.assertTrue(r[k] is None or isinstance(r[k], int), k)
            self.assertTrue(r["beds"] is None or isinstance(r["beds"], str))

    def test_records_pass_the_featured_noise_filter(self):
        kept = [r for r in self.recs if fr.is_real_listing(r, fr.office_addresses())]
        self.assertEqual(len(kept), 6)

    def test_markup_is_flattened(self):
        self.assertEqual(F.text("<p>A &amp; B</p>\r\n<br />"), "A &amp; B")
        self.assertEqual(F.text("x" * 500, 10), "x" * 10)


class DailyItems(unittest.TestCase):
    def test_items_carry_borough_rent_and_a_geocodable_address(self):
        items = {i["key"]: i for i in F.daily_items(records())}
        it = items["hdc 8763"]
        self.assertEqual(it["label"], "Nehemiah Spring Creek 4B-2 — 1115, 1117 & 1123 Ashford Street")
        self.assertEqual(it["geo"], "1123 Ashford Street")
        self.assertEqual((it["boro"], it["rent_low"]), ("Brooklyn", 803))
        self.assertIsNone(items["hdc 9001"]["rent_low"])
        self.assertTrue(items["hdc 8779"]["url"].endswith(".pdf"))   # the alert opens the flyer
        self.assertEqual(items["hdc 9001"]["url"], F.HDC_PAGE)     # no flyer: the board

    def test_first_address(self):
        self.assertEqual(F.first_address("500 Vandalia Ave, East New York, NY 11239"),
                         ("500 Vandalia Ave", "500 Vandalia Ave"))

    def test_duplicates_collapse(self):
        recs = records()
        self.assertEqual(len(F.daily_items(recs + recs)), len(recs))


class FeedRecords(unittest.TestCase):
    META = {"url": F.HDC_PAGE, "feed": "hdc"}

    def test_a_dead_feed_is_an_error_not_an_exception(self):
        def down():
            raise F.FeedError("HTTP 503")
        with mock.patch.dict(F.FEEDS, {"hdc": {"fetch": down, "records": F.hdc_records}}):
            self.assertEqual(F.feed_records(AGENT, self.META), ([], "HTTP 503"))

    def test_a_parser_bug_is_contained(self):
        def boom(rows, agent, url):
            raise KeyError("x")
        with mock.patch.dict(F.FEEDS, {"hdc": {"fetch": lambda: [], "records": boom}}):
            recs, err = F.feed_records(AGENT, self.META)
        self.assertEqual(recs, [])
        self.assertIn("KeyError", err)

    def test_unknown_feed(self):
        self.assertEqual(F.feed_records("x", {"url": "u", "feed": "nope"})[0], [])

    def test_daily_sweep_reports_a_dead_feed_per_source(self):
        with mock.patch.object(F, "feed_records", return_value=([], "HTTP 503")):
            out = rd.sweep({AGENT: self.META})
        self.assertEqual(out[AGENT]["error"], "HTTP 503")
        self.assertEqual(out[AGENT]["items"], [])

    def test_fetch_json_rejects_non_json_and_oversize(self):
        class Resp:
            def __init__(self, body): self.body = body
            def read(self, n): return self.body[:n]
            def __enter__(self): return self
            def __exit__(self, *a): return False
        with mock.patch("urllib.request.urlopen", return_value=Resp(b"<html>")):
            with self.assertRaises(F.FeedError):
                F.fetch_json("https://www.nychdc.com/api/re-rentals")
        with mock.patch("urllib.request.urlopen", return_value=Resp(b"[" + b" " * (F.MAX_BYTES + 5))):
            with self.assertRaises(F.FeedError):
                F.fetch_json("https://www.nychdc.com/api/re-rentals")


class DailyChanges(unittest.TestCase):
    def test_neighbourhood_after_a_dash_is_the_same_building(self):
        self.assertEqual(rd.key_of("1182 Ogden Ave - Highbridge, Bronx"),
                         rd.key_of("1182 Ogden Ave, Bronx, NY 10452"))
        # a dash followed by a number is address, not neighbourhood
        self.assertNotEqual(rd.key_of("55 Water St – Unit 12B"), rd.key_of("55 Water St"))

    def test_named_building_lines_are_listings(self):
        text = ("MODERATE INCOME VACANCY TO BE FILLED\n"
                "The Westport at 500 W. 56th Street, New York, NY 10019\n"
                "Applications are accepted at 553 W. 30th Street on a first come basis for everyone\n")
        items, _ = rd.listings_from(text, False)
        self.assertEqual([i["key"] for i in items], ["500 west 56"])
        self.assertEqual(items[0]["geo"], "500 W. 56th Street, New York, NY 10019")
        self.assertTrue(items[0]["label"].startswith("The Westport at"))

    def test_extra_office_addresses_are_skipped(self):
        text = "1182 Ogden Ave, Bronx, NY 10452\n2817 23RD AVENUE, ASTORIA, NY 11105\n"
        items, _ = rd.listings_from(text, False, ["28-15 23rd Avenue", "2817 23rd Avenue"])
        self.assertEqual([i["label"][:4] for i in items], ["1182"])

    def test_diff_keeps_feed_fields_and_record_new_uses_them(self):
        items = F.daily_items(records())
        results = {AGENT: {"url": F.HDC_PAGE, "error": None, "items": items,
                           "stated": 0, "waitlist": False}}
        deltas = rd.diff({AGENT: ["hdc 8779"]}, results)
        new = {i["key"]: i for i in deltas[AGENT]["new"]}
        self.assertEqual(new["hdc 8767"]["boro"], "Bronx")
        with tempfile.TemporaryDirectory() as d, \
                mock.patch.object(rd, "NEW_FEED", os.path.join(d, "new.json")), \
                mock.patch.object(rd, "PLACES", os.path.join(d, "places.json")), \
                mock.patch.object(rd, "NEW_AGENTS", os.path.join(d, "agents.txt")), \
                mock.patch.object(rd, "place_of", return_value={"hood": "Concourse", "boro": "Bronx"}) as po, \
                mock.patch.object(rd, "featured_money", return_value={}):
            rd.record_new(deltas, results, "2026-09-29")
            with open(os.path.join(d, "new.json")) as f:
                feed = json.load(f)["items"]
        row = {i["key"]: i for i in feed}["hdc 8767"]
        self.assertEqual((row["boro"], row["hood"], row["rent_low"]), ("Bronx", "Concourse", 1615))
        self.assertIn("River%20Crest", row["url"])          # the development's flyer, not the board
        # the geocoder was asked about the street, not "River Crest Apartments — ..."
        self.assertIn("1164 River Avenue", [c.args[0] for c in po.call_args_list])
        self.assertEqual(len(feed), 5)          # 8779 was already on the board


PROG_DIR = ROOT / "tests" / "fixtures" / "progressive"
PROG = "Progressive Management of NY"


def prog_fetch(url):
    """Serve the trimmed real pages (2026-11-11) by URL; anything else is a bug."""
    if url == F.PROG_PAGE:
        return (PROG_DIR / "vacant-apartments.html").read_text()
    slug = url[len(F.PROG_HOST) + 1:]
    return (PROG_DIR / f"{slug}.html").read_text()


class ProgressiveFeed(unittest.TestCase):
    def setUp(self):
        self.rows = F.progressive_fetch(fetch=prog_fetch)
        self.recs = F.progressive_records(self.rows, PROG)
        self.by_key = {r["_key"]: r for r in self.recs}

    def test_follows_every_lightbox_on_the_index(self):
        self.assertEqual([s for s, _ in self.rows],
                         ["hewitt-westchester-lp", "bay-street-senior-housing", "adee-lester",
                          "archer-merrick", "grant-forbell-llc"])

    def test_a_building_that_claims_no_vacancy_is_not_a_listing(self):
        # Grant Forbell's page describes the building and says nothing is open
        self.assertNotIn("progressive grant-forbell-llc", self.by_key)
        self.assertEqual(len(self.recs), 4)

    def test_addresses_from_a_line_a_name_run_on_and_prose(self):
        got = {k.split(" ", 1)[1]: r["address"] for k, r in self.by_key.items()}
        self.assertEqual(got["adee-lester"], "3035 White Plains Road, Bronx, NY 10467")
        self.assertEqual(got["archer-merrick"], "92-61 165TH Street, Jamaica, NY 11433")
        self.assertEqual(got["bay-street-senior-housing"], "533-539 Bay St")   # first copy only
        self.assertEqual(got["hewitt-westchester-lp"], "886 Westchester Avenue")  # from the prose

    def test_borough_units_beds_and_link(self):
        h = self.by_key["progressive hewitt-westchester-lp"]
        self.assertEqual((h["borough"], h["units"], h["beds"]), ("Bronx", 1, "2"))
        self.assertEqual(h["href"], F.PROG_HOST + "/hewitt-westchester-lp")
        self.assertEqual(h["href_kind"], "listing")
        a = self.by_key["progressive archer-merrick"]
        self.assertEqual((a["borough"], a["units"], a["beds"]), ("Queens", None, "2"))
        self.assertIn("2-bedroom apartments to fill vacant units", a["_card"][-1])  # joined lines
        b = self.by_key["progressive bay-street-senior-housing"]
        self.assertEqual((b["borough"], b["beds"]), ("Staten Island", "1"))

    def test_title_is_unescaped(self):
        self.assertEqual(self.by_key["progressive adee-lester"]["title"], "Adee & Lester")

    def test_minimum_income_is_never_printed_as_money(self):
        # Bay Street's "$50,062" is a minimum income, not a rent or an income limit
        self.assertTrue(all(r["money_kind"] is None for r in self.recs))

    def test_daily_items_carry_borough_and_link(self):
        items = {i["key"]: i for i in F.daily_items(self.recs)}
        self.assertEqual(items["progressive adee-lester"]["boro"], "Bronx")
        self.assertEqual(items["progressive adee-lester"]["geo"], "3035 White Plains Road")
        self.assertIsNone(items["progressive adee-lester"]["rent_low"])

    def test_empty_index_is_a_feed_error(self):
        with self.assertRaises(F.FeedError):
            F.progressive_fetch(fetch=lambda u: "<main>Nothing here</main>")

    def test_building_count_is_bounded(self):
        calls = []
        index = "".join(f'<a href="#lightbox_b{i}">x</a>' for i in range(50))
        F.progressive_fetch(fetch=lambda u: (calls.append(u), index)[1], max_pages=3)
        self.assertEqual(len(calls), 4)                 # the index + 3 buildings

    def test_registered_as_a_feed(self):
        pages = json.loads((ROOT / "data" / "rerental_pages.json").read_text())["pages"]
        self.assertEqual(pages[PROG]["feed"], "progressive")
        self.assertIn("progressive", F.FEEDS)
        # and not in the market-rate list too, where it would be counted twice
        owner = json.loads((ROOT / "data" / "owner_vacancy_pages.json").read_text())["pages"]
        self.assertTrue(owner[PROG].get("skip"))


class FeaturedChanges(unittest.TestCase):
    def test_a_zip_on_the_line_above_unit_is_not_a_unit_count(self):
        self.assertIsNone(fr.UNITS.search("Bronx, NY 10452 \nUnit Photos - Apt 6D"))
        self.assertEqual(fr.UNITS.search("3 units available").group(1), "3")


if __name__ == "__main__":
    unittest.main()

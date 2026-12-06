"""share_page.py: a shared listing's page and its link preview (2026-12-06)."""
import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "pipeline"))
import share_page as sp  # noqa: E402


class SharePage(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        def w(name, obj):
            with open(os.path.join(self.dir, name), "w") as f:
                json.dump(obj, f)
        w("housing_connect.json", {"lotteries": [{"id": 6978, "name": "89 Dekalb Avenue Apartments", "borough": "Brooklyn",
            "neighborhood": "Fort Greene", "rent_low": 2310, "closes": "2026-12-08",
            "image": "https://findacrib.com/photos/hc/abc.jpg", "href": "https://housingconnect.nyc.gov/PublicWeb/details/6978"}]})
        w("vouchers.json", {"listings": [{"id": "1040663-2D", "address": "1103 Hoe Ave", "unit": "2D", "borough": "Bx",
            "rent_low": 2743, "rent_high": 2743, "photos": ["https://photouploader.affordablehousing.com/p/1.jpg"],
            "url": "https://www.affordablehousing.com/x", "stabilized": False}]})
        self.href = "https://iaffordny.com/re-rentals/2170103"
        w("featured.json", {"listings": [{"address": "183 Covert St, Brooklyn, NY 11207", "borough": "Brooklyn", "agent": "iAfford NY",
            "href": self.href, "image": "/featured/img/1ab.jpg", "money_kind": "rent", "money_low": 2175, "money_high": 2175}]})

    def test_a_voucher_previews_with_its_photo_and_rent(self):
        item = sp.find("v", sp.rr_key("1040663-2D"), self.dir)
        self.assertIsNotNone(item, "a voucher is found by its id's key")
        page = sp.render(item, "https://findacrib.com/s/v/x")
        self.assertIn('<meta property="og:image" content="https://photouploader.affordablehousing.com/p/1.jpg">', page)
        self.assertIn('<meta property="og:title" content="1103 Hoe Ave · $2,743/mo · Apt 2D · Bronx">', page)
        self.assertIn("app-id=6807549249", page)

    def test_a_lottery_and_a_rerental(self):
        lot = sp.find("l", "6978", self.dir)
        self.assertEqual(lot["image"], "https://findacrib.com/photos/hc/abc.jpg")
        self.assertIn("From $2,310/mo", lot["line"])
        rr = sp.find("r", sp.rr_key(self.href), self.dir)
        self.assertEqual(rr["title"], "183 Covert St")
        self.assertEqual(rr["image"], "https://findacrib.com/featured/img/1ab.jpg", "a site-relative photo is made absolute")
        self.assertTrue(rr["web"].startswith("https://findacrib.com/?rr="))

    def test_no_photo_falls_back_and_text_is_escaped(self):
        item = {"title": '<script>x</script>', "line": None, "kind": "Re-rental", "detail": "a \"b\"", "image": None,
                "source": "javascript:alert(1)", "source_label": "Apply", "web": None}
        page = sp.render(item, "https://findacrib.com/s/r/abc")
        self.assertIn(sp.FALLBACK_IMAGE, page)
        self.assertNotIn("<script>x", page)
        self.assertNotIn("javascript:", page, "only http(s) links become buttons")

    def test_bad_or_missing_keys(self):
        self.assertIsNone(sp.find("v", "../etc/passwd", self.dir))
        self.assertIsNone(sp.find("x", "1", self.dir))
        self.assertIsNone(sp.find("l", "1", self.dir))

    def test_rr_key_matches_the_app(self):
        # DeepLink.shareKey in the app: SHA-1 hex, first 12.
        self.assertEqual(sp.rr_key("https://example.com/a"), "c4ed1c218d14")


class ShareRouteIsPublic(unittest.TestCase):
    def test_no_key_needed(self):
        # Messages fetches the preview with no API key: /s/ must skip the gate
        # (the first deploy answered 401, 2026-12-06).
        src = open(os.path.join(os.path.dirname(__file__), "..", "api", "api_server.py")).read()
        self.assertIn('request.path.startswith("/s/")', src)
        self.assertIn('@app.route("/s/<kind>/<key>")', src)


if __name__ == "__main__":
    unittest.main()

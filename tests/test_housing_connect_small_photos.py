#!/usr/bin/env python3
"""Phone-sized copies of Housing Connect photos (owner, 2026-11-29: "these
images take a while to load"): shrunk once on the droplet, the feed points
at them, the city's URL stays when anything fails."""
import io
import os
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "pipeline"))
import housing_connect as hc  # noqa: E402
from PIL import Image  # noqa: E402

CITY = "https://a806-housingconnectapi.nyc.gov/MailTemplates/photos/"


def big_png():
    b = io.BytesIO()
    Image.new("RGBA", (3792, 2727), (120, 160, 200, 255)).save(b, "PNG")
    return b.getvalue()


class Small(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp()
        self.calls = []
        png = big_png()

        def fetch(u):
            self.calls.append(u)
            if "broken" in u:
                raise OSError("down")
            return png
        self.fetch = fetch

    def test_shrinks_to_1280_jpeg_and_points_the_feed_there(self):
        out = [{"image": CITY + "1.png", "images": [CITY + "1.png", CITY + "2.png"]}]
        ok, back = hc.shrink_photos(out, self.root, self.fetch)
        self.assertEqual((ok, back), (3, 0))
        self.assertTrue(out[0]["image"].startswith(hc.SMALL_URL))
        self.assertEqual(out[0]["images"][0], out[0]["image"])
        f = os.path.join(self.root, hc.SMALL_DIR, out[0]["image"].rsplit("/", 1)[1])
        im = Image.open(f)
        self.assertEqual((im.format, max(im.size)), ("JPEG", 1280))
        self.assertLess(os.path.getsize(f), 300_000)

    def test_each_photo_is_fetched_once(self):
        out = [{"image": CITY + "1.png", "images": [CITY + "1.png"]}]
        hc.shrink_photos(out, self.root, self.fetch)
        hc.shrink_photos([{"image": CITY + "1.png"}], self.root, self.fetch)
        self.assertEqual(self.calls, [CITY + "1.png"])

    def test_failure_keeps_the_city_url(self):
        out = [{"image": CITY + "broken.png"}]
        self.assertEqual(hc.shrink_photos(out, self.root, self.fetch), (0, 1))
        self.assertEqual(out[0]["image"], CITY + "broken.png")

    def test_foreign_urls_are_never_fetched(self):
        out = [{"image": "https://evil.example/x.png"}]
        hc.shrink_photos(out, self.root, self.fetch)
        self.assertEqual((self.calls, out[0]["image"]), ([], "https://evil.example/x.png"))

    def test_closed_lotteries_copies_are_deleted(self):
        hc.shrink_photos([{"image": CITY + "old.png"}], self.root, self.fetch)
        hc.shrink_photos([{"image": CITY + "new.png"}], self.root, self.fetch)
        self.assertEqual(os.listdir(os.path.join(self.root, hc.SMALL_DIR)), [hc.small_name(CITY + "new.png")])


if __name__ == "__main__":
    unittest.main()

"""The app's Vouchers tab (owner, 2026-12-03: "remove nj and add voucher
listings"): every NYC listing marked as accepting Section 8, from the same
daily affordablehousing.com scan."""
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "pipeline"))
import scrape_affordablehousing as s  # noqa: E402

ROW = {"CommunityId": 1099161, "AddressLine1": "1089 Dumont Ave", "AddressLine2": "1C", "Zip": "11208",
       "Latitude": 40.66, "Longitude": -73.87, "MinAskingRent": 3600.0, "MaxAskingRent": 3600.0,
       "MinBedroomCount": 3, "MaxBedroomCount": 3, "MinFullBathCount": 1, "ShowSection8Badge": True,
       "IsRoomForRent": False, "Title": "Nice Big 3 Bedroom Apartment",
       "AllPhotos": ["https://photouploader.affordablehousing.com/a.jpg", "http://insecure/b.jpg"],
       "SeoFriendlyRentalUrl": "/brooklyn-ny/1089-dumont-ave-1099161/"}


class VoucherRecord(unittest.TestCase):
    def test_a_listing(self):
        r = s.voucher_record(dict(ROW), "Bk", None)
        self.assertEqual((r["address"], r["unit"], r["borough"], r["rent_low"], r["beds_min"], r["baths"]),
                         ("1089 Dumont Ave", "1C", "Bk", 3600, 3, 1))
        self.assertEqual(r["url"], "https://www.affordablehousing.com/brooklyn-ny/1089-dumont-ave-1099161/")
        self.assertEqual(r["photos"], ["https://photouploader.affordablehousing.com/a.jpg"], "https photos only")
        self.assertFalse(r["stabilized"])
        self.assertTrue(s.voucher_record(dict(ROW), "Bk", "3012345678")["stabilized"])
        self.assertEqual(s.voucher_record(dict(ROW), "Bk", "3012345678")["bbl"], "3012345678", "the app opens the building's record")
        self.assertIsNone(r["bbl"])

    def test_only_voucher_rentals_with_a_rent_and_link(self):
        self.assertIsNone(s.voucher_record(dict(ROW, ShowSection8Badge=False), "Bk", None))
        self.assertIsNone(s.voucher_record(dict(ROW, MinAskingRent=0), "Bk", None))
        self.assertIsNone(s.voucher_record(dict(ROW, SeoFriendlyRentalUrl=None), "Bk", None))
        self.assertEqual(s.voucher_record(dict(ROW, MaxAskingRent=0), "Bk", None)["rent_high"], 3600)

    def test_an_empty_scan_keeps_yesterdays_list(self):
        src = open(os.path.join(ROOT, "pipeline", "scrape_affordablehousing.py")).read()
        self.assertIn("    if vouchers:\n        tmp = VOUCHERS.with_suffix", src)


if __name__ == "__main__":
    unittest.main()

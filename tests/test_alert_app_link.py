#!/usr/bin/env python3
"""Re-rental links in alert emails open the app or our site (owner,
2026-12-01: "Open listing should take users to our app if they have it
downloaded or the listing via our web app")."""
import os
import sys
import unittest
import urllib.parse
from unittest import mock

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)
sys.path.insert(0, os.path.join(ROOT, "pipeline"))
import lottery_alerts as la  # noqa: E402

RR = {"kind": "rerental", "text": "103 Liberty Avenue, Brooklyn, NY 11212",
      "url": "https://www.taxaceny.com/projects-8?x=1&y=2", "boro": "Bk"}
SUB = {"id": "0f8fad5b-d9cb-469f-a165-70867728950e"}


class AppLink(unittest.TestCase):
    def test_rerental_goes_to_our_link_with_its_click(self):
        with mock.patch.object(la, "alert_link_sig", return_value="sig123"):
            u = la.app_link(RR, SUB, "alert")
        p = urllib.parse.urlsplit(u)
        q = dict(urllib.parse.parse_qsl(p.query))
        self.assertEqual((p.scheme, p.netloc, p.path), ("https", "findacrib.com", "/"))
        self.assertEqual(q["rr"], RR["url"], "the agent link survives, its own & and = included")
        self.assertEqual((q["s"], q["k"], q["g"], q["src"]), (SUB["id"], "alert", "sig123", "alert"))
        self.assertTrue(q["a"].startswith("103 Liberty Avenue"))

    def test_lotteries_vouchers_and_bad_links_keep_theirs(self):
        for it in ({**RR, "kind": "lottery"}, {**RR, "kind": "voucher"}, {**RR, "url": "javascript:x"}):
            self.assertEqual(la.app_link(it, SUB, "alert"), it["url"])

    def test_the_click_redirect_leaves_app_links_alone(self):
        with mock.patch.object(la, "alert_link_sig", return_value="sig123"):
            u = la.app_link(RR, SUB, "alert")
            html = f'<a href="{u.replace("&", "&amp;")}">Open the listing</a><a href="https://housingconnect.nyc.gov/x">x</a>'
            out = la.track_links(html, SUB, "alert")
        self.assertIn("findacrib.com/?rr=", out, "a redirect in front of the app link would stop the app opening")
        self.assertIn("/api/alerts/go?", out, "other links are still counted through the redirect")

    def test_rows_use_the_app_link(self):
        with mock.patch.object(la, "alert_link_sig", return_value="sig123"):
            self.assertTrue(la.email_row(RR, SUB, "alert")["url"].startswith("https://findacrib.com/?rr="))


class EmptyHowToApply(unittest.TestCase):
    def test_click_here_is_dropped_real_steps_kept(self):
        import flyer_reader as f
        self.assertIsNone(f.drop_empty_how({"how_to_apply": "Click here to apply."})["how_to_apply"])
        self.assertTrue(f.drop_empty_how({"how_to_apply": "Email your documents to the leasing office."})["how_to_apply"])


if __name__ == "__main__":
    unittest.main()

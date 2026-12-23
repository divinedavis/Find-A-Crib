"""monitoring/uptime_watch.py: a site is up only when its own page answers.

2026-12-22: rawchella.com's DNS moved to a forwarding service that redirected
every request to http://127.0.0.1. The check followed the redirect into the
checking droplet's own nginx, got a 200 from another site, and emailed
"UP again". Offline: a local HTTP server stands in for the sites."""
import http.server
import importlib.util
import os
import threading
import unittest
import urllib.request

_spec = importlib.util.spec_from_file_location(
    "uptime_watch", os.path.join(os.path.dirname(__file__), "..", "monitoring", "uptime_watch.py"))
uw = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(uw)


class _Site(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        port = self.server.server_address[1]
        if self.path == "/away":          # to another host: localhost -> 127.0.0.1
            self.send_response(301)
            self.send_header("Location", f"http://127.0.0.1:{port}/page")
            self.end_headers()
        elif self.path == "/slash":       # within the site
            self.send_response(301)
            self.send_header("Location", f"http://localhost:{port}/page")
            self.end_headers()
        else:
            body = b"<title>Rawchella Music Festival</title>"
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    def log_message(self, *args):
        pass


class Check(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), _Site)
        threading.Thread(target=cls.server.serve_forever, daemon=True).start()
        cls.base = f"http://localhost:{cls.server.server_address[1]}"

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()

    def test_a_page_with_its_text_is_up(self):
        self.assertIsNone(uw.check(self.base + "/page", "Rawchella"))

    def test_a_redirect_to_another_host_is_down_even_if_the_far_page_answers(self):
        why = uw.check(self.base + "/away", None)
        self.assertIn("redirects off the site", why)
        self.assertIn("127.0.0.1", why)

    def test_a_redirect_within_the_site_is_followed(self):
        self.assertIsNone(uw.check(self.base + "/slash", "Rawchella"))

    def test_a_200_without_the_sites_text_is_down(self):
        self.assertIn("missing", uw.check(self.base + "/page", "Marracat"))


class Rules(unittest.TestCase):
    def test_www_and_the_bare_name_are_one_site(self):
        self.assertTrue(uw.same_site("www.rawchella.com", "rawchella.com"))
        self.assertTrue(uw.same_site("Rawchella.com", "rawchella.com"))
        self.assertFalse(uw.same_site("rawchella.com", "127.0.0.1"))
        self.assertFalse(uw.same_site("rawchella.com", "caprecruiting.com"))
        self.assertFalse(uw.same_site("portal.creasenyc.com", "creasenyc.com"))

    def test_the_redirect_rule_refuses_the_address_that_fooled_it(self):
        req = urllib.request.Request("https://rawchella.com/")
        with self.assertRaises(uw.OffSite):
            uw.StayOnSite().redirect_request(req, None, 301, "", {}, "http://127.0.0.1")

    def test_every_site_names_the_text_its_page_must_contain(self):
        for url, needle in uw.SITES:
            self.assertTrue(needle, url)

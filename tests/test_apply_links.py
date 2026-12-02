#!/usr/bin/env python3
"""Application links on a re-rental (owner, 2026-12-01: "Download
application doesn't work"): the form and checklist the agent links, on
this listing's part of the page, not the site's menus or a neighbour's."""
import os
import sys
import tempfile
import unittest
from unittest import mock

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "pipeline"))
import apply_links as al  # noqa: E402

PAGE = """<header><a href="/how-to-apply/">How to apply</a></header>
<h2>100 Oak Street</h2><p>Rent $2,000</p>
<a href="https://cdn.example/Oak-Application.pdf">Download Application</a>
<a href="https://cdn.example/Oak-Checklist.pdf">List of Required Documents (Checklist)</a>
<a href="https://example.com/careers">Apply for a job</a>
<h2>200 Elm Street</h2><a href="https://cdn.example/Elm-Application.pdf">Download Application</a>
<a href="javascript:alert(1)">Application</a>
<footer><a href="https://example.com/apply">Apply</a></footer>"""


class Links(unittest.TestCase):
    def test_this_buildings_form_and_checklist_only(self):
        l = {"href": "https://example.com/vacancies#:~:text=100%20Oak"}
        got = al.links_for(l, ["100 oak", "200 elm"], fetch=lambda u: PAGE)
        self.assertEqual(got, [{"label": "Application form", "url": "https://cdn.example/Oak-Application.pdf"},
                               {"label": "Document checklist", "url": "https://cdn.example/Oak-Checklist.pdf"}])

    def test_the_next_building_gets_its_own(self):
        l = {"href": "https://example.com/vacancies#:~:text=200%20Elm"}
        self.assertEqual([x["url"] for x in al.links_for(l, ["100 oak", "200 elm"], fetch=lambda u: PAGE)],
                         ["https://cdn.example/Elm-Application.pdf"])

    def test_menus_jobs_scripts_and_shared_pages_are_left_out(self):
        whole = al.links_for({"href": "https://example.com/oak"}, fetch=lambda u: PAGE)
        self.assertNotIn("https://example.com/how-to-apply/", [x["url"] for x in whole])
        self.assertNotIn("https://example.com/careers", [x["url"] for x in whole])
        self.assertTrue(all(x["url"].startswith("https://") for x in whole))
        self.assertEqual(al.links_for({"href": "https://example.com/oak"}, fetch=lambda u: PAGE, shared=True), [])

    def test_a_page_that_does_not_answer_is_tried_again(self):
        def boom(u):
            raise OSError("down")
        self.assertIsNone(al.links_for({"href": "https://example.com/oak"}, fetch=boom))

    def test_the_reader_attaches_them_and_drops_the_link_words(self):
        import flyer_reader as fr
        table = {"https://example.com/vacancies#:~:text=100%20Oak": {"units": [], "how_to_apply": "Download Application"}}
        listings = [{"href": "https://example.com/vacancies#:~:text=100%20Oak"}, {"href": "https://example.com/vacancies#:~:text=200%20Elm"}]
        with tempfile.TemporaryDirectory() as d, mock.patch.object(fr, "LINKS_CACHE", os.path.join(d, "c.json")):
            self.assertEqual(fr.attach_links(table, listings, fetch=lambda u: PAGE), 1)
        e = table[listings[0]["href"]]
        self.assertEqual(len(e["links"]), 2)
        self.assertIsNone(fr.drop_empty_how(e)["how_to_apply"], "the link's words are not a how-to")


if __name__ == "__main__":
    unittest.main()

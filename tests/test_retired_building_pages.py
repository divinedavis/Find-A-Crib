#!/usr/bin/env python3
"""Pages for buildings that left the list are removed, in the build folder and
on the site (pipeline/build_seo.py, scripts/refresh_seo.sh).

Until 2026-12-13 nothing removed a building page: the builder writes into a
folder it never clears and the nightly publish copies without --delete. The
2025 DHCR list dropped 785 of the site's 47,165 buildings, and each would have
kept a live page saying it is registered as rent stabilized."""
import os
import re
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "pipeline"))
import build_seo as B  # noqa: E402

KEPT = {"bbl": "1007220003", "b": "M", "a": "246 10TH AVE"}
MOVED = {"bbl": "4000330031", "b": "Q", "a": "5-14 50TH AVE"}      # last year's page said "1131..."-style address


def page(out, rel, name="index.html"):
    os.makedirs(os.path.join(out, rel), exist_ok=True)
    with open(os.path.join(out, rel, name), "w") as f:
        f.write("<html></html>")


class Build(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.out = self.tmp.name
        self.addCleanup(self.tmp.cleanup)
        page(self.out, "building/manhattan/246-10th-ave-1007220003")       # still on the list
        page(self.out, "building/queens/5-14-50th-ave-4000330031")         # this year's address
        page(self.out, "building/queens/514-50th-ave-4000330031")          # the same lot under last year's address
        page(self.out, "building/brooklyn/227-e-8th-st-3053420033")        # left the list
        page(self.out, "building/brooklyn")                                # a hub page, not a building
        page(self.out, "neighborhood/brooklyn/kensington")
        page(self.out, "building/brooklyn/notes-1234567890", name="draft.txt")   # no page in it

    def run_retire(self, blds, cap=1.0):
        # Two stale pages of four is far over the real cap, which has its own
        # test below; the others lift it to see what is chosen.
        with mock.patch("builtins.print"), mock.patch.object(B, "RETIRE_MAX", cap):
            return B.retire_building_pages(blds, self.out)

    def test_the_folder_name_is_the_address_and_the_lot(self):
        self.assertEqual(B.building_page_path(KEPT), "building/manhattan/246-10th-ave-1007220003")
        self.assertEqual(B.building_page_path(MOVED), "building/queens/5-14-50th-ave-4000330031")

    def test_a_building_off_the_list_and_an_old_address_go_and_nothing_else(self):
        gone = self.run_retire([KEPT, MOVED])
        self.assertEqual(gone, ["building/brooklyn/227-e-8th-st-3053420033", "building/queens/514-50th-ave-4000330031"])
        left = sorted(os.path.relpath(os.path.join(d, f), self.out) for d, _, fs in os.walk(self.out) for f in fs)
        self.assertEqual(left, ["building/brooklyn/index.html", "building/brooklyn/notes-1234567890/draft.txt",
                                "building/manhattan/246-10th-ave-1007220003/index.html",
                                "building/queens/5-14-50th-ave-4000330031/index.html",
                                "neighborhood/brooklyn/kensington/index.html", "retired_urls.txt"])
        with open(os.path.join(self.out, "retired_urls.txt")) as f:
            self.assertEqual(f.read().split(), gone)

    def test_a_second_night_finds_nothing(self):
        self.run_retire([KEPT, MOVED])
        self.assertEqual(self.run_retire([KEPT, MOVED]), [])
        with open(os.path.join(self.out, "retired_urls.txt")) as f:
            self.assertEqual(f.read(), "", "yesterday's list must not be acted on again")

    def test_a_broken_buildings_file_removes_nothing(self):
        # One building left of four pages: far over the cap. Nothing goes, and
        # the list the publish step reads is empty, so the site is left alone too.
        self.assertGreater(3 / 1, B.RETIRE_MAX)
        self.assertEqual(self.run_retire([KEPT], cap=B.RETIRE_MAX), [])
        self.assertTrue(os.path.isfile(os.path.join(self.out, "building/brooklyn/227-e-8th-st-3053420033/index.html")))
        with open(os.path.join(self.out, "retired_urls.txt")) as f:
            self.assertEqual(f.read(), "")
        self.assertEqual(self.run_retire([], cap=B.RETIRE_MAX), [])

    def test_the_cap_is_small_and_the_build_calls_it_after_the_pages_are_written(self):
        self.assertLessEqual(B.RETIRE_MAX, 0.05)
        with open(os.path.join(ROOT, "pipeline", "build_seo.py")) as f:
            main = f.read().split("\ndef main():", 1)[1]
        self.assertIn("retire_building_pages(blds)", main)
        self.assertLess(main.index("def bld_url"), main.index("retire_building_pages(blds)"))


class Publish(unittest.TestCase):
    """The docroot half, run for real against a temporary folder."""

    def setUp(self):
        with open(os.path.join(ROOT, "scripts", "refresh_seo.sh")) as f:
            self.src = f.read()
        start = self.src.index("RETIRED_N=0")
        self.block = self.src[start:self.src.index("status deployed", start)]

    def test_the_list_is_not_copied_to_the_site(self):
        self.assertIn("--exclude retired_urls.txt", self.src)
        self.assertLess(self.src.index('rsync -a --exclude changed_urls.txt --exclude retired_urls.txt'), self.src.index("RETIRED_N=0"))
        self.assertNotIn("--delete ", self.block)

    def test_only_a_building_page_named_in_the_list_is_removed(self):
        with tempfile.TemporaryDirectory() as d:
            doc, build = os.path.join(d, "doc"), os.path.join(d, "build")
            page(doc, "building/brooklyn/227-e-8th-st-3053420033")
            page(doc, "building/manhattan/246-10th-ave-1007220003")
            page(doc, "neighborhood/brooklyn/kensington")
            page(doc, "building/brooklyn")
            page(doc, "static")
            os.makedirs(os.path.join(build, "seo"))
            with open(os.path.join(build, "seo", "retired_urls.txt"), "w") as f:
                f.write("\n".join(["building/brooklyn/227-e-8th-st-3053420033", "neighborhood/brooklyn/kensington",
                                   "building/brooklyn", "building/brooklyn/../../static", "static", "/", "",
                                   "building/manhattan/246-10th-ave-1007220003/..", "building/queens/no-such-page-4000000001",
                                   "building/brooklyn/227-e-8th-st-3053420033 building/manhattan/246-10th-ave-1007220003"]) + "\n")
            run = subprocess.run(["bash", "-c", "set -euo pipefail\n" + self.block + '\necho "removed=$RETIRED_N"'],
                                 env={"DOC": doc, "BUILD": build, "PATH": os.environ["PATH"]}, capture_output=True, text=True)
            self.assertEqual(run.returncode, 0, run.stderr)
            self.assertIn("removed=1", run.stdout)
            left = sorted(os.path.relpath(os.path.join(p, f), doc) for p, _, fs in os.walk(doc) for f in fs)
            self.assertEqual(left, ["building/brooklyn/index.html", "building/manhattan/246-10th-ave-1007220003/index.html",
                                    "neighborhood/brooklyn/kensington/index.html", "static/index.html"])

    def test_no_list_is_not_an_error(self):
        with tempfile.TemporaryDirectory() as d:
            os.makedirs(os.path.join(d, "build", "seo"))
            run = subprocess.run(["bash", "-c", "set -euo pipefail\n" + self.block + "\necho done"],
                                 env={"DOC": os.path.join(d, "doc"), "BUILD": os.path.join(d, "build"), "PATH": os.environ["PATH"]},
                                 capture_output=True, text=True)
            self.assertEqual((run.returncode, run.stdout.strip()), (0, "done"), run.stderr)

    def test_the_monthly_job_runs_the_script_that_has_this_step(self):
        with open(os.path.join(ROOT, "deploy", "cron-rentmap-seo")) as f:
            jobs = [l for l in f.read().splitlines() if l and not l.startswith("#") and "refresh_seo" in l]
        self.assertEqual(len(jobs), 1)
        self.assertIn("-- bash /root/Find-A-Crib/scripts/refresh_seo.sh ", jobs[0])
        self.assertNotIn("/root/dhcr-build/refresh_seo.sh", jobs[0], "that copy dates from August and has no such step")
        self.assertIn(" scraper fac-run none -- ", jobs[0])

    def test_the_pattern_matches_what_the_builder_writes(self):
        shell = re.search(r'=~ \^(.+?)\$ \]\]', self.block).group(1)
        self.assertEqual(shell, "building/(manhattan|brooklyn|queens|bronx|staten-island|nyc)/[a-z0-9-]+-[0-9]{10}")
        for b in (KEPT, MOVED, {"bbl": "5000010001", "b": "SI", "a": "1 BAY ST"}, {"bbl": "9000010001", "b": "?", "a": None}):
            self.assertRegex(B.building_page_path(b), "^" + shell + "$")


if __name__ == "__main__":
    unittest.main()

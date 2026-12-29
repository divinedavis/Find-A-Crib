#!/usr/bin/env python3
"""A security alert that was closed without an upgrade, and why that holds.

  Pillow  GHSA-rr9w-vmjp-9cg9  ImageMath integer divide or modulo can crash the
          process (INT32_MIN by -1, reachable from a crafted TIFF). No fixed
          release as of 13.0.0. The jobs decode photos from listing sites with
          Pillow, but nothing in this repo imports ImageMath and no other Pillow
          module does, so a photo cannot reach it. Dismissed on GitHub as
          "not used" on 2026-12-29; deploy/jobs/requirements.txt says the same.
"""
import pathlib
import re
import subprocess
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
PINS = (ROOT / "deploy" / "jobs" / "requirements.txt").read_text(encoding="utf-8")


class DependencyGuards(unittest.TestCase):
    def test_imagemath_is_never_used(self):
        out = subprocess.run(["git", "ls-files", "--", "*.py"], cwd=ROOT, capture_output=True, text=True, check=True).stdout
        files = [ROOT / f for f in out.splitlines() if f and (ROOT / f).is_file() and f != "tests/test_dependency_guards.py"]
        self.assertGreater(len(files), 100, "git ls-files found too few Python files to trust this check")
        for path in files:
            self.assertNotIn("ImageMath", path.read_text(encoding="utf-8", errors="replace"),
                             f"{path.relative_to(ROOT)}: ImageMath has an unfixed crash; see deploy/jobs/requirements.txt")

    def test_pillow_itself_does_not_reach_imagemath(self):
        try:
            import PIL
        except ImportError:
            self.skipTest("Pillow is not installed for this Python")
        users = [p.name for p in pathlib.Path(PIL.__file__).parent.glob("*.py")
                 if p.name != "ImageMath.py" and re.search(r"ImageMath|_imagingmath", p.read_text(encoding="utf-8", errors="replace"))]
        self.assertEqual(users, [], "another Pillow module now uses ImageMath: check whether the photo code calls it")

    def test_pillow_pin_carries_its_reason(self):
        pin = re.search(r"^pillow==(\S+)$", PINS, re.M)
        self.assertIsNotNone(pin, "pillow is no longer pinned in deploy/jobs/requirements.txt")
        got = tuple(int(x) for x in re.findall(r"\d+", pin.group(1))[:3])
        self.assertGreaterEqual(got, (13, 0, 0), "pillow is older than the release the earlier fixes need")
        self.assertIn("GHSA-rr9w-vmjp-9cg9", PINS, "keep the reason for the open Pillow advisory next to the pin")


if __name__ == "__main__":
    unittest.main()

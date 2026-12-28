"""ios/scripts/xcode27.sh: every script that builds, tests or archives the
iPhone app runs on Xcode 27.1 or newer, whatever the Mac's default Xcode is.
App Store Connect only takes Xcode 27 builds from April 2027 (owner,
2026-12-28: "move to xcode 27"). Run against made-up Xcode folders, so the
test needs no Xcode at all.
"""
from __future__ import annotations

import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPTS = ROOT / "ios" / "scripts"
PICK = SCRIPTS / "xcode27.sh"
ENV = {k: v for k, v in os.environ.items()
       if not k.startswith(("GIT_", "FAC_XCODE")) and k != "DEVELOPER_DIR"}


def fake_xcode(parent: Path, name: str, version: str) -> Path:
    app = parent / name
    tool = app / "Contents" / "Developer" / "usr" / "bin" / "xcodebuild"
    tool.parent.mkdir(parents=True)
    tool.write_text(f"#!/bin/sh\necho 'Xcode {version}'\necho 'Build version TEST'\n")
    tool.chmod(0o755)
    return app


@unittest.skipUnless(shutil.which("bash"), "needs bash")
class PicksXcode27(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="fac-xcode27-"))
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)

    def pick(self, search: str, **extra):
        return subprocess.run(
            ["bash", "-c", f'source "{PICK}"; echo "DIR=$DEVELOPER_DIR"'],
            env={**ENV, "FAC_XCODE_SEARCH": search, **extra}, capture_output=True, text=True)

    def test_skips_the_old_default_and_takes_27(self):
        old = fake_xcode(self.tmp, "Xcode.app", "26.6")
        new = fake_xcode(self.tmp, "Xcode-27.1.app", "27.1")
        r = self.pick(f"{old} {new}")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn(f"DIR={new}/Contents/Developer", r.stdout)

    def test_a_newer_xcode_counts(self):
        new = fake_xcode(self.tmp, "Xcode.app", "28.0")
        r = self.pick(str(new))
        self.assertIn(f"DIR={new}/Contents/Developer", r.stdout)

    def test_27_0_is_not_enough(self):
        r = self.pick(str(fake_xcode(self.tmp, "Xcode.app", "27.0")))
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("Xcode 27.1 (or newer) is not installed", r.stderr)

    def test_stops_with_a_reason_when_only_26_is_installed(self):
        r = self.pick(str(fake_xcode(self.tmp, "Xcode.app", "26.6")))
        self.assertNotEqual(r.returncode, 0)
        self.assertNotIn("DIR=", r.stdout)
        self.assertIn("April 2027", r.stderr)

    def test_one_named_by_hand_wins_and_must_be_27(self):
        found = fake_xcode(self.tmp, "Xcode-27.1.app", "27.1")
        chosen = fake_xcode(self.tmp, "Other.app", "27.2")
        r = self.pick(str(found), FAC_XCODE=str(chosen))
        self.assertIn(f"DIR={chosen}/Contents/Developer", r.stdout)
        r = self.pick(str(found), FAC_XCODE=str(fake_xcode(self.tmp, "Old.app", "26.6")))
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("is not Xcode 27.1 or newer", r.stderr)

    def test_a_script_run_by_another_keeps_its_choice(self):
        new = fake_xcode(self.tmp, "Xcode-27.1.app", "27.1")
        r = subprocess.run(
            ["bash", "-c", f'source "{PICK}"; FAC_XCODE_SEARCH=/nowhere bash -c \'source "{PICK}"; echo "DIR=$DEVELOPER_DIR"\''],
            env={**ENV, "FAC_XCODE_SEARCH": str(new)}, capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn(f"DIR={new}/Contents/Developer", r.stdout)


class EveryBuildScriptUsesIt(unittest.TestCase):
    # translate.sh compiles a small Mac tool, not the app: any Xcode does.
    # daily_ship.sh only names xcodebuild to see whether one is running; the
    # ship.sh it starts makes the choice.
    EXEMPT = {"xcode27.sh", "translate.sh", "daily_ship.sh"}

    def test_scripts_that_call_xcode_source_the_picker(self):
        callers = []
        for p in sorted(SCRIPTS.rglob("*.sh")):
            if p.name in self.EXEMPT:
                continue
            code = "\n".join(l for l in p.read_text().splitlines() if not l.lstrip().startswith("#"))
            if re.search(r"\b(xcodebuild|xcrun)\b", code):
                callers.append(p)
                self.assertRegex(code, r"source .*xcode27\.sh", f"{p.relative_to(ROOT)} calls Xcode without picking 27")
                first_call = re.search(r"\b(xcodebuild|xcrun)\b", code).start()
                self.assertLess(re.search(r"source .*xcode27\.sh", code).start(), first_call,
                                f"{p.relative_to(ROOT)} calls Xcode before picking 27")
        self.assertGreaterEqual(len(callers), 5)


if __name__ == "__main__":
    unittest.main()

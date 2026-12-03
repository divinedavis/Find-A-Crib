"""The details reader must not wait on a lock it already holds (2026-12-03:
the 13:40 run sat 600 s on each new iAfford page behind its own cron flock)."""
import os
import subprocess
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "pipeline"))
import listing_page as lp  # noqa: E402


@unittest.skipUnless(os.path.isdir("/proc"), "needs /proc (Linux)")
class LockHeldAbove(unittest.TestCase):
    def test_seen_through_the_process_tree(self):
        code = ("import sys; sys.path.insert(0, %r); import listing_page as lp; lp.LOCK = %r; "
                "print(lp._lock_held_above())") % (os.path.join(ROOT, "pipeline"), "/tmp/fac-test.lock")
        out = subprocess.run(["flock", "-w", "5", "/tmp/fac-test.lock", sys.executable, "-c", code],
                             capture_output=True, text=True)
        self.assertEqual(out.stdout.strip(), "True")

    def test_not_held(self):
        self.assertFalse(lp._lock_held_above())


class Source(unittest.TestCase):
    def test_render_skips_the_second_flock(self):
        src = open(os.path.join(ROOT, "pipeline", "listing_page.py")).read()
        self.assertIn('if os.path.isdir("/run/lock") and not _lock_held_above():', src)


if __name__ == "__main__":
    unittest.main()

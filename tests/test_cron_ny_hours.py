#!/usr/bin/env python3
"""Jobs that must run at a New York hour do, summer and winter (2026-12-11).

The cron files used to say CRON_TZ=America/New_York. The droplet runs Debian's
cron, which keeps UTC and does not read CRON_TZ, so the "8 AM" alert digest
went out at 08:00 UTC, 3 or 4 AM in New York, from October 7 until the owner's
own 3:10 AM error digest gave it away. Now such a line is scheduled at both
UTC hours that can be its New York hour and starts with deploy/fac-ny."""
import os
import pathlib
import re
import subprocess
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
DEPLOY = ROOT / "deploy"
LINE = re.compile(r"^([\d*/,-]+) ([\d*/,-]+) (\S+) (\S+) (\S+) (\S+) (.*)$")
GATE = re.compile(r"\bfac-ny ([\d,]+) -- ")


def jobs():
    for f in sorted(DEPLOY.glob("cron-rentmap-*")):
        for line in f.read_text().splitlines():
            m = LINE.match(line)
            if m:
                yield f.name, m


def field(spec, low, high):
    out = set()
    for part in spec.split(","):
        m = re.fullmatch(r"(\*|\d+)(?:-(\d+))?(?:/(\d+))?", part)
        a, b = (low, high) if m.group(1) == "*" else (int(m.group(1)), int(m.group(2) or m.group(1)))
        out |= set(range(a, b + 1, int(m.group(3) or 1)))
    return out


def ny(name, flag):
    """(minute, New York hours) of the one live line in `name` that runs `flag`."""
    hit = [m for n, m in jobs() if n == name and flag in m.group(7)]
    assert len(hit) == 1, (name, flag, len(hit))
    g = GATE.search(hit[0].group(7))
    assert g, f"{name} {flag}: no fac-ny gate"
    return hit[0].group(1), [int(h) for h in g.group(1).split(",")]


class Schedules(unittest.TestCase):
    def test_no_cron_file_leans_on_cron_tz(self):
        for f in sorted(DEPLOY.glob("cron-rentmap-*")):
            live = [l for l in f.read_text().splitlines() if not l.startswith("#")]
            self.assertFalse([l for l in live if "CRON_TZ" in l or l.startswith("TZ=")], f.name)

    def test_a_gated_line_fires_once_at_each_new_york_hour_summer_and_winter(self):
        seen = 0
        for name, m in jobs():
            g = GATE.search(m.group(7))
            if not g:
                continue
            seen += 1
            minutes, utc = field(m.group(1), 0, 59), field(m.group(2), 0, 23)
            self.assertEqual(len(minutes), 1, f"{name}: one minute, or it runs more than once in its hour")
            for h in (int(x) for x in g.group(1).split(",")):
                for offset in (4, 5):        # EDT, EST
                    self.assertIn((h + offset) % 24, utc, f"{name}: New York {h}:00 at UTC-{offset} is not scheduled")
            self.assertEqual((m.group(3), m.group(4)), ("*", "*"), f"{name}: cron's day-of-month is a UTC day")
            if m.group(5) != "*":
                # A weekday only holds if the New York hour and its UTC hours fall on the same day.
                self.assertTrue(all(int(x) + 5 < 24 for x in g.group(1).split(",")), name)
        self.assertGreaterEqual(seen, 13)

    def test_the_gate_wraps_the_job_and_its_lock_but_not_cd(self):
        for name, m in jobs():
            cmd = m.group(7)
            if not GATE.search(cmd):
                continue
            gate = cmd.index("fac-ny ")
            self.assertLess(gate, cmd.index("fac-run "), name)
            if "flock " in cmd:
                self.assertLess(gate, cmd.index("flock "), f"{name}: a skipped hour must not take the lock")
            if "cd /root" in cmd:
                self.assertLess(cmd.index("cd /root"), gate, name)

    def test_the_hours_people_are_promised(self):
        self.assertEqual(ny("cron-rentmap-alerts", "--digest"), ("0", [8]), "the daily digest is the 8 AM email")
        self.assertEqual(ny("cron-rentmap-alerts", "--nudge"), ("35", [8]))
        self.assertEqual(ny("cron-rentmap-alerts", "--weekly"), ("40", [8]))
        self.assertEqual(ny("cron-rentmap-saved", "saved_alerts.sh"), ("20", [8]))
        self.assertEqual(ny("cron-rentmap-errors", "--digest"), ("10", [8]))
        # The morning sweep and the flyer pass finish before the digest reads them.
        self.assertEqual(ny("cron-rentmap-rerentals", "rerental_daily.sh >>")[1], [6])
        self.assertEqual(ny("cron-rentmap-flyers", "--limit 40")[1], [7])
        self.assertEqual(ny("cron-rentmap-rerentals", "RERENTAL_FEATURED=0")[1], [9, 11, 13, 15, 17, 19, 21])
        self.assertEqual(ny("cron-rentmap-flyers", "--limit 15")[1], [9, 11, 13, 15, 17, 19, 21])

    def test_a_job_with_a_fixed_hour_and_no_gate_is_one_written_for_utc(self):
        utc_files = {"cron-rentmap-dhcr", "cron-rentmap-geoip", "cron-rentmap-hcr", "cron-rentmap-hpd",
                     "cron-rentmap-scrape", "cron-rentmap-seo"}
        for name, m in jobs():
            if GATE.search(m.group(7)) or re.fullmatch(r"\*(/\d+)?", m.group(2)):
                continue
            self.assertIn(name, utc_files, f"{name}: '{m.group(2)}' is a UTC hour; gate it with fac-ny if New York's was meant")

    def test_the_installer_ships_the_gate_before_the_cron_files(self):
        inst = (DEPLOY / "install_jobs.sh").read_text()
        self.assertLess(inst.index('"$HERE/fac-ny" /usr/local/bin/fac-ny'), inst.index('say "cron.d"'))
        self.assertIn("deploy/fac-ny", (ROOT / "scripts" / "deploy_jobs.sh").read_text())


class Gate(unittest.TestCase):
    def run_at(self, hour, *args):
        env = {"PATH": os.environ["PATH"], "FAC_NY_HOUR": hour}
        return subprocess.run(["bash", str(DEPLOY / "fac-ny"), *args], capture_output=True, text=True, env=env)

    def test_runs_only_in_a_listed_hour(self):
        self.assertEqual(self.run_at("08", "8", "--", "echo", "ran").stdout, "ran\n")
        self.assertEqual(self.run_at("8", "08", "--", "echo", "ran").stdout, "ran\n")
        self.assertEqual(self.run_at("13", "9,11,13", "--", "echo", "ran").stdout, "ran\n")
        for hour in ("03", "07", "09", "20"):
            r = self.run_at(hour, "8", "--", "echo", "ran")
            self.assertEqual((r.returncode, r.stdout, r.stderr), (0, "", ""), hour)

    def test_passes_the_command_and_its_exit_code_through(self):
        r = self.run_at("08", "8", "--", "sh", "-c", 'echo "$1"; exit 7', "x", "two words")
        self.assertEqual((r.returncode, r.stdout), (7, "two words\n"))

    def test_refuses_anything_that_is_not_a_list_of_hours(self):
        for bad in (["8"], ["8", "echo"], ["x", "--", "echo"], ["8;id", "--", "echo"], ["24", "--", "echo"], ["", "--", "echo"]):
            r = self.run_at("08", *bad)
            self.assertEqual(r.returncode, 64, bad)
            self.assertEqual(r.stdout, "", bad)

    def test_reads_new_yorks_clock_when_not_told(self):
        import datetime
        from zoneinfo import ZoneInfo
        before = datetime.datetime.now(ZoneInfo("America/New_York")).hour
        env = {"PATH": os.environ["PATH"], "TZ": "Asia/Tokyo"}      # wherever the box thinks it is
        r = subprocess.run(["bash", str(DEPLOY / "fac-ny"), ",".join(str(h) for h in {before, (before + 1) % 24}), "--", "echo", "ran"],
                           capture_output=True, text=True, env=env)
        self.assertEqual(r.stdout, "ran\n")
        other = ",".join(str(h) for h in range(24) if h not in (before, (before + 1) % 24))
        r = subprocess.run(["bash", str(DEPLOY / "fac-ny"), other, "--", "echo", "ran"], capture_output=True, text=True, env=env)
        self.assertEqual(r.stdout, "")


if __name__ == "__main__":
    unittest.main()

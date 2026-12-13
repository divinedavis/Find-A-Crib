#!/usr/bin/env python3
"""The full HPD pull and what follows it, as run for the 2025 DHCR list
(2026-12-13): pipeline/fetch_hpd.py, enrich_agent_phones.py --cache-only and
build_hpd_contacts.py. No network: every query is answered here."""
import io
import json
import os
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "pipeline"))
import socket  # noqa: E402

import build_hpd_contacts  # noqa: E402
import fetch_hpd  # noqa: E402

# enrich_agent_phones pins DNS to IPv4 when it is imported (its paid key is
# locked to one IPv4 address). The unit suite runs every test in one process,
# so put the resolver back: no other test should inherit that.
_resolver = socket.getaddrinfo
import enrich_agent_phones  # noqa: E402
socket.getaddrinfo = _resolver

BBL = "1007220003"       # borough 1, block 722, lot 3
NEW = "3053420033"       # a building new to the list: no registration yet


def answer(url, params):
    """A tiny Open Data: one registered building with one owner, counts for it."""
    where, select = params.get("$where", ""), params.get("$select", "")
    if url == fetch_hpd.REGISTRATIONS:
        return [{"registrationid": "900", "buildingid": "4984", "boroid": "1", "block": "722", "lot": "3",
                 "lastregistrationdate": "2026-09-01T00:00:00", "registrationenddate": "2027-09-01T00:00:00"}] if "boroid='1'" in where else []
    if url == fetch_hpd.CONTACTS:
        return [{"registrationid": "900", "type": "CorporateOwner", "corporationname": "EXAMPLE REALTY LLC",
                 "businesshousenumber": "1", "businessstreetname": "MAIN ST", "businesscity": "NEW YORK", "businessstate": "NY", "businesszip": "10001"},
                {"registrationid": "900", "type": "Agent", "corporationname": "EXAMPLE MANAGEMENT CORP",
                 "businesshousenumber": "2", "businessstreetname": "MAIN ST", "businesscity": "NEW YORK", "businessstate": "NY", "businesszip": "10001"}]
    if url == fetch_hpd.VIOLATIONS and select.startswith("bbl"):
        return [{"bbl": BBL, "n": "2"}, {"bbl": "1999999999", "n": "9"}]      # pests, city-wide
    return []


class FullPull(unittest.TestCase):
    def pull(self, fetch=answer, failures=0):
        with tempfile.TemporaryDirectory() as d:
            blob, out = Path(d) / "buildings.min.json", Path(d) / "buildings_hpd.json"
            blob.write_text(json.dumps([{"bbl": BBL}, {"bbl": NEW}]))
            out.write_text(json.dumps({"kept": "from the last good pull"}))

            def run_fetch(url, params, retries=5):
                return fetch(url, params)
            with mock.patch.object(fetch_hpd, "BUILDINGS", blob), mock.patch.object(fetch_hpd, "OUT", out), \
                    mock.patch.object(fetch_hpd, "fetch", run_fetch), mock.patch.object(fetch_hpd, "FAILURES", failures), \
                    redirect_stdout(io.StringIO()):
                fetch_hpd.main()
            return json.loads(out.read_text())

    def test_owner_manager_and_pests_reach_the_file(self):
        got = self.pull()
        self.assertEqual(sorted(got), [BBL], "a building HPD has nothing on gets no entry")
        e = got[BBL]
        self.assertEqual((e["registrationid"], e["buildingid"], e["lastregistration"]), ("900", "4984", "2026-09-01"))
        self.assertEqual((e["owner"]["name"], e["manager"]["name"]), ("EXAMPLE REALTY LLC", "EXAMPLE MANAGEMENT CORP"))
        self.assertEqual(e["pe"], 2, "pest violations in the last 12 months: slim.py reads h.pe from this file")

    def test_a_failed_query_keeps_the_last_good_file(self):
        with tempfile.TemporaryDirectory():
            with self.assertRaises(SystemExit) as stop:
                self.pull(failures=3)
            self.assertIn("REFUSING TO WRITE", str(stop.exception))

    def test_batches_come_back_in_the_order_asked(self):
        import time

        def slow_first(url, params, retries=5):
            if params["$where"] == "q0":
                time.sleep(0.05)
            return [{"q": params["$where"]}]
        with mock.patch.object(fetch_hpd, "fetch", slow_first):
            got = fetch_hpd.fetch_many("u", [{"$where": f"q{i}"} for i in range(8)])
        self.assertEqual([rows[0]["q"] for rows in got], [f"q{i}" for i in range(8)])
        self.assertLessEqual(fetch_hpd.WORKERS, 8, "a public API with no key: a handful at a time")

    def test_counts_only_drops_the_old_pest_count_too(self):
        with open(os.path.join(ROOT, "pipeline", "fetch_hpd.py")) as f:
            self.assertIn('if k not in ("violations", "complaints", "pe")}', f.read())


class SavedPhones(unittest.TestCase):
    """--cache-only puts the numbers already paid for back, and pays for nothing."""

    def test_no_key_no_request_and_the_cache_is_not_rewritten(self):
        with tempfile.TemporaryDirectory() as d:
            hpd = {BBL: {"manager": {"name": "Example  Management Corp", "address": "2 MAIN ST"}},
                   NEW: {"manager": {"name": "NEW AGENT LLC", "address": "9 MAIN ST"}},
                   "1000010001": {"owner": {"name": "NO MANAGER LLC"}}}
            cache = {"EXAMPLE MANAGEMENT CORP": {"phone": "(212) 555-0100", "confidence": 0.9},
                     "GONE AGENT INC": {"phone": "(212) 555-0101", "confidence": 0.8}}
            Path(d, "buildings_hpd.json").write_text(json.dumps(hpd))
            Path(d, "agent_phones.json").write_text(json.dumps(cache))
            before = Path(d, "agent_phones.json").read_bytes()
            here = os.getcwd()
            os.chdir(d)
            try:
                with mock.patch.object(sys, "argv", ["enrich_agent_phones.py", "--cache-only"]), \
                        mock.patch.object(enrich_agent_phones, "keychain_secret", side_effect=AssertionError("asked for the key")), \
                        mock.patch.object(enrich_agent_phones, "places_lookup", side_effect=AssertionError("called the paid API")), \
                        redirect_stdout(io.StringIO()) as said:
                    enrich_agent_phones.main()
                got = json.loads(Path("buildings_hpd.json").read_text())
            finally:
                os.chdir(here)
            self.assertEqual(got[BBL]["manager"]["phone"], "(212) 555-0100")
            self.assertNotIn("phone", got[NEW]["manager"], "an agent never looked up stays without a number")
            self.assertEqual(Path(d, "agent_phones.json").read_bytes(), before)
            self.assertIn("new to query:         1", said.getvalue(), "it still says how many are not looked up")


class ContactsFile(unittest.TestCase):
    def test_the_file_is_the_table_rows_keyed_by_lot_and_carries_no_number(self):
        hpd = {BBL: {"owner": {"name": "EXAMPLE REALTY LLC", "type": "CorporateOwner", "address": "1 MAIN ST"},
                     "manager": {"name": "EXAMPLE MANAGEMENT CORP", "phone": "(212) 555-0100", "phone_confidence": 0.9}},
               NEW: {"violations": {"open": 1}}}
        rows = build_hpd_contacts.contact_rows(hpd)
        self.assertEqual([r["bbl"] for r in rows], [BBL])
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "hpd_contacts.json")
            self.assertEqual(build_hpd_contacts.write_json(rows, path), 1)
            with open(path) as f:
                text = f.read()
        self.assertNotIn("555-0100", text)
        self.assertEqual(json.loads(text), {BBL: {"owner": {"name": "EXAMPLE REALTY LLC", "type": "CorporateOwner", "address": "1 MAIN ST"},
                                                  "manager": {"name": "EXAMPLE MANAGEMENT CORP", "has_phone": True}, "officer": None}})

    def test_rows_the_pull_no_longer_backs_are_removed_unless_there_are_too_many(self):
        table = [f"10000{i:05d}" for i in range(100)]
        self.assertEqual(build_hpd_contacts.stale_bbls(table, table[:95]), table[95:])
        self.assertEqual(build_hpd_contacts.stale_bbls(table, table + ["2000000001"]), [], "a new building is not a stale row")
        self.assertIsNone(build_hpd_contacts.stale_bbls(table, table[:80]), "a fifth of the table gone is a short pull, not a real change")
        self.assertIsNone(build_hpd_contacts.stale_bbls(table, []))
        self.assertLessEqual(build_hpd_contacts.PRUNE_MAX, 0.10)


if __name__ == "__main__":
    unittest.main()

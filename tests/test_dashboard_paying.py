#!/usr/bin/env python3
"""Paying customers by range (owner, 2026-10-12): the API sends
dashboard_paying(since) as paying_range, and the function stays service-role
only (it reads every subscription)."""
import os
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


class DashboardPaying(unittest.TestCase):
    def test_api_sends_paying_range(self):
        with open(os.path.join(ROOT, "api/api_server.py")) as f:
            src = f.read()
        self.assertIn('"paying_range": (_fac_paying, since)', src)
        self.assertIn('rpc("dashboard_paying"', src)

    def test_function_is_service_role_only(self):
        with open(os.path.join(ROOT, "supabase", "migrations", "20261012160000_subscription_started_at.sql")) as f:
            sql = f.read()
        self.assertIn("revoke all on function public.dashboard_paying(timestamptz) from public, anon, authenticated;", sql)
        self.assertIn("grant execute on function public.dashboard_paying(timestamptz) to service_role;", sql)
        self.assertIn("before insert or update on public.subscriptions", sql)

    def test_plus_customers_by_range(self):
        with open(os.path.join(ROOT, "supabase", "migrations", "20261013210000_dashboard_plus_customers.sql")) as f:
            sql = f.read()
        for key in ("'plus'", "'plus_new'", "'plus_web'", "'plus_app'", "'paying'"):
            self.assertIn(key, sql)
        self.assertIn("revoke all on function public.dashboard_paying(timestamptz) from public, anon, authenticated;", sql)
        self.assertIn("grant execute on function public.dashboard_paying(timestamptz) to service_role;", sql)

    def test_cancellation_counts(self):
        # Cancellation-rate tile (owner, 2026-11-28): who started Plus in the
        # range, whose free month is over, and who ended before / after paying.
        with open(os.path.join(ROOT, "db", "0080_dashboard_plus_cancellation.sql")) as f:
            sql = f.read()
        for key in ("'cx_started'", "'cx_decided'", "'cx_trial_cancelled'", "'cx_paid'", "'cx_paid_cancelled'"):
            self.assertIn(key, sql)
        # Still-in-trial people are not "decided": paid_since or ended only.
        self.assertIn("where paid_since is not null or gone", sql)
        self.assertIn("where paid_since is null and gone", sql)
        # The earlier keys stay: the Plus customers tile reads them.
        for key in ("'plus'", "'plus_new'", "'paying_now'", "'trialing'", "'ended'"):
            self.assertIn(key, sql)
        self.assertIn("revoke all on function public.dashboard_paying(timestamptz) from public, anon, authenticated;", sql)
        self.assertIn("grant execute on function public.dashboard_paying(timestamptz) to service_role;", sql)


if __name__ == "__main__":
    unittest.main()

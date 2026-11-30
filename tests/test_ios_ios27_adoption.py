#!/usr/bin/env python3
"""The iOS 27 adoption pass (2026-11-30), held in place from source: the
universal-link file the server must serve, the entitlements and test target,
the rules the owner set (no Live Activity, deployment target unchanged,
iOS 27 API gated), the Xcode pin on every build script, and Spotlight being
emptied on sign-out. The behaviour itself is tested on simulators
(FindACribTests/IOS27AdoptionTests, FindACribIntentUITests)."""
import glob
import json
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
IOS = os.path.join(ROOT, "ios")


def read(*parts):
    with open(os.path.join(*parts), encoding="utf-8") as f:
        return f.read()


class UniversalLinks(unittest.TestCase):
    def setUp(self):
        self.aasa = json.loads(read(ROOT, "web", ".well-known", "apple-app-site-association"))
        self.yml = read(IOS, "project.yml")

    def test_claims_only_building_links_for_this_app(self):
        details = self.aasa["applinks"]["details"]
        self.assertEqual(len(details), 1)
        team = re.search(r"DEVELOPMENT_TEAM: (\w+)", self.yml).group(1)
        self.assertEqual(details[0]["appIDs"], [f"{team}.com.divinedavis.findacrib"])
        for c in details[0]["components"]:
            ok = c["/"] == "/building/*" or (c.get("#") == "d=*" and c["/"] in ("/", "/la/", "/sf/", "/dc/"))
            self.assertTrue(ok, f"only building links are claimed, not {c}")
        # Alert emails' manage / unsubscribe links must keep opening the website.
        self.assertNotIn("/alerts", json.dumps(self.aasa))

    def test_the_app_asks_for_the_domain_and_shared_with_you(self):
        self.assertIn("- applinks:findacrib.com", self.yml)
        self.assertIn("com.apple.developer.shared-with-you: true", self.yml)
        reg = read(IOS, "scripts", "register_in_asc.py")
        self.assertIn('"ASSOCIATED_DOMAINS"', reg)
        self.assertIn('"SHARED_WITH_YOU"', reg)


class OwnerRules(unittest.TestCase):
    def setUp(self):
        self.yml = read(IOS, "project.yml")

    def test_no_live_activity(self):
        self.assertNotIn("NSSupportsLiveActivities", self.yml)
        for f in glob.glob(os.path.join(IOS, "**", "*.swift"), recursive=True):
            self.assertNotIn("ActivityKit", read(f), f)

    def test_deployment_target_unchanged(self):
        self.assertRegex(self.yml, r'deploymentTarget:\n    iOS: "17\.0"')

    def test_ios27_only_api_is_gated(self):
        app = os.path.join(IOS, "FindACrib")
        for f in glob.glob(os.path.join(app, "**", "*.swift"), recursive=True):
            src = read(f)
            for api in ("StateReporter", "SpotlightSearchTool", "OwnershipProvidingEntity", "schema: .maps."):
                if api in src:
                    self.assertIn("iOS 27.0, *", src, f"{api} in {f} needs @available / #available(iOS 27.0, *)")


class TestTargets(unittest.TestCase):
    def test_main_ui_target_never_links_appintentstesting(self):
        for f in glob.glob(os.path.join(IOS, "FindACribUITests", "*.swift")):
            self.assertNotIn("AppIntentsTesting", read(f), f)

    def test_intent_target_is_ios27_with_its_own_scheme(self):
        yml = read(IOS, "project.yml")
        block = yml[yml.index("  FindACribIntentUITests:"):]
        self.assertIn('deploymentTarget: "27.0"', block[:400])
        self.assertIn("  FindACribIntents:", yml)
        self.assertIn("import AppIntentsTesting", read(IOS, "FindACribIntentUITests", "AppIntentsUITests.swift"))
        self.assertIn("voiceOverService", read(IOS, "FindACribIntentUITests", "VoiceOverUITests.swift"))

    def test_ship_runs_the_intents_stage(self):
        ship = read(IOS, "scripts", "ship.sh")
        self.assertIn("./scripts/run_tests.sh intents", ship)
        rt = read(IOS, "scripts", "run_tests.sh")
        self.assertIn("zero intent tests ran", rt)
        self.assertIn("no iOS $want simulator runtime installed", rt)
        self.assertIn('xcrun simctl shutdown "$sim27"', rt)

    def test_every_build_script_pins_xcode_27(self):
        for s in ("run_tests.sh", "smoke_test.sh", "ship.sh", "capture_marketing.sh"):
            self.assertIn("source scripts/xcode27.sh", read(IOS, "scripts", s), s)
        self.assertIn("27 && p[2] + 0 >= 1", read(IOS, "scripts", "xcode27.sh"))


class SpotlightPrivacy(unittest.TestCase):
    def test_emptied_on_every_way_out(self):
        auth = read(IOS, "FindACrib", "Services", "AuthService.swift")
        self.assertGreaterEqual(auth.count("SpotlightIndex.update(signedIn: false"), 3, "sign out, delete account, session ended")
        idx = read(IOS, "FindACrib", "Services", "SpotlightIndex.swift")
        self.assertIn("deleteAppEntities(ofType: BuildingEntity.self)", idx)
        self.assertIn("NSUserActivity.deleteAllSavedUserActivities", idx)
        detail = read(IOS, "FindACrib", "Features", "Detail", "BuildingDetailView.swift")
        self.assertIn("a.isEligibleForSearch = auth.isSignedIn", detail)

    def test_demo_switches_are_debug_only(self):
        for rel, flag in (("Services/SharedLinks.swift", "--shared-demo"), ("App/FindACribApp.swift", "--saved-demo")):
            src = read(IOS, "FindACrib", rel)
            i = src.index(flag)
            self.assertGreater(i, src.rfind("#if DEBUG", 0, i), f"{flag} must sit inside #if DEBUG")
            self.assertGreater(src.find("#endif", i), i)


if __name__ == "__main__":
    unittest.main()

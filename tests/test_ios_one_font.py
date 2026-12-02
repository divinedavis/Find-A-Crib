"""One face across the iPhone app (owner, 2026-12-02: "We need a consistent
font across the app"). Every word is SF Pro: SwiftUI text through .se(), the
map's UIKit labels through systemFont. Source Sans 3 is no longer bundled; its
files live in ios/marketing/fonts for the App Store and share images only."""
import os, re, unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(ROOT, "ios", "FindACrib")


def swift_sources():
    for d, _, files in os.walk(APP):
        for f in files:
            if f.endswith(".swift"):
                p = os.path.join(d, f)
                with open(p, encoding="utf-8") as fh:
                    yield os.path.relpath(p, APP), fh.read()


class OneFace(unittest.TestCase):
    def test_no_other_faces_in_the_app(self):
        bad = re.compile(r'\.custom\(|UIFont\(name:|design: \.(monospaced|serif|rounded)|SourceSans|\.monospaced\(\)')
        hits = [f"{p}: {m.group(0)}" for p, s in swift_sources() for m in bad.finditer(s)]
        self.assertEqual(hits, [], "every face in the app is SF Pro")

    def test_no_fonts_are_bundled(self):
        with open(os.path.join(ROOT, "ios", "project.yml"), encoding="utf-8") as f:
            self.assertNotIn("UIAppFonts", f.read())
        bundled = [f for d, _, fs in os.walk(APP) for f in fs if f.endswith((".ttf", ".otf"))]
        self.assertEqual(bundled, [], "no font files ship in the app")

    def test_marketing_images_still_find_their_fonts(self):
        for name in ("Regular", "Semibold", "Bold", "Black"):
            self.assertTrue(os.path.exists(os.path.join(ROOT, "ios", "marketing", "fonts", f"SourceSans3-{name}.ttf")))

    def test_tab_titles_share_one_style(self):
        for f in ("Features/Activity/MyActivityView.swift", "Features/Casa/CasaView.swift", "Features/Profile/ProfileView.swift",
                  "Features/Lotteries/LotteriesView.swift", "Features/Lotteries/OpeningsView.swift"):
            with open(os.path.join(APP, f), encoding="utf-8") as fh:
                s = fh.read()
            self.assertNotIn(".font(.system(size: 34, weight: .bold))", s, f)
            self.assertIn(".font(.se(36, .bold))", s, f)


if __name__ == "__main__":
    unittest.main()

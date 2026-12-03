"""The glass Profile (owner, 2026-12-02, option C): readable on its own
backdrop in Light, and Turn off alerts a button the size of its words."""
import os, re, unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(*p):
    with open(os.path.join(ROOT, "ios", "FindACrib", *p), encoding="utf-8") as f:
        return f.read()


def lum(h):
    c = [((h >> s) & 255) / 255 for s in (16, 8, 0)]
    c = [x / 12.92 if x <= 0.03928 else ((x + 0.055) / 1.055) ** 2.4 for x in c]
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]


def contrast(a, b):
    lo, hi = sorted((lum(a), lum(b)))
    return (hi + 0.05) / (lo + 0.05)


class GlassProfile(unittest.TestCase):
    def setUp(self):
        self.src = read("Features", "Profile", "ProfileView.swift")
        self.theme = read("Design", "Theme.swift")

    def colour(self, name, mode):
        m = re.search(rf"static let {name}\s*=\s*Color\(light: 0x([0-9A-Fa-f]{{6}}), dark: 0x([0-9A-Fa-f]{{6}})\)", self.theme)
        return int(m.group(1 if mode == "light" else 2), 16)

    def test_links_and_lines_read_on_the_light_backdrop(self):
        light = re.search(r": \[\.init\(color: Color\(hex: 0x([0-9A-Fa-f]{6})\), location: 0\), \.init\(color: Color\(hex: 0x([0-9A-Fa-f]{6})\), location: 1\)\]", self.src)
        for bg in (int(light.group(1), 16), int(light.group(2), 16)):
            for name in ("royalInk", "ink2", "ink3", "badInk"):
                self.assertGreaterEqual(contrast(self.colour(name, "light"), bg), 4.5, f"{name} on {bg:06X}")

    def test_links_read_on_the_graphite(self):
        dark = re.search(r"\? \[\.init\(color: Color\(hex: 0x([0-9A-Fa-f]{6})\), location: 0\)", self.src)
        for bg in (int(dark.group(1), 16), 0x232427, 0x151618, 0x111213):
            for name in ("royalInk", "ink2", "ink3", "badInk"):
                self.assertGreaterEqual(contrast(self.colour(name, "dark"), bg), 4.5, f"{name} on {bg:06X}")

    def test_the_cards_red_reads_on_the_frosted_card(self):
        self.assertIn("Color(hex: 0xFCA5A5)", self.src)
        self.assertGreaterEqual(contrast(0xFCA5A5, 0x4A4C4F), 4.5, "the card's lightest point over the top of the page")

    def test_turn_off_hugs_its_words(self):
        row = self.src[self.src.index("Button { confirmTurnOff = true }"):]
        row = row[:row.index('.accessibilityIdentifier("profile-alerts-off")')]
        self.assertNotIn("Spacer()", row, "the space goes outside the button")


if __name__ == "__main__":
    unittest.main()

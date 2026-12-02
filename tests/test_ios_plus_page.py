#!/usr/bin/env python3
"""The iPhone app's Plus page and Profile's Plus card (owner, 2026-11-28: a
dark page with the app icon as a tilted tile, one line per perk, a plan card
and one white button). A simulator run sees the layout
(testPaywallAIPerksNoInvite, testProfilePlusCardOpensThePaywall, the audit);
these hold what it cannot: the billing words App Review requires, the colour
arithmetic, and the translations."""
import json
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
IOS = os.path.join(ROOT, "ios")


def read(rel):
    with open(os.path.join(IOS, rel), encoding="utf-8") as f:
        return f.read()


def luminance(rgb):
    def lin(c):
        c /= 255
        return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4
    return 0.2126 * lin(rgb >> 16 & 255) + 0.7152 * lin(rgb >> 8 & 255) + 0.0722 * lin(rgb & 255)


def contrast(a, b):
    hi, lo = sorted((luminance(a), luminance(b)), reverse=True)
    return (hi + 0.05) / (lo + 0.05)


def over(top, alpha, bottom):
    """`top` at `alpha` painted on `bottom`."""
    mix = lambda s: round(alpha * (top >> s & 255) + (1 - alpha) * (bottom >> s & 255))
    return mix(16) << 16 | mix(8) << 8 | mix(0)


WHITE, NIGHT = 0xFFFFFF, 0x13181B


class PlusPage(unittest.TestCase):
    def setUp(self):
        self.src = read("FindACrib/Features/Profile/PaywallView.swift")

    def test_the_billing_words_are_all_still_there(self):
        """Apple 3.1.2: price, the trial's end, renewal, how to cancel, and the
        two links, on the page that sells the subscription."""
        for words in (
            "The first \\($0) costs nothing; \\(plus.priceText) is charged to your Apple Account when it ends unless you cancel at least 24 hours before. ",
            "Payment is charged to your Apple Account at confirmation. ",
            "The subscription renews automatically each month at \\(plus.priceText) unless cancelled at least 24 hours before the end of the current period. Manage or cancel in Settings › Apple Account › Subscriptions.",
        ):
            self.assertIn(f'String(localized: "{words}")', self.src)
        self.assertIn('Button("Terms of Use") { openURL(PlusStore.termsURL) }', self.src)
        self.assertIn('Button("Privacy Policy") { openURL(PlusStore.privacyURL) }', self.src)
        self.assertIn("plus.restore()", self.src)

    def test_the_billed_price_is_the_biggest_number_on_the_plan(self):
        card = self.src[self.src.index("private var planCard"):self.src.index("private func pill")]
        price = int(re.search(r"Text\(verbatim: plus\.priceText\)\.font\(\.se\((\d+)", card).group(1))
        others = [int(n) for n in re.findall(r"\.font\(\.se\((\d+)", card)]
        self.assertEqual(price, max(others), "the amount charged is the largest type on the card")
        trial = int(re.search(r'Text\("\\\(t\) on us"\)\.font\(\.se\((\d+)', card).group(1))
        self.assertLess(trial, price, "the trial tag is smaller than the price")

    def test_nothing_is_called_free(self):
        for literal in re.findall(r'"((?:[^"\\]|\\.)*)"', self.src):
            self.assertNotRegex(literal, r"(?i)\bfree\b", literal)

    def test_one_button_per_state(self):
        cta = self.src[self.src.index("private var cta"):self.src.index("private var disclosures")]
        for ident in ("paywall-done", "paywall-sign-in", "paywall-subscribe"):
            self.assertEqual(cta.count(f'id: "{ident}"'), 1, ident)
        self.assertIn('.accessibilityIdentifier("paywall-trial")', cta)
        self.assertLess(cta.index("planCard"), cta.index('"paywall-sign-in"'), "the plan sits above the button")

    def test_the_tapped_perk_still_leads(self):
        self.assertIn("if let lead { leadCard(lead) }", self.src)
        self.assertIn("ForEach(Self.perks.filter { $0.id != lead?.id }) { perkRow($0) }", self.src)
        self.assertIn('String(localized: "WHAT YOU TAPPED")', self.src)

    def test_the_page_does_not_pin_a_colour_scheme(self):
        self.assertNotIn("preferredColorScheme", self.src)
        self.assertNotIn("colorScheme, .dark", self.src)

    def test_the_sign_in_shades_leave_room_for_glass(self):
        """Glass lightens what is behind it; the deeper shades keep white
        well past 4.5:1 (7:1 and up) before it does."""
        for hexv in re.findall(r"deep \? 0x([0-9A-F]{6})", self.src):
            self.assertGreaterEqual(contrast(WHITE, int(hexv, 16)), 7, hexv)

    def test_white_type_reads_on_every_colour_of_the_page(self):
        stops = [int(h, 16) for line in re.findall(r"\.init\(color: Color\(hex: ([^)]*)\)", self.src)
                 for h in re.findall(r"0x([0-9A-Fa-f]{6})", line)]
        self.assertGreaterEqual(len(stops), 5, "the backdrop's colours")
        self.assertIn("static let night = Color(hex: 0x13181B)", self.src)
        for bg in stops + [NIGHT]:
            self.assertGreaterEqual(contrast(WHITE, bg), 4.5, f"white on {bg:06X}")

    def test_dimmed_type_reads_on_the_dark_half(self):
        for alpha in sorted({float(a) for a in re.findall(r"\.white\.opacity\((0\.\d+)\)\)", self.src) if float(a) >= 0.5}):
            self.assertGreaterEqual(contrast(over(WHITE, alpha, NIGHT), NIGHT), 4.5, f"white at {alpha} on the dark page")
        aqua = int(re.search(r"static let aqua = Color\(hex: 0x([0-9A-Fa-f]{6})\)", self.src).group(1), 16)
        self.assertGreaterEqual(contrast(aqua, NIGHT), 4.5, "links on the dark page")
        ink = int(re.search(r"static let nightInk = Color\(hex: 0x([0-9A-Fa-f]{6})\)", self.src).group(1), 16)
        self.assertGreaterEqual(contrast(ink, WHITE), 4.5, "the white button's words")
        # Profile's Plus chip (glass Profile, 2026-12-02): white on both ends of its fill.
        profile = read("FindACrib/Features/Profile/ProfileView.swift")
        ends = re.search(r"let chip = LinearGradient\(colors: \[Color\(hex: 0x([0-9A-Fa-f]{6})\), Color\(hex: 0x([0-9A-Fa-f]{6})\)\]", profile)
        for h in ends.groups():
            self.assertGreaterEqual(contrast(WHITE, int(h, 16)), 4.5, f"the price on the Plus chip's {h}")
        self.assertNotIn("Self.night.shadow(", self.src, "no shadow over the last perk")

    def test_the_tile_picture_ships(self):
        folder = os.path.join(IOS, "FindACrib/Resources/Assets.xcassets/PlusTile.imageset")
        with open(os.path.join(folder, "Contents.json"), encoding="utf-8") as f:
            listed = {i.get("filename") for i in json.load(f)["images"]}
        for name in ("plus-tile@2x.png", "plus-tile@3x.png"):
            self.assertIn(name, listed)
            self.assertTrue(os.path.getsize(os.path.join(folder, name)) > 1000, name)
        self.assertIn('Image("PlusTile")', self.src)


class ProfilePlusCard(unittest.TestCase):
    def setUp(self):
        self.profile = read("FindACrib/Features/Profile/ProfileView.swift")
        self.src = read("FindACrib/Features/Profile/PaywallView.swift")

    def test_only_an_account_without_plus_gets_the_price(self):
        # The glass Profile (owner, 2026-12-02): a Plus row in the card, the
        # ON chip for a member, the price (which opens the Plus page) for
        # everyone else; the UI tests' --plus-card-demo shows it signed out.
        a = self.profile.index("if auth.hasPlus {", self.profile.index("private var plusRow"))
        price = self.profile.index('.accessibilityIdentifier("get-plus")')
        self.assertLess(a, price, "the price is the else of 'has Plus'")
        self.assertIn('Text("ON")', self.profile)
        self.assertIn("await plus.manage()", self.profile)
        self.assertIn('CommandLine.arguments.contains("--plus-card-demo")', self.profile)

    def test_the_button_keeps_its_name_and_states_the_price(self):
        self.assertIn('.accessibilityLabel(Text("Go Plus · \\(plus.priceText)/mo"))', self.profile)
        self.assertIn('Text("Real-time alerts, AI help and more…")', self.profile)


class SignInPage(unittest.TestCase):
    """Sign-in in the Plus page's style (owner, 2026-11-28)."""

    def setUp(self):
        self.src = read("FindACrib/Features/Profile/EmailSignInView.swift")

    def test_one_dark_page_without_pinning_the_app(self):
        self.assertIn(".background(PlusBackdrop(fade: 0.48, glow: 0, deep: true).ignoresSafeArea())", self.src)
        self.assertIn(".environment(\\.colorScheme, .dark)", self.src)
        self.assertNotIn("preferredColorScheme", self.src)
        self.assertIn(".modifier(SignInPage())", self.src)

    def test_the_bar_is_dark_too(self):
        """iOS 26 draws Cancel on glass and fades the page under the bar; on a
        light sheet both were light (white Cancel on light glass)."""
        self.assertIn(".modifier(TallSheetOnIPad())\n            // The bar too", self.src)
        comments = read("FindACrib/Features/Detail/CommentsSheet.swift")
        self.assertIn(".environment(\\.colorScheme, auth.isSignedIn ? scheme : .dark)", comments)
        chat = read("FindACrib/Features/Casa/BuildingChatView.swift")
        self.assertIn(".environment(\\.colorScheme, showsSignIn ? .dark : scheme)", chat)

    def test_every_sign_in_or_up_surface_uses_the_page(self):
        """Every sheet that asks for an account (owner, 2026-11-28): the
        shared sheet, and the two sheets with Apple/Google built in."""
        import glob
        app = os.path.join(IOS, "FindACrib")
        for path in glob.glob(os.path.join(app, "**", "*.swift"), recursive=True):
            with open(path, encoding="utf-8") as f:
                code = f.read()
            rel = os.path.relpath(path, app)
            if "SocialSignInButtons(" in code and rel not in ("Features/Profile/EmailSignInView.swift", "Features/Profile/ProfileView.swift"):
                self.assertIn("SocialSignInButtons(onDark: true)", code, rel)
                self.assertNotIn("SocialSignInButtons()", code, rel)
                self.assertIn(".modifier(SignInPage())", code, rel)
                self.assertNotIn("SEOutlineButton(title: String(localized: \"Sign", code, rel)

    def test_the_controls_tests_and_people_rely_on_are_kept(self):
        for ident in ("email-field", "password-field", "email-submit", "create-account-toggle",
                      "forgot-password", "sign-in-apple", "sign-in-google"):
            self.assertIn(f'.accessibilityIdentifier("{ident}")', self.src, ident)
        self.assertIn('Button("Cancel") { dismiss() }', self.src)

    def test_profile_keeps_the_light_buttons(self):
        self.assertIn("SocialSignInButtons(onDark: true)", self.src)
        profile = read("FindACrib/Features/Profile/ProfileView.swift")
        self.assertIn("SocialSignInButtons()", profile)

    def test_the_tile_steps_aside_while_typing(self):
        self.assertIn("if focus == nil && !promo {", self.src)
        self.assertIn("ToolbarItem(placement: .principal) { PlusWordmark(size: 19, tagged: purpose == .plus) }", self.src)

    def test_the_plus_tag_only_for_plus(self):
        self.assertIn("tagged: purpose == .plus", self.src)

    def test_promise_boxes_are_solid_and_white(self):
        """Only on the dark pages now: a see-through box over the gradient
        failed the contrast audit (2026-11-28)."""
        self.assertNotIn("SE.royalInk.opacity(0.08)", self.src)
        self.assertEqual(self.src.count("fill(PaywallView.night.opacity(0.88))"), 5)
        self.assertGreaterEqual(contrast(WHITE, over(NIGHT, 0.88, 0x2F58CF)), 4.5)

    def test_google_dark_button_colours(self):
        """Google's dark button: #131314 fill, #8E918F outline, #E3E3E3 text."""
        for hexv in ("0x131314", "0x8E918F", "0xE3E3E3"):
            self.assertIn(hexv, self.src)
        self.assertGreaterEqual(contrast(0xE3E3E3, 0x131314), 4.5)


class Translations(unittest.TestCase):
    NEW = ("Monthly", "/mo", "Cancel anytime", "%@ on us", "Real-time alerts, AI help and more…", "Go Plus · %@/mo")

    def test_the_new_words_are_translated(self):
        with open(os.path.join(IOS, "Shared", "Localizable.xcstrings"), encoding="utf-8") as f:
            cat = json.load(f)["strings"]
        for key in self.NEW:
            self.assertIn(key, cat, f"{key!r} is in the string catalog")
            for lang in ("es", "ko", "zh-Hans", "zh-Hant"):
                unit = cat[key].get("localizations", {}).get(lang, {}).get("stringUnit", {})
                self.assertTrue(unit.get("value"), f"{key!r} has a {lang} translation")
                self.assertEqual(unit.get("state"), "translated", f"{key!r} in {lang} was reviewed, not machine output")
                self.assertNotRegex(unit["value"], r"(?i)\b(gratis|free)\b", f"{key!r} in {lang}")


if __name__ == "__main__":
    unittest.main()

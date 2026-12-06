import UIKit
import XCTest

/// Profile, sign-in and Plus: language, tools, the paywall, banners.
/// Part of FindACribUITests (one class, split by screen on 2026-12-05;
/// the test ids stay FindACribUITests/FindACribUITests/test…).
extension FindACribUITests {
    /// App Review 4.8: a third-party login must come with an equivalent that
    /// can hide the user's email. Signed out, the profile offers Sign in with
    /// Apple first, then Google, then email. Build 14 shipped without the
    /// Apple button and was rejected for exactly this.
    func testSignInOffersAppleFirst() throws {
        app.launch()
        XCTAssertTrue(app.buttons["tab-Profile"].waitForExistence(timeout: 20))
        app.buttons["tab-Profile"].tap()
        let apple = app.buttons["sign-in-apple"], google = app.buttons["sign-in-google"], email = app.buttons["sign-in-email"]
        XCTAssertTrue(apple.waitForExistence(timeout: 10), "Sign in with Apple must be offered")
        XCTAssertTrue(google.exists && email.exists)
        XCTAssertLessThan(apple.frame.minY, google.frame.minY, "Apple sits above Google")
        XCTAssertTrue(apple.label.contains("Apple"))
    }

    /// The Google button shows Google's own "G" (owner, 2026-12-06: "the
    /// Google logo is a bit messed up"; it was drawn from circle arcs and came
    /// out as a striped ring). Read off the screen: all four brand colours
    /// are there, red on top, green at the bottom, yellow left, blue right.
    /// A missing asset draws nothing and would pass every other test.
    func testTheGoogleButtonShowsGooglesLogo() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "lotteries"]
        app.launch()
        let signup = app.buttons["lotteries-signup"]
        XCTAssertTrue(signup.waitForExistence(timeout: 30))
        signup.tap()
        let google = app.buttons["sign-in-google"]
        XCTAssertTrue(google.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 0.8)   // the sheet settles
        let shot = app.screenshot()
        let image = shot.image, s = image.scale, f = google.frame
        let cg = try XCTUnwrap(image.cgImage?.cropping(to: CGRect(x: f.minX * s, y: f.minY * s, width: f.width * s, height: f.height * s).integral))
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        // Where each brand colour sits: its pixel count and centre.
        let brand: [(name: String, r: Int, g: Int, b: Int)] = [("red", 0xEA, 0x43, 0x35), ("yellow", 0xFB, 0xBC, 0x05), ("green", 0x34, 0xA8, 0x53), ("blue", 0x42, 0x85, 0xF4)]
        var n = [String: Int](), sx = [String: Int](), sy = [String: Int]()
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                for c in brand where abs(Int(px[i]) - c.r) < 28 && abs(Int(px[i + 1]) - c.g) < 28 && abs(Int(px[i + 2]) - c.b) < 28 {
                    n[c.name, default: 0] += 1; sx[c.name, default: 0] += x; sy[c.name, default: 0] += y
                }
            }
        }
        let a = XCTAttachment(screenshot: shot); a.name = "google-button"; a.lifetime = .keepAlways; add(a)
        for c in brand { XCTAssertGreaterThan(n[c.name] ?? 0, 20, "the G shows Google's \(c.name)") }
        guard brand.allSatisfy({ (n[$0.name] ?? 0) > 0 }) else { return }
        func cx(_ k: String) -> Double { Double(sx[k]!) / Double(n[k]!) }
        func cy(_ k: String) -> Double { Double(sy[k]!) / Double(n[k]!) }
        XCTAssertLessThan(cy("red"), cy("green"), "red is the top of the G, green the bottom")
        XCTAssertLessThan(cx("yellow"), cx("blue"), "yellow is the left of the G, blue the right")
        XCTAssertLessThan(cy("red"), cy("blue"), "blue is the bar and lower right, under the red")
        // One 18 pt logo, not colour spread across the button.
        let xs = brand.map { cx($0.name) }
        XCTAssertLessThan(xs.max()! - xs.min()!, 18 * Double(s), "the four colours belong to one small logo")
    }

    /// Signed in without Plus, the alerts banner's place shows Plus: it opens
    /// the Plus page, and its ✕ hides it (owner, 2026-12-03).
    func testPlusBannerOpensPlusAndHidesForAWeek() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--plus-banner-demo", "--reset-plus-banner"]
        app.launch()
        let banner = app.buttons["search-plus"]
        XCTAssertTrue(banner.waitForExistence(timeout: 30), "Search shows Get Plus")
        XCTAssertFalse(app.buttons["search-lottery-alerts"].exists, "instead of the alerts banner")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "plus-banner"; shot.lifetime = .keepAlways; add(shot)
        banner.tap()
        XCTAssertTrue(app.buttons["paywall-close"].waitForExistence(timeout: 10), "the Plus page opens")
        app.buttons["paywall-close"].tap()
        let x = app.buttons["search-plus-dismiss"]
        XCTAssertTrue(x.waitForExistence(timeout: 5))
        x.tap()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 5), "the ✕ hides it")
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--plus-banner-demo"]
        app.launch()
        XCTAssertTrue(app.buttons["search-button"].waitForExistence(timeout: 30))
        XCTAssertFalse(banner.exists, "still hidden after a relaunch")
    }

    /// Turn off alerts sits in Profile only while alerts are on (2026-10-13).
    func testProfileHasNoTurnOffWithoutAlerts() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "profile"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Profile"].waitForExistence(timeout: 20))
        for _ in 0..<4 { app.swipeUp() }
        XCTAssertFalse(app.buttons["profile-alerts-off"].exists, "nothing to turn off without alerts")
        // Signed out, "Sign in to set up" is a link to the alerts sign-in (owner, 2026-10-15).
        let signIn = app.buttons["profile-alerts-signin"]
        for _ in 0..<4 where !signIn.isHittable { app.swipeDown() }
        XCTAssertTrue(signIn.isHittable, "Alerts offers a sign-in link")
        signIn.tap()
        add(XCTAttachment(screenshot: app.screenshot()))
        XCTAssertTrue(app.descendants(matching: .any)["alerts-promise-box"].waitForExistence(timeout: 5), "it opens the alerts sign-in")
    }

    /// Profile › Language switches the app's language in place, no trip to
    /// Settings (owner, 2026-10-17), and "iPhone setting" switches it back.
    func testProfileLanguageSwitchesInApp() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "profile"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Profile"].waitForExistence(timeout: 20))
        var row = app.buttons["profile-language"]
        app.openProfileSection("look", showing: row)
        for _ in 0..<8 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.isHittable, "Profile shows a Language row")
        XCTAssertTrue(row.label.contains("English"), "it names the app's language: \(row.label)")
        row.tap()
        XCTAssertTrue(app.buttons["Español"].waitForExistence(timeout: 5), "the menu lists Spanish")
        app.buttons["Español"].tap()
        XCTAssertTrue(app.staticTexts["Perfil"].waitForExistence(timeout: 10), "the app is in Spanish without a relaunch")
        add(XCTAttachment(screenshot: app.screenshot()))
        // Kept across launches.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Perfil"].waitForExistence(timeout: 20), "Spanish sticks after a relaunch")
        row = app.buttons["profile-language"]
        app.openProfileSection("look", showing: row)
        for _ in 0..<8 where !row.isHittable { app.swipeUp() }
        row.tap()
        XCTAssertTrue(app.buttons["Ajuste del iPhone"].waitForExistence(timeout: 5))
        app.buttons["Ajuste del iPhone"].tap()
        XCTAssertTrue(app.staticTexts["Profile"].waitForExistence(timeout: 10), "back to the phone's English")
    }

    /// The app's Plus paywall: Plus is the AI features, real-time alerts and
    /// agent phone numbers (plus no ads) — and NO invite-a-friend route
    /// (App Review 3.1.1; referrals live on the website).
    func testPaywallAIPerksNoInvite() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--paywall"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Search in plain words"].waitForExistence(timeout: 15), "the Plus paywall opens with its perks")
        // Broker fee check, Agent phone numbers and Lease review promoted
        // (owner, 2026-10-12), under the header "Your apartment hunt, with AI".
        XCTAssertTrue(app.staticTexts["Your apartment hunt, with AI"].exists, "the paywall header")
        for perk in ["Real-time alerts", "Broker fee check", "Agent phone numbers", "Lease review", "No ads"] {
            XCTAssertTrue(app.staticTexts[perk].exists, "paywall perk missing: \(perk)")
        }
        // Scope to the paywall sheet: Profile (behind it) has its own "Saved
        // searches" row, which is not a paywall perk (build 104).
        let sheet = app.scrollViews.containing(.staticText, identifier: "Search in plain words").firstMatch
        XCTAssertTrue(sheet.exists, "the paywall's scroll view")
        for gone in ["Is this rent fair?", "Landlord report card", "Ask about this building", "Bedbug records", "Rodent records", "Lottery alerts", "Re-rental alerts", "Saved searches", "Help me apply", "Landlord research", "Folders", "Your lotteries & re-rentals",
                     "Listings, rents and applications — read for you, in plain words."] {
            XCTAssertFalse(sheet.staticTexts[gone].exists, "unlisted perk on the paywall: \(gone)")
        }
        // The page's look (owner, 2026-11-28): one plan card over one button,
        // both on screen without scrolling, and no perk card (nothing was
        // tapped to get here, so every perk is a single line).
        let plan = app.descendants(matching: .any)["paywall-plan"]
        XCTAssertTrue(plan.exists, "the plan card")
        XCTAssertTrue(plan.label.contains("4.99"), "the plan card states the monthly price: \(plan.label)")
        let next = app.buttons["paywall-sign-in"]
        XCTAssertTrue(next.isHittable, "signed out, the one button is the sign-in step")
        XCTAssertLessThan(plan.frame.maxY, next.frame.minY, "the plan sits above the button")
        XCTAssertFalse(app.staticTexts["WHAT YOU TAPPED"].exists, "no tapped perk from Profile")
        XCTAssertTrue(app.buttons["Terms of Use"].exists && app.buttons["Privacy Policy"].exists, "the links App Review looks for")
        XCTAssertFalse(app.buttons["paywall-refer"].exists, "no in-app invite-a-friend button (App Review 3.1.1)")
        XCTAssertFalse(sheet.staticTexts.matching(NSPredicate(format: "label MATCHES[c] %@", Self.freeWord)).firstMatch.exists,
                       "no 'free' wording on the paywall")
    }

    /// Broker fee check and Lease review on the iPhone (owner, 2026-10-12: "we
    /// need broker fee check and lease review on mobile"): both open from
    /// Profile with their forms; the Lease review button waits for a lease.
    func testRenterToolsOpenFromProfile() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "profile"]
        app.launch()
        let broker = app.buttons["profile-broker-fee"]
        let h = app.windows.firstMatch.frame.height
        app.openProfileSection("tools", showing: broker)
        // Clear of the floating tab bar before tapping (as the packet test does).
        for _ in 0..<6 where !broker.isHittable || broker.frame.maxY > h - 140 { app.swipeUp() }
        XCTAssertTrue(broker.waitForExistence(timeout: 20), "Profile lists Broker fee check")
        broker.tap()
        // The form is a lazy list: check what is on its first screen.
        XCTAssertTrue(app.navigationBars["Broker fee check"].waitForExistence(timeout: 10), "the broker fee form opens")
        XCTAssertTrue(app.textFields["broker-rent"].waitForExistence(timeout: 5), "with the amounts to check")
        app.buttons["Close"].tap()
        let lease = app.buttons["profile-lease-review"]
        for _ in 0..<4 where !lease.isHittable || lease.frame.maxY > h - 140 { app.swipeUp() }
        XCTAssertTrue(lease.waitForExistence(timeout: 10), "Profile lists Lease review")
        lease.tap()
        XCTAssertTrue(app.navigationBars["Lease review"].waitForExistence(timeout: 10), "the lease review form opens")
        XCTAssertTrue(app.buttons["lease-pick"].exists, "with a PDF picker")
        let run = app.buttons["lease-run"]
        for _ in 0..<3 where !run.exists { app.swipeUp() }
        XCTAssertTrue(run.exists && !run.isEnabled, "no review until there is a lease to read")
        app.buttons["Close"].tap()
    }

    /// Already have a place? (owner, 2026-10-13): Profile lists the four
    /// renter tools. Signed out, the rights cards load (they're public) and
    /// writing a repair letter asks for an account first; the rent check
    /// waits for both rents; the Renewal coach opens its form.
    func testHomeToolsOpenFromProfileSignedOut() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "profile"]
        app.launch()
        let h = app.windows.firstMatch.frame.height
        func open(_ id: String) {
            let b = app.buttons[id]
            app.openProfileSection("home", showing: b)
            for _ in 0..<8 where !b.isHittable || b.frame.maxY > h - 140 { app.swipeUp() }
            XCTAssertTrue(b.waitForExistence(timeout: 20), "Profile lists \(id)")
            b.tap()
        }
        open("profile-rights")
        XCTAssertTrue(app.navigationBars["Know your rights"].waitForExistence(timeout: 10), "Know your rights opens")
        let card = app.descendants(matching: .any)["rights-card-repairs"]
        for _ in 0..<3 where !card.exists { app.swipeUp() }
        XCTAssertTrue(card.waitForExistence(timeout: 20), "signed out, the rights cards load")
        app.buttons["Close"].tap()
        open("profile-repair")
        XCTAssertTrue(app.navigationBars["Get a repair made"].waitForExistence(timeout: 10), "Get a repair made opens")
        let run = app.buttons["repair-run"]
        for _ in 0..<3 where !run.isHittable { app.swipeUp() }
        run.tap()
        XCTAssertTrue(app.textFields["email-field"].waitForExistence(timeout: 10), "signed out, writing a letter asks for an account")
        app.terminate(); app.launch()
        open("profile-rent-increase")
        XCTAssertTrue(app.navigationBars["Rent increase check"].waitForExistence(timeout: 10), "the rent increase check opens")
        let check = app.buttons["rentup-run"]
        for _ in 0..<3 where !check.exists { app.swipeUp() }
        XCTAssertTrue(check.exists && !check.isEnabled, "no check until both rents are in")
        app.buttons["Close"].tap()
        open("profile-renewal")
        XCTAssertTrue(app.navigationBars["Renewal coach"].waitForExistence(timeout: 10), "the Renewal coach opens")
        app.buttons["Close"].tap()
    }

    /// A paying member with alerts on (--plus-demo + --lotteries-demo): the
    /// Lotteries tab shows no alerts box at all (owner, 2026-10-13) — no
    /// Turn on, no upsell, no manage card. Edit boroughs stays in the header,
    /// and Turn off lives in Profile, asking first.
    func testPlusSubscriberManagesAlertsWithNoUpsell() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "lotteries", "--lotteries-demo", "--plus-demo", "--reset-rt-dismissed"]
        app.launch()
        XCTAssertTrue(app.buttons["lotteries-edit"].waitForExistence(timeout: 30), "Filter stays in the header")
        XCTAssertFalse(app.descendants(matching: .any)["lotteries-alerts-banner"].exists, "no alerts box once alerts are on")
        XCTAssertFalse(app.staticTexts["Your alerts are on"].exists)
        XCTAssertFalse(app.buttons["lotteries-signup"].exists, "no Turn on alerts for someone already subscribed")
        XCTAssertFalse(app.buttons["realtime-upsell"].exists, "nothing to sell a paying member")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Upgrade to Plus'")).firstMatch.exists)
        app.buttons["tab-Profile"].tap()
        let off = app.buttons["profile-alerts-off"]
        let h = app.windows.firstMatch.frame.height
        for _ in 0..<6 where !off.isHittable || off.frame.maxY > h - 140 { app.swipeUp() }
        XCTAssertTrue(off.waitForExistence(timeout: 10), "Turn off alerts lives in Profile")
        off.tap()
        let keep = app.buttons["Keep them"]
        XCTAssertTrue(keep.waitForExistence(timeout: 5), "turning off asks first")
        keep.tap()
        XCTAssertTrue(off.exists, "and Keep them leaves alerts on")
    }

    /// Real-time alerts are Plus (owner, 2026-10-06). A subscriber without Plus
    /// (--lotteries-demo) sees the real-time alerts offer instead
    /// of the alerts prompt; it opens the Plus page on real-time alerts, and
    /// its ✕ hides it for good.
    /// Profile's card for an account without Plus (owner, 2026-11-28): the
    /// dark card with one button, which opens the Plus page. A Plus member
    /// never sees it.
    func testProfilePlusCardOpensThePaywall() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "profile", "--plus-card-demo"]
        app.launch()
        let go = app.buttons["get-plus"]
        XCTAssertTrue(go.waitForExistence(timeout: 15), "the Plus card's button")
        XCTAssertTrue(go.label.contains("4.99"), "the button states the price: \(go.label)")
        XCTAssertTrue(app.staticTexts["Real-time alerts, AI help and more…"].exists, "the card's line")
        go.tap()
        XCTAssertTrue(app.buttons["paywall-close"].waitForExistence(timeout: 10), "the card opens the Plus page")
        XCTAssertTrue(app.staticTexts["Your apartment hunt, with AI"].exists)
        app.buttons["paywall-close"].tap()
        XCTAssertTrue(go.waitForExistence(timeout: 5), "closing returns to Profile")
    }

    /// The glass Profile (owner, 2026-12-02, option C): the Boroughs section
    /// starts open for a subscriber, the rest are folded and open on a tap.
    func testGlassProfileFoldsItsSections() throws {
        func shot(_ name: String) {
            sleep(1)
            let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
        }
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "profile", "--dark", "--lotteries-demo", "--plus-card-demo"]
        app.launch()
        XCTAssertTrue(app.buttons["get-plus"].waitForExistence(timeout: 20), "the Plus row in the glass card")
        let boroughs = app.descendants(matching: .any)["profile-section-alerts"].firstMatch
        XCTAssertTrue(boroughs.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Brooklyn"].waitForExistence(timeout: 10), "Boroughs starts open for a subscriber")
        shot("profile-glass-dark")
        XCTAssertFalse(app.buttons["profile-broker-fee"].exists, "Renter tools starts folded")
        let broker = app.buttons["profile-broker-fee"]
        app.openProfileSection("tools", showing: broker)
        XCTAssertTrue(broker.exists, "and opens on a tap")
        shot("profile-glass-tools-open")
    }

    func testSubscriberSeesRealtimeUpsellAndCanDismissIt() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "lotteries", "--lotteries-demo", "--reset-rt-dismissed"]
        app.launch()
        let upsell = app.buttons["realtime-upsell"]
        XCTAssertTrue(upsell.waitForExistence(timeout: 30), "a subscriber without Plus should be offered real-time alerts")
        XCTAssertFalse(app.buttons["lotteries-signup"].exists, "not the sign-up prompt — they already get alerts")
        upsell.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'WHAT YOU TAPPED'")).firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Real-time alerts"].exists, "the Plus page leads with real-time alerts")
        // Owner, 2026-12-06: lotteries and vouchers come in real time too,
        // and the example is a cheap re-rental, not a $3,661 one.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'housing lotteries and voucher listings'")).firstMatch.exists,
                      "the card says all three kinds of alert come the minute they open")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'studio $1,045'")).firstMatch.exists, "the example is a cheap re-rental")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '$3,661'")).firstMatch.exists, "not the expensive one")
        let card = XCTAttachment(screenshot: app.screenshot()); card.name = "plus-realtime-card"; card.lifetime = .keepAlways; add(card)
        app.buttons["paywall-close"].tap()
        app.buttons["realtime-upsell-dismiss"].tap()
        XCTAssertFalse(app.buttons["realtime-upsell"].waitForExistence(timeout: 2), "dismissed, it goes away")
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "lotteries", "--lotteries-demo"]
        app.launch()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Re-rentals'")).firstMatch.waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["realtime-upsell"].exists, "and it stays gone after a relaunch")
    }
}

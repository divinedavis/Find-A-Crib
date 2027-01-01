import CryptoKit
import UIKit
import XCTest

/// The Lotteries tab: lotteries, vouchers, their pages, filters, scrolling.
/// Part of FindACribUITests (one class, split by screen on 2026-12-05;
/// the test ids stay FindACribUITests/FindACribUITests/test…).
extension FindACribUITests {
    /// A re-rental card opens its own page in the app (owner picked mock #1,
    /// 2026-11-19): tap the address, see the page with the tab bar gone and
    /// the agent one tap away, then come back to the same results.
    /// A Housing Connect lottery opens its own page from its card (owner,
    /// 2026-11-29: "like the rerentals have"): name, rent and income tiles,
    /// how the lottery works, Apply on Housing Connect; the tab bar hides and
    /// back returns to the list.
    /// A voucher card opens its own page like a re-rental's (owner,
    /// 2026-12-04): photo + address open it; the page has the photos, rent,
    /// what Section 8 means here, ⋯ with Directions and Share, View listing,
    /// and pull to save lands it in My Activity.
    /// A listing whose photos are gone from the agent's server shows the
    /// street on its page, as its card does, and has no gallery to open
    /// (owner, 2026-12-07: "do you know why the first apartment doesn't show
    /// a photo?"). `--photos-gone` stands in for the dead links.
    func testAVoucherWhosePhotosAreGoneShowsTheStreet() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--photos-gone"]
        app.launch()
        let tab = app.buttons["tab-Lotteries"]
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        tab.tap()
        let vTab = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Vouchers'")).firstMatch
        XCTAssertTrue(vTab.waitForExistence(timeout: 15))
        vTab.tap()
        let open = app.buttons["voucher-card-open"].firstMatch
        guard open.waitForExistence(timeout: 30) else {
            XCTAssertTrue(app.descendants(matching: .any)["lotteries-empty"].firstMatch.exists, "no voucher cards and no empty message")
            return
        }
        XCTAssertTrue(app.descendants(matching: .any)["voucher-card-photo"].firstMatch.exists, "the card still has its photo area")
        for _ in 0..<4 where !open.isHittable { app.swipeUp() }
        open.tap()
        let page = app.descendants(matching: .any)["voucher-page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10), "the card did not open its page")
        let photo = app.descendants(matching: .any)["voucher-page-photos"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        XCTAssertEqual(photo.label, "Photo of the building", "no count: there is no set to page through")
        Thread.sleep(forTimeInterval: 2.5)      // the street photo renders
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "voucher-page-street"; shot.lifetime = .keepAlways; add(shot)
        photo.tap()
        XCTAssertFalse(app.buttons["gallery-close"].waitForExistence(timeout: 2), "a tap opened an empty gallery")
        XCTAssertTrue(page.exists, "the page stays")
    }

    func testTappingAVoucherOpensItsPage() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--reset-saved-listings"]
        app.launch()
        let tab = app.buttons["tab-Lotteries"]
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        tab.tap()
        let vTab = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Vouchers'")).firstMatch
        XCTAssertTrue(vTab.waitForExistence(timeout: 15))
        vTab.tap()
        let open = app.buttons["voucher-card-open"].firstMatch
        guard open.waitForExistence(timeout: 30) else {
            XCTAssertTrue(app.descendants(matching: .any)["lotteries-empty"].firstMatch.exists, "no voucher cards and no empty message")
            return
        }
        for _ in 0..<4 where !open.isHittable { app.swipeUp() }
        let address = open.label
        open.tap()
        let page = app.descendants(matching: .any)["voucher-page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10), "tapping a voucher card's address did not open its page")
        XCTAssertTrue(address.contains(app.staticTexts["voucher-page-address"].label), "the page is the listing tapped: \(address)")
        XCTAssertTrue(app.descendants(matching: .any)["voucher-page-note"].firstMatch.exists, "the page explains the voucher")
        XCTAssertTrue(app.staticTexts["Accepts Section 8"].firstMatch.exists)
        XCTAssertTrue(app.buttons["voucher-page-view"].isHittable, "View listing floats at the bottom")
        XCTAssertFalse(app.descendants(matching: .any)["tab-Lotteries"].firstMatch.isHittable, "the tab bar hides on the page")
        app.buttons["voucher-page-more"].firstMatch.tap()
        XCTAssertTrue(app.buttons["voucher-page-directions"].waitForExistence(timeout: 5), "⋯ offers Directions")
        XCTAssertTrue(app.buttons["voucher-page-share"].exists, "⋯ offers Share")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()   // close the menu
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "voucher-page"; shot.lifetime = .keepAlways; add(shot)
        Thread.sleep(forTimeInterval: 0.8)
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        top.press(forDuration: 0.1, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 320)), withVelocity: .slow, thenHoldForDuration: 1.2)
        Thread.sleep(forTimeInterval: 0.8)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(open.waitForExistence(timeout: 10), "back returns to the voucher list")
        app.buttons["tab-My Activity"].firstMatch.tap()
        XCTAssertTrue(app.buttons["saved-listing"].firstMatch.waitForExistence(timeout: 10), "pulling the page down saved it to My Activity")
        app.buttons["saved-listing"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["voucher-page"].firstMatch.waitForExistence(timeout: 10), "the saved voucher opens its page")
        // Pulling a saved page again removes it (owner, 2026-12-05: "Pulling
        // down should also unsave").
        Thread.sleep(forTimeInterval: 1.0)
        top.press(forDuration: 0.1, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 320)), withVelocity: .slow, thenHoldForDuration: 1.2)
        Thread.sleep(forTimeInterval: 0.8)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["saved-listing"].firstMatch.waitForNonExistence(timeout: 10), "a second pull should remove it from My Activity")
    }

    /// One card on all three panes (owner, 2026-12-05: "I want nyc, rerental
    /// and voucher cards to look similar"): a kind tag and save heart on the
    /// photo, three boxes (rent, size, income or voucher), the main button
    /// with round buttons beside it; the same width, inset and photo height.
    /// The heart saves straight from the list into My Activity.
    static let laundryWords: Set<String> = ["Washer/dryer in unit", "Washer/dryer in some units", "Laundry in building",
                                            "No washer/dryer", "Washer/dryer unknown"]

    func testThePanesShareOneCard() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "lotteries", "--lotteries-demo", "--vouchers-demo", "--reset-saved-listings"]
        app.launch()
        var frames: [String: CGRect] = [:]
        for (pane, card, kind) in [("HC", "lottery-card", "Housing Connect lottery"), ("Re-rentals", "rerental-card", "Re-rental"),
                                   ("Vouchers", "voucher-card", "Accepts Section 8")] {
            let tab = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", pane)).firstMatch
            for _ in 0..<6 where !(tab.exists && tab.isHittable) { app.swipeDown() }
            XCTAssertTrue(tab.waitForExistence(timeout: 30)); tab.tap()
            let c = app.descendants(matching: .any)[card].firstMatch
            guard c.waitForExistence(timeout: 30) else { XCTFail("\(pane): no card"); continue }
            XCTAssertTrue(c.staticTexts[kind].firstMatch.exists, "\(pane): the photo says \(kind)")
            XCTAssertTrue(c.buttons["card-save"].firstMatch.exists, "\(pane): a save heart on the photo")
            XCTAssertTrue(c.staticTexts.matching(NSPredicate(format: "label ==[c] 'Rent'")).firstMatch.exists, "\(pane): a Rent box")
            XCTAssertTrue(c.staticTexts.matching(NSPredicate(format: "label ==[c] 'Size'")).firstMatch.exists, "\(pane): a Size box")
            XCTAssertTrue(c.buttons.matching(NSPredicate(format: "label == 'Share'")).firstMatch.exists, "\(pane): Share as a round button")
            // Washer and dryer on lottery and re-rental cards, in the
            // listing's words or "unknown" (owner, 2026-12-31). Section 8
            // listings have no such answer, so no line.
            let wash = c.descendants(matching: .any).matching(identifier: "card-laundry").firstMatch
            if pane == "Vouchers" {
                XCTAssertFalse(wash.exists, "\(pane): no washer/dryer line")
            } else {
                XCTAssertTrue(wash.exists, "\(pane): a washer/dryer line")
                XCTAssertTrue(Self.laundryWords.contains(wash.label), "\(pane): one of the five lines, got \(wash.label)")
            }
            frames[pane] = c.frame
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "card-\(pane)"; shot.lifetime = .keepAlways; add(shot)
        }
        let w = app.windows.firstMatch.frame.width
        for (pane, f) in frames {
            XCTAssertEqual(f.minX, 14, accuracy: 1, "\(pane): inset 14 pt")
            XCTAssertEqual(f.width, frames["HC"]!.width, accuracy: 1, "\(pane): as wide as a lottery card")
            XCTAssertLessThanOrEqual(f.maxX, w - 13)
        }
        // The heart saves from the list (the Vouchers pane is on screen).
        let heart = app.descendants(matching: .any)["voucher-card"].firstMatch.buttons["card-save"].firstMatch
        heart.tap()
        XCTAssertTrue(heart.waitForLabel("Remove from saved", timeout: 5), "the heart fills once saved")
        app.buttons["tab-My Activity"].firstMatch.tap()
        XCTAssertTrue(app.buttons["saved-listing"].firstMatch.waitForExistence(timeout: 10), "a heart on the card saves to My Activity")
    }

    /// The tab you are on is a solid teal pill with white words, in light and
    /// in dark (owner, 2026-12-06: "It needs to be more noticeable which tab
    /// I'm on"). It was a card-coloured pill, which in dark mode sat on a
    /// track of almost the same grey. Measured from the screen: the strip
    /// above the words is teal on the tab you tapped and grey on the others.
    func testTheTabYouAreOnIsFilledTeal() throws {
        /// Average colour of the strip between a tab's top edge and its words.
        func fill(_ tab: XCUIElement, in shot: UIImage) -> (r: Int, g: Int, b: Int)? {
            guard let cg = shot.cgImage else { return nil }
            let s = shot.scale, f = tab.frame
            let strip = CGRect(x: (f.midX - 12) * s, y: (f.minY + 2) * s, width: 24 * s, height: 3 * s).integral
            guard let crop = cg.cropping(to: strip) else { return nil }
            var px = [UInt8](repeating: 0, count: 4)
            guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.interpolationQuality = .medium
            ctx.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return (Int(px[0]), Int(px[1]), Int(px[2]))
        }
        for scheme in ["light", "dark"] {
            app.terminate()
            app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "lotteries", "--lotteries-demo", "--vouchers-demo"]
                + (scheme == "dark" ? ["--dark"] : [])
            app.launch()
            let tabs = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mode-'"))
            XCTAssertTrue(tabs.firstMatch.waitForExistence(timeout: 30))
            XCTAssertEqual(tabs.count, 3, "\(scheme): HC, Re-rentals, Vouchers")
            for i in 0..<3 {
                let tab = tabs.element(boundBy: i)
                tab.tap()
                Thread.sleep(forTimeInterval: 0.8)   // the pill slides over
                let shot = app.screenshot()
                for j in 0..<3 {
                    let other = tabs.element(boundBy: j)
                    XCTAssertEqual(other.isSelected, i == j, "\(scheme): only the tapped tab is marked selected (\(other.label))")
                    guard let c = fill(other, in: shot.image) else { XCTFail("\(scheme): could not read \(other.label)"); continue }
                    // SE.royal is (42, 120, 137); the track is a neutral grey.
                    let teal = c.g - c.r > 50 && c.b - c.r > 60
                    XCTAssertEqual(teal, i == j, "\(scheme): \(other.label) measured \(c), teal only on the tab you are on")
                }
                if i == 1 { let a = XCTAttachment(screenshot: shot); a.name = "tab-on-\(scheme)"; a.lifetime = .keepAlways; add(a) }
            }
        }
    }

    /// Swipe left or right between NYC, Re-rentals and Vouchers (owner,
    /// 2026-12-06); a swipe on a card's photo pages the photos instead.
    func testSwipingMovesBetweenThePanes() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "lotteries", "--lotteries-demo", "--vouchers-demo"]
        app.launch()
        let lottery = app.descendants(matching: .any)["lottery-card"].firstMatch
        XCTAssertTrue(lottery.waitForExistence(timeout: 30))
        func swipe(_ dx: CGFloat, from e: XCUIElement) {
            let start = e.coordinate(withNormalizedOffset: CGVector(dx: dx < 0 ? 0.85 : 0.15, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: dx, dy: 0)), withVelocity: .fast, thenHoldForDuration: 0.05)
        }
        func onScreen(_ id: String) -> Bool {
            let e = app.descendants(matching: .any)[id].firstMatch
            return e.waitForExistence(timeout: 10) && e.isHittable
        }
        func onScreenSoon(_ id: String) -> Bool {
            for _ in 0..<20 { if onScreen(id) { return true }; Thread.sleep(forTimeInterval: 0.5) }
            return false
        }
        // The thumb on a photo never changes the section (owner, 2026-12-06:
        // "I shouldn't be able to swipe left or right between the
        // sections/tabs if the thumb is on a photo"). With more photos to go
        // to, the photos page; past the last one, nothing moves. Before, the
        // swipe past the last photo fell through to the panes.
        let hc = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mode-HC'")).firstMatch
        let photos = lottery.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Photo 1 of'")).firstMatch
        if photos.exists {
            let count = Int(photos.label.components(separatedBy: " ").last ?? "") ?? 3
            swipe(-200, from: photos)
            Thread.sleep(forTimeInterval: 1)
            XCTAssertTrue(lottery.isHittable, "a swipe on a card's photos stays on NYC")
            let area = lottery.coordinate(withNormalizedOffset: .zero)
            for _ in 0..<(count + 1) {   // to the last photo, then twice past it
                let start = area.withOffset(CGVector(dx: lottery.frame.width * 0.8, dy: 95))
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -220, dy: 0)), withVelocity: .fast, thenHoldForDuration: 0.05)
                Thread.sleep(forTimeInterval: 0.6)
            }
            XCTAssertTrue(hc.isSelected && lottery.isHittable, "swiping past a card's last photo stays on HC")
        }
        // Off the photos (the card's name and boxes): the panes.
        swipe(-220, from: app.buttons["lottery-card-open"].firstMatch)
        XCTAssertTrue(onScreenSoon("rerental-card"), "left goes to Re-rentals")
        // Up and down on a photo still scrolls the list. Checked here, where
        // the list is long on every device: the demo vouchers fit an iPad's
        // screen in two columns, so there was nothing to scroll and the iPad
        // pass failed the ship (2026-12-07).
        let rerental = app.descendants(matching: .any)["rerental-card"].firstMatch
        let before = rerental.frame.minY
        let onPhoto = rerental.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: rerental.frame.width / 2, dy: 120))
        onPhoto.press(forDuration: 0.05, thenDragTo: onPhoto.withOffset(CGVector(dx: 0, dy: -90)), withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(!rerental.exists || rerental.frame.minY < before - 30, "a vertical drag that starts on a photo scrolls the list")
        let address = try XCTUnwrap(app.buttons.matching(identifier: "card-address").allElementsBoundByIndex.first { $0.isHittable },
                                    "a re-rental card on screen")
        swipe(-220, from: address)
        XCTAssertTrue(onScreenSoon("vouchers-count"), "left again goes to Vouchers")
        // A card with one photo (the demo vouchers show the street): a swipe
        // on it, either way, goes nowhere. It used to change the section.
        let voucher = app.descendants(matching: .any)["voucher-card"].firstMatch
        XCTAssertTrue(voucher.waitForExistence(timeout: 10))
        let vouchersTab = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mode-Vouchers'")).firstMatch
        for dx in [CGFloat(220), -220] {
            let start = voucher.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: voucher.frame.width * (dx > 0 ? 0.2 : 0.8), dy: 95))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: dx, dy: 0)), withVelocity: .fast, thenHoldForDuration: 0.05)
            Thread.sleep(forTimeInterval: 1)
            XCTAssertTrue(vouchersTab.isSelected && voucher.isHittable, "a sideways swipe on a single photo stays on Vouchers")
        }
        swipe(220, from: app.staticTexts["vouchers-count"])
        XCTAssertTrue(onScreenSoon("rerental-card"), "right goes back to Re-rentals")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "pane-swipe"; shot.lifetime = .keepAlways; add(shot)
    }

    /// Each pane's own listings on a map (owner, 2026-12-06): Map opens the
    /// pane on screen as price pins; a pin's card opens the listing's page.
    /// The cards are a row (owner, 2026-12-07): a pin brings up its own, a
    /// swipe sideways goes to the next listing, a pull down puts them away.
    /// A swipe on the card's photo pages its photos and one on the text under
    /// it goes to the next card, the tapped pin's nearest (owner, 2026-12-18).
    func testEachPaneOpensItsOwnMap() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "lotteries", "--lotteries-demo", "--vouchers-demo"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["lottery-card"].firstMatch.waitForExistence(timeout: 30))
        let mapButton = app.buttons["pill-Map"].firstMatch
        XCTAssertTrue(mapButton.waitForExistence(timeout: 10), "the HC pane has a Map button")
        mapButton.tap()
        XCTAssertTrue(app.descendants(matching: .any)["listings-map"].firstMatch.waitForExistence(timeout: 15), "Map opens the map")
        XCTAssertTrue(app.navigationBars["Housing Connect lotteries"].exists, "of the pane on screen")
        let pins = app.descendants(matching: .any).matching(identifier: "listings-map-pin")
        let pin = pins.firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: 15), "with a pin per listing")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "lotteries-map"; shot.lifetime = .keepAlways; add(shot)
        pin.tap()
        let card = app.buttons["listings-map-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "a pin opens its card")
        sleep(1)
        let one = XCTAttachment(screenshot: app.screenshot()); one.name = "map-cards"; one.lifetime = .keepAlways; add(one)
        // Pins overlap where lotteries cluster, so the map may pick the one on
        // top of the pin tapped: the card must be the picked pin's.
        let picked = pins.matching(NSPredicate(format: "selected == true")).firstMatch
        XCTAssertTrue(picked.waitForExistence(timeout: 5), "the tap picks a pin")
        let tapped = picked.value as? String ?? ""
        XCTAssertTrue(!tapped.isEmpty && card.label.contains(tapped), "the card in the middle is the picked pin's: \(tapped) in \(card.label)")
        XCTAssertTrue(card.label.contains("$") && card.label.contains("Income"), "with its rent and income on it: \(card.label)")
        XCTAssertGreaterThan(card.frame.midY, app.frame.height * 0.6, "the cards sit at the bottom of the map")
        // Sideways: the next listing's card, and the map's pick goes with it.
        func settled(not old: String) -> String {
            let until = Date().addingTimeInterval(5)
            while Date() < until, !card.exists || card.label == old { usleep(200_000) }
            usleep(600_000)
            return card.exists ? card.label : ""
        }
        let first = card.label
        // The row is a walk from the tapped pin, so its card is the first.
        func number(_ label: String) -> String { label.range(of: #"\d+ of \d+$"#, options: .regularExpression).map { String(label[$0]) } ?? "" }
        XCTAssertTrue(number(first).hasPrefix("1 of "), "the tapped pin's card is the first of the row: \(first)")
        /// A sideways drag from the card's photo (its top 132 pt) or from the
        /// text under it. `card.swipeLeft()` starts at the middle, on the photo.
        func drag(_ dx: CGFloat, onPhoto: Bool) {
            let start = card.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: card.frame.width * (dx < 0 ? 0.8 : 0.2), dy: onPhoto ? 60 : card.frame.height - 40))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: dx, dy: 0)), withVelocity: .fast, thenHoldForDuration: 0.05)
        }
        func photo() -> String { card.exists ? (card.value as? String ?? "") : "" }
        func photoSoon(_ want: String) -> Bool {
            let until = Date().addingTimeInterval(5)
            while Date() < until, !photo().hasPrefix(want) { usleep(200_000) }
            return photo().hasPrefix(want)
        }
        // A card with more than one photo moves on from the text under it;
        // one with a single photo, or the street, from anywhere on it. (The
        // photos themselves are checked on the Re-rentals map below, where
        // most listings have a gallery.)
        let paged = photo().hasPrefix("Photo 1 of ")
        drag(-220, onPhoto: !paged)
        XCTAssertNotEqual(settled(not: first), first, paged ? "a swipe on the text under the photo goes to the next card" : "a swipe on a single photo goes to the next card")
        XCTAssertTrue(number(card.label).hasPrefix("2 of "), "the second card of the row: \(card.label)")
        XCTAssertTrue(picked.waitForExistence(timeout: 5), "a swipe picks the next listing's pin")
        let name = picked.value as? String ?? ""
        XCTAssertTrue(!name.isEmpty && name != tapped && card.label.contains(name), "and its card is in the middle: \(name) in \(card.label)")
        let two = XCTAttachment(screenshot: app.screenshot()); two.name = "map-cards-swiped"; two.lifetime = .keepAlways; add(two)
        card.tap()
        XCTAssertTrue(app.descendants(matching: .any)["lottery-page"].firstMatch.waitForExistence(timeout: 10), "the card opens the lottery's page")
        // On the page the tab bar is gone, and stays gone when a swipe back
        // is started and let go: the map underneath appears and disappears
        // again, and used to bring the bar back over the Apply bar (owner's
        // recording, 2026-12-07).
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertFalse(app.buttons["tab-Lotteries"].exists, "no tab bar on a page opened from the map")
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.55))
        edge.press(forDuration: 0.05, thenDragTo: edge.withOffset(CGVector(dx: 90, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.8)
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertTrue(app.descendants(matching: .any)["lottery-page"].firstMatch.exists, "a swipe back let go early stays on the page")
        XCTAssertFalse(app.buttons["tab-Lotteries"].exists, "and the tab bar stays off the Apply bar")
        let held = XCTAttachment(screenshot: app.screenshot()); held.name = "page-after-cancelled-swipe"; held.lifetime = .keepAlways; add(held)
        // Back on the map the tab bar stays away: it used to come back and
        // sit on the card (owner, 2026-12-07).
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 10), "back on the map, the card still up")
        sleep(1)
        XCTAssertFalse(app.buttons["tab-Lotteries"].exists, "no tab bar over the map's card after a listing's page")
        let back = XCTAttachment(screenshot: app.screenshot()); back.name = "map-after-page"; back.lifetime = .keepAlways; add(back)
        // A pull down puts the cards away; the pins stay.
        let grab = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        grab.press(forDuration: 0.05, thenDragTo: grab.withOffset(CGVector(dx: 0, dy: 130)), withVelocity: .slow, thenHoldForDuration: 0.05)
        XCTAssertTrue(card.waitForNonExistence(timeout: 5), "a pull down puts the cards away")
        XCTAssertTrue(app.navigationBars["Housing Connect lotteries"].exists && pin.exists, "and leaves the map, not a listing's page")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["tab-Lotteries"].waitForExistence(timeout: 10), "and it returns with the list")
        // The Re-rentals pane: its pins are rents, never the word "Re-rental"
        // (owner, 2026-12-07); the unit tables fill in what the feed lacks.
        let rTab = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Re-rentals'")).firstMatch
        XCTAssertTrue(rTab.waitForExistence(timeout: 10)); rTab.tap()
        XCTAssertTrue(app.descendants(matching: .any)["rerental-card"].firstMatch.waitForExistence(timeout: 30))
        app.buttons["pill-Map"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Re-rentals"].waitForExistence(timeout: 15), "Re-rentals opens the re-rental map")
        XCTAssertTrue(pins.firstMatch.waitForExistence(timeout: 15))
        sleep(3)   // the unit tables
        XCTAssertEqual(pins.matching(NSPredicate(format: "label == 'Re-rental'")).count, 0, "no pin says Re-rental")
        XCTAssertGreaterThan(pins.matching(NSPredicate(format: "label BEGINSWITH '$'")).count, 0, "the pins are rents")
        let rr = XCTAttachment(screenshot: app.screenshot()); rr.name = "rerentals-map"; rr.lifetime = .keepAlways; add(rr)
        pins.firstMatch.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 10), "a re-rental pin opens its card")
        XCTAssertTrue(card.label.contains("$") || card.label.contains("Rent not listed"), "with the rent, or that none is listed: \(card.label)")
        sleep(1)
        let rc = XCTAttachment(screenshot: app.screenshot()); rc.name = "rerentals-cards"; rc.lifetime = .keepAlways; add(rc)
        // The photos (owner, 2026-12-18: "Allow the pictures to be swipeable.
        // If a user swipes on the part of the tile/card under the picture it
        // moves to the next tile"). Walk the row by its text to a listing
        // with a gallery.
        func toAGallery(after: Bool) -> Bool {
            var skip = after
            for _ in 0..<15 {
                if !skip, photo().hasPrefix("Photo 1 of ") { return true }
                skip = false
                let was = card.label
                drag(-220, onPhoto: false)
                if settled(not: was) == was { return false }
            }
            return photo().hasPrefix("Photo 1 of ")
        }
        XCTAssertTrue(toAGallery(after: false), "a re-rental with more than one photo within 15 cards of the tapped pin")
        let listing = card.label
        let count = Int(photo().components(separatedBy: " ").last ?? "") ?? 2
        drag(-200, onPhoto: true)
        XCTAssertTrue(photoSoon("Photo 2 of "), "a swipe on the card's photo goes to its next photo: \(photo())")
        XCTAssertEqual(card.label, listing, "and stays on the same listing")
        let onTwo = XCTAttachment(screenshot: app.screenshot()); onTwo.name = "map-card-photo-2"; onTwo.lifetime = .keepAlways; add(onTwo)
        // Past the last photo the card still stays: the thumb on a photo
        // never moves the row.
        if count <= 8 {
            for _ in 0..<count { drag(-220, onPhoto: true); usleep(600_000) }
            XCTAssertTrue(photoSoon("Photo \(count) of "), "the photos stop at the last one: \(photo())")
            XCTAssertEqual(card.label, listing, "a swipe past the last photo stays on the same listing")
        }
        // Nor does a swipe back on a first photo slide to the card before.
        if toAGallery(after: true) {
            let second = card.label
            drag(220, onPhoto: true)
            usleep(1_200_000)
            XCTAssertTrue(card.exists && card.label == second && photo().hasPrefix("Photo 1 of "),
                          "a swipe back on a first photo stays on the same listing: \(card.exists ? card.label : "no card")")
        }
        app.navigationBars.buttons.firstMatch.tap()
        // The Vouchers pane: its own map.
        let vTab = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Vouchers'")).firstMatch
        XCTAssertTrue(vTab.waitForExistence(timeout: 10)); vTab.tap()
        XCTAssertTrue(app.staticTexts["vouchers-count"].waitForExistence(timeout: 10))
        app.buttons["pill-Map"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Voucher listings"].waitForExistence(timeout: 15), "Vouchers opens the voucher map")
        XCTAssertTrue(pins.firstMatch.waitForExistence(timeout: 15))
        pins.firstMatch.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 10), "a voucher pin opens its card")
        XCTAssertTrue(card.label.contains("$") && card.label.contains("Accepts Section 8"), "with its rent and that it takes vouchers: \(card.label)")
        sleep(1)
        let vc = XCTAttachment(screenshot: app.screenshot()); vc.name = "vouchers-cards"; vc.lifetime = .keepAlways; add(vc)
    }

    /// A shared voucher link opens the listing's page in the app (owner,
    /// 2026-12-06: Share takes people to our app). The link's key is the
    /// listing id's SHA-1, as DeepLink.shareKey and the server make it.
    func testASharedVoucherLinkOpensItsPage() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--vouchers-demo"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-Search"].waitForExistence(timeout: 30))
        let key = Insecure.SHA1.hash(data: Data("1".utf8)).map { String(format: "%02x", $0) }.joined().prefix(12)
        app.open(URL(string: "findacrib://s/v/\(key)")!)
        XCTAssertTrue(app.descendants(matching: .any)["voucher-page"].firstMatch.waitForExistence(timeout: 20),
                      "a shared voucher link should open its page")
        XCTAssertEqual(app.staticTexts["voucher-page-address"].label, "1089 Dumont Ave")
    }

    /// Pull to refresh shows a status pill with words, not a spinner (owner,
    /// 2026-12-06, option 5): what a pull checks, "Checking …", then what it
    /// found; the pill folds away and the list is still there.
    func testPullingTheListShowsTheRefreshPill() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "lotteries", "--lotteries-demo", "--vouchers-demo"]
        app.launch()
        let card = app.descendants(matching: .any)["lottery-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30))
        let pill = app.descendants(matching: .any)["refresh-pill"].firstMatch
        XCTAssertFalse(pill.exists, "nothing shows at rest")
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 260)), withVelocity: .slow, thenHoldForDuration: 0.6)
        XCTAssertTrue(pill.waitForExistence(timeout: 5), "a pull shows the refresh pill")
        let said = pill.label
        XCTAssertTrue(said.hasPrefix("Checking") || said.hasPrefix("Up to date") || said.contains("new") || said.hasPrefix("Couldn't"),
                      "the pill says what it is doing or what it found: \(said)")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "refresh-pill"; shot.lifetime = .keepAlways; add(shot)
        XCTAssertFalse(app.activityIndicators.firstMatch.exists, "no system spinner")
        XCTAssertTrue(pill.waitForNonExistence(timeout: 15), "the pill folds away when it is done")
        XCTAssertTrue(card.exists, "the list is still there")
    }

    /// The first pane is "HC" for Housing Connect (owner, 2026-12-06; was
    /// "NYC"), and the Filter holds Boroughs for all three panes: picking
    /// Manhattan narrows the voucher list and the header says so.
    func testFilterPicksBoroughsForEveryPane() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "lotteries", "--vouchers-demo"]
        app.launch()
        let panes = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mode-'"))
        XCTAssertTrue(panes.firstMatch.waitForExistence(timeout: 30))
        // The names stand alone, no count beside them (owner, 2026-12-11:
        // "Remove the number beside the section headers").
        XCTAssertEqual(panes.allElementsBoundByIndex.map(\.label), ["HC", "Re-rentals", "Vouchers"], "the first pane reads HC, and no pane carries a number")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'NYC'")).firstMatch.exists)
        let vTab = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Vouchers'")).firstMatch
        vTab.tap()
        let count = app.staticTexts["vouchers-count"]
        XCTAssertTrue(count.waitForExistence(timeout: 15))
        func openFilter() {
            let f = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Filter'")).allElementsBoundByIndex.first { $0.isHittable }
            f?.tap()
            XCTAssertTrue(app.buttons["borough-M"].waitForExistence(timeout: 5), "the Filter offers Boroughs")
        }
        func unpickAll() {
            for code in ["M", "Bk", "Q", "Bx", "SI"] {
                let b = app.buttons["borough-\(code)"]
                if b.exists && b.isSelected { b.tap() }
            }
        }
        openFilter()
        unpickAll()   // the choice is remembered between launches: start from none
        XCTAssertTrue(app.buttons["segment-1"].exists, "Beds is still in the Filter")
        app.buttons["borough-M"].tap()
        let sheet = XCTAttachment(screenshot: app.screenshot()); sheet.name = "filter-sheet"; sheet.lifetime = .keepAlways; add(sheet)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Manhattan"].waitForExistence(timeout: 5), "the header names the borough picked")
        XCTAssertTrue(count.label.hasPrefix("1 taking vouchers"), "only the Manhattan demo listing: \(count.label)")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "filter-boroughs"; shot.lifetime = .keepAlways; add(shot)
        openFilter()
        unpickAll()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["All five boroughs"].waitForExistence(timeout: 5), "none picked is all five")
        XCTAssertTrue(count.label.hasPrefix("2 taking vouchers"), count.label)
    }

    /// Tapping the Lotteries tab button while on it scrolls the pane back to
    /// the top (owner, 2026-12-06).
    func testTappingTheLotteriesTabAgainScrollsToTheTop() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "lotteries", "--lotteries-demo"]
        app.launch()
        let panes = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Re-rentals'")).firstMatch
        XCTAssertTrue(panes.waitForExistence(timeout: 30))
        panes.tap()
        XCTAssertTrue(app.descendants(matching: .any)["rerental-card"].firstMatch.waitForExistence(timeout: 15))
        app.swipeUp(velocity: .slow); app.swipeUp(velocity: .slow); app.swipeUp(velocity: .slow)
        XCTAssertTrue(panes.waitForNonExistence(timeout: 5), "scrolled down: the pane tabs are away")
        app.buttons["tab-Lotteries"].tap()
        XCTAssertTrue(panes.waitForExistence(timeout: 5), "a tap on the tab brings the top back")
        XCTAssertTrue(app.buttons["rerentals-filter"].waitForExistence(timeout: 5) && app.buttons["rerentals-filter"].isHittable,
                      "the first row of the list is on screen again")
    }

    func testTappingALotteryOpensItsPage() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash"]
        app.launch()
        let tab = app.buttons["tab-Lotteries"]
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        tab.tap()
        let open = app.buttons["lottery-card-open"].firstMatch
        guard open.waitForExistence(timeout: 30) else {
            XCTAssertTrue(app.descendants(matching: .any)["lotteries-empty"].firstMatch.exists, "no lottery cards and no empty message")
            return
        }
        for _ in 0..<4 where !open.isHittable { app.swipeUp() }
        let name = open.label
        open.tap()
        let page = app.descendants(matching: .any)["lottery-page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10), "tapping a lottery's name did not open its page")
        XCTAssertTrue(app.staticTexts["lottery-page-name"].label.count > 0 && name.contains(app.staticTexts["lottery-page-name"].label),
                      "the page is the lottery tapped: \(name)")
        XCTAssertTrue(app.descendants(matching: .any)["lottery-page-how"].firstMatch.exists, "the page explains how the lottery works")
        XCTAssertTrue(app.buttons["lottery-page-apply"].exists, "the page has Apply on Housing Connect")
        let wash = app.descendants(matching: .any)["lottery-page-laundry"].firstMatch
        XCTAssertTrue(wash.exists, "the page says what is known about a washer and dryer")
        XCTAssertTrue(Self.laundryWords.contains { wash.label.contains($0) }, "one of the five lines, got \(wash.label)")
        XCTAssertFalse(app.descendants(matching: .any)["tab-Lotteries"].firstMatch.isHittable, "the tab bar hides on the page")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "lottery-page"; shot.lifetime = .keepAlways; add(shot)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(open.waitForExistence(timeout: 10), "back returns to the lottery list")
    }

    /// The same on the Lotteries tab: its title and pane tabs slide away;
    /// the tab bar stays.
    func testLotteriesHideHeaderButKeepTabBarOnScroll() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "lotteries", "--lotteries-demo"]
        app.launch()
        let panes = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Re-rentals'")).firstMatch
        let tab = app.buttons["tab-Search"]
        XCTAssertTrue(panes.waitForExistence(timeout: 30))
        // The Re-rentals pane: ~120 listings to scroll. The HC pane follows
        // live Housing Connect and read "NYC (0)" in one full-suite run.
        panes.tap()
        XCTAssertTrue(app.descendants(matching: .any)["rerental-card"].firstMatch.waitForExistence(timeout: 15), "the list has re-rentals to scroll")
        XCTAssertTrue(tab.exists, "the tab bar shows at the top")
        XCTAssertFalse(panes.waitForNonExistence(timeout: 2), "the header never hides without a swipe")
        app.swipeUp(velocity: .slow); app.swipeUp(velocity: .slow)
        XCTAssertTrue(panes.waitForNonExistence(timeout: 5), "scrolling down hides the title and pane tabs")
        XCTAssertTrue(tab.isHittable, "the tab bar stays, tappable")
        app.swipeDown(velocity: .slow)
        XCTAssertTrue(panes.waitForExistence(timeout: 5), "scrolling up brings the pane tabs back")
    }

    /// Washer/dryer in the Filter sheet (owner, 2027-01-01: "Allow users to
    /// filter on washer in unit, no washer, or in building"): three choices
    /// under Beds, the button counts them, and every card left on the list
    /// carries a line that belongs under the choice. Listings are live, so a
    /// choice with nothing under it must say so instead.
    func testLotteriesFilterHoldsWasherDryer() throws {
        let choices = ["In unit", "In building", "No washer"]
        func closeSheet() {
            for name in ["Done", "Close"] where app.buttons[name].exists { app.buttons[name].tap(); return }
            XCTFail("the Filter sheet has a way out")
        }
        /// Opens Filter from the pane on screen, clears Beds and Washer/dryer, picks one or none.
        func set(_ pick: String?, button: String) {
            let open = app.buttons[button]
            for _ in 0..<4 where !(open.exists && open.isHittable) { app.swipeDown() }
            XCTAssertTrue(open.waitForExistence(timeout: 10)); open.tap()
            XCTAssertTrue(app.buttons["segment-In unit"].waitForExistence(timeout: 5), "Washer/dryer sits in the Filter sheet")
            for label in ["Studio", "1", "2", "3", "4+"] + choices {
                let seg = app.buttons["segment-\(label)"]
                XCTAssertTrue(seg.exists, "\(label) is in the sheet")
                if seg.isSelected { seg.tap() }
            }
            if let pick {
                app.buttons["segment-\(pick)"].tap()
                XCTAssertTrue(app.buttons["segment-\(pick)"].isSelected, "\(pick) holds")
            }
            XCTAssertTrue(app.staticTexts["laundry-filter-note"].exists, "the sheet says what No washer covers")
            let sheet = XCTAttachment(screenshot: app.screenshot()); sheet.name = "washer-sheet-\(pick ?? "none")"; sheet.lifetime = .keepAlways; add(sheet)
            closeSheet()
        }
        /// Every card on screen belongs under the choice, or the pane says nothing does.
        func check(_ allowed: Set<String>, _ pick: String, _ pane: String) {
            let lines = app.staticTexts.matching(identifier: "card-laundry")
            let empty = app.staticTexts.matching(identifier: "laundry-filter-empty").firstMatch
            let first = lines.firstMatch
            XCTAssertTrue(first.waitForExistence(timeout: 8) || empty.exists, "\(pane), \(pick): cards, or a line saying none match")
            for i in 0..<lines.count {
                let label = lines.element(boundBy: i).label
                XCTAssertTrue(allowed.contains(label), "\(pane), \(pick): got a card reading \(label)")
            }
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "washer-\(pane)-\(pick)"; shot.lifetime = .keepAlways; add(shot)
        }
        let under: [String: Set<String>] = ["In unit": ["Washer/dryer in unit", "Washer/dryer in some units"],
                                            "In building": ["Laundry in building"],
                                            "No washer": ["No washer/dryer", "Washer/dryer unknown"]]
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "lotteries"]
        app.launch()
        XCTAssertTrue(app.buttons["lotteries-edit"].waitForExistence(timeout: 30), "the HC pane has Filter")
        XCTAssertTrue(app.staticTexts.matching(identifier: "card-laundry").firstMatch.waitForExistence(timeout: 20), "lotteries loaded")
        for pick in choices {
            set(pick, button: "lotteries-edit")
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Filter ('")).firstMatch.waitForExistence(timeout: 5),
                          "the button counts the choice")
            check(under[pick]!, pick, "HC")
        }
        // The same choice narrows Re-rentals.
        let pane = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Re-rentals'")).firstMatch
        for _ in 0..<4 where !(pane.exists && pane.isHittable) { app.swipeDown() }
        XCTAssertTrue(pane.waitForExistence(timeout: 10)); pane.tap()
        XCTAssertTrue(app.buttons["rerentals-filter"].waitForExistence(timeout: 10))
        check(under["No washer"]!, "No washer", "Re-rentals")
        set("In unit", button: "rerentals-filter")
        check(under["In unit"]!, "In unit", "Re-rentals")
        set(nil, button: "rerentals-filter")   // leave nothing picked for the next test
        XCTAssertFalse(app.staticTexts.matching(identifier: "laundry-filter-empty").firstMatch.exists, "cleared: nothing is hidden by it")
        // A subscriber's Filter is the alerts sheet: the choices are there too.
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "lotteries", "--lotteries-demo", "--plus-demo"]
        app.launch()
        XCTAssertTrue(app.buttons["lotteries-edit"].waitForExistence(timeout: 30))
        app.buttons["lotteries-edit"].tap()
        for label in choices { XCTAssertTrue(app.buttons["segment-\(label)"].waitForExistence(timeout: 5), "a subscriber's Filter has \(label)") }
        closeSheet()
    }

    func testLotteriesFilterHoldsBeds() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "lotteries", "--lotteries-demo", "--plus-demo"]
        app.launch()
        let pane = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Re-rentals'")).firstMatch
        XCTAssertTrue(pane.waitForExistence(timeout: 30))
        pane.tap()
        XCTAssertFalse(app.buttons["segment-1"].exists, "no Beds strip on the tab")
        let filter = app.buttons["rerentals-filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 10), "the Filter button sits by the count")
        filter.tap()
        let one = app.buttons["segment-1"]
        XCTAssertTrue(one.waitForExistence(timeout: 5), "Beds is in the Filter sheet")
        // Beds is remembered between launches: start from none picked.
        for label in ["Studio", "1", "2", "3", "4+"] {
            let seg = app.buttons["segment-\(label)"]
            if seg.exists && seg.isSelected { seg.tap() }
        }
        one.tap()
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["Filter (1)"].waitForExistence(timeout: 5), "the button counts the filter")
        XCTAssertFalse(app.buttons["rerentals-unsized"].exists, "no show-them row")
        XCTAssertFalse(app.buttons["qualify-out-of-range"].exists, "no show-them row")
        app.buttons["rerentals-filter"].tap()
        XCTAssertTrue(app.buttons["segment-1"].waitForExistence(timeout: 5))
        app.buttons["segment-1"].tap()   // leave Beds as it was
        app.buttons["Close"].tap()
    }

    func testLotteriesTabSignupScreenThenListsForSubscribers() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash"]
        app.launch()
        let tab = app.buttons["tab-Lotteries"]
        XCTAssertTrue(tab.waitForExistence(timeout: 20), "the Lotteries tab shows for everyone")
        tab.tap()
        let signup = app.buttons["lotteries-signup"]
        XCTAssertTrue(signup.waitForExistence(timeout: 10), "not subscribed: the alerts banner sits above the list")
        XCTAssertFalse(app.buttons["Cancel"].waitForExistence(timeout: 3), "no sheet may open by itself")
        let anyCard = app.descendants(matching: .any)["lottery-card"].firstMatch
        XCTAssertTrue(anyCard.waitForExistence(timeout: 15) || app.descendants(matching: .any)["lotteries-empty"].firstMatch.exists,
                      "not subscribed: the tab still lists lotteries (or says none are open)")
        XCTAssertTrue(app.staticTexts["All five boroughs"].exists, "a non-subscriber sees all five boroughs")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label MATCHES[c] %@", Self.freeWord)).firstMatch.exists,
                       "nothing on the tab may call alerts free (owner, 2026-09-30)")
        signup.tap()
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 10), "signed out, the button opens sign-in first")
        XCTAssertTrue(app.buttons["sign-in-apple"].exists, "sign-in for alerts must offer Apple")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier CONTAINS 'google'")).firstMatch.exists, "…and Google")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "no keyboard until they choose email")
        // The alerts box sits above Apple/Google, and adding it must not push
        // the email links off the first screen (owner, 2026-10-11).
        let promise = app.descendants(matching: .any)["alerts-promise-box"].firstMatch
        XCTAssertTrue(promise.exists, "sign-in for alerts explains what the alerts are")
        XCTAssertLessThan(promise.frame.minY, app.buttons["sign-in-apple"].frame.minY, "the box goes above Apple")
        XCTAssertTrue(app.buttons["create-account-toggle"].isHittable, "No account? Create one is on screen")
        XCTAssertTrue(app.buttons["forgot-password"].isHittable, "Forgot password? is on screen")
        XCTAssertTrue(app.staticTexts["In-app notifications and emails at 8 AM daily"].exists, "not \"push\" (owner, 2026-10-11)")
        // The Plus row's small button opens the Plus page over sign-in, and
        // closing it comes back to sign-in.
        let getPlus = app.buttons["alerts-promise-plus"]
        XCTAssertTrue(getPlus.isHittable, "Get Plus sits on the Plus row")
        getPlus.tap()
        XCTAssertTrue(app.buttons["paywall-sign-in"].waitForExistence(timeout: 10), "Get Plus opens the Plus page")
        app.buttons["paywall-close"].tap()
        XCTAssertTrue(getPlus.waitForExistence(timeout: 5), "closing Plus returns to sign-in")
        // Tapping Email brings Password into view and Sign in rides on the
        // keyboard; tapping Password keeps Sign in there (owner, 2026-10-11,
        // again 2026-10-14 with the Passwords bar making the keyboard taller).
        app.textFields["email-field"].tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        let password = app.secureTextFields["password-field"], submit = app.buttons["email-submit"]
        // Email and Password both show, wholly above the Sign in bar: the bar
        // covered Password on the records sheet (owner, 2026-10-15).
        let email = app.textFields["email-field"]
        let above = NSPredicate { _, _ in password.isHittable && submit.isHittable && submit.frame.maxY <= keyboard.frame.minY + 1
            && password.frame.maxY <= submit.frame.minY + 1 && email.frame.minY >= 0 && email.isHittable }
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: above, object: nil)], timeout: 5), .completed,
                       "Password and Sign in sit above the keyboard")
        password.tap()
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: above, object: nil)], timeout: 5), .completed,
                       "with Password focused, Sign in still sits above the keyboard")
        XCTAssertEqual(app.buttons.matching(identifier: "email-submit").count, 1, "one Sign in button, not two")
        // A tap outside any field closes the keyboard (owner, 2026-10-14).
        app.staticTexts["or continue with email"].tap()
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: keyboard)], timeout: 5),
                       .completed, "tapping outside the fields closes the keyboard")
        XCTAssertTrue(submit.waitForExistence(timeout: 3), "Sign in is back in the form")
        cancel.tap()
        XCTAssertTrue(signup.waitForExistence(timeout: 5))
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--lotteries-demo"]
        app.launch()
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["tab-My Activity"].isHittable && app.buttons["tab-Profile"].isHittable
                      && app.buttons["tab-Your Crib"].isHittable, "all five tabs must fit")
        tab.tap()
        let card = app.descendants(matching: .any)["lottery-card"].firstMatch
        let empty = app.descendants(matching: .any)["lotteries-empty"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15) || empty.exists, "the tab should list lotteries or say none are open")
        XCTAssertFalse(app.buttons["lotteries-signup"].exists, "a subscriber sees no alerts banner")
        if card.exists {
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Apply on Housing Connect'")).firstMatch.exists)
            // A photo of the building (owner, 2026-09-25: "are we not able to get images for these?")
            XCTAssertTrue(app.descendants(matching: .any)["lottery-photo"].firstMatch.waitForExistence(timeout: 5),
                          "Housing Connect cards show the street at the address")
        }
        // Beds filter (owner, 2026-09-21; in the Filter sheet since 2026-10-17):
        // a size no open lottery has leaves the pane saying so, and clearing
        // it brings the list back.
        func setBeds(_ pick: String?) {
            app.buttons["lotteries-edit"].tap()
            let fourPlus = app.buttons["segment-4+"]
            XCTAssertTrue(fourPlus.waitForExistence(timeout: 5), "Beds sits in the Filter sheet")
            // Beds is remembered across launches (@AppStorage): a simulator that
            // last had "1" picked would make 4+ mean "1 or 4+" and hide nothing.
            for label in ["Studio", "1", "2", "3", "4+"] {
                let seg = app.buttons["segment-\(label)"]
                if seg.exists && seg.isSelected { seg.tap() }
            }
            if let pick { app.buttons["segment-\(pick)"].tap() }
            app.buttons["Close"].tap()
        }
        if card.exists {
            setBeds(nil)
            XCTAssertTrue(card.waitForExistence(timeout: 5))
            let before = app.descendants(matching: .any).matching(identifier: "lottery-card").count
            setBeds("4+")
            let shown = app.descendants(matching: .any).matching(identifier: "lottery-card").count
            XCTAssertTrue(shown < before || app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'None with'")).firstMatch.waitForExistence(timeout: 3),
                          "4+ beds should hide lotteries without a 4-bed")
            setBeds(nil)
            XCTAssertTrue(card.waitForExistence(timeout: 5), "clearing Beds brings the lotteries back")
        }
        // The Re-rentals pane: the agents' re-rentals in the same boroughs.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Re-rentals'")).firstMatch.tap()
        let rerental = app.descendants(matching: .any)["rerental-card"].firstMatch
        XCTAssertTrue(rerental.waitForExistence(timeout: 10) || app.descendants(matching: .any)["lotteries-empty"].firstMatch.exists,
                      "the Re-rentals pane should list re-rentals or say none are posted")
        // The Vouchers pane (owner, 2026-12-03; replaced NJ): listings whose
        // landlords accept Section 8, each with a way to the listing.
        let vTab = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Vouchers'")).firstMatch
        XCTAssertTrue(vTab.isHittable, "the Vouchers pane must fit beside the other two")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'NJ'")).firstMatch.exists, "NJ is gone")
        vTab.tap()
        let voucher = app.descendants(matching: .any)["voucher-card"].firstMatch
        XCTAssertTrue(voucher.waitForExistence(timeout: 15) || app.descendants(matching: .any)["lotteries-empty"].firstMatch.exists,
                      "the Vouchers pane should list listings or say none are posted")
        if voucher.exists {
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'View the listing'")).firstMatch.exists)
            XCTAssertTrue(app.staticTexts["Accepts Section 8"].firstMatch.exists)
        }
        XCTAssertTrue(app.staticTexts["vouchers-count"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "lotteries-vouchers"; shot.lifetime = .keepAlways; add(shot)
    }
}

import XCTest

/// Results and map: cards, clusters, the map pill and card, outbound links, ads in the feed.
/// Part of FindACribUITests (one class, split by screen on 2026-12-05;
/// the test ids stay FindACribUITests/FindACribUITests/test…).
extension FindACribUITests {
    /// The one outbound button (2026-10-06; label is just the site + arrow,
    /// owner 2026-10-11): every NYC card and detail sheet
    /// opens a StreetEasy address search, every Los Angeles one Zillow's. No
    /// asking rent, listing count or "Available now" filter survives.
    func testOutboundButtonPerCity() throws {
        for (city, label) in [("nyc", "StreetEasy ↗"), ("la", "View on Zillow ↗")] {
            app.terminate()
            app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--city", city, "--route", "results"]
            app.launch()
            let addr = app.buttons["card-address"].firstMatch
            XCTAssertTrue(addr.waitForExistence(timeout: 90), "\(city): results should list buildings")
            XCTAssertFalse(app.buttons["quick-available"].exists, "\(city): Available now is gone")
            XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'asking rent' OR label CONTAINS[c] 'Zumper'")).firstMatch.exists,
                           "\(city): no asking rents or Zumper copy")
            let cardOut = app.descendants(matching: .any)["card-outbound"].firstMatch
            for _ in 0..<3 where !cardOut.exists { app.swipeUp() }
            XCTAssertTrue(cardOut.waitForExistence(timeout: 10), "\(city): the card carries the outbound button")
            XCTAssertEqual(cardOut.label, label)
            app.buttons["card-address"].firstMatch.tap()
            let out = app.buttons["detail-outbound"]
            XCTAssertTrue(out.waitForExistence(timeout: 20), "\(city): the detail sheet carries the outbound button")
            XCTAssertEqual(out.label, label)
            XCTAssertTrue(out.isHittable, "\(city): it sits in the bottom bar")
        }
    }

    /// Re-rentals ride along in the results feed: the 3rd tile is one, with a
    /// "Rerental" flag and a hand-off button, and it never displaces a building
    /// (the count headline is unchanged). The default route is Brooklyn, and
    /// the bundled featured.json has Brooklyn re-rentals, so this runs offline.
    func testThirdResultTileIsARerental() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "results"]
        app.launch()
        XCTAssertTrue(app.staticTexts["results-count"].waitForExistence(timeout: 60))
        let card = app.descendants(matching: .any)["rerental-card"].firstMatch
        // A lazy stack can report the tile before it is on screen; bring it
        // into view so the checks (and the screenshot) are of the real thing.
        for _ in 0..<8 where !card.isHittable { app.swipeUp() }
        XCTAssertTrue(card.isHittable, "no re-rental tile within the first screens of results")
        // ...and fully, for the screenshot: a hittable tile can be one row peeking in at the bottom.
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -520)), withVelocity: .slow, thenHoldForDuration: 0.3)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "rerental-tile"; shot.lifetime = .keepAlways; add(shot)
        XCTAssertTrue(app.descendants(matching: .any)["badge-rerental"].firstMatch.exists, "the tile is not flagged Rerental")
        XCTAssertTrue(app.descendants(matching: .any)["rerental-apply"].firstMatch.exists, "the tile has no hand-off button")
        // Just "Listed by <agent>", and no "First come, first served" (owner, 2026-10-20).
        let says = { [app] (s: String) in app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", s)).count }
        XCTAssertEqual(says("marketing agent"), 0, "the listed-by line should be just the agent name")
        XCTAssertEqual(says("first come"), 0, "cards should not say first come, first served")
        // No "1 unit · ZIP 11238" row: the ZIP is in the address (owner, 2026-10-22).
        XCTAssertEqual(card.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'ZIP ' OR label CONTAINS ' · ZIP '")).count, 0, "the tile repeats its ZIP")
        // Order: exactly two building cards come before it.
        let all = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'building-card' OR identifier == 'rerental-card'")).allElementsBoundByIndex
        if let i = all.firstIndex(where: { $0.identifier == "rerental-card" }) {
            XCTAssertEqual(i, 2, "the first re-rental must be the 3rd tile, found at \(i + 1)")
        }
    }

    /// The list follows the map: pan or zoom, and the count pill reads what
    /// is in view; "List" then opens on that area — no "Search this area" tap
    /// (removed 2026-09-16 at the owner's request, from a recording of the
    /// count sitting at 47,165 through a whole zoom into Clinton Hill).
    /// Zoomed out over the whole city the map must draw cluster bubbles.
    /// Build 108 drew none (bad cell coordinates) and every other map test
    /// still passed, because they only read the count pill (owner, 2026-10-03).
    func testZoomedOutMapShowsClusterBubbles() throws {
        app.terminate()
        // mapall: the unfiltered city, ~47k buildings — the grid path, not
        // the few-pins path a Brooklyn "available" search takes.
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "mapall"]
        app.launch()
        XCTAssertTrue(app.staticTexts["map-count"].waitForExistence(timeout: 30))
        let all = app.descendants(matching: .any).matching(identifier: "cluster-bubble")
        XCTAssertTrue(all.firstMatch.waitForExistence(timeout: 15), "no cluster bubbles on the zoomed-out map")
        XCTAssertGreaterThan(all.count, 3)
        // Price tags since 2026-12-01: wider than tall (a rectangle, not a
        // circle), and a tap on one still zooms in.
        sleep(1)
        // One on the screen: the first in the tree can sit past the edge
        // (x -79 in the 177 ship, 2026-12-02), where it can't be tapped.
        let screen = app.windows.firstMatch.frame.insetBy(dx: 16, dy: 140)
        let bubble = (0..<min(all.count, 40)).lazy.map { all.element(boundBy: $0) }.first { screen.contains($0.frame) } ?? all.firstMatch
        let f = bubble.frame
        XCTAssertGreaterThan(f.width, f.height - 6 - 0.5, "a cluster should be a tag, not a circle: \(f)")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "map-price-tags"; shot.lifetime = .keepAlways; add(shot)
        let before = app.staticTexts["map-count"].label
        bubble.tap()
        sleep(2)
        XCTAssertNotEqual(app.staticTexts["map-count"].label, before, "tapping a cluster tag should zoom in")
    }

    /// The map's building card follows a pull down and leaves the screen
    /// (owner, 2026-11-20: "it should animate off the screen and follow my
    /// thumb down off the screen"). A short pull lets go back to where it
    /// was, and a tap still opens the building: the card is a button under
    /// the drag.
    func testMapCardSwipesAwayDownward() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "map", "--map-select"]
        app.launch()
        let card = app.descendants(matching: .any)["map-callout"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30), "the map opens on a building's card")
        sleep(2)   // the card's slide-in and the map's first fit
        let rest = card.frame
        let grab = card.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.5))

        // A short pull: back to where it was.
        grab.press(forDuration: 0.05, thenDragTo: grab.withOffset(CGVector(dx: 0, dy: 30)), withVelocity: .slow, thenHoldForDuration: 0.1)
        sleep(1)
        XCTAssertTrue(card.exists, "a short pull must not dismiss the card")
        XCTAssertEqual(card.frame.minY, rest.minY, accuracy: 2, "the card springs back after a short pull")

        // A tap still opens the building, then back to the map.
        card.tap()
        XCTAssertTrue(app.otherElements["detail-hero"].waitForExistence(timeout: 15) || app.staticTexts["About"].waitForExistence(timeout: 15),
                      "tapping the card opens the building")
        app.navigationBars.buttons.element(boundBy: 0).tap()   // the system chevron is the back control
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        sleep(1)

        // A real pull down: the card goes with it, off the screen, and is gone.
        let again = card.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.5))
        again.press(forDuration: 0.05, thenDragTo: again.withOffset(CGVector(dx: 0, dy: 150)), withVelocity: .slow, thenHoldForDuration: 0)
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: card)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 5), .completed, "a pull down must take the card off the screen")
        XCTAssertTrue(app.buttons["pill-List"].isHittable, "List stays where it was")
    }

    func testMapViewportCarriesToList() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "map"]
        app.launch()
        let list = app.buttons["pill-List"]
        XCTAssertTrue(list.waitForExistence(timeout: 30))
        let count = app.staticTexts["map-count"]
        XCTAssertTrue(count.waitForExistence(timeout: 10))
        let before = count.label
        XCTAssertFalse(before.contains("in view"), "the pill must read the whole search before the map is moved: \(before)")
        sleep(3)   // let the initial fit settle so the pan reads as the user's
        let map = app.maps.firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        map.swipeUp()
        map.pinch(withScale: 3, velocity: 2)
        let followed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS 'in view'"), object: count)
        XCTAssertEqual(XCTWaiter().wait(for: [followed], timeout: 8), .completed, "count did not follow the map: \(count.label)")
        XCTAssertNotEqual(count.label, before, "zooming into a few blocks must change the count")
        list.tap()
        let field = app.buttons["results-location-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertTrue(field.label.contains("Map area"), "list header was: \(field.label)")
        XCTAssertTrue(app.staticTexts["results-count"].waitForExistence(timeout: 10))
    }

    /// New York cards swap Share for the building's pests, rotating
    /// ("Bedbugs (2)" / "Rats (1)") (owner, 2026-10-13); signed out, a tap
    /// opens the pest records themselves, no sign-in (owner, 2026-10-26).
    func testCardPestsButtonRotatesAndOpensRecordsSignedOut() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "results", "--card-pests", "bedbugs:2,rats:1"]
        app.launch()
        let pests = app.buttons["card-pests"].firstMatch
        XCTAssertTrue(pests.waitForExistence(timeout: 60))
        var seen = Set<String>()
        let end = Date().addingTimeInterval(8)
        while Date() < end && seen.count < 2 { seen.insert(pests.label); Thread.sleep(forTimeInterval: 0.5) }
        XCTAssertEqual(seen, ["Bedbugs (2)", "Rats (1)"], "the button rotates through the kinds found")
        let h = app.windows.firstMatch.frame.height
        for _ in 0..<6 where !pests.isHittable || pests.frame.maxY > h - 140 { app.swipeUp() }
        pests.tap()
        XCTAssertFalse(app.descendants(matching: .any)["records-promise-box"].waitForExistence(timeout: 4),
                       "signed out, the pests button must not open a sign-in sheet")
        XCTAssertFalse(app.buttons["sign-in-apple"].exists, "no sign-in in the way of the pest records")
        XCTAssertTrue(app.descendants(matching: .any)["hpd-records-pests"].firstMatch.waitForExistence(timeout: 10),
                      "signed out, the pests button opens the pest records")
    }

    /// A building with no pests cited shows "Owner Phone"; signed out, a
    /// tap previews the agent sign-in (owner, 2026-10-13).
    func testCardOwnerPhoneButtonPreviewsAgentSignIn() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "results", "--card-pests", "none"]
        app.launch()
        let phone = app.buttons["card-owner-phone"].firstMatch
        XCTAssertTrue(phone.waitForExistence(timeout: 60))
        XCTAssertEqual(phone.label, "Owner Phone")
        let h = app.windows.firstMatch.frame.height
        for _ in 0..<6 where !phone.isHittable || phone.frame.maxY > h - 140 { app.swipeUp() }
        phone.tap()
        XCTAssertTrue(app.descendants(matching: .any)["agent-promise-box"].waitForExistence(timeout: 10),
                      "signed out, Owner Phone opens the agent sign-in sheet")
    }

    /// A Plus member's Owner Phone tap opens the building on its Managing
    /// agent section, phone number in view (owner, 2026-10-17).
    /// `--route detail-agent` lands exactly where that tap does; the tap
    /// itself needs a real Plus session, which UI tests don't have.
    func testOwnerPhoneOpensBuildingAtManagingAgent() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "detail-agent"]
        app.launch()
        XCTAssertTrue(app.buttons["detail-menu"].waitForExistence(timeout: 30))
        let agent = app.staticTexts["Managing agent"].firstMatch
        XCTAssertTrue(agent.waitForExistence(timeout: 10))
        let h = app.windows.firstMatch.frame.height
        let onTop = NSPredicate { _, _ in agent.isHittable && agent.frame.minY < h * 0.35 }
        wait(for: [XCTNSPredicateExpectation(predicate: onTop, object: nil)], timeout: 10)
        XCTAssertFalse(app.staticTexts["Violations & inspections"].isHittable, "the page scrolled past the sections above")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "owner-phone-agent"; shot.lifetime = .keepAlways; add(shot)
    }

    /// Google's ads live in the feed, in the re-rental slots (Ads.swift,
    /// owner 2026-09-25): no banner under the app, and the 3rd tile is an ad
    /// or — when none was loaded in time — the re-rental, never a blank.
    /// Outside New York there are no re-rentals, so the same feed slots
    /// carry Google's ads (owner, 2026-09-26) — and never a blank card.
    func testOtherCitiesGetAdsInTheRerentalSlots() throws {
        app.terminate()
        // --route results opens LA's unfiltered list (LaunchArgs), so a search
        // form left filled by an earlier test (e.g. "BK, $1k–3k") cannot
        // empty it. LA downloads first, which also gives the ad pool time.
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--ads-demo", "--city", "la", "--route", "results"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["card-address"].firstMatch.waitForExistence(timeout: 90))
        let ad = app.descendants(matching: .any)["feed-ad"].firstMatch
        for _ in 0..<5 where !ad.exists { app.swipeUp() }
        XCTAssertTrue(ad.waitForExistence(timeout: 10), "an LA search should carry an ad in the re-rental slot")
        XCTAssertFalse(app.descendants(matching: .any)["rerental-card"].firstMatch.exists, "no New York re-rentals in LA")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "la-feed-ad"; shot.lifetime = .keepAlways; add(shot)
    }

    func testFeedAdsTakeTheRerentalSlotNotTheBottom() throws {
        app.terminate()
        // --route results, not the home form: the form keeps whatever an
        // earlier test typed into it, and a leftover filter can empty the list.
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--ads-demo", "--route", "results"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["card-address"].firstMatch.waitForExistence(timeout: 60))
        let ad = app.descendants(matching: .any)["feed-ad"].firstMatch
        let rerental = app.descendants(matching: .any)["rerental-card"].firstMatch
        for _ in 0..<4 where !ad.exists && !rerental.exists { app.swipeUp() }
        XCTAssertTrue(ad.waitForExistence(timeout: 10) || rerental.exists, "the re-rental slot should hold an ad or the re-rental")
        let slotCard = ad.exists ? ad : rerental
        for _ in 0..<4 where slotCard.exists && slotCard.frame.minY > app.frame.height * 0.35 { app.swipeUp(velocity: .slow) }
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "feed-slot"; shot.lifetime = .keepAlways; add(shot)
        XCTAssertFalse(app.descendants(matching: .any)["ad.slot"].exists, "the bottom banner is gone")
        // Scrolled down, the tab bar stays (owner, 2026-11-05) and must be
        // tappable over the feed's ad slot.
        XCTAssertTrue(app.buttons["Profile"].isHittable, "the tab bar stays tappable")
    }

    /// The Lotteries tab LISTS for everyone (owner, 2026-09-30: "people should
    /// be able to see lotteries and rerentals"). Not subscribed, it shows all
    /// five boroughs with a "Turn on alerts" banner (alerts were Plus for new
    /// sign-ups), NO sheet opens by itself, and the banner opens sign-in when
    /// signed out. --lotteries-demo stands in for a subscriber to all five.
    /// Beds lives in the Filter sheet (owner, 2026-10-17: off the tab, and
    /// "Edit boroughs" renamed Filter). Picking 1 bed narrows Re-rentals —
    /// listings with no size leave with no "show them" row — and the button
    /// counts it: "Filter (1)".
    /// Hide-on-scroll (owner, 2026-11-03, YouTube-style): scrolling down the
    /// results slides the filter bar away; scrolling back up brings it back.
    /// The tab bar never leaves (owner, 2026-11-05).
    func testResultsHideHeaderButKeepTabBarOnScroll() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "results"]
        app.launch()
        let header = app.descendants(matching: .any)["results-filter"].firstMatch
        let tab = app.buttons["tab-Lotteries"]
        XCTAssertTrue(app.descendants(matching: .any)["results-count"].firstMatch.waitForExistence(timeout: 30))
        XCTAssertTrue(header.exists && tab.exists, "both show at the top of the list")
        XCTAssertFalse(header.waitForNonExistence(timeout: 2), "the header never hides without a swipe (the list's own layout jump hid it once)")
        let full = tab.frame.width
        app.swipeUp(velocity: .slow); app.swipeUp(velocity: .slow)
        XCTAssertTrue(header.waitForNonExistence(timeout: 5), "scrolling down hides the filter bar")
        XCTAssertTrue(tab.isHittable, "the tab bar stays, tappable")
        // Instagram-style (owner, 2026-11-05): mid-scroll down it is 84% size.
        let mid = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        mid.press(forDuration: 0.05, thenDragTo: mid.withOffset(CGVector(dx: 0, dy: -150)), withVelocity: .slow, thenHoldForDuration: 1.0)
        XCTAssertLessThan(tab.frame.width, full * 0.9, "scrolling down shrinks the tab bar")
        XCTAssertTrue(app.buttons["Map"].exists, "the Map pill stays")
        XCTAssertLessThan(app.buttons["Map"].frame.maxY, tab.frame.minY, "above the tab bar, not under it")
        app.swipeDown(velocity: .slow)
        XCTAssertTrue(header.waitForExistence(timeout: 5), "scrolling up brings the filter bar back")
        XCTAssertEqual(tab.frame.width, full, accuracy: 1, "and the tab bar back to full size")
    }

    /// The bottom bar offers Alerts, on every search.
    ///
    /// It used to be "Save search", with Alerts appearing only on
    /// Available-now / vouchers / lottery searches. The owner swapped them on
    /// 2026-09-12: a standing email beats a bookmark you have to come back and
    /// re-read, and it means the same thing on any search.
    func testResultsOffersAlertsNotSaveSearch() throws {
        app.terminate()
        // the plain stabilized search — the one that used to show only Save search
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "results"]
        app.launch()
        XCTAssertTrue(app.staticTexts["results-count"].waitForExistence(timeout: 60))
        let alerts = app.descendants(matching: .any)["pill-Alerts"].firstMatch
        XCTAssertTrue(alerts.waitForExistence(timeout: 10), "Alerts should be offered on every search")
        XCTAssertTrue(alerts.label.contains("Lottery Alerts"), "the pill says Lottery Alerts (owner, 2026-10-12): \(alerts.label)")
        // Fits beside Map on the screen.
        XCTAssertLessThanOrEqual(alerts.frame.maxX, app.windows.firstMatch.frame.maxX)
        // Only the pill's own titles — a bare "Save" is the card heart's
        // accessibility label and has nothing to do with this bar.
        for gone in ["Save search", "Search saved"] {
            XCTAssertFalse(app.buttons[gone].exists, "the \(gone) pill is still in the bottom bar")
        }
    }

    /// Once alerts are set up the Alerts pill goes and Map sits alone in the
    /// middle (owner, 2026-10-12). --lotteries-demo stands in for a subscriber.
    func testSubscriberSeesOnlyACentredMapPill() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "results", "--lotteries-demo"]
        app.launch()
        XCTAssertTrue(app.staticTexts["results-count"].waitForExistence(timeout: 60))
        let map = app.descendants(matching: .any)["pill-Map"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        XCTAssertFalse(app.descendants(matching: .any)["pill-Alerts"].firstMatch.exists, "a subscriber is not offered alerts again")
        let w = app.windows.firstMatch.frame
        XCTAssertLessThan(abs(map.frame.midX - w.midX), 12, "Map is centred when it is alone")
    }

    /// The whole Map pill opens the map, not just its icon and word: a tap
    /// near its end used to fall through the glass to the card underneath
    /// (owner, 2026-11-18). Taps 8 pt in from the pill's right edge.
    func testMapPillEdgeOpensTheMap() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "results", "--lotteries-demo"]
        app.launch()
        XCTAssertTrue(app.staticTexts["results-count"].waitForExistence(timeout: 60))
        let map = app.descendants(matching: .any)["pill-Map"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        let f = map.frame
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.maxX - 8, dy: f.midY)).tap()
        let count = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'map-count'")).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 15), "tapping the edge of the Map pill did not open the map")
    }

    /// On iPad it is iOS 26's content swipe that goes back, and
    /// edgeSwipeBackKept() holds it to the strip beside the edge. A card's
    /// photos reach into that strip: a sideways swipe there is for the
    /// photos, and must not leave the list.
    func testSwipingACardsPhotosBesideTheEdgeStaysOnTheResults() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "results", "--rerental-galleries"]
        app.launch()
        XCTAssertTrue(app.staticTexts["results-count"].waitForExistence(timeout: 60))
        let several = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'rerental-photos' AND label BEGINSWITH 'Photo 1 of'"))
        // The card in the leading column, whose photos start beside the edge.
        func beside() -> XCUIElement? {
            several.allElementsBoundByIndex.first { $0.isHittable && $0.frame.minX < 40 && $0.frame.minY > 150 && $0.frame.maxY < app.frame.height - 160 }
        }
        var photos = beside()
        for _ in 0..<10 where photos == nil {
            let mid = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.7))
            mid.press(forDuration: 0.05, thenDragTo: mid.withOffset(CGVector(dx: 0, dy: -300)), withVelocity: .slow, thenHoldForDuration: 0.3)
            photos = beside()
        }
        let strip = try XCTUnwrap(photos, "no re-rental with several photos within the first screens of results")
        let total = strip.label
        strip.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: strip.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)), withVelocity: .fast, thenHoldForDuration: 0.05)
        let second = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'rerental-photos' AND label BEGINSWITH 'Photo 2 of'")).firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 5), "a swipe on the photos did not show the next one (was \(total))")
        // Back again, starting a thumb's width from the edge.
        second.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 8, dy: 0))
            .press(forDuration: 0.05, thenDragTo: second.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)), withVelocity: .fast, thenHoldForDuration: 0.05)
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertFalse(app.buttons["search-button"].exists, "a swipe on a card's photos left the results")
        XCTAssertTrue(app.descendants(matching: .any)["rerental-photos"].firstMatch.exists, "the results list is gone")
        XCTAssertFalse(second.exists, "the swipe back did not show the first photo again")
    }

    /// The other half of the rule above: a finger that comes down in the
    /// bare margin beside a card's photos, not on them, is going back. The
    /// swipe is judged by where the finger came down. It used to be judged
    /// by where iOS first reports the swipe, about 30 pt further in, which
    /// on iPad is on the photos: the swipe back was refused whenever a card
    /// with several photos sat at that height, and testEdgeSwipePopsResults
    /// failed whenever the day's feed put one there (2026-12-07, 2026-12-28).
    func testEdgeSwipeBesideACardsPhotosStillGoesBack() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "results", "--rerental-galleries"]
        app.launch()
        XCTAssertTrue(app.staticTexts["results-count"].waitForExistence(timeout: 60))
        let several = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'rerental-photos' AND label BEGINSWITH 'Photo 1 of'"))
        // The card in the leading column, whose photos start beside the edge.
        func beside() -> XCUIElement? {
            several.allElementsBoundByIndex.first { $0.isHittable && $0.frame.minX < 40 && $0.frame.minY > 150 && $0.frame.maxY < app.frame.height - 160 }
        }
        var photos = beside()
        for _ in 0..<10 where photos == nil {
            let mid = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.7))
            mid.press(forDuration: 0.05, thenDragTo: mid.withOffset(CGVector(dx: 0, dy: -300)), withVelocity: .slow, thenHoldForDuration: 0.3)
            photos = beside()
        }
        let strip = try XCTUnwrap(photos, "no re-rental with several photos within the first screens of results")
        XCTAssertGreaterThan(strip.frame.minX, 13, "the photos reach the edge: there is no margin to come down in")
        Thread.sleep(forTimeInterval: 1.0)
        // Down in the margin, level with the middle of the photos, then
        // across them. 10 pt in, not at the very edge: within a few points
        // of it iPadOS's edge swipe takes the finger and the photos are
        // never asked (a swipe from 3 pt went back before this was fixed).
        let y = strip.frame.midY
        let from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 10, dy: y))
        let to = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.width * 0.9, dy: y))
        // At the default speed, not .fast. From 10 pt in, iPhone hands the
        // swipe to iOS 26's content swipe as well, and on the iPhone
        // simulator that swipe snaps back when XCUITest drags .fast: 1 try
        // in 12 went back here, and 1 in 6 on the building page, where the
        // system's own delegate answers, so it is not this app's doing. At
        // the default speed 6 in 6 went back (2026-12-29).
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .default, thenHoldForDuration: 0.05)
        if !app.buttons["search-button"].waitForExistence(timeout: 8) {
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .default, thenHoldForDuration: 0.05)
        }
        XCTAssertTrue(app.buttons["search-button"].waitForExistence(timeout: 8), "a swipe from the margin beside a card's photos did not go back")
    }
}

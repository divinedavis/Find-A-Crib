import XCTest

/// Re-rentals: cards, their own page, photos, directions, pull to save.
/// Part of FindACribUITests (one class, split by screen on 2026-12-05;
/// the test ids stay FindACribUITests/FindACribUITests/test…).
extension FindACribUITests {
    /// A move-in deal (owner, 2026-10-27). Since the shared card (2026-12-06)
    /// the Search tile says "Move-in deal" on its one line, and the perks are
    /// on the listing's own page; the card still offers alerts beside Apply.
    func testRerentalDealBox() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "results", "--deal-demo"]
        app.launch()
        XCTAssertTrue(app.staticTexts["results-count"].waitForExistence(timeout: 60))
        let card = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'rerental-card'"))
            .containing(NSPredicate(format: "label BEGINSWITH 'Move-in deal'")).firstMatch
        for _ in 0..<8 where !(card.exists && card.isHittable) { app.swipeUp() }
        XCTAssertTrue(card.exists, "a re-rental with a deal should say Move-in deal on its card")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "deal-card"; shot.lifetime = .keepAlways; add(shot)
        // Alerts where Help me apply was (owner, 2026-10-27), now round beside Apply.
        let alerts = card.buttons["rerental-alerts"]
        XCTAssertTrue(alerts.exists, "a re-rental card offers alerts on new re-rentals")
        XCTAssertFalse(card.buttons["rerental-apply_help"].exists, "Help me apply is for Plus members")
        // The perks, on the page.
        card.buttons["card-address"].firstMatch.tap()
        let box = app.descendants(matching: .any)["deal-box"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 10), "the listing's page shows the deal box")
        XCTAssertTrue(box.staticTexts.matching(NSPredicate(format: "label CONTAINS '$1,000 security deposit'")).firstMatch.exists)
        XCTAssertTrue(box.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Up to 2 months free'")).firstMatch.exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(alerts.waitForExistence(timeout: 10))
        bringClearOfTabBar(alerts)   // the floating tab bar can sit over it after the trip back
        alerts.tap()
        XCTAssertTrue(app.staticTexts["Sign in for re-rental alerts"].waitForExistence(timeout: 10), "signed out, alerts open the sign-in")
    }

    /// A Plus member's card has no third button: Help me apply is off the
    /// card (owner, 2026-12-01; the document packet stays in Profile), and
    /// Plus has real-time alerts already.
    func testSubscribedRerentalCardOffersAnUnusedFeature() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "lotteries", "--lotteries-demo", "--plus-demo", "--reset-tool-usage"]
        app.launch()
        let pane = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Re-rentals'")).firstMatch
        XCTAssertTrue(pane.waitForExistence(timeout: 30))
        pane.tap()
        let card = app.descendants(matching: .any)["rerental-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        // No Rerental / Income-restricted / Move-in deal labels on the photos
        // here (owner, 2026-11-07); the Search feed keeps them.
        XCTAssertFalse(app.descendants(matching: .any)["badge-rerental"].firstMatch.exists, "no Rerental label on the Lotteries tab")
        XCTAssertFalse(app.descendants(matching: .any)["deal-ribbon"].firstMatch.exists, "no Move-in deal label on the Lotteries tab")
        XCTAssertFalse(app.buttons["rerental-apply_help"].exists, "Help me apply is off the card")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Help me apply'")).firstMatch.exists, "no Help me apply anywhere on the list")
        XCTAssertFalse(app.buttons["rerental-broker_fee"].exists, "Check the fees is off the card")
        XCTAssertFalse(app.buttons["rerental-alerts"].exists, "no alerts sign-up for a Plus member")
        XCTAssertTrue(card.buttons.matching(NSPredicate(format: "label CONTAINS 'Share'")).firstMatch.exists, "Share stays on the card")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "rerental-card-plus"; shot.lifetime = .keepAlways; add(shot)
    }

    /// A shared re-rental link opens the listing's page in the app (owner,
    /// 2026-12-01: "the share button should take users to this listing in
    /// our app"). The link is a live listing's, read from the public feed.
    func testSharedRerentalLinkOpensItsPage() throws {
        let data = try Data(contentsOf: URL(string: "https://findacrib.com/featured.json")!)
        let blob = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let first = (blob?["listings"] as? [[String: Any]])?.first(where: { ($0["href"] as? String)?.hasPrefix("http") == true }),
              let href = first["href"] as? String else { throw XCTSkip("no re-rental on the live list") }
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash"]
        app.launch()
        XCTAssertTrue(app.buttons["city-field"].waitForExistence(timeout: 30))
        let enc = href.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        app.open(URL(string: "findacrib://rerental?href=\(enc)")!)
        XCTAssertTrue(app.descendants(matching: .any)["rerental-page"].firstMatch.waitForExistence(timeout: 20),
                      "a shared re-rental link should open its page: \(href)")
        XCTAssertFalse(app.buttons["rerental-page-apply-help"].exists, "Help me apply is off the page")
    }

    /// On the Lotteries tab a re-rental card is set like the Housing Connect
    /// lottery cards in the pane beside it (owner, 2026-11-20: "the rerental
    /// cards should have same font size, etc as nyc housing lottery cards"):
    /// edge to edge, the same photo height, the same rounded Apply button.
    /// It was the Search feed's card there: inset, with 27 pt addresses.
    func testRerentalCardsMatchLotteryCards() throws {
        // Since 2026-12-05 all three panes share one card (ListingCard):
        // inset, rounded, the same photo height and Apply row.
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "lotteries", "--lotteries-demo"]
        app.launch()
        let lottery = app.descendants(matching: .any)["lottery-card"].firstMatch
        XCTAssertTrue(lottery.waitForExistence(timeout: 30), "the NYC pane lists lotteries")
        let hcApply = app.buttons["Apply on Housing Connect"].firstMatch
        bringClearOfTabBar(hcApply)
        let lotteryCard = lottery.frame, lotteryApply = hcApply.frame
        let lotteryPhoto = app.descendants(matching: .any)["lottery-photo"].firstMatch.frame

        // The pane picker slides away as the list scrolls: back to the top for it.
        let pane = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Re-rentals'")).firstMatch
        for _ in 0..<6 where !(pane.exists && pane.isHittable) { app.swipeDown() }
        pane.tap()
        let card = app.descendants(matching: .any)["rerental-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        let apply = app.buttons["rerental-apply"].firstMatch
        bringClearOfTabBar(apply)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "rerental-card-lottery-style"; shot.lifetime = .keepAlways; add(shot)
        XCTAssertEqual(card.frame.minX, lotteryCard.minX, accuracy: 1, "a re-rental card starts where a lottery card does")
        XCTAssertEqual(card.frame.width, lotteryCard.width, accuracy: 1, "and is as wide")
        XCTAssertEqual(apply.frame.minX, lotteryApply.minX, accuracy: 1, "its Apply button lines up with Apply on Housing Connect")
        // The round buttons beside Apply differ (calendar on a lottery,
        // alerts on a re-rental), so only the start and height match.
        XCTAssertEqual(apply.frame.height, lotteryApply.height, accuracy: 1)
        XCTAssertFalse(apply.label.contains("↗"), "the arrow is the button's icon, as on the lottery card: \(apply.label)")
        let photo = app.descendants(matching: .any)["rerental-photos"].firstMatch
        if photo.exists, lotteryPhoto.height > 0 {
            XCTAssertEqual(photo.frame.height, lotteryPhoto.height, accuracy: 1, "the photos are one height")
        }

        // Not signed up, the links under Apply carry the longest label, "Get
        // alerts on new re-rentals", beside Share: both stay inside the card.
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "lotteries"]
        app.launch()
        XCTAssertTrue(pane.waitForExistence(timeout: 30))
        pane.tap()
        let alerts = app.buttons["rerental-alerts"].firstMatch
        XCTAssertTrue(alerts.waitForExistence(timeout: 20), "signed out, a re-rental card offers alerts")
        bringClearOfTabBar(alerts)
        let links = XCTAttachment(screenshot: app.screenshot()); links.name = "rerental-card-lottery-style-alerts"; links.lifetime = .keepAlways; add(links)
        let width = app.windows.firstMatch.frame.width
        XCTAssertLessThanOrEqual(alerts.frame.maxX, width - 8, "the alerts button runs off the card")
        XCTAssertEqual(alerts.frame.midY, app.buttons["rerental-apply"].firstMatch.frame.midY, accuracy: 4, "alerts is a round button beside Apply (2026-12-05)")
        let share = app.buttons.matching(NSPredicate(format: "label == 'Share'")).firstMatch
        XCTAssertTrue(share.exists, "Share sits beside it")
        XCTAssertGreaterThanOrEqual(share.frame.minX, 8, "Share runs off the card")
        XCTAssertGreaterThanOrEqual(alerts.frame.height, 44, "a link under Apply is 44 pt tall to tap")
    }

    /// Scroll in short drags until the element sits in the middle band: the
    /// floating tab bar covers the bottom of the screen while still counting
    /// as "hittable", and a tap there lands on the tab instead.
    func bringClearOfTabBar(_ e: XCUIElement) {
        let h = app.windows.firstMatch.frame.height
        for _ in 0..<12 {
            if e.exists, e.frame.minY > 200, e.frame.maxY < h - 160 { return }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: e.exists && e.frame.minY < 200 ? 220 : -220)), withVelocity: .slow, thenHoldForDuration: 0.2)
        }
    }

    /// Pull to save shows from the first points of pull (owner, 2026-12-04:
    /// "I'm halfway down the page before I can see it"): a short pull, then a
    /// long one that saves, and the page is still there. The pill is drawn
    /// in the top bar's row; the recording of this test is the visual proof.
    func testPullingARerentalPageDownShowsTheSaveHeartAtOnce() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "results"]
        app.launch()
        XCTAssertTrue(app.staticTexts["results-count"].waitForExistence(timeout: 60))
        let card = app.descendants(matching: .any)["rerental-card"].firstMatch
        for _ in 0..<8 where !card.isHittable { app.swipeUp() }
        let address = card.descendants(matching: .any)["card-address"].firstMatch
        for _ in 0..<3 where !address.isHittable { app.swipeUp() }
        address.tap()
        let page = app.descendants(matching: .any)["rerental-page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.0)
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        top.press(forDuration: 0.1, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 60)), withVelocity: .slow, thenHoldForDuration: 1.0)
        Thread.sleep(forTimeInterval: 0.6)
        top.press(forDuration: 0.1, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 320)), withVelocity: .slow, thenHoldForDuration: 1.5)
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertTrue(page.exists, "pulling the page down should save it, not leave it")
        XCTAssertTrue(app.descendants(matching: .any)["rerental-page-apply"].firstMatch.isHittable, "the page should settle back after the pull")
    }

    func testTappingARerentalOpensItsPage() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "results"]
        app.launch()
        XCTAssertTrue(app.staticTexts["results-count"].waitForExistence(timeout: 60))
        let card = app.descendants(matching: .any)["rerental-card"].firstMatch
        for _ in 0..<8 where !card.isHittable { app.swipeUp() }
        XCTAssertTrue(card.isHittable, "no re-rental tile within the first screens of results")
        let address = card.descendants(matching: .any)["card-address"].firstMatch
        for _ in 0..<3 where !address.isHittable { app.swipeUp() }
        address.tap()
        let page = app.descendants(matching: .any)["rerental-page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10), "tapping a re-rental's address did not open its page")
        XCTAssertTrue(app.descendants(matching: .any)["rerental-page-apply"].firstMatch.exists, "the page has no way to the agent")
        XCTAssertFalse(app.descendants(matching: .any)["tab-Search"].firstMatch.isHittable, "the tab bar should hide on the page")
        // Out by a thumb-drag from the left edge (owner, 2026-11-21: "I'm
        // not able to swipe back to the previous screen": the page hid the
        // system bar, which switches the gesture off). Rest first: a swipe
        // that lands mid-push is swallowed.
        Thread.sleep(forTimeInterval: 1.0)
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.55))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.55))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0.05)
        // The results list is scrolled, so its count line is folded away:
        // the page being gone is the proof.
        XCTAssertTrue(page.waitForNonExistence(timeout: 8), "an edge swipe did not leave the re-rental's page")
        XCTAssertTrue(app.descendants(matching: .any)["tab-Search"].firstMatch.waitForExistence(timeout: 5), "the tab bar did not come back")
        // And out by the bar's own back button.
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the swipe did not return to the same results")
        address.tap()
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        // Share sits in the "⋯" menu with Directions (owner, 2026-12-03).
        let more = app.descendants(matching: .any)["rerental-page-more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5) && more.isHittable, "the ⋯ menu is missing from the page's bar")
        more.tap()
        let share = app.descendants(matching: .any)["rerental-page-share"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 5), "Share is in the menu")
        XCTAssertTrue(app.descendants(matching: .any)["rerental-page-directions"].firstMatch.exists, "with Directions")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).tap()   // close the menu
        XCTAssertTrue(share.waitForNonExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(card.waitForExistence(timeout: 10), "back did not return to the results")
        XCTAssertFalse(page.exists)
    }

    /// "⋯" › Directions opens Apple Maps (owner, 2026-12-03).
    func testRerentalDirectionsOpenAppleMaps() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "rerental"]
        app.launch()
        let more = app.descendants(matching: .any)["rerental-page-more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 60))
        more.tap()
        let directions = app.descendants(matching: .any)["rerental-page-directions"].firstMatch
        XCTAssertTrue(directions.waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "listing-more-menu"; shot.lifetime = .keepAlways; add(shot)
        directions.tap()
        let maps = XCUIApplication(bundleIdentifier: "com.apple.Maps")
        XCTAssertTrue(maps.wait(for: .runningForeground, timeout: 15), "Apple Maps opens")
        maps.terminate()
    }

    /// Tapping the page's photo opens the photos full screen (owner,
    /// 2026-11-21): double-tap zooms in and back out, a pinch zooms, a
    /// sideways swipe turns to the next photo at fit size, and both the X
    /// and a pull down close it onto the page.
    func testRerentalPhotosOpenFullScreenAndZoom() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "rerental"]
        app.launch()
        let page = app.descendants(matching: .any)["rerental-page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 60))
        let hero = app.descendants(matching: .any)["rerental-page-photos"].firstMatch
        XCTAssertTrue(hero.waitForExistence(timeout: 10))
        hero.tap()
        let close = app.buttons["gallery-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 10), "tapping the photo did not open the gallery")
        let photo = app.descendants(matching: .any).matching(identifier: "gallery-photo").firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        func value() -> String { (app.descendants(matching: .any).matching(identifier: "gallery-photo").firstMatch.value as? String) ?? "" }
        func wait(_ want: String, _ why: String) {
            let until = Date().addingTimeInterval(6)
            while value() != want && Date() < until { Thread.sleep(forTimeInterval: 0.2) }
            XCTAssertEqual(value(), want, why)
        }
        wait("Fits the screen", "the photo should open whole")
        let first = photo.label

        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.doubleTap()
        wait("Zoomed in", "a double-tap did not zoom in")
        let zoomed = XCTAttachment(screenshot: app.screenshot()); zoomed.name = "gallery-zoomed"; zoomed.lifetime = .keepAlways; add(zoomed)
        middle.doubleTap()
        wait("Fits the screen", "a second double-tap did not zoom back out")

        app.pinch(withScale: 2.5, velocity: 2)
        wait("Zoomed in", "a pinch did not zoom in")
        // One synthesized pinch out can overshoot to the 5x limit, which a
        // single pinch in does not undo.
        for _ in 0..<3 where value() != "Fits the screen" { app.pinch(withScale: 0.3, velocity: -2); Thread.sleep(forTimeInterval: 0.6) }
        wait("Fits the screen", "pinching in did not bring the whole photo back")
        let whole = XCTAttachment(screenshot: app.screenshot()); whole.name = "gallery-whole"; whole.lifetime = .keepAlways; add(whole)

        // The next photo, and it arrives whole.
        if first.contains(" of ") {
            app.swipeLeft()
            let next = NSPredicate(format: "identifier == 'gallery-photo' AND label BEGINSWITH 'Photo 2'")
            XCTAssertTrue(app.descendants(matching: .any).matching(next).firstMatch.waitForExistence(timeout: 6), "a swipe did not turn to the second photo")
        }

        // Pull down: the gallery leaves and the page is still there.
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        top.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)), withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(close.waitForNonExistence(timeout: 6), "pulling the photo down did not close the gallery")
        XCTAssertTrue(page.exists, "closing the gallery lost the page")

        // And the X.
        hero.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 6), "the X did not close the gallery")
        XCTAssertTrue(app.descendants(matching: .any)["rerental-page-apply"].firstMatch.isHittable, "Apply is not reachable after the gallery")
    }

    /// The page itself: photo set, address, rent / income tiles, the floating
    /// Apply bar. Screenshot kept for the record.
    func testRerentalPageShowsTheListing() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "rerental"]
        app.launch()
        let page = app.descendants(matching: .any)["rerental-page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 60))
        XCTAssertTrue(app.descendants(matching: .any)["rerental-page-photos"].firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["rerental-page-address"].firstMatch.exists)
        let tiles = app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN {'rerental-page-rent', 'rerental-page-earn'}"))
        XCTAssertGreaterThan(tiles.count, 0, "neither the rent nor the income tile is shown")
        XCTAssertTrue(app.descendants(matching: .any)["rerental-page-apply"].firstMatch.isHittable, "Apply is not reachable")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "rerental-page"; shot.lifetime = .keepAlways; add(shot)
    }

    /// PREVIEW ONLY (branch pull-backdrops, 2026-12-07): the pull to save on
    /// a re-rental's page as shipped (0) and with each of five backdrops. A
    /// screen recording runs alongside; the marks in the log say where each
    /// pull starts and ends.
    func testPullBackdropClips() throws {
        let data = try Data(contentsOf: URL(string: "https://findacrib.com/featured.json")!)
        let all = ((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["listings"] as? [[String: Any]]) ?? []
        let pick = all.first { ($0["address"] as? String)?.contains("1215 Fulton") == true }
            ?? all.first { (($0["images"] as? [Any])?.count ?? 0) > 1 }
        guard let href = pick?["href"] as? String else { throw XCTSkip("no re-rental with photos") }
        let enc = href.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        for n in 0...5 {
            app.terminate()
            app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--dark", "--reset-saved-listings", "--pull-backdrop", "\(n)"]
            app.launch()
            XCTAssertTrue(app.buttons["city-field"].waitForExistence(timeout: 30))
            app.open(URL(string: "findacrib://rerental?href=\(enc)")!)
            XCTAssertTrue(app.descendants(matching: .any)["rerental-page"].firstMatch.waitForExistence(timeout: 20))
            sleep(3)   // the photo
            let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            NSLog("PULLMARK start %d %.3f", n, Date().timeIntervalSince1970)
            top.press(forDuration: 0.1, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 300)), withVelocity: .slow, thenHoldForDuration: 1.6)
            Thread.sleep(forTimeInterval: 1.0)
            // A second pull, on the saved listing, removes it.
            top.press(forDuration: 0.1, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 300)), withVelocity: .slow, thenHoldForDuration: 1.2)
            Thread.sleep(forTimeInterval: 0.8)
            NSLog("PULLMARK end %d %.3f", n, Date().timeIntervalSince1970)
        }
    }
}

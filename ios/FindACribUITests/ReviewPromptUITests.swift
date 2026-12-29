import XCTest

/// The App Store rating ask (Services/ReviewPrompt.swift). A build run from
/// Xcode always gets Apple's real sheet, so `--review-now` must put it on
/// screen — it belongs to SpringBoard, not the app. TestFlight shows the
/// stand-in alert instead; that path is not reachable from a simulator.
final class ReviewPromptUITests: XCTestCase {
    /// Portrait first: a simulator left in landscape by an earlier run
    /// (2026-10-13: iPhone buttons reported at x=709) fails every portrait
    /// tap in the suite.
    override func setUp() { super.setUp(); XCUIDevice.shared.orientation = .portrait }
    func testReviewNowShowsTheSystemRatingSheet() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--review-now"]
        app.launch()
        // Apple's sheet ("Enjoying Find A Crib? Tap a star…", Not Now) is a
        // remote view hosted by StoreKitUIService — not SpringBoard, and not
        // the app. Any of its buttons proves the request reached StoreKit and
        // StoreKit chose to show it.
        let host = XCUIApplication(bundleIdentifier: "com.apple.ios.StoreKitUIService")
        let candidates = [host.buttons["Not Now"], app.buttons["Not Now"], host.buttons["Submit"]]
        var notNow: XCUIElement? = nil
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline, notNow == nil {
            notNow = candidates.first { $0.exists }
            if notNow == nil { Thread.sleep(forTimeInterval: 0.5) }
        }
        XCTAssertNotNil(notNow, "the system rating sheet never appeared after --review-now")
        if let b = notNow, b.label == "Not Now" { b.tap() }
        // The app is still usable underneath.
        XCTAssertTrue(app.buttons["city-field"].waitForExistence(timeout: 10))
    }

    /// TestFlight's look-alike (owner, 2026-09-25: the old one's button sent
    /// people to the App Store). It sits over the app with stars and Not Now,
    /// and neither leaves the app.
    func testTestFlightRatingPreviewStaysInTheApp() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--review-standin"]
        app.launch()
        let preview = app.descendants(matching: .any)["rating-preview"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 15), "the preview shows over the app")
        XCTAssertTrue(app.staticTexts["Enjoying Find A Crib?"].exists)
        for i in 1...5 { XCTAssertTrue(app.buttons["rating-star-\(i)"].exists, "star \(i)") }
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "rating-preview"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["rating-star-5"].tap()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: preview)
        waitForExpectations(timeout: 5)
        XCTAssertTrue(app.buttons["city-field"].waitForExistence(timeout: 5), "tapping a star closes it and stays in the app")
        XCTAssertEqual(app.state, .runningForeground, "never hands off to the App Store")
    }

    /// Push alerts (Services/PushService.swift). The permission dialog is only
    /// ever asked after alerts are turned on, which needs a signed-in account
    /// the anonymous UI suite does not have — so what this pins is the
    /// Profile row that reports the state, and that a launch with the
    /// notification delegate installed still reaches the home screen.
    func testProfileShowsPushAlertsState() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "profile"]
        app.launch()
        let row = app.descendants(matching: .any)["profile-push"].firstMatch
        for _ in 0..<6 where !row.exists { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Profile has no Push alerts row")
        // The row is a container (its label is not its text); the state is a
        // static text inside it. Anonymous, never asked: "Sign in and turn on alerts".
        let state = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'turn on alerts' OR label == 'On' OR label CONTAINS 'Settings' OR label CONTAINS 'not connected'")).firstMatch
        XCTAssertTrue(state.waitForExistence(timeout: 5), "the Push alerts row shows no state")
    }

    /// The launch-time notifications card (owner, 2026-09-18: everyone with
    /// the app is asked). Signed out on a fresh simulator it is the
    /// set-alerts-up wording; "Not now" snoozes it and the app is usable
    /// underneath. Every other test opts out of the card with
    /// --no-launch-prompt; this one resets the snooze instead.
    func testLaunchAsksToAllowNotificationsOnce() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--reset-launch-prompt"]
        app.launch()
        let card = app.alerts["Get alerts on this phone?"]
        XCTAssertTrue(card.waitForExistence(timeout: 15), "the notifications card never appeared after launch")
        XCTAssertTrue(card.staticTexts.matching(NSPredicate(format: "label CONTAINS 'pick your boroughs'")).firstMatch.exists, "signed out, the card should invite setting alerts up")
        card.buttons["Not now"].tap()
        XCTAssertFalse(card.exists)
        XCTAssertTrue(app.buttons["city-field"].waitForExistence(timeout: 10))
        // Snoozed: a plain relaunch shows nothing.
        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.buttons["city-field"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.alerts["Get alerts on this phone?"].waitForExistence(timeout: 5), "Not now must snooze the card")
    }

    /// A tapped alert opens the app on every item in it (AlertPushSheet) —
    /// never straight onto one agent's website. Driven by --simulate-push,
    /// which feeds the payload through the same code path a tap does: XCUITest
    /// cannot open a notification from Notification Center.
    func testTappedAlertShowsEveryItem() throws {
        let payload = #"{"aps":{"alert":{"title":"New: 3 re-rentals","body":"x"}},"url":"https://residenewyork.com/property/a/","items":[{"k":"rerental","t":"2067 Anthony Avenue, Unit 305","s":"Bronx","u":"https://residenewyork.com/property/a/","b":"Bx"},{"k":"rerental","t":"1952 Anthony Avenue. Unit 2F","s":"","u":"https://www.taxaceny.com/projects-8","b":"Bx"},{"k":"lottery","t":"Astoria Commons","s":"Queens","u":"https://housingconnect.nyc.gov/","b":"Q"}]}"#
        let app = XCUIApplication()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--simulate-push", payload]
        app.launch()
        XCTAssertTrue(app.staticTexts["push-sheet-title"].waitForExistence(timeout: 15), "a tapped alert did not open the alert screen")
        XCTAssertEqual(app.staticTexts["push-sheet-title"].label, "New: 3 re-rentals")
        for t in ["2067 Anthony Avenue, Unit 305", "1952 Anthony Avenue. Unit 2F", "Astoria Commons"] {
            // A re-rental on our list shows its address as a link into the app
            // (2026-11-30), so it may be a button rather than plain text.
            XCTAssertTrue(app.staticTexts[t].exists || app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", t)).firstMatch.exists,
                          "\(t) is missing from the alert screen")
        }
        XCTAssertEqual(app.buttons.matching(identifier: "push-item-open").count, 3, "every item gets its own link")
        // Without Plus (the UI runner never has it): the 8 AM wording, and the
        // real-time card as the second card (owner, 2026-10-06).
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '8 AM round-up'")).firstMatch.exists, "a non-Plus alert screen should say it's the 8 AM round-up")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'the minute they were posted'")).firstMatch.exists)
        let card = app.buttons["push-realtime-upsell"]
        XCTAssertTrue(card.exists, "the real-time card should be on the alert screen")
        func top(_ t: String) -> CGFloat {
            app.staticTexts[t].exists ? app.staticTexts[t].frame.minY
                : app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", t)).firstMatch.frame.minY
        }
        let first = top("2067 Anthony Avenue, Unit 305"), second = top("1952 Anthony Avenue. Unit 2F")
        XCTAssertTrue(card.frame.minY > first && card.frame.minY < second, "the real-time card should sit between the first and second listing")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "push-sheet"; shot.lifetime = .keepAlways; add(shot)
        XCTAssertFalse(app.alerts["Get alerts on this phone?"].exists, "the launch card must not stack on a tapped alert")
    }

    /// Touching an alert's address opens the listing in the app (owner,
    /// 2026-11-30). The address comes from a live re-rental on the list, so
    /// the alert is about something the app really has.
    func testAlertAddressOpensTheListingInTheApp() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "results"]
        app.launch()
        XCTAssertTrue(app.staticTexts["results-count"].waitForExistence(timeout: 60))
        let card = app.descendants(matching: .any)["rerental-card"].firstMatch
        for _ in 0..<8 where !card.exists { app.swipeUp() }
        guard card.exists else { throw XCTSkip("no re-rental on the list right now") }
        let address = card.descendants(matching: .any)["card-address"].firstMatch.label
        XCTAssertFalse(address.isEmpty)
        app.terminate()
        let item: [String: Any] = ["k": "rerental", "t": address.components(separatedBy: ",").first ?? address, "s": "", "u": "https://example.invalid/not-the-agent", "b": "Bk"]
        let payload: [String: Any] = ["aps": ["alert": ["title": "New re-rental", "body": "x"]], "items": [item]]
        let json = String(data: try JSONSerialization.data(withJSONObject: payload), encoding: .utf8)!
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--simulate-push", json]
        app.launch()
        let link = app.buttons["push-item-in-app"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 30), "the alert's address should be a link into the app: \(address)")
        link.tap()
        XCTAssertTrue(app.descendants(matching: .any)["rerental-page"].firstMatch.waitForExistence(timeout: 10),
                      "touching the address did not open the listing's page")
        XCTAssertFalse(app.staticTexts["push-sheet-title"].exists, "the alert screen should close")
    }

    /// Who can apply by household size remembers the size picked (owner,
    /// 2026-12-01): pick 3, leave the app, come back to a listing: still 3.
    func testWhoCanApplyRemembersTheHouseholdSize() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "rerental:240 willoughby"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["rerental-page"].firstMatch.waitForExistence(timeout: 30))
        let three = app.buttons["who-size-3"]
        for _ in 0..<5 where !three.isHittable { app.swipeUp() }
        guard three.exists else { throw XCTSkip("this listing's table names no 3-person household today") }
        three.tap()
        XCTAssertTrue(three.isSelected, "the size tapped is the one shown")
        XCTAssertTrue(app.staticTexts["How many people will live there?"].exists, "the buttons say they are household sizes")
        XCTAssertEqual(three.label, "3 people")
        XCTAssertGreaterThan(app.descendants(matching: .any).matching(identifier: "who-line").count, 0)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["rerental-page"].firstMatch.waitForExistence(timeout: 30))
        let again = app.buttons["who-size-3"]
        for _ in 0..<5 where !again.isHittable { app.swipeUp() }
        XCTAssertTrue(again.isSelected, "the household size should be remembered from the last pick")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "who-can-apply"; shot.lifetime = .keepAlways; add(shot)
        // The agent's application form opens (owner, 2026-12-01: "Download
        // application doesn't work"); 240 Willoughby links a PDF and a checklist.
        let form = app.buttons["rerental-page-apply-link"].firstMatch
        for _ in 0..<4 where !form.isHittable { app.swipeUp() }
        if form.exists {
            XCTAssertTrue(form.label.contains("application") || form.label.contains("Apply") || form.label.contains("Documents"), form.label)
            XCTAssertFalse(app.staticTexts["Download Application"].exists, "the link's words are not shown as a how-to")
            let s2 = XCTAttachment(screenshot: app.screenshot()); s2.name = "apply-links"; s2.lifetime = .keepAlways; add(s2)
        }
    }

    /// Pulling a re-rental's page down saves it (owner, 2026-12-01, "Pull to
    /// save"), and it is in My Activity's Saved list.
    func testPullingARerentalDownSavesIt() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "rerental:240 willoughby", "--reset-saved-listings"]
        app.launch()
        let page = app.descendants(matching: .any)["rerental-page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 30))
        sleep(1)
        // From the text under the photo (the photo swipes sideways), well past
        // the save point: a pull meets the scroll view's resistance.
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 420)), withVelocity: .slow, thenHoldForDuration: 0.8)
        sleep(1)
        let mid = XCTAttachment(screenshot: app.screenshot()); mid.name = "after-pull"; mid.lifetime = .keepAlways; add(mid)
        app.navigationBars.buttons.firstMatch.tap()
        let tab = app.buttons["tab-My Activity"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        tab.tap()
        XCTAssertTrue(app.buttons["saved-listing"].firstMatch.waitForExistence(timeout: 10), "the pulled listing should be saved")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "saved-listings"; shot.lifetime = .keepAlways; add(shot)
    }

    func testProfileHasARateLink() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "profile"]
        app.launch()
        // In the card at the top, in view without opening a section or
        // scrolling (owner, 2026-12-29). It was under About until then.
        let rate = app.descendants(matching: .any)["profile-rate"].firstMatch
        XCTAssertTrue(rate.waitForExistence(timeout: 10), "Profile has no Rate Find A Crib row")
        XCTAssertTrue(rate.isHittable, "the Rate row is not on Profile's first screen")
        XCTAssertLessThan(rate.frame.maxY, app.buttons["tab-Profile"].firstMatch.frame.minY, "the Rate row sits under the tab bar")
    }
}

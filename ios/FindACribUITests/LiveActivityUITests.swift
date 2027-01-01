import XCTest

/// Live Activities (owner, 2026-12-28): the settings page in Profile, with
/// the rule, a switch for the lot and each kind and an example of each card;
/// and the viewing time on a saved building. The cards themselves are on the
/// Lock Screen, which XCUITest cannot read, so their layout is checked from
/// the examples here (the same view code) and their rules in LiveActivityTests.
final class LiveActivityUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        app.launchEnvironment["FAC_FAST_ANIMATIONS"] = "1"
    }

    private func find(_ id: String, swipes: Int = 10) -> XCUIElement {
        let e = app.descendants(matching: .any)[id].firstMatch
        for _ in 0..<swipes where !(e.exists && e.isHittable) { app.swipeUp() }
        return e
    }

    /// A first save can bring up Apple's rating sheet (ReviewPrompt), which
    /// sits over the page. It is hosted by StoreKitUIService, not the app.
    private func dismissRatingSheet() {
        let host = XCUIApplication(bundleIdentifier: "com.apple.ios.StoreKitUIService")
        let deadline = Date().addingTimeInterval(4)
        while Date() < deadline {
            if let b = [host.buttons["Not Now"], app.buttons["Not Now"]].first(where: { $0.exists }) { b.tap(); sleep(1); return }
            Thread.sleep(forTimeInterval: 0.5)
        }
    }

    func testProfileOpensLiveActivitiesWithTheRuleAnExampleOfEachAndSwitches() {
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--reset-live", "--tab", "profile"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-Profile"].waitForExistence(timeout: 30))
        let row = app.buttons["profile-live"]
        app.openProfileSection("look", showing: row)
        for _ in 0..<8 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.isHittable, "Profile has a Live Activities row")
        XCTAssertTrue(row.label.contains("on"), "on until someone turns it off: \(row.label)")
        row.tap()

        XCTAssertTrue(app.staticTexts["live-rule"].waitForExistence(timeout: 10), "the page opens on the rule")
        XCTAssertTrue(app.staticTexts["live-rule"].label.contains("you saved"), "saved or their own home, in words")
        let all = app.switches["live-all"]
        XCTAssertTrue(all.exists)
        XCTAssertEqual(all.value as? String, "1")
        for kind in ["lastDay", "rerental", "applying", "viewing", "heat"] {
            let toggle = find("live-\(kind)")
            XCTAssertTrue(toggle.exists, "a switch for \(kind)")
            let card = find("live-example-\(kind)")
            XCTAssertTrue(card.exists, "an example card for \(kind)")
            XCTAssertLessThanOrEqual(card.frame.height, 162, "\(kind): a Lock Screen card is clipped past 160 pt (got \(card.frame.height))")
            XCTAssertGreaterThan(card.frame.height, 60)
        }
        // Every card can be closed from the card itself (owner, 2026-12-31),
        // and the page says so. The example is one accessibility element, so
        // the ✕ itself is checked on the real cards (LiveCardCapture).
        let note = find("live-close-note")
        XCTAssertTrue(note.exists && note.label.contains("✕"), "the page says a card can be closed: \(note.label)")
        XCTAssertFalse(app.staticTexts["live-status"].exists, "the test read-out is not on the page people see")
        // One kind off, and it stays off after a relaunch.
        let heat = app.switches["live-heat"]
        for _ in 0..<6 where !heat.isHittable { app.swipeDown() }
        heat.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(heat.value as? String, "0")
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "profile"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-Profile"].waitForExistence(timeout: 30))
        app.openProfileSection("look", showing: row)
        for _ in 0..<8 where !row.isHittable { app.swipeUp() }
        row.tap()
        let heatAgain = find("live-heat")
        XCTAssertEqual(app.switches["live-heat"].value as? String, "0", "the switch is remembered")
        XCTAssertTrue(heatAgain.exists)
        app.switches["live-heat"].coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(app.switches["live-heat"].value as? String, "1")
    }

    func testAViewingTimeIsOfferedOnlyOnASavedBuilding() {
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--reset-live", "--route", "detail"]
        app.launch()
        let menu = app.buttons["detail-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 30))
        menu.tap()
        // Start from not saved, whatever an earlier test left.
        if app.buttons["Unsave"].waitForExistence(timeout: 3) { app.buttons["Unsave"].tap(); menu.tap() }
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Set a viewing time"].exists, "not saved: no viewing time, so no card about a home they did not pick")
        app.buttons["Save"].tap()
        dismissRatingSheet()
        menu.tap()
        let set = app.buttons["Set a viewing time"]
        XCTAssertTrue(set.waitForExistence(timeout: 5), "saved: the menu offers a viewing time")
        set.tap()
        XCTAssertTrue(app.buttons["viewing-save"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["viewing-remove"].exists, "nothing to remove yet")
        app.buttons["viewing-save"].tap()
        menu.tap()
        let change = app.buttons["Change viewing time"]
        XCTAssertTrue(change.waitForExistence(timeout: 5), "the menu remembers there is one")
        change.tap()
        XCTAssertTrue(app.buttons["viewing-remove"].waitForExistence(timeout: 10))
        app.buttons["viewing-remove"].tap()
        menu.tap()
        XCTAssertTrue(app.buttons["Set a viewing time"].waitForExistence(timeout: 5))
        app.buttons["Unsave"].tap()   // leave the building as it was found
    }
}

import XCTest

/// An address typed into the app (owner, 2026-12-25: "If someone types in an
/// address we should show the violations of that building and other free
/// data on it but also note that it's not rent stabilized if it not rent
/// stabilized"). `--address-demo` stands in for the City: one made-up address
/// on a lot that is on no list, with fixed numbers.
/// Part of FindACribUITests (one class, split by screen on 2026-12-05).
extension FindACribUITests {
    /// The page itself: the note, the tiles, the way on to Your Crib.
    func testAnAddressOffTheListSaysSoAndShowsItsRecords() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--address-demo", "--route", "address"]
        app.launch()
        let any = app.descendants(matching: .any)
        XCTAssertTrue(any["address-title"].waitForExistence(timeout: 20), "the address page opens")
        XCTAssertTrue(any["lot-not-listed"].exists, "it says the address is not on the rent-stabilized list")
        XCTAssertFalse(any["lot-listed"].exists)
        XCTAssertTrue(app.buttons["lot-rent-history"].exists, "and where to ask for the rent history")
        // Signed out: violations and complaints ask for the account, as on a
        // building page; pests, bedbugs and rats show to everyone.
        XCTAssertTrue(app.buttons["lot-sign-in"].exists, "violations and complaints sit behind the account")
        let pests = app.buttons["lot-pests"]
        XCTAssertTrue(pests.exists)
        XCTAssertTrue(pests.label.contains("2 cited this year"), "the pest tile carries the year: \(pests.label)")
        XCTAssertTrue(app.buttons["lot-bedbugs"].exists)
        XCTAssertTrue(app.buttons["lot-rodents"].label.contains("1 failed"), "the rat tile carries the year")
        let crib = app.buttons["address-your-crib"]
        for _ in 0..<3 where !crib.isHittable { app.swipeUp() }
        XCTAssertTrue(crib.isHittable, "311 calls and crime are one tap away")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "address-off-list"; shot.lifetime = .keepAlways; add(shot)
        for label in app.staticTexts.allElementsBoundByIndex.map(\.label) {
            XCTAssertFalse(label.lowercased().contains("free"), "no \"free\" on the page: \(label)")
        }
    }

    /// The Search box takes an address now, and says which kind it found.
    func testTheLocationBoxFindsAnAddress() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--address-demo"]
        app.launch()
        let field = app.descendants(matching: .any)["location-field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        let search = app.textFields["location-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap(); search.typeText("2 bedroom")
        XCTAssertFalse(app.buttons["location-address"].waitForExistence(timeout: 2), "\"2 bedroom\" is a filter, not an address")
        search.clearAndType("1 Example Ave")
        let row = app.buttons["location-address"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "a street address gets an Addresses row")
        XCTAssertTrue(row.label.contains("Not on the rent-stabilized list"), "the row says what a tap will show: \(row.label)")
        XCTAssertFalse(app.staticTexts["location-nomatch"].exists, "and the box does not call it a miss")
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["address-title"].waitForExistence(timeout: 10), "a tap opens the address page")
        XCTAssertTrue(app.descendants(matching: .any)["lot-records"].exists)
    }

    /// Your Crib shows the same tiles for the address it holds, and says
    /// whether that address is on the list.
    func testYourCribShowsViolationsAndTheListStatus() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--casa-demo", "--tab", "casa"]
        app.launch()
        let any = app.descendants(matching: .any)
        XCTAssertTrue(any["casa-pests"].waitForExistence(timeout: 20), "the sample building opens")
        XCTAssertTrue(any["lot-listed"].exists || any["lot-not-listed"].exists, "the address says whether it is on the list")
        XCTAssertTrue(any["lot-records"].exists, "the violations and inspections card is on the page")
        let pests = app.buttons["lot-pests"]
        XCTAssertTrue(pests.exists, "with the pest tile")
        XCTAssertTrue(pests.label.contains("2 cited this year"), pests.label)
        // Small drags, so the tile is not flung past.
        for _ in 0..<8 where !pests.isHittable {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -140)), withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        XCTAssertTrue(pests.isHittable, "and its tiles can be tapped")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "your-crib-violations"; shot.lifetime = .keepAlways; add(shot)
    }
}

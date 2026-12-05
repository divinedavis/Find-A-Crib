import XCTest

/// The Search tab: the form, location picker, price wheel, hero banner, filters.
/// Part of FindACribUITests (one class, split by screen on 2026-12-05;
/// the test ids stay FindACribUITests/FindACribUITests/test…).
extension FindACribUITests {
    /// The Search button sits right under Location and the price boxes come
    /// last (owner, 2026-10-11) — pinned by position so a reshuffle of the
    /// form cannot quietly put them back.
    func testSearchButtonSitsAbovePrice() throws {
        app.launch()
        let search = app.buttons["search-button"]
        let minBox = app.buttons["price-Minimum price"]
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        XCTAssertTrue(minBox.waitForExistence(timeout: 10))
        XCTAssertLessThan(search.frame.minY, minBox.frame.minY,
                          "search button must come before the price row")
    }

    /// Bedrooms sits directly under Location, above the Search button
    /// (owner, 2026-10-13).
    func testBedroomsSitsUnderLocation() throws {
        app.launch()
        let location = app.descendants(matching: .any)["location-field"].firstMatch
        let beds = app.descendants(matching: .any)["beds-row"].firstMatch
        let search = app.buttons["search-button"]
        XCTAssertTrue(location.waitForExistence(timeout: 20))
        XCTAssertTrue(beds.waitForExistence(timeout: 10))
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        XCTAssertLessThan(location.frame.minY, beds.frame.minY, "Bedrooms must come after Location")
        XCTAssertLessThan(beds.frame.minY, search.frame.minY, "Bedrooms must come before the Search button")
    }

    /// Real no-match searches (2026-10-19): filter words become filters,
    /// "rent" says what the app is, Bed-Stuy's nickname works, Yonkers points
    /// at the Westchester map.
    func testLocationPickerReadsWhatPeopleType() throws {
        app.launch()
        let field = app.descendants(matching: .any)["location-field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        let search = app.textFields["location-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap(); search.typeText("rent stabilized")
        XCTAssertTrue(app.staticTexts["location-filler"].waitForExistence(timeout: 5), "\"rent stabilized\" says what the app is")
        XCTAssertTrue(app.buttons["loc-Brooklyn"].exists, "and still lists the places")
        search.clearAndType("bedford stuy")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'loc-Bed-Stuy'")).firstMatch.waitForExistence(timeout: 5), "the nickname finds Bed-Stuy")
        search.clearAndType("yonkers")
        XCTAssertTrue(app.descendants(matching: .any)["location-westchester"].waitForExistence(timeout: 5), "Yonkers points at the Westchester map")
        search.clearAndType("2 bedroom brooklyn")
        let intent = app.buttons["location-intent"]
        XCTAssertTrue(intent.waitForExistence(timeout: 5), "\"2 bedroom\" offers the filter")
        intent.tap()
        // With the keyboard up, the first tap in the list can be spent
        // dismissing it (failed twice in the full ship run, 10/20): wait for
        // the box to change, and tap again once if it didn't.
        let placeLeft = NSPredicate(format: "value == %@", "brooklyn")
        if XCTWaiter.wait(for: [expectation(for: placeLeft, evaluatedWith: search)], timeout: 3) != .completed, intent.exists { intent.tap() }
        XCTAssertEqual(search.value as? String, "brooklyn", "and leaves the place to pick")
        XCTAssertTrue(app.buttons["loc-Brooklyn"].waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "location-intent"; add(shot)
        app.buttons["location-done"].tap()
    }

    func testLocationPickerFiltersResults() throws {
        app.launch()
        let field = app.descendants(matching: .any)["location-field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        let brooklyn = app.buttons["loc-Brooklyn"]
        XCTAssertTrue(brooklyn.waitForExistence(timeout: 10))
        // The borough count now comes from DataStore.boroughCounts (built at
        // decode) rather than a scan in body; it must still show a real number.
        let counted = NSPredicate(format: "label MATCHES %@", ".*[1-9][0-9,]* buildings.*")
        expectation(for: counted, evaluatedWith: brooklyn); waitForExpectations(timeout: 10)
        brooklyn.tap()
        // the chip row appears inside the sheet once the selection lands; a tap
        // during the sheet's presentation animation can be dropped, so retry once
        let chip = app.buttons["Remove Brooklyn"]
        if !chip.waitForExistence(timeout: 3) { brooklyn.tap() }
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "selecting Brooklyn did not add a chip")
        app.buttons["location-done"].tap()
        // back on the home screen the chip (with its remove button) sits in the field
        XCTAssertTrue(app.buttons["Remove Brooklyn"].waitForExistence(timeout: 5))
    }

    /// Under Search: the alerts banner (owner, 2026-11-29; was one fixed
    /// "Sign up for lottery alerts" link since 2026-10-14), no rotating Plus
    /// row. Signed out it opens the alerts sign-in.
    func testSearchShowsLotteryAlertsLink() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash"]
        app.launch()
        let link = app.buttons["search-lottery-alerts"]
        for _ in 0..<6 where !link.isHittable { app.swipeUp() }
        XCTAssertTrue(link.waitForExistence(timeout: 30), "Search shows the lottery alerts link")
        XCTAssertTrue(link.label.contains("Lottery & re-rental alerts"), link.label)
        XCTAssertTrue(link.label.contains("8 AM daily"), "without Plus, alerts come at 8 AM: \(link.label)")
        XCTAssertGreaterThanOrEqual(link.frame.height, 44, "the banner is one big tap target")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "search-alerts-banner"; shot.lifetime = .keepAlways; add(shot)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'plus-promo-'")).firstMatch.exists, "the rotating Plus row is gone")
        XCTAssertFalse(app.staticTexts["Have AI review your lease"].exists)
        link.tap()
        XCTAssertTrue(app.staticTexts["Sign in for lottery alerts"].waitForExistence(timeout: 10), "the link opens the alerts sign-in")
        app.buttons["Cancel"].tap()
    }

    /// Both price bounds are set on one wheel now rather than typed into two
    /// text fields. Two things this pins that a build cannot: the boxes open
    /// the picker at all (they are Buttons, and a Button whose label is a
    /// styled box is exactly the shape that collapses into an untappable
    /// element), and Done writes BOTH wheels back — the min wheel and the max
    /// wheel are separate selections and only one of them used to exist.
    func testPriceWheelSetsBothBounds() throws {
        relaunchOnIncrements()
        let minBox = app.buttons["price-Minimum price"]
        let maxBox = app.buttons["price-Maximum price"]
        XCTAssertTrue(minBox.waitForExistence(timeout: 20))

        // Clear first. The home screen restores the last query from
        // @AppStorage, so a run that inherited $1,000-$3,000 from the previous
        // one would pass this test without the sheet writing anything.
        openPriceSheet(from: minBox)
        XCTAssertEqual(app.pickerWheels.count, 2, "expected a min and a max wheel")
        spin(app.pickerWheels.element(boundBy: 0), to: "Any")
        spin(app.pickerWheels.element(boundBy: 1), to: "No max")
        app.buttons["price-done"].tap()
        XCTAssertTrue(minBox.waitForExistence(timeout: 5))
        XCTAssertTrue(minBox.label.contains("No min"), "minimum box did not clear: \(minBox.label)")

        openPriceSheet(from: maxBox)
        spin(app.pickerWheels.element(boundBy: 0), to: "$1,000")
        spin(app.pickerWheels.element(boundBy: 1), to: "$3,000")
        app.buttons["price-done"].tap()

        XCTAssertTrue(minBox.waitForExistence(timeout: 5))
        XCTAssertTrue(minBox.label.contains("$1,000"), "minimum box read: \(minBox.label)")
        XCTAssertTrue(maxBox.label.contains("$3,000"), "maximum box read: \(maxBox.label)")
    }

    /// An inverted range comes back in order. Picking $3,000 as the floor and
    /// $1,000 as the ceiling is not a search that can match anything, and the
    /// sheet is the only place both numbers are visible at once, so it is where
    /// the two get put back the right way round.
    func testPriceWheelUninvertsTheRange() throws {
        relaunchOnIncrements()
        let minBox = app.buttons["price-Minimum price"]
        let maxBox = app.buttons["price-Maximum price"]
        XCTAssertTrue(minBox.waitForExistence(timeout: 20))
        openPriceSheet(from: minBox)
        spin(app.pickerWheels.element(boundBy: 0), to: "$3,000")
        spin(app.pickerWheels.element(boundBy: 1), to: "$1,000")
        app.buttons["price-done"].tap()
        XCTAssertTrue(minBox.waitForExistence(timeout: 5))
        XCTAssertTrue(minBox.label.contains("$1,000"), "minimum box read: \(minBox.label)")
        XCTAssertTrue(maxBox.label.contains("$3,000"), "maximum box read: \(maxBox.label)")
    }

    /// The Custom tab is the escape hatch for an exact figure. Only its
    /// presence is asserted — driving the number pad from a UI test is the
    /// flaky part of this suite, and the wheel path above already proves the
    /// sheet commits.
    func testPriceCustomTabOffersTypedEntry() throws {
        app.launch()
        let minBox = app.buttons["price-Minimum price"]
        XCTAssertTrue(minBox.waitForExistence(timeout: 20))
        minBox.tap()
        let mode = app.segmentedControls["price-mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 10))
        mode.buttons["Custom"].tap()
        XCTAssertTrue(app.textFields["price-custom-low"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["price-custom-high"].exists)
        // The way back to the wheel sits under the fields, because iPad's
        // floating number pad covers the Increments tab above them.
        XCTAssertTrue(app.buttons["price-use-wheel"].exists, "there must be a way back to the wheel")
        // Driving that round trip is iPhone-only. On an iPad simulator with the
        // minimized (floating) pad up, EVERY control in this sheet reads as not
        // hittable and even a coordinate tap is swallowed — the app is fine,
        // the touch never arrives (measured 2026-09-23). The mode switch itself
        // is covered on both platforms by openPriceSheet(), which opens the
        // sheet in Custom and taps back before each wheel test.
        guard app.windows.element(boundBy: 0).frame.width < 700 else { return }
        app.buttons["price-use-wheel"].tap()
        showIncrements()
        app.buttons["price-done"].tap()
    }

    /// The banner is the wordmark, and it is decoration: the owner had a tap
    /// open Look Around for a day and took it back out (2026-09-20), and a
    /// re-rental photo with a borough badge for half a day on 2026-09-23. So
    /// it must not be a button and must carry no photos.
    func testHeroBannerIsDecorationOnly() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash"]
        app.launch()
        let banner = app.descendants(matching: .any)["hero-banner"].firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 20), "the banner should be there")
        XCTAssertTrue(banner.label.contains("Find A Crib"), "the banner carries the wordmark: \(banner.label)")
        XCTAssertFalse(app.buttons["hero-banner"].exists, "the banner is not a button")
        XCTAssertFalse(app.descendants(matching: .any)["hero-rerental"].firstMatch.exists,
                       "no re-rental photo banner (owner, 2026-09-23)")
        XCTAssertFalse(app.descendants(matching: .any)["hero-tile"].firstMatch.exists, "no street photos in the banner (owner, 2026-09-22)")
        banner.tap()
        XCTAssertFalse(app.buttons["hero-lookaround-close"].waitForExistence(timeout: 4), "tapping must open nothing")
        XCTAssertTrue(app.buttons["city-field"].exists, "and leaves Search where it was")
        XCTAssertFalse(banner.label.contains("Halloween"), "an everyday banner carries no holiday: \(banner.label)")
        // On a holiday it wears the day (owner, 2026-10-25): the splash's
        // field and the day's line under the city line.
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--holiday", "halloween"]
        app.launch()
        let dressed = app.descendants(matching: .any)["hero-banner"].firstMatch
        XCTAssertTrue(dressed.waitForExistence(timeout: 20))
        XCTAssertTrue(dressed.label.contains("Halloween"), "the banner names the holiday: \(dressed.label)")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "hero-halloween"; shot.lifetime = .keepAlways; add(shot)
    }

    /// The banner runs up under the status bar and Dynamic Island, with no
    /// white strip above it (owner, 2026-10-29), on an ordinary day and on a
    /// holiday. Screenshots: top at rest, scrolled, and another tab, which
    /// is where the status bar's text turns back to black.
    func testHeroBannerRunsUnderTheStatusBar() throws {
        for holiday in [nil, "halloween"] as [String?] {
            app.terminate()
            app.launchArguments = ["--no-launch-prompt", "--no-launch-splash"] + (holiday.map { ["--holiday", $0] } ?? [])
            app.launch()
            let banner = app.descendants(matching: .any)["hero-banner"].firstMatch
            XCTAssertTrue(banner.waitForExistence(timeout: 20))
            // Its frame runs far above the screen (the field drawn for pulling
            // past the top), so measure the bottom edge: 200 pt of banner
            // below a status bar of 20-62 pt, where it used to end at ~259
            // only because it started below a white strip.
            let city = app.buttons["city-field"]
            XCTAssertTrue(city.waitForExistence(timeout: 10))
            // Liquid Glass (2026-11-17): an ordinary day is a large-title
            // header (~80 pt under the status bar); a holiday keeps its 200 pt
            // banner.
            if holiday == nil {
                XCTAssertGreaterThanOrEqual(banner.frame.maxY, 90, "the large title sits below the status bar")
                XCTAssertLessThan(banner.frame.maxY, 200, "an ordinary day's header is a large title, not the old banner")
            } else {
                XCTAssertGreaterThanOrEqual(banner.frame.maxY, 219, "200 pt of banner below the status bar (20 pt on an SE)")
                XCTAssertLessThan(banner.frame.maxY, 270)
            }
            XCTAssertGreaterThan(city.frame.minY, banner.frame.maxY, "the form starts below the banner")
            let name = holiday ?? "everyday"
            let top = XCTAttachment(screenshot: app.screenshot()); top.name = "hero-top-\(name)"; top.lifetime = .keepAlways; add(top)
            app.swipeUp()
            let scrolled = XCTAttachment(screenshot: app.screenshot()); scrolled.name = "hero-scrolled-\(name)"; scrolled.lifetime = .keepAlways; add(scrolled)
        }
        app.buttons["tab-Lotteries"].tap()
        let other = XCTAttachment(screenshot: app.screenshot()); other.name = "hero-other-tab"; other.lifetime = .keepAlways; add(other)
        // A sheet over the banner and a pushed screen keep UIKit's own status
        // bar: only the root's answer changes, and only over the banner.
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--holiday", "halloween"]
        app.launch()
        let city = app.buttons["city-field"]
        XCTAssertTrue(city.waitForExistence(timeout: 20))
        city.tap()
        sleep(1)
        let sheet = XCTAttachment(screenshot: app.screenshot()); sheet.name = "hero-sheet"; sheet.lifetime = .keepAlways; add(sheet)
        app.swipeDown(velocity: .fast)
        let search = app.buttons["search-button"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        sleep(2)
        let pushed = XCTAttachment(screenshot: app.screenshot()); pushed.name = "hero-pushed-results"; pushed.lifetime = .keepAlways; add(pushed)
    }

    /// No pests sits with No violations under Building condition (owner,
    /// 2026-10-24), and turning it on shows in the Filter count.
    func testFiltersOfferNoPests() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "results"]
        app.launch()
        let filter = app.buttons["results-filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 60))
        filter.tap()
        let pests = app.switches["filter-no-pests"]
        // Scrolled until the whole row is on screen, not just its centre:
        // with the row's top edge peeking above the bottom of the sheet it
        // counted as hittable and the tap landed off the switch (2026-10-25).
        let bottom = app.windows.firstMatch.frame.maxY - 140
        for _ in 0..<6 where !(pests.exists && pests.isHittable && pests.frame.maxY < bottom) { app.swipeUp() }
        XCTAssertTrue(pests.waitForExistence(timeout: 5), "the filters offer No pests")
        XCTAssertEqual(pests.value as? String, "0", "off by default")
        pests.switches.firstMatch.exists ? pests.switches.firstMatch.tap() : pests.tap()
        XCTAssertEqual(pests.value as? String, "1")
    }

    /// The owner looked for it on Search's Show list, not in Filters
    /// (2026-10-25), so it is in both, and they are one setting.
    func testShowListOffersNoPests() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash"]
        app.launch()
        let row = app.buttons["check-No pests"]
        // Clear of the floating tab bar, not just "hittable": since 796e009
        // the whole bar takes taps (it used to pass them through between its
        // icons), and the 2026-11-19 nightly's full run left this row under it,
        // so the tap landed on the bar. isHittable doesn't see the overlap.
        let tab = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tab-'")).firstMatch
        let bottom = tab.exists ? tab.frame.minY - 16 : app.windows.firstMatch.frame.maxY - 140
        for _ in 0..<6 where !(row.exists && row.isHittable && row.frame.maxY < bottom) { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 20), "Search's Show list offers No pests")
        XCTAssertFalse(row.isSelected, "off by default")
        row.tap()
        XCTAssertTrue(row.isSelected)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "show-no-pests"; shot.lifetime = .keepAlways; add(shot)
    }

    /// `adjust(toPickerWheelValue:)` is a momentum scroll, not a seek: on an
    /// 18-rung wheel it routinely stops one or two rows short, and which row it
    /// lands on depends on where the wheel already was. Asking again from the
    /// new position converges. Failing loudly beats a test that quietly asserts
    /// against whatever row the flick happened to reach.
    /// Relaunch with the price sheet's mode reset — it is remembered across
    /// launches, and a test that inherits Custom finds no wheels.
    func relaunchOnIncrements() {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--price-increments"]
        app.launch()
    }

    func openPriceSheet(from box: XCUIElement) {
        box.tap()
        XCTAssertTrue(app.buttons["price-done"].waitForExistence(timeout: 10),
                      "tapping a price box did not open the picker")
        showIncrements()
    }

    /// The sheet remembers Increments vs Custom on purpose, and in Custom it
    /// raises the number pad as it appears. A tap on "Increments" that lands
    /// during that animation is swallowed and the wheels never come — which
    /// failed two price tests on iPad while passing on iPhone (2026-09-23).
    /// So: tap until the wheels are actually there.
    func showIncrements(file: StaticString = #filePath, line: UInt = #line) {
        let wheel = app.pickerWheels.element(boundBy: 0)
        for _ in 0..<3 {
            if wheel.waitForExistence(timeout: 3) { return }
            let back = app.buttons["price-use-wheel"]
            if back.exists, back.isHittable { back.tap(); continue }
            let increments = app.segmentedControls["price-mode"].buttons["Increments"]
            if increments.exists, increments.isHittable { increments.tap() }
        }
        XCTAssertTrue(wheel.waitForExistence(timeout: 5),
                      "the Increments tab never showed its wheels", file: file, line: line)
    }

    func spin(_ wheel: XCUIElement, to target: String, tries: Int = 5,
                      file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<tries {
            if wheel.value as? String == target { return }
            wheel.adjust(toPickerWheelValue: target)
        }
        XCTAssertEqual(wheel.value as? String, target, "wheel would not settle on \(target)", file: file, line: line)
    }
}

import XCTest

/// Cities beyond NYC: their own records, lotteries, words and landmarks.
/// Part of FindACribUITests (one class, split by screen on 2026-12-05;
/// the test ids stay FindACribUITests/FindACribUITests/test…).
extension FindACribUITests {
    /// Outside New York there are no HPD pests, owner phones or re-rental
    /// sizes: cards keep Share and the form has no Bedrooms (2026-10-13).
    func testOtherCitiesKeepShareAndHaveNoBedrooms() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--city", "la", "--route", "results", "--card-pests", "bedbugs:2"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["card-address"].firstMatch.waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["Share"].firstMatch.exists, "LA cards keep Share")
        XCTAssertFalse(app.buttons["card-pests"].exists, "no pests button outside New York")
        XCTAssertFalse(app.buttons["card-owner-phone"].exists, "no Owner Phone outside New York")
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--city", "la"]
        app.launch()
        XCTAssertTrue(app.buttons["search-button"].waitForExistence(timeout: 90))
        // The search screen can draw New York's form for a moment before the
        // city switches (2026-10-25: failed twice on a Mac at load ~35), so
        // wait for the row to go rather than read it at once.
        XCTAssertTrue(app.descendants(matching: .any)["beds-row"].waitForNonExistence(timeout: 10), "no Bedrooms outside New York")
    }

    /// Outside New York the app must not offer New York's things: the
    /// Lotteries tab (Housing Connect + HPD re-rentals, by borough) is gone,
    /// and the map opens on THAT city — it used to fall back to New York, so
    /// LA's map opened on Manhattan (owner, 2026-09-19).
    func testOtherCitiesListTheirOwnLotteriesAndOpenTheirOwnMap() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--city", "la", "--route", "map"]
        app.launch()
        // LA downloads on first selection, so wait for ITS count to appear
        // rather than for a fixed time.
        let laCount = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '67,5'")).firstMatch
        XCTAssertTrue(laCount.waitForExistence(timeout: 90), "the LA map never finished loading LA")
        // LA has its own openings since 2026-09-24 (Access Housing LA), so the
        // tab is back — listing LA's, never New York's.
        XCTAssertTrue(app.buttons["tab-Lotteries"].exists, "LA lists Access Housing LA's openings")
        XCTAssertFalse(app.buttons["tab-Your Crib"].exists, "Your Crib reads New York's 311 and NYPD data; it must not show in LA")
        // The count pill is the map's own: it says how many of THIS city's
        // buildings the map is showing, so 67,5xx means LA's data on LA's map.
        // (The Search screen underneath still holds its own tiles, so the whole
        // hierarchy cannot be searched for New York place names.)
        XCTAssertTrue(app.descendants(matching: .any)["map-count"].firstMatch.waitForExistence(timeout: 20),
                      "the map should show its count")
        XCTAssertTrue((app.descendants(matching: .any)["map-count"].firstMatch.label).contains("67,5"),
                      "the map is counting another city: \(app.descendants(matching: .any)["map-count"].firstMatch.label)")
        // LA's Lotteries tab: Access Housing LA's openings, no sign-up screen.
        app.buttons["tab-Lotteries"].tap()
        let opening = app.descendants(matching: .any)["opening-card"].firstMatch
        XCTAssertTrue(opening.waitForExistence(timeout: 20) || app.descendants(matching: .any)["lotteries-empty"].firstMatch.exists,
                      "LA's tab should list openings or say none are open")
        XCTAssertFalse(app.buttons["lotteries-signup"].exists, "no New York alert sign-up outside New York")
        if opening.exists {
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Apply on Access Housing LA'")).firstMatch.exists)
            XCTAssertTrue(app.descendants(matching: .any)["lottery-photo"].firstMatch.waitForExistence(timeout: 5),
                          "LA listings show the agency's photo")
            // Filters (owner, 2026-09-24): a way-in chip narrows the list and
            // says so in the count; Clear filters brings it all back.
            let count = app.staticTexts["openings-count"]
            XCTAssertTrue(count.waitForExistence(timeout: 5))
            let lottery = app.buttons["openings-kind-lottery"]
            XCTAssertTrue(lottery.waitForExistence(timeout: 5), "LA lists lotteries and waitlists, so both chips show")
            XCTAssertTrue(app.buttons["segment-4+"].exists, "the Beds strip sits under Rent/Buy")
            XCTAssertTrue(app.buttons["openings-area"].exists, "LA's listings span neighborhoods, so the Area menu shows")
            lottery.tap()
            XCTAssertTrue(count.label.contains(" of "), "filtered, the count says how many of how many: \(count.label)")
            app.buttons["openings-clear"].tap()
            XCTAssertFalse(count.label.contains(" of "), "Clear filters shows every listing again: \(count.label)")
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "la-openings-filters"; shot.lifetime = .keepAlways; add(shot)
        }
    }

    /// The four income-restricted cities (owner, 2026-09-24: "lets add the
    /// four cities - lets only add cities"). Picking Chicago loads its own
    /// buildings, and a building shows its units and who to call. Miami-Dade's
    /// Lotteries tab lists the buildings leasing now.
    func testIncomeRestrictedCitiesLoadTheirBuildingsAndMiamiLeasing() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash"]
        app.launch()
        // Picking a city is remembered across launches, and the tests after
        // this one expect New York: put it back even if this test fails.
        addTeardownBlock { [app] in
            guard let app else { return }
            app.terminate()
            app.launchArguments = ["--no-launch-prompt", "--no-launch-splash"]
            app.launch()
            let field = app.buttons["city-field"]
            guard field.waitForExistence(timeout: 20) else { return }
            field.tap()
            let nyc = app.buttons["city-nyc"]
            if nyc.waitForExistence(timeout: 5) { nyc.tap() }
            _ = app.buttons["search-button"].waitForExistence(timeout: 30)
        }
        let cityField = app.buttons["city-field"]
        XCTAssertTrue(cityField.waitForExistence(timeout: 20))
        cityField.tap()
        let chi = app.buttons["city-chi"]
        XCTAssertTrue(chi.waitForExistence(timeout: 5), "Chicago is in the picker")
        XCTAssertFalse(app.buttons["city-st-nj"].exists, "no state maps (owner: cities only)")
        for id in ["city-mia", "city-atl", "city-phl"] { XCTAssertTrue(app.buttons[id].exists, "\(id) is in the picker") }
        chi.tap()
        let go = app.buttons["search-button"]
        XCTAssertTrue(go.waitForExistence(timeout: 20))
        // Chicago downloads on first selection; wait for its count, not a fixed time.
        expectation(for: NSPredicate(format: "label CONTAINS 'Search' AND NOT (label CONTAINS 'Search 0 ')"), evaluatedWith: go)
        waitForExpectations(timeout: 90)
        XCTAssertFalse(app.buttons["tab-Lotteries"].exists, "Chicago has no lottery feed, so no Lotteries tab")
        XCTAssertFalse(app.buttons["tab-Your Crib"].exists, "Your Crib is New York only")
        let bar = app.buttons["tab-Search"]
        for _ in 0..<4 where !go.isHittable || (bar.exists && go.frame.maxY > bar.frame.minY - 8) { app.swipeUp() }
        go.tap()
        let card = app.buttons["card-address"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20), "results should list Chicago buildings")
        card.tap()
        let block = app.descendants(matching: .any)["affordable-block"].firstMatch
        for _ in 0..<5 where !block.exists { app.swipeUp() }
        XCTAssertTrue(block.waitForExistence(timeout: 10), "a Chicago building shows its income-restricted record")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "chi-building"; shot.lifetime = .keepAlways; add(shot)
        // Miami-Dade (not persisted: --city): its Lotteries tab lists lease-ups.
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--city", "mia"]
        app.launch()
        let lotteriesTab = app.buttons["tab-Lotteries"]
        XCTAssertTrue(lotteriesTab.waitForExistence(timeout: 90), "Miami-Dade lists buildings leasing now")
        lotteriesTab.tap()
        let opening = app.descendants(matching: .any)["opening-card"].firstMatch
        XCTAssertTrue(opening.waitForExistence(timeout: 20) || app.descendants(matching: .any)["lotteries-empty"].firstMatch.exists)
        if opening.exists {
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'View availability'")).firstMatch.exists,
                          "lease-ups open the building's own leasing site, not a search")
        }
        let tabShot = XCTAttachment(screenshot: app.screenshot()); tabShot.name = "mia-leasing"; tabShot.lifetime = .keepAlways; add(tabShot)
    }

    /// Each income-restricted city's results (owner, 2026-09-24, with a
    /// Philadelphia screenshot): its own landmarks over the list, its own badge,
    /// and none of New York's words — not "Rent stabilized", not HPD.
    func testNewCitiesResultsUseTheirOwnWordsAndLandmarks() throws {
        for id in ["chi", "mia", "atl", "phl"] {
            app.terminate()
            app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--city", id, "--route", "results"]
            app.launch()
            let count = app.staticTexts["results-count"]
            XCTAssertTrue(count.waitForExistence(timeout: 90), "\(id): results should open")
            // The headline is the count of buildings ("69 buildings", owner
            // 2026-10-24; a bare number from 10-17); the city's own word is
            // on each card's badge.
            expectation(for: NSPredicate(format: "label MATCHES '^[0-9][0-9,]* buildings?$'"), evaluatedWith: count)
            waitForExpectations(timeout: 60)
            XCTAssertTrue(app.buttons["card-address"].firstMatch.waitForExistence(timeout: 20), "\(id): cards should load")
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == 'Income-restricted' OR label == 'Leasing now'")).firstMatch.waitForExistence(timeout: 10),
                          "\(id): cards carry the city's own badge")
            XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'HPD'")).firstMatch.exists, "\(id): no HPD wording")
            XCTAssertFalse(app.staticTexts["Rent stabilized"].exists, "\(id): no New York badge")
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "results-\(id)"; shot.lifetime = .keepAlways; add(shot)
        }
    }
}

import XCTest

/// A building's page: violations, complaints, agent, law firms, comments, the packet.
/// Part of FindACribUITests (one class, split by screen on 2026-12-05;
/// the test ids stay FindACribUITests/FindACribUITests/test…).
extension FindACribUITests {
    /// Application packet (2026-10-03): Profile -> packet; details typed
    /// once are saved and shown; the email button waits for documents.
    func testApplicationPacketSavesDetails() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "profile"]
        app.launch()
        let open = app.buttons["profile-packet"]
        let h = app.windows.firstMatch.frame.height
        app.openProfileSection("tools", showing: open)
        for _ in 0..<6 where !open.isHittable || open.frame.maxY > h - 140 { app.swipeUp() }
        XCTAssertTrue(open.waitForExistence(timeout: 20), "Profile should offer My documents")
        open.tap()
        XCTAssertTrue(app.navigationBars["My documents"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["packet-kind-w2"].exists, "a W-2 has its own slot")
        XCTAssertFalse(app.buttons["packet-email"].isEnabled, "nothing to email before documents are added")
        app.buttons["packet-edit-profile"].tap()
        let first = app.textFields["packet-first"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap(); first.typeText("Testy")
        app.buttons["packet-save"].tap()
        XCTAssertTrue(app.staticTexts["Testy"].waitForExistence(timeout: 5), "the saved name shows on the packet")
        // leave the phone as it was
        let del = app.buttons["Delete my documents"]
        for _ in 0..<4 where !del.isHittable { app.swipeUp() }
        del.tap()
        app.buttons["Delete everything"].tap()
    }

    /// Violations and complaints are behind an account (2026-09-08, same as
    /// the site): signed out — which the simulator always is — that part
    /// offers sign-in and shows no tiles, and the button opens a sheet that
    /// previews them. Pests, bedbugs and rats show to everyone (owner,
    /// 2026-10-26: only 3 of 83 people signed up at the pest wall).
    func testViolationsGatedWhenSignedOut() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "detail"]
        app.launch()
        XCTAssertTrue(app.buttons["detail-menu"].waitForExistence(timeout: 30))
        let gate = app.buttons["hpd-sign-in"]
        for _ in 0..<12 where !gate.exists { app.swipeUp() }
        XCTAssertTrue(gate.waitForExistence(timeout: 5), "signed out, the HPD section must offer sign-in")
        XCTAssertFalse(app.buttons["open-violations"].exists, "violations tile leaked past the gate")
        XCTAssertTrue(app.buttons["pest-violations"].exists, "signed out, pest violations show without an account")
        XCTAssertTrue(app.buttons["bedbug-inspections"].exists, "signed out, bedbug records show without an account")
        XCTAssertTrue(app.buttons["rodent-inspections"].exists, "signed out, rat records show without an account")
        // The gate opens its own sign-in sheet previewing the records and one
        // Plus feature, not the Profile tab (owner, 2026-10-12).
        gate.tap()
        let box = app.descendants(matching: .any)["records-promise-box"]
        XCTAssertTrue(box.waitForExistence(timeout: 10), "the gate should open the records sign-in sheet")
        XCTAssertFalse(app.staticTexts["Bedbug filings the landlord made, year by year"].exists, "bedbug records are free, not a sign-in promise")
        XCTAssertTrue(app.buttons["sign-in-apple"].exists, "Apple sign-in should be on the sheet")
        XCTAssertLessThan(box.frame.minY, app.buttons["sign-in-apple"].frame.minY, "the preview sits above Apple/Google")
        XCTAssertTrue(app.buttons["records-promise-plus"].exists, "one Plus feature with a Get Plus button")
        XCTAssertTrue(app.staticTexts["Plus: real-time lottery alerts, the minute one opens"].exists, "the Plus row sells real-time alerts")
        XCTAssertTrue(app.buttons["create-account-toggle"].isHittable, "No account? Create one must stay on screen")
        // Get Plus opens the Plus page led by real-time alerts.
        app.buttons["records-promise-plus"].tap()
        XCTAssertTrue(app.buttons["paywall-close"].waitForExistence(timeout: 10), "Get Plus opens the Plus page")
        XCTAssertTrue(app.staticTexts["WHAT YOU TAPPED"].exists, "the tapped feature leads the page")
        XCTAssertTrue(app.staticTexts["Real-time alerts"].exists)
    }

    /// "Sign in to see who runs this building" (owner, 2026-10-12) opens a
    /// sheet previewing the agent and owner, with the agent's phone number as
    /// the Plus row — not the Profile tab.
    func testAgentSignInPreviewsWhoRunsTheBuilding() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "detail"]
        app.launch()
        XCTAssertTrue(app.buttons["detail-menu"].waitForExistence(timeout: 30))
        let gate = app.buttons["agent-sign-in"]
        let h = app.windows.firstMatch.frame.height
        for _ in 0..<14 where !gate.isHittable || gate.frame.maxY > h - 140 { app.swipeUp() }
        XCTAssertTrue(gate.waitForExistence(timeout: 5), "signed out, Managing agent offers sign-in")
        gate.tap()
        let box = app.descendants(matching: .any)["agent-promise-box"]
        XCTAssertTrue(box.waitForExistence(timeout: 10), "the sign-in sheet previews who runs the building")
        XCTAssertTrue(app.staticTexts["Who owns the building, and its head officer"].exists)
        XCTAssertTrue(app.buttons["agent-promise-plus"].exists, "the phone number is the Plus row, with Get Plus")
        XCTAssertTrue(app.buttons["sign-in-apple"].exists)
        XCTAssertLessThan(box.frame.minY, app.buttons["sign-in-apple"].frame.minY, "the preview sits above Apple/Google")
    }

    /// Under "Cafés nearby", at least three housing law firms from the
    /// building's own borough (owner, 2026-10-14); both rows sit above About.
    func testDetailListsBoroughHousingLawFirmsAboveAbout() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "detail"]
        app.launch()
        XCTAssertTrue(app.buttons["detail-menu"].waitForExistence(timeout: 30))
        let firms = app.descendants(matching: .any)["housing-law-firms"].firstMatch
        for _ in 0..<20 where !firms.exists { app.swipeUp() }
        XCTAssertTrue(firms.waitForExistence(timeout: 5), "a New York building lists housing law firms")
        let title = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Housing law firms for '")).firstMatch
        XCTAssertTrue(title.exists)
        XCTAssertGreaterThanOrEqual(app.buttons.matching(identifier: "law-firm-card").count, 3, "at least three firms")
        let about = app.staticTexts["About"]
        for _ in 0..<6 where !about.exists { app.swipeUp() }
        XCTAssertTrue(about.exists)
        XCTAssertLessThan(title.frame.minY, about.frame.minY, "the firms come before About")
        let cafes = app.descendants(matching: .any)["nearby-cafes"].firstMatch
        if cafes.exists { XCTAssertLessThan(cafes.frame.minY, firms.frame.minY, "cafés come first, firms right under") }
    }

    /// The records screen's "N open" is the city's count now, not the weekly
    /// banked one (owner, 2026-10-24: 129 Carlton Ave said "0 open" above a
    /// list of open complaints). Live data, so it checks the contradiction
    /// itself: any Open row in the list means the count can't be 0.
    func testComplaintsOpenCountAgreesWithTheList() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "hpdc:3020440004"]
        app.launch()
        let count = app.staticTexts["hpd-open-count"]
        XCTAssertTrue(count.waitForExistence(timeout: 30), "the complaints screen shows its open count")
        let openRow = app.staticTexts["Open"].firstMatch
        if openRow.waitForExistence(timeout: 20) {
            let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != '0 open'"), object: count)
            XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: 15), .completed, "an Open complaint is listed, but the count says \(count.label)")
        }
    }

    /// Violations & inspections leads and About is the last section (owner,
    /// 2026-09-19): violations are what people tap most on a building page.
    func testViolationsFirstAndAboutLast() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "detail"]
        app.launch()
        XCTAssertTrue(app.buttons["detail-menu"].waitForExistence(timeout: 30))
        let violations = app.staticTexts["Violations & inspections"]
        let agent = app.staticTexts["Managing agent"]
        let about = app.staticTexts["About"]
        XCTAssertTrue(violations.waitForExistence(timeout: 5))
        var violY = violations.frame.minY
        // Scroll in steps, keeping each heading's position relative to About's
        // as both come on screen, until About appears.
        var agentAbove = false
        for _ in 0..<20 where !about.exists {
            if agent.exists { agentAbove = true }
            app.swipeUp()
        }
        if agent.exists, about.exists { agentAbove = agent.frame.minY < about.frame.minY }
        if violations.exists { violY = violations.frame.minY }
        XCTAssertTrue(about.exists, "About should be reachable at the bottom")
        XCTAssertTrue(agentAbove, "Managing agent must come before About")
        XCTAssertLessThan(violY, about.frame.minY, "Violations & inspections must sit above About")
    }

    /// The building screen's bottom bar carries Comments, not Share (Share
    /// moved into the ··· menu, owner 2026-09-20), and signed out the sheet
    /// asks people to sign up rather than showing the thread.
    func testCommentsButtonReplacesShareAndGatesOnSignUp() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "detail"]
        app.launch()
        let comments = app.buttons["detail-comments"]
        XCTAssertTrue(comments.waitForExistence(timeout: 30), "the bottom bar should offer Comments")
        XCTAssertFalse(app.buttons["Share"].exists, "Share belongs in the ··· menu now")
        comments.tap()
        XCTAssertTrue(app.buttons["comments-signup"].waitForExistence(timeout: 10), "signed out: the sheet asks for an account")
        XCTAssertFalse(app.descendants(matching: .any)["comment-row"].firstMatch.exists, "no thread without an account")
        XCTAssertFalse(app.textFields["comment-field"].exists, "and no way to type one")
        XCTAssertFalse(app.buttons["comment-report"].exists, "nothing to report without a thread")
        // What an account gets, and Apple/Google right there (owner, 2026-10-27).
        XCTAssertTrue(app.descendants(matching: .any)["purpose-promise-box"].exists, "comments list what an account gets")
        XCTAssertTrue(app.buttons["sign-in-apple"].exists && app.buttons["sign-in-google"].exists, "Apple and Google sit on the comments screen")
        app.buttons["comments-signup"].tap()
        XCTAssertTrue(app.staticTexts["Sign up to comment"].waitForExistence(timeout: 5), "email sign-up says what it is for, not lottery alerts")
        XCTAssertFalse(app.staticTexts["Sign in for lottery alerts"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["purpose-promise-box"].exists, "the sheet keeps the comment rows")
        app.buttons["Cancel"].tap()
        app.buttons["Close"].tap()
        XCTAssertTrue(comments.waitForExistence(timeout: 10))
        // Share is still reachable from the menu.
        app.buttons["detail-menu"].tap()
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 5), "the menu keeps Share")
    }

    /// A building outside New York shows the record ITS city publishes, and
    /// never New York's wording.
    ///
    /// Until 2026-09-12 the detail screen was New York's for every city: an LA
    /// parcel carried "Registered with NYS Homes and Community Renewal", a
    /// "Managing agent" section with no agent to show, and HPD violation tiles
    /// wired to NYC Open Data. DC is the check here because its record blob is
    /// the smallest download of the three — the other cities ship no seed in
    /// the bundle, so this test needs the network and a patient timeout.
    func testOtherCityShowsItsOwnRecord() throws {
        for (city, heading) in [("la", "LAHD record"), ("sf", "Rent Board record"),
                                ("dc", "Owner & assessor record")] {
            app.terminate()
            app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--city", city, "--route", "detail"]
            app.launch()
            XCTAssertTrue(app.buttons["detail-menu"].waitForExistence(timeout: 90),
                          "\(city) buildings never downloaded — this test needs the network")
            XCTAssertTrue(app.staticTexts[heading].waitForExistence(timeout: 20),
                          "a \(city) building must show its own record panel")
            // New York's chrome must be gone, not merely empty.
            XCTAssertFalse(app.staticTexts["Managing agent"].exists, "NYC's agent section leaked into \(city)")
            XCTAssertFalse(app.buttons["pill-Alerts"].exists, "alerts are NY-fed; the pill must not show in \(city)")
            XCTAssertFalse(app.staticTexts["Violations & inspections"].exists, "NYC's HPD section leaked into \(city)")
            XCTAssertFalse(app.buttons["open-violations"].exists, "NYC's violations tile leaked into \(city)")
            XCTAssertFalse(app.staticTexts.containing(
                NSPredicate(format: "label CONTAINS 'Homes and Community Renewal'")).firstMatch.exists,
                "New York's register is named on a \(city) building")
            // …and the two cities that publish no violations have to say so,
            // rather than leave a gap that reads as a clean building.
            if city != "la" {
                XCTAssertTrue(app.staticTexts.containing(
                    NSPredicate(format: "label CONTAINS 'housing-code violations by street address' OR label CONTAINS 'publishes no housing-code violation'")).firstMatch.exists,
                    "\(city) must say its violations are unpublished, not show nothing")
            }
        }
    }
}

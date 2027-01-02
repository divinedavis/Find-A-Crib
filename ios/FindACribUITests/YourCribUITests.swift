import XCTest

/// Your Crib: pests, calls, crime, chips and the building chat.
/// Part of FindACribUITests (one class, split by screen on 2026-12-05;
/// the test ids stay FindACribUITests/FindACribUITests/test…).
extension FindACribUITests {
    /// Your Crib (owner, 2026-10-15; replaced Events): an address shows its
    /// 311 calls with pests first, the six-month crime line, and the Plus
    /// gates. --casa-demo opens a sample building with no network.
    func testYourCasaShowsPestsCallsAndCrime() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--casa-demo"]
        app.launch()
        let tab = app.buttons["tab-Your Crib"]
        XCTAssertTrue(tab.waitForExistence(timeout: 20), "New York should have a Your Crib tab")
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: tab)
        XCTAssertEqual(XCTWaiter().wait(for: [hittable], timeout: 5), .completed, "Your Crib must fit on the bar")
        tab.tap()
        XCTAssertTrue(app.descendants(matching: .any)["casa-address"].waitForExistence(timeout: 10), "the address field leads the tab")
        let pests = app.descendants(matching: .any)["casa-pests"]
        XCTAssertTrue(pests.waitForExistence(timeout: 10), "the sample building opens")
        XCTAssertTrue(pests.label.contains("2 pest calls"), "pests lead: \(pests.label)")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "casa-call").count, 4, "every call in the past year is listed")
        let chart = app.descendants(matching: .any)["casa-crime-chart"]
        for _ in 0..<4 where !chart.exists { app.swipeUp() }
        XCTAssertTrue(chart.waitForExistence(timeout: 5), "the six-month crime line shows")
        // Not signed in: Plus history asks for an account first.
        let history = app.buttons["casa-history"]
        for _ in 0..<3 where !history.isHittable { app.swipeUp() }
        XCTAssertTrue(history.exists, "older calls are offered")
        // Signed out, the history button's sheet leads with the history.
        history.tap()
        add(XCTAttachment(screenshot: app.screenshot()))
        XCTAssertTrue(app.staticTexts["Sign in to see the full history"].waitForExistence(timeout: 5), "the history sheet names its feature")
        XCTAssertTrue(app.descendants(matching: .any)["casa-promise-box"].exists, "and lists what Plus adds")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "your-casa"; shot.lifetime = .keepAlways; add(shot)
        // Not signed in: "Alert me" opens the sign-in sheet with what the
        // alerts are, like the other sign-in sheets (owner, 2026-10-15).
        let alert = app.buttons["casa-alert"]
        for _ in 0..<4 where !alert.isHittable { app.swipeDown() }
        XCTAssertTrue(alert.isHittable, "Turn on alerts shows")
        alert.tap()
        XCTAssertTrue(app.descendants(matching: .any)["casa-promise-box"].waitForExistence(timeout: 5),
                      "the sign-in sheet lists what Your Crib alerts include")
        XCTAssertTrue(app.buttons["casa-promise-plus"].exists, "with a Get Plus button")
        // Crime alerts are free since 10/19; the box says so first.
        XCTAssertTrue(app.staticTexts["Free: crime alerts within half a mile of your building"].exists, "crime alerts are offered free")
        let sheet = XCTAttachment(screenshot: app.screenshot()); sheet.name = "your-crib-signin"; sheet.lifetime = .keepAlways; add(sheet)
    }

    /// Each NYPD report under the crime chart (owner, 2026-11-06: the alert
    /// said "11 robberies" and Your Crib only had the chart).
    /// Pulling Your Crib shows the status pill, not the system spinner
    /// (owner, 2026-12-06: "yes replace the spinner"), and says what it found.
    func testYourCribPullShowsTheRefreshPill() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "casa", "--casa-demo"]
        app.launch()
        if !app.descendants(matching: .any)["casa-pests"].waitForExistence(timeout: 10) {
            app.buttons["tab-Your Crib"].tap()   // --tab may not know this tab
        }
        let pests = app.descendants(matching: .any)["casa-pests"]
        XCTAssertTrue(pests.waitForExistence(timeout: 20), "the sample building opens")
        let pill = app.descendants(matching: .any)["refresh-pill"].firstMatch
        XCTAssertFalse(pill.exists, "nothing shows at rest")
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 260)), withVelocity: .slow, thenHoldForDuration: 0.6)
        XCTAssertTrue(pill.waitForExistence(timeout: 5), "a pull shows the refresh pill")
        // Read it at once and often: the answer shows for two seconds, and a
        // once-a-second predicate wait missed it (2026-12-06).
        var said = pill.label
        let until = Date().addingTimeInterval(4)
        while Date() < until, !said.hasPrefix("Up to date"), pill.exists { said = pill.label; usleep(100_000) }
        XCTAssertTrue(said.hasPrefix("Up to date") && said.contains("4 311 calls"), "the pill says what the pull found: \(said)")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "crib-refresh-pill"; shot.lifetime = .keepAlways; add(shot)
        XCTAssertFalse(app.activityIndicators.firstMatch.exists, "no system spinner")
        XCTAssertTrue(pill.waitForNonExistence(timeout: 15), "the pill folds away when it is done")
        XCTAssertTrue(pests.exists, "the building is still there")
    }

    func testYourCribListsEachCrimeReport() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--casa-demo", "--tab", "casa"]
        app.launch()
        let title = app.staticTexts["casa-reports-title"]
        for _ in 0..<6 where !title.exists { app.swipeUp() }
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the reports sit under the crime chart")
        let rows = app.descendants(matching: .any).matching(identifier: "casa-report")
        XCTAssertEqual(rows.count, 5, "five, then the rest on a tap")
        XCTAssertTrue(rows.firstMatch.label.contains("Robbery"), rows.firstMatch.label)
        let more = app.buttons["casa-reports-more"]
        // Clear of the floating tab bar before the tap. "Hittable" is true
        // for a button the bar covers, and a tap there goes to the bar: the
        // ship's full iPhone pass failed twice in a row here with no reports
        // left on screen 0.4 s after the tap (2026-12-07), while the test
        // alone passed. Small drags, so the button is not flung past.
        let bar = app.buttons["tab-Your Crib"]
        // Twelve since 2026-12-25: the violations card sits above the chart
        // now and the page is a screen longer.
        for _ in 0..<12 where !more.isHittable || more.frame.maxY > bar.frame.minY - 16 {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -140)), withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        XCTAssertLessThanOrEqual(more.frame.maxY, bar.frame.minY - 16, "Show all sits above the tab bar")
        more.tap()
        let until = Date().addingTimeInterval(5)
        while Date() < until, rows.count != 6 { usleep(200_000) }
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "crime-reports-all"; shot.lifetime = .keepAlways; add(shot)
        XCTAssertTrue(title.exists, "still on Your Crib's reports after the tap")
        XCTAssertEqual(rows.count, 6, "Show all lists every report")
    }

    /// Option 2 (owner, 2026-12-03): chips filter both lists.
    func testYourCribChipsFilterReportsAndCalls() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--casa-demo", "--tab", "casa"]
        app.launch()
        let calls = app.descendants(matching: .any).matching(identifier: "casa-call")
        XCTAssertTrue(calls.firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(calls.count, 4)
        let open = app.buttons["casa-call-chip-open"]
        XCTAssertTrue(open.waitForExistence(timeout: 5), "an Open chip")
        open.tap()
        XCTAssertEqual(calls.count, 1, "only the open call")
        app.buttons["casa-call-chip-all"].tap()
        XCTAssertEqual(calls.count, 4)
        let title = app.staticTexts["casa-reports-title"]
        for _ in 0..<6 where !title.exists { app.swipeUp() }
        let chip = app.buttons.matching(identifier: "casa-report-chip").firstMatch
        for _ in 0..<3 where !chip.isHittable { app.swipeUp() }
        XCTAssertTrue(chip.label.hasPrefix("Street"), "the biggest group first: \(chip.label)")
        chip.tap()
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "casa-report").count, 3, "the street reports")
        sleep(1)   // past the filter's fade
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "your-crib-chips"; shot.lifetime = .keepAlways; add(shot)
    }

    /// The crime alert's link opens Your Crib on the list of reports, not the
    /// top of the page (owner, 2026-11-06).
    func testCrimeAlertLinkLandsOnTheReports() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--casa-demo", "--tab", "casa"]
        app.launch()
        XCTAssertTrue(app.staticTexts["casa-place"].waitForExistence(timeout: 20))
        let title = app.staticTexts["casa-reports-title"]
        app.open(URL(string: "findacrib://casa/crime")!)
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        let shown = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: title)
        wait(for: [shown], timeout: 10)
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "casa-report").firstMatch.isHittable, "with its first report on screen")
        add(XCTAttachment(screenshot: app.screenshot()))
    }

    /// Building chat (owner, 2026-10-17): a button right under the address
    /// in Your Crib opens the building's chat; signed out, it asks to sign in
    /// and says the chat is end-to-end encrypted.
    func testYourCribOpensBuildingChat() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--casa-demo", "--tab", "casa"]
        app.launch()
        let place = app.staticTexts["casa-place"]
        XCTAssertTrue(place.waitForExistence(timeout: 20))
        let chat = app.buttons["casa-chat"]
        XCTAssertTrue(chat.waitForExistence(timeout: 5), "Building chat sits under the address")
        XCTAssertLessThan(place.frame.maxY, chat.frame.minY, "below the address")
        XCTAssertLessThan(chat.frame.minY - place.frame.maxY, 80, "directly below it")
        chat.tap()
        XCTAssertTrue(app.buttons["chat-signin"].waitForExistence(timeout: 5), "signed out, the chat asks to sign in")
        XCTAssertTrue(app.staticTexts["End-to-end encrypted"].exists)
        // What joining gets, a Plus row, and Apple/Google on the screen (2026-10-27).
        XCTAssertTrue(app.descendants(matching: .any)["purpose-promise-box"].exists, "the chat lists what an account gets")
        XCTAssertTrue(app.buttons["purpose-promise-plus"].exists, "with a Get Plus button on the Plus row")
        XCTAssertTrue(app.buttons["sign-in-apple"].exists && app.buttons["sign-in-google"].exists, "Apple and Google sit on the chat screen")
        add(XCTAttachment(screenshot: app.screenshot()))
        app.buttons["Close"].tap()
    }

    /// Building chat room in Instagram's layout (owner, 2026-10-23, from a
    /// screen recording): yours on the right, neighbors' on the left; centred
    /// time lines; a reply quote and a reaction; hold for reactions + menu;
    /// swipe right to reply; Unsend; typing bubble; details in a sheet.
    func testBuildingChatRoomLayoutAndTyping() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--casa-demo", "--chat-demo", "--tab", "casa"]
        app.launch()
        let chat = app.buttons["casa-chat"]
        XCTAssertTrue(chat.waitForExistence(timeout: 20))
        chat.tap()
        let typing = app.descendants(matching: .any)["chat-typing"]
        XCTAssertTrue(typing.waitForExistence(timeout: 5), "someone typing shows a bubble")
        XCTAssertTrue(typing.label.contains("is typing"), typing.label)
        let stamps = app.descendants(matching: .any).matching(identifier: "chat-stamp")
        XCTAssertGreaterThanOrEqual(stamps.count, 2, "Yesterday and Today get centred time lines")
        func message(_ text: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: "chat-message").matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        }
        let mine = message("Back on here"), theirs = message("Radiators are cold")
        XCTAssertTrue(mine.exists && theirs.exists)
        // Against each other, not the screen: on iPad the room is a centred
        // 720 pt column, so a neighbor's bubble starts well inside the edge.
        XCTAssertGreaterThan(mine.frame.minX, theirs.frame.minX + 80, "yours sit right of a neighbor's: \(mine.frame) vs \(theirs.frame)")
        XCTAssertTrue(app.descendants(matching: .any)["chat-quote"].exists, "a reply shows what it answers")
        XCTAssertTrue(app.buttons["chat-reactions"].exists, "a reaction sits under its bubble")
        XCTAssertFalse(app.staticTexts["You"].exists, "your messages carry no \"You\" label")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "building-chat-room"; shot.lifetime = .keepAlways; add(shot)

        // Hold a neighbor's message: reactions above, actions below.
        theirs.press(forDuration: 0.6)
        XCTAssertTrue(app.descendants(matching: .any)["chat-hold-menu"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["chat-menu-reply"].exists && app.buttons["chat-menu-report"].exists)
        XCTAssertFalse(app.buttons["chat-menu-unsend"].exists, "only your own messages can be unsent")
        let held = XCTAttachment(screenshot: app.screenshot()); held.name = "building-chat-hold"; held.lifetime = .keepAlways; add(held)
        app.buttons["chat-react-😂"].tap()
        XCTAssertTrue(app.buttons["chat-reactions"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.buttons.matching(identifier: "chat-reactions").count, 2, "the new reaction joins the earlier one")

        // Swipe right to reply, then send.
        let start = theirs.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 160, dy: 0)))
        XCTAssertTrue(app.descendants(matching: .any)["chat-replying"].waitForExistence(timeout: 3), "swiping right starts a reply")
        let input = app.textFields["chat-input"].exists ? app.textFields["chat-input"] : app.textViews["chat-input"]
        input.tap(); input.typeText("Mine too")
        app.buttons["chat-send"].tap()
        let sent = message("Mine too")
        XCTAssertTrue(sent.waitForExistence(timeout: 3))
        XCTAssertFalse(app.descendants(matching: .any)["chat-replying"].exists, "the reply bar clears once sent")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "chat-quote").count, 2)

        // Unsend it.
        sent.press(forDuration: 0.6)
        XCTAssertTrue(app.buttons["chat-menu-unsend"].waitForExistence(timeout: 3))
        app.buttons["chat-menu-unsend"].tap()
        XCTAssertTrue(sent.waitForNonExistence(timeout: 3), "unsent messages leave the room")

        // Details stay one sheet away.
        theirs.press(forDuration: 0.6)
        XCTAssertTrue(app.buttons["chat-menu-details"].waitForExistence(timeout: 3))
        app.buttons["chat-menu-details"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["chat-detail"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["chat-detail-report"].exists, "with Report")
    }

    /// PREVIEW capture, not a check of shipped behaviour: the building chat
    /// in each of the five looks, light and dark, and one with a line pulled
    /// out (owner, 2027-01-01: "show me different variations of a modern
    /// chat theme with varying colors. Show 5 examples").
    func testChatThemePreviews() throws {
        func shot(_ name: String) { let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
        for theme in ["standard", "harbor", "sunset", "grape", "forest", "ink"] {
            for scheme in ["light", "dark"] {
                app.terminate()
                app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--casa-demo", "--chat-demo", "--tab", "casa",
                                       "--chat-theme", theme, "--chat-draft", "On my way down", "--\(scheme)"]
                app.launch()
                let chat = app.buttons["casa-chat"]
                XCTAssertTrue(chat.waitForExistence(timeout: 20))
                chat.tap()
                let three = app.descendants(matching: .any).matching(identifier: "chat-message")
                    .matching(NSPredicate(format: "label CONTAINS %@", "Did the super come by?")).firstMatch
                XCTAssertTrue(three.waitForExistence(timeout: 8), "\(theme) \(scheme) opens")
                // A draft is in the box, so Send shows in the look's colour.
                XCTAssertTrue(app.buttons["chat-send"].waitForExistence(timeout: 3))
                shot("theme-\(theme)-\(scheme)")
                guard scheme == "light", theme != "standard" else { continue }
                // The middle line pulled out and let go: the reply chip in the look's accent.
                let from = three.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
                from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 150, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.3)
                XCTAssertTrue(app.staticTexts["chat-reply-line"].waitForExistence(timeout: 3), "\(theme): a line can be pulled")
                shot("theme-\(theme)-reply")
            }
        }
    }

    /// The chat's type follows the phone's text size (owner, 2027-01-01:
    /// "Font size needs to match accessibility settings on the phone"). The
    /// same room at the default, the smallest and a large accessibility
    /// setting: the text changes size, and the room still works when it is big.
    func testBuildingChatFollowsThePhonesTextSize() throws {
        func open(_ size: String?) -> CGFloat {
            app.terminate()
            app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--casa-demo", "--chat-demo", "--tab", "casa"]
                + (size.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? [])
            app.launch()
            let chat = app.buttons["casa-chat"]
            XCTAssertTrue(chat.waitForExistence(timeout: 20))
            chat.tap()
            let m = app.descendants(matching: .any).matching(identifier: "chat-message")
                .matching(NSPredicate(format: "label CONTAINS %@", "Did the super come by?")).firstMatch   // near the bottom: the list is lazy
            XCTAssertTrue(m.waitForExistence(timeout: 8), "the room opens at \(size ?? "the default")")
            return m.frame.height
        }
        func shot(_ name: String) { let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
        let normal = open(nil); shot("text-size-default")
        let small = open("UICTContentSizeCategoryXS"); shot("text-size-smallest")
        XCTAssertLessThan(small, normal, "smaller text makes a shorter bubble")
        let big = open("UICTContentSizeCategoryAccessibilityXL"); shot("text-size-accessibility")
        XCTAssertGreaterThan(big, normal * 1.6, "an accessibility size makes the text much bigger")

        // Big, the room still does its job: type, send, and the message is there.
        let input = app.descendants(matching: .any)["chat-input"]
        XCTAssertTrue(input.isHittable, "the message box is on screen")
        input.tap(); input.typeText("Big text")
        let send = app.buttons["chat-send"]
        XCTAssertTrue(send.waitForExistence(timeout: 3) && send.isHittable, "and so is Send")
        send.tap()
        let sent = app.descendants(matching: .any).matching(identifier: "chat-message")
            .matching(NSPredicate(format: "label CONTAINS %@", "Big text")).firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(sent.frame.maxX, app.windows.firstMatch.frame.maxX, "a bubble never runs off the screen")
        shot("text-size-accessibility-sent")
        // Hold a neighbor's message, the longest menu: its rows fit the screen too.
        let theirs = app.descendants(matching: .any).matching(identifier: "chat-message")
            .matching(NSPredicate(format: "label CONTAINS %@", "Did the super come by?")).firstMatch
        theirs.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).press(forDuration: 0.8)
        let reply = app.buttons["chat-menu-reply"]
        XCTAssertTrue(reply.waitForExistence(timeout: 3), "the hold menu opens")
        let last = app.buttons["chat-menu-block"]
        XCTAssertTrue(last.exists && last.frame.maxY <= app.windows.firstMatch.frame.maxY, "and its last row is on screen")
        shot("text-size-accessibility-menu")
    }

    /// Reply to one line (owner, 2027-01-01, from a screen recording: "Reply
    /// to the question, not the whole message"): in a neighbor's message of
    /// several lines, pulling a line right quotes that line alone; the ✕
    /// takes it back; a message of one line is still answered whole.
    func testBuildingChatRepliesToOneLine() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--casa-demo", "--chat-demo", "--tab", "casa"]
        app.launch()
        let chat = app.buttons["casa-chat"]
        XCTAssertTrue(chat.waitForExistence(timeout: 20))
        chat.tap()
        func message(_ text: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: "chat-message").matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        }
        let three = message("Did the super come by?")
        XCTAssertTrue(three.waitForExistence(timeout: 5), "the demo room has a message of three lines")
        let replying = app.descendants(matching: .any)["chat-replying"]
        let lineChip = app.staticTexts["chat-reply-line"]
        // The bubble is three lines tall: pull the one at this height to the right.
        func pull(line: Int, hold: TimeInterval = 0) {
            let start = three.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: (Double(line) + 0.5) / 3))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 150, dy: 0)), withVelocity: .slow, thenHoldForDuration: hold)
        }

        pull(line: 2, hold: 1.2)
        XCTAssertTrue(replying.waitForExistence(timeout: 3), "pulling a line right starts a reply")
        XCTAssertTrue(lineChip.exists, "with the line as its own chip")
        XCTAssertEqual(lineChip.label, "Should we still call 311?", "the last line, and only it")
        let chipShot = XCTAttachment(screenshot: app.screenshot()); chipShot.name = "line-reply-chip-last"; chipShot.lifetime = .keepAlways; add(chipShot)

        // The ✕ takes it back; another line can be picked instead.
        app.buttons["chat-reply-cancel"].tap()
        XCTAssertTrue(replying.waitForNonExistence(timeout: 3))
        pull(line: 1, hold: 1.2)
        XCTAssertTrue(lineChip.waitForExistence(timeout: 3))
        XCTAssertEqual(lineChip.label, "Did the super come by?")
        let chip = XCTAttachment(screenshot: app.screenshot()); chip.name = "line-reply-chip"; chip.lifetime = .keepAlways; add(chip)

        // Sent, the reply quotes that one line and nothing else of the message.
        let input = app.textFields["chat-input"].exists ? app.textFields["chat-input"] : app.textViews["chat-input"]
        input.tap(); input.typeText("Yes, at 9")
        app.buttons["chat-send"].tap()
        XCTAssertTrue(message("Yes, at 9").waitForExistence(timeout: 3))
        XCTAssertFalse(replying.exists, "the reply bar clears once sent")
        // The quote reads as its caption then the line, or as the line's own button; the message it
        // came from holds all three lines, so anything naming another of them is not the quote.
        let quote = app.descendants(matching: .any).matching(NSPredicate(
            format: "label ENDSWITH %@ AND NOT (label CONTAINS %@) AND NOT (label CONTAINS %@)",
            "Did the super come by?", "Is the heat back", "call 311")).firstMatch
        XCTAssertTrue(quote.waitForExistence(timeout: 3), "the quote is the line that was pulled, and only it")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "chat-quote").count, 2, "the demo's reply and this one")
        let sent = XCTAttachment(screenshot: app.screenshot()); sent.name = "line-reply-sent"; sent.lifetime = .keepAlways; add(sent)

        // A message of one line has no lines to pull: the whole of it is quoted.
        if app.keyboards.firstMatch.exists { app.swipeDown(velocity: .fast) }
        let one = message("Radiators are cold")
        if one.exists && one.isHittable {
            let start = one.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 160, dy: 0)))
            XCTAssertTrue(replying.waitForExistence(timeout: 3))
            XCTAssertFalse(lineChip.exists, "a one-line message is answered whole")
        }
    }
}

import XCTest

/// Screens captured for review and the App Store, run with the rest.
/// Part of FindACribUITests (one class, split by screen on 2026-12-05;
/// the test ids stay FindACribUITests/FindACribUITests/test…).
extension FindACribUITests {
    /// Screenshots of the building page's sign-in banners and the pest page
    /// (2026-11-29), dark, kept for review and the #updates post.
    func testPestPageAndSignInBannerScreenshots() throws {
        func shot(_ name: String) {
            sleep(1)
            let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
        }
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "detail", "--dark"]
        app.launch()
        XCTAssertTrue(app.buttons["detail-menu"].waitForExistence(timeout: 30))
        let records = app.buttons["hpd-sign-in"]
        for _ in 0..<10 where !records.isHittable { app.swipeUp() }
        XCTAssertTrue(records.isHittable, "the violations sign-in banner")
        XCTAssertTrue(records.label.contains("Violations & complaints"), records.label)
        XCTAssertGreaterThanOrEqual(records.frame.height, 44)
        shot("1-building-violations-sign-in")
        let agent = app.buttons["agent-sign-in"]
        for _ in 0..<10 where !agent.isHittable { app.swipeUp() }
        XCTAssertTrue(agent.isHittable, "the who-runs-it sign-in banner")
        shot("2-building-agent-sign-in")
        let pests = app.buttons["pest-violations"]
        for _ in 0..<10 where !pests.isHittable { app.swipeDown() }
        if pests.waitForExistence(timeout: 5) {
            pests.tap()
            XCTAssertTrue(app.descendants(matching: .any)["hpd-records-pests"].firstMatch.waitForExistence(timeout: 15))
            let summary = app.descendants(matching: .any)["pest-summary"].firstMatch
            if summary.waitForExistence(timeout: 20) {
                // The summary card shows for every building, cited or not, and
                // this route opens whichever Brooklyn building is cheapest
                // today. On 2026-12-14 that was one HPD has never cited: the
                // page said so, the test wanted a row, and the nightly build
                // failed twice. The page has to show its citations or say
                // there are none on record, and never both.
                let row = app.descendants(matching: .any)["pest-row"].firstMatch
                let none = app.descendants(matching: .any)["pest-none"].firstMatch
                let listed = row.waitForExistence(timeout: 10)
                XCTAssertTrue(listed || none.waitForExistence(timeout: 5), "the pest page lists its citations or says none are on record")
                XCTAssertFalse(listed && none.exists, "citations listed under a line saying there are none")
                shot("3-pest-page")
            }
        }
    }

    /// Screenshots of the alerts banner on Search and Lotteries, in dark
    /// (2026-11-29), kept for review and the #updates post.
    func testAlertsBannerScreenshots() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--dark"]
        app.launch()
        let banner = app.buttons["search-lottery-alerts"]
        XCTAssertTrue(banner.waitForExistence(timeout: 30), "Search shows the alerts banner")
        XCTAssertLessThan(banner.frame.minY, app.staticTexts["City"].frame.minY, "the banner sits above City, under the header")
        sleep(1)
        let s1 = XCTAttachment(screenshot: app.screenshot()); s1.name = "1-search-alerts-banner"; s1.lifetime = .keepAlways; add(s1)
        app.buttons["tab-Lotteries"].tap()
        XCTAssertTrue(app.buttons["lotteries-signup"].waitForExistence(timeout: 15), "Lotteries shows the same banner")
        sleep(2)
        let s2 = XCTAttachment(screenshot: app.screenshot()); s2.name = "2-lotteries-alerts-banner"; s2.lifetime = .keepAlways; add(s2)
    }

    /// Screenshots of the Plus page and every sign-in look (2026-11-28),
    /// kept in the result bundle for review and the #updates post.
    func testPlusAndSignInScreenshots() throws {
        func shot(_ name: String) {
            sleep(1)
            let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
        }
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--paywall"]
        app.launch()
        XCTAssertTrue(app.buttons["paywall-sign-in"].waitForExistence(timeout: 15))
        shot("1-plus-page")
        app.buttons["paywall-sign-in"].tap()
        XCTAssertTrue(app.buttons["sign-in-apple"].waitForExistence(timeout: 10))
        shot("3-sign-in-for-plus")
        XCTAssertTrue(app.buttons["create-account-toggle"].isHittable, "No account? Create one is on the first screen")
        app.buttons["create-account-toggle"].tap()
        shot("4-create-account")
        app.buttons["Cancel"].tap()
        app.buttons["paywall-close"].tap()

        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--tab", "profile", "--plus-card-demo"]
        app.launch()
        let go = app.buttons["get-plus"]
        XCTAssertTrue(go.waitForExistence(timeout: 15))
        for _ in 0..<3 where !go.isHittable { app.swipeUp() }
        shot("2-profile-plus-card")
        let email = app.buttons["sign-in-email"]
        for _ in 0..<3 where !email.isHittable { app.swipeDown() }
        if email.waitForExistence(timeout: 5) {
            email.tap()
            XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 10))
            // The email field opens focused; tap the title to show the page at rest.
            let title = app.staticTexts["Sign in with email"]
            if title.waitForExistence(timeout: 5) { title.tap() }
            shot("5-sign-in-with-email")
            app.buttons["Cancel"].tap()
        }

        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash"]
        app.launch()
        let tab = app.buttons["tab-Lotteries"]
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        tab.tap()
        let signup = app.buttons["lotteries-signup"]
        XCTAssertTrue(signup.waitForExistence(timeout: 10))
        signup.tap()
        XCTAssertTrue(app.buttons["sign-in-apple"].waitForExistence(timeout: 10))
        shot("6-sign-in-for-alerts")
    }
}

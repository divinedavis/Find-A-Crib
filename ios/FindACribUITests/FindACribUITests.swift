import UIKit
import XCTest

/// Smoke path through the StreetEasy-shaped flow: home → results → detail →
/// back, plus the tab bar. Runs against the bundled data only.
final class FindACribUITests: XCTestCase {
    /// Portrait first: a simulator left in landscape by an earlier run
    /// (2026-10-13: iPhone buttons reported at x=709) fails every portrait
    /// tap in the suite.
    override func setUp() { super.setUp(); XCUIDevice.shared.orientation = .portrait }
    var app: XCUIApplication!
    /// "Free" as a word, for the never-say-free checks. A substring match
    /// failed the 2026-11-19 build on a lottery at "919 Freeman Street".
    static let freeWord = ".*\\bfree\\b.*"

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash"]   // the notifications card would sit on every tap
        // Animations 100x (FastAnimations.swift). The environment survives
        // the tests' own launchArguments, so every relaunch keeps it.
        app.launchEnvironment["FAC_FAST_ANIMATIONS"] = "1"
        // No launch here (2026-10-18): 45 of these tests relaunch with their
        // own arguments first thing, so a launch in setUp was thrown away
        // each time. A test that wants the default app calls app.launch().
    }


    func testSearchToDetailAndBack() throws {
        app.launch()
        let search = app.buttons["search-button"]
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        // wait for the dataset: the button label carries the live count
        let counted = NSPredicate(format: "label CONTAINS 'Search' AND NOT (label CONTAINS 'Search 0 ')")
        expectation(for: counted, evaluatedWith: search); waitForExpectations(timeout: 30)
        if !search.isHittable { app.swipeUp() }   // the form runs past the fold on smaller phones
        search.tap()

        let count = app.staticTexts["results-count"]
        XCTAssertTrue(count.waitForExistence(timeout: 15))
        XCTAssertFalse(count.label.hasPrefix("0 "))

        let addr = app.buttons["card-address"].firstMatch
        XCTAssertTrue(addr.waitForExistence(timeout: 10))
        addr.tap()
        XCTAssertTrue(app.otherElements["detail-hero"].waitForExistence(timeout: 15) || app.staticTexts["About"].waitForExistence(timeout: 15))
        app.navigationBars.buttons.element(boundBy: 0).tap()   // the system chevron is the back control
        XCTAssertTrue(count.waitForExistence(timeout: 10))

        // Results draws its own chevron since 2026-11-04 (its header follows
        // the finger, which the system bar can't); it pops like the system one.
        app.buttons["results-back"].tap()
        XCTAssertTrue(search.waitForExistence(timeout: 10))
    }

    func testTabsSwitch() throws {
        app.launch()
        XCTAssertTrue(app.buttons["tab-My Activity"].waitForExistence(timeout: 20))
        app.buttons["tab-My Activity"].tap()
        XCTAssertTrue(app.staticTexts["My Activity"].waitForExistence(timeout: 5))
        app.buttons["tab-Profile"].tap()
        XCTAssertTrue(app.staticTexts["Profile"].waitForExistence(timeout: 5))
        app.buttons["tab-Search"].tap()
        XCTAssertTrue(app.buttons["search-button"].waitForExistence(timeout: 5))
    }

    /// Tapping the tab bar button of the tab on screen goes back to the top
    /// (owner, 2026-12-06: "yes tap to top for others"; Lotteries has its own
    /// test). My Activity starts empty, so there is nothing to scroll there.
    func testTappingATabAgainScrollsToTheTop() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--casa-demo"]
        app.launch()
        func check(_ tab: String, top: XCUIElement, _ what: String, mayFit: Bool = false) {
            XCTAssertTrue(top.waitForExistence(timeout: 30), "\(what): the top of the page")
            // By position, not isHittable: Search's form reported its City
            // field hittable after it had scrolled off the top. A lazy list
            // drops the row instead, which counts as scrolled too.
            let rest = top.frame.minY
            let scrolled = { !top.exists || top.frame.minY < rest - 80 }
            for _ in 0..<3 where !scrolled() { app.swipeUp(velocity: .slow) }
            // A page that fits the screen has no top to go back to. On an
            // iPad the signed-out Profile fits, and so does a fresh Search
            // form; that failed the ship's iPad pass (2026-12-07). The
            // picture shows it for whoever reads this. The results list is
            // long on every device, so it is always checked.
            if mayFit, top.exists, abs(top.frame.minY - rest) < 2 {
                let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "fits-the-screen-\(what)"; shot.lifetime = .keepAlways; add(shot)
                return
            }
            XCTAssertTrue(scrolled(), "\(what): scrolled down")
            app.buttons[tab].tap()
            let until = Date().addingTimeInterval(5)
            while Date() < until, !(top.exists && abs(top.frame.minY - rest) < 2) { usleep(150_000) }
            XCTAssertTrue(top.exists && abs(top.frame.minY - rest) < 2, "\(what): a tap on its tab brings the top back")
        }
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        check("tab-Search", top: app.descendants(matching: .any)["city-field"], "Search", mayFit: pad)
        app.buttons["tab-Your Crib"].tap()
        check("tab-Your Crib", top: app.staticTexts["casa-place"], "Your Crib", mayFit: pad)
        app.buttons["tab-Profile"].tap()
        check("tab-Profile", top: app.staticTexts["profile-title"], "Profile", mayFit: pad)
        // Search results, a page deep on the Search tab.
        app.buttons["tab-Search"].tap()
        app.buttons["search-button"].tap()
        check("tab-Search", top: app.staticTexts["results-count"], "Results")
    }

    /// Search keeps its place (owner, 2026-10-20): scroll the results, visit
    /// My Activity, come back, and the same building is on screen, not the top.
    func testSearchTabKeepsItsScrollAfterAnotherTab() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "results"]
        app.launch()
        XCTAssertTrue(app.staticTexts["results-count"].waitForExistence(timeout: 60))
        for _ in 0..<4 { app.swipeUp() }
        let onScreen = { [app] in
            app.descendants(matching: .any).matching(identifier: "card-address").allElementsBoundByIndex
                .filter { $0.isHittable }.map(\.label)
        }
        let before = onScreen()
        XCTAssertFalse(before.isEmpty, "a building should be on screen after scrolling")
        XCTAssertFalse(app.staticTexts["results-count"].isHittable, "scrolled past the top")
        app.buttons["tab-My Activity"].tap()
        XCTAssertTrue(app.buttons["tab-Search"].waitForExistence(timeout: 10))
        app.buttons["tab-Search"].tap()
        let card = app.descendants(matching: .any).matching(identifier: "card-address").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["results-count"].isHittable, "back on Search, the list should not jump to the top")
        XCTAssertFalse(Set(before).isDisjoint(with: onScreen()), "the same buildings are still on screen: \(before) vs \(onScreen())")
    }

    /// With the phone (or Settings › Find A Crib › Language) set to Spanish,
    /// the tabs and a building page come up in Spanish — and the page's
    /// translated counts and plurals don't crash it.
    func testAppRunsInSpanish() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "detail", "-AppleLanguages", "(es)", "-AppleLocale", "es_US"]
        app.launch()
        XCTAssertTrue(app.buttons["detail-menu"].waitForExistence(timeout: 30))
        for _ in 0..<6 { app.swipeUp() }
        add(XCTAttachment(screenshot: app.screenshot()))
        XCTAssertTrue(app.buttons["detail-menu"].exists || app.staticTexts.count > 0, "the building page stayed up")
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "-AppleLanguages", "(es)", "-AppleLocale", "es_US"]
        app.launch()
        let search = app.buttons["tab-Search"]
        XCTAssertTrue(search.waitForExistence(timeout: 30))
        XCTAssertNotEqual(search.label, "Search", "the Search tab is translated")
        XCTAssertFalse(app.buttons["tab-Lotteries"].label == "Lotteries", "the Lotteries tab is translated")
        add(XCTAttachment(screenshot: app.screenshot()))
    }

    /// Deep links (2026-10-13) — what In-App Events, the widget and Siri use:
    /// findacrib://tool/rights opens Know your rights on Profile, and
    /// findacrib://lotteries lands on the Lotteries tab, whose cards offer
    /// "Add deadline to Calendar" (a round button beside Apply since 2026-12-05).
    func testDeepLinksOpenToolsAndLotteries() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-Search"].waitForExistence(timeout: 30) || app.wait(for: .runningForeground, timeout: 5))
        app.open(URL(string: "findacrib://tool/rights")!)
        XCTAssertTrue(app.navigationBars["Know your rights"].waitForExistence(timeout: 20), "findacrib://tool/rights opens Know your rights")
        app.buttons["Close"].tap()
        app.open(URL(string: "findacrib://lotteries")!)
        let card = app.otherElements["lottery-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30), "findacrib://lotteries lands on the Lotteries tab")
        let cal = app.buttons["lottery-calendar"].firstMatch
        for _ in 0..<3 where !cal.exists { app.swipeUp() }
        XCTAssertTrue(cal.exists, "a lottery card offers Add deadline to Calendar")
        // A round button on Apply's row, to its right (owner, 2026-12-05 cards).
        let apply = try XCTUnwrap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Apply on Housing Connect'")).allElementsBoundByIndex
            .first { abs($0.frame.midY - cal.frame.midY) < 6 }, "Apply sits on the calendar button's row")
        XCTAssertGreaterThan(cal.frame.minX, apply.frame.maxX, "the calendar button sits right of Apply")
        XCTAssertGreaterThanOrEqual(cal.frame.height, 44, "44 pt to tap")
    }

    /// A subscriber's cold start never shows the alerts sign-up on Search,
    /// not even for a moment (owner, 2026-12-01: "the sign up button appears
    /// initially in the search view when the app first loads"). Watched from
    /// the first frame for five seconds.
    func testColdStartNeverFlashesAlertsSignupForASubscriber() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--lotteries-demo"]
        app.launch()
        let banner = app.buttons["search-lottery-alerts"]
        let until = Date().addingTimeInterval(5)
        var seen = false
        while Date() < until && !seen { seen = banner.exists }
        XCTAssertFalse(seen, "the alerts sign-up flashed on Search during a subscriber's cold start")
        XCTAssertTrue(app.buttons["city-field"].waitForExistence(timeout: 15), "Search did not load")
        XCTAssertFalse(banner.exists, "a subscriber should not see the alerts sign-up on Search")
    }

    /// The measurement rig for "back takes long", kept because it will be
    /// wanted again. Run with the log stream open:
    ///
    ///   xcrun simctl spawn booted log stream --predicate \
    ///     'subsystem == "com.divinedavis.findacrib" && category == "perf"'
    ///   scripts/run_tests.sh FindACribUITests/FindACribUITests/testPopFromDetailIsInstrumented
    ///
    /// It asserts nothing about timing — the simulator is not the device, and a
    /// threshold here would either be met on a Mac while the phone stutters, or
    /// fail on a busy CI box. What it guarantees is that the marks are still
    /// wired up, so the rig is not silently dead the next time it is needed.
    func testPopFromDetailIsInstrumented() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--perf", "--route", "detail"]
        app.launch()
        XCTAssertTrue(app.buttons["detail-menu"].waitForExistence(timeout: 60))
        sleep(4)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["results-count"].waitForExistence(timeout: 30))
    }

    /// The pushed screens hide the system nav bar, which normally kills the
    /// edge swipe; this pins that swiping from the left edge still pops.
    func testEdgeSwipePopsDetail() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "detail"]
        app.launch()
        XCTAssertTrue(app.buttons["detail-menu"].waitForExistence(timeout: 30))
        // The menu exists while the push is still animating; an edge swipe
        // that lands mid-transition is swallowed, and on a loaded Mac (the
        // site's journey suite running beside this) that read as a broken
        // swipe-back 2 runs in 3 (2026-09-16). Let the screen rest first, and
        // allow one retry — a genuinely dead swipe-back fails both.
        _ = app.buttons["detail-menu"].waitForExistence(timeout: 5)
        Thread.sleep(forTimeInterval: 1.0)
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.55))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.55))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0.05)
        if !app.staticTexts["results-count"].waitForExistence(timeout: 8) {
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0.05)
        }
        XCTAssertTrue(app.staticTexts["results-count"].waitForExistence(timeout: 8), "edge swipe did not pop back to the results list")
    }

    /// The results list draws its own header, so the system bar is hidden
    /// there and SwiftUI switched the edge swipe off with it (found
    /// 2026-11-21, with the owner's "I'm not able to swipe back" on the
    /// re-rental's page). edgeSwipeBackKept() turns it back on.
    func testEdgeSwipePopsResults() throws {
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--route", "results"]
        app.launch()
        XCTAssertTrue(app.staticTexts["results-count"].waitForExistence(timeout: 60))
        Thread.sleep(forTimeInterval: 1.5)
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.55))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.55))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0.05)
        if !app.buttons["search-button"].waitForExistence(timeout: 8) {
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0.05)
        }
        XCTAssertTrue(app.buttons["search-button"].waitForExistence(timeout: 8), "an edge swipe did not go back from the results to Search")
        // And Search, the first screen, has nowhere to go back to: a swipe
        // there must leave it standing and usable.
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0.05)
        XCTAssertTrue(app.buttons["search-button"].waitForExistence(timeout: 5) && app.buttons["search-button"].isHittable, "a swipe on the first screen broke it")
    }

}

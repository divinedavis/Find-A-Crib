import XCTest

/// Speed and memory on the paths people wait on, added 2026-10-02 with Apple's
/// XCTMetric API. Each test runs its block several times; the numbers land in
/// the .xcresult and scripts/perf_gate.py fails the ship when one goes over its
/// budget in scripts/perf_budgets.json. Simulator numbers are not phone numbers:
/// the budgets catch a regression (a 2x slower launch), not a real-world time —
/// the real-world numbers come from MetricKit (Services/Metrics.swift).
///
/// Run on the iPhone only (ship.sh): skipped in the regular suite so the iPad
/// and the per-change test runs stay as fast as they were.
final class PerformanceTests: XCTestCase {
    /// Portrait first: a simulator left in landscape by an earlier run
    /// (2026-10-13: iPhone buttons reported at x=709) fails every portrait
    /// tap in the suite.
    override func setUp() { super.setUp(); XCUIDevice.shared.orientation = .portrait }
    private let args = ["--no-launch-prompt", "--no-launch-splash"]

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Cold launch to first frame the user can touch.
    func testLaunch() throws {
        let opts = XCTMeasureOptions(); opts.iterationCount = 5
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true)], options: opts) {
            let app = XCUIApplication(); app.launchArguments = args
            app.launch()
        }
    }

    /// Launch until the bundled buildings are decoded and the search button
    /// counts them: the wait people actually see.
    func testLaunchToSearchReady() throws {
        let app = XCUIApplication(); app.launchArguments = args
        let opts = XCTMeasureOptions(); opts.iterationCount = 5
        measure(metrics: [XCTClockMetric()], options: opts) {
            app.launch()
            let search = app.buttons["search-button"]
            XCTAssertTrue(search.waitForExistence(timeout: 30))
            let counted = NSPredicate(format: "label CONTAINS 'Search' AND NOT (label CONTAINS 'Search 0 ')")
            let ready = XCTNSPredicateExpectation(predicate: counted, object: search)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 30), .completed)
            app.terminate()
        }
    }

    /// Flinging the results list: hitches here are what "the app feels slow"
    /// means. Memory is read here too, with the list loaded and images decoding
    /// (it needs the app still running when the block ends).
    func testResultsScroll() throws {
        let app = XCUIApplication(); app.launchArguments = args
        app.launch()
        let search = app.buttons["search-button"]
        XCTAssertTrue(search.waitForExistence(timeout: 30))
        let counted = NSPredicate(format: "label CONTAINS 'Search' AND NOT (label CONTAINS 'Search 0 ')")
        expectation(for: counted, evaluatedWith: search); waitForExpectations(timeout: 30)
        if !search.isHittable { app.swipeUp() }
        search.tap()
        XCTAssertTrue(app.buttons["card-address"].firstMatch.waitForExistence(timeout: 20))
        let opts = XCTMeasureOptions(); opts.iterationCount = 5
        opts.invocationOptions = [.manuallyStop]
        var metrics: [XCTMetric] = [XCTOSSignpostMetric.scrollDecelerationMetric, XCTMemoryMetric(application: app)]
        // Hitches while the list flings (2026-11-30, round two of the iOS 27
        // plan). XCTHitchMetric is iOS 26+; perf_gate.py judges it with an
        // absolute floor, so a hitch-free baseline cannot fail on one stray
        // frame. On the simulator it may record nothing; then the gate skips it.
        if #available(iOS 26.0, *) { metrics.append(XCTHitchMetric(application: app)) }
        measure(metrics: metrics, options: opts) {
            app.swipeUp(velocity: .fast)
            stopMeasuring()
            app.swipeDown(velocity: .fast)   // back to the top for the next pass
        }
    }
}

import XCTest

/// Pictures of the real Live Activity cards, for looking at them: each kind
/// is started as a real activity (`--live-demo`), then the Dynamic Island and
/// the Lock Screen are photographed. Runs only when a folder is named:
///
///   TEST_RUNNER_LIVE_SHOTS=/tmp/live ./scripts/run_tests.sh FindACribUITests/LiveCardCapture
///
/// XCUITest cannot read a Lock Screen, so these pictures (and the example
/// cards in Profile, which LiveActivityUITests measures) are how the card's
/// layout is checked: past 160 pt the system clips a card without a word.
final class LiveCardCapture: XCTestCase {
    func testCaptureEveryCard() throws {
        let dir = ProcessInfo.processInfo.environment["LIVE_SHOTS"] ?? ""
        try XCTSkipIf(dir.isEmpty, "set TEST_RUNNER_LIVE_SHOTS to capture")
        executionTimeAllowance = 900   // six cards, about forty seconds each
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let app = XCUIApplication()
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func shot(_ name: String) throws {
            let png = XCUIScreen.main.screenshot().pngRepresentation
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
        for kind in ["lastDay", "lastDayLine", "rerental", "applying", "heat", "viewing"] {
            app.terminate()
            app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--live-demo", kind]
            app.launch()
            XCTAssertTrue(app.buttons["tab-Profile"].waitForExistence(timeout: 40))
            sleep(8)   // the card starts once the launch has settled
            XCUIDevice.shared.press(.home)
            sleep(3)
            try shot("\(kind)-island")
            // Pulled open: a long press on the island (about 32 pt down).
            board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.037)).press(forDuration: 1.2)
            sleep(2)
            try shot("\(kind)-island-open")
            board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).tap()
            sleep(1)
            // The Lock Screen: lock, then wake.
            XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
            sleep(2)
            XCUIDevice.shared.press(.home)
            sleep(3)
            // iOS asks once, under the first card, whether to allow them.
            // (Then "Always Allow" under the next one; after that, nothing.)
            for name in ["Allow", "Always Allow"] {
                let allow = board.buttons[name]
                if allow.waitForExistence(timeout: 2) { try shot("\(kind)-lock-ask"); allow.tap(); sleep(2) }
            }
            try shot("\(kind)-lock")
            XCUIDevice.shared.press(.home)
            sleep(1)
            board.swipeUp()
            sleep(1)
            // End it before the next kind, so one card is up at a time.
            app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--live-end"]
            app.launch()
            _ = app.buttons["tab-Profile"].waitForExistence(timeout: 40)
            sleep(1)
        }
    }

    /// The way out of a card (owner, 2026-12-31: "Give ability to dismiss
    /// these notifications"): "Dismiss" in the open island ends the card,
    /// and the app remembers it. Pictures before and after go in the same
    /// folder; the app's own read-out (`--live-status`) is what is asserted.
    func testDismissEndsTheCard() throws {
        let dir = ProcessInfo.processInfo.environment["LIVE_SHOTS"] ?? ""
        try XCTSkipIf(dir.isEmpty, "set TEST_RUNNER_LIVE_SHOTS to capture")
        executionTimeAllowance = 600
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let app = XCUIApplication()
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func shot(_ name: String) throws {
            try XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
        func status() -> String {
            app.terminate()
            app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--live-status", "--tab", "profile"]
            app.launch()
            XCTAssertTrue(app.buttons["tab-Profile"].waitForExistence(timeout: 40))
            let row = app.buttons["profile-live"]
            app.openProfileSection("look", showing: row)
            for _ in 0..<8 where !row.isHittable { app.swipeUp() }
            row.tap()
            let line = app.staticTexts["live-status"]
            for _ in 0..<14 where !line.exists { app.swipeUp() }
            return line.exists ? line.label : "no read-out"
        }
        // A clean start, then the heat card as a real activity.
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--reset-live", "--live-end"]
        app.launch()
        _ = app.buttons["tab-Profile"].waitForExistence(timeout: 40)
        sleep(2)
        app.terminate()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--live-demo", "heat"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-Profile"].waitForExistence(timeout: 40))
        sleep(8)
        XCTAssertEqual(status(), "running 1 heat-closed no", "the card is up before anything is tapped")
        XCUIDevice.shared.press(.home)
        sleep(3)
        for name in ["Allow", "Always Allow"] where board.buttons[name].waitForExistence(timeout: 1) { board.buttons[name].tap(); sleep(1) }
        board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.037)).press(forDuration: 1.2)
        sleep(2)
        try shot("dismiss-1-island-open")
        let button = board.buttons["Dismiss"].firstMatch
        let found = button.waitForExistence(timeout: 3)
        if found { button.tap() } else {
            // The island's own button is not always in the system's tree:
            // it sits at the right of the open island's lower half.
            board.coordinate(withNormalizedOffset: CGVector(dx: 0.80, dy: 0.105)).tap()
        }
        print("LIVE-DISMISS: button \(found ? "found by name" : "tapped by place")")
        sleep(3)
        try shot("dismiss-2-after")
        XCTAssertEqual(status(), "running 0 heat-closed yes", "Dismiss ends the card and the app remembers it")
        app.terminate()
    }
}

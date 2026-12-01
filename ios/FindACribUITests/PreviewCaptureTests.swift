import XCTest

/// Screenshots of the system surfaces this pass touches, for review: a
/// Spotlight search showing a saved building, and the Lotteries widget's
/// configuration. In the main UI target (it needs nothing from iOS 27) so it
/// can run on the ship's iPhone simulator. Not a gate: skipped unless the run sets
/// TEST_RUNNER_FAC_CAPTURE=1, because SpringBoard's layout is Apple's and
/// changes between iOS releases. Screens land as attachments in the result
/// bundle (xcresulttool export attachments).
final class PreviewCaptureTests: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FAC_CAPTURE"] == "1", "preview capture only on request")
        continueAfterFailure = true
    }

    /// To the Home Screen: the home button, then SpringBoard brought forward
    /// (the iOS 27.1 iPhone Duo simulator ignored the home button alone).
    private func goHome() {
        XCUIDevice.shared.press(.home)
        sleep(1)
        springboard.activate()
        sleep(2)
    }

    /// Anything on SpringBoard whose label contains `text`, the last hittable one.
    private func labelled(_ text: String) -> XCUIElement? {
        springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", text))
            .allElementsBoundByIndex.last { $0.exists && $0.isHittable }
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways
        add(a)
    }

    @MainActor
    func testCaptureSpotlightResult() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash", "--saved-demo", "--lotteries-demo"]
        app.launch()
        XCTAssertTrue(app.buttons["search-button"].waitForExistence(timeout: 30))
        sleep(8)   // indexing is asynchronous
        goHome()
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            .press(forDuration: 0.05, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)))
        sleep(2)
        // First use shows a keyboard tip over the results.
        labelled("Continue")?.tap()
        // Dismissing the tip drops the field's focus: tap the bar (just above
        // the keyboard, iOS 26.5) and type once the keyboard is back.
        let field = springboard.searchFields.firstMatch
        if field.waitForExistence(timeout: 3) { field.tap() }
        else { springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.61)).tap() }
        guard springboard.keyboards.firstMatch.waitForExistence(timeout: 5) else { shot("spotlight-no-keyboard"); throw XCTSkip("no keyboard for Spotlight") }
        springboard.typeText("172 Union")
        sleep(4)
        shot("spotlight-172-union")
    }

    @MainActor
    func testCaptureWidgetConfiguration() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash"]
        app.launch()
        XCTAssertTrue(app.buttons["search-button"].waitForExistence(timeout: 30))
        goHome()
        // Edit mode (a long press on an empty spot), then the widget gallery.
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)).press(forDuration: 2)
        let edit = springboard.buttons["Edit"]
        if edit.waitForExistence(timeout: 5) { edit.tap() }
        let add = springboard.buttons["Add Widget"]
        guard add.waitForExistence(timeout: 5) else { shot("widget-no-gallery"); throw XCTSkip("widget gallery not found") }
        add.tap()
        let search = springboard.searchFields.firstMatch
        guard search.waitForExistence(timeout: 5) else { shot("widget-gallery"); throw XCTSkip("gallery search not found") }
        search.tap(); search.typeText("Find A Crib")
        sleep(2)
        let entry = springboard.cells.containing(.staticText, identifier: "Find A Crib").firstMatch
        if entry.waitForExistence(timeout: 5) { entry.tap() } else { springboard.staticTexts["Find A Crib"].firstMatch.tap() }
        sleep(2)
        shot("widget-gallery-find-a-crib")
        guard let addWidget = labelled("Add Widget") else { throw XCTSkip("could not add the widget") }
        addWidget.tap()
        sleep(2)
        let done = springboard.buttons["Done"]
        if done.waitForExistence(timeout: 3) { done.tap() }
        sleep(2)
        shot("widget-placed")
        guard let widget = labelled("lotteries") ?? labelled("Find A Crib") else { throw XCTSkip("placed widget not found") }
        widget.press(forDuration: 1.5)
        sleep(1)
        guard let editWidget = labelled("Edit Widget") else { shot("widget-menu"); throw XCTSkip("Edit Widget not offered") }
        editWidget.tap()
        sleep(2)
        shot("widget-configuration-borough")
    }
}

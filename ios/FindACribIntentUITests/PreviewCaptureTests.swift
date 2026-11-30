import XCTest

/// Screenshots of the system surfaces this pass touches, for review: a
/// Spotlight search showing a saved building, and the Lotteries widget's
/// configuration. Not a gate: skipped unless the run sets
/// TEST_RUNNER_FAC_CAPTURE=1, because SpringBoard's layout is Apple's and
/// changes between iOS releases. Screens land as attachments in the result
/// bundle (xcresulttool export attachments).
final class PreviewCaptureTests: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FAC_CAPTURE"] == "1", "preview capture only on request")
        continueAfterFailure = true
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
        XCUIDevice.shared.press(.home)
        sleep(2)
        springboard.swipeDown()
        let field = springboard.searchFields.firstMatch
        guard field.waitForExistence(timeout: 10) else { shot("spotlight-no-field"); throw XCTSkip("no Spotlight field found") }
        field.typeText("172 Union")
        sleep(4)
        shot("spotlight-172-union")
    }

    @MainActor
    func testCaptureWidgetConfiguration() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash"]
        app.launch()
        XCTAssertTrue(app.buttons["search-button"].waitForExistence(timeout: 30))
        XCUIDevice.shared.press(.home)
        sleep(2)
        // Edit mode, then the widget gallery.
        springboard.press(forDuration: 1.5)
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
        let addWidget = springboard.buttons["Add Widget"]
        guard addWidget.waitForExistence(timeout: 5) else { throw XCTSkip("could not add the widget") }
        addWidget.tap()
        sleep(2)
        let done = springboard.buttons["Done"]
        if done.waitForExistence(timeout: 3) { done.tap() }
        sleep(2)
        let widget = springboard.otherElements.matching(NSPredicate(format: "label CONTAINS 'Find A Crib' OR label CONTAINS 'Lotteries'")).firstMatch
        guard widget.waitForExistence(timeout: 5) else { shot("widget-placed"); throw XCTSkip("placed widget not found") }
        widget.press(forDuration: 1.5)
        let editWidget = springboard.buttons["Edit Widget"]
        guard editWidget.waitForExistence(timeout: 5) else { shot("widget-menu"); throw XCTSkip("Edit Widget not offered") }
        editWidget.tap()
        sleep(2)
        shot("widget-configuration-borough")
    }
}

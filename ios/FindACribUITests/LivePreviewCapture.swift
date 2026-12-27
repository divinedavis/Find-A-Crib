import XCTest

/// PREVIEW ONLY (branch live-activities-preview): walks the six Live Activity
/// designs and keeps a screenshot of each for the owner's preview folder.
final class LivePreviewCapture: XCTestCase {
    @MainActor func testCaptureTheSixDesigns() {
        let app = XCUIApplication()
        app.launchArguments += ["--uitest", "--live-preview", "--no-launch-prompt"]
        app.launch()
        XCTAssertTrue(app.buttons["live-next"].waitForExistence(timeout: 30))
        for i in 1...6 {
            Thread.sleep(forTimeInterval: 1.2)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "live-\(i)"; shot.lifetime = .keepAlways
            add(shot)
            app.buttons["live-next"].tap()
        }
    }
}

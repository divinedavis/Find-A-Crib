import XCTest

/// What VoiceOver actually says on the Search screen, the first screen every
/// renter meets, read through iOS 27's XCUIVoiceOverService
/// (XCUIDevice.shared.voiceOverService). The accessibility audit
/// (FindACribUITests/AccessibilityAuditTests) checks that elements are
/// labelled; this checks the order a blind renter hears them in: where to
/// search, then the Search button. iOS 27 only, so it lives here with the
/// intent tests (the methods are moveForward() / currentSpeech() in Swift,
/// as Crease found).
final class VoiceOverUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor
    override func tearDown() async throws {
        let voiceOver = XCUIDevice.shared.voiceOverService
        if voiceOver.isEnabled { try voiceOver.disable() }
    }

    @MainActor
    func testSearchScreenSpeaksLocationBeforeTheSearchButton() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--no-launch-prompt", "--no-launch-splash"]
        app.launch()
        XCTAssertTrue(app.buttons["search-button"].waitForExistence(timeout: 30))

        let voiceOver = XCUIDevice.shared.voiceOverService
        try voiceOver.enable()
        XCTAssertTrue(voiceOver.isEnabled)

        var spoken: [String] = []
        if let first = try? voiceOver.currentSpeech() { spoken.append(first.utterance) }
        for _ in 0..<90 {   // far enough to reach the tab bar after the form
            guard let next = try? voiceOver.moveForward() else { break }
            if spoken.last == next.utterance { break }   // reached the end
            spoken.append(next.utterance)
        }
        let transcript = spoken.joined(separator: " | ")
        add(XCTAttachment(string: transcript))

        // "Location Neighborhood, borough or ZIP", "Search 47,165 buildings Button",
        // and the Profile tab ("Profile Button").
        let location = spoken.firstIndex { $0.hasPrefix("Location") }
        let search = spoken.firstIndex { $0.hasPrefix("Search ") && $0.contains(where: \.isNumber) && $0.hasSuffix("Button") }
        let profileTab = spoken.firstIndex { $0 == "Profile Button" || $0.hasPrefix("Profile") && $0.hasSuffix("Button") }
        XCTAssertNotNil(location, "VoiceOver should reach the location field: \(transcript)")
        XCTAssertNotNil(search, "VoiceOver should reach the Search button, announced as a button: \(transcript)")
        if let location, let search { XCTAssertLessThan(location, search, "where to search comes before the button, as on screen") }
        // The screen before the tab bar, as with a system tab bar.
        if let location, let profileTab { XCTAssertLessThan(location, profileTab, "the tab bar is read after the screen: \(transcript)") }
    }
}

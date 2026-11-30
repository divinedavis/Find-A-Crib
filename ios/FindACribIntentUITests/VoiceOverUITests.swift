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
        for _ in 0..<40 {
            guard let next = try? voiceOver.moveForward() else { break }
            if spoken.last == next.utterance { break }   // reached the end
            spoken.append(next.utterance)
        }
        let transcript = spoken.joined(separator: " | ")
        add(XCTAttachment(string: transcript))

        func index(of words: String) -> Int? { spoken.firstIndex { $0.localizedCaseInsensitiveContains(words) } }
        let location = index(of: "location") ?? index(of: "neighborhood")
        let search = spoken.firstIndex { $0.localizedCaseInsensitiveContains("search") && $0.localizedCaseInsensitiveContains("button") }
        XCTAssertNotNil(location, "VoiceOver should reach the location field: \(transcript)")
        XCTAssertNotNil(search, "VoiceOver should reach the Search button, announced as a button: \(transcript)")
        if let location, let search { XCTAssertLessThan(location, search, "where to search comes before the button, as on screen") }
    }
}

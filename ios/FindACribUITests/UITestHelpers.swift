import XCTest

/// Helpers every UI test file uses.
extension XCUIApplication {
    /// Profile's folding sections (owner, 2026-12-02, the glass Profile): open
    /// the one holding `row` unless the row is already there.
    func openProfileSection(_ id: String, showing row: XCUIElement) {
        if row.exists { return }
        let head = descendants(matching: .any)["profile-section-\(id)"].firstMatch
        _ = head.waitForExistence(timeout: 20)
        let h = windows.firstMatch.frame.height
        for _ in 0..<8 where !head.isHittable || head.frame.maxY > h - 140 { swipeUp() }
        head.tap()
        _ = row.waitForExistence(timeout: 5)
    }
}

extension XCUIElement {
    /// Replaces a text field's contents (location search, 2026-10-19).
    func clearAndType(_ text: String) {
        tap()
        if let v = value as? String, !v.isEmpty, v != placeholderValue {
            typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: v.count))
        }
        typeText(text)
    }
}

extension XCUIElement {
    /// Waits for the element's label to become `label`.
    func waitForLabel(_ label: String, timeout: TimeInterval) -> Bool {
        let e = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: self)
        return XCTWaiter().wait(for: [e], timeout: timeout) == .completed
    }
}

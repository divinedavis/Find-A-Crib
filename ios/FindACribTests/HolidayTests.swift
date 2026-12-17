import XCTest
@testable import FindACrib

/// Holiday theming (HolidayTheme.swift): the dates come out right, the
/// shortest theme wins, and every holiday has its icon set.
final class HolidayTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }
    private func on(_ y: Int, _ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }
    private func today(_ y: Int, _ m: Int, _ d: Int) -> String? { HolidayCalendar.current(on: on(y, m, d), calendar: cal)?.id }

    func testTheSameDaysAsMarracat() {
        // Marracat's 21 without its Holiday Gift Guide (scripts/sync_holidays.py SKIP).
        XCTAssertEqual(HolidayCalendar.holidays.count, 20)
    }

    /// Owner, 2026-12-17: "Remove gift guide theme from fac. It doesn't make
    /// sense." A rent app has no gifts to guide anyone to. The weeks it wore
    /// (Nov 20 to Dec 18) are the everyday app now, apart from the single
    /// days inside them, and Christmas still starts on Dec 19.
    func testNoGiftGuide() {
        XCTAssertFalse(HolidayCalendar.holidays.contains { $0.id == "gift-guide" })
        XCTAssertFalse(HolidayCalendar.holidays.contains { $0.line.localizedCaseInsensitiveContains("gift") })
        for (m, d) in [(11, 20), (11, 25), (12, 1), (12, 10), (12, 17), (12, 18)] {
            XCTAssertNil(today(2026, m, d), "\(m)/\(d) wears the everyday look")
        }
        XCTAssertNil(today(2027, 12, 5), "and next year too")
    }

    func testChristmasWeekStillComes() {
        for d in 19...25 { XCTAssertEqual(today(2026, 12, d), "christmas", "Dec \(d)") }
        XCTAssertEqual(HolidayCalendar.current(on: on(2026, 12, 22), calendar: cal)?.line, "HAPPY HOLIDAYS")
        XCTAssertEqual(today(2026, 12, 26), "kwanzaa")
    }

    func testDates() {
        XCTAssertEqual(today(2026, 11, 26), "thanksgiving", "fourth Thursday")
        XCTAssertEqual(today(2026, 11, 27), "black-friday")
        XCTAssertEqual(today(2026, 11, 30), "cyber-monday")
        XCTAssertEqual(today(2027, 5, 31), "memorial", "last Monday in May")
        XCTAssertEqual(today(2027, 1, 18), "mlk", "third Monday in January")
        XCTAssertEqual(today(2026, 10, 25), "halloween", "Halloween's look starts six days early")
        XCTAssertEqual(today(2026, 12, 31), "watch-night", "one night beats the Kwanzaa week around it")
        XCTAssertNil(today(2026, 10, 23))
        XCTAssertNil(today(2027, 3, 10))
    }

    func testUITestsSeeTheEverydayApp() {
        // Every UI test launches with --no-launch-prompt; the unit test host doesn't.
        XCTAssertFalse(CommandLine.arguments.contains("--no-launch-prompt"))
    }

    func testEveryHolidayHasItsIcon() {
        for h in HolidayCalendar.holidays {
            XCTAssertEqual(h.icon, "AppIcon-\(h.id)")
            XCTAssertFalse(h.tab.isEmpty, h.id)
        }
        // Alternate icons only reach the app when the asset catalog compiles them in.
        let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any]
        let alternates = icons?["CFBundleAlternateIcons"] as? [String: Any] ?? [:]
        for h in HolidayCalendar.holidays { XCTAssertNotNil(alternates[h.icon], "\(h.icon) missing from the app") }
    }
}

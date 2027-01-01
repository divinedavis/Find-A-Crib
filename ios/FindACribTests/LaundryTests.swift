import XCTest
@testable import FindACrib

/// Washer and dryer on the lottery and re-rental cards (owner, 2026-12-31:
/// "When found, we should put washer and dryer there or say unknown or no
/// washer dryer"). The server sends one of four words or nothing; the app
/// prints the listing's answer, and "unknown" for everything else.
final class LaundryTests: XCTestCase {
    func testEachAnswerHasItsOwnWords() {
        XCTAssertEqual(Laundry.text("in_unit"), "Washer/dryer in unit")
        XCTAssertEqual(Laundry.text("some_units"), "Washer/dryer in some units")
        XCTAssertEqual(Laundry.text("building"), "Laundry in building")
        XCTAssertEqual(Laundry.text("none"), "No washer/dryer")
        XCTAssertEqual(Set(Laundry.allCases.map(\.text)).count, Laundry.allCases.count)
    }

    func testSilenceAndAnythingElseReadUnknownNeverNo() {
        for raw in [nil, "", "unknown", "IN_UNIT", "yes", "<b>in_unit</b>", "in_unit "] as [String?] {
            XCTAssertNil(Laundry(raw), "\(raw ?? "nil")")
            XCTAssertEqual(Laundry.text(raw), "Washer/dryer unknown", "\(raw ?? "nil")")
        }
    }

    func testTheCardLineIsGreenOnlyWhenTheApartmentHasItsOwn() {
        XCTAssertEqual(Laundry.line("in_unit").tone, .good)
        XCTAssertEqual(Laundry.line("some_units").tone, .good)
        for raw in ["building", "none", nil] as [String?] { XCTAssertEqual(Laundry.line(raw).tone, .plain) }
        XCTAssertEqual(Laundry.line(nil).text, "Washer/dryer unknown")
        XCTAssertEqual(Laundry.line("building").icon, "washer")
    }

    func testAReRentalsTableCarriesTheAnswerOrNothing() throws {
        let with = #"{"units": [], "first_come_first_served": true, "deadline": null, "flags": [], "laundry": "in_unit"}"#
        let without = #"{"units": [], "first_come_first_served": null, "deadline": null, "flags": null}"#
        XCTAssertEqual(try JSONDecoder().decode(Qualify.Table.self, from: Data(with.utf8)).laundry, "in_unit")
        XCTAssertNil(try JSONDecoder().decode(Qualify.Table.self, from: Data(without.utf8)).laundry)
    }

    func testALotteryCarriesTheAnswerOrNothing() throws {
        let base = #""id": 1, "name": "1 Example Avenue Apartments", "borough": "Bronx""#
        let with = try JSONDecoder().decode(LotteryFeed.Lottery.self, from: Data("{\(base), \"laundry\": \"building\"}".utf8))
        let without = try JSONDecoder().decode(LotteryFeed.Lottery.self, from: Data("{\(base)}".utf8))
        XCTAssertEqual(Laundry.text(with.laundry), "Laundry in building")
        XCTAssertEqual(Laundry.text(without.laundry), "Washer/dryer unknown")
    }

    // MARK: - Filter (owner, 2027-01-01)

    func testEachFilterChoiceTakesItsOwnListings() {
        typealias W = Laundry.Want
        XCTAssertTrue(W.inUnit.takes("in_unit"))
        XCTAssertTrue(W.inUnit.takes("some_units"), "a washer in some apartments sits under In unit")
        for raw in ["building", "none", nil, "garbage"] as [String?] { XCTAssertFalse(W.inUnit.takes(raw), "\(raw ?? "nil")") }
        XCTAssertTrue(W.building.takes("building"))
        for raw in ["in_unit", "some_units", "none", nil] as [String?] { XCTAssertFalse(W.building.takes(raw), "\(raw ?? "nil")") }
        XCTAssertTrue(W.none.takes("none"))
        XCTAssertTrue(W.none.takes(nil), "a listing that says nothing sits under No washer")
        XCTAssertTrue(W.none.takes("<b>x</b>"), "anything unreadable is unknown too")
        for raw in ["in_unit", "some_units", "building"] { XCTAssertFalse(W.none.takes(raw), raw) }
    }

    func testEveryListingFallsUnderExactlyOneChoice() {
        for raw in ["in_unit", "some_units", "building", "none", nil, ""] as [String?] {
            XCTAssertEqual(Laundry.Want.allCases.filter { $0.takes(raw) }.count, 1, "\(raw ?? "nil")")
        }
    }

    func testNothingPickedShowsEverythingAndPicksAdd() {
        XCTAssertTrue(Laundry.matches(nil, want: []))
        XCTAssertTrue(Laundry.matches("building", want: []))
        XCTAssertTrue(Laundry.matches("building", want: [.inUnit, .building]))
        XCTAssertTrue(Laundry.matches("some_units", want: [.inUnit, .building]))
        XCTAssertFalse(Laundry.matches(nil, want: [.inUnit, .building]))
        XCTAssertFalse(Laundry.matches("in_unit", want: [.none]))
    }

    func testTheSavedChoiceRoundTripsAndDropsWhatItDoesNotKnow() {
        XCTAssertEqual(Laundry.wants(""), [])
        XCTAssertEqual(Laundry.wants("in_unit,none"), [.inUnit, .none])
        XCTAssertEqual(Laundry.wants("in_unit,,bogus, building"), [.inUnit], "unknown words and stray spaces are dropped")
        XCTAssertEqual(Laundry.raw([.none, .inUnit]), "in_unit,none", "always in the sheet's order")
        XCTAssertEqual(Laundry.raw([]), "")
        XCTAssertEqual(Laundry.wants(Laundry.raw(Set(Laundry.Want.allCases))), Set(Laundry.Want.allCases))
    }

    func testTheChoicesReadAsTheOwnerNamedThem() {
        XCTAssertEqual(Laundry.Want.allCases.map(\.label), ["In unit", "In building", "No washer"])
    }
}

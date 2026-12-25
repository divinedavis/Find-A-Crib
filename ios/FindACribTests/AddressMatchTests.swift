import XCTest
@testable import FindACrib

/// A typed address, on the rent-stabilized list or not (owner, 2026-12-25).
/// Made-up streets and lots: block 399999 does not exist.
final class AddressMatchTests: XCTestCase {
    private func b(_ bbl: String, _ a: String) -> Building {
        Building(bbl: bbl, b: "Bk", a: a, z: "11200", lat: 40.68, lng: -73.97)
    }
    private func listed(_ label: String, _ bbl: String, _ list: [Building]) -> Building? {
        AddressMatch.listed(label: label, bbl: bbl, byBBL: Dictionary(uniqueKeysWithValues: list.map { ($0.bbl, $0) }), buildings: list)
    }

    func testTheTaxLotAnswersFirst() {
        let list = [b("3999990010", "12 EXAMPLE AVE")]
        XCTAssertEqual(listed("900 SOMEWHERE ELSE STREET, Brooklyn, NY, USA", "3999990010", list)?.bbl, "3999990010",
                       "the lot is the key, whatever the label says")
        XCTAssertNil(listed("12 EXAMPLE AVENUE, Brooklyn, NY, USA", "3888880010", list), "another block is another building")
    }

    func testARangeOfHouseNumbersTakesInADoorOnItsSideOfTheStreet() {
        // The state types 5,119 buildings this way; the City may file the
        // door under another lot of the same block.
        let list = [b("3999990010", "100 TO 120 EXAMPLE AVE"), b("3999990020", "7 OTHER ST")]
        XCTAssertEqual(listed("110 EXAMPLE AVENUE, Brooklyn, NY, USA", "3999990099", list)?.bbl, "3999990010")
        XCTAssertEqual(listed("100 EXAMPLE AVENUE, Brooklyn, NY, USA", "3999990099", list)?.bbl, "3999990010", "the ends count")
        XCTAssertEqual(listed("120 EXAMPLE AVENUE, Brooklyn, NY, USA", "3999990099", list)?.bbl, "3999990010")
        XCTAssertNil(listed("111 EXAMPLE AVENUE, Brooklyn, NY, USA", "3999990099", list), "odd numbers are across the street")
        XCTAssertNil(listed("122 EXAMPLE AVENUE, Brooklyn, NY, USA", "3999990099", list), "past the range")
        XCTAssertNil(listed("110 OTHER STREET, Brooklyn, NY, USA", "3999990099", list), "the same number on the block's other street")
        XCTAssertEqual(listed("7 OTHER STREET, Brooklyn, NY, USA", "3999990099", list)?.bbl, "3999990020", "a single door matches itself")
        XCTAssertNil(listed("9 OTHER STREET, Brooklyn, NY, USA", "3999990099", list))
    }

    func testStreetsCompareByTheWordThatNamesThem() {
        XCTAssertEqual(AddressMatch.core("W 13TH ST"), ["13"])
        XCTAssertEqual(AddressMatch.core("WEST 13 STREET"), ["13"])
        XCTAssertEqual(AddressMatch.core("SAINT NICHOLAS' AVENUE"), ["NICHOLAS"])
        XCTAssertEqual(AddressMatch.core("CENTRAL PARK W"), ["CENTRAL", "PARK"])
        XCTAssertEqual(AddressMatch.core("1ST AVE"), ["1"], "an ordinal loses its ending, a name does not")
        XCTAssertEqual(AddressMatch.core("FOREST AVE"), ["FOREST"])
    }

    func testQueensHouseNumbersKeepTheirBlockHalf() {
        XCTAssertEqual(AddressMatch.number("144-30"), 30)
        XCTAssertEqual(AddressMatch.prefix("144-30"), "144")
        XCTAssertEqual(AddressMatch.prefix("475"), "")
        let list = [b("4999990010", "144-16 TO 144-44 75TH RD")]
        XCTAssertEqual(listed("144-30 75 ROAD, Queens, NY, USA", "4999990099", list)?.bbl, "4999990010")
        XCTAssertNil(listed("145-30 75 ROAD, Queens, NY, USA", "4999990099", list), "another block half is another building")
    }

    func testOnlyAStreetAddressAsksTheCity() {
        for yes in ["475 Example Ave", "12-34 31st street", "350 W 42nd St", "1 Main Street Brooklyn"] {
            XCTAssertTrue(AddressMatch.looksLikeAddress(yes), yes)
        }
        for no in ["10001", "2 bedroom", "3 br under 2000", "bronx", "1 bed", "12 st", "studio", ""] {
            XCTAssertFalse(AddressMatch.looksLikeAddress(no), no)
        }
    }

    func testAnAddressBecomesABareBuildingForTheRecordsScreens() {
        let p = Casa.Place(label: "1 EXAMPLE AVENUE, Brooklyn, NY, USA", bbl: "3999990001", lat: 40.68, lng: -73.97)
        XCTAssertEqual(p.asBuilding.bbl, "3999990001")
        XCTAssertEqual(p.asBuilding.a, "1 EXAMPLE AVENUE")
        XCTAssertEqual(p.asBuilding.borough, "Brooklyn")
        XCTAssertNil(p.asBuilding.h, "nothing banked: the screens read the City live")
        XCTAssertEqual(AddressMatch.boroughCode(bbl: "1000010001"), "M")
        XCTAssertEqual(AddressMatch.boroughCode(bbl: "2000010001"), "Bx")
        XCTAssertEqual(AddressMatch.boroughCode(bbl: "4000010001"), "Q")
        XCTAssertEqual(AddressMatch.boroughCode(bbl: "5000010001"), "SI")
    }
}

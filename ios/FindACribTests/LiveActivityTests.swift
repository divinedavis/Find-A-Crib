import XCTest
@testable import FindACrib

/// When a Live Activity may start (owner, 2026-12-28: "implement all live
/// activities"; 2026-12-26: "Only show show homes they saved or on thier own
/// home"). The rules are plain functions, so they are tested without
/// ActivityKit. Made-up addresses and lots throughout.
final class LiveActivityTests: XCTestCase {
    private typealias L = LiveActivities
    private func ny(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        L.newYork.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }
    private func b(_ bbl: String, _ a: String, boro: String = "Bk", h: Building.HPD? = nil) -> Building {
        Building(bbl: bbl, b: boro, a: a, z: "11200", lat: 40.68, lng: -73.97, h: h)
    }

    // MARK: The last day of a saved lottery

    func testTheDeadlineIsTheEndOfTheClosingDayInNewYork() {
        XCTAssertEqual(L.deadline(closes: "2026-12-28"), ny(2026, 12, 28, 23, 59))
        XCTAssertNil(L.deadline(closes: "soon"))
        XCTAssertNil(L.deadline(closes: ""))
    }

    func testACardStartsOnlyInsideALiveActivitysEightHours() {
        let end = ny(2026, 12, 28, 23, 59)
        XCTAssertFalse(L.within(end, of: ny(2026, 12, 28, 10)), "ten in the morning is fourteen hours out: the card would end before the deadline")
        XCTAssertFalse(L.within(end, of: ny(2026, 12, 28, 15, 58)))
        XCTAssertTrue(L.within(end, of: ny(2026, 12, 28, 16)), "from four in the afternoon the whole evening fits")
        XCTAssertTrue(L.within(end, of: ny(2026, 12, 28, 23, 58)))
        XCTAssertFalse(L.within(end, of: ny(2026, 12, 29, 0, 1)), "never for a lottery that has closed")
        XCTAssertFalse(L.within(end, of: ny(2026, 12, 27, 20)), "not the night before")
    }

    // MARK: Heat watch

    func testHeatSeasonIsOctoberThroughMay() {
        XCTAssertTrue(L.heatSeason(ny(2026, 10, 1, 12)))
        XCTAssertTrue(L.heatSeason(ny(2026, 12, 28, 12)))
        XCTAssertTrue(L.heatSeason(ny(2027, 5, 31, 12)))
        XCTAssertFalse(L.heatSeason(ny(2027, 6, 1, 12)))
        XCTAssertFalse(L.heatSeason(ny(2026, 9, 30, 12)))
    }

    func testHeatWatchIsForTheEveningOfAFreezingNight() {
        XCTAssertFalse(L.heatEvening(ny(2026, 12, 28, 9)))
        XCTAssertTrue(L.heatEvening(ny(2026, 12, 28, 16)))
        XCTAssertTrue(L.heatEvening(ny(2026, 12, 28, 23)))
        XCTAssertTrue(L.heatCold([36, 34, 32]))
        XCTAssertFalse(L.heatCold([45, 41, 33]), "a cool night is not a freezing one")
        XCTAssertFalse(L.heatCold([]), "no forecast, no card")
    }

    func testTonightIsThirteenHoursFromSixToSix() {
        let six = ny(2026, 12, 28, 18)
        let periods = (0..<20).map { (start: six.addingTimeInterval(Double($0 - 2) * 3600), temp: 40 - $0) }   // from 4 PM
        let t = L.tonight(periods, now: ny(2026, 12, 28, 16, 30))
        XCTAssertEqual(t?.count, 13)
        XCTAssertEqual(t?.first, 38, "6 PM is the third hour of a forecast that starts at 4 PM")
        XCTAssertEqual(t?.last, 26, "6 AM")
    }

    func testHoursAlreadyGoneRepeatTheFirstOneKnown() {
        let six = ny(2026, 12, 28, 18)
        let periods = (3...12).map { (start: six.addingTimeInterval(Double($0) * 3600), temp: 30 - $0) }   // forecast starts at 9 PM
        let t = L.tonight(periods, now: ny(2026, 12, 28, 21, 10))
        XCTAssertEqual(t?.count, 13)
        XCTAssertEqual(Array(t?.prefix(4) ?? []), [27, 27, 27, 27])
        XCTAssertEqual(t?.last, 18)
    }

    func testAForecastThatStopsBeforeMorningIsNotUsed() {
        let six = ny(2026, 12, 28, 18)
        let periods = (0...5).map { (start: six.addingTimeInterval(Double($0) * 3600), temp: 30) }
        XCTAssertNil(L.tonight(periods, now: ny(2026, 12, 28, 17)))
        XCTAssertNil(L.tonight([], now: ny(2026, 12, 28, 17)))
    }

    func testTheWeatherServicesHourlyFeedIsRead() {
        let json = """
        {"properties": {"periods": [
          {"startTime": "2026-12-28T18:00:00-05:00", "temperature": 31, "temperatureUnit": "F"},
          {"startTime": "2026-12-28T19:00:00-05:00", "temperature": 30, "temperatureUnit": "F"},
          {"startTime": "2026-12-28T20:00:00-05:00", "temperature": -1, "temperatureUnit": "C"}]}}
        """
        let p = HeatForecast.parse(Data(json.utf8))
        XCTAssertEqual(p.map(\.temp), [31, 30], "a reading that is not Fahrenheit is left out, not shown as one")
        XCTAssertEqual(p.first?.start, ny(2026, 12, 28, 18))
        XCTAssertTrue(HeatForecast.parse(Data("not json".utf8)).isEmpty)
    }

    func testTheForecastAsksForOnePointForEverybody() {
        // No one's home goes to the weather service: the address is fixed.
        XCTAssertEqual(HeatForecast.url.host, "api.weather.gov")
        XCTAssertNil(HeatForecast.url.query)
    }

    // MARK: Viewing a saved building

    func testAViewingCountsFromEightHoursBeforeToHalfAnHourAfter() {
        let at = ny(2026, 12, 28, 18, 30)
        XCTAssertFalse(L.viewingDue(at, now: ny(2026, 12, 28, 9)))
        XCTAssertTrue(L.viewingDue(at, now: ny(2026, 12, 28, 10, 30)))
        XCTAssertTrue(L.viewingDue(at, now: ny(2026, 12, 28, 18, 50)), "still up while they are inside")
        XCTAssertFalse(L.viewingDue(at, now: ny(2026, 12, 28, 19, 1)))
    }

    func testTheRecordKeepsOpenViolationsForSignedInPeople() {
        let h = Building.HPD(violations: .init(open: 12, total: 40, a: nil, b: nil, c: nil, oa: nil, ob: nil, oc: nil, last_12mo: 9),
                             complaints: nil, lastregistration: nil, op: nil, pe: 3)
        let one = b("3999990010", "1 EXAMPLE AVE", h: h)
        let lines = { (signedIn: Bool, x: Building) in
            L.record(x, signedIn: signedIn, violations: { "\($0) open" }, pests: { "\($0) pests" }, noPests: "no pests", listed: "listed")
        }
        XCTAssertEqual(lines(true, one), ["v|12 open", "p|3 pests", "l|listed"])
        XCTAssertEqual(lines(false, one), ["p|3 pests", "l|listed"], "signed out, as on the building's page")
        let clean = b("3999990011", "3 EXAMPLE AVE", h: Building.HPD(violations: nil, complaints: nil, lastregistration: nil, op: nil, pe: nil))
        XCTAssertEqual(lines(true, clean), ["p|no pests", "l|listed"])
        XCTAssertEqual(lines(true, b("3999990012", "5 EXAMPLE AVE")), ["l|listed"], "no record on hand says nothing about pests")
    }

    @MainActor func testViewingsAreKeptAndRemoved() {
        let d = UserDefaults(suiteName: "live-tests-\(UUID().uuidString)")!
        let live = LiveActivities(defaults: d)
        let at = Date().addingTimeInterval(3600)
        live.setViewing(bbl: "3999990010", at: at)
        XCTAssertEqual(LiveActivities(defaults: d).viewing(for: "3999990010"), at, "kept between launches")
        live.setViewing(bbl: "3999990010", at: at.addingTimeInterval(60))
        XCTAssertEqual(live.viewings.count, 1, "one time per building")
        live.setViewing(bbl: "3999990010", at: nil)
        XCTAssertNil(LiveActivities(defaults: d).viewing(for: "3999990010"))
    }

    // MARK: A re-rental at a saved building

    func testAReRentalMatchesItsBuildingByNumberStreetAndBorough() {
        let one = b("3999990010", "12 EXAMPLE AVE")
        XCTAssertTrue(AddressMatch.matches(address: "12 Example Avenue, Brooklyn, NY 11200", borough: "Brooklyn", building: one))
        XCTAssertTrue(AddressMatch.matches(address: "12 Example Avenue, Apt 4B", borough: "Bk", building: one))
        XCTAssertFalse(AddressMatch.matches(address: "14 Example Avenue", borough: "Brooklyn", building: one), "another door")
        XCTAssertFalse(AddressMatch.matches(address: "12 Sample Street", borough: "Brooklyn", building: one), "another street")
        XCTAssertFalse(AddressMatch.matches(address: "12 Example Avenue", borough: "Queens", building: one), "another borough")
        XCTAssertFalse(AddressMatch.matches(address: "12 Example Avenue", borough: nil, building: one),
                       "a listing that does not say where it is could be in any borough")
    }

    func testARangeTakesInTheDoorsOnItsSideOfTheStreet() {
        let range = b("3999990020", "183 TO 187 EXAMPLE ST")
        XCTAssertTrue(AddressMatch.matches(address: "185 Example Street", borough: "Brooklyn", building: range))
        XCTAssertFalse(AddressMatch.matches(address: "184 Example Street", borough: "Brooklyn", building: range), "the even side is across the street")
        XCTAssertFalse(AddressMatch.matches(address: "189 Example Street", borough: "Brooklyn", building: range))
    }

    func testAUnitNumberIsNotAStreetWord() {
        // "185 Example Street Apt 2" must not match 185 2nd Avenue.
        let second = b("3999990030", "185 2ND AVE")
        XCTAssertFalse(AddressMatch.matches(address: "185 Example Street Apt 2", borough: "Brooklyn", building: second))
        XCTAssertTrue(AddressMatch.matches(address: "185 2nd Avenue #2", borough: "Brooklyn", building: second))
    }

    func testAPointOnTheListingDecidesWhenItHasOne() {
        let one = b("3999990010", "12 EXAMPLE AVE")
        XCTAssertTrue(AddressMatch.matches(address: "12 Example Avenue", borough: nil, lat: 40.6805, lng: -73.9702, building: one))
        XCTAssertFalse(AddressMatch.matches(address: "12 Example Avenue", borough: "Brooklyn", lat: 40.75, lng: -73.90, building: one),
                       "the same words eight kilometres away are another building")
    }

    func testPillsAreOnePerSizeSmallestFirstAndNeverAnIncomeAsARent() {
        var studio = FeaturedListing(agent: "A", address: "12 Example Avenue", borough: "Brooklyn", href: "https://example.com/1")
        studio.beds = "studio"; studio.moneyKind = "rent"; studio.moneyLow = 1420
        var two = FeaturedListing(agent: "A", address: "12 Example Avenue", borough: "Brooklyn", href: "https://example.com/2")
        two.beds = "2"; two.moneyKind = "income"; two.moneyLow = 68_000
        var one = FeaturedListing(agent: "A", address: "12 Example Avenue", borough: "Brooklyn", href: "https://example.com/3")
        one.beds = "1"; one.moneyLow = 1690
        var oneAgain = one; oneAgain.href = "https://example.com/4"; oneAgain.moneyLow = 1800
        let p = L.pills([two, one, studio, oneAgain], studio: "Studio", bed: { "\($0) bed" })
        XCTAssertEqual(p, ["Studio|$1,420", "1 bed|$1,690", "2 bed|"], "the income a listing asks for is not printed as its rent")
    }

    // MARK: The card itself

    func testACardStartedByTheServerCountsToTheRightYear() throws {
        // Dates travel as Unix seconds: a Date inside push JSON is read
        // against 2001 and would land in 2057.
        let a = CribActivityAttributes(kind: .lastDay, key: "1", title: "1 Example Avenue", subtitle: "Bronx", link: "findacrib://lotteries",
                                       startEpoch: 1_798_000_000, endEpoch: 1_798_020_000)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(a)) as? [String: Any]
        XCTAssertEqual(json?["endEpoch"] as? Double, 1_798_020_000)
        XCTAssertEqual(a.end, Date(timeIntervalSince1970: 1_798_020_000))
    }

    func testATimerNeverGetsABackwardsRange() {
        let a = CribActivityAttributes(kind: .viewing, key: "1", title: "x", subtitle: "", link: "", startEpoch: 2000, endEpoch: 1000)
        XCTAssertLessThan(a.span.lowerBound, a.span.upperBound)
        let late = a.remaining(from: Date(timeIntervalSince1970: 5000))
        XCTAssertLessThan(late.lowerBound, late.upperBound, "after the end the clock reads zero, it does not trap")
    }

    @MainActor func testEveryKindHasAnExampleWithAMadeUpAddress() {
        for k in CribActivityAttributes.Kind.allCases {
            let a = LiveActivities.example(k)
            XCTAssertEqual(a.kind, k)
            XCTAssertFalse(a.title.isEmpty)
            XCTAssertNotNil(a.url, "\(k) opens somewhere when tapped")
            XCTAssertLessThan(try JSONEncoder().encode(a).count, 4000, "Apple caps a Live Activity's data at 4 KB")
        }
        XCTAssertEqual(LiveActivities.example(.heat).temps.count, 13)
    }

    @MainActor func testEverythingIsOnUntilSwitchedOffAndStaysOff() {
        let d = UserDefaults(suiteName: "live-tests-\(UUID().uuidString)")!
        let live = LiveActivities(defaults: d)
        XCTAssertTrue(live.enabled)
        XCTAssertTrue(CribActivityAttributes.Kind.allCases.allSatisfy(live.isOn))
        XCTAssertEqual(live.lastDayStyle, 0)
        live.set(.heat, on: false); live.lastDayStyle = 1
        let again = LiveActivities(defaults: d)
        XCTAssertFalse(again.isOn(.heat)); XCTAssertTrue(again.isOn(.viewing)); XCTAssertEqual(again.lastDayStyle, 1)
        live.enabled = false
        XCTAssertFalse(LiveActivities(defaults: d).enabled)
    }

    // MARK: Dismiss (owner, 2026-12-31: "Give ability to dismiss these notifications")

    func testADismissedCardCountsAsShown() {
        let d = UserDefaults(suiteName: "live-dismiss-\(UUID().uuidString)")!
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        CribLiveDismissals.note(kind: "heat", key: "2026-12-31", defaults: d, now: now)
        CribLiveDismissals.note(kind: "rerental", key: "3012340056", defaults: d, now: now)
        let shown = d.dictionary(forKey: CribLiveDismissals.shownKey) as? [String: Double]
        XCTAssertEqual(shown?["heat|2026-12-31"], 1_800_000_000)
        XCTAssertEqual(shown?["rerental|3012340056"], 1_800_000_000, "a card the server started is not put back by the app")
        // Nothing else is kept: no count of taps, nothing to send (owner, 2026-12-08).
        XCTAssertEqual(Set(d.dictionaryRepresentation().keys.filter { $0.hasPrefix("live.") }), [CribLiveDismissals.shownKey])
    }

    @MainActor func testTheAppAndTheCardsButtonShareOneShownList() {
        // The service reads the same key the button writes: a card closed
        // with its ✕ is one the service already knows it showed.
        XCTAssertEqual(LiveActivities.shownKey, CribLiveDismissals.shownKey)
    }

    func testDismissIgnoresAKindThatIsNotOursAndAnOversizedKey() {
        let d = UserDefaults(suiteName: "live-dismiss-\(UUID().uuidString)")!
        CribLiveDismissals.note(kind: "promo", key: "x", defaults: d)
        CribLiveDismissals.note(kind: "heat", key: "", defaults: d)
        CribLiveDismissals.note(kind: "heat", key: String(repeating: "k", count: 201), defaults: d)
        XCTAssertNil(d.dictionary(forKey: CribLiveDismissals.shownKey))
    }

    func testTheDismissButtonNamesItsOwnCard() {
        let i = DismissLiveIntent(kind: .heat, key: "2026-12-31")
        XCTAssertEqual(i.kind, "heat"); XCTAssertEqual(i.key, "2026-12-31")
        XCTAssertFalse(DismissLiveIntent.isDiscoverable, "not offered in Shortcuts or Siri")
    }
}

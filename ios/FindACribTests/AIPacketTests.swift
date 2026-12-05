import CryptoKit
import PDFKit
import XCTest
import GoogleMobileAds
import MapKit
@testable import FindACrib

/// Qualify-check and AI search mapping (2026-10-03).
final class QualifyAndAITests: XCTestCase {
    /// The re-rental card's third button (owner, 2026-10-29): alerts only for
    /// someone not already getting re-rental alerts in that borough; then
    /// real-time without Plus; with Plus, a tool they haven't run, or none.
    @MainActor func testRerentalCardOffersWhatTheyDontAlreadyHave() {
        XCTAssertFalse(LotteryFeed.covers(subscribed: false, boroughs: [], kinds: [], borough: "Bk"))
        XCTAssertTrue(LotteryFeed.covers(subscribed: true, boroughs: ["Bk", "M"], kinds: ["lottery", "rerental"], borough: "Bk"))
        XCTAssertFalse(LotteryFeed.covers(subscribed: true, boroughs: ["Bk", "M"], kinds: ["rerental"], borough: "Q"), "another borough still offers alerts")
        XCTAssertFalse(LotteryFeed.covers(subscribed: true, boroughs: ["Bk"], kinds: ["lottery"], borough: "Bk"), "lottery-only alerts don't cover re-rentals")
        XCTAssertTrue(LotteryFeed.covers(subscribed: true, boroughs: ["Bk"], kinds: [], borough: "Bk"), "unknown kinds read as everything")
        // Free gets alerts, or real-time alerts once they already have
        // alerts; Plus gets nothing (Help me apply is off the card, 2026-12-01).
        XCTAssertEqual(RerentalCard.action(covered: false, plus: false), .alerts)
        XCTAssertEqual(RerentalCard.action(covered: true, plus: false), .realtime)
        XCTAssertNil(RerentalCard.action(covered: true, plus: true))
        XCTAssertNil(RerentalCard.action(covered: false, plus: true), "no Help me apply for Plus any more")
        XCTAssertEqual(RerentalCard.CardAction.realtime.title, "Get real-time alerts")
        XCTAssertEqual(Set(ToolUsage.ids), ["broker_fee", "lease_review"])
    }

    /// A re-rental with no photo carries its coordinates, so the card can show
    /// the street there (2026-11-07); a feed without them still decodes.
    func testRerentalCoordinatesDecode() throws {
        let with = try JSONDecoder().decode(FeaturedListing.self, from: Data(#"{"agent":"MNS","address":"1730 Harrison Ave","href":"x","lat":40.849718,"lng":-73.913916}"#.utf8))
        XCTAssertEqual(with.lat, 40.849718); XCTAssertEqual(with.lng, -73.913916)
        XCTAssertTrue(with.imageURLs.isEmpty)
        let without = try JSONDecoder().decode(FeaturedListing.self, from: Data(#"{"agent":"MNS","address":"1730 Harrison Ave","href":"x"}"#.utf8))
        XCTAssertNil(without.lat)
    }

    /// Re-rental bedroom sizes (2026-10-04): the feed's own plus the unit
    /// table's rows; none stated = empty, which a Beds filter leaves out.
    func testRerentalBedroomsComeFromFeedAndUnitTable() {
        let none = FeaturedListing(agent: "MGNY", address: "146-61 105 Ave", borough: "Queens", href: "x")
        let row = { (b: Int?) in Qualify.Row(beds: b, rent: nil, household_size_min: nil, household_size_max: nil, income_min: nil, income_max: nil) }
        XCTAssertEqual(Qualify.bedrooms(none, rows: []), [])
        XCTAssertEqual(Qualify.bedrooms(none, rows: [row(1)]), [1])
        XCTAssertEqual(Qualify.bedrooms(none, rows: [row(0), row(2), row(6), row(nil)]), [0, 2, 4])
        var studio = none; studio.beds = "studio"
        XCTAssertEqual(Qualify.bedrooms(studio, rows: [row(1)]), [0, 1])
    }

    func testVerdictUsesTheHouseholdRow() {
        let rows = [Qualify.Row(beds: 2, rent: 2214, household_size_min: 2, household_size_max: 2, income_min: 80779, income_max: 122130),
                    Qualify.Row(beds: 2, rent: 2214, household_size_min: 4, household_size_max: 4, income_min: 80779, income_max: 152640)]
        XCTAssertEqual(Qualify.verdict(rows: rows, household: 2, income: 140_000), .high)
        XCTAssertEqual(Qualify.verdict(rows: rows, household: 4, income: 140_000), .yes)
        XCTAssertEqual(Qualify.verdict(rows: rows, household: 2, income: 50_000), .low)
        XCTAssertEqual(Qualify.verdict(rows: [], household: 2, income: 50_000), .unknown)
    }

    func testIncomeRangeSpansEveryRow() {
        // Fifth Ave's 551 Warren: one studio at three income ceilings.
        let rows = [Qualify.Row(beds: 0, rent: 1374, household_size_min: 1, household_size_max: 1, income_min: 54960, income_max: 68040),
                    Qualify.Row(beds: 0, rent: 1374, household_size_min: 1, household_size_max: 1, income_min: 54960, income_max: 59400)]
        let r = Qualify.incomeRange(rows: rows)
        XCTAssertEqual(r?.low, 54960); XCTAssertEqual(r?.high, 68040)
        XCTAssertNil(Qualify.incomeRange(rows: [Qualify.Row(beds: 1, rent: 2000, household_size_min: nil, household_size_max: nil, income_min: nil, income_max: nil)]))
    }

    @MainActor
    func testAISearchFiltersBecomeAQuery() throws {
        let json = #"{"filters":{"boroughs":[],"nbs":["Park Slope"],"pmin":null,"pmax":2500,"beds":[2,5],"listed":"yes","s8":null,"viol":"none"},"explain":["x"],"used_ai":true}"#
        let r = try JSONDecoder().decode(AISearchResult.self, from: Data(json.utf8))
        let q = AIService.query(from: r.filters)
        XCTAssertEqual(q.maxPrice, 2500)
        XCTAssertEqual(q.beds, [2, 4])
        XCTAssertTrue(q.noOpenViolations)

        XCTAssertEqual(q.locations, [.neighborhood("Park Slope")])
    }
}

/// Application packet (2026-10-03): document matching and form filling.
final class PacketTests: XCTestCase {
    func testAgentDocumentLinesMatchKinds() {
        XCTAssertEqual(Packet.kind(for: "Government-issued ID"), .id)
        XCTAssertEqual(Packet.kind(for: "Proof of income (pay stubs or tax returns)"), .payStubs)
        XCTAssertEqual(Packet.kind(for: "2025 federal tax return"), .taxReturn)
        XCTAssertEqual(Packet.kind(for: "Letter from employer"), .employmentLetter)
        XCTAssertEqual(Packet.kind(for: "Last 3 bank statements"), .bankStatements)
        XCTAssertNil(Packet.kind(for: "Application form"))
        XCTAssertNil(Packet.kind(for: "Rent paid on time"), "'paid' must not read as an ID")
    }

    /// Help me apply (owner, 2026-11-06): a W-2 has its own slot, pay stubs
    /// count toward 2 to 4, and the email goes to the renter themselves.
    func testHelpMeApplyDocuments() {
        XCTAssertEqual(Packet.kind(for: "W-2 from all employers"), .w2)
        XCTAssertEqual(Packet.kind(for: "Most recent W2"), .w2)
        XCTAssertEqual(Packet.kind(for: "2025 federal tax return"), .taxReturn)
        XCTAssertEqual(Packet.Kind.core, [.id, .w2, .payStubs, .taxReturn, .bankStatements, .employmentLetter])
        XCTAssertEqual(Packet.Kind.w2.title, "W-2 for \(Packet.Kind.lastYear)")
        XCTAssertFalse(Packet.isReady(.payStubs, pages: 1), "one pay stub isn't enough")
        XCTAssertTrue(Packet.isReady(.payStubs, pages: 2))
        XCTAssertTrue(Packet.isReady(.w2, pages: 1))
        XCTAssertFalse(Packet.isReady(.id, pages: 0))
        let now = Date()
        XCTAssertFalse(Packet.stale([now.addingTimeInterval(-30 * 86_400)], now: now))
        XCTAssertTrue(Packet.stale([now.addingTimeInterval(-61 * 86_400)], now: now))
        XCTAssertFalse(Packet.stale([], now: now))
        XCTAssertEqual(PacketView.myEmail(account: "me@example.com", details: "other@example.com"), "me@example.com", "the account's email first")
        XCTAssertEqual(PacketView.myEmail(account: nil, details: " typed@example.com "), "typed@example.com")
        XCTAssertNil(PacketView.myEmail(account: nil, details: ""), "no address: they fill it in")
    }

    func testFieldsFillFromProfileButNeverSensitiveOnes() {
        var p = Packet.Profile()
        p.firstName = "Ada"; p.lastName = "Lovelace"; p.email = "a@example.com"; p.street = "1 Main St"
        p.zip = "11201"; p.currentRent = 1800; p.yearlyIncome = 60000
        p.others = [.init(name: "B", relation: "child", yearlyIncome: nil)]
        XCTAssertEqual(Packet.value(forField: "Applicant First Name", profile: p), "Ada")
        XCTAssertEqual(Packet.value(forField: "last_name", profile: p), "Lovelace")
        XCTAssertEqual(Packet.value(forField: "Applicant Name", profile: p), "Ada Lovelace")
        XCTAssertEqual(Packet.value(forField: "Current Address", profile: p), "1 Main St", "'current' contains 'rent'")
        XCTAssertEqual(Packet.value(forField: "Monthly Rent", profile: p), "1800")
        XCTAssertEqual(Packet.value(forField: "Household Size", profile: p), "2")
        XCTAssertEqual(Packet.value(forField: "Zip", profile: p), "11201")
        XCTAssertNil(Packet.value(forField: "SSN", profile: p))
        XCTAssertNil(Packet.value(forField: "Social Security Number", profile: p))
        XCTAssertNil(Packet.value(forField: "Date of Birth", profile: p))
        XCTAssertNil(Packet.value(forField: "Applicant Signature", profile: p))
        XCTAssertNil(Packet.value(forField: "Member 2 Name", profile: p), "other members' rows are theirs")
    }

    @MainActor
    func testFillWritesIntoARealPDFForm() throws {
        let doc = PDFDocument()
        let page = PDFPage(); doc.insert(page, at: 0)
        for (i, name) in ["First Name", "SSN", "Household Size"].enumerated() {
            let w = PDFAnnotation(bounds: CGRect(x: 50, y: 700 - i * 40, width: 200, height: 20), forType: .widget, withProperties: nil)
            w.widgetFieldType = .text; w.fieldName = name
            page.addAnnotation(w)
        }
        var p = Packet.Profile(); p.firstName = "Ada"
        let r = Packet.fill(doc, profile: p)
        XCTAssertEqual(r.total, 3)
        XCTAssertEqual(r.filled, 2)
        let values = page.annotations.map { $0.widgetStringValue ?? "" }
        XCTAssertEqual(values, ["Ada", "", "1"])
    }
}

/// A 429 from the AI gateway is either the daily cap or this member's $1 a
/// month (ai_gateway.py, 2026-10-12); only "monthly_limit" means the month.
final class AILimitErrorTests: XCTestCase {
    func testMonthlyLimitIsTold() {
        XCTAssertEqual(AIService.limitError(Data(#"{"error":"monthly_limit"}"#.utf8)), .monthlyLimit)
    }
    func testAnythingElseIsTheDailyCap() {
        XCTAssertEqual(AIService.limitError(Data(#"{"error":"daily_limit"}"#.utf8)), .dailyLimit)
        XCTAssertEqual(AIService.limitError(Data("{}".utf8)), .dailyLimit)
        XCTAssertEqual(AIService.limitError(Data("not json".utf8)), .dailyLimit)
    }
}

/// The on-device drafts get the server's number check (OnDeviceAI.swift).
final class OnDeviceGroundingTests: XCTestCase {
    func testInventedNumbersAreCaught() {
        let src = "rent $2,400, offer $2,700, Good Cause 8.38%, lease ends 2027-01-31"
        XCTAssertTrue(OnDeviceAI.ungrounded("Your rent is $2,400 and the offer is $2,700.", source: src).isEmpty)
        XCTAssertTrue(OnDeviceAI.ungrounded("The cap is 8.38% and it ends January 31, 2027.", source: src).isEmpty)
        XCTAssertEqual(OnDeviceAI.ungrounded("A fair rent would be $2,550.", source: src), [2550])
        XCTAssertTrue(OnDeviceAI.ungrounded("Call 311 within 2 days.", source: src).isEmpty)
    }
}

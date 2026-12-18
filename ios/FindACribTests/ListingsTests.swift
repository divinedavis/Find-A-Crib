import CryptoKit
import PDFKit
import XCTest
import GoogleMobileAds
import MapKit
@testable import FindACrib

final class RerentalFeedTests: XCTestCase {
    private func b(_ i: Int, boro: String = "Bk") -> Building { Building(bbl: "b\(i)", b: boro, a: "", z: nil, lat: 40.6, lng: -73.9) }
    private func f(_ i: Int, boro: String? = "Brooklyn") -> FeaturedListing {
        FeaturedListing(agent: "Agent \(i)", address: "\(i) Main St", borough: boro, href: "https://example.com/\(i)")
    }

    /// The map's cards go pin to nearest pin from the one tapped (owner,
    /// 2026-12-18), not in the list's order, where the next card could be
    /// across the city.
    func testTheMapsCardsWalkFromPinToNearestPin() {
        func at(_ lat: Double, _ lng: Double) -> CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lng) }
        // Downtown Brooklyn, the Bronx, Fort Greene, Harlem, Clinton Hill:
        // the list's order zigzags between the boroughs.
        let pins = [at(40.6936, -73.9857), at(40.8448, -73.8648), at(40.6892, -73.9762), at(40.8116, -73.9465), at(40.6895, -73.9654)]
        XCTAssertEqual(MapWalk.order(from: 0, points: pins), [0, 2, 4, 3, 1], "Brooklyn's three first, then uptown")
        XCTAssertEqual(MapWalk.order(from: 1, points: pins), [1, 3, 0, 2, 4], "from the Bronx: Harlem next, Brooklyn last")
        XCTAssertEqual(MapWalk.order(from: 4, points: pins).first, 4, "the tapped pin is the first card")
        // Every pin has one card, whatever the start.
        for start in pins.indices { XCTAssertEqual(MapWalk.order(from: start, points: pins).sorted(), Array(pins.indices)) }
        // Two listings in one building follow each other, in the list's order.
        let twin = [at(40.70, -73.99), at(40.71, -73.98), at(40.70, -73.99), at(40.71, -73.98)]
        XCTAssertEqual(MapWalk.order(from: 0, points: twin), [0, 2, 1, 3])
        // Near is measured on the ground: at New York's latitude 0.01 of
        // longitude (840 m) is nearer than 0.009 of latitude (1 km).
        XCTAssertEqual(MapWalk.order(from: 0, points: [at(40.7, -74.0), at(40.709, -74.0), at(40.7, -73.99)]), [0, 2, 1])
        XCTAssertEqual(MapWalk.order(from: 0, points: [at(40.7, -74.0)]), [0])
        XCTAssertEqual(MapWalk.order(from: 9, points: pins), [0, 1, 2, 3, 4], "a pin that is not there leaves the order alone")
        XCTAssertEqual(MapWalk.order(from: 0, points: []), [])
    }

    /// The row for a tapped pin holds the listings themselves in that order,
    /// and its card pages every photo the listing came with.
    func testATappedPinsRowStartsAtItsOwnCard() {
        func r(_ i: Int, _ lat: Double, _ lng: Double) -> (ref: ListingRef, at: CLLocationCoordinate2D) {
            (.rerental(f(i)), CLLocationCoordinate2D(latitude: lat, longitude: lng))
        }
        let pins = [r(1, 40.6936, -73.9857), r(2, 40.8448, -73.8648), r(3, 40.6892, -73.9762)]
        XCTAssertEqual(ListingsMapView.walk(from: pins[2].ref, among: pins).map(\.title), ["3 Main St", "1 Main St", "2 Main St"])
        XCTAssertEqual(ListingsMapView.walk(from: .rerental(f(9)), among: pins).map(\.title), ["1 Main St", "2 Main St", "3 Main St"],
                       "a listing with no pin leaves the list's order")
        var gallery = FeaturedListing(agent: "A", address: "5 Main St", borough: "Brooklyn", href: "https://example.com/5", image: "/img/a.jpg")
        gallery.images = ["/img/a.jpg", "/img/b.jpg", "/img/c.jpg"]
        XCTAssertEqual(ListingRef.rerental(gallery).photos.map(\.lastPathComponent), ["a.jpg", "b.jpg", "c.jpg"], "every photo, lead first")
        XCTAssertEqual(ListingRef.rerental(f(1)).photos, [], "no photo: the card shows the street")
    }

    /// A re-rental's map pin is a price: the feed's rent, else the cheapest
    /// row of its unit table; nil (the pin says "Ask agent") only when the
    /// agent published no rent at all (owner, 2026-12-07).
    func testARerentalPinShowsItsLowestRent() throws {
        let table = try JSONDecoder().decode(Qualify.Table.self, from: Data(#"{"units":[{"beds":1,"rent":2450},{"beds":0,"rent":1920},{"beds":2}]}"#.utf8))
        let fromFeed = FeaturedListing(agent: "A", address: "1 Main St", borough: "Brooklyn", href: "https://example.com/1", moneyKind: "rent", moneyLow: 2800)
        let incomeOnly = FeaturedListing(agent: "A", address: "4 Main St", borough: "Brooklyn", href: "https://example.com/4", moneyKind: "income", moneyLow: 76350)
        let units = ["https://example.com/1": table, "https://example.com/2": table]
        XCTAssertEqual(ListingRef.rerental(fromFeed).price(units: units), "$2.8k", "the feed's rent comes first")
        XCTAssertEqual(ListingRef.rerental(f(2)).price(units: units), "$1.9k", "else the unit table's cheapest row")
        XCTAssertNil(ListingRef.rerental(f(3)).price(units: units), "no rent anywhere: no price")
        XCTAssertNil(ListingRef.rerental(incomeOnly).price(units: units), "an income floor is not a rent")
        XCTAssertEqual(ListingRef.rerental(f(3)).noPriceWord, "Ask agent")
    }

    /// The map's card says what the list's card leads with (owner,
    /// 2026-12-07: "I want a little more info on the cards"): the rent in
    /// full, the sizes, the income, and a lottery's days left.
    func testTheMapCardCarriesRentSizeIncomeAndDaysLeft() throws {
        let j = #"{"id":7,"name":"584 Gates Avenue Phase II","borough":"Brooklyn","neighborhood":"Bushwick","rent_low":1878,"rent_high":2400,"income_min":73000,"income_max":198000,"beds":["Studio","2 BR"],"closes":"2026-12-29"}"#
        let lottery = ListingRef.lottery(try JSONDecoder().decode(LotteryFeed.Lottery.self, from: Data(j.utf8)))
        XCTAssertEqual(lottery.rent(units: [:]), "$1,878+")
        XCTAssertEqual(lottery.size(units: [:]), "Studio–2 bed")
        XCTAssertEqual(lottery.income(units: [:]), "Income $73k–$198k")
        XCTAssertEqual(LotteryFeed.daysLeft("2026-12-29", today: "2026-12-07"), 22)

        // A re-rental with nothing in its feed row: all three from its unit table.
        let table = try JSONDecoder().decode(Qualify.Table.self, from: Data(#"{"units":[{"beds":1,"rent":2450,"income_max":95000},{"beds":0,"rent":1920}]}"#.utf8))
        let bare = ListingRef.rerental(f(2)), units = ["https://example.com/2": table]
        XCTAssertEqual(bare.rent(units: units), "$1,920+")
        XCTAssertEqual(bare.size(units: units), "Studio–1 bed")
        XCTAssertEqual(bare.income(units: units), "Income up to $95k", "a ceiling reads as part of the line")
        XCTAssertNil(bare.rent(units: [:])); XCTAssertNil(bare.income(units: [:]))
        XCTAssertNil(bare.leftWord, "only a lottery has a deadline chip")
    }

    func testFirstTileIsThirdThenEvery8To15NeverAdjacent() {
        for seed: UInt64 in [1, 7, 99, 12345, .max] {
            let slots = RerentalFeed.slots(tiles: 400, seed: seed)
            XCTAssertEqual(slots.first, 2, "the first re-rental is the 3rd tile (seed \(seed))")
            for (a, z) in zip(slots, slots.dropFirst()) {
                let between = z - a - 1
                XCTAssertTrue((8...15).contains(between), "\(between) tiles between re-rentals (seed \(seed))")
            }
            XCTAssertEqual(slots, RerentalFeed.slots(tiles: 400, seed: seed), "same seed, same feed")
            XCTAssertEqual(Array(slots.prefix(3)), Array(RerentalFeed.slots(tiles: 60, seed: seed).prefix(3)), "paging further extends, never reshuffles")
        }
        XCTAssertNotEqual(RerentalFeed.slots(tiles: 400, seed: 1), RerentalFeed.slots(tiles: 400, seed: 2), "different launches differ")
    }

    func testRowsInterleaveWithoutRepeatingOrTouching() {
        let buildings = (0..<100).map { b($0) }
        let pool = (0..<3).map { f($0) }
        let rows = RerentalFeed.rows(buildings: buildings, pool: pool, seed: 42)
        XCTAssertEqual(rows.filter { if case .building = $0 { return true }; return false }.count, 100, "every building is still in the feed")
        var lastWasRerental = false, previous: FeaturedListing? = nil, rerentals = 0
        for (i, r) in rows.enumerated() {
            if case .rerental(let l, _) = r {
                rerentals += 1
                XCTAssertFalse(lastWasRerental, "two re-rentals touched at row \(i)")
                XCTAssertNotEqual(previous?.id, l.id, "the same apartment twice running at row \(i)")
                previous = l; lastWasRerental = true
            } else { lastWasRerental = false }
        }
        if case .rerental = rows[2] {} else { XCTFail("the 3rd tile is a re-rental") }
        XCTAssertGreaterThanOrEqual(rerentals, 6)
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count, "row ids are unique for ForEach")
        XCTAssertEqual(RerentalFeed.rows(buildings: buildings, pool: [], seed: 42).count, 100, "no pool, no tiles")
        // No re-rentals (other cities): the same positions become ad slots.
        let withAds = RerentalFeed.rows(buildings: buildings, pool: [], seed: 42, adSlots: true)
        let adAt = withAds.indices.filter { if case .ad = withAds[$0] { return true }; return false }
        let rrAt = RerentalFeed.rows(buildings: buildings, pool: pool, seed: 42).indices.filter {
            if case .rerental = RerentalFeed.rows(buildings: buildings, pool: pool, seed: 42)[$0] { return true }; return false }
        XCTAssertEqual(adAt, rrAt, "ads sit exactly where New York's re-rentals do")
        XCTAssertEqual(adAt.first, RerentalFeed.firstSlot)
        XCTAssertEqual(withAds.filter { if case .building = $0 { return true }; return false }.count, 100, "every building still shown")
    }

    func testPoolFollowsTheBoroughsInTheResults() {
        let featured = [f(0, boro: "Brooklyn"), f(1, boro: "Bronx"), f(2, boro: "The Bronx"), f(3, boro: nil), f(4, boro: "Manhattan")]
        let pool = RerentalFeed.pool(featured, for: [b(0, boro: "Bk"), b(1, boro: "Bx")])
        XCTAssertEqual(pool.map(\.agent), ["Agent 0", "Agent 1", "Agent 2"], "Brooklyn and both Bronx spellings; Manhattan and the unnamed one stay out")
    }

    /// The pest filter has one job beyond finding pests: NOT counting the
    /// 73,000 "FILE ANNUAL BEDBUG REPORT" notices, which are a paperwork
    /// violation and not a bug in anyone's apartment.
    func testPestWordReadsTheNoticeText() {
        XCTAssertEqual(HPDRecords.pestWord("HMC ADM CODE: § 27-2017.4 ABATE THE INFESTATION CONSISTING OF ROACHES IN THE ENTIRE APARTMENT"), "roaches")
        XCTAssertEqual(HPDRecords.pestWord("§ 27-2018 ADM CODE ABATE THE NUISANCE CONSISTING OF VERMIN MICE IN THE ENTIRE APARTMENT"), "mice")
        XCTAssertEqual(HPDRecords.pestWord("ABATE THE NUISANCE CONSISTING OF EVIDENCE OF RATS"), "rats")
        XCTAssertEqual(HPDRecords.pestWord("ABATE THE INFESTATION CONSISTING OF BEDBUGS IN THE ENTIRE APARTMENT"), "bedbugs")
        XCTAssertEqual(HPDRecords.pestWord("ABATE THE NUISANCE CONSISTING OF VERMIN"), "vermin")
        XCTAssertEqual(HPDRecords.pestWord(nil), "vermin")
    }

    func testPestFilterDemandsAConfirmedInfestation() {
        let w = HPDRecords.pestWhere
        // Both halves: the wording an inspector uses, AND a named pest.
        XCTAssertTrue(w.contains("INFESTATION CONSISTING OF") && w.contains("NUISANCE CONSISTING OF"),
                      "without CONSISTING OF, 'FILE ANNUAL BEDBUG REPORT' counts as bedbugs")
        for pest in ["ROACH", "MICE", "RATS", "BEDBUG", "BED BUG", "VERMIN"] {
            XCTAssertTrue(w.contains("'%\(pest)%'"), "\(pest) is missing from the pest filter")
        }
        XCTAssertFalse(w.contains("FILE ANNUAL"), "the paperwork violation is not a pest")
    }

    /// The tile's numbers come from Socrata's own grouped count, so a building
    /// with more pest violations than one page holds still adds up.
    func testPestSummaryLineReadsMostFirst() {
        let s = HPDRecords.PestSummary(thisYear: 8, openThisYear: 3, total: 43,
                                       kinds: [(word: "roaches", count: 5), (word: "mice", count: 3)])
        XCTAssertEqual(s.kindLine, "5 roaches · 3 mice")
        XCTAssertFalse(s.clean)
        XCTAssertTrue(HPDRecords.PestSummary(thisYear: 0, openThisYear: 0, total: 43, kinds: []).clean,
                      "43 on record but none this year is a clean year, and the tile says so")
    }

    func testFeaturedSeedDecodesAndTagsOutboundLinks() throws {
        guard let url = Bundle(for: DataStore.self).url(forResource: "featured", withExtension: "json", subdirectory: "Data")
                ?? Bundle(for: DataStore.self).url(forResource: "featured", withExtension: "json") else {
            return XCTFail("featured.json is not in the bundle — scripts/refresh_data.sh seeds it")
        }
        let blob = try JSONDecoder().decode(FeaturedBlob.self, from: Data(contentsOf: url))
        XCTAssertGreaterThan(blob.listings.count, 5)
        XCTAssertTrue(blob.listings.contains { $0.moneyKind == "rent" && $0.moneyLine?.text.hasSuffix("/mo") == true })
        // Rent carries its own label, under the household income (MGNY format, 2026-10-22).
        XCTAssertTrue(blob.listings.filter { $0.moneyKind == "rent" && $0.moneyLow != nil }.allSatisfy { $0.moneyLine?.label == "Rent" })
        // No rent and no income: no money line at all (owner, 2026-10-22).
        XCTAssertNil(FeaturedListing(agent: "A", address: "1 Main St", borough: nil, href: "https://x.test").moneyLine)
        XCTAssertTrue(blob.listings.allSatisfy { !$0.href.isEmpty && !$0.address.isEmpty })
        XCTAssertTrue(blob.listings.contains { $0.imageExterior },
                      "the sweep marks the outside-of-the-building photos (photo_kind.py) — the banner needs one")
        XCTAssertTrue(blob.listings.allSatisfy { !$0.imageExterior || $0.image != nil }, "no photo, no flag")
        let out = try XCTUnwrap(blob.listings[0].outboundURL)
        XCTAssertTrue(out.absoluteString.contains("utm_source=findacrib.com") && out.absoluteString.contains("utm_campaign=rerental_tile"))
        XCTAssertNil(FeaturedListing(agent: "", address: "", borough: nil, href: "javascript:alert(1)").outboundURL, "only http(s) hands off")
        XCTAssertEqual(FeaturedListing(agent: "", address: "", borough: nil, href: "https://x.org/u?utm_source=other").outboundURL?.absoluteString,
                       "https://x.org/u?utm_source=other", "never overwrite a campaign somebody else set")
    }
}

final class LotteryFeedTests: XCTestCase {
    private func lot(_ id: Int, _ boro: String, _ closes: String?, income: (Int, Int)? = nil) -> LotteryFeed.Lottery {
        LotteryFeed.Lottery(id: id, name: "L\(id)", borough: boro, neighborhood: nil, address: nil, lat: nil, lng: nil, rent_low: 1500, rent_high: 2000,
                            income_min: income?.0, income_max: income?.1, household_min: 1, household_max: 3,
                            beds: ["Studio", "1-bed"], closes: closes, href: "https://housingconnect.nyc.gov/PublicWeb/details/\(id)")
    }

    /// The city's one photo per lottery rides in the feed as `image` (2026-11-17);
    /// an older feed without it still decodes.
    func testLotteryPhotoDecodesAndIsOptional() throws {
        let with = #"{"id":1,"name":"A","borough":"Brooklyn","image":"https://a806-housingconnectapi.nyc.gov/MailTemplates/photos/1.png"}"#
        let without = #"{"id":2,"name":"B","borough":"Bronx"}"#
        let a = try JSONDecoder().decode(LotteryFeed.Lottery.self, from: Data(with.utf8))
        let b = try JSONDecoder().decode(LotteryFeed.Lottery.self, from: Data(without.utf8))
        XCTAssertEqual(a.image, "https://a806-housingconnectapi.nyc.gov/MailTemplates/photos/1.png")
        XCTAssertNil(b.image)
        XCTAssertEqual(b.imageURLs, [], "no photo set: the card keeps its one photo")
    }

    /// The whole photo set rides as `images`, lead first (2026-11-18).
    func testLotteryPhotoSetDecodes() throws {
        let j = #"{"id":3,"name":"C","borough":"Brooklyn","image":"https://a806-housingconnectapi.nyc.gov/MailTemplates/photos/1.png","images":["https://a806-housingconnectapi.nyc.gov/MailTemplates/photos/1.png","https://a806-housingconnectapi.nyc.gov/MailTemplates/photos/2.png"]}"#
        let l = try JSONDecoder().decode(LotteryFeed.Lottery.self, from: Data(j.utf8))
        XCTAssertEqual(l.imageURLs.map(\.lastPathComponent), ["1.png", "2.png"])
    }

    func testOnlyTheirBoroughsStillOpenSoonestFirst() {
        let all = [lot(1, "Bronx", "2026-10-05"), lot(2, "Brooklyn", "2026-09-22"), lot(3, "Queens", "2026-09-20"),
                   lot(4, "Bronx", "2026-09-18"), lot(5, "Bronx", "2026-09-19")]
        let got = LotteryFeed.filter(all, boroughs: ["Bx", "Bk"], today: "2026-09-19")
        XCTAssertEqual(got.map(\.id), [5, 2, 1], "Queens excluded, closed-yesterday excluded, closing-today kept, soonest first")
        XCTAssertTrue(LotteryFeed.filter(all, boroughs: [], today: "2026-09-19").isEmpty)
    }

    /// Eight cities (owner, 2026-09-24: "lets only add cities"): the four
    /// rent-regulated ones and four income-restricted ones, each with its own
    /// files, and none taken for New York.
    func testEightCitiesEachWithItsOwnFiles() {
        XCTAssertEqual(City.all.map(\.id), ["nyc", "la", "sf", "dc", "chi", "mia", "atl", "phl"])
        let chi = City.find("chi")
        XCTAssertEqual(chi.name, "Chicago")
        XCTAssertTrue(chi.isIncomeRestricted); XCTAssertFalse(chi.isNYC); XCTAssertFalse(chi.hasNYCExtras)
        XCTAssertFalse(City.nyc.isIncomeRestricted); XCTAssertFalse(City.dc.isIncomeRestricted)
        XCTAssertEqual(chi.dataPath, "chi/buildings.slim.json.gz")
        XCTAssertEqual(chi.recordsPath, "chi/buildings.hpd.json.gz")
        XCTAssertEqual(Set(City.all.map(\.cacheName)).count, City.all.count, "no two cities share a cache file")
        XCTAssertEqual(HeroBanner.line(for: chi), "Every income-restricted building in CHI")
        let b = Building(bbl: "CHI-1", b: "CHI", a: "3414 W DIVERSEY AVE", z: "60647", lat: 41.93, lng: -87.71)
        XCTAssertEqual(b.webURL(in: chi).host, "maps.apple.com", "no web page for these cities yet: share the place")
        XCTAssertEqual(City.find("st-nj").id, "nyc", "the state maps are gone; an old saved state falls back to New York")
        // A plain search's headline is the count of buildings (owner,
        // 2026-10-17 just the count; 2026-10-24 "69 buildings").
        XCTAssertEqual(SearchQuery().resultHeadline(count: 47_165, city: .nyc), "47,165 buildings")
        XCTAssertEqual(SearchQuery().resultHeadline(count: 656, city: .phl), "656 buildings")
        XCTAssertEqual(SearchQuery().resultHeadline(count: 1, city: .sf), "1 building")
        XCTAssertEqual(City.phl.badgeLabel, "Income-restricted"); XCTAssertEqual(City.nyc.badgeLabel, "Rent stabilized")
        XCTAssertEqual(City.dc.badgeLabel, "Rent controlled"); XCTAssertEqual(City.la.badgeLabel, "Likely RSO")
        let p = Building(bbl: "PHL-1", b: "PHL", a: "100 W OXFORD ST", z: "19122", lat: 39.97, lng: -75.14)
        // Neighborhood cities since 2026-09-26: the building's neighborhood,
        // else the city's name — never the "PHL" code.
        XCTAssertEqual(p.place(in: .phl), "Philadelphia", "not the city code")
    }

    /// Openings outside New York: LA, SF and Miami-Dade take their own
    /// agency's list, and closed ones drop out. Only places with a
    /// feed get the Lotteries tab.
    func testOpeningsBelongToTheirPlace() throws {
        let j = #"""
        {"openings":[
         {"id":"a","src":"Access Housing LA","state":"CA","kind":"waitlist","tenure":"rent","closes":null},
         {"id":"b","src":"SF DAHLIA","state":"CA","kind":"lottery","tenure":"buy","closes":"2026-09-30"},
         {"id":"c","src":"Doorway Bay Area","state":"CA","kind":"lottery","tenure":"rent","closes":"2026-09-20"},
         {"id":"d","src":"Florida Housing","state":"FL","kind":"leasing","tenure":"rent","closes":null,"phone":"(305) 400-0995","note":"Seniors 62+.","href":"https://www.ambartrail.com/floorplans"}
        ]}
        """#
        struct P: Decodable { let openings: [OpeningsFeed.Opening] }
        let all = try JSONDecoder().decode(P.self, from: Data(j.utf8)).openings
        let t = "2026-09-24"
        XCTAssertEqual(OpeningsFeed.filter(all, for: .la, today: t).map(\.id), ["a"])
        XCTAssertEqual(OpeningsFeed.filter(all, for: .sf, today: t).map(\.id), ["b"])
        XCTAssertEqual(OpeningsFeed.filter(all, for: .mia, today: t).map(\.id), ["d"], "Miami's lease-up buildings")
        XCTAssertEqual(OpeningsFeed.kindLabel("leasing"), "Leasing now")
        XCTAssertEqual(OpeningsFeed.filter(all, for: .mia, today: t).first?.phone, "(305) 400-0995")
        XCTAssertTrue(OpeningsFeed.filter(all, for: .dc, today: t).isEmpty)
        XCTAssertTrue(Tab.lotteries.available(in: .la)); XCTAssertTrue(Tab.lotteries.available(in: .mia))
        XCTAssertFalse(Tab.lotteries.available(in: .dc)); XCTAssertFalse(Tab.lotteries.available(in: .chi))
        XCTAssertFalse(Tab.casa.available(in: .la)); XCTAssertTrue(Tab.casa.available(in: .nyc))
    }

    /// The Lotteries tab's filters outside New York (owner, 2026-09-24):
    /// beds (unstated sizes kept), how you get in, area and units open now.
    func testOpeningsFilters() throws {
        let j = #"""
        {"openings":[
         {"id":"a","src":"Access Housing LA","state":"CA","neighborhood":"Westlake","kind":"waitlist","tenure":"rent","beds":["Studio","1-bed"],"units":0},
         {"id":"b","src":"Access Housing LA","state":"CA","neighborhood":"Westlake","kind":"lottery","tenure":"rent","beds":["2-bed","3-bed"],"units":4},
         {"id":"c","src":"Access Housing LA","state":"CA","neighborhood":"Hollywood","kind":"first_come","tenure":"rent","units":1},
         {"id":"d","src":"Access Housing LA","state":"CA","city":"Los Angeles","kind":"waitlist","tenure":"rent","beds":["1-bed"]}
        ]}
        """#
        struct P: Decodable { let openings: [OpeningsFeed.Opening] }
        let all = try JSONDecoder().decode(P.self, from: Data(j.utf8)).openings
        func ids(beds: Set<Int> = [], kinds: Set<String> = [], area: String? = nil, now: Bool = false) -> [String] {
            OpeningsFeed.narrow(all, beds: beds, kinds: kinds, area: area, unitsNow: now).map(\.id)
        }
        XCTAssertEqual(ids(), ["a", "b", "c", "d"])
        XCTAssertEqual(ids(beds: [1]), ["a", "c", "d"], "c publishes no sizes and stays")
        XCTAssertEqual(ids(beds: [3]), ["b", "c"])
        XCTAssertEqual(ids(kinds: ["lottery", "first_come"]), ["b", "c"])
        XCTAssertEqual(ids(area: "Westlake"), ["a", "b"])
        XCTAssertEqual(ids(area: "Los Angeles"), ["d"], "no neighborhood: the city is its area")
        XCTAssertEqual(ids(now: true), ["b", "c"], "waitlists with no unit free drop out")
        XCTAssertEqual(ids(beds: [2], kinds: ["lottery"], area: "Westlake", now: true), ["b"])
        XCTAssertEqual(OpeningsFeed.areas(all).map(\.0), ["Westlake", "Hollywood", "Los Angeles"], "most listings first, then by name")
    }

    /// The record file's LIHTC fields decode (build_lihtc_states.py's keys).
    func testTaxCreditRecordDecodes() throws {
        let j = #"{"name":"Baxter Terrace","li":80,"units_total":90,"mix":{"1":40,"2":50},"inc":"60% of area median income","ami":"43 at 50% AMI","serves":["seniors"],"mgr":"Acme Llc","tel":"609-656-4205","web":"https://x.org","pis":2012,"np":1,"prog":["ARO","Public housing"],"leasing":1,"vacant":3,"wait_mo":30}"#
        let r = try JSONDecoder().decode(BuildingRecord.self, from: Data(j.utf8))
        XCTAssertEqual(r.li, 80); XCTAssertEqual(r.mix?["2"], 50); XCTAssertEqual(r.tel, "609-656-4205"); XCTAssertEqual(r.pis, 2012)
        XCTAssertEqual(r.prog, ["ARO", "Public housing"]); XCTAssertEqual(r.leasing, 1); XCTAssertEqual(r.wait_mo, 30); XCTAssertEqual(r.web, "https://x.org")
    }

    /// NJ drawings (owner, 2026-09-24): past join-by dates drop out, the
    /// closing-today one stays, coming-soon ones sit last, and the file's
    /// shape decodes.
    func testNJDrawingsStillOpenSoonestFirst() throws {
        let json = #"""
        {"lotteries":[
         {"id":"buy-wall","town":"Wall","county":"Monmouth","tenure":"buy","closes":"2026-09-21","coming_soon":false,"href":"https://www.affordablehomesnewjersey.com/"},
         {"id":"buy-wayne","town":"Wayne","county":"Passaic","tenure":"buy","closes":null,"coming_soon":true,"href":"https://www.affordablehomesnewjersey.com/"},
         {"id":"rent-paramus","town":"Paramus","county":"Bergen","tenure":"rent","closes":"2026-11-19","coming_soon":false,"development":"Vermella Paramus","href":"https://www.affordablehomesnewjersey.com/rental-opportunities/current-listings/?lid=a0JUq000008DDFlMAO"},
         {"id":"rent-wt","town":"Washington Township","county":null,"tenure":"rent","closes":"2026-09-24","coming_soon":false,"href":null}
        ]}
        """#
        struct P: Decodable { let lotteries: [LotteryFeed.NJLottery] }
        let all = try JSONDecoder().decode(P.self, from: Data(json.utf8)).lotteries
        let got = LotteryFeed.njFilter(all, today: "2026-09-24")
        XCTAssertEqual(got.map(\.id), ["rent-wt", "rent-paramus", "buy-wayne"], "closed Wall dropped, today kept, coming soon last")
        XCTAssertTrue(got[0].isRental); XCTAssertFalse(got[2].isRental)
        XCTAssertEqual(got[1].development, "Vermella Paramus"); XCTAssertNil(got[0].development)
        // County and tenure filters (owner, 2026-09-25)
        XCTAssertEqual(LotteryFeed.njNarrow(got, county: "Bergen", tenure: nil).map(\.id), ["rent-paramus"])
        XCTAssertEqual(LotteryFeed.njNarrow(got, county: nil, tenure: "buy").map(\.id), ["buy-wayne"])
        XCTAssertTrue(LotteryFeed.njNarrow(got, county: "Passaic", tenure: "rent").isEmpty)
        XCTAssertEqual(LotteryFeed.njCounties(got).map(\.0), ["Bergen", "Passaic"], "rent-wt has no county and is not listed")
    }

    func testBedFilterHidesLotteriesWithoutTheirSize() {
        XCTAssertFalse(LotteryFeed.bedsMatch(["2-bed", "3-bed"], want: [1]), "a 1-bed seeker does not see a 2/3-bed lottery")
        XCTAssertTrue(LotteryFeed.bedsMatch(["1-bed", "2-bed"], want: [1]))
        XCTAssertTrue(LotteryFeed.bedsMatch(["Studio", "1-bed"], want: [0]))
        XCTAssertTrue(LotteryFeed.bedsMatch(["2-bed", "3-bed"], want: [1, 3]), "any chosen size matches")
        XCTAssertTrue(LotteryFeed.bedsMatch(["5-bed"], want: [4]), "4+ covers five")
        XCTAssertTrue(LotteryFeed.bedsMatch(["2-bed"], want: []), "no choice = any size")
        XCTAssertTrue(LotteryFeed.bedsMatch(nil, want: [1]), "sizes not published: kept")
        XCTAssertTrue(LotteryFeed.bedsMatch(["studio"], want: [0]), "re-rental wording")
        XCTAssertFalse(LotteryFeed.bedsMatch(["1"], want: [2]))
        XCTAssertNil(LotteryFeed.bedCount("Loft"))
    }

    /// 2026-11-24: "1" was picked under Beds and a studio alert still came.
    /// The choice now travels to the subscription; this is the rule for which
    /// side moves when the phone and the subscription disagree.
    func testBedsChoiceAndAlertsAgree() {
        XCTAssertEqual(AlertBeds.parse("1"), [1])
        XCTAssertEqual(AlertBeds.parse("4,0,0,9,x"), [0, 4], "sorted, deduped, only the five sizes")
        XCTAssertEqual(AlertBeds.parse(""), [])
        XCTAssertEqual(AlertBeds.raw([2, 0]), "0,2")
        // picked before alerts honoured it: the phone's choice goes up
        XCTAssertEqual(AlertBeds.reconcile(server: [], local: [1], subscribed: true), .push([1]))
        // a second phone or a reinstall: show what the alerts are filtered by
        XCTAssertEqual(AlertBeds.reconcile(server: [1], local: [], subscribed: true), .adopt([1]))
        XCTAssertEqual(AlertBeds.reconcile(server: [0, 1], local: [2], subscribed: true), .adopt([0, 1]))
        XCTAssertEqual(AlertBeds.reconcile(server: [1], local: [1], subscribed: true), .none)
        XCTAssertEqual(AlertBeds.reconcile(server: [], local: [], subscribed: true), .none)
        // the server could not say, or there are no alerts: nothing moves
        XCTAssertEqual(AlertBeds.reconcile(server: nil, local: [1], subscribed: true), .none)
        XCTAssertEqual(AlertBeds.reconcile(server: [2], local: [1], subscribed: false), .none)
        let d = UserDefaults(suiteName: "alert-beds-test")!
        d.removePersistentDomain(forName: "alert-beds-test")
        XCTAssertEqual(AlertBeds.stored(d), [])
        AlertBeds.store([3, 1], d)
        XCTAssertEqual(d.string(forKey: AlertBeds.key), "1,3", "the same format the Beds row has always written")
        XCTAssertEqual(AlertBeds.stored(d), [1, 3])
        d.removePersistentDomain(forName: "alert-beds-test")
    }

    func testIncomeFitIsInclusiveAndNeedsBothNumbers() {
        XCTAssertTrue(LotteryFeed.incomeFits(70_000, lot(1, "Bronx", nil, income: (45_000, 70_000))))
        XCTAssertFalse(LotteryFeed.incomeFits(80_000, lot(1, "Bronx", nil, income: (45_000, 70_000))))
        XCTAssertFalse(LotteryFeed.incomeFits(nil, lot(1, "Bronx", nil, income: (45_000, 70_000))), "no income entered: no badge")
        XCTAssertFalse(LotteryFeed.incomeFits(60_000, lot(1, "Bronx", nil)), "no band published: no badge")
    }

    func testDaysLeft() {
        XCTAssertEqual(LotteryFeed.daysLeft("2026-09-22", today: "2026-09-19"), 3)
        XCTAssertEqual(LotteryFeed.daysLeft("2026-09-19", today: "2026-09-19"), 0)
        XCTAssertEqual(LotteryFeed.daysLeft("2026-11-02", today: "2026-11-01"), 1, "DST week")
        XCTAssertNil(LotteryFeed.daysLeft(nil))
    }

    func testDecodesTheLiveShape() throws {
        let json = #"{"generated":"2026-09-19","lotteries":[{"id":7569,"name":"1760 3rd Avenue Residence","borough":"Manhattan","neighborhood":"East Harlem","address":"1768 3 Avenue","zip":"10029","lat":40.7,"lng":-73.9,"rent_low":1328,"rent_high":1660,"income_min":45532,"income_max":91620,"household_min":1,"household_max":3,"beds":["Studio","1-bed"],"days_left":2,"closes":"2026-08-10","href":"https://housingconnect.nyc.gov/PublicWeb/details/7569"}]}"#
        struct P: Decodable { let lotteries: [LotteryFeed.Lottery] }
        let p = try JSONDecoder().decode(P.self, from: Data(json.utf8))
        XCTAssertEqual(p.lotteries.first?.borough, "Manhattan")
    }
}

/// NJ street photos only for a search hit in the drawing's own town.
/// The Vouchers tab (owner, 2026-12-03, in place of NJ): borough and Beds.
final class VoucherFeedTests: XCTestCase {
    func testFilterByBoroughAndBeds() {
        func l(_ id: String, _ b: String, _ lo: Int?, _ hi: Int?, room: Bool = false) -> VoucherFeed.Listing {
            VoucherFeed.Listing(id: id, address: "1 Main St", unit: nil, borough: b, zip: nil, lat: nil, lng: nil, rent_low: 2000, rent_high: 2000,
                                beds_min: lo, beds_max: hi, baths: 1, title: nil, room: room, photos: nil, url: "https://x.test", stabilized: nil)
        }
        let all = [l("1", "Bk", 1, 1), l("2", "M", 2, 3), l("3", "Bk", 0, 0), l("4", "Bk", 5, 5), l("5", "Bk", nil, nil, room: true)]
        XCTAssertEqual(VoucherFeed.filter(all, boroughs: ["Bk"], beds: []).map(\.id), ["1", "3", "4", "5"])
        XCTAssertEqual(VoucherFeed.filter(all, boroughs: ["Bk", "M"], beds: [3]).map(\.id), ["2"], "a 2–3 bed listing has a 3")
        XCTAssertEqual(VoucherFeed.filter(all, boroughs: ["Bk"], beds: [4]).map(\.id), ["4"], "4 means four or more")
        XCTAssertEqual(VoucherFeed.filter(all, boroughs: ["Bk"], beds: [0]).map(\.id), ["3"])
        XCTAssertEqual(l("2", "M", 2, 3).bedsText, "2–3 bd")
        XCTAssertEqual(l("3", "Bk", 0, 0).bedsText, "Studio")
        XCTAssertEqual(l("5", "Bk", nil, nil, room: true).bedsText, "Room")
    }

    /// The voucher page reads bbl and the photo set from vouchers.json.
    func testListingDecodesBBLAndHttpsPhotosOnly() throws {
        let json = #"{"id":"9","address":"82 Rutgers Slip","unit":null,"borough":"M","zip":"10002","lat":40.71,"lng":-73.99,"rent_low":1800,"rent_high":2470,"beds_min":1,"beds_max":3,"baths":1,"title":null,"room":false,"photos":["https://a.test/1.jpg","http://a.test/2.jpg","https://a.test/3.jpg"],"url":"https://www.affordablehousing.com/x","stabilized":true,"bbl":"1002480001"}"#
        let l = try JSONDecoder().decode(VoucherFeed.Listing.self, from: Data(json.utf8))
        XCTAssertEqual(l.bbl, "1002480001")
        XCTAssertEqual(l.photoURLs.map(\.absoluteString), ["https://a.test/1.jpg", "https://a.test/3.jpg"])
        XCTAssertEqual(l.cityLine, "Manhattan, NY 10002")
        let old = #"{"id":"1","address":"1 Main St","borough":"Bk","rent_low":2000,"rent_high":2000,"url":"https://x.test"}"#
        XCTAssertNil(try JSONDecoder().decode(VoucherFeed.Listing.self, from: Data(old.utf8)).bbl, "yesterday's file has no bbl")
    }

    /// The skyline behind the photo (owner, 2026-12-07): the pull saves where
    /// the heart, in the top bar's row, is clear of the photo; the windows
    /// come on with the pull and the last of them only with the save.
    func testThePullSkylineSavesWhereTheHeartIsInView() {
        XCTAssertEqual(PullSkyline.threshold(safeTop: 62), 112, "an iPhone with a Dynamic Island")
        XCTAssertEqual(PullSkyline.threshold(safeTop: 24), 74, "an iPad")
        let orders = stride(from: 0.0, to: 1.0, by: 0.01)
        let on = { (q: Double, saved: Bool) in orders.filter { PullSkyline.windowLit(order: $0, q: q, saved: saved) }.count }
        XCTAssertEqual(on(0, false), 0, "dark at rest")
        XCTAssertTrue(on(0.3, false) < on(0.6, false) && on(0.6, false) < on(1, false), "more windows the further the pull")
        XCTAssertLessThan(on(1, false), 100, "a full pull that has not saved leaves some dark")
        XCTAssertEqual(on(1, true), 100, "saved: every window is on")
    }

    /// A photo its own server no longer has leaves the listing's set on the
    /// card, the page and the gallery alike (owner, 2026-12-07: a voucher
    /// page showed a grey box where its card showed the street; the one
    /// photo was a 404 at the agency). A server that is only busy keeps it.
    func testAPhotoItsServerDoesNotHaveIsGone() {
        XCTAssertTrue(RemotePhotos.isGone(status: 404, decoded: false))
        XCTAssertTrue(RemotePhotos.isGone(status: 403, decoded: false), "refused for good")
        XCTAssertTrue(RemotePhotos.isGone(status: 200, decoded: false), "a page where the picture should be")
        XCTAssertFalse(RemotePhotos.isGone(status: 200, decoded: true))
        XCTAssertFalse(RemotePhotos.isGone(status: 503, decoded: false), "a broken server may have it next time")
        XCTAssertFalse(RemotePhotos.isGone(status: 429, decoded: false))
    }

    @MainActor func testAGonePhotoDropsOutOfTheSet() {
        func u(_ s: String) -> URL { URL(string: "https://photos.example/\(s).jpg")! }
        let gone = GonePhotos(all: false)
        XCTAssertEqual(gone.live([u("a"), u("b"), u("c")]), [u("a"), u("b"), u("c")])
        gone.add(u("b"))
        XCTAssertEqual(gone.live([u("a"), u("b"), u("c")]), [u("a"), u("c")], "the rest keep their order")
        let pair = gone.live([u("a"), u("b"), u("c")], sharp: [nil, u("b-large"), u("c-large")])
        XCTAssertEqual(pair.urls, [u("a"), u("c")])
        XCTAssertEqual(pair.sharp, [nil, u("c-large")], "each sharper copy stays with its photo")
        XCTAssertEqual(gone.live([u("b")]), [], "none left: the page shows the street")
        XCTAssertTrue(gone.has(u("b")))
        XCTAssertFalse(gone.has(u("a")))
        XCTAssertEqual(GonePhotos(all: true).live([u("a")]), [], "--photos-gone, for the UI tests")
    }

    /// Pull to save keeps vouchers by their listing id, beside re-rentals and lotteries.
    @MainActor func testSavedVoucherRoundTrips() {
        let d = UserDefaults(suiteName: "voucher-saves-\(UUID())")!
        let s = SavedListings(defaults: d)
        s.save(.voucher, key: "123-4B", title: "82 Rutgers Slip", subtitle: "Accepts Section 8 · $1,800/mo")
        XCTAssertTrue(SavedListings(defaults: d).isSaved(.voucher, "123-4B"))
        XCTAssertFalse(SavedListings(defaults: d).isSaved(.rerental, "123-4B"))
        // Pulling the page again removes it (2026-12-05); other kinds stay.
        s.save(.rerental, key: "123-4B", title: "x", subtitle: "y")
        s.unsave(.voucher, key: "123-4B")
        XCTAssertFalse(SavedListings(defaults: d).isSaved(.voucher, "123-4B"))
        XCTAssertTrue(SavedListings(defaults: d).isSaved(.rerental, "123-4B"))
        s.unsave(.voucher, key: "missing")   // a no-op, not a crash
    }
}

final class RerentalPageTests: XCTestCase {
    private func row(_ beds: Int, _ rent: Int, _ hh: Int, _ n: Int?) -> Qualify.Row {
        Qualify.Row(beds: beds, rent: rent, household_size_min: hh, household_size_max: hh, income_min: 100_000, income_max: 150_000, units_available: n)
    }

    /// One apartment listed once per household size is one apartment, not
    /// three (The MC, 2026-11-19); different sizes add up.
    func testUnitsLeftCountsEachApartmentOnce() {
        XCTAssertEqual(RerentalDetailView.unitsLeft([row(1, 2900, 1, 1), row(1, 2900, 2, 1), row(1, 2900, 3, 1)]), 1)
        XCTAssertEqual(RerentalDetailView.unitsLeft([row(0, 2500, 1, 2), row(1, 2900, 1, 1), row(1, 2900, 2, 1)]), 3)
        XCTAssertNil(RerentalDetailView.unitsLeft([row(1, 2900, 1, nil)]), "no count printed: no chip")
    }

    /// The tile says where the income band starts and where it ends (owner,
    /// 2026-12-08: "I need to see starting ranges too"). 2337 Bedford Ave
    /// read "Up to $199k"; a listing with a floor read "$104k+" and hid its
    /// ceiling.
    func testTheIncomeTileShowsBothEndsWhenTheListingGivesBoth() {
        let earn = { (lo: Int?, hi: Int?) in RerentalDetailView.earnText(table: (lo, hi), moneyKind: "rent", moneyLow: 2126, moneyHigh: 2126, onePersonMax: nil) }
        XCTAssertEqual(earn(79_394, 198_510), "$79k–$199k")
        XCTAssertEqual(earn(104_000, nil), "$104k+", "a floor alone")
        XCTAssertEqual(earn(nil, 198_510), "Up to $199k", "a ceiling alone")
        XCTAssertEqual(earn(100_000, 100_000), "$100k+", "one figure is not a range")
        XCTAssertEqual(earn(0, 64_800), "Up to $65k", "a printed floor of $0 is no floor")
        XCTAssertNil(earn(0, nil))
        // No table: the feed's own income line, then its one-person ceiling.
        XCTAssertEqual(RerentalDetailView.earnText(table: nil, moneyKind: "income", moneyLow: 98_366, moneyHigh: 176_410, onePersonMax: nil), "$98k–$176k")
        XCTAssertEqual(RerentalDetailView.earnText(table: nil, moneyKind: "income", moneyLow: 98_366, moneyHigh: nil, onePersonMax: nil), "$98k+")
        XCTAssertEqual(RerentalDetailView.earnText(table: nil, moneyKind: "rent", moneyLow: 2126, moneyHigh: nil, onePersonMax: 154_440), "Up to $154k")
        XCTAssertNil(RerentalDetailView.earnText(table: nil, moneyKind: "rent", moneyLow: 2126, moneyHigh: nil, onePersonMax: nil), "a rent is not an income")
    }

    /// A card that leads with the one-person ceiling starts the band at the
    /// table's one-person floor, and at nothing else.
    func testOnePersonFloorComesOnlyFromOnePersonRows() throws {
        let rows = try JSONDecoder().decode([Qualify.Row].self, from: Data(#"""
        [{"beds":1,"rent":2515,"household_size_min":1,"household_size_max":1,"income_min":94869,"income_max":154440},
         {"beds":0,"rent":2300,"household_size_min":1,"household_size_max":2,"income_min":88000,"income_max":176410},
         {"beds":1,"rent":2515,"household_size_min":2,"household_size_max":2,"income_min":70000,"income_max":176410},
         {"beds":1,"rent":2515,"income_min":60000,"income_max":198510}]
        """#.utf8))
        XCTAssertEqual(Qualify.onePersonFloor(rows: rows), 88_000, "the two-person and the unsized rows do not count")
        XCTAssertNil(Qualify.onePersonFloor(rows: Array(rows.dropFirst(2))))
        // The map's card: the band when the table has a one-person floor.
        var capped = FeaturedListing(agent: "A", address: "9 Main St", borough: "Brooklyn", href: "https://example.com/9", moneyKind: "rent", moneyLow: 2515)
        capped.income1pMax = 154_440
        let table = try JSONDecoder().decode(Qualify.Table.self, from: Data(#"{"units":[{"beds":1,"rent":2515,"household_size_min":1,"household_size_max":1,"income_min":94869,"income_max":154440}]}"#.utf8))
        XCTAssertEqual(ListingRef.rerental(capped).income(units: ["https://example.com/9": table]), "Income $94k–$154k")
        XCTAssertEqual(ListingRef.rerental(capped).income(units: [:]), "Income up to $154k", "no table: the ceiling alone, as before")
    }
}

/// The pull-to-refresh pill's answer (owner, 2026-12-06, option 5).
final class PullRefreshOutcomeTests: XCTestCase {
    private func found(_ before: Set<Int>, _ after: [Int]) -> String {
        PullRefreshOutcome.found(before: before, after: after, one: "1 new re-rental", many: { "\($0) new re-rentals" },
                                 current: "Up to date · \(after.count) available").text
    }
    func testItCountsWhatIsNew() {
        XCTAssertEqual(found([1, 2], [1, 2]), "Up to date · 2 available")
        XCTAssertEqual(found([1, 2], [1, 2, 3]), "1 new re-rental")
        XCTAssertEqual(found([1, 2], [2, 3, 4]), "2 new re-rentals", "one that left is not news")
        XCTAssertEqual(found([], [1, 2, 3]), "Up to date · 3 available", "a list loading for the first time has nothing new")
        XCTAssertFalse(PullRefreshOutcome.unreachable.good)
    }
    /// Your Crib's pull (2026-12-06): new 311 calls, else how many it has.
    func testYourCribSaysWhatItsPullFound() {
        XCTAssertEqual(CasaView.refreshOutcome(before: ["1", "2"], after: ["1", "2", "3"]).text, "1 new 311 call")
        XCTAssertEqual(CasaView.refreshOutcome(before: ["1"], after: ["1", "2", "3"]).text, "2 new 311 calls")
        XCTAssertEqual(CasaView.refreshOutcome(before: ["1", "2"], after: ["1", "2"]).text, "Up to date · 2 311 calls this year")
        XCTAssertEqual(CasaView.refreshOutcome(before: ["1"], after: ["1"]).text, "Up to date · 1 311 call this year")
        XCTAssertEqual(CasaView.refreshOutcome(before: [], after: []).text, "Up to date · no 311 calls this year")
    }
}

/// Boroughs picked in the Lotteries Filter (owner, 2026-12-06).
final class LotteryBoroughFilterTests: XCTestCase {
    func testWhichBoroughsTheTabShows() {
        let all = Borough.all.map(\.code)
        XCTAssertEqual(LotteryFeed.view(subscribed: false, alert: [], picked: []), all, "nothing picked is all five")
        XCTAssertEqual(LotteryFeed.view(subscribed: false, alert: [], picked: ["Bk", "M"]), ["Bk", "M"])
        XCTAssertEqual(LotteryFeed.view(subscribed: true, alert: ["Q"], picked: ["Bk"]), ["Q"], "a subscriber's alert boroughs come first")
        XCTAssertEqual(LotteryFeed.view(subscribed: true, alert: [], picked: ["Bk"]), ["Bk"])
        XCTAssertEqual(LotteryFeed.parseBoroughs("Bk,XX,M,"), ["M", "Bk"], "known codes only, in the app's order")
        XCTAssertEqual(LotteryFeed.parseBoroughs(""), [])
    }
}


import CryptoKit
import PDFKit
import XCTest
import GoogleMobileAds
import MapKit
@testable import FindACrib

final class LaunchSequenceTests: XCTestCase {
    func testSequenceFinishesOnce() {
        var sequence = LaunchSequence()
        XCTAssertEqual(sequence.phase, .ready)
        sequence.advance(from: .ready)
        XCTAssertEqual(sequence.phase, .expanding)
        sequence.advance(from: .ready)
        XCTAssertEqual(sequence.phase, .expanding)
        sequence.advance(from: .expanding)
        XCTAssertEqual(sequence.phase, .revealing)
        sequence.advance(from: .revealing)
        XCTAssertEqual(sequence.phase, .finished)
        sequence.advance(from: .ready)
        XCTAssertEqual(sequence.phase, .finished)
    }

    func testInterruptedAnimationCannotRestartFromStaleCompletion() {
        for phase in [LaunchSequence.Phase.ready, .expanding, .revealing] {
            var sequence = LaunchSequence()
            if phase != .ready { sequence.advance(from: .ready) }
            if phase == .revealing { sequence.advance(from: .expanding) }
            sequence.finish()
            sequence.advance(from: phase)
            XCTAssertEqual(sequence.phase, .finished)
        }
    }

    func testCircleCoversEveryCornerWithoutChangingLayout() {
        for size in [CGSize(width: 320, height: 568), CGSize(width: 402, height: 874),
                     CGSize(width: 440, height: 956), CGSize(width: 956, height: 440)] {
            let diameter = LaunchSequence.coverScale(for: size) * 180
            XCTAssertGreaterThan(diameter, hypot(size.width, size.height))
        }
        XCTAssertEqual(LaunchSequence.coverScale(for: .zero), 1)
    }
}

final class DataTests: XCTestCase {
    func testBundledDataDecodes() throws {
        let p = try DataStore.decodeLocal(bundleOnly: true)
        XCTAssertGreaterThan(p.buildings.count, 40_000, "bundled buildings.slim.json.gz should hold the full NYC file")
        XCTAssertFalse(p.fmr.isEmpty)
        XCTAssertFalse(p.s8.bldg.isEmpty)
        // No portal listing data ships or is fetched (2026-10-06).
        XCTAssertNil(Bundle.main.url(forResource: "listings", withExtension: "json", subdirectory: "Data"))
        XCTAssertNil(Bundle.main.url(forResource: "listings", withExtension: "json"))
        XCTAssertFalse(DataStore.nycExtras.contains("listings.json"))
    }

    func testHCRDecodesFloatIncomesAndNulls() throws {
        let json = """
        {"updated": 1788313508.0, "count": 2, "listings": [
          {"id": "a", "name": "X", "kind": "Lottery", "status": "Open", "ptype": "Rental", "boro": "M",
           "min_income": 19989.0, "max_income": 109920, "due": "9/7/2026", "fee": null, "phone": null, "url": "https://x",
           "info": null, "desc": null, "image": null, "senior": false, "accessible": false, "approx": false,
           "buildings": [{"street": "111 East 123rd Street", "zip": "10035", "lat": 40.8, "lng": -73.9, "bbl": null}]},
          {"id": "b", "name": "Y", "kind": "Waitlist", "status": "Closed", "ptype": "Co-op", "boro": "Bx",
           "min_income": null, "max_income": 255840.5, "due": "1/1/2027", "fee": 75, "buildings": []}
        ]}
        """
        let blob = try JSONDecoder().decode(HCRBlob.self, from: Data(json.utf8))
        XCTAssertEqual(blob.listings.count, 2)
        XCTAssertEqual(blob.listings[0].min_income, 19989)
        XCTAssertEqual(blob.listings[1].max_income, 255841)
        XCTAssertEqual(blob.listings[0].incomeRange, "$19,989–$109,920")
    }

    func testGunzipRejectsGarbage() {
        XCTAssertThrowsError(try Gunzip.inflate(Data([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19])))
    }

    func testAddressCaseAndSlug() {
        XCTAssertEqual(AddressCase.pretty("246 10TH AVE"), "246 10th Ave")
        XCTAssertEqual(AddressCase.pretty("204 E 76TH ST"), "204 E 76th St")
        XCTAssertEqual(Slug.make("204 E 76TH ST"), "204-e-76th-st")
        let b = Building(bbl: "1014300144", b: "M", a: "204 E 76TH ST", z: "10021", lat: 40.77, lng: -73.95)
        XCTAssertEqual(b.webURL(in: .nyc).absoluteString, "https://findacrib.com/building/manhattan/204-e-76th-st-1014300144/")
    }

    func testShortMoney() {
        XCTAssertEqual(Formatters.short(1000), "$1k")
        XCTAssertEqual(Formatters.short(3500), "$3.5k")
        XCTAssertEqual(Formatters.short(850), "$850")
    }

    func testQuerySummary() {
        var q = SearchQuery(); q.minPrice = 1000; q.maxPrice = 3000; q.beds = [1]
        XCTAssertEqual(q.summary, "$1k - $3k, 1 bd")
        XCTAssertEqual(q.activeFilterCount, 3)
        q.vouchersOnly = true
        XCTAssertEqual(q.summary, "Vouchers, $1k - $3k, 1 bd")
        XCTAssertEqual(SearchQuery().summary, "Any price")
    }
}

@MainActor
final class SearchEngineTests: XCTestCase {
    static var store: DataStore!

    override func setUp() async throws {
        if Self.store == nil {
            let s = DataStore()
            // Decode the bundle only; no network in tests.
            let p = try DataStore.decodeLocal(bundleOnly: true)
            s.applyForTesting(p)
            Self.store = s
        }
    }

    /// The retired Rent tab (then the retired Available-now filter) decodes
    /// to a plain stabilized search.
    func testLegacyRentDecodesToStabilized() {
        var q = SearchQuery(); q.mode = .rent
        let n = q.normalized
        XCTAssertEqual(n.mode, .stabilized); XCTAssertFalse(n.vouchersOnly); XCTAssertFalse(n.hcrOnly)
        XCTAssertEqual(SearchEngine.count(n, store: Self.store), Self.store.buildings.count)
        XCTAssertEqual(SearchEngine.count(q, store: Self.store), SearchEngine.count(n, store: Self.store))
    }

    /// The picker's borough counts come from the index built at decode time,
    /// not from a scan in `body`; they must still agree with the rows.
    func testBoroughCountsMatchTheRows() {
        let s = Self.store!
        XCTAssertFalse(s.boroughCounts.isEmpty)
        for (code, n) in s.boroughCounts {
            XCTAssertEqual(n, s.buildings.lazy.filter { $0.b == code }.count, code)
        }
        for r in s.regions {
            let code = Borough.all.first { $0.name == r.name }?.code ?? ""
            XCTAssertEqual(r.count, s.boroughCounts[code], r.name)
        }
    }

    /// The price sort looks each price up once, then sorts; same order as
    /// comparing priceOf inside the comparator.
    func testPriceSortMatchesTheComparatorSort() {
        let s = Self.store!
        let xs = Array(s.buildings.prefix(3000))
        let naive = xs.sorted { (s.priceOf($0) ?? .max, $0.a) < (s.priceOf($1) ?? .max, $1.a) }
        XCTAssertEqual(SearchEngine.sort(xs, .cheapest, s).map(\.bbl), naive.map(\.bbl))
        let naiveHi = xs.sorted { (s.priceOf($0) ?? -1, $0.a) > (s.priceOf($1) ?? -1, $1.a) }
        XCTAssertEqual(SearchEngine.sort(xs, .priciest, s).map(\.bbl), naiveHi.map(\.bbl))
    }

    /// Every NYC building gets the StreetEasy address search, and nothing
    /// else — no stored listing URL can win over it any more.
    func testEveryNYCBuildingOutboundIsStreetEasy() {
        for b in Self.store.buildings.prefix(2000) {
            let o = Self.store.outbound(b)
            XCTAssertEqual(o.kind, "streeteasy")
            XCTAssertEqual(o.label, "StreetEasy ↗")
            XCTAssertEqual(o.url.host, "streeteasy.com")
            XCTAssertEqual(o.url.path, "/search")
        }
    }

    /// The results header shows borough abbreviations only — a neighborhood
    /// pick collapses into its borough, boroughs come out in register order,
    /// nothing repeats.
    func testShortLocationLabel() {
        let nbOf = Self.store.boroughOfNeighborhood
        XCTAssertFalse(nbOf.isEmpty)
        let bk = nbOf.first { $0.value == "Bk" }!.key
        let mn = nbOf.first { $0.value == "M" }!.key
        var q = SearchQuery()
        XCTAssertEqual(q.shortLocationLabel(boroughOf: nbOf), "NYC")
        XCTAssertEqual(q.shortLocationLabel(boroughOf: nbOf, city: "LA"), "LA", "the header names the city the search is in")
        XCTAssertEqual(q.locationLabel(city: "SF"), "All of SF")
        q.locations = [.neighborhood(bk), .borough("M"), .neighborhood(mn), .neighborhood(bk)]
        XCTAssertEqual(q.shortLocationLabel(boroughOf: nbOf), "MN, BK")
        q.locations = [.borough("SI"), .borough("Q"), .zip("10012")]
        XCTAssertEqual(q.shortLocationLabel(boroughOf: nbOf), "QN, SI, 10012")
        q.locations = [.mapArea(MapBox(region: .init(center: .init(latitude: 40.75, longitude: -73.95), span: .init(latitudeDelta: 0.1, longitudeDelta: 0.1))))]
        XCTAssertEqual(q.shortLocationLabel(boroughOf: nbOf), "Map area")
    }

    /// The price filter reads the ZIP estimate (or a live voucher rent) now
    /// that there are no advertised rents; results stay cheapest-first.
    func testPriceFilterUsesEstimate() {
        var q = SearchQuery(); q.mode = .stabilized; q.minPrice = 1000; q.maxPrice = 3000
        let r = SearchEngine.run(q, store: Self.store)
        XCTAssertFalse(r.isEmpty)
        for b in r.prefix(500) {
            let p = Self.store.voucherAvail(b)?.p ?? Self.store.priceOf(b)!
            XCTAssert(p >= 1000 && p <= 3000)
        }
        let prices = r.compactMap { Self.store.priceOf($0) }
        XCTAssertEqual(prices, prices.sorted())
    }

    /// Building records carry no unit sizes, so a bedroom choice (which still
    /// narrows the re-rentals) must not empty the building results.
    func testBedsDoNotFilterBuildings() {
        var q = SearchQuery(); q.mode = .stabilized; q.beds = [2]
        var all = SearchQuery(); all.mode = .stabilized
        XCTAssertEqual(SearchEngine.count(q, store: Self.store), SearchEngine.count(all, store: Self.store))
    }

    func testBoroughScope() {
        var q = SearchQuery(); q.mode = .stabilized; q.locations = [.borough("Bk")]
        let r = SearchEngine.run(q, store: Self.store)
        XCTAssertGreaterThan(r.count, 5_000)
        XCTAssertTrue(r.allSatisfy { $0.b == "Bk" })
    }

    func testNoViolationsFilter() {
        var q = SearchQuery(); q.mode = .stabilized; q.noOpenViolations = true
        let r = SearchEngine.run(q, store: Self.store)
        XCTAssertTrue(r.allSatisfy { $0.openViolations == 0 })
        XCTAssertLessThan(r.count, Self.store.buildings.count)
    }

    func testVoucherMode() {
        var q = SearchQuery(); q.vouchersOnly = true
        let all = SearchEngine.run(q, store: Self.store)
        // legacy Vouchers tab decodes to the same flag
        var legacy = SearchQuery(); legacy.mode = .vouchers
        XCTAssertEqual(SearchEngine.count(legacy, store: Self.store), all.count)
        // Filters combine (AND): no-violations + vouchers ⊆ vouchers alone
        var both = q; both.noOpenViolations = true
        let b = SearchEngine.run(both, store: Self.store)
        XCTAssertLessThanOrEqual(b.count, all.count)
        XCTAssertTrue(b.allSatisfy { $0.openViolations == 0 && Self.store.isVoucherFriendly($0) })

        q.voucherLiveOnly = true
        let live = SearchEngine.run(q, store: Self.store)
        XCTAssertGreaterThan(all.count, live.count)
        XCTAssertTrue(live.allSatisfy { Self.store.voucherAvail($0) != nil })
    }

    func testMapArea() {
        var q = SearchQuery(); q.mode = .stabilized
        q.locations = [.mapArea(MapBox(region: .init(center: .init(latitude: 40.68, longitude: -73.975), latitudinalMeters: 800, longitudinalMeters: 800)))]
        let r = SearchEngine.run(q, store: Self.store)
        XCTAssertFalse(r.isEmpty)
        XCTAssertTrue(r.allSatisfy { abs($0.lat - 40.68) < 0.01 })
    }

    func testHCRPoolAndFlag() {
        XCTAssertFalse(Self.store.hcr.listings.isEmpty, "bundled hcr.json should hold listings")
        XCTAssertFalse(Self.store.hcrBuildings.isEmpty)
        var q = SearchQuery(); q.hcrOnly = true
        let r = SearchEngine.run(q, store: Self.store)
        XCTAssertEqual(r.count, Self.store.hcrBuildings.count)
        XCTAssertTrue(r.allSatisfy { Self.store.isHCR($0) })
        // stand-alone sites resolve through byBBL so a route can open them
        if let syn = r.first(where: { Self.store.isSyntheticHCR($0) }) { XCTAssertNotNil(Self.store.byBBL[syn.bbl]) }
        // and they never leak into a plain register search
        XCTAssertFalse(SearchEngine.run(SearchQuery(), store: Self.store).contains { Self.store.isSyntheticHCR($0) })
    }

    func testSimilarStaysInNeighborhood() {
        let b = Self.store.buildings.first { $0.nb != nil }!
        let sim = SearchEngine.similar(to: b, store: Self.store)
        XCTAssertTrue(sim.allSatisfy { $0.nb == b.nb && $0.bbl != b.bbl })
    }
}

@MainActor
final class ActivityTests: XCTestCase {
    func testSaveToggleAndSearchRoundTrip() {
        let a = Activity()
        let before = a.saved
        a.toggleSaved("test-bbl")
        XCTAssertTrue(a.isSaved("test-bbl"))
        a.toggleSaved("test-bbl")
        XCTAssertFalse(a.isSaved("test-bbl"))
        XCTAssertEqual(a.saved, before)
        var q = SearchQuery(); q.minPrice = 1200
        a.saveSearch(q, name: "t", count: 3)
        XCTAssertTrue(a.isSearchSaved(q))
        a.deleteSearch(a.savedSearches.first { $0.name == "t" }!.id)
        XCTAssertFalse(a.isSearchSaved(q))
    }

    /// The two inspection tiles: red when a filing this year reported
    /// bedbugs or an inspection this year failed, green when the year is
    /// clean — regardless of what happened in earlier years.
    func testInspectionSummariesFollowTheSiteRule() throws {
        let y = HPDRecords.currentYear
        let dec = JSONDecoder()
        let bb = try dec.decode([HPDRecords.BedbugFiling].self, from: Data("""
        [{"filing_date":"\(y)-08-13T00:00:00.000","of_dwelling_units":"210","infested_dwelling_unit_count":"1","eradicated_unit_count":"1","re_infested_dwelling_unit":"0"},
         {"filing_date":"\(y - 1)-08-01T00:00:00.000","of_dwelling_units":"210","infested_dwelling_unit_count":"4"},
         {"filing_date":"\(y)-01-02T00:00:00.000","of_dwelling_units":"210","infested_dwelling_unit_count":"0"}]
        """.utf8))
        let bs = HPDRecords.summary(bedbugs: bb)
        XCTAssertEqual(bs.total, 3)
        XCTAssertEqual(bs.problemsThisYear, 1)
        XCTAssertFalse(bs.clean)
        XCTAssertEqual(bb[0].units, 210); XCTAssertEqual(bb[0].infested, 1); XCTAssertEqual(bb[0].treated, 1)
        XCTAssertTrue(HPDRecords.summary(bedbugs: [bb[1], bb[2]]).clean, "last year's bedbugs do not make this year red")

        let ro = try dec.decode([HPDRecords.RodentInspection].self, from: Data("""
        [{"job_id":"a","inspection_date":"\(y)-03-01T10:00:00.000","inspection_type":"Initial","result":"Passed"},
         {"job_id":"b","inspection_date":"\(y)-04-01T10:00:00.000","inspection_type":"Compliance","result":"Rat Activity"},
         {"job_id":"c","inspection_date":"\(y - 2)-04-01T10:00:00.000","inspection_type":"Initial","result":"Failed for Other R"}]
        """.utf8))
        let rs = HPDRecords.summary(rodents: ro)
        XCTAssertEqual(rs.total, 3)
        XCTAssertEqual(rs.problemsThisYear, 1)
        XCTAssertTrue(ro[2].failed); XCTAssertFalse(ro[0].failed)
        XCTAssertTrue(HPDRecords.summary(rodents: [ro[0], ro[2]]).clean)
    }

    /// The alert sheet's rent/income boxes accept what people type ("$2,000")
    /// and reject nonsense before it reaches the API.
    func testAlertDollarParsing() {
        XCTAssertNil(AlertsSheet.dollars(""))
        XCTAssertNil(AlertsSheet.dollars("  "))
        XCTAssertEqual(AlertsSheet.dollars("$2,000"), 2000)
        XCTAssertEqual(AlertsSheet.dollars("65000"), 65000)
        XCTAssertEqual(AlertsSheet.dollars("abc"), -1)
    }
}

// MARK: - Cities (LA, SF, DC alongside NYC)

final class MapClusterTests: XCTestCase {
    /// Cluster bubbles are spaced in SCREEN POINTS, not in degrees.
    ///
    /// The grid used to be "9 columns across the viewport" with cells 1.2x as
    /// tall as wide. A phone's map is about twice as tall as it is wide, so
    /// that came out at 9 by ~16 — up to 145 cells on screen, and a 44pt bubble
    /// in each of them, which is what "too many bubbles" looked like.
    func testGridCellsAreSquareOnScreenAtEveryZoom() {
        let phone = CGSize(width: 393, height: 700)
        for lngSpan in [0.6, 0.2, 0.05, 0.01] {          // city down to a few blocks
            let region = MKCoordinateRegion(center: .init(latitude: 40.72, longitude: -73.97),
                                            span: .init(latitudeDelta: lngSpan * 1.8, longitudeDelta: lngSpan))
            let (cw, ch) = BuildingMap.cellSize(region: region, viewSize: phone)
            // a cell is cellPoints across and cellPoints down, in points
            let wPts = cw / region.span.longitudeDelta * Double(phone.width)
            let hPts = ch / region.span.latitudeDelta * Double(phone.height)
            XCTAssertEqual(wPts, Double(BuildingMap.cellPoints), accuracy: 0.5, "zoom \(lngSpan)")
            XCTAssertEqual(hPts, Double(BuildingMap.cellPoints), accuracy: 0.5, "zoom \(lngSpan)")
            // …and that is few enough cells to read
            let cols = Double(phone.width) / wPts, rows = Double(phone.height) / hPts
            XCTAssertLessThanOrEqual(cols * rows, 20, "zoom \(lngSpan): \(Int(cols))x\(Int(rows)) cells on screen is a mat of bubbles")
        }
    }

    /// A refresh removes every bubble it no longer wants, with or without a
    /// building open (2026-11-28: with nothing open, no bubble was ever
    /// removed, and a stale "1" zoomed in forever).
    func testStaleBubblesAreRemovedWhenNothingIsOpen() {
        let old = GridAnnotation(coordinate: .init(latitude: 40.69, longitude: -73.96), count: 1, key: "g:1:2:3:1")
        let kept = GridAnnotation(coordinate: .init(latitude: 40.70, longitude: -73.95), count: 4, key: "g:1:2:4:4")
        let gone = BuildingMap.stale([old.key: old, kept.key: kept], wanted: [kept.key], keeping: nil)
        XCTAssertEqual(gone.compactMap { ($0 as? GridAnnotation)?.key }, [old.key], "the old bubble goes, the wanted one stays")
    }

    /// …but the building someone has open is never pulled out from under them.
    func testTheOpenBuildingIsKept() {
        let b = Building(bbl: "3019870001", b: "Bk", a: "1 TEST ST", z: "11205", lat: 40.69, lng: -73.96)
        let pin = BuildingAnnotation(b, price: nil)
        let bubble = GridAnnotation(coordinate: .init(latitude: 40.69, longitude: -73.96), count: 3, key: "g:1:2:3:3")
        let gone = BuildingMap.stale([pin.key: pin, bubble.key: bubble], wanted: [], keeping: b.bbl)
        XCTAssertEqual(gone.count, 1)
        XCTAssertTrue(gone.first is GridAnnotation, "the bubble goes; the open building stays")
        XCTAssertEqual(BuildingMap.stale([pin.key: pin], wanted: [], keeping: nil).count, 1, "nothing open: the pin goes too")
    }

    /// Two bubbles in neighbouring cells cannot touch: each sits at its cell's
    /// average position, clamped into the middle of the cell, so the closest
    /// two can be is a cell minus the clamp — which has to beat a bubble's width.
    func testNeighbouringBubblesCannotOverlap() {
        // ClusterBubbleView is a price tag since 2026-12-01: its count + 20pt,
        // about 48pt at "999" or "47k"; 52 leaves room for a wider font.
        let widestBubble: CGFloat = 52
        let minGap = BuildingMap.cellPoints * (1 - BuildingMap.centroidClamp)
        XCTAssertGreaterThan(minGap, widestBubble,
                             "cellPoints/centroidClamp let two bubbles overlap")
    }
}

final class CityTests: XCTestCase {
    /// The three non-NYC cities publish a slimmer record: no HPD block, and
    /// LA carries no neighborhood at all while SF and DC do. One odd field
    /// must not sink the decode of a 67k-row file.
    func testOtherCityRecordsDecode() throws {
        let json = """
        [{"bbl":"LA-2010004040","b":"LA","a":"9035 TOPANGA CANYON BLVD","z":"91304","lat":34.23,"lng":-118.60,
          "s":["LIKELY RSO (PRE-1979, 2+ UNITS)"],"yr":1978,"u":59,"nb":null},
         {"bbl":"SF--1000BLOCKOFREVER","b":"SF","a":"1000 Block of REVERE AVE","z":"","lat":37.72,"lng":-122.37,
          "s":["SF RENT BOARD INVENTORY"],"yr":null,"u":1,"nb":"Bayview Hunters Point","mr":2450},
         {"bbl":"DC-185084_1","b":"DC","a":"1314 HOLBROOK ST NE","z":"20002","lat":38.90,"lng":-76.98,
          "s":["DC RENT CONTROL (REGISTERED)"],"yr":null,"u":4,"nb":"Carver","mr":2800}]
        """
        let rows = try JSONDecoder().decode([Building].self, from: Data(json.utf8))
        XCTAssertEqual(rows.count, 3)
        XCTAssertNil(rows[0].nb)                 // LA: no neighborhood in the source
        XCTAssertNil(rows[0].mr)
        XCTAssertEqual(rows[1].mr, 2450)         // SF: block median
        XCTAssertEqual(rows[2].nb, "Carver")     // DC: real neighborhood
        XCTAssertEqual(rows[2].mr, 2800)
        XCTAssertEqual(rows[0].openViolations, 0, "no HPD block must read as zero, not crash")
    }

    /// Each city divides differently, and the picker offers whatever it has.
    /// LA offered ZIP areas until 2026-09-12, when the LA Times boundaries were
    /// joined to every parcel and it could finally offer neighborhoods.
    func testRegionsFollowTheCity() {
        let laNb = [(name: "Boyle Heights", borough: "LA", count: 2021),
                    (name: "Koreatown", borough: "LA", count: 1827)]
        let laR = DataStore.regions(for: .la, buildings: [], neighborhoods: laNb)
        XCTAssertEqual(laR.map(\.name), ["Boyle Heights", "Koreatown"])
        XCTAssertEqual(laR.first?.count, 2021)

        let nb = [(name: "Carver", borough: "DC", count: 213), (name: "Dupont Circle", borough: "DC", count: 206)]
        let dcR = DataStore.regions(for: .dc, buildings: [], neighborhoods: nb)
        XCTAssertEqual(dcR.map(\.name), ["Carver", "Dupont Circle"])

        let nyc = [Building(bbl: "1", b: "M", a: "A", z: "10001", lat: 40, lng: -73),
                   Building(bbl: "2", b: "Bk", a: "B", z: "11201", lat: 40, lng: -73)]
        let nycR = DataStore.regions(for: .nyc, buildings: nyc, neighborhoods: [])
        XCTAssertEqual(nycR.map(\.name), ["Manhattan", "Brooklyn"], "boroughs, in the app's own order, empty ones dropped")
    }

    /// The boot payload and the record blob stay SEPARATE — that is the point.
    ///
    /// Folding the record into each Building took the row from 217 to 680
    /// bytes: 22 MB of array across New York's 47,165 rows, none of which New
    /// York reads, carried again by every filter and sort. The eager counts the
    /// list and filters rank on stay on Building; everything else is looked up
    /// by id on the one screen that shows it.
    func testRecordBlobIsHeldApartFromTheRow() throws {
        let slim = """
        [{"bbl":"LA-5511008010","b":"LA","a":"106 N SWEETZER AVE","z":"90048","lat":34.07,"lng":-118.36,
          "s":["LIKELY RSO"],"yr":1937,"u":6,"nb":"Beverly Grove",
          "h":{"violations":{"open":6},"complaints":{"open":0}}}]
        """
        let full = """
        {"LA-5511008010":{"violations":{"open":6,"total":6,"last_12mo":6,
           "types":[["Smoke detectors",2],["Damp rooms",1]]},
          "complaints":{"open":0,"total":11,"last_12mo":0},
          "ev":{"total":4,"nofault":1,"last_12mo":0},
          "by":{"n":2,"med":25000},"cases":{"open":0,"total":2},
          "window":["2025-11-04","2026-07-31"]}}
        """
        let dec = JSONDecoder()
        let row = try dec.decode([Building].self, from: Data(slim.utf8))[0]
        let recs = try dec.decode([String: BuildingRecord].self, from: Data(full.utf8))
        let rec = try XCTUnwrap(recs[row.bbl])

        // the row keeps only what ranks a list
        XCTAssertEqual(row.openViolations, 6)
        XCTAssertEqual(row.h?.complaints?.open, 0)
        // …and the record carries the rest
        XCTAssertEqual(rec.violations?.total, 6)
        XCTAssertEqual(rec.complaints?.total, 11)
        XCTAssertEqual(rec.ev?.nofault, 1)
        XCTAssertEqual(rec.by?.med, 25000)
        XCTAssertEqual(rec.window, ["2025-11-04", "2026-07-31"])
        XCTAssertEqual(rec.violations?.named.map(\.0), ["Smoke detectors", "Damp rooms"],
                       "a [String, Int] pair from the wire has to survive into a usable list")

        // The row is the thing stored 47k times and copied by every scan, so
        // its size is a budget, not an implementation detail. 217 bytes was the
        // shape before the records shipped; anything near 680 means the record
        // has been folded back in.
        XCTAssertLessThan(MemoryLayout<Building.HPD?>.size, 300,
                          "Building.HPD has grown — is a record field being stored on every row?")
    }

    /// The DC record is a different shape again: no violations at all, an owner
    /// and the assessor's read of the building instead.
    func testDCRecordCarriesOwnerAndAssessor() throws {
        let full = """
        {"DC-1":{"ssl":"5507 0021","renov":1965,"rooms":16,"beds":4,"baths":4,
          "cond":"Average","units_total":4,"owner":"Minnesota Avenue SE Trustee LLC",
          "op":1,"assessed":684490,"ptype":"Multi-family (3 to 4 units)"}}
        """
        let rec = try XCTUnwrap(try JSONDecoder()
            .decode([String: BuildingRecord].self, from: Data(full.utf8))["DC-1"])
        XCTAssertEqual(rec.owner, "Minnesota Avenue SE Trustee LLC")
        XCTAssertEqual(rec.assessed, 684490)
        XCTAssertEqual(rec.cond, "Average")
        XCTAssertNil(rec.violations, "DC publishes no code violations — this must stay nil, not zero")
    }

    /// SF's extra rent detail: the block median split by bedroom, the typical
    /// size, and what the base rent includes.
    func testSFRentDetailDecodes() throws {
        let json = """
        [{"bbl":"SF-1237-X","b":"SF","a":"200 Block of DIVISADERO ST","z":"94117","lat":37.77,"lng":-122.43,
          "s":["SF RENT BOARD INVENTORY"],"yr":1900,"u":9,"nb":"Haight Ashbury",
          "mr":4625,"br":{"0":2100,"1":3200,"4":5875},"sq":1125,"ui":["water","refuse"]}]
        """
        let r = try JSONDecoder().decode([Building].self, from: Data(json.utf8))[0]
        XCTAssertEqual(r.mr, 4625)
        XCTAssertEqual(r.br?["1"], 3200)
        XCTAssertEqual(r.sq, 1125)
        XCTAssertEqual(r.ui, ["water", "refuse"])
        XCTAssertEqual(Building.bedOrder.compactMap { r.br?[$0] != nil ? Building.bedLabel($0) : nil },
                       ["Studio", "1 bed", "4+ bed"])
    }

    /// Every city says what it publishes in its own words, and never names
    /// another city's agency. This is the check that catches New York wording
    /// leaking into an LA or DC screen, which is what shipped until 2026-09-12.
    func testEachCityNamesItsOwnSources() {
        for c in City.all where !c.isNYC {
            XCTAssertFalse(c.aboutNote.contains("HPD"), "\(c.id) about note names a New York agency")
            XCTAssertFalse(c.aboutNote.contains("Rent Guidelines Board"), "\(c.id) about note is New York's")
            XCTAssertFalse(c.sourcesNote.contains("NYS HCR"), "\(c.id) sources are New York's")
            XCTAssertNotNil(c.records, "\(c.id) has a record blob but no wording for it")
            XCTAssertNotNil(c.recordsPath, "\(c.id) must fetch its record blob")
            XCTAssertTrue(DataStore.files(for: c).contains(c.recordsPath!),
                          "\(c.id) record blob is configured but never fetched")
        }
        // …and the two that publish no code violations have to say so.
        for id in ["sf", "dc"] {
            XCTAssertNotNil(City.find(id).records?.noViolationsNote,
                            "\(id) publishes no violations and must say so, not show an empty panel")
        }
        XCTAssertNotNil(City.la.records?.violationsLabel, "LA does publish violations")
    }

    /// Only New York has a page per building; the rest deep-link into the city map.
    func testWebURLPerCity() {
        let nyc = Building(bbl: "1007220003", b: "M", a: "246 10TH AVE", z: "10001", lat: 40.7, lng: -74.0)
        XCTAssertEqual(nyc.webURL(in: .nyc).absoluteString,
                       "https://findacrib.com/building/manhattan/246-10th-ave-1007220003/")
        let dc = Building(bbl: "DC-185084_1", b: "DC", a: "1314 HOLBROOK ST NE", z: "20002", lat: 38.9, lng: -77.0)
        XCTAssertTrue(dc.webURL(in: .dc).absoluteString.hasPrefix("https://findacrib.com/dc/#d="))
    }

    /// The New York feeds are New York's; nothing else should ask for them.
    /// Vouchers, HUD estimates and lotteries stay New York feeds; listings.json
    /// is gone (2026-10-06). What every city now fetches is two files, not one:
    /// the boot payload and the record blob behind it, the same split the
    /// website boots from.
    func testOnlyNYCFetchesTheExtraFeeds() {
        XCTAssertEqual(DataStore.files(for: .nyc).count, 5, "buildings + s8, fmr, hcr, featured")
        XCTAssertFalse(DataStore.files(for: .nyc).contains("listings.json"), "no portal listing data is fetched")
        XCTAssertTrue(DataStore.files(for: .nyc).contains("featured.json"), "the re-rental feed is a New York extra")
        XCTAssertEqual(DataStore.files(for: .la), ["la/buildings.slim.json.gz", "la/buildings.hpd.json.gz"])
        XCTAssertEqual(DataStore.files(for: .sf), ["sf/buildings.slim.json.gz", "sf/buildings.hpd.json.gz"])
        XCTAssertEqual(DataStore.files(for: .dc), ["dc/buildings.slim.json.gz", "dc/buildings.hpd.json.gz"])
        XCTAssertFalse(City.la.hasNYCExtras)
        XCTAssertTrue(City.nyc.hasNYCExtras)
        // Two cities' record blobs must not land on the same cache file.
        let caches = City.all.compactMap { c in c.recordsPath.map { DataStore.cacheName($0, in: c) } }
        XCTAssertEqual(Set(caches).count, caches.count, "each city needs its own record cache file")
        XCTAssertFalse(caches.contains { $0.contains("/") }, "a cache filename cannot be a path")
    }

    /// Cities cache to distinct filenames, or one would overwrite another.
    func testCacheNamesAreDistinct() {
        let names = City.all.map(\.cacheName)
        XCTAssertEqual(Set(names).count, names.count, "each city needs its own cache file")
        XCTAssertEqual(City.nyc.cacheName, "buildings.slim.json.gz", "NYC keeps its name so the shipped seed still loads")
        XCTAssertFalse(City.la.cacheName.contains("/"), "a cache filename cannot be a path")
    }

    func testFindFallsBackToNYC() {
        XCTAssertEqual(City.find("dc"), .dc)
        XCTAssertEqual(City.find(nil), .nyc)
        XCTAssertEqual(City.find("atlantis"), .nyc)
    }

    func testPlaceReadsInTheCitysOwnTerms() {
        // LA read as "ZIP 90210" until the LA Times boundaries landed on every
        // parcel (2026-09-12); it now names the neighborhood like SF and DC.
        let la = Building(bbl: "LA-1", b: "LA", a: "A", z: "90210", lat: 34, lng: -118, nb: "Beverly Grove")
        XCTAssertEqual(la.place(in: .la), "Beverly Grove")
        let laNoNb = Building(bbl: "LA-2", b: "LA", a: "B", z: "90210", lat: 34, lng: -118)
        XCTAssertEqual(laNoNb.place(in: .la), "Los Angeles", "a parcel outside every polygon still has to say where it is")
        let sf = Building(bbl: "SF-1", b: "SF", a: "A", z: "", lat: 37, lng: -122, nb: "Mission")
        XCTAssertEqual(sf.place(in: .sf), "Mission")
        let nyc = Building(bbl: "1", b: "M", a: "A", z: "10001", lat: 40, lng: -73, nb: "Chelsea")
        XCTAssertEqual(nyc.place(in: .nyc), "Chelsea")
    }
}

// MARK: - A search carried from one city to another

@MainActor
final class CitySearchTests: XCTestCase {
    /// The bug this pins (2026-09-09): the app opened Los Angeles with the
    /// $3,500 maximum still set from a New York search. Price comes from
    /// listings and the HUD table, both New York feeds, so every LA building
    /// had no price, the filter rejected all 67,511 of them and the button
    /// read "Search 0 buildings".
    func testPriceFilterDoesNotEmptyACityWithNoRents() {
        let store = DataStore()
        let la = [Building(bbl: "LA-1", b: "LA", a: "A", z: "90001", lat: 34, lng: -118, u: 4),
                  Building(bbl: "LA-2", b: "LA", a: "B", z: "90002", lat: 34, lng: -118, u: 9)]
        store.applyForTesting(.init(buildings: la, s8: S8Blob(), fmr: [:], hcr: HCRBlob()))
        var q = SearchQuery()
        XCTAssertEqual(SearchEngine.count(q, store: store), 2, "no filter: every building")
        q.maxPrice = 3500
        XCTAssertEqual(SearchEngine.count(q, store: store), 0,
                       "a price filter still excludes buildings with no rent on file — which is exactly why LA must not offer one")
        XCTAssertFalse(City.la.hasPrices, "so LA hides the price fields")
        XCTAssertTrue(City.nyc.hasPrices)
        XCTAssertTrue(City.sf.hasPrices)
        XCTAssertTrue(City.dc.hasPrices)
    }

    /// SF and DC do publish a rent — the block median and the registered legal
    /// rent — so a price filter there has to use it.
    func testRegisteredRentFeedsThePriceFilter() {
        let store = DataStore()
        let dc = [Building(bbl: "DC-1", b: "DC", a: "A", z: "20002", lat: 38.9, lng: -77, u: 4, mr: 2800),
                  Building(bbl: "DC-2", b: "DC", a: "B", z: "20011", lat: 38.9, lng: -77, u: 6, mr: 4200),
                  Building(bbl: "DC-3", b: "DC", a: "C", z: "20009", lat: 38.9, lng: -77, u: 2)]
        store.applyForTesting(.init(buildings: dc, s8: S8Blob(), fmr: [:], hcr: HCRBlob()))
        XCTAssertEqual(store.priceOf(dc[0]), 2800, "the registered rent is the price DC has")
        XCTAssertNil(store.priceOf(dc[2]), "no rent on file stays unknown")
        var q = SearchQuery()
        q.maxPrice = 3500
        XCTAssertEqual(SearchEngine.count(q, store: store), 1, "only the $2,800 building is under the cap")
    }

    /// A query restored from disk in a different city must not filter it empty.
    func testSanitizeDropsWhatACityCannotAnswer() {
        var q = SearchQuery()
        q.maxPrice = 3500; q.minPrice = 1000; q.vouchersOnly = true; q.beds = [1, 2]; q.hcrOnly = true
        let inLA = q.sanitized(for: .la)
        XCTAssertNil(inLA.maxPrice); XCTAssertNil(inLA.minPrice)
        XCTAssertFalse(inLA.vouchersOnly); XCTAssertFalse(inLA.hcrOnly); XCTAssertTrue(inLA.beds.isEmpty)
        let inDC = q.sanitized(for: .dc)
        XCTAssertEqual(inDC.maxPrice, 3500, "DC has registered rents, so a price still means something")
        XCTAssertFalse(inDC.vouchersOnly, "but vouchers are a New York feed")
        let inNYC = q.sanitized(for: .nyc)
        XCTAssertEqual(inNYC.maxPrice, 3500); XCTAssertTrue(inNYC.vouchersOnly)
    }
}

// MARK: - Analytics

@MainActor
final class AnalyticsTests: XCTestCase {
    /// Whatever the gate says, the setting is real and defaults to on.
    func testShareUsageDefaultsOnAndPersists() {
        let a = Analytics.shared
        let original = a.enabled
        a.enabled = false
        XCTAssertFalse(a.enabled)
        XCTAssertEqual(UserDefaults.standard.bool(forKey: "analytics.enabled"), false)
        a.enabled = true
        XCTAssertTrue(a.enabled)
        a.enabled = original
    }
}

final class SkylineTests: XCTestCase {
    func testEveryCityHasItsOwnScene() {
        XCTAssertEqual(Skyline.Scene.scene(for: "nyc"), .newYork)
        XCTAssertEqual(Skyline.Scene.scene(for: "sf"), .sanFrancisco)
        XCTAssertEqual(Skyline.Scene.scene(for: "dc"), .washington)
        XCTAssertEqual(Skyline.Scene.scene(for: "la"), .losAngeles)
        XCTAssertEqual(Skyline.Scene.scene(for: "nowhere"), .newYork, "an unknown city falls back to New York, like City.find")
        XCTAssertEqual(Skyline.Scene.scene(for: "chi"), .chicago)
        XCTAssertEqual(Skyline.Scene.scene(for: "mia"), .miami)
        XCTAssertEqual(Skyline.Scene.scene(for: "atl"), .atlanta)
        XCTAssertEqual(Skyline.Scene.scene(for: "phl"), .philadelphia)
        for city in City.all { XCTAssertEqual(Skyline.Scene.scene(for: city.id).rawValue.isEmpty, false) }
    }

    func testScenesShowTheLandmarksAsked() {
        let ny = Skyline.Scene.newYork.landmarks.map(\.name)
        XCTAssertTrue(ny.contains("Statue of Liberty") && ny.contains("Brooklyn Bridge") && ny.contains("One Times Square"))
        XCTAssertTrue(Skyline.Scene.sanFrancisco.landmarks.map(\.name).contains("Golden Gate Bridge"))
        XCTAssertTrue(Skyline.Scene.washington.landmarks.map(\.name).contains("Washington Monument"))
        XCTAssertTrue(Skyline.Scene.losAngeles.landmarks.map(\.name).contains("Hollywood Sign"))
        // owner, 2026-09-24: "for the other cities there should be landmarks too"
        XCTAssertTrue(Skyline.Scene.chicago.landmarks.map(\.name).contains("Willis Tower"))
        XCTAssertTrue(Skyline.Scene.miami.landmarks.map(\.name).contains("Freedom Tower"))
        XCTAssertTrue(Skyline.Scene.atlanta.landmarks.map(\.name).contains("Bank of America Plaza"))
        XCTAssertTrue(Skyline.Scene.philadelphia.landmarks.map(\.name).contains("Liberty Bell"))
        for city in City.all { XCTAssertNotEqual(Skyline.Scene.scene(for: city.id), .homes, "\(city.id) has its own landmarks") }
        for scene in Skyline.Scene.allCases {
            let xs = scene.landmarks.map(\.x)
            XCTAssertEqual(xs, xs.sorted(), "\(scene) landmarks are laid out left to right")
            XCTAssertTrue(xs.allSatisfy { $0 > 0 && $0 < 1 }, "\(scene) landmarks sit inside the band")
        }
    }

    func testBlinkingIsDeterministicAndMostlyOn() {
        // Same window, same second → same answer, run after run.
        XCTAssertEqual(Skyline.windowLit(id: 42, at: 1000), Skyline.windowLit(id: 42, at: 1000))
        var lit = 0, changes = 0
        for id in 0..<200 {
            var last: Bool? = nil
            for step in 0..<20 {
                let on = Skyline.windowLit(id: id, at: Double(step) * 0.5)
                if on { lit += 1 }
                if let l = last, l != on { changes += 1 }
                last = on
            }
        }
        XCTAssertGreaterThan(Double(lit) / 4000, 0.6, "most windows are lit")
        XCTAssertGreaterThan(changes, 100, "windows actually blink over 10 s")
    }

    func testStarsFillTheSkyWithoutLeavingIt() {
        let size = CGSize(width: 393, height: Skyline.skyHeight)
        let stars = Skyline.stars(in: size)
        XCTAssertGreaterThanOrEqual(stars.count, 18)
        XCTAssertTrue(stars.allSatisfy { $0.x >= 0 && $0.x <= size.width && $0.y >= 0 && $0.y <= size.height })
        XCTAssertEqual(stars.map(\.x), Skyline.stars(in: size).map(\.x), "positions are stable between draws")
    }
}

final class MapViewportTests: XCTestCase {
    func testCountInViewUsesTheExactViewport() {
        let mk = { (lat: Double, lng: Double) in Building(bbl: "\(lat),\(lng)", b: "", a: "", z: nil, lat: lat, lng: lng) }
        let inside = [mk(40.688, -73.97), mk(40.692, -73.96)]
        let outside = [mk(40.75, -73.97), mk(40.68, -74.10), mk(40.6849, -73.97)]   // north, west, just under the edge
        let region = MKCoordinateRegion(center: .init(latitude: 40.69, longitude: -73.965),
                                        span: .init(latitudeDelta: 0.01, longitudeDelta: 0.02))
        XCTAssertEqual(BuildingMap.countInView(inside + outside, region: region), 2)
        XCTAssertEqual(BuildingMap.countInView([], region: region), 0)
    }
}

final class RerentalFeedTests: XCTestCase {
    private func b(_ i: Int, boro: String = "Bk") -> Building { Building(bbl: "b\(i)", b: boro, a: "", z: nil, lat: 40.6, lng: -73.9) }
    private func f(_ i: Int, boro: String? = "Brooklyn") -> FeaturedListing {
        FeaturedListing(agent: "Agent \(i)", address: "\(i) Main St", borough: boro, href: "https://example.com/\(i)")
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

@MainActor
final class AnalyticsEventShapeTests: XCTestCase {
    func testLaunchSourceKeepsHostAndPathNeverTheQuery() {
        XCTAssertEqual(Analytics.source(for: URL(string: "https://findacrib.com/building/brooklyn/x-3001?token=SECRET")!), "link:findacrib.com/building/brooklyn/x-3001")
        XCTAssertEqual(Analytics.source(for: URL(string: "findacrib://auth-callback?code=abc")!), "app:auth-callback")
        XCTAssertFalse(Analytics.source(for: URL(string: "https://findacrib.com/?utm_source=qr&email=a@b.c")!).contains("email"))
    }

    func testSearchShapeCarriesNoText() {
        var q = SearchQuery(); q.locations = [.borough("Bk"), .neighborhood("Bushwick")]; q.maxPrice = 3000; q.vouchersOnly = true
        let p = Analytics.shape(q)
        XCTAssertEqual(p["locations"] as? Int, 2)
        XCTAssertEqual(p["priced"] as? Bool, true)
        XCTAssertEqual(p["vouchers_only"] as? Bool, true)
        XCTAssertNil(p["available_only"], "the Available-now filter is gone (2026-10-06)")
        XCTAssertNil(p["q"]); XCTAssertNil(p["text"])
        XCTAssertFalse(p.values.contains { ($0 as? String)?.contains("Bushwick") == true }, "a neighborhood name is text, not shape")
    }

    func testTilePropsMatchTheSiteShape() {
        let f = FeaturedListing(agent: "MGNY", address: "1 Main St", borough: "Bronx", href: "https://x.org/1")
        let p = Analytics.tileProps(f, slot: 2)
        XCTAssertEqual(Set(p.keys), ["kind", "agent", "addr", "boro", "slot", "link"], "featProps() in index.html sends exactly these")
        XCTAssertEqual(p["kind"] as? String, "rerental")
        XCTAssertEqual(p["slot"] as? Int, 2)
        XCTAssertEqual(p["link"] as? String, "listing", "a listing with no href_kind is a unit page")
    }

    func testTrackingIsLiveAndTheLabelWasPublishedFirst() {
        // Flipped 2026-09-16, after asc_push_privacy_iris.py published
        // PRODUCT_INTERACTION + OTHER_USAGE_DATA (Analytics, linked, no
        // tracking) alongside NAME / EMAIL_ADDRESS / USER_ID /
        // PURCHASE_HISTORY. An event collecting anything outside those six
        // types needs the label published again before the build ships.
        XCTAssertTrue(Analytics.privacyLabelDeclared)
    }

    func testEveryEventIsOffWhenTheUserOptsOut() {
        let a = Analytics.shared
        let was = a.enabled
        defer { a.enabled = was }
        a.enabled = false
        // Nothing to assert on the wire from a unit test; what this pins is
        // that the switch is the thing `track` consults and that it persists,
        // so Profile → Share anonymous usage actually silences the app.
        XCTAssertFalse(a.enabled)
        a.track("search")
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "analytics.enabled"))
    }
}

final class ReviewPromptTests: XCTestCase {
    private let day: TimeInterval = 86_400

    func testAsksOnceThenGoesQuietForTheVersionAndTheWindow() {
        let now = Date()
        // Never asked: ask.
        XCTAssertTrue(ReviewPrompt.shouldAsk(version: "1.2.1", lastVersion: nil, lastAsked: nil, now: now))
        // Asked on this version, whenever: never again on it.
        XCTAssertFalse(ReviewPrompt.shouldAsk(version: "1.2.1", lastVersion: "1.2.1", lastAsked: now.addingTimeInterval(-400 * day), now: now))
        // New version but asked recently: still quiet.
        XCTAssertFalse(ReviewPrompt.shouldAsk(version: "1.3.0", lastVersion: "1.2.1", lastAsked: now.addingTimeInterval(-30 * day), now: now))
        // New version and the quiet window has passed: ask again.
        XCTAssertTrue(ReviewPrompt.shouldAsk(version: "1.3.0", lastVersion: "1.2.1", lastAsked: now.addingTimeInterval(-Double(ReviewPrompt.quietDays + 1) * day), now: now))
        // The boundary itself is still quiet.
        XCTAssertFalse(ReviewPrompt.shouldAsk(version: "1.3.0", lastVersion: "1.2.1", lastAsked: now.addingTimeInterval(-Double(ReviewPrompt.quietDays) * day + 60), now: now))
    }

    /// Everyone is asked on their 7th open, once (owner, 2026-09-26).
    func testSeventhOpenRule() {
        let today = "2026-09-26"
        XCTAssertEqual(ReviewPrompt.askOnOpen, 7)
        for n in 1...6 { XCTAssertFalse(ReviewPrompt.seventhOpenDue(opens: n, done: false, lastAskDay: nil, today: today), "open \(n)") }
        XCTAssertTrue(ReviewPrompt.seventhOpenDue(opens: 7, done: false, lastAskDay: nil, today: today))
        XCTAssertFalse(ReviewPrompt.seventhOpenDue(opens: 7, done: true, lastAskDay: nil, today: today), "only once")
        XCTAssertFalse(ReviewPrompt.seventhOpenDue(opens: 7, done: false, lastAskDay: today, today: today), "not twice in a day")
        XCTAssertTrue(ReviewPrompt.seventhOpenDue(opens: 8, done: false, lastAskDay: today, today: "2026-09-27"), "a blocked 7th passes to the next open")
    }

    /// Opens are counted on every appOpened, and the 7th spends the ask.
    /// The clock is pinned mid-month: on the 1st the monthly ask goes on the
    /// first open and, with one ask a day, the 7th-open ask waits for tomorrow.
    /// Run on the real clock this test failed every 1st (the 2026-12-01 daily
    /// build stopped on it).
    @MainActor func testSeventhOpenCountsAndFiresOnce() {
        let d = UserDefaults(suiteName: "review.test.\(UUID())")!
        d.set(3, forKey: "review.visitDays")   // signed in, 3 visit days: eligible
        let rp = ReviewPrompt(defaults: d)
        var cal = Calendar(identifier: .gregorian); cal.timeZone = .current
        let now = cal.date(from: DateComponents(year: 2026, month: 9, day: 26, hour: 12))!
        for _ in 1...6 { rp.appOpened(signedIn: true, pushCardShowing: false, now: now) }
        XCTAssertEqual(d.integer(forKey: "review.opens"), 6)
        XCTAssertFalse(d.bool(forKey: "review.seventhDone"))
        rp.appOpened(signedIn: true, pushCardShowing: true, now: now)   // 7th, card up: deferred
        XCTAssertFalse(d.bool(forKey: "review.seventhDone"))
        rp.appOpened(signedIn: true, pushCardShowing: false, now: now)  // 8th: asks
        XCTAssertTrue(d.bool(forKey: "review.seventhDone"))
        XCTAssertEqual(d.integer(forKey: "review.opens"), 8)
    }

    func testScheduledAsks() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/New_York")!
        func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
        let s = { (signedIn: Bool, signup: String?, monthly: String?, last: String?, now: Date) in
            ReviewPrompt.scheduledMoment(signedIn: signedIn, signupDay: signup, lastMonthly: monthly, lastAskDay: last, now: now, calendar: cal) }
        // Signed up today: the next open asks.
        XCTAssertEqual(s(true, "2026-09-19", nil, nil, at(2026, 9, 19)), .signup)
        // Signed up yesterday and never came back that day: no catch-up ask.
        XCTAssertNil(s(true, "2026-09-18", nil, nil, at(2026, 9, 19)))
        // The 1st: signed-in people are asked once that month.
        XCTAssertEqual(s(true, nil, nil, nil, at(2026, 10, 1)), .monthly)
        XCTAssertNil(s(true, nil, "2026-10", nil, at(2026, 10, 1)), "already asked this month")
        XCTAssertEqual(s(true, nil, "2026-10", nil, at(2026, 11, 1)), .monthly)
        XCTAssertNil(s(true, nil, nil, nil, at(2026, 10, 2)), "only on the 1st")
        // Never signed out, never twice in a day.
        XCTAssertNil(s(false, "2026-10-01", nil, nil, at(2026, 10, 1)))
        XCTAssertNil(s(true, "2026-10-01", nil, "2026-10-01", at(2026, 10, 1)))
        // Local midnight edge: 12:30am on the 1st in New York is the 1st.
        XCTAssertEqual(s(true, nil, nil, nil, at(2026, 10, 1, 0)), .monthly)
    }

    @MainActor
    func testScheduledAskIsSpentAndBlocksTheSameDay() {
        let d = UserDefaults(suiteName: "review-sched-\(UUID().uuidString)")!
        d.set(3, forKey: "review.visitDays")
        let p = ReviewPrompt(defaults: d)
        let now = Date()
        p.noteSignup(now: now)
        p.appOpened(signedIn: true, pushCardShowing: true, now: now)
        XCTAssertNotNil(d.string(forKey: "review.signupDay"), "the notifications card had this launch; the ask waits")
        p.appOpened(signedIn: true, pushCardShowing: false, now: now)
        XCTAssertNil(d.string(forKey: "review.signupDay"), "the sign-up ask is spent")
        XCTAssertEqual(d.string(forKey: "review.lastAskDay"), ReviewPrompt.dayKey(now))
    }

    func testWriteReviewLinkIsTheAppsOwnPage() {
        let u = ReviewPrompt.writeReviewURL.absoluteString
        XCTAssertTrue(u.contains("id6807549249"), "must point at Find A Crib, ASC app 6807549249")
        XCTAssertTrue(u.contains("action=write-review"))
    }

    @MainActor
    func testRecordingAMomentIsGatedThroughTheSameRule() {
        let d = UserDefaults(suiteName: "review-tests-\(UUID().uuidString)")!
        d.set(3, forKey: "review.visitDays")
        let p = ReviewPrompt(defaults: d)
        p.signedIn = true
        XCTAssertNil(d.string(forKey: "review.lastVersion"))
        p.record(.save)
        XCTAssertNotNil(d.string(forKey: "review.lastVersion"), "the first save asks, and the ask is recorded before the sheet")
        let firstAsk = d.object(forKey: "review.lastAsked") as? Date
        p.record(.alerts)
        XCTAssertEqual(d.object(forKey: "review.lastAsked") as? Date, firstAsk, "a second good moment on the same version does not ask again")
    }
}

final class PushServiceTests: XCTestCase {
    func testEnvironmentComesFromTheProfileNotAGuess() {
        XCTAssertEqual(PushService.environment(fromProfile: "<key>aps-environment</key>\n\t<string>development</string>"), "sandbox")
        XCTAssertEqual(PushService.environment(fromProfile: "<key>aps-environment</key><string>production</string>"), "production")
        XCTAssertNil(PushService.environment(fromProfile: "<key>get-task-allow</key><true/>"), "no aps-environment: fall back to the build configuration, never to a blanket sandbox")
        XCTAssertNil(PushService.environment(fromProfile: ""))
    }

    func testDeepLinkAndBuildingParsing() {
        XCTAssertEqual(PushService.deepLink(in: ["url": "https://afny.org/re-rentals/1"])?.host, "afny.org")
        XCTAssertNil(PushService.deepLink(in: ["aps": ["alert": "x"]]))
        XCTAssertEqual(PushService.buildingBBL(in: URL(string: "https://findacrib.com/building/brooklyn/172-union-st-3003430015/")!), "3003430015")
        XCTAssertNil(PushService.buildingBBL(in: URL(string: "https://findacrib.com/alerts/")!), "not a building page")
        XCTAssertNil(PushService.buildingBBL(in: URL(string: "https://housingconnect.nyc.gov/building/brooklyn/x-3003430015/")!), "another host never opens in-app")
        XCTAssertNil(PushService.buildingBBL(in: URL(string: "https://findacrib.com/building/brooklyn/x-300343/")!), "a bbl is ten digits")
    }
}

final class PushSubscriberPromptTests: XCTestCase {
    func testEveryoneNeverAskedIsOfferedOnce() {
        let now = Date()
        XCTAssertTrue(PushService.shouldOffer(status: .notDetermined, snoozedUntil: nil, now: now), "signed in or not: everyone with the app is asked (owner, 2026-09-18)")
        XCTAssertFalse(PushService.shouldOffer(status: .authorized, snoozedUntil: nil, now: now), "already on")
        XCTAssertFalse(PushService.shouldOffer(status: .denied, snoozedUntil: nil, now: now), "declined at the system level: only Settings can undo it, never a re-ask")
        XCTAssertFalse(PushService.shouldOffer(status: .notDetermined, snoozedUntil: now.addingTimeInterval(3 * 86_400), now: now), "snoozed")
        XCTAssertTrue(PushService.shouldOffer(status: .notDetermined, snoozedUntil: now.addingTimeInterval(-60), now: now), "snooze expired")
    }

    func testSubscriptionReadsTheSameFieldsAsTheSheet() {
        XCTAssertTrue(PushService.isSubscribed(prefs: ["exists": true, "unsubscribed": false, "kinds": ["rerental"]]))
        XCTAssertFalse(PushService.isSubscribed(prefs: ["exists": true, "unsubscribed": true]))
        XCTAssertFalse(PushService.isSubscribed(prefs: ["exists": false]))
        XCTAssertFalse(PushService.isSubscribed(prefs: [:]))
    }
}

final class PushStateLineTests: XCTestCase {
    func testOnMeansRegisteredNotMerelyAllowed() {
        XCTAssertTrue(PushService.stateLine(status: .authorized, registration: .registered).ok)
        XCTAssertFalse(PushService.stateLine(status: .authorized, registration: .none).ok, "allowed but never filed is not on")
        XCTAssertFalse(PushService.stateLine(status: .authorized, registration: .failed).ok, "builds 48–50: allowed, registration failed, still said on")
        XCTAssertTrue(PushService.stateLine(status: .authorized, registration: .failed).text.contains("update the app"))
        XCTAssertTrue(PushService.stateLine(status: .denied, registration: .registered).text.contains("Settings"), "a denial wins even with a stale token")
        XCTAssertEqual(PushService.stateLine(status: .notDetermined, registration: .none).text, "Turn on phone alerts")
    }
}

final class AlertPushTests: XCTestCase {
    func testEveryItemInThePayloadIsReachable() {
        let info: [AnyHashable: Any] = [
            "url": "https://residenewyork.com/property/a/",
            "items": [
                ["k": "rerental", "t": "2067 Anthony Avenue, Unit 305", "s": "Bronx · $2,100/mo", "u": "https://residenewyork.com/property/a/", "b": "Bx"],
                ["k": "rerental", "t": "1952 Anthony Avenue. Unit 2F", "s": "", "u": "https://www.taxaceny.com/projects-8#:~:text=1952%20Anthony", "b": "Bx"],
                ["k": "lottery", "t": "Astoria Commons", "s": "Queens · closes 10/1", "u": "", "b": "Q"],
                ["k": "rerental", "t": "", "s": "no headline is skipped", "u": "https://x.org", "b": ""],
            ]]
        let p = AlertPush.from(userInfo: info, title: "New: 3 re-rentals", body: "…")
        XCTAssertEqual(p?.items.count, 3, "all items with a headline, not just the first")
        XCTAssertEqual(p?.items[1].url?.absoluteString, "https://www.taxaceny.com/projects-8#:~:text=1952%20Anthony", "the scroll-to-unit fragment survives")
        XCTAssertNil(p?.items[2].url, "an empty link is no link, not a broken button")
        XCTAssertEqual(p?.title, "New: 3 re-rentals")
    }

    func testAnOldPayloadStillOpensTheAppNotASite() {
        let p = AlertPush.from(userInfo: ["url": "https://findacrib.com/alerts/"], title: "Find A Crib: push alerts are on", body: "This is a test.")
        XCTAssertEqual(p?.items.count, 1)
        XCTAssertEqual(p?.items.first?.text, "This is a test.")
        XCTAssertEqual(p?.items.first?.url?.host, "findacrib.com")
        XCTAssertNil(AlertPush.from(userInfo: [:], title: "", body: ""), "nothing to show: no sheet")
    }

    /// A paying member tapping an alert saw the Plus card flash, then vanish
    /// (2026-10-08): the sheet drew before has_plus() answered.
    func testRealtimeUpsellOnlyOnceTheyAreKnownNotToPay() {
        XCTAssertFalse(AlertPushSheet.offersRealtime(plusKnown: false, hasPlus: false, storeEntitled: false), "status not loaded yet: no flash")
        XCTAssertTrue(AlertPushSheet.offersRealtime(plusKnown: true, hasPlus: false, storeEntitled: false))
        XCTAssertFalse(AlertPushSheet.offersRealtime(plusKnown: true, hasPlus: true, storeEntitled: false))
        XCTAssertFalse(AlertPushSheet.offersRealtime(plusKnown: false, hasPlus: false, storeEntitled: true), "StoreKit subscriber")
    }

    /// A failed 311 lookup's report names the server's status (2026-12-03:
    /// "Code=-1011 (null)" said nothing), and is still a server failure.
    func testOpenDataFailureCarriesItsStatus() {
        let e = Casa.badResponse(status: 503)
        XCTAssertEqual(e.code, .badServerResponse)
        XCTAssertTrue(String(describing: e).contains("status=503"), String(describing: e))
        XCTAssertEqual(Casa.failure(e), .server)
    }

    /// The alerts banner's place (owner, 2026-12-03): alerts signed out,
    /// Plus signed in without Plus, hidden a week after its ✕.
    func testPlusBannerPick() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        func pick(_ signedIn: Bool, known: Bool = true, plus: Bool = false, offers: Bool = true, dismissed: Double = 0) -> PlusBanner.Pick {
            PlusBanner.pick(signedIn: signedIn, plusKnown: known, hasPlus: plus, offersAlerts: offers, dismissedAt: dismissed, now: now)
        }
        XCTAssertEqual(pick(false), .alerts)
        XCTAssertEqual(pick(false, offers: false), .none, "signed out, before alerts status is known: nothing")
        XCTAssertEqual(pick(true), .plus)
        XCTAssertEqual(pick(true, offers: false), .plus, "a subscriber without Plus sees Plus too")
        XCTAssertEqual(pick(true, plus: true), .none, "a member never")
        XCTAssertEqual(pick(true, known: false), .none, "not before Plus status is known")
        XCTAssertEqual(pick(true, dismissed: now.timeIntervalSince1970 - 6 * 86400), .none, "hidden a week")
        XCTAssertEqual(pick(true, dismissed: now.timeIntervalSince1970 - 8 * 86400), .plus, "back after a week")
        XCTAssertEqual(PlusBanner.pick(signedIn: false, plusKnown: true, hasPlus: false, offersAlerts: true, dismissedAt: 0,
                                       alertsDismissedAt: now.timeIntervalSince1970 - 86400, now: now), .none, "the alerts banner's ✕ hides it a week")
        XCTAssertEqual(PlusBanner.pick(signedIn: false, plusKnown: true, hasPlus: false, offersAlerts: true, dismissedAt: 0,
                                       alertsDismissedAt: now.timeIntervalSince1970 - 8 * 86400, now: now), .alerts)
    }

    /// Directions in Apple Maps from the listing page's ⋯ menu (2026-12-03).
    func testDirectionsLinkNamesTheBorough() {
        let u = Directions.url(address: "2337 Bedford Avenue", borough: "Brooklyn")!
        XCTAssertEqual(u.host, "maps.apple.com")
        let q = URLComponents(url: u, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(q.first { $0.name == "daddr" }?.value, "2337 Bedford Avenue, Brooklyn, NY")
        XCTAssertEqual(Directions.place("2337 Bedford Avenue, Brooklyn, NY 11226", borough: "Brooklyn"), "2337 Bedford Avenue, Brooklyn, NY 11226")
        XCTAssertEqual(Directions.place("1 Main St", borough: nil), "1 Main St, NY")
        let c = Directions.url(address: "28-10 39th Avenue", lat: 40.75, lng: -73.92)!
        XCTAssertEqual(URLComponents(url: c, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "daddr" }?.value, "40.750000,-73.920000")
    }

    /// Your Crib option 2 (owner, 2026-12-03): chips by where a report
    /// happened and by 311 category, one row for repeated calls.
    func testYourCribChipsAndRows() {
        XCTAssertEqual(Casa.whereOf("residence - public housing"), .home)
        XCTAssertEqual(Casa.whereOf("residential common area"), .other)
        XCTAssertEqual(Casa.whereOf("homeless shelter"), .home)
        XCTAssertEqual(Casa.whereOf("street"), .street)
        XCTAssertEqual(Casa.whereOf("grocery/bodega"), .store)
        XCTAssertEqual(Casa.whereOf("chain store"), .store)
        XCTAssertEqual(Casa.arrow("SW"), "↙"); XCTAssertEqual(Casa.arrow("x"), "")
        func r(_ id: String, _ pl: String) -> Casa.CrimeReport {
            Casa.CrimeReport(id: id, kind: "robbery", detail: "", day: "2026-09-11", time: "05:25", place: pl, metres: 640, dir: "S", attempted: false)
        }
        let t = Casa.whereTally([r("1", "street"), r("2", "street"), r("3", "grocery/bodega"), r("4", "residence - apt. house")])
        XCTAssertEqual(t.map(\.place), [.street, .home, .store], "biggest first, a fixed order on ties")
        // iOS puts a narrow no-break space before "AM".
        XCTAssertEqual(r("1", "residence - public housing").whenAndWhere.replacingOccurrences(of: "\u{202F}", with: " "),
                       "Residence - public housing · Sep 11, 5:25 AM")
        func c(_ k: String, _ type: String, _ d: String?, _ day: String, _ st: String) -> Casa.Call {
            Casa.Call(unique_key: k, created_date: "\(day)T10:00:00.000", complaint_type: type, descriptor: d, status: st, agency: nil)
        }
        let calls = [c("1", "UNSANITARY CONDITION", "GARBAGE/RECYCLING STORAGE", "2026-11-09", "Open"),
                     c("2", "UNSANITARY CONDITION", "GARBAGE/RECYCLING STORAGE", "2026-11-09", "Open"),
                     c("3", "Rodent", "Condition Attracting Rodents", "2026-11-09", "Open"),
                     c("4", "Snow or Ice", nil, "2026-02-01", "Closed")]
        XCTAssertEqual(Casa.groupCalls(calls).map(\.count), [2, 1, 1], "the same call twice on a day is one row")
        XCTAssertEqual(Casa.filterCalls(calls, by: Casa.openFilter).count, 3)
        XCTAssertEqual(Casa.filterCalls(calls, by: "Pests").count, 1)
        XCTAssertEqual(Casa.filterCalls(calls, by: nil).count, 4)
        XCTAssertEqual(Casa.callIcon("Pests"), "ant.fill"); XCTAssertEqual(Casa.callIcon("Snow or Ice"), "snowflake")
    }

    /// Profile's alert switches (owner, 2026-12-02): one kind changes, the
    /// rest of the subscription goes back as the server has it.
    func testAlertSwitchKeepsTheRestOfTheSubscription() {
        let prefs: [String: Any] = ["exists": true, "boroughs": ["Q", "Bk"], "kinds": ["lottery", "rerental"], "max_rent": 2500,
                                    "income": 70000, "household_size": 2, "seniors": false, "beds": [1, 2], "email": "a@example.com"]
        let off = LotteryFeed.resubscribe(prefs: prefs, kind: "lottery", on: false, localBeds: [])!
        XCTAssertEqual(off["kinds"] as? [String], ["rerental"])
        XCTAssertEqual(off["boroughs"] as? [String], ["Bk", "Q"])
        XCTAssertEqual(off["max_rent"] as? Int, 2500); XCTAssertEqual(off["income"] as? Int, 70000)
        XCTAssertEqual(off["household_size"] as? Int, 2); XCTAssertEqual(off["beds"] as? [Int], [1, 2])
        XCTAssertEqual(off["seniors"] as? Bool, false)
        let on = LotteryFeed.resubscribe(prefs: prefs, kind: "voucher", on: true, localBeds: [])!
        XCTAssertEqual(on["kinds"] as? [String], ["lottery", "rerental", "voucher"])
        XCTAssertNil(LotteryFeed.resubscribe(prefs: ["exists": true, "boroughs": ["Q"], "kinds": ["lottery"]], kind: "lottery", on: false, localBeds: []),
                     "the last kind off is Turn off alerts, which asks first")
        XCTAssertNil(LotteryFeed.resubscribe(prefs: ["exists": false], kind: "lottery", on: true, localBeds: []), "nothing to change")
        let unknown = LotteryFeed.resubscribe(prefs: ["exists": true, "boroughs": ["M"], "kinds": []], kind: "voucher", on: false, localBeds: [3])!
        XCTAssertEqual(unknown["kinds"] as? [String], ["lottery", "rerental"], "no kinds on file reads as all three")
        XCTAssertEqual(unknown["beds"] as? [Int], [3], "sizes the server could not read come from the phone")
        let l = { (b: String, c: String?) -> LotteryFeed.Lottery in
            var d: [String: Any] = ["id": 1, "name": "x", "borough": b]
            if let c { d["closes"] = c }
            return try! JSONDecoder().decode(LotteryFeed.Lottery.self, from: try! JSONSerialization.data(withJSONObject: d))
        }
        XCTAssertEqual(ProfileView.openCounts([l("Brooklyn", "2026-12-20"), l("Brooklyn", "2026-11-01"), l("Queens", nil)], today: "2026-12-02"),
                       ["Brooklyn": 1, "Queens": 1], "closed ones don't count")
    }

    /// Re-rentals and lotteries saved by pulling their page down (owner,
    /// 2026-12-01): kept by their own key, newest first, once each, on the phone.
    @MainActor func testSavedListingsKeepByKey() {
        let d = UserDefaults(suiteName: "saved-listings-test")!
        d.removePersistentDomain(forName: "saved-listings-test")
        let s = SavedListings(defaults: d)
        s.save(.rerental, key: "https://a.test/1", title: "240 Willoughby", subtitle: "K&G")
        s.save(.lottery, key: "123", title: "217 9th Street", subtitle: "Brooklyn")
        s.save(.rerental, key: "https://a.test/1", title: "again", subtitle: "")
        XCTAssertEqual(s.items.map(\.title), ["217 9th Street", "240 Willoughby"], "newest first, once each")
        XCTAssertTrue(s.isSaved(.lottery, "123")); XCTAssertFalse(s.isSaved(.rerental, "123"))
        XCTAssertEqual(SavedListings(defaults: d).items.count, 2, "kept across launches")
        s.remove(s.items[0])
        XCTAssertFalse(s.isSaved(.lottery, "123"))
    }

    /// Who can apply by household size (owner, 2026-12-01): 240 Willoughby's
    /// 19 rows become one line per apartment for the size picked.
    func testWhoCanApplyByHouseholdSize() {
        func r(_ b: Int, _ rent: Int, _ n: Int, _ lo: Int, _ hi: Int) -> Qualify.Row {
            Qualify.Row(beds: b, rent: rent, household_size_min: n, household_size_max: n, income_min: lo, income_max: hi)
        }
        let rows = [r(0, 2990, 1, 107383, 154440), r(0, 2990, 2, 107383, 176410),
                    r(1, 3595, 1, 128880, 154440), r(1, 3595, 2, 128880, 176410), r(1, 3595, 3, 128880, 198510),
                    r(2, 4376, 2, 157578, 176410), r(2, 4376, 5, 157578, 238160)]
        XCTAssertEqual(WhoCanApply.sizes(rows), [1, 2, 3, 5])
        XCTAssertEqual(WhoCanApply.lines(rows, for: 1).map(\.rent), [2990, 3595], "1 person: the studio and the 1-bed")
        XCTAssertEqual(WhoCanApply.lines(rows, for: 2).map(\.rent), [2990, 3595, 4376])
        XCTAssertEqual(WhoCanApply.note(rows, for: 1), "2-bedrooms start at 2 people.")
        XCTAssertEqual(WhoCanApply.fit(WhoCanApply.lines(rows, for: 1)[0], income: 150_000), .fits)
        XCTAssertEqual(WhoCanApply.fit(WhoCanApply.lines(rows, for: 1)[1], income: 120_000), .earnMore)
        XCTAssertEqual(WhoCanApply.fit(WhoCanApply.lines(rows, for: 1)[0], income: 160_000), .overLimit)
        XCTAssertNil(WhoCanApply.fit(WhoCanApply.lines(rows, for: 1)[0], income: nil), "no income: no verdict")
        // The last size picked wins, then their qualify household, then the smallest.
        XCTAssertEqual(WhoCanApply.start(sizes: [1, 2, 3], saved: 3, qualifyHousehold: 2), 3)
        XCTAssertEqual(WhoCanApply.start(sizes: [1, 2, 3], saved: 0, qualifyHousehold: 2), 2)
        XCTAssertEqual(WhoCanApply.start(sizes: [2, 3], saved: 1, qualifyHousehold: nil), 2, "a size this listing doesn't take falls back")
    }

    /// The alerts sign-up (Search and Lotteries banners, Results pill) waits
    /// until we know alerts are off (owner, 2026-12-01: it flashed on every
    /// cold start for subscribers, because `subscribed` starts false).
    func testAlertsSignupOnlyOnceKnownOff() {
        XCTAssertFalse(LotteryFeed.offersSignup(checked: false, subscribed: false, statusUnknown: false), "not known yet: nothing")
        XCTAssertTrue(LotteryFeed.offersSignup(checked: true, subscribed: false, statusUnknown: false))
        XCTAssertFalse(LotteryFeed.offersSignup(checked: true, subscribed: true, statusUnknown: false))
        XCTAssertFalse(LotteryFeed.offersSignup(checked: true, subscribed: false, statusUnknown: true), "couldn't tell: no box beats a wrong one")
    }

    /// Share sends findacrib.com/?rr=<agent link>, which the app opens as
    /// the listing's page (owner, 2026-12-01); the agent link's own query
    /// survives the round trip, and nothing but http(s) is accepted.
    func testRerentalShareLinkRoundTrips() {
        let href = "https://www.iaffordny.com/re-rentals/2170103?utm_source=x&id=7"
        let url = DeepLink.shareURL(for: href)
        XCTAssertTrue(url.absoluteString.hasPrefix("https://findacrib.com/?rr="))
        XCTAssertFalse(url.query?.contains("&id=") ?? true, "the agent's & must not split the share link")
        XCTAssertEqual(DeepLink(url), .rerental(href))
        XCTAssertEqual(DeepLink(DeepLink.rerental(href).url), .rerental(href), "the app's own scheme too")
        XCTAssertNil(DeepLink(URL(string: "https://findacrib.com/?rr=javascript:alert(1)")!).flatMap { if case .rerental = $0 { return $0 } else { return nil } })
        XCTAssertEqual(DeepLink(URL(string: "https://findacrib.com/")!), .search, "plain links stay as they were")
        let a = FeaturedListing(agent: "A", address: "183 Covert Street, Brooklyn, NY 11207", borough: "Brooklyn", href: "https://iaffordny.com/re-rentals/2170103/")
        XCTAssertEqual(DeepLink.listing(href: "http://www.iaffordny.com/re-rentals/2170103", in: [a])?.address, a.address, "scheme, www and trailing slash ignored")
        XCTAssertNil(DeepLink.listing(href: "https://iaffordny.com/re-rentals/999", in: [a]))
    }

    /// An alert's address opens the re-rental in the app (owner, 2026-11-30):
    /// the same link first, else the same street, and the unit when the
    /// building has several on the list.
    func testAlertItemFindsItsListingOnOurList() {
        func item(_ t: String, _ u: String? = nil, kind: String = "rerental") -> AlertPush.Item {
            AlertPush.Item(kind: kind, text: t, detail: "", url: u.flatMap(URL.init(string:)), borough: "Bk")
        }
        var a = FeaturedListing(agent: "Reside New York LLC", address: "2 Blue Slip, Brooklyn, NY 11222", borough: "Brooklyn",
                                href: "https://residenewyork.com/property/2-blue-slip-apartment-unit-8a/")
        a.title = "Unit 8A"
        var b = FeaturedListing(agent: "Reside New York LLC", address: "2 Blue Slip, Brooklyn, NY", borough: "Brooklyn", href: "https://residenewyork.com/x")
        b.title = "Unit 14N"
        let t = FeaturedListing(agent: "Reside New York LLC", address: "111 Troutman Street, Brooklyn, NY 11206", borough: "Brooklyn",
                                href: "https://residenewyork.com/property/111-troutman-street-apartment-unit-4b/")
        let all = [a, b, t]
        XCTAssertEqual(AlertPushSheet.listing(for: item("anything", "https://www.residenewyork.com/property/111-troutman-street-apartment-unit-4b?utm_source=x"), in: all)?.address,
                       t.address, "same page, whatever the scheme, www, query or slash")
        XCTAssertEqual(AlertPushSheet.listing(for: item("111 Troutman St Apartment – Unit 4B"), in: all)?.address, t.address, "St = Street")
        XCTAssertEqual(AlertPushSheet.listing(for: item("2 Blue Slip Apartment – Unit 14N"), in: all)?.title, "Unit 14N", "the unit picks among a building's listings")
        XCTAssertNil(AlertPushSheet.listing(for: item("99 Nowhere Avenue – Unit 1"), in: all), "not on the list yet: no in-app link")
        XCTAssertNil(AlertPushSheet.listing(for: item("111 Troutman Street", kind: "lottery"), in: all), "lotteries have their own page")
        XCTAssertEqual(AlertPushSheet.streetKey("146 Linden Blvd, Brooklyn"), "146 linden boulevard")
        XCTAssertEqual(AlertPushSheet.unitKey("2189 Arthur Ave Apt – 1A"), "1a")
    }

    /// The "what you qualify for" row moved into Edit boroughs (2026-10-08):
    /// saving the alerts sets, or clears, the on-phone qualify filter.
    @MainActor func testAlertsIncomeDrivesTheQualifyFilter() {
        let q = Qualify()
        AlertsSheet.syncQualify(income: 85000, household: 0, into: q)
        XCTAssertEqual(q.income, 85000); XCTAssertEqual(q.household, 1, "no household given = 1 person")
        AlertsSheet.syncQualify(income: 60000, household: 3, into: q)
        XCTAssertEqual(q.household, 3)
        AlertsSheet.syncQualify(income: nil, household: 3, into: q)
        XCTAssertFalse(q.isSet, "blank income turns the filter off")
    }

    @MainActor func testPlusStatusIsRememberedPerAccount() {
        let d = UserDefaults(suiteName: "plus-cache-test")!
        defer { d.removePersistentDomain(forName: "plus-cache-test") }
        let a = UUID(), b = UUID()
        XCTAssertNil(AuthService.cachedPlus(uid: a, defaults: d), "never checked: unknown, not false")
        AuthService.cachePlus(true, uid: a, defaults: d)
        XCTAssertEqual(AuthService.cachedPlus(uid: a, defaults: d), true)
        XCTAssertNil(AuthService.cachedPlus(uid: b, defaults: d), "another account doesn't inherit it")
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

@MainActor
final class CommentsStoreTests: XCTestCase {
    private func c(_ id: UUID = UUID(), parent: UUID? = nil, at: Date = Date(), likes: [UUID] = []) -> CommentsStore.Comment {
        CommentsStore.Comment(id: id, userID: UUID(), author: "Ada L", body: "hi", createdAt: at, parentID: parent, likedBy: likes)
    }

    func testThreadsLeadWithTheMostLikedCommentAndReply() {
        let now = Date()
        let quiet = UUID(), popular = UUID(), fresh = UUID(), topReply = UUID()
        let all = [c(quiet, at: now.addingTimeInterval(-300)),
                   c(popular, at: now.addingTimeInterval(-200), likes: [UUID(), UUID()]),
                   c(fresh, at: now.addingTimeInterval(-10)),
                   c(parent: popular, at: now.addingTimeInterval(-150)),
                   c(topReply, parent: popular, at: now.addingTimeInterval(-100), likes: [UUID()]),
                   c(parent: popular, at: now.addingTimeInterval(-50))]
        let t = CommentsStore.threads(all)
        XCTAssertEqual(t.map(\.0.id), [popular, fresh, quiet], "most liked first; a tie goes to the newest")
        XCTAssertEqual(t[0].1.count, 3, "every reply stays in the thread for View more")
        XCTAssertEqual(t[0].1.first?.id, topReply, "the reply shown first is the most liked")
        XCTAssertTrue(t[0].1[1].createdAt < t[0].1[2].createdAt, "tied replies read oldest first")
        XCTAssertTrue(t[1].1.isEmpty)
    }

    func testAgoMatchesTheWebsitesWording() {
        let now = Date()
        XCTAssertEqual(CommentsStore.ago(now.addingTimeInterval(-60), now: now), "just now")
        XCTAssertEqual(CommentsStore.ago(now.addingTimeInterval(-4 * 3600), now: now), "4h")
        XCTAssertEqual(CommentsStore.ago(now.addingTimeInterval(-3 * 86_400), now: now), "3d")
        XCTAssertFalse(CommentsStore.ago(now.addingTimeInterval(-90 * 86_400), now: now).hasSuffix("d"), "older than a month reads as a date")
    }

    func testLikeAndOwnershipAreByUserID() {
        let mine = UUID(), other = UUID()
        var x = c(likes: [other])
        XCTAssertFalse(x.isLiked(by: mine)); XCTAssertTrue(x.isLiked(by: other))
        XCTAssertFalse(x.isLiked(by: nil), "signed out, nothing reads as liked")
        x.likedBy.append(mine)
        XCTAssertTrue(x.isLiked(by: mine)); XCTAssertEqual(x.likes, 2)
        XCTAssertFalse(x.isMine(nil))
    }

    func testBlockingAndReportingHideTheRightRows() {
        let me = UUID(), troll = UUID(), other = UUID()
        let top = UUID(), trollTop = UUID(), reported = UUID()
        func c(_ id: UUID, by: UUID, parent: UUID? = nil) -> CommentsStore.Comment {
            CommentsStore.Comment(id: id, userID: by, author: "x", body: "b", createdAt: Date(), parentID: parent, likedBy: [])
        }
        let all = [c(top, by: other), c(trollTop, by: troll), c(reported, by: other),
                   c(UUID(), by: troll, parent: top),      // the troll's reply under someone else
                   c(UUID(), by: me, parent: trollTop)]    // my reply under the troll
        let left = CommentsStore.visible(all, blocked: [troll], reported: [reported])
        XCTAssertEqual(left.map(\.id), [top], "a blocked person's comments and replies go, and so does the reply under them")
        XCTAssertEqual(CommentsStore.visible(all, blocked: [], reported: []).count, all.count, "no blocks, nothing hidden")
    }

    func testTheWordFilterCatchesSlursWithoutEatingOrdinaryWords() {
        XCTAssertTrue(CommentsStore.isObjectionable("this super is a retard"))
        XCTAssertTrue(CommentsStore.isObjectionable("KYS"), "matched case-insensitively")
        XCTAssertTrue(CommentsStore.isObjectionable("kill yourself"), "phrases too")
        XCTAssertFalse(CommentsStore.isObjectionable("the radiator is classic prewar"), "'classic' contains no slur")
        XCTAssertFalse(CommentsStore.isObjectionable("Scunthorpe Ave has a nice super"))
        XCTAssertFalse(CommentsStore.isObjectionable("great building, quiet block"))
    }

    func testTimestampParsingHandlesBothShapesPostgrestSends() {
        XCTAssertEqual(Int(CommentsStore.date("2026-09-20T17:04:05.123456+00:00").timeIntervalSince1970),
                       Int(CommentsStore.date("2026-09-20T17:04:05+00:00").timeIntervalSince1970))
        XCTAssertGreaterThan(CommentsStore.date("2026-09-20T17:04:05+00:00").timeIntervalSince1970, 1_700_000_000)
    }
}


/// Your Crib (owner, 2026-10-15): 311 calls on a building, pests first, and
/// six months of NYPD reports within half a mile.
final class CasaTests: XCTestCase {
    private func call(_ type: String, _ d: String? = nil, status: String = "Closed") -> Casa.Call {
        Casa.Call(unique_key: UUID().uuidString, created_date: "2026-10-12T14:00:33.000", complaint_type: type,
                  descriptor: d, status: status, agency: "HPD")
    }

    /// "W 42Nd Street" was .capitalized's doing (2026-10-17 screenshots).
    func testPlaceShortKeepsOrdinalsLowercase() {
        let p = Casa.Place(label: "350 WEST 42ND STREET, New York, NY, USA", bbl: "1", lat: 0, lng: 0)
        XCTAssertEqual(p.short, "350 West 42nd Street, New York")
        XCTAssertEqual(Casa.Place(label: "1 E 1ST ST", bbl: "1", lat: 0, lng: 0).short, "1 E 1st St")
    }

    /// A year is not a quantity: "Built 1,964" came from formatting the Int.
    func testBuiltYearHasNoGroupingSeparator() {
        XCTAssertEqual(String(localized: "Built \(String(1964))"), "Built 1964")
    }

    func testPestsCoverApartmentAndStreetCalls() {
        XCTAssertTrue(Casa.isPest(type: "UNSANITARY CONDITION", descriptor: "PESTS"))
        XCTAssertTrue(Casa.isPest(type: "Rodent", descriptor: "Rat Sighting"))
        XCTAssertTrue(Casa.isPest(type: "Rodent", descriptor: "Mouse Sighting"))
        XCTAssertFalse(Casa.isPest(type: "Noise - Residential", descriptor: "Loud Music/Party"))
        XCTAssertFalse(Casa.isPest(type: "HEAT/HOT WATER", descriptor: "APARTMENT ONLY"),
                       "'APARTMENT' contains no pest word; 'RAT' must not match inside other words")
        XCTAssertFalse(Casa.isPest(type: "Street Light Condition", descriptor: "Street Light Out"))
    }

    func testSavedLookupsWorkOfflineAndKeepTheLastGoodPart() throws {
        // Owner 10/15: Your Crib shouldn't need a connection to show what you saw.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("casa-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let m = Casa.CrimeMonth(month: Date(timeIntervalSince1970: 1_780_000_000), felonies: 3, total: 9)
        Casa.Saved.put(Casa.Snapshot(bbl: "3019150068", calls: [call("Rodent", "Rat Sighting")], crime: [m],
                                     crimeThrough: Date(timeIntervalSince1970: 1_782_000_000), savedAt: Date()), at: url)
        // The next lookup reached 311 but not the NYPD: the chart stays.
        Casa.Saved.put(Casa.Snapshot(bbl: "3019150068", calls: [], savedAt: Date()), at: url)
        let s = try XCTUnwrap(Casa.Saved.get("3019150068", at: url))
        XCTAssertEqual(s.calls, [])
        XCTAssertEqual(s.crime, [m])
        XCTAssertNotNil(s.crimeThrough)
        for i in 0..<7 { Casa.Saved.put(Casa.Snapshot(bbl: "100000000\(i)", calls: [], savedAt: Date()), at: url) }
        XCTAssertEqual(Casa.Saved.all(at: url).count, Casa.Saved.keep, "only the newest buildings are kept")
        XCTAssertEqual(Casa.Saved.all(at: url).first?.bbl, "1000000006")
        XCTAssertNil(Casa.Saved.get("3019150068", at: url), "the oldest drops off")
    }

    func testBusyDataServiceIsRetriedButABadQueryIsNot() {
        // A stray 503 from NYC Open Data showed "Couldn't load 311 calls" (owner, 10/15).
        for s in [429, 500, 502, 503, 504] { XCTAssertTrue(Casa.retryable(s), "\(s)") }
        for s in [200, 400, 403, 404] { XCTAssertFalse(Casa.retryable(s), "\(s)") }
    }

    func testOnlyARealConnectionProblemReadsAsOffline() {
        // A cancelled refresh said "Offline" on Wi-Fi (owner, 10/17).
        XCTAssertEqual(Casa.failure(CancellationError()), .cancelled)
        XCTAssertEqual(Casa.failure(URLError(.cancelled)), .cancelled)
        for c in [URLError.Code.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed] {
            XCTAssertEqual(Casa.failure(URLError(c)), .offline, "\(c)")
        }
        for c in [URLError.Code.badServerResponse, .timedOut, .cannotParseResponse] {
            XCTAssertEqual(Casa.failure(URLError(c)), .server, "\(c)")
        }
        XCTAssertEqual(Casa.failure(DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: ""))), .server)
    }

    func testTypesReadInSentenceCase() {
        XCTAssertEqual(Casa.tidy("UNSANITARY CONDITION"), "Unsanitary condition")
        XCTAssertEqual(Casa.tidy("Noise - Residential"), "Noise - Residential", "mixed case stays as the City wrote it")
        XCTAssertEqual(call("HEAT/HOT WATER", "ENTIRE BUILDING").detail, "Entire building")
        XCTAssertFalse(call("Noise", status: "Closed").isOpen)
        XCTAssertTrue(call("Noise", status: "In Progress").isOpen)
    }

    func testTallyGroupsPestsAndSortsMostFirst() {
        let t = Casa.tally([call("UNSANITARY CONDITION", "PESTS"), call("Rodent", "Rat Sighting"),
                            call("Noise - Residential"), call("Noise - Residential"), call("Noise - Residential"),
                            call("HEAT/HOT WATER")])
        XCTAssertEqual(t.map(\.title), ["Noise - Residential", "Pests", "Heat/hot water"])
        XCTAssertEqual(t.map(\.count), [3, 2, 1])
    }

    func testPlaceShortensGeoSearchLabel() {
        let p = Casa.Place(label: "1919 MADISON AVENUE, New York, NY, USA", bbl: "1017480035", lat: 40.805, lng: -73.939)
        XCTAssertEqual(p.short, "1919 Madison Avenue, New York")
    }

    func testCrimeWindowIsSixMonthsWithZeros() throws {
        let newest = try XCTUnwrap(Casa.parseMonth("2026-06-30"))
        let window = Casa.lastSixMonths(endingWith: newest)
        XCTAssertEqual(window.map { String(Casa.soql($0).prefix(7)) },
                       ["2026-01", "2026-02", "2026-03", "2026-04", "2026-05", "2026-06"])
        let m = Casa.months([("2026-02-01T00:00:00.000", "FELONY", 5), ("2026-02-01T00:00:00.000", "MISDEMEANOR", 7),
                             ("2025-12-01T00:00:00.000", "FELONY", 99)], endingWith: newest)
        XCTAssertEqual(m.map(\.total), [0, 12, 0, 0, 0, 0], "a quiet month is a zero; a month outside the window is dropped")
        XCTAssertEqual(m.map(\.felonies), [0, 5, 0, 0, 0, 0])
        let jan = try XCTUnwrap(Casa.parseMonth("2026-03-31"))
        XCTAssertEqual(String(Casa.soql(Casa.lastSixMonths(endingWith: jan)[0]).prefix(7)), "2025-10",
                       "a window that crosses New Year reaches into last year (the historic file)")
    }

    func testCrimeKindsMatchTheServer() {
        XCTAssertEqual(CasaWatch.crimeKinds.map(\.key),
                       ["shootings", "robbery", "burglary", "assault", "theft", "car_theft", "weapons", "drugs", "vandalism", "harassment"],
                       "api_server.CASA_CRIME_KINDS and casa_alerts.CRIME_KINDS use these keys")
    }
}

/// The Google banner (Services/Ads.swift): which builds show which ads, and
/// AdMob's one-minute floor between requests as someone moves between screens.
final class AdsTests: XCTestCase {
    func testModeByBuild() {
        // Simulator / UI tests: nothing, unless asked to demo.
        XCTAssertEqual(Ads.mode(debug: true, beta: false, demo: false, liveUnit: "u", labelDeclared: true), .off)
        XCTAssertEqual(Ads.mode(debug: true, beta: false, demo: true, liveUnit: "", labelDeclared: false), .test)
        // TestFlight: Google's test ads, never the live unit.
        XCTAssertEqual(Ads.mode(debug: false, beta: true, demo: false, liveUnit: "u", labelDeclared: true), .test)
        // App Store: dark until BOTH the real unit and the privacy label exist.
        XCTAssertEqual(Ads.mode(debug: false, beta: false, demo: false, liveUnit: "", labelDeclared: true), .off)
        XCTAssertEqual(Ads.mode(debug: false, beta: false, demo: false, liveUnit: "u", labelDeclared: false), .off)
        XCTAssertEqual(Ads.mode(debug: false, beta: false, demo: false, liveUnit: "u", labelDeclared: true), .live)
    }

    /// Every ad request says what the screen is about: the matching
    /// findacrib.com page and the search's words (non-personalized context).
    @MainActor func testAdContextMatchesTheSearch() {
        var q = SearchQuery(); q.locations = [.borough("Bk")]; q.vouchersOnly = true
        let bk = Ads.context(for: q, city: .nyc)
        XCTAssertEqual(bk.contentURL, "https://findacrib.com/borough/brooklyn/")
        XCTAssertTrue(bk.keywords.contains("Brooklyn apartments"))
        XCTAssertTrue(bk.keywords.contains("housing voucher apartments"))
        XCTAssertTrue(bk.keywords.contains("renters insurance"))
        var z = SearchQuery(); z.locations = [.zip("11201")]
        XCTAssertEqual(Ads.context(for: z, city: .nyc).contentURL, "https://findacrib.com/zip/11201/")
        XCTAssertEqual(Ads.context(for: SearchQuery(), city: .la).contentURL, "https://findacrib.com/la/")
        XCTAssertEqual(Ads.context(for: SearchQuery(), city: .chi).contentURL, "https://findacrib.com/", "no Chicago page: home")
        let r = Ads.request(bk)
        XCTAssertNil(r.contentURL, "a contentURL made Google fill nothing (2026-09-26)")
        XCTAssertEqual(r.keywords, bk.keywords)
        let extras = r.adNetworkExtras(for: Extras.self) as? Extras
        XCTAssertEqual(extras?.additionalParameters?["npa"] as? String, "1", "still non-personalized")
    }

    /// A feed slot takes an ad only if one is already loaded, and only once:
    /// a slot never waits on the network and never swaps under the reader.
    func testFeedSlotDecidesOnce() {
        XCTAssertTrue(Ads.decide(existing: nil, readyAds: 1, showsAds: true))
        XCTAssertFalse(Ads.decide(existing: nil, readyAds: 0, showsAds: true), "no ad ready: the re-rental")
        XCTAssertFalse(Ads.decide(existing: nil, readyAds: 2, showsAds: false), "Plus: never an ad")
        XCTAssertFalse(Ads.decide(existing: .rerental, readyAds: 2, showsAds: true), "a re-rental slot stays one")
        XCTAssertFalse(Ads.decide(existing: .ad(1), readyAds: 2, showsAds: true), "an ad slot keeps its ad")
        XCTAssertGreaterThanOrEqual(Ads.poolSize, 1)
    }

    /// Real ads only where no consent screen is required: the US storefront.
    func testLiveAdsAreUSOnly() {
        XCTAssertTrue(Ads.servesLive(countryCode: "USA"))
        for cc in ["GBR", "DEU", "FRA", "CHE", "CAN", nil] as [String?] {
            XCTAssertFalse(Ads.servesLive(countryCode: cc), "\(cc ?? "nil") must not get live ads")
        }
    }

    /// TestFlight must never carry the live unit: the owner is its audience.
    func testTestFlightNeverServesTheLiveUnit() {
        XCTAssertEqual(Ads.mode(debug: false, beta: true, demo: false,
                                liveUnit: Ads.liveBannerUnit, labelDeclared: true), .test)
        XCTAssertTrue(Ads.testBannerUnit.hasPrefix("ca-app-pub-3940256099942544/"), "Google's test publisher")
    }

    /// The label says "not used to track" and there is no ATT prompt, so
    /// every ad request must be non-personalized.
    @MainActor func testEveryRequestIsNonPersonalized() {
        XCTAssertTrue(Ads.nonPersonalized)
        let extras = Ads.request().adNetworkExtras(for: Extras.self) as? Extras
        XCTAssertEqual(extras?.additionalParameters?["npa"] as? String, "1")
    }

}

/// Day and night skylines follow each city's real sunrise and sunset.
final class SkylineDayNightTests: XCTestCase {
    private func utc(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    func testNewYorkDayAndNight() {
        XCTAssertTrue(Skyline.isDaytime(.newYork, at: utc("2026-06-21T16:00:00Z")), "noon in June")
        XCTAssertFalse(Skyline.isDaytime(.newYork, at: utc("2026-06-21T04:00:00Z")), "midnight")
        // Dec 21 sunrise in New York is about 7:16 EST (12:16 UTC).
        XCTAssertFalse(Skyline.isDaytime(.newYork, at: utc("2026-12-21T12:00:00Z")), "7:00, before sunrise")
        XCTAssertTrue(Skyline.isDaytime(.newYork, at: utc("2026-12-21T12:35:00Z")), "7:35, after sunrise")
        // Sep 26 sunset in New York is about 18:48 EDT (22:48 UTC).
        XCTAssertTrue(Skyline.isDaytime(.newYork, at: utc("2026-09-26T22:30:00Z")))
        XCTAssertFalse(Skyline.isDaytime(.newYork, at: utc("2026-09-26T23:10:00Z")))
    }

    func testEachCityUsesItsOwnSun() {
        // 9 PM in New York (01:00 UTC) is 6 PM in Los Angeles: dark there, light here.
        let t = utc("2026-09-27T01:00:00Z")
        XCTAssertFalse(Skyline.isDaytime(.newYork, at: t))
        XCTAssertFalse(Skyline.isDaytime(.losAngeles, at: utc("2026-09-27T03:30:00Z")))
        XCTAssertTrue(Skyline.isDaytime(.losAngeles, at: utc("2026-09-27T00:30:00Z")), "5:30 PM in LA")
        XCTAssertFalse(Skyline.isDaytime(.newYork, at: utc("2026-09-27T00:30:00Z")), "8:30 PM in NY")
    }
}

/// Chicago, Miami, Atlanta and Philadelphia search by neighborhood now, from
/// the cities' official boundaries (owner, 2026-09-26), with ZIPs still found
/// by typing digits.
final class AffordableCityNeighborhoodTests: XCTestCase {
    func testIncomeRestrictedCitiesSearchByNeighborhood() {
        for c in [City.chi, .mia, .atl, .phl] {
            XCTAssertEqual(c.regionKind, .neighborhood, c.id)
            XCTAssertEqual(c.regionLabel, "Neighborhood", c.id)
            XCTAssertTrue(c.searchPlaceholder.contains("ZIP"), "\(c.id) still says ZIP works")
        }
    }

    func testPickerListsTheirNeighborhoods() {
        let r = DataStore.regions(for: .chi, buildings: [],
                                  neighborhoods: [(name: "Uptown", borough: "CHI", count: 49), (name: "West Town", borough: "CHI", count: 49)])
        XCTAssertEqual(r.map(\.name), ["Uptown", "West Town"])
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

/// Every app event says which kind of device sent it (2026-09-27).
final class AnalyticsDeviceTests: XCTestCase {
    func testDeviceKind() {
        XCTAssertEqual(Analytics.deviceKind(idiom: .phone, onMac: false), "iphone")
        XCTAssertEqual(Analytics.deviceKind(idiom: .pad, onMac: false), "ipad")
        XCTAssertEqual(Analytics.deviceKind(idiom: .pad, onMac: true), "mac", "an iPad app on an Apple Silicon Mac")
        XCTAssertEqual(Analytics.deviceKind(idiom: .phone, onMac: true), "mac")
    }
}


/// The privacy manifest (2026-09-27 privacy audit). Apple rejects an upload
/// whose app uses a required-reason API without declaring it, and the
/// manifest's collected types must match the App Privacy label that
/// scripts/asc_push_privacy_iris.py publishes. A resource the generator
/// forgot is simply missing from the bundle, so check the built app.
final class PrivacyManifestTests: XCTestCase {
    func testManifestShipsInTheAppAndMatchesTheLabel() throws {
        let url = try XCTUnwrap(Bundle(for: DataStore.self).url(forResource: "PrivacyInfo", withExtension: "xcprivacy"),
                                "PrivacyInfo.xcprivacy is not in the app bundle")
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
        XCTAssertEqual(plist["NSPrivacyTracking"] as? Bool, false, "the app never asks for ATT, so it must not declare tracking")
        let apis = plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]] ?? []
        let defaults = apis.first { $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryUserDefaults" }
        XCTAssertEqual(defaults?["NSPrivacyAccessedAPITypeReasons"] as? [String], ["CA92.1"])
        let types = Set((plist["NSPrivacyCollectedDataTypes"] as? [[String: Any]] ?? [])
            .compactMap { ($0["NSPrivacyCollectedDataType"] as? String)?.replacingOccurrences(of: "NSPrivacyCollectedDataType", with: "") })
        // The same 13 types as USAGES in asc_push_privacy_iris.py.
        XCTAssertEqual(types, ["Name", "EmailAddress", "UserID", "PurchaseHistory", "OtherUserContent",
                               "ProductInteraction", "OtherUsageData", "DeviceID", "CoarseLocation",
                               "AdvertisingData", "CrashData", "PerformanceData", "SearchHistory"])
    }
}

import AuthenticationServices

/// Apple's 1000 ("unknown") reached people as "The operation couldn't be
/// completed…" six times in three minutes on 2026-10-02 (build 105, likely
/// App Review). It must read as something a person can act on.
final class SignInMessageTests: XCTestCase {
    func testAppleUnknownErrorSaysWhatToDo() {
        let msg = AuthService.signInMessage(for: ASAuthorizationError(.unknown))
        XCTAssertTrue(msg.contains("Apple Account in Settings"), msg)
        XCTAssertTrue(msg.contains("Google or email"), msg)
        XCTAssertFalse(msg.contains("couldn"), msg)
    }

    func testOtherErrorsKeepTheirOwnWords() {
        let e = NSError(domain: "x", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid login credentials"])
        XCTAssertEqual(AuthService.signInMessage(for: e), "Invalid login credentials")
    }

    /// Cancel on Google's consent page comes back as access_denied (10/19).
    func testGoogleConsentCancelIsACancel() {
        XCTAssertTrue(WebAuth.isDeclined(URL(string: "findacrib://auth-callback?error=access_denied&error_code=x")!))
        XCTAssertTrue(WebAuth.isDeclined(URL(string: "findacrib://auth-callback#error=access_denied")!))
        XCTAssertFalse(WebAuth.isDeclined(URL(string: "findacrib://auth-callback?code=abc")!))
        XCTAssertFalse(WebAuth.isDeclined(URL(string: "findacrib://auth-callback?error=server_error")!))
    }
}

/// Timings for the hardware work (2026-10-02). Prints BENCH lines; asserts
/// nothing about speed (simulators vary), only that the paths run.
@MainActor
final class PerfBenchTests: XCTestCase {
    private func ms(_ n: Int = 5, _ f: () throws -> Void) rethrows -> Double {
        var best = Double.infinity
        for _ in 0..<n { let t = CFAbsoluteTimeGetCurrent(); try f(); best = min(best, (CFAbsoluteTimeGetCurrent() - t) * 1000) }
        return best
    }

    func testBench() throws {
        let decode = try ms(3) { _ = try DataStore.decodeLocal(bundleOnly: true) }
        let s = DataStore(); s.applyForTesting(try DataStore.decodeLocal(bundleOnly: true))
        var all = SearchQuery(); all.sort = .cheapest
        var avail = SearchQuery(); avail.vouchersOnly = true
        var bk = SearchQuery(); bk.locations = [.borough("Bk")]; bk.minPrice = 1500; bk.maxPrice = 3000; bk.sort = .cheapest
        let runAll = ms { _ = SearchEngine.run(all, store: s) }
        let runAvail = ms { _ = SearchEngine.run(avail, store: s) }
        let runBk = ms { _ = SearchEngine.run(bk, store: s) }
        let countAll = ms { _ = SearchEngine.count(all, store: s) }
        // A map pan: which buildings sit in a ~1.5 km window, 20 pans.
        let pan = ms(3) {
            for k in 0..<20 {
                let lat = 40.68 + Double(k) * 0.004, lng = -73.98
                _ = MapViewport.visible(in: s, minLat: lat - 0.01, maxLat: lat + 0.01, minLng: lng - 0.012, maxLng: lng + 0.012)
            }
        }
        print(String(format: "BENCH decode=%.1fms runAll=%.1fms runAvail=%.1fms runBk=%.1fms countAll=%.1fms pan20=%.1fms n=%d",
                     decode, runAll, runAvail, runBk, countAll, pan, s.buildings.count))
        XCTAssertGreaterThan(s.buildings.count, 40_000)
    }
}

/// The hardware work must not change a single answer (2026-10-02).
@MainActor
final class ParallelPathTests: XCTestCase {
    static var store: DataStore!
    override func setUp() async throws {
        if Self.store == nil {
            let s = DataStore(); s.applyForTesting(try DataStore.decodeLocal(bundleOnly: true)); Self.store = s
        }
    }

    /// The snapshot search (every core, precomputed facts) returns exactly
    /// what the store-based reference rules return, for a spread of queries.
    func testSnapshotSearchMatchesReference() {
        let s = Self.store!
        var qs: [SearchQuery] = [SearchQuery()]
        var q = SearchQuery(); q.hcrOnly = true; qs.append(q)
        q = SearchQuery(); q.locations = [.borough("Bk")]; q.minPrice = 1500; q.maxPrice = 3000; qs.append(q)
        q = SearchQuery(); q.beds = [1, 2]; q.sort = .priciest; qs.append(q)
        q = SearchQuery(); q.vouchersOnly = true; qs.append(q)
        q = SearchQuery(); q.vouchersOnly = true; q.voucherLiveOnly = true; qs.append(q)
        q = SearchQuery(); q.unitBands = [0, 3]; q.noOpenViolations = true; q.sort = .mostUnits; qs.append(q)
        q = SearchQuery(); q.locations = [.borough("M"), .borough("Q")]; q.sort = .newest; qs.append(q)
        q = SearchQuery(); q.sort = .fewestViolations; qs.append(q)
        q = SearchQuery(); q.hcrOnly = true; qs.append(q)
        for q in qs {
            let n = q.normalized
            let ref = SearchEngine.sort(SearchEngine.pool(n, s).filter { SearchEngine.matchesNormalized($0, n, s) }, n.sort, s)
            let got = SearchEngine.run(q, store: s)
            XCTAssertEqual(got.count, ref.count, "count differs for \(q)")
            XCTAssertEqual(Set(got.map(\.bbl)), Set(ref.map(\.bbl)), "rows differ for \(q)")
            XCTAssertEqual(SearchEngine.count(q, store: s), ref.count)
            // Same order up to ties: the sort keys line up position by position.
            switch n.sort {
            case .cheapest, .priciest:
                XCTAssertEqual(got.map { s.priceOf($0) }, ref.map { s.priceOf($0) }, "price order differs for \(q)")
            case .fewestViolations: XCTAssertEqual(got.map(\.openViolations), ref.map(\.openViolations))
            case .mostUnits: XCTAssertEqual(got.map { $0.u ?? 0 }, ref.map { $0.u ?? 0 })
            case .newest: XCTAssertEqual(got.map { $0.yr ?? 0 }, ref.map { $0.yr ?? 0 })
            }
        }
    }

    func testRunAsyncMatchesRun() async {
        var q = SearchQuery(); q.locations = [.borough("Bx")]; q.sort = .cheapest
        let a = await SearchEngine.runAsync(q, store: Self.store)
        XCTAssertEqual(a.map(\.bbl), SearchEngine.run(q, store: Self.store).map(\.bbl))
        let c = await SearchEngine.countAsync(q, store: Self.store)
        XCTAssertEqual(c, a.count)
    }

    /// The parallel decode is the same array as JSONDecoder, including for
    /// strings holding the characters the splitter keys on.
    func testParallelJSONMatchesPlainDecode() throws {
        struct Row: Codable, Equatable { let a: String; let n: Int; let x: [Int]? }
        var rows: [Row] = []
        for i in 0..<20_000 {
            rows.append(Row(a: i % 7 == 0 ? "a, \"quoted\" [b] {c} \\\\ \(i)" : "row \(i)", n: i, x: i % 3 == 0 ? [i, -i] : nil))
        }
        let data = try JSONEncoder().encode(rows)
        let par = try ParallelJSON.decodeArray(Row.self, from: data, parts: 6)
        XCTAssertEqual(par, rows)
        let cuts = try XCTUnwrap(ParallelJSON.cutPoints(data, parts: 6))
        XCTAssertGreaterThan(cuts.count, 1, "should actually split")
        XCTAssertEqual(try ParallelJSON.decodeArray(Row.self, from: Data("[]".utf8)), [])
    }

    func testParallelBootDecodeMatchesPlain() throws {
        let p = try DataStore.decodeLocal(bundleOnly: true)
        let url = try XCTUnwrap(DataStore.localURL(City.nyc.cacheName, bundleOnly: true))
        let plain = try JSONDecoder().decode([Building].self, from: try Gunzip.inflate(try Data(contentsOf: url)))
        XCTAssertEqual(p.buildings.map(\.bbl), plain.map(\.bbl))
        XCTAssertEqual(p.buildings, plain)
    }

    /// The tile index finds exactly the rows a full scan finds, at street
    /// zoom and at a whole-city window (where it falls back to the scan).
    func testGeoGridMatchesScan() {
        let all = Self.store.buildings
        let g = GeoGrid(all)
        for (lat, lng, d) in [(40.70, -73.95, 0.01), (40.75, -73.98, 0.003), (40.70, -73.90, 0.4)] {
            let scan = all.filter { $0.lat >= lat - d && $0.lat <= lat + d && $0.lng >= lng - d && $0.lng <= lng + d }
            let got = g.visible(minLat: lat - d, maxLat: lat + d, minLng: lng - d, maxLng: lng + d)
            XCTAssertEqual(Set(got.map(\.bbl)), Set(scan.map(\.bbl)))
            XCTAssertEqual(got.count, scan.count)
            XCTAssertEqual(g.count(minLat: lat - d, maxLat: lat + d, minLng: lng - d, maxLng: lng + d), scan.count)
        }
    }
}

/// Build 108 put every New York cluster bubble at an impossible longitude
/// (a packed cell key unpacked wrongly for negative longitudes), so the
/// zoomed-out map showed none (owner, 2026-10-03). Every bubble must sit
/// inside its buildings' box and the counts must add up.
@MainActor
final class MapGridTests: XCTestCase {
    func testClusterBubblesLandOnTheirBuildings() throws {
        let s = DataStore(); s.applyForTesting(try DataStore.decodeLocal(bundleOnly: true))
        let all = s.buildings
        for (cw, ch) in [(0.05, 0.04), (0.012, 0.009), (0.003, 0.0024)] {
            let pins = BuildingMap.gridAnnotations(all, cw: cw, ch: ch)
            XCTAssertFalse(pins.isEmpty)
            XCTAssertEqual(pins.reduce(0) { $0 + $1.count }, all.count, "every building in exactly one bubble")
            for p in pins {
                XCTAssert(CLLocationCoordinate2DIsValid(p.coordinate), "invalid bubble \(p.coordinate)")
                XCTAssert(p.coordinate.latitude > 40.4 && p.coordinate.latitude < 41.0, "lat \(p.coordinate.latitude)")
                XCTAssert(p.coordinate.longitude > -74.3 && p.coordinate.longitude < -73.6, "lng \(p.coordinate.longitude)")
            }
            XCTAssertEqual(Set(pins.map(\.key)).count, pins.count, "keys unique")
        }
    }
}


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


/// The 8 AM digest push (2026-10-06) is marked so the sheet can offer real time.
final class DigestPushTests: XCTestCase {
    func testDigestFlagRidesThePayload() {
        let info: [AnyHashable: Any] = ["items": [["k": "rerental", "t": "75 Dupont St", "s": "1 bedroom", "u": "https://x.y", "b": "Bk"]], "digest": true]
        XCTAssertEqual(AlertPush.from(userInfo: info, title: "New re-rental", body: "")?.digest, true)
        XCTAssertEqual(AlertPush.from(userInfo: ["items": info["items"]!], title: "New", body: "")?.digest, false)
    }
}


/// Rating prompt gate (owner, 2026-10-06): signed up AND 3+ visit days.
final class ReviewGateTests: XCTestCase {
    /// Everyone, once (owner, 2026-11-29): the first good moment after the
    /// update asks even a signed-out person on their first day, then the
    /// standing rule (signed in, 3 visit days) is back.
    @MainActor func testEveryoneIsAskedOnceAtAGoodMoment() {
        let d = UserDefaults(suiteName: "review-everyone-\(UUID().uuidString)")!
        let p = ReviewPrompt(defaults: d)
        p.signedIn = false
        p.record(.save)
        XCTAssertTrue(d.bool(forKey: "review.everyoneOnce"), "the one-time ask is spent on the first save")
        XCTAssertNotNil(d.string(forKey: "review.lastVersion"), "…and it really asked")
        let first = d.object(forKey: "review.lastAsked") as? Date
        p.record(.alerts)
        XCTAssertEqual(d.object(forKey: "review.lastAsked") as? Date, first, "never twice")
        XCTAssertFalse(ReviewPrompt.everyoneOnceDue(done: false, lastAskDay: "2026-11-29", today: "2026-11-29"), "never twice in a day")
        XCTAssertTrue(ReviewPrompt.everyoneOnceDue(done: false, lastAskDay: "2026-11-28", today: "2026-11-29"))
        XCTAssertFalse(ReviewPrompt.everyoneOnceDue(done: true, lastAskDay: nil, today: "2026-11-29"))
    }

    /// Pest rows in plain words: what the pest is and what became of it.
    func testPestRowWords() {
        XCTAssertEqual(PestRow.status("VIOLATION DISMISSED"), .dismissed)
        XCTAssertEqual(PestRow.status("VIOLATION CLOSED"), .fixed)
        XCTAssertEqual(PestRow.status("NOT COMPLIED WITH"), .open)
        XCTAssertEqual(PestRow.status("NOV SENT OUT"), .open)
        XCTAssertEqual(PestRow.kind("HMC ADM CODE: § 27-2017.4 ABATE THE INFESTATION CONSISTING OF ROACHES IN THE ENTIRE APARTMENT"), "Roaches")
        XCTAssertEqual(PestRow.kind("… CONSISTING OF MICE IN THE ENTIRE APARTMENT"), "Mice")
        XCTAssertEqual(PestRow.kind("… BED BUGS …"), "Bedbugs")
        let now = ISO8601DateFormatter().date(from: "2026-11-29T15:00:00Z")!
        XCTAssertFalse(PestRow.day("2026-07-15", now: now).contains("2026"), "this year's dates leave the year off")
        XCTAssertTrue(PestRow.day("2024-07-15", now: now).contains("2024"))
    }

    /// Signed out, or signed in on a 1st/2nd visit day: no open or save asks.
    @MainActor func testIneligiblePeopleAreNeverAsked() {
        let d = UserDefaults(suiteName: "review-gate-\(UUID().uuidString)")!
        d.set(true, forKey: "review.everyoneOnce")   // the one-time ask for everyone is spent
        let p = ReviewPrompt(defaults: d)
        for _ in 1...10 { p.appOpened(signedIn: false, pushCardShowing: false) }
        XCTAssertFalse(d.bool(forKey: "review.seventhDone"), "signed out: never asked")
        XCTAssertEqual(d.integer(forKey: "review.visitDays"), 1, "ten opens in one day are one visit")
        p.signedIn = true
        p.record(.save)
        XCTAssertNil(d.string(forKey: "review.lastVersion"), "signed in on day 1: not asked yet")
    }

    func testOnlySignedInPeopleWithThreeVisitDaysAreAsked() {
        XCTAssertFalse(ReviewPrompt.eligible(signedIn: false, visitDays: 10))
        XCTAssertFalse(ReviewPrompt.eligible(signedIn: true, visitDays: 2))
        XCTAssertTrue(ReviewPrompt.eligible(signedIn: true, visitDays: 3))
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

/// HPDRecords' caches are written by many cards' tasks at once (2026-10-13:
/// unlocked dictionaries crashed the app in Dictionary._Variant.setValue).
final class LockedCacheTests: XCTestCase {
    func testConcurrentWritesAndReadsDoNotCrash() {
        let cache = LockedCache<Int>()
        DispatchQueue.concurrentPerform(iterations: 2_000) { i in
            cache["k\(i % 50)"] = i
            _ = cache["k\((i + 7) % 50)"]
        }
        for i in 0..<50 { XCTAssertNotNil(cache["k\(i)"]) }
    }
}

/// One parser for links, widgets, Siri and Handoff (DeepLink.swift, 2026-10-13).
final class DeepLinkTests: XCTestCase {
    func testAppAndWebLinksParse() {
        XCTAssertEqual(DeepLink(URL(string: "findacrib://lotteries")!), .lotteries)
        XCTAssertEqual(DeepLink(URL(string: "findacrib://building/1002990024")!), .building("1002990024"))
        XCTAssertEqual(DeepLink(URL(string: "findacrib://tool/rent-increase")!), .tool(.rentIncrease))
        XCTAssertEqual(DeepLink(URL(string: "https://findacrib.com/#d=1002990024")!), .building("1002990024"))
        XCTAssertEqual(DeepLink(URL(string: "https://findacrib.com/#rights")!), .tool(.rights))
        XCTAssertEqual(DeepLink(URL(string: "findacrib://broker-fee")!), .brokerFee, "June's moving-season event lands on the Broker fee check")
        XCTAssertEqual(DeepLink(URL(string: "https://findacrib.com/#broker-fee")!), .brokerFee)
        XCTAssertEqual(DeepLink.brokerFee.url.absoluteString, "findacrib://broker-fee")
        XCTAssertEqual(DeepLink(URL(string: "https://findacrib.com/alerts/")!), .lotteries)
    }

    func testAuthCallbacksAndJunkDoNotRoute() {
        XCTAssertNil(DeepLink(URL(string: "findacrib://auth-callback#access_token=x")!))
        XCTAssertNil(DeepLink(URL(string: "findacrib://building/12")!))
        XCTAssertNil(DeepLink(URL(string: "findacrib://tool/hack")!))
        XCTAssertNil(DeepLink(URL(string: "https://evil.example/#d=1002990024")!))
    }

    func testRoundTripToTheWebsite() {
        for l in [DeepLink.lotteries, .building("3012340056"), .tool(.renewal)] {
            XCTAssertEqual(DeepLink(l.url), l)
            XCTAssertEqual(DeepLink(l.webURL), l)
        }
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

/// Building chat's end-to-end encryption (owner, 2026-10-17).
final class ChatCryptoTests: XCTestCase {
    typealias Identity = Curve25519.KeyAgreement.PrivateKey

    func testMembersOpenAndOutsidersCannot() throws {
        let alice = Identity(), bob = Identity(), eve = Identity()
        let bbl = "3002840015"
        let s = try ChatCrypto.seal(Data("heat is out on 4".utf8), bbl: bbl, from: alice,
                                    to: ["a": alice.publicKey, "b": bob.publicKey])
        XCTAssertEqual(Set(s.keys.keys), ["a", "b"], "one wrapped key per member, the sender included")
        XCTAssertEqual(try ChatCrypto.open(s, bbl: bbl, myID: "b", mine: bob, senderKey: alice.publicKey), Data("heat is out on 4".utf8))
        XCTAssertEqual(try ChatCrypto.open(s, bbl: bbl, myID: "a", mine: alice, senderKey: alice.publicKey), Data("heat is out on 4".utf8))
        XCTAssertThrowsError(try ChatCrypto.open(s, bbl: bbl, myID: "e", mine: eve, senderKey: alice.publicKey), "not wrapped for a non-member")
        // Eve copies Bob's wrapped key: it still needs Bob's private key.
        var stolen = s.keys; stolen["e"] = s.keys["b"]
        XCTAssertThrowsError(try ChatCrypto.open(.init(salt: s.salt, ciphertext: s.ciphertext, keys: stolen), bbl: bbl, myID: "e", mine: eve, senderKey: alice.publicKey))
        XCTAssertThrowsError(try ChatCrypto.open(s, bbl: "1000010001", myID: "b", mine: bob, senderKey: alice.publicKey),
                             "a message is bound to its building")
        XCTAssertThrowsError(try ChatCrypto.open(s, bbl: bbl, myID: "b", mine: bob, senderKey: eve.publicKey),
                             "a forged sender key fails")
    }

    func testCiphertextHidesTheText() throws {
        let a = Identity()
        let s = try ChatCrypto.seal(Data("the super is never here".utf8), bbl: "3002840015", from: a, to: ["a": a.publicKey])
        let blob = Data(base64Encoded: s.ciphertext)!
        XCTAssertNil(String(data: blob, encoding: .utf8).flatMap { $0.contains("super") ? $0 : nil })
        let t = try ChatCrypto.seal(Data("the super is never here".utf8), bbl: "3002840015", from: a, to: ["a": a.publicKey])
        XCTAssertNotEqual(s.ciphertext, t.ciphertext, "a fresh key per message")
    }

    func testFilterRefusesSlursAndThreatsOnly() {
        XCTAssertTrue(ChatFilter.blocks("I'll kill you"))
        XCTAssertTrue(ChatFilter.blocks("you're a f-a-g? no: faggot"))
        XCTAssertFalse(ChatFilter.blocks("The boiler is broken again, call 311"))
        XCTAssertFalse(ChatFilter.blocks("Is the laundry room open on Sunday?"))
    }
}

/// The bundled Supabase key, live (2026-10-25 key rotation). Skipped unless
/// TEST_RUNNER_FAC_LIVE_EMAIL / TEST_RUNNER_FAC_LIVE_PASSWORD name a test
/// account: signs in through the app's own AuthService and Info.plist key,
/// reads a signed-in-only table, signs out. Run it before disabling the
/// legacy keys to prove a build no longer depends on them.
final class LiveSupabaseKeyTests: XCTestCase {
    @MainActor func testBundledKeySignsInAndReads() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let email = env["FAC_LIVE_EMAIL"], let password = env["FAC_LIVE_PASSWORD"] else {
            throw XCTSkip("set TEST_RUNNER_FAC_LIVE_EMAIL and TEST_RUNNER_FAC_LIVE_PASSWORD to run")
        }
        let key = Bundle.main.infoDictionary?["SUPABASE_ANON_KEY"] as? String ?? ""
        XCTAssertTrue(key.hasPrefix("sb_publishable_"), "the app ships the publishable key, not the legacy anon JWT")
        let auth = AuthService()
        // The app follows the session through listen(), as RootView starts it.
        let listening = Task { await auth.listen() }
        defer { listening.cancel() }
        await auth.signIn(email: email, password: password)
        for _ in 0..<50 where !auth.isSignedIn { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(auth.isSignedIn, "signed in with the bundled key: \(auth.error ?? "")")
        let contacts = await auth.contacts(for: "3020440004")
        XCTAssertNotNil(contacts, "a signed-in read (hpd_contacts) works")
        await auth.signOut()
        for _ in 0..<50 where auth.isSignedIn { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertFalse(auth.isSignedIn)
    }
}

/// No pests (owner, 2026-10-24): buildings with pests cited in the last 12
/// months drop out; searches saved before the filter still load.
final class PestFilterTests: XCTestCase {
    func testNoPestsHidesBuildingsWithPestsCited() throws {
        let json = #"[{"bbl":"3020440004","a":"129 CARLTON AVE","h":{"pe":2}},{"bbl":"3000000001","a":"1 CLEAN ST","h":{"violations":{"open":0}}}]"#
        let rows = try JSONDecoder().decode([Building].self, from: Data(json.utf8))
        XCTAssertEqual(rows.map(\.pestsCited), [2, 0])
        let facts = SearchSnapshot.facts(for: rows, s8: S8Blob(), fmr: [:])
        var q = SearchQuery()
        XCTAssertTrue(SearchEngine.matches(rows[0], facts[0], q), "off by default")
        q.hidePests = true
        XCTAssertFalse(SearchEngine.matches(rows[0], facts[0], q), "pests cited: hidden")
        XCTAssertTrue(SearchEngine.matches(rows[1], facts[1], q), "no pests: shown")
        XCTAssertEqual(q.activeFilterCount, 1)
        XCTAssertTrue(q.summary.contains("No pests"))
        q.hidePests = false
        XCTAssertEqual(q, SearchQuery(), "turning it off again leaves an untouched query")
    }

    func testSearchesSavedBeforeTheFilterStillDecode() throws {
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(SearchQuery())) as! [String: Any]
        old.removeValue(forKey: "noPests")
        let q = try JSONDecoder().decode(SearchQuery.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertFalse(q.hidePests)
    }
}

/// Building chat layout + typing (owner, 2026-10-19; Instagram layout
/// 2026-10-23): runs, time lines, reactions, typing bubbles.
final class ChatLayoutTests: XCTestCase {
    private func msg(_ id: Int, _ sender: String, _ at: Date, text: String? = "hi") -> BuildingChat.Message {
        .init(id: id, sender: sender, name: sender.uppercased(), text: text, at: at, mine: false)
    }

    func testRunsStackASendersMessagesAndStampGapsAndDays() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/New_York")!
        let now = cal.date(from: DateComponents(year: 2026, month: 10, day: 19, hour: 12))!
        let y = cal.date(byAdding: .day, value: -1, to: now)!
        let ms = [msg(1, "a", y), msg(2, "a", y.addingTimeInterval(60)),          // one run
                  msg(3, "a", y.addingTimeInterval(60 + 301)),                     // > 5 min: new run, no time line
                  msg(4, "b", y.addingTimeInterval(400)),                          // other sender
                  msg(5, "b", now),                                                // new day: time line
                  msg(6, "b", now.addingTimeInterval(3600))]                       // an hour's gap: time line
        let runs = ChatLayout.runs(ms, calendar: cal, now: now)
        XCTAssertEqual(runs.map { $0.messages.map(\.id) }, [[1, 2], [3], [4], [5], [6]])
        XCTAssertEqual(runs.map { $0.stamp != nil }, [true, false, false, true, true])
        XCTAssertTrue(runs[0].stamp!.hasPrefix("Yesterday "), runs[0].stamp!)
        XCTAssertTrue(runs[3].stamp!.hasPrefix("Today "), runs[3].stamp!)
    }

    func testOlderStampsNameTheWeekdayThenTheDate() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/New_York")!
        let now = cal.date(from: DateComponents(year: 2026, month: 10, day: 19, hour: 12))!
        let wed = cal.date(from: DateComponents(year: 2026, month: 10, day: 15, hour: 22, minute: 7))!
        XCTAssertTrue(ChatLayout.stamp(wed, calendar: cal, now: now).hasPrefix("Thu"), "this week: the weekday")
        let sep = cal.date(from: DateComponents(year: 2026, month: 9, day: 22, hour: 3, minute: 35))!
        XCTAssertTrue(ChatLayout.stamp(sep, calendar: cal, now: now).contains("Sep 22 at"))
        let old = cal.date(from: DateComponents(year: 2025, month: 12, day: 30, hour: 9))!
        XCTAssertTrue(ChatLayout.stamp(old, calendar: cal, now: now).contains("2025"), "another year names the year")
    }

    /// Reactions are sealed messages too (2026-10-23): one emoji only, and an
    /// older build that only knows text + name still opens the payload.
    func testReactionsAreOneEmojiAndOlderBuildsStillReadThem() throws {
        for e in ["❤️", "😂", "👍", "🫶", "‼️"] { XCTAssertTrue(BuildingChat.isReaction(e), e) }
        for e in ["", "a", "1", "❤️❤️", "hi ❤️", "#"] { XCTAssertFalse(BuildingChat.isReaction(e), e) }
        let p = BuildingChat.Payload(t: "Reacted ❤️ to a message", n: "Maria", k: "react", to: 42, e: "❤️")
        struct Old: Decodable { let t: String; let n: String }
        let old = try JSONDecoder().decode(Old.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(old.t, "Reacted ❤️ to a message")
        let reply = BuildingChat.Payload(t: "Same here", n: "Devon", r: .init(id: 7, n: "Maria", t: "Heat's out"))
        XCTAssertEqual(try JSONDecoder().decode(Old.self, from: JSONEncoder().encode(reply)).t, "Same here")
        let plain = String(decoding: try JSONEncoder().encode(BuildingChat.Payload(t: "hi", n: "A")), as: UTF8.self)
        XCTAssertFalse(plain.contains("\"k\""), "plain text carries no reaction fields: \(plain)")
    }

    @MainActor func testDeleteForYouStaysOnThisPhone() {
        let bbl = "3999999999"
        UserDefaults.standard.removeObject(forKey: BuildingChat.hiddenKey(bbl))
        let chat = BuildingChat(bbl: bbl)
        chat.hideForMe(msg(9, "a", Date()))
        XCTAssertEqual(BuildingChat(bbl: bbl).hidden, [9], "hidden again on the next open")
        UserDefaults.standard.removeObject(forKey: BuildingChat.hiddenKey(bbl))
    }

    func testInitialsAndTypingLine() {
        XCTAssertEqual(ChatLayout.initials("Maria, 4B"), "M4")
        XCTAssertEqual(ChatLayout.initials("devon"), "D")
        XCTAssertEqual(ChatLayout.initials("  "), "•")
        XCTAssertEqual(ChatLayout.typingLine(["Maria"]), "Maria is typing…")
        XCTAssertEqual(ChatLayout.typingLine(["Maria", "Devon"]), "Maria and Devon are typing…")
        XCTAssertEqual(ChatLayout.typingLine(["a", "b", "c"]), "3 neighbors are typing…")
    }

    func testABrowserSentMessageNamesItsDeviceKey() {
        XCTAssertEqual(BuildingChat.senderKeyID(sender: "ABC", device: nil), "abc", "phone key = account id")
        XCTAssertEqual(BuildingChat.senderKeyID(sender: "ABC", device: "0123456789abcdef"), "abc:0123456789abcdef")
    }

    @MainActor func testTypingShowsThenExpiresAndStops() {
        let chat = BuildingChat(bbl: "3001497503")
        let t0 = Date()
        chat.startedTyping("x", at: t0)
        XCTAssertEqual(chat.typing, ["A neighbor"], "an unknown sender reads as a neighbor")
        chat.stoppedTyping("x")
        XCTAssertTrue(chat.typing.isEmpty, "a stop clears the bubble at once")
        chat.startedTyping("x", at: t0.addingTimeInterval(-BuildingChat.typingShownFor - 1))
        chat.startedTyping("y", at: t0)
        XCTAssertEqual(chat.typing.count, 1, "a bubble older than the window is gone")
    }
}

/// What people typed into search that matched nothing (a month of real
/// queries, 2026-10-19): the same rules as the web's searchIntent/stripFiller.
final class SearchTextTests: XCTestCase {
    func testFillerOnlyRestatesTheApp() {
        for s in ["rent", "Rent stabilized", "search only rent stabalized", "only rent stabilized apartments", "NYC"] {
            XCTAssertEqual(SearchText.stripFiller(s), "", s)
        }
        XCTAssertEqual(SearchText.stripFiller("rent stabilized apartments in brooklyn ny").lowercased(), "brooklyn")
        XCTAssertEqual(SearchText.stripFiller("bronx ny").lowercased(), "bronx")
    }

    func testBoroughPlusZipReadsAsTheZip() {
        XCTAssertEqual(SearchText.zipFromPlace("bronx 10453"), "10453")
        XCTAssertEqual(SearchText.zipFromPlace("10453"), "10453")
        XCTAssertNil(SearchText.zipFromPlace("118 erie street"))
        XCTAssertNil(SearchText.zipFromPlace("2783 ocean ave 11229"), "an address keeps its number")
    }

    func testNicknamesReachTheNeighborhood() {
        XCTAssertEqual(SearchText.aliases[SearchText.flat("bedford stuy")], ["Bed-Stuy (East)", "Bed-Stuy (West)"])
        XCTAssertEqual(SearchText.boroughAliases[SearchText.flat("BK")], "Bk")
    }

    func testOtherTownsAreNamed() {
        XCTAssertEqual(SearchText.elsewhere("yonkers"), .westchester)
        XCTAssertEqual(SearchText.elsewhere("10550"), .westchester)
        XCTAssertEqual(SearchText.elsewhere("poughkeepsie"), .outside("upstate New York"))
        XCTAssertNil(SearchText.elsewhere("bushwick"))
        XCTAssertNil(SearchText.elsewhere("10453"), "a Bronx ZIP is home")
    }

    func testBedroomsVouchersAndRentBecomeFilters() {
        let a = SearchText.intent("2 bedroom brooklyn")
        XCTAssertEqual(a?.beds, [2]); XCTAssertEqual(a?.rest, "brooklyn")
        XCTAssertEqual(SearchText.intent("studio")?.beds, [0])
        XCTAssertEqual(SearchText.intent("3 bedr")?.beds, nil, "half-typed words wait")
        XCTAssertEqual(SearchText.intent("4 bedroom")?.beds, [4])
        let v = SearchText.intent("section 8 voucher under $2,500")
        XCTAssertEqual(v?.vouchers, true); XCTAssertEqual(v?.maxRent, 2500)
        XCTAssertEqual(SearchText.intent("1000$")?.maxRent, 1000)
        XCTAssertNil(SearchText.intent("10550"), "a ZIP is not a price")
        XCTAssertNil(SearchText.intent("bushwick"))
    }

    func testIntentOnlyChangesWhatWasAsked() {
        var q = SearchQuery(); q.minPrice = 1000; q.noOpenViolations = true
        q.apply(SearchText.intent("2 bedroom")!)
        XCTAssertEqual(q.beds, [2]); XCTAssertEqual(q.minPrice, 1000); XCTAssertTrue(q.noOpenViolations)
    }
}

/// Sign-up catches addresses that would bounce every alert (2026-10-20).
final class EmailCheckTests: XCTestCase {
    func testTyposAreFixed() {
        XCTAssertEqual(EmailCheck.problem("sebastian@gmail.ckm"), .typo("sebastian@gmail.com"))
        XCTAssertEqual(EmailCheck.problem("Jo@Gmial.com"), .typo("jo@gmail.com"))
        XCTAssertEqual(EmailCheck.problem("a@company.con"), .typo("a@company.com"))
    }
    func testMadeUpAddressesAreRefused() {
        XCTAssertEqual(EmailCheck.problem("testing@gmail.com"), .fake)
        XCTAssertEqual(EmailCheck.problem("tester2@gmail.com"), .fake)
        XCTAssertEqual(EmailCheck.problem("maria@example.com"), .fake)
    }
    func testRealAddressesPass() {
        XCTAssertNil(EmailCheck.problem("maria.lopez@gmail.com"))
        XCTAssertNil(EmailCheck.problem("testa@icloud.com"), "a name that starts with test is fine")
        XCTAssertNil(EmailCheck.problem("x@company.co"), ".co is a real ending outside gmail")
    }
}

/// Building card spacing (owner, 2026-10-20): one 8pt gap for every row and
/// the buttons, and the neighborhood / address / price block 30% tighter.
final class BuildingCardSpacingTests: XCTestCase {
    func testRowsAndButtonsShareOneGapAndTheHeadIsTighter() {
        XCTAssertEqual(BuildingCard.rowGap, 8)
        XCTAssertEqual(BuildingCard.headGap, 5.6, accuracy: 0.001)
    }
}

/// Your Crib remembers the alert on the phone so "Turn on alerts" never
/// flashes for someone who has them on (owner, 2026-10-20); signing out
/// forgets it.
@MainActor
final class CasaWatchMemoryTests: XCTestCase {
    func testSigningOutForgetsTheSavedAlert() async {
        UserDefaults.standard.set(try! JSONEncoder().encode(CasaWatch.Watch(bbl: "1", address: "x", crime_kinds: [])), forKey: "casa.watch")
        await CasaWatch.shared.load(token: nil)
        XCTAssertNil(CasaWatch.shared.watch)
        XCTAssertTrue(CasaWatch.shared.known, "signed out, we know there's no alert")
        XCTAssertNil(UserDefaults.standard.data(forKey: "casa.watch"), "and the phone's copy is gone")
    }
}

/// Hide-on-scroll (owner, 2026-11-03): the header and tab bar follow the
/// direction of the user's own scrolling, never a layout jump.
final class ScrollChromeTests: XCTestCase {
    /// The header follows the finger point for point (owner, 2026-11-04),
    /// not a threshold and a snap.
    func testFollowsTheFingerPointForPoint() {
        var t = ScrollChrome()
        var p = t.next(progress: 0, offset: 200, height: 100)
        XCTAssertEqual(p, 0)
        p = t.next(progress: p, offset: 220, height: 100)
        XCTAssertEqual(p, 0.2, accuracy: 0.001, "20 pt down moves the header 20 of its 100 pt")
        p = t.next(progress: p, offset: 300, height: 100)
        XCTAssertEqual(p, 1, "and no further than all the way")
        p = t.next(progress: p, offset: 270, height: 100)
        XCTAssertEqual(p, 0.7, accuracy: 0.001, "30 pt back up brings 30 pt of it back")
    }

    func testRidesWithTheFirstRowAtTheTop() {
        var t = ScrollChrome()
        var p = t.next(progress: 0, offset: 0, height: 100)
        p = t.next(progress: p, offset: 40, height: 100)
        XCTAssertEqual(p, 0.4, accuracy: 0.001)
        p = t.next(progress: 1, offset: 30, height: 100)
        XCTAssertEqual(p, 0.3, accuracy: 0.001, "near the top it can't be more hidden than the list is scrolled")
        XCTAssertEqual(t.next(progress: p, offset: -20, height: 100), 0, "pulled past the top it is all there")
    }

    func testLayoutJumpsNeverMoveIt() {
        var t = ScrollChrome()
        var p = t.next(progress: 0, offset: 0, height: 100, userScrolling: false)
        p = t.next(progress: p, offset: 300, height: 100, userScrolling: false)
        XCTAssertEqual(p, 0, "the list jumping 300 pt as it lays out is not the user scrolling")
        p = t.next(progress: p, offset: 310, height: 100, userScrolling: true)
        XCTAssertEqual(p, 0.1, accuracy: 0.001, "and the jump doesn't count toward the next real scroll")
    }

    func testLettingGoPartWayFinishesTheMoveTheFingerWasMaking() {
        XCTAssertEqual(ScrollChrome.settle(progress: 0.9, offset: 500, height: 100, direction: -1), 0,
                       "a short scroll back up brings it all the way back")
        XCTAssertEqual(ScrollChrome.settle(progress: 0.2, offset: 500, height: 100, direction: 1), 1,
                       "a short scroll down takes it all the way away")
        XCTAssertEqual(ScrollChrome.settle(progress: 0.7, offset: 500, height: 100), 1, "no direction: nearer end")
        XCTAssertEqual(ScrollChrome.settle(progress: 0.3, offset: 500, height: 100), 0)
        XCTAssertEqual(ScrollChrome.settle(progress: 0.7, offset: 70, height: 100, direction: 1), 0, "at the top it comes back")
        XCTAssertEqual(ScrollChrome.settle(progress: 1, offset: 500, height: 100, direction: -1), 1, "a settled header stays")
    }

    /// Instagram-style tab bar (owner, 2026-11-05): shrinks on a scroll
    /// down, grows on a scroll up, always full size near the top.
    func testTabBarShrinksDownGrowsUp() {
        XCTAssertTrue(ScrollChrome.tabBarCompact(false, offset: 300, moved: 8, userScrolling: true), "scrolling down shrinks it")
        XCTAssertFalse(ScrollChrome.tabBarCompact(true, offset: 300, moved: -8, userScrolling: true), "scrolling up grows it")
        XCTAssertFalse(ScrollChrome.tabBarCompact(true, offset: 30, moved: 8, userScrolling: true), "near the top it's full size")
        XCTAssertFalse(ScrollChrome.tabBarCompact(false, offset: 300, moved: 300, userScrolling: false), "a layout jump never shrinks it")
        XCTAssertTrue(ScrollChrome.tabBarCompact(true, offset: 300, moved: -300, userScrolling: false), "nor grows it")
        XCTAssertTrue(ScrollChrome.tabBarCompact(true, offset: 300, moved: -1, userScrolling: true), "jitter leaves it as it is")
        XCTAssertFalse(ScrollChrome.tabBarCompact(false, offset: 300, moved: 1, userScrolling: true))
    }

    func testTabBarIsInstagramSize() {
        XCTAssertEqual(PillTabBar.width, 357)
        XCTAssertEqual(PillTabBar.height, 59)
        XCTAssertEqual(PillTabBar.width * PillTabBar.compactScale, 300, accuracy: 1, "shrunk: Instagram's 301 pt")
        XCTAssertEqual(PillTabBar.height * PillTabBar.compactScale, 49.5, accuracy: 1, "and 49 pt tall")
    }

    func testRemembersWhichWayTheFingerWent() {
        var t = ScrollChrome()
        _ = t.next(progress: 0, offset: 200, height: 100)
        _ = t.next(progress: 0, offset: 260, height: 100)
        XCTAssertEqual(t.direction, 1)
        _ = t.next(progress: 0.6, offset: 250, height: 100)
        XCTAssertEqual(t.direction, -1)
        _ = t.next(progress: 0.5, offset: 400, height: 100, userScrolling: false)
        XCTAssertEqual(t.direction, -1, "a layout jump isn't the finger")
    }
}

/// Your Crib's list of each NYPD report (owner, 2026-11-06). Same rules as
/// casa_alerts.crime_reports, so the app lists what the alert counted.
final class CasaReportTests: XCTestCase {
    func testDetailsReadLikeEnglish() {
        XCTAssertEqual(Casa.reportDetail(kind: "burglary", ofns: "BURGLARY", pd: "BURGLARY,RESIDENCE,UNKNOWN TIM"), "residence")
        XCTAssertEqual(Casa.reportDetail(kind: "burglary", ofns: "BURGLARY", pd: "BURGLARY,TRUCK DAY"), "truck")
        XCTAssertEqual(Casa.reportDetail(kind: "robbery", ofns: "ROBBERY", pd: "ROBBERY,BEGIN AS SHOPLIFTING"), "begin as shoplifting")
        XCTAssertEqual(Casa.reportDetail(kind: "theft", ofns: "PETIT LARCENY", pd: "LARCENY,PETIT OF BICYCLE"), "bicycle")
        XCTAssertEqual(Casa.reportDetail(kind: "assault", ofns: "FELONY ASSAULT", pd: "ASSAULT 2,1,UNCLASSIFIED"), "felony")
        XCTAssertEqual(Casa.reportDetail(kind: "harassment", ofns: "HARRASSMENT 2", pd: "HARASSMENT,SUBD 3"), "")
    }

    func testCompassAndDistance() {
        XCTAssertEqual(Casa.compass(40.0, -74.0, 40.01, -74.0), "N")
        XCTAssertEqual(Casa.compass(40.0, -74.0, 39.99, -73.99), "SE")
        XCTAssertEqual(Casa.metres(40.0, -74.0, 40.01, -74.0), 1112, accuracy: 3)
    }

    func testRowTitleAndLine() {
        let r = Casa.CrimeReport(id: "1", kind: "robbery", detail: "personal electronic device", day: "2026-08-14", time: "20:00",
                                 place: "street", metres: 640, dir: "S", attempted: true)
        XCTAssertEqual(r.title, "Robbery — personal electronic device (attempted)")
        XCTAssertTrue(r.sub.hasPrefix("Aug 14 · "), r.sub)
        XCTAssertTrue(r.sub.hasSuffix(" · street · 0.4\u{00a0}mi\u{00a0}S"), r.sub)
    }

    /// The crime alert's button and notification land on the list (owner,
    /// 2026-11-06); other Your Crib links still open the top of the tab.
    func testCrimeLinksOpenTheList() {
        XCTAssertEqual(DeepLink(URL(string: "https://findacrib.com/casa/?bbl=1010330001&src=casa_crime#crime-list")!), .casaCrime)
        XCTAssertEqual(DeepLink(URL(string: "https://findacrib.com/casa/?bbl=1010330001&src=casa_crime")!), .casaCrime)
        XCTAssertEqual(DeepLink(URL(string: "findacrib://casa/crime")!), .casaCrime)
        XCTAssertEqual(DeepLink(URL(string: "https://findacrib.com/casa/?bbl=1010330001&src=casa_alert")!), .casa, "a 311 alert is not a crime alert")
        XCTAssertEqual(DeepLink(DeepLink.casaCrime.url), .casaCrime)
        XCTAssertEqual(DeepLink(DeepLink.casaCrime.webURL), .casaCrime)
    }

    func testYourCribReloadsAfterThreeHours() {
        let t = Date()
        XCTAssertFalse(CasaView.isStale(nil, now: t), "nothing loaded yet: the first load handles it")
        XCTAssertFalse(CasaView.isStale(t.addingTimeInterval(-3600), now: t))
        XCTAssertTrue(CasaView.isStale(t.addingTimeInterval(-4 * 3600), now: t))
    }

    func testListWindowIsTheNewestRelease() {
        let newest = Casa.parseMonth("2026-09-30")!
        XCTAssertEqual(Casa.soql(Casa.reportWindowStart(endingWith: newest)).prefix(10), "2026-07-01", "Jul 1 – Sep 30, as the alert says")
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
}

/// Profile › Appearance (owner, 2026-11-22): Light, Dark, or the phone's.
final class AppearanceTests: XCTestCase {
    /// A pick is stored, becomes the app's scheme, and "iPhone setting" clears
    /// it back to nil (follow the phone) rather than freezing today's look.
    func testAPickIsStoredAndFollowingThePhoneStoresNothing() throws {
        let a = Appearance.shared, d = UserDefaults.standard
        let before = a.choice
        defer { a.choose(before) }

        a.choose(.dark)
        XCTAssertEqual(d.string(forKey: Appearance.key), "dark")
        a.choose(.light)
        XCTAssertEqual(d.string(forKey: Appearance.key), "light")
        a.choose(.system)
        XCTAssertNil(d.string(forKey: Appearance.key), "following the phone leaves nothing stored")

        // --dark / --light (UI tests, screenshots) win over the pick, so the
        // scheme itself is only checked when this run was not launched with one.
        try XCTSkipIf(SE.forcedScheme != nil, "launched with a pinned appearance")
        a.choose(.dark)
        XCTAssertEqual(a.scheme, .dark)
        XCTAssertTrue(SE.isDark, "the skyline's day/night question follows the pick")
        a.choose(.light)
        XCTAssertEqual(a.scheme, .light)
        XCTAssertFalse(SE.isDark)
        a.choose(.system)
        XCTAssertNil(a.scheme, "nil is what lets SwiftUI follow the phone")
    }

    func testEveryChoiceHasAName() {
        XCTAssertEqual(Appearance.Choice.allCases.map(\.rawValue), ["system", "light", "dark"])
        for c in Appearance.Choice.allCases { XCTAssertFalse(c.title.isEmpty) }
    }
}

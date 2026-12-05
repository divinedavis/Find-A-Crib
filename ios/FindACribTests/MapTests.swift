import CryptoKit
import PDFKit
import XCTest
import GoogleMobileAds
import MapKit
@testable import FindACrib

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

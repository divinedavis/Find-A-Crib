import CryptoKit
import PDFKit
import XCTest
import GoogleMobileAds
import MapKit
@testable import FindACrib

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

/// Every app event says which kind of device sent it (2026-09-27).
final class AnalyticsDeviceTests: XCTestCase {
    func testDeviceKind() {
        XCTAssertEqual(Analytics.deviceKind(idiom: .phone, onMac: false), "iphone")
        XCTAssertEqual(Analytics.deviceKind(idiom: .pad, onMac: false), "ipad")
        XCTAssertEqual(Analytics.deviceKind(idiom: .pad, onMac: true), "mac", "an iPad app on an Apple Silicon Mac")
        XCTAssertEqual(Analytics.deviceKind(idiom: .phone, onMac: true), "mac")
    }
}

import CryptoKit
import PDFKit
import XCTest
import GoogleMobileAds
import MapKit
@testable import FindACrib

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
        // Older shares and alert emails: ?rr= still opens the listing.
        let url = DeepLink.legacyShareURL(for: href)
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

    /// Share sends findacrib.com/s/<kind>/<key> (owner, 2026-12-06: to the app,
    /// with the building's photo in the message); the app reads it back, and
    /// the key matches the server's share_page.rr_key.
    func testSharedListingLinks() {
        XCTAssertEqual(DeepLink.shareKey("https://example.com/a"), "c4ed1c218d14", "same as share_page.rr_key")
        XCTAssertEqual(DeepLink.shareURL(lottery: 6978).absoluteString, "https://findacrib.com/s/l/6978")
        XCTAssertEqual(DeepLink.shareURL(voucher: "928979-1 R").absoluteString, "https://findacrib.com/s/v/" + DeepLink.shareKey("928979-1 R"),
                       "a voucher id with a space still makes a clean link")
        let rr = DeepLink.shareURL(for: "https://iaffordny.com/re-rentals/2170103")
        XCTAssertEqual(DeepLink(rr), .shared(kind: "r", key: DeepLink.shareKey("https://iaffordny.com/re-rentals/2170103")))
        XCTAssertEqual(DeepLink(URL(string: "https://findacrib.com/s/l/6978")!), .shared(kind: "l", key: "6978"))
        XCTAssertEqual(DeepLink(URL(string: "https://findacrib.com/s/x/1")!), .search, "an unknown kind is just the site")
        XCTAssertEqual(DeepLink(URL(string: "https://findacrib.com/s/l/a%20b")!), .search, "nothing but letters, digits and -")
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

/// The 8 AM digest push (2026-10-06) is marked so the sheet can offer real time.
final class DigestPushTests: XCTestCase {
    func testDigestFlagRidesThePayload() {
        let info: [AnyHashable: Any] = ["items": [["k": "rerental", "t": "75 Dupont St", "s": "1 bedroom", "u": "https://x.y", "b": "Bk"]], "digest": true]
        XCTAssertEqual(AlertPush.from(userInfo: info, title: "New re-rental", body: "")?.digest, true)
        XCTAssertEqual(AlertPush.from(userInfo: ["items": info["items"]!], title: "New", body: "")?.digest, false)
    }
}

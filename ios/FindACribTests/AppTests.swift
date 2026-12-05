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

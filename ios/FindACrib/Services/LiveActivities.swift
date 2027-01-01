import ActivityKit
import Foundation
import Observation

/// Starts and ends Find A Crib's Live Activities (owner, 2026-12-28:
/// "implement all live activities"). The cards and the rule are in
/// Shared/CribLive.swift: a card is only ever about a lottery or home the
/// person saved, or about their own home.
///
/// Every card here is started by the app while it is open, which is the one
/// way Apple lets an app start one without a push (ActivityKit: "you can
/// only start a Live Activity while the app is in the foreground"). So the
/// checks run each time the app comes to the front:
///
///   lastDay   a saved lottery closes today and the deadline is within eight
///             hours (a Live Activity lives eight hours, so not before 4 PM)
///   rerental  a saved building has a unit on today's re-rental list
///   heat      Your Crib has a home, it is heat season, it is evening and
///             tonight's forecast reaches freezing
///   viewing   a viewing time set on a saved building is within eight hours
///   applying  started by the Apply button itself, for a saved lottery
///
/// A card the person swiped away, or closed with its ✕, is not started
/// again: each is remembered by what it was about. Profile › Live Activities turns the lot, or any one
/// kind, off. Nothing here asks for anything on the way in: iOS shows its
/// own "Allow" on the first card.
@MainActor @Observable
final class LiveActivities {
    static let shared = LiveActivities()
    typealias Attr = CribActivityAttributes
    typealias Live = ActivityKit.Activity<CribActivityAttributes>

    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if CommandLine.arguments.contains("--reset-live") {
            for k in defaults.dictionaryRepresentation().keys where k.hasPrefix("live.") { defaults.removeObject(forKey: k) }
        }
        viewings = Self.decode(defaults.data(forKey: Self.viewingsKey)) ?? []
    }

    // MARK: Settings (Profile › Live Activities). All on until switched off.

    static let onKey = "live.on", styleKey = "live.lastDayStyle", shownKey = CribLiveDismissals.shownKey, viewingsKey = "live.viewings.v1"
    static func kindKey(_ k: Attr.Kind) -> String { "live.kind." + k.rawValue }
    private func flag(_ key: String) -> Bool { defaults.object(forKey: key) as? Bool ?? true }

    /// Bumped on every settings change so the settings page redraws.
    private(set) var revision = 0
    var enabled: Bool {
        get { _ = revision; return flag(Self.onKey) }
        set {
            defaults.set(newValue, forKey: Self.onKey); revision += 1
            if !newValue { Task { await endAll() } }
            Task { await syncStartToken() }
        }
    }
    func isOn(_ kind: Attr.Kind) -> Bool { _ = revision; return flag(Self.kindKey(kind)) }
    func set(_ kind: Attr.Kind, on: Bool) {
        defaults.set(on, forKey: Self.kindKey(kind)); revision += 1
        if !on { Task { await end(kind: kind) } }
        if kind == .rerental { Task { await syncStartToken() } }
    }
    /// 0 = countdown bar, 1 = deadline line: the two looks of the last-day card.
    var lastDayStyle: Int {
        get { _ = revision; return defaults.integer(forKey: Self.styleKey) == 1 ? 1 : 0 }
        set { defaults.set(newValue == 1 ? 1 : 0, forKey: Self.styleKey); revision += 1 }
    }
    /// False when Live Activities are off for Find A Crib in the phone's Settings.
    var systemAllows: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    // MARK: Viewings (set on a saved building's page)

    struct Viewing: Codable, Hashable { let bbl: String; let at: Date }
    private(set) var viewings: [Viewing] = []
    func viewing(for bbl: String) -> Date? { viewings.first { $0.bbl == bbl }?.at }
    func setViewing(bbl: String, at: Date?) {
        viewings.removeAll { $0.bbl == bbl }
        if let at { viewings.append(Viewing(bbl: bbl, at: at)) }
        defaults.set(try? JSONEncoder().encode(viewings), forKey: Self.viewingsKey)
        if at == nil { Task { await end(kind: .viewing, key: bbl) } }
    }
    private static func decode(_ d: Data?) -> [Viewing]? { d.flatMap { try? JSONDecoder().decode([Viewing].self, from: $0) } }

    // MARK: What was already shown

    private var shown: [String: Double] {
        get { defaults.dictionary(forKey: Self.shownKey) as? [String: Double] ?? [:] }
        set { defaults.set(newValue, forKey: Self.shownKey) }
    }
    private func wasShown(_ kind: Attr.Kind, _ key: String) -> Bool { shown[kind.rawValue + "|" + key] != nil }
    private func markShown(_ kind: Attr.Kind, _ key: String, now: Date) {
        var s = shown
        s[kind.rawValue + "|" + key] = now.timeIntervalSince1970
        // Sixty days is longer than any lottery or listing stays open.
        let cutoff = now.timeIntervalSince1970 - 60 * 86_400
        shown = s.filter { $0.value >= cutoff }
    }

    // MARK: The rules, as plain functions (LiveActivityTests)

    nonisolated static let life: TimeInterval = 8 * 3600
    nonisolated static var newYork: Calendar {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; return c
    }

    /// 11:59 PM New York time on a feed date ("2026-12-28"): Housing
    /// Connect's deadline is the end of the closing day.
    nonisolated static func deadline(closes: String) -> Date? {
        let p = closes.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return newYork.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 23, minute: 59))
    }

    /// A card may start when its end is ahead and no further than a Live
    /// Activity's eight hours.
    nonisolated static func within(_ end: Date, of now: Date) -> Bool {
        let left = end.timeIntervalSince(now)
        return left > 0 && left <= life
    }

    /// Heat season runs October 1 to May 31 (NYC Housing Maintenance Code).
    nonisolated static func heatSeason(_ now: Date) -> Bool {
        let m = newYork.component(.month, from: now)
        return m >= 10 || m <= 5
    }

    /// The heat card covers 6 PM to 6 AM and starts in the evening: from
    /// 4 PM, so the night is inside the card's eight hours and the four more
    /// iOS keeps it on the Lock Screen.
    nonisolated static func heatEvening(_ now: Date) -> Bool { newYork.component(.hour, from: now) >= 16 }

    /// Freezing or colder at some hour tonight.
    nonisolated static func heatCold(_ temps: [Int]) -> Bool { (temps.min() ?? 99) <= 32 }

    /// 6 PM today and 6 AM tomorrow, New York time.
    nonisolated static func night(_ now: Date) -> (start: Date, end: Date) {
        let day = newYork.startOfDay(for: now)
        return (day.addingTimeInterval(18 * 3600), day.addingTimeInterval(30 * 3600))
    }

    /// Thirteen temperatures, 6 PM to 6 AM, from an hourly forecast. The
    /// forecast starts at the current hour, so hours already gone repeat the
    /// first one known; nil when it does not reach the morning.
    nonisolated static func tonight(_ periods: [(start: Date, temp: Int)], now: Date) -> [Int]? {
        let n = night(now)
        var byHour: [Int: Int] = [:]
        for p in periods where p.start >= n.start.addingTimeInterval(-60) && p.start <= n.end.addingTimeInterval(60) {
            byHour[Int((p.start.timeIntervalSince(n.start) / 3600).rounded())] = p.temp
        }
        guard let first = byHour.keys.min(), byHour[12] != nil else { return nil }
        var out: [Int] = []
        var last = byHour[first]!
        for h in 0...12 { last = byHour[h] ?? last; out.append(last) }
        return out
    }

    /// A viewing counts from eight hours before to half an hour after.
    nonisolated static func viewingDue(_ at: Date, now: Date) -> Bool {
        let left = at.timeIntervalSince(now)
        return left > -30 * 60 && left <= life
    }

    /// "Studio|$1,420": one pill per size on the list at that building, the
    /// smallest first, three at most. A listing that prints the income you
    /// must earn instead of a rent gets no number (Featured.moneyKind).
    nonisolated static func pills(_ listings: [FeaturedListing], studio: String, bed: (Int) -> String) -> [String] {
        var seen: [Int: String] = [:]
        for l in listings {
            let n: Int? = (l.beds?.lowercased() == "studio") ? 0 : l.beds.flatMap { Int($0.filter(\.isNumber)) }
            guard let n, seen[n] == nil else { continue }
            let label = n == 0 ? studio : bed(n)
            let rent = (l.moneyKind ?? "rent") == "rent" ? l.moneyLow.map { "$" + $0.formatted(.number.locale(Locale(identifier: "en_US"))) } : nil
            seen[n] = label + "|" + (rent ?? "")
        }
        return seen.keys.sorted().prefix(3).compactMap { seen[$0] }
    }

    /// The building's record for the viewing card. Open violations show to a
    /// signed-in person only, as on the building's page.
    nonisolated static func record(_ b: Building, signedIn: Bool, violations: (Int) -> String, pests: (Int) -> String, noPests: String, listed: String) -> [String] {
        var out: [String] = []
        if signedIn, let open = b.h?.violations?.open { out.append("v|" + violations(open)) }
        if let pe = b.h?.pe, pe > 0 { out.append("p|" + pests(pe)) } else if b.h != nil { out.append("p|" + noPests) }
        out.append("l|" + listed)
        return out
    }

    // MARK: Starting and ending

    private func current(_ kind: Attr.Kind, _ key: String? = nil) -> [Live] {
        Live.activities.filter { a in
            guard a.attributes.kind == kind else { return false }
            if let key, a.attributes.key != key { return false }
            return a.activityState != .dismissed && a.activityState != .ended
        }
    }

    @discardableResult
    private func start(_ a: Attr, stale: Date?, now: Date = Date(), remember: Bool = true) -> Bool {
        guard enabled, isOn(a.kind), systemAllows, current(a.kind, a.key).isEmpty else { return false }
        var a = a
        a.lang = AppLanguage.shared.current
        do {
            _ = try Live.request(attributes: a, content: ActivityContent(state: Attr.ContentState(), staleDate: stale), pushType: nil)
        } catch { return false }
        if remember { markShown(a.kind, a.key, now: now) }
        Analytics.shared.track("live_activity_start", ["kind": a.kind.rawValue])
        return true
    }

    func end(kind: Attr.Kind, key: String? = nil) async {
        for a in Live.activities where a.attributes.kind == kind && (key == nil || a.attributes.key == key) {
            await a.end(nil, dismissalPolicy: .immediate)
        }
    }
    func endAll() async { for a in Live.activities { await a.end(nil, dismissalPolicy: .immediate) } }

    /// For the `--live-status` line UI tests read: the cards up right now,
    /// and whether one is on the shown list (a card closed with its ✕ is).
    var runningCount: Int { Live.activities.filter { $0.activityState == .active || $0.activityState == .stale }.count }
    func remembers(_ kind: Attr.Kind, _ key: String) -> Bool { wasShown(kind, key) }

    /// Run when the app comes to the front. Ends what is over or no longer
    /// saved, then starts what is due.
    func refresh(store: DataStore, activity: Activity, signedIn: Bool, now: Date = Date()) async {
        // UI tests launch with --no-launch-prompt: nothing starts by itself
        // there unless the test asks (--live-on).
        guard !CommandLine.arguments.contains("--no-launch-prompt") || CommandLine.arguments.contains("--live-on") else { return }
        let saved = SavedListings.shared.items
        let savedLotteries = Set(saved.filter { $0.kind == .lottery }.map(\.key))
        let place = (UserDefaults.standard.data(forKey: "casa.place")).flatMap { try? JSONDecoder().decode(Casa.Place.self, from: $0) }

        // Over, or about something no longer saved.
        for a in Live.activities {
            let t = a.attributes
            // A card our server started is remembered like one started here,
            // so swiping it away does not bring it back at the next open.
            if t.kind == .rerental, !wasShown(.rerental, t.key) { markShown(.rerental, t.key, now: now) }
            let gone: Bool = switch t.kind {
            case .lastDay: now > t.end || !savedLotteries.contains(t.key)
            case .applying: now > t.end || !savedLotteries.contains(t.key)
            case .rerental: !activity.isSaved(t.key)
            case .heat: now > t.end || place == nil
            case .viewing: now > t.end.addingTimeInterval(30 * 60) || viewing(for: t.key) == nil || !activity.isSaved(t.key)
            }
            if gone || !enabled || !isOn(t.kind) { await a.end(nil, dismissalPolicy: .immediate) }
        }
        viewings.filter { now > $0.at.addingTimeInterval(30 * 60) || !activity.isSaved($0.bbl) }.forEach { setViewing(bbl: $0.bbl, at: nil) }
        guard enabled, systemAllows else { return }

        // 1 and 2. A saved lottery's last day.
        if isOn(.lastDay) {
            for l in LotteryFeed.shared.all where savedLotteries.contains(String(l.id)) {
                guard let c = l.closes, let end = Self.deadline(closes: c), Self.within(end, of: now), !wasShown(.lastDay, String(l.id)) else { continue }
                start(lastDay(l, end: end, now: now), stale: end, now: now)
            }
        }
        // 3. A re-rental at a saved building (New York's list).
        if isOn(.rerental), store.city.isNYC {
            for bbl in activity.saved {
                guard let b = store.byBBL[bbl], !wasShown(.rerental, bbl) else { continue }
                let hits = store.featured.listings.filter { AddressMatch.matches(address: $0.address, borough: $0.borough, lat: $0.lat, lng: $0.lng, building: b) }
                guard let first = hits.first else { continue }
                start(rerental(b, hits, first: first, now: now), stale: now.addingTimeInterval(Self.life), now: now)
            }
        }
        // 6. A viewing set on a saved building.
        if isOn(.viewing) {
            for v in viewings where Self.viewingDue(v.at, now: now) && activity.isSaved(v.bbl) {
                guard let b = store.byBBL[v.bbl], !wasShown(.viewing, v.bbl + "@" + String(Int(v.at.timeIntervalSince1970))) else { continue }
                if start(viewing(b, at: v.at, signedIn: signedIn, now: now), stale: v.at, now: now, remember: false) {
                    markShown(.viewing, v.bbl + "@" + String(Int(v.at.timeIntervalSince1970)), now: now)
                }
            }
        }
        // 5. A freezing night at their own home.
        if isOn(.heat), place != nil, Self.heatSeason(now), Self.heatEvening(now) {
            let day = LotteryFeed.todayKey(now)
            if !wasShown(.heat, day), let temps = await HeatForecast.tonight(now: now), Self.heatCold(temps) {
                start(heat(temps, day: day, now: now), stale: Self.night(now).end, now: now)
            }
        }
    }

    /// The Apply button on a lottery's page. Only for a lottery they saved.
    func applying(_ l: LotteryFeed.Lottery, now: Date = Date()) {
        guard SavedListings.shared.isSaved(.lottery, String(l.id)) else { return }
        let end = l.closes.flatMap(Self.deadline(closes:)) ?? now.addingTimeInterval(Self.life)
        guard end > now else { return }
        var income: [String] = []
        if let lo = l.income_min, let hi = l.income_max {
            income = [String(localized: "Income \(Formatters.dollars(lo)) to \(Formatters.dollars(hi))")]
        }
        let a = Attr(kind: .applying, key: String(l.id), title: l.name, subtitle: l.borough,
                     link: DeepLink.shared(kind: "l", key: String(l.id)).url.absoluteString,
                     startEpoch: now.timeIntervalSince1970, endEpoch: end.timeIntervalSince1970, lines: income)
        guard enabled, isOn(.applying), systemAllows, current(.applying, a.key).isEmpty else { return }
        var b = a
        b.lang = AppLanguage.shared.current
        // They have just opened the listing: the card starts on step 2.
        if (try? Live.request(attributes: b, content: ActivityContent(state: Attr.ContentState(step: 2), staleDate: min(end, now.addingTimeInterval(Self.life))), pushType: nil)) != nil {
            Analytics.shared.track("live_activity_start", ["kind": Attr.Kind.applying.rawValue])
        }
    }

    // MARK: Started by our server (iOS 17.2+)

    // A re-rental at a building they saved is found by the morning job
    // (pipeline/saved_alerts.py), usually while the app is closed. Since
    // iOS 17.2 the phone gives the app a push-to-start token for exactly
    // that; it is filed against the signed-in account, and the job uses it
    // for that one event and nothing else. Signed out, or with the kind (or
    // everything) switched off, the phone holds no token on the server.

    static let startTokenKey = "live.startToken"
    @ObservationIgnored weak var auth: AuthService?
    @ObservationIgnored private var startTokenTask: Task<Void, Never>?

    func watchStartToken() {
        guard startTokenTask == nil, #available(iOS 17.2, *) else { return }
        startTokenTask = Task { [weak self] in
            for await data in Live.pushToStartTokenUpdates {
                let hex = data.map { String(format: "%02x", $0) }.joined()
                self?.defaults.set(hex, forKey: Self.startTokenKey)
                await self?.syncStartToken()
            }
        }
    }

    /// Whether the server should hold this phone's token right now.
    nonisolated static func wantsServerStart(enabled: Bool, rerentalOn: Bool, signedIn: Bool) -> Bool { enabled && rerentalOn && signedIn }

    /// Files the token, or takes it back. Called when a token arrives, on
    /// sign-in, and when a switch in Profile changes.
    func syncStartToken() async {
        guard let token = defaults.string(forKey: Self.startTokenKey) else { return }
        let session = auth?.session
        let want = Self.wantsServerStart(enabled: enabled, rerentalOn: isOn(.rerental), signedIn: session != nil)
        var body: [String: Any] = ["token": token]
        var req = URLRequest(url: URL(string: "https://findacrib.com/api/push/" + (session == nil ? "live-forget" : "live-start"))!, timeoutInterval: 12)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let session {
            req.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
            body["on"] = want
            body["env"] = PushService.environment
            body["lang"] = AppLanguage.shared.current
            body["build"] = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "?"
        }
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        _ = try? await URLSession.shared.data(for: req)
    }

    /// Sign-out: take the token off the account while the session still works.
    func signingOut() async {
        guard let token = defaults.string(forKey: Self.startTokenKey), let session = auth?.session else { return }
        var req = URLRequest(url: URL(string: "https://findacrib.com/api/push/live-start")!, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["token": token, "on": false])
        _ = try? await URLSession.shared.data(for: req)
    }

    // MARK: Building each card

    func lastDay(_ l: LotteryFeed.Lottery, end: Date, now: Date) -> Attr {
        let rent = (l.rent_low ?? l.rent_high).map { String(localized: "\(l.borough) · from \(Formatters.dollars($0)) a month") } ?? l.borough
        // The bar runs from when the card went up; never a zero-length range.
        return Attr(kind: .lastDay, style: lastDayStyle, key: String(l.id), title: l.name, subtitle: rent,
                    link: DeepLink.shared(kind: "l", key: String(l.id)).url.absoluteString,
                    startEpoch: min(now, end.addingTimeInterval(-60)).timeIntervalSince1970, endEpoch: end.timeIntervalSince1970)
    }

    func rerental(_ b: Building, _ hits: [FeaturedListing], first: FeaturedListing, now: Date) -> Attr {
        let pills = Self.pills(hits, studio: String(localized: "Studio"), bed: { String(localized: "\($0) bed") })
        return Attr(kind: .rerental, key: b.bbl, title: b.address,
                    subtitle: String(localized: "\(b.neighborhood) · first come, first served"),
                    link: DeepLink.rerental(first.href).url.absoluteString,
                    startEpoch: now.timeIntervalSince1970, endEpoch: now.addingTimeInterval(Self.life).timeIntervalSince1970, lines: pills)
    }

    func viewing(_ b: Building, at: Date, signedIn: Bool, now: Date) -> Attr {
        let lines = Self.record(b, signedIn: signedIn,
                                violations: { String(localized: "\($0) open violations") },
                                pests: { String(localized: "\($0) pest violations this year") },
                                noPests: String(localized: "No pest violations this year"),
                                listed: String(localized: "On the rent-stabilized list"))
        return Attr(kind: .viewing, key: b.bbl, title: b.address, subtitle: b.neighborhood,
                    link: DeepLink.building(b.bbl).url.absoluteString,
                    startEpoch: min(now, at.addingTimeInterval(-60)).timeIntervalSince1970, endEpoch: at.timeIntervalSince1970, lines: lines)
    }

    func heat(_ temps: [Int], day: String, now: Date) -> Attr {
        let n = Self.night(now)
        return Attr(kind: .heat, key: day, title: String(localized: "Your Crib"), subtitle: "",
                    link: DeepLink.tool(.repair).url.absoluteString,
                    startEpoch: n.start.timeIntervalSince1970, endEpoch: n.end.timeIntervalSince1970, temps: temps)
    }

    // MARK: Examples (Profile › Live Activities, and `--live-demo <kind>`)

    /// A made-up card of each kind: the address is not a real one.
    static func example(_ kind: Attr.Kind, style: Int = 0, now: Date = Date()) -> Attr {
        let e = now.timeIntervalSince1970
        switch kind {
        case .lastDay:
            return Attr(kind: .lastDay, style: style, key: "example", title: "1 Example Avenue", subtitle: String(localized: "\("Bronx") · from \(Formatters.dollars(1842)) a month"),
                        link: DeepLink.lotteries.url.absoluteString, startEpoch: e - 2 * 3600, endEpoch: e + 5 * 3600 + 760)
        case .rerental:
            return Attr(kind: .rerental, key: "example", title: "1 Example Avenue", subtitle: String(localized: "\("Brooklyn") · first come, first served"),
                        link: DeepLink.lotteries.url.absoluteString, startEpoch: e, endEpoch: e + life,
                        lines: [String(localized: "Studio") + "|$1,420", String(localized: "\(1) bed") + "|$1,690", String(localized: "\(2) bed") + "|$2,050"])
        case .applying:
            return Attr(kind: .applying, key: "example", title: "1 Example Avenue", subtitle: "Bronx",
                        link: DeepLink.lotteries.url.absoluteString, startEpoch: e, endEpoch: e + life,
                        lines: [String(localized: "Income \(Formatters.dollars(68_092)) to \(Formatters.dollars(273_520))")])
        case .heat:
            let n = night(now)
            return Attr(kind: .heat, key: "example", title: String(localized: "Your Crib"), subtitle: "", link: DeepLink.casa.url.absoluteString,
                        startEpoch: n.start.timeIntervalSince1970, endEpoch: n.end.timeIntervalSince1970,
                        temps: [36, 34, 33, 31, 30, 29, 28, 28, 27, 26, 26, 25, 27])
        case .viewing:
            return Attr(kind: .viewing, key: "example", title: "1 Example Avenue", subtitle: "Brooklyn", link: DeepLink.search.url.absoluteString,
                        startEpoch: e - 78 * 60, endEpoch: e + 42 * 60,
                        lines: ["v|" + String(localized: "\(12) open violations"), "p|" + String(localized: "\(3) pest violations this year"),
                                "l|" + String(localized: "On the rent-stabilized list")])
        }
    }

    /// `--live-demo lastDay` (or lastDayLine, rerental, applying, heat,
    /// viewing): starts that example as a real Live Activity, for looking at
    /// the Lock Screen and the island in a simulator.
    func applyLaunchArguments() {
        let args = CommandLine.arguments
        // `--live-end`: clears every card (between captures).
        if args.contains("--live-end") { Task { await endAll() } }
        guard let i = args.firstIndex(of: "--live-demo"), i + 1 < args.count else { return }
        let name = args[i + 1]
        let kind = Attr.Kind(rawValue: name == "lastDayLine" ? "lastDay" : name) ?? .lastDay
        var a = Self.example(kind, style: name == "lastDayLine" ? 1 : 0)
        a.lang = AppLanguage.shared.current
        _ = try? Live.request(attributes: a, content: ActivityContent(state: Attr.ContentState(step: 2), staleDate: nil), pushType: nil)
    }
}

/// Tonight's temperatures for New York from the National Weather Service
/// (api.weather.gov: public, no key, no account). One fixed point, Central
/// Park, for everybody: the heat law speaks of the temperature outside in
/// the city, and asking for one point means no one's home or location is
/// sent anywhere. Kept for the evening once read.
enum HeatForecast {
    static let url = URL(string: "https://api.weather.gov/gridpoints/OKX/34,45/forecast/hourly")!
    private static let storedAs = "live.heat.forecast.v1"

    struct Payload: Decodable {
        struct Properties: Decodable { let periods: [Period] }
        struct Period: Decodable { let startTime: String; let temperature: Int; let temperatureUnit: String? }
        let properties: Properties
    }

    static func parse(_ data: Data) -> [(start: Date, temp: Int)] {
        guard let p = try? JSONDecoder().decode(Payload.self, from: data) else { return [] }
        let iso = ISO8601DateFormatter()
        var out: [(start: Date, temp: Int)] = []
        for period in p.properties.periods {
            guard (period.temperatureUnit ?? "F") == "F", let d = iso.date(from: period.startTime) else { continue }
            out.append((start: d, temp: period.temperature))
        }
        return out
    }

    static func tonight(now: Date = Date()) async -> [Int]? {
        let day = LotteryFeed.todayKey(now)
        if let c = UserDefaults.standard.dictionary(forKey: storedAs), c["day"] as? String == day, let t = c["temps"] as? [Int] { return t }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue("FindACrib-iOS (findacrib.com)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/geo+json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200,
              let temps = LiveActivities.tonight(parse(data), now: now) else { return nil }
        UserDefaults.standard.set(["day": day, "temps": temps], forKey: storedAs)
        return temps
    }
}

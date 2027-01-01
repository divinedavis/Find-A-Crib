import Foundation
import Observation

/// The Lotteries tab (owner, 2026-09-19): the NYC Housing Connect lotteries
/// open in the boroughs an alert subscriber signed up for. The tab shows for
/// everyone; tapping it without a subscription prompts the sign-up.
///
/// Two reads, both from findacrib.com: the person's own alert prefs (session
/// token; the API keys them on the verified email) and the public
/// housing_connect.json the alert dispatcher rewrites every 10 minutes.
/// Nothing new is collected — the prefs are the ones they already gave us.
@Observable @MainActor
final class LotteryFeed {
    static let shared = LotteryFeed()

    struct Lottery: Decodable, Identifiable, Hashable {
        let id: Int
        let name: String
        let borough: String
        let neighborhood: String?
        /// Where it is — for the card's street photo (Look Around).
        let address: String?
        let lat: Double?
        let lng: Double?
        let rent_low: Int?
        let rent_high: Int?
        let income_min: Int?
        let income_max: Int?
        let household_min: Int?
        let household_max: Int?
        let beds: [String]?
        let closes: String?
        let href: String?
        /// The lottery's lead photo from Housing Connect (usually the
        /// developer's rendering), shown instead of the street (2026-11-17).
        var image: String? = nil
        /// Its whole photo set, lead first; nil when it has only the one
        /// (housing_connect.py add_photos, 2026-11-18).
        var images: [String]? = nil
        var imageURLs: [URL] { (images ?? []).compactMap(URL.init(string:)) }
        /// One income range per household size, from HPD's limits, when the
        /// lottery's top is the largest household's limit (housing_connect.py
        /// bands, 2026-11-29); nil otherwise.
        var bands: [Band]? = nil
        /// Washer and dryer, from the city's amenity list for the lottery
        /// (Laundry; housing_connect.py, 2026-12-31). nil: it names neither.
        var laundry: String? = nil
        struct Band: Decodable, Hashable {
            let household: Int
            let income_min: Int?
            let income_max: Int?
        }
    }
    private struct Payload: Decodable { let lotteries: [Lottery] }

    /// A New Jersey drawing (owner, 2026-09-24): a town's affordable rentals or
    /// sales, from the list Affordable Homes New Jersey (CGP&H) publishes. The
    /// source names only the town and the date to join its waiting list by —
    /// units, rents and income limits show only inside a CGP&H profile.
    /// scrape_nj_lotteries.py writes the file once a day.
    struct NJLottery: Decodable, Identifiable, Equatable {
        let id: String
        let town: String
        let county: String?
        let tenure: String      // "rent" or "buy"
        let closes: String?     // nil while "COMING SOON"
        let coming_soon: Bool?
        /// The development behind the drawing ("The Overlook at Van
        /// Emburgh"), from nj/cgph_links.json; nil for a town not curated yet.
        let development: String?
        /// That listing on CGP&H (?lid=), or its rental/ownership listings page.
        let href: String?
        var isRental: Bool { tenure == "rent" }
    }
    private struct NJPayload: Decodable { let lotteries: [NJLottery] }

    /// Subscribed (and not unsubscribed) — the tab shows only when true.
    private(set) var subscribed = false
    /// True once we actually know whether they are subscribed (prefs read, or
    /// signed out). A tap before that must not prompt a real subscriber.
    private(set) var checked = false
    /// The server could not say (429, offline) and there is no remembered
    /// answer: show the list without any alerts box rather than a spinner
    /// (owner, 2026-10-12: the tab spun forever after a 429) or a wrong
    /// "Turn on alerts".
    private(set) var statusUnknown = false
    /// Offer to turn alerts on (the Search and Lotteries banners, the Results
    /// pill) only once we KNOW they are off (owner, 2026-12-01: "the sign up
    /// button appears initially in the search view when the app first
    /// loads"). `subscribed` starts false, so a cold start showed the banner
    /// to every subscriber until their prefs came back, then pulled it away.
    var offersAlertsSignup: Bool { Self.offersSignup(checked: checked, subscribed: subscribed, statusUnknown: statusUnknown) }
    nonisolated static func offersSignup(checked: Bool, subscribed: Bool, statusUnknown: Bool) -> Bool {
        checked && !subscribed && !statusUnknown
    }
    /// Borough codes from the signup: M, Bk, Q, Bx, SI.
    private(set) var boroughs: [String] = []
    /// What the signup alerts on ("lottery", "rerental", "voucher"); empty
    /// when unknown (a remembered answer), read as everything.
    private(set) var kinds: [String] = []
    private(set) var income: Int?
    private(set) var all: [Lottery] = []
    /// Every NJ drawing in the file; `njOpen` drops the ones already closed.
    private(set) var nj: [NJLottery] = []
    var njOpen: [NJLottery] { Self.njFilter(nj, today: Self.todayKey()) }
    private(set) var loadFailed = false
    private(set) var loading = false

    weak var auth: AuthService?

    /// The boroughs the tab shows: a subscriber's own, everyone else all five.
    /// Lotteries and re-rentals are for everyone (owner, 2026-09-30: "people
    /// should be able to see lotteries and rerentals"); alerts need an account.
    var viewBoroughs: [String] { Self.view(subscribed: subscribed, alert: boroughs, picked: pickedBoroughs) }

    /// Boroughs picked in the tab's Filter by someone without alerts (owner,
    /// 2026-12-06: "I should be able to change the borough in this filter for
    /// each tab"); none = all five. Kept on the phone. A subscriber's alert
    /// boroughs, set in the same Filter, come first.
    static let boroughsKey = "lotteries.boroughs"
    private(set) var pickedBoroughs: [String] = LotteryFeed.parseBoroughs(UserDefaults.standard.string(forKey: LotteryFeed.boroughsKey) ?? "")
    func pick(boroughs: Set<String>) {
        pickedBoroughs = Borough.all.map(\.code).filter(boroughs.contains)
        UserDefaults.standard.set(pickedBoroughs.joined(separator: ","), forKey: Self.boroughsKey)
    }
    nonisolated static func parseBoroughs(_ raw: String) -> [String] {
        let got = Set(raw.split(separator: ",").map(String.init))
        return Borough.all.map(\.code).filter(got.contains)
    }
    nonisolated static func view(subscribed: Bool, alert: [String], picked: [String]) -> [String] {
        if subscribed && !alert.isEmpty { return alert }
        return picked.isEmpty ? Borough.all.map(\.code) : picked
    }

    /// Their alerts already cover a re-rental in this borough, so a card
    /// shouldn't offer to sign them up again (owner, 2026-10-29).
    func alertsCover(rerentalIn borough: String?) -> Bool {
        Self.covers(subscribed: subscribed, boroughs: boroughs, kinds: kinds, borough: borough)
    }

    nonisolated static func covers(subscribed: Bool, boroughs: [String], kinds: [String], borough: String?) -> Bool {
        guard subscribed, kinds.isEmpty || kinds.contains("rerental") else { return false }
        guard let borough else { return true }
        return boroughs.isEmpty || boroughs.contains(borough)
    }

    /// Open lotteries in those boroughs, soonest deadline first.
    var mine: [Lottery] { Self.filter(all, boroughs: viewBoroughs, today: Self.todayKey()) }

    /// `--lotteries-demo` stands in for a subscriber so the tab can be tested
    /// on a simulator, which is always signed out.
    private var demo: Bool { CommandLine.arguments.contains("--lotteries-demo") }

    /// Re-read the prefs; called on launch, sign-in/out, return to the app and
    /// after the alerts sheet saves.
    func refresh() async {
        // Before the launch restore, the stored token may be expired: an
        // answer now would be a wrong "not subscribed". Wait for it.
        // The last answer this phone had for the stored account, at once and
        // even before the restore: the banners settle on the first frame
        // instead of after the prefs round trip (2026-12-01). The server's
        // answer below replaces it.
        if !demo, !checked, let uid = auth?.session?.user.id.uuidString, let c = Self.remembered(uid: uid) {
            subscribed = c.subscribed; boroughs = c.boroughs; statusUnknown = false; checked = true
        }
        if !demo, let auth, !auth.restored { return }
        if demo {
            subscribed = true; boroughs = ["Bx", "Bk", "M", "Q", "SI"]; kinds = []; income = 70_000; checked = true
        } else if let token = auth?.session?.accessToken {
            let uid = auth?.session?.user.id.uuidString ?? ""
            let j = await Self.prefs(token: token)
            if let j {
                subscribed = PushService.isSubscribed(prefs: j)
                boroughs = (j["boroughs"] as? [String]) ?? []
                kinds = (j["kinds"] as? [String]) ?? []
                income = j["income"] as? Int
                checked = true; statusUnknown = false
                Self.remember(uid: uid, subscribed: subscribed, boroughs: boroughs)
                // The Beds choice and the alerts must agree (2026-11-24).
                switch AlertBeds.reconcile(server: j["beds"] as? [Int], local: AlertBeds.stored(), subscribed: subscribed) {
                case .adopt(let b): AlertBeds.store(b)
                case .push(let b): Task { _ = await AlertBeds.save(b, token: token) }
                case .none: break
                }
            } else if !checked {
                // A failed read: the last answer this phone had for this
                // account, else no alerts box at all — never a spinner.
                if let c = Self.remembered(uid: uid) {
                    subscribed = c.subscribed; boroughs = c.boroughs; statusUnknown = false
                } else {
                    statusUnknown = true
                }
                checked = true
            }   // checked already: keep what we had, a flaky network should not hide the tab
        } else {
            subscribed = false; boroughs = []; kinds = []; income = nil; checked = true; statusUnknown = false
        }
        await loadLotteries()
    }

    /// Whether the last fetch reached the server (the pull-to-refresh pill
    /// says so; `loadFailed` is only for an empty list).
    private(set) var lastLoadOK = true

    func loadLotteries() async {
        loading = true; defer { loading = false }
        // Both files at once; NJ's result lands whatever Housing Connect does.
        async let jersey = Self.loadNJ()
        var req = URLRequest(url: URL(string: "https://findacrib.com/housing_connect.json")!, timeoutInterval: 20)
        req.cachePolicy = .reloadRevalidatingCacheData
        let got = try? await URLSession.shared.data(for: req)
        if let j = await jersey { nj = j }
        guard let (data, resp) = got,
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let p = try? JSONDecoder().decode(Payload.self, from: data) else { loadFailed = all.isEmpty; lastLoadOK = false; return }
        all = p.lotteries; loadFailed = false; lastLoadOK = true
    }

    /// NJ drawings; nil on any failure so a dropped connection keeps what we had.
    private static func loadNJ() async -> [NJLottery]? {
        var req = URLRequest(url: URL(string: "https://findacrib.com/nj_lotteries.json")!, timeoutInterval: 20)
        req.cachePolicy = .reloadRevalidatingCacheData
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let p = try? JSONDecoder().decode(NJPayload.self, from: data) else { return nil }
        return p.lotteries
    }

    private static func prefs(token: String) async -> [String: Any]? {
        var req = URLRequest(url: URL(string: "https://findacrib.com/api/alerts/prefs")!, timeoutInterval: 15)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// The Beds row changed: a subscriber's alerts follow it at once. Someone
    /// without alerts only filters their own list, so nothing is sent.
    func bedsChanged(_ beds: [Int]) {
        guard !demo, subscribed, let token = auth?.session?.accessToken else { return }
        Task { _ = await AlertBeds.save(beds, token: token) }
    }

    /// Profile's Lottery / Re-rental switches (owner, 2026-12-02): the same
    /// subscription with one kind added or taken away, everything else as the
    /// server has it. False when there is no subscription to change or the
    /// save failed; the caller says so.
    func setKind(_ kind: String, on: Bool) async -> Bool {
        guard let token = auth?.session?.accessToken, let p = await Self.prefs(token: token),
              let body = Self.resubscribe(prefs: p, kind: kind, on: on, localBeds: AlertBeds.stored()),
              let data = try? JSONSerialization.data(withJSONObject: body) else { return false }
        var req = URLRequest(url: URL(string: "https://findacrib.com/api/alerts/subscribe")!, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = data
        guard let (d, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              ((try? JSONSerialization.jsonObject(with: d)) as? [String: Any])?["ok"] as? Bool == true else { return false }
        Analytics.shared.track("alerts_kind", ["kind": kind, "on": on])
        await refresh()
        return true
    }

    /// The subscribe body for `setKind`: the prefs' boroughs, filters and
    /// sizes, with `kind` switched. nil when there is nothing subscribed or no
    /// kind would be left (that is Turn off alerts, which asks first). Beds
    /// always go along: the server reads a missing "beds" as any size.
    nonisolated static func resubscribe(prefs p: [String: Any], kind: String, on: Bool, localBeds: [Int]) -> [String: Any]? {
        guard (p["exists"] as? Bool) == true, (p["unsubscribed"] as? Bool) != true,
              let b = p["boroughs"] as? [String], !b.isEmpty else { return nil }
        let had = (p["kinds"] as? [String]).flatMap { $0.isEmpty ? nil : $0 } ?? ["lottery", "rerental", "voucher"]
        var k = Set(had)
        if on { k.insert(kind) } else { k.remove(kind) }
        guard !k.isEmpty else { return nil }
        var out: [String: Any] = ["boroughs": b.sorted(), "kinds": k.sorted(), "beds": (p["beds"] as? [Int]) ?? localBeds]
        if let e = p["email"] as? String { out["email"] = e }
        for f in ["max_rent", "income", "household_size"] { if let v = p[f] as? Int, v > 0 { out[f] = v } }
        if let s = p["seniors"] as? Bool { out["seniors"] = s }
        return out
    }

    /// In-app "Turn off alerts" for the signed-in account (2026-10-12).
    func turnOff() async -> Bool {
        guard let token = auth?.session?.accessToken else { return false }
        var req = URLRequest(url: URL(string: "https://findacrib.com/api/alerts/unsubscribe-me")!, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data("{}".utf8)
        let code = (try? await URLSession.shared.data(for: req)).flatMap { ($0.1 as? HTTPURLResponse)?.statusCode } ?? 0
        Analytics.shared.track("alerts_turn_off", ["status": code, "src": "lotteries"])
        guard code == 200 else { return false }
        await refresh()
        return true
    }

    // MARK: - Last known answer, per account

    nonisolated static func remember(uid: String, subscribed: Bool, boroughs: [String]) {
        guard !uid.isEmpty else { return }
        UserDefaults.standard.set(["subscribed": subscribed, "boroughs": boroughs], forKey: "lotteries.alerts." + uid)
    }

    nonisolated static func remembered(uid: String) -> (subscribed: Bool, boroughs: [String])? {
        guard !uid.isEmpty, let d = UserDefaults.standard.dictionary(forKey: "lotteries.alerts." + uid),
              let s = d["subscribed"] as? Bool else { return nil }
        return (s, (d["boroughs"] as? [String]) ?? [])
    }

    // MARK: - Pure pieces (unit-tested)

    nonisolated static func filter(_ l: [Lottery], boroughs: [String], today: String) -> [Lottery] {
        let names = Set(boroughs.map { Borough.name($0) })
        return l.filter { names.contains($0.borough) && ($0.closes ?? "9999") >= today }
            .sorted { ($0.closes ?? "9999", $0.name) < ($1.closes ?? "9999", $1.name) }
    }

    /// NJ drawings still open: a join-by date today or later, or "coming
    /// soon". Soonest first; coming-soon ones last, as they have no date.
    nonisolated static func njFilter(_ l: [NJLottery], today: String) -> [NJLottery] {
        l.filter { $0.closes.map { $0 >= today } ?? ($0.coming_soon ?? false) }
            .sorted { ($0.closes ?? "9999", $0.town) < ($1.closes ?? "9999", $1.town) }
    }

    /// The NJ pane's filters (owner, 2026-09-25: "allow filtering for nj
    /// counties"). `county` nil = every county; `tenure` "rent"/"buy"/nil.
    nonisolated static func njNarrow(_ l: [NJLottery], county: String?, tenure: String?) -> [NJLottery] {
        l.filter { (county == nil || $0.county == county) && (tenure == nil || $0.tenure == tenure) }
    }

    /// Counties with an open drawing, most drawings first, then by name.
    nonisolated static func njCounties(_ l: [NJLottery]) -> [(String, Int)] {
        var n: [String: Int] = [:]
        for d in l { if let c = d.county { n[c, default: 0] += 1 } }
        return n.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { ($0.key, $0.value) }
    }

    /// Bedroom count from the feeds' wording: "Studio"/"studio" -> 0,
    /// "1-bed" or "1" -> 1. Nil when it cannot tell.
    nonisolated static func bedCount(_ s: String) -> Int? {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        if t.hasPrefix("studio") || t == "0" { return 0 }
        let digits = t.prefix { $0.isNumber }
        return digits.isEmpty ? nil : Int(digits)
    }

    /// The bedroom filter on the Lotteries tab (owner, 2026-09-21): someone
    /// who needs a 1-bed does not see a lottery that only has 2- and 3-beds.
    /// `want` holds 0 (studio) … 4, where 4 means four or more; empty means
    /// any. A listing that publishes no sizes is kept — hiding it would say
    /// "none for you" when the truth is "not stated" (41 of 43 re-rentals
    /// on 2026-09-22 carry no bedroom count).
    nonisolated static func bedsMatch(_ beds: [String]?, want: Set<Int>) -> Bool {
        guard !want.isEmpty else { return true }
        let counts = (beds ?? []).compactMap(bedCount)
        guard !counts.isEmpty else { return true }
        return counts.contains { want.contains(min($0, 4)) }
    }

    /// True when the income they entered sits inside the lottery's band.
    /// Household size also decides eligibility, which is why the card says
    /// "fits" and never hides anything.
    nonisolated static func incomeFits(_ income: Int?, _ l: Lottery) -> Bool {
        guard let income, let lo = l.income_min, let hi = l.income_max else { return false }
        return (lo...hi).contains(income)
    }

    nonisolated static func todayKey(_ d: Date = Date()) -> String {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/New_York")!
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Whole days from today to the closing date (ET), nil if unparseable.
    nonisolated static func daysLeft(_ closes: String?, today: String = todayKey()) -> Int? {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "America/New_York")
        guard let c = closes, let a = f.date(from: today), let b = f.date(from: c) else { return nil }
        return Int((b.timeIntervalSince(a) / 86_400).rounded())
    }
}

/// The Beds choice, shared by the Lotteries list and the alerts.
///
/// 2026-11-24: the owner had "1" picked and was alerted about a studio. The
/// choice only filtered the list on this phone; the subscription never heard
/// about it. Now the subscription stores it (db/0079) and the sender skips a
/// listing whose stated sizes include none of them. Sizes are 0 (studio) … 4
/// (four or more); empty means any size.
enum AlertBeds {
    static let key = "lotteries.beds"

    nonisolated static func clean(_ beds: [Int]) -> [Int] { Array(Set(beds.filter { (0...4).contains($0) })).sorted() }
    nonisolated static func parse(_ raw: String) -> [Int] { clean(raw.split(separator: ",").compactMap { Int($0) }) }
    nonisolated static func raw(_ beds: [Int]) -> String { clean(beds).map(String.init).joined(separator: ",") }
    nonisolated static func stored(_ d: UserDefaults = .standard) -> [Int] { parse(d.string(forKey: key) ?? "") }
    nonisolated static func store(_ beds: [Int], _ d: UserDefaults = .standard) { d.set(raw(beds), forKey: key) }

    enum Sync: Equatable { case none, adopt([Int]), push([Int]) }

    /// What to do once the server has said what the subscription holds.
    /// `server` is nil when it could not say (an older API, a failed read):
    /// then nothing moves. A subscription with no sizes yet takes the
    /// phone's — that is everyone who picked sizes before alerts honoured
    /// them. Otherwise the subscription wins, so a second phone or a
    /// reinstall shows what the alerts are really filtered by.
    nonisolated static func reconcile(server: [Int]?, local: [Int], subscribed: Bool) -> Sync {
        guard subscribed, let server else { return .none }
        let s = clean(server), l = clean(local)
        if s == l { return .none }
        return s.isEmpty ? .push(l) : .adopt(s)
    }

    /// Save the sizes on the signed-in account's own alerts. The API takes
    /// the address from the verified session; only the sizes are sent.
    @MainActor static func save(_ beds: [Int], token: String) async -> Bool {
        var req = URLRequest(url: URL(string: "https://findacrib.com/api/alerts/beds")!, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["beds": clean(beds)])
        let code = (try? await URLSession.shared.data(for: req)).flatMap { ($0.1 as? HTTPURLResponse)?.statusCode } ?? 0
        Analytics.shared.track("alerts_beds_saved", ["status": code, "beds": beds.isEmpty ? "any" : raw(beds)])
        return code == 200
    }
}

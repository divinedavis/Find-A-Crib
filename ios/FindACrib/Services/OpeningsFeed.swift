import Foundation
import Observation

/// Affordable-housing openings outside New York (owner, 2026-09-24: "lets add
/// every state/city that has income restricted and lottery housing").
///
/// findacrib.com/openings.json is rebuilt every three hours by
/// build_openings.py from the public JSON behind SF DAHLIA and Access Housing
/// LA, plus the Miami-Dade buildings Florida Housing marks as in lease-up.
/// Nothing here needs an account: these are public lists, and the borough
/// alerts that gate New York's tab do not exist elsewhere.
@Observable @MainActor
final class OpeningsFeed {
    static let shared = OpeningsFeed()

    struct Opening: Decodable, Identifiable, Equatable {
        let id: String
        let src: String
        let state: String
        let city: String?
        let neighborhood: String?
        let name: String?
        let address: String?
        let kind: String            // lottery | waitlist | first_come | leasing
        let tenure: String          // rent | buy
        let closes: String?
        let units: Int?
        let beds: [String]?
        let rent_low: Int?
        let rent_high: Int?
        let income_min: Int?        // yearly (Boston)
        let income_min_mo: Int?     // monthly (Bloom: LA, Doorway)
        let ami: Int?
        /// The listing's own photo (DAHLIA, Bloom), or nil; lat/lng give a
        /// street photo instead where there is none.
        let image: String?
        let lat: Double?
        let lng: Double?
        /// Miami's lease-ups: the leasing office's phone and a caveat worth
        /// reading first ("Not taking waitlist applications…").
        let phone: String?
        let note: String?
        let href: String?
    }
    private struct Payload: Decodable { let openings: [Opening] }

    private(set) var all: [Opening] = []
    private(set) var loaded = false
    private(set) var loadFailed = false
    private(set) var loading = false
    /// Whether the last load reached the server: a failed refresh keeps the
    /// list it had, so `loadFailed` alone can't say (the refresh pill asks).
    private(set) var lastLoadOK = true

    func load() async {
        loading = true; defer { loading = false }
        var req = URLRequest(url: URL(string: "https://findacrib.com/openings.json")!, timeoutInterval: 20)
        req.cachePolicy = .reloadRevalidatingCacheData
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let p = try? JSONDecoder().decode(Payload.self, from: data) else { loadFailed = all.isEmpty; lastLoadOK = false; return }
        all = p.openings; loaded = true; loadFailed = false; lastLoadOK = true
    }

    // MARK: - Pure pieces (unit-tested)

    /// Which openings belong to a place: each city takes its own agency's list.
    nonisolated static func filter(_ l: [Opening], for city: City, today: String) -> [Opening] {
        l.filter { o in
            guard o.closes.map({ $0 >= today }) ?? true else { return false }
            if let srcs = sources[city.id] { return srcs.contains(o.src) }
            return false
        }
        .sorted { ($0.closes ?? "9999", $0.name ?? "") < ($1.closes ?? "9999", $1.name ?? "") }
    }

    /// The Lotteries tab's filters. A listing that publishes no sizes is
    /// kept under any Beds choice — hiding it would say "none for you" when
    /// the truth is "not stated" (LotteryFeed.bedsMatch).
    nonisolated static func narrow(_ l: [Opening], beds: Set<Int>, kinds: Set<String>, area: String?, unitsNow: Bool) -> [Opening] {
        l.filter { o in
            LotteryFeed.bedsMatch(o.beds, want: beds)
                && (kinds.isEmpty || kinds.contains(o.kind))
                && (area == nil || areaName(o) == area)
                && (!unitsNow || (o.units ?? 0) > 0)
        }
    }

    nonisolated static func areaName(_ o: Opening) -> String? { o.neighborhood ?? o.city }

    /// Areas present, most listings first, then by name.
    nonisolated static func areas(_ l: [Opening]) -> [(String, Int)] {
        var n: [String: Int] = [:]
        for o in l { if let a = areaName(o), !a.isEmpty { n[a, default: 0] += 1 } }
        return n.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { ($0.key, $0.value) }
    }

    /// The cities with an agency feed of their own.
    nonisolated static let sources: [String: Set<String>] = [
        "la": ["Access Housing LA"],
        "sf": ["SF DAHLIA"],
        "mia": ["Florida Housing"],
    ]
    /// Places whose Lotteries tab has something to list.
    nonisolated static var places: Set<String> { Set(sources.keys) }

    nonisolated static func kindLabel(_ k: String) -> String {
        switch k { case "lottery": String(localized: "Lottery"); case "waitlist": String(localized: "Waitlist"); case "first_come": String(localized: "First come, first served")
        case "leasing": String(localized: "Leasing now"); default: k.capitalized }
    }
}

extension City {
    /// Whether this place gets a Lotteries tab: New York's own, or a feed
    /// of openings for it (OpeningsFeed.places) — LA, SF, Miami-Dade.
    var hasLotteries: Bool { isNYC || OpeningsFeed.places.contains(id) }
}

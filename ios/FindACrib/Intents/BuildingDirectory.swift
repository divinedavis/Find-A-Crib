import Foundation

/// Where Siri, Shortcuts and Spotlight read buildings and the person's own
/// saved items from (iOS 27 adoption pass, 2026-11-30).
///
/// An intent can run while the app is on screen (the live DataStore and
/// Activity, registered at launch) or with the app launched in the background
/// with no window, in which case the scene's `.task` never ran and nothing is
/// loaded. Then the New York register is decoded from the same cached / bundled
/// file the app boots from, and the saved list is read from the same file
/// Activity persists — never anything else, and never another person's data:
/// both live on this phone only.
@MainActor
enum BuildingDirectory {
    private weak static var store: DataStore?
    private weak static var activity: Activity?
    /// New York's register decoded for an intent that ran with no window.
    private static var nycCache: [String: Building]?

    /// The app's own DataStore once a window is up; nil for a background launch.
    static var liveStore: DataStore? { store }

    static func register(store: DataStore, activity: Activity) {
        self.store = store
        self.activity = activity
    }

    /// The live Activity, or one read from disk (it persists to a file).
    static var currentActivity: Activity {
        if let activity { return activity }
        let a = Activity()
        activity = a
        return a
    }

    /// Every New York building on the register, by BBL. Intents only answer
    /// for New York: the "rent-stabilized" register is New York's, and the
    /// other cities' rows mean something else.
    static func nyc() async -> [String: Building] {
        if let store, store.loaded, store.city.isNYC, !store.byBBL.isEmpty { return store.byBBL }
        if let nycCache { return nycCache }
        // Only the buildings: none of the search index or map grid the app
        // builds at launch, which an intent never reads.
        let decoded: [String: Building] = await Task.detached(priority: .userInitiated) {
            guard let url = DataStore.localURL(City.nyc.cacheName), let raw = try? Data(contentsOf: url),
                  let json = try? (City.nyc.cacheName.hasSuffix(".gz") ? Gunzip.inflate(raw) : raw),
                  let rows = try? ParallelJSON.decodeArray(Building.self, from: json) else { return [:] }
            return Dictionary(rows.map { ($0.bbl, $0) }, uniquingKeysWith: { a, _ in a })
        }.value
        if !decoded.isEmpty { nycCache = decoded }
        return decoded
    }

    /// The person's saved buildings that are on the New York register, newest first.
    static func savedBuildings(in all: [String: Building]) -> [Building] {
        currentActivity.saved.compactMap { all[$0] }
    }
}

/// A New York borough-block-lot: ten digits, the first one 1-5. Everything an
/// intent, a Spotlight item or a link hands the app is checked against this
/// before it is looked up.
enum BBL {
    nonisolated static func isValid(_ s: String) -> Bool {
        s.count == 10 && s.allSatisfy { $0.isASCII && $0.isNumber } && ("1"..."5").contains(String(s.prefix(1)))
    }
}

/// Matching a spoken or typed address to the register's spelling
/// ("200 West 81st Street, Manhattan" -> "200 W 81ST ST").
enum AddressMatch {
    /// Longest address an intent accepts; anything longer is not an address.
    static let maxLength = 120

    private static let words: [String: String] = [
        "STREET": "ST", "STR": "ST", "AVENUE": "AVE", "AV": "AVE", "PLACE": "PL", "ROAD": "RD",
        "BOULEVARD": "BLVD", "PARKWAY": "PKWY", "DRIVE": "DR", "LANE": "LN", "TERRACE": "TER",
        "COURT": "CT", "HIGHWAY": "HWY", "EXPRESSWAY": "EXPY", "SQUARE": "SQ", "CRESCENT": "CRES",
        "WEST": "W", "EAST": "E", "NORTH": "N", "SOUTH": "S", "SAINT": "ST", "FIRST": "1", "SECOND": "2",
        "THIRD": "3", "FOURTH": "4", "FIFTH": "5", "SIXTH": "6", "SEVENTH": "7", "EIGHTH": "8",
        "NINTH": "9", "TENTH": "10", "ELEVENTH": "11", "TWELFTH": "12",
    ]
    /// Trailing words that name the place, not the street.
    private static let placeWords: Set<String> = [
        "NY", "NYC", "NEW", "YORK", "CITY", "MANHATTAN", "BROOKLYN", "QUEENS", "BRONX", "THE",
        "STATEN", "ISLAND", "USA", "US", "IN", "AT",
    ]

    /// The address reduced to comparable tokens: upper case, punctuation gone
    /// (the Queens hyphen kept), ordinals bare, street words abbreviated the
    /// register's way, the apartment, borough, state and ZIP dropped.
    static func tokens(_ raw: String) -> [String] {
        var s = raw.uppercased()
        // "Apt 4B", "#4B", "Unit 4", "Fl 2" and everything after.
        for cut in [" APT", " APARTMENT", " UNIT", " #", " FL ", " FLOOR"] {
            if let r = s.range(of: cut) { s = String(s[..<r.lowerBound]) }
        }
        // A comma ends the street part ("200 W 81st St, Manhattan, NY 10024").
        if let comma = s.firstIndex(of: ",") { s = String(s[..<comma]) }
        let cleaned = String(s.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : " " })
        var out: [String] = []
        for w in cleaned.split(separator: " ").map(String.init) where !w.isEmpty {
            var t = words[w] ?? w
            // 81ST -> 81, 2ND -> 2, 3RD -> 3, 4TH -> 4
            if let first = t.first, first.isNumber, !t.contains("-") {
                let digits = t.prefix { $0.isNumber }
                let rest = t.dropFirst(digits.count)
                if ["ST", "ND", "RD", "TH"].contains(String(rest)) { t = String(digits) }
            }
            out.append(t)
        }
        while let last = out.last, out.count > 2, placeWords.contains(last) || (last.count == 5 && last.allSatisfy(\.isNumber)) {
            out.removeLast()
        }
        return out
    }

    /// The borough a spoken address names, if any ("... in Brooklyn").
    static func borough(in raw: String) -> String? {
        let u = " " + String(raw.uppercased().map { $0.isLetter ? $0 : " " }) + " "
        if u.contains(" STATEN ISLAND ") { return "SI" }
        if u.contains(" BRONX ") { return "Bx" }
        if u.contains(" BROOKLYN ") { return "Bk" }
        if u.contains(" QUEENS ") { return "Q" }
        if u.contains(" MANHATTAN ") { return "M" }
        return nil
    }

    /// True when `text` is worth looking up: short, with a house number and a street.
    static func isPlausible(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= maxLength else { return false }
        let tk = tokens(t)
        return tk.count >= 2 && (tk.first?.first?.isNumber ?? false)
    }

    /// Buildings whose register address is this address. Exact token match;
    /// a borough named in the text narrows it.
    static func find(_ text: String, in buildings: some Collection<Building>) -> [Building] {
        guard isPlausible(text) else { return [] }
        let want = tokens(text)
        let boro = borough(in: text)
        return buildings.filter { b in
            (boro == nil || b.b == boro) && tokens(b.a) == want
        }.sorted { $0.bbl < $1.bbl }
    }

    /// Buildings whose address starts with what was typed, for a picker
    /// ("200 W 81" finds 200 W 81st St). At most `limit`, saved ones first.
    static func prefixMatches(_ text: String, in buildings: some Collection<Building>, saved: [String], limit: Int = 10) -> [Building] {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= maxLength else { return [] }
        let want = tokens(t)
        guard !want.isEmpty else { return [] }
        let savedSet = Set(saved)
        let hits = buildings.filter { b in
            let have = tokens(b.a)
            guard have.count >= want.count else { return false }
            for (i, w) in want.enumerated() {
                if i == want.count - 1 { if !have[i].hasPrefix(w) { return false } }
                else if have[i] != w { return false }
            }
            return true
        }
        return hits.sorted { (savedSet.contains($0.bbl) ? 0 : 1, $0.a) < (savedSet.contains($1.bbl) ? 0 : 1, $1.a) }
            .prefix(limit).map { $0 }
    }
}

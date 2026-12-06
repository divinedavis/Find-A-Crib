import Foundation
import Observation

/// NYC rentals whose landlords take Section 8 vouchers (owner, 2026-12-03:
/// "remove nj and add voucher listings"). pipeline/scrape_affordablehousing.py
/// writes vouchers.json every morning from affordablehousing.com, the site HPD
/// and NYCHA send voucher landlords to: every listing marked as accepting
/// Section 8, newest update first.
@MainActor @Observable
final class VoucherFeed {
    static let shared = VoucherFeed()
    static let url = URL(string: "https://findacrib.com/vouchers.json")!

    struct Listing: Codable, Identifiable, Hashable {
        let id: String
        let address: String
        let unit: String?
        let borough: String          // M, Bx, Bk, Q, SI
        let zip: String?
        let lat: Double?
        let lng: Double?
        let rent_low: Int
        let rent_high: Int
        let beds_min: Int?
        let beds_max: Int?
        let baths: Int?
        let title: String?
        let room: Bool?
        let photos: [String]?
        let url: String
        let stabilized: Bool?
        /// The rent-stabilized building on the map, when the listing matched one.
        var bbl: String? = nil

        var rentText: String {
            rent_high > rent_low ? "$\(rent_low.formatted())–$\(rent_high.formatted())" : "$\(rent_low.formatted())"
        }
        var bedsText: String? {
            if room == true { return String(localized: "Room") }
            guard let lo = beds_min else { return nil }
            func one(_ n: Int) -> String { n == 0 ? String(localized: "Studio") : String(localized: "\(n) bd") }
            if let hi = beds_max, hi > lo {
                return lo == 0 ? String(localized: "Studio–\(hi) bd") : String(localized: "\(lo)–\(hi) bd")
            }
            return one(lo)
        }
        var place: String { [unit.map { String(localized: "Apt \($0)") }, Borough.name(borough)].compactMap { $0 }.joined(separator: " · ") }
        var photoURL: URL? { photos?.first.flatMap(URL.init(string:)) }
        var photoURLs: [URL] { (photos ?? []).compactMap(URL.init(string:)).filter { $0.scheme == "https" } }
        /// "Brooklyn, NY 11208": the line under the street.
        var cityLine: String { [Borough.name(borough) + ", NY", zip].compactMap { $0 }.joined(separator: " ") }
        /// Bedroom sizes the listing spans (0 = studio), for the Beds filter.
        var sizes: Set<Int> {
            guard room != true, let lo = beds_min else { return [] }
            return Set(lo...max(lo, beds_max ?? lo))
        }
    }
    private struct Payload: Decodable { let updated: Int?; let listings: [Listing] }

    private(set) var all: [Listing] = []
    private(set) var updated: Date?
    private(set) var loading = false
    private(set) var failed = false
    /// Whether the last fetch reached the server (for the refresh pill).
    private(set) var lastLoadOK = true

    func load() async {
        if CommandLine.arguments.contains("--vouchers-demo") { all = Self.demo; return }
        loading = true; defer { loading = false }
        var req = URLRequest(url: Self.url, timeoutInterval: 20)
        req.cachePolicy = .reloadRevalidatingCacheData
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let p = try? JSONDecoder().decode(Payload.self, from: data) else { failed = all.isEmpty; lastLoadOK = false; return }
        all = p.listings; updated = p.updated.map { Date(timeIntervalSince1970: TimeInterval($0)) }; failed = false; lastLoadOK = true
    }

    /// In these boroughs, with any of these bedroom sizes (none picked = any).
    nonisolated static func filter(_ l: [Listing], boroughs: [String], beds: Set<Int>) -> [Listing] {
        let b = Set(boroughs)
        return l.filter { b.contains($0.borough) && (beds.isEmpty || !$0.sizes.intersection(Self.sizes(beds)).isEmpty) }
    }
    /// The Beds picker's 4 means four or more.
    nonisolated static func sizes(_ beds: Set<Int>) -> Set<Int> {
        beds.contains(4) ? beds.union(4...9) : beds
    }

    static let demo: [Listing] = [
        Listing(id: "1", address: "1089 Dumont Ave", unit: "1C", borough: "Bk", zip: "11208", lat: 40.6667, lng: -73.8811, rent_low: 3600, rent_high: 3600,
                beds_min: 3, beds_max: 3, baths: 1, title: "Nice Big 3 Bedroom Apartment", room: false, photos: nil,
                url: "https://www.affordablehousing.com/", stabilized: false),
        Listing(id: "2", address: "218 W 116th St", unit: nil, borough: "M", zip: "10026", lat: 40.8030, lng: -73.9530, rent_low: 2525, rent_high: 2525,
                beds_min: 1, beds_max: 1, baths: 1, title: nil, room: false, photos: nil,
                url: "https://www.affordablehousing.com/", stabilized: true)]
}

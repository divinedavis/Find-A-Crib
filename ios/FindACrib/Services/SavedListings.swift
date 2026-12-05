import Foundation
import Observation

/// Re-rentals and lotteries saved by pulling their page down (owner,
/// 2026-12-01: "Pull to save", option 6 of 10). Buildings are saved by BBL
/// (Activity); these have none, so they are kept by their own key: a
/// re-rental's agent link, a lottery's Housing Connect id. On the phone only,
/// newest first; My Activity lists them above the saved buildings.
@MainActor @Observable
final class SavedListings {
    static let shared = SavedListings()
    struct Item: Codable, Hashable, Identifiable {
        enum Kind: String, Codable { case rerental, lottery, voucher }
        let kind: Kind
        let key: String
        let title: String
        let subtitle: String
        let savedAt: Date
        var id: String { kind.rawValue + "|" + key }
    }
    private(set) var items: [Item] = []
    private let defaults: UserDefaults
    static let storeKey = "savedListings.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if CommandLine.arguments.contains("--reset-saved-listings") { defaults.removeObject(forKey: Self.storeKey) }
        if let d = defaults.data(forKey: Self.storeKey), let i = try? JSONDecoder().decode([Item].self, from: d) { items = i }
    }
    func isSaved(_ kind: Item.Kind, _ key: String) -> Bool { items.contains { $0.kind == kind && $0.key == key } }
    func save(_ kind: Item.Kind, key: String, title: String, subtitle: String) {
        guard !isSaved(kind, key) else { return }
        items.insert(Item(kind: kind, key: key, title: title, subtitle: subtitle, savedAt: Date()), at: 0)
        persist()
        Analytics.shared.track("listing_save", ["kind": kind.rawValue, "via": "pull"])
    }
    /// Pulling a saved listing's page down again removes it (2026-12-05).
    func unsave(_ kind: Item.Kind, key: String) {
        guard let it = items.first(where: { $0.kind == kind && $0.key == key }) else { return }
        items.removeAll { $0.id == it.id }
        persist()
        Analytics.shared.track("listing_unsave", ["kind": kind.rawValue, "via": "pull"])
    }
    func remove(_ item: Item) {
        items.removeAll { $0.id == item.id }
        persist()
        Analytics.shared.track("listing_unsave", ["kind": item.kind.rawValue])
    }
    private func persist() {
        if let d = try? JSONEncoder().encode(items) { defaults.set(d, forKey: Self.storeKey) }
    }
}

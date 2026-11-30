import AppIntents
import CoreSpotlight
import Foundation

/// A New York housing lottery from the public Housing Connect feed
/// (findacrib.com/housing_connect.json, what the Lotteries tab reads), for
/// Siri, Shortcuts and Spotlight. Public data: anyone can open any lottery.
/// The ones a person "follows" are the open lotteries in the boroughs of
/// their alert sign-up (LotteryFeed.mine), which is what gets suggested and
/// indexed for them. There is no way to save a single lottery in the app.
struct LotteryEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Housing lottery"
    static let defaultQuery = LotteryEntityQuery()

    let id: Int
    let borough: String
    let neighborhood: String?
    let closes: String?
    @Property(title: "Name")
    var name: String

    init(_ l: LotteryFeed.Lottery) {
        id = l.id
        borough = l.borough
        neighborhood = l.neighborhood
        closes = l.closes
        name = l.name
    }

    var displayRepresentation: DisplayRepresentation {
        let when = closes.flatMap(Self.closingDate).map { String(localized: "closes \($0.formatted(date: .abbreviated, time: .omitted))") }
        let sub = [neighborhood ?? borough, when].compactMap { $0 }.joined(separator: " · ")
        return DisplayRepresentation(title: "\(name)", subtitle: "\(sub)", image: .init(systemName: "ticket"))
    }

    /// "2026-12-04" as a date in New York.
    static func closingDate(_ s: String) -> Date? {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "America/New_York")
        return f.date(from: s)
    }

    /// Feed ids are small positive integers; anything else is not a lottery.
    static func isValid(_ id: Int) -> Bool { id > 0 && id < 10_000_000 }
}

struct LotteryEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [LotteryEntity.ID]) async throws -> [LotteryEntity] {
        let ids = identifiers.filter(LotteryEntity.isValid).prefix(50)
        guard !ids.isEmpty else { return [] }
        let all = await LotteryFeed.shared.allLoaded()
        return ids.compactMap { id in all.first { $0.id == id }.map(LotteryEntity.init) }
    }

    /// Open lotteries whose name, neighborhood or borough contains the text.
    @MainActor
    func entities(matching string: String) async throws -> [LotteryEntity] {
        let q = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, q.count <= 100 else { return [] }
        let open = LotteryFeed.filter(await LotteryFeed.shared.allLoaded(), boroughs: Borough.all.map(\.code), today: LotteryFeed.todayKey())
        return open.filter { l in
            [l.name, l.neighborhood ?? "", l.borough].contains { $0.localizedCaseInsensitiveContains(q) }
        }.prefix(10).map(LotteryEntity.init)
    }

    /// The open lotteries this person follows (their alert boroughs, or all
    /// five without alerts), soonest deadline first.
    @MainActor
    func suggestedEntities() async throws -> [LotteryEntity] {
        _ = await LotteryFeed.shared.allLoaded()
        return LotteryFeed.shared.mine.prefix(10).map(LotteryEntity.init)
    }
}

@available(iOS 18.0, *)
extension LotteryEntity: IndexedEntity {
    var attributeSet: CSSearchableItemAttributeSet {
        let set = defaultAttributeSet
        set.title = name
        set.contentDescription = SpotlightText.lottery(borough: borough, neighborhood: neighborhood, closes: closes)
        set.keywords = ["Find A Crib", "housing lottery", "Housing Connect", "affordable housing", borough] + (neighborhood.map { [$0] } ?? [])
        return set
    }
}

@available(iOS 27.0, *)
extension LotteryEntity: OwnershipProvidingEntity {
    var ownership: EntityOwnership { .public }
}

/// One of this person's saved searches (My Activity › Searches). Kept on the
/// phone only; an id that is not one of theirs resolves to nothing.
struct SavedSearchEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Saved search"
    static let defaultQuery = SavedSearchEntityQuery()

    let id: UUID
    let summary: String
    @Property(title: "Name")
    var name: String

    init(_ s: SavedSearch) {
        id = s.id
        summary = s.query.summary
        name = s.name
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(summary)", image: .init(systemName: "bell"))
    }
}

struct SavedSearchEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [SavedSearchEntity.ID]) async throws -> [SavedSearchEntity] {
        let mine = BuildingDirectory.currentActivity.savedSearches
        return identifiers.prefix(50).compactMap { id in mine.first { $0.id == id }.map(SavedSearchEntity.init) }
    }

    @MainActor
    func entities(matching string: String) async throws -> [SavedSearchEntity] {
        let q = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, q.count <= 100 else { return [] }
        return BuildingDirectory.currentActivity.savedSearches
            .filter { $0.name.localizedCaseInsensitiveContains(q) || $0.query.summary.localizedCaseInsensitiveContains(q) }
            .prefix(10).map(SavedSearchEntity.init)
    }

    @MainActor
    func suggestedEntities() async throws -> [SavedSearchEntity] {
        BuildingDirectory.currentActivity.savedSearches.prefix(10).map(SavedSearchEntity.init)
    }
}

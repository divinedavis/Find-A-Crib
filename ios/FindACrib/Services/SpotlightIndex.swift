import CoreSpotlight
import UniformTypeIdentifiers
import Foundation

/// The signed-in person's saved buildings and the lotteries they follow, in
/// iPhone search (iOS 27 adoption pass, 2026-11-30).
///
/// Before this, Spotlight only held the buildings someone had opened: each
/// building page donates an NSUserActivity (BuildingDetailView, 2026-10-13),
/// signed in or not. Now:
///   - saved buildings and followed lotteries (the open lotteries in their
///     alert boroughs, LotteryFeed.mine) are indexed as app entities on
///     iOS 18+ (tapping one runs OpenBuildingIntent / OpenLotteryIntent),
///     and as plain items on iOS 17 ("building:<bbl>", "lottery:<id>",
///     opened by FindACribApp's CSSearchableItemActionType handler);
///   - only while signed in. Signing out, deleting the account or an ended
///     session removes all of it, and the page-view activities too;
///   - un-saving a building re-indexes the set, so it drops out.
/// Everything indexed is public register / Housing Connect data; which of it
/// someone saved is the only personal part, and it stays on the phone.
@MainActor
enum SpotlightIndex {
    static let buildingDomain = "com.divinedavis.findacrib.saved-buildings"
    static let lotteryDomain = "com.divinedavis.findacrib.followed-lotteries"
    static let maxBuildings = 200
    static let maxLotteries = 40

    private static var indexedSignature: Int?
    private static var lastSignedIn: Bool?
    /// Jobs run one at a time, in order, so a sign-out's delete can never be
    /// overtaken by an index job queued just before it.
    private static var lastJob: Task<Void, Never>?

    /// Make Spotlight hold exactly this person's items (nothing when signed out).
    static func update(signedIn: Bool, saved: [Building], lotteries: [LotteryFeed.Lottery]) {
        // Signed out: empty it once (at launch, or on the way out), not on
        // every change while signed out.
        guard signedIn else {
            if lastSignedIn != false { clear() }
            lastSignedIn = false
            return
        }
        lastSignedIn = true
        let b = Array(saved.prefix(maxBuildings)), l = Array(lotteries.prefix(maxLotteries))
        let signature = signatureOf(buildings: b.map(\.bbl), lotteries: l.map { "\($0.id)|\($0.closes ?? "")" })
        guard signature != indexedSignature else { return }
        indexedSignature = signature
        if #available(iOS 18.0, *) {
            let buildings = b.map { BuildingEntity($0, saved: true) }
            let lots = l.map(LotteryEntity.init)
            enqueue {
                let index = CSSearchableIndex.default()
                try? await index.deleteAppEntities(ofType: BuildingEntity.self)
                try? await index.deleteAppEntities(ofType: LotteryEntity.self)
                try? await index.indexAppEntities(buildings)
                try? await index.indexAppEntities(lots)
            }
        } else {
            let items = b.map(item(for:)) + l.map(item(for:))
            enqueue {
                let index = CSSearchableIndex.default()
                try? await index.deleteSearchableItems(withDomainIdentifiers: [buildingDomain, lotteryDomain])
                try? await index.indexSearchableItems(items)
            }
        }
    }

    /// Everything this app put in Spotlight for the person goes.
    static func clear() {
        indexedSignature = nil
        enqueue {
            let index = CSSearchableIndex.default()
            if #available(iOS 18.0, *) {
                try? await index.deleteAppEntities(ofType: BuildingEntity.self)
                try? await index.deleteAppEntities(ofType: LotteryEntity.self)
            }
            try? await index.deleteSearchableItems(withDomainIdentifiers: [buildingDomain, lotteryDomain])
        }
        // The buildings they opened (each page's Handoff / search activity).
        NSUserActivity.deleteAllSavedUserActivities {}
    }

    /// Waits for the queued index work (tests, and sign-out before the session goes).
    static func settle() async { await lastJob?.value }

    nonisolated static func signatureOf(buildings: [String], lotteries: [String]) -> Int {
        var h = Hasher()
        h.combine(buildings); h.combine(lotteries)
        return h.finalize()
    }

    // MARK: iOS 17 items

    nonisolated static func identifier(bbl: String) -> String { "building:\(bbl)" }
    nonisolated static func identifier(lottery id: Int) -> String { "lottery:\(id)" }

    /// The screen a tapped iOS 17 item opens; nil for anything not ours or malformed.
    nonisolated static func link(forItem identifier: String) -> DeepLink? {
        let parts = identifier.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        switch parts[0] {
        case "building": return BBL.isValid(parts[1]) ? .building(parts[1]) : nil
        case "lottery":
            guard parts[1].count <= 7, parts[1].allSatisfy(\.isNumber), let id = Int(parts[1]), LotteryEntity.isValid(id) else { return nil }
            return .lottery(id)
        default: return nil
        }
    }

    static func item(for b: Building) -> CSSearchableItem {
        let set = CSSearchableItemAttributeSet(contentType: .text)
        set.title = b.address
        set.contentDescription = SpotlightText.building(neighborhood: b.neighborhood, borough: b.borough, units: b.u)
        set.keywords = SpotlightText.buildingKeywords(neighborhood: b.neighborhood, borough: b.borough, zip: b.z)
        return CSSearchableItem(uniqueIdentifier: identifier(bbl: b.bbl), domainIdentifier: buildingDomain, attributeSet: set)
    }

    static func item(for l: LotteryFeed.Lottery) -> CSSearchableItem {
        let set = CSSearchableItemAttributeSet(contentType: .text)
        set.title = l.name
        set.contentDescription = SpotlightText.lottery(borough: l.borough, neighborhood: l.neighborhood, closes: l.closes)
        set.keywords = ["Find A Crib", "housing lottery", "Housing Connect", l.borough]
        return CSSearchableItem(uniqueIdentifier: identifier(lottery: l.id), domainIdentifier: lotteryDomain, attributeSet: set)
    }

    private static func enqueue(_ job: @escaping @Sendable () async -> Void) {
        let previous = lastJob
        lastJob = Task {
            await previous?.value
            await job()
        }
    }
}

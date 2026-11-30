import AppIntents
import CoreSpotlight
import Foundation

/// A New York building on the rent-stabilized register, for Siri, Shortcuts
/// and Spotlight (iOS 27 adoption pass, 2026-11-30).
///
/// Every building is public record (the DHCR register the website and the
/// app already show to anyone); `saved` only says whether it is on this
/// phone's saved list. There is no App Intents schema for real estate in the
/// iOS 27 SDK, so this is a plain AppEntity; on iOS 27 the same buildings are
/// also offered to Siri as Apple Maps places (BuildingPlace.swift).
struct BuildingEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Building"
    static let defaultQuery = BuildingEntityQuery()

    /// The BBL.
    let id: String
    let neighborhood: String
    let borough: String
    let zip: String?
    let units: Int?
    let saved: Bool
    /// "200 W 81st St", as the app's cards write it.
    @Property(title: "Address")
    var address: String

    init(_ b: Building, saved: Bool) {
        id = b.bbl
        neighborhood = b.neighborhood
        borough = b.borough
        zip = b.z
        units = b.u
        self.saved = saved
        // The @Property last: setting a wrapped value needs every stored
        // constant in place first.
        address = b.address
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(address)",
            subtitle: "\(neighborhood), \(borough) · Rent stabilized",
            image: .init(systemName: saved ? "heart.fill" : "building.2"))
    }
}

struct BuildingEntityQuery: EntityStringQuery {
    /// Only ten-digit New York BBLs that are on the register resolve; a
    /// guessed or malformed id resolves to nothing.
    @MainActor
    func entities(for identifiers: [BuildingEntity.ID]) async throws -> [BuildingEntity] {
        let ids = identifiers.filter(BBL.isValid).prefix(50)
        guard !ids.isEmpty else { return [] }
        let all = await BuildingDirectory.nyc()
        let saved = Set(BuildingDirectory.currentActivity.saved)
        return ids.compactMap { id in all[id].map { BuildingEntity($0, saved: saved.contains(id)) } }
    }

    /// An address, whole or begun: "200 West 81st Street" or "200 W 81".
    @MainActor
    func entities(matching string: String) async throws -> [BuildingEntity] {
        let all = await BuildingDirectory.nyc()
        let saved = BuildingDirectory.currentActivity.saved
        let exact = AddressMatch.find(string, in: all.values)
        let hits = exact.isEmpty ? AddressMatch.prefixMatches(string, in: all.values, saved: saved) : Array(exact.prefix(10))
        let savedSet = Set(saved)
        return hits.map { BuildingEntity($0, saved: savedSet.contains($0.bbl)) }
    }

    /// The person's saved buildings, newest first.
    @MainActor
    func suggestedEntities() async throws -> [BuildingEntity] {
        let all = await BuildingDirectory.nyc()
        return BuildingDirectory.savedBuildings(in: all).prefix(10).map { BuildingEntity($0, saved: true) }
    }
}

// MARK: Spotlight (iOS 18+)

@available(iOS 18.0, *)
extension BuildingEntity: IndexedEntity {
    var attributeSet: CSSearchableItemAttributeSet {
        let set = defaultAttributeSet
        set.title = address
        set.contentDescription = SpotlightText.building(neighborhood: neighborhood, borough: borough, units: units)
        set.keywords = SpotlightText.buildingKeywords(neighborhood: neighborhood, borough: borough, zip: zip)
        return set
    }
}

/// Buildings are public record (the state register), not something the
/// person owns, so Siri needs no confirmation to read one out.
@available(iOS 27.0, *)
extension BuildingEntity: OwnershipProvidingEntity {
    var ownership: EntityOwnership { .public }
}

/// What a Spotlight result says, shared by the entity and the iOS 17 items.
enum SpotlightText {
    static func building(neighborhood: String, borough: String, units: Int?) -> String {
        var parts = [String(localized: "Saved in Find A Crib"), "\(neighborhood), \(borough)", String(localized: "Rent stabilized")]
        if let units, units > 0 { parts.append(String(localized: "\(units) units")) }
        return parts.joined(separator: " · ")
    }

    static func buildingKeywords(neighborhood: String, borough: String, zip: String?) -> [String] {
        ["Find A Crib", "rent stabilized", "saved building", neighborhood, borough] + (zip.map { [$0] } ?? [])
    }

    static func lottery(borough: String, neighborhood: String?, closes: String?) -> String {
        var parts = [String(localized: "Housing lottery"), [neighborhood, borough].compactMap { $0 }.joined(separator: ", ")]
        if let closes, let when = LotteryEntity.closingDate(closes) {
            parts.append(String(localized: "Closes \(when.formatted(date: .abbreviated, time: .omitted))"))
        }
        return parts.joined(separator: " · ")
    }
}

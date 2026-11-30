import AppIntents
import CoreLocation
import Foundation
import GeoToolbox

// Buildings as Apple Maps places (iOS 27 adoption pass, 2026-11-30; "round
// two" of the iOS 27 plan). iOS 27's App Intents gained a maps domain; a
// building offered as a `.maps.place` entity is one Siri and Apple
// Intelligence understand as a place, with its address and coordinate in a
// GeoToolbox PlaceDescriptor, so "get directions to my saved building" or
// "open this in Maps" from the building page has somewhere to go.
//
// Only the place entity is adopted. Find A Crib does not navigate, so none of
// the maps intents (startNavigation, shareETA, reportIncident …) are: the
// navigation itself belongs to Apple Maps. The schema's business fields
// (hours, ratings, price range) mean nothing for an apartment building, so
// each is empty, with the one case each enum needs; the macro checks the
// members at build time (Velo Maps found the required set first).
//
// Every building is public register data; ids are checked (BBL.isValid) and
// must be on the register to resolve.

@available(iOS 27.0, *)
@AppEnum(schema: .maps.operatingStatus)
enum BuildingOperatingStatus: String {
    case unknown
    static let caseDisplayRepresentations: [BuildingOperatingStatus: DisplayRepresentation] = [.unknown: "Unknown"]
}

@available(iOS 27.0, *)
@AppEnum(schema: .maps.priceRange)
enum BuildingPriceRange: String {
    case unknown
    static let caseDisplayRepresentations: [BuildingPriceRange: DisplayRepresentation] = [.unknown: "Unknown"]
}

@available(iOS 27.0, *)
@AppEnum(schema: .maps.ratingDescriptor)
enum BuildingRatingKind: String {
    case percentage
    static let caseDisplayRepresentations: [BuildingRatingKind: DisplayRepresentation] = [.percentage: "Percentage"]
}

@available(iOS 27.0, *)
@AppEntity(schema: .maps.rating)
struct BuildingRating {
    static let defaultQuery = BuildingRatingQuery()
    var id: String
    var value: Double
    var descriptor: BuildingRatingKind
    var count: Int?
    var provider: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(value)") }
}

@available(iOS 27.0, *)
@AppEntity(schema: .maps.operatingTimeRange)
struct BuildingTimeRange {
    static let defaultQuery = BuildingTimeRangeQuery()
    var id: String
    var startTime: DateComponents
    var endTime: DateComponents
    var displayRepresentation: DisplayRepresentation { "Hours" }
}

@available(iOS 27.0, *)
@AppEntity(schema: .maps.operatingHours)
struct BuildingOpeningHours {
    static let defaultQuery = BuildingOpeningHoursQuery()
    var id: String
    var monday: [BuildingTimeRange]
    var tuesday: [BuildingTimeRange]
    var wednesday: [BuildingTimeRange]
    var thursday: [BuildingTimeRange]
    var friday: [BuildingTimeRange]
    var saturday: [BuildingTimeRange]
    var sunday: [BuildingTimeRange]
    var displayRepresentation: DisplayRepresentation { "Opening hours" }
}

// A building has no ratings or hours, so there is nothing to look up.
@available(iOS 27.0, *)
struct BuildingRatingQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [BuildingRating] { [] }
}
@available(iOS 27.0, *)
struct BuildingTimeRangeQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [BuildingTimeRange] { [] }
}
@available(iOS 27.0, *)
struct BuildingOpeningHoursQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [BuildingOpeningHours] { [] }
}

/// A New York rent-stabilized building as an Apple Maps place. Same ids as
/// BuildingEntity (the BBL).
@available(iOS 27.0, *)
@AppEntity(schema: .maps.place)
struct BuildingPlace {
    static let defaultQuery = BuildingPlaceQuery()

    var id: String
    var place: PlaceDescriptor
    var name: String?
    var categories: [String]
    var operatingStatus: BuildingOperatingStatus?
    var operatingHours: BuildingOpeningHours?
    var phoneNumber: String?
    var priceRange: BuildingPriceRange?
    var ratings: [BuildingRating]
    var amenities: [String]

    init(_ b: Building) {
        id = b.bbl
        let full = BuildingPlace.fullAddress(b)
        place = PlaceDescriptor(representations: [.address(full), .coordinate(b.coordinate)], commonName: b.address)
        name = b.address
        categories = ["Apartment building"]
        operatingStatus = nil
        operatingHours = nil
        phoneNumber = nil
        priceRange = nil
        ratings = []
        amenities = []
    }

    /// "200 W 81st St, Manhattan, NY 10024".
    static func fullAddress(_ b: Building) -> String {
        [b.address, b.borough, ["NY", b.z].compactMap { $0 }.joined(separator: " ")].joined(separator: ", ")
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name ?? "Building")", subtitle: "Rent-stabilized building")
    }
}

@available(iOS 27.0, *)
struct BuildingPlaceQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [BuildingPlace] {
        let ids = identifiers.filter(BBL.isValid).prefix(50)
        guard !ids.isEmpty else { return [] }
        let all = await BuildingDirectory.nyc()
        return ids.compactMap { all[$0].map(BuildingPlace.init) }
    }

    @MainActor
    func entities(matching string: String) async throws -> [BuildingPlace] {
        let all = await BuildingDirectory.nyc()
        let saved = BuildingDirectory.currentActivity.saved
        let exact = AddressMatch.find(string, in: all.values)
        let hits = exact.isEmpty ? AddressMatch.prefixMatches(string, in: all.values, saved: saved) : Array(exact.prefix(10))
        return hits.map(BuildingPlace.init)
    }

    /// The person's saved buildings.
    @MainActor
    func suggestedEntities() async throws -> [BuildingPlace] {
        BuildingDirectory.savedBuildings(in: await BuildingDirectory.nyc()).prefix(10).map(BuildingPlace.init)
    }
}

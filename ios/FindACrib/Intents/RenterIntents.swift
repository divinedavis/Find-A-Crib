import AppIntents
import Foundation

// What a renter asks Siri and Shortcuts (iOS 27 adoption pass, 2026-11-30):
// is this building rent-stabilized, open a building, open a lottery, show my
// saved searches. Every parameter is checked before anything is looked up
// (BBL.isValid, LotteryEntity.isValid, AddressMatch.isPlausible), and an
// intent only ever opens public register / Housing Connect data or the
// person's own saved items on this phone. The answer intent runs without
// opening the app; the others open it where DeepLink points.

/// Opens the app on a screen once it is up, or hands the link to the launch.
@MainActor
enum IntentRouter {
    static func open(_ link: DeepLink) async {
        if let nav = AppNav.current, let store = BuildingDirectory.liveStore {
            await link.openFromIntent(nav: nav, store: store)
        } else {
            AppNav.launchLink = link
        }
    }
}

enum RenterIntentError: Error, CustomLocalizedStringResourceConvertible {
    case notAnAddress, buildingGone, lotteryGone

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notAnAddress: "That doesn't look like a street address. Try a house number and a street, like 200 West 81st Street."
        case .buildingGone: "That building isn't on the rent-stabilized register Find A Crib has."
        case .lotteryGone: "That lottery isn't open on Housing Connect any more."
        }
    }
}

/// "Is 200 West 81st Street rent stabilized?" Answers from the DHCR register
/// the app ships, for New York City only, without opening the app.
struct IsRentStabilizedIntent: AppIntent {
    static let title: LocalizedStringResource = "Is a building rent stabilized?"
    static let description = IntentDescription("Check a New York City address, or one of your saved buildings, against the rent-stabilized building register.")

    @Parameter(title: "Saved building") var building: BuildingEntity?
    @Parameter(title: "Address") var address: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Is \(\.$address) rent stabilized?") { \.$building }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let said: String
        if let building {
            said = try await Self.answer(bbl: building.id)
        } else if let address {
            said = try await Self.answer(address: address)
        } else {
            // Siri asks for it rather than failing.
            throw $address.needsValueError("What's the address? Say a New York street address, like 200 West 81st Street.")
        }
        return .result(value: said, dialog: "\(said)")
    }

    @MainActor static func answer(bbl: String) async throws -> String {
        guard BBL.isValid(bbl), let b = await BuildingDirectory.nyc()[bbl] else { throw RenterIntentError.buildingGone }
        return yes(b)
    }

    @MainActor static func answer(address: String) async throws -> String {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard AddressMatch.isPlausible(text) else { throw RenterIntentError.notAnAddress }
        let hits = AddressMatch.find(text, in: await BuildingDirectory.nyc().values)
        return Self.words(for: hits, asked: text)
    }

    /// What Siri says, from the matches (pure, unit-tested).
    static func words(for hits: [Building], asked: String) -> String {
        switch hits.count {
        case 0:
            return String(localized: "I couldn't find \(asked) on New York's rent-stabilized building register. Check the spelling, or ask the landlord or DHCR for the apartment's rent history.")
        case 1:
            return yes(hits[0])
        default:
            let places = hits.prefix(3).map { "\($0.address), \($0.borough)" }.joined(separator: "; ")
            return String(localized: "\(hits.count) buildings at that address are on the rent-stabilized register: \(places). Say the borough to pick one.")
        }
    }

    static func yes(_ b: Building) -> String {
        String(localized: "Yes. \(b.address) in \(b.neighborhood), \(b.borough) is on New York's rent-stabilized building register, so at least some of its apartments are rent stabilized.")
    }
}

/// Opens a building's page: from Siri ("Open 172 Union St in Find A Crib"),
/// Shortcuts, or a Spotlight result for a saved building.
struct OpenBuildingIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open a building"
    static let description = IntentDescription("Open a rent-stabilized building's page in Find A Crib.")
    static let openAppWhenRun = true

    @Parameter(title: "Building") var target: BuildingEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        guard BBL.isValid(target.id), await BuildingDirectory.nyc()[target.id] != nil else { throw RenterIntentError.buildingGone }
        await IntentRouter.open(.building(target.id))
        return .result()
    }
}

/// Opens a lottery's page (Siri, Shortcuts, a Spotlight result).
struct OpenLotteryIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open a housing lottery"
    static let description = IntentDescription("Open a New York housing lottery's page in Find A Crib.")
    static let openAppWhenRun = true

    @Parameter(title: "Lottery") var target: LotteryEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        guard LotteryEntity.isValid(target.id),
              await LotteryFeed.shared.allLoaded().contains(where: { $0.id == target.id }) else { throw RenterIntentError.lotteryGone }
        await IntentRouter.open(.lottery(target.id))
        return .result()
    }
}

/// "Show my saved searches in Find A Crib."
struct ShowSavedSearchesIntent: AppIntent {
    static let title: LocalizedStringResource = "Show my saved searches"
    static let description = IntentDescription("Open your saved searches in Find A Crib.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        await IntentRouter.open(.savedSearches)
        return .result()
    }
}

/// Runs one of the person's saved searches.
struct OpenSavedSearchIntent: OpenIntent {
    static let title: LocalizedStringResource = "Run a saved search"
    static let description = IntentDescription("Open the results of one of your saved searches.")
    static let openAppWhenRun = true

    @Parameter(title: "Saved search") var target: SavedSearchEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        // Only one of this phone's own saved searches; anything else is gone.
        guard let s = BuildingDirectory.currentActivity.savedSearches.first(where: { $0.id == target.id }) else {
            return .result()
        }
        if let nav = AppNav.current {
            nav.tab = .activity
            nav.activityPath = [.results(s.query)]
        } else {
            AppNav.launchLink = .savedSearches
        }
        return .result()
    }
}

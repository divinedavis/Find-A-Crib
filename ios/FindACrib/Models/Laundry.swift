import Foundation

/// Washer and dryer, as the listing itself says (owner, 2026-12-31: "Is it
/// possible to find if a place has a washer or dryer and put it on the
/// rerental or lottery cards?", then "When found, we should put washer and
/// dryer there or say unknown or no washer dryer").
///
/// The server reads each lottery's amenity list and each re-rental's page or
/// flyer into one of four words (pipeline/laundry.py). A listing that says
/// nothing carries none, and the card says "unknown": silence is never
/// shown as "no". Anything else that arrives reads as unknown too.
enum Laundry: String, CaseIterable {
    case inUnit = "in_unit"
    case someUnits = "some_units"
    case building
    case none

    init?(_ raw: String?) {
        guard let raw, let v = Laundry(rawValue: raw) else { return nil }
        self = v
    }

    var text: String {
        switch self {
        case .inUnit: String(localized: "Washer/dryer in unit")
        case .someUnits: String(localized: "Washer/dryer in some units")
        case .building: String(localized: "Laundry in building")
        case .none: String(localized: "No washer/dryer")
        }
    }

    /// What a card or page prints for the feed's value, known or not.
    static func text(_ raw: String?) -> String {
        Laundry(raw)?.text ?? String(localized: "Washer/dryer unknown")
    }

    /// The line on a card: green when the apartment has its own.
    static func line(_ raw: String?) -> CardStatus {
        let v = Laundry(raw)
        return CardStatus(icon: "washer", text: text(raw), tone: v == .inUnit || v == .someUnits ? .good : .plain)
    }

    // MARK: - Filter (owner, 2027-01-01: "Allow users to filter on washer in
    // unit, no washer, or in building")

    /// The three choices in the Lotteries tab's Filter sheet.
    enum Want: String, CaseIterable, Hashable {
        case inUnit = "in_unit"
        case building
        case none

        var label: String {
            switch self {
            case .inUnit: String(localized: "In unit")
            case .building: String(localized: "In building")
            case .none: String(localized: "No washer")
            }
        }

        /// Does a listing whose feed value is `raw` belong under this choice?
        /// "In unit" takes a washer in some of the apartments too. "No
        /// washer" takes the listings that say nothing as well as the ones
        /// that say no: on 2026-12-31 no listing said "no" outright, so a
        /// strict reading would leave the choice empty for good, and the
        /// card under it still reads "unknown", never "no".
        func takes(_ raw: String?) -> Bool {
            switch (self, Laundry(raw)) {
            case (.inUnit, .inUnit?), (.inUnit, .someUnits?), (.building, .building?), (.none, Laundry.none?), (.none, nil): true
            default: false
            }
        }
    }

    /// The saved choice: "in_unit,building". Empty = every listing.
    static let wantKey = "lotteries.laundry"
    static func wants(_ raw: String) -> Set<Want> { Set(raw.split(separator: ",").compactMap { Want(rawValue: String($0)) }) }
    static func raw(_ wants: Set<Want>) -> String { Want.allCases.filter(wants.contains).map(\.rawValue).joined(separator: ",") }

    /// True when nothing is picked, or the listing belongs under one of the picks.
    static func matches(_ raw: String?, want: Set<Want>) -> Bool {
        want.isEmpty || want.contains { $0.takes(raw) }
    }
}

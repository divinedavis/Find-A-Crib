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
}

import ActivityKit
import AppIntents
import Foundation

// Live Activities (owner, 2026-12-26: "Can we implement live notifications?
// Give me 6 variations"; 2026-12-28: "implement all live activities").
//
// The owner's rule, 2026-12-26: "Only show show homes they saved or on thier
// own home". A card is only ever about a lottery or home the person saved,
// or about their own home (Your Crib). Nothing here is started for an alert
// match, a search result or anything else they did not pick, and Apple's
// guidelines say the same from the other side: no ads or promotions in a
// Live Activity, and no spam through one (App Review 4.5.3).
//
// One attributes type for every card, so the phone has one push-to-start
// token and the widget one configuration. Compiled into the app and the
// widget extension (project.yml lists Shared under both).
//
// What moves on a card moves by itself: `Text(timerInterval:)` and the
// system progress bar and ring count on the phone with no update from us.
// So nothing in ContentState drifts (a value that changed with the clock
// would mean an update a second, which the system throttles).

struct CribActivityAttributes: ActivityAttributes {
    enum Kind: String, Codable, CaseIterable, Sendable {
        /// A saved lottery closes tonight.
        case lastDay
        /// A home the person saved has a re-rental open.
        case rerental
        /// They tapped Apply on a saved lottery: the steps on Housing Connect.
        case applying
        /// A freezing night at their own home: what the law says it must be inside.
        case heat
        /// They are going to see a home they saved: its record, on the way in.
        case viewing
    }

    struct ContentState: Codable, Hashable, Sendable {
        /// Applying only: the step the person is on, 1 to `applySteps`. They
        /// move it with the card's button; nothing else changes a card.
        var step: Int = 1
    }

    static let applySteps = 4

    var kind: Kind
    /// lastDay only: 0 = countdown bar, 1 = deadline line (Profile setting).
    var style: Int = 0
    /// What the card is about: a lottery's id, a re-rental's link, a tax lot.
    var key: String
    /// "2702 Creston Avenue"
    var title: String
    /// "Bronx · from $1,842 a month"
    var subtitle: String
    /// Opened when the card is tapped.
    var link: String
    /// When the bar or ring began and where it ends, as Unix seconds: a Date
    /// inside push-to-start JSON is read against 2001, not 1970, and a card
    /// started by the server would count to the wrong year.
    var startEpoch: Double
    var endEpoch: Double
    /// viewing: the building's record, a line each. rerental: "Studio|$1,420"
    /// a pill each. applying: the income range.
    var lines: [String] = []
    /// heat: the outside temperature (°F) by the hour, from 6 PM to 6 AM.
    var temps: [Int] = []
    /// The app's language when the card started (Profile › Language can
    /// differ from the phone's), so the card reads like the app.
    var lang: String? = nil

    var start: Date { Date(timeIntervalSince1970: startEpoch) }
    var end: Date { Date(timeIntervalSince1970: endEpoch) }
    /// Never an empty or backwards range: `Text(timerInterval:)` traps on one.
    var span: ClosedRange<Date> { start...max(end, start.addingTimeInterval(1)) }
    func remaining(from now: Date) -> ClosedRange<Date> { min(now, end)...max(end, min(now, end).addingTimeInterval(1)) }
    var url: URL? { URL(string: link) }
}

/// The "Next step" button on the applying card. A Live Activity can only run
/// a button through an App Intent; this one runs in the app's process.
struct NextApplyStepIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Next step"
    static let isDiscoverable = false

    @Parameter(title: "Lottery") var key: String

    init() {}
    init(key: String) { self.key = key }

    func perform() async throws -> some IntentResult {
        // `ActivityKit.Activity`, spelled out: the app has its own `Activity`
        // (saved buildings), which shadows ActivityKit's in that target.
        for a in ActivityKit.Activity<CribActivityAttributes>.activities
        where a.attributes.kind == .applying && a.attributes.key == key {
            let next = a.content.state.step + 1
            if next > CribActivityAttributes.applySteps {
                await a.end(nil, dismissalPolicy: .immediate)
            } else {
                await a.update(ActivityContent(state: .init(step: next), staleDate: a.content.staleDate))
            }
        }
        return .result()
    }
}

/// The ✕ on every card and "Dismiss" in the open island (owner, 2026-12-31,
/// of the heat card open in the island: "Give ability to dismiss these
/// notifications"). iOS already lets a card be swiped off the Lock Screen;
/// the island has no such gesture, only hiding, so the way out is on the
/// card itself. It runs in the app's process, like the Next step button.
struct DismissLiveIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Dismiss"
    static let isDiscoverable = false

    @Parameter(title: "Kind") var kind: String
    @Parameter(title: "Card") var key: String

    init() {}
    init(kind: CribActivityAttributes.Kind, key: String) {
        self.kind = kind.rawValue
        self.key = key
    }

    func perform() async throws -> some IntentResult {
        CribLiveDismissals.note(kind: kind, key: key)
        for a in ActivityKit.Activity<CribActivityAttributes>.activities
        where a.attributes.kind.rawValue == kind && a.attributes.key == key {
            await a.end(nil, dismissalPolicy: .immediate)
        }
        return .result()
    }
}

/// What a dismissed card leaves behind, in the app's own settings: the card
/// counts as shown, so the next time the app opens it does not put the same
/// one back (a card our server started was never marked by the app). Only
/// the key the app already stores for every card it starts; nothing is
/// counted or sent anywhere (the owner said no to button-tap tracking,
/// 2026-12-08).
enum CribLiveDismissals {
    static let shownKey = "live.shown.v1"

    static func note(kind: String, key: String, defaults: UserDefaults = .standard, now: Date = Date()) {
        guard CribActivityAttributes.Kind(rawValue: kind) != nil, !key.isEmpty, key.count <= 200 else { return }
        var shown = defaults.dictionary(forKey: shownKey) as? [String: Double] ?? [:]
        shown[kind + "|" + key] = now.timeIntervalSince1970
        defaults.set(shown, forKey: shownKey)
    }
}

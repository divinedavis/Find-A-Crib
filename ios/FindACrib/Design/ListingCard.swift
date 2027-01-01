import SwiftUI

/// One card for the Lotteries tab's three panes (owner, 2026-12-05: "I want
/// nyc, rerental and voucher cards to look similar", then "I like this one"):
/// the photo with what kind of listing it is and a save heart; the name and
/// one line under it; three boxes (rent, size, and whether you can get it:
/// your income, or the voucher); one line about the listing; the main button
/// with small round buttons beside it. The content is each pane's own.
enum CardTone { case plain, good, warn, info }

struct CardTile: Identifiable {
    let label: String
    let value: String
    var tone: CardTone = .plain
    var id: String { label }
}

struct CardStatus {
    let icon: String
    let text: String
    var tone: CardTone = .plain
}

struct ListingCard<Photo: View, Trailing: View>: View {
    let kind: (icon: String, text: String)
    let saved: Bool
    let onToggleSave: () -> Void
    let title: String
    let subtitle: String?
    let titleID: String
    let onOpen: () -> Void
    let tiles: [CardTile]
    var status: CardStatus? = nil
    /// A second line of its own, under the boxes: the washer and dryer
    /// (owner, 2026-12-31). Always one line, so cards in a row stay level.
    var note: CardStatus? = nil
    let primaryTitle: String?
    var primaryID: String = ""
    /// nil when the title carries its own arrow ("StreetEasy ↗").
    var primaryIcon: String? = "arrow.up.right"
    /// The photo tag's own id, for a feed that names it (Search's re-rentals).
    var kindID: String? = nil
    var onPrimary: () -> Void = {}
    @ViewBuilder let photo: Photo
    @ViewBuilder let trailing: Trailing

    static var photoHeight: CGFloat { 190 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The placeholder under the photo: a listing with no photo and no
            // map point still has its photo area, tag and heart.
            ZStack { ImagePlaceholder(); photo }
                .frame(height: Self.photoHeight).frame(maxWidth: .infinity).clipped()
                // A sideways swipe on the photo stays on this section
                // (owner, 2026-12-06); see PhotoSwipeGuard.
                .background(PhotoSwipeGuard())
                .overlay(alignment: .topLeading) { kindTag.padding(10) }
                .overlay(alignment: .topTrailing) { heart.padding(4) }
            VStack(alignment: .leading, spacing: 0) {
                Button(action: onOpen) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.se(20, .bold)).foregroundStyle(SE.ink).multilineTextAlignment(.leading).lineLimit(2)
                        if let subtitle {
                            Text(subtitle).font(.se(14)).foregroundStyle(SE.ink2).lineLimit(1).minimumScaleFactor(0.85)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(titleID)
                .accessibilityHint(Text("Opens the details"))
                HStack(spacing: 8) { ForEach(tiles) { tileView($0) } }
                    .padding(.top, 10)
                if let note {
                    // The picture is decoration: the words are the element,
                    // as plain text (one merged element read as a control
                    // to the audit, with a hit area too small to be one).
                    HStack(spacing: 7) {
                        Image(systemName: note.icon).accessibilityHidden(true)
                        Text(note.text).lineLimit(1).minimumScaleFactor(0.8)
                            .accessibilityIdentifier("card-laundry")
                    }
                    .font(.se(14, .semibold)).foregroundStyle(Self.ink(note.tone))
                    .padding(.top, 10)
                }
                if let status {
                    Label(status.text, systemImage: status.icon)
                        .font(.se(14, .semibold)).foregroundStyle(Self.ink(status.tone))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.top, 10)
                }
                HStack(spacing: 8) {
                    if let primaryTitle {
                        SEPrimaryButton(title: primaryTitle, icon: primaryIcon, action: onPrimary)
                            .accessibilityIdentifier(primaryID)
                    } else {
                        Spacer()
                    }
                    trailing
                }
                .padding(.top, 12)
            }
            .padding(14)
        }
        .background(SE.surface)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var kindTag: some View {
        Label(kind.text, systemImage: kind.icon)
            .font(.se(13, .bold)).foregroundStyle(.white).lineLimit(1)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.black.opacity(0.55), in: Capsule())
            .allowsHitTesting(false)
            .accessibilityIdentifier(kindID ?? "card-kind")
    }

    private var heart: some View {
        Button(action: onToggleSave) {
            Image(systemName: saved ? "heart.fill" : "heart")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(saved ? Color(hex: 0xE0457B) : .white)
                .frame(width: 36, height: 36).background(.black.opacity(0.55), in: Circle())
                .frame(width: 44, height: 44).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(saved ? "Remove from saved" : "Save"))
        .accessibilityIdentifier("card-save")
    }

    private func tileView(_ t: CardTile) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t.label).font(.se(12, .bold)).kerning(0.5).textCase(.uppercase)
                .foregroundStyle(t.tone == .plain ? SE.ink2 : Self.ink(t.tone)).lineLimit(1)
            Text(t.value).font(.se(17, .bold)).foregroundStyle(t.tone == .plain ? SE.ink : Self.ink(t.tone))
                .lineLimit(1).minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 9)
        .background(Self.fill(t.tone), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    static func ink(_ t: CardTone) -> Color {
        switch t {
        case .plain: SE.ink2
        case .good: SE.goodInk
        case .warn: SE.warnInk
        case .info: SE.royalInk
        }
    }
    static func fill(_ t: CardTone) -> Color {
        switch t {
        case .good: SE.goodWash
        case .warn: SE.warnWash
        default: Color(.tertiarySystemFill)
        }
    }
}

/// The small round buttons beside a card's main button.
struct CardRoundIcon: View {
    let icon: String
    var body: some View {
        Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(SE.royalInk)
            .frame(width: 46, height: 46).background(Color(.tertiarySystemFill), in: Circle())
            .contentShape(Circle())
    }
}

/// Share as a round button; VoiceOver and the tests read "Share".
struct CardShareButton: View {
    let url: URL
    var message: Text? = nil
    var body: some View {
        Group {
            if let message { ShareLink(item: url, message: message) { label } } else { ShareLink(item: url) { label } }
        }
        .accessibilityLabel(Text("Share"))
    }
    private var label: some View {
        Label { Text("Share") } icon: { CardRoundIcon(icon: "square.and.arrow.up") }.labelStyle(.iconOnly)
    }
}

enum CardText {
    /// "$2,310" or "$2,310+" for a range: the box has room for one number.
    static func rent(_ lo: Int?, _ hi: Int?) -> String? {
        guard let lo, lo > 0 else { return nil }
        return (hi ?? lo) > lo ? "$\(lo.formatted())+" : "$\(lo.formatted())"
    }
    /// 0 = studio: "Studio", "1 bed", "1–2 bed", "Studio–2 bed".
    static func beds(_ sizes: Set<Int>) -> String? {
        guard let lo = sizes.min(), let hi = sizes.max() else { return nil }
        let top = hi >= 4 ? "4+" : "\(hi)"
        if lo == hi { return lo == 0 ? String(localized: "Studio") : String(localized: "\(top) bed") }
        return lo == 0 ? String(localized: "Studio–\(top) bed") : String(localized: "\(lo)–\(top) bed")
    }
    /// "$82k–$198k", "$82k+", "Up to $95k".
    static func income(_ lo: Int?, _ hi: Int?) -> String? {
        let k = { (n: Int) in n >= 1000 ? "$\(n / 1000)k" : "$\(n)" }
        switch (lo, hi) {
        case let (lo?, hi?) where hi > lo: return "\(k(lo))–\(k(hi))"
        case let (lo?, _): return "\(k(lo))+"
        case let (nil, hi?): return String(localized: "Up to \(k(hi))")
        default: return nil
        }
    }
    /// The income box: green when you qualify, amber when you don't, else
    /// the range itself.
    static func incomeTile(_ v: Qualify.Verdict?, range: String?) -> CardTile {
        switch v {
        case .yes?: return CardTile(label: String(localized: "Income"), value: String(localized: "You fit ✓"), tone: .good)
        case .high?: return CardTile(label: String(localized: "Income"), value: String(localized: "Over limit"), tone: .warn)
        case .low?: return CardTile(label: String(localized: "Income"), value: String(localized: "Under minimum"), tone: .warn)
        default: return CardTile(label: String(localized: "Income"), value: range ?? String(localized: "See listing"))
        }
    }
    static func notListed() -> String { String(localized: "Not listed") }
}

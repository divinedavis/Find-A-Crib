import SwiftUI

/// "Who can apply" on a re-rental's page, by household size (owner,
/// 2026-12-01, option 2 of 5: "Let's use this one and remember the household
/// size from their last selection"). Pick 1–5 people; every apartment that
/// takes that many shows its income band and, when we know their income,
/// whether they fit. Replaces a list of one row per apartment per household
/// size (19 rows on 240 Willoughby).
enum WhoCanApply {
    /// The last size picked here, kept on the phone.
    static let savedKey = "whoCanApply.household"

    struct Line: Hashable {
        let beds: Int?
        let rent: Int?
        let incomeMin: Int?
        let incomeMax: Int?
    }
    enum Fit: Equatable { case fits, earnMore, overLimit }

    /// Every household size the table names.
    static func sizes(_ rows: [Qualify.Row]) -> [Int] {
        var s = Set<Int>()
        for r in rows {
            guard let lo = r.household_size_min ?? r.household_size_max else { continue }
            let hi = max(lo, r.household_size_max ?? lo)
            for n in lo...min(hi, 12) { s.insert(n) }
        }
        return s.sorted()
    }
    /// The size to start on: the last one picked, else the household from
    /// their qualify settings, else the smallest the table names.
    static func start(sizes: [Int], saved: Int, qualifyHousehold: Int?) -> Int? {
        if sizes.contains(saved) { return saved }
        if let q = qualifyHousehold, sizes.contains(q) { return q }
        return sizes.first
    }
    /// The apartments that take `n` people, cheapest first, one line each.
    static func lines(_ rows: [Qualify.Row], for n: Int) -> [Line] {
        var out: [Line] = []
        for r in rows {
            let lo = r.household_size_min ?? r.household_size_max, hi = r.household_size_max ?? r.household_size_min
            if let lo, n < lo { continue }
            if let hi, n > hi { continue }
            guard r.income_min != nil || r.income_max != nil else { continue }
            let l = Line(beds: r.beds, rent: r.rent, incomeMin: r.income_min, incomeMax: r.income_max)
            if !out.contains(l) { out.append(l) }
        }
        return out.sorted { ($0.beds ?? 0, $0.rent ?? 0) < ($1.beds ?? 0, $1.rent ?? 0) }
    }
    static func fit(_ l: Line, income: Int?) -> Fit? {
        guard let income else { return nil }
        if let lo = l.incomeMin, income < lo { return .earnMore }
        if let hi = l.incomeMax, income > hi { return .overLimit }
        return .fits
    }
    /// "2-bedrooms start at 2 people.": sizes on the table that don't take `n`.
    static func note(_ rows: [Qualify.Row], for n: Int) -> String? {
        var start: [Int: Int] = [:]       // beds -> smallest household
        var end: [Int: Int] = [:]         // beds -> largest household
        for r in rows {
            guard let b = r.beds else { continue }
            if let lo = r.household_size_min ?? r.household_size_max { start[b] = min(start[b] ?? lo, lo) }
            if let hi = r.household_size_max ?? r.household_size_min { end[b] = max(end[b] ?? hi, hi) }
        }
        var parts: [String] = []
        for b in start.keys.sorted() {
            if let s = start[b], n < s { parts.append(String(localized: "\(bedName(b, plural: true)) start at \(s) people.")) }
            else if let e = end[b], n > e { parts.append(e == 1 ? String(localized: "\(bedName(b, plural: true)) are for 1 person.")
                                                               : String(localized: "\(bedName(b, plural: true)) are for up to \(e) people.")) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
    static func bedName(_ b: Int, plural: Bool = false) -> String {
        b == 0 ? (plural ? String(localized: "Studios") : String(localized: "Studio"))
               : (plural ? String(localized: "\(b)-bedrooms") : String(localized: "\(b) bed"))
    }
}

struct WhoCanApplyCard: View {
    let rows: [Qualify.Row]
    let income: Int?
    let qualifyHousehold: Int?
    /// The page's own id for the section (rerental-page-who, lottery-page-who).
    var accessibilityID = "rerental-page-who"
    @AppStorage(WhoCanApply.savedKey) private var saved = 0
    @State private var picked: Int?

    private var sizes: [Int] { WhoCanApply.sizes(rows) }
    private var n: Int? { picked ?? WhoCanApply.start(sizes: sizes, saved: saved, qualifyHousehold: qualifyHousehold) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if sizes.count > 1 {
                // Say what the numbers are (owner, 2026-12-01: "This should
                // note this is 1, 2, or 3 people").
                Text("How many people will live there?").font(.se(15, .semibold)).foregroundStyle(SE.ink2)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 8) {
                    ForEach(sizes.prefix(8), id: \.self) { s in
                        Button {
                            picked = s; saved = s
                            Analytics.shared.track("who_can_apply_size", ["n": s])
                        } label: {
                            VStack(spacing: 0) {
                                Text("\(s)").font(.se(18, .bold))
                                Text(s == 1 ? String(localized: "person") : String(localized: "people")).font(.se(11, .semibold))
                                    .lineLimit(1).minimumScaleFactor(0.8)
                            }
                            .foregroundStyle(s == n ? SE.canvas : SE.ink)
                            .frame(maxWidth: .infinity, minHeight: 52)
                                .background(s == n ? SE.ink : SE.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(s == 1 ? Text("1 person") : Text("\(s) people"))
                        .accessibilityAddTraits(s == n ? .isSelected : [])
                        .accessibilityIdentifier("who-size-\(s)")
                    }
                }
            }
            if let n {
                let lines = WhoCanApply.lines(rows, for: n)
                VStack(spacing: 0) {
                    if lines.isEmpty {
                        Text(n == 1 ? String(localized: "No apartment here is for 1 person.") : String(localized: "No apartment here is for \(n) people."))
                            .font(.se(15)).foregroundStyle(SE.ink2).padding(.vertical, 14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                        if i > 0 { Divider() }
                        row(l)
                    }
                }
                .padding(.horizontal, 16)
                .background(SE.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                if let note = WhoCanApply.note(rows, for: n) {
                    Text(note).font(.se(14)).foregroundStyle(SE.ink3)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(accessibilityID)
    }

    private func row(_ l: WhoCanApply.Line) -> some View {
        let money = { (v: Int) in "$" + v.formatted() }
        let title = [l.beds.map { WhoCanApply.bedName($0) }, l.rent.map { money($0) + String(localized: "/mo") }].compactMap { $0 }.joined(separator: " · ")
        let band: String = switch (l.incomeMin, l.incomeMax) {
        case let (lo?, hi?): "\(money(lo)) – \(money(hi))"
        case let (lo?, nil): String(localized: "from \(money(lo))")
        case let (nil, hi?): String(localized: "up to \(money(hi))")
        default: ""
        }
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if title.isEmpty {
                    // A lottery's bands carry no bed or rent: the income is the line.
                    Text(band).font(.se(16, .bold)).foregroundStyle(SE.ink).lineLimit(1).minimumScaleFactor(0.8)
                    Text("Household income").font(.se(14)).foregroundStyle(SE.ink2)
                } else {
                    Text(title).font(.se(16, .bold)).foregroundStyle(SE.ink)
                    Text(band).font(.se(14)).foregroundStyle(SE.ink2).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 8)
            switch WhoCanApply.fit(l, income: income) {
            case .fits?: pill(String(localized: "✓ You fit"), fg: SE.goodInk, bg: SE.goodWash)
            case .earnMore?: pill(String(localized: "Earn more"), fg: SE.ink2, bg: SE.canvas)
            case .overLimit?: pill(String(localized: "Over the limit"), fg: SE.ink2, bg: SE.canvas)
            case nil: EmptyView()
            }
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("who-line")
    }

    private func pill(_ t: String, fg: Color, bg: Color) -> some View {
        Text(t).font(.se(13, .bold)).foregroundStyle(fg).lineLimit(1)
            .padding(.horizontal, 10).padding(.vertical, 6).background(bg, in: Capsule())
    }
}

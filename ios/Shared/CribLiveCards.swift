import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

// What a Live Activity card looks like, in one place for the Lock Screen
// (FindACribWidgets) and for the examples in Profile › Live Activities.
// The owner picked from six designs on 2026-12-26 and asked for all of them
// on 2026-12-28; designs 1 and 2 are two looks of the same card (a saved
// lottery's last day), chosen in Profile.
//
// Only what a Live Activity may draw: a clock that counts by itself, the
// system bar and ring that drain by themselves, and still shapes. Apple caps
// every other animation at two seconds, run when new data arrives. The Lock
// Screen card is capped at 160 pt and clips silently past it.

enum CribLiveColor {
    static let orange = Color(red: 1.0, green: 0.48, blue: 0.20)
    static let teal = Color(red: 110 / 255, green: 186 / 255, blue: 199 / 255)   // the logo's teal
    static let aqua = Color(red: 0.38, green: 0.93, blue: 0.90)
    static let purple = Color(red: 0.72, green: 0.45, blue: 1.0)
    static let pink = Color(red: 1.0, green: 0.36, blue: 0.66)
    static let yellow = Color(red: 0.98, green: 0.86, blue: 0.30)
    static let blue = Color(red: 0.40, green: 0.70, blue: 1.0)
    static let dim = Color.white.opacity(0.55)
    static let faint = Color.white.opacity(0.16)

    static func tint(_ a: CribActivityAttributes) -> Color {
        switch a.kind {
        case .lastDay: a.style == 1 ? aqua : orange
        case .rerental: teal
        case .applying: purple
        case .heat: yellow
        case .viewing: blue
        }
    }
}

extension CribActivityAttributes {
    var symbol: String {
        switch kind {
        case .lastDay: "hourglass"
        case .rerental: "key.fill"
        case .applying: "doc.text.fill"
        case .heat: "thermometer.low"
        case .viewing: "figure.walk"
        }
    }

    /// The name of the step the person is on, 1 to `applySteps`.
    static func stepName(_ step: Int) -> LocalizedStringKey {
        switch step {
        case ...1: "Open the listing"
        case 2: "Sign in to Housing Connect"
        case 3: "Fill in your household and income"
        default: "Submit before the deadline"
        }
    }

    /// The lowest temperature of the night, or nil with no forecast on the card.
    var lowTemp: Int? { temps.min() }
}

private typealias C = CribLiveColor

/// The Lock Screen card. `inApp` draws the ring by hand: inside an app the
/// system's timer ring is a spinner, on the Lock Screen it is a ring.
struct CribLiveCard: View {
    let a: CribActivityAttributes
    var state = CribActivityAttributes.ContentState()
    var inApp = false
    var now = Date()

    var body: some View {
        Group {
            switch a.kind {
            case .lastDay: if a.style == 1 { line } else { ticks }
            case .rerental: rerental
            case .applying: applying
            case .heat: heat
            case .viewing: viewing
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .environment(\.colorScheme, .dark)
        .environment(\.locale, a.lang.map(Locale.init(identifier:)) ?? .current)
    }

    private func small(_ t: Text, _ tint: Color, bold: Bool = true) -> some View {
        t.font(.system(size: 13, weight: bold ? .semibold : .medium)).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.75)
    }
    private func head(_ s: String, size: CGFloat = 17) -> some View {
        Text(verbatim: s).font(.system(size: size, weight: .semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
    }
    private func sub(_ s: String) -> some View {
        Text(verbatim: s).font(.system(size: 12.5, weight: .medium)).foregroundStyle(C.dim).lineLimit(1).minimumScaleFactor(0.75)
    }
    private func timer(size: CGFloat, tint: Color, width: CGFloat, align: Alignment = .trailing) -> some View {
        Text(timerInterval: a.remaining(from: now), countsDown: true)
            .font(.system(size: size, weight: .semibold)).monospacedDigit().foregroundStyle(tint)
            .multilineTextAlignment(align == .center ? .center : (align == .leading ? .leading : .trailing))
            .frame(width: width, alignment: align)
    }
    /// The ✕ at the top right of every card (DismissLiveIntent). The mark is
    /// small and its tap area larger; the negative padding keeps the card's
    /// first row, and so the card, the height it was: the Lock Screen clips
    /// a card past 160 pt. An example in Profile shows it but does nothing.
    private var close: some View {
        Button(intent: DismissLiveIntent(kind: a.kind, key: a.key)) {
            Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.85))
                .frame(width: 22, height: 22).background(C.faint, in: Circle())
                .frame(width: 36, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -9).padding(.trailing, -9).padding(.leading, -2)
        .allowsHitTesting(!inApp)
        .accessibilityLabel(Text("Dismiss"))
        .accessibilityIdentifier("live-dismiss")
    }

    private func chip(_ t: Text, tint: Color) -> some View {
        t.font(.system(size: 14, weight: .semibold)).foregroundStyle(tint).lineLimit(1)
            .padding(.horizontal, 16).frame(height: 34).background(tint.opacity(0.2)).clipShape(Capsule())
    }

    // 1. A saved lottery closes tonight. The bar is the system progress bar
    // cut into ticks, so it drains by itself with no update from us.
    private var ticks: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                small(Text("Saved lottery closes tonight"), C.orange)
                Spacer()
                small(Text(a.end, style: .time), C.dim, bold: false)
                close
            }
            ProgressView(timerInterval: a.span, countsDown: true, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                .progressViewStyle(.linear).tint(C.orange)
                .scaleEffect(x: 1, y: 7, anchor: .center)
                .frame(height: 28)
                .mask(HStack(spacing: 3.5) { ForEach(0..<38, id: \.self) { _ in RoundedRectangle(cornerRadius: 2.5) } })
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) { head(a.title); sub(a.subtitle) }
                Spacer(minLength: 8)
                timer(size: 30, tint: C.orange, width: 128)
            }
        }
    }

    // 2. The same event, calmer: one line from this afternoon to midnight.
    private var line: some View {
        VStack(spacing: 10) {
            HStack {
                head(a.title, size: 14)
                Spacer(minLength: 8)
                small(Text("Saved lottery"), C.dim, bold: false)
                close
            }
            HStack(spacing: 12) {
                Text("TODAY").font(.system(size: 21, weight: .medium)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                ProgressView(timerInterval: a.span, countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                    .progressViewStyle(.linear).tint(C.aqua)
                    .scaleEffect(x: 1, y: 3.4, anchor: .center)
                    .clipShape(Capsule())
                Text("CLOSES").font(.system(size: 21, weight: .medium)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
            }
            HStack {
                sub(a.subtitle)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    small(Text("Closes in"), C.aqua)
                    timer(size: 14, tint: C.aqua, width: 62, align: .leading)
                }
                Spacer(minLength: 8)
                small(Text(a.end, style: .time), C.dim, bold: false)
            }
        }
    }

    // 3. A home the person saved has a re-rental open.
    private var rerental: some View {
        let colors: [[Color]] = [[C.teal, C.aqua], [C.blue, C.purple], [C.purple, C.pink]]
        let pills = Array(a.lines.prefix(3))
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                small(Text("Re-rental at a saved home"), C.teal)
                Spacer(minLength: 8)
                small(Text("Open now"), C.dim, bold: false)
                close
            }
            if !pills.isEmpty {
                HStack(spacing: 6) {
                    ForEach(Array(pills.enumerated()), id: \.offset) { i, p in
                        let parts = p.split(separator: "|", maxSplits: 1).map(String.init)
                        pill(parts.first ?? "", parts.count > 1 ? parts[1] : "", colors[i % colors.count])
                    }
                }
            }
            HStack {
                VStack(alignment: .leading, spacing: 2) { head(a.title, size: 16); sub(a.subtitle) }
                Spacer(minLength: 8)
                chip(Text("See it"), tint: C.teal)
            }
        }
    }

    private func pill(_ top: String, _ rent: String, _ colors: [Color]) -> some View {
        HStack(spacing: 5) {
            Text(verbatim: top).font(.system(size: 12, weight: .semibold)).foregroundStyle(.black.opacity(0.7))
            Text(verbatim: rent).font(.system(size: 14, weight: .bold)).foregroundStyle(.black)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, 10).frame(height: 38).frame(maxWidth: .infinity)
        .background(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
        .clipShape(Capsule())
    }

    // 4. They tapped Apply on a lottery they saved and are on Housing
    // Connect: the steps and the income range stay one glance away. They
    // move it forward with the button; we cannot see the other site.
    private var applying: some View {
        let step = min(max(state.step, 1), CribActivityAttributes.applySteps)
        let symbols = ["doc.text.fill", "person.crop.circle.fill", "square.and.pencil", "checkmark"]
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                small(Text("Applying · \(a.title)"), C.purple)
                Spacer(minLength: 8)
                small(Text("Step \(step) of \(CribActivityAttributes.applySteps)"), C.dim, bold: false)
                close
            }
            ZStack(alignment: .leading) {
                Capsule().fill(C.purple.opacity(0.28)).frame(height: 6).padding(.horizontal, 15)
                GeometryReader { g in
                    Capsule().fill(C.purple)
                        .frame(width: (g.size.width - 30) * CGFloat(step - 1) / CGFloat(CribActivityAttributes.applySteps - 1), height: 6)
                        .offset(x: 15, y: (g.size.height - 6) / 2)
                }
                HStack {
                    ForEach(1...CribActivityAttributes.applySteps, id: \.self) { n in
                        dot(symbols[n - 1], state: n < step ? 2 : (n == step ? 1 : 0))
                        if n < CribActivityAttributes.applySteps { Spacer() }
                    }
                }
            }.frame(height: 32)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(CribActivityAttributes.stepName(step)).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                    sub(a.lines.first ?? a.subtitle)
                }
                Spacer(minLength: 8)
                Button(intent: NextApplyStepIntent(key: a.key)) {
                    chip(step >= CribActivityAttributes.applySteps ? Text("Done") : Text("Next step"), tint: C.purple)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// state: 2 done, 1 now, 0 to come.
    private func dot(_ symbol: String, state: Int) -> some View {
        ZStack {
            Circle().fill(state == 0 ? Color(red: 0.22, green: 0.14, blue: 0.32) : C.purple)
            if state == 1 { Circle().stroke(C.purple.opacity(0.45), lineWidth: 5).padding(-5) }
            Image(systemName: symbol).font(.system(size: 13, weight: .bold)).foregroundStyle(state == 0 ? C.purple.opacity(0.7) : .white)
        }.frame(width: 30, height: 30)
    }

    // 5. A freezing night at their own home (Your Crib): what New York's
    // heat law says the apartment must be. The bars are the forecast by the
    // hour from 6 PM to 6 AM; the first four are the hours before 10 PM.
    private var heat: some View {
        let temps = a.temps
        let low = Double(temps.min() ?? 0), high = Double(temps.max() ?? 1)
        let range = max(high - low, 1)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                small(Text("Heat watch · Your Crib"), C.yellow)
                Spacer(minLength: 8)
                if let l = a.lowTemp { small(Text("Low of \(l)° tonight"), .white, bold: false) }
                close
            }
            if !temps.isEmpty {
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(Array(temps.enumerated()), id: \.offset) { i, t in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(i < 4 ? C.yellow : C.blue.opacity(0.85))
                            .frame(height: CGFloat(10 + (Double(t) - low) / range * 28))
                            .frame(maxWidth: .infinity)
                    }
                }.frame(height: 38, alignment: .bottom)
                // 10 PM is the fifth of thirteen bars, so its label starts
                // four thirteenths along, under that bar.
                GeometryReader { g in
                    ZStack(alignment: .topLeading) {
                        Text("6 PM")
                        Text("10 PM").offset(x: g.size.width * 4 / CGFloat(max(temps.count, 1)))
                        Text("6 AM").frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                .frame(height: 13)
                .font(.system(size: 10.5, weight: .medium)).foregroundStyle(C.dim).lineLimit(1)
            }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Inside must be 68° or more").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                    Text("Until 10 PM, then 62° until 6 AM").font(.system(size: 12.5, weight: .medium)).foregroundStyle(C.dim).lineLimit(1).minimumScaleFactor(0.75)
                }
                Spacer(minLength: 8)
                chip(Text("No heat?"), tint: C.yellow)
            }
        }
    }

    // 6. They are going to see a home they saved: the building's record is
    // on the Lock Screen when they are standing in it.
    private var viewing: some View {
        HStack(spacing: 16) {
            ZStack {
                if inApp {
                    let total = max(a.end.timeIntervalSince(a.start), 1)
                    let left = min(max(a.end.timeIntervalSince(now) / total, 0), 1)
                    Circle().stroke(C.faint, lineWidth: 7)
                    Circle().trim(from: 0, to: left).stroke(C.blue, style: StrokeStyle(lineWidth: 7, lineCap: .round)).rotationEffect(.degrees(-90))
                } else {
                    ProgressView(timerInterval: a.span, countsDown: true, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                        .progressViewStyle(.circular).tint(C.blue)
                }
                VStack(spacing: 0) {
                    timer(size: 16, tint: .white, width: 60, align: .center)
                    Text("to go").font(.system(size: 10.5, weight: .medium)).foregroundStyle(C.dim)
                }
            }.frame(width: 88, height: 88)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    small(Text("Viewing at"), C.blue)
                    small(Text(a.end, style: .time), C.blue)
                }
                head(a.title)
                ForEach(Array(a.lines.prefix(3).enumerated()), id: \.offset) { _, l in fact(l) }
            }
            Spacer(minLength: 0)
        }
        // This card has no top row: the ✕ sits in its corner, 9 pt down so
        // its ring is level with the first line.
        .overlay(alignment: .topTrailing) { close.padding(.top, 9) }
    }

    /// "v|12 open violations": v = violations, p = pests, l = on the list.
    private func fact(_ line: String) -> some View {
        let parts = line.split(separator: "|", maxSplits: 1).map(String.init)
        let kind = parts.count > 1 ? parts[0] : "l"
        let text = parts.count > 1 ? parts[1] : line
        let (symbol, tint): (String, Color) = switch kind {
        case "v": ("exclamationmark.triangle.fill", C.orange)
        case "p": ("ant.fill", C.pink)
        default: ("checkmark.seal.fill", C.teal)
        }
        return HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(tint).frame(width: 15)
            Text(verbatim: text).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.9)).lineLimit(1).minimumScaleFactor(0.75)
        }
    }
}

/// The small things on each side of the camera, and the icon alone when
/// another app's activity shares the island.
struct CribIslandLeading: View {
    let a: CribActivityAttributes
    var body: some View {
        Image(systemName: a.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(CribLiveColor.tint(a))
    }
}

struct CribIslandTrailing: View {
    let a: CribActivityAttributes
    let state: CribActivityAttributes.ContentState
    var now = Date()
    var body: some View {
        let tint = CribLiveColor.tint(a)
        Group {
            switch a.kind {
            case .lastDay, .viewing:
                Text(timerInterval: a.remaining(from: now), countsDown: true)
                    .monospacedDigit().multilineTextAlignment(.trailing).frame(width: 58, alignment: .trailing)
            case .rerental: Text("New")
            case .applying: Text("\(min(max(state.step, 1), CribActivityAttributes.applySteps)) of \(CribActivityAttributes.applySteps)")
            case .heat: Text(verbatim: "68°+")
            }
        }
        .font(.system(size: 14, weight: .semibold)).foregroundStyle(tint).lineLimit(1)
        .environment(\.locale, a.lang.map(Locale.init(identifier:)) ?? .current)
    }
}

/// The island pulled open: what the card is, the place, and its one number.
struct CribIslandExpanded: View {
    let a: CribActivityAttributes
    let state: CribActivityAttributes.ContentState
    var now = Date()

    var body: some View {
        let tint = CribLiveColor.tint(a)
        HStack(spacing: 10) {
            words(tint)
            // The island cannot be swiped away, only hidden: the way to end
            // a card from here is this button (owner, 2026-12-31).
            Button(intent: DismissLiveIntent(kind: a.kind, key: a.key)) {
                Text("Dismiss").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                    .padding(.horizontal, 14).frame(height: 32).background(Color.white.opacity(0.18), in: Capsule())
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityIdentifier("live-island-dismiss")
        }
        .environment(\.locale, a.lang.map(Locale.init(identifier:)) ?? .current)
    }

    private func words(_ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: a.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
            Group {
                switch a.kind {
                case .applying: Text(CribActivityAttributes.stepName(min(max(state.step, 1), CribActivityAttributes.applySteps)))
                case .heat: Text("Inside must be 68° or more")
                case .viewing: Text(verbatim: a.lines.first.map { $0.split(separator: "|", maxSplits: 1).last.map(String.init) ?? $0 } ?? a.subtitle)
                default: Text(verbatim: a.subtitle)
                }
            }
            .font(.system(size: 13, weight: .medium)).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension CribActivityAttributes {
    /// The label over the island's left side when it is open.
    var islandLabel: LocalizedStringKey {
        switch kind {
        case .lastDay: "Last day"
        case .rerental: "Re-rental"
        case .applying: "Applying"
        case .heat: "Heat watch"
        case .viewing: "Viewing"
        }
    }
}

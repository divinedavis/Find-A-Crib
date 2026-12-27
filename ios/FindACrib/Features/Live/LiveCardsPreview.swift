import SwiftUI

// PREVIEW ONLY, branch `live-activities-preview` (owner, 2026-12-26: "Can we
// implement live notifications? Give me 6 variations" / "Preview them to me
// first"). Six Live Activity designs drawn on a stand-in lock screen so the
// owner can pick before anything real is built. Nothing here starts an
// ActivityKit activity, and none of it is reachable without `--live-preview`.
//
// The owner's rule (2026-12-26, "Only show homes they saved or on their own
// home"): a Live Activity is only ever about a home or lottery the person
// saved, or about their own home (Your Crib). Never one they did not pick.
//
// The cards use only what a real Live Activity can draw: a clock that counts
// by itself (`Text(timerInterval:)`), the system progress bar and ring that
// move by themselves (`ProgressView(timerInterval:)`), and still shapes.
// Apple caps every other animation at two seconds, run when new data
// arrives, so nothing else here moves.
//
// Strings are verbatim on purpose: a preview must not grow the catalog.

enum LiveLook: Int, CaseIterable {
    case lastDayTicks, lastDayLine, rerental, applying, heat, viewing

    var name: String {
        switch self {
        case .lastDayTicks: "1. Last day, countdown bar"
        case .lastDayLine: "2. Last day, deadline line"
        case .rerental: "3. Re-rental at a saved home"
        case .applying: "4. Applying now"
        case .heat: "5. Heat watch"
        case .viewing: "6. Viewing today"
        }
    }
}

private enum LC {
    static let orange = Color(red: 1.0, green: 0.48, blue: 0.20)
    static let teal = Color(red: 110 / 255, green: 186 / 255, blue: 199 / 255)   // the logo's teal
    static let aqua = Color(red: 0.38, green: 0.93, blue: 0.90)
    static let purple = Color(red: 0.72, green: 0.45, blue: 1.0)
    static let pink = Color(red: 1.0, green: 0.36, blue: 0.66)
    static let yellow = Color(red: 0.98, green: 0.86, blue: 0.30)
    static let blue = Color(red: 0.40, green: 0.70, blue: 1.0)
    static let dim = Color.white.opacity(0.55)
    static let faint = Color.white.opacity(0.16)
}

private func T(_ s: String) -> Text { Text(verbatim: s) }

/// The times the sample cards count to, fixed against the moment the page
/// opens so every screenshot reads the same.
struct LiveSample {
    let now: Date
    var dayStart: Date { now.addingTimeInterval(-(2 * 3600 + 47 * 60 + 20)) }   // the card went up at 4 PM
    var midnight: Date { now.addingTimeInterval(5 * 3600 + 12 * 60 + 40) }      // closes in 5:12:40
    var listed: Date { now.addingTimeInterval(-14 * 60) }
    var viewingSet: Date { now.addingTimeInterval(-78 * 60) }
    var viewing: Date { now.addingTimeInterval(42 * 60) }
}

struct LiveCard: View {
    let look: LiveLook
    let s: LiveSample

    var body: some View {
        Group {
            switch look {
            case .lastDayTicks: ticks
            case .lastDayLine: line
            case .rerental: rerental
            case .applying: applying
            case .heat: heat
            case .viewing: viewing
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .background(Color.black.opacity(0.92))
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .environment(\.colorScheme, .dark)
    }

    // 1. A saved lottery closes tonight. The bar is the system progress bar
    // cut into ticks, so it drains by itself with no update from us.
    private var ticks: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                T("Saved lottery closes tonight").font(.system(size: 13, weight: .semibold)).foregroundStyle(LC.orange)
                Spacer()
                T("11:59 PM").font(.system(size: 13, weight: .medium)).foregroundStyle(LC.dim)
            }
            ProgressView(timerInterval: s.dayStart...s.midnight, countsDown: true, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                .progressViewStyle(.linear).tint(LC.orange)
                .scaleEffect(x: 1, y: 7, anchor: .center)
                .frame(height: 28)
                .mask(HStack(spacing: 3.5) { ForEach(0..<38, id: \.self) { _ in RoundedRectangle(cornerRadius: 2.5) } })
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    T("2702 Creston Avenue").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                    T("Bronx · from $1,842 a month").font(.system(size: 13, weight: .medium)).foregroundStyle(LC.dim)
                }
                Spacer()
                Text(timerInterval: s.now...s.midnight, countsDown: true)
                    .font(.system(size: 30, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(LC.orange).multilineTextAlignment(.trailing).frame(width: 128, alignment: .trailing)
            }
        }
    }

    // 2. The same event, calmer: one line from this afternoon to midnight.
    private var line: some View {
        VStack(spacing: 10) {
            HStack {
                T("2702 Creston Avenue").font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                Spacer()
                T("Saved lottery · Bronx").font(.system(size: 13, weight: .medium)).foregroundStyle(LC.dim)
            }
            HStack(spacing: 12) {
                T("TODAY").font(.system(size: 22, weight: .medium)).foregroundStyle(.white)
                ProgressView(timerInterval: s.dayStart...s.midnight, countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                    .progressViewStyle(.linear).tint(LC.aqua)
                    .scaleEffect(x: 1, y: 3.4, anchor: .center)
                    .clipShape(Capsule())
                T("CLOSES").font(.system(size: 22, weight: .medium)).foregroundStyle(.white)
            }
            HStack {
                T("From $1,842").font(.system(size: 13, weight: .medium)).foregroundStyle(LC.dim)
                Spacer()
                HStack(spacing: 4) {
                    T("Closes in").font(.system(size: 14, weight: .semibold)).foregroundStyle(LC.aqua)
                    Text(timerInterval: s.now...s.midnight, countsDown: true)
                        .font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundStyle(LC.aqua)
                        .frame(width: 62, alignment: .leading)
                }
                Spacer()
                T("11:59 PM").font(.system(size: 13, weight: .medium)).foregroundStyle(LC.dim)
            }
        }
    }

    // 3. A home the person saved has a re-rental open today.
    private var rerental: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                T("Re-rental open at a saved home").font(.system(size: 13, weight: .semibold)).foregroundStyle(LC.teal)
                Spacer()
                T("Listed today, 9:02 AM").font(.system(size: 13, weight: .medium)).foregroundStyle(LC.dim)
            }
            HStack(spacing: 6) {
                pill("Studio", "$1,420", [LC.teal, LC.aqua], grow: 1.0)
                pill("1 bed", "$1,690", [LC.blue, LC.purple], grow: 1.15)
                pill("2 beds", "$2,050", [LC.purple, LC.pink], grow: 1.3)
            }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    T("1 Example Avenue").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                    T("Brooklyn · first come, first served").font(.system(size: 12.5, weight: .medium)).foregroundStyle(LC.dim)
                }
                Spacer()
                button("See it", tint: LC.teal)
            }
        }
    }

    private func pill(_ top: String, _ rent: String, _ colors: [Color], grow: CGFloat) -> some View {
        HStack(spacing: 5) {
            T(top).font(.system(size: 12, weight: .semibold)).foregroundStyle(.black.opacity(0.7))
            T(rent).font(.system(size: 14, weight: .bold)).foregroundStyle(.black)
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .padding(.horizontal, 10).frame(height: 38).frame(maxWidth: .infinity)
        .background(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
        .clipShape(Capsule())
    }

    private func button(_ title: String, tint: Color) -> some View {
        T(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint)
            .padding(.horizontal, 16).frame(height: 34)
            .background(tint.opacity(0.2)).clipShape(Capsule())
    }

    // 4. The person tapped Apply on a lottery they saved and is on Housing Connect: the steps and the
    // lottery's income range stay one glance away. They move it forward.
    private var applying: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                T("Applying · 2702 Creston Avenue").font(.system(size: 13, weight: .semibold)).foregroundStyle(LC.purple)
                Spacer()
                T("Step 2 of 4").font(.system(size: 13, weight: .medium)).foregroundStyle(LC.dim)
            }
            ZStack(alignment: .leading) {
                Capsule().fill(LC.purple.opacity(0.28)).frame(height: 6).padding(.horizontal, 15)
                GeometryReader { g in
                    Capsule().fill(LC.purple).frame(width: (g.size.width - 30) / 3, height: 6).offset(x: 15, y: (g.size.height - 6) / 2)
                }
                HStack {
                    step("doc.text.fill", state: 2); Spacer()
                    step("person.crop.circle.fill", state: 1); Spacer()
                    step("paperplane.fill", state: 0); Spacer()
                    step("checkmark", state: 0)
                }
            }.frame(height: 32)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    T("Sign in to Housing Connect").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                    T("Income $68,092 to $273,520").font(.system(size: 12.5, weight: .medium)).foregroundStyle(LC.dim)
                }
                Spacer()
                button("Next step", tint: LC.purple)
            }
        }
    }

    /// state: 2 done, 1 now, 0 to come.
    private func step(_ symbol: String, state: Int) -> some View {
        ZStack {
            Circle().fill(state == 0 ? Color(red: 0.22, green: 0.14, blue: 0.32) : LC.purple)
            if state == 1 { Circle().stroke(LC.purple.opacity(0.45), lineWidth: 5).padding(-5) }
            Image(systemName: symbol).font(.system(size: 13, weight: .bold)).foregroundStyle(state == 0 ? LC.purple.opacity(0.7) : .white)
        }.frame(width: 30, height: 30)
    }

    // 5. A cold night at their own home (Your Crib): what the law says the
    // apartment must be, hour by hour.
    private var heat: some View {
        let temps: [Double] = [36, 34, 33, 31, 30, 29, 28, 28, 27, 26, 26, 25, 27]   // 6 PM to 6 AM
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                T("Heat watch · Your Crib").font(.system(size: 13, weight: .semibold)).foregroundStyle(LC.yellow)
                Spacer()
                T("31° outside").font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
            }
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(Array(temps.enumerated()), id: \.offset) { i, t in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(i == 3 ? Color.white : (i < 4 ? LC.yellow : LC.blue.opacity(0.85)))
                        .frame(height: CGFloat(8 + (t - 24) * 2.6))
                        .frame(maxWidth: .infinity)
                }
            }.frame(height: 42, alignment: .bottom)
            HStack {
                T("6 PM").frame(maxWidth: .infinity, alignment: .leading)
                T("10 PM").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6)
                T("6 AM")
            }.font(.system(size: 10.5, weight: .medium)).foregroundStyle(LC.dim)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    T("Inside must be 68° or more").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                    T("Until 10 PM, then 62° until 6 AM").font(.system(size: 12.5, weight: .medium)).foregroundStyle(LC.dim)
                }
                Spacer()
                button("No heat?", tint: LC.yellow)
            }
        }
    }

    // 6. The person is going to see a home they saved: the building's record is on
    // the lock screen when they are standing in it. The ring is the system's
    // timer ring, so it empties by itself.
    private var viewing: some View {
        HStack(spacing: 16) {
            ZStack {
                // On a real Lock Screen this is the system's timer ring
                // (ProgressView(timerInterval:) in the circular style), which
                // empties by itself. Inside an app that view draws a spinner,
                // so the preview draws the ring at the same point by hand.
                Circle().stroke(LC.faint, lineWidth: 7)
                Circle().trim(from: 0, to: 0.35).stroke(LC.blue, style: StrokeStyle(lineWidth: 7, lineCap: .round)).rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text(timerInterval: s.now...s.viewing, countsDown: true)
                        .font(.system(size: 17, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(.white).multilineTextAlignment(.center).frame(width: 62)
                    T("to go").font(.system(size: 10.5, weight: .medium)).foregroundStyle(LC.dim)
                }
            }.frame(width: 92, height: 92)
            VStack(alignment: .leading, spacing: 6) {
                T("Saved home · viewing at 6:30 PM").font(.system(size: 13, weight: .semibold)).foregroundStyle(LC.blue)
                T("1 Example Avenue").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                fact("exclamationmark.triangle.fill", "12 open violations", LC.orange)
                fact("ant.fill", "Bedbugs reported in 2025", LC.pink)
                fact("checkmark.seal.fill", "On the rent-stabilized list", LC.teal)
            }
            Spacer(minLength: 0)
        }
    }

    private func fact(_ symbol: String, _ text: String, _ tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(tint).frame(width: 15)
            T(text).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.9))
        }
    }
}

/// What the same activity shows in the Dynamic Island while another app is
/// open: one small thing on each side of the camera.
struct LiveIsland: View {
    let look: LiveLook
    let s: LiveSample

    var body: some View {
        HStack {
            leading
            Spacer(minLength: 96)   // the camera
            trailing
        }
        .font(.system(size: 14, weight: .semibold)).monospacedDigit()
        .padding(.horizontal, 12).frame(width: 236, height: 37)
        .background(Color.black).clipShape(Capsule())
    }

    @ViewBuilder private var leading: some View {
        switch look {
        case .lastDayTicks: Image(systemName: "hourglass").foregroundStyle(LC.orange)
        case .lastDayLine: Image(systemName: "building.2.fill").foregroundStyle(LC.aqua)
        case .rerental: Image(systemName: "key.fill").foregroundStyle(LC.teal)
        case .applying: Image(systemName: "doc.text.fill").foregroundStyle(LC.purple)
        case .heat: Image(systemName: "thermometer.low").foregroundStyle(LC.yellow)
        case .viewing: Image(systemName: "figure.walk").foregroundStyle(LC.blue)
        }
    }

    @ViewBuilder private var trailing: some View {
        switch look {
        case .lastDayTicks:
            Text(timerInterval: s.now...s.midnight, countsDown: true).foregroundStyle(LC.orange).multilineTextAlignment(.trailing).frame(width: 58, alignment: .trailing)
        case .lastDayLine:
            Text(timerInterval: s.now...s.midnight, countsDown: true).foregroundStyle(LC.aqua).multilineTextAlignment(.trailing).frame(width: 58, alignment: .trailing)
        case .rerental: T("New").foregroundStyle(LC.teal)
        case .applying: T("2 of 4").foregroundStyle(LC.purple)
        case .heat: T("68°+").foregroundStyle(LC.yellow)
        case .viewing:
            Text(timerInterval: s.now...s.viewing, countsDown: true).foregroundStyle(LC.blue).multilineTextAlignment(.trailing).frame(width: 46, alignment: .trailing)
        }
    }
}

/// One design at a time on a stand-in lock screen; "Next" walks the six.
/// `--live-look N` opens on design N (0 to 5).
struct LiveGalleryView: View {
    @State private var index: Int = {
        let a = CommandLine.arguments
        let n = a.firstIndex(of: "--live-look").flatMap { $0 + 1 < a.count ? Int(a[$0 + 1]) : nil } ?? 0
        return min(max(n, 0), LiveLook.allCases.count - 1)
    }()
    @State private var sample = LiveSample(now: .now)

    var body: some View {
        let look = LiveLook(rawValue: index) ?? .lastDayTicks
        ZStack {
            LinearGradient(colors: [Color(red: 0.10, green: 0.30, blue: 0.36), Color(red: 0.05, green: 0.10, blue: 0.16), Color(red: 0.16, green: 0.10, blue: 0.24)],
                           startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
            VStack(spacing: 0) {
                T(look.name).font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                    .accessibilityIdentifier("live-name").padding(.top, 28)
                Spacer()
                label("On the Lock Screen")
                LiveCard(look: look, s: sample).padding(.horizontal, 12).id(index)
                Spacer().frame(height: 44)
                label("In the Dynamic Island, over other apps")
                LiveIsland(look: look, s: sample).id(index)
                Spacer()
                Button {
                    index = (index + 1) % LiveLook.allCases.count
                } label: {
                    T("Next").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 28).frame(height: 44).background(Color.white.opacity(0.16)).clipShape(Capsule())
                }
                .accessibilityIdentifier("live-next").padding(.bottom, 24)
            }
        }
        .statusBarHidden()
    }

    private func label(_ s: String) -> some View {
        T(s.uppercased()).font(.system(size: 11, weight: .semibold)).kerning(0.8).foregroundStyle(.white.opacity(0.55)).padding(.bottom, 10)
    }
}

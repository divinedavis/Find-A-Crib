import SwiftUI
import UIKit

/// Pull to refresh as a status pill with words, in place of the system
/// spinner (owner, 2026-12-06, option 5 of 5: "Let's do #5"). While the list
/// is pulled the pill says what a pull checks; past `threshold` (one haptic)
/// it reads "Checking …" with three dots; then, for a moment, what it found:
/// "2 new re-rentals", "Up to date · 49 available", or that it couldn't
/// reach the server. One state per list; `PullRefreshRow` is the list's
/// first row and `.pullRefresh` goes on its scroll view.
@MainActor @Observable
final class PullRefreshState {
    enum Phase: Equatable { case idle, checking, done(String, good: Bool) }
    var pull: CGFloat = 0
    var phase: Phase = .idle
    /// One refresh per pull: set again once the list is back at rest.
    var armed = true
}

struct PullRefreshOutcome: Equatable {
    let text: String
    var good = true

    static let unreachable = PullRefreshOutcome(text: String(localized: "Couldn't refresh. Check your connection."), good: false)

    /// What a refresh found: how many are new, else that the list is current.
    /// `before` empty means the list had not loaded yet, so nothing is "new".
    static func found<ID: Hashable>(before: Set<ID>, after: [ID], one: String, many: (Int) -> String, current: String) -> PullRefreshOutcome {
        let new = before.isEmpty ? 0 : after.filter { !before.contains($0) }.count
        if new == 1 { return PullRefreshOutcome(text: one) }
        if new > 1 { return PullRefreshOutcome(text: many(new)) }
        return PullRefreshOutcome(text: current)
    }
}

struct PullRefreshRow: View {
    let state: PullRefreshState
    /// "Pull to check for new re-rentals"
    let prompt: String
    /// "Checking the agents' re-rentals…"
    let checking: String
    static let held: CGFloat = 52
    private static let pillHeight: CGFloat = 40

    var body: some View {
        let holding = state.phase != .idle
        // No height at rest: the pill rides in the gap the pull opens above
        // the list, centred in it; while checking the row holds its place.
        Color.clear.frame(height: holding ? Self.held : 0)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .bottom) {
                if holding || state.pull > 4 {
                    pill
                        .offset(y: holding ? -6 : -max(0, state.pull - Self.pillHeight) / 2)
                        .opacity(holding ? 1 : Double(min(1, state.pull / 28)))
                }
            }
            .animation(.snappy(duration: 0.25), value: state.phase)
    }

    @ViewBuilder private var pill: some View {
        switch state.phase {
        case .idle:
            capsule(fill: SE.surface, ink: SE.ink) {
                Image(systemName: "arrow.down").font(.system(size: 13, weight: .bold)).foregroundStyle(SE.royalInk)
                Text(prompt)
            }
        case .checking:
            capsule(fill: SE.surface, ink: SE.ink) {
                RefreshDots()
                Text(checking)
            }
        case .done(let text, let good):
            capsule(fill: good ? SE.goodWash : SE.warnWash, ink: good ? SE.goodInk : SE.warnInk) {
                Image(systemName: good ? "checkmark" : "wifi.slash").font(.system(size: 13, weight: .bold))
                Text(text)
            }
        }
    }

    private func capsule<C: View>(fill: Color, ink: Color, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 8) { content() }
            .font(.se(15, .bold)).foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 16).frame(height: Self.pillHeight)
            .background(fill, in: Capsule())
            .overlay(Capsule().strokeBorder(SE.lineSoft, lineWidth: 0.5))
            .padding(.horizontal, 16)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("refresh-pill")
    }
}

/// Three dots, one bright at a time; still when Reduce Motion is on.
private struct RefreshDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.3)) { ctx in
            let on = reduceMotion ? 0 : Int(ctx.date.timeIntervalSinceReferenceDate / 0.3) % 3
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(SE.royalInk).frame(width: 7, height: 7).opacity(i == on ? 1 : 0.3)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct PullRefreshModifier: ViewModifier {
    let state: PullRefreshState
    let action: () async -> PullRefreshOutcome
    static let threshold: CGFloat = 80
    /// How long the answer stays before the row folds away.
    static let linger: Duration = .seconds(2)

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { g in
                -(g.contentOffset.y + g.contentInsets.top)
            } action: { _, y in update(y) }
        } else {
            // iOS 17 has no scroll-geometry callback: the system control stays.
            content.refreshable { _ = await action() }
        }
    }

    private func update(_ y: CGFloat) {
        state.pull = max(0, y)
        if state.pull < 8 { state.armed = true }
        guard state.pull >= Self.threshold, state.armed, state.phase == .idle else { return }
        state.armed = false
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        state.phase = .checking
        Task { @MainActor in
            let started = ContinuousClock.now
            let out = await action()
            // Long enough to read "Checking…", even on a fast answer.
            let shown = ContinuousClock.now - started
            if shown < .milliseconds(700) { try? await Task.sleep(for: .milliseconds(700) - shown) }
            state.phase = .done(out.text, good: out.good)
            try? await Task.sleep(for: Self.linger)
            state.phase = .idle
        }
    }
}

extension View {
    func pullRefresh(_ state: PullRefreshState, action: @escaping () async -> PullRefreshOutcome) -> some View {
        modifier(PullRefreshModifier(state: state, action: action))
    }
}

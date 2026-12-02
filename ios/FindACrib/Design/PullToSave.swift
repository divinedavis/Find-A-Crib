import SwiftUI
import UIKit

/// What sits behind a listing's photo when its page is pulled down (owner,
/// 2026-12-01: "put something behind the image so when someone pulls down
/// the sheet they can see it", then picked "Pull to save"). A heart fills as
/// the page comes down; past `threshold` the listing is saved (one haptic),
/// and a saved listing just says so. Read the pull with `.readPull`.
struct PullToSaveHeader: View {
    let pull: CGFloat
    let saved: Bool
    /// Goes up by one each time a pull saves: the ripple plays once per save.
    var burst = 0
    static let threshold: CGFloat = 90

    var body: some View {
        let p = min(max(pull / Self.threshold, 0), 1)
        VStack(spacing: 8) {
            ZStack {
                if burst > 0 { RippleRings().id(burst) }
                Circle().fill(Color(hex: 0xE0457B).opacity(0.16)).frame(width: 60, height: 60)
                Image(systemName: "heart").font(.system(size: 26, weight: .bold)).foregroundStyle(Color(hex: 0xE0457B))
                Image(systemName: "heart.fill").font(.system(size: 26, weight: .bold)).foregroundStyle(Color(hex: 0xE0457B))
                    .mask(alignment: .bottom) { Rectangle().frame(height: 26 * (saved ? 1 : p)) }
            }
            .scaleEffect(0.7 + 0.3 * p)
            Text(saved ? String(localized: "Saved · in My Activity") : (p >= 1 ? String(localized: "Saved") : String(localized: "Pull to save")))
                .font(.se(15, .bold)).foregroundStyle(SE.ink)
        }
        .opacity(Double(min(1, pull / 50)))
        .frame(maxWidth: .infinity)
        .frame(height: max(pull, 0), alignment: .center)
        .padding(.top, 20)
        .accessibilityHidden(true)
    }
}

/// Three pink rings rippling out from the heart as the listing saves (owner,
/// 2026-12-02: "I like 3 ripple rings"). Plays once each time it appears; no
/// motion when Reduce Motion is on.
struct RippleRings: View {
    @State private var go = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Circle().stroke(Color(hex: 0xE0457B), lineWidth: 2)
                    .frame(width: 60, height: 60)
                    .scaleEffect(go ? 2.8 : 0.9)
                    .opacity(go ? 0 : 0.9)
                    .animation(.easeOut(duration: 0.9).delay(Double(i) * 0.15), value: go)
            }
        }
        .opacity(reduceMotion ? 0 : 1)
        .onAppear { go = true }
        .allowsHitTesting(false)
    }
}

/// How far the page is pulled past its top: the hero's distance below the
/// top of the screen (0 at rest).
struct PullOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
extension View {
    func readPull() -> some View {
        background(GeometryReader { g in Color.clear.preference(key: PullOffsetKey.self, value: g.frame(in: .global).minY) })
    }
}

/// The page's side of it: track the pull, show the header, save once.
struct PullToSaveModifier: ViewModifier {
    let isSaved: Bool
    let onSave: () -> Void
    @State private var pull: CGFloat = 0
    @State private var fired = false
    @State private var burst = 0
    func body(content: Content) -> some View {
        Group {
            if #available(iOS 18.0, *) {
                // The scroll view's own overscroll (iOS 18+): how far above
                // its top the content has been pulled.
                content.onScrollGeometryChange(for: CGFloat.self) { g in
                    -(g.contentOffset.y + g.contentInsets.top)
                } action: { _, y in update(y) }
            } else {
                content.onPreferenceChange(PullOffsetKey.self) { y in update(y) }
            }
        }
        .background(alignment: .top) { PullToSaveHeader(pull: pull, saved: isSaved, burst: burst) }
    }

    private func update(_ y: CGFloat) {
        pull = max(0, y)
        if pull >= PullToSaveHeader.threshold, !fired, !isSaved {
            fired = true
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            burst += 1
            onSave()
        }
        if pull < 8 { fired = false }
    }
}
extension View {
    func pullToSave(isSaved: Bool, onSave: @escaping () -> Void) -> some View {
        modifier(PullToSaveModifier(isSaved: isSaved, onSave: onSave))
    }
}

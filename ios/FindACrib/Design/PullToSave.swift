import SwiftUI
import UIKit

/// The pull-to-save pill (owner, 2026-12-01: "Pull to save"; 2026-12-04:
/// "The animation needs to be seen a lot sooner. I'm halfway down the page
/// before I can see it"). It used to sit behind the photo, where a page whose
/// photo starts at the top of the screen only uncovered it ~240 pt down, well
/// past the 90 pt save. Now it rides in the top bar, between the back and ⋯
/// buttons, from the first few points of pull: a heart that fills as the page
/// comes down, the save at `threshold` (one haptic, three rings), and a saved
/// listing just says so.
struct PullToSaveHeader: View {
    let pull: CGFloat
    let saved: Bool
    /// Goes up by one each time a pull saves: the ripple plays once per save.
    var burst = 0
    static let threshold: CGFloat = 90

    var body: some View {
        let p = min(max(pull / Self.threshold, 0), 1)
        HStack(spacing: 8) {
            ZStack {
                if burst > 0 { RippleRings(size: 30).id(burst) }
                Circle().fill(Color(hex: 0xE0457B).opacity(0.16)).frame(width: 30, height: 30)
                Image(systemName: "heart").font(.system(size: 15, weight: .bold)).foregroundStyle(Color(hex: 0xE0457B))
                Image(systemName: "heart.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(Color(hex: 0xE0457B))
                    .mask(alignment: .bottom) { Rectangle().frame(height: 15 * (saved ? 1 : p)) }
            }
            .scaleEffect(0.85 + 0.15 * p)
            Text(saved ? String(localized: "Saved · in My Activity") : (p >= 1 ? String(localized: "Saved") : String(localized: "Pull to save")))
                .font(.se(15, .bold)).foregroundStyle(SE.ink).lineLimit(1)
        }
        .padding(.leading, 6).padding(.trailing, 14)
        .frame(height: 40)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(SE.lineSoft, lineWidth: 0.5))
        .opacity(Double(min(1, pull / 14)))
        .offset(y: -6 + min(6, pull / 3))
        .padding(.top, 2)
        .frame(maxWidth: .infinity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Three pink rings rippling out from the heart as the listing saves (owner,
/// 2026-12-02: "I like 3 ripple rings"). Plays once each time it appears; no
/// motion when Reduce Motion is on.
struct RippleRings: View {
    var size: CGFloat = 60
    @State private var go = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Circle().stroke(Color(hex: 0xE0457B), lineWidth: 2)
                    .frame(width: size, height: size)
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
        // In the top bar's row, over the page, so it shows from the first
        // few points of pull; nothing is drawn (or hit) at rest.
        .overlay(alignment: .top) { if pull > 0 { PullToSaveHeader(pull: pull, saved: isSaved, burst: burst) } }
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

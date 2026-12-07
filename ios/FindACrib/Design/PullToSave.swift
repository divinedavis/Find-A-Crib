import SwiftUI
import UIKit

/// Pull to save, option 2 of 5 (owner, 2026-12-04: "Let's do number 2"):
/// a round glass button under the top bar whose pink ring fills as the page
/// comes down, from the first few points of pull. At `threshold` the listing
/// saves (one haptic): the button turns solid pink with a white heart, three
/// rings ripple out and "Saved" shows under it. A saved listing pulled again
/// shows the pink button and "Saved · in My Activity".
/// (2026-12-04 earlier: it used to sit behind the photo and was only
/// uncovered ~240 pt down, past the save: "I'm halfway down the page before
/// I can see it".)
struct PullToSaveHeader: View {
    let pull: CGFloat
    let saved: Bool
    /// Goes up by one each time a pull saves: the ripple plays once per save.
    var burst = 0
    /// The pull began on a saved listing, so this pull removes it (owner,
    /// 2026-12-05: "Pulling down should also unsave").
    var removing = false
    /// This pull has removed it.
    var removed = false
    /// 90 pt as shipped; with a backdrop, where the heart clears the photo.
    static var threshold: CGFloat { PullBackdropStyle.chosen == .none ? 90 : PullBackdrop.threshold }
    private static let pink = Color(hex: 0xE0457B)

    var body: some View {
        let p = min(max(pull / Self.threshold, 0), 1)
        VStack(spacing: 10) {
            if removing { removeButton(p) } else { saveButton(p) }
            if let chip = chipText(p) {
                Text(chip)
                    .font(.se(14, .bold)).foregroundStyle(SE.ink).lineLimit(1)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .opacity(Double(min(1, pull / 14)))
        .offset(y: -6 + min(6, pull / 3))
        .padding(.top, 2)
        .frame(maxWidth: .infinity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func chipText(_ p: CGFloat) -> String? {
        if removing { return removed ? String(localized: "Removed from My Activity") : String(localized: "Pull to remove") }
        return (saved || p >= 1) ? String(localized: "Saved") : nil
    }

    /// Saving: a glass button whose pink ring fills; pink and rippling once saved.
    private func saveButton(_ p: CGFloat) -> some View {
        let done = saved || p >= 1
        return ZStack {
            if burst > 0 { RippleRings(size: 58).id(burst) }
            if done {
                Circle().fill(Self.pink).frame(width: 58, height: 58)
                    .shadow(color: Self.pink.opacity(0.4), radius: 8, y: 4)
                Image(systemName: "heart.fill").font(.system(size: 24, weight: .bold)).foregroundStyle(.white)
            } else {
                Circle().fill(.regularMaterial).frame(width: 58, height: 58)
                    .shadow(color: .black.opacity(0.12), radius: 7, y: 3)
                Circle().stroke(Self.pink.opacity(0.18), lineWidth: 4).frame(width: 50, height: 50)
                Circle().trim(from: 0, to: p)
                    .stroke(Self.pink, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90)).frame(width: 50, height: 50)
                Image(systemName: "heart").font(.system(size: 22, weight: .bold)).foregroundStyle(Self.pink)
            }
        }
        .scaleEffect(done ? 1 : 0.88 + 0.12 * p)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: done)
    }

    /// Removing: the pink button's white ring drains as the page comes down;
    /// at the threshold it turns back to glass with an empty heart.
    private func removeButton(_ p: CGFloat) -> some View {
        ZStack {
            if removed {
                Circle().fill(.regularMaterial).frame(width: 58, height: 58)
                    .shadow(color: .black.opacity(0.12), radius: 7, y: 3)
                Image(systemName: "heart").font(.system(size: 22, weight: .bold)).foregroundStyle(SE.ink3)
            } else {
                Circle().fill(Self.pink).frame(width: 58, height: 58)
                    .shadow(color: Self.pink.opacity(0.4), radius: 8, y: 4)
                Circle().stroke(.white.opacity(0.25), lineWidth: 4).frame(width: 50, height: 50)
                Circle().trim(from: 0, to: 1 - p)
                    .stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90)).frame(width: 50, height: 50)
                Image(systemName: "heart.fill").font(.system(size: 22, weight: .bold)).foregroundStyle(.white)
            }
        }
        .scaleEffect(removed ? 0.92 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: removed)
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
    /// Pulling a saved listing's page removes it (owner, 2026-12-05).
    let onUnsave: () -> Void
    /// The listing's lead photo, for the backdrop that reuses it.
    var photo: URL? = nil
    @State private var pull: CGFloat = 0
    @State private var fired = false
    @State private var burst = 0
    /// Whether the listing was saved when this pull began: one pull does one
    /// thing, so a pull that removes can't save it again on the way back.
    @State private var startedSaved = false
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
        .overlay(alignment: .top) {
            if pull > 0 {
                if PullBackdropStyle.chosen == .none {
                    PullToSaveHeader(pull: pull, saved: isSaved, burst: burst,
                                     removing: startedSaved, removed: startedSaved && fired)
                } else {
                    PullBackdrop(style: PullBackdropStyle.chosen, pull: pull, saved: isSaved, burst: burst,
                                 removing: startedSaved, removed: startedSaved && fired, photo: photo)
                }
            }
        }
    }

    private func update(_ y: CGFloat) {
        pull = max(0, y)
        if pull < 8 {
            fired = false
            startedSaved = isSaved
            return
        }
        guard pull >= PullToSaveHeader.threshold, !fired else { return }
        fired = true
        if startedSaved {
            if isSaved {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onUnsave()
            }
        } else if !isSaved {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            burst += 1
            onSave()
        }
    }
}
extension View {
    func pullToSave(isSaved: Bool, photo: URL? = nil, onSave: @escaping () -> Void, onUnsave: @escaping () -> Void) -> some View {
        modifier(PullToSaveModifier(isSaved: isSaved, onSave: onSave, onUnsave: onUnsave, photo: photo))
    }
}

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
///
/// Since 2026-12-07 it is behind the photo again, in `PullSkyline`: this
/// view is the heart and its chip, which the skyline places in the top bar's
/// row where the photo uncovers it within the pull that saves.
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
    /// The pull that saves: where the heart is clear of the photo.
    static var threshold: CGFloat { PullSkyline.threshold(safeTop: PullSkyline.safeTop) }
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
        // The band the photo uncovers, from the first point of pull; nothing
        // is drawn (or hit) at rest.
        .overlay(alignment: .top) {
            if pull > 0 {
                PullSkyline(pull: pull, saved: isSaved, burst: burst,
                            removing: startedSaved, removed: startedSaved && fired)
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
    func pullToSave(isSaved: Bool, onSave: @escaping () -> Void, onUnsave: @escaping () -> Void) -> some View {
        modifier(PullToSaveModifier(isSaved: isSaved, onSave: onSave, onUnsave: onUnsave))
    }
}

/// What shows behind a listing's photo as the page is pulled down to save it
/// (owner, 2026-12-07: "Can we put an animation behind the photo as someone
/// drags down? Ideally I'd want to pull to like to be back there", then, of
/// five looks filmed in the app, "I like 3").
///
/// The band above the photo, as tall as the pull, is a street at dusk: a row
/// of buildings rises from the photo's top edge and their windows come on
/// one by one as the page comes down. Saved, every window glows pink under
/// the heart; pulling a saved page puts them out again. The sky and the
/// heart stay where they are and the photo comes down off them like a
/// curtain. The heart sits in the top bar's row, between the back and ⋯
/// buttons, so it is in full view just as the pull saves: the save point is
/// the status bar's height plus 50 pt (112 on an iPhone with a Dynamic
/// Island; it was a flat 90 while the heart floated over the photo).
///
/// With Reduce Motion on the stars hold still; the buildings and windows
/// move only as the finger does.
struct PullSkyline: View {
    let pull: CGFloat
    let saved: Bool
    var burst = 0
    var removing = false
    var removed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The status bar's height: the heart goes in the row under it.
    static var safeTop: CGFloat {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.keyWindow?.safeAreaInsets.top ?? 59
    }
    /// The heart, 46 pt in the 44 pt bar row, is clear of the photo.
    nonisolated static func threshold(safeTop: CGFloat) -> CGFloat { safeTop + 50 }
    /// Whether a window is on. `order` (0..<1) is the window's place in the
    /// order they come on; `q` is how far the pull has come (0...1). The last
    /// tenth come on only with the save, so a full pull visibly completes.
    nonisolated static func windowLit(order: Double, q: Double, saved: Bool) -> Bool {
        order < q * 0.9 + (saved ? 0.1 : 0)
    }

    var body: some View {
        let p = min(max(pull / PullToSaveHeader.threshold, 0), 1)
        // Pink once saved; a removing pull starts pink and drains.
        let lit = removing ? !removed : (saved || p >= 1)
        let q: CGFloat = removing ? (removed ? 0 : 1 - p) : (lit ? 1 : p)
        ZStack(alignment: .top) {
            Group {
                if reduceMotion { street(q: q, lit: lit, time: 0) }
                else { TimelineView(.animation) { tl in street(q: q, lit: lit, time: tl.date.timeIntervalSinceReferenceDate) } }
            }
            .frame(height: pull)
            PullToSaveHeader(pull: pull, saved: saved, burst: burst, removing: removing, removed: removed)
                .scaleEffect(0.8, anchor: .top)
                .padding(.top, Self.safeTop - 3)
        }
        .frame(maxWidth: .infinity).frame(height: pull, alignment: .top)
        .clipped()
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func street(q: CGFloat, lit: Bool, time t: Double) -> some View {
        let pull = pull
        return Canvas { ctx, size in
            func frac(_ x: Double) -> Double { x - x.rounded(.down) }
            let pink = Color(hex: 0xE0457B)
            let dusk = [Color(hex: 0x0A1230), Color(hex: 0x2A1B4E), Color(hex: 0x7A2A66).opacity(0.55 + 0.45 * Double(q))]
            ctx.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .linearGradient(Gradient(colors: dusk), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            for i in 0..<34 {
                let x = frac(Double(i) * 0.6180339) * size.width, y = frac(Double(i) * 0.3819 + 0.11) * max(size.height - 30, 1)
                let a = 0.25 + 0.55 * (0.5 + 0.5 * sin(t * 1.4 + Double(i)))
                ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.8, height: 1.8)), with: .color(.white.opacity(a)))
            }
            let rise = min(1, pull / 150)
            var x: CGFloat = -6
            var i = 0
            while x < size.width {
                let w = 26 + CGFloat(frac(Double(i) * 0.37 + 0.2)) * 26
                // Lower in the middle, where the heart hangs like a moon.
                let mid = abs((x + w / 2) / size.width - 0.5) * 2
                let h = (34 + CGFloat(frac(Double(i) * 0.71 + 0.4)) * 46) * (0.45 + 0.55 * mid) * rise
                let r = CGRect(x: x, y: size.height - h, width: w - 3, height: h + 2)
                ctx.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(Color(hex: 0x07090F)))
                var wy = r.minY + 7, row = 0
                while wy < size.height - 5 {
                    var wx = r.minX + 5, col = 0
                    while wx < r.maxX - 6 {
                        let order = frac(Double(i) * 0.413 + Double(row) * 0.271 + Double(col) * 0.619)
                        if Self.windowLit(order: order, q: Double(q), saved: lit) {
                            ctx.fill(Path(CGRect(x: wx, y: wy, width: 4, height: 5)), with: .color((lit ? pink : Color(hex: 0xFFD27A)).opacity(0.9)))
                        }
                        wx += 8; col += 1
                    }
                    wy += 10; row += 1
                }
                x += w; i += 1
            }
        }
    }
}

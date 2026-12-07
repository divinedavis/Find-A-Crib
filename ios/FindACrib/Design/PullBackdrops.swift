import SwiftUI
import UIKit

/// Five looks for what shows behind a listing's photo as the page is pulled
/// down to save it (owner, 2026-12-07: "Can we put an animation behind the
/// photo as someone drags down? Ideally I'd want to pull to like to be back
/// there. Show me 5 examples"). `--pull-backdrop N` picks one; 0, or no flag,
/// is the page as shipped: a bare band, the heart floating over the photo.
/// A preview branch: only the chosen look goes to main.
enum PullBackdropStyle: Int {
    case none = 0, tide, glow, skyline, hearts, rings

    static let chosen: PullBackdropStyle = {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--pull-backdrop"), i + 1 < a.count, let n = Int(a[i + 1]) else { return .none }
        return PullBackdropStyle(rawValue: n) ?? .none
    }()
}

/// The band the photo uncovers, as tall as the pull. The art and the heart
/// stay where they are; the photo comes down off them like a curtain. The
/// heart sits in the top bar's row, between the back and ⋯ buttons, so it is
/// in full view just as the pull saves.
struct PullBackdrop: View {
    let style: PullBackdropStyle
    let pull: CGFloat
    let saved: Bool
    var burst = 0
    var removing = false
    var removed = false
    var photo: URL?

    /// The status bar's height: the heart goes in the row under it.
    static var safeTop: CGFloat {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.keyWindow?.safeAreaInsets.top ?? 59
    }
    /// The pull that saves: the heart, 46 pt in a 44 pt row, is clear of the photo.
    static var threshold: CGFloat { safeTop + 50 }

    var body: some View {
        let p = min(max(pull / Self.threshold, 0), 1)
        // Pink once saved; a removing pull starts pink and drains.
        let lit = removing ? !removed : (saved || p >= 1)
        let q: CGFloat = removing ? (removed ? 0 : 1 - p) : (lit ? 1 : p)
        ZStack(alignment: .top) {
            art(q: q, lit: lit)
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

    @ViewBuilder private func art(q: CGFloat, lit: Bool) -> some View {
        switch style {
        case .none: EmptyView()
        case .tide: TideArt(q: q).frame(height: pull)
        case .glow: GlowArt(q: q, lit: lit, photo: photo).frame(height: max(pull, 1))
        case .skyline: SkylineArt(q: q, lit: lit, pull: pull).frame(height: pull)
        case .hearts: HeartsArt(q: q, lit: lit).frame(height: pull)
        case .rings: RingsArt(q: q, lit: lit).frame(height: pull)
        }
    }
}

private func frac(_ x: Double) -> Double { x - x.rounded(.down) }
private let night = [Color(hex: 0x0B1F25), Color(hex: 0x0B1012)]
private let backdropPink = Color(hex: 0xE0457B)

// MARK: 1 · Pink tide

/// The band fills with pink from the photo's edge up, the surface rolling;
/// full is saved.
private struct TideArt: View {
    let q: CGFloat
    var body: some View {
        TimelineView(.animation) { tl in
            Canvas { ctx, size in
                let t = tl.date.timeIntervalSinceReferenceDate
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: night), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                let level = size.height * (1 - q) - (q >= 1 ? 12 : 0)
                for (i, layer) in [(7.0, 1.6, 0.35), (5.0, 2.3, 0.55), (4.0, 3.1, 1.0)].enumerated() {
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: size.height))
                    var x: CGFloat = 0
                    while x <= size.width + 6 {
                        let y = level + CGFloat(i) * 5 + CGFloat(sin(Double(x) / 46 + t * layer.1 + Double(i) * 1.7) * layer.0)
                        path.addLine(to: CGPoint(x: x, y: y))
                        x += 6
                    }
                    path.addLine(to: CGPoint(x: size.width, y: size.height))
                    path.closeSubpath()
                    ctx.fill(path, with: .linearGradient(Gradient(colors: [backdropPink.opacity(layer.2), Color(hex: 0xB42A63).opacity(layer.2)]),
                                                        startPoint: CGPoint(x: 0, y: level), endPoint: CGPoint(x: 0, y: size.height)))
                }
            }
        }
    }
}

// MARK: 2 · Photo glow

/// The listing's own photo, out of focus, carries on up behind itself, and
/// warms to pink around the heart.
private struct GlowArt: View {
    let q: CGFloat
    let lit: Bool
    let photo: URL?
    var body: some View {
        let top = PullBackdrop.safeTop
        return GeometryReader { g in
            ZStack {
                if let photo {
                    RemoteImage(url: photo).frame(width: g.size.width, height: 340)
                        .scaleEffect(x: 1.5, y: -1.5).blur(radius: 26)
                        .frame(width: g.size.width, height: g.size.height, alignment: .top).clipped()
                } else {
                    LinearGradient(colors: night, startPoint: .top, endPoint: .bottom)
                }
                Color.black.opacity(0.42 - 0.2 * q)
                TimelineView(.animation) { tl in
                    let beat = lit ? 0.5 + 0.5 * sin(tl.date.timeIntervalSinceReferenceDate * 3.2) : 0
                    RadialGradient(colors: [backdropPink.opacity(0.85 * q), backdropPink.opacity(0.25 * q), .clear],
                                   center: UnitPoint(x: 0.5, y: (top + 22) / max(g.size.height, 1)),
                                   startRadius: 12, endRadius: 60 + 230 * q + 24 * beat)
                }
            }
        }
    }
}

// MARK: 3 · Skyline

/// A block of buildings rises from the photo's edge at dusk and its windows
/// come on one by one; saved, they all glow pink under the heart.
private struct SkylineArt: View {
    let q: CGFloat
    let lit: Bool
    let pull: CGFloat
    var body: some View {
        TimelineView(.animation) { tl in
            Canvas { ctx, size in
                let t = tl.date.timeIntervalSinceReferenceDate
                let dusk = [Color(hex: 0x0A1230), Color(hex: 0x2A1B4E), Color(hex: 0x7A2A66).opacity(0.55 + 0.45 * q)]
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: dusk), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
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
                            if order < Double(q) * 0.9 + (lit ? 0.1 : 0) {
                                let c = lit ? backdropPink : Color(hex: 0xFFD27A)
                                ctx.fill(Path(CGRect(x: wx, y: wy, width: 4, height: 5)), with: .color(c.opacity(0.9)))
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
}

// MARK: 4 · Rising hearts

/// Small hearts drift up from the photo's edge, more of them the further
/// the page comes down, and a crowd once it is saved.
private struct HeartsArt: View {
    let q: CGFloat
    let lit: Bool
    var body: some View {
        TimelineView(.animation) { tl in
            Canvas { ctx, size in
                let t = tl.date.timeIntervalSinceReferenceDate
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: night), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: [.clear, backdropPink.opacity(0.30 * q)]),
                                                                                         startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                var heart = ctx.resolve(Image(systemName: "heart.fill"))
                let count = 34, showing = lit ? count : 3 + Int(Double(q) * 20)
                for i in 0..<showing {
                    let period = 2.0 + frac(Double(i) * 0.37) * 1.8
                    let u = frac(t / period + frac(Double(i) * 0.77))
                    let s = (9 + frac(Double(i) * 0.29) * 15) * (lit ? 1.25 : 1)
                    let x = frac(Double(i) * 0.6180339) * size.width + sin(u * 6 + Double(i)) * 12
                    let y = size.height + 14 - u * (size.height + 40)
                    heart.shading = .color((i % 4 == 0 ? Color.white : backdropPink).opacity((1 - u) * (lit ? 0.95 : 0.7)))
                    ctx.draw(heart, in: CGRect(x: x - s / 2, y: y - s / 2, width: s, height: s * 0.92))
                }
            }
        }
    }
}

// MARK: 5 · Ripple rings

/// The ripple the heart already makes when it saves, let out across the
/// whole band: rings roll out from the heart, faster and brighter as the
/// page comes down.
private struct RingsArt: View {
    let q: CGFloat
    let lit: Bool
    var body: some View {
        let top = PullBackdrop.safeTop
        return TimelineView(.animation) { tl in
            Canvas { ctx, size in
                let t = tl.date.timeIntervalSinceReferenceDate
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: night), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                let c = CGPoint(x: size.width / 2, y: top + 22)
                if lit {
                    ctx.fill(Path(CGRect(origin: .zero, size: size)),
                             with: .radialGradient(Gradient(colors: [backdropPink.opacity(0.55), backdropPink.opacity(0.12), .clear]), center: c, startRadius: 10, endRadius: 300))
                }
                let rings = 7
                for i in 0..<rings {
                    let u = frac(t * (0.22 + 0.3 * Double(q)) + Double(i) / Double(rings))
                    let r = 24 + u * 330
                    let a = (1 - u) * (0.18 + 0.7 * Double(q))
                    ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                               with: .color(backdropPink.opacity(a)), lineWidth: lit ? 3 : 2)
                }
            }
        }
    }
}

import SwiftUI

// PREVIEW ONLY (owner, 2026-12-29: "Can we get a referral animation like
// this in the profile inside a button? Instead of money, we offer 6 free
// months show me a preview"). Nothing here grants anything: there is no
// invite link behind it and no months are given. It draws only when the app
// is launched with `--referral-preview` (the tall button) or
// `--referral-preview-row` (the short one), so no build shows it by itself.
//
// Before this becomes a feature, read the note at the foot of PaywallView:
// the owner kept an invite button out of the app on 2026-10-01 because App
// Review 3.1.1 bars unlocking paid features in the app by anything other
// than in-app purchase. The words are `verbatim` so the preview adds nothing
// to the string catalog; a real version gets catalog keys in every language.
//
// The picture: two passes, yours and your friend's, each worth six months of
// Plus. They slide together, turn over as one, and come back as a single
// pass for twelve months between you. Then it turns back and starts again.

enum ReferralPreview {
    static let months = 6
    private static let args = CommandLine.arguments
    static let row = args.contains("--referral-preview-row")
    static let on = row || args.contains("--referral-preview")
    static let opensSheet = args.contains("--referral-sheet")
    /// `--referral-phase 0.3` holds the loop at one moment, for still pictures.
    static let frozen: Double? = {
        guard let i = args.firstIndex(of: "--referral-phase"), i + 1 < args.count else { return nil }
        return Double(args[i + 1]).map { min(max($0, 0), 0.999) }
    }()
}

/// Where everything is at one moment of the loop. Pure, so a test can pin it.
struct ReferralMoment: Equatable {
    /// 1 = the two passes sit apart, 0 = one lies on the other.
    var spread: Double
    /// 0 = the two passes face up, 1 = the shared pass does. Between the two
    /// the paper is turning over.
    var flip: Double
    /// 1 = the faces on the two passes show, 0 = the key seal has replaced them.
    var faces: Double

    static let period: TimeInterval = 5.6

    init(_ p: Double) {
        let p = p - p.rounded(.down)
        spread = 1 - Self.ease(p, 0.36, 0.46) + Self.ease(p, 0.95, 1.0)
        flip = Self.ease(p, 0.46, 0.56) - Self.ease(p, 0.88, 0.95)
        faces = 1 - Self.ease(p, 0.38, 0.45) + Self.ease(p, 0.955, 1.0)
    }

    /// The shared pass is the one face up.
    var shared: Bool { flip >= 0.5 }
    /// How far the paper has turned, in degrees: 0 flat, 90 edge on.
    var turn: Double { shared ? (flip - 1) * 180 : flip * 180 }

    /// 0 before `a`, 1 after `b`, a smooth step between.
    static func ease(_ p: Double, _ a: Double, _ b: Double) -> Double {
        let t = min(max((p - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }
}

/// One pass, drawn like an engraved note in the app's teal.
struct ReferralNote: View {
    enum Face { case you, friend, shared }
    var face: Face
    var faces: Double = 1

    private static let paper = LinearGradient(colors: [Color(hex: 0xEEF8F5), Color(hex: 0xBFE1DB)], startPoint: .topLeading, endPoint: .bottomTrailing)
    private static let ink = Color(hex: 0x14505C)
    private static let pale = Color(hex: 0xEEF8F5)

    private var count: Int { face == .shared ? ReferralPreview.months * 2 : ReferralPreview.months }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                RoundedRectangle(cornerRadius: h * 0.08, style: .continuous).fill(Self.paper)
                Canvas { ctx, size in Self.engrave(&ctx, size, shared: face == .shared) }
                RoundedRectangle(cornerRadius: h * 0.08, style: .continuous).strokeBorder(Self.ink, lineWidth: h * 0.04)
                RoundedRectangle(cornerRadius: h * 0.045, style: .continuous)
                    .strokeBorder(Self.ink.opacity(0.6), lineWidth: max(0.5, h * 0.01)).padding(h * 0.085)
                ribbon("FIND A CRIB PLUS", h).position(x: w / 2, y: h * 0.16)
                ribbon(face == .shared ? "SIX MONTHS EACH" : "SIX MONTHS ON US", h).position(x: w / 2, y: h * 0.86)
                ForEach(0..<4, id: \.self) { i in
                    corner(h).position(x: i % 2 == 0 ? h * 0.2 : w - h * 0.2, y: i < 2 ? h * 0.2 : h * 0.8)
                }
                switch face {
                case .you:
                    portrait(h).position(x: w * 0.25, y: h * 0.5)
                    seal(h, radius: 0.3).position(x: w * 0.64, y: h * 0.5)
                case .friend:
                    seal(h, radius: 0.3).position(x: w * 0.36, y: h * 0.5)
                    portrait(h).position(x: w * 0.75, y: h * 0.5)
                case .shared:
                    keySeal(h, radius: 0.17).position(x: w * 0.2, y: h * 0.5)
                    seal(h, radius: 0.29).position(x: w / 2, y: h * 0.5)
                    keySeal(h, radius: 0.17).position(x: w * 0.8, y: h * 0.5)
                }
            }
        }
        .aspectRatio(2.05, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func ribbon(_ words: String, _ h: CGFloat) -> some View {
        Text(verbatim: words).font(.system(size: h * 0.085, weight: .heavy)).tracking(h * 0.012)
            .foregroundStyle(Self.ink).padding(.horizontal, h * 0.06).padding(.vertical, h * 0.012)
            .background(Color(hex: 0xDDEFEB), in: Capsule())
    }

    private func corner(_ h: CGFloat) -> some View {
        Text(verbatim: "\(count)").font(.system(size: h * 0.12, weight: .heavy)).foregroundStyle(Self.pale)
            .frame(width: h * 0.2, height: h * 0.2).background(Self.ink, in: Circle())
    }

    /// The scalloped seal with the number of months on it.
    private func seal(_ h: CGFloat, radius: CGFloat) -> some View {
        let r = h * radius
        return ZStack {
            Scallop(petals: 18, depth: 0.07).fill(Self.ink)
            Circle().strokeBorder(Self.pale.opacity(0.85), lineWidth: max(0.6, r * 0.05)).padding(r * 0.2)
            Text(verbatim: "\(count)").font(.system(size: r * 1.15, weight: .black)).foregroundStyle(Self.pale)
                .minimumScaleFactor(0.5).lineLimit(1).padding(r * 0.3)
        }
        .frame(width: r * 2, height: r * 2)
    }

    private func keySeal(_ h: CGFloat, radius: CGFloat) -> some View {
        let r = h * radius
        return ZStack {
            Scallop(petals: 14, depth: 0.08).fill(Self.ink)
            Circle().strokeBorder(Self.pale.opacity(0.85), lineWidth: max(0.5, r * 0.06)).padding(r * 0.18)
            Image(systemName: "key.fill").font(.system(size: r * 0.8, weight: .bold)).foregroundStyle(Self.pale)
        }
        .frame(width: r * 2, height: r * 2)
    }

    /// The oval a face sits in: a person while the passes are apart, the key
    /// seal once they are about to turn over.
    private func portrait(_ h: CGFloat) -> some View {
        ZStack {
            ZStack {
                Ellipse().fill(LinearGradient(colors: [Color(hex: 0x2F7481), Self.ink], startPoint: .top, endPoint: .bottom))
                Ellipse().strokeBorder(Self.pale.opacity(0.9), lineWidth: max(0.6, h * 0.014)).padding(h * 0.03)
                Image(systemName: "person.fill").font(.system(size: h * 0.3)).foregroundStyle(Self.pale).offset(y: h * 0.02)
            }
            .frame(width: h * 0.46, height: h * 0.56).opacity(faces)
            keySeal(h, radius: 0.24).opacity(1 - faces)
        }
    }

    /// The fine lines of a note: waves across the paper and a rosette where
    /// the seal sits. Decoration only.
    private static func engrave(_ ctx: inout GraphicsContext, _ size: CGSize, shared: Bool) {
        let w = size.width, h = size.height
        for row in 0..<13 {
            var line = Path()
            let y0 = h * (0.12 + 0.065 * Double(row))
            var x = 0.0
            line.move(to: CGPoint(x: 0, y: y0))
            while x <= w {
                line.addLine(to: CGPoint(x: x, y: y0 + sin(x / w * 26 + Double(row) * 0.9) * h * 0.018))
                x += max(1, w / 90)
            }
            ctx.stroke(line, with: .color(ink.opacity(0.13)), lineWidth: max(0.4, h * 0.006))
        }
        let centres: [CGPoint] = shared
            ? [CGPoint(x: w / 2, y: h / 2)]
            : [CGPoint(x: w * 0.5, y: h * 0.5), CGPoint(x: w * 0.25, y: h * 0.5), CGPoint(x: w * 0.75, y: h * 0.5)]
        for c in centres {
            for ring in 0..<4 {
                let r = h * (shared ? 0.44 : 0.4) - Double(ring) * h * 0.03
                let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
                ctx.stroke(Scallop(petals: 22 + ring * 4, depth: 0.05).path(in: rect), with: .color(ink.opacity(0.22)), lineWidth: max(0.4, h * 0.007))
            }
        }
    }
}

/// A circle with a wavy rim, like the edge of a seal.
struct Scallop: Shape {
    var petals: Int
    var depth: Double
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY), base = min(rect.width, rect.height) / 2 / (1 + depth)
        let steps = petals * 12
        for i in 0...steps {
            let a = Double(i) / Double(steps) * 2 * .pi
            let r = base * (1 + depth * sin(a * Double(petals)))
            let pt = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }
}

/// The loop itself: the passes and, under them, the words that change with
/// them ("6 months each", then "12 months between you").
struct ReferralAnimation: View {
    var noteWidth: CGFloat
    /// The size of the words under the passes; nil leaves them out.
    var caption: CGFloat?
    var captionColor: Color = SE.ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var began = Date()

    var body: some View {
        // Reduce Motion: the two passes, still. Nothing turns or slides.
        let still = ReferralPreview.frozen ?? (reduceMotion ? 0.1 : nil)
        TimelineView(.animation(paused: still != nil)) { ctx in
            let p = still ?? ctx.date.timeIntervalSince(began) / ReferralMoment.period
            scene(ReferralMoment(p), p)
        }
        .accessibilityHidden(true)
    }

    private func scene(_ m: ReferralMoment, _ p: Double) -> some View {
        let w = noteWidth, h = noteWidth / 2.05
        // The paper lifts and shrinks a little as it turns, and floats a
        // touch while it rests.
        let lift = sin(m.flip * .pi), float = sin(p * 2 * .pi * 3) * h * 0.012
        return VStack(spacing: h * 0.2) {
            ZStack {
                ZStack {
                    ReferralNote(face: .you, faces: m.faces).frame(width: w)
                        .rotationEffect(.degrees(-9 * m.spread - 3 * (1 - m.spread)))
                        .offset(x: -w * 0.27 * m.spread, y: h * 0.05 * m.spread)
                    ReferralNote(face: .friend, faces: m.faces).frame(width: w)
                        .rotationEffect(.degrees(7 * m.spread + 1 * (1 - m.spread)))
                        .offset(x: w * 0.27 * m.spread + w * 0.02 * (1 - m.spread), y: -h * 0.05)
                }
                .opacity(m.shared ? 0 : 1)
                ReferralNote(face: .shared).frame(width: w * 1.2).rotationEffect(.degrees(-2))
                    .opacity(m.shared ? 1 : 0)
            }
            .compositingGroup()
            .shadow(color: .black.opacity(0.22 - 0.1 * lift), radius: h * 0.07 + h * 0.08 * lift, y: h * 0.05 + h * 0.12 * lift)
            .rotation3DEffect(.degrees(m.turn), axis: (x: 1, y: 0, z: 0), perspective: 0.7)
            .scaleEffect(1 - 0.1 * lift)
            .offset(y: float - h * 0.1 * lift)
            .frame(width: w * 1.62, height: h * 1.45)
            if let caption {
                ZStack {
                    Text(verbatim: "\(ReferralPreview.months) months each")
                        .opacity(1 - m.flip).offset(y: -caption * 0.5 * m.flip).blur(radius: 3 * m.flip)
                    Text(verbatim: "\(ReferralPreview.months * 2) months between you")
                        .opacity(m.flip).offset(y: caption * 0.5 * (1 - m.flip)).blur(radius: 3 * (1 - m.flip))
                }
                .font(.se(caption, .bold)).foregroundStyle(captionColor).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
    }
}

/// What the button opens: the same loop, larger, and the way to invite.
struct ReferralSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                HStack {
                    Text(verbatim: "Invite a friend").font(.se(24, .bold)).foregroundStyle(SE.ink)
                    Spacer()
                    Button { dismiss() } label: {
                        Text(verbatim: "Done").font(.se(17, .semibold)).foregroundStyle(SE.royalInk).frame(minWidth: 44, minHeight: 44)
                    }.buttonStyle(.plain).accessibilityIdentifier("referral-done")
                }
                .padding(.horizontal, 20).padding(.top, 14)
                ReferralAnimation(noteWidth: 212, caption: 26).padding(.top, 26)
                Text(verbatim: "Share your link. When your friend signs up through it, you each get \(ReferralPreview.months) months of Find A Crib Plus on us.")
                    .font(.se(16)).foregroundStyle(SE.ink2).multilineTextAlignment(.center)
                    .padding(.horizontal, 28).padding(.top, 10)
                VStack(alignment: .leading, spacing: 14) {
                    step("1", "Send your link to a friend")
                    step("2", "They sign up through it")
                    step("3", "You each get \(ReferralPreview.months) months of Plus on us")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 28).padding(.top, 24)
                ShareLink(item: URL(string: "https://findacrib.com/")!) {
                    HStack(spacing: 8) {
                        Image(systemName: "square.and.arrow.up").font(.system(size: 16, weight: .bold))
                        Text(verbatim: "Invite a friend").font(.se(18, .bold))
                    }
                    .foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 52)
                    .background(SE.royal, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .accessibilityIdentifier("referral-share")
                .padding(.horizontal, 20).padding(.top, 26)
                Text(verbatim: "Preview. The offer is not live and this link carries no invite.")
                    .font(.se(13)).foregroundStyle(SE.ink3).padding(.top, 10).padding(.bottom, 24)
            }
            .readableColumn()
        }
        .background(GlassBackdrop().ignoresSafeArea())
        .presentationDetents([.large])
    }

    private func step(_ n: String, _ words: String) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: n).font(.se(15, .bold)).foregroundStyle(.white)
                .frame(width: 28, height: 28).background(SE.royal, in: Circle())
            Text(verbatim: words).font(.se(17)).foregroundStyle(SE.ink)
        }
    }
}

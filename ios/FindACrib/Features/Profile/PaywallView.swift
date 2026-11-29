import SwiftUI

/// The Plus page (owner, 2026-10-03: "this is our opportunity to show users
/// what they get with plus"; restyled 2026-11-28 as a dark page with the app
/// icon as a tilted tile, one line per perk, a plan card and a white button). Every AI button lands here when the person
/// doesn't have Plus — signed out too, instead of a bare "sign in under
/// Profile". The feature they tapped leads, then the rest; one button at
/// the bottom does the next step: sign in / create an account (in place,
/// the page stays open), then subscribe. Keeps the disclosures App Review
/// looks for (auto-renewal terms, Terms of Use, Privacy Policy).
struct PaywallView: View {
    @Environment(PlusStore.self) private var plus
    @Environment(AuthService.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    /// What sent them here: "apply_help", "report_card", "ai_search", "profile", …
    var source = "other"
    /// Optional line under the lead feature ("for 1420 Stebbins Ave").
    var context: String? = nil
    @State private var showSignIn = false

    struct Perk: Identifiable {
        let id: String, icon: String, title: String, sub: String, example: String?
    }

    static let perks: [Perk] = [
        Perk(id: "realtime", icon: "bolt.fill", title: String(localized: "Real-time alerts"),
             sub: String(localized: "Re-rentals go first come, first served. Hear the minute one opens in your boroughs — without Plus, alerts come once a day at 8 AM."),
             example: String(localized: "“New re-rental in Brooklyn: 75 Dupont St, 1 bedroom $3,661” — at 2:14 PM, not tomorrow at 8.")),
        // Promoted (owner, 2026-10-12). Both open from Profile in the app too.
        Perk(id: "broker_fee", icon: "dollarsign.circle", title: String(localized: "Broker fee check"),
             sub: String(localized: "Find out if a broker fee, application fee or deposit breaks NYC's FARE Act or New York law — and how to get it back."),
             example: String(localized: "“$4,200 broker fee — the landlord hired the broker, so under the FARE Act you shouldn't pay it.”")),
        Perk(id: "phone", icon: "phone.fill", title: String(localized: "Agent phone numbers"),
             sub: String(localized: "Call who actually runs the building — 11,000+ managing-agent numbers."), example: nil),
        Perk(id: "lease_review", icon: "doc.text.magnifyingglass", title: String(localized: "Lease review"),
             sub: String(localized: "Upload your lease and AI flags the clauses New York law limits or voids, quoting each one."),
             example: nil),
        Perk(id: "renewal", icon: "arrow.triangle.2.circlepath", title: String(localized: "Renewal coach"),
             sub: String(localized: "Your key dates, the legal cap on your increase, and an AI-written email to negotiate your renewal."),
             example: String(localized: "“$2,700 is 12.5% over $2,400 — above Good Cause's 8.38%. Could we renew within that?”")),
        Perk(id: "renter_ai", icon: "sparkles", title: String(localized: "AI repair letters & rights answers"),
             sub: String(localized: "A repair letter in your own words, and answers to your questions about your rights as a renter."),
             example: nil),
        Perk(id: "ai_search", icon: "magnifyingglass", title: String(localized: "Search in plain words"),
             sub: String(localized: "Type what you want and the search sets every filter."),
             example: String(localized: "“2 bed under $2,500 near Prospect Park, no violations”")),
        Perk(id: "noads", icon: "nosign", title: String(localized: "No ads"), sub: String(localized: "No ads in the app or on findacrib.com."), example: nil),
    ]

    private var lead: Perk? { Self.perks.first { $0.id == source } }

    // The page's own colours (owner, 2026-11-28: a dark page with a glow at
    // the top, the app icon as a tilted tile, one line per perk, a plan card
    // and one white button). Fixed, not theme colours: the page is the same
    // dark page in Light and Dark.
    static let night = Color(hex: 0x13181B)
    static let nightInk = Color(hex: 0x14191C)
    static let aqua = Color(hex: 0x8FDDEB)

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    PlusWordmark(size: 23).padding(.top, 24)
                    PlusTile(size: 104).padding(.top, 26)
                    Text("Your apartment hunt, with AI")
                        .font(.se(32, .bold)).foregroundStyle(.white).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 20).padding(.bottom, 26)
                    VStack(alignment: .leading, spacing: 15) {
                        if let lead { leadCard(lead) }
                        ForEach(Self.perks.filter { $0.id != lead?.id }) { perkRow($0) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    disclosures.padding(.top, 26).padding(.bottom, 20)
                }
                .padding(.horizontal, 22)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            cta
        }
        .background(PlusBackdrop().ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 36, height: 36).background(.white.opacity(0.18)).clipShape(Circle())
            }
            .buttonStyle(.plain).padding(14).accessibilityIdentifier("paywall-close").accessibilityLabel("Close")
        }
        .sheet(isPresented: $showSignIn) { EmailSignInView(offersSocialSignIn: true, purpose: .plus) }
        .onChange(of: auth.isSignedIn) { _, on in
            if on { Analytics.shared.track("paywall_signed_in", ["source": source]) }
        }
        .onAppear {
            plus.source = source
            Analytics.shared.track("paywall_view", ["signed_in": auth.isSignedIn, "source": source])
        }
        .task { await plus.load() }
    }

    /// One perk, one line.
    private func perkRow(_ p: Perk) -> some View {
        HStack(spacing: 14) {
            Image(systemName: p.icon).font(.system(size: 18, weight: .semibold))
                .frame(width: 26).accessibilityHidden(true)
            Text(p.title).font(.se(18)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.white)
    }

    /// The feature the person tapped leads the list, with what it does.
    private func leadCard(_ p: Perk) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(context.map { String(localized: "WHAT YOU TAPPED · \($0.uppercased())") } ?? String(localized: "WHAT YOU TAPPED"))
                .font(.se(12, .black)).tracking(0.8).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
            perkRow(p)
            Text(p.sub).font(.se(15)).foregroundStyle(.white.opacity(0.9)).fixedSize(horizontal: false, vertical: true)
            if let ex = p.example {
                Text(ex).font(.se(14).italic()).foregroundStyle(.white.opacity(0.9)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Self.night.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(0.45), lineWidth: 1))
        .padding(.horizontal, -12)
    }

    /// The one plan. Apple 3.1.2: the billed amount is the biggest price on
    /// the page; the trial is the smaller tag on the card's corner.
    private var planCard: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Monthly").font(.se(17)).foregroundStyle(.white.opacity(0.95))
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(verbatim: plus.priceText).font(.se(29, .bold))
                    Text("/mo").font(.se(18, .bold))
                }
                .foregroundStyle(.white)
            }
            Spacer()
            Text("Cancel anytime").font(.se(15)).foregroundStyle(.white.opacity(0.8)).multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white, lineWidth: 2.5))
        .overlay(alignment: .topTrailing) {
            if let t = plus.trial {
                Text("\(t) on us").font(.se(14, .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(SE.good).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .offset(x: -22, y: -12)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("paywall-plan")
    }

    private func pill(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.se(19, .semibold)).foregroundStyle(Self.nightInk)
                .lineLimit(1).minimumScaleFactor(0.65)
                .padding(.horizontal, 12).frame(maxWidth: .infinity).frame(height: 56)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain).accessibilityIdentifier(id)
    }

    /// One button that does the next step.
    private var cta: some View {
        VStack(spacing: 10) {
            if auth.hasPlus {
                SEBadge(text: String(localized: "You have Plus"), icon: "checkmark.seal.fill", fill: .white.opacity(0.16), ink: .white)
                pill(String(localized: "Done"), id: "paywall-done") { dismiss() }
            } else {
                planCard.padding(.top, 6).padding(.bottom, 4)
                if !auth.isSignedIn {
                    pill(String(localized: "Sign in or create an account"), id: "paywall-sign-in") {
                        Analytics.shared.track("paywall_signin_click", ["source": source])
                        showSignIn = true
                    }
                    Text("Step 1 of 2 — then choose Plus. Your account works on findacrib.com too.")
                        .font(.se(13)).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
                } else {
                    pill(plus.busy ? "…" : (plus.trial.map { String(localized: "Start your \($0) — then \(plus.priceText)/mo") } ?? String(localized: "Get Plus — \(plus.priceText)/month")), id: "paywall-subscribe") {
                        Task { await plus.purchase(); if auth.hasPlus { dismiss() } }
                    }
                    .disabled(plus.busy)
                    if let t = plus.trial {
                        Text("Your first \(t) is on us — then \(plus.priceText)/month.")
                            .font(.se(13)).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
                            .accessibilityIdentifier("paywall-trial")
                    }
                    Button { Task { await plus.restore() } } label: {
                        Text("Restore purchases").font(.se(15, .semibold)).foregroundStyle(Self.aqua)
                            .frame(minHeight: 30).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            if let e = plus.error { Text(e).font(.se(14)).foregroundStyle(Color(hex: 0xFFB4AB)) }
        }
        .padding(.horizontal, 22).padding(.top, 12).padding(.bottom, 8)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        // A hairline, not a shadow: a shadow drawn up over the list dimmed
        // the last perk under it (accessibility audit, contrast).
        .background(Self.night.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.1)).frame(height: 1) }
    }

    private var disclosures: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text((plus.trial.map { String(localized: "The first \($0) costs nothing; \(plus.priceText) is charged to your Apple Account when it ends unless you cancel at least 24 hours before. ") } ?? String(localized: "Payment is charged to your Apple Account at confirmation. "))
                 + String(localized: "The subscription renews automatically each month at \(plus.priceText) unless cancelled at least 24 hours before the end of the current period. Manage or cancel in Settings › Apple Account › Subscriptions."))
                .font(.se(13)).foregroundStyle(.white.opacity(0.7))
            HStack(spacing: 18) {
                Button("Terms of Use") { openURL(PlusStore.termsURL) }
                Button("Privacy Policy") { openURL(PlusStore.privacyURL) }
            }.font(.se(14, .semibold)).foregroundStyle(Self.aqua)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // No invite-a-friend button in the app (owner, 2026-10-01: "let's do
    // whatever makes Apple happy"). App Review 3.1.1 bars unlocking paid
    // features in-app by anything other than in-app purchase; the referral
    // (2 months of Plus) lives on findacrib.com, and the app honours Plus
    // however it was earned, which 3.1.3(b) allows.
}


/// "Find A Crib" with the PLUS tag beside it: the head of the Plus page and
/// of the Profile card.
struct PlusWordmark: View {
    var size: CGFloat = 23
    /// The tag is white on the Plus page and aqua on the Profile card.
    var tag: Color = .white
    /// Sign-in shows the PLUS tag only when it was opened for Plus.
    var tagged = true
    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: "Find A Crib").font(.system(size: size, weight: .heavy)).foregroundStyle(.white)
            if tagged {
                Text(verbatim: "PLUS").font(.system(size: size * 0.56, weight: .heavy)).tracking(0.6)
                    .foregroundStyle(Color(hex: 0x163C47))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(tag).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: tagged ? "Find A Crib Plus" : "Find A Crib"))
        .accessibilityAddTraits(.isHeader)
    }
}

/// The app icon as a thick tile lying at an angle. Drawn flat: turned,
/// squashed, and stacked copies below it for the edge.
struct PlusTile: View {
    var size: CGFloat = 104
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: size * 0.23, style: .continuous) }
    var body: some View {
        let layers = max(8, Int(size * 0.13)), tilt = 0.616
        ZStack {
            ForEach((1...layers).reversed(), id: \.self) { k in
                let t = Double(k) / Double(layers)
                shape.fill(Color(.sRGB, red: (150 - 70 * t) / 255, green: (215 - 70 * t) / 255, blue: (240 - 25 * t) / 255, opacity: 1))
                    .frame(width: size, height: size)
                    .rotationEffect(.degrees(-24)).scaleEffect(x: 1, y: tilt)
                    .offset(y: CGFloat(k))
            }
            Image("PlusTile").resizable().frame(width: size, height: size).clipShape(shape)
                .rotationEffect(.degrees(-24)).scaleEffect(x: 1, y: tilt)
        }
        .frame(width: size * 1.3, height: size * 0.95)
        .shadow(color: Color(hex: 0x0A143C).opacity(0.28), radius: size * 0.08, y: size * 0.16)
        .accessibilityHidden(true)
    }
}

/// The dark page with a glow at the top. `fade` is how far down the colour
/// reaches, as a share of the height: the page is dark by the middle, the
/// Profile card a little later.
struct PlusBackdrop: View {
    var fade = 0.52
    /// Height of the light at the top edge, in points.
    var glow: CGFloat = 110
    /// Deeper shades of the same colours, for the sign-in pages: their white
    /// Cancel sits on iOS 26 glass tinted by what is behind it, and a box of
    /// white lines sits near the top (accessibility audit, 2026-11-28).
    var deep = false
    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(stops: [
                .init(color: Color(hex: deep ? 0x1B5866 : 0x2A7889), location: 0),
                .init(color: Color(hex: deep ? 0x2546AA : 0x2F58CF), location: fade * 0.33),
                .init(color: Color(hex: deep ? 0x223D9C : 0x2B49BD), location: fade * 0.54),
                .init(color: Color(hex: 0x1A2F6E), location: fade * 0.77),
                .init(color: Color(hex: 0x141B22), location: fade),
                .init(color: PaywallView.night, location: 1),
            ], startPoint: .top, endPoint: .bottom)
            // A soft light along the top edge, gone by the wordmark's
            // baseline so white type under it stays readable.
            if glow > 0 {
                EllipticalGradient(colors: [Color(hex: 0x9FE6F2).opacity(0.55), Color(hex: 0x9FE6F2).opacity(0)],
                                   center: .top, startRadiusFraction: 0, endRadiusFraction: 0.5)
                    .frame(height: glow)
            }
        }
    }
}

/// Profile's way into the Plus page for an account without Plus (owner,
/// 2026-11-28): a dark card in the page's own style, with one button.
struct PlusPromoCard: View {
    static let buttonFill = Color(hex: 0x30373C)
    let priceText: String
    let action: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PlusWordmark(size: 20, tag: PaywallView.aqua)
            HStack(alignment: .center, spacing: 8) {
                Text("Real-time alerts, AI help and more…")
                    .font(.se(22, .semibold)).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                PlusTile(size: 58)
            }
            Button(action: action) {
                Text("Go Plus · \(priceText)/mo").font(.se(19, .semibold)).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.65)
                    .padding(.horizontal, 12).frame(maxWidth: .infinity).frame(height: 54)
                    // Solid, not see-through: the audit cannot measure
                    // white type on a translucent fill over a gradient.
                    .background(Self.buttonFill)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain).accessibilityIdentifier("get-plus")
        }
        .padding(20)
        .background(PlusBackdrop(fade: 0.62, glow: 64))
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}

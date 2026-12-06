import SwiftUI

/// Street-level image with a loading placeholder; the ImageService caps
/// concurrency so a fast scroll doesn't fan out.
struct BuildingImage: View {
    let building: Building
    var size = CGSize(width: 800, height: 500)
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            ImagePlaceholder()
            if let image { FillImage(image: image) }
        }
        .clipped().contentShape(Rectangle())
        .task(id: building.bbl) { image = await ImageService.shared.image(for: building, size: size) }
    }
}

/// The results card, laid out like StreetEasy's listing card: photo with a
/// status badge, grey kicker, royal-blue address, price line, facts row,
/// attribution, Share (or pests / owner phone in New York) + primary action.
struct BuildingCard: View {
    /// The one vertical gap between rows of the card body.
    static let rowGap: CGFloat = 8
    /// Neighborhood, address and price sit 30% closer than the other rows
    /// (owner, 2026-10-20).
    static let headGap: CGFloat = rowGap * 0.7
    @Environment(DataStore.self) private var store
    @Environment(Activity.self) private var activity
    @Environment(AppNav.self) private var nav
    let building: Building
    var onOpen: (() -> Void)? = nil

    private var b: Building { building }

    /// The Lotteries tab's card (owner, 2026-12-06: "The search cards should
    /// be styled the same way the lottery cards are"): the photo with the
    /// building's status and a save heart; address and neighborhood; three
    /// boxes (rent or income, units, built, or the voucher); the violations
    /// line; StreetEasy (or Apply) with the pests / owner-phone and Share
    /// buttons round beside it.
    var body: some View {
        let _ = Perf.mark("BuildingCard.body \(b.bbl)")
        let hcr = store.hcrListings(b)
        let apply = hcr.first(where: { $0.isOpen })?.applyURL ?? hcr.first?.applyURL
        let out = store.outbound(b)
        return ListingCard(
            kind: kind,
            saved: activity.isSaved(b.bbl),
            onToggleSave: { activity.toggleSaved(b.bbl) },
            title: b.address,
            subtitle: store.city.isNYC ? (b.neighborhood.isEmpty ? b.borough : b.neighborhood) : b.place(in: store.city),
            titleID: "card-address",
            onOpen: open,
            tiles: tiles,
            status: status,
            primaryTitle: apply != nil ? String(localized: "Apply") : out.label,
            primaryID: apply != nil ? "card-apply" : "card-outbound",
            primaryIcon: apply != nil ? "arrow.up.right" : nil,
            kindID: "badge-stabilized",
            onPrimary: {
                if let apply { openURL(apply); return }
                Analytics.shared.track("outbound", ["kind": out.kind, "bbl": b.bbl, "href": out.url.absoluteString, "via": "card"])
                openURL(out.url)
            },
            photo: {
                BuildingImage(building: b).accessibilityHidden(true).onTapGesture { open() }
            },
            trailing: {
                // New York's register cards: the building's pests or, when
                // there are none, the owner's phone (owner, 2026-10-13), now a
                // round button; everywhere else, Share.
                if store.city.isNYC && !store.isSyntheticHCR(b) {
                    CardRecordsButton(building: b, onOpen: push, round: true)
                }
                CardShareButton(url: b.webURL(in: store.city))
            })
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("building-card")
    }

    @Environment(\.openURL) private var openURL

    /// The tag on the photo: an HCR listing's kind, HousingSearch, or the
    /// register's own label ("Rent stabilized", "Leasing now").
    private var kind: (icon: String, text: String) {
        if let l = store.hcrListings(b).first {
            return ("doc.text.fill", l.isOpen ? String(localized: "\(l.kindLabel) · open") : l.kindLabel)
        }
        if store.isSyntheticHCR(b) { return ("house.fill", String(localized: "HousingSearch.ny.gov")) }
        return ("checkmark.circle.fill", store.record(b)?.leasing == 1 ? String(localized: "Leasing now") : store.city.badgeLabel)
    }

    private var tiles: [CardTile] {
        var out: [CardTile] = []
        if let l = store.hcrListings(b).first, let inc = l.incomeRange {
            out.append(CardTile(label: String(localized: "Income"), value: inc))
        } else if let avail = store.voucherAvail(b), let p = avail.p {
            out.append(CardTile(label: String(localized: "Rent"), value: String(localized: "From \(Formatters.dollars(p))")))
        } else if let est = store.estimate(b), est.count >= 3 {
            out.append(CardTile(label: String(localized: "Est. rent"), value: "\(Formatters.dollars(est[0]))+"))
        } else if store.city.isIncomeRestricted {
            out.append(CardTile(label: String(localized: "Beds"), value: bedsText))
        }
        if !store.isSyntheticHCR(b) {
            out.append(CardTile(label: String(localized: "Units"), value: b.u.map { "\($0)" } ?? "–"))
            if store.voucherAvail(b) != nil {
                out.append(CardTile(label: String(localized: "Voucher"), value: String(localized: "Accepted ✓"), tone: .good))
            } else {
                out.append(CardTile(label: store.city.isIncomeRestricted ? String(localized: "Since") : String(localized: "Built"),
                                    value: b.yr.map { String($0) } ?? "–"))
            }
        }
        return out
    }

    /// The one line: an HCR listing's type and deadline, else the violations
    /// (amber with class C), else the city's own note.
    private var status: CardStatus? {
        if let l = store.hcrListings(b).first {
            let t = [l.ptype, l.due.map { String(localized: "apply by \($0)") }].compactMap { $0 }.joined(separator: " · ")
            return t.isEmpty ? nil : CardStatus(icon: "calendar", text: t)
        }
        if store.isSyntheticHCR(b) { return CardStatus(icon: "house", text: String(localized: "Listed on HousingSearch.ny.gov")) }
        let classC = store.city.isNYC ? (b.h?.violations?.oc ?? 0) : 0
        let none = store.city.isNYC && b.openViolations == 0
        return CardStatus(icon: none ? "checkmark.shield" : "exclamationmark.shield", text: attribution,
                          tone: classC > 0 ? .warn : none ? .good : .plain)
    }

    private func open() {
        if let onOpen { onOpen() } else { push(.building(b.bbl)) }
    }
    fileprivate func push(_ r: Route) {
        switch nav.tab {
        case .search, .lotteries: nav.searchPath.append(r)
        case .casa: nav.casaPath.append(r)
        case .activity: nav.activityPath.append(r)
        case .profile: nav.profilePath.append(r)
        }
    }

    private var bedsText: String {
        // Only the income-restricted cities publish a building's bedroom mix.
        let bd = store.city.isIncomeRestricted
            ? (store.record(b)?.mix ?? [:]).keys.compactMap { Int($0) }.sorted()
            : []
        if bd.isEmpty
 { return String(localized: "– bed") }
        let s = bd.sorted().map { $0 == 0 ? String(localized: "Studio") : "\($0)" }
        return s.count == 1 ? (bd[0] == 0 ? String(localized: "Studio") : String(localized: "\(bd[0]) bed")) : String(localized: "\(s.first!)–\(s.last!) bed")
    }

    private var estimateNote: String {
        String(localized: "HUD FY2026 Small-Area Fair Market Rent for ZIP \(b.z ?? ""), studio to 2-bedroom. A neighborhood-level estimate of what apartments go for — not this building's rent.")
    }

    private var attribution: String {
        if !store.city.isNYC { return cityAttribution }
        let v = b.openViolations
        if v == 0 { return String(localized: "No open HPD violations") }
        return String(localized: "\(v) open HPD violations") + ((b.h?.violations?.oc ?? 0) > 0 ? String(localized: " · \(b.h!.violations!.oc!) class C") : "")
    }

    /// The line under the facts outside New York — never HPD's, which is
    /// New York's agency. LA's LAHD file has violations; the income-restricted
    /// cities say how much of the building is restricted and who funds it.
    private var cityAttribution: String {
        let r = store.record(b)
        if store.city.isIncomeRestricted {
            var bits: [String] = []
            if let li = r?.li { bits.append(String(localized: "\(li) income-restricted units")) }
            if let p = r?.prog?.first { bits.append(p) }
            return bits.isEmpty ? String(localized: "Income-restricted building") : bits.joined(separator: " · ")
        }
        if let rec = store.city.records, rec.violationsLabel != nil, let v = r?.violations {
            let open = v.open ?? 0
            return open == 0 ? String(localized: "No open \(rec.agency) violations") : String(localized: "\(open) open \(rec.agency) violations")
        }
        return store.city.registerNote
    }
}

/// The card's left button in New York. Shows the pest kinds HPD cited at
/// the building this year, one at a time ("Bedbugs (2)", then "Rats (1)"),
/// or "Owner Phone" when the year is clean. Signed out, a tap opens the
/// matching sign-in preview; signed in, it opens the pest records, or the
/// building scrolled to its Managing agent section (where the phone is)
/// for Plus, or the Plus sheet for the phone.
struct CardRecordsButton: View {
    @Environment(AuthService.self) private var auth
    @Environment(AppNav.self) private var nav
    let building: Building
    let onOpen: (Route) -> Void
    /// A round button beside the card's main button (2026-12-06 cards): the
    /// pest's count on the icon; the words stay its accessibility label.
    var round = false
    @State private var kinds: [(word: String, count: Int)]? = nil
    @State private var showAgentSignIn = false
    @State private var showPaywall = false

    var body: some View {
        Group {
            if let kinds {
                if kinds.isEmpty {
                    button(id: "card-owner-phone", icon: "phone.fill", text: String(localized: "Owner Phone")) { tapPhone() }
                } else {
                    // Rotates every 2.5 s through the kinds found.
                    TimelineView(.periodic(from: .now, by: 2.5)) { ctx in
                        let k = kinds[Int(ctx.date.timeIntervalSinceReferenceDate / 2.5) % kinds.count]
                        button(id: "card-pests", icon: "ladybug.fill", text: "\(k.word.prefix(1).uppercased() + k.word.dropFirst()) (\(k.count))") { tapPests() }
                    }
                }
            } else if round {
                ProgressView().tint(SE.royalInk).frame(width: 46, height: 46)
                    .background(Color(.tertiarySystemFill), in: Circle())
                    .accessibilityIdentifier("card-records-loading")
            } else {
                frame { ProgressView().tint(SE.royalInk) }.accessibilityIdentifier("card-records-loading")
            }
        }
        .frame(maxWidth: round ? nil : .infinity)
        .task(id: building.bbl) {
            if let stub = Self.stub { kinds = stub; return }
            do { kinds = try await HPDRecords.pests(bbl: building.bbl).kinds }
            catch { kinds = [] }
        }
        .sheet(isPresented: $showAgentSignIn) { EmailSignInView(offersSocialSignIn: true, agentPreview: true) }
        .sheet(isPresented: $showPaywall) { PaywallView(source: "phone") }
    }

    private func tapPests() {
        Analytics.shared.track("card_pests_click", ["bbl": building.bbl, "signed_in": auth.isSignedIn])
        // No account needed for pests (owner, 2026-10-26).
        onOpen(.hpdRecords(building.bbl, .pests))
    }

    private func tapPhone() {
        Analytics.shared.track("card_phone_click", ["bbl": building.bbl, "signed_in": auth.isSignedIn, "plus": auth.hasPlus])
        if !auth.isSignedIn { showAgentSignIn = true }
        else if !auth.hasPlus { showPaywall = true }
        else { nav.scrollToAgent = building.bbl; onOpen(.building(building.bbl)) }
    }

    private func button(id: String, icon: String, text: String, action: @escaping () -> Void) -> some View {
        Group {
            if round {
                Button(action: action) {
                    CardRoundIcon(icon: icon)
                        .overlay(alignment: .topTrailing) {
                            if let n = text.split(separator: "(").last.flatMap({ Int($0.dropLast()) }) {
                                Text("\(n)").font(.se(11, .bold)).foregroundStyle(.white)
                                    // SE.warn, not warnInk: the ink turns pale in dark mode
                                    // and white on it measured 2.1:1 (ship audit, 2026-12-06).
                                    .frame(minWidth: 18, minHeight: 18).background(SE.warn, in: Circle())
                                    .offset(x: 3, y: -3)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(text))
                .accessibilityIdentifier(id)
            } else {
                wide(id: id, icon: icon, text: text, action: action)
            }
        }
    }

    private func wide(id: String, icon: String, text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            frame {
                HStack(spacing: 8) {
                    Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                    Text(text).font(.se(18, .bold)).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private func frame<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        c().foregroundStyle(SE.royalInk).frame(maxWidth: .infinity).frame(height: 50)
            .background(SE.surface).overlay(RoundedRectangle(cornerRadius: 2).stroke(SE.line))
            .contentShape(Rectangle())
    }

    /// UI tests: `--card-pests bedbugs:2,rats:1` or `--card-pests none`
    /// stands in for NYC Open Data so the card is deterministic offline.
    static let stub: [(word: String, count: Int)]? = {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--card-pests"), i + 1 < a.count else { return nil }
        if a[i + 1] == "none" { return [] }
        return a[i + 1].split(separator: ",").compactMap { pair in
            let p = pair.split(separator: ":")
            guard p.count == 2, let n = Int(p[1]) else { return nil }
            return (word: String(p[0]), count: n)
        }
    }()
}

extension ISO8601DateFormatter {
    static let ymd: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "America/New_York"); return f }()
}

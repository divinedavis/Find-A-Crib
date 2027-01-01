import SwiftUI

/// A re-rental's own page inside the app (owner, 2026-11-18: "can we allow
/// users to click on rerentals and get more info about them while on the
/// app?"; picked mock #1 "Photo page" 2026-11-19). Tapping a re-rental card's
/// photo or address opens it; the agent's site stays one tap away in the
/// floating bar.
///
/// Top to bottom: the photo set (swipe, "1 / 8" counter) fading into the
/// page, the bar's round glass back / share buttons over it; the building name and
/// address; chips (first come first served, bedrooms, how many left, apply-by
/// date); rent and the income you must earn; your verdict; who can apply
/// (household size → income band, from the listing's own table); the move-in
/// deal and how to apply when the listing says. Every number comes from
/// featured.json or featured_units.json; nothing is shown that the agent's
/// listing didn't print.
struct RerentalDetailView: View {
    let listing: FeaturedListing
    @Environment(AppNav.self) private var nav
    @Environment(\.openURL) private var openURL
    @State private var photo = 0
    @State private var showGallery = false
    private var qualify: Qualify { Qualify.shared }
    private var table: Qualify.Table? { qualify.units[listing.href] }
    private var rows: [Qualify.Row] { table?.units ?? [] }

    private var saves: SavedListings { SavedListings.shared }
    static let heroHeight: CGFloat = 340

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero.readPull()
                VStack(alignment: .leading, spacing: 0) {
                    heading
                    chips.padding(.top, 12)
                    tiles.padding(.top, 16)
                    if let v = qualify.verdict(for: listing), v != .unknown { verdictCard(v).padding(.top, 10) }
                    ForEach(table?.flags ?? [], id: \.code) { fl in
                        Label("Check carefully: \(fl.why)", systemImage: "exclamationmark.triangle.fill")
                            .font(.se(15, .semibold)).foregroundStyle(SE.warnInk).padding(.top, 10)
                    }
                    if !whoCanApply.isEmpty {
                        // By household size, the size remembered (owner, 2026-12-01).
                        section("Who can apply") {
                            WhoCanApplyCard(rows: rows, income: qualify.income, qualifyHousehold: qualify.household)
                        }
                        .padding(.top, 22)
                    }
                    if let deal = listing.deal { section("Move-in deal") { DealBox(listing: listing, deal: deal) }.padding(.top, 22) }
                    if let how = table?.how_to_apply, !how.isEmpty { howToApply(how).padding(.top, 22) }
                    else if !applyLinks.isEmpty { howToApply(nil).padding(.top, 22) }
                    Text("From \(listing.agent)'s listing. Check the details with them before you apply.")
                        .font(.se(13)).foregroundStyle(SE.ink3).padding(.top, 18)
                }
                .padding(.horizontal, 18)
                .padding(.top, -28)
                Color.clear.frame(height: 130)
            }
        }
        .ignoresSafeArea(edges: .top)
        // Pull the page down to save it (owner, 2026-12-01, option 6 of 10).
        .pullToSave(isSaved: saves.isSaved(.rerental, listing.href)) {
            saves.save(.rerental, key: listing.href, title: listing.address,
                       subtitle: [listing.agent, listing.moneyLine?.text].compactMap { $0 }.joined(separator: " · "))
        } onUnsave: { saves.unsave(.rerental, key: listing.href) }
        .background(SE.canvas)
        .overlay(alignment: .bottom) { applyBar }
        // The system bar stays, see-through, so the thumb-drag back works
        // (owner, 2026-11-21: "I'm not able to swipe back to the previous
        // screen"). Hiding the bar and drawing our own back arrow, as this
        // page did, switches that gesture off; see SwipeBack.swift.
        .swipeBackEnabled()
        .toolbar {
            // "⋯": Directions in Apple Maps, then Share (owner, 2026-12-03).
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let maps = Directions.url(address: listing.address, borough: listing.borough) {
                        Button { openURL(maps); Analytics.shared.track("rerental_directions", ["agent": listing.agent]) } label: {
                            Label(String(localized: "Directions"), systemImage: "arrow.triangle.turn.up.right.diamond")
                        }
                        .accessibilityIdentifier("rerental-page-directions")
                    }
                    if DeepLink.isAgentLink(listing.href) {
                        // This listing on findacrib.com: it opens here in the app
                        // when the app is installed (owner, 2026-12-01).
                        ShareLink(item: DeepLink.shareURL(for: listing.href)) {
                            Label(String(localized: "Share"), systemImage: "square.and.arrow.up")
                        }
                        .accessibilityIdentifier("rerental-page-share")
                    }
                } label: { barIcon("ellipsis") }
                .accessibilityLabel(Text("More"))
                .accessibilityIdentifier("rerental-page-more")
            }
        }
        // The gallery fades itself in and out, so the cover's own slide is off.
        .fullScreenCover(isPresented: $showGallery) {
            let live = GonePhotos.shared.live(listing.imageURLs, sharp: listing.largeImageURLs)
            PhotoGalleryView(urls: live.urls, sharp: live.sharp, index: $photo) { setGallery(false) }
        }
        .task { await qualify.loadUnits() }
        .onAppear {
            nav.hideTabBar = true
            var p = Analytics.tileProps(listing, slot: -1); p["photos"] = listing.imageURLs.count
            Analytics.shared.track("rerental_page_view", p)
        }
        .onDisappear { nav.settleTabBar() }
        // A container, so the page's id doesn't overwrite its buttons' ids.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rerental-page")
    }

    // MARK: Photo

    private var hero: some View {
        // The photos still on the agent's server (see GonePhotos).
        let urls = GonePhotos.shared.live(listing.imageURLs)
        return Color.clear
            .overlay {
                ZStack {
                    ImagePlaceholder()
                    if urls.count > 1 {
                        TabView(selection: $photo) {
                            ForEach(Array(urls.enumerated()), id: \.offset) { i, u in RemoteImage(url: u).tag(i) }
                        }
                        .tabViewStyle(.page(indexDisplayMode: .never))
                        .task(id: urls) { RemotePhotos.shared.prefetch(urls) }
                    } else if let u = urls.first {
                        RemoteImage(url: u)
                    } else if let lat = listing.lat, let lng = listing.lng {
                        BuildingImage(building: Building(bbl: "rr-" + listing.address.filter { $0.isLetter || $0.isNumber }, b: "", a: "", z: nil, lat: lat, lng: lng))
                    }
                }
            }
            .frame(height: Self.heroHeight).frame(maxWidth: .infinity).clipped()
            // Before iOS 26 the bar's back chevron has no glass of its own;
            // a pale wash keeps it readable on a bright photo.
            .overlay(alignment: .top) {
                if #unavailable(iOS 26.0) {
                    LinearGradient(colors: [.white.opacity(0.7), .white.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 120).allowsHitTesting(false)
                }
            }
            // The photo fades into the page, as the mock does.
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [SE.canvas.opacity(0), SE.canvas], startPoint: .top, endPoint: .bottom)
                    .frame(height: 90).allowsHitTesting(false)
            }
            .overlay(alignment: .bottomTrailing) {
                if urls.count > 1 {
                    Text("\(photo + 1) / \(urls.count)").font(.se(13, .semibold)).foregroundStyle(SE.ink)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .lightGlass(in: Capsule())
                        .padding(.trailing, 16).padding(.bottom, 60)
                        .accessibilityHidden(true)
                }
            }
            // A tap opens the photos full screen, to zoom into.
            .contentShape(Rectangle())
            .onTapGesture { if !urls.isEmpty { setGallery(true) } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(urls.count > 1 ? String(localized: "Photo \(photo + 1) of \(urls.count)") : String(localized: "Photo of the building"))
            .accessibilityHint(urls.isEmpty ? Text("") : Text("Opens the photos full screen"))
            .accessibilityAddTraits(urls.isEmpty ? [] : .isButton)
            .accessibilityAction { if !urls.isEmpty { setGallery(true) } }
            .accessibilityAdjustableAction { dir in
                guard urls.count > 1 else { return }
                photo = dir == .increment ? min(photo + 1, urls.count - 1) : max(photo - 1, 0)
            }
            .accessibilityIdentifier("rerental-page-photos")
            // A photo that turned out not to be there left the set: stay inside it.
            .onChange(of: urls.count) { _, n in photo = min(photo, max(0, n - 1)) }
    }

    private func setGallery(_ on: Bool) {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { showGallery = on }
    }

    /// The share button in the bar. iOS 26 sets every bar button on its own
    /// round glass; before that the bar draws a bare icon, which is lost on
    /// a bright photo, so the circle is drawn here.
    @ViewBuilder private func barIcon(_ name: String) -> some View {
        if #available(iOS 26.0, *) {
            Image(systemName: name).foregroundStyle(SE.ink)
        } else {
            Image(systemName: name).font(.system(size: 15, weight: .semibold)).foregroundStyle(SE.ink)
                .frame(width: 36, height: 36).lightGlass(in: Circle()).contentShape(Circle())
        }
    }

    // MARK: Heading, chips, tiles

    private var kicker: String? {
        let f = listing
        let named = (f.title?.isEmpty == false) && !f.address.lowercased().hasPrefix(f.title!.lowercased())
        let parts = [named ? f.title : nil, f.borough].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "1100 Myrtle Avenue" big, the city and ZIP left to the kicker's line.
    private var street: String {
        listing.address.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespaces) ?? listing.address
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let kicker { Text(kicker).font(.se(15, .semibold)).foregroundStyle(SE.ink3) }
            Text(street).font(.se(30, .bold)).foregroundStyle(SE.ink).lineLimit(3).minimumScaleFactor(0.75)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("rerental-page-address")
            if street != listing.address {
                Text(listing.address).font(.se(14)).foregroundStyle(SE.ink3).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }

    private var bedsText: String? {
        let beds = qualify.bedrooms(listing).sorted()
        guard let lo = beds.first, let hi = beds.last else { return nil }
        let name = { (n: Int) in n == 0 ? String(localized: "Studio") : String(localized: "\(n) bed") }
        return lo == hi ? name(lo) : (lo == 0 ? String(localized: "Studio–\(hi) bed") : String(localized: "\(lo)–\(hi) bed"))
    }

    /// Apartments open. A table repeats one apartment per household size
    /// (The MC: one 1-bed listed for 1, 2 and 3 people), so rows with the
    /// same bedrooms and rent are one apartment group: its largest count.
    private var unitsLeft: Int? { Self.unitsLeft(rows) ?? listing.units }

    static func unitsLeft(_ rows: [Qualify.Row]) -> Int? {
        var groups: [String: Int] = [:]
        for r in rows {
            guard let n = r.units_available else { continue }
            let key = "\(r.beds ?? -1)|\(r.rent ?? -1)"
            groups[key] = max(groups[key] ?? 0, n)
        }
        return groups.isEmpty ? nil : groups.values.reduce(0, +)
    }

    private var chips: some View {
        RerentalChipFlow {
            if table?.first_come_first_served == true {
                chip(String(localized: "First come, first served"), icon: "bolt", tint: SE.warnInk, fill: SE.warnWash)
                    .accessibilityIdentifier("rerental-page-fcfs")
            }
            if let b = bedsText { chip(b, icon: "bed.double", tint: SE.ink2, fill: Color(.tertiarySystemFill)) }
            if let n = unitsLeft, n > 0 { chip(String(localized: "\(n) left"), icon: nil, tint: SE.ink2, fill: Color(.tertiarySystemFill)) }
            // Always there: the listing's own words, or "unknown" (owner, 2026-12-31).
            chip(Laundry.text(table?.laundry), icon: "washer", tint: SE.ink2, fill: Color(.tertiarySystemFill))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(Laundry.text(table?.laundry)))
                .accessibilityAddTraits(.isStaticText)
                .accessibilityIdentifier("rerental-page-laundry")
            if let d = table?.deadline { chip(String(localized: "Apply by \(d)"), icon: "calendar", tint: SE.warnInk, fill: SE.warnWash) }
        }
    }

    private func chip(_ text: String, icon: String?, tint: Color, fill: Color) -> some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.system(size: 12, weight: .semibold)) }
            Text(text).font(.se(14, .semibold)).lineLimit(1)
        }
        .foregroundStyle(tint).padding(.horizontal, 11).padding(.vertical, 7)
        .background(fill, in: Capsule())
    }

    /// The rent the feed carries, else the cheapest row of the unit table.
    private var rentText: String? {
        let n = { (v: Int) in "$" + v.formatted() }
        if listing.moneyKind == "rent", let lo = listing.moneyLow {
            if let hi = listing.moneyHigh, hi != lo { return "\(n(lo))–\(n(hi))" }
            return n(lo)
        }
        let rents = rows.compactMap(\.rent)
        guard let lo = rents.min(), let hi = rents.max() else { return nil }
        return lo == hi ? n(lo) : "\(n(lo))–\(n(hi))"
    }

    /// What a household must earn, both ends when the listing gives both:
    /// "$79k–$199k" (owner, 2026-12-08: "I need to see starting ranges too";
    /// the tile said "$104k+" or "Up to $199k", never the two together).
    /// One end alone still reads "$104k+" or "Up to $154k".
    private var earnText: String? {
        Self.earnText(table: Qualify.incomeRange(rows: rows), moneyKind: listing.moneyKind,
                      moneyLow: listing.moneyLow, moneyHigh: listing.moneyHigh, onePersonMax: listing.income1pMax)
    }

    static func earnText(table: (low: Int?, high: Int?)?, moneyKind: String?, moneyLow: Int?, moneyHigh: Int?, onePersonMax: Int?) -> String? {
        let k = { (v: Int) in "$\(Int((Double(v) / 1000).rounded()))k" }
        // A floor of $0 is no floor: The Bridge's flyer prints "$0.00 to
        // $56,700", which read "$0k+" here.
        let said = { (lo: Int?, hi: Int?) -> String? in
            switch (lo.flatMap { $0 > 0 ? $0 : nil }, hi) {
            case let (lo?, hi?) where hi > lo: "\(k(lo))–\(k(hi))"
            case let (lo?, _): k(lo) + "+"
            case let (nil, hi?): String(localized: "Up to \(k(hi))")
            default: nil
            }
        }
        if let table, let text = said(table.low, table.high) { return text }
        if moneyKind == "income", let lo = moneyLow { return said(lo, moneyHigh) }
        return said(nil, onePersonMax)
    }

    @ViewBuilder private var tiles: some View {
        let rent = rentText, earn = earnText
        if rent != nil || earn != nil {
            HStack(spacing: 10) {
                if let rent { tile(String(localized: "Rent"), rent, unit: String(localized: "/mo")).accessibilityIdentifier("rerental-page-rent") }
                if let earn { tile(String(localized: "You must earn"), earn, unit: String(localized: "/yr")).accessibilityIdentifier("rerental-page-earn") }
            }
        }
    }

    private func tile(_ label: String, _ value: String, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.se(13, .semibold)).foregroundStyle(SE.ink3).textCase(.uppercase).kerning(0.5)
            (Text(value).font(.se(25, .bold)).foregroundStyle(SE.ink)
             + Text(unit).font(.se(14, .semibold)).foregroundStyle(SE.ink3))
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 13)
        .background(SE.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    // MARK: Verdict

    private func verdictCard(_ v: Qualify.Verdict) -> some View {
        let good = v == .yes
        return HStack(spacing: 12) {
            Image(systemName: good ? "checkmark" : "exclamationmark")
                .font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                .frame(width: 32, height: 32).background(good ? SE.good : SE.warn, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(Qualify.words(v)).font(.se(17, .bold)).foregroundStyle(good ? SE.goodInk : SE.warnInk)
                if let why = verdictReason(v) { Text(why).font(.se(14)).foregroundStyle(SE.ink2) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 13)
        .background(SE.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("rerental-page-verdict")
    }

    private func verdictReason(_ v: Qualify.Verdict) -> String? {
        guard let hh = qualify.household, let inc = qualify.income else { return nil }
        let n = "$" + inc.formatted()
        let who = hh == 1 ? String(localized: "1-person") : String(localized: "\(hh)-person")
        switch v {
        case .yes: return String(localized: "\(n) is inside the \(who) limit")
        case .high: return String(localized: "\(n) is above the \(who) limit")
        case .low: return String(localized: "\(n) is below the minimum")
        case .unknown: return nil
        }
    }

    // MARK: Who can apply

    struct Band: Hashable { let who: String; let income: String; let detail: String? }

    /// One line per household size the table names, with its income band;
    /// the bedrooms and rent ride along when the table mixes sizes.
    private var whoCanApply: [Band] {
        let n = { (v: Int) in "$" + v.formatted() }
        let mixed = Set(rows.compactMap(\.beds)).count > 1 || Set(rows.compactMap(\.rent)).count > 1
        var out: [Band] = []
        for r in rows.sorted(by: { ($0.beds ?? 0, $0.household_size_min ?? 0) < ($1.beds ?? 0, $1.household_size_min ?? 0) }) {
            guard r.income_min != nil || r.income_max != nil else { continue }
            let lo = r.household_size_min, hi = r.household_size_max
            let who: String = switch (lo, hi) {
            case let (l?, h?) where l == h: l == 1 ? String(localized: "1 person") : String(localized: "\(l) people")
            case let (l?, h?): String(localized: "\(l)–\(h) people")
            case let (l?, nil): String(localized: "\(l)+ people")
            case let (nil, h?): String(localized: "Up to \(h) people")
            default: String(localized: "Any household")
            }
            let income: String = switch (r.income_min, r.income_max) {
            case let (l?, h?): "\(n(l)) – \(n(h))"
            case let (l?, nil): String(localized: "from \(n(l))")
            case let (nil, h?): String(localized: "up to \(n(h))")
            default: ""
            }
            var detail: String? = nil
            if mixed {
                let bed = r.beds.map { $0 == 0 ? String(localized: "Studio") : String(localized: "\($0) bed") }
                detail = [bed, r.rent.map { "$" + $0.formatted() + String(localized: "/mo") }].compactMap { $0 }.joined(separator: " · ")
            }
            let b = Band(who: who, income: income, detail: detail)
            if !out.contains(b) { out.append(b) }
        }
        return out
    }

    /// The agent's form and checklist, https only (someone else's links).
    private var applyLinks: [(label: String, url: URL)] {
        (table?.links ?? []).compactMap { l in
            guard let u = URL(string: l.url), u.scheme == "https" else { return nil }
            return (label: l.label, url: u)
        }
    }

    private func howToApply(_ text: String?) -> some View {
        section("How to apply") {
            VStack(alignment: .leading, spacing: 12) {
                if let text {
                    Text(text).font(.se(16)).foregroundStyle(SE.ink).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                // The application form and checklist the agent links (owner,
                // 2026-12-01: "Download application doesn't work": it was the
                // link's words with no link).
                ForEach(applyLinks, id: \.url) { l in
                    Link(destination: l.url) {
                        Label(Self.linkTitle(l.label), systemImage: l.label == "Document checklist" ? "checklist" : (l.label == "Apply online" ? "arrow.up.right" : "doc.text"))
                            .font(.se(16, .bold)).foregroundStyle(SE.royalInk)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(SE.canvas, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .simultaneousGesture(TapGesture().onEnded {
                        Analytics.shared.track("rerental_apply_link", ["label": l.label, "agent": listing.agent])
                    })
                    .accessibilityIdentifier("rerental-page-apply-link")
                }
            }
            .padding(16)
            .background(SE.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("rerental-page-how")
        }
    }
    static func linkTitle(_ label: String) -> String {
        switch label {
        case "Application form": String(localized: "Download the application")
        case "Document checklist": String(localized: "Documents you'll need")
        case "Apply online": String(localized: "Apply online")
        default: label
        }
    }

    private func section<C: View>(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.se(13, .semibold)).foregroundStyle(SE.ink3).textCase(.uppercase).kerning(0.5).padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    // MARK: Floating Apply bar

    private var applyTitle: String {
        switch listing.hrefKind {
        case "agent_page": String(localized: "Their listings")
        case "flyer": String(localized: "The listing")
        default: String(localized: "Apply")
        }
    }

    private var applyBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                if let rent = rentText {
                    (Text(rent).font(.se(19, .bold)).foregroundStyle(SE.ink)
                     + Text("/mo").font(.se(13, .semibold)).foregroundStyle(SE.ink3))
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                Text(listing.agent).font(.se(13)).foregroundStyle(SE.ink2).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let out = listing.outboundURL {
                Button {
                    var p = Analytics.tileProps(listing, slot: -1); p["href"] = out.absoluteString; p["src"] = "page"
                    Analytics.shared.track("featured_click", p)
                    Analytics.shared.track("outbound", ["kind": "rerental", "agent": listing.agent, "href": out.absoluteString])
                    openURL(out)
                } label: {
                    HStack(spacing: 6) {
                        Text(applyTitle).font(.se(18, .bold))
                        Image(systemName: "arrow.up.right").font(.system(size: 14, weight: .bold))
                    }
                    .foregroundStyle(.white).padding(.horizontal, 22).frame(height: 50)
                    .background(SE.royal, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("rerental-page-apply")
            }
        }
        .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 8)
        .lightGlass(in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .padding(.horizontal, 12).padding(.bottom, 6)
    }
}

/// Chips that wrap onto a second line when they don't fit one.
private struct RerentalChipFlow<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View { ChipFlowLayout(spacing: 7) { content } }
}

private struct ChipFlowLayout: Layout {
    var spacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let z = s.sizeThatFits(.unspecified)
            if x > 0 && x + z.width > width { y += line + spacing; x = 0; line = 0 }
            x += z.width + spacing; line = max(line, z.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: subviews.isEmpty ? 0 : y + line)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for s in subviews {
            let z = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + z.width > bounds.maxX { y += line + spacing; x = bounds.minX; line = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(z))
            x += z.width + spacing; line = max(line, z.height)
        }
    }
}

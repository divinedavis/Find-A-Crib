import SwiftUI

/// A Housing Connect lottery's own page (owner, 2026-11-29: "when I touch a
/// building it should go to a more detailed view like the rerentals have").
/// The re-rental page's layout: the photo set fading into the page, name and
/// place, chips, rent and income tiles, the qualify verdict, who can apply,
/// how the lottery works, the deadline into Calendar, and a floating bar with
/// the rent and Apply on Housing Connect. Everything comes from the lottery
/// feed (housing_connect.json); nothing is fetched here.
struct LotteryDetailView: View {
    let lottery: LotteryFeed.Lottery
    @Environment(AppNav.self) private var nav
    @Environment(\.openURL) private var openURL
    @State private var photo = 0
    @State private var showGallery = false
    private var qualify: Qualify { Qualify.shared }

    static let heroHeight: CGFloat = 340

    private var urls: [URL] {
        let all = lottery.imageURLs
        // The photos still on Housing Connect's server (see GonePhotos).
        return GonePhotos.shared.live(all.isEmpty ? (lottery.image.flatMap(URL.init(string:)).map { [$0] } ?? []) : all)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero.readPull()
                VStack(alignment: .leading, spacing: 0) {
                    heading
                    chips.padding(.top, 12)
                    tiles.padding(.top, 16)
                    if let v = verdict, v != .unknown { verdictCard(v).padding(.top, 10) }
                    if let bands = lottery.bands, !bands.isEmpty {
                        // The re-rental page's picker (owner, 2026-12-01: "Make
                        // this the same as the rerental view").
                        section("Who can apply") {
                            WhoCanApplyCard(rows: bands.map { Qualify.Row(beds: nil, rent: nil, household_size_min: $0.household,
                                                                         household_size_max: $0.household, income_min: $0.income_min, income_max: $0.income_max) },
                                            income: qualify.income, qualifyHousehold: qualify.household, accessibilityID: "lottery-page-who")
                        }
                        .padding(.top, 22)
                    } else if !whoCanApply.isEmpty { whoCanApplySection.padding(.top, 22) }
                    howItWorks.padding(.top, 22)
                    if let c = lottery.closes {
                        AddToCalendarButton(item: CalendarItem(title: String(localized: "Lottery deadline: \(lottery.name)"), day: c,
                                                               notes: String(localized: "Apply on Housing Connect before the deadline."),
                                                               url: lottery.href.flatMap(URL.init(string:))),
                                            label: String(localized: "Add deadline to Calendar"))
                            .foregroundStyle(SE.royalInk).frame(maxWidth: .infinity).padding(.top, 16)
                            .accessibilityIdentifier("lottery-page-calendar")
                    }
                    Text("From NYC Housing Connect. Check the details there before you apply.")
                        .font(.se(13)).foregroundStyle(SE.ink3).padding(.top, 18)
                }
                .padding(.horizontal, 18)
                .padding(.top, -28)
                Color.clear.frame(height: 130)
            }
        }
        .ignoresSafeArea(edges: .top)
        // Pull the page down to save it (owner, 2026-12-01, option 6 of 10).
        .pullToSave(isSaved: SavedListings.shared.isSaved(.lottery, String(lottery.id))) {
            SavedListings.shared.save(.lottery, key: String(lottery.id), title: lottery.name,
                                      subtitle: String(localized: "Housing Connect lottery · \(lottery.borough)"))
        } onUnsave: { SavedListings.shared.unsave(.lottery, key: String(lottery.id)) }
        .background(SE.canvas)
        .overlay(alignment: .bottom) { applyBar }
        // The system bar stays, see-through, so the thumb-drag back works
        // (same as the re-rental page; see SwipeBack.swift).
        .swipeBackEnabled()
        .toolbar {
            // "⋯": Directions in Apple Maps, then Share (owner, 2026-12-03).
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let maps = Directions.url(address: lottery.address ?? lottery.name, borough: lottery.borough,
                                                 lat: lottery.lat, lng: lottery.lng) {
                        Button { openURL(maps); Analytics.shared.track("lottery_directions", ["id": lottery.id]) } label: {
                            Label(String(localized: "Directions"), systemImage: "arrow.triangle.turn.up.right.diamond")
                        }
                        .accessibilityIdentifier("lottery-page-directions")
                    }
                    // Our app link, not Housing Connect's (owner, 2026-12-06).
                    ShareLink(item: DeepLink.shareURL(lottery: lottery.id)) { Label(String(localized: "Share"), systemImage: "square.and.arrow.up") }
                        .accessibilityIdentifier("lottery-page-share")
                } label: { barIcon("ellipsis") }
                .accessibilityLabel(Text("More"))
                .accessibilityIdentifier("lottery-page-more")
            }
        }
        .fullScreenCover(isPresented: $showGallery) {
            PhotoGalleryView(urls: urls, index: $photo) { setGallery(false) }
        }
        .onAppear {
            nav.hideTabBar = true
            Analytics.shared.track("lottery_page_view", ["id": lottery.id, "borough": lottery.borough, "photos": urls.count])
        }
        .onDisappear { nav.settleTabBar() }
        // A container, so the page's id doesn't overwrite its buttons' ids.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lottery-page")
    }

    // MARK: Photo

    private var hero: some View {
        Color.clear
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
                    } else if let lat = lottery.lat, let lng = lottery.lng {
                        BuildingImage(building: Building(bbl: "lot-hc-\(lottery.id)", b: "", a: "", z: nil, lat: lat, lng: lng))
                    }
                }
            }
            .frame(height: Self.heroHeight).frame(maxWidth: .infinity).clipped()
            .overlay(alignment: .top) {
                if #unavailable(iOS 26.0) {
                    LinearGradient(colors: [.white.opacity(0.7), .white.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 120).allowsHitTesting(false)
                }
            }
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
            .accessibilityIdentifier("lottery-page-photos")
            // A photo that turned out not to be there left the set: stay inside it.
            .onChange(of: urls.count) { _, n in photo = min(photo, max(0, n - 1)) }
    }

    private func setGallery(_ on: Bool) {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { showGallery = on }
    }

    @ViewBuilder private func barIcon(_ name: String) -> some View {
        if #available(iOS 26.0, *) {
            Image(systemName: name).foregroundStyle(SE.ink)
        } else {
            Image(systemName: name).font(.system(size: 15, weight: .semibold)).foregroundStyle(SE.ink)
                .frame(width: 36, height: 36).lightGlass(in: Circle()).contentShape(Circle())
        }
    }

    // MARK: Heading, chips, tiles

    private var heading: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text([String(localized: "Housing Connect lottery"), lottery.borough].joined(separator: " · "))
                .font(.se(15, .semibold)).foregroundStyle(SE.ink3)
            Text(lottery.name).font(.se(30, .bold)).foregroundStyle(SE.ink).lineLimit(3).minimumScaleFactor(0.75)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("lottery-page-name")
            let place = [lottery.address, lottery.neighborhood].compactMap { $0 }.filter { !$0.isEmpty }
            if !place.isEmpty {
                Text(place.joined(separator: " · ")).font(.se(14)).foregroundStyle(SE.ink3).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }

    /// "Apply by Fri, Dec 4 · 5 days left", from the feed's yyyy-MM-dd.
    private var deadlineText: String? {
        guard let c = lottery.closes else { return nil }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "America/New_York")
        guard let d = f.date(from: c) else { return String(localized: "Apply by \(c)") }
        let out = DateFormatter(); out.setLocalizedDateFormatFromTemplate("EEEMMMd"); out.timeZone = f.timeZone
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: d).day ?? 0
        let when = String(localized: "Apply by \(out.string(from: d))")
        switch days {
        case ..<0: return when
        case 0: return when + String(localized: " · today")
        case 1: return when + String(localized: " · tomorrow")
        default: return when + String(localized: " · \(days) days left")
        }
    }

    private var bedsText: String? {
        guard let b = lottery.beds, !b.isEmpty else { return nil }
        return b.map { $0.replacingOccurrences(of: "-bed", with: " bed") }.joined(separator: ", ")
    }

    private var householdText: String? {
        switch (lottery.household_min, lottery.household_max) {
        case let (l?, h?) where l == h: return l == 1 ? String(localized: "1 person") : String(localized: "\(l) people")
        case let (l?, h?): return String(localized: "\(l)–\(h) people")
        case let (l?, nil): return String(localized: "\(l)+ people")
        case let (nil, h?): return String(localized: "Up to \(h) people")
        default: return nil
        }
    }

    private var chips: some View {
        LotteryChipFlow {
            if let d = deadlineText { chip(d, icon: "calendar", tint: SE.warnInk, fill: SE.warnWash).accessibilityIdentifier("lottery-page-deadline") }
            if let b = bedsText { chip(b, icon: "bed.double", tint: SE.ink2, fill: Color(.tertiarySystemFill)) }
            if let h = householdText { chip(h, icon: "person.2", tint: SE.ink2, fill: Color(.tertiarySystemFill)) }
            // Always there: the city's own amenity list, or "unknown" (owner, 2026-12-31).
            chip(Laundry.text(lottery.laundry), icon: "washer", tint: SE.ink2, fill: Color(.tertiarySystemFill))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(Laundry.text(lottery.laundry)))
                .accessibilityAddTraits(.isStaticText)
                .accessibilityIdentifier("lottery-page-laundry")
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

    private var rentText: String? {
        let n = { (v: Int) in "$" + v.formatted() }
        guard let lo = lottery.rent_low ?? lottery.rent_high else { return nil }
        if let hi = lottery.rent_high, hi != lo { return "\(n(lo))–\(n(hi))" }
        return n(lo)
    }

    private var earnText: String? {
        let k = { (v: Int) in "$\(Int((Double(v) / 1000).rounded()))k" }
        switch (lottery.income_min, lottery.income_max) {
        case let (l?, h?): return "\(k(l))–\(k(h))"
        case let (l?, nil): return k(l) + "+"
        case let (nil, h?): return String(localized: "Up to \(k(h))")
        default: return nil
        }
    }

    @ViewBuilder private var tiles: some View {
        let rent = rentText, earn = earnText
        if rent != nil || earn != nil {
            HStack(spacing: 10) {
                if let rent { tile(String(localized: "Rent"), rent, unit: String(localized: "/mo")).accessibilityIdentifier("lottery-page-rent") }
                if let earn { tile(String(localized: "Household income"), earn, unit: String(localized: "/yr")).accessibilityIdentifier("lottery-page-income") }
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

    /// Judged against the household's own size when the feed splits the
    /// range by size (owner, 2026-11-29: one person cannot earn the 3-person
    /// limit); else against the lottery's range as Housing Connect states it.
    private var verdict: Qualify.Verdict? {
        if let hh = qualify.household, let bands = lottery.bands, !bands.isEmpty {
            guard let b = bands.first(where: { $0.household == hh }) else { return .unknown }
            return qualify.verdict(incomeMin: b.income_min, incomeMax: b.income_max, householdMin: hh, householdMax: hh)
        }
        return qualify.verdict(incomeMin: lottery.income_min, incomeMax: lottery.income_max,
                               householdMin: lottery.household_min, householdMax: lottery.household_max)
    }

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
        .accessibilityIdentifier("lottery-page-verdict")
    }

    private func verdictReason(_ v: Qualify.Verdict) -> String? {
        guard let inc = qualify.income else { return nil }
        let n = "$" + inc.formatted()
        if let hh = qualify.household, lottery.bands?.isEmpty == false {
            let who = hh == 1 ? String(localized: "1-person") : String(localized: "\(hh)-person")
            switch v {
            case .yes: return String(localized: "\(n) is inside the \(who) limit")
            case .high: return String(localized: "\(n) is above the \(who) limit")
            case .low: return String(localized: "\(n) is below the minimum")
            case .unknown: return nil
            }
        }
        switch v {
        case .yes: return String(localized: "\(n) is inside this lottery's income range")
        case .high: return String(localized: "\(n) is above this lottery's income range")
        case .low: return String(localized: "\(n) is below this lottery's income range")
        case .unknown: return nil
        }
    }

    // MARK: Who can apply, how it works

    /// One line per household size when the feed has bands (the re-rental
    /// page's breakdown, owner 2026-11-29: "I like when it's broken out like
    /// this"); else one line for the range as Housing Connect states it.
    private var whoCanApply: [(who: String, income: String)] {
        let n = { (v: Int) in "$" + v.formatted() }
        let range = { (lo: Int?, hi: Int?) -> String? in
            switch (lo, hi) {
            case let (l?, h?): "\(n(l)) – \(n(h))"
            case let (l?, nil): String(localized: "from \(n(l))")
            case let (nil, h?): String(localized: "up to \(n(h))")
            default: nil
            }
        }
        if let bands = lottery.bands, !bands.isEmpty {
            return bands.compactMap { b in
                range(b.income_min, b.income_max).map { (b.household == 1 ? String(localized: "1 person") : String(localized: "\(b.household) people"), $0) }
            }
        }
        guard let who = householdText, let income = range(lottery.income_min, lottery.income_max) else { return [] }
        return [(who, income)]
    }

    private var whoCanApplySection: some View {
        section("Who can apply") {
            VStack(spacing: 0) {
                ForEach(Array(whoCanApply.enumerated()), id: \.offset) { i, b in
                    if i > 0 { Divider() }
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: b.who).font(.se(16)).foregroundStyle(SE.ink)
                        Spacer(minLength: 8)
                        Text(verbatim: b.income).font(.se(16, .semibold)).foregroundStyle(SE.ink).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .padding(.vertical, 12)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 16)
            .background(SE.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .accessibilityIdentifier("lottery-page-who")
        }
    }

    private var howItWorks: some View {
        section("How the lottery works") {
            Text("Apply on NYC Housing Connect by the deadline, one application per household. Applications are put in a random order, and the building's marketing agent contacts households in that order to check their income and household size.")
                .font(.se(16)).foregroundStyle(SE.ink).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(SE.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .accessibilityIdentifier("lottery-page-how")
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

    private var applyBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                if let rent = rentText {
                    (Text(rent).font(.se(19, .bold)).foregroundStyle(SE.ink)
                     + Text("/mo").font(.se(13, .semibold)).foregroundStyle(SE.ink3))
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                Text("NYC Housing Connect").font(.se(13)).foregroundStyle(SE.ink2).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let href = lottery.href, let url = URL(string: href), ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                Button {
                    Analytics.shared.track("outbound", ["kind": "housing_connect", "href": href, "from": "lottery_page"])
                    // A saved lottery's steps go on the Lock Screen while
                    // they are on Housing Connect (LiveActivities.applying).
                    LiveActivities.shared.applying(lottery)
                    openURL(url)
                } label: {
                    HStack(spacing: 6) {
                        Text("Apply").font(.se(18, .bold))
                        Image(systemName: "arrow.up.right").font(.system(size: 14, weight: .bold))
                    }
                    .foregroundStyle(.white).padding(.horizontal, 22).frame(height: 50)
                    .background(SE.royal, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("lottery-page-apply")
            }
        }
        .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 8)
        .lightGlass(in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .padding(.horizontal, 12).padding(.bottom, 6)
    }
}

/// Chips that wrap onto a second line when they don't fit one.
private struct LotteryChipFlow<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { LotteryFlowLayout(spacing: 8) { content } }
}

private struct LotteryFlowLayout: Layout {
    var spacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing; row = max(row, size.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing; row = max(row, size.height)
        }
    }
}

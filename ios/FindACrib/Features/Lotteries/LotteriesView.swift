import SwiftUI

/// The Lotteries tab: Housing Connect lotteries, soonest deadline first, and
/// the HPD marketing agents' re-rentals — for EVERYONE (owner, 2026-09-30;
/// it used to be a sign-up wall). A subscriber sees their alert boroughs,
/// everyone else all five, with a banner to turn on alerts (an account, no
/// Plus — alerts left Plus on 2026-10-01).
/// The NJ pane (owner, 2026-09-24) lists the New Jersey towns holding
/// affordable-housing drawings, from Affordable Homes New Jersey (CGP&H).
/// See LotteryFeed.
struct LotteriesView: View {
    @Environment(\.openURL) private var openURL
    @Environment(AppNav.self) private var nav
    @Environment(DataStore.self) private var store
    @Environment(AuthService.self) private var auth
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// iPad (owner, 2026-09-22): two columns of lottery and re-rental cards.
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: sizeClass == .regular ? 2 : 1)
    }
    /// One sheet, three uses. Separate .sheet modifiers stacked on one view
    /// left only the last (sign-in) working: Edit boroughs and Filter did
    /// nothing when tapped (found 2026-10-17 by the Filter UI test).
    enum Sheet: Identifiable { case alerts, beds, signIn; var id: Self { self } }
    @State private var sheet: Sheet?
    /// The sheet that just closed, for what happens after (onDismiss gets no argument).
    @State private var lastSheet: Sheet?
    /// The real-time-alerts offer, hidden for good once dismissed (2026-10-06).
    @AppStorage("fac.rtDismissed") private var rtDismissed = false
    @AppStorage(PlusBanner.dismissedKey) private var plusBannerDismissedAt: Double = 0
    @AppStorage(AlertsBanner.dismissedKey) private var alertsBannerDismissedAt: Double = 0
    @State private var showBannerPlus = false
    init() {
        // UI tests start from a clean slate for the real-time offer.
        if CommandLine.arguments.contains("--reset-rt-dismissed") { UserDefaults.standard.removeObject(forKey: "fac.rtDismissed") }
    }
    @State private var showRealtimePlus = false
    enum Pane: Hashable { case lotteries, rerentals, vouchers }
    @State private var pane: Pane = .lotteries
    /// The title + pane tabs' measured height: the list's top margin and
    /// how far they slide away (CollapsingHeader).
    @State private var headerHeight: CGFloat = 120
    /// Bedrooms they need, kept across launches: "0,1" = studio or 1-bed.
    /// Empty = any size.
    @AppStorage("lotteries.beds") private var bedsRaw = ""
    private var beds: Set<Int> { Set(bedsRaw.split(separator: ",").compactMap { Int($0) }) }
    private var bedLotteries: [LotteryFeed.Lottery] { feed.mine.filter { LotteryFeed.bedsMatch($0.beds, want: beds) } }
    /// Washer and dryer wanted (owner, 2027-01-01), kept across launches like
    /// Beds. It narrows the lottery and re-rental lists only: voucher listings
    /// carry no laundry answer, and alerts are not filtered by it.
    @AppStorage(Laundry.wantKey) private var laundryRaw = ""
    private var laundryWant: Set<Laundry.Want> { Laundry.wants(laundryRaw) }
    private var laundryLotteries: [LotteryFeed.Lottery] { bedLotteries.filter { Laundry.matches($0.laundry, want: laundryWant) } }
    private func lotteryOut(_ l: LotteryFeed.Lottery) -> Bool {
        guard let v = Qualify.shared.verdict(incomeMin: l.income_min, incomeMax: l.income_max,
                                             householdMin: l.household_min, householdMax: l.household_max) else { return false }
        return v == .high || v == .low
    }
    /// Outside the income range on file: left out, with no "show them" row
    /// since 2026-10-17 (owner); the count line still says "5 of 8 open".
    private var lotteries: [LotteryFeed.Lottery] { laundryLotteries.filter { !lotteryOut($0) } }
    private var feed: LotteryFeed { LotteryFeed.shared }

    var body: some View {
        // Outside New York: the place's own openings, no sign-up (2026-09-24).
        if !store.city.isNYC { OpeningsView() } else {
            nycBody.userActivity(ActivityType.lotteries) { a in
                a.title = String(localized: "NYC housing lotteries")
                a.webpageURL = DeepLink.lotteries.webURL
                a.isEligibleForHandoff = true
            }
        }
    }

    private var nycBody: some View {
        Group {
            // Wait for the subscription answer so a subscriber never sees all
            // five boroughs flash before their own.
            if feed.checked { list } else { checking }
        }
        .task { await Qualify.shared.loadUnits() }
        .task { if VoucherFeed.shared.all.isEmpty { await VoucherFeed.shared.load() } }
        .sheet(item: $sheet, onDismiss: {
            switch lastSheet {
            case .alerts: Task { await feed.refresh() }
            // Signed out: sign in first, then straight on to the alerts sheet —
            // unless the account they signed into already has alerts.
            case .signIn:
                guard auth.isSignedIn else { return }
                Task { await feed.refresh(); if !feed.subscribed { sheet = .alerts } }
            default: break
            }
        }) { which in
            switch which {
            case .alerts: AlertsSheet(showsBeds: true).onAppear { lastSheet = .alerts }
            case .beds: LotteryBedsSheet().presentationDetents([.height(610)]).onAppear { lastSheet = .beds }
            // Apple and Google first, no keyboard until they pick email (owner, 2026-09-19).
            case .signIn: EmailSignInView(offersSocialSignIn: true, forAlerts: true).onAppear { lastSheet = .signIn }
            }
        }
        // No sheet opens by itself (owner, 2026-09-19): the tab shows the
        // sign-up screen, and only its button opens the sign-up.
    }

    private func promptSignup() {
        Analytics.shared.track("lotteries_signup_prompt", ["signed_in": auth.isSignedIn])
        sheet = auth.isSignedIn ? .alerts : .signIn
    }

    private var checking: some View {
        VStack(spacing: 0) {
            NavyHeader {
                Text("Lotteries").font(.se(36, .bold)).foregroundStyle(SE.ink)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 12)
            }
            ProgressView().tint(SE.royalInk).frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("lotteries-checking")
        }
        .background(SE.canvas)
        .task {
            // Retried until the answer is in (the session restore finishing
            // after this tab opened, or a dropped connection), backing off
            // 1, 2, 4… 30 s: /api/alerts/prefs allows 60 reads an hour.
            var wait = 1.0
            while !feed.checked, !Task.isCancelled {
                await feed.refresh()
                if feed.checked { break }
                try? await Task.sleep(for: .seconds(wait))
                wait = min(wait * 2, 30)
            }
        }
    }

    /// Not subscribed: a banner above the list instead of a wall; it only has
    /// to say what alerts are. (The "what you qualify for" row is gone, owner
    /// 2026-10-08: income + household are set under Edit boroughs.)
    @ViewBuilder private var alertsBanner: some View {
        if feed.statusUnknown {
            // Couldn't tell (429, offline): no box beats a wrong one.
            EmptyView()
        } else if feed.subscribed && auth.hasPlus {
            // A paying member with alerts on: nothing here (owner, 2026-10-13).
            // Edit boroughs is in the header; Turn off lives in Profile.
            EmptyView()
        } else if feed.subscribed && !auth.hasPlus && !rtDismissed {
            // Subscribed without Plus: alerts come at 8 AM — offer real-time.
            RealtimeUpsell(source: "lotteries", onDismiss: { rtDismissed = true }) { showRealtimePlus = true }
                .padding(.horizontal, 16)
                .sheet(isPresented: $showRealtimePlus) { PaywallView(source: "realtime") }
        } else {
            // Signed out: the alerts banner (owner, 2026-11-29), only once we
            // know alerts are off (2026-12-01: no cold-start flash). Signed in
            // without Plus: Plus in its place, hidden a week by its ✕
            // (2026-12-03). Subscribers without Plus keep the offer above.
            switch PlusBanner.pick(signedIn: auth.isSignedIn, plusKnown: auth.plusKnown, hasPlus: auth.hasPlus,
                                   offersAlerts: feed.offersAlertsSignup, dismissedAt: plusBannerDismissedAt, alertsDismissedAt: alertsBannerDismissedAt) {
            case .alerts:
                AlertsBanner(buttonID: "lotteries-signup", dismissID: "lotteries-signup-dismiss") { promptSignup() }
                    .padding(.horizontal, 16)
                    .accessibilityElement(children: .contain).accessibilityIdentifier("lotteries-alerts-banner")
            case .plus:
                PlusBanner(buttonID: "lotteries-plus", dismissID: "lotteries-plus-dismiss") { showBannerPlus = true }
                    .padding(.horizontal, 16)
                    .sheet(isPresented: $showBannerPlus) { PaywallView(source: "plus_banner") }
            case .none:
                EmptyView()
            }
        }
    }

    /// Filter (owner, 2026-10-17: Beds moved off the tab, "Edit boroughs"
    /// renamed): a subscriber gets the alerts sheet with Beds on top, everyone
    /// else just Beds, no sign-in needed to narrow the list.
    private var filterButton: some View {
        // Counts what is set: bed sizes, washer/dryer choices, and boroughs picked here by someone without alerts.
        let set = beds.count + laundryWant.count + (feed.subscribed ? 0 : feed.pickedBoroughs.count)
        return Button(set == 0 ? String(localized: "Filter") : String(localized: "Filter (\(set))")) {
            Analytics.shared.track("lotteries_filter", ["subscribed": feed.subscribed])
            sheet = feed.subscribed ? .alerts : .beds
        }
        .font(.se(16, .bold)).foregroundStyle(SE.royalInk)
        .frame(minHeight: 44).contentShape(Rectangle())
        .buttonStyle(.plain)
    }

    nonisolated static let paneOrder: [Pane] = [.lotteries, .rerentals, .vouchers]

    /// What the Map button shows: the pane on screen, as filtered here.
    private var mapItems: [ListingRef] {
        switch pane {
        case .lotteries: lotteries.map(ListingRef.lottery)
        case .rerentals: rerentals.map(ListingRef.rerental)
        case .vouchers: vouchers.map(ListingRef.voucher)
        }
    }
    private var mapTitle: String {
        switch pane {
        case .lotteries: String(localized: "Housing Connect lotteries")
        case .rerentals: String(localized: "Re-rentals")
        case .vouchers: String(localized: "Voucher listings")
        }
    }

    @State private var refreshLotteries = PullRefreshState()
    @State private var refreshRerentals = PullRefreshState()
    @State private var refreshVouchers = PullRefreshState()
    private func refreshState(_ p: Pane) -> PullRefreshState {
        switch p {
        case .lotteries: refreshLotteries
        case .rerentals: refreshRerentals
        case .vouchers: refreshVouchers
        }
    }
    private func refreshWords(_ p: Pane) -> (prompt: String, checking: String) {
        switch p {
        case .lotteries: (String(localized: "Pull to check for new lotteries"), String(localized: "Checking Housing Connect…"))
        case .rerentals: (String(localized: "Pull to check for new re-rentals"), String(localized: "Checking the agents' re-rentals…"))
        case .vouchers: (String(localized: "Pull to check for new voucher listings"), String(localized: "Checking voucher listings…"))
        }
    }

    /// A pull re-reads the pane on screen and says what it found. Re-rentals
    /// re-read featured.json too (before 2026-12-06 a pull here only reloaded
    /// lotteries and vouchers).
    private func refreshPane(_ p: Pane) async -> PullRefreshOutcome {
        Analytics.shared.track("lotteries_refresh", ["pane": "\(p)"])
        switch p {
        case .lotteries:
            let before = Set(feed.all.map(\.id))
            await feed.refresh()
            guard feed.lastLoadOK else { return .unreachable }
            return .found(before: before, after: lotteries.map(\.id), one: String(localized: "1 new lottery"),
                          many: { String(localized: "\($0) new lotteries") }, current: String(localized: "Up to date · \(lotteries.count) open"))
        case .rerentals:
            let before = Set(store.featured.listings.map(\.href))
            guard await Self.reaches("https://findacrib.com/featured.json") else { return .unreachable }
            await store.refresh()
            return .found(before: before, after: rerentals.map(\.href), one: String(localized: "1 new re-rental"),
                          many: { String(localized: "\($0) new re-rentals") }, current: String(localized: "Up to date · \(rerentals.count) available"))
        case .vouchers:
            let before = Set(VoucherFeed.shared.all.map(\.id))
            await VoucherFeed.shared.load()
            guard VoucherFeed.shared.lastLoadOK else { return .unreachable }
            return .found(before: before, after: vouchers.map(\.id), one: String(localized: "1 new voucher listing"),
                          many: { String(localized: "\($0) new voucher listings") }, current: String(localized: "Up to date · \(vouchers.count) listings"))
        }
    }

    /// Whether the server answers: the store's refresh can't say a fetch failed.
    nonisolated private static func reaches(_ url: String) async -> Bool {
        if CommandLine.arguments.contains("--lotteries-demo") { return true }
        var req = URLRequest(url: URL(string: url)!, timeoutInterval: 8)
        req.httpMethod = "HEAD"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
        return (resp as? HTTPURLResponse).map { (200..<400).contains($0.statusCode) } ?? false
    }

    /// One pane's list, its own scroll view under the shared header.
    private func paneScroll(_ p: Pane) -> some View {
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                PullRefreshRow(state: refreshState(p), prompt: refreshWords(p).prompt, checking: refreshWords(p).checking)
                if p != .vouchers { alertsBanner }
                switch p {
                case .vouchers: voucherList
                case .rerentals: rerentalList
                case .lotteries: lotteryList
                }
                Color.clear.frame(height: 120)
            }
            .padding(.top, 4)   // + the refresh row's 12 pt of spacing = the old 16
            .id("pane-top")
        }
        // The Lotteries tab button, tapped while this pane is on screen:
        // back to the top (owner, 2026-12-06).
        .onChange(of: nav.retap[.lotteries]) { _, _ in
            guard p == pane else { return }
            Analytics.shared.track("lotteries_retap_top", ["pane": "\(p)"])
            withAnimation(.snappy(duration: 0.3)) { proxy.scrollTo("pane-top", anchor: .top) }
        }
        .contentMargins(.top, headerHeight, for: .scrollContent)
        .contentMargins(.top, headerHeight, for: .scrollIndicators)
        // The status pill in place of the spinner (owner, 2026-12-06).
        .pullRefresh(refreshState(p)) { await refreshPane(p) }
        }
        .hidesChromeOnScroll(height: headerHeight)
        .background(SE.canvas)
    }

    @ViewBuilder private var lotteryList: some View {
        HStack {
            Text(countLine).font(.se(17, .bold)).foregroundStyle(SE.ink)
            Spacer()
            filterButton.accessibilityIdentifier("lotteries-edit")
        }
        .padding(.horizontal, 16)
        if feed.loadFailed {
            message(String(localized: "Couldn't load lotteries"), String(localized: "Check your connection and pull down to try again."))
        } else if feed.mine.isEmpty && !feed.loading {
            message(String(localized: "Nothing open right now"),
                    String(localized: "No Housing Connect lotteries are open in \(boroughNames) right now.") + (feed.subscribed ? String(localized: " We'll alert you when one opens.") : ""))
        } else if laundryLotteries.isEmpty && !bedLotteries.isEmpty && !feed.loading {
            laundryEmpty(bedLotteries.count)
        } else if lotteries.isEmpty && !laundryLotteries.isEmpty && !feed.loading {
            message(String(localized: "None in your income range"),
                    (beds.isEmpty ? String(localized: "\(laundryLotteries.count) open, all outside the income range you entered. Change it under Filter.")
                                  : String(localized: "\(laundryLotteries.count) open with \(bedsWords), all outside the income range you entered. Change it under Filter.")))
        } else if lotteries.isEmpty && !feed.loading {
            message(String(localized: "None with \(bedsWords)"),
                    String(localized: "\(feed.mine.count) open in \(boroughNames), none with \(bedsWords). Change Beds above to see them."))
        }
        LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
            ForEach(lotteries) { card($0) }
        }
        .padding(.horizontal, 14)   // inset rounded cards (2026-12-05)
        Text("From NYC Housing Connect, updated every 10 minutes. Eligibility also depends on household size — check each listing.")
            .font(.se(14)).foregroundStyle(SE.ink3).padding(.horizontal, 16).padding(.top, 4)
    }

    private var list: some View {
        // The title and the pane tabs ride over the list and slide up under
        // the status bar with the finger as it scrolls down (owner,
        // 2026-11-03/04); the list starts below them.
        ZStack(alignment: .top) {
            // One page per pane: swipe left or right between them (owner,
            // 2026-12-06: "I should be able to swipe left or right to get to
            // the other tabs"). Each pane keeps its own scroll position; a
            // card's photos still page on their own (the inner pager wins).
            TabView(selection: $pane) {
                ForEach(Self.paneOrder, id: \.self) { p in
                    paneScroll(p).tag(p)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .background(SE.canvas)
            // The pane's own listings on a map (owner, 2026-12-06), just
            // above the tab bar like Search's Map button.
            .overlay(alignment: .bottom) {
                if !mapItems.isEmpty {
                    FloatingPill(title: String(localized: "Map"), icon: "map.fill") {
                        Analytics.shared.track("lotteries_map_open", ["pane": "\(pane)", "pins": mapItems.count])
                        nav.push(.listingsMap(mapTitle, mapItems))
                    }
                    .modifier(TabBarClearance())
                }
            }
            CollapsingHeader(height: $headerHeight) {
                VStack(spacing: 0) {
                    NavyHeader {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Lotteries").font(.se(36, .bold)).foregroundStyle(SE.ink)
                            Text(boroughLine).font(.se(16)).foregroundStyle(SE.ink2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 12)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        // "HC" = Housing Connect (owner, 2026-12-06; was "NYC"); the
                        // header already says Lotteries. The names stand alone (owner,
                        // 2026-12-11: "Remove the number beside the section headers"):
                        // each pane's own first line says how many it holds.
                        SEUnderlineTabs(options: [(Pane.lotteries, String(localized: "HC")), (.rerentals, String(localized: "Re-rentals")),
                                                  (.vouchers, String(localized: "Vouchers"))], selection: $pane)
                            .padding(.bottom, 10)
                    }
                    .padding(.horizontal, 16).padding(.top, 8).background(SE.canvas)
                }
            }
        }
        .background(SE.canvas)
        .task { Analytics.shared.track("lotteries_view", ["open": feed.mine.count]) }
    }

    /// Re-rentals in their boroughs, from the same featured.json the search
    /// feed's tiles use (refreshed with the rest of the app's data).
    private var inBoroughs: [FeaturedListing] {
        let codes = Set(feed.viewBoroughs)
        return store.featured.listings.filter { $0.boroughCode.map(codes.contains) ?? false }
    }

    /// Sizes come from the feed and from each listing's own unit table (the
    /// flyer reader). With Beds set, a listing shows only if one of its
    /// sizes matches; one that states no size waits behind a button.
    private var bedRerentals: [FeaturedListing] {
        guard !beds.isEmpty else { return inBoroughs }
        return inBoroughs.filter {
            let have = Qualify.shared.bedrooms($0)
            // One that states no size is left out (owner, 2026-10-04: 1 bed
            // means only 1-beds); its "show them" row went 2026-10-17.
            return !have.isEmpty && !have.isDisjoint(with: beds)
        }
    }
    /// The washer and dryer answer is on each listing's own unit table.
    private var laundryRerentals: [FeaturedListing] {
        guard !laundryWant.isEmpty else { return bedRerentals }
        return bedRerentals.filter { Laundry.matches(Qualify.shared.units[$0.href]?.laundry, want: laundryWant) }
    }
    private var rerentals: [FeaturedListing] {
        laundryRerentals.filter { !Qualify.shared.outOfRange($0) }
    }

    /// The Washer/dryer filter left nothing: say how many it hid and where to change it.
    private func laundryEmpty(_ hidden: Int) -> some View {
        message(String(localized: "None match Washer/dryer"),
                String(localized: "\(hidden) here, none with the washer/dryer you picked. Change Washer/dryer under Filter."),
                id: "laundry-filter-empty")
    }

    /// "a 1-bed", "a studio or 1-bed", "3+ beds" — for the empty message.
    private var bedsWords: String {
        let names = beds.sorted().map { $0 == 0 ? String(localized: "studio") : $0 == 4 ? String(localized: "4+ bed") : "\($0)-bed" }
        return names.isEmpty ? String(localized: "any size") : "a " + ListFormatter.localizedString(byJoining: names).replacingOccurrences(of: " and ", with: " or ")
    }

    @ViewBuilder private var rerentalList: some View {
        HStack {
            Text("\(rerentals.count) available").font(.se(17, .bold)).foregroundStyle(SE.ink)
            Spacer()
            filterButton.accessibilityIdentifier("rerentals-filter")
        }
        .padding(.horizontal, 16)
        if laundryRerentals.isEmpty && !bedRerentals.isEmpty {
            laundryEmpty(bedRerentals.count)
        } else if rerentals.isEmpty && !laundryRerentals.isEmpty {
            message(String(localized: "None in your income range"), String(localized: "\(laundryRerentals.count) re-rentals here, all outside the income range you entered. Change it under Filter."))
        } else if rerentals.isEmpty && !beds.isEmpty {
            message(String(localized: "None with \(bedsWords)"), String(localized: "No re-rental in \(boroughNames) lists \(bedsWords) today. Change Beds above to see them."))
        } else if rerentals.isEmpty {
            message(String(localized: "No re-rentals right now"),
                    String(localized: "No HPD marketing agent is advertising a re-rental in \(boroughNames) today.") + (feed.subscribed ? String(localized: " We'll alert you when one is posted.") : ""))
        }
        // slot -1 marks this tab in the re-rental funnel, apart from the
        // search feed's slots 0, 1, 2…
        LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
            ForEach(rerentals) { RerentalCard(listing: $0, slot: -1, photoLabels: false, lotteryStyle: true) }
        }
        .padding(.horizontal, 14)   // inset rounded cards (2026-12-05)
        Text("Income-restricted apartments that HPD-approved marketing agents are re-renting, from their own websites. Apply through the agent. Bedroom sizes come from each listing's own unit table.")
            .font(.se(14)).foregroundStyle(SE.ink3).padding(.horizontal, 16).padding(.top, 4)
    }

    // MARK: - Vouchers (replaced New Jersey, owner 2026-12-03)

    private var vouchers: [VoucherFeed.Listing] {
        VoucherFeed.filter(VoucherFeed.shared.all, boroughs: feed.viewBoroughs, beds: Set(beds))
    }

    @ViewBuilder private var voucherList: some View {
        let v = VoucherFeed.shared
        HStack {
            Text(v.loading && v.all.isEmpty ? String(localized: "Loading…") : String(localized: "\(vouchers.count) taking vouchers in \(boroughNames)"))
                .font(.se(17, .bold)).foregroundStyle(SE.ink)
                .accessibilityIdentifier("vouchers-count")
            Spacer()
            filterButton
        }
        .padding(.horizontal, 16)
        if v.failed {
            message(String(localized: "Couldn't load voucher listings"), String(localized: "Check your connection and pull down to try again."))
        } else if vouchers.isEmpty && !v.loading {
            message(String(localized: "None right now"),
                    beds.isEmpty ? String(localized: "No voucher listings in \(boroughNames) today. Pull down to check again.")
                                 : String(localized: "None with \(bedsWords) in \(boroughNames). Change Beds under Filter."))
        }
        LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
            ForEach(vouchers.prefix(200)) { voucherCard($0) }
        }
        .padding(.horizontal, 14)   // inset rounded cards (2026-12-05)
        Text("Listings whose landlords accept Section 8 vouchers, from AffordableHousing.com (where HPD and NYCHA send voucher landlords), checked every morning. Confirm rent and availability with the landlord.")
            .font(.se(14)).foregroundStyle(SE.ink3).padding(.horizontal, 16).padding(.top, 4)
    }

    private func openVoucher(_ l: VoucherFeed.Listing) {
        Analytics.shared.track("voucher_card_open", ["borough": l.borough, "photos": l.photoURLs.count])
        nav.push(.voucher(l))
    }

    /// A Section 8 listing in the shared card (owner, 2026-12-05): opens its
    /// page from the photo or the address, like a re-rental (2026-12-04).
    private func voucherCard(_ l: VoucherFeed.Listing) -> some View {
        let saves = SavedListings.shared
        let saved = saves.isSaved(.voucher, l.id)
        let size = [l.room == true ? String(localized: "Room") : CardText.beds(l.sizes)].compactMap { $0 }
        let place = [l.unit.map { String(localized: "Apt \($0)") }, Borough.name(l.borough), "AffordableHousing.com"].compactMap { $0 }
        return ListingCard(
            kind: (icon: "checkmark.seal.fill", text: String(localized: "Accepts Section 8")),
            saved: saved,
            onToggleSave: {
                if saved { saves.unsave(.voucher, key: l.id) }
                else { saves.save(.voucher, key: l.id, title: l.address,
                                  subtitle: [String(localized: "Accepts Section 8"), l.rentText + String(localized: "/mo")].joined(separator: " · ")) }
            },
            title: l.address, subtitle: place.joined(separator: " · "), titleID: "voucher-card-open", onOpen: { openVoucher(l) },
            tiles: [CardTile(label: String(localized: "Rent"), value: CardText.rent(l.rent_low, l.rent_high) ?? l.rentText),
                    CardTile(label: String(localized: "Size"), value: size.first ?? CardText.notListed()),
                    CardTile(label: String(localized: "Voucher"), value: String(localized: "Accepted ✓"), tone: .good)],
            status: l.stabilized == true
                ? CardStatus(icon: "building.2.fill", text: String(localized: "Rent-stabilized building"), tone: .info)
                : CardStatus(icon: "clock", text: String(localized: "Checked this morning")),
            primaryTitle: URL(string: l.url) == nil ? nil : String(localized: "View the listing"),
            onPrimary: {
                guard let url = URL(string: l.url) else { return }
                Analytics.shared.track("outbound", ["kind": "voucher_listing", "href": l.url, "borough": l.borough, "from": "lotteries_tab"])
                openURL(url)
            },
            photo: {
                LotteryPhoto(key: "v-\(l.id)", url: l.photoURL, lat: l.lat, lng: l.lng, urls: l.photoURLs)
                    .onTapGesture { openVoucher(l) }
                    .accessibilityIdentifier("voucher-card-photo")
            },
            trailing: {
                // The app link alone: no message text (owner, 2026-12-06).
                CardShareButton(url: DeepLink.shareURL(voucher: l.id))
            })
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("voucher-card")
    }

    private var boroughNames: String {
        let n = feed.viewBoroughs.map { Borough.name($0) }
        if n.count == Borough.all.count { return String(localized: "all five boroughs") }
        return ListFormatter.localizedString(byJoining: n)
    }
    private var boroughLine: String { feed.viewBoroughs.count == Borough.all.count ? String(localized: "All five boroughs") : feed.viewBoroughs.map { Borough.name($0) }.joined(separator: " · ") }
    private var countLine: String {
        if feed.loading && feed.all.isEmpty { return String(localized: "Loading…") }
        return lotteries.count == feed.mine.count ? String(localized: "\(feed.mine.count) open") : String(localized: "\(lotteries.count) of \(feed.mine.count) open")
    }

    private func openPage(_ l: LotteryFeed.Lottery) {
        Analytics.shared.track("lottery_card_open", ["id": l.id, "borough": l.borough])
        nav.push(.lottery(l))
    }

    /// A Housing Connect lottery in the shared card (owner, 2026-12-05).
    private func card(_ l: LotteryFeed.Lottery) -> some View {
        let saves = SavedListings.shared, key = String(l.id)
        let saved = saves.isSaved(.lottery, key)
        let sizes = Set((l.beds ?? []).compactMap { LotteryFeed.bedCount($0) })
        let verdict = Qualify.shared.verdict(incomeMin: l.income_min, incomeMax: l.income_max,
                                             householdMin: l.household_min, householdMax: l.household_max)
        var income = CardText.incomeTile(verdict, range: CardText.income(l.income_min, l.income_max))
        if verdict == nil && LotteryFeed.incomeFits(feed.income, l) {
            income = CardTile(label: String(localized: "Income"), value: String(localized: "You fit ✓"), tone: .good)
        }
        let people: String? = {
            guard let lo = l.household_min else { return nil }
            let hi = l.household_max ?? lo
            return hi > lo ? String(localized: "\(lo)–\(hi) people") : (lo == 1 ? String(localized: "1 person") : String(localized: "\(lo) people"))
        }()
        let place = [[l.neighborhood, l.borough].compactMap { $0 }.joined(separator: ", "), people].compactMap { $0 }.filter { !$0.isEmpty }
        return ListingCard(
            kind: (icon: "ticket.fill", text: String(localized: "Housing Connect lottery")),
            saved: saved,
            onToggleSave: {
                if saved { saves.unsave(.lottery, key: key) }
                else { saves.save(.lottery, key: key, title: l.name, subtitle: String(localized: "Housing Connect lottery · \(l.borough)")) }
            },
            title: l.name, subtitle: place.joined(separator: " · "), titleID: "lottery-card-open", onOpen: { openPage(l) },
            tiles: [CardTile(label: String(localized: "Rent"), value: CardText.rent(l.rent_low, l.rent_high) ?? CardText.notListed()),
                    CardTile(label: String(localized: "Size"), value: CardText.beds(sizes) ?? CardText.notListed()),
                    income],
            status: deadline(l),
            note: Laundry.line(l.laundry),
            primaryTitle: l.href.flatMap(URL.init(string:)) == nil ? nil : String(localized: "Apply on Housing Connect"),
            onPrimary: {
                guard let href = l.href, let url = URL(string: href) else { return }
                Analytics.shared.track("outbound", ["kind": "housing_connect", "href": href, "from": "lotteries_tab"])
                openURL(url)
            },
            photo: {
                LotteryPhoto(key: "hc-\(l.id)", url: l.image.flatMap(URL.init(string:)), lat: l.lat, lng: l.lng, urls: l.imageURLs)
                    .onTapGesture { openPage(l) }
            },
            trailing: {
                if let c = l.closes {
                    AddToCalendarButton(item: CalendarItem(title: String(localized: "Lottery deadline: \(l.name)"), day: c,
                                                           notes: String(localized: "Apply on Housing Connect before the deadline."), url: l.href.flatMap(URL.init(string:))),
                                        label: String(localized: "Add deadline to Calendar"), round: true)
                        .accessibilityIdentifier("lottery-calendar")
                }
                CardShareButton(url: DeepLink.shareURL(lottery: l.id))
            })
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lottery-card")
    }

    /// "Apply by Tue, Dec 8 · 3 days left", amber in the last three days.
    private func deadline(_ l: LotteryFeed.Lottery) -> CardStatus? {
        guard let c = l.closes else { return nil }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "America/New_York")
        let out = DateFormatter(); out.setLocalizedDateFormatFromTemplate("EEEMMMd"); out.timeZone = f.timeZone
        let when = f.date(from: c).map { out.string(from: $0) } ?? c
        let d = LotteryFeed.daysLeft(c)
        let left: String? = switch d {
        case 0?: String(localized: "today")
        case 1?: String(localized: "tomorrow")
        case let n? where n > 1: String(localized: "\(n) days left")
        default: nil
        }
        return CardStatus(icon: "calendar", text: [String(localized: "Apply by \(when)"), left].compactMap { $0 }.joined(separator: " · "),
                          tone: urgent(l) ? .warn : .plain)
    }

    private func message(_ title: String, _ body: String, id: String = "lotteries-empty") -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.se(19, .bold)).foregroundStyle(SE.ink)
            Text(body).font(.se(16)).foregroundStyle(SE.ink2)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(SE.surface)
        .accessibilityIdentifier(id)
    }

    private func urgent(_ l: LotteryFeed.Lottery) -> Bool { (LotteryFeed.daysLeft(l.closes) ?? 99) <= 3 }

}


/// Bedrooms wanted in the Lotteries tab, kept across launches ("0,1" =
/// studio or 1-bed; empty = any size). Lives in the Filter sheet since
/// 2026-10-17 (owner: off the tab, into "Edit boroughs", renamed Filter).
/// A subscriber's alerts follow the same choice since 2026-11-24 (AlertBeds):
/// it is saved to their subscription the moment it changes.
struct LotteryBedsPicker: View {
    @AppStorage(AlertBeds.key) private var bedsRaw = ""
    private var binding: Binding<Set<Int>> {
        Binding(get: { Set(AlertBeds.parse(bedsRaw)) }, set: { new in
            bedsRaw = AlertBeds.raw(Array(new))
            Analytics.shared.track("lotteries_beds", ["beds": bedsRaw.isEmpty ? "any" : bedsRaw])
            LotteryFeed.shared.bedsChanged(AlertBeds.parse(bedsRaw))
        })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Beds").font(.se(15, .bold)).foregroundStyle(SE.ink2).textCase(.uppercase)
            // fixedSize: the strip's divider lines are flexible and would
            // otherwise stretch it to fill the sheet.
            SESegmentRow(options: [(0, String(localized: "Studio")), (1, "1"), (2, "2"), (3, "3"), (4, "4+")], selection: binding)
                .fixedSize(horizontal: false, vertical: true)
            Text("Lotteries and re-rentals with any of these sizes, in the list and in your alerts. Leave all off for every size.")
                .font(.se(14)).foregroundStyle(SE.ink3)
        }
    }
}

/// Washer and dryer wanted in the Lotteries tab (owner, 2027-01-01: "Allow
/// users to filter on washer in unit, no washer, or in building"). Sits under
/// Beds in both Filter sheets and is kept across launches.
struct LotteryLaundryPicker: View {
    @AppStorage(Laundry.wantKey) private var raw = ""
    private var binding: Binding<Set<Laundry.Want>> {
        Binding(get: { Laundry.wants(raw) }, set: { raw = Laundry.raw($0) })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Washer/dryer").font(.se(15, .bold)).foregroundStyle(SE.ink2).textCase(.uppercase)
            SESegmentRow(options: Laundry.Want.allCases.map { ($0, $0.label) }, selection: binding)
                .fixedSize(horizontal: false, vertical: true)
            Text("Narrows the lotteries and re-rentals lists. No washer includes listings that do not say. Leave all off for every listing.")
                .font(.se(14)).foregroundStyle(SE.ink3)
                .accessibilityIdentifier("laundry-filter-note")
        }
    }
}

/// Boroughs for the tab's three panes, for someone without alerts (owner,
/// 2026-12-06). A subscriber's Filter is the alerts sheet, whose boroughs
/// drive both the alerts and the lists.
struct LotteryBoroughPicker: View {
    private var feed: LotteryFeed { LotteryFeed.shared }
    var body: some View {
        let picked = Set(feed.pickedBoroughs)
        VStack(alignment: .leading, spacing: 8) {
            Text("Boroughs").font(.se(15, .bold)).foregroundStyle(SE.ink2).textCase(.uppercase)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), alignment: .leading, spacing: 8) {
                ForEach(Borough.all, id: \.code) { b in
                    let on = picked.contains(b.code)
                    Button {
                        var next = picked
                        if on { next.remove(b.code) } else { next.insert(b.code) }
                        feed.pick(boroughs: next)
                        Analytics.shared.track("lotteries_boroughs", ["boroughs": feed.pickedBoroughs.isEmpty ? "all" : feed.pickedBoroughs.joined(separator: ",")])
                    } label: {
                        Text(b.name).font(.se(15, on ? .bold : .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                            .foregroundStyle(on ? SE.canvas : SE.ink)
                            .frame(maxWidth: .infinity).frame(height: 44)
                            .background(on ? SE.ink : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("borough-\(b.code)")
                }
            }
            Text("Lotteries, re-rentals and voucher listings in these boroughs. Leave all off for all five.")
                .font(.se(14)).foregroundStyle(SE.ink3)
        }
    }
}

/// Filter for someone without alerts: Beds and Boroughs, no account needed.
struct LotteryBedsSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 22) { LotteryBedsPicker(); LotteryLaundryPicker(); LotteryBoroughPicker() }
                .padding(16).frame(maxHeight: .infinity, alignment: .top)
                .navigationTitle("Filter").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .accessibilityIdentifier("lotteries-filter-sheet")
    }
}

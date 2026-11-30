import SwiftUI

struct RootView: View {
    @Environment(AppNav.self) private var nav
    @Environment(DataStore.self) private var store

    var body: some View {
        let _ = Perf.mark("RootView.body")
        @Bindable var nav = nav
        return ZStack(alignment: .bottom) {
            // Search stays alive behind the other tabs, so coming back to it
            // lands where you left off: same scroll spot in the results, same
            // map (owner, 2026-10-20). The other tabs rebuild as before.
            NavigationStack(path: $nav.searchPath) {
                // Opacity per screen, not just on the stack: each pushed screen
                // is its own hosting controller, so VoiceOver (and the audit)
                // read straight through the stack's opacity and
                // .accessibilityHidden. SwiftUI drops a zero-opacity view from
                // accessibility itself; an .accessibilityHidden(false) here
                // would instead un-hide each screen's decorative views.
                SearchHomeView().opacity(nav.tab == .search ? 1 : 0)
                    .navigationDestination(for: Route.self) { RouteView(route: $0).opacity(nav.tab == .search ? 1 : 0) }
            }
            .toolbar(.hidden, for: .navigationBar)
            .opacity(nav.tab == .search ? 1 : 0)
            .allowsHitTesting(nav.tab == .search)
            .accessibilityHidden(nav.tab != .search)

            Group {
                switch nav.tab {
                case .search:
                    EmptyView()
                case .activity:
                    NavigationStack(path: $nav.activityPath) {
                        MyActivityView().navigationDestination(for: Route.self) { RouteView(route: $0) }
                    }
                case .lotteries:
                    NavigationStack(path: $nav.lotteriesPath) {
                        LotteriesView().navigationDestination(for: Route.self) { RouteView(route: $0) }
                    }
                case .casa:
                    NavigationStack(path: $nav.casaPath) {
                        CasaView().navigationDestination(for: Route.self) { RouteView(route: $0) }
                    }
                case .profile:
                    NavigationStack(path: $nav.profilePath) {
                        ProfileView().navigationDestination(for: Route.self) { RouteView(route: $0) }
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)

            if !nav.hideTabBar {
                ChromeTabBar(selected: $nav.tab)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    // VoiceOver reads the screen first and the tab bar last,
                    // as with a system tab bar. Drawn last in this ZStack, it
                    // was read FIRST (XCUIVoiceOverService, 2026-11-30).
                    .accessibilitySortPriority(-1)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: nav.hideTabBar)
        // MetricKit's per-screen split (iOS 27) and the Spotlight copy of the
        // person's saved buildings and followed lotteries.
        .modifier(ScreenStateReporting())
        .modifier(SpotlightSync())
        // A screen pushed or popped starts with its header and the bar showing.
        .onChange(of: nav.searchPath.count) { _, _ in nav.chromeProgress = 0; nav.tabBarCompact = false }
        // Search no longer leaves the screen when another tab opens, so its
        // building page's onDisappear doesn't run: set the bar per tab here.
        // Back on Search, a building page on top still hides it.
        .onChange(of: nav.tab) { _, t in
            nav.chromeProgress = 0
            nav.tabBarCompact = false
            switch (t, nav.searchPath.last, nav.lotteriesPath.last) {
            case (.search, .building?, _), (.search, .rerental?, _), (.lotteries, _, .rerental?), (.lotteries, _, .lottery?): nav.hideTabBar = true
            default: nav.hideTabBar = false
            }
        }
        // A tapped alert notification opens here, on all of its items.
        .sheet(item: Binding(get: { PushService.shared.incoming }, set: { PushService.shared.incoming = $0 })) { push in
            AlertPushSheet(push: push)
        }
        // The one launch-time ask (PushService.offerAtLaunchIfNeeded).
        .alert("Get alerts on this phone?", isPresented: Binding(get: { PushService.shared.launchPrompt },
                                                                  set: { PushService.shared.launchPrompt = $0 })) {
            Button("Turn on") { PushService.shared.acceptLaunchPrompt() }
            Button("Not now", role: .cancel) { PushService.shared.snoozeLaunchPrompt() }
        } message: {
            Text(PushService.shared.promptForSubscriber
                 ? "You're signed up for borough alerts. Allow notifications and your lotteries and re-rentals land here too — not just in your email."
                 : "Hear about new rent-stabilized lotteries and re-rentals in your borough. Allow notifications, then pick your boroughs — ten seconds.")
        }
        // TestFlight never shows Apple's rating sheet, so a beta build shows
        // a look-alike at the same moment instead, inside the app
        // (ReviewPrompt.isBeta, RatingPreview).
        .overlay {
            if ReviewPrompt.shared.showBetaStandIn {
                RatingPreview(isPresented: Binding(get: { ReviewPrompt.shared.showBetaStandIn },
                                                   set: { ReviewPrompt.shared.showBetaStandIn = $0 }))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: ReviewPrompt.shared.showBetaStandIn)
        // Type still follows the user's text-size setting, but stops at xLarge:
        // the layouts are StreetEasy's fixed compositions (segment strips,
        // three-up fact rows, price lines) and the accessibility sizes wrap
        // them into columns of single words.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .overlay {
            if let err = store.loadError, !store.loaded {
                VStack(spacing: 12) {
                    Text("Couldn't load building data").font(.se(20, .bold))
                    Text(err).font(.se(15)).foregroundStyle(SE.ink3).multilineTextAlignment(.center)
                }.padding(24).background(SE.surface).clipShape(RoundedRectangle(cornerRadius: 8)).padding()
            }
        }
    }
}

struct RouteView: View {
    let route: Route
    @Environment(DataStore.self) private var store
    var body: some View {
        switch route {
        // .id(q): a destination keeps its identity by position in the path, so
        // rewriting `.results(old)` to `.results(new)` in place would otherwise
        // leave the old view — and its @State copy of the query — on screen.
        case .results(let q): ResultsView(query: q).id(q)
        case .map(let q): MapResultsView(query: q).id(q)
        case .building(let bbl):
            if let b = store.byBBL[bbl] { BuildingDetailView(building: b) }
            else { Text("Building not found").font(.se(18)) }
        case .hpdRecords(let bbl, let kind):
            if let b = store.byBBL[bbl] { HPDRecordsView(building: b, kind: kind) }
            else { Text("Building not found").font(.se(18)) }
        case .rerental(let f): RerentalDetailView(listing: f)
        case .lottery(let l): LotteryDetailView(lottery: l)
        }
    }
}

/// The floating pill tab bar: a clear glass capsule (owner, 2026-10-22), the
/// selected item sitting in a frosted white disc with royal-blue icon and label.
struct PillTabBar: View {
    @Binding var selected: Tab
    @Environment(DataStore.self) private var store
    /// Lotteries is New York's: Housing Connect and the HPD marketing agents'
    /// re-rentals, matched to boroughs. In LA, SF or DC it would list another
    /// city's openings, so it is not offered there (owner, 2026-09-19).
    private var tabs: [Tab] { Tab.allCases.filter { $0.available(in: store.city) } }
    /// Instagram's size (owner, 2026-11-05, measured from their screen
    /// recording): 357 x 59 pt, shared by however many tabs the city has.
    /// Was 368 x 74 with 72 x 66 items and 13 pt labels.
    static let width: CGFloat = 357
    static let height: CGFloat = 59
    /// Scrolling down shrinks it to 84% about its centre (301 x 49), as
    /// Instagram's does.
    static let compactScale: CGFloat = 0.84
    /// Bottom padding for a control floating just above the bar: the bar,
    /// its 6 pt from the bottom and a 12 pt gap.
    static let clearance: CGFloat = height + 6 + 12
    /// How far the bar's top drops when it shrinks.
    static let compactDrop: CGFloat = height * (1 - compactScale) / 2
    private var itemWidth: CGFloat { (Self.width - 8) / CGFloat(max(tabs.count, 1)) }
    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs, id: \.self) { tab in
                let on = selected == tab
                Button { if selected != tab { Analytics.shared.track("tab", ["to": tab.rawValue]) }; selected = tab } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.icon).font(.system(size: 19, weight: on ? .semibold : .regular))
                        Text(tab.title).font(.se(10.5, .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(on ? (holiday?.onFill ?? SE.royalInk) : SE.ink)
                    .frame(width: itemWidth, height: Self.height - 8)
                    .background { if on { selectedFill } }
                    .clipShape(Capsule())
                    // The whole item pill is the button, selected or not.
                    // Without it an unselected tab shrank to its icon and
                    // label once its clear background went (2026-10-23), and
                    // the end tabs stopped taking taps.
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tab-\(tab.rawValue)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .lightGlass(in: Capsule())
        // The 4 pt rim between and round the tabs belongs to the bar, so a
        // near-miss never falls through to the card under it (2026-11-18).
        .contentShape(Capsule())
    }

    /// Frosted white every day; on a holiday the day's colours fill the
    /// selected pill (Marracat's tab bar, style B).
    private let holiday = Skyline.holiday
    @ViewBuilder private var selectedFill: some View {
        if let holiday {
            LinearGradient(colors: holiday.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
        } else {
            SE.tabOn
        }
    }
}

/// The tab bar. It stays on screen while a list scrolls: only the
/// screen's header slides away (owner, 2026-11-05). Scrolling down shrinks
/// it to 84%, scrolling up brings it back to full size (Instagram-style,
/// owner 2026-11-05).
private struct ChromeTabBar: View {
    @Binding var selected: Tab
    @Environment(AppNav.self) private var nav

    var body: some View {
        PillTabBar(selected: $selected)
            .scaleEffect(nav.tabBarCompact ? PillTabBar.compactScale : 1)
            .padding(.bottom, 6)
    }
}

/// Tells MetricKit which screen is on top whenever it changes (ScreenStates).
private struct ScreenStateReporting: ViewModifier {
    @Environment(AppNav.self) private var nav

    private var screen: ScreenStates.Screen {
        let top: Route?
        switch nav.tab {
        case .search: top = nav.searchPath.last
        case .lotteries: top = nav.lotteriesPath.last
        case .casa: top = nav.casaPath.last
        case .activity: top = nav.activityPath.last
        case .profile: top = nav.profilePath.last
        }
        return ScreenStates.screen(tab: nav.tab, top: top)
    }

    func body(content: Content) -> some View {
        content.onChange(of: screen, initial: true) { _, s in ScreenStates.enter(s) }
    }
}

/// Keeps Spotlight holding exactly the signed-in person's saved buildings
/// and followed lotteries (SpotlightIndex): re-indexed when either changes,
/// emptied the moment they sign out.
private struct SpotlightSync: ViewModifier {
    @Environment(AuthService.self) private var auth
    @Environment(Activity.self) private var activity
    @Environment(DataStore.self) private var store

    private var key: String {
        let feed = LotteryFeed.shared
        return [String(signedIn), activity.saved.joined(separator: ","), String(store.loaded),
                String(feed.subscribed), feed.mine.map { "\($0.id)" }.joined(separator: ",")].joined(separator: "|")
    }

    private var signedIn: Bool {
        #if DEBUG
        if CommandLine.arguments.contains("--saved-demo") { return true }
        #endif
        return auth.isSignedIn
    }

    func body(content: Content) -> some View {
        content.task(id: key) { await sync() }
    }

    private func sync() async {
        guard auth.restored || !auth.configured || signedIn else { return }
        guard signedIn else { SpotlightIndex.update(signedIn: false, saved: [], lotteries: []); return }
        let all = await BuildingDirectory.nyc()
        // Followed = the open lotteries in their alert boroughs; someone
        // without alerts follows none.
        let feed = LotteryFeed.shared
        SpotlightIndex.update(signedIn: true, saved: BuildingDirectory.savedBuildings(in: all),
                              lotteries: feed.subscribed ? feed.mine : [])
    }
}

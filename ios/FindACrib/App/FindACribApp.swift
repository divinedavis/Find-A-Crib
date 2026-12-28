import SwiftUI

@main
struct FindACribApp: App {
    /// UIKit delegate for the APNs registration callbacks (PushService.swift).
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = DataStore()
    @State private var activity = Activity()
    @State private var nav = AppNav()
    @State private var auth = AuthService()
    @State private var plus = PlusStore()
    @State private var language = AppLanguage.shared
    @State private var appearance = Appearance.shared
    init() {
        PlusBanner.resetIfAsked()
        AppLanguage.install()
        FastAnimations.installIfTesting()
    }
    @Environment(\.scenePhase) private var scenePhase
    @State private var wasBackgrounded = false

    /// Opens a deep link now, or once the buildings have loaded.
    private func route(_ link: DeepLink) {
        Analytics.shared.track("deep_link", ["to": "\(link)"])
        if store.buildings.isEmpty { nav.pending = link } else { link.open(nav: nav, store: store) }
    }

    var body: some Scene {
        WindowGroup {
            // --splash-preview: the letter splash on a loop, nothing else, so
            // it can be looked at and recorded before it replaces anything.
            if CommandLine.arguments.contains("--splash-preview") {
                LetterSplash(loop: true)
            } else {
            // The splash holds until a signed-in user's session is confirmed,
            // so no screen ever renders as signed out first.
            LaunchPresentation(isReady: { [auth] in auth.restored }) {
                RootView()
                    .id(language.revision)
                    .environment(\.locale, language.locale)
            }
                .environment(store)
                .environment(activity)
                .environment(nav)
                .environment(auth)
                .environment(plus)
                .task {
                    // Buildings decode while the session restores (owner,
                    // 2026-10-18). restore() can wait up to 3 s on the network
                    // when a signed-in user's token has expired, and the load
                    // used to start only after it. The splash still holds for
                    // restore (ebaf270d); the data no longer waits behind it.
                    async let loaded: Void = store.load()
                    await auth.restore()
                    auth.activity = activity
                    plus.auth = auth; auth.plus = plus
                    Analytics.shared.auth = auth
                    Analytics.shared.city = store.city.id
                    activity.analytics = Analytics.shared
                    Analytics.shared.track("app_open", ["first": Analytics.shared.isFirstLaunch])
                    plus.start()
                    Ads.shared.start()
                    Metrics.shared.start()
                    KeyboardDismiss.install()
                    activity.remoteToggle = { [weak auth] bbl, on in auth?.remoteToggle(bbl: bbl, saved: on) }
                    await loaded
                    Perf.startWatchdog()
                    LaunchArgs.apply(to: nav, store: store)
                    AppNav.current = nav
                    if let l = AppNav.launchLink { AppNav.launchLink = nil; nav.pending = nav.pending ?? l }
                    if let p = nav.pending { nav.pending = nil; p.open(nav: nav, store: store) }
                    ReviewPrompt.shared.applyLaunchArguments()
                    PushService.shared.applyLaunchArguments()
                    // Keep the push token current when permission already
                    // exists (tokens rotate); never asks.
                    PushService.shared.auth = auth; PushService.shared.nav = nav
                    LotteryFeed.shared.auth = auth
                    await LotteryFeed.shared.refresh()
                    if CommandLine.arguments.contains("--tab"), CommandLine.arguments.contains("lotteries"), store.city.isNYC { nav.tab = .lotteries }
                    await PushService.shared.reregisterIfAuthorized()
                    // Live Activities for what they saved and their own home
                    // (Services/LiveActivities.swift); never a prompt of ours.
                    LiveActivities.shared.auth = auth
                    LiveActivities.shared.watchStartToken()
                    LiveActivities.shared.applyLaunchArguments()
                    await LiveActivities.shared.refresh(store: store, activity: activity, signedIn: auth.isSignedIn)
                    // The one notifications card, after the launch settles.
                    try? await Task.sleep(for: .seconds(2))
                    await PushService.shared.offerAtLaunchIfNeeded()
                    ReviewPrompt.shared.appOpened(signedIn: auth.isSignedIn, pushCardShowing: PushService.shared.launchPrompt)
                }
                // Back from the background counts as an open for the scheduled
                // rating ask; .inactive alone (a sign-in sheet, Control Center) does not.
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { wasBackgrounded = true }
                    if phase == .active { KeyboardDismiss.install(); HolidayIcon.apply() }
                    if phase == .active, wasBackgrounded {
                        wasBackgrounded = false
                        Task {
                            await LotteryFeed.shared.refresh()
                            await LiveActivities.shared.refresh(store: store, activity: activity, signedIn: auth.isSignedIn)
                        }
                        ReviewPrompt.shared.appOpened(signedIn: auth.isSignedIn, pushCardShowing: PushService.shared.launchPrompt)
                    }
                }
                .task { await auth.listen() }
                // A token that arrived signed out is filed once there is an account.
                // Switching to a city without the Lotteries tab must not leave
                // the app parked on it.
                .onChange(of: store.city.id) { _, _ in
                    if !nav.tab.available(in: store.city) { nav.tab = .search }
                }
                .onChange(of: auth.isSignedIn) { _, on in
                    if on { Task { await PushService.shared.reregisterIfAuthorized() } }
                    Task { await LiveActivities.shared.syncStartToken() }
                    Task { await LotteryFeed.shared.refresh() }
                }
                .onOpenURL { url in
                    Analytics.shared.launchSource = Analytics.source(for: url)
                    Analytics.shared.track("open_url", ["src": Analytics.shared.launchSource])
                    // Auth callbacks share the scheme; only known paths route.
                    if let link = DeepLink(url) { route(link) }
                }
                // Handoff from findacrib.com or another device, and Spotlight.
                .onContinueUserActivity(ActivityType.building) { a in
                    if let u = a.webpageURL, let link = DeepLink(u) { route(link) }
                }
                .onContinueUserActivity(ActivityType.lotteries) { _ in route(.lotteries) }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { a in
                    if let u = a.webpageURL { AlertClick.report(u) }
                    if let u = a.webpageURL, let link = DeepLink(u) { route(link) }
                }
                // The app follows the phone's Light / Dark setting unless one
                // was picked in Profile › Appearance (owner, 2026-11-22); it was
                // pinned .light until every colour in Theme.swift had a dark
                // half. nil = follow the phone. See Appearance.
                .preferredColorScheme(appearance.scheme)
            }
        }
    }
}

enum Tab: String, CaseIterable { case search = "Search", lotteries = "Lotteries", casa = "Your Crib", activity = "My Activity", profile = "Profile"
    /// The raw value is the analytics and accessibility id; this is the label.
    var title: String {
        switch self {
        case .search: String(localized: "Search")
        case .lotteries: String(localized: "Lotteries")
        case .casa: String(localized: "Your Crib")
        case .activity: String(localized: "My Activity")
        case .profile: String(localized: "Profile")
        }
    }
    var icon: String { switch self { case .search: "magnifyingglass"; case .lotteries: "ticket"; case .casa: "house"; case .activity: "heart"; case .profile: "person" } }
    /// Lotteries began as New York's feeds (Housing Connect, the HPD marketing
    /// agents); Your Crib reads New York's 311 and NYPD data. Elsewhere they
    /// would be empty, so those cities do not get the tabs.
    var nycOnly: Bool { self == .lotteries || self == .casa }
    /// Lotteries also shows where a place has openings of its own — LA, SF,
    /// California, New Jersey (OpeningsFeed, owner 2026-09-24). Your Crib
    /// (owner, 2026-10-15) replaced the Events tab and is New York only.
    func available(in city: City) -> Bool {
        switch self {
        case .lotteries: city.hasLotteries
        case .casa: city.isNYC
        default: true
        }
    }
}

enum Route: Hashable {
    case results(SearchQuery)
    case map(SearchQuery)
    case building(String)
    case hpdRecords(String, HPDRecordsView.Kind)   // bbl + violations|complaints
    case rerental(FeaturedListing)                 // the re-rental's own page (2026-11-19)
    case lottery(LotteryFeed.Lottery)              // a Housing Connect lottery's own page (2026-11-29)
    case voucher(VoucherFeed.Listing)              // a Section 8 listing's own page (2026-12-04)
    case listingsMap(String, [ListingRef])         // a Lotteries pane on a map (2026-12-06)
    case address(Casa.Place)                       // a typed address that is not on the list (2026-12-25)
    case lotRecords(Casa.Place, HPDRecordsView.Kind)   // the City's records for any tax lot (2026-12-25)
}

@Observable @MainActor
final class AppNav {
    var tab: Tab = .search
    var hideTabBar = false
    /// Goes up when the tab already on screen is tapped again: its list
    /// scrolls back to the top (owner, 2026-12-06, the Lotteries tab).
    var retap: [Tab: Int] = [:]
    /// How far a list's header has slid away: 0 showing, 1 gone. It follows
    /// the finger (YouTube-style, owner 2026-11-03/04); the tab bar stays put
    /// (owner, 2026-11-05).
    /// Set only by `hidesChromeOnScroll`; every tab switch and push/pop
    /// resets it.
    var chromeProgress: CGFloat = 0
    /// The tab bar shrunk to 84% (Instagram-style, owner 2026-11-05): on
    /// while a list scrolls down, off on a scroll up, near the top, on a tab
    /// switch and on push/pop. Set by `hidesChromeOnScroll`.
    var tabBarCompact = false
    var searchPath: [Route] = []
    var activityPath: [Route] = []
    var profilePath: [Route] = []
    var casaPath: [Route] = []
    var lotteriesPath: [Route] = []
    /// Push onto the stack of the tab on screen (a re-rental card is on
    /// Search and on Lotteries).
    func push(_ r: Route) {
        switch tab {
        case .search: searchPath.append(r)
        case .lotteries: lotteriesPath.append(r)
        case .activity: activityPath.append(r)
        case .casa: casaPath.append(r)
        case .profile: profilePath.append(r)
        }
    }
    /// For a page that hides the tab bar, as it leaves: the bar comes back
    /// unless the screen now on top hides it too. A listing's page opened
    /// from the Lotteries map hands back to the map, and the map's own
    /// onAppear may run before the page's onDisappear; setting the bar to
    /// showing there left it over the map's card (owner, 2026-12-07).
    func settleTabBar() {
        let top: Route? = switch tab {
        case .search: searchPath.last
        case .lotteries: lotteriesPath.last
        case .activity: activityPath.last
        case .casa: casaPath.last
        case .profile: profilePath.last
        }
        switch top {
        case .building?, .rerental?, .lottery?, .voucher?, .listingsMap?: hideTabBar = true
        default: hideTabBar = false
        }
    }
    /// Opened by the Profile screen; set by the --paywall launch argument.
    var showPaywall = false
    /// Opened by the Profile screen (after sign-in if needed); set by the
    /// notifications card for someone who has no alerts yet.
    var showAlerts = false
    /// A renter tool to open on Profile (deep link, Siri, widget).
    var openTool: HomeTool?
    /// The Broker fee check, opened on Profile (findacrib://broker-fee).
    var openBrokerFee = false
    /// The live navigator, for App Intents (Siri) that open the app.
    static weak var current: AppNav?
    /// A link that arrived before the buildings loaded: opened after.
    var pending: DeepLink?
    /// The building whose page should open on its Managing agent section:
    /// the card's Owner Phone button (owner, 2026-10-17). Cleared once used.
    var scrollToAgent: String?
    /// Your Crib should open on its list of NYPD reports: the crime alert's
    /// email button or notification (owner, 2026-11-06). Cleared once used.
    var casaShowCrime = false
    /// An address handed to Your Crib from its page under Search ("Open in
    /// Your Crib"): the tab opens it and clears this.
    var casaOpen: Casa.Place?
    /// Set by a Siri intent that launched the app before AppNav existed.
    static var launchLink: DeepLink?
}

/// `--tab activity|profile`, `--route results|map|detail[:bbl]|detail-agent[:bbl]` — used by the
/// screenshot script and UI tests to land on a screen directly.
enum LaunchArgs {
    @MainActor static func apply(to nav: AppNav, store: DataStore) {
        let a = CommandLine.arguments
        func val(_ flag: String) -> String? { a.firstIndex(of: flag).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
        if let t = val("--tab") { nav.tab = t == "activity" ? .activity : (t == "profile" ? .profile : (t == "casa" ? .casa : .search)) }
        // `--city la|sf|dc` — land in another city, for the screenshot script
        // and the UI tests. Only NYC ships a seed in the bundle, so the others
        // have to download first; the route has to wait for that, or it
        // resolves against New York's buildings and opens the wrong one.
        if a.contains("--paywall") { nav.tab = .profile; nav.showPaywall = true }
        // The price sheet remembers Increments vs Custom across launches, on
        // purpose. A UI test of the wheels inherited whatever the test before
        // it left (iPad, 2026-09-23: it opened on Custom and found no wheels),
        // so a test can ask for a known starting mode.
        if a.contains("--price-increments") { UserDefaults.standard.set(false, forKey: "priceEntryMode") }
        if let c = val("--city"), c != store.city.id {
            let target = City.find(c)
            Task { @MainActor in
                await store.switchCity(to: target, persist: false)
                route(val("--route"), nav: nav, store: store)
            }
            return
        }
        route(val("--route"), nav: nav, store: store)
    }

    @MainActor private static func route(_ r: String?, nav: AppNav, store: DataStore) {
        guard let r else { return }
        var q = SearchQuery(); q.mode = .stabilized; q.locations = [.borough("Bk")]
        // Brooklyn is New York's default and matches
        // nothing anywhere else; outside NYC start from the unfiltered city.
        if !store.city.isNYC { q = SearchQuery() }
        if r == "results" { nav.searchPath = [.results(q)] }
        // The page for a typed address that is not on the list; with
        // `--address-demo` its numbers are fixed and it asks no server.
        else if r == "address" { nav.searchPath = [.address(Casa.Place.demoOffList)] }
        else if r == "hcr" { var h = SearchQuery(); h.hcrOnly = true; nav.searchPath = [.results(h)] }
        else if r == "map" { nav.searchPath = [.results(q), .map(q)] }
        else if r.hasPrefix("rerental") {
            // rerental[:text] — a re-rental's own page, for screenshots and
            // tests: the first listing whose address contains `text`, else
            // the first with a photo set.
            let want = r.split(separator: ":", maxSplits: 1).dropFirst().first.map { String($0).lowercased() }
            let all = store.featured.listings
            if let f = all.first(where: { want != nil && $0.address.lowercased().contains(want!) })
                ?? all.first(where: { $0.imageURLs.count > 1 }) ?? all.first {
                nav.searchPath = [.results(q), .rerental(f)]
            }
        }
        else if r == "mapall" { let a = SearchQuery(); nav.searchPath = [.results(a), .map(a)] }
        else if r.hasPrefix("hpd") {
            // hpd[:bbl] — the violations screen, for screenshots; hpdc[:bbl]
            // the complaints screen.
            let bbl = r.split(separator: ":").dropFirst().first.map(String.init)
                ?? store.buildings.first { ($0.h?.violations?.open ?? 0) > 5 }?.bbl ?? store.buildings.first?.bbl ?? ""
            nav.searchPath = [.results(q), .building(bbl), .hpdRecords(bbl, r.hasPrefix("hpdc") ? .complaints : .violations)]
        }
        else if r.hasPrefix("detail") {
            // Outside NYC, prefer a building that actually carries a record —
            // a screenshot or a test of the record panel on one of the many
            // parcels with no case history proves nothing.
            var withRecord: String? = nil
            if !store.city.isNYC {
                withRecord = store.buildings.first { b in
                    guard let rec = store.records[b.bbl] else { return false }
                    return rec.owner != nil || rec.ev != nil || rec.violations != nil
                }?.bbl
            }
            let asked: String? = r.split(separator: ":").dropFirst().first.map(String.init)
            let fallback: String = SearchEngine.run(q, store: store).first?.bbl
                ?? store.buildings.first?.bbl ?? ""
            let bbl: String = asked ?? withRecord ?? fallback
            nav.searchPath = [.results(q), .building(bbl)]
            // detail-agent[:bbl] — as if Owner Phone was tapped.
            if r.hasPrefix("detail-agent") { nav.scrollToAgent = bbl }
        }
    }
}

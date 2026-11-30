import Foundation

/// Where a link, a widget, Siri or Handoff can send someone (owner,
/// 2026-10-13). One parser for every way in, so they can't disagree:
///
///   findacrib://lotteries                  the Lotteries tab (NYC)
///   findacrib://building/<bbl>             a building's page
///   findacrib://tool/<repair|rent-increase|rights|renewal>
///   findacrib://broker-fee                 the Broker fee check (Plus; June's moving-season event)
///   findacrib://search                     the Search home
///   findacrib://casa                       the Your Crib tab (NYC); its alerts link
///   findacrib://casa/crime                 Your Crib, on its list of NYPD reports
///   https://findacrib.com/casa/            the same page on the website (Your Crib alerts link here)
///   https://findacrib.com/casa/#crime-list the crime alert's button: the list of reports
///   https://findacrib.com/#d=<bbl>         the website's building link (Handoff, shared links)
///   https://findacrib.com/building/<borough>/<slug>-<bbl>/   a building's own page (what Share sends)
///   findacrib://lottery/<id>               a Housing Connect lottery's page (Spotlight, Siri)
///   findacrib://saved-searches             My Activity on its Searches list (Siri)
///   https://findacrib.com/#repair …        the website's tool deep links
///
/// In-App Events use findacrib://lotteries (App Store requires a deep link
/// that lands on the event's content).
enum DeepLink: Equatable {
    case lotteries
    case building(String)
    case tool(HomeTool)
    case search
    case casa
    /// Your Crib scrolled to the NYPD reports (the crime alert, 2026-11-06).
    case casaCrime
    case brokerFee
    /// A lottery's own page, by its Housing Connect feed id (2026-11-30).
    case lottery(Int)
    /// My Activity, on the saved searches (2026-11-30).
    case savedSearches

    static let webBase = URL(string: "https://findacrib.com/")!

    init?(_ url: URL) {
        let parts: [String]
        if url.scheme == "findacrib" {
            // findacrib://building/123 -> host "building", path "/123"
            parts = ([url.host ?? ""] + url.pathComponents.filter { $0 != "/" }).filter { !$0.isEmpty }
        } else if url.host?.hasSuffix("findacrib.com") == true {
            let frag = url.fragment ?? ""
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if url.path.hasPrefix("/casa") || query.contains(where: { $0.name == "casa" }) {
                let crime = frag == "crime-list" || query.contains { $0.name == "src" && $0.value == "casa_crime" }
                parts = crime ? ["casa", "crime"] : ["casa"]
            }
            else if frag.hasPrefix("d=") { parts = ["building", String(frag.dropFirst(2))] }
            // The building's own page, the link the app's Share button sends:
            // /building/brooklyn/172-union-st-3003430015/ -> the trailing BBL.
            else if url.pathComponents.count >= 4, url.pathComponents[1] == "building",
                    let last = url.pathComponents.last?.split(separator: "-").last {
                parts = ["building", String(last)]
            }
            else if frag == "broker-fee" { parts = ["broker-fee"] }
            else if let t = Self.webTools[frag] { parts = ["tool", t] }
            else if url.path.hasPrefix("/alerts") { parts = ["lotteries"] }
            else { parts = ["search"] }
        } else { return nil }
        switch parts.first {
        case "lotteries": self = .lotteries
        case "search": self = .search
        case "casa": self = parts.dropFirst().first == "crime" ? .casaCrime : .casa
        case "broker-fee": self = .brokerFee
        case "saved-searches": self = .savedSearches
        case "lottery":
            guard let raw = parts.dropFirst().first, raw.count <= 7, raw.allSatisfy(\.isNumber),
                  let id = Int(raw), id > 0 else { return nil }
            self = .lottery(id)
        case "building":
            // Ten digits and nothing else ("12a34567890" used to pass by
            // dropping the letter, 2026-11-30).
            let bbl = parts.dropFirst().first ?? ""
            guard bbl.count == 10, bbl.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            self = .building(bbl)
        case "tool":
            guard let t = parts.dropFirst().first.flatMap(HomeTool.init(rawValue:)) else { return nil }
            self = .tool(t)
        default: return nil
        }
    }

    private static let webTools = ["repair": "repair", "rent-increase": "rent-increase", "rights": "rights", "renewal": "renewal"]

    var url: URL {
        switch self {
        case .lotteries: URL(string: "findacrib://lotteries")!
        case .search: URL(string: "findacrib://search")!
        case .casa: URL(string: "findacrib://casa")!
        case .casaCrime: URL(string: "findacrib://casa/crime")!
        case .brokerFee: URL(string: "findacrib://broker-fee")!
        case .lottery(let id): URL(string: "findacrib://lottery/\(id)")!
        case .savedSearches: URL(string: "findacrib://saved-searches")!
        case .building(let b): URL(string: "findacrib://building/\(b)")!
        case .tool(let t): URL(string: "findacrib://tool/\(t.rawValue)")!
        }
    }

    /// The same place on findacrib.com, for Handoff to a Mac or iPad browser.
    var webURL: URL {
        switch self {
        case .lotteries: URL(string: "https://findacrib.com/alerts/")!
        case .search: DeepLink.webBase
        case .casa: URL(string: "https://findacrib.com/casa/")!
        case .casaCrime: URL(string: "https://findacrib.com/casa/#crime-list")!
        case .brokerFee: URL(string: "https://findacrib.com/#broker-fee")!
        case .lottery: URL(string: "https://findacrib.com/alerts/")!
        case .savedSearches: DeepLink.webBase
        case .building(let b): URL(string: "https://findacrib.com/#d=\(b)")!
        case .tool(let t): URL(string: "https://findacrib.com/#\(t.rawValue)")!
        }
    }

    @MainActor func open(nav: AppNav, store: DataStore) {
        switch self {
        case .lotteries:
            nav.tab = Tab.lotteries.available(in: store.city) ? .lotteries : .search
        case .search:
            nav.tab = .search; nav.searchPath = []
        case .casa:
            nav.tab = Tab.casa.available(in: store.city) ? .casa : .search
        case .casaCrime:
            nav.tab = Tab.casa.available(in: store.city) ? .casa : .search
            nav.casaShowCrime = nav.tab == .casa
        case .building(let bbl):
            guard store.byBBL[bbl] != nil else { nav.tab = .search; return }
            nav.tab = .search; nav.searchPath = [.building(bbl)]
        case .tool(let t):
            nav.tab = .profile; nav.openTool = t
        case .brokerFee:
            nav.tab = .profile; nav.openBrokerFee = true
        case .lottery(let id):
            guard Tab.lotteries.available(in: store.city) else { nav.tab = .search; return }
            nav.tab = .lotteries
            if let l = LotteryFeed.shared.all.first(where: { $0.id == id }) { nav.lotteriesPath = [.lottery(l)] }
        case .savedSearches:
            nav.tab = .activity; nav.activityPath = []; nav.activityPane = .searches
        }
    }

    /// Siri, Shortcuts and Spotlight open buildings and lotteries that are
    /// New York's: switch the app to New York first when it is showing
    /// another city, and fetch the lottery feed when it hasn't loaded yet.
    @MainActor func openFromIntent(nav: AppNav, store: DataStore) async {
        switch self {
        case .building, .lottery:
            if !store.city.isNYC { await store.switchCity(to: .nyc) }
            if case .lottery = self { _ = await LotteryFeed.shared.allLoaded() }
        default: break
        }
        open(nav: nav, store: store)
    }
}

/// Handoff / Spotlight activity types (Info.plist NSUserActivityTypes).
enum ActivityType {
    static let building = "com.divinedavis.findacrib.building"
    static let lotteries = "com.divinedavis.findacrib.lotteries"
}

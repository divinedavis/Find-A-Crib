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
///   https://findacrib.com/?rr=<agent link> a re-rental's page: what Share sends
///                                          (owner, 2026-12-01); a universal link,
///                                          so it opens here when the app is installed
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
    /// A re-rental, named by its agent link (FeaturedListing.href); `address`
    /// (an alert email's `a`) finds it when the list files it under another link.
    case rerental(String, address: String? = nil)

    static let webBase = URL(string: "https://findacrib.com/")!

    init?(_ url: URL) {
        let parts: [String]
        if url.scheme == "findacrib" {
            if url.host == "rerental" {
                guard let rr = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "href" })?.value,
                      Self.isAgentLink(rr) else { return nil }
                self = .rerental(rr); return
            }
            // findacrib://building/123 -> host "building", path "/123"
            parts = ([url.host ?? ""] + url.pathComponents.filter { $0 != "/" }).filter { !$0.isEmpty }
        } else if url.host?.hasSuffix("findacrib.com") == true {
            let frag = url.fragment ?? ""
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if let rr = query.first(where: { $0.name == "rr" })?.value, Self.isAgentLink(rr) {
                let a = query.first(where: { $0.name == "a" })?.value.map { String($0.prefix(160)) }
                self = .rerental(rr, address: (a?.isEmpty ?? true) ? nil : a); return
            }
            if url.path.hasPrefix("/casa") || query.contains(where: { $0.name == "casa" }) {
                let crime = frag == "crime-list" || query.contains { $0.name == "src" && $0.value == "casa_crime" }
                parts = crime ? ["casa", "crime"] : ["casa"]
            }
            else if frag.hasPrefix("d=") { parts = ["building", String(frag.dropFirst(2))] }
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
        case "building":
            let bbl = parts.dropFirst().first.map { $0.filter(\.isNumber) } ?? ""
            guard bbl.count == 10 else { return nil }
            self = .building(bbl)
        case "tool":
            guard let t = parts.dropFirst().first.flatMap(HomeTool.init(rawValue:)) else { return nil }
            self = .tool(t)
        default: return nil
        }
    }

    /// Only an http(s) link names a re-rental; anything else is refused.
    static func isAgentLink(_ s: String) -> Bool {
        guard let u = URL(string: s), let scheme = u.scheme?.lowercased(), u.host != nil else { return false }
        return (scheme == "https" || scheme == "http") && s.count < 600
    }
    /// The link Share sends for a re-rental.
    static func shareURL(for href: String) -> URL {
        // Everything but letters, digits and -._~ is escaped, so the agent
        // link's own ?, & and = stay inside rr.
        let keep = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return URL(string: "https://findacrib.com/?rr=" + (href.addingPercentEncoding(withAllowedCharacters: keep) ?? ""))!
    }

    private static let webTools = ["repair": "repair", "rent-increase": "rent-increase", "rights": "rights", "renewal": "renewal"]

    var url: URL {
        switch self {
        case .lotteries: URL(string: "findacrib://lotteries")!
        case .search: URL(string: "findacrib://search")!
        case .casa: URL(string: "findacrib://casa")!
        case .casaCrime: URL(string: "findacrib://casa/crime")!
        case .brokerFee: URL(string: "findacrib://broker-fee")!
        case .building(let b): URL(string: "findacrib://building/\(b)")!
        case .tool(let t): URL(string: "findacrib://tool/\(t.rawValue)")!
        case .rerental(let h, _):
            URL(string: "findacrib://rerental?href=" + (h.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""))!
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
        case .building(let b): URL(string: "https://findacrib.com/#d=\(b)")!
        case .tool(let t): URL(string: "https://findacrib.com/#\(t.rawValue)")!
        case .rerental(let h, _): Self.shareURL(for: h)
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
        case .rerental(let h, let address):
            // On the Lotteries tab (New York's re-rentals live there); the
            // listing's page when it is on the list, else the list itself.
            let tab: Tab = Tab.lotteries.available(in: store.city) ? .lotteries : .search
            nav.tab = tab
            let all = store.featured.listings
            let byStreet = address.flatMap { a in
                AlertPushSheet.listing(for: AlertPush.Item(kind: "rerental", text: a, detail: "", url: nil, borough: ""), in: all)
            }
            if let f = Self.listing(href: h, in: all) ?? byStreet {
                if tab == .lotteries { nav.lotteriesPath = [.rerental(f)] } else { nav.searchPath = [.rerental(f)] }
            }
        }
    }
}

extension DeepLink {
    /// The listing a shared link names: the same agent page, whatever its
    /// scheme, www, trailing slash or tracking query.
    static func listing(href: String, in all: [FeaturedListing]) -> FeaturedListing? {
        if let exact = all.first(where: { $0.href == href }) { return exact }
        func norm(_ s: String) -> String {
            var u = s.lowercased().replacingOccurrences(of: "http://", with: "https://").replacingOccurrences(of: "://www.", with: "://")
            if u.hasSuffix("/") && !u.contains("?") { while u.hasSuffix("/") { u.removeLast() } }
            return u
        }
        let want = norm(href)
        return all.first { norm($0.href) == want }
    }
}

/// An alert email's app link carries the click's signed s/k/g (lottery_alerts
/// app_link, 2026-12-01): opened here, the app reports the click the redirect
/// used to count. Fire and forget; a bad signature records nothing.
enum AlertClick {
    static func report(_ url: URL) {
        guard url.host?.hasSuffix("findacrib.com") == true,
              let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let rr = q.first(where: { $0.name == "rr" })?.value,
              let s = q.first(where: { $0.name == "s" })?.value,
              let k = q.first(where: { $0.name == "k" })?.value,
              let g = q.first(where: { $0.name == "g" })?.value else { return }
        var c = URLComponents(string: "https://findacrib.com/api/alerts/go")!
        c.queryItems = [.init(name: "s", value: s), .init(name: "k", value: k), .init(name: "u", value: rr),
                        .init(name: "g", value: g), .init(name: "ping", value: "1")]
        guard let ping = c.url else { return }
        Task.detached { _ = try? await URLSession.shared.data(from: ping) }
    }
}

/// Handoff / Spotlight activity types (Info.plist NSUserActivityTypes).
enum ActivityType {
    static let building = "com.divinedavis.findacrib.building"
    static let lotteries = "com.divinedavis.findacrib.lotteries"
}

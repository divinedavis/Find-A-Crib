import SwiftUI

/// What a tapped alert notification carries: the headline the phone showed,
/// and every item in the alert (lottery_alerts.py `push_items`: k kind,
/// t headline, s detail, u link, b borough).
struct AlertPush: Identifiable, Equatable {
    struct Item: Identifiable, Equatable {
        let id = UUID()
        let kind: String
        let text: String
        let detail: String
        let url: URL?
        let borough: String
        static func == (a: Item, b: Item) -> Bool { a.text == b.text && a.url == b.url }
    }
    let id = UUID()
    let title: String
    let items: [Item]
    /// The 8 AM digest for someone without Plus (lottery_alerts.py --digest,
    /// 2026-10-06): the sheet offers real-time alerts.
    var digest = false

    /// From a notification's payload. A payload with no `items` (build-51
    /// era sends, a test push) still becomes one item from the notification's
    /// own text and `url`, so a tap always lands on this screen rather than
    /// straight on a third-party site.
    static func from(userInfo: [AnyHashable: Any], title: String, body: String) -> AlertPush? {
        var items: [Item] = []
        if let raw = userInfo["items"] as? [[String: Any]] {
            for r in raw {
                let text = (r["t"] as? String) ?? ""
                guard !text.isEmpty else { continue }
                items.append(Item(kind: (r["k"] as? String) ?? "rerental", text: text,
                                  detail: (r["s"] as? String) ?? "",
                                  url: (r["u"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) },
                                  borough: (r["b"] as? String) ?? ""))
            }
        }
        if items.isEmpty {
            let url = PushService.deepLink(in: userInfo)
            guard url != nil || !body.isEmpty else { return nil }
            items = [Item(kind: "alert", text: body.isEmpty ? title : body, detail: "", url: url, borough: "")]
        }
        var push = AlertPush(title: title.isEmpty ? String(localized: "New alerts") : title, items: items)
        push.digest = (userInfo["digest"] as? Bool) ?? false
        return push
    }

    static func == (a: AlertPush, b: AlertPush) -> Bool { a.id == b.id }
}

/// The screen a tapped alert opens: every item in the alert, each with its own
/// way through to the listing. The owner (2026-09-19) tapped a "5 new
/// re-rentals" notification and landed on a blank page — the old tap went
/// straight to the first item's agent website, and the other four were
/// unreachable. Opening here first means the phone always shows something,
/// every item is one tap away, and people come back to the app.
struct AlertPushSheet: View {
    let push: AlertPush
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(AuthService.self) private var auth
    @Environment(PlusStore.self) private var plus
    @Environment(DataStore.self) private var store
    @Environment(AppNav.self) private var nav
    @State private var showPlus = false
    /// One fresh look at featured.json when an item isn't in the copy on the
    /// phone yet (a re-rental posted after this morning's feed).
    @State private var refreshed = false

    // MARK: matching an alert item to the app's own re-rental page
    // (owner, 2026-11-30: "If I touch the address on this notification it
    // should take me to the listing on our app").

    /// "111 Troutman Street Apartment – Unit 4B" -> "111 troutman street";
    /// "146 Linden Blvd, Brooklyn" -> "146 linden boulevard". Same rule as the
    /// pipeline's rerental_address.street_key.
    static func streetKey(_ text: String) -> String {
        let abbr = ["ave": "avenue", "av": "avenue", "st": "street", "rd": "road", "pl": "place", "blvd": "boulevard",
                    "dr": "drive", "pkwy": "parkway", "ct": "court", "ln": "lane", "e": "east", "w": "west",
                    "n": "north", "s": "south"]
        let first = text.lowercased().split(separator: ",").first.map(String.init) ?? ""
        let cleaned = first.map { ($0.isLetter || $0.isNumber || $0 == "-" || $0 == " ") ? $0 : " " }
        let words = String(cleaned).split(separator: " ").prefix(3).map { w -> String in
            let s = String(w)
            if let a = abbr[s] { return a }
            if s.range(of: #"^(\d+)(st|nd|rd|th)$"#, options: .regularExpression) != nil { return String(s.prefix { $0.isNumber }) }
            return s
        }
        return words.joined(separator: " ")
    }
    /// "unit 4b" from "… Unit 4B" / "Apt – 1A"; nil when the text names none.
    static func unitKey(_ text: String) -> String? {
        guard let r = text.range(of: #"(?i)\b(unit|apt\.?)\s*[-–]?\s*([A-Z]?\d[\w-]*)"#, options: .regularExpression) else { return nil }
        let m = String(text[r]).lowercased()
        return m.split(whereSeparator: { " -–".contains($0) }).last.map(String.init)
    }
    /// The listing on our Re-rentals list this alert item is about: the same
    /// link first, else the same street (and unit, when the building has
    /// several). Lotteries and buildings have their own routes; nil for them.
    static func listing(for item: AlertPush.Item, in listings: [FeaturedListing]) -> FeaturedListing? {
        guard item.kind == "rerental" else { return nil }
        func norm(_ s: String) -> String {
            var u = s.lowercased()
            if let q = u.firstIndex(of: "?") { u = String(u[..<q]) }
            while u.hasSuffix("/") { u.removeLast() }
            return u.replacingOccurrences(of: "http://", with: "https://").replacingOccurrences(of: "://www.", with: "://")
        }
        if let url = item.url?.absoluteString, let hit = listings.first(where: { norm($0.href) == norm(url) }) { return hit }
        let key = streetKey(item.text)
        guard key.split(separator: " ").count >= 2, key.first?.isNumber == true else { return nil }
        let same = listings.filter { streetKey($0.address) == key }
        if same.count <= 1 { return same.first }
        if let unit = unitKey(item.text) {
            return same.first { ($0.title.flatMap(unitKey) ?? unitKey($0.address)) == unit } ?? same.first
        }
        return same.first
    }

    /// The real-time upsell only once we KNOW they don't pay: never on the
    /// default false before has_plus() answers, never to a StoreKit subscriber.
    static func offersRealtime(plusKnown: Bool, hasPlus: Bool, storeEntitled: Bool) -> Bool {
        plusKnown && !hasPlus && !storeEntitled
    }
    private var offersRealtime: Bool {
        // Signed out = known not to pay; signed in waits for has_plus().
        Self.offersRealtime(plusKnown: auth.plusKnown || !auth.isSignedIn, hasPlus: auth.hasPlus, storeEntitled: plus.entitled)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(push.title).font(.se(26, .bold)).foregroundStyle(SE.ink)
                        .accessibilityIdentifier("push-sheet-title")
                    // Without Plus every alert is the 8 AM round-up (2026-10-06),
                    // whatever the payload says (a pre-digest send has no flag).
                    if push.digest || offersRealtime {
                        Text(push.items.count == 1 ? String(localized: "From your 8 AM round-up. Tap through to apply on the agent's site.")
                                                   : String(localized: "\(push.items.count) from your 8 AM round-up. Tap one to see it on the agent's site."))
                            .font(.se(16)).foregroundStyle(SE.ink2)
                    } else {
                        Text(push.items.count == 1 ? String(localized: "Opened the minute it was posted. Tap through to apply on the agent's site.")
                                                   : String(localized: "\(push.items.count) opened the minute they were posted. Tap one to see it on the agent's site."))
                            .font(.se(16)).foregroundStyle(SE.ink2)
                    }
                    // The real-time offer is the SECOND card, the same size as a
                    // listing's (owner, 2026-10-06), right after the first item.
                    ForEach(Array(push.items.enumerated()), id: \.element.id) { i, item in
                        row(item)
                        if i == 0 && offersRealtime { realtimeCard }
                    }
                    Text("Change which boroughs you hear about under Profile → Alerts.")
                        .font(.se(14)).foregroundStyle(SE.ink3).padding(.top, 4)
                }
                .padding(20)
            }
            .background(SE.canvas)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .onAppear { Analytics.shared.track("push_open", ["items": push.items.count, "digest": push.digest]) }
        // A re-rental posted after the phone's copy of the list: fetch the
        // list once, so its address can open the listing here.
        .task {
            guard !refreshed, push.items.contains(where: { $0.kind == "rerental" && Self.listing(for: $0, in: store.featured.listings) == nil }) else { return }
            refreshed = true
            await store.refresh()
        }
        .sheet(isPresented: $showPlus) { PaywallView(source: "realtime") }
    }

    private var realtimeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SEBadge(text: String(localized: "Plus"), icon: "bolt.fill", fill: Color(hex: 0x5B21B6), ink: .white)
                Text("Real-time alerts").font(.se(15, .semibold)).foregroundStyle(SE.ink2)
            }
            Text("Get alerts the minute they open, not once a day").font(.se(20, .bold)).foregroundStyle(SE.ink)
                .fixedSize(horizontal: false, vertical: true)
            FreeMonthTag()
            Button {
                Analytics.shared.track("realtime_upsell_click", ["src": "push_sheet"])
                showPlus = true
            } label: {
                Text("Get real-time alerts").font(.se(18, .bold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 46).background(Color(hex: 0x5B21B6))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("push-realtime-upsell")
        }
        .padding(16)
        .seCard()
    }

    private func row(_ item: AlertPush.Item) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SEBadge(text: Self.kindLabel(item.kind), icon: item.kind == "lottery" ? "doc.text.fill" : "key.fill",
                        fill: SE.navy, ink: .white)
                if let boro = Self.boroughName(item.borough) { Text(boro).font(.se(15, .semibold)).foregroundStyle(SE.ink2) }
            }
            if let f = Self.listing(for: item, in: store.featured.listings) {
                // The address opens the listing's page in the app.
                Button {
                    Analytics.shared.track("push_item_in_app", ["kind": item.kind])
                    dismiss()
                    nav.push(.rerental(f))
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.text).font(.se(20, .bold)).foregroundStyle(SE.royalInk).underline()
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "chevron.right").font(.se(15, .bold)).foregroundStyle(SE.royalInk)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Opens the listing in Find A Crib"))
                .accessibilityIdentifier("push-item-in-app")
            } else {
                Text(item.text).font(.se(20, .bold)).foregroundStyle(SE.royalInk).fixedSize(horizontal: false, vertical: true)
            }
            if !item.detail.isEmpty {
                Text(item.detail).font(.se(15)).foregroundStyle(SE.ink2).fixedSize(horizontal: false, vertical: true)
            }
            if let url = item.url {
                Button {
                    Analytics.shared.track("push_item_open", ["kind": item.kind, "url": url.absoluteString])
                    if PushService.buildingBBL(in: url) != nil {
                        dismiss()
                        PushService.shared.open(url)
                    } else {
                        openURL(url)
                    }
                } label: {
                    Text(PushService.buildingBBL(in: url) != nil ? String(localized: "Open the building") : String(localized: "See it on their site ↗"))
                        .font(.se(17, .bold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 46).background(SE.royal)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("push-item-open")
            }
        }
        .padding(16)
        .seCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("push-item")
    }

    static func kindLabel(_ k: String) -> String {
        switch k { case "lottery": String(localized: "Lottery"); case "voucher": String(localized: "Voucher listing"); case "rerental": String(localized: "Rerental"); default: String(localized: "Alert") }
    }
    static func boroughName(_ code: String) -> String? {
        ["M": "Manhattan", "Bk": "Brooklyn", "Q": "Queens", "Bx": "Bronx", "SI": "Staten Island"][code]
    }
}

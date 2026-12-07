import MapKit
import SwiftUI

/// One listing on the Lotteries tab's map: whichever pane it came from.
enum ListingRef: Hashable, Identifiable {
    case lottery(LotteryFeed.Lottery)
    case rerental(FeaturedListing)
    case voucher(VoucherFeed.Listing)

    var id: String {
        switch self {
        case .lottery(let l): "l-\(l.id)"
        case .rerental(let f): "r-\(f.href)"
        case .voucher(let v): "v-\(v.id)"
        }
    }
    var coordinate: CLLocationCoordinate2D? {
        let ll: (Double?, Double?) = switch self {
        case .lottery(let l): (l.lat, l.lng)
        case .rerental(let f): (f.lat, f.lng)
        case .voucher(let v): (v.lat, v.lng)
        }
        guard let lat = ll.0, let lng = ll.1 else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }
    var title: String {
        switch self {
        case .lottery(let l): l.name
        case .rerental(let f): f.address.components(separatedBy: ",").first ?? f.address
        case .voucher(let v): v.address
        }
    }
    var subtitle: String {
        switch self {
        case .lottery(let l): [l.neighborhood, l.borough].compactMap { $0 }.joined(separator: ", ")
        case .rerental(let f): [f.borough, f.agent].compactMap { $0 }.joined(separator: " · ")
        case .voucher(let v): [Borough.name(v.borough), v.bedsText].compactMap { $0 }.joined(separator: " · ")
        }
    }
    /// "$1.9k", "$950".
    static func short(_ n: Int) -> String {
        n >= 1000 ? String(format: "$%.1fk", Double(n) / 1000).replacingOccurrences(of: ".0k", with: "k") : "$\(n)"
    }
    /// The pin's label: the lowest rent, or nil when none is published.
    ///
    /// A re-rental's rent is in the feed for about two in three; for the rest
    /// it is the cheapest row of the listing's unit table, as on its card.
    /// Before 2026-12-07 those pins said "Re-rental" (owner: "I should see
    /// prices, not the text rerentals").
    func price(units: [String: Qualify.Table]) -> String? {
        switch self {
        case .lottery(let l): return l.rent_low.map(Self.short)
        case .rerental(let f):
            if f.moneyKind == "rent", let lo = f.moneyLow { return Self.short(lo) }
            return units[f.href]?.units.compactMap(\.rent).min().map(Self.short)
        case .voucher(let v): return Self.short(v.rent_low)
        }
    }
    /// What the pin says when no rent is published.
    var noPriceWord: String {
        switch self {
        case .lottery: String(localized: "Lottery")
        default: String(localized: "Ask agent")
        }
    }
    var photo: URL? {
        switch self {
        case .lottery(let l): l.imageURLs.first ?? l.image.flatMap(URL.init(string:))
        case .rerental(let f): f.imageURLs.first
        case .voucher(let v): v.photoURL
        }
    }
    var route: Route {
        switch self {
        case .lottery(let l): .lottery(l)
        case .rerental(let f): .rerental(f)
        case .voucher(let v): .voucher(v)
        }
    }
}

/// The Lotteries tab's map (owner, 2026-12-06: "Each tab should give me the
/// ability to view the listing on a map based on the tab I'm on"): the pane's
/// own listings, as filtered on the list, as price pins. A pin opens a card;
/// the card opens the listing's page; a pull down puts the card away.
struct ListingsMapView: View {
    let title: String
    let items: [ListingRef]
    @Environment(AppNav.self) private var nav
    @State private var selected: ListingRef?
    @State private var camera: MapCameraPosition = .automatic
    private var qualify: Qualify { Qualify.shared }
    private let style = MapCardStyle.chosen

    private var pins: [(ref: ListingRef, at: CLLocationCoordinate2D)] {
        items.compactMap { r in r.coordinate.map { (r, $0) } }
    }

    var body: some View {
        Map(position: $camera, selection: Binding(get: { selected?.id }, set: { id in
            selected = items.first { $0.id == id }
            if let s = selected { Analytics.shared.track("listings_map_pin", ["kind": String(s.id.prefix(1))]) }
        })) {
            ForEach(pins, id: \.ref.id) { p in
                Annotation(p.ref.title, coordinate: p.at, anchor: .bottom) {
                    // No published rent: a quieter pin, so the prices lead.
                    let price = p.ref.price(units: qualify.units)
                    VStack(spacing: 5) {
                        if style == .bubble, selected?.id == p.ref.id {
                            MapCardBubble(ref: p.ref) { nav.push(p.ref.route) }
                                .transition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
                        }
                        Text(price ?? p.ref.noPriceWord)
                            .font(.se(13, .bold)).foregroundStyle(selected?.id == p.ref.id ? .white : (price == nil ? SE.ink2 : SE.ink))
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(selected?.id == p.ref.id ? SE.royal : SE.surface, in: Capsule())
                            .overlay(Capsule().strokeBorder(SE.lineSoft, lineWidth: 0.5))
                            .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
                            .accessibilityIdentifier("listings-map-pin")
                    }
                }
                .tag(p.ref.id)
                .annotationTitles(.hidden)
            }
        }
        .mapControls { MapUserLocationButton(); MapCompass() }
        .overlay(alignment: .bottom) {
            if let s = selected {
                card(s).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: selected?.id)
        .overlay(alignment: .top) {
            if pins.isEmpty {
                Text("None of these listings has a map location.")
                    .font(.se(15, .semibold)).foregroundStyle(SE.ink).padding(12)
                    .background(SE.surface, in: Capsule()).padding(.top, 12)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
        // The unit tables hold the rent for a re-rental whose feed row has none.
        .task { await qualify.loadUnits() }
        .onAppear {
            nav.hideTabBar = true
            Analytics.shared.track("listings_map_view", ["pins": pins.count])
        }
        .onDisappear { nav.settleTabBar() }
        .onChange(of: selected?.id) { _, _ in
            // The carousel and the bubble move the map to the listing.
            if style == .carousel || style == .bubble, let c = selected?.coordinate { withAnimation(.snappy) { look(at: c) } }
        }
        .task {
            guard MapCardStyle.focus else { return }
            try? await Task.sleep(for: .seconds(1.5))
            let pick = pins.first { $0.ref.title.contains("584 Gates") } ?? pins.first { $0.ref.photos.count >= 3 } ?? pins.first
            guard let pick else { return }
            look(at: pick.at)
            selected = pick.ref
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("listings-map")
    }

    /// Centre the map so the pin clears its card: above a bottom card, below a bubble.
    private func look(at c: CLLocationCoordinate2D) {
        let span = 0.034
        let shift = style == .bubble ? span * 0.22 : -span * 0.16
        camera = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: c.latitude + shift, longitude: c.longitude),
                                            span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)))
    }

    /// The selected pin's card, in the look `--map-card` asked for.
    @ViewBuilder private func card(_ s: ListingRef) -> some View {
        let open = { nav.push(s.route) }
        switch style {
        case .current:
            SwipeAwayCallout(onGone: { selected = nil }) { callout(s) }
                .id(s.id).padding(.horizontal, 14).padding(.bottom, 24)
        case .glassBar:
            SwipeAwayCallout(onGone: { selected = nil }) { MapCardGlassBar(ref: s, open: open) }
                .id(s.id).padding(.horizontal, 14).padding(.bottom, 20)
        case .poster:
            SwipeAwayCallout(onGone: { selected = nil }) { MapCardPoster(ref: s, open: open, close: { selected = nil }) }
                .id(s.id).padding(.horizontal, 14).padding(.bottom, 20)
        case .peekSheet:
            SwipeAwayCallout(onGone: { selected = nil }) { MapCardPeek(ref: s, open: open, close: { selected = nil }) }
                .id(s.id)
        case .carousel:
            MapCardCarousel(items: pins.map(\.ref), selected: $selected) { nav.push($0.route) }
                .padding(.bottom, 16)
        case .bubble:
            EmptyView()
        }
    }

    private func callout(_ r: ListingRef) -> some View {
        Button { nav.push(r.route) } label: {
            HStack(spacing: 12) {
                ZStack {
                    ImagePlaceholder()
                    if let u = r.photo { RemoteImage(url: u) }
                    else if let c = r.coordinate {
                        BuildingImage(building: Building(bbl: "map-" + r.id, b: "", a: "", z: nil, lat: c.latitude, lng: c.longitude))
                    }
                }
                .frame(width: 96, height: 96).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(r.price(units: qualify.units) ?? String(localized: "Rent not listed")).font(.se(19, .bold)).foregroundStyle(SE.ink)
                    Text(r.title).font(.se(16, .bold)).foregroundStyle(SE.ink).lineLimit(2)
                    Text(r.subtitle).font(.se(14)).foregroundStyle(SE.ink2).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .bold)).foregroundStyle(SE.ink3)
            }
            .padding(10)
            .background(SE.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("listings-map-card")
    }
}

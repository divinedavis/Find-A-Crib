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
    /// Every photo the listing came with, the lead first: the set its own
    /// card in the list pages through.
    var photos: [URL] {
        switch self {
        case .lottery(let l): l.imageURLs.isEmpty ? [l.image.flatMap(URL.init(string:))].compactMap { $0 } : l.imageURLs
        case .rerental(let f): f.imageURLs
        case .voucher(let v): v.photoURLs.isEmpty ? [v.photoURL].compactMap { $0 } : v.photoURLs
        }
    }
    var route: Route {
        switch self {
        case .lottery(let l): .lottery(l)
        case .rerental(let f): .rerental(f)
        case .voucher(let v): .voucher(v)
        }
    }

    // What the map's card adds to the pin (owner, 2026-12-07: "I want a
    // little more info on the cards"): the rent in full, the sizes, who can
    // apply by income, and how long a lottery stays open. Each comes from
    // where the list's card gets it, so the two never disagree.

    /// "$1,878", "$1,878+" for a range; nil when no rent is published.
    func rent(units: [String: Qualify.Table]) -> String? {
        switch self {
        case .lottery(let l): return CardText.rent(l.rent_low, l.rent_high)
        case .rerental(let f):
            if f.moneyKind == "rent", let lo = f.moneyLow { return CardText.rent(lo, f.moneyHigh) }
            let rows = (units[f.href]?.units ?? []).compactMap(\.rent)
            return CardText.rent(rows.min(), rows.max())
        case .voucher(let v): return CardText.rent(v.rent_low, v.rent_high)
        }
    }
    /// "Studio–2 bed", "Room".
    func size(units: [String: Qualify.Table]) -> String? {
        switch self {
        case .lottery(let l): CardText.beds(Set((l.beds ?? []).compactMap { LotteryFeed.bedCount($0) }))
        case .rerental(let f): CardText.beds(Qualify.bedrooms(f, rows: units[f.href]?.units ?? []))
        case .voucher(let v): v.room == true ? String(localized: "Room") : CardText.beds(v.sizes)
        }
    }
    /// "Income $73k–$198k", "Income up to $95k"; a voucher listing says it
    /// takes Section 8, which is its whole point.
    func income(units: [String: Qualify.Table]) -> String? {
        let range: String? = switch self {
        case .lottery(let l): CardText.income(l.income_min, l.income_max)
        case .rerental(let f):
            if let cap = f.income1pMax { CardText.income(Qualify.onePersonFloor(rows: units[f.href]?.units ?? []).flatMap { $0 < cap ? $0 : nil }, cap) }
            else if f.moneyKind == "income" { CardText.income(f.moneyLow, f.moneyHigh) }
            else { Qualify.incomeRange(rows: units[f.href]?.units ?? []).flatMap { CardText.income($0.low, $0.high) } }
        case .voucher: nil
        }
        if case .voucher = self { return String(localized: "Accepts Section 8") }
        guard let range else { return nil }
        // "Up to $95k" reads on its own in a box; after "Income" it is mid-sentence.
        let said = range.hasPrefix("$") ? range : range.prefix(1).lowercased() + range.dropFirst()
        return String(localized: "Income \(said)")
    }
    /// A lottery's days to its deadline: "22 days left", "Closes today".
    var daysLeft: Int? {
        if case .lottery(let l) = self { return LotteryFeed.daysLeft(l.closes) }
        return nil
    }
    var leftWord: String? {
        switch daysLeft {
        case 0?: String(localized: "Closes today")
        case 1?: String(localized: "Closes tomorrow")
        case let n? where n > 1: String(localized: "\(n) days left")
        default: nil
        }
    }
}

/// The order the map's cards go in (owner, 2026-12-18: "when someone is
/// swiping to other apartments can we prioritize the cards that are next to
/// each other on the map first?").
///
/// The row used to be in the list's order, so the next card could be across
/// the city and the map jumped there. Now it is a walk: the pin that was
/// tapped, then the pin nearest to it, then the nearest to that one that has
/// not had its turn, until every pin has. Each swipe is the shortest hop
/// there is left from where the map is.
enum MapWalk {
    /// The indices of `points` in walking order, starting at `start`.
    /// Two pins as near as each other keep the list's order.
    static func order(from start: Int, points: [CLLocationCoordinate2D]) -> [Int] {
        guard points.indices.contains(start) else { return Array(points.indices) }
        var left = Array(points.indices)
        left.remove(at: start)
        var walk = [start], here = points[start]
        walk.reserveCapacity(points.count)
        while !left.isEmpty {
            // A degree of longitude is shorter than one of latitude away
            // from the equator; without this "nearest" leans east and west.
            let squeeze = cos(here.latitude * .pi / 180)
            var best = 0, bestGap = Double.infinity
            for (slot, i) in left.enumerated() {
                let dLat = points[i].latitude - here.latitude, dLng = (points[i].longitude - here.longitude) * squeeze
                let gap = dLat * dLat + dLng * dLng
                if gap < bestGap { best = slot; bestGap = gap }
            }
            let next = left.remove(at: best)
            walk.append(next)
            here = points[next]
        }
        return walk
    }
}

/// The Lotteries tab's map (owner, 2026-12-06: "Each tab should give me the
/// ability to view the listing on a map based on the tab I'm on"): the pane's
/// own listings, as filtered on the list, as price pins. A pin opens the row
/// of cards at its own; a swipe sideways goes to the next listing and the map
/// follows; a card opens the listing's page; a pull down puts the row away.
struct ListingsMapView: View {
    let title: String
    let items: [ListingRef]
    @Environment(AppNav.self) private var nav
    @State private var selected: ListingRef?
    /// The cards in the row, nearest neighbours next to each other, starting
    /// at the pin last tapped (see MapWalk).
    @State private var row: [ListingRef] = []
    @State private var camera: MapCameraPosition = .automatic
    /// What the map shows now, to keep its zoom when it follows a card.
    @State private var region: MKCoordinateRegion?
    private var qualify: Qualify { Qualify.shared }

    private var pins: [(ref: ListingRef, at: CLLocationCoordinate2D)] {
        items.compactMap { r in r.coordinate.map { (r, $0) } }
    }

    var body: some View {
        Map(position: $camera, selection: Binding(get: { selected?.id }, set: { id in
            selected = items.first { $0.id == id }
            if let s = selected {
                Analytics.shared.track("listings_map_pin", ["kind": String(s.id.prefix(1))])
                row = Self.walk(from: s, among: pins)
                follow(s, swiped: false)
            }
        })) {
            ForEach(pins, id: \.ref.id) { p in
                Annotation(p.ref.title, coordinate: p.at, anchor: .bottom) {
                    // No published rent: a quieter pin, so the prices lead.
                    let price = p.ref.price(units: qualify.units)
                    Text(price ?? p.ref.noPriceWord)
                        .font(.se(13, .bold)).foregroundStyle(selected?.id == p.ref.id ? .white : (price == nil ? SE.ink2 : SE.ink))
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(selected?.id == p.ref.id ? SE.royal : SE.surface, in: Capsule())
                        .overlay(Capsule().strokeBorder(SE.lineSoft, lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
                        // The rent alone does not say which building: VoiceOver gets its name too.
                        .accessibilityValue(p.ref.title)
                        .accessibilityAddTraits(selected?.id == p.ref.id ? .isSelected : [])
                        .accessibilityIdentifier("listings-map-pin")
                }
                .tag(p.ref.id)
                .annotationTitles(.hidden)
            }
        }
        .mapControls { MapUserLocationButton(); MapCompass() }
        .overlay(alignment: .bottom) {
            // One row for as long as a listing is picked: it is not rebuilt
            // per pin, so it can slide from one card to the next.
            if selected != nil {
                ListingsMapCards(items: row, selected: $selected, open: { nav.push($0.route) },
                                 swiped: { follow($0, swiped: true) })
                    // A new walk is a new row, opened at its first card: the
                    // old one would slide through cards that changed places.
                    .id(row.first?.id)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: selected != nil)
        .onMapCameraChange(frequency: .onEnd) { region = $0.region }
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
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("listings-map")
    }

    /// The row for a tapped pin: that pin's card, then its neighbours.
    static func walk(from tapped: ListingRef, among pins: [(ref: ListingRef, at: CLLocationCoordinate2D)]) -> [ListingRef] {
        guard let start = pins.firstIndex(where: { $0.ref.id == tapped.id }) else { return pins.map(\.ref) }
        return MapWalk.order(from: start, points: pins.map(\.at)).map { pins[$0].ref }
    }

    /// Bring the picked listing's pin clear of the cards.
    ///
    /// A swipe goes to it at the zoom the map is at, coming down to the
    /// neighbourhood first if the whole city is showing, where the next pin
    /// would be one dot among forty. A tapped pin is already in view, so the
    /// map moves only when the cards would cover it.
    private func follow(_ r: ListingRef, swiped: Bool) {
        guard let c = r.coordinate else { return }
        var span = region?.span ?? MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
        if swiped {
            if span.latitudeDelta > 0.12 { span = MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05) }
        } else if let g = region {
            let fromTop = (g.center.latitude + g.span.latitudeDelta / 2 - c.latitude) / g.span.latitudeDelta
            if fromTop < 0.55 { return }
        } else { return }
        let centre = CLLocationCoordinate2D(latitude: c.latitude - span.latitudeDelta * 0.16, longitude: c.longitude)
        withAnimation(.snappy) { camera = .region(MKCoordinateRegion(center: centre, span: span)) }
    }
}

/// The map's cards, one per pin, in a row (owner, 2026-12-07, picked from
/// five looks: "I like 4"). The picked listing's card sits in the middle
/// with its neighbours showing at the edges; swiping sideways picks the next
/// one, which the map then goes to. Each card carries what the list's card
/// leads with: photo, rent, sizes, place, income, and a lottery's days left.
///
/// A card is two halves to the thumb (owner, 2026-12-18: "Allow the pictures
/// to be swipeable. If a user swipes on the part of the tile/card under the
/// picture it moves to the next tile"). A sideways swipe on the picked card's
/// photo pages that listing's photos and never moves the row, as on the
/// list's cards (PhotoSwipeGuard); anywhere else it goes to the next card. A
/// listing with one photo has nothing to page, so the whole card moves the row.
struct ListingsMapCards: View {
    let items: [ListingRef]
    @Binding var selected: ListingRef?
    let open: (ListingRef) -> Void
    let swiped: (ListingRef) -> Void
    /// The card in the middle of the row.
    @State private var at: String?
    @State private var width: CGFloat = 390
    @State private var pull: CGFloat = 0
    @State private var leaving = false
    /// The photo each card is on, by listing: kept here so a card that
    /// scrolls out of the row comes back on the photo it was left at.
    @State private var photoAt: [String: Int] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var qualify: Qualify { Qualify.shared }
    static let photoHeight: CGFloat = 132
    /// A phone shows one card and a sliver of the next; an iPad several.
    private var cardWidth: CGFloat { min(max(width - 72, 200), 360) }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 10) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, r in
                    card(r, number: i + 1).frame(width: cardWidth)
                }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, max(36, (width - cardWidth) / 2), for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $at, anchor: .center)
        .scrollClipDisabled()
        // As tall as its cards, not as tall as the map: a row of lazy cards
        // otherwise takes every point of height it is offered.
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .offset(y: pull)
        // Alongside the row's own scroll, not instead of it: sideways is the
        // row's, a pull down puts the cards away.
        .simultaneousGesture(pullDown)
        .onAppear { at = selected?.id }
        // A pin tapped while the row is up: go to its card.
        .onChange(of: selected?.id) { _, id in
            if let id, id != at { withAnimation(reduceMotion ? nil : .snappy) { at = id } }
        }
        // The row swiped: its middle card is the pick.
        .onChange(of: at) { _, id in
            guard let id, id != selected?.id, let r = items.first(where: { $0.id == id }) else { return }
            selected = r
            Analytics.shared.track("listings_map_swipe", ["kind": String(id.prefix(1))])
            swiped(r)
        }
        .accessibilityValue(leaving ? Text("Dismissed") : Text(""))
    }

    /// As SwipeAwayCallout does for a single card (owner, 2026-11-20: "it
    /// should animate off the screen and follow my thumb down"), but only
    /// for a pull that is mostly downward.
    private var pullDown: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { v in
                guard !leaving else { return }
                let down = v.translation.height
                pull = down > abs(v.translation.width) * 1.2 ? down : 0
            }
            .onEnded { v in
                guard !leaving else { return }
                guard pull > 60 || (pull > 0 && v.predictedEndTranslation.height > 140) else {
                    withAnimation(.spring(duration: 0.3)) { pull = 0 }
                    return
                }
                leaving = true
                Analytics.shared.track("map_callout_swipe", ["pulled": Int(pull)])
                if reduceMotion { selected = nil; return }
                withAnimation(.easeOut(duration: 0.22)) { pull = 560 } completion: { selected = nil }
            }
    }

    private func card(_ r: ListingRef, number: Int) -> some View {
        let units = qualify.units
        let picked = r.id == (at ?? selected?.id)
        let photos = GonePhotos.shared.live(r.photos)
        let photo = min(photoAt[r.id] ?? 0, max(photos.count - 1, 0))
        // A tap, not a Button: a button under a pull down still fires when the
        // finger lifts inside it, and opened the page instead of putting the
        // row away. A tap gives up as soon as the finger travels.
        return VStack(alignment: .leading, spacing: 0) {
            MapCardPhotos(ref: r, urls: photos, picked: picked,
                          page: Binding(get: { photo }, set: { photoAt[r.id] = $0 }))
                .frame(maxWidth: .infinity).frame(height: Self.photoHeight).clipped()
                .overlay(alignment: .topLeading) {
                    if let left = r.leftWord {
                        HStack(spacing: 4) {
                            Image(systemName: "clock.fill").font(.system(size: 10, weight: .bold))
                            Text(left).font(.se(12, .bold))
                        }
                        .foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 4)
                        // Amber in the last three days, as the list's deadline line.
                        .background((r.daysLeft ?? 99) <= 3 ? SE.warn : Color.black.opacity(0.6), in: Capsule())
                        .padding(8)
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(r.rent(units: units) ?? String(localized: "Rent not listed")).font(.se(19, .bold)).foregroundStyle(SE.ink)
                    Spacer(minLength: 6)
                    if let size = r.size(units: units) { Text(size).font(.se(13, .semibold)).foregroundStyle(SE.royalInk) }
                }
                Text(r.title).font(.se(15, .bold)).foregroundStyle(SE.ink).lineLimit(1)
                Text(r.subtitle).font(.se(13)).foregroundStyle(SE.ink2).lineLimit(1)
                HStack(alignment: .firstTextBaseline) {
                    // Always a line, so every card in the row is the same height.
                    Text(r.income(units: units) ?? " ").font(.se(13, .semibold)).foregroundStyle(SE.ink2).lineLimit(1)
                    Spacer(minLength: 6)
                    // Which card of the row this is. It sat on the photo until
                    // the photos could be swiped, where "8 of 43" now reads as
                    // the eighth photo.
                    if items.count > 1 {
                        Text("\(number) of \(items.count)").font(.se(12, .semibold)).foregroundStyle(SE.ink3)
                            .lineLimit(1).fixedSize()
                    }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
        }
        .background(SE.surface)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture { open(r) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        // The photos are one element with the card, so VoiceOver pages them
        // from it: swipe up or down on the card.
        .accessibilityValue(photos.count > 1 ? Text("Photo \(photo + 1) of \(photos.count)") : Text(""))
        .accessibilityAdjustableAction { dir in
            guard photos.count > 1 else { return }
            photoAt[r.id] = dir == .increment ? min(photo + 1, photos.count - 1) : max(photo - 1, 0)
        }
        // The picked card has the id; its neighbours at the edges have their own.
        .accessibilityIdentifier(picked ? "listings-map-card" : "listings-map-card-near")
    }
}

/// The photo half of one of the map's cards: the listing's photos, paged
/// sideways with dots like its card in the list; one photo, or the street at
/// its address, when that is all there is.
private struct MapCardPhotos: View {
    let ref: ListingRef
    /// The photos still on their server, lead first.
    let urls: [URL]
    /// The card in the middle of the row. Only it pages: a neighbour shows
    /// as a sliver at the edge, and a swipe that starts there is for the row.
    let picked: Bool
    @Binding var page: Int

    var body: some View {
        ZStack {
            ImagePlaceholder()
            if urls.count > 1 {
                TabView(selection: $page) {
                    ForEach(Array(urls.enumerated()), id: \.offset) { i, url in
                        RemoteImage(url: url).tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .allowsHitTesting(picked)
                // The row stays put while the thumb is on these photos, also
                // at the first and the last one.
                .background { if picked { PhotoSwipeGuard() } }
                // The rest of the picked card's photos load as it is picked,
                // so a swipe finds them ready; not every card's in the row.
                .task(id: picked) { if picked { RemotePhotos.shared.prefetch(Array(urls.dropFirst())) } }
                .onChange(of: page) { _, i in
                    if i == 1 { Analytics.shared.track("listings_map_photos_swipe", ["kind": String(ref.id.prefix(1)), "photos": urls.count]) }
                }
            } else if let u = urls.first {
                RemoteImage(url: u)
            } else if let c = ref.coordinate {
                BuildingImage(building: Building(bbl: "map-" + ref.id, b: "", a: "", z: nil, lat: c.latitude, lng: c.longitude))
            }
        }
    }
}

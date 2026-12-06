import SwiftUI
import MapKit

struct SearchHomeView: View {
    @Environment(DataStore.self) private var store
    @Environment(Activity.self) private var activity
    @Environment(AppNav.self) private var nav
    @Environment(AuthService.self) private var auth
    @AppStorage("lastQuery") private var lastQueryData: Data = Data()
    @State private var query = SearchQuery()
    @State private var showLocation = false
    @State private var showAlerts = false
    @State private var showAlertsSignIn = false
    @State private var showPlus = false
    @AppStorage(PlusBanner.dismissedKey) private var plusBannerDismissedAt: Double = 0
    @AppStorage(AlertsBanner.dismissedKey) private var alertsBannerDismissedAt: Double = 0
    @State private var showCity = false
    @State private var count = 0
    /// While the banner is behind the status bar the clock and battery draw
    /// white on it; once the form scrolls up under them, black again.
    @State private var bannerBehindStatusBar = true
    /// Only while Search's own page is what sits under the status bar: not
    /// under another tab, and not under a building page pushed on top.
    private var lightStatusBar: Bool {
        // Only a holiday's dark banner needs a white clock; an ordinary day's
        // Liquid Glass header is grey with dark type (2026-11-17).
        HolidayCalendar.today != nil && bannerBehindStatusBar && nav.tab == .search && nav.searchPath.isEmpty
    }

    var body: some View {
        // The banner runs up under the status bar and Dynamic Island (owner,
        // 2026-10-29: "extend the header past the dynamic island so we dont
        // see white at the top"). Inside a ScrollView a child cannot reach
        // the safe area itself, so the scroll view ignores the top edge and
        // the banner grows by the inset it would otherwise have sat below.
        GeometryReader { outer in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HeroBanner(topInset: outer.safeAreaInsets.top)
                        .retapTopAnchor()
                        .onGeometryChange(for: Bool.self) { g in
                            g.frame(in: .global).maxY > outer.safeAreaInsets.top
                        } action: { behind in
                            bannerBehindStatusBar = behind
                        }
                        .padding(.bottom, 22)


                    VStack(alignment: .leading, spacing: 18) {
                        // The alerts banner, first thing under the header (owner,
                        // 2026-11-29: "put it at the top under the header"). Was a
                        // "Sign up for lottery alerts" link under Search since
                        // 2026-10-14. New York only (every alert feed is NY), and
                        // gone once alerts are on — same rule as the Results pill.
                        if store.city.isNYC {
                            switch PlusBanner.pick(signedIn: auth.isSignedIn, plusKnown: auth.plusKnown, hasPlus: auth.hasPlus,
                                                   offersAlerts: LotteryFeed.shared.offersAlertsSignup, dismissedAt: plusBannerDismissedAt, alertsDismissedAt: alertsBannerDismissedAt) {
                            case .alerts:
                                AlertsBanner(buttonID: "search-lottery-alerts", dismissID: "search-lottery-alerts-dismiss") {
                                    Analytics.shared.track("alerts_open", ["signed_in": auth.isSignedIn, "src": "search"])
                                    if auth.isSignedIn { showAlerts = true } else { showAlertsSignIn = true }
                                }
                            case .plus:
                                PlusBanner(buttonID: "search-plus", dismissID: "search-plus-dismiss") { showPlus = true }
                                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                            case .none:
                                EmptyView()
                            }
                        }
                        // City first: it decides what the Location field can offer.
                        VStack(alignment: .leading, spacing: 10) {
                            SEFieldLabel(text: String(localized: "City"))
                            SEFieldBox {
                                HStack(spacing: 10) {
                                    Image(systemName: "building.2").font(.system(size: 18, weight: .bold)).foregroundStyle(SE.royalInk).accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(store.city.name).font(.se(19)).foregroundStyle(SE.ink)
                                        Text(store.loaded ? String(localized: "\(store.buildings.count.formatted()) \(store.city.statusLabel.lowercased()) buildings")
                                                          : String(localized: "Loading \(store.city.name)…"))
                                            .font(.se(13)).foregroundStyle(SE.ink3)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.down").font(.system(size: 13, weight: .bold)).foregroundStyle(SE.ink3)
                                }
                                .padding(.horizontal, 12).padding(.vertical, 6)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { showCity = true }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("city-field")
                            .accessibilityAddTraits(.isButton)
                            .accessibilityLabel("City: \(store.city.name)")
                        }

                        // Location
                        VStack(alignment: .leading, spacing: 10) {
                            SEFieldLabel(text: store.city.isNYC ? String(localized: "Location") : store.city.regionLabel)
                            // Not a Button: chips inside a Button label get flattened into
                            // one accessibility element, so their remove buttons vanish
                            // for VoiceOver and XCUITest. The box takes the tap instead.
                            SEFieldBox {
                                HStack(spacing: 10) {
                                    Image(systemName: "mappin").font(.system(size: 18, weight: .bold)).foregroundStyle(SE.royalInk).accessibilityHidden(true)
                                    if query.locations.isEmpty {
                                        Text(store.city.searchPlaceholder).font(.se(19)).foregroundStyle(SE.ink3)
                                        Spacer(minLength: 0)
                                    } else {
                                        ScrollView(.horizontal, showsIndicators: false) {
                                            HStack(spacing: 8) {
                                                ForEach(query.locations, id: \.self) { loc in
                                                    SEChip(text: loc.label) { query.locations.removeAll { $0 == loc } }
                                                }
                                            }
                                        }
                                    }
                                }
                                .padding(.horizontal, 12).padding(.vertical, 6)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { showLocation = true }
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("location-field")
                            .accessibilityAddTraits(.isButton)
                            .accessibilityLabel(query.locations.isEmpty ? String(localized: "Location") : String(localized: "Location: \(query.locationLabel(city: store.city.short))"))
                        }

                        // Bedrooms sits right under Location (owner, 2026-10-13): the
                        // two filters people set most before searching (58% / 55%).
                        // New York only, like Show — the size comes from its re-rental feed.
                        if store.city.hasNYCExtras {
                            VStack(alignment: .leading, spacing: 10) {
                                SEFieldLabel(text: String(localized: "Bedrooms"))
                                SESegmentRow(options: [(0, String(localized: "Studio")), (1, "1"), (2, "2"), (3, "3"), (4, "4+")], selection: $query.beds)
                                    .accessibilityIdentifier("beds-row")
                            }
                        }

                        SEPrimaryButton(title: String(localized: "Search \(count.formatted()) \(query.noun)")) { runSearch() }
                            .padding(.horizontal, 34)
                            .padding(.top, 6)
                            .accessibilityIdentifier("search-button")
                            .disabled(!store.loaded)

                        // Show and Bedrooms both read New York feeds — vouchers,
                        // lotteries and re-rentals. The other cities publish a
                        // register and nothing else, so offering those filters there
                        // would be offering a way to get zero results.
                        if store.city.hasNYCExtras {
                            // Show: multi-select. Every building here is rent-stabilized, so
                            // that box is the always-on baseline; the others narrow it.
                            VStack(alignment: .leading, spacing: 10) {
                                SEFieldLabel(text: String(localized: "Show"))
                                ShowChecklist(query: $query)
                            }
                        } else {
                            Text(store.city.sourceNote).font(.se(14)).foregroundStyle(SE.ink3)
                        }

                        // Price. Los Angeles publishes no rent at all — its source is
                        // an assessor roll — so the fields are not offered there
                        // rather than offered and filtering everything away.
                        if store.city.hasPrices {
                            VStack(alignment: .leading, spacing: 8) {
                                PriceRangeFields(minPrice: $query.minPrice, maxPrice: $query.maxPrice)
                                if !store.city.isNYC {
                                    Text("\(store.city.priceLabel) — what the register has on file, not an asking rent. Buildings with no rent on file are not shown when you set a price.")
                                        .font(.se(14)).foregroundStyle(SE.ink3)
                                } else {
                                    Text("Matches the ZIP's typical rent (HUD Small-Area Fair Market Rent, studio–2BR), not a building's actual rent.")
                                        .font(.se(14)).foregroundStyle(SE.ink3)
                                }
                            }
                        }
                    }
                    .readableColumn()
                    .padding(.horizontal, 16)

                    if !activity.recentSearches.isEmpty {
                        Text("Pick up where you left off:")
                            .font(.se(22, .bold)).foregroundStyle(SE.ink2)
                            .padding(.horizontal, 16).padding(.top, 34).padding(.bottom, 12)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(Array(activity.recentSearches.prefix(6).enumerated()), id: \.offset) { _, q in
                                    RecentSearchCard(query: q) {
                                        query = q
                                        nav.searchPath.append(.results(q))
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                    Color.clear.frame(height: 110)
                }
            }
            .background(SE.canvas)
            .ignoresSafeArea(.container, edges: .top)
            // Once the banner has scrolled away the form would run under the
            // clock with nothing behind it, so the status bar gets the white
            // backing it had before.
            .overlay(alignment: .top) {
                SE.canvas
                    .frame(height: outer.safeAreaInsets.top)
                    .opacity(bannerBehindStatusBar ? 0 : 1)
                    .animation(.easeOut(duration: 0.15), value: bannerBehindStatusBar)
                    .ignoresSafeArea(.container, edges: .top)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: lightStatusBar, initial: true) { _, light in StatusBarStyle.set(light: light) }
        .sheet(isPresented: $showAlerts) { AlertsSheet() }
        .sheet(isPresented: $showPlus) { PaywallView(source: "plus_banner") }
        .sheet(isPresented: $showAlertsSignIn, onDismiss: {
            if auth.isSignedIn { showAlerts = true }
        }) { EmailSignInView(offersSocialSignIn: true, forAlerts: true) }
        .sheet(isPresented: $showLocation) {
            LocationPickerView(selected: $query.locations, applyIntent: { query.apply($0) })
        }
        .sheet(isPresented: $showCity) {
            CityPickerView { c in
                // A scope from the old city cannot match anything in the new
                // one, and the New York-only flags have no data behind them
                // elsewhere, so both are cleared rather than silently emptying
                // the results.
                query.locations = []
                // $3,500 in New York is not $3,500 in Los Angeles, and outside
                // New York a carried-over price matched nothing at all — the
                // rent feeds are New York's. Start each city clean.
                query.minPrice = nil; query.maxPrice = nil
                query = query.sanitized(for: c)
                Analytics.shared.track("city_switch", ["from": store.city.id, "to": c.id, "city": c.id])
                Analytics.shared.city = c.id
                Task { await store.switchCity(to: c) }
            }
        }
        .onAppear {
            // The saved query may predate the city the app reopens in, so drop
            // anything that city cannot answer before it is counted.
            if query == SearchQuery(), let q = try? JSONDecoder().decode(SearchQuery.self, from: lastQueryData) {
                query = q.normalized.sanitized(for: store.city)
            }
            recount()
        }
        .onChange(of: query) { _, q in
            lastQueryData = (try? JSONEncoder().encode(q)) ?? Data()
            recount()
        }
        .onChange(of: store.loaded) { _, _ in recount() }
    }

    /// Counts on a background task; quick edits cancel the previous count
    /// (2026-10-02 — this was a scan of every building on the main thread on
    /// each change to the query).
    @State private var countTask: Task<Void, Never>?
    private func recount() {
        countTask?.cancel()
        guard store.loaded else { count = 0; return }
        let q = query
        countTask = Task {
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
            let n = await SearchEngine.countAsync(q, store: store)
            guard !Task.isCancelled else { return }
            count = n
        }
    }


    private func runSearch() {
        activity.recordSearch(query)
        nav.searchPath.append(.results(query))
    }
}

// MARK: - Price range

/// The rungs a price wheel snaps to.
///
/// Spaced the way rents actually cluster rather than evenly: $250 through the
/// band most of this corpus sits in, $500 above it, $1,000 at the top where a
/// tighter step would only make the wheel longer to spin. 0 is the sentinel for
/// the open end — "Any" below, "No max" above — because the model stores an
/// absent bound as nil and a wheel has to have a row for it.
enum PriceLadder {
    static let rungs: [Int] = {
        var v = [0]
        v += stride(from: 500, through: 2000, by: 250)
        v += stride(from: 2500, through: 5000, by: 500)
        v += stride(from: 6000, through: 10000, by: 1000)
        return v
    }()

    /// The ladder with a typed-in value spliced in, so a custom $1,830 does not
    /// silently snap to $1,750 the moment the wheel appears.
    static func rungs(including value: Int?) -> [Int] {
        guard let value, value > 0, !rungs.contains(value) else { return rungs }
        var v = rungs
        v.insert(value, at: v.firstIndex { $0 > value } ?? v.count)
        return v
    }

    static func label(_ v: Int, openEnd: String) -> String {
        v == 0 ? openEnd : Formatters.dollars(v)
    }
}

/// The min/max pair. Tapping either box opens one picker holding both bounds,
/// because the two numbers are only meaningful against each other — a min above
/// the max is not a filter, it is an empty result set, and only a control that
/// can see both can put them back in order.
struct PriceRangeFields: View {
    @Binding var minPrice: Int?
    @Binding var maxPrice: Int?
    @State private var editing: PriceBound?

    var body: some View {
        HStack(spacing: 16) {
            PriceField(label: String(localized: "Minimum price"), value: minPrice, placeholder: String(localized: "No min")) { editing = .low }
            PriceField(label: String(localized: "Maximum price"), value: maxPrice, placeholder: String(localized: "No max")) { editing = .high }
        }
        .sheet(item: $editing) { bound in
            PricePickerSheet(minPrice: $minPrice, maxPrice: $maxPrice, focus: bound)
        }
    }
}

enum PriceBound: String, Identifiable {
    case low, high
    var id: String { rawValue }
}

/// One box. Not a TextField any more: the number is entered on the wheel or on
/// the picker's Custom tab, so the box itself only has to show the current
/// value and take a tap. It keeps the identifier the field had when it was
/// editable in place, so existing UI tests still address the same element.
struct PriceField: View {
    let label: String
    let value: Int?
    let placeholder: String
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SEFieldLabel(text: label)
            Button(action: open) {
                SEFieldBox {
                    Text(value.map(Formatters.dollars) ?? placeholder)
                        .font(.se(20))
                        .foregroundStyle(value == nil ? SE.ink3 : SE.ink)
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("price-\(label)")
            .accessibilityLabel("\(label): \(value.map(Formatters.dollars) ?? placeholder)")
        }
    }
}

/// Both bounds on one sheet, docked at the bottom so the results count and the
/// rest of the form stay on screen while the wheel turns.
///
/// Two ways in, because they serve different people: the wheel is faster for
/// somebody feeling out a budget, and typing is the only sane route for an
/// exact figure. Which one you used last is remembered — a person who types
/// prices should not have to switch tabs every time.
struct PricePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var minPrice: Int?
    @Binding var maxPrice: Int?
    let focus: PriceBound

    @AppStorage("priceEntryMode") private var custom = false
    @State private var low = 0
    @State private var high = 0
    @State private var lowText = ""
    @State private var highText = ""
    @FocusState private var typing: PriceBound?

    // Frozen at onAppear, not derived from the bindings. Deriving them meant
    // that Done — which writes both bindings — handed the still-presented sheet
    // two new ladders, the wheels reloaded their rows mid-dismiss, and the app
    // hung there (31s to a lost XCUITest connection, no crash report, because
    // nothing crashed: the render loop simply never settled). The ladder only
    // has to accommodate the values the sheet opened with.
    @State private var lowRungs: [Int] = PriceLadder.rungs
    @State private var highRungs: [Int] = PriceLadder.rungs

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(SE.lineSoft)
            if custom { customEntry } else { wheels }
        }
        .background(SE.surface)
        .presentationDetents([.height(300)])
        .presentationDragIndicator(.hidden)
        // The map and the live result count behind the sheet are half the
        // reason to move a price at all, so they stay interactive.
        .presentationBackgroundInteraction(.enabled(upThrough: .height(300)))
        .onAppear {
            lowRungs = PriceLadder.rungs(including: minPrice)
            highRungs = PriceLadder.rungs(including: maxPrice)
            low = minPrice ?? 0
            high = maxPrice ?? 0
            lowText = minPrice.map(String.init) ?? ""
            highText = maxPrice.map(String.init) ?? ""
            if custom { typing = focus }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Picker("Price entry", selection: $custom) {
                Text("Increments").tag(false)
                Text("Custom").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("price-mode")
            .onChange(of: custom) { _, isCustom in
                // Carry the value across rather than resetting it: switching
                // tabs is a change of input method, not a change of mind.
                if isCustom {
                    lowText = low > 0 ? String(low) : ""
                    highText = high > 0 ? String(high) : ""
                    typing = focus
                } else {
                    typing = nil
                    low = Int(lowText.filter(\.isNumber)) ?? 0
                    high = Int(highText.filter(\.isNumber)) ?? 0
                }
            }
            Button("Done") { commit(); dismiss() }
                .font(.se(18, .bold))
                .foregroundStyle(SE.royalInk)
                .accessibilityIdentifier("price-done")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var wheels: some View {
        HStack(spacing: 0) {
            Picker("Minimum price", selection: $low) {
                ForEach(lowRungs, id: \.self) { Text(PriceLadder.label($0, openEnd: String(localized: "Any"))).tag($0) }
            }
            .pickerStyle(.wheel)
            .accessibilityIdentifier("price-wheel-min")
            Text("to").font(.se(18)).foregroundStyle(SE.ink2).accessibilityHidden(true)
            Picker("Maximum price", selection: $high) {
                ForEach(highRungs, id: \.self) { Text(PriceLadder.label($0, openEnd: String(localized: "No max"))).tag($0) }
            }
            .pickerStyle(.wheel)
            .accessibilityIdentifier("price-wheel-max")
        }
        .frame(maxHeight: .infinity)
    }

    private var customEntry: some View {
        VStack(spacing: 16) {
            HStack(spacing: 16) {
                typedField(String(localized: "Minimum price"), text: $lowText, placeholder: String(localized: "No min"), bound: .low)
                typedField(String(localized: "Maximum price"), text: $highText, placeholder: String(localized: "No max"), bound: .high)
            }
            // iPad floats the number pad OVER the top of this sheet: it covers
            // the Increments tab, and the way back to the wheel was gone for
            // anyone who typed a price (2026-09-23 — measured not hittable,
            // and a .keyboard toolbar does not exist for a floating pad).
            // These two sit under the fields, where the pad does not reach.
            HStack {
                Button("Use the wheel") { custom = false }
                    .font(.se(17, .semibold))
                    .foregroundStyle(SE.royalInk)
                    .accessibilityIdentifier("price-use-wheel")
                Spacer()
                Button("Done") { commit(); dismiss() }
                    .font(.se(17, .bold))
                    .foregroundStyle(SE.royalInk)
                    .accessibilityIdentifier("price-custom-done")
            }
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func typedField(_ label: String, text: Binding<String>, placeholder: String, bound: PriceBound) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SEFieldLabel(text: label)
            SEFieldBox {
                TextField(placeholder, text: text)
                    .font(.se(20))
                    .keyboardType(.numberPad)
                    .focused($typing, equals: bound)
                    .padding(.horizontal, 14)
                    .accessibilityIdentifier("price-custom-\(bound.rawValue)")
            }
        }
    }

    /// Nothing reaches the query until Done. A wheel fires onChange for every
    /// row it passes, and writing each one straight through would re-run the
    /// whole count for prices the person only scrolled over.
    ///
    /// An inverted range is resolved here rather than prevented on the wheel.
    /// Pushing the max up live as the min rolls past it was tried and does not
    /// work: a SwiftUI wheel whose selection is written from outside while the
    /// other wheel is being dragged accepts the first change and then stops
    /// tracking, so the ceiling lands one rung above where it started and the
    /// range is wrong in a new way. Swapping at commit is the version that is
    /// always right — $3,000 to $1,000 is a range whose ends are the same two
    /// numbers, and reading it back in order is what the person meant.
    private func commit() {
        var lo = custom ? Int(lowText.filter(\.isNumber)) ?? 0 : low
        var hi = custom ? Int(highText.filter(\.isNumber)) ?? 0 : high
        if lo > 0, hi > 0, lo > hi { swap(&lo, &hi) }
        minPrice = lo > 0 ? lo : nil
        maxPrice = hi > 0 ? hi : nil
    }
}

// MARK: - Recent search card

struct RecentSearchCard: View {
    @Environment(Activity.self) private var activity
    @Environment(DataStore.self) private var store
    let query: SearchQuery
    let open: () -> Void
    @State private var snapshot: UIImage?

    var body: some View {
        Button(action: open) {
            HStack(spacing: 0) {
                ZStack {
                    if let snapshot { FillImage(image: snapshot) }
                    else { SE.canvas }
                }
                .frame(width: 104, height: 140).clipped().contentShape(Rectangle())
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top) {
                        Text("\(query.normalized.hcrOnly ? "Lotteries" : (query.normalized.vouchersOnly ? "Voucher homes" : "Stabilized")) in")
                            .font(.se(22, .bold)).foregroundStyle(SE.royalInk).lineLimit(1).minimumScaleFactor(0.7)   // "Voucher homes in" clipped at 176 pt
                        Spacer()
                        Image(systemName: activity.isSearchSaved(query) ? "heart.fill" : "heart")
                            .font(.system(size: 20)).foregroundStyle(SE.royalInk)
                    }
                    Text(query.locationLabel(city: store.city.short)).font(.se(17)).foregroundStyle(SE.ink2).lineLimit(1)
                    Text(query.summary).font(.se(16)).foregroundStyle(SE.ink3).lineLimit(2)
                }
                .padding(12)
                .frame(width: 176, alignment: .leading)
            }
            .seCard()
        }
        .buttonStyle(.plain)
        .task { snapshot = await MapThumb.shared.image(for: query, store: store) }
    }
}

/// Small map thumbnails for the "pick up where you left off" rail.
actor MapThumb {
    static let shared = MapThumb()
    private var cache: [SearchQuery: UIImage] = [:]
    func image(for q: SearchQuery, store: DataStore) async -> UIImage? {
        if let c = cache[q] { return c }
        let region = await MapRegion.forQueryAsync(q, store: store)
        let o = MKMapSnapshotter.Options()
        o.region = region; o.size = CGSize(width: 208, height: 280)
        o.pointOfInterestFilter = .excludingAll
        guard let s = try? await MKMapSnapshotter(options: o).start() else { return nil }
        cache[q] = s.image
        return s.image
    }
}

enum MapRegion {
    static let nyc = MKCoordinateRegion(center: .init(latitude: 40.72, longitude: -73.95), span: .init(latitudeDelta: 0.35, longitudeDelta: 0.35))

    /// Where a city opens. Every fallback below goes through this: the map used
    /// to fall back to New York, so LA — where a plain search has no location
    /// and more than 500 results — opened on Manhattan (owner, 2026-09-19).
    static func of(_ city: City) -> MKCoordinateRegion {
        MKCoordinateRegion(center: .init(latitude: city.lat, longitude: city.lng),
                           span: .init(latitudeDelta: city.span, longitudeDelta: city.span))
    }

    @MainActor
    static func forQuery(_ q: SearchQuery, store: DataStore) -> MKCoordinateRegion {
        forQuery(q, buildings: store.buildings, city: store.city)
    }

    /// The same box, worked out on a background task: it is a pass over every
    /// building, which used to run on the main thread (2026-10-02).
    @MainActor
    static func forQueryAsync(_ q: SearchQuery, store: DataStore) async -> MKCoordinateRegion {
        let rows = store.buildings, city = store.city
        return await Task.detached(priority: .userInitiated) { forQuery(q, buildings: rows, city: city) }.value
    }

    nonisolated static func forQuery(_ q: SearchQuery, buildings: [Building], city: City) -> MKCoordinateRegion {
        if case .mapArea(let box)? = q.locations.first { return box.region }
        guard !q.locations.isEmpty else { return of(city) }
        var minLat = 90.0, maxLat = -90.0, minLng = 180.0, maxLng = -180.0, n = 0
        for b in buildings where q.locations.contains(where: { $0.matches(b) }) {
            minLat = min(minLat, b.lat); maxLat = max(maxLat, b.lat)
            minLng = min(minLng, b.lng); maxLng = max(maxLng, b.lng); n += 1
        }
        guard n > 0 else { return of(city) }
        return MKCoordinateRegion(center: .init(latitude: (minLat + maxLat) / 2, longitude: (minLng + maxLng) / 2),
                                  span: .init(latitudeDelta: max(0.01, (maxLat - minLat) * 1.2), longitudeDelta: max(0.01, (maxLng - minLng) * 1.2)))
    }
    static func fit(_ bs: [Building], city: City) -> MKCoordinateRegion {
        guard !bs.isEmpty else { return of(city) }
        var minLat = 90.0, maxLat = -90.0, minLng = 180.0, maxLng = -180.0
        for b in bs { minLat = min(minLat, b.lat); maxLat = max(maxLat, b.lat); minLng = min(minLng, b.lng); maxLng = max(maxLng, b.lng) }
        return MKCoordinateRegion(center: .init(latitude: (minLat + maxLat) / 2, longitude: (minLng + maxLng) / 2),
                                  span: .init(latitudeDelta: max(0.008, (maxLat - minLat) * 1.25), longitudeDelta: max(0.008, (maxLng - minLng) * 1.25)))
    }
}

// MARK: - Hero collage

/// StreetEasy opens on a photo collage around a brand card. Ours is built from
/// Look Around imagery of real NYC blocks — no stock photos, no licensing.
/// The banner at the top of Search (owner, 2026-09-22): Facebook's App Store
/// banner in Find A Crib's words and colours — a teal field with the wordmark
/// big and white in the middle and the city line under it. The floating badges
/// for what the app does came out on 2026-09-23. No photos:
/// the street-level mosaic that used to be here, and the pale card with
/// "This is where it starts", are gone. Nothing here taps.
///
/// It led with a re-rental photo for half a day on 2026-09-23 — borough badge,
/// tapping through to Re-rentals — and the owner asked for the wordmark back
/// the same afternoon.
struct HeroBanner: View {
    @Environment(DataStore.self) private var store
    /// On a holiday (owner, 2026-10-25: "theme the header on the main page…
    /// to any theme we have at the time") the field takes the splash's
    /// colour with a glow of the day's own, and the day's line sits under
    /// the city line, so the banner picks up where the splash left off.
    var holiday: Holiday? = HolidayCalendar.today
    /// The status-bar inset the banner now draws under; its lockup keeps to
    /// the 200 pt below it.
    var topInset: CGFloat = 0
    static let height: CGFloat = 200

    /// "Every rent-stabilized building in NYC" — the register's own word for
    /// what a building IS, without the qualifier the line has no room for
    /// ("Likely rent-stabilized (RSO)" -> "rent-stabilized").
    static func line(for city: City) -> String {
        String(localized: "Every \(city.registerWord) building in \(city.short)")
    }

    var body: some View {
        if holiday != nil { holidayBody } else { glassBody }
    }

    /// An ordinary day (Liquid Glass, owner 2026-11-17): a large title and
    /// the city line, left-aligned on the grouped grey, as Apple's own apps
    /// open. The teal gradient banner is kept for holidays only.
    private var glassBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Find A Crib")
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(SE.ink)
            Text(Self.line(for: store.city))
                .font(.system(size: 17))
                .foregroundStyle(SE.ink2)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, topInset + 18)
        .padding(.bottom, 6)
        .background(alignment: .bottom) { SE.canvas.frame(height: 900) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Find A Crib. \(Self.line(for: store.city))")
        .accessibilityIdentifier("hero-banner")
    }

    private var holidayBody: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                // Starts at 2F7A8A, not the lighter 3A8FA2: the city line in white
                // read below 4.5:1 on it (accessibility audit, 2026-10-02).
                if let holiday {
                    // Every holiday's field is dark (holidays.json "disc"),
                    // and the glow stays at the bottom edge, below the city
                    // line, so white type keeps its contrast.
                    holiday.background
                    RadialGradient(colors: [holiday.accentOnDark.opacity(0.35), .clear],
                                   center: .bottom, startRadius: 0, endRadius: max(w, h) * 0.8)
                } else {
                    LinearGradient(colors: [Color(hex: 0x2F7A8A), SE.royal, SE.navy],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
                // With the badges gone (owner, 2026-09-23) the mark has no
                // scatter to sit in, so it stacks with the words: one centred
                // lockup, mark over wordmark over city line.
                VStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 10).fill(SE.surface)
                        .frame(width: 46, height: 46)
                        .overlay(BrandMark().frame(width: 30, height: 30))
                        .rotationEffect(.degrees(-9))
                        .shadow(color: .black.opacity(0.22), radius: 6, y: 3)
                    VStack(spacing: 4) {
                    Text("Find A Crib")
                        .font(.se(min(46, w * 0.12), .black))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Text(Self.line(for: store.city))
                        .font(.se(15, .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    if let holiday {
                        HolidayLine(holiday: holiday, size: 11)
                            .padding(.top, 2)
                            .accessibilityIdentifier("hero-holiday")
                    }
                }
                .padding(.horizontal, 24)
                .position(x: w * 0.5, y: topInset + (h - topInset) * 0.5)
            }
        }
        .frame(height: Self.height + topInset)
        // Pulled down past the top, the scroll view shows what is above the
        // banner: more of its own field, not white. Matched to the gradient's
        // top-left stop on an ordinary day.
        .background(alignment: .bottom) {
            (holiday?.background ?? Color(hex: 0x2F7A8A)).frame(height: Self.height + topInset + 800)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Find A Crib. \(Self.line(for: store.city))\(holiday.map { ". \($0.name)" } ?? "")")
        .accessibilityIdentifier("hero-banner")
    }

}

/// The app icon's mark — three homes on the teal field — drawn in SwiftUI so it
/// scales. Same geometry as scripts/make_icon.py (1024 grid), flat here.
struct BrandMark: View {
    var body: some View {
        GeometryReader { g in
            let u = g.size.width / 1024
            let homes: [[CGPoint]] = [
                [CGPoint(x: 228, y: 566), CGPoint(x: 330, y: 440), CGPoint(x: 432, y: 566), CGPoint(x: 432, y: 760), CGPoint(x: 228, y: 760)],
                [CGPoint(x: 592, y: 546), CGPoint(x: 700, y: 412), CGPoint(x: 808, y: 546), CGPoint(x: 808, y: 760), CGPoint(x: 592, y: 760)],
                [CGPoint(x: 388, y: 470), CGPoint(x: 512, y: 316), CGPoint(x: 636, y: 470), CGPoint(x: 636, y: 760), CGPoint(x: 388, y: 760)],
            ]
            ZStack {
                RoundedRectangle(cornerRadius: 229 * u, style: .continuous)
                    .fill(RadialGradient(colors: [SE.brand, SE.brandRim], center: UnitPoint(x: 0.5, y: 0.44), startRadius: 0, endRadius: 800 * u))
                Path { p in
                    for h in homes {
                        p.move(to: CGPoint(x: h[0].x * u, y: h[0].y * u))
                        for pt in h.dropFirst() { p.addLine(to: CGPoint(x: pt.x * u, y: pt.y * u)) }
                        p.closeSubpath()
                    }
                }
                .fill(SE.surface)
                // the door, cut back to the field
                Path { p in
                    p.addRoundedRect(in: CGRect(x: 480 * u, y: 632 * u, width: 64 * u, height: 128 * u), cornerRadii: RectangleCornerRadii(topLeading: 32 * u, bottomLeading: 0, bottomTrailing: 0, topTrailing: 32 * u))
                }
                .fill(SE.brand)
            }
        }
    }
}


/// The Show checklist. Rent stabilized is fixed on (it is the dataset);
/// Accepting vouchers and HCR lotteries narrow it and can be combined.
struct ShowChecklist: View {
    @Binding var query: SearchQuery
    @Environment(DataStore.self) private var store
    var body: some View {
        // Every row below the first is fed by a New York source — the
        // AffordableHousing.com voucher feed and HousingSearch.ny.gov —
        // and SearchQuery.sanitized already switches
        // them off in another city. Offering a filter that can only ever
        // return nothing is worse than not offering it (owner, 2026-09-19).
        var rows: [SECheckList.Row] = [
            .init(title: store.city.statusLabel, subtitle: store.city.registerNote, isOn: .constant(true), locked: true)
        ]
        if store.city.hasNYCExtras {
            rows += [

                .init(title: String(localized: "Accepting vouchers"), subtitle: String(localized: "Section 8 / voucher-friendly buildings"), isOn: $query.vouchersOnly),
                .init(title: String(localized: "HCR lotteries & waitlists"), subtitle: String(localized: "Apply online at HousingSearch.ny.gov"), isOn: $query.hcrOnly),
            ]
        }
        // Here as well as in Filters (owner, 2026-10-25: "i dont see a filter
        // for apartments that are pest free"; it was only on the results
        // screen's Filters sheet). The same SearchQuery.hidePests, so the
        // two always agree. HPD citations exist only for New York.
        if store.city.isNYC {
            rows.append(.init(title: String(localized: "No pests"), subtitle: String(localized: "No HPD pest citations in 12 months"), isOn: $query.hidePests))
        }
        return SECheckList(rows: rows)
    }
}


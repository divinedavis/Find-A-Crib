import SwiftUI

/// A Section 8 listing's own page (owner, 2026-12-04: "Similar to rerentals,
/// we should allow the same functionality and features when someone touches
/// the voucher cards"). The re-rental page's layout and gestures: the photo
/// set fading into the page (swipe, "1 / 4", tap for full screen), the
/// address, chips, rent and size tiles, what accepting Section 8 means here,
/// the rent-stabilized building's record when the listing matched one, pull
/// to save, ⋯ for Directions and Share, and a floating bar with the rent and
/// View the listing on AffordableHousing.com. Everything comes from
/// vouchers.json; nothing is fetched here.
struct VoucherDetailView: View {
    let listing: VoucherFeed.Listing
    @Environment(AppNav.self) private var nav
    @Environment(DataStore.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var photo = 0
    @State private var showGallery = false

    static let heroHeight: CGFloat = 340
    /// The photos still on the agent's server (see GonePhotos).
    private var urls: [URL] { GonePhotos.shared.live(listing.photoURLs) }
    private var listingURL: URL? {
        URL(string: listing.url).flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero.readPull()
                VStack(alignment: .leading, spacing: 0) {
                    heading
                    chips.padding(.top, 12)
                    tiles.padding(.top, 16)
                    section("Using your voucher") { voucherNote }.padding(.top, 22)
                    if listing.stabilized == true { buildingSection.padding(.top, 22) }
                    Text("From AffordableHousing.com. Check the details with the landlord before you apply.")
                        .font(.se(13)).foregroundStyle(SE.ink3).padding(.top, 18)
                }
                .padding(.horizontal, 18)
                .padding(.top, -28)
                Color.clear.frame(height: 130)
            }
        }
        .ignoresSafeArea(edges: .top)
        // Pull the page down to save it, as on re-rentals and lotteries.
        .pullToSave(isSaved: SavedListings.shared.isSaved(.voucher, listing.id)) {
            SavedListings.shared.save(.voucher, key: listing.id, title: listing.address,
                                      subtitle: [String(localized: "Accepts Section 8"), listing.rentText + String(localized: "/mo")].joined(separator: " · "))
        } onUnsave: { SavedListings.shared.unsave(.voucher, key: listing.id) }
        .background(SE.canvas)
        .overlay(alignment: .bottom) { applyBar }
        .swipeBackEnabled()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let maps = Directions.url(address: listing.address, borough: Borough.name(listing.borough), lat: listing.lat, lng: listing.lng) {
                        Button { openURL(maps); Analytics.shared.track("voucher_directions", ["borough": listing.borough]) } label: {
                            Label(String(localized: "Directions"), systemImage: "arrow.triangle.turn.up.right.diamond")
                        }
                        .accessibilityIdentifier("voucher-page-directions")
                    }
                    // The app link alone, no message text (owner, 2026-12-06).
                    ShareLink(item: DeepLink.shareURL(voucher: listing.id)) {
                        Label(String(localized: "Share"), systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("voucher-page-share")
                } label: { barIcon("ellipsis") }
                .accessibilityLabel(Text("More"))
                .accessibilityIdentifier("voucher-page-more")
            }
        }
        .fullScreenCover(isPresented: $showGallery) {
            PhotoGalleryView(urls: urls, index: $photo) { setGallery(false) }
        }
        .onAppear {
            nav.hideTabBar = true
            Analytics.shared.track("voucher_page_view", ["borough": listing.borough, "photos": urls.count, "stabilized": listing.stabilized == true])
        }
        .onDisappear { nav.settleTabBar() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("voucher-page")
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
                    } else if let lat = listing.lat, let lng = listing.lng {
                        BuildingImage(building: Building(bbl: "lot-v-" + listing.id, b: "", a: "", z: nil, lat: lat, lng: lng))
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
            .accessibilityIdentifier("voucher-page-photos")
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
            Text([String(localized: "Section 8 listing"), Borough.name(listing.borough)].joined(separator: " · "))
                .font(.se(15, .semibold)).foregroundStyle(SE.ink3)
            Text(listing.address).font(.se(30, .bold)).foregroundStyle(SE.ink).lineLimit(3).minimumScaleFactor(0.75)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("voucher-page-address")
            Text([listing.unit.map { String(localized: "Apt \($0)") }, listing.cityLine].compactMap { $0 }.joined(separator: " · "))
                .font(.se(14)).foregroundStyle(SE.ink3).lineLimit(1).minimumScaleFactor(0.8)
            if let t = listing.title, !t.isEmpty {
                Text(verbatim: "“\(t)”").font(.se(15)).foregroundStyle(SE.ink2).padding(.top, 2)
            }
        }
    }

    private var chips: some View {
        HStack(spacing: 8) {
            SEBadge(text: String(localized: "Accepts Section 8"), icon: "checkmark.seal.fill", fill: SE.goodWash, ink: SE.goodInk)
            if listing.stabilized == true {
                SEBadge(text: String(localized: "Rent-stabilized"), icon: "building.2.fill", fill: SE.paleBlue, ink: SE.royalInk)
            }
        }
    }

    private var sizeText: String? {
        guard let b = listing.bedsText else { return listing.baths.map { String(localized: "\($0) ba") } }
        return [b, listing.baths.map { String(localized: "\($0) ba") }].compactMap { $0 }.joined(separator: " · ")
    }

    private var tiles: some View {
        HStack(spacing: 10) {
            tile(String(localized: "Rent"), listing.rentText, unit: String(localized: "/mo")).accessibilityIdentifier("voucher-page-rent")
            if let s = sizeText { tile(String(localized: "Size"), s, unit: "").accessibilityIdentifier("voucher-page-size") }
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

    // MARK: Sections

    /// What the badge means, and the city rule behind it (NYC Human Rights
    /// Law: refusing a renter for paying with a voucher is source-of-income
    /// discrimination; the Commission on Human Rights takes reports via 311).
    private var voucherNote: some View {
        Text("The landlord marked this listing as accepting Section 8 vouchers. In New York City a landlord or broker can't turn you down because you pay with a voucher or other rental help. If one does, report it to the NYC Commission on Human Rights by calling 311.")
            .font(.se(16)).foregroundStyle(SE.ink).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(SE.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .accessibilityIdentifier("voucher-page-note")
    }

    /// The rent-stabilized building's record: violations, complaints and rent
    /// history, on its own page in the app.
    @ViewBuilder private var buildingSection: some View {
        if let bbl = listing.bbl, store.byBBL[bbl] != nil {
            section("The building") {
                Button {
                    Analytics.shared.track("voucher_building_open", ["borough": listing.borough])
                    nav.push(.building(bbl))
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "building.2.fill").font(.system(size: 16, weight: .bold)).foregroundStyle(SE.royalInk)
                            .frame(width: 40, height: 40).background(SE.paleBlue, in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text("See the building's record").font(.se(17, .bold)).foregroundStyle(SE.ink)
                            Text("Rent-stabilized · violations, complaints, rent history").font(.se(14)).foregroundStyle(SE.ink2)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(SE.ink3)
                    }
                    .padding(14)
                    .background(SE.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("voucher-page-building")
            }
        }
    }

    private func section<C: View>(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.se(13, .semibold)).foregroundStyle(SE.ink3).textCase(.uppercase).kerning(0.5).padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    // MARK: Floating bar

    private var applyBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                (Text(listing.rentText).font(.se(19, .bold)).foregroundStyle(SE.ink)
                 + Text("/mo").font(.se(13, .semibold)).foregroundStyle(SE.ink3))
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(verbatim: "AffordableHousing.com").font(.se(13)).foregroundStyle(SE.ink2).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let url = listingURL {
                Button {
                    Analytics.shared.track("outbound", ["kind": "voucher_listing", "href": listing.url, "borough": listing.borough, "from": "voucher_page"])
                    openURL(url)
                } label: {
                    HStack(spacing: 6) {
                        Text("View listing").font(.se(18, .bold))
                        Image(systemName: "arrow.up.right").font(.system(size: 14, weight: .bold))
                    }
                    .foregroundStyle(.white).padding(.horizontal, 22).frame(height: 50)
                    .background(SE.royal, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("voucher-page-view")
            }
        }
        .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 8)
        .lightGlass(in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .padding(.horizontal, 12).padding(.bottom, 6)
    }
}

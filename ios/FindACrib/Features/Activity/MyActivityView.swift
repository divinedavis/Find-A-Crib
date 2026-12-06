import SwiftUI

struct MyActivityView: View {
    @Environment(DataStore.self) private var store
    @Environment(Activity.self) private var activity
    @Environment(AppNav.self) private var nav
    enum Pane: Hashable { case saved, searches, recent }
    @State private var pane: Pane = .saved

    var body: some View {
        VStack(spacing: 0) {
            NavyHeader {
                Text("My Activity").font(.se(36, .bold)).foregroundStyle(SE.ink)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 12)
            }
            SEUnderlineTabs(options: [(Pane.saved, String(localized: "Saved")), (.searches, String(localized: "Searches")), (.recent, String(localized: "Recent"))], selection: $pane)
                .padding(.horizontal, 16).padding(.top, 8).background(SE.canvas)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    switch pane {
                    case .saved: savedList
                    case .searches: searchesList
                    case .recent: recentList
                    }
                    Color.clear.frame(height: 120)
                }
                .readableColumn().padding(.top, 16)
                .retapTopAnchor()
            }
            .background(SE.canvas)
        }
        .background(SE.canvas)
        // A saved voucher listing opens from here even before the Lotteries
        // tab has loaded the voucher list.
        .task {
            if SavedListings.shared.items.contains(where: { $0.kind == .voucher }) && VoucherFeed.shared.all.isEmpty {
                await VoucherFeed.shared.load()
            }
        }
    }

    private var savedBuildings: [Building] { activity.saved.compactMap { store.byBBL[$0] } }
    private var recentBuildings: [Building] { activity.recentlyViewed.compactMap { store.byBBL[$0] } }

    /// Re-rentals and lotteries saved by pulling their page down (2026-12-01),
    /// above the saved buildings.
    @ViewBuilder private var savedListings: some View {
        let items = SavedListings.shared.items
        if !items.isEmpty {
            Text(items.count == 1 ? String(localized: "1 saved listing") : String(localized: "\(items.count) saved listings"))
                .font(.se(22, .bold)).padding(.horizontal, 16)
            VStack(spacing: 0) {
                ForEach(items) { it in
                    if it.id != items.first?.id { Divider() }
                    HStack(spacing: 12) {
                        Button { open(it) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: it.kind == .lottery ? "ticket.fill" : it.kind == .voucher ? "checkmark.seal.fill" : "key.fill").font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(SE.royalInk).frame(width: 40, height: 40).background(SE.paleBlue).clipShape(Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(it.title).font(.se(17, .bold)).foregroundStyle(SE.ink).lineLimit(1)
                                    Text(isPosted(it) ? it.subtitle : String(localized: "No longer posted")).font(.se(14)).foregroundStyle(SE.ink2).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("saved-listing")
                        Button { SavedListings.shared.remove(it) } label: {
                            Image(systemName: "heart.fill").font(.system(size: 18)).foregroundStyle(Color(hex: 0xE0457B)).frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Remove from saved"))
                    }
                    .padding(.vertical, 8)
                }
            }
            .padding(.horizontal, 16)
        }
    }
    private func rerental(_ it: SavedListings.Item) -> FeaturedListing? {
        it.kind == .rerental ? store.featured.listings.first { $0.href == it.key } : nil
    }
    private func lottery(_ it: SavedListings.Item) -> LotteryFeed.Lottery? {
        it.kind == .lottery ? LotteryFeed.shared.all.first { String($0.id) == it.key } : nil
    }
    private func voucher(_ it: SavedListings.Item) -> VoucherFeed.Listing? {
        it.kind == .voucher ? VoucherFeed.shared.all.first { $0.id == it.key } : nil
    }
    private func isPosted(_ it: SavedListings.Item) -> Bool {
        // Vouchers load with the Lotteries tab; until then, don't call a saved one gone.
        if it.kind == .voucher && VoucherFeed.shared.all.isEmpty { return true }
        return rerental(it) != nil || lottery(it) != nil || voucher(it) != nil
    }
    private func open(_ it: SavedListings.Item) {
        if let f = rerental(it) { nav.activityPath.append(.rerental(f)) }
        else if let l = lottery(it) { nav.activityPath.append(.lottery(l)) }
        else if let v = voucher(it) { nav.activityPath.append(.voucher(v)) }
    }

    @ViewBuilder private var savedList: some View {
        savedListings
        if savedBuildings.isEmpty && !SavedListings.shared.items.isEmpty {
            EmptyView()
        } else if savedBuildings.isEmpty {
            empty(String(localized: "No saved buildings yet"), String(localized: "Tap the heart on any building to keep it here."), cta: String(localized: "Start searching"))
        } else {
            Text("\(savedBuildings.count) saved").font(.se(22, .bold)).padding(.horizontal, 16)
            ForEach(savedBuildings) { BuildingCard(building: $0).padding(.horizontal, 16) }
        }
    }

    @ViewBuilder private var searchesList: some View {
        if activity.savedSearches.isEmpty {
            empty(String(localized: "No saved searches"), String(localized: "Save a search from the results screen and it lands here."), cta: String(localized: "Start searching"))
        } else {
            ForEach(activity.savedSearches) { s in
                Button { nav.activityPath.append(.results(s.query)) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "bell.fill").font(.system(size: 18)).foregroundStyle(SE.royalInk).frame(width: 40, height: 40).background(SE.paleBlue).clipShape(Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            Text(s.name).font(.se(20, .bold)).foregroundStyle(SE.royalInk).lineLimit(1)
                            Text(s.query.summary).font(.se(16)).foregroundStyle(SE.ink2).lineLimit(1)
                            Text("\(s.resultCount.formatted()) \(s.query.noun) · saved \(Formatters.long.string(from: s.createdAt))").font(.se(14)).foregroundStyle(SE.ink3)
                        }
                        Spacer()
                        Button { activity.deleteSearch(s.id) } label: {
                            Image(systemName: "trash").font(.system(size: 17)).foregroundStyle(SE.ink3).frame(width: 40, height: 40)
                        }.buttonStyle(.plain).accessibilityLabel("Delete saved search")
                    }
                    .padding(14).seCard().padding(.horizontal, 16)
                }.buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private var recentList: some View {
        if recentBuildings.isEmpty {
            empty(String(localized: "Nothing viewed yet"), String(localized: "Buildings you open show up here."), cta: String(localized: "Start searching"))
        } else {
            HStack {
                Text("Recently viewed").font(.se(22, .bold))
                Spacer()
                Button("Clear") { activity.clearRecents() }.font(.se(17, .semibold)).foregroundStyle(SE.royalInk)
            }.padding(.horizontal, 16)
            ForEach(recentBuildings) { b in
                Button { nav.activityPath.append(.building(b.bbl)) } label: {
                    HStack(spacing: 12) {
                        BuildingImage(building: b, size: CGSize(width: 300, height: 300)).frame(width: 96, height: 96)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(b.neighborhood).font(.se(15, .semibold)).foregroundStyle(SE.ink2).lineLimit(1)
                            Text(b.address).font(.se(20, .bold)).foregroundStyle(SE.royalInk).lineLimit(1)
                            if let e = store.estimate(b), e.count >= 3 { Text("\(Formatters.dollars(e[0]))–\(Formatters.dollars(e[2])) typical").font(.se(15)).foregroundStyle(SE.ink2) }

                            Text("\(b.u.map { "\($0) units" } ?? "") · \(b.openViolations) open violations").font(.se(14)).foregroundStyle(SE.ink3)
                        }
                        Spacer()
                        HeartButton(on: activity.isSaved(b.bbl)) { activity.toggleSaved(b.bbl) }
                    }
                    .padding(.trailing, 8).seCard().padding(.horizontal, 16)
                }.buttonStyle(.plain)
            }
        }
    }

    private func empty(_ title: String, _ sub: String, cta: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.se(22, .bold))
            Text(sub).font(.se(17)).foregroundStyle(SE.ink2)
            SEPrimaryButton(title: cta) { nav.tab = .search }
        }.padding(18).seCard().padding(.horizontal, 16)
    }
}

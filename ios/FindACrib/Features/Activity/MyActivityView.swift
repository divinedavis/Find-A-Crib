import SwiftUI

struct MyActivityView: View {
    @Environment(DataStore.self) private var store
    @Environment(Activity.self) private var activity
    @Environment(AppNav.self) private var nav
    enum Pane: Hashable { case saved, searches, recent }
    @State private var pane: Pane = .saved
    /// The search box over the saved list (SavedBuildingFinder).
    @State private var filter = ""
    /// What the on-device model picked for the last submitted search; nil =
    /// the word filter decides.
    @State private var modelPicked: [Building]?
    @State private var asking = false

    var body: some View {
        VStack(spacing: 0) {
            NavyHeader {
                Text("My Activity").font(.system(size: 34, weight: .bold)).foregroundStyle(SE.ink)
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
            }
            .background(SE.canvas)
        }
        .background(SE.canvas)
        .onAppear(perform: takeRequestedPane)
        .onChange(of: nav.activityPane) { _, _ in takeRequestedPane() }
        .onChange(of: filter) { _, _ in modelPicked = nil }
    }

    /// Siri's "show my saved searches" names the list to open.
    private func takeRequestedPane() {
        guard let p = nav.activityPane else { return }
        pane = p
        nav.activityPane = nil
    }

    /// Search pressed: the word filter already shows its list; on iOS 27 with
    /// Apple Intelligence the on-device model gets a turn (SavedBuildingFinder).
    private func askModel() {
        let q = filter, saved = savedBuildings
        guard SavedBuildingFinder.modelAvailable, !q.isEmpty else { return }
        asking = true
        Task {
            let picked = await SavedBuildingFinder.modelMatches(q, saved: saved)
            if filter == q { modelPicked = picked }
            asking = false
        }
    }

    private var shownSaved: [Building] {
        modelPicked ?? SavedBuildingFinder.textMatches(filter, in: savedBuildings)
    }

    private var savedBuildings: [Building] { activity.saved.compactMap { store.byBBL[$0] } }
    private var recentBuildings: [Building] { activity.recentlyViewed.compactMap { store.byBBL[$0] } }

    @ViewBuilder private var savedList: some View {
        if !SharedLinks.shared.items.isEmpty { SharedWithYouShelf() }
        if savedBuildings.isEmpty {
            empty(String(localized: "No saved buildings yet"), String(localized: "Tap the heart on any building to keep it here."), cta: String(localized: "Start searching"))
        } else {
            Text("\(savedBuildings.count) saved").font(.se(22, .bold)).padding(.horizontal, 16)
            if savedBuildings.count >= 2 { savedSearchField }
            let shown = shownSaved
            if shown.isEmpty {
                Text("None of your saved buildings match.").font(.se(16)).foregroundStyle(SE.ink2)
                    .padding(.horizontal, 16).accessibilityIdentifier("saved-search-empty")
            }
            ForEach(shown) { BuildingCard(building: $0).padding(.horizontal, 16) }
        }
    }

    private var savedSearchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(SE.ink3)
            TextField(String(localized: "Search your saved buildings"), text: $filter)
                .font(.se(17)).foregroundStyle(SE.ink)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit(askModel)
                .accessibilityIdentifier("saved-search-field")
            if asking { ProgressView().controlSize(.small) }
            if !filter.isEmpty {
                Button { filter = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(SE.ink3) }
                    .buttonStyle(.plain).accessibilityLabel(Text("Clear search"))
            }
        }
        .padding(.horizontal, 12).frame(minHeight: 44)
        .seCard().padding(.horizontal, 16)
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

import SharedWithYou
import SwiftUI

/// "Shared with You" on My Activity › Saved: buildings whose findacrib.com
/// links were sent to this person in Messages (SharedLinks). My Activity
/// only puts it on screen once there is one, so nobody is asked or told
/// anything.
struct SharedWithYouShelf: View {
    @Environment(AppNav.self) private var nav
    @Environment(DataStore.self) private var store
    @State private var buildings: [String: Building] = [:]
    private var links: SharedLinks { SharedLinks.shared }

    var body: some View {
        let rows = links.items.compactMap { item in buildings[item.bbl].map { (item, $0) } }
        VStack(alignment: .leading, spacing: 10) {
            if !rows.isEmpty {
                Text(SWHighlightCenter.highlightCollectionTitle)
                    .font(.se(22, .bold)).foregroundStyle(SE.ink)
                    .padding(.horizontal, 16)
                    .accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(rows, id: \.0.id) { item, b in card(item, b) }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shared-with-you-shelf")
        .task(id: links.items.map(\.bbl)) { await lookUp() }
    }

    private func lookUp() async {
        guard !links.items.isEmpty else { buildings = [:]; return }
        let all = await BuildingDirectory.nyc()
        buildings = Dictionary(links.items.compactMap { i in all[i.bbl].map { (i.bbl, $0) } }, uniquingKeysWith: { a, _ in a })
    }

    private func card(_ item: SharedLinks.Item, _ b: Building) -> some View {
        Button { open(b) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(b.address).font(.se(18, .bold)).foregroundStyle(SE.royalInk).lineLimit(1)
                Text("\(b.neighborhood), \(b.borough)").font(.se(15)).foregroundStyle(SE.ink2).lineLimit(1)
                if let h = item.highlight {
                    SharedAttribution(highlight: h).frame(height: 28)
                } else {
                    // --shared-demo only: no Messages history on a simulator.
                    Label("Shared in Messages", systemImage: "message.fill")
                        .font(.se(14)).foregroundStyle(SE.ink3)
                }
            }
            .padding(14)
            .frame(width: 240, alignment: .leading)
            .seCard()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shared-card")
    }

    private func open(_ b: Building) {
        Analytics.shared.track("shared_with_you_open", [:])
        // The building pages read the register the app is showing; a shared
        // link is always New York's.
        if store.city.isNYC { nav.activityPath.append(.building(b.bbl)); return }
        Task {
            await store.switchCity(to: .nyc)
            nav.activityPath.append(.building(b.bbl))
        }
    }
}

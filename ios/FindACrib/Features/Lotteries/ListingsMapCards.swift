import MapKit
import SwiftUI

/// Five looks for the card a map pin opens, built for the owner to choose
/// from (2026-12-07: "Give me 5 modern alternatives to the cards on the map").
/// `--map-card N` picks one; 0, or no flag, is the card as shipped. This is a
/// preview branch: only the chosen look goes to main.
enum MapCardStyle: Int {
    case current = 0, glassBar, poster, peekSheet, carousel, bubble

    static let chosen: MapCardStyle = {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--map-card"), i + 1 < a.count, let n = Int(a[i + 1]) else { return .current }
        return MapCardStyle(rawValue: n) ?? .current
    }()
    /// `--map-card-focus`: open on one listing, zoomed in, for screenshots.
    static let focus = CommandLine.arguments.contains("--map-card-focus")
}

/// What the richer cards say about a listing, beyond its name and pin price.
extension ListingRef {
    var photos: [URL] {
        switch self {
        case .lottery(let l): l.imageURLs.isEmpty ? [l.image.flatMap(URL.init(string:))].compactMap { $0 } : l.imageURLs
        case .rerental(let f): f.imageURLs
        case .voucher(let v): v.photoURLs
        }
    }
    @MainActor var rentLine: String {
        switch self {
        case .lottery(let l): return CardText.rent(l.rent_low, l.rent_high) ?? "Rent not listed"
        case .rerental(let f):
            if f.moneyKind == "rent", let r = CardText.rent(f.moneyLow, f.moneyHigh) { return r }
            let rows = Qualify.shared.units[f.href]?.units.compactMap(\.rent) ?? []
            return CardText.rent(rows.min(), rows.max()) ?? "Rent not listed"
        case .voucher(let v): return CardText.rent(v.rent_low, v.rent_high) ?? "Rent not listed"
        }
    }
    var bedsLine: String? {
        switch self {
        case .lottery(let l): CardText.beds(Set((l.beds ?? []).compactMap { LotteryFeed.bedCount($0) }))
        case .rerental(let f): f.beds
        case .voucher(let v): v.bedsText
        }
    }
    var incomeLine: String? {
        switch self {
        case .lottery(let l): CardText.income(l.income_min, l.income_max)
        case .rerental(let f): f.income1pMax.flatMap { CardText.income(nil, $0) }
        case .voucher: nil
        }
    }
    var kindWord: String {
        switch self {
        case .lottery: "Lottery"
        case .rerental: "Re-rental"
        case .voucher: "Voucher listing"
        }
    }
    var daysLeft: Int? {
        if case .lottery(let l) = self { return LotteryFeed.daysLeft(l.closes) }
        return nil
    }
    /// "14 days left", "Closes today".
    var leftWord: String? {
        switch daysLeft {
        case 0?: "Closes today"
        case 1?: "1 day left"
        case let n? where n > 1: "\(n) days left"
        default: nil
        }
    }
    /// "Apply by Mon, Dec 21".
    var applyBy: String? {
        guard case .lottery(let l) = self, let c = l.closes else { return nil }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "America/New_York")
        let out = DateFormatter(); out.setLocalizedDateFormatFromTemplate("EEEMMMd"); out.timeZone = f.timeZone
        return f.date(from: c).map { "Apply by " + out.string(from: $0) }
    }
    var urgent: Bool { (daysLeft ?? 99) <= 3 }
    /// "Studio–2 bed · Income $62k–$140k".
    var factsLine: String {
        [bedsLine, incomeLine.map { "Income " + $0 }].compactMap { $0 }.joined(separator: " · ")
    }
}

/// A listing's photo, the street outside when it has none.
struct MapCardPhoto: View {
    let ref: ListingRef
    var index = 0
    var body: some View {
        ZStack {
            ImagePlaceholder()
            if let u = ref.photos.indices.contains(index) ? ref.photos[index] : ref.photo { RemoteImage(url: u) }
            else if let c = ref.coordinate {
                BuildingImage(building: Building(bbl: "map-" + ref.id, b: "", a: "", z: nil, lat: c.latitude, lng: c.longitude))
            }
        }
        .clipped()
    }
}

/// The days-left chip: amber in the last three days.
private struct LeftChip: View {
    let ref: ListingRef
    var onPhoto = false
    var body: some View {
        if let w = ref.leftWord {
            HStack(spacing: 4) {
                Image(systemName: "clock.fill").font(.system(size: 10, weight: .bold))
                Text(verbatim: w).font(.se(12, .bold))
            }
            .foregroundStyle(onPhoto || ref.urgent ? .white : SE.royalInk)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(ref.urgent ? SE.warn : (onPhoto ? Color.black.opacity(0.55) : SE.paleBlue), in: Capsule())
        }
    }
}

// MARK: 1 · Glass bar

/// A slim bar of Liquid Glass: the map stays the picture, the card is a
/// label on it. One line each for rent, name and the facts.
struct MapCardGlassBar: View {
    let ref: ListingRef
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                MapCardPhoto(ref: ref).frame(width: 60, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(verbatim: ref.rentLine).font(.se(19, .bold)).foregroundStyle(SE.ink)
                        LeftChip(ref: ref)
                    }
                    Text(verbatim: ref.title).font(.se(15, .semibold)).foregroundStyle(SE.ink).lineLimit(1)
                    Text(verbatim: ref.factsLine.isEmpty ? ref.subtitle : ref.factsLine)
                        .font(.se(13)).foregroundStyle(SE.ink2).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 42, height: 42).background(SE.royal, in: Circle())
            }
            .padding(10)
            .lightGlass(in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("listings-map-card")
    }
}

// MARK: 2 · Photo poster

/// The photo is the card. Rent and name sit on it; the deadline rides the
/// top corner.
struct MapCardPoster: View {
    let ref: ListingRef
    let open: () -> Void
    let close: () -> Void
    var body: some View {
        // The photo sets the card's size; everything else is laid over it.
        MapCardPhoto(ref: ref).frame(maxWidth: .infinity).frame(height: 236)
            .overlay { LinearGradient(colors: [.clear, .black.opacity(0.2), .black.opacity(0.88)], startPoint: .top, endPoint: .bottom) }
            .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(verbatim: ref.rentLine).font(.se(28, .bold))
                    Text(verbatim: "/mo").font(.se(15, .semibold)).opacity(0.85)
                }
                Text(verbatim: ref.title).font(.se(17, .bold)).lineLimit(1)
                Text(verbatim: ref.subtitle).font(.se(14)).opacity(0.85).lineLimit(1)
                HStack(spacing: 6) {
                    ForEach([ref.bedsLine, ref.incomeLine.map { "Income " + $0 }].compactMap { $0 }, id: \.self) { t in
                        Text(verbatim: t).font(.se(12, .semibold))
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(.white.opacity(0.22), in: Capsule())
                    }
                }
                .padding(.top, 4)
            }
            .foregroundStyle(.white)
            .padding(16)
        }
        .overlay(alignment: .topLeading) { LeftChip(ref: ref, onPhoto: true).padding(12) }
        .overlay(alignment: .topTrailing) {
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 30, height: 30).background(.black.opacity(0.55), in: Circle())
            }
            .padding(10)
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: .black.opacity(0.3), radius: 14, y: 5)
        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .onTapGesture(perform: open)
        .accessibilityIdentifier("listings-map-card")
    }
}

// MARK: 3 · Peek sheet

/// A sheet that rises from the bottom edge, as in Apple Maps: a handle, a
/// strip of photos, the three facts and one button.
struct MapCardPeek: View {
    let ref: ListingRef
    let open: () -> Void
    let close: () -> Void
    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Capsule().fill(SE.line).frame(width: 38, height: 5).frame(maxWidth: .infinity).padding(.top, 8)
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: ref.title).font(.se(20, .bold)).foregroundStyle(SE.ink).lineLimit(2)
                    Text(verbatim: ref.subtitle).font(.se(14)).foregroundStyle(SE.ink2).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(SE.ink2)
                        .frame(width: 30, height: 30).background(SE.badge, in: Circle())
                }
            }
            if ref.photos.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(ref.photos.prefix(6).indices), id: \.self) { i in
                            MapCardPhoto(ref: ref, index: i).frame(width: 156, height: 108)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                }
                .scrollClipDisabled()
            } else {
                MapCardPhoto(ref: ref).frame(maxWidth: .infinity).frame(height: 124)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            HStack(spacing: 8) {
                tile("Rent", ref.rentLine)
                if let b = ref.bedsLine { tile("Size", b) }
                if let i = ref.incomeLine { tile("Income", i) }
            }
            if let by = ref.applyBy {
                HStack(spacing: 6) {
                    Image(systemName: "calendar").font(.system(size: 13, weight: .semibold))
                    Text(verbatim: [by, ref.leftWord].compactMap { $0 }.joined(separator: " · ")).font(.se(14, .semibold))
                }
                .foregroundStyle(ref.urgent ? SE.warnInk : SE.ink2)
            }
            Button(action: open) {
                Text(verbatim: "See the \(ref.kindWord.lowercased())").font(.se(17, .bold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 50)
                    .background(SE.royal, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .accessibilityIdentifier("listings-map-card")
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
        .background {
            shape.fill(SE.surface).shadow(color: .black.opacity(0.3), radius: 16, y: -2).ignoresSafeArea(edges: .bottom)
        }
    }

    private func tile(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: label).font(.se(12, .semibold)).foregroundStyle(SE.ink3)
            Text(verbatim: value).font(.se(16, .bold)).foregroundStyle(SE.ink).lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
        .background(SE.canvas, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: 4 · Swipe carousel

/// Every pin's card in one row. Swipe sideways and the map follows to the
/// next listing; the neighbours peek in from the edges.
struct MapCardCarousel: View {
    let items: [ListingRef]
    @Binding var selected: ListingRef?
    let open: (ListingRef) -> Void
    @State private var at: String?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 10) {
                ForEach(items) { r in
                    card(r)
                        .containerRelativeFrame(.horizontal) { w, _ in w - 72 }
                        .id(r.id)
                }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, 36, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $at)
        .frame(height: 258)
        .onAppear { at = selected?.id }
        .onChange(of: selected?.id) { _, id in if id != at { withAnimation(.snappy) { at = id } } }
        .onChange(of: at) { _, id in
            if id != selected?.id, let r = items.first(where: { $0.id == id }) { selected = r }
        }
    }

    private func card(_ r: ListingRef) -> some View {
        Button { open(r) } label: {
            VStack(alignment: .leading, spacing: 0) {
                MapCardPhoto(ref: r).frame(maxWidth: .infinity).frame(height: 132)
                    .overlay(alignment: .topLeading) { LeftChip(ref: r, onPhoto: true).padding(8) }
                    .overlay(alignment: .bottomTrailing) {
                        if let i = items.firstIndex(of: r) {
                            Text(verbatim: "\(i + 1) of \(items.count)").font(.se(11, .bold)).foregroundStyle(.white)
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(.black.opacity(0.55), in: Capsule()).padding(8)
                        }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: r.rentLine).font(.se(19, .bold)).foregroundStyle(SE.ink)
                        Spacer(minLength: 6)
                        if let b = r.bedsLine { Text(verbatim: b).font(.se(13, .semibold)).foregroundStyle(SE.royalInk) }
                    }
                    Text(verbatim: r.title).font(.se(15, .bold)).foregroundStyle(SE.ink).lineLimit(1)
                    Text(verbatim: r.subtitle).font(.se(13)).foregroundStyle(SE.ink2).lineLimit(1)
                    if let i = r.incomeLine { Text(verbatim: "Income " + i).font(.se(13, .semibold)).foregroundStyle(SE.ink2).lineLimit(1) }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
            }
            .background(SE.surface)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("listings-map-card")
    }
}

// MARK: 5 · Pin bubble

/// The card grows out of the pin itself, so there is no doubt which
/// building it is about, and the bottom of the map stays clear.
struct MapCardBubble: View {
    let ref: ListingRef
    let open: () -> Void
    var body: some View {
        VStack(spacing: -1) {
            VStack(alignment: .leading, spacing: 0) {
                MapCardPhoto(ref: ref).frame(width: 236, height: 124)
                    .overlay(alignment: .topLeading) { LeftChip(ref: ref, onPhoto: true).padding(8) }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: ref.rentLine).font(.se(18, .bold)).foregroundStyle(SE.ink)
                        Spacer(minLength: 6)
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(SE.ink3)
                    }
                    Text(verbatim: ref.title).font(.se(14, .bold)).foregroundStyle(SE.ink).lineLimit(1)
                    Text(verbatim: ref.factsLine.isEmpty ? ref.subtitle : ref.factsLine)
                        .font(.se(12)).foregroundStyle(SE.ink2).lineLimit(1)
                }
                .padding(.horizontal, 11).padding(.vertical, 9)
            }
            .frame(width: 236)
            .background(SE.surface)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            Tail().fill(SE.surface).frame(width: 22, height: 11)
        }
        .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        .onTapGesture(perform: open)
        .accessibilityIdentifier("listings-map-card")
    }

    private struct Tail: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY), control: CGPoint(x: r.midX, y: r.maxY * 2))
            p.closeSubpath()
            return p
        }
    }
}

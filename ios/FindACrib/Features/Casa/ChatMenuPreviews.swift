import SwiftUI

/// PREVIEW, not reachable in the app (owner, 2027-01-02, with a screenshot
/// of the hold menu: "can you give me 5 modern alternatives to this
/// feature"). Five other shapes for what holding a message opens, each
/// doing everything today's menu does: the six reactions and Reply, Copy,
/// Details, Delete for you, then Report and Block (or Unsend on your own).
/// Picked for a screenshot with `--chat-menu <style>`.
///
///   sheet   a card that rises from the bottom, big rows under the thumb
///   pill    one small bar over the message: reactions, Reply, Copy, ⋯
///   tiles   the actions as a grid of squares instead of a list
///   glass   Apple's own context-menu shape: grouped glass cards
///   bar     the title bar turns into the actions; the message is outlined
extension MessageMenu {
    static let previewStyle: String? = {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--chat-menu"), a.indices.contains(i + 1) else { return nil }
        return a[i + 1]
    }()

    private var theme: ChatTheme { ChatTheme.current }
    private var message: BuildingChat.Message { target.message }
    private var myReaction: String? { chat.reactions(on: message.id).first(where: \.mine)?.emoji }
    private var isMine: Bool { message.mine && message.text != nil }

    /// Where the held bubble sits, in the menu's own space.
    private func spot(_ g: GeometryProxy) -> CGRect {
        if target.frame == .zero { return CGRect(x: 16, y: g.size.height * 0.35, width: 240, height: 44) }
        let o = g.frame(in: .global).origin
        return target.frame.offsetBy(dx: -o.x, dy: -o.y)
    }

    private func backdrop(blur: Bool, dim: Double) -> some View {
        Rectangle().fill(blur ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(Color.clear))
            .overlay(Color.black.opacity(dim))
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture(perform: close)
            .accessibilityLabel(String(localized: "Close"))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("chat-hold-menu")
    }

    private var bubbleText: some View {
        Text(message.text ?? String(localized: "Sent before this phone joined, so it can't be read here"))
            .font(.sized(17, upTo: 1.6)).foregroundStyle(isMine ? theme.mineText.color : theme.theirsText.color)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 14).padding(.vertical, 9)
    }

    private var bubbleFill: AnyShapeStyle { isMine ? AnyShapeStyle(theme.mine) : AnyShapeStyle(theme.theirs.color) }

    /// The bubble again, where it sits in the room, so it stays bright while the room dims.
    private func bubbleInPlace(_ r: CGRect, ring: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return bubbleText
            .frame(width: r.width, height: r.height, alignment: .leading)
            .background(bubbleFill, in: shape)
            .overlay { if ring { shape.stroke(theme.accentInk.color, lineWidth: 2.5).padding(-4) } }
            .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
            .position(x: r.midX, y: r.midY)
            .allowsHitTesting(false)
    }

    /// The bubble as a card of its own, for the menus that lift it out of the room.
    private var bubbleCard: some View {
        bubbleText.lineLimit(TextSize.shared.isAccessibility ? 4 : 8)
            .background(bubbleFill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .frame(maxWidth: 300, alignment: message.mine ? .trailing : .leading)
    }

    private func run(_ a: Action) { close(); a.run() }
    private func ink(_ a: Action) -> Color { a.role == .destructive ? SE.badInk : SE.ink }

    /// Something that floats just over the bubble, or under it when there is no room above.
    private func floatY(_ r: CGRect, height: CGFloat, top: CGFloat) -> CGFloat {
        let above = r.minY - height - 10
        return above >= top ? above : r.maxY + 10
    }

    // MARK: 1. Sheet

    func sheetStyle(_ g: GeometryProxy) -> some View {
        let rowH = TextSize.shared.length(52, upTo: 1.4)
        let sheetH = 26 + (message.text != nil ? 66 : 0) + CGFloat(actions.count) * rowH + 8
        var r = spot(g)
        // A message low in the room rides up to sit just over the sheet.
        if r.maxY > g.size.height - sheetH - 14 { r.origin.y = max(8, g.size.height - sheetH - 14 - r.height) }
        let card = UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)
        return ZStack(alignment: .bottom) {
            backdrop(blur: false, dim: 0.32)
            bubbleInPlace(r)
            VStack(spacing: 0) {
                Capsule().fill(SE.line).frame(width: 38, height: 5).padding(.top, 9).padding(.bottom, 12)
                if message.text != nil {
                    HStack(spacing: 0) {
                        ForEach(BuildingChat.quickReactions, id: \.self) { e in
                            emojiButton(e, m: message, current: myReaction)
                                .padding(4).background(Circle().fill(SE.canvas))
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.horizontal, 10).padding(.bottom, 14)
                    Rectangle().fill(SE.lineSoft).frame(height: 1)
                }
                ForEach(actions) { a in
                    Button(role: a.role) { run(a) } label: {
                        HStack(spacing: 14) {
                            Image(systemName: a.icon).font(.sizedSymbol(16, .medium))
                                .frame(width: 36, height: 36)
                                .background(Circle().fill(a.role == .destructive ? SE.badInk.opacity(0.10) : SE.canvas))
                            Text(a.title).font(.sized(17, upTo: 1.4)).lineLimit(1).minimumScaleFactor(0.7)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(ink(a))
                        .padding(.horizontal, 20).frame(height: rowH).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityIdentifier(a.id)
                }
            }
            .padding(.bottom, 8)
            .frame(maxWidth: 560)
            .background { card.fill(SE.surface).shadow(color: .black.opacity(0.18), radius: 18, y: -4).ignoresSafeArea(edges: .bottom) }
        }
        .transition(.opacity)
    }

    // MARK: 2. Pill

    func pillStyle(_ g: GeometryProxy) -> some View {
        let r = spot(g)
        let quick = actions.filter { ["chat-menu-reply", "chat-menu-copy"].contains($0.id) }
        let rest = actions.filter { a in !quick.contains { $0.id == a.id } }
        let barY = floatY(r, height: 50, top: 70)
        let rowH = TextSize.shared.length(44, upTo: 1.4)
        let restH = CGFloat(rest.count) * rowH + 12
        // The rest of the actions open under the message, or over the bar when the message is low.
        let under = (barY < r.minY ? r.maxY : barY + 50) + 10
        let restY = under + restH < g.size.height - 8 ? under : min(barY, r.minY) - restH - 10
        return ZStack(alignment: .top) {
            backdrop(blur: false, dim: 0.18)
            bubbleInPlace(r)
            HStack(spacing: 2) {
                if message.text != nil {
                    ForEach(BuildingChat.quickReactions.prefix(4), id: \.self) { e in emojiButton(e, m: message, current: myReaction) }
                    Rectangle().fill(SE.line).frame(width: 1, height: 24).padding(.horizontal, 5)
                }
                ForEach(quick) { a in
                    Button { run(a) } label: {
                        Image(systemName: a.icon).font(.system(size: 18, weight: .medium)).foregroundStyle(SE.ink).frame(width: 40, height: 40)
                    }
                    .buttonStyle(.plain).accessibilityLabel(a.title).accessibilityIdentifier(a.id)
                }
                Button { withAnimation(.snappy) { more.toggle() } } label: {
                    Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold)).foregroundStyle(SE.ink)
                        .frame(width: 40, height: 40).background(Circle().fill(more ? SE.canvas : .clear))
                }
                .buttonStyle(.plain).accessibilityLabel(String(localized: "More")).accessibilityIdentifier("chat-menu-more")
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(Capsule().fill(SE.surface).shadow(color: .black.opacity(0.2), radius: 14, y: 4))
            .frame(maxWidth: .infinity, alignment: message.mine ? .trailing : .leading)
            .padding(.horizontal, 12)
            .offset(y: barY)
            if more {
                VStack(spacing: 0) {
                    ForEach(rest) { a in
                        Button(role: a.role) { run(a) } label: {
                            Label(a.title, systemImage: a.icon).font(.sized(16, upTo: 1.4)).lineLimit(1).minimumScaleFactor(0.7)
                                .foregroundStyle(ink(a))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16).frame(height: rowH).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityIdentifier(a.id)
                    }
                }
                .padding(.vertical, 6)
                .frame(width: 230)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(SE.surface).shadow(color: .black.opacity(0.2), radius: 14, y: 4))
                .frame(maxWidth: .infinity, alignment: message.mine ? .trailing : .leading)
                .padding(.horizontal, 12)
                .offset(y: restY)
                .transition(.scale(scale: 0.9, anchor: .top).combined(with: .opacity))
            }
        }
        .transition(.opacity)
    }

    // MARK: 3. Tiles

    func tilesStyle(_ g: GeometryProxy) -> some View {
        let r = spot(g)
        let tileH = TextSize.shared.length(74, upTo: 1.4)
        let rows = CGFloat((actions.count + 2) / 3)
        let gridH = rows * tileH + (rows - 1) * 8 + 24 + 26
        let bubbleH = min(max(r.height, 40), 220)
        let need = 60 + bubbleH + 10 + gridH
        let top = min(max(r.minY - 60, g.safeAreaInsets.top + 8), max(g.safeAreaInsets.top + 8, g.size.height - need - 12))
        return ZStack(alignment: .top) {
            backdrop(blur: true, dim: 0.15)
            VStack(alignment: message.mine ? .trailing : .leading, spacing: 10) {
                emojiBar(message, current: myReaction)
                bubbleCard
                VStack(alignment: .leading, spacing: 8) {
                    Text(message.at.formatted(.dateTime.weekday(.abbreviated).hour().minute()).uppercased())
                        .font(.sized(12, .semibold, upTo: 1.4)).foregroundStyle(SE.ink3).padding(.leading, 4)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(actions) { a in
                            Button(role: a.role) { run(a) } label: {
                                VStack(spacing: 7) {
                                    Image(systemName: a.icon).font(.sizedSymbol(20, .medium))
                                    Text(a.title).font(.sized(12.5, .semibold, upTo: 1.3)).lineLimit(2).minimumScaleFactor(0.8)
                                        .multilineTextAlignment(.center)
                                }
                                .foregroundStyle(ink(a))
                                .padding(.horizontal, 4)
                                .frame(maxWidth: .infinity).frame(height: tileH)
                                .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(a.role == .destructive ? SE.badInk.opacity(0.09) : SE.canvas))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityIdentifier(a.id)
                        }
                    }
                }
                .padding(12)
                .frame(width: min(TextSize.shared.length(300, upTo: 1.2), g.size.width - 32))
                .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(SE.surface).shadow(color: .black.opacity(0.15), radius: 14, y: 4))
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: message.mine ? .trailing : .leading)
            .padding(.top, top)
        }
        .transition(.opacity)
    }

    // MARK: 4. Glass

    func glassStyle(_ g: GeometryProxy) -> some View {
        let r = spot(g)
        let groups = [actions.filter { ["chat-menu-reply", "chat-menu-copy"].contains($0.id) },
                      actions.filter { ["chat-menu-details", "chat-menu-delete"].contains($0.id) },
                      actions.filter { $0.role == .destructive }].filter { !$0.isEmpty }
        let rowH = TextSize.shared.length(44, upTo: 1.4)
        let menuH = CGFloat(actions.count) * rowH + CGFloat(groups.count - 1) * 8
        let bubbleH = min(max(r.height, 40), 220)
        let need = 60 + bubbleH + 10 + menuH
        // The bubble stays exactly where it was when there is room: 52 pt of reactions and a 10 pt gap sit over it.
        let top = min(max(r.minY - 62, g.safeAreaInsets.top + 8), max(g.safeAreaInsets.top + 8, g.size.height - need - 12))
        return ZStack(alignment: .top) {
            // No blur: the glass needs the room behind it to bend.
            backdrop(blur: false, dim: 0.30)
            VStack(alignment: message.mine ? .trailing : .leading, spacing: 10) {
                if message.text != nil {
                    HStack(spacing: 4) {
                        ForEach(BuildingChat.quickReactions, id: \.self) { e in emojiButton(e, m: message, current: myReaction) }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .lightGlass(in: Capsule())
                }
                bubbleCard.shadow(color: .black.opacity(0.2), radius: 14, y: 5)
                VStack(spacing: 8) {
                    ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                        VStack(spacing: 0) {
                            ForEach(Array(group.enumerated()), id: \.element.id) { i, a in
                                if i > 0 { Rectangle().fill(SE.line.opacity(0.45)).frame(height: 0.5).padding(.leading, 16) }
                                Button(role: a.role) { run(a) } label: {
                                    HStack {
                                        Text(a.title).font(.sized(17, upTo: 1.4)).lineLimit(1).minimumScaleFactor(0.7)
                                        Spacer(minLength: 8)
                                        Image(systemName: a.icon).font(.sizedSymbol(17))
                                    }
                                    .foregroundStyle(ink(a))
                                    .padding(.horizontal, 16).frame(height: rowH).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).accessibilityIdentifier(a.id)
                            }
                        }
                        .lightGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                }
                .frame(width: min(TextSize.shared.length(250, upTo: 1.4), g.size.width - 32))
            }
            .padding(.leading, message.mine ? 16 : max(r.minX, 12))
            .padding(.trailing, message.mine ? max(g.size.width - r.maxX, 12) : 16)
            .frame(maxWidth: .infinity, alignment: message.mine ? .trailing : .leading)
            .padding(.top, top)
        }
        .transition(.opacity)
    }

    // MARK: 5. Bar

    func barStyle(_ g: GeometryProxy) -> some View {
        let r = spot(g)
        let barH: CGFloat = 70
        let plain = actions.filter { $0.role != .destructive }, risky = actions.filter { $0.role == .destructive }
        return ZStack(alignment: .top) {
            backdrop(blur: false, dim: 0.10)
            bubbleInPlace(r, ring: true)
            emojiBar(message, current: myReaction)
                .frame(maxWidth: .infinity, alignment: message.mine ? .trailing : .leading)
                .padding(.horizontal, 12)
                .offset(y: floatY(r, height: 52, top: barH + 8))
            // The title bar, turned into the actions for the outlined message.
            HStack(spacing: 2) {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(SE.ink).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain).accessibilityLabel(String(localized: "Close"))
                Text("1 selected").font(.sized(17, .semibold, upTo: 1.3)).foregroundStyle(SE.ink).lineLimit(1)
                Spacer(minLength: 4)
                ForEach(plain) { a in
                    Button { run(a) } label: {
                        Image(systemName: a.icon).font(.system(size: 19, weight: .medium)).foregroundStyle(SE.ink).frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain).accessibilityLabel(a.title).accessibilityIdentifier(a.id)
                }
                Menu {
                    ForEach(risky) { a in Button(role: a.role) { run(a) } label: { Label(a.title, systemImage: a.icon) } }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 19, weight: .semibold)).foregroundStyle(SE.ink).frame(width: 44, height: 44)
                }
                .accessibilityLabel(String(localized: "More")).accessibilityIdentifier("chat-menu-more")
            }
            .padding(.horizontal, 8).frame(height: barH)
            .background { Rectangle().fill(SE.surface).shadow(color: .black.opacity(0.12), radius: 8, y: 2).ignoresSafeArea(edges: .top) }
        }
        .transition(.opacity)
    }
}

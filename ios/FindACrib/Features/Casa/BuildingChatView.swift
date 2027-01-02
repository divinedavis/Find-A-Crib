import SwiftUI

/// Building chat (owner, 2026-10-17): everyone signed in who opens this
/// building in Your Crib can talk, live, end-to-end encrypted. Opens from
/// the "Building chat" button under the address. See BuildingChat.
struct BuildingChatView: View {
    let bbl: String
    let address: String
    @Environment(AuthService.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var chat: BuildingChat
    @State private var draft = ""
    @AppStorage(BuildingChat.nameKey) private var name = ""
    @State private var agreed = false
    @State private var signIn = false
    @State private var showPlus = false
    @State private var sending = false
    @State private var reporting: BuildingChat.Message?
    @State private var reported = false
    @State private var confirmLeave = false
    @State private var detail: BuildingChat.Message?
    @State private var menu: MenuTarget?
    @State private var replyingTo: BuildingChat.Message?
    @State private var replyLine: String?                 // the one line of it being answered, if a line was pulled
    @State private var pick: ChatLayout.LinePick?         // a line being pulled out of its bubble
    @State private var lineFrames: [ChatLayout.LineKey: CGRect] = [:]
    @State private var flash: ChatLayout.LineKey?         // the line a tapped quote points at
    @GestureState private var dragging = false
    @State private var reactionsOf: BuildingChat.Message?
    @State private var timeShift: CGFloat = 0
    @State private var replyPull: [Int: CGFloat] = [:]
    @State private var atBottom = true
    @FocusState private var typing: Bool
    /// The room's colours (ChatTheme).
    private let theme = ChatTheme.current

    /// The message held down, and where its bubble sits on screen.
    struct MenuTarget: Identifiable { let message: BuildingChat.Message; let frame: CGRect; var id: Int { message.id } }

    init(bbl: String, address: String) {
        self.bbl = bbl; self.address = address
        _chat = State(initialValue: BuildingChat(bbl: bbl))
    }

    @Environment(\.colorScheme) private var scheme
    private var showsSignIn: Bool { !(BuildingChat.isDemo && chat.joined) && !auth.isSignedIn }

    var body: some View {
        NavigationStack {
            Group {
                if BuildingChat.isDemo && chat.joined { room }
                else if !auth.isSignedIn { signedOut }
                else if chat.loading && !chat.joined { ProgressView().tint(SE.royalInk).frame(maxWidth: .infinity, maxHeight: .infinity) }
                else if !chat.joined { joinCard }
                else { room }
            }
            .background(theme.room.color)
            .navigationTitle(String(localized: "Building chat")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                if chat.joined {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Button(String(localized: "Leave this chat"), role: .destructive) { confirmLeave = true }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityIdentifier("chat-menu")
                    }
                }
            }
        }
        // Signed out, the whole sheet is the dark sign-in page, its bar too
        // (2026-11-28); otherwise it follows the app.
        .environment(\.colorScheme, showsSignIn ? .dark : scheme)
        // The chat's type follows the phone's text size all the way up
        // (owner, 2027-01-01); the rest of the app stops at xLarge, so the
        // sheets opened from here are put back under that cap.
        .dynamicTypeSize(TextSize.shared.dynamic)
        .task(id: auth.isSignedIn) { if auth.isSignedIn || BuildingChat.isDemo { await chat.start(auth: auth) } }
        .onDisappear { Task { await chat.stop() } }
        .sheet(isPresented: $signIn) { EmailSignInView(offersSocialSignIn: true, purpose: .chat).dynamicTypeSize(...DynamicTypeSize.xLarge) }
        .sheet(isPresented: $showPlus) { PaywallView(source: "phone").dynamicTypeSize(...DynamicTypeSize.xLarge) }
        .confirmationDialog(String(localized: "Report this message?"), isPresented: Binding(get: { reporting != nil }, set: { if !$0 { reporting = nil } }), titleVisibility: .visible) {
            ForEach([String(localized: "Harassment or hate"), String(localized: "Threat or violence"), String(localized: "Spam or scam"), String(localized: "Something else")], id: \.self) { reason in
                Button(reason) {
                    guard let m = reporting else { return }
                    Task { reported = await chat.report(m, reason: reason) }
                }
            }
        } message: {
            Text("This sends the message's text to Find A Crib to review. Messages are otherwise unreadable to us.")
        }
        .alert(String(localized: "Thanks — we'll review it within 24 hours."), isPresented: $reported) { Button("OK", role: .cancel) {} }
        .confirmationDialog(String(localized: "Leave the chat for \(address)?"), isPresented: $confirmLeave, titleVisibility: .visible) {
            Button(String(localized: "Leave"), role: .destructive) { Task { await chat.leave() } }
        }
        .sheet(item: $detail) { m in
            MessageDetail(message: m, onReport: { reporting = m; detail = nil },
                          onBlock: { Task { await chat.block(m.sender) }; detail = nil })
                .presentationDetents([.medium])
        }
        .sheet(item: $reactionsOf) { m in
            ReactionList(reactions: chat.reactions(on: m.id)) { r in
                Task { await chat.react(m, emoji: r.emoji, name: name) }
                reactionsOf = nil
            }
            .presentationDetents([.fraction(0.35), .medium])
        }
        .accessibilityIdentifier("chat-sheet")
        // After the identifier, so the menu's buttons keep their own.
        .overlay { if let menu { MessageMenu(target: menu, chat: chat, actions: menuActions(menu.message), close: { closeMenu() }) } }
    }

    // MARK: - Before joining

    // What joining gets, one Plus feature, then Apple, Google and email on
    // the screen itself (owner, 2026-10-27).
    private var signedOut: some View {
        ScrollView {
            // The sign-in page's look (owner, 2026-11-28).
            VStack(alignment: .leading, spacing: 12) {
                PlusWordmark(size: 21, tagged: false).frame(maxWidth: .infinity).padding(.top, 8)
                lockLine
                Text("Talk with the people in \(address)").font(.sized(24, .bold)).foregroundStyle(.white)
                PurposePromiseBox(purpose: .chat) { showPlus = true }
                if auth.configured { SocialSignInButtons(onDark: true) }
                SignInPill(title: String(localized: "Sign in with email"), icon: "envelope.fill") { signIn = true }
                    .accessibilityIdentifier("chat-signin")
            }
            .padding(.horizontal, 22).padding(.vertical, 16)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .modifier(SignInPage())
    }

    private var joinCard: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                lockLine
                Text("Talk with the people in \(address)").font(.sized(22, .bold)).foregroundStyle(SE.ink)
                Text("Messages are end-to-end encrypted: only the people in this chat can read them — not Find A Crib, not your landlord. You'll see messages sent after you join.")
                    .font(.sized(16)).foregroundStyle(SE.ink2)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your name in the chat").font(.sized(14, .semibold)).foregroundStyle(SE.ink2)
                    SEFieldBox {
                        TextField(String(localized: "e.g. Maria, 4B"), text: $name)
                            .font(.sized(18)).padding(.horizontal, 12).textInputAutocapitalization(.words)
                            .accessibilityIdentifier("chat-name")
                    }
                }
                // Apple 1.2: terms before posting, zero tolerance stated.
                Toggle(isOn: $agreed) {
                    Text("I'll be respectful. No harassment, hate, threats, spam or sharing people's private details. Find A Crib removes anyone who breaks these rules.")
                        .font(.sized(15)).foregroundStyle(SE.ink2)
                }
                .tint(SE.royalInk).accessibilityIdentifier("chat-terms")
                SEPrimaryButton(title: String(localized: "Join the chat"), icon: "bubble.left.and.bubble.right.fill") {
                    Task { await chat.join() }
                }
                .disabled(!agreed || name.trimmingCharacters(in: .whitespaces).isEmpty)
                .opacity(agreed && !name.trimmingCharacters(in: .whitespaces).isEmpty ? 1 : 0.5)
                .accessibilityIdentifier("chat-join")
                if let e = chat.error { Text(e).font(.sized(14)).foregroundStyle(SE.badInk) }
            }
            .padding(16)
        }
    }

    private var lockLine: some View {
        Label(String(localized: "End-to-end encrypted"), systemImage: "lock.fill")
            .font(.sized(14, .semibold)).foregroundStyle(SE.goodInk)
    }

    // MARK: - The room
    //
    // Instagram's direct-message layout (owner, 2026-10-23, from a screen
    // recording), in the chat's own colours (ChatTheme): yours on the right
    // in ink, neighbors' on the left in grey with their initials beside the last
    // bubble of a run and their name over the first; a centred time line
    // after a gap; swipe a bubble right to reply, swipe left to see every
    // message's time; hold one for reactions and Reply / Copy / Delete for
    // you / Unsend; double-tap for a heart; ↓ jumps back to the newest.
    //
    // Reply to one line (owner, 2027-01-01, from a screen recording: "Reply
    // to the question, not the whole message"): in a neighbor's message of
    // two or more lines, the swipe right pulls out the line under the finger
    // instead of the whole bubble, moving up or down changes the line, and
    // letting go starts a reply that quotes that line alone. The quote is
    // the same `r.t` a reply always carried, so nothing changes on the wire
    // and older builds and the website show it as they show any reply.

    private var visible: [BuildingChat.Message] {
        chat.messages.filter { !chat.blocked.contains($0.sender) && !chat.hidden.contains($0.id) }
    }

    private var room: some View {
        VStack(spacing: 0) {
            Group {
                let count = Text(chat.memberCount == 1 ? String(localized: "Just you so far") : String(localized: "\(chat.memberCount) neighbors"))
                    .font(.sized(14)).foregroundStyle(theme.soft.color)
                // Side by side; one over the other once the text is too big for that.
                if TextSize.shared.isAccessibility {
                    VStack(alignment: .leading, spacing: 2) { lockLine; count }.frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack { lockLine; Spacer(); count }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8).background(theme.bar.color)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if visible.isEmpty {
                            Text("No messages yet. Say hello to your neighbors.")
                                .font(.sized(16)).foregroundStyle(SE.ink3).padding(.top, 40).frame(maxWidth: .infinity)
                                .accessibilityIdentifier("chat-empty")
                        }
                        ForEach(ChatLayout.runs(visible)) { run in
                            if let stamp = run.stamp { stampLine(stamp) }
                            runView(run, proxy: proxy)
                        }
                        if !chat.typing.isEmpty { typingBubble.id("typing") }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal, 12).padding(.bottom, 12)
                    .frame(maxWidth: 720).frame(maxWidth: .infinity)
                    .coordinateSpace(name: ChatLayout.room)
                    .onPreferenceChange(ChatLayout.LineFrames.self) { f in
                        // Frames move with the row while it is swiped; the resting ones are what a drag is read against.
                        if pick == nil, timeShift == 0, f != lineFrames { lineFrames = f }
                    }
                }
                // The finger picks a line by moving up and down, so the room holds still meanwhile.
                .scrollDisabled(pick != nil)
                .onChange(of: dragging) { _, now in
                    // A drag the system took away never reports its end: put the line back.
                    if !now { DispatchQueue.main.async { if !dragging { settlePick() } } }
                }
                .refreshable { await chat.refresh() }
                .scrollDismissesKeyboard(.interactively)
                .defaultScrollAnchor(.bottom)
                .modifier(BottomTracker(atBottom: $atBottom))
                .onChange(of: chat.messages.last?.id) { _, id in
                    // New messages pull you down only if you were already at the bottom, or sent it.
                    guard id != nil, atBottom || chat.messages.last?.mine == true else { return }
                    withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: chat.typing.isEmpty) { _, empty in
                    if !empty, atBottom { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
                }
                .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
                .overlay(alignment: .bottomTrailing) {
                    if !atBottom {
                        Button { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } } label: {
                            Image(systemName: "arrow.down").font(.sizedSymbol(17, .bold)).foregroundStyle(SE.ink)
                                .frame(width: 40, height: 40)
                                .background(Circle().fill(SE.surface).shadow(color: .black.opacity(0.18), radius: 6, y: 2))
                        }
                        .buttonStyle(.plain).padding(16)
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityLabel(String(localized: "Jump to the newest message"))
                        .accessibilityIdentifier("chat-jump")
                    }
                }
            }
            if let e = chat.error { Text(e).font(.sized(14)).foregroundStyle(SE.badInk).padding(.horizontal, 16).padding(.top, 6) }
            if let r = replyingTo { replyBar(r) }
            composer
        }
    }

    /// A centred time after a gap or a new day, Instagram's "YESTERDAY 10:20 AM".
    private func stampLine(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.sized(12, .semibold)).kerning(0.3).foregroundStyle(theme.soft.color)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity).padding(.top, 18).padding(.bottom, 6)
            .accessibilityLabel(text)
            .accessibilityIdentifier("chat-stamp")
    }

    private func runView(_ run: ChatLayout.Run, proxy: ScrollViewProxy) -> some View {
        let first = run.messages[0]
        return VStack(alignment: first.mine ? .trailing : .leading, spacing: 2) {
            if !first.mine && first.reply == nil {
                Text(first.name).font(.sized(12.5)).foregroundStyle(theme.soft.color).lineLimit(1)
                    .padding(.leading, avatarSide + 20).padding(.bottom, 1)
            }
            ForEach(Array(run.messages.enumerated()), id: \.element.id) { i, m in
                row(m, first: i == 0, last: i == run.messages.count - 1, proxy: proxy).id(m.id)
            }
        }
        .padding(.top, 8)
    }

    /// One message: quote, bubble, reactions; the avatar beside a neighbor's
    /// last bubble; the time it slides out to when the room is swiped left.
    private func row(_ m: BuildingChat.Message, first: Bool, last: Bool, proxy: ScrollViewProxy) -> some View {
        let pull = replyPull[m.id] ?? 0
        let reactions = chat.reactions(on: m.id)
        return HStack(alignment: .bottom, spacing: 8) {
            if !m.mine {
                Group {
                    if last { Avatar(name: m.name, tint: theme.accentInk.color) } else { Color.clear }
                }
                .frame(width: avatarSide, height: avatarSide)
            }
            VStack(alignment: m.mine ? .trailing : .leading, spacing: 2) {
                if let q = m.reply { quote(q, in: m, proxy: proxy) }
                bubble(m, first: first && m.reply == nil, last: last)
                    .overlay(alignment: m.mine ? .bottomTrailing : .bottomLeading) {
                        if !reactions.isEmpty { reactionPill(reactions, on: m).offset(x: m.mine ? -8 : 8, y: pillDrop) }
                    }
                    .padding(.bottom, reactions.isEmpty ? 0 : pillDrop)
            }
            .frame(maxWidth: .infinity, alignment: m.mine ? .trailing : .leading)
            .padding(m.mine ? .leading : .trailing, TextSize.shared.isAccessibility ? 16 : 56)
        }
        .overlay(alignment: .leading) {
            // The reply arrow that appears as the bubble is pulled right.
            Image(systemName: "arrowshape.turn.up.left.fill")
                .font(.sizedSymbol(15)).foregroundStyle(SE.ink3)
                .padding(8).background(Circle().fill(SE.line.opacity(0.35)))
                .opacity(Double(min(pull / 56, 1))).scaleEffect(0.6 + 0.4 * min(pull / 56, 1))
                .offset(x: -40 + min(pull, 56) * 0.7)
                .accessibilityHidden(true)
        }
        .offset(x: pull + timeShift)
        .overlay(alignment: .trailing) {
            Text(m.at.formatted(date: .omitted, time: .shortened))
                .font(.sized(11.5, upTo: 1.5)).monospacedDigit().foregroundStyle(SE.ink3).fixedSize()
                .offset(x: timeWidth + 2 + timeShift)
                .opacity(Double(-timeShift / (timeWidth - 4)))
                .accessibilityIdentifier("chat-time")
        }
        .padding(.top, first ? 0 : 0)
        .contentShape(Rectangle())
        .simultaneousGesture(swipe(m))
    }

    // Sizes that grow with the phone's text size, so nothing is clipped.
    private var avatarSide: CGFloat { Avatar.side }
    private var pillDrop: CGFloat { TextSize.shared.length(16, upTo: 1.6) }
    /// How far the room slides left to show the times.
    private var timeWidth: CGFloat { TextSize.shared.length(64, upTo: 1.5) }

    /// Right on a bubble = reply to it (or to the line under the finger, in
    /// a message of several lines); left anywhere = everyone's times.
    private func swipe(_ m: BuildingChat.Message) -> some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .named(ChatLayout.room))
            .updating($dragging) { _, on, _ in on = true }
            .onChanged { v in
                let dx = v.translation.width, dy = v.translation.height
                if let p = pick {
                    guard p.message == m.id else { return }
                    let line = ChatLayout.nearestLine(to: v.location.y, in: lineFrames, message: m.id) ?? p.line
                    let pull = ChatLayout.linePull(dx)
                    if line != p.line { UISelectionFeedbackGenerator().selectionChanged() }
                    if (pull >= ChatLayout.replyAt) != (p.pull >= ChatLayout.replyAt) { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                    pick = .init(message: m.id, line: line, pull: pull)
                    return
                }
                guard abs(dx) > abs(dy) * 1.4 else { return }
                if dx > 0, m.text != nil {
                    if replyPull[m.id] == nil, let line = ChatLayout.line(at: v.startLocation, in: lineFrames, message: m.id) {
                        UISelectionFeedbackGenerator().selectionChanged()
                        pick = .init(message: m.id, line: line, pull: ChatLayout.linePull(dx))
                    } else {
                        replyPull[m.id] = min(dx * 0.75, 72)
                    }
                }
                else if dx < 0 { timeShift = max(dx * 0.8, -timeWidth) }
            }
            .onEnded { _ in
                if let p = pick, p.message == m.id {
                    let lines = ChatLayout.answerable(m.text)
                    if p.pull >= ChatLayout.replyAt, lines.indices.contains(p.line), !lines[p.line].isEmpty {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        startReply(m, line: lines[p.line])
                    }
                    settlePick()
                } else if (replyPull[m.id] ?? 0) >= 56 {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    startReply(m)
                }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { replyPull[m.id] = nil; timeShift = 0 }
            }
    }

    /// Lets the pulled line spring back into its bubble.
    private func settlePick() {
        guard pick != nil else { return }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) { pick?.pull = 0 } completion: {
            if pick?.pull == 0 { pick = nil }
        }
    }

    /// Starts a reply to a whole message, or to one line of it.
    private func startReply(_ m: BuildingChat.Message, line: String? = nil) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { replyingTo = m; replyLine = line }
        typing = true
    }

    private func endReply() { replyingTo = nil; replyLine = nil }

    private func bubble(_ m: BuildingChat.Message, first: Bool, last: Bool) -> some View {
        // Joined corners on the sender's side, as a run stacks.
        let big: CGFloat = 20, small: CGFloat = 5
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: m.mine || first ? big : small, bottomLeadingRadius: m.mine || last ? big : small,
            bottomTrailingRadius: !m.mine || last ? big : small, topTrailingRadius: !m.mine || first ? big : small)
        let readable = m.text != nil
        let lines = m.mine ? [] : ChatLayout.answerable(m.text)
        return Group {
            if lines.isEmpty {
                Text(m.text ?? String(localized: "Sent before this phone joined, so it can't be read here"))
                    .font(.sized(17)).italic(!readable)
                    .foregroundStyle(!readable ? theme.soft.color : (m.mine ? theme.mineText.color : theme.theirsText.color))
                    .multilineTextAlignment(.leading)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { i, line in lineView(line, .init(message: m.id, line: i)) }
                }
            }
        }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(m.mine && readable ? AnyShapeStyle(theme.mine) : AnyShapeStyle(theme.theirs.color), in: shape)
            .overlay { GeometryReader { g in
                Color.clear.contentShape(shape)
                    .onTapGesture(count: 2) { if readable { heart(m) } }
                    .onLongPressGesture(minimumDuration: 0.3) { openMenu(m, frame: g.frame(in: .global)) }
            } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(a11yLabel(m))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { openMenu(m, frame: .zero) }
            .accessibilityAction(named: String(localized: "Reply")) { startReply(m) }
            .accessibilityAction(named: String(localized: "React with a heart")) { heart(m) }
            // VoiceOver's way to answer one line: an action per line.
            .accessibilityActions {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    if !line.isEmpty { Button(String(localized: "Reply to “\(line)”")) { startReply(m, line: line) } }
                }
            }
            .accessibilityIdentifier("chat-message")
            // Above the rows under it, so a pulled line is never covered.
            .zIndex(pick?.message == m.id ? 1 : 0)
    }

    /// One line of a message that can be answered by itself. Pulled, it
    /// leaves the bubble as an ink pill on a stretching neck, with the reply
    /// arrow where it started.
    private func lineView(_ line: String, _ key: ChatLayout.LineKey) -> some View {
        let pull = pick.flatMap { $0.message == key.message && $0.line == key.line ? $0.pull : nil }
        let ready = (pull ?? 0) >= ChatLayout.replyAt
        return Text(line.isEmpty ? " " : line)
            .font(.sized(17)).multilineTextAlignment(.leading)
            .foregroundStyle(pull != nil ? theme.onAccent.color : theme.theirsText.color)
            .offset(x: pull ?? 0)
            // The pill and the arrow are always there, clear until the line
            // is pulled: put in only then, the pill came a frame after the
            // text had turned white, and the line blinked out.
            .background {
                LineBlob(pull: pull ?? 0).fill(pull != nil ? theme.accent.color : Color.clear)
                    .padding(.horizontal, -10).padding(.vertical, -1)
                    .shadow(color: .black.opacity((pull ?? 0) > 0 ? 0.12 : 0), radius: 4, y: 2)
            }
            .background {
                if flash == key { RoundedRectangle(cornerRadius: 9).fill(theme.accentInk.color.opacity(0.2)).padding(.horizontal, -8).padding(.vertical, -1) }
            }
            .overlay(alignment: .leading) {
                Image(systemName: ready ? "arrowshape.turn.up.left.fill" : "arrowshape.turn.up.left")
                    .font(.sizedSymbol(15, .semibold)).foregroundStyle(theme.accentInk.color)
                    .opacity(Double(min(max((pull ?? 0) - 24, 0) / 24, 1))).scaleEffect(ready ? 1.1 : 0.8)
                    .offset(x: -6)
                    .animation(.spring(response: 0.25, dampingFraction: 0.7), value: ready)
                    .accessibilityHidden(true)
            }
            .background {
                if !line.isEmpty {
                    GeometryReader { g in Color.clear.preference(key: ChatLayout.LineFrames.self, value: [key: g.frame(in: .named(ChatLayout.room))]) }
                }
            }
            .zIndex(pull != nil ? 1 : 0)
    }

    private func a11yLabel(_ m: BuildingChat.Message) -> String {
        let who = m.mine ? String(localized: "You") : m.name
        let text = m.text ?? String(localized: "A message this phone can't read")
        let rs = chat.reactions(on: m.id).map(\.emoji).joined(separator: " ")
        return [who, text, m.at.formatted(date: .omitted, time: .shortened), rs].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func heart(_ m: BuildingChat.Message) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task { await chat.react(m, emoji: "❤️", name: name) }
    }

    /// The faded bubble a reply answers, under who replied to whom; tap it to scroll there.
    private func quote(_ q: BuildingChat.Quote, in m: BuildingChat.Message, proxy: ScrollViewProxy) -> some View {
        let original = chat.messages.first { $0.id == q.id }
        let to = original?.mine == true ? String(localized: "you") : (original?.name ?? q.n)
        let caption = m.mine ? (original?.mine == true ? String(localized: "You replied to yourself") : String(localized: "You replied to \(to)"))
                             : String(localized: "Replied to \(to)")
        return VStack(alignment: m.mine ? .trailing : .leading, spacing: 3) {
            Label(caption, systemImage: "arrowshape.turn.up.left.fill")
                .font(.sized(12)).foregroundStyle(theme.soft.color).labelStyle(.titleAndIcon).imageScale(.small)
            Button {
                guard let original else { return }
                withAnimation { proxy.scrollTo(q.id, anchor: .center) }
                // A reply to one line lights that line up for a moment.
                if let i = ChatLayout.answerable(original.text).firstIndex(where: { !$0.isEmpty && String($0.prefix(160)) == q.t }) {
                    let key = ChatLayout.LineKey(message: original.id, line: i)
                    withAnimation(.easeOut(duration: 0.2)) { flash = key }
                    Task { try? await Task.sleep(for: .seconds(1.6)); if flash == key { withAnimation(.easeOut(duration: 0.4)) { flash = nil } } }
                }
            } label: {
                Text(q.t).font(.sized(15)).foregroundStyle(SE.ink2).lineLimit(2).multilineTextAlignment(.leading)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(theme.quoteFill, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
        }
        .padding(.bottom, -6)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chat-quote")
    }

    private func reactionPill(_ rs: [BuildingChat.Reaction], on m: BuildingChat.Message) -> some View {
        var seen = Set<String>()
        let emojis = rs.map(\.emoji).filter { seen.insert($0).inserted }.prefix(3)
        return Button { reactionsOf = m } label: {
            HStack(spacing: 2) {
                Text(emojis.joined()).font(.sizedSymbol(13))
                if rs.count > 1 { Text("\(rs.count)").font(.sized(12, .semibold, upTo: 1.6)).foregroundStyle(SE.ink2) }
            }
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Capsule().fill(theme.theirs.color))
            .overlay(Capsule().stroke(theme.room.color, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Reactions: \(rs.map(\.emoji).joined(separator: " "))"))
        .accessibilityIdentifier("chat-reactions")
    }

    /// Someone is writing: their bubble shows up before their message does.
    private var typingBubble: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Avatar(name: chat.typing.first ?? "", tint: theme.accentInk.color)
            VStack(alignment: .leading, spacing: 4) {
                TypingDots()
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .background(theme.theirs.color, in: RoundedRectangle(cornerRadius: 20))
                Text(ChatLayout.typingLine(chat.typing)).font(.sized(12.5)).foregroundStyle(theme.soft.color)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 10)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chat-typing")
    }

    // MARK: - Hold menu

    private func openMenu(_ m: BuildingChat.Message, frame: CGRect) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        typing = false
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) { menu = MenuTarget(message: m, frame: frame) }
    }

    private func closeMenu() { withAnimation(.easeOut(duration: 0.18)) { menu = nil } }

    private func menuActions(_ m: BuildingChat.Message) -> [MessageMenu.Action] {
        var a: [MessageMenu.Action] = []
        if m.text != nil {
            a.append(.init(title: String(localized: "Reply"), icon: "arrowshape.turn.up.left", id: "chat-menu-reply") { startReply(m) })
            a.append(.init(title: String(localized: "Copy"), icon: "doc.on.doc", id: "chat-menu-copy") { UIPasteboard.general.string = m.text })
        }
        a.append(.init(title: String(localized: "Details"), icon: "info.circle", id: "chat-menu-details") { detail = m })
        a.append(.init(title: String(localized: "Delete for you"), icon: "trash", id: "chat-menu-delete") { chat.hideForMe(m) })
        if m.mine {
            a.append(.init(title: String(localized: "Unsend"), icon: "arrow.uturn.backward.circle", role: .destructive, id: "chat-menu-unsend") {
                Task { await chat.unsend(m) }
            })
        } else {
            a.append(.init(title: String(localized: "Report"), icon: "flag", role: .destructive, id: "chat-menu-report") { reporting = m })
            a.append(.init(title: String(localized: "Block \(m.name)"), icon: "hand.raised", role: .destructive, id: "chat-menu-block") {
                Task { await chat.block(m.sender) }
            })
        }
        return a
    }

    // MARK: - Composer

    private func replyBar(_ r: BuildingChat.Message) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(r.mine ? String(localized: "Replying to yourself") : String(localized: "Replying to \(r.name)"))
                    .font(.sized(13, .semibold)).foregroundStyle(SE.ink)
                if let line = replyLine {
                    // One line of the message, shown as the piece that was pulled out.
                    Text(line).font(.sized(14)).foregroundStyle(SE.ink).lineLimit(2)
                        .padding(.horizontal, 11).padding(.vertical, 5)
                        .background(theme.quoteFill, in: RoundedRectangle(cornerRadius: 14))
                        .padding(.top, 2)
                        .accessibilityIdentifier("chat-reply-line")
                } else {
                    Text(r.text ?? "").font(.sized(13)).foregroundStyle(SE.ink3).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Button { withAnimation { endReply() } } label: {
                Image(systemName: "xmark").font(.sizedSymbol(14, .semibold)).foregroundStyle(SE.ink2).padding(6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Cancel reply"))
            .accessibilityIdentifier("chat-reply-cancel")
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(theme.bar.color)
        .overlay(alignment: .top) { Rectangle().fill(SE.line.opacity(0.5)).frame(height: 0.5) }
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat-replying")
    }

    private var composer: some View {
        let empty = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(alignment: .bottom, spacing: 8) {
            TextField(String(localized: "Message..."), text: $draft, axis: .vertical)
                .lineLimit(1...5).font(.sized(17)).focused($typing)
                .padding(.leading, 16).padding(.vertical, 10)
                .onChange(of: draft) { _, d in chat.userTyped(d) }
                .accessibilityIdentifier("chat-input")
            if !empty {
                Button {
                    let text = draft, reply = replyingTo, line = replyLine
                    sending = true
                    Task {
                        if await chat.send(text, name: name, replyTo: reply, line: line) { draft = ""; endReply() }
                        sending = false
                    }
                } label: {
                    Image(systemName: "arrow.up").font(.sizedSymbol(16, .bold, upTo: 1.4)).foregroundStyle(theme.onAccent.color)
                        .frame(width: TextSize.shared.length(34, upTo: 1.4), height: TextSize.shared.length(34, upTo: 1.4)).background(Circle().fill(theme.mine))
                }
                .buttonStyle(.plain).padding(4)
                .disabled(sending)
                .transition(.scale.combined(with: .opacity))
                .accessibilityLabel("Send").accessibilityIdentifier("chat-send")
            }
        }
        .frame(minHeight: 44)
        .background(theme.theirs.color, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(SE.line.opacity(0.6)))
        .animation(.easeOut(duration: 0.15), value: empty)
        .padding(.horizontal, 12).padding(.vertical, 8).background(theme.room.color)
    }
}

/// Whether the room is scrolled to the newest message, for the ↓ button.
/// iOS 18 reads the scroll position; on 17 the button never shows (an
/// on-appear marker at the bottom of the list fed back into the layout and
/// spun the main thread after a send).
private struct BottomTracker: ViewModifier {
    @Binding var atBottom: Bool
    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.onScrollGeometryChange(for: Bool.self) { g in
                g.contentOffset.y + g.containerSize.height >= g.contentSize.height - 60
            } action: { _, now in
                if atBottom != now { atBottom = now }
            }
        } else {
            content
        }
    }
}

/// A neighbor's initials in a circle, beside their last bubble.
struct Avatar: View {
    let name: String
    var tint: Color = SE.royalInk
    /// Grows with the phone's text size, up to a point: it marks who spoke, the name says it.
    @MainActor static var side: CGFloat { TextSize.shared.length(28, upTo: 1.6) }
    var body: some View {
        Text(ChatLayout.initials(name))
            .font(.sized(11, .bold, upTo: 1.6)).foregroundStyle(tint)
            .frame(width: Self.side, height: Self.side)
            .background(Circle().fill(tint.opacity(0.13)))
            .accessibilityHidden(true)
    }
}

/// Instagram's hold menu: the room blurs, the bubble lifts with a row of
/// reactions above it and the actions below.
struct MessageMenu: View {
    struct Action: Identifiable {
        let title: String
        let icon: String
        var role: ButtonRole? = nil
        let id: String
        let run: () -> Void
    }
    let target: BuildingChatView.MenuTarget
    let chat: BuildingChat
    let actions: [Action]
    let close: () -> Void
    @AppStorage(BuildingChat.nameKey) private var name = ""
    @State var more = false

    var body: some View {
        GeometryReader { g in
            // PREVIEW: `--chat-menu <style>` draws one of five other menus (ChatMenuPreviews).
            switch Self.previewStyle {
            case "sheet": sheetStyle(g)
            case "pill": pillStyle(g)
            case "tiles": tilesStyle(g)
            case "glass": glassStyle(g)
            case "bar": barStyle(g)
            default: classic(g)
            }
        }
        .ignoresSafeArea(.keyboard)
    }

    private func classic(_ g: GeometryProxy) -> some View {
            let m = target.message
            let mine = chat.reactions(on: m.id).first(where: \.mine)?.emoji
            let origin = g.frame(in: .global).origin
            // Rows and the card grow with the phone's text size, to a point that still fits a phone.
            let rowH = TextSize.shared.length(44, upTo: 1.5)
            let menuHeight = CGFloat(actions.count) * (rowH + 2) + TextSize.shared.length(16, upTo: 1.5)
            let bubbleH = min(max(target.frame.height, 40), 220)
            let need = 60 + bubbleH + 10 + menuHeight + (more ? 110 : 0)
            let wantTop = target.frame == .zero ? (g.size.height - need) / 2 : target.frame.minY - origin.y - 60
            let top = min(max(wantTop, g.safeAreaInsets.top + 8), max(g.safeAreaInsets.top + 8, g.size.height - need - 12))
            return ZStack(alignment: .top) {
                Rectangle().fill(.ultraThinMaterial).overlay(Color.black.opacity(0.15))
                    .ignoresSafeArea()
                    .onTapGesture(perform: close)
                    .accessibilityLabel(String(localized: "Close"))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("chat-hold-menu")
                VStack(alignment: m.mine ? .trailing : .leading, spacing: 10) {
                    emojiBar(m, current: mine)
                    Text(m.text ?? String(localized: "Sent before this phone joined, so it can't be read here"))
                        .font(.sized(17, upTo: 1.6)).foregroundStyle(m.mine && m.text != nil ? ChatTheme.current.mineText.color : ChatTheme.current.theirsText.color)
                        .lineLimit(TextSize.shared.isAccessibility ? 4 : 8)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(m.mine && m.text != nil ? AnyShapeStyle(ChatTheme.current.mine) : AnyShapeStyle(ChatTheme.current.theirs.color), in: RoundedRectangle(cornerRadius: 20))
                        .frame(maxWidth: 300, alignment: m.mine ? .trailing : .leading)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(m.at.formatted(.dateTime.weekday(.abbreviated).hour().minute()).uppercased())
                            .font(.sized(12, .semibold, upTo: 1.5)).foregroundStyle(SE.ink3).padding(.horizontal, 16).padding(.vertical, 8)
                        ForEach(actions) { a in
                            Button(role: a.role) { close(); a.run() } label: {
                                Label(a.title, systemImage: a.icon).font(.sized(16, upTo: 1.5)).lineLimit(1).minimumScaleFactor(0.7)
                                    .foregroundStyle(a.role == .destructive ? SE.badInk : SE.ink)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 16).frame(height: rowH).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier(a.id)
                        }
                    }
                    .padding(.bottom, 6)
                    .frame(width: min(TextSize.shared.length(240, upTo: 1.5), g.size.width - 32))
                    .background(RoundedRectangle(cornerRadius: 16).fill(SE.surface).shadow(color: .black.opacity(0.15), radius: 14, y: 4))
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, alignment: m.mine ? .trailing : .leading)
                .padding(.top, top)
            }
            .transition(.opacity)
    }

    func emojiBar(_ m: BuildingChat.Message, current: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                ForEach(BuildingChat.quickReactions, id: \.self) { e in emojiButton(e, m: m, current: current) }
                Button { withAnimation(.snappy) { more.toggle() } } label: {
                    Image(systemName: more ? "minus" : "plus").font(.system(size: 17, weight: .semibold)).foregroundStyle(SE.ink2)
                        .frame(width: 38, height: 38).background(Circle().fill(SE.canvas))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "More reactions"))
                .accessibilityIdentifier("chat-react-more")
            }
            if more {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(40), spacing: 4), count: 6), spacing: 4) {
                    ForEach(BuildingChat.moreReactions, id: \.self) { e in emojiButton(e, m: m, current: current) }
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 26).fill(SE.surface).shadow(color: .black.opacity(0.15), radius: 12, y: 4))
        .opacity(m.text == nil ? 0 : 1)
    }

    func emojiButton(_ e: String, m: BuildingChat.Message, current: String?) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            close()
            Task { await chat.react(m, emoji: e, name: name) }
        } label: {
            Text(e).font(.system(size: 26)).frame(width: 40, height: 40)
                .background(Circle().fill(current == e ? ChatTheme.current.accentInk.color.opacity(0.18) : .clear))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(current == e ? String(localized: "Remove \(e)") : String(localized: "React \(e)"))
        .accessibilityIdentifier("chat-react-\(e)")
    }
}

/// Who reacted with what; your own row takes yours back.
struct ReactionList: View {
    let reactions: [BuildingChat.Reaction]
    let remove: (BuildingChat.Reaction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Reactions").font(.sized(17, .bold)).foregroundStyle(SE.ink).padding(.horizontal, 20).padding(.vertical, 16)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(reactions) { r in
                        HStack(spacing: 12) {
                            Avatar(name: r.name, tint: ChatTheme.current.accentInk.color)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(r.mine ? String(localized: "You") : r.name).font(.sized(16, .semibold)).foregroundStyle(SE.ink)
                                if r.mine { Text("Tap to remove").font(.sized(13)).foregroundStyle(SE.ink3) }
                            }
                            Spacer()
                            Text(r.emoji).font(.sizedSymbol(24))
                        }
                        .padding(.horizontal, 20).padding(.vertical, 8)
                        .contentShape(Rectangle())
                        .onTapGesture { if r.mine { remove(r) } }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(r.mine ? .isButton : [])
                    }
                }
            }
        }
        .accessibilityIdentifier("chat-reaction-list")
    }
}

/// Grouping and labels for the room, kept out of the view so they're tested.
enum ChatLayout {
    struct Run: Identifiable {
        let messages: [BuildingChat.Message]
        let stamp: String?             // the centred time line above the run, if any
        var id: Int { messages[0].id }
    }

    /// A gap this long, or a new day, gets a centred time line.
    static let stampGap: TimeInterval = 60 * 60

    /// Consecutive messages from one sender within 5 minutes stack as one run.
    static func runs(_ ms: [BuildingChat.Message], calendar: Calendar = .current, now: Date = Date()) -> [Run] {
        var out: [Run] = [], cur: [BuildingChat.Message] = [], label: String?
        var prev: BuildingChat.Message?
        func flush() { if !cur.isEmpty { out.append(Run(messages: cur, stamp: label)); cur = []; label = nil } }
        for m in ms {
            if prev == nil || !calendar.isDate(m.at, inSameDayAs: prev!.at) || m.at.timeIntervalSince(prev!.at) >= stampGap {
                flush(); label = stamp(m.at, calendar: calendar, now: now)
            }
            if let p = cur.last, p.sender != m.sender || m.at.timeIntervalSince(p.at) > 300 { flush() }
            cur.append(m); prev = m
        }
        flush()
        return out
    }

    /// Instagram's time lines: "10:20 AM" today, "Yesterday 10:20 AM",
    /// "Wed 10:07 PM" this week, "Sep 22 at 3:35 AM" before, the year if another.
    static func stamp(_ d: Date, calendar: Calendar = .current, now: Date = Date()) -> String {
        let time = d.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(d, inSameDayAs: now) { return String(localized: "Today \(time)") }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(d, inSameDayAs: y) { return String(localized: "Yesterday \(time)") }
        if let week = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)), d >= week {
            return "\(d.formatted(.dateTime.weekday(.abbreviated))) \(time)"
        }
        let sameYear = calendar.component(.year, from: d) == calendar.component(.year, from: now)
        let day = d.formatted(sameYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
        return String(localized: "\(day) at \(time)")
    }

    // MARK: Reply to one line

    static let room = "chat-room"
    /// How far a line must be pulled for letting go to start a reply, and how far it can go.
    static let replyAt: CGFloat = 56, pullMax: CGFloat = 150

    struct LineKey: Hashable { let message: Int; let line: Int }
    struct LinePick: Equatable { let message: Int; var line: Int; var pull: CGFloat }
    /// Where each answerable line sits in the room, for reading a drag against.
    struct LineFrames: PreferenceKey {
        static let defaultValue: [LineKey: CGRect] = [:]
        static func reduce(value: inout [LineKey: CGRect], nextValue: () -> [LineKey: CGRect]) { value.merge(nextValue()) { $1 } }
    }

    /// A message's lines when it has two or more with words in them, which
    /// is when one can be answered by itself; otherwise none. Blank lines
    /// are kept (as "") so the bubble reads as it was typed.
    static func answerable(_ text: String?) -> [String] {
        guard let text else { return [] }
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.filter { !$0.isEmpty }.count >= 2 ? lines : []
    }

    /// The line a drag starting at `point` is on: inside the bubble's width,
    /// level with that line. Nil off the text, so the whole bubble is pulled.
    static func line(at point: CGPoint, in frames: [LineKey: CGRect], message: Int) -> Int? {
        let mine = frames.filter { $0.key.message == message }
        guard let minX = mine.values.map(\.minX).min(), let maxX = mine.values.map(\.maxX).max(),
              point.x >= minX - 14, point.x <= maxX + 14 else { return nil }
        return mine.first { point.y >= $0.value.minY - 1 && point.y <= $0.value.maxY + 1 }?.key.line
    }

    /// The line nearest a height, as the finger moves up and down mid-pull.
    static func nearestLine(to y: CGFloat, in frames: [LineKey: CGRect], message: Int) -> Int? {
        frames.filter { $0.key.message == message }
            .min { abs($0.value.midY - y) < abs($1.value.midY - y) }?.key.line
    }

    static func linePull(_ dx: CGFloat) -> CGFloat { min(max(dx, 0) * 0.85, pullMax) }

    static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).prefix(2)
        let s = words.compactMap(\.first).map(String.init).joined().uppercased()
        return s.isEmpty ? "•" : s
    }

    static func typingLine(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return String(localized: "\(names[0]) is typing…")
        case 2: return String(localized: "\(names[0]) and \(names[1]) are typing…")
        default: return String(localized: "\(names.count) neighbors are typing…")
        }
    }
}

/// The pill a pulled line rides in: the pill itself `pull` points to the
/// right, a small dot left behind where the line was, and a neck between
/// them that thins as it stretches.
struct LineBlob: Shape {
    var pull: CGFloat
    var animatableData: CGFloat { get { pull } set { pull = newValue } }

    func path(in r: CGRect) -> Path {
        let h = r.height
        let pill = Path(roundedRect: r.offsetBy(dx: pull, dy: 0), cornerRadius: h / 2)
        guard pull > 1 else { return pill }
        let dot = max(h * 0.3, h / 2 - pull * 0.05)                 // the dot shrinks a little as the line leaves
        let cx = r.minX + dot + pull * 0.38, cy = r.midY
        let neck = max(2.2, dot - pull * 0.09)                      // half the neck's thickness at its middle
        // The neck meets the pill inside its round end and narrower than
        // it, so the pill keeps its shoulders instead of tapering away.
        let join = h * 0.36
        let x0 = cx, x1 = r.minX + pull + h * 0.3, mid = (x0 + x1) / 2
        var tail = Path()
        tail.move(to: CGPoint(x: x0, y: cy - dot))
        tail.addQuadCurve(to: CGPoint(x: mid, y: cy - neck), control: CGPoint(x: (x0 + mid) / 2, y: cy - neck))
        tail.addQuadCurve(to: CGPoint(x: x1, y: cy - join), control: CGPoint(x: (mid + x1) / 2, y: cy - neck))
        tail.addLine(to: CGPoint(x: x1, y: cy + join))
        tail.addQuadCurve(to: CGPoint(x: mid, y: cy + neck), control: CGPoint(x: (mid + x1) / 2, y: cy + neck))
        tail.addQuadCurve(to: CGPoint(x: x0, y: cy + dot), control: CGPoint(x: (x0 + mid) / 2, y: cy + neck))
        tail.closeSubpath()
        return pill.union(Path(ellipseIn: CGRect(x: cx - dot, y: cy - dot, width: dot * 2, height: dot * 2))).union(tail)
    }
}

/// Three dots that rise in turn, the usual "someone is writing" signal.
struct TypingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { t in
            let phase = t.date.timeIntervalSinceReferenceDate * 3
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(SE.ink3).frame(width: 8, height: 8)
                        .offset(y: reduceMotion ? 0 : -3 * max(0, sin(phase - Double(i) * 0.6)))
                        .opacity(reduceMotion ? 0.7 : 0.45 + 0.55 * max(0, sin(phase - Double(i) * 0.6)))
                }
            }
        }
        .frame(height: 12)
        .accessibilityLabel(String(localized: "Typing"))
    }
}

/// REVEAL: everything about one message, in a sheet or the side panel.
struct MessageDetail: View {
    let message: BuildingChat.Message
    let onReport: () -> Void
    let onBlock: () -> Void

    var body: some View {
        // Scrolls, because at the larger text sizes it is taller than its sheet.
        ScrollView {
        VStack(alignment: .leading, spacing: 14) {
            Text(message.mine ? String(localized: "You") : message.name).font(.sized(20, .bold)).foregroundStyle(SE.ink)
            if let t = message.text {
                Text(t).font(.sized(17)).foregroundStyle(SE.ink).textSelection(.enabled)
            } else {
                Text("This phone joined after the message was sent, or it was sent to an older key. Only devices in the chat at the time can read it.")
                    .font(.sized(15)).foregroundStyle(SE.ink2)
            }
            VStack(alignment: .leading, spacing: 8) {
                row(String(localized: "Sent"), message.at.formatted(date: .complete, time: .shortened))
                row(String(localized: "From"), message.fromWeb ? String(localized: "findacrib.com") : String(localized: "iPhone app"))
                row(String(localized: "Privacy"), String(localized: "End-to-end encrypted"))
            }
            if let t = message.text {
                Button { UIPasteboard.general.string = t } label: { Label(String(localized: "Copy"), systemImage: "doc.on.doc") }
                    .font(.sized(16, .semibold)).foregroundStyle(ChatTheme.current.accentInk.color)
            }
            if !message.mine {
                HStack(spacing: 18) {
                    Button(action: onReport) { Label(String(localized: "Report"), systemImage: "flag") }
                        .accessibilityIdentifier("chat-detail-report")
                    Button(role: .destructive, action: onBlock) { Label(String(localized: "Block \(message.name)"), systemImage: "hand.raised") }
                }
                .font(.sized(16, .semibold))
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat-detail")
    }

    private func row(_ label: String, _ value: String) -> some View {
        // Label beside its value; above it once the text is too big for a 70 pt column.
        let layout = TextSize.shared.isAccessibility ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        return layout {
            Text(label).font(.sized(14, .semibold)).foregroundStyle(SE.ink3)
                .frame(width: TextSize.shared.isAccessibility ? nil : TextSize.shared.length(70, upTo: 1.3), alignment: .leading)
            Text(value).font(.sized(15)).foregroundStyle(SE.ink2)
        }
    }
}

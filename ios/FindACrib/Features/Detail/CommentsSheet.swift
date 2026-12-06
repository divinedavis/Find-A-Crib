import SwiftUI

/// Comments on a building, in the shape people already know from TikTok
/// (owner, 2026-09-21): most-liked comment first, ONE reply under each — the
/// most liked — and "View N more replies" for the rest; a heart with its count
/// on the right; a compose bar pinned above the keyboard. Replies go one level
/// deep in the table, so Reply on a reply answers the thread it sits in.
///
/// Signed out it shows the sign-in panel instead of the thread — the owner's
/// rule is that comments are for people who signed up (2026-09-20). Apple and
/// Google come first there, with no keyboard until email is chosen.
struct CommentsSheet: View {
    let building: Building
    @Environment(\.dismiss) private var dismiss
    @Environment(AuthService.self) private var auth
    @Environment(\.colorScheme) private var scheme
    @State private var store = CommentsStore()
    @State private var draft = ""
    @State private var refresh = PullRefreshState()
    @State private var replyTo: CommentsStore.Comment?
    @State private var showSignIn = false
    @State private var confirmDelete: CommentsStore.Comment?
    @State private var moderate: CommentsStore.Comment?
    @State private var expanded: Set<UUID> = []      // threads showing every reply
    @FocusState private var writing: Bool

    private var uid: UUID? { auth.session?.user.id }

    var body: some View {
        NavigationStack {
            Group {
                if auth.isSignedIn { thread } else { signedOut }
            }
            .background(SE.surface)
            .navigationTitle(titleText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.foregroundStyle(SE.ink2)
                }
            }
        }
        // Signed out, the whole sheet is the dark sign-up page, its bar too
        // (2026-11-28); signed in it follows the app.
        .environment(\.colorScheme, auth.isSignedIn ? scheme : .dark)
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showSignIn) { EmailSignInView(offersSocialSignIn: true, purpose: .comments(address: building.address)) }
        .task(id: auth.isSignedIn) {
            store.auth = auth
            if auth.isSignedIn { await store.load(bbl: building.bbl) }
        }
        .alert(String(localized: "Delete this comment?"), isPresented: Binding(get: { confirmDelete != nil },
                                                            set: { if !$0 { confirmDelete = nil } })) {
            Button("Delete", role: .destructive) {
                if let c = confirmDelete { Task { await store.delete(c, bbl: building.bbl) } }
            }
            Button("Cancel", role: .cancel) { confirmDelete = nil }
        } message: { Text("It disappears from the app and from findacrib.com.") }
        .confirmationDialog(String(localized: "Report this comment?"), isPresented: Binding(get: { moderate != nil },
                                                                        set: { if !$0 { moderate = nil } }),
                            titleVisibility: .visible) {
            Button("Report comment", role: .destructive) {
                if let c = moderate { Task { await store.report(c, bbl: building.bbl) } }
                moderate = nil
            }
            Button("Block this person", role: .destructive) {
                if let c = moderate { Task { await store.block(c, bbl: building.bbl) } }
                moderate = nil
            }
            Button("Cancel", role: .cancel) { moderate = nil }
        } message: {
            Text("Reporting hides it for you and sends it to us to review within 24 hours. Blocking hides everything that person writes.")
        }
    }

    // MARK: - Signed out

    // What an account gets here, then Apple, Google and email on the screen
    // itself (owner, 2026-10-27: one sentence and one button was the only
    // wall in the app with no feature rows and no Apple/Google).
    private var signedOut: some View {
        ScrollView {
            // The sign-in page's look (owner, 2026-11-28).
            VStack(alignment: .leading, spacing: 14) {
                PlusWordmark(size: 21, tagged: false).frame(maxWidth: .infinity).padding(.top, 8)
                Text("Comments are for members").font(.se(28, .bold)).foregroundStyle(.white)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                PurposePromiseBox(purpose: .comments(address: building.address)) {}
                if auth.configured { SocialSignInButtons(onDark: true) }
                SignInPill(title: String(localized: "Sign up with email"), icon: "envelope.fill") { showSignIn = true }
                    .accessibilityIdentifier("comments-signup")
                Text("Your account name shows on what you post.").font(.se(14)).foregroundStyle(.white.opacity(0.75))
            }
            .padding(.horizontal, 22).padding(.vertical, 16)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .modifier(SignInPage())
    }

    // MARK: - Signed in

    private var thread: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    PullRefreshRow(state: refresh, prompt: String(localized: "Pull to check for new comments"),
                                   checking: String(localized: "Checking for comments…"))
                    if store.loading && store.comments.isEmpty {
                        ProgressView().tint(SE.royalInk).frame(maxWidth: .infinity).padding(.top, 40)
                    } else if store.failed {
                        message(String(localized: "Couldn't load comments"), String(localized: "Check your connection and pull to refresh."))
                    } else if store.comments.isEmpty {
                        message(String(localized: "No comments yet"), String(localized: "Be the first to say something about this building."))
                    }
                    ForEach(CommentsStore.threads(store.comments), id: \.0.id) { top, replies in
                        row(top, thread: top)
                        let open = expanded.contains(top.id)
                        ForEach(open ? replies : Array(replies.prefix(1))) { row($0, indented: true, thread: top) }
                        if replies.count > 1 { moreReplies(top, hidden: replies.count - 1, open: open) }
                    }
                    Color.clear.frame(height: 12)
                }
                .padding(.horizontal, 16)   // the refresh row's 18 pt of spacing stands in for the old 16 pt on top
            }
            // The status pill in place of the spinner (owner, 2026-12-06).
            .pullRefresh(refresh) {
                let before = Set(store.comments.map(\.id))
                await store.load(bbl: building.bbl)
                if store.failed { return .unreachable }
                let n = store.comments.count
                return .found(before: before, after: store.comments.map(\.id), one: String(localized: "1 new comment"),
                              many: { String(localized: "\($0) new comments") },
                              current: n == 0 ? String(localized: "Up to date · no comments yet") : String(localized: "Up to date · \(n) comments"))
            }
            .scrollDismissesKeyboard(.interactively)
            composer
        }
    }

    private var titleText: String {
        let n = store.comments.count
        return n == 0 ? String(localized: "Comments") : String(localized: "\(n) comments")
    }

    private func row(_ c: CommentsStore.Comment, indented: Bool = false, thread top: CommentsStore.Comment) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(SE.paleBlue).frame(width: indented ? 26 : 34, height: indented ? 26 : 34)
                .overlay(Text(initials(c.author)).font(.se(indented ? 12 : 14, .bold)).foregroundStyle(SE.navyInk))
            VStack(alignment: .leading, spacing: 4) {
                Text(c.author).font(.se(14, .bold)).foregroundStyle(SE.ink2)
                Text(c.body).font(.se(16)).foregroundStyle(SE.ink).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 16) {
                    Text(CommentsStore.ago(c.createdAt)).font(.se(13)).foregroundStyle(SE.ink3)
                    Button("Reply") { replyTo = top; writing = true }
                        .font(.se(13, .bold)).foregroundStyle(SE.ink3).buttonStyle(.plain)
                    if c.isMine(uid) {
                        Button("Delete") { confirmDelete = c }
                            .font(.se(13, .bold)).foregroundStyle(SE.ink3).buttonStyle(.plain)
                    } else {
                        // App Review 1.2: a way to report a comment and to
                        // block whoever wrote it, on the comment itself.
                        Button("Report") { moderate = c }
                            .font(.se(13, .bold)).foregroundStyle(SE.ink3).buttonStyle(.plain)
                            .accessibilityIdentifier("comment-report")
                    }
                    Spacer(minLength: 6)
                    Button {
                        Task { await store.toggleLike(c, bbl: building.bbl) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: c.isLiked(by: uid) ? "heart.fill" : "heart")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(c.isLiked(by: uid) ? SE.badInk : SE.ink3)
                            if c.likes > 0 {
                                Text("\(c.likes)").font(.se(13)).foregroundStyle(SE.ink3).monospacedDigit()
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(c.isLiked(by: uid) ? String(localized: "Unlike, \(c.likes) likes") : String(localized: "Like, \(c.likes) likes"))
                }
            }
        }
        .padding(.leading, indented ? 44 : 0)
        .overlay(alignment: .topLeading) {
            // the thread line TikTok draws down the left of a reply
            if indented { Rectangle().fill(SE.line).frame(width: 1).padding(.leading, 30).padding(.top, 30) }
        }
        .accessibilityIdentifier("comment-row")
    }

    private func moreReplies(_ top: CommentsStore.Comment, hidden: Int, open: Bool) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                if open { expanded.remove(top.id) } else { expanded.insert(top.id) }
            }
        } label: {
            HStack(spacing: 8) {
                Rectangle().fill(SE.line).frame(width: 24, height: 1)
                Text(open ? String(localized: "Hide replies") : String(localized: "View \(hidden) more replies"))
                    .font(.se(13, .bold)).foregroundStyle(SE.ink3)
                Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(SE.ink3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, 44)
        .accessibilityIdentifier("comment-more-replies")
    }

    private var composer: some View {
        VStack(spacing: 0) {
            Divider()
            if let replyTo {
                HStack(spacing: 6) {
                    Text("Replying to \(replyTo.author)").font(.se(13)).foregroundStyle(SE.ink3)
                    Spacer()
                    Button { self.replyTo = nil } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                        .foregroundStyle(SE.ink3).buttonStyle(.plain)
                }
                .padding(.horizontal, 16).padding(.top, 8)
            }
            HStack(alignment: .bottom, spacing: 10) {
                TextField(replyTo == nil ? String(localized: "Add a comment…") : String(localized: "Write a reply…"), text: $draft, axis: .vertical)
                    .font(.se(16)).lineLimit(1...4).focused($writing)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(SE.line))
                    .accessibilityIdentifier("comment-field")
                Button {
                    let body = draft, parent = replyTo
                    Task {
                        if await store.post(bbl: building.bbl, body: body, replyingTo: parent) {
                            if let parent { expanded.insert(parent.id) }   // your reply may not be the top one
                            draft = ""; replyTo = nil; writing = false
                        }
                    }
                } label: {
                    Text(store.posting ? "…" : String(localized: "Post")).font(.se(16, .bold))
                        .foregroundStyle(canPost ? SE.royalInk : SE.ink3)
                }
                .buttonStyle(.plain).disabled(!canPost || store.posting)
                .accessibilityIdentifier("comment-post")
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            if let e = store.error {
                Text(e).font(.se(13)).foregroundStyle(SE.badInk).padding(.horizontal, 16).padding(.bottom, 8)
            }
        }
        .background(SE.surface)
    }

    private var canPost: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func message(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.se(19, .bold)).foregroundStyle(SE.ink)
            Text(body).font(.se(16)).foregroundStyle(SE.ink2)
        }
        .padding(.top, 24)
        .accessibilityIdentifier("comments-empty")
    }

    private func initials(_ name: String) -> String {
        let parts = name.split(separator: " ").prefix(2)
        let s = parts.compactMap { $0.first }.map(String.init).joined()
        return s.isEmpty ? "?" : s.uppercased()
    }
}

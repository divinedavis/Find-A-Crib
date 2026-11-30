import Foundation
import AuthenticationServices
import Observation
import Supabase

/// HPD registration contacts for one building (public.hpd_contacts). Phone
/// numbers are NOT in here — only a has_phone flag; the number itself lives in
/// the private agent_phones table behind get_agent_phone(), which answers only
/// for Find A Crib Plus subscribers.
struct HPDContacts: Codable, Hashable {
    struct Party: Codable, Hashable {
        let name: String?; let type: String?; let address: String?
        let hasPhone: Bool
        enum CodingKeys: String, CodingKey { case name, type, address, has_phone }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            name = try c.decodeIfPresent(String.self, forKey: .name)
            type = try c.decodeIfPresent(String.self, forKey: .type)
            address = try c.decodeIfPresent(String.self, forKey: .address)
            if let b = try? c.decodeIfPresent(Bool.self, forKey: .has_phone) { hasPhone = b }
            else if let i = try? c.decodeIfPresent(Int.self, forKey: .has_phone) { hasPhone = i != 0 }
            else { hasPhone = false }
        }
        func encode(to e: Encoder) throws {
            var c = e.container(keyedBy: CodingKeys.self)
            try c.encodeIfPresent(name, forKey: .name); try c.encodeIfPresent(type, forKey: .type)
            try c.encodeIfPresent(address, forKey: .address); try c.encode(hasPhone, forKey: .has_phone)
        }
    }
    let bbl: String
    let owner: Party?
    let manager: Party?
    let officer: Party?
}

/// Supabase session + Plus status + the account-only reads (contacts, agent
/// phone) and saved-building sync. Sign-in is OAuth only — no passwords, no
/// email verification (house rule).
@Observable @MainActor
final class AuthService {
    let client: SupabaseClient?
    private(set) var session: Session?
    private(set) var hasPlus = false
    /// True once this account's Plus status is known: confirmed by has_plus()
    /// this launch, or remembered from the last one. Until then `hasPlus` is
    /// only a default false — a paying member opening the app from an alert
    /// saw the Plus upsell flash in the alert sheet and vanish (2026-10-08).
    private(set) var plusKnown = false
    private(set) var busy = false
    var error: String?
    private var contactsCache: [String: HPDContacts] = [:]
    private var phoneCache: [String: String?] = [:]
    /// Hook so saves written locally also land in saved_buildings.
    weak var activity: Activity?
    /// App Store Plus: re-synced to the account on every sign-in.
    weak var plus: PlusStore?

    var isSignedIn: Bool { session != nil }

    /// Everything free for now (owner, 2026-10-01: "make everything free in the
    /// app and website for now"): every Plus feature opens to any signed-in
    /// account and the app offers no Plus. Ads stay; a paying member keeps
    /// no ads (`hasPlus` still means "pays"). Server twin: has_features()
    /// (db/0043). To restore paid gating set this false AND make
    /// has_features() call has_plus(); the website has FEATURES_FREE.
    static let featuresFree = true
    var hasFeatures: Bool { isSignedIn && (Self.featuresFree || hasPlus) }

    /// Bedbug + rodent records are free for every account, for good (owner,
    /// 2026-10-12: "should be free on web and iphone") — never Plus, even if
    /// paid gating returns. Same rule as the website.
    var pestAccess: Bool { isSignedIn }
    /// True once the stored session has been confirmed (or refreshed) at
    /// launch. Until then `session` may be an expired token that every API
    /// call rejects — which showed a signed-in owner the Lotteries sign-up
    /// screen for a few seconds (2026-09-19). The launch splash waits on it.
    private(set) var restored = false
    var email: String? { session?.user.email }
    var configured: Bool { client != nil }

    init() {
        let info = Bundle.main.infoDictionary ?? [:]
        if let host = info["SUPABASE_HOST"] as? String, !host.isEmpty,
           let key = info["SUPABASE_ANON_KEY"] as? String, !key.isEmpty,
           let url = URL(string: "https://\(host)") {
            client = SupabaseClient(supabaseURL: url, supabaseKey: key)
            session = client?.auth.currentSession
            if let uid = session?.user.id, let cached = Self.cachedPlus(uid: uid) {
                hasPlus = cached; plusKnown = true
            }
            // UI tests: stand in for a Plus member (the simulator is signed out).
            if CommandLine.arguments.contains("--plus-demo") { hasPlus = true; plusKnown = true }
        } else {
            client = nil   // a build without Secrets.xcconfig: the app still works, signed out
        }
    }

    /// Confirm the stored session before the app shows: `auth.session`
    /// returns it as-is when still valid and refreshes it when expired. Capped
    /// at 3 s so a phone with no signal is not held on the splash; it then
    /// keeps the stored session and listen() sorts out the refresh.
    func restore() async {
        defer { restored = true }
        guard let client, session != nil else { return }
        let fresh: Session? = await withTaskGroup(of: Session?.self) { g in
            g.addTask { try? await client.auth.session }
            g.addTask { try? await Task.sleep(for: .seconds(3)); return nil }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first
        }
        if let fresh { session = fresh }
    }

    /// Long-running: follows the auth stream for the life of the app.
    func listen() async {
        guard let client else { return }
        for await (event, s) in client.auth.authStateChanges {
            switch event {
            case .initialSession, .signedIn, .tokenRefreshed, .userUpdated:
                let wasSignedIn = session != nil
                session = s
                ReviewPrompt.shared.signedIn = s != nil
                if s != nil {
                    // A brand-new account: the rating ask comes on the next open today.
                    if event == .signedIn, let u = s?.user, Date().timeIntervalSince(u.createdAt) < 600 { ReviewPrompt.shared.noteSignup() }
                    await refreshPlus()
                    if !wasSignedIn || event == .signedIn { await syncSaves(); await plus?.sync() }
                }
            case .signedOut, .userDeleted:
                ReviewPrompt.shared.signedIn = false
                session = nil; hasPlus = false; plusKnown = false; contactsCache = [:]; phoneCache = [:]
                // Their saved buildings and lotteries leave iPhone search.
                SpotlightIndex.update(signedIn: false, saved: [], lotteries: [])
                await PushService.shared.sessionEnded()
                await CasaWatch.shared.load(token: nil)   // forget this account's alert
            default: break
            }
        }
    }

    // MARK: sign-in

    func signInWithApple() async {
        await run(provider: "apple") {
            let cred = try await AppleSignInService.authorize()
            // Send the nonce only when Apple put the claim in the token.
            let claim = IDToken.stringClaim("nonce", from: cred.idToken)
            try await self.client!.auth.signInWithIdToken(credentials: .init(provider: .apple, idToken: cred.idToken, nonce: claim == nil ? nil : cred.nonce))
        }
    }

    /// Supabase's web OAuth flow (PKCE) in an ASWebAuthenticationSession,
    /// using the site's existing Google client — no separate iOS OAuth client.
    /// The authorize URL is opened at findacrib.com, which nginx bounces to
    /// GoTrue, so the consent dialog says "findacrib.com" not the project ref.
    func signInWithGoogle() async {
        await run(provider: "google") {
            let client = self.client!
            let redirect = URL(string: "findacrib://auth-callback")!
            let url = try client.auth.getOAuthSignInURL(provider: .google, redirectTo: redirect)
            var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            comps.scheme = "https"; comps.host = "findacrib.com"; comps.port = nil
            let callback = try await WebAuth.run(url: comps.url!, callbackScheme: "findacrib")
            if WebAuth.isDeclined(callback) { throw WebAuth.Failure.cancelled }
            _ = try await client.auth.session(from: callback)
        }
    }

    // MARK: email + password (the website's accounts; autoconfirmed, no verification step)

    func signIn(email: String, password: String) async {
        await run(provider: "email") { try await self.client!.auth.signIn(email: email, password: password) }
    }

    func signUp(email: String, password: String) async {
        await run {
            let r = try await self.client!.auth.signUp(email: email, password: password)
            if r.session == nil { self.error = String(localized: "Account created — sign in to continue.") }
        }
    }

    /// Emails a recovery link that lands on findacrib.com/reset/, where the
    /// new password is set; the app just needs the address.
    func sendPasswordReset(email: String) async -> Bool {
        var ok = false
        await run {
            try await self.client!.auth.resetPasswordForEmail(email, redirectTo: URL(string: "https://findacrib.com/reset/"))
            ok = true
        }
        return ok
    }

    func signOut() async {
        guard let client else { return }
        // Before the session goes: stop this phone getting the account's alerts.
        await PushService.shared.unregister()
        try? await client.auth.signOut()
        session = nil; hasPlus = false; plusKnown = false
        SpotlightIndex.update(signedIn: false, saved: [], lotteries: [])
    }

    /// App Store 5.1.1(v). delete_account() cascades every user-owned table.
    func deleteAccount() async {
        await run {
            try await self.client!.rpc("delete_account").execute()
            try? await self.client!.auth.signOut()
            self.session = nil; self.hasPlus = false; self.plusKnown = false
            SpotlightIndex.update(signedIn: false, saved: [], lotteries: [])
        }
    }

    /// `provider` names a sign-in attempt so its outcome is recorded —
    /// succeeded, cancelled or failed — never the credentials.
    private func run(provider: String? = nil, _ block: @escaping () async throws -> Void) async {
        guard client != nil else { error = String(localized: "Sign-in isn't configured in this build."); return }
        busy = true; error = nil; defer { busy = false }
        do {
            try await block()
            if let provider { Analytics.shared.track("signin", ["provider": provider, "result": "ok"]) }
        } catch {
            if (error as? AppleSignInService.Failure) == .cancelled || (error as? WebAuth.Failure) == .cancelled {
                if let provider { Analytics.shared.track("signin", ["provider": provider, "result": "cancelled"]) }
                return
            }
            let text = error.localizedDescription
            if text.localizedCaseInsensitiveContains("cancel") {
                if let provider { Analytics.shared.track("signin", ["provider": provider, "result": "cancelled"]) }
                return
            }
            // Why it failed, in the event: a user on build 60 hit six Apple
            // failures in a row on 2026-09-19 and the row said only "error",
            // so there was nothing to debug (owner, 2026-09-20). Domain, code
            // and Apple's own message — never a token or an address.
            let ns = error as NSError
            if let provider {
                Analytics.shared.track("signin", ["provider": provider, "result": "error",
                                                  "domain": ns.domain, "code": ns.code,
                                                  "text": String(text.prefix(140))])
            }
            self.error = Self.signInMessage(for: error)
        }
    }

    /// What the person reads when sign-in fails. Apple's `.unknown` (1000)
    /// survives our retry when the phone itself can't do Sign in with Apple —
    /// typically no Apple Account in Settings, or Screen Time limits — and its
    /// own text ("The operation couldn't be completed…") tells nobody what to
    /// do. One person hit it six times in three minutes on 2026-10-02 (build
    /// 105, likely App Review). Everything else keeps Apple's/Supabase's words.
    nonisolated static func signInMessage(for error: Error) -> String {
        if let e = error as? ASAuthorizationError, e.code == .unknown || e.code == .notHandled || e.code == .failed {
            return String(localized: "Sign in with Apple isn't available on this iPhone right now. Check that you're signed in to an Apple Account in Settings, or use Google or email instead.")
        }
        return error.localizedDescription
    }

    // MARK: Plus + gated reads

    func refreshPlus() async {
        if CommandLine.arguments.contains("--plus-demo") { return }
        guard let client, let uid = session?.user.id else { hasPlus = false; plusKnown = false; return }
        if !plusKnown, let cached = Self.cachedPlus(uid: uid) { hasPlus = cached; plusKnown = true }
        // A failed check keeps what we knew rather than downgrading a member.
        guard let v: Bool = try? await client.rpc("has_plus", params: ["uid": uid.uuidString]).execute().value else { return }
        hasPlus = v; plusKnown = true
        Self.cachePlus(v, uid: uid)
    }

    /// Last confirmed has_plus() per account, so a cold launch (e.g. from a
    /// tapped alert) knows a member before the network answers.
    nonisolated static func cachedPlus(uid: UUID, defaults: UserDefaults = .standard) -> Bool? {
        defaults.object(forKey: "plus.\(uid.uuidString)") as? Bool
    }
    nonisolated static func cachePlus(_ v: Bool, uid: UUID, defaults: UserDefaults = .standard) {
        defaults.set(v, forKey: "plus.\(uid.uuidString)")
    }

    func contacts(for bbl: String) async -> HPDContacts? {
        guard let client, isSignedIn else { return nil }
        if let c = contactsCache[bbl] { return c }
        let rows: [HPDContacts]? = try? await client.from("hpd_contacts").select("bbl,owner,manager,officer").eq("bbl", value: bbl).limit(1).execute().value
        if let c = rows?.first { contactsCache[bbl] = c; return c }
        return nil
    }

    /// Find A Crib Plus only (owner, 2026-10-12: "make agents phone number a
    /// paid feature") — get_agent_phone() returns null for everyone else,
    /// whatever everything-free mode says.
    func agentPhone(for bbl: String) async -> String? {
        guard let client, hasPlus else { return nil }
        if let cached = phoneCache[bbl] { return cached }
        let v: String? = try? await client.rpc("get_agent_phone", params: ["p_bbl": bbl]).execute().value
        phoneCache[bbl] = v
        return v
    }

    // MARK: saved buildings ↔ saved_buildings

    private struct SavedRow: Codable { let user_id: String; let bbl: String }

    /// On sign-in: push local saves up (insert-only, duplicates ignored), then
    /// pull the account's list down — same merge the website does.
    func syncSaves() async {
        guard let client, let uid = session?.user.id, let activity else { return }
        let local = activity.saved
        if !local.isEmpty {
            let rows = local.map { SavedRow(user_id: uid.uuidString, bbl: $0) }
            _ = try? await client.from("saved_buildings").upsert(rows, onConflict: "user_id,bbl", ignoreDuplicates: true).execute()
        }
        struct Row: Codable { let bbl: String }
        if let remote: [Row] = try? await client.from("saved_buildings").select("bbl").eq("user_id", value: uid.uuidString).order("created_at", ascending: false).execute().value {
            activity.mergeRemoteSaves(remote.map(\.bbl))
        }
    }

    func remoteToggle(bbl: String, saved: Bool) {
        guard let client, let uid = session?.user.id else { return }
        Task {
            if saved { _ = try? await client.from("saved_buildings").insert(SavedRow(user_id: uid.uuidString, bbl: bbl)).execute() }
            else { _ = try? await client.from("saved_buildings").delete().eq("user_id", value: uid.uuidString).eq("bbl", value: bbl).execute() }
        }
    }
}

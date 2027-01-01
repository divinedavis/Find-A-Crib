import SwiftUI

/// "Email me the minute one opens" — the borough alerts the website offers at
/// findacrib.com/alerts/, subscribed from the app with the same filters the
/// web form has: boroughs, what to hear about, a rent cap and a household
/// income (2026-09-08). Reached from the Alerts pill on the Available-now,
/// Accepting-vouchers and Lotteries results, and from Profile. Requires an
/// account so the address is a real one the person controls; the
/// subscription itself is the site's, keyed by email, so it also shows up
/// if they later use the web form — and, signed in, the sheet loads what
/// that email already gets so it can be changed here.
struct AlertsSheet: View {
    /// The search that opened the sheet, to prefill from; nil from Profile.
    var query: SearchQuery? = nil
    /// Opened from the Lotteries tab's Filter: Beds sits on top (2026-10-17).
    var showsBeds = false
    /// Opened from a re-rental card's alerts button (2026-10-27): re-rentals
    /// in that card's borough ("Bk"), whatever the search was.
    var rerentalBorough: String? = nil
    @Environment(DataStore.self) private var store
    @Environment(AuthService.self) private var auth
    @Environment(\.dismiss) private var dismiss

    @State private var boroughs: Set<String> = []
    @State private var kinds: Set<String> = []
    @State private var maxRent = ""
    @State private var income = ""
    /// Household size (2026-10-03): lets the sender check a re-rental's flyer
    /// income limits for the right row. 0 = not given.
    @State private var household = 0
    @State private var showPlus = false
    @State private var busy = false
    @State private var done = false
    @State private var error: String?
    /// True once /api/alerts/prefs said this email already has alerts —
    /// the button then reads "Save changes", as on the web.
    @State private var editing = false
    @State private var loadingPrefs = false

    private static let kindRows: [(key: String, name: String, sub: String)] = [
        ("rerental", String(localized: "Re-rentals"), String(localized: "A vacated affordable apartment an HPD marketing agent re-rents directly, usually first come, first served")),
        ("voucher", String(localized: "Voucher listings"), String(localized: "A landlord newly accepting Section 8 / vouchers on AffordableHousing.com")),
        ("lottery", String(localized: "Lotteries & waitlists"), String(localized: "Housing Connect and HCR lotteries, Mitchell-Lama waitlists")),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if done {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("You're on the list").font(.se(26, .bold)).foregroundStyle(SE.ink)
                            Text(auth.hasPlus
                                 ? String(localized: "The minute something opens, you'll get a notification on this phone and an email.")
                                 : String(localized: "Every morning at 8 AM you'll get a notification on this phone and an email."))
                                .font(.se(17)).foregroundStyle(SE.ink2)
                            pushStateLine
                            if !auth.hasPlus { RealtimeUpsell(source: "alerts_done") { showPlus = true } }
                            Text("Change boroughs or stop the alerts any time here or at findacrib.com/alerts/.").font(.se(15)).foregroundStyle(SE.ink3)
                        }
                        SEPrimaryButton(title: String(localized: "Done")) { dismiss() }
                    } else {
                        Text(editing ? String(localized: "Your alerts") : String(localized: "Get alerts when one opens")).font(.se(26, .bold)).foregroundStyle(SE.ink)
                        Text(auth.hasPlus
                             ? String(localized: "In-app notifications and emails to \(auth.email ?? String(localized: "your account email")) the minute a lottery or re-rental opens.")
                             : String(localized: "In-app notifications and emails to \(auth.email ?? String(localized: "your account email")) at 8 AM daily. Upgrade to Plus for instant notifications and emails."))
                            .font(.se(16)).foregroundStyle(SE.ink2)
                        if editing { pushStateLine }
                        if loadingPrefs {
                            HStack(spacing: 8) { ProgressView().tint(SE.royalInk); Text("Loading what this email gets today…").font(.se(14)).foregroundStyle(SE.ink3) }
                        } else if editing {
                            Text("These are the alerts this address gets today. Change anything and tap Save changes.")
                                .font(.se(14)).foregroundStyle(SE.ink3).accessibilityIdentifier("alerts-editing-note")
                        }

                        if showsBeds { LotteryBedsPicker(); LotteryLaundryPicker() }
                        Text("Boroughs").font(.se(15, .bold)).foregroundStyle(SE.ink2).textCase(.uppercase)
                        VStack(spacing: 0) {
                            ForEach(Borough.all, id: \.code) { b in
                                checkRow(b.name, nil, on: boroughs.contains(b.code)) {
                                    if boroughs.contains(b.code) { boroughs.remove(b.code) } else { boroughs.insert(b.code) }
                                }
                            }
                        }
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(SE.line))

                        Text("Tell me about").font(.se(15, .bold)).foregroundStyle(SE.ink2).textCase(.uppercase)
                        VStack(spacing: 0) {
                            ForEach(Self.kindRows, id: \.key) { k in
                                checkRow(k.name, k.sub, on: kinds.contains(k.key)) {
                                    if kinds.contains(k.key) { kinds.remove(k.key) } else { kinds.insert(k.key) }
                                }
                            }
                        }
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(SE.line))

                        Text("Only if it fits (optional)").font(.se(15, .bold)).foregroundStyle(SE.ink2).textCase(.uppercase)
                        HStack(spacing: 12) {
                            numField(String(localized: "Max rent, $/month"), "e.g. 2000", $maxRent).accessibilityIdentifier("alerts-max-rent")
                            numField(String(localized: "Household income, $/year"), "e.g. 65000", $income).accessibilityIdentifier("alerts-income")
                        }
                        Stepper(household == 0 ? String(localized: "People in your household (optional)") : String(localized: "\(household) people in your household"),
                                value: $household, in: 0...8)
                            .font(.se(16)).accessibilityIdentifier("alerts-household")
                        Text("A lottery or re-rental is sent only when a unit's rent is at or under your cap and your household income falls in one of its income bands. Leave both blank to hear about everything. Your income and household also mark which lotteries and re-rentals you qualify for in the Lotteries tab.")
                            .font(.se(14)).foregroundStyle(SE.ink3)

                        if let error { Text(error).font(.se(15)).foregroundStyle(SE.badInk) }
                        SEPrimaryButton(title: busy ? "…" : (editing ? String(localized: "Save changes") : String(localized: "Turn on alerts"))) { Task { await subscribe() } }
                            .disabled(busy || boroughs.isEmpty || kinds.isEmpty)
                            .opacity((boroughs.isEmpty || kinds.isEmpty) ? 0.5 : 1)
                            .accessibilityIdentifier("alerts-subscribe")
                        Text(editing ? String(localized: "Stop the emails any time from the link at the bottom of one, or at findacrib.com/alerts/.")
                                     : String(localized: "This replaces any borough alert already set up for this email on findacrib.com."))
                            .font(.se(14)).foregroundStyle(SE.ink3)
                    }
                }
                .padding(16)
            }
            .background(SE.surface)
            .navigationTitle(showsBeds ? String(localized: "Filter") : String(localized: "Alerts")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .task { await PushService.shared.refreshStatus() }
            .sheet(isPresented: $showPlus) { PaywallView(source: "realtime") }
        }
        .onAppear { seed() }
        .task { await loadPrefs() }
        .accessibilityIdentifier("alerts-sheet")
    }

    private func numField(_ label: String, _ placeholder: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.se(14, .semibold)).foregroundStyle(SE.ink2)
            SEFieldBox {
                TextField(placeholder, text: text).keyboardType(.numberPad).font(.se(18)).padding(.horizontal, 12)
            }
        }
    }

    /// The income here also filters the Lotteries list to what they qualify
    /// for (owner, 2026-10-08: the separate "what you qualify for" row went
    /// into Edit boroughs). Blank income clears it; no household = 1.
    static func syncQualify(income: Int?, household: Int, into q: Qualify = .shared) {
        if let income { q.set(household: max(household, 1), income: income) } else { q.clear() }
    }

    /// Digits of a typed dollar figure, or nil when blank; -1 when it is not
    /// a number at all (the server would reject it, so say so first).
    static func dollars(_ s: String) -> Int? {
        let t = s.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "$", with: "").trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return nil }
        return Int(Double(t) ?? -1)
    }

    private var fitPhrase: String {
        var fit: [String] = []
        if let r = Self.dollars(maxRent), r > 0 { fit.append(String(localized: "rent up to $\(r.formatted())")) }
        if let i = Self.dollars(income), i > 0 { fit.append(String(localized: "an income band that includes $\(i.formatted())/yr")) }
        return fit.isEmpty ? "" : String(localized: " with ") + fit.joined(separator: String(localized: " and "))
    }

    private var boroughPhrase: String {
        let names = Borough.all.filter { boroughs.contains($0.code) }.map(\.name)
        if names.count == Borough.all.count { return String(localized: "all five boroughs") }
        return names.count <= 1 ? (names.first ?? String(localized: "your borough")) : names.dropLast().joined(separator: ", ") + String(localized: " and ") + names.last!
    }

    /// What this email already gets, from the site, so the sheet edits the
    /// live subscription instead of blindly replacing it. Needs the session
    /// token: the API takes the email from the verified session only.
    private func loadPrefs() async {
        guard let token = auth.session?.accessToken else { return }
        loadingPrefs = true; defer { loadingPrefs = false }
        var req = URLRequest(url: URL(string: "https://findacrib.com/api/alerts/prefs")!, timeoutInterval: 15)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (j["exists"] as? Bool) == true, (j["unsubscribed"] as? Bool) != true else { return }
        if let b = j["boroughs"] as? [String], !b.isEmpty { boroughs = Set(b) }
        if let k = j["kinds"] as? [String], !k.isEmpty { kinds = Set(k) }
        if let r = j["max_rent"] as? Int { maxRent = String(r) }
        if let i = j["income"] as? Int { income = String(i) }
        if let h = j["household_size"] as? Int { household = h }
        // Sizes already on the subscription show in the Beds row.
        if case .adopt(let b) = AlertBeds.reconcile(server: j["beds"] as? [Int], local: AlertBeds.stored(), subscribed: true) {
            AlertBeds.store(b)
        }
        editing = true
    }

    /// Prefill from the search: its boroughs (neighborhood picks collapse to
    /// their borough) and the kind that matches the view it came from.
    private func seed() {
        // The income on this phone (the Lotteries list's qualify filter) is
        // edited here since 2026-10-08 — prefs from the server override it.
        if let i = Qualify.shared.income { income = String(i) }
        if let h = Qualify.shared.household { household = h }
        if let rerentalBorough { boroughs = [rerentalBorough]; kinds = ["rerental"]; return }
        guard let query else { kinds = ["lottery", "rerental"]; return }
        var b: Set<String> = []
        for l in query.locations {
            switch l {
            case .borough(let c): b.insert(c)
            case .neighborhood(let n): if let c = store.boroughOfNeighborhood[n] { b.insert(c) }
            default: break
            }
        }
        boroughs = b
        let n = query.normalized
        var k: Set<String> = []
        if n.vouchersOnly { k.insert("voucher") }
        if n.hcrOnly { k.insert("lottery") }
        if k.isEmpty { k = ["rerental"] }
        kinds = k
    }

    private func checkRow(_ title: String, _ sub: String?, on: Bool, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: on ? "checkmark.square.fill" : "square")
                    .font(.system(size: 22)).foregroundStyle(on ? SE.royalInk : SE.line)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.se(18, .semibold)).foregroundStyle(SE.ink)
                    if let sub { Text(sub).font(.se(14)).foregroundStyle(SE.ink2) }
                }
                Spacer(minLength: 0)
            }
            .padding(12).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Rectangle().fill(SE.line).frame(height: 1) }
    }

    /// Where phone alerts stand, with the one action that fixes it: ask
    /// (never asked yet) or Settings (turned off). Nothing when they are on.
    @ViewBuilder private var pushStateLine: some View {
        let push = PushService.shared
        let line = PushService.stateLine(status: push.status, registration: push.registration)
        switch push.status {
        case .authorized, .provisional, .ephemeral:
            if line.ok {
                HStack(spacing: 6) {
                    Image(systemName: "bell.badge.fill").foregroundStyle(SE.goodInk)
                    Text(line.text).font(.se(15, .semibold)).foregroundStyle(SE.goodInk)
                }.accessibilityIdentifier("alerts-push-on")
            } else {
                // Allowed but not (yet) filed: retry the registration on tap.
                Button { Task { await push.reregisterIfAuthorized() } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: push.registration == .failed ? "exclamationmark.triangle.fill" : "bell.badge")
                        Text(line.text).font(.se(15, .semibold))
                    }.foregroundStyle(push.registration == .failed ? SE.warnInk : SE.ink2)
                }.buttonStyle(.plain).accessibilityIdentifier("alerts-push-pending")
            }
        case .denied:
            Button { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "bell.slash.fill")
                    Text(line.text).font(.se(15, .semibold))
                    Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .bold))
                }.foregroundStyle(SE.warnInk)
            }.buttonStyle(.plain).accessibilityIdentifier("alerts-push-settings")
        default:
            Button { Task { await push.requestAfterAlerts(); await push.refreshStatus() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "bell.badge")
                    Text(line.text).font(.se(15, .bold))
                }.foregroundStyle(SE.royalInk)
            }.buttonStyle(.plain).accessibilityIdentifier("alerts-push-enable")
        }
    }

    private func subscribe() async {
        guard let email = auth.email else { error = String(localized: "Sign in first."); return }
        let rent = Self.dollars(maxRent), inc = Self.dollars(income)
        if let rent, !(100...20000).contains(rent) { error = String(localized: "Max rent should be a number of dollars per month, between 100 and 20,000."); return }
        if let inc, !(1000...2_000_000).contains(inc) { error = String(localized: "Income should be a number of dollars per year, between 1,000 and 2,000,000."); return }
        busy = true; error = nil
        defer { busy = false }
        do {
            var req = URLRequest(url: URL(string: "https://findacrib.com/api/alerts/subscribe")!, timeoutInterval: 20)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            // The API takes the address from the verified session, not the body.
            if let token = auth.session?.accessToken { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            var payload: [String: Any] = ["email": email, "boroughs": Array(boroughs).sorted(), "kinds": Array(kinds).sorted()]
            if let rent { payload["max_rent"] = rent }
            if let inc { payload["income"] = inc }
            if household > 0 { payload["household_size"] = household }
            // The Beds choice rides along (2026-11-24): alerts follow it too.
            payload["beds"] = AlertBeds.stored()
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if code == 200, (body?["ok"] as? Bool) == true {
                // Alerts need no Plus since 2026-10-01; the API's plus_required is always false.
                Analytics.shared.track("alerts_saved", ["editing": editing, "kinds": kinds.count])
                // Turning alerts on is the other good moment. Not on an edit:
                // changing a rent cap is housekeeping, not delight.
                if !editing { ReviewPrompt.shared.record(.alerts) }
                Self.syncQualify(income: inc, household: household)
                done = true
                Task { await LotteryFeed.shared.refresh() }
                // The one moment we ask for notification permission: alerts
                // were just turned on. Editing an existing subscription only
                // re-registers if permission is already there.
                // Also for an edit: a subscriber from before push existed has
                // never been asked, and saving their alerts is the moment.
                Task { await PushService.shared.requestAfterAlerts(); await PushService.shared.refreshStatus() }
                return
            }
            switch body?["error"] as? String {
            case "signup_cap": error = String(localized: "Sign-ups are paused for today — try again tomorrow.")
            case "invalid_email": error = String(localized: "Your account email doesn't look valid. Update it under Profile.")
            case "no_borough": error = String(localized: "Pick at least one borough.")
            case "sign_in_required": error = String(localized: "Your session expired — sign in again under Profile.")
            case "bad_rent": error = String(localized: "Max rent should be a number of dollars per month, between 100 and 20,000.")
            case "bad_income": error = String(localized: "Income should be a number of dollars per year, between 1,000 and 2,000,000.")
            default: error = code == 429 ? String(localized: "Too many tries — give it an hour.") : String(localized: "Couldn't reach findacrib.com just now. Try again.")
            }
        } catch { self.error = String(localized: "Couldn't reach findacrib.com just now. Try again.") }
    }
}

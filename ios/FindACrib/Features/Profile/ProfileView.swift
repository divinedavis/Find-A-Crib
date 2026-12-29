import SwiftUI
import AuthenticationServices

struct ProfileView: View {
    @Environment(DataStore.self) private var store
    @Environment(Activity.self) private var activity
    @Environment(AuthService.self) private var auth
    @Environment(AppNav.self) private var nav
    @Environment(\.openURL) private var openURL
    @State private var confirmDelete = false
    @State private var showPaywall = false
    /// Which email sign-in is open. One value, so the sheet can't open with
    /// a stale mode: two flags set together opened the plain sheet first,
    /// which focused Email (2026-10-15, caught by the Profile UI test).
    @State private var emailSheet: EmailSheet?
    enum EmailSheet: Identifiable { case plain, alerts; var id: Self { self } }
    /// The sign-in sheet was opened to set up alerts (not by "Continue with
    /// email"): show Apple/Google first and don't raise the keyboard.
    @State private var showAlerts = false
    @State private var confirmTurnOff = false
    @State private var turnOffFailed = false
    @State private var showPacket = false
    @State private var showLive = false
    /// The referral preview's sheet (see ReferralPreview.swift).
    @State private var showReferral = ReferralPreview.opensSheet
    @State private var showBrokerFee = false
    @State private var showLeaseReview = false
    @State private var homeTool: HomeTool?
    @Environment(PlusStore.self) private var plus
    @AppStorage("hereTo") private var hereTo = "Rent"
    @AppStorage(HolidayIcon.settingKey) private var holidayIcons = true
    @AppStorage("homeBorough") private var homeBorough = "Brooklyn"
    @State private var refreshing = false
    @State private var shareUsage = Analytics.shared.enabled

    /// Which folding sections are open (owner, 2026-12-02: the "glass card +
    /// switches" Profile, option C). Alerts starts open, as in the mock-up.
    @State private var open: Set<String> = ["alerts"]
    @State private var showAccount = false
    @State private var kindBusy: String?
    @State private var kindFailed = false
    @Environment(\.colorScheme) private var scheme
    private var feed: LotteryFeed { LotteryFeed.shared }
    /// The frosted card lightens the graphite, so its red is a step lighter
    /// in Dark (SE.badInk is 3.8:1 there, 0xFCA5A5 is over 7:1).
    private var cardRed: Color { scheme == .dark ? Color(hex: 0xFCA5A5) : SE.badInk }
    private var crib: CasaWatch { CasaWatch.shared }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header.retapTopAnchor()
                topCard.padding(.top, 14)
                if ReferralPreview.on { referralButton.padding(.top, 12) }
                if let e = auth.error, !auth.isSignedIn { Text(e).font(.se(14)).foregroundStyle(SE.badInk).padding(.horizontal, 20).padding(.top, 8) }
                if kindFailed {
                    Text("Couldn't change your alerts just now. Try again in a minute.")
                        .font(.se(14)).foregroundStyle(SE.badInk).padding(.horizontal, 20).padding(.top, 8)
                }
                VStack(spacing: 0) {
                    alertsSection
                    renterTools
                    homeTools
                    lookAndPrivacy
                    dataSection
                    aboutSection
                }
                .padding(.horizontal, 14).padding(.top, 18)
                Text("Find A Crib \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "")) · Not a broker. Building data from NYS HCR and NYC HPD open data.")
                    .font(.se(13)).foregroundStyle(SE.ink3).padding(20)
                Color.clear.frame(height: 100)
            }
            .readableColumn()
        }
        .background(GlassBackdrop().ignoresSafeArea())
        .sheet(isPresented: $showPaywall) { PaywallView(source: "profile") }
        .sheet(item: $emailSheet) { EmailSignInView(offersSocialSignIn: $0 == .alerts, forAlerts: $0 == .alerts) }
        .sheet(isPresented: $showAlerts) { AlertsSheet() }
        .alert(String(localized: "Turn off alerts?"), isPresented: $confirmTurnOff) {
            Button("Turn off alerts", role: .destructive) {
                Task { turnOffFailed = !(await LotteryFeed.shared.turnOff()) }
            }
            Button("Keep them", role: .cancel) {}
        } message: {
            Text("You'll stop getting notifications and emails about new lotteries and re-rentals.")
        }
        .sheet(isPresented: $showPacket) { PacketView() }
        .sheet(isPresented: $showLive) { LiveSettingsView() }
        .sheet(isPresented: $showReferral) { ReferralSheet() }
        .sheet(isPresented: $showBrokerFee) { BrokerFeeView() }
        .sheet(isPresented: $showLeaseReview) { LeaseReviewView() }
        .sheet(item: $homeTool) { t in
            switch t {
            case .repair: RepairView()
            case .rentIncrease: RentIncreaseView()
            case .rights: RightsView()
            case .renewal: RenewalView()
            }
        }
        .onChange(of: nav.showPaywall) { _, on in if on { showPaywall = true; nav.showPaywall = false } }
        .onChange(of: nav.openTool) { _, t in if let t { homeTool = t; nav.openTool = nil } }
        .onChange(of: nav.openBrokerFee) { _, on in if on { showBrokerFee = true; nav.openBrokerFee = false } }
        // The notifications card sends people here to set alerts up.
        // Signed out, the sign-in sheet comes first and the alerts
        // sheet follows once there is an account.
        .onChange(of: nav.showAlerts) { _, on in
            if on { if auth.isSignedIn { showAlerts = true; nav.showAlerts = false } else { emailSheet = .alerts } }
        }
        .onChange(of: auth.isSignedIn) { _, on in
            if on, nav.showAlerts { showAlerts = true; nav.showAlerts = false }
        }
        .onAppear {
            if nav.showPaywall { showPaywall = true; nav.showPaywall = false }
            if let t = nav.openTool { homeTool = t; nav.openTool = nil }
            if nav.openBrokerFee { showBrokerFee = true; nav.openBrokerFee = false }
            if nav.showAlerts { if auth.isSignedIn { showAlerts = true; nav.showAlerts = false } else { emailSheet = .alerts } }
        }
        .alert(String(localized: "Delete your account?"), isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { Task { await auth.deleteAccount() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Removes your account and its saved buildings on findacrib.com. This can't be undone.") }
        .task { await PushService.shared.refreshStatus() }
    }

    // MARK: Header and the glass card

    private var initial: String {
        auth.isSignedIn ? String(auth.email?.first.map { String($0).uppercased() } ?? "•") : ""
    }

    private var header: some View {
        HStack {
            Text("Profile").font(.se(36, .bold)).foregroundStyle(SE.ink).accessibilityIdentifier("profile-title")
            Spacer()
            ZStack {
                Circle().fill(RadialGradient(colors: [Color(hex: 0x9AA0A8), Color(hex: 0x4A4E55)], center: UnitPoint(x: 0.35, y: 0.3), startRadius: 2, endRadius: 30))
                Circle().stroke(.white.opacity(0.25), lineWidth: 2)
                if initial.isEmpty { Image(systemName: "person.fill").font(.system(size: 19)).foregroundStyle(.white) }
                else { Text(verbatim: initial).font(.se(18, .bold)).foregroundStyle(.white) }
            }
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 20).padding(.top, 8)
    }

    private var topCard: some View {
        VStack(spacing: 0) {
            if auth.isSignedIn || CommandLine.arguments.contains("--plus-card-demo") { plusRow }
            if auth.isSignedIn {
                cardRow(icon: "at", title: auth.email ?? "", bold: false) {
                    Image(systemName: showAccount ? "chevron.up" : "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(SE.ink3)
                } action: { withAnimation(.snappy) { showAccount.toggle() } }
                // The audit calls a bare address "not human-readable" (2026-11-17).
                .accessibilityLabel(Text("Signed in as \((auth.email ?? "").replacingOccurrences(of: "@", with: " at ").replacingOccurrences(of: ".", with: " dot "))"))
                .accessibilityIdentifier("profile-account")
                if showAccount {
                    HStack(spacing: 14) {
                        Button { Task { await auth.signOut() } } label: {
                            Text("Sign out").font(.se(17, .bold)).foregroundStyle(SE.royalInk).frame(minHeight: 44)
                        }.buttonStyle(.plain).accessibilityIdentifier("sign-out")
                        Spacer()
                        Button(role: .destructive) { confirmDelete = true } label: {
                            Text("Delete account").font(.se(16, .semibold)).foregroundStyle(cardRed).frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("delete-account")
                    }
                    .padding(.horizontal, 18)
                }
                cardDivider
                alertSwitch(icon: "ticket.fill", title: String(localized: "Lottery alerts"), kind: "lottery")
                alertSwitch(icon: "key.fill", title: String(localized: "Re-rental alerts"), kind: "rerental")
                cribSwitch
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Guest").font(.se(22, .bold)).foregroundStyle(SE.ink)
                    Text("Sign in to sync your saves and see managing agents.").font(.se(15)).foregroundStyle(SE.ink2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.top, 12)
                if auth.configured {
                    VStack(spacing: 10) {
                        SocialSignInButtons()
                        Button { emailSheet = .plain } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "envelope.fill").font(.system(size: 16, weight: .bold)).foregroundStyle(SE.royalInk)
                                Text("Continue with email").font(.se(18, .semibold)).foregroundStyle(SE.ink)
                            }
                            .frame(maxWidth: .infinity).frame(height: 50)
                            .background(SE.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(SE.line))
                        }
                        .buttonStyle(.plain).accessibilityIdentifier("sign-in-email").disabled(auth.busy)
                        if auth.busy { ProgressView().tint(SE.royalInk) }
                        Text("Your saves on this phone merge into the account.").font(.se(14)).foregroundStyle(SE.ink2)
                    }
                    .padding(.horizontal, 18).padding(.vertical, 12)
                }
                cardDivider
                // A link like its neighbours, not grey text (owner, 2026-10-15).
                cardRow(icon: "bell.fill", title: String(localized: "Alerts"), bold: false) {
                    HStack(spacing: 4) { Text("Sign in to set up").font(.se(16, .semibold)); Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)) }
                        .foregroundStyle(SE.royalInk)
                } action: { emailSheet = .alerts }
                .accessibilityIdentifier("profile-alerts-signin")
            }
        }
        .padding(.vertical, 6)
        .glassCard()
        .padding(.horizontal, 14)
    }

    /// Preview only (`--referral-preview`, `--referral-preview-row`): the
    /// invite button with the passes moving inside it.
    private var referralButton: some View {
        Button { showReferral = true } label: {
            Group {
                if ReferralPreview.row {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: "Invite a friend").font(.se(19, .bold)).foregroundStyle(SE.ink)
                            Text(verbatim: "You each get \(ReferralPreview.months) months of Plus on us.")
                                .font(.se(15)).foregroundStyle(SE.ink2).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                        ReferralAnimation(noteWidth: 84)
                    }
                    .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 8)
                } else {
                    VStack(spacing: 0) {
                        ReferralAnimation(noteWidth: 164, caption: 22).padding(.top, 14)
                        Text(verbatim: "You each get \(ReferralPreview.months) months of Plus on us.")
                            .font(.se(15)).foregroundStyle(SE.ink2).multilineTextAlignment(.center)
                            .padding(.horizontal, 24).padding(.top, 6)
                        HStack(spacing: 8) {
                            Image(systemName: "square.and.arrow.up").font(.system(size: 14, weight: .bold))
                            Text(verbatim: "Invite a friend").font(.se(16, .bold))
                        }
                        .foregroundStyle(.white).padding(.horizontal, 20).frame(height: 42)
                        .background(SE.royal, in: Capsule())
                        .padding(.top, 14).padding(.bottom, 16)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .glassCard()
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Invite a friend. You each get \(ReferralPreview.months) months of Plus on us."))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("profile-referral")
        .padding(.horizontal, 14)
    }

    /// Plus: an ON chip that manages the subscription, or the price, which
    /// opens the Plus page (the old Plus card's button, same id and words).
    @ViewBuilder private var plusRow: some View {
        let chip = LinearGradient(colors: [Color(hex: 0x167A84), Color(hex: 0x2F5FD0)], startPoint: .leading, endPoint: .trailing)
        if auth.hasPlus {
            cardRow(icon: "sparkles", title: String(localized: "Find A Crib Plus"), bold: true) {
                Text("ON").font(.se(13, .bold)).monospacedDigit().foregroundStyle(.white)
                    .padding(.horizontal, 8).frame(height: 24).background(chip, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } action: { Task { await plus.manage() } }
            .accessibilityHint(Text("Manage subscription"))
        } else {
            HStack(spacing: 14) {
                Image(systemName: "sparkles").font(.system(size: 16, weight: .semibold)).foregroundStyle(SE.ink2).frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Find A Crib Plus").font(.se(17, .semibold)).foregroundStyle(SE.ink)
                    Text("Real-time alerts, AI help and more…").font(.se(13.5)).foregroundStyle(SE.ink2)
                }
                Spacer(minLength: 8)
                Button { showPaywall = true } label: {
                    Text(verbatim: "\(plus.priceText)/mo").font(.se(14, .bold)).monospacedDigit().foregroundStyle(.white)
                        .padding(.horizontal, 10).frame(minHeight: 32).background(chip, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Go Plus · \(plus.priceText)/mo"))
                .accessibilityIdentifier("get-plus")
            }
            .padding(.horizontal, 18).padding(.vertical, 10)
        }
    }

    // MARK: Alert switches

    private func kindOn(_ kind: String) -> Bool {
        feed.subscribed && (feed.kinds.isEmpty || feed.kinds.contains(kind))
    }

    /// Lottery and re-rental alerts, switched in place (owner, 2026-12-02).
    /// Off → on with no alerts yet opens the alerts sheet (boroughs, rent);
    /// turning off the last kind asks first, like Turn off alerts.
    private func alertSwitch(icon: String, title: String, kind: String) -> some View {
        let on = Binding(get: { kindOn(kind) }, set: { want in
            kindFailed = false
            guard feed.subscribed else { if want { showAlerts = true }; return }
            let now = Set(feed.kinds.isEmpty ? ["lottery", "rerental", "voucher"] : feed.kinds)
            if !want, now.subtracting([kind]).isEmpty { confirmTurnOff = true; return }
            kindBusy = kind
            Task { kindFailed = !(await feed.setKind(kind, on: want)); kindBusy = nil }
        })
        return switchRow(icon: icon, title: title, isOn: on, busy: kindBusy == kind, id: "profile-switch-\(kind)")
    }

    /// Your Crib alerts: off stops the building watch here; on opens Your
    /// Crib, where the building and crime kinds are picked.
    private var cribSwitch: some View {
        let on = Binding(get: { crib.watch != nil }, set: { want in
            if want { nav.tab = .casa }
            else if let token = auth.session?.accessToken { Task { await crib.stop(token: token) } }
        })
        return switchRow(icon: "house.fill", title: String(localized: "Your Crib alerts"), isOn: on, busy: crib.busy, id: "profile-switch-casa")
    }

    private func switchRow(icon: String, title: String, isOn: Binding<Bool>, busy: Bool, id: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(SE.ink2).frame(width: 24).accessibilityHidden(true)
            Toggle(isOn: isOn) {
                HStack(spacing: 8) {
                    Text(verbatim: title).font(.se(17)).foregroundStyle(SE.ink)
                    if busy { ProgressView().controlSize(.small) }
                }
            }
            .tint(Color(hex: 0x34C759))
            .disabled(busy)
            .accessibilityIdentifier(id)
        }
        .padding(.horizontal, 18).frame(minHeight: 52)
    }

    // MARK: Folding sections

    private var alertsValue: String {
        guard feed.subscribed else { return String(localized: "off") }
        let n = feed.boroughs.isEmpty ? 5 : feed.boroughs.count
        return String(localized: "\(n) of 5")
    }

    private var alertsSection: some View {
        fold("alerts", icon: "mappin.and.ellipse", title: feed.subscribed ? String(localized: "Boroughs") : String(localized: "Alerts"), value: alertsValue) {
            if feed.subscribed {
                let open = Self.openCounts(feed.all)
                let total = max(1, open.values.reduce(0, +))
                ForEach(Borough.all, id: \.code) { b in
                    let on = feed.boroughs.isEmpty || feed.boroughs.contains(b.code)
                    let n = open[b.name] ?? 0
                    item(pie: on ? Double(n) / Double(total) : 0, title: b.name, value: on ? String(localized: "\(n) open") : String(localized: "off"), dim: !on) {
                        if auth.isSignedIn { showAlerts = true }
                    }
                }
            }
            if auth.isSignedIn {
                item(symbol: "slider.horizontal.3", title: String(localized: "Alert settings"), sub: String(localized: "Boroughs, rent cap, income")) { showAlerts = true }
                    .accessibilityIdentifier("profile-alerts")
            }
            // Where alerts land besides email. Denied in Settings can only be
            // undone in Settings, so that is where the row sends people.
            HStack(spacing: 13) {
                Image(systemName: "bell.badge").font(.system(size: 14, weight: .semibold)).foregroundStyle(SE.ink2).frame(width: 22).accessibilityHidden(true)
                Text("Push alerts").font(.se(16.5)).foregroundStyle(SE.ink)
                Spacer(minLength: 8)
                switch PushService.shared.status {
                case .authorized, .provisional, .ephemeral:
                    let ok = PushService.stateLine(status: PushService.shared.status, registration: PushService.shared.registration).ok
                    Text(ok ? String(localized: "On") : String(localized: "Allowed · not connected")).font(.se(15, .semibold)).foregroundStyle(ok ? SE.goodInk : SE.warnInk)
                case .denied:
                    Button { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) } label: {
                        HStack(spacing: 4) { Text("Off · turn on in Settings").font(.se(15, .semibold)); Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .bold)) }
                            .foregroundStyle(SE.royalInk)
                    }.buttonStyle(.plain)
                default:
                    Text(auth.isSignedIn ? String(localized: "Asked when you turn on alerts") : String(localized: "Sign in and turn on alerts"))
                        .font(.se(14)).foregroundStyle(SE.ink2).multilineTextAlignment(.trailing)
                }
            }
            .padding(.vertical, 12).padding(.horizontal, 6)
            .overlay(alignment: .top) { rule }
            .accessibilityIdentifier("profile-push")
            // Turn off moved here from the Lotteries card (owner, 2026-10-13).
            if feed.subscribed {   // only ever true signed in (or --lotteries-demo)
                // The button hugs its words, the row's space is outside it: a
                // full-width button is mostly empty glass, and the contrast
                // audit judged it 1.1:1 on the 177 ship (2026-12-02).
                HStack(spacing: 0) {
                    Button { confirmTurnOff = true } label: {
                        HStack(spacing: 13) {
                            Image(systemName: "bell.slash").font(.system(size: 14, weight: .semibold)).frame(width: 22).accessibilityHidden(true)
                            Text(turnOffFailed ? String(localized: "Try again") : String(localized: "Turn off alerts")).font(.se(16.5, .semibold)).layoutPriority(1)
                        }
                        .foregroundStyle(turnOffFailed ? SE.badInk : SE.royalInk)
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("profile-alerts-off")
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2).padding(.horizontal, 6)
                .overlay(alignment: .top) { rule }
            }
        }
    }

    /// Open lotteries per borough name, for the borough rows' pies.
    nonisolated static func openCounts(_ l: [LotteryFeed.Lottery], today: String = LotteryFeed.todayKey()) -> [String: Int] {
        var out: [String: Int] = [:]
        for x in l where (x.closes ?? "9999") >= today { out[x.borough, default: 0] += 1 }
        return out
    }

    private var renterTools: some View {
        fold("tools", icon: "hammer.fill", title: String(localized: "Renter tools"), value: "3") {
            // The website's Broker fee check and Lease review (owner, 2026-10-12). Plus; the sheets ask.
            item(symbol: "dollarsign.circle", title: String(localized: "Broker fee check"), sub: String(localized: "Check a fee")) { showBrokerFee = true }
                .accessibilityIdentifier("profile-broker-fee")
            item(symbol: "doc.text.magnifyingglass", title: String(localized: "Lease review"), sub: String(localized: "Review a lease")) { showLeaseReview = true }
                .accessibilityIdentifier("profile-lease-review")
            // My documents: on this phone, open to all.
            item(symbol: "folder", title: String(localized: "My documents"),
                 value: Packet.shared.docs.isEmpty ? String(localized: "Set up") : String(localized: "\(Packet.shared.readyCount) ready")) { showPacket = true }
                .accessibilityIdentifier("profile-packet")
        }
    }

    /// Already have a place? (owner, 2026-10-13): repairs and rent checks
    /// with an account, rights are public, the Renewal coach is Plus.
    private var homeTools: some View {
        fold("home", icon: "house", title: String(localized: "Already have a place?"), value: "\(HomeTool.allCases.count)") {
            ForEach(HomeTool.allCases) { t in
                item(symbol: t.symbol, title: t.title, sub: t.action) { homeTool = t }
                    .accessibilityIdentifier("profile-\(t.rawValue)")
            }
        }
    }

    private var lookAndPrivacy: some View {
        fold("look", icon: "circle.lefthalf.filled", title: String(localized: "Look & privacy"), value: nil) {
            pickerRow(String(localized: "I'm here to")) {
                Picker("", selection: $hereTo) { ForEach(["Rent", "Research a building", "Organize tenants"], id: \.self) { Text($0) } }
                    .pickerStyle(.menu).tint(SE.ink2)
            }
            pickerRow(String(localized: "Home borough")) {
                Picker("", selection: $homeBorough) { ForEach(Borough.all.map(\.name), id: \.self) { Text($0) } }
                    .pickerStyle(.menu).tint(SE.ink2)
            }
            // Picked here, not in Settings: openSettingsURLString reopens
            // Settings wherever it was left (owner, 2026-10-17). See AppLanguage.
            pickerRow(String(localized: "Language")) {
                Menu {
                    Picker(String(localized: "Language"), selection: Binding(get: { AppLanguage.shared.chosen ?? "" }, set: { AppLanguage.shared.choose($0.isEmpty ? nil : $0) })) {
                        Text("iPhone setting").tag("")
                        ForEach(AppLanguage.supported, id: \.self) { Text(AppLanguage.name($0)).tag($0) }
                    }
                } label: {
                    HStack(spacing: 4) { Text(AppLanguage.name(AppLanguage.shared.current)).font(.se(15, .semibold)); Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .bold)) }
                        .foregroundStyle(SE.ink2).frame(minHeight: 44)
                }.accessibilityIdentifier("profile-language")
            }
            // Light, Dark, or follow the phone (owner, 2026-11-22).
            pickerRow(String(localized: "Appearance")) {
                Menu {
                    Picker(String(localized: "Appearance"), selection: Binding(get: { Appearance.shared.choice }, set: { Appearance.shared.choose($0) })) {
                        ForEach(Appearance.Choice.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } label: {
                    HStack(spacing: 4) { Text(Appearance.shared.choice.title).font(.se(15, .semibold)); Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .bold)) }
                        .foregroundStyle(SE.ink2).frame(minHeight: 44)
                }
                .accessibilityIdentifier("profile-appearance")
                // Read out with its setting's name, so VoiceOver (and the
                // Language UI test, in Spanish) can tell it from the Language menu.
                .accessibilityLabel(Text(verbatim: "\(String(localized: "Appearance")), \(Appearance.shared.choice.title)"))
            }
            // Lock Screen cards for what they saved and their own home
            // (owner, 2026-12-28). A setting, never a prompt on the way in.
            item(symbol: "lock.iphone", title: String(localized: "Live Activities"),
                 value: LiveActivities.shared.enabled ? String(localized: "on") : String(localized: "off")) { showLive = true }
                .accessibilityIdentifier("profile-live")
            // The Home Screen icon in the day's colours on holidays (owner, 2026-10-23).
            toggleRow(String(localized: "Holiday app icons"), String(localized: "The icon on your Home Screen wears each holiday's colours, then goes back. iOS tells you each time it changes."), $holidayIcons)
                .accessibilityIdentifier("profile-holiday-icons")
                .onChange(of: holidayIcons) { _, _ in HolidayIcon.apply() }
            // Privacy: one switch, in the menu where settings belong — never a prompt on the way in.
            toggleRow(String(localized: "Share anonymous usage"), String(localized: "Which screens get used, so the app can be improved. Never what you type, never sold, no advertising."), $shareUsage)
                .accessibilityIdentifier("profile-share-usage")
                .onChange(of: shareUsage) { _, on in
                    if !on { Analytics.shared.track("usage_optout") }
                    Analytics.shared.enabled = on
                    if on { Analytics.shared.track("usage_optin") }
                }
        }
    }

    private var dataSection: some View {
        fold("data", icon: "chart.bar.fill", title: String(localized: "Data"), value: nil) {
            item(symbol: "heart", title: String(localized: "Saved buildings"), value: "\(activity.saved.count)" + (auth.isSignedIn ? String(localized: " · synced") : "")) {}
            item(symbol: "magnifyingglass", title: String(localized: "Saved searches"), value: "\(activity.savedSearches.count)") {}
            item(symbol: "building.2", title: String(localized: "Rent-stabilized buildings"), value: store.buildings.count.formatted()) {}
            item(symbol: "creditcard", title: String(localized: "Voucher-friendly buildings"), value: (store.s8.bldg.count + store.s8.avail.count).formatted()) {}
            item(symbol: "ticket", title: String(localized: "HCR lotteries & waitlists"), value: store.hcr.listings.count.formatted()) {}
            item(symbol: "calendar", title: String(localized: "Data as of"), value: store.dataAsOf.map(Formatters.long.string) ?? "–") {}
            item(symbol: refreshing ? "hourglass" : "arrow.clockwise", title: refreshing ? String(localized: "Checking findacrib.com…") : String(localized: "Refresh data"), value: nil, ink: SE.royalInk) {
                guard !refreshing else { return }
                refreshing = true
                Task { await store.refresh(); refreshing = false }
            }
        }
    }

    private var aboutSection: some View {
        fold("about", icon: "info", title: String(localized: "About"), value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) {
            // A link to the App Store's own review page (Apple's rule: the
            // rating SHEET may not hang off a button; a store link is fine).
            item(symbol: "star", title: String(localized: "Rate Find A Crib"), sub: String(localized: "On the App Store"), link: true) { ReviewPrompt.shared.openWriteReview() }
                .accessibilityIdentifier("profile-rate")
            linkRow("findacrib.com", "https://findacrib.com/")
            linkRow(String(localized: "What is rent stabilization?"), "https://findacrib.com/guide/what-is-rent-stabilization/")
            linkRow(String(localized: "Is my apartment rent stabilized?"), "https://findacrib.com/guide/is-my-apartment-rent-stabilized/")
            linkRow(String(localized: "Tenant rights"), "https://findacrib.com/guide/rent-stabilized-tenant-rights/")
            linkRow(String(localized: "Deed theft: warning signs and how to report it"), "https://findacrib.com/guide/deed-theft-nyc/")
            linkRow(String(localized: "Developer API"), "https://findacrib.com/developers")
        }
    }

    // MARK: Pieces

    private var rule: some View { Rectangle().fill(SE.ink.opacity(0.07)).frame(height: 1) }
    private var cardDivider: some View { rule.padding(.horizontal, 18).padding(.vertical, 6) }

    private func cardRow<T: View>(icon: String, title: String, bold: Bool, @ViewBuilder trailing: () -> T, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(SE.ink2).frame(width: 24).accessibilityHidden(true)
                Text(verbatim: title).font(.se(17, bold ? .semibold : .regular)).foregroundStyle(bold ? SE.ink : SE.ink2).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                trailing()
            }
            .padding(.horizontal, 18).frame(minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// A folding section: round icon, bold title, a value, chevron.
    private func fold<C: View>(_ id: String, icon: String, title: String, value: String?, @ViewBuilder content: () -> C) -> some View {
        let isOpen = open.contains(id)
        return VStack(spacing: 0) {
            Button { withAnimation(.snappy) { if isOpen { open.remove(id) } else { open.insert(id) } } } label: {
                HStack(spacing: 12) {
                    Image(systemName: icon).font(.system(size: 14, weight: .bold)).foregroundStyle(SE.ink)
                        .frame(width: 34, height: 34).background(SE.ink.opacity(0.09), in: Circle()).accessibilityHidden(true)
                    Text(verbatim: title).font(.se(17, .bold)).foregroundStyle(SE.ink)
                    Spacer(minLength: 8)
                    if let value { Text(verbatim: value).font(.se(15, .semibold)).monospacedDigit().foregroundStyle(SE.ink2) }
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(.system(size: 12, weight: .bold)).foregroundStyle(SE.ink3)
                }
                .padding(.vertical, 12).padding(.horizontal, 6).frame(minHeight: 52).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityValue(Text(isOpen ? String(localized: "Expanded") : String(localized: "Collapsed")))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("profile-section-\(id)")
            if isOpen { content() }
        }
        .overlay(alignment: .top) { rule }
    }

    /// A row inside a section: a small pie (boroughs) or symbol, the title,
    /// a line under it, and a value or a chevron.
    private func item(pie: Double? = nil, symbol: String? = nil, title: String, sub: String? = nil, value: String? = nil,
                      dim: Bool = false, link: Bool = false, ink: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 13) {
                if let pie {
                    Circle().stroke(SE.ink3, lineWidth: 1.5).frame(width: 20, height: 20)
                        .overlay(PieSlice(fraction: pie).fill(SE.ink).padding(2.5))
                        .frame(width: 22).opacity(dim ? 0.5 : 1).accessibilityHidden(true)
                } else if let symbol {
                    Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(ink ?? SE.ink2).frame(width: 22).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.se(16.5)).foregroundStyle(ink ?? (dim ? SE.ink3 : SE.ink)).layoutPriority(1)
                    if let sub { Text(verbatim: sub).font(.se(13.5)).foregroundStyle(SE.ink2) }
                }
                Spacer(minLength: 8)
                if let value { Text(verbatim: value).font(.se(14, .semibold)).monospacedDigit().foregroundStyle(SE.ink2).lineLimit(1) }
                else if ink == nil { Image(systemName: link ? "arrow.up.right" : "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(SE.ink3).accessibilityHidden(true) }
            }
            .padding(.vertical, 12).padding(.horizontal, 6).frame(minHeight: 50).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { rule }
    }

    private func pickerRow<C: View>(_ k: String, @ViewBuilder _ v: () -> C) -> some View {
        HStack { Text(k).font(.se(16.5)).foregroundStyle(SE.ink); Spacer(); v() }
            .padding(.horizontal, 6).frame(minHeight: 52)
            .overlay(alignment: .top) { rule }
    }
    private func toggleRow(_ title: String, _ sub: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.se(16.5)).foregroundStyle(SE.ink)
                Text(sub).font(.se(13.5)).foregroundStyle(SE.ink2)
            }
        }
        .tint(Color(hex: 0x34C759))
        .padding(.vertical, 12).padding(.horizontal, 6)
        .overlay(alignment: .top) { rule }
    }
    private func linkRow(_ t: String, _ url: String) -> some View {
        item(title: t, link: true) { openURL(URL(string: url)!) }
    }
}

/// The Profile page's backdrop (owner, 2026-12-02, from a wallet app):
/// graphite fading to black in Dark, its pale twin in Light.
struct GlassBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        LinearGradient(stops: scheme == .dark
                       ? [.init(color: Color(hex: 0x2E3033), location: 0), .init(color: Color(hex: 0x232427), location: 0.3),
                          .init(color: Color(hex: 0x151618), location: 0.65), .init(color: Color(hex: 0x111213), location: 1)]
                       : [.init(color: Color(hex: 0xF7F8FA), location: 0), .init(color: Color(hex: 0xF3F4F7), location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }
}

/// The frosted card: a faint white wash and hairline on graphite; white
/// with a soft shadow in Light.
private struct GlassCard: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        content
            .background {
                if scheme == .dark {
                    shape.fill(LinearGradient(colors: [.white.opacity(0.075), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom))
                } else {
                    shape.fill(Color.white.opacity(0.95))
                }
            }
            .overlay(shape.stroke(scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05), lineWidth: 1))
            .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.06), radius: 20, y: 12)
    }
}
extension View { fileprivate func glassCard() -> some View { modifier(GlassCard()) } }

/// A pie wedge from 12 o'clock, for the borough rows.
struct PieSlice: Shape {
    var fraction: Double
    func path(in r: CGRect) -> Path {
        var p = Path()
        guard fraction > 0 else { return p }
        let c = CGPoint(x: r.midX, y: r.midY)
        p.move(to: c)
        p.addArc(center: c, radius: min(r.width, r.height) / 2, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * min(fraction, 1)), clockwise: false)
        p.closeSubpath()
        return p
    }
}

/// Google's "G": Google's own artwork (Assets › GoogleG, the same 18 pt SVG
/// the website's button uses), kept as a vector. Until 2026-12-06 it was
/// drawn here from four circle arcs and a bar, which came out as a striped
/// ring (owner: "the Google logo is a bit messed up"). Google's sign-in
/// branding rules want the standard logo, unaltered.
struct GoogleG: View {
    var body: some View {
        Image(decorative: "GoogleG").resizable().scaledToFit()
    }
}

/// Profile's "Already have a place?" rows (HomeTools.swift).
enum HomeTool: String, CaseIterable, Identifiable {
    case repair, rentIncrease = "rent-increase", rights, renewal
    var id: String { rawValue }
    var title: String {
        switch self { case .repair: String(localized: "Repairs"); case .rentIncrease: String(localized: "Rent increase"); case .rights: String(localized: "Your rights"); case .renewal: String(localized: "Renewal coach") }
    }
    var symbol: String {
        switch self { case .repair: "wrench.and.screwdriver"; case .rentIncrease: "chart.line.uptrend.xyaxis"; case .rights: "building.columns"; case .renewal: "arrow.triangle.2.circlepath" }
    }
    var action: String {
        switch self { case .repair: String(localized: "Get one made"); case .rentIncrease: String(localized: "Is it legal?"); case .rights: String(localized: "Know them"); case .renewal: String(localized: "Plan it") }
    }
}

import SwiftUI
import Charts

/// The Your Crib tab (owner, 2026-10-15; replaces Events): type your address,
/// see every 311 call on your building in the past year — pests first — and
/// reported crime within half a mile, month by month. Plus: calls older than
/// a year, and an alert for each new call on one building. See Casa.
struct CasaView: View {
    @Environment(AuthService.self) private var auth
    @Environment(DataStore.self) private var store
    @Environment(AppNav.self) private var nav
    @Environment(\.scenePhase) private var scenePhase
    /// When this building last loaded. Back in the app hours later, Your
    /// Crib loads again: a phone left on this tab showed January–June for
    /// days after the NYPD's July–September release (owner, 2026-11-06).
    @State private var loadedAt: Date?
    @AppStorage("casa.place") private var savedPlace: Data = Data()

    @State private var query = ""
    @State private var suggestions: [Casa.Place] = []
    @State private var place: Casa.Place?
    @State private var calls: [Casa.Call] = []
    @State private var older: [Casa.Call]?
    @State private var loading = false
    @State private var failed = false
    @State private var crime: [Casa.CrimeMonth] = []
    @State private var crimeThrough: Date?
    @State private var crimeFailed = false
    /// Each report under the chart (owner, 2026-11-06). nil while loading.
    @State private var reports: [Casa.CrimeReport]?
    @State private var reportsFailed = false
    @State private var showAllReports = false
    /// When the shown calls/crime came from the phone because NYC's data
    /// couldn't be reached: the time they were saved.
    @State private var offlineSince: Date?
    /// The saved copy is up because NYC's servers failed, not the phone's
    /// connection: the banner says so instead of "Offline".
    @State private var serverFailed = false
    /// The last lookup was cancelled (tab switch mid-load): run it again the
    /// next time the screen appears.
    @State private var interrupted = false
    @State private var showPlus = false
    /// Which sign-in is open, as one value: two flags set together opened
    /// the alerts sheet from "See the full history" (2026-10-15 UI test).
    @State private var signIn: SignInFor?
    enum SignInFor: Identifiable { case alerts, history; var id: Self { self } }
    @State private var olderLoading = false
    @State private var showAllCalls = false
    /// The chip picked over each list (owner, 2026-12-03: option 2, "filter
    /// chips + icon rows"); nil = everything.
    @State private var callFilter: String?
    @State private var reportFilter: Casa.Where?
    @State private var editAlerts = false
    @State private var chatFor: Casa.Place?
    @State private var refresh = PullRefreshState()
    @FocusState private var typing: Bool
    private var watch: CasaWatch { CasaWatch.shared }
    /// Signed out there is nothing to wait for; signed in, the alerts card
    /// waits until we know whether alerts are on, so it never flashes.
    private var alertsKnown: Bool { auth.session == nil || watch.known }

    var body: some View {
        VStack(spacing: 0) {
            NavyHeader {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Your Crib").font(.se(36, .bold)).foregroundStyle(SE.ink)
                        Text("311 calls on your building, and crime nearby").font(.se(16)).foregroundStyle(SE.ink2)
                    }
                    searchField
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 12)
            }
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if typing || (place == nil && !suggestions.isEmpty) {
                        suggestionList
                    } else if let place {
                        PullRefreshRow(state: refresh, prompt: String(localized: "Pull to check for new reports"),
                                       checking: String(localized: "Checking 311 and NYPD…"))
                            .padding(.bottom, -12)   // no height at rest: cancel the stack's spacing
                        results(place)
                    } else {
                        intro
                    }
                    Color.clear.frame(height: 120)
                }
                .padding(.top, 12)
                .id(RetapToTop.anchor)
            }
            .scrollDismissesKeyboard(.immediately)
            // The status pill in place of the spinner (owner, 2026-12-06).
            .pullRefresh(refresh) { await refreshCrib() }
            // The Your Crib tab button, tapped again: back to the top.
            .onChange(of: nav.retap[.casa]) { _, _ in
                Analytics.shared.track("retap_top", ["tab": Tab.casa.rawValue])
                withAnimation(.snappy(duration: 0.3)) { proxy.scrollTo(RetapToTop.anchor, anchor: .top) }
            }
            .background(SE.canvas)
            // The crime alert's button or notification lands on the list of
            // reports, not the top of the page (owner, 2026-11-06: "when
            // someone clicks on the email regarding there is crime, they want
            // to see the crimes listed"). Waits for the list to load.
            .onChange(of: reports) { _, r in if nav.casaShowCrime, r != nil { showCrimeList(proxy) } }
            .onChange(of: nav.casaShowCrime) { _, on in
                guard on else { return }
                if let p = place, !CommandLine.arguments.contains("--casa-demo") { Task { await open(p) } }
                else if reports != nil { showCrimeList(proxy) }
            }
            .onAppear { if nav.casaShowCrime, reports != nil { showCrimeList(proxy) } }
            // "Open in Your Crib" on an address's page under Search.
            .onChange(of: nav.casaOpen, initial: true) { _, p in
                guard let p else { return }
                nav.casaOpen = nil
                nav.casaPath = []
                Task { await open(p) }
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active, let p = place, !CommandLine.arguments.contains("--casa-demo"),
                      Self.isStale(loadedAt, now: Date()) else { return }
                Task { await open(p) }
            }
            }
        }
        .background(SE.canvas)
        .task {
            if CommandLine.arguments.contains("--casa-demo") { showDemo(); return }
            // Ask about alerts alongside the 311 load, not after it.
            async let alerts: Void = watch.load(token: auth.session?.accessToken)
            if place == nil, let p = try? JSONDecoder().decode(Casa.Place.self, from: savedPlace) { await open(p) }
            else if interrupted, let p = place { await open(p) }
            await alerts
        }
        .task(id: query) {
            guard typing else { return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            suggestions = await Casa.suggest(query)
        }
        .sheet(isPresented: $showPlus) { PaywallView(source: "casa") }
        .sheet(item: $chatFor) { p in BuildingChatView(bbl: p.bbl, address: p.short) }
        .sheet(isPresented: $editAlerts) {
            NavigationStack {
                ScrollView { if let p = place { alertCard(p) } }
                    .background(SE.surface)
                    .navigationTitle("Alerts").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { editAlerts = false } } }
            }
            .accessibilityIdentifier("casa-alerts-sheet")
        }
        .sheet(item: $signIn) { EmailSignInView(offersSocialSignIn: true, casaPreview: true, casaHistory: $0 == .history) }
    }

    // MARK: - Search

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(SE.ink3)
            TextField("Your address, e.g. 350 W 42nd St", text: $query)
                .font(.se(17)).foregroundStyle(SE.ink)
                .textInputAutocapitalization(.words).autocorrectionDisabled()
                .submitLabel(.search)
                .focused($typing)
                .onSubmit { if let first = suggestions.first { Task { await open(first) } } }
                .accessibilityIdentifier("casa-address")
            if !query.isEmpty {
                Button { query = ""; suggestions = [] } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(SE.ink3) }
                    .accessibilityLabel("Clear address")
            }
        }
        .padding(.horizontal, 12).frame(height: 46)
        .background(SE.surface).clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var suggestionList: some View {
        VStack(alignment: .leading, spacing: 0) {
            if query.count >= 3 && suggestions.isEmpty {
                Text("Keep typing your street address in New York City.").font(.se(15)).foregroundStyle(SE.ink3).padding(16)
            }
            ForEach(suggestions) { p in
                Button { Task { await open(p) } } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "mappin.circle.fill").foregroundStyle(SE.royalInk)
                        Text(p.short).font(.se(17)).foregroundStyle(SE.ink).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("casa-suggestion")
                Divider().padding(.leading, 16)
            }
        }
        .background(SE.surface)
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Does your building have pests?").font(.se(20, .bold)).foregroundStyle(SE.ink)
            Text("Type your address. You'll see every 311 call on your building in the past year — roaches, mice, rats, bed bugs, heat, noise, leaks — and reported crime within half a mile.")
                .font(.se(16)).foregroundStyle(SE.ink2)
            Text("From NYC Open Data: 311 Service Requests and NYPD complaint data.").font(.se(14)).foregroundStyle(SE.ink3)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(SE.surface)
    }

    // MARK: - Results

    @ViewBuilder private func results(_ p: Casa.Place) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(p.short).font(.se(20, .bold)).foregroundStyle(SE.ink).accessibilityIdentifier("casa-place")
                Spacer(minLength: 8)
                // With alerts on, their settings sit behind this (owner,
                // 2026-10-17) instead of a card in the middle of the page.
                if watch.watch?.bbl == p.bbl {
                    Button("Edit alerts") { editAlerts = true }
                        .font(.se(16, .bold)).foregroundStyle(SE.royalInk).accessibilityIdentifier("casa-edit-alerts")
                }
            }
            // On the list or not, in words (owner, 2026-12-25): an address
            // off it used to get no line at all.
            StabilizedStatusNote(listed: store.listed(at: p)) { nav.casaPath.append(.building($0.bbl)) }
            // Directly under the address (owner, 2026-10-17): the building's
            // own chat, end-to-end encrypted. See BuildingChatView.
            if p.bbl.count == 10 {
                SEOutlineButton(title: String(localized: "Building chat"), icon: "bubble.left.and.bubble.right") {
                    Analytics.shared.track("chat_open", ["bbl": p.bbl, "signed_in": auth.isSignedIn])
                    chatFor = p
                }
                .padding(.top, 6)
                .accessibilityIdentifier("casa-chat")
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(SE.surface)

        if let since = offlineSince {
            HStack(alignment: .top, spacing: 8) {
                let ago = since.formatted(.relative(presentation: .named))
                Image(systemName: serverFailed ? "exclamationmark.icloud" : "wifi.slash").foregroundStyle(SE.ink3)
                Text(serverFailed ? String(localized: "NYC's 311 data didn't answer. Showing what you saw \(ago). Pull down to try again.")
                                  : String(localized: "Offline. Showing what you saw \(ago). Pull down to refresh."))
                    .font(.se(14)).foregroundStyle(SE.ink3)
            }
            .padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("casa-offline")
        }
        if loading {
            // Only the 311 part waits; the alert and crime cards don't (owner,
            // 2026-10-15: "this screen takes too long to load").
            HStack(spacing: 10) {
                ProgressView().tint(SE.royalInk)
                Text("Loading 311 calls from NYC…").font(.se(15)).foregroundStyle(SE.ink3)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(SE.surface)
            .accessibilityIdentifier("casa-loading")
            if alertsKnown && watch.watch?.bbl != p.bbl { alertCard(p) }
            crimeCard
        } else if failed {
            note(String(localized: "Couldn't load 311 calls"), String(localized: "NYC's data service didn't answer. Check your connection and try again."))
            Button { Task { await open(p) } } label: {
                Text("Try again").font(.se(16, .semibold)).foregroundStyle(.white)
                    .padding(.vertical, 12).frame(maxWidth: .infinity).background(SE.royal, in: RoundedRectangle(cornerRadius: 12))
            }
            .accessibilityIdentifier("casa-retry").padding(.horizontal, 16)
        } else {
            pestCard
            if alertsKnown && watch.watch?.bbl != p.bbl { alertCard(p) }
            // The building's violations and inspections, for any address
            // (owner, 2026-12-25). Under the alert card: above it, "Alert
            // me" slid beneath the tab bar on the first screen.
            if p.bbl.count == 10 { LotRecordsCard(place: p) { nav.casaPath.append(.lotRecords(p, $0)) } }
            crimeCard
            callsCard
            olderCard
        }
    }

    private var pests: [Casa.Call] { calls.filter(\.isPest) }

    private var pestCard: some View {
        let n = pests.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: n == 0 ? "checkmark.seal.fill" : "ant.fill")
                    .font(.system(size: 26)).foregroundStyle(n == 0 ? SE.goodInk : SE.badInk)
                VStack(alignment: .leading, spacing: 2) {
                    Text(n == 0 ? String(localized: "No pest calls in the past year") : String(localized: "\(n) pest calls in the past year"))
                        .font(.se(19, .bold)).foregroundStyle(SE.ink)
                    Text(String(localized: "\(calls.count) 311 calls on this building in all")).font(.se(15)).foregroundStyle(SE.ink3)
                }
            }
            if n > 0 {
                ForEach(Self.pestKinds(pests)) { k in
                    Text("\(k.count) × \(k.title)").font(.se(15)).foregroundStyle(SE.ink2)
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(SE.surface)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("casa-pests")
    }

    /// Pest calls by what was reported: "Pests", "Rat sighting", "Mouse sighting"…
    static func pestKinds(_ pests: [Casa.Call]) -> [Casa.Tally] {
        var counts: [String: Int] = [:]
        for c in pests { counts[c.detail ?? c.title, default: 0] += 1 }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { Casa.Tally(title: $0.key, count: $0.value) }
    }

    @ViewBuilder private func alertCard(_ p: Casa.Place) -> some View {
        let watching = watch.watch?.bbl == p.bbl
        VStack(alignment: .leading, spacing: 8) {
            Text("Alerts for this building").font(.se(17, .bold)).foregroundStyle(SE.ink)
            // Crime alerts are free for any account (owner, 2026-10-19: "crime
            // alerts should be free"); 311 alerts stay Plus, server-side.
            if watching {
                Text(auth.hasPlus ? String(localized: "Each morning at 8 you'll get a notification and an email if the City published new 311 calls on this building.")
                     : String(localized: "Pick the crime you want to hear about below — free. New 311 calls on this building (pests, heat, leaks) are part of Find A Crib Plus."))
                    .font(.se(15)).foregroundStyle(SE.ink2)
                crimeChips(p)
                Button(role: .destructive) {
                    Task { if let t = auth.session?.accessToken { await watch.stop(token: t) } }
                } label: { Text("Stop alerts").font(.se(16, .semibold)) }
                    .disabled(watch.busy).accessibilityIdentifier("casa-stop")
            } else {
                Text(watch.watch.map { String(localized: "You can watch one building. Switching moves your alerts from \($0.address ?? String(localized: "your other building")) to here.") }
                     ?? String(localized: "Free: crime alerts within half a mile. With Find A Crib Plus, also every new 311 call on this building — pests, heat, leaks, noise."))
                    .font(.se(15)).foregroundStyle(SE.ink2)
                SEPrimaryButton(title: watch.watch == nil ? String(localized: "Turn on alerts") : String(localized: "Watch this building instead"), icon: "bell.fill") {
                    guard let token = auth.session?.accessToken else { signIn = .alerts; return }
                    Task {
                        await watch.start(p, crimeKinds: watch.watch?.crime_kinds ?? [], token: token)
                        _ = await PushService.shared.requestAfterAlerts()
                    }
                }
                .disabled(watch.busy)
                .accessibilityIdentifier("casa-alert")
            }
            if let e = watch.error { Text(e).font(.se(14)).foregroundStyle(SE.badInk) }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(SE.surface)
    }

    /// Crime alerts (owner, 2026-10-15): pick the kinds; the server tells you
    /// when the NYPD's next quarterly release has them within half a mile.
    private func crimeChips(_ p: Casa.Place) -> some View {
        let on = Set(watch.watch?.crime_kinds ?? [])
        return VStack(alignment: .leading, spacing: 8) {
            Text("Crime alerts within half a mile").font(.se(16, .bold)).foregroundStyle(SE.ink).padding(.top, 6)
            Text("Pick what you want to hear about. The NYPD publishes every three months, so these come when each new release is out.")
                .font(.se(14)).foregroundStyle(SE.ink3)
            FlowChips(items: CasaWatch.crimeKinds.map { ($0.key, $0.label) }, selected: on) { key in
                guard let token = auth.session?.accessToken else { return }
                var next = on
                if next.contains(key) { next.remove(key) } else { next.insert(key) }
                Analytics.shared.track("casa_crime_kind", ["kind": key, "on": next.contains(key)])
                Task { await watch.start(p, crimeKinds: CasaWatch.crimeKinds.map(\.key).filter(next.contains), token: token) }
            }
            .disabled(watch.busy)
        }
    }

    private var callsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("311 calls, past 12 months").font(.se(17, .bold)).foregroundStyle(SE.ink)
            if calls.isEmpty {
                Text("No 311 calls on this building in the past year.").font(.se(15)).foregroundStyle(SE.ink3)
            } else {
                let open = calls.filter(\.isOpen).count
                let shown = Casa.filterCalls(calls, by: callFilter)
                chipRow {
                    chip(String(localized: "All \(calls.count)"), on: callFilter == nil, id: "casa-call-chip-all") { callFilter = nil }
                    if open > 0 {
                        chip(String(localized: "Open \(open)"), on: callFilter == Casa.openFilter, id: "casa-call-chip-open") { callFilter = Casa.openFilter }
                    }
                    ForEach(Casa.tally(calls).prefix(5), id: \.title) { t in
                        chip("\(t.title) \(t.count)", icon: Casa.callIcon(t.title), on: callFilter == t.title, id: "casa-call-chip") { callFilter = t.title }
                    }
                }
                VStack(spacing: 0) {
                    let rows = Casa.groupCalls(shown)
                    ForEach(Array(rows.prefix(showAllCalls ? rows.count : 5).enumerated()), id: \.element.id) { i, g in
                        if i > 0 { Divider().overlay(SE.line) }
                        callRow(g)
                    }
                }
                .padding(.horizontal, 12)
                .background(SE.canvas.opacity(0.6), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                // Five, then the rest on a tap (owner, 2026-10-17; was ten):
                // a busy building has 50+ calls.
                let n = Casa.groupCalls(shown).count
                if n > 5 && !showAllCalls {
                    Button("Show all \(n) calls") { showAllCalls = true }
                        .font(.se(16, .semibold)).foregroundStyle(SE.royalInk).accessibilityIdentifier("casa-calls-more")
                } else if n > 5 {
                    // Expanded, it folds back (owner, 2026-10-16).
                    Button("Show fewer") { withAnimation { showAllCalls = false } }
                        .font(.se(16, .semibold)).foregroundStyle(SE.royalInk).accessibilityIdentifier("casa-calls-less")
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(SE.surface)
        .onChange(of: callFilter) { _, _ in showAllCalls = false }
        .onChange(of: place?.bbl) { _, _ in callFilter = nil; reportFilter = nil }
    }

    private func callRow(_ g: Casa.CallGroup) -> some View {
        let c = g.call
        return HStack(spacing: 12) {
            iconTile(Casa.callIcon(c.isPest ? String(localized: "Pests") : c.title), tint: c.isPest ? SE.badInk : SE.royalInk)
            VStack(alignment: .leading, spacing: 2) {
                Text(c.detail.map { "\(c.title) — \($0)" } ?? c.title).font(.se(16, .semibold)).foregroundStyle(SE.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(g.count > 1 ? String(localized: "\(Self.dayText(c.day)) · \(g.count) calls") : Self.dayText(c.day))
                    .font(.se(13.5)).foregroundStyle(SE.ink3)
            }
            Spacer(minLength: 6)
            statusPill(open: c.isOpen)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("casa-call")
    }

    private func statusPill(open: Bool) -> some View {
        Text(open ? String(localized: "Open") : String(localized: "Closed"))
            .font(.se(12.5, .semibold)).foregroundStyle(open ? SE.warnInk : SE.ink3)
            .padding(.horizontal, 9).padding(.vertical, 3)
            .background((open ? SE.warnInk : SE.ink3).opacity(0.14), in: Capsule())
    }

    private func iconTile(_ symbol: String, tint: Color) -> some View {
        Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
            .frame(width: 36, height: 36)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .accessibilityHidden(true)
    }

    private func chipRow<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        // Edge to edge, starting in line with the text: a scrolled row slides
        // under the screen's edge, not the card's padding.
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) { content() }.padding(.horizontal, 16)
        }
        .padding(.horizontal, -16)
    }

    private func chip(_ title: String, icon: String? = nil, on: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy) { action() } } label: {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 12, weight: .semibold)).accessibilityHidden(true) }
                Text(verbatim: title).font(.se(14, .semibold)).lineLimit(1)
            }
            .foregroundStyle(on ? SE.canvas : SE.ink2)
            .padding(.horizontal, 12).frame(height: 32)
            .background(on ? SE.ink : SE.ink.opacity(0.08), in: Capsule())
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private var crimeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Reported crime within half a mile").font(.se(17, .bold)).foregroundStyle(SE.ink)
            if crimeFailed {
                Text("Couldn't load NYPD data right now.").font(.se(15)).foregroundStyle(SE.ink3)
            } else if crime.isEmpty {
                ProgressView().tint(SE.royalInk).frame(maxWidth: .infinity).padding(.vertical, 20)
            } else {
                Chart {
                    ForEach(crime) { m in
                        LineMark(x: .value(String(localized: "Month"), m.month, unit: .month), y: .value(String(localized: "Reports"), m.total))
                            .foregroundStyle(by: .value(String(localized: "Kind"), String(localized: "All crime")))
                            .symbol(by: .value(String(localized: "Kind"), String(localized: "All crime")))
                        LineMark(x: .value(String(localized: "Month"), m.month, unit: .month), y: .value(String(localized: "Reports"), m.felonies))
                            .foregroundStyle(by: .value(String(localized: "Kind"), String(localized: "Felonies")))
                            .symbol(by: .value(String(localized: "Kind"), String(localized: "Felonies")))
                    }
                }
                .chartForegroundStyleScale(["All crime": SE.royalInk, "Felonies": SE.badInk])
                .chartXAxis { AxisMarks(values: .stride(by: .month)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.month(.abbreviated)) } }
                .frame(height: 200)
                .accessibilityIdentifier("casa-crime-chart")
                // Just the range (owner, 2026-10-17): the release schedule and
                // rounding notes went.
                if crimeThrough != nil {
                    Text("NYPD complaint reports, \(Self.monthRange(crime)).")
                        .font(.se(14)).foregroundStyle(SE.ink3)
                    reportList
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(SE.surface)
        .task(id: reportsKey) { await loadReports() }
    }

    /// The kinds the list shows: this building's alert kinds, or the serious
    /// three when none are picked.
    private var reportKinds: [String] {
        if let w = watch.watch, w.bbl == place?.bbl, let k = w.crime_kinds, !k.isEmpty { return k }
        return Casa.defaultReportKinds
    }
    private var reportsKey: String {
        "\(place?.bbl ?? "")|\(reportKinds.joined(separator: ","))|\(crimeThrough?.timeIntervalSince1970 ?? 0)"
    }
    private var reportRange: String {
        guard let newest = crime.last?.month, let through = crimeThrough else { return "" }
        let from = Casa.reportWindowStart(endingWith: newest)
        return "\(from.formatted(.dateTime.month(.abbreviated).day())) – \(through.formatted(.dateTime.month(.abbreviated).day()))"
    }

    /// Every report the alert counted, newest first (owner, 2026-11-06: "i
    /// dont think i actually see the listing of these robberies").
    @ViewBuilder private var reportList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("The reports, \(reportRange)").font(.se(16, .bold)).foregroundStyle(SE.ink).padding(.top, 8)
                .accessibilityIdentifier("casa-reports-title")
                .id(Self.crimeListID)
            if let reports {
                Text(reportSummary(reports)).font(.se(14)).foregroundStyle(SE.ink3)
                let groups = Casa.whereTally(reports)
                if groups.count > 1 {
                    chipRow {
                        chip(String(localized: "All \(reports.count)"), on: reportFilter == nil, id: "casa-report-chip-all") { reportFilter = nil }
                        ForEach(groups, id: \.place) { g in
                            chip("\(g.place.title) \(g.count)", icon: g.place.icon, on: reportFilter == g.place, id: "casa-report-chip") { reportFilter = g.place }
                        }
                    }
                }
                let shown = reportFilter.map { w in reports.filter { Casa.whereOf($0.place) == w } } ?? reports
                VStack(spacing: 0) {
                    ForEach(Array(shown.prefix(showAllReports ? shown.count : 5).enumerated()), id: \.element.id) { i, r in
                        if i > 0 { Divider().overlay(SE.line) }
                        reportRow(r)
                    }
                }
                .padding(.horizontal, 12)
                .background(SE.canvas.opacity(0.6), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .onChange(of: reportFilter) { _, _ in showAllReports = false }
                if shown.count > 5 && !showAllReports {
                    Button("Show all \(shown.count) reports") {
                        showAllReports = true
                        Analytics.shared.track("casa_crime_list_all", ["n": shown.count])
                    }
                    .font(.se(16, .semibold)).foregroundStyle(SE.royalInk).accessibilityIdentifier("casa-reports-more")
                } else if shown.count > 5 {
                    Button("Show fewer") { withAnimation { showAllReports = false } }
                        .font(.se(16, .semibold)).foregroundStyle(SE.royalInk).accessibilityIdentifier("casa-reports-less")
                }
            } else if reportsFailed {
                Text("Couldn't load the reports right now.").font(.se(14)).foregroundStyle(SE.ink3)
            } else {
                ProgressView().tint(SE.royalInk).frame(maxWidth: .infinity).padding(.vertical, 8)
            }
        }
    }

    private func reportSummary(_ list: [Casa.CrimeReport]) -> String {
        let kinds = reportKinds
        let counts = Dictionary(grouping: list, by: \.kind).mapValues(\.count)
        let mine = watch.watch?.bbl == place?.bbl && !(watch.watch?.crime_kinds ?? []).isEmpty
        let head = list.isEmpty ? String(localized: "None reported within half a mile.")
            : String(localized: "\(list.count) within half a mile: ") + kinds.compactMap { k in
                counts[k].map { "\(Casa.crimeSingular[k] ?? k) \($0)" } }.joined(separator: " · ") + "."
        return head + " " + (mine ? String(localized: "The kinds your alerts watch.")
                                  : String(localized: "Shootings, robberies and burglaries. Turn on crime alerts to choose."))
    }

    private func reportRow(_ r: Casa.CrimeReport) -> some View {
        HStack(spacing: 12) {
            iconTile(Casa.whereOf(r.place).icon, tint: SE.badInk)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.title).font(.se(16, .semibold)).foregroundStyle(SE.ink).fixedSize(horizontal: false, vertical: true)
                Text(r.whenAndWhere).font(.se(13.5)).foregroundStyle(SE.ink3)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 1) {
                Text(String(format: "%.1f\u{00a0}mi", r.metres / 1609.34)).font(.se(13.5, .semibold)).foregroundStyle(SE.ink2)
                Text(verbatim: "\(r.dir) \(Casa.arrow(r.dir))").font(.se(13)).foregroundStyle(SE.ink3)
            }
            .fixedSize()
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "\(r.title). \(r.sub)"))
        .accessibilityIdentifier("casa-report")
    }

    static let crimeListID = "crime-list"

    /// Three hours: the City's 311 data moves daily and the NYPD's quarterly.
    static func isStale(_ loaded: Date?, now: Date) -> Bool {
        guard let loaded else { return false }
        return now.timeIntervalSince(loaded) > 3 * 3600
    }

    private func showCrimeList(_ proxy: ScrollViewProxy) {
        nav.casaShowCrime = false
        withAnimation { proxy.scrollTo(Self.crimeListID, anchor: .top) }
    }

    private func loadReports() async {
        guard let p = place, let through = crimeThrough, let newest = crime.last?.month else { return }
        if CommandLine.arguments.contains("--casa-demo") { return }   // showDemo filled them
        reports = nil; reportsFailed = false; showAllReports = false
        do {
            let r = try await Casa.reports(lat: p.lat, lng: p.lng, kinds: reportKinds,
                                           from: Casa.reportWindowStart(endingWith: newest), through: through)
            if place?.bbl == p.bbl { reports = r }
        } catch {
            if place?.bbl == p.bbl, !(error is CancellationError) { reportsFailed = true }
        }
    }

    @ViewBuilder private var olderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Older than a year").font(.se(17, .bold)).foregroundStyle(SE.ink)
            if let older {
                if older.isEmpty {
                    Text("No 311 calls on file before the past year.").font(.se(15)).foregroundStyle(SE.ink3)
                } else {
                    Text(Casa.tally(older).prefix(4).map { "\($0.title) \($0.count)" }.joined(separator: " · "))
                        .font(.se(15, .semibold)).foregroundStyle(SE.ink2)
                    VStack(spacing: 0) {
                        let rows = Casa.groupCalls(Array(older.prefix(100)))
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, g in
                            if i > 0 { Divider().overlay(SE.line) }
                            callRow(g)
                        }
                    }
                    .padding(.horizontal, 12)
                    .background(SE.canvas.opacity(0.6), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    if older.count >= Casa.listLimit { Text("Showing the newest \(Casa.listLimit).").font(.se(14)).foregroundStyle(SE.ink3) }
                }
            } else if olderLoading {
                ProgressView().tint(SE.royalInk).frame(maxWidth: .infinity)
            } else {
                Text("Every 311 call on this building back to 2010. Part of Find A Crib Plus.").font(.se(15)).foregroundStyle(SE.ink2)
                Button {
                    guard auth.isSignedIn else { signIn = .history; return }
                    guard auth.hasPlus else { Analytics.shared.track("casa_plus_gate", ["what": "history"]); showPlus = true; return }
                    Task { await loadOlder() }
                } label: {
                    Label("See the full history", systemImage: auth.hasPlus ? "clock.arrow.circlepath" : "lock.fill").font(.se(16, .semibold)).foregroundStyle(SE.royalInk)
                }
                .accessibilityIdentifier("casa-history")
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(SE.surface)
    }

    private func note(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.se(17, .bold)).foregroundStyle(SE.ink)
            Text(body).font(.se(15)).foregroundStyle(SE.ink3)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(SE.surface)
    }

    // MARK: - Loading

    private var yearAgo: Date { Calendar.current.date(byAdding: .year, value: -1, to: Date())! }

    private func open(_ p: Casa.Place) async {
        typing = false
        query = ""
        suggestions = []
        place = p
        older = nil
        showAllCalls = false
        crime = []; crimeThrough = nil; crimeFailed = false; reports = nil; reportsFailed = false; showAllReports = false; offlineSince = nil; serverFailed = false; interrupted = false
        savedPlace = (try? JSONEncoder().encode(p)) ?? Data()
        Analytics.shared.track("casa_lookup", ["bbl": p.bbl])
        loadedAt = Date()
        failed = false
        // What this phone saw last time shows at once; the fresh lookup
        // replaces it, and a failed one leaves it up, marked offline.
        let saved = Casa.Saved.get(p.bbl)
        if let c = saved?.calls { calls = c } else { calls = [] }
        if let m = saved?.crime, !m.isEmpty { crime = m; crimeThrough = saved?.crimeThrough }
        loading = saved?.calls == nil
        // The NYPD chart loads alongside the 311 calls and shows as soon as
        // it's in, whichever finishes first. A reply for a building the person
        // has since left is dropped.
        async let crimeDone: Void = loadCrime(p)
        do {
            let c = try await Casa.calls(bbl: p.bbl, since: yearAgo, before: nil)
            if place?.bbl == p.bbl { calls = c }
            Casa.Saved.put(Casa.Snapshot(bbl: p.bbl, calls: c, savedAt: Date()))
        } catch {
            let why = Casa.failure(error)
            if place?.bbl == p.bbl {
                if why == .cancelled { interrupted = true }
                else if let s = saved, s.calls != nil { offlineSince = s.savedAt; serverFailed = why == .server }
                else { failed = true; calls = [] }
            }
            if why == .server { Analytics.shared.track("app_error", ["where": "casa-311", "text": String(describing: error).prefix(80).description]) }
        }
        if place?.bbl == p.bbl { loading = false }
        await crimeDone
    }

    private func loadCrime(_ p: Casa.Place) async {
        do {
            let r = try await Casa.crime(lat: p.lat, lng: p.lng)
            Casa.Saved.put(Casa.Snapshot(bbl: p.bbl, crime: r.months, crimeThrough: r.through, savedAt: Date()))
            guard place?.bbl == p.bbl else { return }
            crime = r.months; crimeThrough = r.through
        } catch {
            // NYPD data changes once a quarter, so a saved chart stays up quietly.
            if place?.bbl == p.bbl, crime.isEmpty { crimeFailed = true }
        }
    }

    private func loadOlder() async {
        guard let p = place else { return }
        olderLoading = true; defer { olderLoading = false }
        older = (try? await Casa.calls(bbl: p.bbl, since: nil, before: yearAgo)) ?? []
        Analytics.shared.track("casa_history", ["bbl": p.bbl, "n": older?.count ?? 0])
    }

    /// A pull looks the building up again and says what it found. The
    /// lookup runs unstructured, so the pull ending can't cancel it (a
    /// cancelled lookup read as "Offline").
    private func refreshCrib() async -> PullRefreshOutcome {
        // Mid-search a lookup would wipe what is being typed.
        guard let p = place, !typing else { return PullRefreshOutcome(text: String(localized: "Type your address to start")) }
        Analytics.shared.track("casa_refresh", ["bbl": p.bbl])
        let before = Set(calls.map(\.id))
        if !CommandLine.arguments.contains("--casa-demo") {
            await Task { await open(p) }.value
            if failed || offlineSince != nil || interrupted { return .unreachable }
        }
        return Self.refreshOutcome(before: before, after: calls.map(\.id))
    }

    nonisolated static func refreshOutcome(before: Set<String>, after: [String]) -> PullRefreshOutcome {
        .found(before: before, after: after, one: String(localized: "1 new 311 call"),
               many: { String(localized: "\($0) new 311 calls") },
               current: after.isEmpty ? String(localized: "Up to date · no 311 calls this year")
                    : after.count == 1 ? String(localized: "Up to date · 1 311 call this year")
                    : String(localized: "Up to date · \(after.count) 311 calls this year"))
    }

    /// `--casa-demo` (UI tests, screenshots): a sample building with no network.
    private func showDemo() {
        place = Casa.Place(label: "350 W 42ND STREET, New York, NY, USA", bbl: "1010330001", lat: 40.7585, lng: -73.9925)
        func c(_ k: String, _ t: String, _ d: String, _ s: String) -> Casa.Call {
            Casa.Call(unique_key: k, created_date: "\(d)T10:00:00.000", complaint_type: t, descriptor: nil, status: s, agency: nil)
        }
        calls = [c("1", "UNSANITARY CONDITION PESTS", "2026-10-02", "Open"), c("2", "Rodent", "2026-08-14", "Closed"),
                 c("3", "HEAT/HOT WATER", "2026-02-03", "Closed"), c("4", "Noise - Residential", "2025-12-20", "Closed")]
        let newest = Casa.parseMonth("2026-06-30")!
        crime = zip(Casa.lastSixMonths(endingWith: newest), [212, 198, 230, 241, 225, 219]).map {
            Casa.CrimeMonth(month: $0.0, felonies: $0.1 / 3, total: $0.1)
        }
        crimeThrough = ISO8601DateFormatter.socrata.date(from: "2026-06-30T00:00:00")
        func r(_ i: String, _ k: String, _ d: String, _ day: String, _ t: String, _ pl: String, _ m: Double, _ dir: String) -> Casa.CrimeReport {
            Casa.CrimeReport(id: i, kind: k, detail: d, day: day, time: t, place: pl, metres: m, dir: dir, attempted: false)
        }
        reports = [r("1", "robbery", "personal electronic device", "2026-06-24", "20:10", "street", 410, "SW"),
                   r("2", "burglary", "residence", "2026-06-11", "03:30", "residence - apt. house", 260, "N"),
                   r("3", "robbery", "begin as shoplifting", "2026-05-30", "14:05", "chain store", 700, "E"),
                   r("4", "shootings", "", "2026-05-02", "23:40", "street", 780, "SE"),
                   r("5", "burglary", "commercial", "2026-04-19", "06:15", "grocery/bodega", 520, "W"),
                   r("6", "robbery", "", "2026-04-08", "18:00", "street", 330, "NW")]
    }

    static func dayText(_ day: String) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: day) else { return day }
        return d.formatted(.dateTime.month(.abbreviated).day().year())
    }

    static func monthRange(_ months: [Casa.CrimeMonth]) -> String {
        guard let a = months.first?.month, let b = months.last?.month else { return "" }
        return "\(a.formatted(.dateTime.month(.abbreviated).year())) – \(b.formatted(.dateTime.month(.abbreviated).year()))"
    }
}

/// Toggle chips that wrap onto as many lines as they need.
struct FlowChips: View {
    let items: [(key: String, label: String)]
    let selected: Set<String>
    let toggle: (String) -> Void
    var body: some View {
        ChipFlow(spacing: 8) {
            ForEach(items, id: \.key) { item in
                let on = selected.contains(item.key)
                Button { toggle(item.key) } label: {
                    HStack(spacing: 4) {
                        if on { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)) }
                        Text(item.label).font(.se(15, .semibold))
                    }
                    .padding(.horizontal, 12).frame(height: 34)
                    .foregroundStyle(on ? .white : SE.ink)
                    .background(on ? SE.royal : SE.badge)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("casa-crime-\(item.key)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// A left-to-right layout that wraps to the next line when a row is full.
struct ChipFlow: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { y += row + spacing; x = 0; row = 0 }
            x += size.width + spacing; row = max(row, size.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { y += row + spacing; x = bounds.minX; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing; row = max(row, size.height)
        }
    }
}

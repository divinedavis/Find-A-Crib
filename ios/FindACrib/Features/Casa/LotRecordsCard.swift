import SwiftUI

/// The City's records for any New York address, on the list or not (owner,
/// 2026-12-25: "If someone types in an address we should show the violations
/// of that building and other free data on it but also note that it's not
/// rent stabilized if it not rent stabilized").
///
/// Two parts, used by Your Crib and by the address page the Search box opens:
/// the line that says whether the address is on the rent-stabilized list, and
/// the same five tiles as a building page's "Violations & inspections", read
/// live from NYC Open Data by tax lot. Who sees what matches the building
/// page: open violations and complaints with an account, pests, bedbug
/// filings and rat inspections for everyone.

/// "Rent stabilized · open the building page", or the note that the address
/// is not on the list and what that does and does not mean.
struct StabilizedStatusNote: View {
    let listed: Building?
    let openBuilding: (Building) -> Void
    @Environment(\.openURL) private var openURL

    static let rentHistoryURL = URL(string: "https://hcr.ny.gov/records-access")!

    var body: some View {
        if let b = listed {
            Button { openBuilding(b) } label: {
                Label("Rent stabilized · open the building page", systemImage: "building.2")
                    .font(.se(15, .semibold)).foregroundStyle(SE.royalInk)
            }
            .accessibilityIdentifier("lot-listed")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Label("Not on the rent-stabilized list", systemImage: "exclamationmark.circle.fill")
                    .font(.se(17, .bold)).foregroundStyle(SE.warnInk)
                    .accessibilityIdentifier("lot-not-listed")
                Text("The state's 2025 list of buildings with rent-stabilized apartments doesn't include this address. A building can be missing from it, so to be sure ask the landlord or ask the state for the apartment's rent history.")
                    .font(.se(15)).foregroundStyle(SE.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                Button { openURL(Self.rentHistoryURL) } label: {
                    Text("Ask the state for a rent history").font(.se(15, .semibold)).foregroundStyle(SE.royalInk)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("lot-rent-history")
            }
        }
    }
}

struct LotRecordsCard: View {
    let place: Casa.Place
    /// A tile was tapped: open that list for this lot.
    let open: (HPDRecordsView.Kind) -> Void

    @Environment(AuthService.self) private var auth
    @State private var violationsOpen: Int?
    @State private var complaintsOpen: Int?
    @State private var bedbugs: HPDRecords.InspectionSummary?
    @State private var rodents: HPDRecords.InspectionSummary?
    @State private var pests: HPDRecords.PestSummary?
    @State private var failed = false
    @State private var showSignIn = false

    /// `--casa-demo` and `--address-demo`: fixed numbers, no network, so the
    /// UI tests read the same card every run.
    static var isDemo: Bool {
        CommandLine.arguments.contains("--casa-demo") || CommandLine.arguments.contains("--address-demo")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The identifier sits on the title: on the card it would replace
            // every tile's own (SwiftUI hands a container's down).
            Text("Violations & inspections").font(.se(20, .bold)).foregroundStyle(SE.ink)
                .accessibilityIdentifier("lot-records")
            if auth.isSignedIn {
                HStack(spacing: 12) {
                    Button { open(.violations) } label: {
                        count(String(localized: "Open violations"), violationsOpen)
                    }.buttonStyle(.plain).accessibilityIdentifier("lot-open-violations")
                    Button { open(.complaints) } label: {
                        count(String(localized: "Open complaints"), complaintsOpen)
                    }.buttonStyle(.plain).accessibilityIdentifier("lot-open-complaints")
                }
            } else {
                SlimBanner(icon: "lock.fill", title: String(localized: "Violations & complaints"),
                           line: String(localized: "HPD's open violations and complaints here"),
                           button: String(localized: "Sign in"), buttonID: "lot-sign-in") { showSignIn = true }
            }
            Button { open(.pests) } label: { pestTile }
                .buttonStyle(.plain).accessibilityIdentifier("lot-pests")
            HStack(spacing: 12) {
                Button { open(.bedbugs) } label: {
                    tile(String(localized: "Bedbug filings (landlord's)"), bedbugs,
                         found: String(localized: "with bedbugs"), clean: String(localized: "none in the filed year"))
                }.buttonStyle(.plain).accessibilityIdentifier("lot-bedbugs")
                Button { open(.rodents) } label: {
                    tile(String(localized: "Rat inspections (Health Dept.)"), rodents,
                         found: String(localized: "failed"), clean: String(localized: "none failed this year"))
                }.buttonStyle(.plain).accessibilityIdentifier("lot-rodents")
            }
            Text(failed ? String(localized: "Couldn't reach NYC Open Data for some of these just now. Tap a tile to try again.")
                        : String(localized: "From NYC Open Data, by the building's tax lot. Tap a tile to see each one."))
                .font(.se(14)).foregroundStyle(SE.ink3)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(SE.surface)
        .task(id: "\(place.bbl)-\(auth.isSignedIn)") { await load() }
        .sheet(isPresented: $showSignIn) {
            EmailSignInView(offersSocialSignIn: true,
                            records: RecordsPreview(openViolations: violationsOpen, openComplaints: complaintsOpen))
        }
    }

    private func load() async {
        if Self.isDemo {
            violationsOpen = 3; complaintsOpen = 1
            pests = HPDRecords.PestSummary.demo
            bedbugs = HPDRecords.InspectionSummary(total: 2, problemsThisYear: 0)
            rodents = HPDRecords.InspectionSummary(total: 4, problemsThisYear: 1)
            return
        }
        failed = false
        let bbl = place.bbl
        async let bb = HPDRecords.bedbugs(bbl: bbl)
        async let ro = HPDRecords.rodents(bbl: bbl)
        async let pe = HPDRecords.pests(bbl: bbl)
        // The two counts are for the account; signed out, the banner stands
        // in for them and the City is not asked.
        if auth.isSignedIn {
            async let v = HPDRecords.openCount(complaints: false, bbl: bbl)
            async let c = HPDRecords.openCount(complaints: true, bbl: bbl)
            let (vn, cn) = await (v, c)
            guard bbl == place.bbl else { return }
            violationsOpen = vn; complaintsOpen = cn
            if vn == nil || cn == nil { failed = true }
        }
        do { bedbugs = HPDRecords.summary(bedbugs: try await bb) } catch { failed = true }
        do { rodents = HPDRecords.summary(rodents: try await ro) } catch { failed = true }
        do { pests = try await pe } catch { failed = true }
    }

    /// A count that has not arrived is a dash, never a zero: a zero says the
    /// building is clean.
    private func count(_ k: String, _ n: Int?) -> some View {
        let tone: Color = n == nil ? SE.ink3 : (n == 0 ? SE.goodInk : SE.warnInk)
        return VStack(alignment: .leading, spacing: 2) {
            Text(n.map { "\($0)" } ?? (failed ? "—" : "…")).font(.se(34, .bold)).foregroundStyle(tone)
            Text(k).font(.se(15, .semibold)).foregroundStyle(SE.ink2)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(14).background(SE.canvas)
        .overlay(alignment: .topTrailing) { chevron }
        .contentShape(Rectangle())
    }

    private var pestTile: some View {
        let s = pests
        let tone: Color = s == nil ? SE.ink3 : (s!.clean ? SE.goodInk : SE.badInk)
        let head: String = s == nil ? (failed ? "—" : "…")
            : (s!.clean ? String(localized: "None cited this year")
                        : String(localized: "\(s!.thisYear) cited this year") + (s!.openThisYear > 0 ? String(localized: " · \(s!.openThisYear) still open") : ""))
        let sub: String = s == nil ? ""
            : (s!.thisYear > 0 ? s!.kindLine
               : (s!.total == 0 ? String(localized: "no pest violation on record") : String(localized: "\(s!.total) on record, none this year")))
        return VStack(alignment: .leading, spacing: 2) {
            Text("Pest violations").font(.se(15, .semibold)).foregroundStyle(SE.ink2)
            Text(head).font(.se(17, .bold)).foregroundStyle(tone).lineLimit(2).minimumScaleFactor(0.85)
            Text(sub.isEmpty ? " " : sub).font(.se(13)).foregroundStyle(SE.ink3)
        }
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading).padding(14).background(SE.canvas)
        .overlay(alignment: .topTrailing) { chevron }
        .contentShape(Rectangle())
    }

    private func tile(_ k: String, _ s: HPDRecords.InspectionSummary?, found: String, clean: String) -> some View {
        let tone: Color = s == nil ? SE.ink3 : (s!.clean ? SE.goodInk : SE.badInk)
        let head: String = s == nil ? (failed ? "—" : "…") : (s!.clean ? clean : "\(s!.problemsThisYear) \(found)")
        let sub: String = s == nil ? "" : (s!.total == 0 ? String(localized: "no record on file")
            : (s!.total >= HPDRecords.limit ? String(localized: "\(s!.total)+ on file") : String(localized: "\(s!.total) on file")))
        return VStack(alignment: .leading, spacing: 2) {
            Text(k).font(.se(15, .semibold)).foregroundStyle(SE.ink2)
            Text(head).font(.se(17, .bold)).foregroundStyle(tone).lineLimit(2).minimumScaleFactor(0.85)
            Text(sub.isEmpty ? " " : sub).font(.se(13)).foregroundStyle(SE.ink3)
        }
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading).padding(14).background(SE.canvas)
        .overlay(alignment: .topTrailing) { chevron }
        .contentShape(Rectangle())
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(SE.ink3).padding(12)
    }
}

/// An address typed into the Search box that is not on the rent-stabilized
/// list: says so, and shows the City's records for the lot. One that is on
/// the list never comes here; it opens its building page.
struct AddressView: View {
    let place: Casa.Place
    @Environment(DataStore.self) private var store
    @Environment(AppNav.self) private var nav

    var body: some View {
        VStack(spacing: 0) {
            NavyBarBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(place.short).font(.se(24, .bold)).foregroundStyle(SE.ink)
                            .accessibilityIdentifier("address-title")
                        StabilizedStatusNote(listed: store.listed(at: place)) { nav.push(.building($0.bbl)) }
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(SE.surface)

                    LotRecordsCard(place: place) { nav.push(.lotRecords(place, $0)) }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("311 calls and crime nearby").font(.se(20, .bold)).foregroundStyle(SE.ink)
                        Text("Every 311 call on this building in the past year, and reported crime within half a mile.")
                            .font(.se(15)).foregroundStyle(SE.ink2)
                        SEOutlineButton(title: String(localized: "Open in Your Crib"), icon: "house") {
                            Analytics.shared.track("address_to_casa", ["bbl": place.bbl])
                            nav.casaOpen = place
                            nav.tab = .casa
                        }
                        .accessibilityIdentifier("address-your-crib")
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(SE.surface)

                    Color.clear.frame(height: 100)
                }
                .padding(.top, 12)
                .readableColumn(760)
            }
            .background(SE.canvas)
        }
        .background(SE.canvas)
        .swipeBackEnabled()
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(place.short).font(.se(19, .bold)).foregroundStyle(SE.ink).lineLimit(1).minimumScaleFactor(0.75)
                    Text("City records").font(.se(13, .semibold)).foregroundStyle(SE.ink2).lineLimit(1)
                }
                .frame(width: UIScreen.main.bounds.width - 150, alignment: .leading)
            }
        }
    }
}

extension HPDRecords.PestSummary {
    /// The card's stand-in under `--casa-demo` / `--address-demo`.
    static let demo = HPDRecords.PestSummary(thisYear: 2, openThisYear: 1, total: 5, kinds: [("roaches", 1), ("mice", 1)])
}

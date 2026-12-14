import SwiftUI

/// The building's violations, complaints, bedbug filings or rodent
/// inspections, one row each, on their own screen. Reached from the four
/// tiles in "Violations & inspections" (signed-in only).
struct HPDRecordsView: View {
    enum Kind: String, Hashable { case violations, complaints, pests, bedbugs, rodents }
    let building: Building
    let kind: Kind

    @State private var violations: [HPDRecords.Violation] = []
    @State private var complaints: [HPDRecords.Complaint] = []
    @State private var pests: HPDRecords.PestSummary?
    @State private var bedbugs: [HPDRecords.BedbugFiling] = []
    @State private var rodents: [HPDRecords.RodentInspection] = []
    @State private var loading = true
    /// The city's open count fetched with the list; the banked count until it lands.
    @State private var liveOpen: Int?
    @State private var failed = false

    private var b: Building { building }
    private var title: String {
        switch kind {
        case .violations: String(localized: "Violations")
        case .complaints: String(localized: "Complaints")
        case .pests: String(localized: "Pest violations")
        case .bedbugs: String(localized: "Bedbug filings")
        case .rodents: String(localized: "Rat inspections")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            NavyBarBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    if loading {
                        HStack(spacing: 10) { ProgressView(); Text("Loading from NYC Open Data…").font(.se(17)).foregroundStyle(SE.ink2) }
                            .padding(16)
                    } else if failed {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Couldn't reach NYC Open Data just now.").font(.se(17)).foregroundStyle(SE.ink2)
                            Button("Try again") { Task { await load() } }.font(.se(17, .bold)).foregroundStyle(SE.royalInk)
                        }.padding(16)
                    } else {
                        rows
                    }
                    Color.clear.frame(height: 40)
                }
            }
            .background(SE.canvas)
        }
        .background(SE.canvas)
        .swipeBackEnabled()
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.se(19, .bold)).foregroundStyle(SE.ink)
                    Text(b.address).font(.se(13, .semibold)).foregroundStyle(SE.ink2).lineLimit(1)
                }
                .frame(width: UIScreen.main.bounds.width - 150, alignment: .leading)
            }
        }
        .task(id: b.bbl) { await load() }
        .accessibilityIdentifier("hpd-records-\(kind.rawValue)")
    }

    private func load() async {
        loading = true; failed = false
        do {
            switch kind {
            case .violations:
                async let open = HPDRecords.openCount(complaints: false, bbl: b.bbl)
                violations = try await HPDRecords.violations(bbl: b.bbl)
                liveOpen = await open
            case .pests:
                violations = try await HPDRecords.pestViolations(bbl: b.bbl)
                pests = try await HPDRecords.pests(bbl: b.bbl)
            case .complaints:
                async let open = HPDRecords.openCount(complaints: true, bbl: b.bbl)
                complaints = try await HPDRecords.complaints(bbl: b.bbl)
                liveOpen = await open
            case .bedbugs: bedbugs = try await HPDRecords.bedbugs(bbl: b.bbl)
            case .rodents: rodents = try await HPDRecords.rodents(bbl: b.bbl)
            }
        } catch { failed = true }
        loading = false
    }

    // MARK: - header

    @ViewBuilder private var header: some View {
        let v = b.h?.violations, c = b.h?.complaints
        VStack(alignment: .leading, spacing: 6) {
            switch kind {
            case .violations:
                Text("\(liveOpen ?? v?.open ?? 0) open").font(.se(30, .black)).foregroundStyle(SE.ink)
                    .accessibilityIdentifier("hpd-open-count")
                Text("NYC HPD's own Open/Close flag. HPD never closes a violation on its own — only the owner certifying the repair, or an inspector verifying it, does. So a violation nobody has touched in years is still \"open\" on the record; those rows say so.")
                    .font(.se(15)).foregroundStyle(SE.ink2)
            case .complaints:
                Text("\(liveOpen ?? c?.open ?? 0) open").font(.se(30, .black)).foregroundStyle(SE.ink)
                    .accessibilityIdentifier("hpd-open-count")
                Text("Problems tenants reported to 311 / HPD, newest first. A complaint is a report, not a finding — Violations are what inspectors confirmed.")
                    .font(.se(15)).foregroundStyle(SE.ink2)
            case .pests:
                // The summary card (owner, 2026-11-29, mock 1 of 5).
                if !loading, let p = pests { PestSummaryCard(summary: p).padding(.bottom, 6) }
                Text("Roaches, mice, rats and bedbugs an HPD inspector confirmed inside an apartment here, newest first. This is the one record that is current: the bedbug filings are the landlord's own annual report about last year, and the Health Department only inspects for rats.")
                    .font(.se(15)).foregroundStyle(SE.ink2)
            case .bedbugs:
                let s = HPDRecords.summary(bedbugs: bedbugs)
                if !loading {
                    Text(s.clean ? String(localized: "None found this year") : String(localized: "\(s.problemsThisYear) filings with bedbugs this year"))
                        .font(.se(30, .black)).foregroundStyle(s.clean ? SE.goodInk : SE.badInk)
                }
                Text("Every multiple dwelling must report its bedbug history to HPD once a year — how many units had bedbugs, how many were re-infested, how many were treated. Newest filing first.")
                    .font(.se(15)).foregroundStyle(SE.ink2)
            case .rodents:
                let s = HPDRecords.summary(rodents: rodents)
                if !loading {
                    Text(s.clean ? String(localized: "None failed this year") : String(localized: "\(s.problemsThisYear) failed this year"))
                        .font(.se(30, .black)).foregroundStyle(s.clean ? SE.goodInk : SE.badInk)
                }
                Text("Health Department rodent inspections, newest first. \"Rat activity\" or \"failed\" means the inspector found signs of rats; a passed compliance visit means the problem was fixed.")
                    .font(.se(15)).foregroundStyle(SE.ink2)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(SE.surface).padding(.bottom, 10)
    }

    // MARK: - rows

    @ViewBuilder private var rows: some View {
        switch kind {
        case .violations:
            if violations.isEmpty {
                note(String(localized: "Nothing open right now — everything HPD cited at this building has been closed out or dismissed."))
            } else {
                if violations.count >= HPDRecords.limit {
                    note(String(localized: "The \(HPDRecords.limit) most recent violations HPD still has open here — most serious first."))
                }
                LazyVStack(spacing: 0) { ForEach(violations) { violationRow($0) } }
                    .background(SE.surface)
            }
        case .pests:
            if violations.isEmpty {
                note(String(localized: "No pest violation on record for this building — HPD has never cited roaches, mice, rats or bedbugs here."))
                    .accessibilityIdentifier("pest-none")
            } else {
                if violations.count >= HPDRecords.limit {
                    note(String(localized: "The \(HPDRecords.limit) most recent pest violations, newest first."))
                }
                Text("Newest first").font(.se(13, .semibold)).foregroundStyle(SE.ink3).textCase(.uppercase).kerning(0.5)
                    .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 8)
                LazyVStack(spacing: 8) { ForEach(violations) { PestRow(violation: $0) } }
                    .padding(.horizontal, 16)
            }
        case .complaints:
            if complaints.isEmpty {
                note(String(localized: "No complaints on file — nobody has reported this building to 311 / HPD."))
            } else {
                if complaints.count >= HPDRecords.limit {
                    note(String(localized: "The \(HPDRecords.limit) most recent problems reported, newest first."))
                }
                LazyVStack(spacing: 0) { ForEach(complaints) { complaintRow($0) } }
                    .background(SE.surface)
            }
        case .bedbugs:
            if bedbugs.isEmpty {
                note(String(localized: "No bedbug filings on record for this building."))
            } else {
                if bedbugs.count >= HPDRecords.limit { note(String(localized: "The \(HPDRecords.limit) most recent annual filings, newest first.")) }
                LazyVStack(spacing: 0) { ForEach(bedbugs) { bedbugRow($0) } }
                    .background(SE.surface)
            }
        case .rodents:
            if rodents.isEmpty {
                note(String(localized: "No rodent inspections on record for this building."))
            } else {
                if rodents.count >= HPDRecords.limit { note(String(localized: "The \(HPDRecords.limit) most recent inspections, newest first.")) }
                LazyVStack(spacing: 0) { ForEach(rodents) { rodentRow($0) } }
                    .background(SE.surface)
            }
        }
    }

    private func bedbugRow(_ r: HPDRecords.BedbugFiling) -> some View {
        let tone: Color = r.hadBedbugs ? SE.badInk : SE.goodInk
        let extras = [r.reinfested > 0 ? String(localized: "\(r.reinfested) re-infested") : "", r.treated > 0 ? String(localized: "\(r.treated) treated") : ""].filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: 5) {
            Text(r.hadBedbugs ? String(localized: "Bedbugs reported") : String(localized: "None reported")).font(.se(13, .bold)).foregroundStyle(tone)
                .padding(.horizontal, 8).padding(.vertical, 3).background(tone.opacity(0.1))
            Text(String(localized: "\(r.infested) of \(r.units) units infested") + (extras.isEmpty ? "" : " · " + extras.joined(separator: " · ")))
                .font(.se(17)).foregroundStyle(SE.ink)
            Text(["Filed \(r.filed)", r.periodStart.isEmpty ? "" : "covers \(r.periodStart) – \(r.periodEnd)"].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.se(14)).foregroundStyle(SE.ink2)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(SE.line).frame(height: 1) }
    }

    private func rodentRow(_ r: HPDRecords.RodentInspection) -> some View {
        let tone: Color = r.failed ? SE.badInk : SE.goodInk
        return VStack(alignment: .leading, spacing: 5) {
            Text(r.result ?? String(localized: "Inspection")).font(.se(13, .bold)).foregroundStyle(tone)
                .padding(.horizontal, 8).padding(.vertical, 3).background(tone.opacity(0.1))
            Text(r.inspection_type ?? String(localized: "Inspection")).font(.se(17)).foregroundStyle(SE.ink)
            if !r.date.isEmpty { Text("Inspected \(r.date)").font(.se(14)).foregroundStyle(SE.ink2) }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(SE.line).frame(height: 1) }
    }

    private func note(_ s: String) -> some View {
        Text(s).font(.se(15)).foregroundStyle(SE.ink2).padding(16).frame(maxWidth: .infinity, alignment: .leading).background(SE.surface)
    }

    private func violationRow(_ r: HPDRecords.Violation) -> some View {
        let (cite, body) = HPDRecords.trimNotice(r.novdescription)
        let tone: Color = r.cls == "C" ? SE.badInk : (r.cls == "B" ? SE.warnInk : SE.ink2)
        let meta = [r.issued.isEmpty ? "" : String(localized: "Issued \(r.issued)"),
                    (r.apartment ?? "").isEmpty ? "" : String(localized: "Apt \(r.apartment!)"),
                    HPDRecords.floorLabel(r.story), cite].filter { !$0.isEmpty }.joined(separator: " · ")
        let raw = (r.currentstatus ?? "").replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        let word = HPDRecords.statusWord[raw] ?? raw.capitalized
        let years = HPDRecords.yearsSince(r.statusDate)
        let stale = (years ?? 0) >= 10
        return VStack(alignment: .leading, spacing: 5) {
            if !r.cls.isEmpty {
                Text("Class \(r.cls)" + (HPDRecords.classWord[r.cls].map { " — \($0)" } ?? ""))
                    .font(.se(13, .bold)).foregroundStyle(tone)
                    .padding(.horizontal, 8).padding(.vertical, 3).background(tone.opacity(0.1))
            }
            Text(body.isEmpty ? String(localized: "No description on file.") : body).font(.se(17)).foregroundStyle(SE.ink)
            if !meta.isEmpty { Text(meta).font(.se(14)).foregroundStyle(SE.ink2) }
            if !raw.isEmpty {
                if stale, let years {
                    Text("Open on record, never certified. Last HPD action: \(word.lowercased()), \(r.statusDate) — nothing since, \(years) years.")
                        .font(.se(14)).foregroundStyle(SE.warnInk)
                } else {
                    Text("Last HPD action: \(word)" + (r.statusDate.isEmpty ? "" : " · \(r.statusDate)")).font(.se(14)).foregroundStyle(SE.ink2)
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(SE.line).frame(height: 1) }
    }

    private func complaintRow(_ r: HPDRecords.Complaint) -> some View {
        let what = [HPDRecords.titleCase(r.major_category), HPDRecords.titleCase(r.minor_category)].filter { !$0.isEmpty }.joined(separator: " — ")
        let code = HPDRecords.titleCase(r.problem_code)
        let apt = r.apartment ?? ""
        let whereTxt = (!apt.isEmpty && apt != "BLDG") ? String(localized: "Apt \(apt)") : HPDRecords.titleCase(r.unit_type)
        let meta = [r.received.isEmpty ? "" : String(localized: "Reported \(r.received)"), whereTxt,
                    (r.type ?? "").uppercased() == "EMERGENCY" ? String(localized: "Emergency") : ""].filter { !$0.isEmpty }.joined(separator: " · ")
        let note = (r.status_description ?? "").replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
            .components(separatedBy: ". ").first ?? ""
        return VStack(alignment: .leading, spacing: 5) {
            Text(r.isOpen ? String(localized: "Open") : String(localized: "Closed")).font(.se(13, .bold)).foregroundStyle(r.isOpen ? SE.warnInk : SE.ink2)
                .padding(.horizontal, 8).padding(.vertical, 3).background((r.isOpen ? SE.warnInk : SE.ink2).opacity(0.1))
            Text((what.isEmpty ? String(localized: "Complaint") : what) + (code.isEmpty || code == what ? "" : " · \(code)")).font(.se(17)).foregroundStyle(SE.ink)
            if !meta.isEmpty { Text(meta).font(.se(14)).foregroundStyle(SE.ink2) }
            if !note.isEmpty {
                Text(note + (note.hasSuffix(".") ? "" : ".") + (r.statusDate.isEmpty ? "" : " (\(r.statusDate))")).font(.se(14)).foregroundStyle(SE.ink2)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(SE.line).frame(height: 1) }
    }
}

// MARK: - Pest page pieces (owner, 2026-11-29, mock 1 of 5)

/// "8 pest citations" on the sign-up screens' fill, with a chip per pest and
/// a red one for what HPD still has open.
struct PestSummaryCard: View {
    let summary: HPDRecords.PestSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("This year · HPD inspectors").font(.se(13, .bold)).kerning(0.6).textCase(.uppercase)
                .foregroundStyle(.white.opacity(0.85))
            Text(summary.clean ? String(localized: "None cited this year")
                 : (summary.thisYear == 1 ? String(localized: "1 pest citation") : String(localized: "\(summary.thisYear) pest citations")))
                .font(.se(34, .black)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                .accessibilityIdentifier("pest-summary-count")
            if !summary.kinds.isEmpty || summary.openThisYear > 0 {
                PestChipFlow {
                    ForEach(summary.kinds, id: \.word) { k in
                        chip("\(PestRow.emoji(for: k.word)) \(k.count) \(k.word)", fill: .white.opacity(0.16), ink: .white)
                    }
                    if summary.openThisYear > 0 {
                        chip(String(localized: "\(summary.openThisYear) still open"), fill: Color(hex: 0x3A1B1B), ink: Color(hex: 0xF38F88))
                            .accessibilityIdentifier("pest-summary-open")
                    }
                }
                .padding(.top, 6)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PlusBackdrop(fade: 0.95, glow: 0, deep: true))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pest-summary")
    }

    private func chip(_ text: String, fill: Color, ink: Color) -> some View {
        Text(verbatim: text).font(.se(14, .semibold)).foregroundStyle(ink)
            .padding(.horizontal, 11).padding(.vertical, 6)
            .background(fill, in: Capsule())
    }
}

/// One pest citation in plain words: "Roaches · Apt 4H", when it was cited
/// and what happened since, and a tag. HPD's own wording is a tap away.
struct PestRow: View {
    let violation: HPDRecords.Violation
    @State private var open = false

    enum Status { case open, fixed, dismissed }

    static func status(_ raw: String?) -> Status {
        let s = (raw ?? "").uppercased()
        if s.contains("DISMISS") { return .dismissed }
        if s.contains("CLOSED") || s.contains("CORRECTED") || s.contains("COMPLIED IN ACCESS") { return .fixed }
        return .open
    }

    static func kind(_ description: String?) -> String {
        let d = (description ?? "").uppercased()
        if d.contains("ROACH") { return String(localized: "Roaches") }
        if d.contains("MICE") { return String(localized: "Mice") }
        if d.contains("RATS") { return String(localized: "Rats") }
        if d.contains("BEDBUG") || d.contains("BED BUG") { return String(localized: "Bedbugs") }
        return String(localized: "Pests")
    }

    static func emoji(for word: String) -> String {
        switch word.lowercased() {
        case "roaches": "🪳"
        case "mice": "🐭"
        case "rats": "🐀"
        case "bedbugs": "🐛"
        default: "🐜"
        }
    }

    /// "Jul 15" this year, "Jul 15, 2024" before.
    static func day(_ ymd: String, now: Date = Date()) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "America/New_York")
        guard let d = f.date(from: ymd) else { return ymd }
        let out = DateFormatter(); out.timeZone = f.timeZone
        let sameYear = Calendar.current.component(.year, from: d) == Calendar.current.component(.year, from: now)
        out.setLocalizedDateFormatFromTemplate(sameYear ? "MMMd" : "MMMdyyyy")
        return out.string(from: d)
    }

    private var status: Status { Self.status(violation.currentstatus) }
    private var kind: String { Self.kind(violation.novdescription) }
    private var title: String {
        if let a = violation.apartment, !a.isEmpty { return String(localized: "\(kind) · Apt \(a)") }
        let floor = HPDRecords.floorLabel(violation.story)
        return floor.isEmpty ? kind : "\(kind) · \(floor)"
    }
    private var line: String {
        let cited = violation.issued.isEmpty ? "" : String(localized: "Cited \(Self.day(violation.issued))")
        let since: String
        switch status {
        case .open: since = String(localized: "Still open")
        case .fixed: since = violation.statusDate.isEmpty ? String(localized: "Fixed") : String(localized: "Fixed \(Self.day(violation.statusDate))")
        case .dismissed: since = violation.statusDate.isEmpty ? String(localized: "Dismissed") : String(localized: "Dismissed \(Self.day(violation.statusDate))")
        }
        return [cited, since].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.easeOut(duration: 0.2)) { open.toggle() } } label: {
                HStack(spacing: 12) {
                    Text(verbatim: Self.emoji(for: kind)).font(.system(size: 19))
                        .frame(width: 40, height: 40)
                        .background(SE.canvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: title).font(.se(16, .semibold)).foregroundStyle(SE.ink)
                        Text(verbatim: line).font(.se(14)).foregroundStyle(status == .open ? SE.badInk : SE.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    tag
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Shows HPD's wording"))
            if open {
                let (_, body) = HPDRecords.trimNotice(violation.novdescription)
                VStack(alignment: .leading, spacing: 4) {
                    if !violation.cls.isEmpty {
                        Text("Class \(violation.cls)" + (HPDRecords.classWord[violation.cls].map { " — \($0)" } ?? ""))
                            .font(.se(13, .bold)).foregroundStyle(SE.ink2)
                    }
                    Text(verbatim: body.isEmpty ? String(localized: "No description on file.") : body)
                        .font(.se(14)).foregroundStyle(SE.ink2).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .accessibilityIdentifier("pest-row-wording")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SE.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pest-row")
    }

    private var tag: some View {
        let (word, ink, fill): (String, Color, Color) = switch status {
        case .open: (String(localized: "Open"), SE.badInk, SE.badInk.opacity(0.14))
        case .fixed: (String(localized: "Fixed"), SE.goodInk, SE.goodInk.opacity(0.14))
        case .dismissed: (String(localized: "Dismissed"), SE.ink2, Color(.tertiarySystemFill))
        }
        return Text(verbatim: word).font(.se(13, .bold)).foregroundStyle(ink)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(fill, in: Capsule())
            .fixedSize()
    }
}

/// Chips that wrap onto a second line when they don't fit one.
private struct PestChipFlow<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { PestFlowLayout(spacing: 8) { content } }
}

private struct PestFlowLayout: Layout {
    var spacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing; row = max(row, size.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing; row = max(row, size.height)
        }
    }
}

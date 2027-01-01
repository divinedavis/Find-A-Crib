import SwiftUI

/// Profile › Live Activities: what the Lock Screen cards are, an example of
/// each, and a switch for the lot and for each kind (Apple: make a Live
/// Activity easy to turn off). The rule sits at the top in the owner's terms:
/// only what you saved, or your own home.
struct LiveSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    private var live: LiveActivities { LiveActivities.shared }
    @State private var now = Date()

    private struct Row { let kind: CribActivityAttributes.Kind; let title: String; let sub: String }
    private var rows: [Row] {
        [Row(kind: .lastDay, title: String(localized: "Last day of a saved lottery"),
             sub: String(localized: "A countdown on the evening a lottery you saved closes.")),
         Row(kind: .rerental, title: String(localized: "Re-rental at a saved home"),
             sub: String(localized: "When a building you saved has a re-rental open.")),
         Row(kind: .applying, title: String(localized: "Applying steps"),
             sub: String(localized: "The steps on Housing Connect after you tap Apply on a saved lottery.")),
         Row(kind: .viewing, title: String(localized: "Viewing today"),
             sub: String(localized: "A saved building's record on the way to see it. Set the time on its page.")),
         Row(kind: .heat, title: String(localized: "Heat watch"),
             sub: String(localized: "On a freezing night, what the law says your own home must be inside."))]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("A card on your Lock Screen for a lottery or home you saved, or for your own home in Your Crib. Never for anything you did not pick.")
                        .font(.se(15)).foregroundStyle(SE.ink2).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("live-rule")
                    if !live.systemAllows {
                        Text("Live Activities are off for Find A Crib in the Settings app. Turn them on there to see these cards.")
                            .font(.se(14, .semibold)).foregroundStyle(SE.warnInk).fixedSize(horizontal: false, vertical: true)
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(SE.warnWash, in: RoundedRectangle(cornerRadius: 10))
                            .accessibilityIdentifier("live-system-off")
                    }
                    Toggle(isOn: Binding(get: { live.enabled }, set: { live.enabled = $0 })) {
                        Text("Live Activities").font(.se(17, .bold)).foregroundStyle(SE.ink)
                    }
                    .tint(SE.royal).accessibilityIdentifier("live-all")

                    ForEach(rows, id: \.kind) { r in
                        VStack(alignment: .leading, spacing: 10) {
                            Toggle(isOn: Binding(get: { live.isOn(r.kind) }, set: { live.set(r.kind, on: $0) })) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(r.title).font(.se(16.5, .semibold)).foregroundStyle(SE.ink)
                                    Text(r.sub).font(.se(13.5)).foregroundStyle(SE.ink2).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .tint(SE.royal).disabled(!live.enabled)
                            .accessibilityIdentifier("live-\(r.kind.rawValue)")
                            if r.kind == .lastDay {
                                Picker("Card style", selection: Binding(get: { live.lastDayStyle }, set: { live.lastDayStyle = $0 })) {
                                    Text("Countdown bar").tag(0)
                                    Text("Deadline line").tag(1)
                                }
                                .pickerStyle(.segmented).disabled(!live.enabled || !live.isOn(.lastDay))
                                .accessibilityIdentifier("live-style")
                            }
                            example(r.kind)
                        }
                        .padding(.top, 14)
                        .overlay(alignment: .top) { Rectangle().fill(SE.lineSoft).frame(height: 1) }
                    }
                    Text("The examples use a made-up address. A card stays up to eight hours. Close any card with its ✕, or swipe it away.")
                        .font(.se(13)).foregroundStyle(SE.ink3).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("live-close-note")
                    if CommandLine.arguments.contains("--live-status") {
                        // UI tests only (LiveCardCapture): how many cards are up, and
                        // whether the example heat card was closed with its own button.
                        Text(verbatim: "running \(live.runningCount) heat-closed \(live.remembers(.heat, "example") ? "yes" : "no")")
                            .font(.se(12)).foregroundStyle(SE.ink3)
                            .accessibilityIdentifier("live-status")
                    }
                }
                .padding(18)
            }
            .background(SE.surface)
            .navigationTitle(Text("Live Activities"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Text("Done").font(.se(16, .bold)) }
                        .accessibilityIdentifier("live-done")
                }
            }
        }
        .accessibilityIdentifier("live-settings")
        .onAppear { Analytics.shared.track("live_settings_open") }
    }

    /// The real card's own view, on the black it has on a Lock Screen.
    private func example(_ kind: CribActivityAttributes.Kind) -> some View {
        var a = LiveActivities.example(kind, style: kind == .lastDay ? live.lastDayStyle : 0, now: now)
        a.lang = AppLanguage.shared.current
        return CribLiveCard(a: a, state: .init(step: 2), inApp: true, now: now)
            .background(Color.black.opacity(0.92))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .opacity(live.enabled && live.isOn(kind) ? 1 : 0.45)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Example card"))
            .accessibilityIdentifier("live-example-\(kind.rawValue)")
    }
}

/// "Set a viewing time", from a saved building's menu: the time someone is
/// going to see the place. On the day, the building's record goes on the Lock
/// Screen (LiveActivities.viewing). Kept on this phone only.
struct ViewingSheet: View {
    let building: Building
    @Environment(\.dismiss) private var dismiss
    @Environment(DataStore.self) private var store
    @Environment(Activity.self) private var activity
    @Environment(AuthService.self) private var auth
    @State private var when: Date

    init(building: Building) {
        self.building = building
        let saved = LiveActivities.shared.viewing(for: building.bbl)
        // The next whole hour, so the wheel never opens on a time gone by.
        let next = Calendar.current.nextDate(after: Date().addingTimeInterval(30 * 60), matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? Date().addingTimeInterval(3600)
        _when = State(initialValue: saved ?? next)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text(building.address).font(.se(20, .bold)).foregroundStyle(SE.ink)
                Text("When are you seeing it? On the day, this building's record goes on your Lock Screen, so it is in front of you when you walk in.")
                    .font(.se(15)).foregroundStyle(SE.ink2).fixedSize(horizontal: false, vertical: true)
                DatePicker("Viewing time", selection: $when, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    .datePickerStyle(.compact).font(.se(16)).accessibilityIdentifier("viewing-picker")
                SEPrimaryButton(title: String(localized: "Save viewing time")) {
                    LiveActivities.shared.setViewing(bbl: building.bbl, at: when)
                    Analytics.shared.track("viewing_set")
                    Task { await LiveActivities.shared.refresh(store: store, activity: activity, signedIn: auth.isSignedIn) }
                    dismiss()
                }
                .accessibilityIdentifier("viewing-save")
                if LiveActivities.shared.viewing(for: building.bbl) != nil {
                    Button {
                        LiveActivities.shared.setViewing(bbl: building.bbl, at: nil)
                        dismiss()
                    } label: {
                        Text("Remove viewing time").font(.se(16, .semibold)).foregroundStyle(SE.badInk).frame(maxWidth: .infinity).frame(height: 44)
                    }
                    .accessibilityIdentifier("viewing-remove")
                }
                Spacer()
            }
            .padding(18)
            .background(SE.surface)
            .navigationTitle(Text("Viewing"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Text("Cancel").font(.se(16)) }.accessibilityIdentifier("viewing-cancel")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("viewing-sheet")
    }
}

import SwiftUI

/// The lottery and re-rental alerts banner, on Search and on Lotteries for
/// anyone who has not turned alerts on (owner, 2026-11-29, from three
/// mock-ups: "the slim banner"). The sign-up screens' look: the Plus page's
/// teal-to-blue fill, a bell, one title, one line, and a white Turn on.
/// The whole banner is the button; fixed colours, the same in Light and Dark.
struct AlertsBanner: View {
    /// The button's accessibility identifier (lotteries-signup,
    /// search-lottery-alerts): UI tests and analytics name it by place.
    let buttonID: String
    /// Its ✕, spelled out at the call site so the ship's coverage check can
    /// find it (search-lottery-alerts-dismiss, lotteries-signup-dismiss).
    let dismissID: String
    let action: () -> Void
    @Environment(AuthService.self) private var auth

    private var line: String {
        auth.hasPlus
            ? String(localized: "New ones in your boroughs, the minute they open")
            : String(localized: "New ones in your boroughs, 8 AM daily")
    }

    @AppStorage(AlertsBanner.dismissedKey) private var dismissedAt: Double = 0
    static let dismissedKey = "fac.alertsBannerDismissedAt"

    var body: some View {
        SlimBanner(icon: "bell.fill", title: String(localized: "Lottery & re-rental alerts"), line: line,
                   button: String(localized: "Turn on"), buttonID: buttonID) {
            BannerEvents.tap("alerts", src: buttonID); action()
        }
        // Hidden a week by its ✕, like the Plus banner (owner, 2026-12-03:
        // "We should also track users who dismiss the plus or sign up banner").
        .overlay(alignment: .topTrailing) {
            BannerDismiss(id: dismissID) {
                BannerEvents.dismiss("alerts", src: buttonID)
                withAnimation(.snappy) { dismissedAt = Date().timeIntervalSince1970 }
            }
        }
        .onAppear { BannerEvents.view("alerts", src: buttonID) }
    }

}

/// Signed in without Plus, the alerts banner's place shows Plus instead
/// (owner, 2026-12-03: "when im logged in, this button should turn into a get
/// plus button ... users can dismiss the banner for a week"). It opens the
/// same Plus page as Profile. Hidden for seven days after its ✕; never shown
/// to a Plus member, nor before Plus status is known (no cold-start flash).
struct PlusBanner: View {
    let buttonID: String
    /// Its ✕ (search-plus-dismiss, lotteries-plus-dismiss).
    let dismissID: String
    let action: () -> Void
    @AppStorage(PlusBanner.dismissedKey) private var dismissedAt: Double = 0
    /// UI tests share one installed app: --reset-plus-banner forgets a ✕.
    static func resetIfAsked() {
        if CommandLine.arguments.contains("--reset-plus-banner") {
            UserDefaults.standard.removeObject(forKey: dismissedKey)
            UserDefaults.standard.removeObject(forKey: AlertsBanner.dismissedKey)
        }
    }
    static let dismissedKey = "fac.plusBannerDismissedAt"
    static let hideFor: TimeInterval = 7 * 24 * 3600

    /// Which banner the alerts banner's place shows.
    enum Pick: Equatable { case alerts, plus, none }
    static func pick(signedIn: Bool, plusKnown: Bool, hasPlus: Bool, offersAlerts: Bool,
                     dismissedAt: Double, alertsDismissedAt: Double = 0, now: Date = Date()) -> Pick {
        // UI tests run signed out: --plus-banner-demo stands in for a signed-in
        // account without Plus.
        let demo = CommandLine.arguments.contains("--plus-banner-demo")
        guard signedIn || demo else {
            if alertsDismissedAt > 0, now.timeIntervalSince1970 - alertsDismissedAt < hideFor { return .none }
            return offersAlerts ? .alerts : .none
        }
        guard plusKnown || demo, !hasPlus else { return .none }
        if dismissedAt > 0, now.timeIntervalSince1970 - dismissedAt < hideFor { return .none }
        return .plus
    }

    var body: some View {
        SlimBanner(icon: "sparkles", title: String(localized: "Find A Crib Plus"),
                   line: String(localized: "Alerts the minute a re-rental opens, not at 8 AM"),
                   button: String(localized: "Get Plus"), buttonID: buttonID) {
            BannerEvents.tap("plus", src: buttonID)
            action()
        }
        .overlay(alignment: .topTrailing) {
            BannerDismiss(id: dismissID) {
                BannerEvents.dismiss("plus", src: buttonID)
                withAnimation(.snappy) { dismissedAt = Date().timeIntervalSince1970 }
            }
        }
        .onAppear { BannerEvents.view("plus", src: buttonID) }
    }
}

/// The banners' ✕: a small dark disc on the corner, a 44 pt target.
struct BannerDismiss: View {
    let id: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Color(hex: 0x2B3338), in: Circle())
                .overlay(Circle().stroke(SE.canvas, lineWidth: 2))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: 12, y: -14)
        .accessibilityLabel(Text("Hide for a week"))
        .accessibilityIdentifier(id)
    }
}

/// What the dashboard counts for each banner (owner, 2026-12-03): shown (once
/// per launch per place, so scrolling back doesn't inflate it), tapped and
/// dismissed. Events: alerts_banner_view / _tap / _dismiss and plus_banner_*,
/// each with the place (src) and whether the person is signed in.
enum BannerEvents {
    @MainActor private static var seen: Set<String> = []
    @MainActor static func view(_ kind: String, src: String) {
        guard seen.insert(kind + "|" + src).inserted else { return }
        Analytics.shared.track("\(kind)_banner_view", ["src": src])
    }
    @MainActor static func tap(_ kind: String, src: String) { Analytics.shared.track("\(kind)_banner_tap", ["src": src]) }
    @MainActor static func dismiss(_ kind: String, src: String) { Analytics.shared.track("\(kind)_banner_dismiss", ["src": src]) }
}

/// The slim banner itself (owner, 2026-11-29): the alerts banner and the
/// building page's sign-ins share it. Fill, icon, title, one line and a white
/// button; the whole banner is one 44 pt+ button, read as one control.
struct SlimBanner: View {
    let icon: String
    let title: String
    let line: String
    let button: String
    let buttonID: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(.white.opacity(0.16))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .font(.se(17, .bold)).foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: line)
                        .font(.se(14)).foregroundStyle(.white.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: button)
                    .font(.se(16, .semibold)).foregroundStyle(PaywallView.nightInk)
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .padding(.leading, 14).padding(.trailing, 12).padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(PlusBackdrop(fade: 0.95, glow: 0, deep: true))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title + ". " + line))
        .accessibilityHint(Text(verbatim: button))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(buttonID)
    }
}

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
    let action: () -> Void
    @Environment(AuthService.self) private var auth

    private var line: String {
        auth.hasPlus
            ? String(localized: "New ones in your boroughs, the minute they open")
            : String(localized: "New ones in your boroughs, 8 AM daily")
    }

    var body: some View {
        SlimBanner(icon: "bell.fill", title: String(localized: "Lottery & re-rental alerts"), line: line,
                   button: String(localized: "Turn on"), buttonID: buttonID, action: action)
    }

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

import SwiftUI

/// Tapping the tab bar button of the tab already on screen scrolls its list
/// back to the top (owner, 2026-12-06: Lotteries first, then "yes tap to top
/// for others"). `PillTabBar` bumps `AppNav.retap[tab]`; a screen opts in
/// with `.scrollsToTop(onRetap:)` around its scroll view and marks the first
/// thing inside that scroll view with `.retapTopAnchor()`.
struct RetapToTop: ViewModifier {
    static let anchor = "retap-top"
    let tab: Tab
    @Environment(AppNav.self) private var nav

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content.onChange(of: nav.retap[tab]) { _, _ in
                Analytics.shared.track("retap_top", ["tab": tab.rawValue])
                withAnimation(.snappy(duration: 0.3)) { proxy.scrollTo(Self.anchor, anchor: .top) }
            }
        }
    }
}

extension View {
    func scrollsToTop(onRetap tab: Tab) -> some View { modifier(RetapToTop(tab: tab)) }
    /// On the first row of a scroll view that `scrollsToTop(onRetap:)` wraps.
    func retapTopAnchor() -> some View { id(RetapToTop.anchor) }
}

import Foundation
import Observation
import SharedWithYou
import SwiftUI
import UIKit

/// Shared with You (iOS 16+, iOS 27 adoption pass 2026-11-30): building links
/// someone sent this person in Messages show on My Activity › Saved, with
/// Apple's "From <name>" attribution.
///
/// What it needs before anything appears on a real phone:
///   - the Shared with You and Associated Domains capabilities on the App ID
///     (scripts/register_in_asc.py) and their entitlements (project.yml);
///   - findacrib.com/.well-known/apple-app-site-association claiming the
///     building links (web/.well-known/, NOT deployed by this pass).
/// Messages only hands an app the links its associated domains claim, and the
/// person can turn the app off in Settings › Messages › Shared with You.
///
/// Only findacrib.com building links become rows; any other URL is ignored,
/// and the BBL in the link is checked (BBL.isValid) and must be on the register.
@Observable @MainActor
final class SharedLinks: NSObject, SWHighlightCenterDelegate {
    static let shared = SharedLinks()

    struct Item: Identifiable, Equatable {
        let bbl: String
        let url: URL
        /// Apple's highlight, for the attribution view. Nil only in the
        /// `--shared-demo` stand-in (the simulator has no Messages history).
        let highlight: SWHighlight?
        var id: String { bbl }
    }

    private(set) var items: [Item] = []
    @ObservationIgnored private var center: SWHighlightCenter?

    func start() {
        #if DEBUG
        if CommandLine.arguments.contains("--shared-demo") {
            items = Self.demoBBLs.compactMap { bbl in
                URL(string: "https://findacrib.com/#d=\(bbl)").map { Item(bbl: bbl, url: $0, highlight: nil) }
            }
            return
        }
        #endif
        guard center == nil else { return }
        let c = SWHighlightCenter()
        c.delegate = self
        center = c
        reload()
    }

    nonisolated func highlightCenterHighlightsDidChange(_ highlightCenter: SWHighlightCenter) {
        Task { @MainActor in self.reload() }
    }

    private func reload() {
        guard let center else { return }
        items = Self.items(from: center.highlights.map { ($0.url, $0) })
    }

    /// One row per building, newest first as Apple orders them; links that
    /// are not a findacrib.com building are dropped.
    static func items(from pairs: [(URL, SWHighlight?)]) -> [Item] {
        var seen = Set<String>()
        return pairs.compactMap { url, h in
            guard let bbl = bbl(for: url), seen.insert(bbl).inserted else { return nil }
            return Item(bbl: bbl, url: url, highlight: h)
        }
    }

    /// The building a shared link points at: https://findacrib.com building
    /// pages and #d= links only.
    nonisolated static func bbl(for url: URL) -> String? {
        guard url.scheme == "https", let host = url.host?.lowercased(),
              host == "findacrib.com" || host == "www.findacrib.com",
              case .building(let bbl)? = DeepLink(url), BBL.isValid(bbl) else { return nil }
        return bbl
    }

    #if DEBUG
    /// 200 W 81st St (Manhattan) and 172 Union St (Brooklyn), both on the register.
    static let demoBBLs = ["1012280036", "3003430015"]
    #endif
}

/// Apple's "From <name>" line for a shared link (SWAttributionView).
struct SharedAttribution: UIViewRepresentable {
    let highlight: SWHighlight

    func makeUIView(context: Context) -> SWAttributionView {
        let v = SWAttributionView()
        v.displayContext = .summary
        v.horizontalAlignment = .leading
        v.backgroundStyle = .default
        v.preferredMaxLayoutWidth = 220
        v.highlight = highlight
        return v
    }

    func updateUIView(_ v: SWAttributionView, context: Context) {
        if v.highlight != highlight { v.highlight = highlight }
    }
}

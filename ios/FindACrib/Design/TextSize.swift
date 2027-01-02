import SwiftUI
import UIKit

/// The phone's text size (Settings › Display & Brightness › Text Size, and
/// Accessibility › Larger Text), for screens whose type follows it all the
/// way (owner, 2027-01-01: "Font size needs to match accessibility settings
/// on the phone"; the building chat is the first).
///
/// `Font.se` is a fixed point size, and the app is capped at xLarge in
/// RootView because its StreetEasy layouts break at the accessibility
/// sizes. A screen that reads `Font.sized` instead scales every size the way
/// Apple's Body style does (17 pt at the default; 14 at the smallest, 53 at
/// the largest accessibility size), and is redrawn when the setting changes,
/// because reading `category` in a view's body is what SwiftUI watches.
@MainActor @Observable
final class TextSize {
    static let shared = TextSize()

    private(set) var category: UIContentSizeCategory

    private init() {
        category = UIApplication.shared.preferredContentSizeCategory
        NotificationCenter.default.addObserver(forName: UIContentSizeCategory.didChangeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                let now = UIApplication.shared.preferredContentSizeCategory
                if TextSize.shared.category != now { TextSize.shared.category = now }
            }
        }
    }

    /// How much bigger or smaller than the default the phone's text is: 1 at
    /// the default, about 0.82 at the smallest, about 3.1 at the largest.
    var scale: CGFloat { Self.scale(at: category) }

    /// The setting as SwiftUI names it, for the system's own text (a
    /// navigation bar's buttons, a text field's placeholder).
    var dynamic: DynamicTypeSize { DynamicTypeSize(category) ?? .large }

    /// The accessibility sizes, where a row of two things becomes a column.
    var isAccessibility: Bool { category.isAccessibilityCategory }

    /// `size` at the phone's setting. `upTo` stops the growth for things
    /// that sit in a fixed space (initials in a circle, an icon in a button).
    func points(_ size: CGFloat, upTo: CGFloat = .infinity) -> CGFloat {
        Self.points(size, at: category, upTo: upTo)
    }

    /// A length that grows with the text (an avatar, a row's height), never
    /// shrinking below what it is at the default size.
    func length(_ size: CGFloat, upTo: CGFloat = .infinity) -> CGFloat {
        size * min(max(scale, 1), upTo)
    }

    nonisolated static func scale(at category: UIContentSizeCategory) -> CGFloat {
        // Apple's own Body size at that setting, over its default 17: the
        // same steps Messages and Mail take. (UIFontMetrics scales by a
        // gentler curve: 48 pt where Body is 53.)
        UIFont.preferredFont(forTextStyle: .body, compatibleWith: UITraitCollection(preferredContentSizeCategory: category)).pointSize / 17
    }

    nonisolated static func points(_ size: CGFloat, at category: UIContentSizeCategory, upTo: CGFloat = .infinity) -> CGFloat {
        (size * min(scale(at: category), upTo)).rounded()
    }
}

extension Font {
    /// `Font.se`, at the phone's text size. See TextSize.
    @MainActor static func sized(_ size: CGFloat, _ weight: SEWeight = .regular, upTo: CGFloat = .infinity) -> Font {
        .system(size: TextSize.shared.points((size * 0.94).rounded(), upTo: upTo), weight: weight.fallback)
    }

    /// A symbol at the phone's text size.
    @MainActor static func sizedSymbol(_ size: CGFloat, _ weight: Font.Weight = .regular, upTo: CGFloat = 1.6) -> Font {
        .system(size: TextSize.shared.points(size, upTo: upTo), weight: weight)
    }
}

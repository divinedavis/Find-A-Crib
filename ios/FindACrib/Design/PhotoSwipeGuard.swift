import SwiftUI
import UIKit

/// A sideways swipe that starts on a card's photo never turns the page the
/// card sits in (owner, 2026-12-06: "I shouldn't be able to swipe left or
/// right between the sections/tabs if the thumb is on a photo").
///
/// The Lotteries tab pages HC / Re-rentals / Vouchers sideways, and a card's
/// photos page sideways too. The photo pager won only while it had another
/// photo to go to: on a card with one photo, or on the first or last photo
/// of a set, the same swipe fell through to the tab's pager and changed the
/// section.
///
/// SwiftUI has no way to say "this region does not feed that pager", so this
/// is UIKit. Each photo area carries an invisible marker view. The first
/// marker to reach the screen finds the paging scroll view above it and adds
/// one pan recognizer to it. That recognizer begins only for a sideways pan
/// whose first touch was inside a marker, and the pager's own pan is made to
/// wait for it to fail, so the pager never starts. Everything else (the
/// photo pager, the vertical list, taps) recognizes alongside it untouched.
struct PhotoSwipeGuard: UIViewRepresentable {
    func makeUIView(context: Context) -> Marker { Marker() }
    func updateUIView(_ view: Marker, context: Context) {}

    final class Marker: UIView {
        /// Every photo area alive right now; weak, so a recycled card drops out.
        private static let all = NSHashTable<Marker>.weakObjects()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
            Self.all.add(self)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            // The pager is the first scroll view above the card that pages or
            // is wider than it shows. The list the card scrolls in is neither.
            // Layout may not have run yet, so look again on the next turn.
            DispatchQueue.main.async { [weak self] in self?.guardThePager() }
        }

        private func guardThePager() {
            var above = superview
            while let view = above {
                if let scroll = view as? UIScrollView,
                   scroll.isPagingEnabled || scroll.contentSize.width > scroll.bounds.width + 1 {
                    Blocker.install(on: scroll)
                    return
                }
                above = view.superview
            }
        }

        /// Whether a point of `window` is on a photo that is on screen.
        static func holds(_ point: CGPoint, in window: UIWindow?) -> Bool {
            all.allObjects.contains { $0.window != nil && $0.window === window && $0.convert($0.bounds, to: nil).contains(point) }
        }
    }

    /// The pan that stands in the pager's way. It does nothing itself.
    final class Blocker: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
        static func install(on scroll: UIScrollView) {
            guard !(scroll.gestureRecognizers ?? []).contains(where: { $0 is Blocker }) else { return }
            let blocker = Blocker(target: nil, action: nil)
            blocker.delegate = blocker
            // Only the pager is to notice it: touches still reach the views.
            blocker.cancelsTouchesInView = false
            blocker.delaysTouchesBegan = false
            blocker.delaysTouchesEnded = false
            scroll.addGestureRecognizer(blocker)
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let view else { return false }
            let speed = velocity(in: view), moved = translation(in: view)
            guard abs(speed.x) > abs(speed.y) else { return false }   // up and down is the list's
            let now = location(in: nil)
            return Marker.holds(CGPoint(x: now.x - moved.x, y: now.y - moved.y), in: view.window)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other === (view as? UIScrollView)?.panGestureRecognizer
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}

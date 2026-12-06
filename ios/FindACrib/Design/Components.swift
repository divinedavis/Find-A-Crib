import SwiftUI

// MARK: - Buttons

struct SEPrimaryButton: View {
    let title: String
    var icon: String? = nil
    var fill: Color = SE.royal
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).font(.system(size: 15, weight: .bold)) }
                // One line, shrinking to fit: "Show 1,234 voucher-friendly
                // buildings" was wrapping and clipping inside the 50pt button.
                Text(title).font(.se(18, .bold)).lineLimit(1).minimumScaleFactor(0.65)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(fill)
            // Liquid Glass (2026-11-17): 14 pt continuous corners. Was 2 pt.
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct SEOutlineButton: View {
    let title: String
    var icon: String? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).font(.system(size: 15, weight: .semibold)) }
                Text(title).font(.se(18, .bold))
            }
            .foregroundStyle(SE.royalInk)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(SE.surface)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(SE.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - iPad

/// iPad (owner, 2026-09-22): a phone-shaped column centred on the screen
/// instead of one stretched edge to edge. Regular width only, so the iPhone
/// and a narrow Split View slice are untouched.
struct ReadableColumn: ViewModifier {
    @Environment(\.horizontalSizeClass) private var size
    var maxWidth: CGFloat
    func body(content: Content) -> some View {
        if size == .regular {
            content.frame(maxWidth: maxWidth).frame(maxWidth: .infinity)
        } else {
            content
        }
    }
}

extension View {
    func readableColumn(_ maxWidth: CGFloat = 720) -> some View { modifier(ReadableColumn(maxWidth: maxWidth)) }
}

// MARK: - Chips and fields

struct SEChip: View {
    let text: String
    let onRemove: () -> Void
    var body: some View {
        HStack(spacing: 0) {
            Text(text).font(.se(17)).foregroundStyle(SE.ink).lineLimit(1)
            // A 44-pt target around the 13-pt x (Apple's minimum; the
            // accessibility audit flagged 11x11 on iPad, 2026-10-03).
            Button(action: onRemove) {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(SE.ink2)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(text)")
        }
        .padding(.leading, 14).padding(.trailing, 2)
        .background(SE.paleBlue)
        .clipShape(Capsule())
    }
}

struct SEFieldLabel: View {
    let text: String
    /// Liquid Glass: a small section label over a white field on the grey,
    /// as iOS Settings. Was 20 pt bold.
    var body: some View { Text(text).font(.se(16, .semibold)).foregroundStyle(SE.ink2) }
}

struct SEFieldBox<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(SE.surface)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// The Studio / 1 / 2 / 3 / 4+ strip. Multi-select, like StreetEasy.
/// Liquid Glass (2026-11-17): a grey track with a white pill on each
/// selected size, as an iOS segmented control. Was joined bordered cells.
struct SESegmentRow<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var selection: Set<T>
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { i, opt in
                let on = selection.contains(opt.0)
                Button {
                    if on { selection.remove(opt.0) } else { selection.insert(opt.0) }
                } label: {
                    Text(opt.1)
                        .font(.system(size: 16, weight: on ? .semibold : .medium))
                        .foregroundStyle(SE.ink)
                        .frame(maxWidth: .infinity).frame(height: 40)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(SE.surface)
                                    .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("segment-\(opt.1)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color(red: 118/255, green: 118/255, blue: 128/255).opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Rent / Buy / Sell style underline tabs.
struct SEUnderlineTabs<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var selection: T
    /// Liquid Glass (owner, 2026-11-17): an iOS segmented control, a pill
    /// sliding over a grey track. Was underlined 20 pt words. The name
    /// and the "mode-<label>" identifiers stay, so callers and UI tests did
    /// not change.
    ///
    /// The pill is solid brand teal with white text (owner, 2026-12-06: "It
    /// needs to be more noticeable which tab I'm on"). It was SE.surface,
    /// which in dark mode is #182023 on a track that works out to almost the
    /// same grey, so the selected tab barely showed. SE.royal is the same in
    /// both modes and white on it is 5.1:1.
    @Namespace private var pill
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, opt in
                let on = selection == opt.0
                Button { withAnimation(.snappy(duration: 0.22)) { selection = opt.0 } } label: {
                    Text(opt.1).font(.se(16, on ? .bold : .semibold))
                        .foregroundStyle(on ? Color.white : SE.ink2)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        // Room at the ends: "Re-rentals (146)" in bold ran
                        // edge to edge, which shows on a coloured pill.
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity).frame(height: 34)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(SE.royal)
                                    .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("mode-\(opt.1)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color(red: 118/255, green: 118/255, blue: 128/255).opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

// MARK: - Badges

struct SEBadge: View {
    let text: String
    var icon: String? = nil
    var fill: Color = SE.badge
    var ink: Color = SE.ink
    var body: some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.system(size: 12, weight: .bold)) }
            Text(text).font(.se(15, .semibold))
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(fill)
    }
}

struct HeartButton: View {
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: on ? "heart.fill" : "heart")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(SE.royalInk)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? String(localized: "Unsave") : String(localized: "Save"))
        .accessibilityIdentifier("heart")
    }
}

/// The ⓘ beside a number. It used to be a bare image that did nothing when
/// tapped; now it is a button that pops the explanation up in place.
struct InfoDot: View {
    var title: String = String(localized: "About this number")
    var text: String = ""
    @State private var showing = false
    var body: some View {
        Button { showing = true } label: {
            Image(systemName: "info.circle").font(.system(size: 15)).foregroundStyle(SE.ink3)
                .frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .popover(isPresented: $showing, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.se(17, .bold)).foregroundStyle(SE.ink)
                Text(text).font(.se(16)).foregroundStyle(SE.ink2).fixedSize(horizontal: false, vertical: true)
            }
            .padding(16).frame(maxWidth: 320)
            .presentationCompactAdaptation(.popover)
        }
    }
}

// MARK: - Navy header chrome

/// The screen header. Liquid Glass (owner, 2026-11-17): a large dark title
/// on the grouped grey, reaching up behind the clock. Was a navy band with
/// white type; the name stays so the callers did not churn.
struct NavyHeader<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
        .background(SE.canvas.ignoresSafeArea(edges: .top))
    }
}

// MARK: - Floating pills (Map / Save search)

struct FloatingPill: View {
    let title: String
    let icon: String
    var fill: Color = .white
    var ink: Color = SE.royalInk
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 17, weight: .bold))
                Text(title).font(.se(20, .bold)).lineLimit(1).fixedSize()
            }
            .foregroundStyle(ink)
            .padding(.horizontal, 22).frame(height: 56)
            .modifier(PillFill(fill: fill))
            // The whole pill is the button. The glass behind it takes no
            // touches (lightGlass), so without this only the icon and the
            // word answered, and a tap on the rest of the pill opened the
            // card under it (owner, 2026-11-18: "when I click on map it
            // takes me to an apartment card").
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pill-\(title)")
    }
}

/// A white pill is clear glass (owner, 2026-10-22: "light glass" for the Map
/// pill and tab bar); a coloured one (the navy Lottery Alerts pill) keeps its
/// fill. Liquid Glass from iOS 26, the system's thin material before that.
private struct PillFill: ViewModifier {
    let fill: Color
    func body(content: Content) -> some View {
        if fill == .white { content.lightGlass(in: Capsule()).holidayGlow(in: Capsule()) }
        else { content.background(fill).clipShape(Capsule()).shadow(color: .black.opacity(0.18), radius: 8, y: 3) }
    }
}

extension View {
    /// Clear Liquid Glass with a white tint so dark text stays readable over photos.
    @ViewBuilder func lightGlass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            // A layer behind the content, so the glass never sits over a
            // button's hit area; not .interactive(), whose press wobble is
            // for the control itself, not a bar of them.
            self.background { shape.fill(.clear).glassEffect(.regular.tint(SE.glassTint), in: shape).allowsHitTesting(false) }
        } else {
            self.background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(.white.opacity(0.6), lineWidth: 0.5).allowsHitTesting(false))
                .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
        }
    }
}

extension View {
    /// On a holiday, a 2 pt ring in the day's colours round a glass pill and a
    /// soft glow in its first colour, like Marracat's search bar.
    @ViewBuilder func holidayGlow<S: InsettableShape>(in shape: S) -> some View {
        if let h = Skyline.holiday {
            self.overlay(shape.strokeBorder(AngularGradient(colors: h.colors + [h.colors[0]], center: .center), lineWidth: 2).allowsHitTesting(false))
                .shadow(color: h.accent.opacity(0.45), radius: 9)
        } else {
            self
        }
    }
}

// MARK: - Skeleton

struct ImagePlaceholder: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [SE.navy.opacity(0.85), SE.navyDeep], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "building.2.fill").font(.system(size: 44)).foregroundStyle(.white.opacity(0.25))
        }
    }
}

/// Aspect-fill an image WITHOUT letting it inflate the layout. A bare
/// `.scaledToFill()` reports a size larger than its proposal in one axis,
/// which widened the whole home screen past the display; an overlay on a
/// clear colour takes exactly the proposed size and clips the overflow.
struct FillImage: View {
    let image: UIImage
    var body: some View {
        Color.clear
            .overlay(Image(uiImage: image).resizable().scaledToFill())
            // clipped() crops the drawing, not the touches: the filled image
            // still caught taps beyond its box, over the Lotteries tab's
            // Filter button (2026-10-17). contentShape keeps them inside.
            .clipped().contentShape(Rectangle())
    }
}


/// Radio group in StreetEasy's bordered-row style: one selected at a time,
/// a filled royal dot for the pick, a hollow ring for the rest.
struct SERadioRow<T: Hashable>: View {
    let options: [(T, String, String)]   // value, title, subtitle
    @Binding var selection: T
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { i, opt in
                let on = selection == opt.0
                Button { selection = opt.0 } label: {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle().stroke(on ? SE.royalInk : SE.line, lineWidth: 2).frame(width: 22, height: 22)
                            if on { Circle().fill(SE.royal).frame(width: 12, height: 12) }
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(opt.1).font(.se(18, on ? .bold : .semibold)).foregroundStyle(SE.ink)
                            Text(opt.2).font(.se(14)).foregroundStyle(SE.ink3)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 14).frame(minHeight: 60)
                    .background(SE.surface)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("radio-\(opt.1)")
                .accessibilityAddTraits(on ? .isSelected : [])
                if i < options.count - 1 { Rectangle().fill(SE.lineSoft).frame(height: 1).padding(.leading, 50) }
            }
        }
        // Liquid Glass grouped list (2026-11-17): one white rounded block on
        // the grey, inset separators. Was bordered rows.
        .background(SE.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}


/// Checkbox list in the bordered-row style. `locked` rows draw checked and
/// don't toggle — used for the "Rent stabilized" baseline.
struct SECheckList: View {
    struct Row { let title: String; let subtitle: String; let isOn: Binding<Bool>; var locked = false }
    let rows: [Row]
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                let on = r.isOn.wrappedValue
                Button { if !r.locked { r.isOn.wrappedValue.toggle() } } label: {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.title).font(.se(18, .semibold)).foregroundStyle(SE.ink)
                            Text(r.subtitle).font(.se(13)).foregroundStyle(SE.ink3).lineLimit(1).minimumScaleFactor(0.85)
                        }
                        Spacer()
                        // An iOS switch (Liquid Glass, 2026-11-17). Was a checkbox.
                        Capsule().fill(on ? SE.royal : SE.switchOff)
                            .frame(width: 51, height: 31)
                            .overlay(alignment: on ? .trailing : .leading) {
                                Circle().fill(Color.white).frame(width: 27, height: 27).padding(2)
                                    .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                            }
                            .animation(.snappy(duration: 0.2), value: on)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 52)
                    .background(SE.surface)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // locked rows stay full-contrast: the action is a no-op, and
                // .disabled would grey the baseline out as if it were unavailable
                .accessibilityIdentifier("check-\(r.title)")
                .accessibilityAddTraits(on ? .isSelected : [])
                if i < rows.count - 1 { Rectangle().fill(SE.lineSoft).frame(height: 1).padding(.leading, 14) }
            }
        }
        .background(SE.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Hide-on-scroll chrome (owner, 2026-11-03; smooth 2026-11-04)

/// YouTube-style: the header and the tab bar move with the finger, point for
/// point. Scroll down 20 pt and they slide 20 pt away; scroll up and they
/// come back the same way. Let go part-way and they finish the move (owner,
/// 2026-11-04: "right now our headers jump off/on the screen. we need to be
/// smooth like the youtube app"). The first version waited for 24 pt of
/// travel and then animated them off or on in one go.
///
/// `progress`: 0 = showing, 1 = gone. Kept on AppNav so every tab switch or
/// push/pop can reset it; this type only does the arithmetic.
struct ScrollChrome {
    private var last: CGFloat?
    /// The way the finger last moved the list: +1 down the list, -1 back up.
    private(set) var direction: CGFloat = 0

    /// `y`: the list's offset from its top. `height`: how far the header
    /// travels. `userScrolling`: a finger is on the list, or it is coasting
    /// after a flick. Anything else (the list laying itself out, more results
    /// arriving) only moves the reference point, so the chrome never moves on
    /// its own (2026-11-03: the results list jumped ~300 pt as it first laid
    /// out under the UI tests).
    mutating func next(progress: CGFloat, offset y: CGFloat, height: CGFloat, userScrolling: Bool = true) -> CGFloat {
        let previous = last
        last = y
        guard height > 0 else { return 0 }
        var collapse = progress * height
        if userScrolling, let previous {
            collapse += y - previous
            if y != previous { direction = y > previous ? 1 : -1 }
        }
        // At the top the header goes no further than the list has: it rides
        // up with the first row, as YouTube's does.
        collapse = min(max(collapse, 0), height, max(y, 0))
        return collapse / height
    }

    /// The tab bar shrinks while the finger scrolls the list down and grows
    /// as soon as it scrolls up (Instagram, owner 2026-11-05). Within 40 pt
    /// of the top it is always full size. Layout jumps (no finger) and
    /// sub-2 pt jitter leave it as it is.
    static func tabBarCompact(_ current: Bool, offset y: CGFloat, moved: CGFloat, userScrolling: Bool) -> Bool {
        if y <= 40 { return false }
        guard userScrolling else { return current }
        if moved > 2 { return true }
        if moved < -2 { return false }
        return current
    }

    /// The finger is off and the list has stopped: a half-moved header
    /// finishes its move the way the finger was going — back in after a
    /// scroll up, out after a scroll down — and always back in near the top.
    /// No direction yet: whichever end is nearer.
    static func settle(progress: CGFloat, offset y: CGFloat, height: CGFloat, direction: CGFloat = 0) -> CGFloat {
        guard progress > 0, progress < 1 else { return progress }
        if y <= height || direction < 0 { return 0 }
        if direction > 0 { return 1 }
        return progress > 0.5 ? 1 : 0
    }
}

private struct HideChromeOnScroll: ViewModifier {
    let enabled: Bool
    /// How far the screen's header travels (its measured height).
    let height: CGFloat
    @Environment(AppNav.self) private var nav
    @State private var tracker = ScrollChrome()
    @State private var userScrolling = false
    @State private var offset: CGFloat = 0

    func body(content: Content) -> some View {
        // iOS 17 has no scroll-geometry callback: the chrome just stays put there.
        if #available(iOS 18, *), enabled {
            content
                .onScrollGeometryChange(for: CGFloat.self) { g in
                    // Clamped to the end of the content, so the bounce at the
                    // bottom of the list doesn't read as scrolling back up.
                    let y = g.contentOffset.y + g.contentInsets.top
                    let end = g.contentSize.height + g.contentInsets.top + g.contentInsets.bottom - g.containerSize.height
                    return min(y, max(end, 0))
                } action: { _, y in
                    let moved = y - offset
                    offset = y
                    let compact = ScrollChrome.tabBarCompact(nav.tabBarCompact, offset: y, moved: moved, userScrolling: userScrolling)
                    if compact != nav.tabBarCompact {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { nav.tabBarCompact = compact }
                    }
                    let p = tracker.next(progress: nav.chromeProgress, offset: y, height: height, userScrolling: userScrolling)
                    if p != nav.chromeProgress { nav.chromeProgress = p }
                }
                .onScrollPhaseChange { _, phase in
                    userScrolling = phase == .interacting || phase == .decelerating
                    if phase == .idle {
                        let p = ScrollChrome.settle(progress: nav.chromeProgress, offset: offset, height: height,
                                                    direction: tracker.direction)
                        if p != nav.chromeProgress {
                            withAnimation(.easeOut(duration: 0.18)) { nav.chromeProgress = p }
                        }
                    }
                }
                .onDisappear { nav.chromeProgress = 0; nav.tabBarCompact = false }
        } else {
            content
        }
    }
}

extension View {
    /// Apply to the ScrollView itself. `height`: the header's height.
    func hidesChromeOnScroll(_ enabled: Bool = true, height: CGFloat) -> some View {
        modifier(HideChromeOnScroll(enabled: enabled, height: height))
    }
}

/// Bottom padding for controls floating just above the tab bar (the Map /
/// Lottery Alerts pills): follows the bar down as it shrinks.
struct TabBarClearance: ViewModifier {
    @Environment(AppNav.self) private var nav
    func body(content: Content) -> some View {
        content.padding(.bottom, PillTabBar.clearance - (nav.tabBarCompact ? PillTabBar.compactDrop : 0))
    }
}

/// A screen's header that slides up under the status bar as the list
/// scrolls (`hidesChromeOnScroll`). Lay it over the list (ZStack, top) and
/// give the list a top content margin of `height`, so it moves without the
/// list moving. Reads the progress itself, so the screen around it doesn't
/// re-render every frame of a scroll.
struct CollapsingHeader<Content: View>: View {
    @Binding var height: CGFloat
    @ViewBuilder var content: Content
    @Environment(AppNav.self) private var nav

    var body: some View {
        let p = nav.chromeProgress
        // A ZStack, not a Group: a Group hands the overlay below to each
        // branch, and the strip flickered as one swapped for the other.
        ZStack(alignment: .top) {
            // All the way gone is out of the view tree, so VoiceOver and the
            // UI tests don't find it either (opacity and accessibilityHidden
            // still left it there for XCUITest).
            if p < 1 {
                content
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                    .offset(y: -p * height)
                    .transition(.identity)
            } else {
                Color.clear.frame(height: height).transition(.identity)
            }
        }
        .allowsHitTesting(p < 0.5)
            // The navy behind the clock stays put and the header slides
            // under it, as does the list. A background on a zero-height row
            // at the top reaches up into the status bar (NavyHeader's trick).
            .overlay(alignment: .top) {
                Color.clear.frame(height: 0).background(SE.canvas.ignoresSafeArea(edges: .top))
            }
    }
}

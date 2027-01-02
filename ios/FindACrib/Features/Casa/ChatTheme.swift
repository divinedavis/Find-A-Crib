import SwiftUI

/// PREVIEW, not a setting anyone can reach (owner, 2027-01-01: "show me
/// different variations of a modern chat theme with varying colors. Show 5
/// examples"). Five looks for the building chat, each a light and a dark
/// set, picked for a screenshot with `--chat-theme <id>`. With no pick the
/// room is drawn as it always was (`standard`).
///
/// What a look changes: the wallpaper behind the messages, both bubbles
/// (yours is a two-colour gradient), and one accent that Send, the pulled
/// line, the reply arrow, the quote and the initials all share. Every text
/// pair clears 4.5:1 (ChatThemeTests).
struct ChatTheme: Equatable, Identifiable {
    /// One colour in light mode and one in dark.
    struct Tone: Equatable {
        let light: UInt32, dark: UInt32
        init(_ light: UInt32, _ dark: UInt32) { self.light = light; self.dark = dark }
        var color: Color { Color(light: light, dark: dark) }
    }

    let id: String
    let name: String
    let room: Tone            // the wallpaper behind the messages
    let bar: Tone             // the strip under the title, and the reply bar
    let theirs: Tone          // a neighbor's bubble, and the message box
    let theirsText: Tone
    let mineTop: Tone         // your bubble, top to bottom
    let mineBottom: Tone
    let mineText: Tone
    let accent: Tone          // a fill: Send, the pulled line
    let onAccent: Tone        // what sits on that fill
    let accentInk: Tone       // text and icons in the accent
    let soft: Tone            // names and times
    let quote: Tone           // the faded bubble a reply answers, at `quoteOpacity`
    let quoteOpacity: Double

    var mine: LinearGradient {
        LinearGradient(colors: [mineTop.color, mineBottom.color], startPoint: .top, endPoint: .bottom)
    }
    var quoteFill: Color { quote.color.opacity(quoteOpacity) }

    /// The room as it has always been drawn: SE's canvas, surface and teal.
    static let standard = ChatTheme(
        id: "standard", name: "Today",
        room: .init(0xF2F2F7, 0x0B1012), bar: .init(0xFFFFFF, 0x182023),
        theirs: .init(0xFFFFFF, 0x182023), theirsText: .init(0x1A1A1A, 0xF2F4F5),
        mineTop: .init(0x2A7889, 0x2A7889), mineBottom: .init(0x2A7889, 0x2A7889), mineText: .init(0xFFFFFF, 0xFFFFFF),
        accent: .init(0x2A7889, 0x2A7889), onAccent: .init(0xFFFFFF, 0xFFFFFF), accentInk: .init(0x2A7889, 0x5FC4D8),
        soft: .init(0x595959, 0x9BA4A8), quote: .init(0xBDBDBD, 0x465055), quoteOpacity: 0.35)

    /// 1. The app's own teal, deepened into a gradient on a cool wallpaper.
    static let harbor = ChatTheme(
        id: "harbor", name: "Harbor",
        room: .init(0xEEF4F5, 0x0B1012), bar: .init(0xFFFFFF, 0x141C1F),
        theirs: .init(0xFFFFFF, 0x1B2529), theirsText: .init(0x1A1A1A, 0xF2F4F5),
        mineTop: .init(0x297B8D, 0x297B8D), mineBottom: .init(0x1F6070, 0x1F6070), mineText: .init(0xFFFFFF, 0xFFFFFF),
        accent: .init(0x2A7889, 0x2A7889), onAccent: .init(0xFFFFFF, 0xFFFFFF), accentInk: .init(0x24697A, 0x5FC4D8),
        soft: .init(0x595959, 0x9BA4A8), quote: .init(0x24697A, 0x5FC4D8), quoteOpacity: 0.14)

    /// 2. Coral running into rose on a warm cream wallpaper.
    static let sunset = ChatTheme(
        id: "sunset", name: "Sunset",
        room: .init(0xFFF5EE, 0x140D0C), bar: .init(0xFFFFFF, 0x1E1412),
        theirs: .init(0xFFFFFF, 0x2A1C1A), theirsText: .init(0x1A1A1A, 0xF7F1EF),
        mineTop: .init(0xCF4026, 0xCF4026), mineBottom: .init(0xB8265F, 0xB8265F), mineText: .init(0xFFFFFF, 0xFFFFFF),
        accent: .init(0xC93A3A, 0xC93A3A), onAccent: .init(0xFFFFFF, 0xFFFFFF), accentInk: .init(0xB5301F, 0xFF9B7F),
        soft: .init(0x5E5550, 0xB3A29D), quote: .init(0xB5301F, 0xFF9B7F), quoteOpacity: 0.14)

    /// 3. Violet into indigo on a pale lavender wallpaper.
    static let grape = ChatTheme(
        id: "grape", name: "Grape",
        room: .init(0xF5F1FF, 0x0F0B1A), bar: .init(0xFFFFFF, 0x171127),
        theirs: .init(0xFFFFFF, 0x221A36), theirsText: .init(0x1A1A1A, 0xF3F0FA),
        mineTop: .init(0x7A4BF0, 0x7A4BF0), mineBottom: .init(0x5630C9, 0x5630C9), mineText: .init(0xFFFFFF, 0xFFFFFF),
        accent: .init(0x6A3DE8, 0x6A3DE8), onAccent: .init(0xFFFFFF, 0xFFFFFF), accentInk: .init(0x5B2FD6, 0xB9A2FF),
        soft: .init(0x58546A, 0xA59FB8), quote: .init(0x5B2FD6, 0xB9A2FF), quoteOpacity: 0.14)

    /// 4. Emerald into pine on a soft mint wallpaper.
    static let forest = ChatTheme(
        id: "forest", name: "Forest",
        room: .init(0xEFF6F0, 0x0A120E), bar: .init(0xFFFFFF, 0x111B16),
        theirs: .init(0xFFFFFF, 0x18261F), theirsText: .init(0x1A1A1A, 0xF0F5F2),
        mineTop: .init(0x178055, 0x178055), mineBottom: .init(0x0D6150, 0x0D6150), mineText: .init(0xFFFFFF, 0xFFFFFF),
        accent: .init(0x14774F, 0x14774F), onAccent: .init(0xFFFFFF, 0xFFFFFF), accentInk: .init(0x126B47, 0x6FD6A3),
        soft: .init(0x535C56, 0x9CAAA2), quote: .init(0x126B47, 0x6FD6A3), quoteOpacity: 0.14)

    /// 5. No colour at all: black on white, and white on black at night.
    static let ink = ChatTheme(
        id: "ink", name: "Ink",
        room: .init(0xFFFFFF, 0x000000), bar: .init(0xFFFFFF, 0x000000),
        theirs: .init(0xF0F0F3, 0x1C1C1E), theirsText: .init(0x1A1A1A, 0xF5F5F7),
        mineTop: .init(0x2A2A2E, 0xFFFFFF), mineBottom: .init(0x111113, 0xE4E4E8), mineText: .init(0xFFFFFF, 0x111113),
        accent: .init(0x111113, 0xFFFFFF), onAccent: .init(0xFFFFFF, 0x111113), accentInk: .init(0x111113, 0xFFFFFF),
        soft: .init(0x595959, 0x9B9BA1), quote: .init(0x111113, 0xFFFFFF), quoteOpacity: 0.10)

    static let previews: [ChatTheme] = [harbor, sunset, grape, forest, ink]

    /// `--chat-theme <id>` picks a look for a screenshot; otherwise today's.
    static let current: ChatTheme = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--chat-theme"), args.indices.contains(i + 1) else { return standard }
        return previews.first { $0.id == args[i + 1] } ?? standard
    }()

    /// `--chat-draft <text>` starts the message box with words in it, so a
    /// screenshot shows Send without the keyboard covering the room.
    static let previewDraft: String = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--chat-draft"), args.indices.contains(i + 1) else { return "" }
        return args[i + 1]
    }()

    /// WCAG contrast between two colours, for the tests.
    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func luminance(_ h: UInt32) -> Double {
            let c = [16, 8, 0].map { Double((h >> UInt32($0)) & 0xFF) / 255 }
                .map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}

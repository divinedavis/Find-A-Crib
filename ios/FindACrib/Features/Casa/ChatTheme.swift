import SwiftUI

/// The building chat's colours, kept apart from the app's teal (SE).
///
/// The owner was shown five looks on 2027-01-01 (teal, coral, violet, green
/// and this one) and picked this: "I like ink". No colour at all: your
/// bubble is near-black on a white room, and white on black at night, and
/// the same ink is the accent that Send, the pulled line, the reply arrow,
/// the quote and the initials share. The green lock line keeps its green.
/// Every text pair clears 4.5:1 (ChatLayoutTests).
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

    /// Black on white, and white on black at night.
    static let ink = ChatTheme(
        id: "ink", name: "Ink",
        room: .init(0xFFFFFF, 0x000000), bar: .init(0xFFFFFF, 0x000000),
        theirs: .init(0xF0F0F3, 0x1C1C1E), theirsText: .init(0x1A1A1A, 0xF5F5F7),
        mineTop: .init(0x2A2A2E, 0xFFFFFF), mineBottom: .init(0x111113, 0xE4E4E8), mineText: .init(0xFFFFFF, 0x111113),
        accent: .init(0x111113, 0xFFFFFF), onAccent: .init(0xFFFFFF, 0x111113), accentInk: .init(0x111113, 0xFFFFFF),
        soft: .init(0x595959, 0x9B9BA1), quote: .init(0x111113, 0xFFFFFF), quoteOpacity: 0.10)

    static let current = ink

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

import CoreText
import SmewCore
import SwiftUI

/// Plumage, for SwiftUI: how our things look. Calm by default; color means
/// something. A state always has the same shape and color, a fill means "you", and
/// an agent's words are italic. src/Plumage.qml has the same rules for Qt.
struct Plumage {
    static let background = Color(night: 0x1c2026, day: 0xf7f6f2)
    static let foreground = Color(night: 0xf4e5d3, day: 0x272624)
    static let red = Color(night: 0xd6674f, day: 0xc93f26)
    static let yellow = Color(night: 0xd7a84d, day: 0x9c6500)
    static let green = Color(night: 0x88a870, day: 0x47792c)
    static let cyan = Color(night: 0x55aaa6, day: 0x007a76)
    static let blue = Color(night: 0x718fc6, day: 0x3462bc)
    static let magenta = Color(night: 0xb77d96, day: 0xb03a72)

    static let accent = cyan
    static let chip = background // text on a fill, so it reads
    static let soft = foreground.opacity(0.85)
    static let dim = Color(night: 0xa29a91, day: 0x6a6966)
    static let line = foreground.opacity(0.18)
    static let raised = Color(night: 0x2d3034, day: 0xe9e8e4)
    /// Only for show, so it's as bright by day as at night.
    static let rainbow = [0xd6674f, 0xd7a84d, 0x88a870, 0x55aaa6, 0x718fc6, 0xb77d96].map { Color(hex: $0) }

    static func icon(_ state: SmewCore.State) -> String {
        switch state {
        case .needs: "◆"
        case .trouble: "✕"
        case .moving: "◐"
        case .done: "●"
        default: "○"
        }
    }
    static func tone(_ state: SmewCore.State) -> Color {
        switch state {
        case .needs: magenta
        case .trouble: red
        case .moving: yellow
        case .done: green
        default: cyan
        }
    }
    static func loud(_ state: SmewCore.State) -> Bool { state == .needs || state == .trouble }

    // Rare, quiet, and only when nothing needs a person.
    static let sayings = [
        "These aren't the droids you're looking for.",
        "It is pitch black. You are likely to be eaten by a grue.",
        "None more black.",
        "Great A'Tuin swims on. Nothing else stirs.",
        "Quiet. Too quiet.",
        "The spice must flow. It isn't, just now.",
        "Nobody here but us chickens.",
        "In space, no one can hear you idle.",
    ]
    static func saying(_ now: Date) -> String { sayings[Int(now.timeIntervalSince1970 / 86400) % sayings.count] }
}

extension Color {
    /// The pond at night, and the duck by day.
    init(night: UInt32, day: UInt32) {
        #if os(macOS)
        self.init(nsColor: NSColor(name: nil) { NSColor(Color(hex: $0.bestMatch(from: [.aqua, .darkAqua]) == .aqua ? day : night)) })
        #else
        self.init(uiColor: UIColor { UIColor(Color(hex: $0.userInterfaceStyle == .light ? day : night)) })
        #endif
    }
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

/// The owner's font and its size, which everything is measured in.
struct Type: Equatable {
    var family: String
    var size: CGFloat

    static let preferred = "JetBrains Mono"
    static let families = (CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []).filter { !$0.hasPrefix(".") }.sorted()
    /// Bold says what a thing is, so a font without one isn't picked for the owner.
    static let fallback = CTFontCreateCopyWithSymbolicTraits(CTFontCreateWithName(preferred as CFString, 11, nil), 11, nil, .traitBold, .traitBold) != nil
        && families.contains(preferred) ? preferred : "Menlo"

    func font(_ scale: CGFloat = 1) -> Font { .custom(family, fixedSize: (size * scale).rounded()) }
    /// For Claude's words. Some fonts have no italic, and then it's slanted here:
    /// whose words they are must always show.
    var italic: Font {
        if let own = CTFontCreateCopyWithSymbolicTraits(measured, size, nil, .traitItalic, .traitItalic) { return Font(own) }
        var slant = CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0)
        return Font(CTFontCreateCopyWithAttributes(measured, size, &slant, nil))
    }
    /// The shapes differ in size between fonts, so they always come from one.
    var icons: Font { .custom("Menlo", fixedSize: size) }

    private var measured: CTFont { CTFontCreateWithName(family as CFString, size, nil) }
    var lineHeight: CGFloat {
        let font = measured
        return (CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)).rounded(.up)
    }
    func width(_ text: String) -> CGFloat {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): measured]))
        return CTLineGetTypographicBounds(line, nil, nil, nil).rounded(.up)
    }
    var characterWidth: CGFloat {
        let sample = "the quick brown fox jumps over the lazy dog "
        return width(sample + "x") / CGFloat(sample.count + 1)
    }
}

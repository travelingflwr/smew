import CoreText
import SmewCore
import SwiftUI

/// Plumage, for SwiftUI: how our things look. Calm by default; color means
/// something. A state always has the same shape and color, a fill means "you", and
/// an agent's words are italic. src/Plumage.qml has the same rules for Qt.
struct Plumage {
    static let background = Color(hex: 0x1c2026)
    static let foreground = Color(hex: 0xf4e5d3)
    static let red = Color(hex: 0xd6674f)
    static let yellow = Color(hex: 0xd7a84d)
    static let green = Color(hex: 0x88a870)
    static let cyan = Color(hex: 0x55aaa6)
    static let blue = Color(hex: 0x718fc6)
    static let magenta = Color(hex: 0xb77d96)

    static let accent = cyan
    static let chip = background // text on a fill, so it reads
    static let soft = foreground.opacity(0.85)
    static let dim = foreground.opacity(0.62)
    static let line = foreground.opacity(0.18)
    static let raised = Color(hex: 0x2d3034)
    static let rainbow = [red, yellow, green, cyan, blue, magenta]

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

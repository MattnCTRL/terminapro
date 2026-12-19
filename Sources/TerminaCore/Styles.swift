import CoreGraphics
import Foundation

public struct StyleColor: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    /// `hex` is 0xRRGGBB, in sRGB.
    public init(_ hex: Int) {
        red = Double((hex >> 16) & 0xFF) / 255
        green = Double((hex >> 8) & 0xFF) / 255
        blue = Double(hex & 0xFF) / 255
    }

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public func cgColor(_ alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    /// Relative luminance, as WCAG defines it.
    var luminance: Double {
        StyleColor.luminance(red, green, blue)
    }

    static func luminance(_ r: Double, _ g: Double, _ b: Double) -> Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    static func contrast(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }
}

/// A look TerminaPro draws itself: colours, and artwork for the window's background. It is
/// installed as a Terminal profile, which is the only way Terminal takes a background image.
public struct TerminalStyle: Identifiable, Equatable, Sendable {
    public enum Art: String, CaseIterable, Sendable {
        case brand, nublear, arcade, shield, strata, garden
        case stars, blueprint, circuit, contour, pulsar, synthwave, phosphor, julia, plain

        /// Drawn for one of the house's own names, and listed apart from the rest.
        public var isHouse: Bool { [.brand, .nublear, .arcade, .shield, .strata, .garden].contains(self) }
    }

    public var id: String
    public var name: String
    /// What the artwork is, in a few words.
    public var about: String
    public var art: Art
    public var background: StyleColor
    public var text: StyleColor
    public var bold: StyleColor
    /// The cursor, and the colour the style is known by.
    public var accent: StyleColor
    /// The artwork's second colour.
    public var second: StyleColor

    init(_ name: String, _ about: String, art: Art, background: Int, text: Int, bold: Int = 0xFFFFFF,
         accent: Int, second: Int) {
        id = TerminalStyle.id(for: name)
        self.name = name
        self.about = about
        self.art = art
        self.background = StyleColor(background)
        self.text = StyleColor(text)
        self.bold = StyleColor(bold)
        self.accent = StyleColor(accent)
        self.second = StyleColor(second)
    }

    /// What the style is called in Terminal's own list of profiles.
    public var profileName: String { art == .brand ? "TerminaPro" : "TerminaPro " + name }

    public static let builtIn: [TerminalStyle] = [
        TerminalStyle("TerminaPro", "violet and pink, with the mark", art: .brand,
                      background: 0x0E0F1A, text: 0xE6E6F5, accent: 0xED4A99, second: 0x7D5CFF),
        TerminalStyle("Nublear", "the N, in orbit", art: .nublear,
                      background: 0x040D1A, text: 0xDDEBFA, accent: 0x00D4FF, second: 0xA78BFA),
        TerminalStyle("Nublear Gaming", "an arcade in pixels", art: .arcade,
                      background: 0x0E0820, text: 0xECE6FB, accent: 0xA27BFF, second: 0xFBBF24),
        TerminalStyle("NubSec", "the shield, on a radar over a hex dump", art: .shield,
                      background: 0x020A06, text: 0xD2F7E3, accent: 0x00FF88, second: 0x00CC66),
        TerminalStyle("Stratum", "layers, pulled apart", art: .strata,
                      background: 0x121215, text: 0xEDEAE6, accent: 0xFB923C, second: 0xF97316),
        TerminalStyle("Tensor Garden", "a plant grown from a rule", art: .garden,
                      background: 0x020C18, text: 0xD9EEE6, accent: 0x3CB371, second: 0x3A6FA8),
        TerminalStyle("Midnight", "a star field, and one constellation", art: .stars,
                      background: 0x070D20, text: 0xD6E2FF, accent: 0x7FA8FF, second: 0x3B4CC0),
        TerminalStyle("Blueprint", "a drafting sheet", art: .blueprint,
                      background: 0x08213F, text: 0xDCEBFA, accent: 0x6CC8FF, second: 0x1F6FB8),
        TerminalStyle("Circuit", "board traces around a chip", art: .circuit,
                      background: 0x061C16, text: 0xD3EEDF, accent: 0x4FD6A0, second: 0xC79A4B),
        TerminalStyle("Contour", "a survey map of nowhere", art: .contour,
                      background: 0x1E1C10, text: 0xEEE9D3, accent: 0xD9C25A, second: 0x7E8B3A),
        TerminalStyle("Pulsar", "stacked radio pulses", art: .pulsar,
                      background: 0x0B0B0C, text: 0xE8E8EA, accent: 0xF2F2F2, second: 0x6A6A72),
        TerminalStyle("Synthwave", "a low sun over a neon grid", art: .synthwave,
                      background: 0x160A2A, text: 0xF3E1FA, accent: 0xFF5FC4, second: 0xFF9A3D),
        TerminalStyle("Phosphor", "an old green tube", art: .phosphor,
                      background: 0x03120A, text: 0xB4F7C3, bold: 0xE4FFEA, accent: 0x4DFF88, second: 0x1E8F4A),
        TerminalStyle("Julia", "a Julia set in embers", art: .julia,
                      background: 0x190D0A, text: 0xF8E2D6, accent: 0xFF8A4C, second: 0xB5264A),
        TerminalStyle("Ink", "plain black, no artwork", art: .plain,
                      background: 0x000000, text: 0xF2F2F2, accent: 0xFFFFFF, second: 0x000000),
    ]

    static func id(for name: String) -> String { name.lowercased().filter { $0 != " " } }

    public static func named(_ id: String) -> TerminalStyle? { builtIn.first { $0.id == id } }

    /// The sixteen colours programs draw with, black to white and then the bright ones.
    /// Every style has a dark background, so they share one palette that reads well on it.
    public static let palette: [(key: String, color: StyleColor)] = [
        ("ANSIBlackColor", StyleColor(0x4A5166)), ("ANSIRedColor", StyleColor(0xFF8791)),
        ("ANSIGreenColor", StyleColor(0x6FDC97)), ("ANSIYellowColor", StyleColor(0xE9CB6B)),
        ("ANSIBlueColor", StyleColor(0x86ADFF)), ("ANSIMagentaColor", StyleColor(0xD79BFF)),
        ("ANSICyanColor", StyleColor(0x66D9E8)), ("ANSIWhiteColor", StyleColor(0xD5DAE6)),
        ("ANSIBrightBlackColor", StyleColor(0xA3ABC1)), ("ANSIBrightRedColor", StyleColor(0xFF9AA3)),
        ("ANSIBrightGreenColor", StyleColor(0x93EDB4)), ("ANSIBrightYellowColor", StyleColor(0xF7DF95)),
        ("ANSIBrightBlueColor", StyleColor(0xA9C4FF)), ("ANSIBrightMagentaColor", StyleColor(0xE7BEFF)),
        ("ANSIBrightCyanColor", StyleColor(0x98ECF5)), ("ANSIBrightWhiteColor", StyleColor(0xFFFFFF)),
    ]
}

/// What a project's windows should look like: a built-in style, or one of the profiles in
/// Terminal's own settings. Saved as text, such as "style:midnight" or "profile:Ocean".
public enum StyleChoice: RawRepresentable, Codable, Hashable, Sendable {
    case builtIn(String)
    case profile(String)

    public init?(rawValue: String) {
        guard let colon = rawValue.firstIndex(of: ":") else { return nil }
        let value = String(rawValue[rawValue.index(after: colon)...])
        switch rawValue[..<colon] {
        case "style": self = .builtIn(value)
        case "profile": self = .profile(value)
        default: return nil
        }
    }

    public var rawValue: String {
        switch self {
        case .builtIn(let id): return "style:" + id
        case .profile(let name): return "profile:" + name
        }
    }

    /// The Terminal profile behind the choice. Nil for a built-in style that no longer exists.
    public var profileName: String? {
        switch self {
        case .builtIn(let id): return TerminalStyle.named(id)?.profileName
        case .profile(let name): return name
        }
    }

    /// Finds a style by the name a person would type. Built-in styles come first.
    public static func find(_ name: String, profiles: [String]) -> StyleChoice? {
        if let style = TerminalStyle.named(TerminalStyle.id(for: name)) { return .builtIn(style.id) }
        return profiles.first { $0.caseInsensitiveCompare(name) == .orderedSame }.map { .profile($0) }
    }
}

/// The look chosen for a project folder. The folder is remembered the way closed sessions
/// remember theirs, so the look follows a move or a rename.
public struct ProjectStyle: Codable, Equatable, Sendable {
    public var folder: FolderRef
    public var choice: StyleChoice

    public init(folder: FolderRef, choice: StyleChoice) {
        self.folder = folder
        self.choice = choice
    }
}

/// What was last done to a tab's look, so it is done once and can be undone.
public struct AppliedStyle: Codable, Equatable, Sendable {
    /// Terminal hands a closed tab's tty to the next one, so the window has to match too.
    public var windowID: Int
    public var choice: StyleChoice
    /// The profile the tab had before. Nil when that is not known.
    public var original: String?

    public init(windowID: Int, choice: StyleChoice, original: String? = nil) {
        self.windowID = windowID
        self.choice = choice
        self.original = original
    }
}

/// One change to a tab's look.
public enum Restyle: Equatable, Sendable {
    case profile(String)
    /// Whatever Terminal opens new windows with.
    case standard

    /// How to get a tab from what was applied before to what is wanted now. Nil when there
    /// is nothing to do: a tab that already got its style is left alone, so a look changed
    /// by hand in Terminal is not fought over.
    public static func from(_ applied: AppliedStyle?, to wanted: StyleChoice?) -> Restyle? {
        guard applied?.choice != wanted else { return nil }
        if let wanted { return wanted.profileName.map { .profile($0) } }
        return applied?.original.map { .profile($0) } ?? .standard
    }
}

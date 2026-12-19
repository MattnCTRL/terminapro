import AppKit
import Foundation

/// Turns a built-in style into a Terminal profile.
public enum StyleProfile {
    /// Raise this when the artwork or the colours change, so Macs that have the old ones
    /// installed take the new ones.
    public static let version = 2

    /// The parts of the person's own profile a style keeps: the type, and how the window behaves.
    static let kept: Set<String> = [
        "Font", "FontAntialias", "FontWidthSpacing", "FontHeightSpacing", "CursorType", "CursorBlink", "Bell", "VisualBell",
        "VisualBellOnlyWhenMuted", "useOptionAsMetaKey", "shellExitAction", "warnOnShellCloseAction", "noWarnProcesses",
        "ScrollbackLines", "ShouldLimitScrollback", "ShouldRestoreContent", "rowCount", "columnCount", "keyMapBoundKeys",
        "EscapeNonASCIICharacters", "TerminalType", "CharacterEncoding", "ShowActiveProcessInTitle", "ShowWindowSettingsNameInTitle",
        "ShowRepresentedURLInTitle", "ShowDimensionsInTitle", "ShowShellCommandInTitle", "ShowTTYNameInTitle", "ShowCommandKeyInTitle",
        "ShowActivityIndicatorInTab", "ShowActiveProcessInTabTitle", "ShowActiveProcessArgumentsInTitle", "ShowComponentsWhenTabHasCustomTitle",
    ]

    /// The profile Terminal opens new windows with, as Terminal saves it.
    public static func personal() -> [String: Any] {
        let app = "com.apple.Terminal" as CFString
        guard let name = CFPreferencesCopyAppValue("Default Window Settings" as CFString, app) as? String,
              let all = CFPreferencesCopyAppValue("Window Settings" as CFString, app) as? [String: Any] else { return [:] }
        return all[name] as? [String: Any] ?? [:]
    }

    /// Changes when a style has to be installed again: new artwork, or a new font.
    public static func stamp(base: [String: Any]) -> String {
        "\(version)-\(fingerprint(base["Font"] as? Data ?? Data()))"
    }

    /// FNV-1a, which is the same from one run to the next.
    static func fingerprint(_ data: Data) -> String {
        String(data.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }, radix: 16)
    }

    static func settings(for style: TerminalStyle, image: URL?, base: [String: Any]) throws -> [String: Any] {
        func archived(_ object: Any) throws -> Data {
            try NSKeyedArchiver.archivedData(withRootObject: object, requiringSecureCoding: false)
        }
        func color(_ c: StyleColor, _ alpha: CGFloat = 1) throws -> Data {
            try archived(NSColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: alpha))
        }
        var out = base.filter { kept.contains($0.key) }
        out["name"] = style.profileName
        out["type"] = "Window Settings"
        out["ProfileCurrentVersion"] = 2.09
        out["BackgroundColor"] = try color(style.background)
        out["TextColor"] = try color(style.text)
        out["TextBoldColor"] = try color(style.bold)
        out["CursorColor"] = try color(style.accent)
        out["SelectionColor"] = try color(StyleColor(red: style.background.red * 0.55 + style.accent.red * 0.45,
                                                     green: style.background.green * 0.55 + style.accent.green * 0.45,
                                                     blue: style.background.blue * 0.55 + style.accent.blue * 0.45))
        for (key, value) in TerminalStyle.palette { out[key] = try color(value) }
        if let image {
            // Terminal keeps the image as a bookmark inside an archive, and calls the file
            // corrupt if the bookmark is not wrapped that way.
            out["BackgroundImageBookmark"] = try archived(NSMutableData(data: image.bookmarkData()))
        }
        return out
    }

    /// Draws the style and adds it to Terminal's settings. The image stays in `folder`,
    /// because Terminal reads it from there.
    public static func install(_ style: TerminalStyle, in folder: URL, base: [String: Any]) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var image: URL?
        if style.art != .plain {
            // Terminal remembers an image by its path and would go on showing the old one, so
            // a changed image needs a name of its own.
            let draft = folder.appendingPathComponent(style.id + ".png")
            try StyleArt.write(style, to: draft)
            let file = folder.appendingPathComponent("\(style.id)-\(fingerprint(try Data(contentsOf: draft))).png")
            for old in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            where old.lastPathComponent.hasPrefix(style.id + "-") && old.pathExtension == "png" {
                try FileManager.default.removeItem(at: old)
            }
            try FileManager.default.moveItem(at: draft, to: file)
            image = file
        }
        let file = folder.appendingPathComponent(style.profileName + ".terminal")
        let data = try PropertyListSerialization.data(fromPropertyList: settings(for: style, image: image, base: base),
                                                      format: .xml, options: 0)
        try data.write(to: file, options: .atomic)
        try TerminalBridge.importProfile(file, name: style.profileName)
    }
}

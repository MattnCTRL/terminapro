import AppKit
import SwiftUI
import TerminaCore

extension StyleColor {
    var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
}

/// A style in miniature: its background, lit from the corner by its second colour, with a
/// prompt in its accent. Drawn as an image because menus show nothing else.
enum StyleSwatch {
    private static var made: [String: NSImage] = [:]

    static func image(_ style: TerminalStyle, size: NSSize = NSSize(width: 24, height: 16)) -> NSImage {
        let key = "\(style.id)-\(size.width)"
        if let image = made[key] { return image }
        let image = NSImage(size: size, flipped: false) { rect in
            let shape = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 3.5, yRadius: 3.5)
            let lit = style.background.nsColor.blended(withFraction: 0.55, of: style.second.nsColor) ?? style.background.nsColor
            NSGradient(starting: style.background.nsColor, ending: lit)?.draw(in: shape, angle: -40)
            NSColor.white.withAlphaComponent(0.28).setStroke()
            shape.lineWidth = 1
            shape.stroke()
            let h = rect.height, w = rect.width
            let prompt = NSBezierPath()
            prompt.move(to: NSPoint(x: w * 0.24, y: h * 0.70))
            prompt.line(to: NSPoint(x: w * 0.43, y: h * 0.48))
            prompt.line(to: NSPoint(x: w * 0.24, y: h * 0.26))
            prompt.move(to: NSPoint(x: w * 0.52, y: h * 0.26))
            prompt.line(to: NSPoint(x: w * 0.76, y: h * 0.26))
            prompt.lineWidth = max(1.3, h * 0.11)
            prompt.lineCapStyle = .round
            style.accent.nsColor.setStroke()
            prompt.stroke()
            return true
        }
        made[key] = image
        return image
    }
}

/// The styles as options for a picker. The tags are optional choices; nil is no style.
struct StyleOptions: View {
    @ObservedObject var store: Store

    var body: some View {
        Text("Terminal default").tag(StyleChoice?.none)
        Section("Nublear") { options(TerminalStyle.builtIn.filter(\.art.isHouse)) }
        Section("Artwork") { options(TerminalStyle.builtIn.filter { !$0.art.isHouse }) }
        if !store.terminalProfiles.isEmpty {
            Section("Your Terminal profiles") {
                ForEach(store.terminalProfiles, id: \.self) { Text($0).tag(StyleChoice?.some(.profile($0))) }
            }
        }
    }

    private func options(_ styles: [TerminalStyle]) -> some View {
        ForEach(styles) { style in
            Label { Text(style.name) } icon: { Image(nsImage: StyleSwatch.image(style)) }
                .labelStyle(.titleAndIcon)
                .tag(StyleChoice?.some(.builtIn(style.id)))
        }
    }
}

/// The contents of a menu that sets the look of a project.
struct StyleChoices: View {
    let folder: String
    @ObservedObject var store: Store

    var body: some View {
        Picker("Window Style", selection: Binding(get: { store.style(for: folder) },
                                                  set: { store.setStyle($0, for: folder) })) {
            StyleOptions(store: store)
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }
}

/// Sits beside a project's name: its style in miniature, or a faint palette when it has none.
struct StyleButton: View {
    let folder: String
    let project: String
    @ObservedObject var store: Store

    var body: some View {
        Menu { StyleChoices(folder: folder, store: store) } label: { icon }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Window style for \(project)")
    }

    @ViewBuilder private var icon: some View {
        switch store.style(for: folder) {
        case .builtIn(let id):
            if let style = TerminalStyle.named(id) {
                Image(nsImage: StyleSwatch.image(style, size: NSSize(width: 18, height: 12)))
            } else {
                palette(0.35)
            }
        case .profile:
            palette(0.85)
        case nil:
            palette(0.35)
        }
    }

    private func palette(_ opacity: Double) -> some View {
        Image(systemName: "paintpalette")
            .font(.system(size: 9.5))
            .foregroundStyle(.white.opacity(opacity))
            .frame(width: 18, height: 12)
            .contentShape(Rectangle())
    }
}

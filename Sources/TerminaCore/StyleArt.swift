import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Draws the artwork behind a built-in style. Terminal stretches a background image to fit
/// its window, so the sheet has the shape of a window on the shared spot.
public enum StyleArt {
    public static let sheet = CGSize(width: 750, height: 1300)

    /// No pixel may be brighter than this, whatever was drawn there. It is what keeps text
    /// readable on top: 7 to 1 for ordinary text, 4.5 to 1 for the palette's colours.
    static let brightest = 0.040

    public static func image(for style: TerminalStyle, scale: CGFloat = 2) -> CGImage? {
        let width = Int(sheet.width * scale), height = Int(sheet.height * scale)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.setFillColor(style.background.cgColor())
        ctx.fill(CGRect(origin: .zero, size: sheet))
        var pen = Pen(ctx: ctx, style: style, random: Random(seed: 0x5EED))
        pen.draw()
        dim(ctx)
        return ctx.makeImage()
    }

    public static func write(_ style: TerminalStyle, to url: URL) throws {
        guard let image = image(for: style),
              let out = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(out, image, nil)
        guard CGImageDestinationFinalize(out) else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Brings every pixel that is too bright down to the limit, keeping its hue.
    private static func dim(_ ctx: CGContext) {
        guard let data = ctx.data else { return }
        let bytes = data.bindMemory(to: UInt8.self, capacity: ctx.bytesPerRow * ctx.height)
        let linear = (0...255).map { StyleColor.luminance(Double($0) / 255, Double($0) / 255, Double($0) / 255) }
        for i in stride(from: 0, to: ctx.bytesPerRow * ctx.height, by: 4) {
            let light = 0.2126 * linear[Int(bytes[i])] + 0.7152 * linear[Int(bytes[i + 1])] + 0.0722 * linear[Int(bytes[i + 2])]
            guard light > brightest else { continue }
            let keep = pow(brightest / light, 1 / 2.2)
            for c in 0..<3 { bytes[i + c] = UInt8(Double(bytes[i + c]) * keep) }
        }
    }
}

/// The same numbers every time, so a style looks the same on every Mac.
struct Random {
    var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }

    mutating func next(_ range: ClosedRange<Double>) -> Double {
        range.lowerBound + next() * (range.upperBound - range.lowerBound)
    }

    mutating func below(_ n: Int) -> Int { min(n - 1, Int(next() * Double(n))) }
}

/// The origin is the bottom-left corner. Artwork gathers towards the bottom right, away
/// from where lines of text begin.
private struct Pen {
    let ctx: CGContext
    let style: TerminalStyle
    var random: Random
    let w = StyleArt.sheet.width, h = StyleArt.sheet.height

    mutating func draw() {
        switch style.art {
        case .brand: brand()
        case .nublear: nublear()
        case .arcade: arcade()
        case .shield: shield()
        case .strata: strata()
        case .garden: garden()
        case .stars: stars()
        case .blueprint: blueprint()
        case .circuit: circuit()
        case .contour: contour()
        case .pulsar: pulsar()
        case .synthwave: synthwave()
        case .phosphor: phosphor()
        case .julia: julia()
        case .plain: return
        }
    }

    // MARK: Shared strokes

    func glow(_ x: CGFloat, _ y: CGFloat, radius: CGFloat, _ color: StyleColor, _ alpha: Double) {
        guard let gradient = CGGradient(colorsSpace: nil, colors: [color.cgColor(alpha), color.cgColor(alpha * 0.35), color.cgColor(0)] as CFArray,
                                        locations: [0, 0.45, 1]) else { return }
        ctx.drawRadialGradient(gradient, startCenter: CGPoint(x: x, y: y), startRadius: 0,
                               endCenter: CGPoint(x: x, y: y), endRadius: radius, options: [])
    }

    func line(_ points: [CGPoint], _ color: StyleColor, _ alpha: Double, width: CGFloat = 0.75) {
        guard let first = points.first else { return }
        ctx.setStrokeColor(color.cgColor(alpha))
        ctx.setLineWidth(width)
        ctx.move(to: first)
        for p in points.dropFirst() { ctx.addLine(to: p) }
        ctx.strokePath()
    }

    func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: StyleColor, _ alpha: Double) {
        ctx.setFillColor(color.cgColor(alpha))
        ctx.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }

    func ring(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: StyleColor, _ alpha: Double, width: CGFloat = 0.75) {
        ctx.setStrokeColor(color.cgColor(alpha))
        ctx.setLineWidth(width)
        ctx.strokeEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }

    func text(_ s: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat, _ color: StyleColor, _ alpha: Double) {
        let font = CTFontCreateWithName("Menlo" as CFString, size, nil)
        let string = NSAttributedString(string: s, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor(alpha),
        ])
        ctx.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(CTLineCreateWithAttributedString(string), ctx)
    }

    /// The prompt mark, `size` points tall, its bottom-left corner at (x, y).
    func mark(_ x: CGFloat, _ y: CGFloat, size: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let t = size * 0.24, reach = size * 0.46
        path.addLines(between: [
            CGPoint(x: x, y: y + size), CGPoint(x: x + t, y: y + size), CGPoint(x: x + t + reach, y: y + size / 2),
            CGPoint(x: x + t, y: y), CGPoint(x: x, y: y), CGPoint(x: x + reach, y: y + size / 2),
        ])
        path.closeSubpath()
        path.addRect(CGRect(x: x + size * 0.88, y: y, width: size * 0.72, height: size * 0.15))
        return path
    }

    /// The small signature in the corner.
    func sign(_ alpha: Double = 0.30) {
        ctx.setFillColor(style.accent.cgColor(alpha))
        ctx.addPath(mark(w - 58, 22, size: 20))
        ctx.fillPath()
    }

    // MARK: Artwork

    mutating func brand() {
        glow(0, h, radius: 900, style.second, 0.34)
        glow(w, 0, radius: 900, style.accent, 0.30)
        let step: CGFloat = 25
        for x in stride(from: step / 2, to: w, by: step) {
            for y in stride(from: step / 2, to: h, by: step) {
                let near = max(0, 1 - hypot(w - x, y) / 900)
                dot(x, y, 0.9, StyleColor(0xFFFFFF), 0.04 + 0.16 * near)
            }
        }
        let shape = mark(w - 372, 70, size: 210)
        ctx.saveGState()
        ctx.addPath(shape)
        ctx.clip()
        if let fill = CGGradient(colorsSpace: nil, colors: [style.second.cgColor(0.15), style.accent.cgColor(0.13)] as CFArray,
                                 locations: [0, 1]) {
            ctx.drawLinearGradient(fill, start: CGPoint(x: w - 372, y: 280), end: CGPoint(x: w - 36, y: 70), options: [])
        }
        ctx.restoreGState()
        ctx.addPath(shape)
        ctx.setStrokeColor(StyleColor(0xFFFFFF).cgColor(0.10))
        ctx.setLineWidth(1)
        ctx.strokePath()
    }

    mutating func nublear() {
        glow(w * 0.72, h * 0.16, radius: 820, StyleColor(0x17407A), 0.62)
        glow(0, h, radius: 760, style.second, 0.16)
        let centre = CGPoint(x: w - 215, y: 235)
        // Electrons on their orbits, and the orbits beyond them.
        for (i, reach) in [CGFloat(205), 262, 330, 412, 510, 630].enumerated() {
            for turn in 0..<(i < 1 ? 3 : 1) {
                let angle = CGFloat(turn) * .pi / 3 + CGFloat(i) * 0.5
                ctx.saveGState()
                ctx.translateBy(x: centre.x, y: centre.y)
                ctx.rotate(by: angle)
                ctx.setStrokeColor((turn == 1 ? style.second : style.accent).cgColor(i < 1 ? 0.30 : 0.15 - 0.018 * Double(i)))
                ctx.setLineWidth(1)
                ctx.strokeEllipse(in: CGRect(x: -reach, y: -reach * 0.36, width: reach * 2, height: reach * 0.72))
                let along = CGFloat(random.next(0...6.28))
                let p = CGPoint(x: reach * cos(along), y: reach * 0.36 * sin(along))
                glow(p.x, p.y, radius: 15, style.accent, 0.5)
                dot(p.x, p.y, 2.6, StyleColor(0xFFFFFF), 0.8)
                ctx.restoreGState()
            }
        }
        // The lettermark: two bars and a diagonal, on the logo's 256-unit square.
        let size: CGFloat = 150, unit = size / 256
        let x = centre.x - size / 2, y = centre.y - size / 2
        let letter = CGMutablePath()
        letter.addRect(CGRect(x: x, y: y, width: 60 * unit, height: size))
        letter.addRect(CGRect(x: x + 196 * unit, y: y, width: 60 * unit, height: size))
        letter.addLines(between: [CGPoint(x: x + 60 * unit, y: y + size), CGPoint(x: x + 120 * unit, y: y + size),
                                  CGPoint(x: x + 196 * unit, y: y), CGPoint(x: x + 136 * unit, y: y)])
        letter.closeSubpath()
        ctx.saveGState()
        ctx.addPath(letter)
        ctx.clip()
        if let fill = CGGradient(colorsSpace: nil, colors: [StyleColor(0x009DFF).cgColor(0.62), style.second.cgColor(0.42)] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(fill, start: CGPoint(x: x, y: y + size), end: CGPoint(x: x + size, y: y), options: [])
        }
        ctx.restoreGState()
    }

    /// Draws a sprite given as rows of text: "#" takes the first colour, "o" the second.
    func sprite(_ rows: [String], _ x: CGFloat, _ y: CGFloat, pixel: CGFloat, _ alpha: Double,
                first: StyleColor? = nil, other: StyleColor? = nil) {
        for (r, row) in rows.enumerated() {
            for (c, mark) in row.enumerated() where mark != "." {
                ctx.setFillColor((mark == "o" ? other ?? style.second : first ?? style.accent).cgColor(alpha))
                ctx.fill(CGRect(x: x + CGFloat(c) * pixel, y: y + CGFloat(rows.count - 1 - r) * pixel, width: pixel - 0.7, height: pixel - 0.7))
            }
        }
    }

    mutating func arcade() {
        glow(w, 0, radius: 900, style.accent, 0.26)
        glow(0, h, radius: 620, style.accent, 0.14)
        let crab = ["..#.....#..", "...#...#...", "..#######..", ".##.###.##.", "###########", "#.#######.#", "#.#.....#.#", "...##.##..."]
        let squid = ["...##...", "..####..", ".######.", "##.##.##", "########", "..#..#..", ".#.##.#.", "#.#..#.#"]
        let octopus = ["....####....", ".##########.", "############", "###..##..###", "############", "...##..##...", "..##.##.##..", "##........##"]
        let ship = [".......#.......", "......###......", "......###......", ".#############.", "###############", "###############"]
        let pad = ["...######........######...", "..########oooooo########..", ".##########....##########.", ".###.####........####o###.",
                   "###...###..o..o..###o#o###", "####.####........####o####", "##########################", "##########################",
                   "########..........########", "#######............#######", "######..............######", ".####................####."]
        let cyan = StyleColor(0x38E1FF), red = StyleColor(0xF87171)
        for (row, (kind, color, wide)) in [(squid, red, CGFloat(8)), (crab, style.accent, 11), (crab, style.accent, 11),
                                           (octopus, cyan, 12), (octopus, cyan, 12)].enumerated() {
            for column in 0..<7 {
                // A few have already been hit.
                guard random.next() > 0.14 else { continue }
                sprite(kind, 318 + CGFloat(column) * 60 + (12 - wide) * 1.5, 690 - CGFloat(row) * 48, pixel: 3, 0.24, first: color)
            }
        }
        for x in [CGFloat(372), 540, 655] { sprite(["#", "#", "#", "#"], x, 400 + CGFloat(random.next(-50...30)), pixel: 3, 0.5, first: style.second) }
        sprite(ship, 518, 352, pixel: 3, 0.42, first: StyleColor(0x6BFF9E))
        line([CGPoint(x: 300, y: 338), CGPoint(x: w - 24, y: 338)], StyleColor(0x6BFF9E), 0.26, width: 2)
        sprite(pad, w - 376, 112, pixel: 13, 0.19)
        text("1UP 004200   HI 133700", 430, 752, size: 12, style.second, 0.42)
        text("INSERT COIN", w - 254, 74, size: 13, style.second, 0.5)
        ctx.setFillColor(StyleColor(0x000000).cgColor(0.16))
        for y in stride(from: CGFloat(0), to: h, by: 4) { ctx.fill(CGRect(x: 0, y: y, width: w, height: 1.2)) }
    }

    mutating func shield() {
        let centre = CGPoint(x: w - 235, y: 260)
        glow(centre.x, centre.y, radius: 760, style.second, 0.20)
        // A hex dump, all of it real: the line of text down the right says the same thing.
        let words = Array("NUBSEC // TRUST NOTHING. VERIFY EVERYTHING. ".utf8)
        for row in 0..<74 {
            let start = row * 16
            let bytes = (0..<16).map { words[(start + $0) % words.count] }
            let hex = bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
            let plain = String(decoding: bytes, as: UTF8.self)
            // Strongest beside the radar, and gone further up, where it would be under text.
            let y = h - 26 - CGFloat(row) * 17.5
            let near = max(0, 1 - abs(y - centre.y) / 640)
            text(String(format: "%08x  ", start) + hex + "  |" + plain + "|", 34, y, size: 13, style.accent, 0.06 * near)
        }
        for i in 1...6 { ring(centre.x, centre.y, CGFloat(i) * 58, style.accent, 0.26 - 0.026 * Double(i), width: 1) }
        for i in 0..<12 {
            let a = CGFloat(i) * .pi / 6
            line([CGPoint(x: centre.x + 116 * cos(a), y: centre.y + 116 * sin(a)), CGPoint(x: centre.x + 348 * cos(a), y: centre.y + 348 * sin(a))],
                 style.accent, 0.085)
        }
        // The sweep, fading behind its leading edge.
        for i in 0..<60 {
            let a = 2.2 + CGFloat(i) * 0.016
            ctx.move(to: centre)
            ctx.addArc(center: centre, radius: 348, startAngle: a, endAngle: a + 0.018, clockwise: false)
            ctx.closePath()
            ctx.setFillColor(style.accent.cgColor(0.11 * (1 - Double(i) / 60)))
            ctx.fillPath()
        }
        for (a, r) in [(CGFloat(2.45), CGFloat(262)), (0.62, 205), (4.0, 300), (5.3, 238)] {
            let p = CGPoint(x: centre.x + r * cos(a), y: centre.y + r * sin(a))
            glow(p.x, p.y, radius: 14, style.accent, 0.5)
            dot(p.x, p.y, 2.6, style.accent, 0.8)
        }
        // The shield, on the logo's 32-unit square.
        let unit: CGFloat = 8.6
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: centre.x + (x - 16) * unit, y: centre.y - (y - 15.75) * unit) }
        let outline = CGMutablePath()
        outline.move(to: at(16, 4.5))
        outline.addLine(to: at(24.5, 8))
        outline.addLine(to: at(24.5, 16.5))
        outline.addCurve(to: at(16, 27), control1: at(24.5, 21), control2: at(20.5, 24.8))
        outline.addCurve(to: at(7.5, 16.5), control1: at(11.5, 24.8), control2: at(7.5, 21))
        outline.addLine(to: at(7.5, 8))
        outline.closeSubpath()
        ctx.addPath(outline)
        ctx.setFillColor(StyleColor(0x05180E).cgColor(0.94))
        ctx.fillPath()
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        ctx.addPath(outline)
        ctx.setStrokeColor(style.accent.cgColor(0.20))
        ctx.setLineWidth(1.4 * unit)
        ctx.strokePath()
        line([at(12, 16), at(15, 19.5), at(20.5, 13)], style.accent, 0.24, width: 2 * unit)
    }

    mutating func strata() {
        glow(w * 0.8, h * 0.1, radius: 860, style.second, 0.18)
        let cx = w - 250, half: CGFloat = 205, rise: CGFloat = 102
        // Sheets in isometric view, the lowest first. Each covers the ones below it.
        for layer in 0..<9 {
            let y = 130 + CGFloat(layer) * 62
            let strength = 1 - Double(layer) * 0.07
            let sheet = CGMutablePath()
            sheet.addLines(between: [CGPoint(x: cx - half, y: y), CGPoint(x: cx, y: y + rise), CGPoint(x: cx + half, y: y), CGPoint(x: cx, y: y - rise)])
            sheet.closeSubpath()
            ctx.addPath(sheet)
            ctx.setFillColor(StyleColor(0x17161A).cgColor(0.80))
            ctx.fillPath()
            ctx.saveGState()
            ctx.addPath(sheet)
            ctx.clip()
            if let fill = CGGradient(colorsSpace: nil, colors: [style.second.cgColor(0.24 * strength), style.second.cgColor(0.03)] as CFArray, locations: [0, 1]) {
                ctx.drawLinearGradient(fill, start: CGPoint(x: cx + half, y: y - rise), end: CGPoint(x: cx - half, y: y + rise), options: [])
            }
            // What is on the layer: a grid, a block, lines of text, contours.
            func on(_ u: CGFloat, _ v: CGFloat) -> CGPoint { CGPoint(x: cx + (u - v) * half, y: y - rise + (u + v) * rise) }
            switch layer % 4 {
            case 0:
                for i in 1..<10 {
                    let t = CGFloat(i) / 10
                    line([on(t, 0), on(t, 1)], style.accent, 0.15 * strength)
                    line([on(0, t), on(1, t)], style.accent, 0.15 * strength)
                }
            case 1:
                for (u, v, size) in [(CGFloat(0.14), CGFloat(0.16), CGFloat(0.34)), (0.56, 0.5, 0.28)] {
                    line([on(u, v), on(u + size, v), on(u + size, v + size), on(u, v + size), on(u, v)], style.accent, 0.34 * strength, width: 1.1)
                }
            case 2:
                for i in 0..<8 {
                    let t = 0.15 + CGFloat(i) * 0.1
                    line([on(t, 0.14), on(t, 0.14 + CGFloat(random.next(0.3...0.72)))], style.accent, 0.28 * strength, width: 2)
                }
            default:
                for i in 1...4 {
                    let size = CGFloat(i) * 0.1
                    line((0...40).map { on(0.5 + size * cos(CGFloat($0) * .pi / 20), 0.5 + size * sin(CGFloat($0) * .pi / 20)) }, style.accent, 0.22 * strength)
                }
            }
            ctx.restoreGState()
            ctx.addPath(sheet)
            ctx.setStrokeColor(style.accent.cgColor(0.36 * strength))
            ctx.setLineWidth(1)
            ctx.strokePath()
        }
        ctx.saveGState()
        ctx.setLineDash(phase: 0, lengths: [3, 5])
        for x in [cx - half, cx + half] { line([CGPoint(x: x, y: 130), CGPoint(x: x, y: 130 + 8 * 62)], style.accent, 0.24) }
        ctx.restoreGState()
    }

    mutating func garden() {
        glow(w * 0.75, h * 0.08, radius: 860, style.second, 0.30)
        glow(w * 0.8, h * 0.35, radius: 620, style.accent, 0.13)
        // The lattice the plant grows through.
        for x in stride(from: CGFloat(30), to: w, by: 30) {
            for y in stride(from: CGFloat(30), to: h, by: 30) {
                dot(x, y, 0.9, style.accent, 0.05 + 0.15 * max(0, 1 - hypot(w * 0.75 - x, y - 260) / 700))
            }
        }
        /// An L-system: rewrite the rule a few times, then walk the result like a turtle.
        func grow(_ rule: String, rounds: Int, at root: CGPoint, step: CGFloat, turn: CGFloat, lean: CGFloat, alpha: Double, random: inout Random) {
            var plan = "X"
            for _ in 0..<rounds { plan = plan.map { $0 == "X" ? rule : $0 == "F" ? "FF" : String($0) }.joined() }
            var at = root, heading = CGFloat.pi / 2 + lean, depth = 0
            var saved: [(CGPoint, CGFloat)] = []
            for mark in plan {
                switch mark {
                case "F":
                    let next = CGPoint(x: at.x + step * cos(heading), y: at.y + step * sin(heading))
                    let t = min(1, Double(next.y - root.y) / 620)
                    let mix = StyleColor(red: style.second.red * (1 - t) + style.accent.red * t, green: style.second.green * (1 - t) + style.accent.green * t,
                                         blue: style.second.blue * (1 - t) + style.accent.blue * t)
                    line([at, next], mix, alpha, width: max(0.8, 3.2 - CGFloat(depth) * 0.6))
                    at = next
                case "+": heading -= turn * CGFloat(random.next(0.8...1.2))
                case "-": heading += turn * CGFloat(random.next(0.8...1.2))
                case "[":
                    saved.append((at, heading))
                    depth += 1
                case "]":
                    if random.next() < 0.20 {
                        ring(at.x, at.y, 3.4, style.accent, alpha * 1.1, width: 1.2)
                        dot(at.x, at.y, 1.4, style.accent, alpha * 1.3)
                    }
                    (at, heading) = saved.removeLast()
                    depth -= 1
                default: break
                }
            }
        }
        var dice = random
        grow("F+[[X]-X]-F[-FX]+X", rounds: 5, at: CGPoint(x: w - 225, y: 0), step: 8.4, turn: 0.40, lean: 0.10, alpha: 0.34, random: &dice)
        grow("F[+X]F[-X]+X", rounds: 5, at: CGPoint(x: w - 420, y: 0), step: 5.2, turn: 0.38, lean: 0.06, alpha: 0.22, random: &dice)
        grow("F[+X][-X]FX", rounds: 5, at: CGPoint(x: w - 62, y: 0), step: 5.6, turn: 0.45, lean: -0.03, alpha: 0.24, random: &dice)
    }

    mutating func stars() {
        glow(w * 0.85, h * 0.12, radius: 760, style.second, 0.42)
        glow(w * 0.1, h * 0.95, radius: 620, style.second, 0.22)
        for _ in 0..<520 {
            let x = random.next(0...Double(w)), y = random.next(0...Double(h))
            let bright = pow(random.next(), 4)
            dot(x, y, 0.35 + 1.1 * bright, StyleColor(0xDCE6FF), 0.12 + 0.5 * bright)
        }
        // One constellation, in the shape of the mark.
        let chevron = [(470, 330), (534, 262), (598, 205), (540, 138), (478, 84)].map { CGPoint(x: $0.0, y: $0.1) }
        let bar = [(628, 82), (676, 90), (722, 80)].map { CGPoint(x: $0.0, y: $0.1) }
        for shape in [chevron, bar] {
            line(shape, style.accent, 0.30, width: 0.8)
            for p in shape {
                glow(p.x, p.y, radius: 13, style.accent, 0.40)
                dot(p.x, p.y, 2.1, StyleColor(0xFFFFFF), 0.75)
            }
        }
    }

    mutating func blueprint() {
        glow(w, 0, radius: 1000, style.second, 0.22)
        for (step, alpha) in [(CGFloat(15), 0.055), (CGFloat(75), 0.12)] {
            for x in stride(from: CGFloat(0), through: w, by: step) { line([CGPoint(x: x, y: 0), CGPoint(x: x, y: h)], style.accent, alpha, width: 0.5) }
            for y in stride(from: CGFloat(0), through: h, by: step) { line([CGPoint(x: 0, y: y), CGPoint(x: w, y: y)], style.accent, alpha, width: 0.5) }
        }
        // The mark as a working drawing, with centre lines and dimensions.
        let x: CGFloat = 405, y: CGFloat = 150, size: CGFloat = 180
        ctx.addPath(mark(x, y, size: size))
        ctx.setStrokeColor(style.accent.cgColor(0.8))
        ctx.setLineWidth(1.8)
        ctx.strokePath()
        ctx.saveGState()
        ctx.setLineDash(phase: 0, lengths: [14, 4, 3, 4])
        line([CGPoint(x: x - 30, y: y + size / 2), CGPoint(x: x + 310, y: y + size / 2)], style.accent, 0.28, width: 0.6)
        line([CGPoint(x: x + size * 0.46, y: y - 24), CGPoint(x: x + size * 0.46, y: y + size + 34)], style.accent, 0.28, width: 0.6)
        ctx.restoreGState()
        ring(x + size * 0.46, y + size / 2, 62, style.accent, 0.38)
        ring(x + size * 0.46, y + size / 2, 118, style.accent, 0.30)
        let end = x + size * 1.6, below = y - 34
        line([CGPoint(x: x, y: y - 8), CGPoint(x: x, y: below - 6)], style.accent, 0.3, width: 0.6)
        line([CGPoint(x: end, y: y - 8), CGPoint(x: end, y: below - 6)], style.accent, 0.3, width: 0.6)
        line([CGPoint(x: x, y: below), CGPoint(x: end, y: below)], style.accent, 0.3, width: 0.6)
        for (tip, way) in [(x, CGFloat(1)), (end, CGFloat(-1))] {
            line([CGPoint(x: tip + 7 * way, y: below + 3), CGPoint(x: tip, y: below), CGPoint(x: tip + 7 * way, y: below - 3)], style.accent, 0.4, width: 0.8)
        }
        text("80 COL", (x + end) / 2 - 17, below + 5, size: 9, style.accent, 0.5)
        // Title block.
        let block = CGRect(x: w - 222, y: 18, width: 204, height: 54)
        ctx.setStrokeColor(style.accent.cgColor(0.34))
        ctx.setLineWidth(0.8)
        ctx.stroke(block)
        line([CGPoint(x: block.minX, y: block.midY), CGPoint(x: block.maxX, y: block.midY)], style.accent, 0.34)
        line([CGPoint(x: block.minX + 102, y: block.minY), CGPoint(x: block.minX + 102, y: block.midY)], style.accent, 0.34)
        text("TERMINAPRO", block.minX + 8, block.midY + 9, size: 10, style.accent, 0.55)
        text("SHEET 1 OF 1", block.minX + 8, block.minY + 9, size: 8.5, style.accent, 0.45)
        text("SCALE 1:1", block.minX + 110, block.minY + 9, size: 8.5, style.accent, 0.45)
    }

    mutating func circuit() {
        glow(w * 0.85, h * 0.12, radius: 820, style.accent, 0.16)
        let grid: CGFloat = 15
        let chip = CGRect(x: 495, y: 120, width: 165, height: 165)
        var used = Set<Int>()
        func cell(_ p: CGPoint) -> Int { Int(p.x / grid) * 1000 + Int(p.y / grid) }
        func free(_ p: CGPoint) -> Bool {
            p.x > 8 && p.x < w - 8 && p.y > 8 && p.y < h - 8
                && !chip.insetBy(dx: -grid * 1.5, dy: -grid * 1.5).contains(p) && !used.contains(cell(p))
        }
        let ways = [(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)].map { CGPoint(x: $0.0, y: $0.1) }

        /// Runs one trace outwards until it has gone far enough or is boxed in.
        func trace(from start: CGPoint, heading: Int, steps: Int, random: inout Random) {
            var points = [start], at = start, way = heading
            used.insert(cell(start))
            for _ in 0..<steps {
                if random.next() < 0.16 { way = (way + (random.next() < 0.5 ? 1 : 7)) % 8 }
                guard let turn = [0, 1, 7].first(where: {
                    let d = ways[(way + $0) % 8]
                    return free(CGPoint(x: at.x + d.x * grid, y: at.y + d.y * grid))
                }) else { break }
                way = (way + turn) % 8
                at = CGPoint(x: at.x + ways[way].x * grid, y: at.y + ways[way].y * grid)
                used.insert(cell(at))
                points.append(at)
            }
            guard points.count > 2 else { return }
            let near = max(0.25, 1 - hypot(at.x - chip.midX, at.y - chip.midY) / 1100)
            line(points, style.accent, 0.26 * near, width: 1.3)
            ring(at.x, at.y, 3.2, style.second, 0.55 * near, width: 1.4)
        }

        var dice = random
        let pins = 9
        for i in 0..<pins {
            let along = chip.minX + grid * CGFloat(i + 1), up = chip.minY + grid * CGFloat(i + 1)
            for (pin, out, heading) in [
                (CGPoint(x: along, y: chip.maxY), CGPoint(x: along, y: chip.maxY + grid * 2), 2),
                (CGPoint(x: along, y: chip.minY), CGPoint(x: along, y: chip.minY - grid * 2), 6),
                (CGPoint(x: chip.minX, y: up), CGPoint(x: chip.minX - grid * 2, y: up), 4),
                (CGPoint(x: chip.maxX, y: up), CGPoint(x: chip.maxX + grid * 2, y: up), 0),
            ] {
                line([pin, out], style.accent, 0.26, width: 1.3)
                trace(from: out, heading: heading, steps: 14 + dice.below(46), random: &dice)
            }
        }
        for _ in 0..<70 {
            let p = CGPoint(x: (CGFloat(dice.below(48)) + 1) * grid, y: (CGFloat(dice.below(84)) + 1) * grid)
            if free(p) { ring(p.x, p.y, 3.2, style.second, 0.22, width: 1.4); trace(from: p, heading: dice.below(8), steps: 6 + dice.below(22), random: &dice) }
        }
        ctx.setFillColor(StyleColor(0x03100C).cgColor(0.9))
        ctx.fill(chip)
        ctx.setStrokeColor(style.accent.cgColor(0.4))
        ctx.setLineWidth(1.2)
        ctx.stroke(chip)
        ring(chip.minX + 14, chip.maxY - 14, 4, style.accent, 0.4)
        ctx.setFillColor(style.accent.cgColor(0.34))
        ctx.addPath(mark(chip.minX + 41, chip.minY + 58, size: 52))
        ctx.fillPath()
    }

    mutating func contour() {
        glow(w * 0.8, h * 0.15, radius: 900, style.second, 0.22)
        // Smooth noise: random heights on a coarse lattice, blended, at three sizes.
        let lattice = (0..<3).map { _ in (0..<(24 * 24)).map { _ in random.next() } }
        func height(_ x: CGFloat, _ y: CGFloat) -> Double {
            var sum = 0.0
            for (layer, (size, weight)) in [(CGFloat(310), 1.0), (CGFloat(150), 0.42), (CGFloat(72), 0.14)].enumerated() {
                let gx = x / size, gy = y / size
                let ix = Int(gx), iy = Int(gy)
                let fx = Double(gx) - Double(ix), fy = Double(gy) - Double(iy)
                let sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy)
                func at(_ a: Int, _ b: Int) -> Double { lattice[layer][(a % 24) + (b % 24) * 24] }
                let low = at(ix, iy) * (1 - sx) + at(ix + 1, iy) * sx
                let high = at(ix, iy + 1) * (1 - sx) + at(ix + 1, iy + 1) * sx
                sum += weight * (low * (1 - sy) + high * sy)
            }
            return sum
        }
        let step: CGFloat = 5
        let columns = Int(w / step) + 1, rows = Int(h / step) + 1
        var field = [Double](repeating: 0, count: (columns + 1) * (rows + 1))
        for r in 0...rows { for c in 0...columns { field[r * (columns + 1) + c] = height(CGFloat(c) * step, CGFloat(r) * step) } }
        for level in 0..<34 {
            let target = 0.15 + Double(level) * 0.04
            let path = CGMutablePath()
            for r in 0..<rows {
                for c in 0..<columns {
                    let x = CGFloat(c) * step, y = CGFloat(r) * step
                    let a = field[r * (columns + 1) + c], b = field[r * (columns + 1) + c + 1]
                    let d = field[(r + 1) * (columns + 1) + c], e = field[(r + 1) * (columns + 1) + c + 1]
                    var cuts: [CGPoint] = []
                    if (a < target) != (b < target) { cuts.append(CGPoint(x: x + step * (target - a) / (b - a), y: y)) }
                    if (b < target) != (e < target) { cuts.append(CGPoint(x: x + step, y: y + step * (target - b) / (e - b))) }
                    if (d < target) != (e < target) { cuts.append(CGPoint(x: x + step * (target - d) / (e - d), y: y + step)) }
                    if (a < target) != (d < target) { cuts.append(CGPoint(x: x, y: y + step * (target - a) / (d - a))) }
                    for pair in stride(from: 0, to: cuts.count - 1, by: 2) {
                        path.move(to: cuts[pair])
                        path.addLine(to: cuts[pair + 1])
                    }
                }
            }
            let index = level % 5 == 0
            ctx.addPath(path)
            ctx.setStrokeColor(style.accent.cgColor(index ? 0.24 : 0.115))
            ctx.setLineWidth(index ? 1.1 : 0.7)
            ctx.strokePath()
        }
        sign()
    }

    mutating func pulsar() {
        let left: CGFloat = 250, right = w - 40
        for row in 0..<46 {
            let base = 640 - CGFloat(row) * 12.5
            var bumps: [(CGFloat, CGFloat, CGFloat)] = []
            for _ in 0..<(3 + random.below(4)) {
                bumps.append((random.next(0.36...0.66), random.next(0.015...0.05), random.next(8...46)))
            }
            let points = stride(from: CGFloat(0), through: 1, by: 0.006).map { t -> CGPoint in
                var y = random.next(-0.9...0.9)
                for (centre, spread, tall) in bumps { y += Double(tall * exp(-pow((t - centre) / spread, 2))) }
                return CGPoint(x: left + (right - left) * t, y: base + CGFloat(y))
            }
            // Each line hides what is behind it.
            ctx.setFillColor(style.background.cgColor())
            ctx.move(to: CGPoint(x: left, y: base - 14))
            for p in points { ctx.addLine(to: p) }
            ctx.addLine(to: CGPoint(x: right, y: base - 14))
            ctx.fillPath()
            line(points, style.accent, 0.21, width: 1)
        }
        sign(0.22)
    }

    mutating func synthwave() {
        let horizon: CGFloat = 330
        if let sky = CGGradient(colorsSpace: nil, colors: [style.accent.cgColor(0.20), style.accent.cgColor(0)] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: horizon), end: CGPoint(x: 0, y: horizon + 520), options: [])
        }
        for _ in 0..<180 {
            dot(random.next(0...Double(w)), random.next(Double(horizon) + 120...Double(h)), random.next(0.3...0.9), StyleColor(0xFFFFFF), random.next(0.08...0.34))
        }
        // The sun, cut into bands that widen towards the horizon.
        let sun = CGPoint(x: w * 0.66, y: horizon + 62), radius: CGFloat = 150
        ctx.saveGState()
        let bands = CGMutablePath()
        var y = sun.y + radius, gap: CGFloat = 0
        while y > horizon {
            let tall: CGFloat = y > sun.y + 50 ? 60 : 17
            bands.addRect(CGRect(x: 0, y: max(horizon, y - tall), width: w, height: min(tall, y - horizon)))
            gap = min(9, gap + 1.6)
            y -= tall + gap
        }
        ctx.addPath(bands)
        ctx.clip()
        ctx.addEllipse(in: CGRect(x: sun.x - radius, y: sun.y - radius, width: radius * 2, height: radius * 2))
        ctx.clip()
        if let fill = CGGradient(colorsSpace: nil, colors: [style.second.cgColor(0.46), style.accent.cgColor(0.42)] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(fill, start: CGPoint(x: 0, y: sun.y + radius), end: CGPoint(x: 0, y: horizon), options: [])
        }
        ctx.restoreGState()
        // The floor, running to a vanishing point under the sun.
        ctx.setFillColor(StyleColor(0x0E0520).cgColor())
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: horizon))
        glow(sun.x, horizon, radius: 420, style.accent, 0.12)
        for i in -30...30 {
            line([CGPoint(x: sun.x + CGFloat(i) * 13, y: horizon), CGPoint(x: sun.x + CGFloat(i) * 120, y: 0)], style.accent, 0.26, width: 0.9)
        }
        for i in 0..<17 {
            line([CGPoint(x: 0, y: horizon - horizon * pow(CGFloat(i) / 16, 2.1)), CGPoint(x: w, y: horizon - horizon * pow(CGFloat(i) / 16, 2.1))],
                 style.accent, 0.16 + 0.012 * Double(i), width: 0.9)
        }
        sign(0.5)
    }

    mutating func phosphor() {
        glow(w * 0.5, h * 0.5, radius: 900, style.second, 0.20)
        let glyphs = Array("0123456789ABCDEF{}[]<>/\\|=+*&%$#@;:")
        for column in 0..<50 {
            var y = random.next(0...Double(h))
            let length = 10 + random.below(26)
            let strong = random.next(0.05...0.17) * (0.45 + 0.55 * Double(column) / 50)
            for i in 0..<length {
                text(String(glyphs[random.below(glyphs.count)]), CGFloat(column) * 15 + 3, CGFloat(y), size: 12, style.accent,
                     i == 0 ? strong * 2.2 : strong * (1 - Double(i) / Double(length)))
                y += 15
                if y > Double(h) { y -= Double(h) }
            }
        }
        ctx.setFillColor(StyleColor(0x000000).cgColor(0.22))
        for y in stride(from: CGFloat(0), to: h, by: 3) { ctx.fill(CGRect(x: 0, y: y, width: w, height: 1)) }
        sign()
    }

    mutating func julia() {
        glow(w, 0, radius: 900, style.second, 0.20)
        // z becomes z squared plus c; a point is coloured by how long it takes to run away.
        let width = Int(w), height = Int(h), limit = 140
        let cr = -0.7269, ci = 0.1889
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let turn = 0.9, c = cos(turn), s = sin(turn)
        for py in 0..<height {
            for px in 0..<width {
                let dx = (Double(px) - 520) / 330, dy = (Double(py) - (Double(height) - 330)) / 330
                var x = dx * c - dy * s, y = dx * s + dy * c
                var n = 0
                while n < limit, x * x + y * y < 16 {
                    (x, y) = (x * x - y * y + cr, 2 * x * y + ci)
                    n += 1
                }
                guard n < limit, n > 4 else { continue }
                let smooth = Double(n) + 1 - log2(max(1e-9, log2(max(1.0001, (x * x + y * y).squareRoot()))))
                let t = min(1, max(0, (smooth - 5) / 60))
                let alpha = min(0.4, pow(t, 0.75) * 0.5)
                let mix = min(1, t * 1.5)
                let i = (py * width + px) * 4
                pixels[i] = UInt8(255 * alpha * (style.second.red * (1 - mix) + style.accent.red * mix))
                pixels[i + 1] = UInt8(255 * alpha * (style.second.green * (1 - mix) + style.accent.green * mix))
                pixels[i + 2] = UInt8(255 * alpha * (style.second.blue * (1 - mix) + style.accent.blue * mix))
                pixels[i + 3] = UInt8(255 * alpha)
            }
        }
        if let space = CGColorSpace(name: CGColorSpace.sRGB), let provider = CGDataProvider(data: Data(pixels) as CFData),
           let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider,
                               decode: nil, shouldInterpolate: true, intent: .defaultIntent) {
            ctx.draw(image, in: CGRect(origin: .zero, size: StyleArt.sheet))
        }
        sign()
    }
}

// Draws the app icon and writes Resources/AppIcon.icns.  Usage: swift scripts/make-icon.swift
import AppKit

func draw(size: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    let inset = size * 0.09
    let rect = NSRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
    let body = NSBezierPath(roundedRect: rect, xRadius: size * 0.2, yRadius: size * 0.2)

    // The brand gradient, violet to pink, the same one the sidebar's mark uses.
    NSGradient(starting: NSColor(red: 0.49, green: 0.36, blue: 1.0, alpha: 1),
               ending: NSColor(red: 0.93, green: 0.29, blue: 0.60, alpha: 1))!.draw(in: body, angle: -45)

    // A dark sidebar strip down the left with three session badges.
    NSGraphicsContext.saveGraphicsState()
    body.addClip()
    let strip = NSRect(x: rect.minX, y: rect.minY, width: size * 0.235, height: rect.height)
    NSColor(red: 0.055, green: 0.06, blue: 0.10, alpha: 0.78).setFill()
    strip.fill()
    NSGraphicsContext.restoreGraphicsState()
    let colors: [NSColor] = [
        NSColor(red: 0.30, green: 0.85, blue: 0.47, alpha: 1),
        NSColor(red: 0.36, green: 0.62, blue: 1.0, alpha: 1),
        NSColor(red: 1.0, green: 0.62, blue: 0.2, alpha: 1),
    ]
    let badge = size * 0.105
    let x = strip.midX - badge / 2 + size * 0.01
    for (i, color) in colors.enumerated() {
        let y = rect.maxY - size * 0.215 - CGFloat(i) * (badge + size * 0.055)
        color.setFill()
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: badge, height: badge),
                     xRadius: badge * 0.3, yRadius: badge * 0.3).fill()
    }

    // The prompt.
    let prompt = NSAttributedString(string: "❯_", attributes: [
        .font: NSFont.monospacedSystemFont(ofSize: size * 0.30, weight: .heavy),
        .foregroundColor: NSColor.white,
    ])
    let textSize = prompt.size()
    let area = NSRect(x: strip.maxX, y: rect.minY, width: rect.maxX - strip.maxX, height: rect.height)
    prompt.draw(at: NSPoint(x: area.midX - textSize.width / 2, y: area.midY - textSize.height / 2))
    image.unlockFocus()
    return image
}

let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("TerminaPro.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let pixels = points * scale
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw(size: CGFloat(pixels)).draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
    try rep.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
}
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try task.run()
task.waitUntilExit()
print(task.terminationStatus == 0 ? "wrote Resources/AppIcon.icns" : "iconutil failed")

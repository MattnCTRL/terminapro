import CoreGraphics
import Foundation

/// Works out how much of a screen the Dock leaves free.
///
/// With several displays the Dock moves to whichever one the pointer pushes it onto. macOS
/// does not announce that, and an app that is already running can go on being told the Dock
/// is where it was. The window server's list always has it right.
public enum DockSpace {
    /// A display, in AppKit's coordinates: all of it, and the part AppKit says is free.
    public struct Display: Equatable, Sendable {
        public var frame: CGRect
        public var visible: CGRect

        public init(frame: CGRect, visible: CGRect) {
            self.frame = frame
            self.visible = visible
        }

        var left: CGFloat { visible.minX - frame.minX }
        var right: CGFloat { frame.maxX - visible.maxX }
        var bottom: CGFloat { visible.minY - frame.minY }
        var hasDock: Bool { left > 0 || right > 0 || bottom > 0 }
    }

    /// The display the Dock is on, as the frame of one of `displays`; nil when the list does
    /// not say. The first of `displays` is the main one, from whose top-left corner the list
    /// is measured. The Dock's own window covers the whole display it is on.
    public static func home(windows: [ListedWindow], dockPID: Int, displays: [CGRect]) -> CGRect? {
        guard let main = displays.first else { return nil }
        let layer = Int(CGWindowLevelForKey(.dockWindow))
        let homes = displays.filter { display in
            let listed = CGRect(x: display.minX, y: main.maxY - display.maxY, width: display.width, height: display.height)
            return windows.contains { $0.ownerPID == dockPID && $0.layer == layer && $0.frame == listed }
        }
        return homes.count == 1 ? homes[0] : nil
    }

    /// The free part of `displays[index]` when the Dock is on `home`, whichever display AppKit
    /// thinks it is on.
    public static func visible(_ index: Int, of displays: [Display], home: CGRect?) -> CGRect {
        let display = displays[index]
        guard let home, let believed = displays.first(where: \.hasDock), believed.frame != home,
              displays.contains(where: { $0.frame == home }) else { return display.visible }
        let top = display.visible.maxY, full = display.frame
        if full == home {
            return CGRect(x: full.minX + believed.left, y: full.minY + believed.bottom,
                          width: full.width - believed.left - believed.right, height: top - full.minY - believed.bottom)
        }
        if full == believed.frame { return CGRect(x: full.minX, y: full.minY, width: full.width, height: top - full.minY) }
        return display.visible
    }
}

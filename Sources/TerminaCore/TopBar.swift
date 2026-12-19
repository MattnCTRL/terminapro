import CoreGraphics
import Foundation

/// A window as the window server lists it, in points from the top-left of the main display.
public struct ListedWindow: Equatable, Sendable {
    public var ownerPID: Int
    public var layer: Int
    public var frame: CGRect

    public init(ownerPID: Int, layer: Int, frame: CGRect) {
        self.ownerPID = ownerPID
        self.layer = layer
        self.frame = frame
    }

    public static func onScreen() -> [ListedWindow] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                              kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { entry in
            guard let pid = entry[kCGWindowOwnerPID as String] as? Int,
                  let layer = entry[kCGWindowLayer as String] as? Int,
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return ListedWindow(ownerPID: pid, layer: layer, frame: frame)
        }
    }
}

/// Finds bars that other apps keep under the menu bar, such as a clock strip. macOS does
/// not count them when it says how much of the screen is free.
public enum TopBar {
    static let heights: ClosedRange<CGFloat> = 8...80

    /// How many points such bars take up below `menuBarBottom`; 0 when there are none. A
    /// bar floats above ordinary windows, runs the width of the screen, and starts where
    /// the menu bar, or the bar above it, ends.
    public static func depth(screen: CGRect, menuBarBottom: CGFloat, windows: [ListedWindow],
                             excluding ownPID: Int) -> CGFloat {
        let menuBarLayer = Int(CGWindowLevelForKey(.mainMenuWindow))
        let bars = windows.filter {
            $0.ownerPID != ownPID && $0.layer > 0 && $0.layer != menuBarLayer
                && heights.contains($0.frame.height)
                && abs($0.frame.minX - screen.minX) <= 2 && abs($0.frame.maxX - screen.maxX) <= 2
        }.sorted { $0.frame.minY < $1.frame.minY }
        var bottom = menuBarBottom
        for bar in bars where abs(bar.frame.minY - bottom) <= 2 { bottom = bar.frame.maxY }
        return max(0, bottom - menuBarBottom)
    }
}

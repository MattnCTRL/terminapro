import Foundation

extension Session {
    /// Something is running in it: Claude is working, or a shell has a command going.
    public var isBusy: Bool { activity == .working || activity == .shellBusy }
}

public enum WindowPlan {
    /// The windows to minimize when `target` is chosen (nil for a window that is about to
    /// open). Locked sessions stay up, and so do busy ones when `keepBusy` is set. A window
    /// with several tabs stays up if any one of its tabs should.
    public static func toMinimize(_ sessions: [Session], choosing target: Int?, locked: Set<String>,
                                  keepBusy: Bool) -> [Int] {
        let keep = Set(sessions.filter { locked.contains($0.tty) || (keepBusy && $0.isBusy) }.map(\.windowID))
        let others = sessions.filter { $0.windowID != target && !keep.contains($0.windowID) && !$0.miniaturized }
        return Array(Set(others.map(\.windowID))).sorted()
    }

    /// The busy windows that stay up when `target` is chosen, in the order they are laid out
    /// beside it. Locked ones are not among them: those stay where the person put them.
    ///
    /// `previous` is the order from last time and `spot` the window that was on the shared
    /// spot, or nil for one that was still opening then. Windows keep their places, and a
    /// window chosen from beside the spot trades places with the one that was on it.
    public static func beside(_ sessions: [Session], choosing target: Int?, locked: Set<String>,
                              previous: [Int], spot: Int?) -> [Int] {
        let still = Set(sessions.filter { locked.contains($0.tty) || $0.miniaturized }.map(\.windowID))
        let busy = sessions.filter { $0.isBusy && $0.windowID != target && !still.contains($0.windowID) }
            .sorted { $0.slot < $1.slot }.map(\.windowID)
        var order = previous
        let spot = spot ?? busy.first { !previous.contains($0) }
        if let target, let place = order.firstIndex(of: target) {
            if let spot, spot != target, !order.contains(spot) { order[place] = spot } else { order.remove(at: place) }
        }
        for window in busy where !order.contains(window) { order.append(window) }
        var seen = Set<Int>()
        return order.filter { busy.contains($0) && seen.insert($0).inserted }
    }
}

/// A window to move, if it is still at `from`.
public struct WindowMove: Equatable, Sendable {
    public var windowID: Int
    public var from, to: StageFrame

    public init(windowID: Int, from: StageFrame, to: StageFrame) {
        self.windowID = windowID
        self.from = from
        self.to = to
    }
}

/// Divides up the room to the right of the shared spot.
public enum FanOut {
    static let gap = 8
    /// Anything smaller than this is no use to read.
    static let narrowest = 480, shortest = 320

    /// Frames for `count` windows between the spot and `right`, the edge of the screen: side
    /// by side at the spot's own width, so that text does not reflow, then in rows once the
    /// columns run out. There are fewer frames than windows when there is not room for all.
    public static func frames(count: Int, beside spot: StageFrame, right: Int) -> [StageFrame] {
        let wide = spot.right - spot.left, tall = spot.bottom - spot.top
        let free = right - spot.right - gap
        guard count > 0, wide > 0 else { return [] }
        // A column may give up a tenth of the width to fit.
        let columns = min(count, max(1, (free + gap) / (wide * 9 / 10 + gap)))
        let width = min(wide, (free - gap * (columns - 1)) / columns)
        guard width >= narrowest else { return [] }
        let fitting = min(count, columns * max(1, (tall + gap) / (shortest + gap)))
        return (0..<columns).flatMap { column -> [StageFrame] in
            // The columns further out take the extra windows.
            let rows = fitting / columns + (column >= columns - fitting % columns ? 1 : 0)
            let left = spot.right + gap + column * (width + gap)
            let height = (tall - gap * (rows - 1)) / rows
            return (0..<rows).map { row in
                let top = spot.top + row * (height + gap)
                return StageFrame(left: left, top: top, right: left + width, bottom: row == rows - 1 ? spot.bottom : top + height)
            }
        }
    }
}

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
}

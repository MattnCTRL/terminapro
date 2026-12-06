import Foundation

public enum SessionKind: String, Codable, Sendable {
    case claude
    case shell
}

public enum Activity: String, Codable, Sendable {
    /// Claude is working on something.
    case working
    /// Claude has stopped and is waiting for the person.
    case yourTurn
    /// A plain shell with a command running.
    case shellBusy
    /// A plain shell sitting at its prompt.
    case shellIdle
}

/// One Terminal tab, joined with whatever is known about the Claude session inside it.
public struct Session: Identifiable, Codable, Equatable, Sendable {
    public var id: String { tty }
    public var slot: Int
    public var windowID: Int
    public var tty: String
    public var kind: SessionKind
    public var activity: Activity
    public var project: String
    public var title: String
    public var cwd: String?
    public var pid: Int?
    public var sessionID: String?
    public var version: String?
    public var startedAt: Date?
    public var lastActivity: Date?
    public var isFront: Bool
    public var miniaturized: Bool
    /// True once a Claude session has a transcript, meaning something was actually said in it.
    public var hasHistory: Bool

    public init(slot: Int, windowID: Int, tty: String, kind: SessionKind, activity: Activity,
                project: String, title: String, cwd: String? = nil, pid: Int? = nil,
                sessionID: String? = nil, version: String? = nil, startedAt: Date? = nil,
                lastActivity: Date? = nil, isFront: Bool = false, miniaturized: Bool = false,
                hasHistory: Bool = false) {
        self.slot = slot
        self.windowID = windowID
        self.tty = tty
        self.kind = kind
        self.activity = activity
        self.project = project
        self.title = title
        self.cwd = cwd
        self.pid = pid
        self.sessionID = sessionID
        self.version = version
        self.startedAt = startedAt
        self.lastActivity = lastActivity
        self.isFront = isFront
        self.miniaturized = miniaturized
        self.hasHistory = hasHistory
    }

    /// What the row's action button should offer, if anything.
    public enum CloseAction: Equatable, Sendable {
        /// Put things away, then end the session and close its window. Offered on every
        /// Claude session that has history and is not locked.
        case shutDown
        /// Send the close-out phrase and leave the window open. What a locked session gets.
        case putAway
        /// Just close the window. Offered on flagged sessions with nothing to put away.
        case close
    }

    public func closeAction(health: Health, locked: Bool = false) -> CloseAction? {
        if kind == .claude && hasHistory { return locked ? .putAway : .shutDown }
        return health.needsAttention ? .close : nil
    }

    public func uptime(now: Date = Date()) -> TimeInterval? {
        startedAt.map { max(0, now.timeIntervalSince($0)) }
    }

    /// How long the session has been waiting. Nil while it is working, or when unknown.
    public func idleTime(now: Date = Date()) -> TimeInterval? {
        guard activity == .yourTurn, let lastActivity else { return nil }
        return max(0, now.timeIntervalSince(lastActivity))
    }
}

public struct Thresholds: Equatable, Sendable {
    /// Hours a session may run before it is flagged for close-out.
    public var closeOutHours: Double
    /// Hours after which the flag turns red.
    public var overdueHours: Double
    /// Hours a Claude session may wait untouched before it is flagged.
    public var idleHours: Double

    public init(closeOutHours: Double = 12, overdueHours: Double = 24, idleHours: Double = 3) {
        self.closeOutHours = closeOutHours
        self.overdueHours = overdueHours
        self.idleHours = idleHours
    }
}

public enum Health: Equatable, Sendable {
    case ok
    /// Waiting on the person for a long time.
    case stale
    /// Running long enough that it should be closed out.
    case closeOut
    /// Well past the close-out mark.
    case overdue

    public var needsAttention: Bool { self != .ok }

    public static func of(_ s: Session, thresholds t: Thresholds, now: Date = Date()) -> Health {
        if let up = s.uptime(now: now) {
            if up >= t.overdueHours * 3600 { return .overdue }
            if up >= t.closeOutHours * 3600 { return .closeOut }
        }
        if let idle = s.idleTime(now: now), idle >= t.idleHours * 3600 { return .stale }
        return .ok
    }
}

public enum Format {
    /// "now", "42m", "1h 50m", "21h", "3d 4h".
    public static func duration(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds))
        let minutes = s / 60
        let hours = minutes / 60
        let days = hours / 24
        if minutes < 1 { return "now" }
        if hours < 1 { return "\(minutes)m" }
        if hours < 10 {
            let m = minutes % 60
            return m == 0 ? "\(hours)h" : "\(hours)h \(m)m"
        }
        if hours < 48 { return "\(hours)h" }
        let h = hours % 24
        return h == 0 ? "\(days)d" : "\(days)d \(h)h"
    }

    /// The sentence shown when a session is flagged.
    public static func advice(_ health: Health, session s: Session, now: Date = Date()) -> String? {
        switch health {
        case .ok:
            return nil
        case .stale:
            return "Waiting on you for \(duration(s.idleTime(now: now) ?? 0))"
        case .closeOut, .overdue:
            return "Running \(duration(s.uptime(now: now) ?? 0)). Time to put it away."
        }
    }
}

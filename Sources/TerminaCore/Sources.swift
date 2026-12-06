import Foundation

// The three raw inputs a scan is built from: Terminal's tabs, the process table,
// and the session files Claude Code writes to ~/.claude/sessions.

public struct TerminalTab: Equatable, Sendable {
    public var windowID: Int
    public var tty: String
    public var busy: Bool
    public var selected: Bool
    public var miniaturized: Bool
    public var front: Bool
    public var customTitle: String
    public var windowName: String

    public init(windowID: Int, tty: String, busy: Bool, selected: Bool, miniaturized: Bool,
                front: Bool, customTitle: String, windowName: String) {
        self.windowID = windowID
        self.tty = tty
        self.busy = busy
        self.selected = selected
        self.miniaturized = miniaturized
        self.front = front
        self.customTitle = customTitle
        self.windowName = windowName
    }

    public static let fieldSeparator: Character = "\u{1F}"

    /// Parses the output of `TerminalBridge.listScript`.
    public static func parse(_ output: String) -> [TerminalTab] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let f = line.split(separator: fieldSeparator, omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 8, let wid = Int(f[0]) else { return nil }
            return TerminalTab(windowID: wid, tty: normalizeTTY(f[1]), busy: f[2] == "true",
                               selected: f[3] == "true", miniaturized: f[4] == "true",
                               front: f[5] == "true", customTitle: f[6], windowName: f[7])
        }
    }
}

/// "/dev/ttys004" and "ttys004" both become "ttys004".
public func normalizeTTY(_ tty: String) -> String {
    tty.hasPrefix("/dev/") ? String(tty.dropFirst(5)) : tty
}

public struct ProcInfo: Equatable, Sendable {
    public var pid: Int
    public var tty: String
    public var start: Date?
    public var command: String

    public init(pid: Int, tty: String, start: Date?, command: String) {
        self.pid = pid
        self.tty = tty
        self.start = start
        self.command = command
    }

    /// The executable's name, without its folder or arguments.
    public var executable: String {
        let first = command.split(separator: " ").first.map(String.init) ?? ""
        return (first as NSString).lastPathComponent
    }

    /// Parses `ps -Awwo pid=,tty=,lstart=,command=`. Processes with no terminal are dropped.
    public static func parse(_ output: String) -> [ProcInfo] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return output.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 7, omittingEmptySubsequences: true)
            guard parts.count >= 8, let pid = Int(parts[0]) else { return nil }
            let tty = String(parts[1])
            guard tty != "??" else { return nil }
            let start = formatter.date(from: parts[2...6].joined(separator: " "))
            return ProcInfo(pid: pid, tty: tty, start: start, command: parts[7].trimmingCharacters(in: .whitespaces))
        }
    }
}

public struct ClaudeMeta: Equatable, Sendable {
    public var pid: Int
    public var sessionID: String?
    public var cwd: String?
    public var startedAt: Date?
    public var status: String?
    public var statusUpdatedAt: Date?
    public var kind: String?
    public var version: String?

    public init(pid: Int, sessionID: String? = nil, cwd: String? = nil, startedAt: Date? = nil,
                status: String? = nil, statusUpdatedAt: Date? = nil, kind: String? = nil,
                version: String? = nil) {
        self.pid = pid
        self.sessionID = sessionID
        self.cwd = cwd
        self.startedAt = startedAt
        self.status = status
        self.statusUpdatedAt = statusUpdatedAt
        self.kind = kind
        self.version = version
    }

    /// Reads one ~/.claude/sessions/<pid>.json file. Timestamps there are in milliseconds.
    public static func parse(_ data: Data) -> ClaudeMeta? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pid = obj["pid"] as? Int else { return nil }
        func date(_ key: String) -> Date? {
            (obj[key] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
        }
        return ClaudeMeta(pid: pid, sessionID: obj["sessionId"] as? String, cwd: obj["cwd"] as? String,
                          startedAt: date("startedAt"), status: obj["status"] as? String,
                          statusUpdatedAt: date("statusUpdatedAt") ?? date("updatedAt"),
                          kind: obj["kind"] as? String, version: obj["version"] as? String)
    }
}

/// Reads Claude Code's own files. Only the .json session files are opened; the .key files
/// beside them are never touched.
public final class ClaudeFiles: @unchecked Sendable {
    private let home: URL
    private let lock = NSLock()
    private var transcriptPaths: [String: URL] = [:]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    public func meta(pid: Int) -> ClaudeMeta? {
        let url = home.appendingPathComponent(".claude/sessions/\(pid).json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return ClaudeMeta.parse(data)
    }

    /// Where the session's transcript is, if it has one yet.
    public func transcriptURL(sessionID: String) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        if let known = transcriptPaths[sessionID] { return known }
        let fm = FileManager.default
        let projects = home.appendingPathComponent(".claude/projects")
        let folders = (try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? []
        for folder in folders {
            let candidate = folder.appendingPathComponent("\(sessionID).jsonl")
            if fm.fileExists(atPath: candidate.path) {
                transcriptPaths[sessionID] = candidate
                return candidate
            }
        }
        return nil
    }

    /// When the session's transcript was last written, which is the best signal of real activity.
    public func transcriptModified(sessionID: String) -> Date? {
        guard let url = transcriptURL(sessionID: sessionID) else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    public func transcriptSize(sessionID: String) -> UInt64 {
        guard let url = transcriptURL(sessionID: sessionID) else { return 0 }
        return ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.uint64Value ?? 0
    }

    /// The transcript from `offset` to its end, or only the last `limit` bytes of that.
    public func transcript(sessionID: String, from offset: UInt64, limit: UInt64 = 8_000_000) -> Data {
        guard let url = transcriptURL(sessionID: sessionID), let handle = try? FileHandle(forReadingFrom: url) else {
            return Data()
        }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        var start = min(offset, size)
        if size - start > limit { start = size - limit }
        try? handle.seek(toOffset: start)
        return (try? handle.readToEnd()) ?? Data()
    }

    /// How far the session has got with a close-out that was asked for at `since`.
    public func progress(sessionID: String, phrase: String, since: Date, offset: UInt64) -> TranscriptProgress {
        Transcript.progress(jsonLines: transcript(sessionID: sessionID, from: offset), phrase: phrase, since: since)
    }

    /// A name for a conversation, read from the two ends of its transcript.
    public func title(sessionID: String) -> String? {
        guard let url = transcriptURL(sessionID: sessionID), let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 200_000)) ?? Data()
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 400_000 ? size - 400_000 : 0)
        let tail = (try? handle.readToEnd()) ?? Data()
        return Transcript.title(head: head, tail: tail)
    }
}

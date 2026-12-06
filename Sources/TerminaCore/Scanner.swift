import Foundation

/// Keeps each session on the same number for as long as its tab lives, so "3" stays "3"
/// when another session closes.
public struct SlotBook: Codable, Equatable, Sendable {
    public var map: [String: Int]
    /// When each tab was last seen. A tab that drops out of Terminal's list for a moment
    /// (it can while its window minimizes) keeps its number until `grace` has passed.
    public var lastSeen: [String: Date]

    public static let grace: TimeInterval = 120

    public init(map: [String: Int] = [:], lastSeen: [String: Date] = [:]) {
        self.map = map
        self.lastSeen = lastSeen
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        map = try c.decode([String: Int].self, forKey: .map)
        lastSeen = try c.decodeIfPresent([String: Date].self, forKey: .lastSeen) ?? [:]
    }

    /// `present` lists the live tabs, oldest first. Returns the slot for each.
    public mutating func assign(present: [String], now: Date = Date()) -> [String: Int] {
        for key in present { lastSeen[key] = now }
        let live = Set(present)
        map = map.filter { entry in
            live.contains(entry.key) || now.timeIntervalSince(lastSeen[entry.key] ?? .distantPast) < SlotBook.grace
        }
        lastSeen = lastSeen.filter { map[$0.key] != nil || live.contains($0.key) }
        var used = Set(map.values)
        for key in present where map[key] == nil {
            var n = 1
            while used.contains(n) { n += 1 }
            map[key] = n
            used.insert(n)
        }
        return map.filter { live.contains($0.key) }
    }
}

public enum Scanner {
    /// Claude Code puts a status glyph at the start of the tab title: "✳" at rest and a
    /// spinner frame while it works. Returns the glyph, if there is one, and the rest.
    public static func splitTitle(_ raw: String) -> (glyph: Character?, text: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.first, trimmed.dropFirst().first == " ",
              !first.isLetter, !first.isNumber, !first.isASCII else {
            return (nil, trimmed)
        }
        return (first, trimmed.dropFirst(2).trimmingCharacters(in: .whitespaces))
    }

    public static let restGlyph: Character = "✳"

    /// Joins the three raw inputs into the list the sidebar shows.
    public static func merge(tabs: [TerminalTab], procs: [ProcInfo],
                             meta: (Int) -> ClaudeMeta?,
                             transcriptModified: (String) -> Date?,
                             slots: inout SlotBook, now: Date = Date()) -> [Session] {
        let byTTY = Dictionary(grouping: procs, by: \.tty)
        var built: [Session] = []

        for tab in tabs {
            let onTTY = byTTY[tab.tty] ?? []
            let tabStart = onTTY.compactMap(\.start).min()
            let windowProject = tab.windowName.components(separatedBy: " — ").first ?? tab.windowName
            let (glyph, titleText) = splitTitle(tab.customTitle)

            // A Claude session is a process on this tab that has a session file, or failing
            // that, one simply called "claude".
            let withMeta = onTTY.compactMap { p -> (ProcInfo, ClaudeMeta)? in
                guard let m = meta(p.pid), m.kind == nil || m.kind == "interactive" else { return nil }
                return (p, m)
            }.max { ($0.0.start ?? .distantPast) < ($1.0.start ?? .distantPast) }
            let bare = onTTY.first { $0.executable == "claude" }

            if withMeta != nil || bare != nil {
                let m = withMeta?.1
                let proc = withMeta?.0 ?? bare!
                let working: Bool
                if let glyph {
                    working = glyph != restGlyph
                } else {
                    working = m?.status == "busy"
                }
                var last = m?.statusUpdatedAt
                var hasHistory = false
                if let id = m?.sessionID, let modified = transcriptModified(id) {
                    last = max(last ?? .distantPast, modified)
                    hasHistory = true
                }
                let cwd = m?.cwd
                let project = cwd.map { ($0 as NSString).lastPathComponent } ?? windowProject
                built.append(Session(
                    slot: 0, windowID: tab.windowID, tty: tab.tty, kind: .claude,
                    activity: working ? .working : .yourTurn,
                    project: project,
                    title: titleText == "Claude Code" || titleText == project || titleText == "~" ? "" : titleText,
                    cwd: cwd, pid: proc.pid, sessionID: m?.sessionID, version: m?.version,
                    startedAt: m?.startedAt ?? proc.start,
                    lastActivity: working ? now : last,
                    isFront: tab.front && tab.selected, miniaturized: tab.miniaturized,
                    hasHistory: hasHistory))
            } else {
                built.append(Session(
                    slot: 0, windowID: tab.windowID, tty: tab.tty, kind: .shell,
                    activity: tab.busy ? .shellBusy : .shellIdle,
                    project: windowProject,
                    title: tab.busy ? "Shell, command running" : "Shell",
                    startedAt: tabStart,
                    isFront: tab.front && tab.selected, miniaturized: tab.miniaturized))
            }
        }

        let oldestFirst = built.sorted { ($0.startedAt ?? .distantFuture) < ($1.startedAt ?? .distantFuture) }
        let assigned = slots.assign(present: oldestFirst.map(\.tty), now: now)
        return built.map { s in
            var s = s
            s.slot = assigned[s.tty] ?? 0
            return s
        }.sorted { $0.slot < $1.slot }
    }
}

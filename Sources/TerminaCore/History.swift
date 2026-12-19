import Foundation

/// A folder TerminaPro remembers. The bookmark is what lets it find the folder again after
/// it has been moved or renamed; the path is where it was last seen.
public struct FolderRef: Codable, Equatable, Sendable {
    public var path: String
    public var bookmark: Data?

    public init(path: String, bookmark: Data? = nil) {
        self.path = path
        self.bookmark = bookmark
    }

    public var name: String { (path as NSString).lastPathComponent }
}

public enum FolderResolver {
    public enum Resolution: Equatable, Sendable {
        /// Still where it was.
        case same
        /// Moved or renamed; this is where it is now.
        case moved(String)
        /// Deleted, in the Trash, or on a disk that is not attached.
        case missing
    }

    public static func bookmark(for path: String) -> Data? {
        try? URL(fileURLWithPath: path).bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// Finds a remembered folder. A bookmark follows the folder itself, so it wins over the
    /// old path, unless it leads into the Trash.
    public static func resolve(_ ref: FolderRef) -> Resolution {
        if let bookmark = ref.bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                  relativeTo: nil, bookmarkDataIsStale: &stale) {
                let found = url.standardizedFileURL.path
                if isDirectory(found) && !isInTrash(found) {
                    return canonical(found) == canonical(ref.path) ? .same : .moved(found)
                }
            }
        }
        return isDirectory(ref.path) ? .same : .missing
    }

    static func isDirectory(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
    }

    static func isInTrash(_ path: String) -> Bool {
        path.contains("/.Trash/") || path.hasSuffix("/.Trash") || path.contains("/.Trashes/")
    }

    static func canonical(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }
}

/// A Claude session TerminaPro has seen, kept so it can be reopened with one click.
public struct PastSession: Codable, Equatable, Identifiable, Sendable {
    /// Claude's own session id, which is what `claude --resume` takes.
    public var id: String
    public var folder: FolderRef
    public var title: String
    public var startedAt: Date?
    public var lastSeen: Date
    /// Nil while the session is open in Terminal.
    public var closedAt: Date?
    /// True when it was shut down from TerminaPro after its close-out finished.
    public var putAway: Bool
    /// The closing message of a session that was shut down, so it can still be read.
    public var report: String?

    public init(id: String, folder: FolderRef, title: String = "", startedAt: Date? = nil,
                lastSeen: Date, closedAt: Date? = nil, putAway: Bool = false, report: String? = nil) {
        self.id = id
        self.folder = folder
        self.title = title
        self.startedAt = startedAt
        self.lastSeen = lastSeen
        self.closedAt = closedAt
        self.putAway = putAway
        self.report = report
    }

    public var project: String { folder.name }

    /// The command that reopens this conversation, built on the person's usual command.
    public func resumeCommand(base: String) -> String {
        base + " --resume " + TerminalBridge.shellQuoted(id)
    }
}

/// Every session and folder TerminaPro remembers. Saved to disk by the app.
public struct History: Codable, Equatable, Sendable {
    public var sessions: [PastSession]
    /// Folders sessions were started in, most recent first.
    public var folders: [FolderRef]
    /// The look chosen for a project's windows.
    public var styles: [ProjectStyle]
    /// Projects kept in the sidebar whether or not they are open, in the order they were pinned.
    public var pins: [FolderRef]

    public static let sessionLimit = 60
    public static let folderLimit = 12
    /// A session has to be gone this long before it is listed as closed. Terminal can drop
    /// a tab from its list for a moment while a window minimizes.
    public static let settle: TimeInterval = 4
    /// Sessions that vanished within this many seconds of each other went down together.
    public static let batchWindow: TimeInterval = 20

    public init(sessions: [PastSession] = [], folders: [FolderRef] = [], styles: [ProjectStyle] = [],
                pins: [FolderRef] = []) {
        self.sessions = sessions
        self.folders = folders
        self.styles = styles
        self.pins = pins
    }

    /// Files saved before 0.4 have no styles or pins.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessions = try c.decode([PastSession].self, forKey: .sessions)
        folders = try c.decode([FolderRef].self, forKey: .folders)
        styles = try c.decodeIfPresent([ProjectStyle].self, forKey: .styles) ?? []
        pins = try c.decodeIfPresent([FolderRef].self, forKey: .pins) ?? []
    }

    public func isPinned(_ folder: String) -> Bool { pins.contains { $0.path == folder } }

    public mutating func setPinned(_ pinned: Bool, _ folder: String,
                                   bookmark: (String) -> Data? = FolderResolver.bookmark) {
        guard pinned != isPinned(folder) else { return }
        if pinned { pins.append(FolderRef(path: folder, bookmark: bookmark(folder))) } else { pins.removeAll { $0.path == folder } }
    }

    /// The conversation a project was last left in.
    public func latest(in folder: String) -> PastSession? {
        sessions.filter { $0.closedAt != nil && $0.folder.path == folder }.max { $0.closedAt! < $1.closedAt! }
    }

    /// The last conversation of every pinned project. These outlive the limit and the clearing
    /// of the closed list, so a pin always has something to go back to.
    private var keptForPins: Set<String> { Set(pins.compactMap { latest(in: $0.path)?.id }) }

    public func style(for folder: String) -> StyleChoice? {
        styles.first { $0.folder.path == folder }?.choice
    }

    /// Nil goes back to the person's own Terminal look.
    public mutating func setStyle(_ choice: StyleChoice?, for folder: String,
                                  bookmark: (String) -> Data? = FolderResolver.bookmark) {
        styles.removeAll { $0.folder.path == folder }
        if let choice { styles.append(ProjectStyle(folder: FolderRef(path: folder, bookmark: bookmark(folder)), choice: choice)) }
    }

    /// Every folder that is followed when it moves.
    public var followedFolders: [FolderRef] {
        folders + sessions.filter { $0.closedAt != nil }.map(\.folder) + styles.map(\.folder) + pins
    }

    /// Takes in one scan. Returns true when something worth saving changed.
    /// `title` is asked for a session's name at the moment it closes without one.
    public mutating func observe(_ live: [Session], now: Date = Date(),
                                 bookmark: (String) -> Data? = FolderResolver.bookmark,
                                 title: (String) -> String? = { _ in nil }) -> Bool {
        var changed = false
        var seen = Set<String>()
        for s in live where s.kind == .claude && s.hasHistory {
            guard let id = s.sessionID, let cwd = s.cwd else { continue }
            seen.insert(id)
            if let i = sessions.firstIndex(where: { $0.id == id }) {
                if sessions[i].closedAt != nil {
                    // Back again: it was reopened, possibly somewhere new.
                    sessions[i].closedAt = nil
                    sessions[i].putAway = false
                    sessions[i].report = nil
                    if sessions[i].folder.path != cwd {
                        sessions[i].folder = FolderRef(path: cwd, bookmark: bookmark(cwd))
                    }
                    changed = true
                }
                if !s.title.isEmpty && s.title != sessions[i].title {
                    sessions[i].title = s.title
                    changed = true
                }
                sessions[i].lastSeen = now
            } else {
                sessions.append(PastSession(id: id, folder: FolderRef(path: cwd, bookmark: bookmark(cwd)),
                                            title: s.title, startedAt: s.startedAt, lastSeen: now))
                changed = true
            }
        }
        for i in sessions.indices where sessions[i].closedAt == nil && !seen.contains(sessions[i].id) {
            // If nothing was watching when it went, the last sighting is the best guess.
            let unwatched = now.timeIntervalSince(sessions[i].lastSeen) > 90
            sessions[i].closedAt = unwatched ? sessions[i].lastSeen : now
            if sessions[i].title.isEmpty, let found = title(sessions[i].id) { sessions[i].title = found }
            changed = true
        }
        if sessions.count > History.sessionLimit {
            let closed = sessions.filter { $0.closedAt != nil }.sorted { $0.closedAt! > $1.closedAt! }
            let drop = Set(closed.dropFirst(max(0, History.sessionLimit - (sessions.count - closed.count))).map(\.id))
                .subtracting(keptForPins)
            sessions.removeAll { drop.contains($0.id) }
        }
        return changed
    }

    /// Closed sessions, most recently closed first.
    public func closed(now: Date = Date()) -> [PastSession] {
        sessions.filter { s in s.closedAt.map { now.timeIntervalSince($0) >= History.settle } ?? false }
            .sorted { $0.closedAt! > $1.closedAt! }
    }

    /// The sessions that went down together most recently without being put away: what a
    /// restart or a quit of Terminal took with it. Empty unless there are at least two,
    /// and unless it happened in the last day.
    public func interrupted(now: Date = Date()) -> [PastSession] {
        let candidates = closed(now: now).filter { !$0.putAway }
        guard let newest = candidates.first?.closedAt, now.timeIntervalSince(newest) < 86_400 else { return [] }
        let batch = candidates.filter { newest.timeIntervalSince($0.closedAt!) <= History.batchWindow }
        return batch.count >= 2 ? batch : []
    }

    public mutating func noteFolder(_ path: String, bookmark: (String) -> Data? = FolderResolver.bookmark) {
        folders.removeAll { $0.path == path }
        folders.insert(FolderRef(path: path, bookmark: bookmark(path)), at: 0)
        if folders.count > History.folderLimit { folders.removeLast(folders.count - History.folderLimit) }
    }

    public mutating func remove(id: String) {
        sessions.removeAll { $0.id == id && $0.closedAt != nil }
    }

    public mutating func clearClosed() {
        let keep = keptForPins
        sessions.removeAll { $0.closedAt != nil && !keep.contains($0.id) }
    }

    public mutating func markPutAway(id: String, report: String?) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[i].putAway = true
        sessions[i].report = report.map { String($0.prefix(20_000)) }
    }

    /// Follows every remembered folder to where it is now. Returns the paths that could
    /// not be found, and whether anything changed.
    public mutating func refreshPaths(resolve: (FolderRef) -> FolderResolver.Resolution = FolderResolver.resolve,
                                      bookmark: (String) -> Data? = FolderResolver.bookmark)
        -> (missing: Set<String>, changed: Bool) {
        var missing = Set<String>()
        var changed = false
        func follow(_ ref: inout FolderRef) {
            switch resolve(ref) {
            case .same:
                if ref.bookmark == nil, let made = bookmark(ref.path) {
                    ref.bookmark = made
                    changed = true
                }
            case .moved(let path):
                ref = FolderRef(path: path, bookmark: bookmark(path) ?? ref.bookmark)
                changed = true
            case .missing:
                missing.insert(ref.path)
            }
        }
        for i in folders.indices { follow(&folders[i]) }
        // Open sessions are left alone: Claude reports the folder it was started in.
        for i in sessions.indices where sessions[i].closedAt != nil { follow(&sessions[i].folder) }
        // Nor is the look or the pin of a folder with one open, or that session would lose it.
        let open = Set(sessions.filter { $0.closedAt == nil }.map(\.folder.path))
        for i in styles.indices where !open.contains(styles[i].folder.path) { follow(&styles[i].folder) }
        var styled = Set<String>()
        styles = styles.filter { styled.insert($0.folder.path).inserted }
        for i in pins.indices where !open.contains(pins[i].path) { follow(&pins[i]) }
        var pinned = Set<String>()
        pins = pins.filter { pinned.insert($0.path).inserted }
        var seen = Set<String>()
        let unique = folders.filter { seen.insert($0.path).inserted }
        if unique.count != folders.count {
            folders = unique
            changed = true
        }
        return (missing, changed)
    }
}

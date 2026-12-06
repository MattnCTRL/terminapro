import AppKit
import Combine
import TerminaCore

enum Prefs {
    static let closeOutHours = "closeOutHours"
    static let overdueHours = "overdueHours"
    static let idleHours = "idleHours"
    static let stageLayout = "stageLayout"
    static let stageFill = "stageFill"
    static let alwaysVisible = "alwaysVisible"
    static let sessionCommand = "sessionCommand"
    static let putAwayPhrase = "putAwayPhrase"
    static let collapsed = "collapsed"
    static let slots = "slots"
    static let minimizeOthers = "minimizeOthers"
    static let locked = "lockedSessions"
    static let recentFolders = "recentFolders"
    static let lastLaunchOptions = "lastLaunchOptions"
    static let doneMarker = "shutdownDoneMarker"
    static let shutdowns = "shutdowns"
    static let showClosed = "showClosed"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            closeOutHours: 12.0,
            overdueHours: 24.0,
            idleHours: 3.0,
            stageLayout: true,
            stageFill: false,
            alwaysVisible: false,
            sessionCommand: "claude --dangerously-skip-permissions",
            putAwayPhrase: "let's put things away",
            collapsed: false,
            minimizeOthers: true,
            doneMarker: "Everything is put away",
            showClosed: true,
        ])
    }

    static var thresholds: Thresholds {
        let d = UserDefaults.standard
        let closeOut = max(1, d.double(forKey: closeOutHours))
        return Thresholds(closeOutHours: closeOut,
                          overdueHours: max(closeOut, d.double(forKey: overdueHours)),
                          idleHours: max(0.5, d.double(forKey: idleHours)))
    }
}

/// The remembered sessions and folders, kept beside the updater's files.
enum HistoryFile {
    static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/TerminaPro/history.json")
    }

    static func load() -> History {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: url), let saved = try? decoder.decode(History.self, from: data) {
            return saved
        }
        // First run of a version that keeps history: carry the recent folders over.
        let old = UserDefaults.standard.stringArray(forKey: Prefs.recentFolders) ?? []
        return History(folders: old.map { FolderRef(path: $0, bookmark: FolderResolver.bookmark(for: $0)) })
    }

    static func save(_ history: History) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(history) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

final class Store: NSObject, ObservableObject {
    static let locksChanged = Notification.Name("com.nublear.terminapro.locksChanged")
    /// A sidebar action asked for from the command line. The object is "action:argument".
    static let commandRequested = Notification.Name("com.nublear.terminapro.command")

    @Published private(set) var sessions: [Session] = []
    @Published private(set) var needsPermission = false
    @Published private(set) var lastError: String?
    /// False until the first scan has come back with an answer.
    @Published private(set) var hasScanned = false
    /// Sessions that have been sent the close-out phrase, and when.
    @Published private(set) var putAwaySent: [String: Date] = [:]
    /// Sessions whose windows stay open when another session is chosen. Keyed by tty.
    @Published private(set) var locked: Set<String> = Set(UserDefaults.standard.stringArray(forKey: Prefs.locked) ?? []) {
        didSet {
            let value = Array(locked).sorted()
            if value != (UserDefaults.standard.stringArray(forKey: Prefs.locked) ?? []).sorted() {
                UserDefaults.standard.set(value, forKey: Prefs.locked)
            }
        }
    }
    /// Every session and folder remembered, for reopening.
    @Published private(set) var history = HistoryFile.load()
    /// Remembered folders that cannot be found right now.
    @Published private(set) var missingFolders: Set<String> = []
    /// Shutdowns in progress, keyed by tty: put away first, then the window closes.
    @Published private(set) var shutdowns: [String: ShutdownState] = Store.savedShutdowns() {
        didSet {
            guard shutdowns != oldValue else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(shutdowns), forKey: Prefs.shutdowns)
        }
    }
    /// Something an action could not do, shown in the sidebar until dismissed.
    @Published var notice: String?
    @Published var showClosed = UserDefaults.standard.bool(forKey: Prefs.showClosed) {
        didSet { UserDefaults.standard.set(showClosed, forKey: Prefs.showClosed) }
    }
    @Published var now = Date()
    @Published var collapsed = UserDefaults.standard.bool(forKey: Prefs.collapsed) {
        didSet { UserDefaults.standard.set(collapsed, forKey: Prefs.collapsed) }
    }

    /// Where a jumped-to window should go. Supplied by the app, which knows the screen.
    var stageProvider: () -> StageFrame? = { nil }

    private let queue = DispatchQueue(label: "terminapro.scan", qos: .utility)
    private let files = ClaudeFiles()
    private var slots: SlotBook
    private var timer: Timer?
    private var scanning = false
    private var historySavedAt = Date.distantPast
    private var pathsCheckedAt = Date.distantPast
    /// When a tab with a shutdown in progress dropped out of Terminal's list.
    private var goneSince: [String: Date] = [:]

    private static func savedShutdowns() -> [String: ShutdownState] {
        guard let data = UserDefaults.standard.data(forKey: Prefs.shutdowns),
              var saved = try? JSONDecoder().decode([String: ShutdownState].self, from: data) else { return [:] }
        // A close that was under way when the app last quit is looked at afresh.
        for key in saved.keys { saved[key]?.ending = false }
        return saved
    }

    override init() {
        if let data = UserDefaults.standard.data(forKey: Prefs.slots),
           let book = try? JSONDecoder().decode(SlotBook.self, from: data) {
            slots = book
        } else {
            slots = SlotBook()
        }
        super.init()
    }

    var thresholds: Thresholds { Prefs.thresholds }

    func health(_ s: Session) -> Health { Health.of(s, thresholds: thresholds, now: now) }

    var attentionCount: Int { sessions.filter { health($0).needsAttention }.count }
    var workingCount: Int { sessions.filter { $0.activity == .working }.count }
    var waitingCount: Int { sessions.filter { $0.activity == .yourTurn }.count }

    enum CommandLineError: Error { case noSuchSlot(Int), scan(BridgeError) }

    /// Does one sidebar action synchronously, for the command line.
    func runFromCommandLine(action: String, slot: Int) throws {
        switch scanOnce() {
        case .failure(let error): throw CommandLineError.scan(error)
        case .success(let found): sessions = found
        }
        guard let s = sessions.first(where: { $0.slot == slot }) else { throw CommandLineError.noSuchSlot(slot) }
        switch action {
        case "lock": locked.insert(s.tty)
        case "unlock": locked.remove(s.tty)
        default:
            try TerminalBridge.jump(windowID: s.windowID, tty: s.tty, stage: nil,
                                    minimize: windowsToMinimize(choosing: s.windowID))
        }
        UserDefaults.standard.synchronize()
        DistributedNotificationCenter.default().postNotificationName(Store.locksChanged, object: nil,
                                                                     deliverImmediately: true)
    }

    func newSessionFromCommandLine(directory: String, command: String) throws {
        if case .success(let found) = scanOnce() { sessions = found }
        try TerminalBridge.newSession(directory: directory, command: command, stage: nil,
                                      minimize: windowsToMinimize(choosing: nil))
    }

    /// Picks up locks changed from the command line.
    @objc private func defaultsChanged() {
        DispatchQueue.main.async {
            let saved = Set(UserDefaults.standard.stringArray(forKey: Prefs.locked) ?? [])
            if saved != self.locked { self.locked = saved }
        }
    }

    /// `--shutdown`, `--cancel-shutdown` and `--reopen` from a shell land here.
    @objc private func commandArrived(_ note: Notification) {
        guard let text = note.object as? String, let colon = text.firstIndex(of: ":") else { return }
        let action = String(text[..<colon]), argument = String(text[text.index(after: colon)...])
        DispatchQueue.main.async {
            switch action {
            case "shutdown":
                if let s = self.sessions.first(where: { $0.tty == argument }) { self.shutDown(s, bringForward: false) }
            case "cancel-shutdown":
                if let s = self.sessions.first(where: { $0.tty == argument }) { self.cancelShutdown(s) }
            case "shutdown-all":
                self.shutDownAll()
            case "reopen":
                if let past = self.history.sessions.first(where: { $0.id.hasPrefix(argument) }) { self.reopen(past) }
            default:
                break
            }
        }
    }

    /// The tty behind a session number, for the command line.
    func tty(forSlot slot: Int) throws -> String {
        switch scanOnce() {
        case .failure(let error): throw CommandLineError.scan(error)
        case .success(let found):
            guard let s = found.first(where: { $0.slot == slot }) else { throw CommandLineError.noSuchSlot(slot) }
            return s.tty
        }
    }

    func start() {
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(defaultsChanged), name: Store.locksChanged, object: nil)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(commandArrived(_:)), name: Store.commandRequested, object: nil)
        refresh()
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// One scan, off the main thread. Returns what it found; used by `refresh` and `--dump`.
    func scanOnce() -> Result<[Session], BridgeError> {
        do {
            let tabs = try TerminalBridge.listTabs()
            let procs = TerminalBridge.processTable()
            var book = slots
            let merged = Scanner.merge(tabs: tabs, procs: procs,
                                       meta: { self.files.meta(pid: $0) },
                                       transcriptModified: { self.files.transcriptModified(sessionID: $0) },
                                       slots: &book)
            slots = book
            return .success(merged)
        } catch let error as BridgeError {
            return .failure(error)
        } catch {
            return .failure(.failed(error.localizedDescription))
        }
    }

    func refresh() {
        guard !scanning else { return }
        scanning = true
        queue.async {
            let result = self.scanOnce()
            let slotData = try? JSONEncoder().encode(self.slots)
            DispatchQueue.main.async {
                self.scanning = false
                self.now = Date()
                switch result {
                case .success(let found):
                    if found != self.sessions { self.sessions = found }
                    self.hasScanned = true
                    self.needsPermission = false
                    self.lastError = nil
                    if slotData != UserDefaults.standard.data(forKey: Prefs.slots) {
                        UserDefaults.standard.set(slotData, forKey: Prefs.slots)
                    }
                    let live = Set(found.map(\.tty))
                    self.putAwaySent = self.putAwaySent.filter { live.contains($0.key) }
                    if !self.locked.isSubset(of: live) { self.locked.formIntersection(live) }
                    self.remember(found)
                    self.advanceShutdowns(found)
                case .failure(.notAuthorized):
                    self.needsPermission = true
                case .failure(.timedOut):
                    // Almost always the macOS consent prompt sitting unanswered.
                    if !self.hasScanned { self.needsPermission = true }
                    self.lastError = "Terminal did not answer."
                case .failure(.failed(let message)):
                    self.lastError = message
                }
            }
        }
    }

    private func perform(_ work: @escaping () throws -> Void) {
        queue.async {
            do {
                try work()
            } catch BridgeError.notAuthorized {
                DispatchQueue.main.async { self.needsPermission = true }
            } catch {
                DispatchQueue.main.async { self.lastError = "\(error)" }
            }
            DispatchQueue.main.async { self.refresh() }
        }
    }

    private var stage: StageFrame? {
        UserDefaults.standard.bool(forKey: Prefs.stageLayout) ? stageProvider() : nil
    }

    func isLocked(_ s: Session) -> Bool { locked.contains(s.tty) }

    func toggleLock(_ s: Session) {
        if locked.contains(s.tty) { locked.remove(s.tty) } else { locked.insert(s.tty) }
    }

    /// The windows to minimize when `target` is chosen: every other one that is not locked.
    /// A window with several tabs stays open if any of its tabs is locked.
    func windowsToMinimize(choosing target: Int?) -> [Int] {
        guard UserDefaults.standard.bool(forKey: Prefs.minimizeOthers) else { return [] }
        let keep = Set(sessions.filter { locked.contains($0.tty) }.map(\.windowID))
        let candidates = sessions.filter { $0.windowID != target && !keep.contains($0.windowID) && !$0.miniaturized }
        return Array(Set(candidates.map(\.windowID))).sorted()
    }

    func jump(_ s: Session) {
        let stage = self.stage
        let minimize = windowsToMinimize(choosing: s.windowID)
        perform { try TerminalBridge.jump(windowID: s.windowID, tty: s.tty, stage: stage, minimize: minimize) }
    }

    func jump(slot: Int) {
        if let s = sessions.first(where: { $0.slot == slot }) { jump(s) }
    }

    /// Moves to the next or previous session in slot order.
    func step(_ delta: Int) {
        guard !sessions.isEmpty else { return }
        let current = sessions.firstIndex(where: \.isFront) ?? (delta > 0 ? -1 : 0)
        let next = (current + delta + sessions.count) % sessions.count
        jump(sessions[next])
    }

    /// Jumps to the Claude session that has been waiting on the person the longest.
    func jumpToLongestWaiting() {
        let waiting = sessions.filter { $0.activity == .yourTurn && !$0.isFront }
        if let s = waiting.min(by: { ($0.lastActivity ?? .distantFuture) < ($1.lastActivity ?? .distantFuture) }) {
            jump(s)
        }
    }

    func tidy() {
        guard let stage = stageProvider() else { return }
        let ids = Array(Set(sessions.map(\.windowID)))
        let front = sessions.first(where: \.isFront)
        perform {
            try TerminalBridge.tidy(windowIDs: ids, stage: stage)
            if let front { try TerminalBridge.jump(windowID: front.windowID, tty: front.tty, stage: stage) }
        }
    }

    private var putAwayPhrase: String {
        let saved = (UserDefaults.standard.string(forKey: Prefs.putAwayPhrase) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return saved.isEmpty ? "let's put things away" : saved
    }

    /// Sends the close-out phrase to a Claude session and brings it forward to watch.
    /// The window stays open; `shutDown` is the one that closes it afterwards.
    func putAway(_ s: Session) {
        guard s.kind == .claude else { return }
        let phrase = putAwayPhrase
        let stage = self.stage
        putAwaySent[s.tty] = Date()
        let minimize = windowsToMinimize(choosing: s.windowID)
        perform {
            try TerminalBridge.submit(text: phrase, tty: s.tty)
            try TerminalBridge.jump(windowID: s.windowID, tty: s.tty, stage: stage, minimize: minimize)
        }
    }

    func close(_ s: Session) {
        let stage = self.stage
        perform {
            try TerminalBridge.jump(windowID: s.windowID, tty: s.tty, stage: stage)
            try TerminalBridge.close(windowID: s.windowID)
        }
    }

    // MARK: Shut down

    /// One click: put things away, then end the session and close its window. A locked
    /// session is only put away; its window stays. A session with nothing to put away is
    /// closed straight off.
    func shutDown(_ s: Session, bringForward: Bool = true) {
        guard shutdowns[s.tty] == nil else { return }
        if isLocked(s) {
            if s.kind == .claude && s.hasHistory { putAway(s) }
            return
        }
        guard s.kind == .claude, s.hasHistory, let id = s.sessionID else {
            shutdowns[s.tty] = ShutdownState(sessionID: s.sessionID, requestedAt: Date(), phrase: "", ending: true)
            endSession(s, report: nil)
            return
        }
        let phrase = putAwayPhrase
        let stage = self.stage
        let minimize = bringForward ? windowsToMinimize(choosing: s.windowID) : []
        shutdowns[s.tty] = ShutdownState(sessionID: id, requestedAt: Date(), phrase: phrase,
                                         transcriptOffset: files.transcriptSize(sessionID: id))
        queue.async {
            do {
                try TerminalBridge.submit(text: phrase, tty: s.tty)
                if bringForward {
                    try TerminalBridge.jump(windowID: s.windowID, tty: s.tty, stage: stage, minimize: minimize)
                }
            } catch {
                DispatchQueue.main.async {
                    self.shutdowns[s.tty] = nil
                    self.notice = "Could not reach \(s.project): \(Store.describe(error))"
                }
            }
            DispatchQueue.main.async { self.refresh() }
        }
    }

    /// Every session that is not locked, and is not a shell in the middle of a command.
    var shutDownCandidates: [Session] {
        sessions.filter { !isLocked($0) && shutdowns[$0.tty] == nil && $0.activity != .shellBusy }
    }

    func shutDownAll() {
        for s in shutDownCandidates { shutDown(s, bringForward: false) }
    }

    /// Stops a shutdown. The phrase may already have been sent; the window now stays open.
    func cancelShutdown(_ s: Session) {
        guard let state = shutdowns.removeValue(forKey: s.tty) else { return }
        if !state.phrase.isEmpty { putAwaySent[s.tty] = state.requestedAt }
    }

    func cancelAllShutdowns() {
        for s in sessions where shutdowns[s.tty] != nil && shutdowns[s.tty]?.ending != true { cancelShutdown(s) }
    }

    /// Ends a session whose shutdown stopped short, without waiting any longer.
    func closeNow(_ s: Session) {
        var state = shutdowns[s.tty] ?? ShutdownState(sessionID: s.sessionID, requestedAt: Date(), phrase: "")
        guard !state.ending else { return }
        state.ending = true
        state.problem = nil
        shutdowns[s.tty] = state
        endSession(s, report: nil)
    }

    /// Looks at each shutdown in progress after a scan and moves it on.
    private func advanceShutdowns(_ found: [Session]) {
        guard !shutdowns.isEmpty else { return }
        let marker = UserDefaults.standard.string(forKey: Prefs.doneMarker) ?? ""
        let now = Date()
        var checks: [(ShutdownState, Session)] = []
        for (tty, state) in shutdowns {
            guard let s = found.first(where: { $0.tty == tty }) else {
                // Terminal can lose sight of a tab for a moment; give it time before forgetting.
                let since = goneSince[tty] ?? now
                goneSince[tty] = since
                if now.timeIntervalSince(since) > 30 {
                    shutdowns[tty] = nil
                    goneSince[tty] = nil
                }
                continue
            }
            goneSince[tty] = nil
            if isLocked(s) && !state.ending {
                // Locking a session part-way through means: put it away, but leave it up.
                cancelShutdown(s)
            } else if !state.ending && state.problem == nil {
                checks.append((state, s))
            }
        }
        guard !checks.isEmpty else { return }
        queue.async {
            let results = checks.map { state, s -> (ShutdownState, Session, ShutdownPolicy.Step) in
                var next = state
                let step = ShutdownPolicy.next(&next, session: s, marker: marker, now: Date()) {
                    self.files.progress(sessionID: state.sessionID ?? "", phrase: state.phrase,
                                        since: state.requestedAt, offset: state.transcriptOffset)
                }
                return (next, s, step)
            }
            DispatchQueue.main.async {
                for (state, s, step) in results {
                    guard let current = self.shutdowns[s.tty], current.requestedAt == state.requestedAt,
                          !current.ending, current.problem == nil else { continue }
                    var state = state
                    switch step {
                    case .wait:
                        break
                    case .stop(let why):
                        state.problem = why
                    case .end(let report):
                        state.ending = true
                        self.endSession(s, report: report)
                    }
                    self.shutdowns[s.tty] = state
                }
            }
        }
    }

    private static func waitForExit(_ pid: Int, seconds: Double) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if kill(pid_t(pid), 0) != 0 { return true }
            usleep(200_000)
        }
        return kill(pid_t(pid), 0) != 0
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case BridgeError.notAuthorized: return "TerminaPro is not allowed to control Terminal."
        case BridgeError.timedOut: return "Terminal did not answer."
        case BridgeError.failed(let message): return message
        default: return error.localizedDescription
        }
    }

    /// Leaves Claude with /exit, so its own end-of-session work runs, then closes the
    /// window. A tab that shares its window with others is ended on its own.
    private func endSession(_ s: Session, report: String?) {
        let alone = sessions.filter { $0.windowID == s.windowID }.count <= 1
        queue.async {
            do {
                if s.kind == .claude, let pid = s.pid {
                    try TerminalBridge.submit(text: "/exit", tty: s.tty)
                    if !Store.waitForExit(pid, seconds: 12) {
                        kill(pid_t(pid), SIGTERM)
                        guard Store.waitForExit(pid, seconds: 6) else {
                            throw BridgeError.failed("Claude would not exit. Its window was left open.")
                        }
                    }
                    usleep(500_000)
                }
                if alone {
                    try TerminalBridge.close(windowID: s.windowID)
                } else {
                    try TerminalBridge.send(text: "exit", tty: s.tty)
                }
                DispatchQueue.main.async {
                    if let id = s.sessionID, report != nil {
                        self.history.markPutAway(id: id, report: report)
                        self.saveHistory()
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self.shutdowns[s.tty]?.ending = false
                    self.shutdowns[s.tty]?.problem = Store.describe(error)
                }
            }
            DispatchQueue.main.async { self.refresh() }
        }
    }

    // MARK: History

    private func saveHistory() {
        HistoryFile.save(history)
        historySavedAt = Date()
    }

    /// Records what this scan saw, and every so often follows remembered folders that moved.
    private func remember(_ found: [Session]) {
        let changed = history.observe(found, now: now, title: { self.files.title(sessionID: $0) })
        if changed || now.timeIntervalSince(historySavedAt) > 60 { saveHistory() }
        if now.timeIntervalSince(pathsCheckedAt) > 30 { followFolders() }
    }

    /// Finds every remembered folder again, off the main thread, and takes up any new paths.
    func followFolders() {
        pathsCheckedAt = Date()
        let refs = history.folders + history.sessions.filter { $0.closedAt != nil }.map(\.folder)
        queue.async {
            var found: [String: FolderResolver.Resolution] = [:]
            var bookmarks: [String: Data] = [:]
            for ref in refs where found[ref.path] == nil {
                let resolution = FolderResolver.resolve(ref)
                found[ref.path] = resolution
                switch resolution {
                case .moved(let path): bookmarks[path] = FolderResolver.bookmark(for: path)
                case .same: if ref.bookmark == nil { bookmarks[ref.path] = FolderResolver.bookmark(for: ref.path) }
                case .missing: break
                }
            }
            DispatchQueue.main.async {
                let result = self.history.refreshPaths(resolve: { found[$0.path] ?? .same },
                                                       bookmark: { bookmarks[$0] })
                if result.missing != self.missingFolders { self.missingFolders = result.missing }
                if result.changed { self.saveHistory() }
            }
        }
    }

    /// Closed sessions, most recent first.
    var closedSessions: [PastSession] { history.closed(now: now) }

    /// What a restart or a quit of Terminal took down together, if anything.
    var interruptedSessions: [PastSession] { history.interrupted(now: now) }

    func isMissing(_ past: PastSession) -> Bool { missingFolders.contains(past.folder.path) }

    /// Reopens a closed session: a new window in its folder, wherever that is now, with
    /// the same conversation resumed.
    func reopen(_ past: PastSession) {
        let command = past.resumeCommand(base: defaultCommand)
        let stage = self.stage
        let minimize = windowsToMinimize(choosing: nil)
        queue.async {
            do {
                var directory = past.folder.path
                switch FolderResolver.resolve(past.folder) {
                case .same: break
                case .moved(let path): directory = path
                case .missing:
                    throw BridgeError.failed("Its folder cannot be found: \(past.folder.path)")
                }
                try TerminalBridge.newSession(directory: directory, command: command, stage: stage, minimize: minimize)
            } catch {
                DispatchQueue.main.async { self.notice = "Could not reopen \(past.project). \(Store.describe(error))" }
            }
            DispatchQueue.main.async {
                self.followFolders()
                self.refresh()
            }
        }
    }

    func reopenInterrupted() {
        for past in interruptedSessions.reversed() { reopen(past) }
    }

    func forget(_ past: PastSession) {
        history.remove(id: past.id)
        saveHistory()
    }

    func forgetAllClosed() {
        history.clearClosed()
        saveHistory()
    }

    /// The command a plain "New Session" runs.
    var defaultCommand: String {
        let saved = UserDefaults.standard.string(forKey: Prefs.sessionCommand) ?? ""
        return saved.trimmingCharacters(in: .whitespaces).isEmpty ? LaunchOptions().command : saved
    }

    /// Recent folders first, then the folders of the sessions open now. Folders that
    /// cannot be found are left out.
    var suggestedFolders: [String] {
        var seen = Set<String>()
        let recent = history.folders.map(\.path).filter { !missingFolders.contains($0) }
        return (recent + sessions.compactMap(\.cwd)).filter { seen.insert($0).inserted }.prefix(10).map { $0 }
    }

    /// Opens a new Terminal window in `directory` running `command` (the default when nil).
    func newSession(in directory: URL, command: String? = nil) {
        let command = command ?? defaultCommand
        let stage = self.stage
        let minimize = windowsToMinimize(choosing: nil)
        history.noteFolder(directory.path)
        saveHistory()
        perform {
            try TerminalBridge.newSession(directory: directory.path, command: command, stage: stage, minimize: minimize)
        }
    }
}

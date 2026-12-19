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
    static let keepBusyUp = "keepBusyUp"
    static let fanOut = "fanOut"
    static let spot = "spotWindow"
    static let beside = "besideWindows"
    static let appliedStyles = "appliedStyles"
    static let styleStamps = "styleStamps"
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
            keepBusyUp: true,
            fanOut: true,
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
    /// The right edge of the screen the sidebar is on.
    var edgeProvider: () -> Int? = { nil }
    /// The window last put on the shared spot, and the ones laid out beside it. Kept, so that
    /// restarting the app does not shuffle them.
    private var spot: Int? = UserDefaults.standard.object(forKey: Prefs.spot) as? Int {
        didSet { if spot != oldValue { UserDefaults.standard.set(spot, forKey: Prefs.spot) } }
    }
    private var beside: [Int] = UserDefaults.standard.array(forKey: Prefs.beside) as? [Int] ?? [] {
        didSet { if beside != oldValue { UserDefaults.standard.set(beside, forKey: Prefs.beside) } }
    }
    /// The room the windows were last laid out in.
    private var room: Room?
    private struct Room: Equatable { var stage: StageFrame, edge: Int }
    /// Counts picks, so a check on one can tell when another has replaced it.
    private var picks = 0

    private let queue = DispatchQueue(label: "terminapro.scan", qos: .utility)
    private let files = ClaudeFiles()
    private var slots: SlotBook
    private var timer: Timer?
    private var scanning = false
    private var historySavedAt = Date.distantPast
    private var pathsCheckedAt = Date.distantPast
    /// When a tab with a shutdown in progress dropped out of Terminal's list.
    private var goneSince: [String: Date] = [:]

    /// The profiles in Terminal's settings that TerminaPro did not put there.
    @Published private(set) var terminalProfiles: [String] = []
    /// What has been done to each open tab's look, keyed by tty.
    private var applied: [String: AppliedStyle] = Store.savedStyles() {
        didSet {
            guard applied != oldValue else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(applied), forKey: Prefs.appliedStyles)
        }
    }

    private static func savedStyles() -> [String: AppliedStyle] {
        guard let data = UserDefaults.standard.data(forKey: Prefs.appliedStyles) else { return [:] }
        return (try? JSONDecoder().decode([String: AppliedStyle].self, from: data)) ?? [:]
    }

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
            case "pin", "unpin":
                self.setPinned(action == "pin", argument)
            case "style":
                // "tty:name"
                let parts = argument.split(separator: ":", maxSplits: 1).map(String.init)
                guard parts.count == 2, let folder = self.sessions.first(where: { $0.tty == parts[0] })?.cwd else { return }
                if parts[1].lowercased() == "default" {
                    self.setStyle(nil, for: folder)
                } else if let choice = StyleChoice.find(parts[1], profiles: self.terminalProfiles) {
                    self.setStyle(choice, for: folder)
                } else {
                    self.notice = "There is no style called \(parts[1])."
                }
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
        forgetStaleStyles()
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
                    self.dress(found)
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
                AppDelegate.log("a click did not go through: \(error)")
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

    /// The windows to minimize when `target` is chosen.
    func windowsToMinimize(choosing target: Int?) -> [Int] {
        guard UserDefaults.standard.bool(forKey: Prefs.minimizeOthers) else { return [] }
        return WindowPlan.toMinimize(sessions, choosing: target, locked: locked,
                                     keepBusy: UserDefaults.standard.bool(forKey: Prefs.keepBusyUp))
    }

    /// Where the sessions still working go when `target` is chosen (nil for a window about to
    /// open): beside the shared spot, or on it, behind the chosen one, when there is no room.
    private func fanOut(choosing target: Int?, stage: StageFrame?) -> [Int: StageFrame] {
        defer { spot = target }
        let d = UserDefaults.standard
        if let stage, let edge = edgeProvider() { room = Room(stage: stage, edge: edge) }
        guard let stage, let edge = edgeProvider(),
              [Prefs.minimizeOthers, Prefs.keepBusyUp, Prefs.fanOut].allSatisfy(d.bool(forKey:)) else {
            beside = []
            return [:]
        }
        beside = WindowPlan.beside(sessions, choosing: target, locked: locked, previous: beside, spot: spot)
        let frames = FanOut.frames(count: beside.count, beside: stage, right: edge)
        return Dictionary(uniqueKeysWithValues: beside.enumerated().map { i, window in
            (window, i < frames.count ? frames[i] : stage)
        })
    }

    func jump(_ s: Session) {
        let stage = self.stage
        let minimize = windowsToMinimize(choosing: s.windowID)
        let place = fanOut(choosing: s.windowID, stage: stage)
        picks += 1
        let pick = picks
        let jump = { try TerminalBridge.jump(windowID: s.windowID, tty: s.tty, stage: stage, minimize: minimize, place: place) }
        AppDelegate.log("picked \(s.slot), \(s.activity.label.lowercased())\(s.miniaturized ? ", minimized" : "")")
        perform {
            let began = Date()
            try jump()
            let took = Int(Date().timeIntervalSince(began) * 1000)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.check(pick, s, took: took, again: jump) }
        }
    }

    /// Makes sure a picked window really came up, and brings it up again if it did not.
    private func check(_ pick: Int, _ s: Session, took: Int, again: @escaping () throws -> Void) {
        guard pick == picks else { return }
        perform {
            let first = try TerminalBridge.standing(windowID: s.windowID)
            AppDelegate.log("  \(s.slot) is \(first.rawValue) after \(took) ms")
            guard first == .minimized else { return }
            try again()
            usleep(700_000)
            let second = try TerminalBridge.standing(windowID: s.windowID)
            AppDelegate.log("  tried \(s.slot) again: \(second.rawValue)")
            if second == .minimized {
                DispatchQueue.main.async { self.notice = "\(s.project) would not come up. Click its window in the Dock." }
            }
        }
    }

    /// Moves the session windows when the room for them changes, as when the Dock arrives on
    /// this display. Only windows still where they were put are moved, and never locked ones.
    func refit() {
        guard let stage, let edge = edgeProvider() else { return }
        let new = Room(stage: stage, edge: edge)
        defer { room = new }
        guard let old = room, old != new else { return }
        var moves: [WindowMove] = []
        let before = FanOut.frames(count: beside.count, beside: old.stage, right: old.edge)
        let after = FanOut.frames(count: beside.count, beside: new.stage, right: new.edge)
        let up = Set(sessions.filter { !$0.miniaturized }.map(\.windowID))
            .subtracting(sessions.filter { locked.contains($0.tty) }.map(\.windowID))
        for window in up.sorted() {
            let i = beside.firstIndex(of: window)
            moves.append(WindowMove(windowID: window,
                                    from: i.flatMap { $0 < before.count ? before[$0] : nil } ?? old.stage,
                                    to: i.flatMap { $0 < after.count ? after[$0] : nil } ?? new.stage))
        }
        guard !moves.isEmpty else { return }
        AppDelegate.log("the room changed: bottom \(old.stage.bottom) to \(new.stage.bottom), top \(old.stage.top) to \(new.stage.top)")
        perform { try TerminalBridge.move(moves) }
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
        beside = []
        spot = front?.windowID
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
        let place = fanOut(choosing: s.windowID, stage: stage)
        perform {
            try TerminalBridge.submit(text: phrase, tty: s.tty)
            try TerminalBridge.jump(windowID: s.windowID, tty: s.tty, stage: stage, minimize: minimize, place: place)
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
        let place = bringForward ? fanOut(choosing: s.windowID, stage: stage) : [:]
        shutdowns[s.tty] = ShutdownState(sessionID: id, requestedAt: Date(), phrase: phrase,
                                         transcriptOffset: files.transcriptSize(sessionID: id))
        queue.async {
            do {
                try TerminalBridge.submit(text: phrase, tty: s.tty)
                if bringForward {
                    try TerminalBridge.jump(windowID: s.windowID, tty: s.tty, stage: stage, minimize: minimize, place: place)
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

    // MARK: Styles

    static var stylesFolder: URL { HistoryFile.url.deletingLastPathComponent().appendingPathComponent("styles") }

    func style(for folder: String?) -> StyleChoice? { folder.flatMap { history.style(for: $0) } }

    /// Sets the look of a project. Every session open in that folder changes at once, and
    /// later ones open with it.
    func setStyle(_ choice: StyleChoice?, for folder: String) {
        guard history.style(for: folder) != choice else { return }
        history.setStyle(choice, for: folder)
        saveHistory()
        dress(sessions)
    }

    /// Gives each open session the look chosen for its folder, where it does not have it yet.
    private func dress(_ found: [Session]) {
        let live = Set(found.map(\.tty))
        if !Set(applied.keys).isSubset(of: live) { applied = applied.filter { live.contains($0.key) } }
        for s in found {
            // Without a folder there is nothing to go by, so the tab keeps what it has.
            guard let folder = s.cwd else { continue }
            let before = applied[s.tty].flatMap { $0.windowID == s.windowID ? $0 : nil }
            let wanted = style(for: folder)
            guard let step = Restyle.from(before, to: wanted) else { continue }
            applied[s.tty] = wanted.map { AppliedStyle(windowID: s.windowID, choice: $0, original: before?.original) }
            queue.async {
                do {
                    var target: String?
                    if case .profile(let name) = step { target = name }
                    if let wanted { try self.install(wanted) }
                    let had = try TerminalBridge.setProfile(target, windowID: s.windowID, tty: s.tty)
                    guard before == nil, let wanted, had != target else { return }
                    DispatchQueue.main.async {
                        if self.applied[s.tty]?.choice == wanted { self.applied[s.tty]?.original = had }
                    }
                } catch {
                    DispatchQueue.main.async { self.notice = "Could not style \(s.project). \(Store.describe(error))" }
                }
            }
        }
    }

    /// Adds a built-in style to Terminal's profiles the first time it is used. Runs on `queue`.
    private func install(_ choice: StyleChoice) throws {
        guard case .builtIn(let id) = choice, let style = TerminalStyle.named(id) else { return }
        let base = StyleProfile.personal()
        let stamp = StyleProfile.stamp(base: base)
        var stamps = UserDefaults.standard.dictionary(forKey: Prefs.styleStamps) as? [String: String] ?? [:]
        let names = try TerminalBridge.profiles()
        if stamps[id] == stamp && names.contains(style.profileName) { return }
        try StyleProfile.install(style, in: Store.stylesFolder, base: base)
        stamps[id] = stamp
        UserDefaults.standard.set(stamps, forKey: Prefs.styleStamps)
    }

    /// After an update that redrew a style, or a change of font, the tabs wearing it are
    /// taken as not styled yet, so the next scan installs it again and puts it back on.
    private func forgetStaleStyles() {
        let stamps = UserDefaults.standard.dictionary(forKey: Prefs.styleStamps) as? [String: String] ?? [:]
        let current = StyleProfile.stamp(base: StyleProfile.personal())
        applied = applied.filter { entry in
            guard case .builtIn(let id) = entry.value.choice else { return true }
            return stamps[id] == current
        }
    }

    private func publishProfiles(_ names: [String]) {
        let own = Set(TerminalStyle.builtIn.map(\.profileName))
        let others = names.filter { !own.contains($0) }.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        DispatchQueue.main.async { if others != self.terminalProfiles { self.terminalProfiles = others } }
    }

    /// The Terminal profile a new window in `folder` should open with. Runs on `queue`.
    private func profileName(_ choice: StyleChoice?) -> String? {
        guard let choice else { return nil }
        // A session in the wrong colours is better than no session.
        try? install(choice)
        return choice.profileName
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
        let refs = history.followedFolders
        queue.async {
            if let names = try? TerminalBridge.profiles() { self.publishProfiles(names) }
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

    func isMissing(_ past: PastSession) -> Bool { isMissing(past.folder.path) }
    func isMissing(_ folder: String) -> Bool { missingFolders.contains(folder) }

    // MARK: Pins

    /// Pinned projects with nothing open in them. One that is open has its row above already.
    var waitingPins: [FolderRef] {
        let open = Set(sessions.compactMap(\.cwd))
        return history.pins.filter { !open.contains($0.path) }
    }

    /// Closed sessions, without the ones a pinned row already leads back to.
    var recentlyClosed: [PastSession] {
        let pinned = Set(waitingPins.compactMap { history.latest(in: $0.path)?.id })
        return closedSessions.filter { !pinned.contains($0.id) }
    }

    func isPinned(_ folder: String) -> Bool { history.isPinned(folder) }

    func setPinned(_ pinned: Bool, _ folder: String) {
        history.setPinned(pinned, folder)
        saveHistory()
    }

    /// Picks a pinned project back up: its last conversation, or a fresh one if it has none.
    func open(pin: FolderRef) {
        if let past = history.latest(in: pin.path) {
            reopen(past)
        } else {
            newSession(in: URL(fileURLWithPath: pin.path))
        }
    }

    /// Reopens a closed session: a new window in its folder, wherever that is now, with
    /// the same conversation resumed.
    func reopen(_ past: PastSession) {
        let command = past.resumeCommand(base: defaultCommand)
        let stage = self.stage
        let minimize = windowsToMinimize(choosing: nil)
        let place = fanOut(choosing: nil, stage: stage)
        let style = self.style(for: past.folder.path)
        queue.async {
            do {
                var directory = past.folder.path
                switch FolderResolver.resolve(past.folder) {
                case .same: break
                case .moved(let path): directory = path
                case .missing:
                    throw BridgeError.failed("Its folder cannot be found: \(past.folder.path)")
                }
                try TerminalBridge.newSession(directory: directory, command: command, stage: stage, minimize: minimize,
                                              place: place, profile: self.profileName(style))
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
        let place = fanOut(choosing: nil, stage: stage)
        history.noteFolder(directory.path)
        saveHistory()
        let style = self.style(for: directory.path)
        perform {
            try TerminalBridge.newSession(directory: directory.path, command: command, stage: stage, minimize: minimize,
                                          place: place, profile: self.profileName(style))
        }
    }
}

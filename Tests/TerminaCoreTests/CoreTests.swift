import XCTest
@testable import TerminaCore

final class CoreTests: XCTestCase {
    let fs = String(TerminalTab.fieldSeparator)

    func testParsesTerminalTabs() {
        let line = ["9238", "/dev/ttys008", "true", "true", "false", "true",
                    "◐ Terminal session manager", "TerminaPro — ◐ Terminal session manager — claude — 120×30"]
            .joined(separator: fs)
        let tabs = TerminalTab.parse(line + "\n\nnot a row\n")
        XCTAssertEqual(tabs.count, 1)
        XCTAssertEqual(tabs[0].windowID, 9238)
        XCTAssertEqual(tabs[0].tty, "ttys008")
        XCTAssertTrue(tabs[0].front)
        XCTAssertEqual(tabs[0].customTitle, "◐ Terminal session manager")
    }

    func testParsesProcessTable() {
        let ps = """
          5762 ttys000  Thu Nov 19 20:27:38 2026     claude --dangerously-skip-permissions
           611 ??       Mon Nov  2 08:00:01 2026     /usr/sbin/cfprefsd agent
          7713 ttys007  Fri Nov  6 09:15:00 2026     -zsh
        """
        let procs = ProcInfo.parse(ps)
        XCTAssertEqual(procs.map(\.pid), [5762, 7713])
        XCTAssertEqual(procs[0].executable, "claude")
        XCTAssertEqual(procs[0].command, "claude --dangerously-skip-permissions")
        XCTAssertNotNil(procs[0].start)
        XCTAssertNotNil(procs[1].start, "single-digit days are padded with two spaces")
    }

    func testParsesSessionFile() throws {
        let json = #"{"pid":188,"sessionId":"abc","cwd":"/Users/x/Nublear","startedAt":1795182648128,"kind":"interactive","status":"busy","statusUpdatedAt":1795187559467,"version":"2.1.329"}"#
        let meta = try XCTUnwrap(ClaudeMeta.parse(Data(json.utf8)))
        XCTAssertEqual(meta.pid, 188)
        XCTAssertEqual(meta.status, "busy")
        XCTAssertEqual(meta.startedAt?.timeIntervalSince1970 ?? 0, 1795182648.128, accuracy: 0.001)
    }

    func testSplitTitle() {
        XCTAssertEqual(Scanner.splitTitle("✳ Open PR review").text, "Open PR review")
        XCTAssertEqual(Scanner.splitTitle("✳ Open PR review").glyph, "✳")
        XCTAssertEqual(Scanner.splitTitle("◐ Working").glyph, "◐")
        XCTAssertNil(Scanner.splitTitle("conservecare").glyph)
        XCTAssertNil(Scanner.splitTitle("a b").glyph)
        XCTAssertNil(Scanner.splitTitle("> prompt").glyph, "plain punctuation is not a status glyph")
    }

    func testSlotsStayPutWhenASessionCloses() {
        var book = SlotBook()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(book.assign(present: ["a", "b", "c"], now: t0), ["a": 1, "b": 2, "c": 3])
        XCTAssertEqual(book.assign(present: ["a", "c"], now: t0 + 2), ["a": 1, "c": 3])
        // b's number is held for a while, so a newcomer does not take it straight away...
        XCTAssertEqual(book.assign(present: ["a", "c", "d"], now: t0 + 4), ["a": 1, "c": 3, "d": 4])
        // ...and b gets it back if it was only missing for a moment.
        XCTAssertEqual(book.assign(present: ["a", "b", "c", "d"], now: t0 + 6), ["a": 1, "b": 2, "c": 3, "d": 4])
        // Once a tab has been gone past the grace period, its number is free again.
        XCTAssertEqual(book.assign(present: ["a", "c", "d"], now: t0 + 8), ["a": 1, "c": 3, "d": 4])
        let later = t0 + 8 + SlotBook.grace + 1
        XCTAssertEqual(book.assign(present: ["a", "c", "d", "e"], now: later), ["a": 1, "c": 3, "d": 4, "e": 2])
    }

    func testSlotBookReadsTheOlderSavedFormat() throws {
        let book = try JSONDecoder().decode(SlotBook.self, from: Data(#"{"map":{"ttys001":3}}"#.utf8))
        XCTAssertEqual(book.map, ["ttys001": 3])
    }

    func testMergeBuildsSessions() {
        let now = Date(timeIntervalSince1970: 1_795_187_600)
        let tabs = [
            TerminalTab(windowID: 1, tty: "ttys003", busy: true, selected: true, miniaturized: false,
                        front: true, customTitle: "◐ Portal overhaul", windowName: "Nublear — x"),
            TerminalTab(windowID: 2, tty: "ttys001", busy: true, selected: true, miniaturized: false,
                        front: false, customTitle: "✳ Claude Code", windowName: "ODHS — x"),
            TerminalTab(windowID: 3, tty: "ttys007", busy: false, selected: true, miniaturized: false,
                        front: false, customTitle: "conservecare", windowName: "conservecare — -zsh"),
        ]
        let procs = [
            ProcInfo(pid: 188, tty: "ttys003", start: now.addingTimeInterval(-5000), command: "claude"),
            ProcInfo(pid: 45981, tty: "ttys001", start: now.addingTimeInterval(-77000), command: "claude"),
            ProcInfo(pid: 99, tty: "ttys007", start: now.addingTimeInterval(-900_000), command: "-zsh"),
        ]
        let metas = [
            188: ClaudeMeta(pid: 188, sessionID: "s1", cwd: "/Users/x/Nublear",
                            startedAt: now.addingTimeInterval(-5000), status: "busy", kind: "interactive"),
            45981: ClaudeMeta(pid: 45981, sessionID: "s2", cwd: "/Users/x/ODHS",
                              startedAt: now.addingTimeInterval(-77000), status: "idle",
                              statusUpdatedAt: now.addingTimeInterval(-77000), kind: "interactive"),
        ]
        var book = SlotBook()
        let sessions = Scanner.merge(tabs: tabs, procs: procs, meta: { metas[$0] },
                                     transcriptModified: { $0 == "s2" ? now.addingTimeInterval(-7200) : nil },
                                     slots: &book, now: now)

        XCTAssertEqual(sessions.map(\.project), ["conservecare", "ODHS", "Nublear"], "oldest gets slot 1")
        XCTAssertEqual(sessions.map(\.slot), [1, 2, 3])
        let odhs = sessions[1], nublear = sessions[2], shell = sessions[0]
        XCTAssertEqual(nublear.activity, .working)
        XCTAssertTrue(nublear.isFront)
        XCTAssertEqual(nublear.title, "Portal overhaul")
        XCTAssertEqual(odhs.activity, .yourTurn)
        XCTAssertEqual(odhs.title, "", "the default title is not worth showing")
        XCTAssertEqual(odhs.idleTime(now: now) ?? 0, 7200, accuracy: 1, "transcript time beats a stale status time")
        XCTAssertEqual(shell.kind, .shell)
        XCTAssertTrue(odhs.hasHistory)
        XCTAssertFalse(nublear.hasHistory, "no transcript means nothing has been said yet")

        let t = Thresholds()
        XCTAssertEqual(Health.of(nublear, thresholds: t, now: now), .ok)
        XCTAssertEqual(Health.of(odhs, thresholds: t, now: now), .closeOut)
        XCTAssertEqual(Health.of(shell, thresholds: t, now: now), .overdue)
    }

    func testStaleWhenWaitingTooLong() {
        let now = Date()
        let s = Session(slot: 1, windowID: 1, tty: "t", kind: .claude, activity: .yourTurn,
                        project: "p", title: "", startedAt: now.addingTimeInterval(-4 * 3600),
                        lastActivity: now.addingTimeInterval(-3.5 * 3600))
        XCTAssertEqual(Health.of(s, thresholds: Thresholds(), now: now), .stale)
        XCTAssertEqual(Format.advice(.stale, session: s, now: now), "Waiting on you for 3h 30m")
    }

    func testDurationFormat() {
        XCTAssertEqual(Format.duration(20), "now")
        XCTAssertEqual(Format.duration(42 * 60), "42m")
        XCTAssertEqual(Format.duration(110 * 60), "1h 50m")
        XCTAssertEqual(Format.duration(21.5 * 3600), "21h")
        XCTAssertEqual(Format.duration(76 * 3600), "3d 4h")
    }

    func testQuoting() {
        XCTAssertEqual(TerminalBridge.quoted(#"say "hi" \ there"#), #""say \"hi\" \\ there""#)
        XCTAssertEqual(TerminalBridge.shellQuoted("it's"), #"'it'\''s'"#)
    }

    func testShutDownIsOfferedOnEveryClaudeSessionWithHistory() {
        func session(_ kind: SessionKind, history: Bool) -> Session {
            Session(slot: 1, windowID: 1, tty: "t", kind: kind, activity: .yourTurn, project: "p",
                    title: "", hasHistory: history)
        }
        XCTAssertEqual(session(.claude, history: true).closeAction(health: .ok), .shutDown)
        XCTAssertEqual(session(.claude, history: true).closeAction(health: .overdue), .shutDown)
        XCTAssertEqual(session(.claude, history: true).closeAction(health: .ok, locked: true), .putAway,
                       "a locked session is put away but its window stays")
        XCTAssertNil(session(.claude, history: false).closeAction(health: .ok))
        XCTAssertEqual(session(.claude, history: false).closeAction(health: .closeOut), .close,
                       "an old session with nothing in it is closed, not put away")
        XCTAssertNil(session(.shell, history: false).closeAction(health: .ok))
        XCTAssertEqual(session(.shell, history: false).closeAction(health: .overdue), .close)
    }

    func testLaunchCommand() {
        XCTAssertEqual(LaunchOptions().command, "claude --dangerously-skip-permissions")
        XCTAssertEqual(LaunchOptions(permission: .standard).command, "claude")
        let custom = LaunchOptions(permission: .auto, model: "opus", effort: "xhigh", continueLast: true,
                                   name: "Portal work", extraFlags: " --verbose ", prompt: "what's next?")
        XCTAssertEqual(custom.command,
                       #"claude --permission-mode auto --model 'opus' --effort xhigh --continue --name 'Portal work' --verbose 'what'\''s next?'"#)
    }

    // MARK: History and reopening

    private func claude(_ id: String, tty: String, cwd: String, title: String = "", history: Bool = true) -> Session {
        Session(slot: 1, windowID: 1, tty: tty, kind: .claude, activity: .yourTurn, project: "p",
                title: title, cwd: cwd, pid: 1, sessionID: id, hasHistory: history)
    }

    func testHistoryRemembersSessionsAndListsThemOnceClosed() {
        var history = History()
        let t0 = Date(timeIntervalSince1970: 2_000_000)
        let none: (String) -> Data? = { _ in nil }
        XCTAssertTrue(history.observe([claude("a", tty: "t1", cwd: "/x/Alpha", title: "First"),
                                       claude("b", tty: "t2", cwd: "/x/Beta"),
                                       claude("c", tty: "t3", cwd: "/x/Empty", history: false)],
                                      now: t0, bookmark: none))
        XCTAssertEqual(history.sessions.map(\.id), ["a", "b"], "a session nothing was said in is not worth reopening")
        XCTAssertTrue(history.closed(now: t0).isEmpty)
        XCTAssertFalse(history.observe([claude("a", tty: "t1", cwd: "/x/Alpha", title: "First"),
                                        claude("b", tty: "t2", cwd: "/x/Beta")], now: t0 + 2, bookmark: none),
                       "nothing new, nothing to save")

        // b closes without ever being named: its title is looked up from the transcript.
        XCTAssertTrue(history.observe([claude("a", tty: "t1", cwd: "/x/Alpha", title: "First")], now: t0 + 4,
                                      bookmark: none, title: { $0 == "b" ? "Found in transcript" : nil }))
        XCTAssertTrue(history.closed(now: t0 + 5).isEmpty, "a tab gone for a moment is not listed yet")
        let closed = history.closed(now: t0 + 10)
        XCTAssertEqual(closed.map(\.id), ["b"])
        XCTAssertEqual(closed[0].title, "Found in transcript")
        XCTAssertEqual(closed[0].project, "Beta")
        XCTAssertEqual(closed[0].resumeCommand(base: "claude --dangerously-skip-permissions"),
                       "claude --dangerously-skip-permissions --resume 'b'")

        // Reopened somewhere else: it is live again, and remembered at the new place.
        XCTAssertTrue(history.observe([claude("a", tty: "t1", cwd: "/x/Alpha", title: "First"),
                                       claude("b", tty: "t9", cwd: "/y/Beta")], now: t0 + 20, bookmark: none))
        XCTAssertTrue(history.closed(now: t0 + 30).isEmpty)
        XCTAssertEqual(history.sessions.first { $0.id == "b" }?.folder.path, "/y/Beta")
    }

    func testSessionsThatWentDownTogetherAreOfferedAsOne() {
        var history = History()
        let t0 = Date(timeIntervalSince1970: 2_000_000)
        let none: (String) -> Data? = { _ in nil }
        let all = ["a", "b", "c", "d"].map { claude($0, tty: "t" + $0, cwd: "/x/" + $0) }
        _ = history.observe(all, now: t0, bookmark: none)
        _ = history.observe(Array(all.dropFirst()), now: t0 + 100, bookmark: none)   // a closed by hand
        XCTAssertTrue(history.interrupted(now: t0 + 200).isEmpty, "one session closing is not an interruption")
        _ = history.observe(Array(all.dropFirst()), now: t0 + 1000, bookmark: none)
        _ = history.observe([all[1]], now: t0 + 1002, bookmark: none)                // c and d vanish together
        history.markPutAway(id: "d", report: "Everything is put away.")
        XCTAssertTrue(history.interrupted(now: t0 + 1100).isEmpty, "a session that was put away was not interrupted")
        _ = history.observe([], now: t0 + 1010, bookmark: none)                      // then b, moments later
        XCTAssertEqual(Set(history.interrupted(now: t0 + 1100).map(\.id)), ["b", "c"])
        XCTAssertTrue(history.interrupted(now: t0 + 1100 + 90_000).isEmpty, "not offered a day later")
        XCTAssertEqual(history.closed(now: t0 + 1100).first { $0.id == "d" }?.report, "Everything is put away.")
    }

    func testHistoryKeepsOpenSessionsWhenItTrims() {
        var history = History()
        let t0 = Date(timeIntervalSince1970: 2_000_000)
        let none: (String) -> Data? = { _ in nil }
        for n in 0..<(History.sessionLimit + 10) {
            _ = history.observe([claude("keep", tty: "t0", cwd: "/x/keep"), claude("s\(n)", tty: "t1", cwd: "/x/\(n)")],
                                now: t0 + Double(n * 10), bookmark: none)
        }
        XCTAssertEqual(history.sessions.count, History.sessionLimit)
        XCTAssertTrue(history.sessions.contains { $0.id == "keep" })
        XCTAssertFalse(history.sessions.contains { $0.id == "s0" }, "the oldest closed session goes first")
    }

    func testRememberedFoldersFollowAMove() {
        var history = History(sessions: [PastSession(id: "a", folder: FolderRef(path: "/old/Repo"),
                                                     lastSeen: Date(), closedAt: Date()),
                                         PastSession(id: "live", folder: FolderRef(path: "/old/Repo"), lastSeen: Date())],
                              folders: [FolderRef(path: "/old/Repo"), FolderRef(path: "/gone"), FolderRef(path: "/new/Repo")])
        let result = history.refreshPaths(resolve: { ref in
            switch ref.path {
            case "/old/Repo": return .moved("/new/Repo")
            case "/gone": return .missing
            default: return .same
            }
        }, bookmark: { Data($0.utf8) })
        XCTAssertTrue(result.changed)
        XCTAssertEqual(result.missing, ["/gone"])
        XCTAssertEqual(history.folders.map(\.path), ["/new/Repo", "/gone"], "the moved folder is not listed twice")
        XCTAssertEqual(history.sessions[0].folder, FolderRef(path: "/new/Repo", bookmark: Data("/new/Repo".utf8)))
        XCTAssertEqual(history.sessions[1].folder.path, "/old/Repo", "an open session is left alone")
    }

    func testABookmarkFindsAFolderThatWasMovedAndRenamed() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("terminapro-test-\(UUID().uuidString)")
        let old = base.appendingPathComponent("Projects/Repo"), new = base.appendingPathComponent("Archive/Renamed")
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        try fm.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let ref = FolderRef(path: old.path, bookmark: try XCTUnwrap(FolderResolver.bookmark(for: old.path)))
        XCTAssertEqual(FolderResolver.resolve(ref), .same)
        try fm.moveItem(at: old, to: new)
        guard case .moved(let found) = FolderResolver.resolve(ref) else { return XCTFail("the move was not followed") }
        XCTAssertEqual(URL(fileURLWithPath: found).resolvingSymlinksInPath().path, new.resolvingSymlinksInPath().path)
        XCTAssertEqual(FolderResolver.resolve(FolderRef(path: old.path)), .missing, "without a bookmark there is nothing to follow")
        try fm.removeItem(at: new)
        XCTAssertEqual(FolderResolver.resolve(ref), .missing)
    }

    // MARK: Shut down

    private func line(_ type: String, _ content: String, at: String, stop: String? = nil, tool: Bool = false,
                      extra: String = "") -> String {
        let text = content.replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
        let body: String
        if type == "user" {
            body = #"{"role":"user","content":"\#(text)"}"#
        } else {
            let block = tool ? #"{"type":"tool_use","name":"Bash","input":{}}"# : #"{"type":"text","text":"\#(text)"}"#
            body = #"{"role":"assistant","stop_reason":\#(stop.map { "\"\($0)\"" } ?? "null"),"content":[\#(block)]}"#
        }
        return #"{"isSidechain":false,\#(extra)"type":"\#(type)","timestamp":"\#(at)","message":\#(body)}"#
    }

    func testTranscriptProgress() {
        let since = ISO8601DateFormatter().date(from: "2026-11-21T14:00:00Z")!
        let phrase = "let's put things away"
        func progress(_ lines: [String]) -> TranscriptProgress {
            Transcript.progress(jsonLines: Data(lines.joined(separator: "\n").utf8), phrase: phrase, since: since)
        }
        let before = line("assistant", "Everything is put away. (an earlier time)", at: "2026-11-21T13:00:00.000Z", stop: "end_turn")
        let asked = line("user", "Let's put things away", at: "2026-11-21T14:00:01.500Z")
        let tool = line("assistant", "", at: "2026-11-21T14:00:05.000Z", stop: "tool_use", tool: true)
        let result = #"{"isSidechain":false,"type":"user","timestamp":"2026-11-21T14:00:06.000Z","message":{"role":"user","content":[{"type":"tool_result","content":"ok"}]}}"#
        let done = line("assistant", "Everything is put away.\n\n**Needs you**: nothing.", at: "2026-11-21T14:03:00.000Z", stop: "end_turn")

        XCTAssertEqual(progress([before]), .notStarted, "an older closing message does not count")
        XCTAssertEqual(progress([before, asked]), .inProgress)
        XCTAssertEqual(progress([before, asked, tool, result]), .inProgress)
        XCTAssertEqual(progress([before, asked, tool, result, done, #"{"type":"system","subtype":"turn_duration"}"#, "{half a li"]),
                       .finished("Everything is put away.\n\n**Needs you**: nothing."))
        XCTAssertEqual(progress([asked, done, tool]), .inProgress, "a stop hook sent Claude back to work")
        let sidechain = line("assistant", "Everything is put away.", at: "2026-11-21T14:01:00.000Z", stop: "end_turn")
            .replacingOccurrences(of: #""isSidechain":false"#, with: #""isSidechain":true"#)
        XCTAssertEqual(progress([asked, sidechain]), .inProgress, "a subagent finishing is not the session finishing")
        let stale = line("user", phrase, at: "2026-11-21T09:00:00.000Z")
        XCTAssertEqual(progress([stale, done]), .notStarted, "the phrase from this morning is not this request")
    }

    func testTranscriptTitle() {
        let named = #"{"type":"ai-title","aiTitle":"Sidebar shutdown button","sessionId":"x"}"#
        let meta = line("user", "[Image: original 700x2880]", at: "2026-11-21T14:00:00.000Z", extra: #""isMeta":true,"#)
        let command = line("user", "<command-name>/clear</command-name>", at: "2026-11-21T14:00:00.000Z")
        let asked = line("user", "Add a shutdown button\nand more", at: "2026-11-21T14:00:01.000Z")
        let head = Data([meta, command, asked].joined(separator: "\n").utf8)
        XCTAssertEqual(Transcript.title(head: head, tail: Data(named.utf8)), "Sidebar shutdown button")
        XCTAssertEqual(Transcript.title(head: head, tail: Data()), "Add a shutdown button")
        XCTAssertNil(Transcript.title(head: Data(), tail: Data()))
    }

    func testShutdownWaitsForTheCloseOutThenEnds() {
        let t0 = Date(timeIntervalSince1970: 3_000_000)
        var state = ShutdownState(sessionID: "s", requestedAt: t0, phrase: "let's put things away")
        var session = claude("s", tty: "t1", cwd: "/x/A")
        let marker = "Everything is put away"
        var reads = 0
        func step(_ at: TimeInterval, _ progress: TranscriptProgress) -> ShutdownPolicy.Step {
            ShutdownPolicy.next(&state, session: session, marker: marker, now: t0 + at) { reads += 1; return progress }
        }

        // The phrase has just been typed; Claude has not picked it up yet.
        XCTAssertEqual(step(1, .notStarted), .wait)
        XCTAssertEqual(step(7, .notStarted), .wait)
        session.activity = .working
        XCTAssertEqual(step(10, .inProgress), .wait)
        XCTAssertEqual(step(300, .inProgress), .wait)
        let readsWhileWorking = reads
        // It comes to rest. The transcript is not trusted until it has stayed at rest.
        session.activity = .yourTurn
        XCTAssertEqual(step(400, .finished("Everything is put away.")), .wait)
        XCTAssertEqual(reads, readsWhileWorking, "the transcript is not read while Claude works or has only just stopped")
        XCTAssertEqual(step(402, .finished("Everything is put away.")), .wait)
        XCTAssertEqual(step(406, .finished("everything is PUT AWAY. Needs you: nothing")),
                       .end(report: "everything is PUT AWAY. Needs you: nothing"))
    }

    func testShutdownLeavesTheSessionOpenWhenItIsNotSure() {
        let t0 = Date(timeIntervalSince1970: 3_000_000)
        let session = claude("s", tty: "t1", cwd: "/x/A")
        func run(_ progress: TranscriptProgress, at: TimeInterval, marker: String = "Everything is put away",
                 session: Session? = nil, state: ShutdownState? = nil) -> ShutdownPolicy.Step {
            var state = state ?? ShutdownState(sessionID: "s", requestedAt: t0, phrase: "x", restSince: t0)
            return ShutdownPolicy.next(&state, session: session ?? self.claude("s", tty: "t1", cwd: "/x/A"),
                                       marker: marker, now: t0 + at) { progress }
        }
        guard case .stop = run(.finished("I could not push. What should I do?"), at: 30) else {
            return XCTFail("a reply without the marker must not close the window")
        }
        XCTAssertEqual(run(.finished("Anything at all."), at: 30, marker: "  "), .end(report: "Anything at all."),
                       "with no marker set, any finished reply closes")
        XCTAssertEqual(run(.inProgress, at: 60), .wait)
        guard case .stop = run(.inProgress, at: 200) else { return XCTFail("Claude asking a question must stop the shutdown") }
        XCTAssertEqual(run(.notStarted, at: 20), .wait)
        guard case .stop = run(.notStarted, at: 60) else { return XCTFail("a phrase that never arrived must stop it") }
        var cleared = session
        cleared.sessionID = "other"
        guard case .stop = run(.finished("Everything is put away"), at: 30, session: cleared) else {
            return XCTFail("a different conversation must not be closed")
        }
        var working = session
        working.activity = .working
        guard case .stop = run(.inProgress, at: 4000, session: working) else { return XCTFail("an hour is the limit") }
        let stopped = ShutdownState(sessionID: "s", requestedAt: t0, phrase: "x", restSince: t0, problem: "left open")
        XCTAssertEqual(run(.finished("Everything is put away"), at: 30, state: stopped), .wait,
                       "once stopped, it stays stopped until the person decides")
    }
}

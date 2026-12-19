import AppKit
import Foundation

public enum BridgeError: Error, Equatable {
    /// macOS has not been told TerminaPro may control Terminal.
    case notAuthorized
    case timedOut
    case failed(String)
}

/// A window frame in AppleScript's terms: points from the top-left of the main display.
public struct StageFrame: Equatable, Sendable {
    public var left: Int
    public var top: Int
    public var right: Int
    public var bottom: Int

    public init(left: Int, top: Int, right: Int, bottom: Int) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    var literal: String { "{\(left), \(top), \(right), \(bottom)}" }
}

/// Everything TerminaPro asks of Terminal goes through here, as AppleScript.
public enum TerminalBridge {
    public static let terminalBundleID = "com.apple.Terminal"

    public static var isTerminalRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: terminalBundleID).isEmpty
    }

    public static func run(_ script: String, timeout: TimeInterval = 8) throws -> String {
        try ScriptHost.shared.run(script, timeout: timeout)
    }

    static func quoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    public static let listScript = """
    set fs to (ASCII character 31)
    set out to ""
    tell application "Terminal"
        set frontID to -1
        try
            set frontID to id of front window
        end try
        repeat with w in windows
            try
                set wid to id of w
                set mini to miniaturized of w
                set wname to name of w
                repeat with t in tabs of w
                    set out to out & wid & fs & (tty of t) & fs & (busy of t) & fs & (selected of t) & fs & mini & fs & (wid = frontID) & fs & (custom title of t) & fs & wname & linefeed
                end repeat
            end try
        end repeat
    end tell
    return out
    """

    /// Every tab of every Terminal window. Empty when Terminal is not running; this never
    /// launches it.
    public static func listTabs() throws -> [TerminalTab] {
        guard isTerminalRunning else { return [] }
        return TerminalTab.parse(try run(listScript))
    }

    private static func selectTab(tty: String) -> String {
        """
                repeat with t in tabs of w
                    if tty of t is \(quoted("/dev/" + tty)) then set selected tab of w to t
                end repeat
        """
    }

    private static func minimizeLines(_ windowIDs: [Int]) -> String {
        windowIDs.map { id in
            """
                try
                    if not (miniaturized of window id \(id)) then set miniaturized of window id \(id) to true
                end try
            """
        }.joined(separator: "\n")
    }

    private static func placeLines(_ windows: [Int: StageFrame]) -> String {
        windows.sorted { $0.key < $1.key }.map { id, frame in
            """
                try
                    if bounds of window id \(id) is not \(frame.literal) then set bounds of window id \(id) to \(frame.literal)
                end try
            """
        }.joined(separator: "\n")
    }

    /// Brings one session to the front, optionally moving its window onto the stage, then
    /// minimizes the windows listed in `minimize` and moves those in `place`.
    public static func jump(windowID: Int, tty: String, stage: StageFrame?, minimize: [Int] = [],
                            place: [Int: StageFrame] = [:]) throws {
        let move = stage.map { "set bounds of w to \($0.literal)" } ?? ""
        _ = try run("""
        tell application "Terminal"
            set w to window id \(windowID)
            if miniaturized of w then set miniaturized of w to false
        \(selectTab(tty: tty))
            \(move)
            set frontmost of w to true
            activate
        \(minimizeLines(minimize.filter { $0 != windowID }))
        \(placeLines(place))
        end tell
        """)
    }

    public enum Standing: String, Sendable { case front = "in front", behind = "up but not in front", minimized, gone }

    /// Where a window is now.
    public static func standing(windowID: Int) throws -> Standing {
        let answer = try run("""
        tell application "Terminal"
            if not (exists window id \(windowID)) then return "gone"
            if miniaturized of window id \(windowID) then return "minimized"
            if id of front window is \(windowID) then return "in front"
            return "up but not in front"
        end tell
        """)
        return Standing(rawValue: answer) ?? .gone
    }

    /// Moves each window that is still where it was put. Terminal may round a size, so a
    /// point or two either way counts as the same place.
    public static func move(_ moves: [WindowMove]) throws {
        let lines = moves.filter { $0.from != $0.to }.map { move in
            """
                try
                    set b to bounds of window id \(move.windowID)
                    set f to \(move.from.literal)
                    set same to not (miniaturized of window id \(move.windowID))
                    repeat with i from 1 to 4
                        set d to (item i of b) - (item i of f)
                        if d > 2 or d < -2 then set same to false
                    end repeat
                    if same then set bounds of window id \(move.windowID) to \(move.to.literal)
                end try
            """
        }
        guard !lines.isEmpty else { return }
        _ = try run("tell application \"Terminal\"\n\(lines.joined(separator: "\n"))\nend tell")
    }

    /// Stacks the given windows on the stage, so only the front one shows.
    public static func tidy(windowIDs: [Int], stage: StageFrame) throws {
        guard !windowIDs.isEmpty else { return }
        let lines = windowIDs.map { id in
            """
                try
                    if miniaturized of window id \(id) then set miniaturized of window id \(id) to false
                    set bounds of window id \(id) to \(stage.literal)
                end try
            """
        }.joined(separator: "\n")
        _ = try run("tell application \"Terminal\"\n\(lines)\nend tell")
    }

    /// Types a line into the session on `tty`, as if the person had typed it and pressed Return.
    public static func send(text: String, tty: String) throws {
        _ = try run("""
        tell application "Terminal"
            repeat with w in windows
                repeat with t in tabs of w
                    if tty of t is \(quoted("/dev/" + tty)) then
                        do script \(quoted(text)) in t
                        return
                    end if
                end repeat
            end repeat
        end tell
        """)
    }

    /// Types a line into a Claude session and makes sure it is submitted. Claude Code can
    /// take a line that arrives all at once for a paste and keep the Return as part of the
    /// text, leaving it sitting in the prompt. A second Return on its own submits it, and
    /// does nothing if the first one already did.
    public static func submit(text: String, tty: String) throws {
        try send(text: text, tty: tty)
        usleep(300_000)
        try send(text: "", tty: tty)
    }

    static func windowIDs() -> [Int] {
        guard isTerminalRunning,
              let out = try? run("""
              set AppleScript's text item delimiters to ","
              tell application "Terminal" to set ids to id of windows
              return ids as text
              """) else { return [] }
        return out.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
    }

    /// Has Terminal itself open a window in `directory`, and returns that window's id.
    ///
    /// A window made with `do script` belongs, as far as macOS privacy goes, to the app that
    /// asked for it: everything run in it answers to TerminaPro rather than Terminal. Such a
    /// session cannot read a file dropped onto its window from somewhere protected (a
    /// screenshot dragged from its thumbnail, for one), because the drop gave the access to
    /// Terminal. A window Terminal opens for a folder answers to Terminal, like one opened
    /// by hand.
    static func openWindow(directory: String) -> Int? {
        let before = Set(windowIDs())
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-a", "Terminal", directory]
        open.standardOutput = FileHandle.nullDevice
        open.standardError = FileHandle.nullDevice
        guard (try? open.run()) != nil else { return nil }
        open.waitUntilExit()
        guard open.terminationStatus == 0 else { return nil }
        for _ in 0..<40 {
            usleep(150_000)
            // Front to back, so the newest comes first.
            if let made = windowIDs().first(where: { !before.contains($0) }) { return made }
        }
        return nil
    }

    /// Opens a new window in `directory` and runs `command` there. `profile` is the Terminal
    /// profile it should have; nil for the usual one.
    public static func newSession(directory: String, command: String, stage: StageFrame?,
                                  minimize: [Int] = [], place: [Int: StageFrame] = [:],
                                  profile: String? = nil) throws {
        let dress = profile.map {
            """
                    try
                        set current settings of t to settings set \(quoted($0))
                    end try
            """
        } ?? ""
        let line = "cd " + shellQuoted(directory) + (command.isEmpty ? "" : " && " + command)
        if let id = openWindow(directory: directory) {
            let move = stage.map { "set bounds of window id \(id) to \($0.literal)" } ?? ""
            // Wait for the shell's prompt, so the line is typed once and not echoed twice.
            _ = try run("""
            tell application "Terminal"
                set t to selected tab of window id \(id)
                repeat 30 times
                    if not (busy of t) then exit repeat
                    delay 0.1
                end repeat
            \(dress)
                do script \(quoted(line)) in t
                \(move)
                set frontmost of window id \(id) to true
                activate
            \(minimizeLines(minimize.filter { $0 != id }))
            \(placeLines(place))
            end tell
            """)
            return
        }
        // Terminal would not open the folder itself. A window that works for everything
        // but dropped files is better than none.
        let move = stage.map { "set bounds of front window to \($0.literal)" } ?? ""
        _ = try run("""
        tell application "Terminal"
            set t to do script \(quoted(line))
        \(dress)
            \(move)
            activate
        \(minimizeLines(minimize))
        \(placeLines(place))
        end tell
        """)
    }

    // MARK: Profiles

    /// The profiles in Terminal's settings, by name.
    public static func profiles() throws -> [String] {
        guard isTerminalRunning else { return [] }
        return try run("""
        set AppleScript's text item delimiters to linefeed
        tell application "Terminal" to set found to name of every settings set
        return found as text
        """).split(separator: "\n").map(String.init)
    }

    /// Puts a tab on another profile and keeps its window the size it was. Nil stands for
    /// the profile Terminal opens new windows with, which is also where a tab ends up if
    /// the named one has been deleted. Returns the profile the tab had.
    @discardableResult
    public static func setProfile(_ name: String?, windowID: Int, tty: String) throws -> String {
        let change = name.map {
            """
                            try
                                set current settings of t to settings set \(quoted($0))
                            on error
                                set current settings of t to default settings
                            end try
            """
        } ?? "                set current settings of t to default settings"
        return try run("""
        tell application "Terminal"
            set w to window id \(windowID)
            repeat with t in tabs of w
                if tty of t is \(quoted("/dev/" + tty)) then
                    set had to name of current settings of t
                    set b to bounds of w
        \(change)
                    if bounds of w is not b then set bounds of w to b
                    return had
                end if
            end repeat
        end tell
        error "That session is no longer open."
        """)
    }

    /// Adds a profile file to Terminal's settings, replacing the profile of that name. Tabs
    /// that were using the old one fall back to the default.
    ///
    /// Terminal only takes a profile in by opening a window with it, so one appears for a
    /// moment and is closed again.
    static func importProfile(_ file: URL, name: String) throws {
        _ = try run("""
        tell application "Terminal"
            if exists settings set \(quoted(name)) then delete settings set \(quoted(name))
        end tell
        """)
        let before = windowIDs()
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-g", "-a", "Terminal", file.path]
        open.standardOutput = FileHandle.nullDevice
        open.standardError = FileHandle.nullDevice
        try open.run()
        open.waitUntilExit()
        for _ in 0..<40 {
            usleep(100_000)
            guard let made = windowIDs().first(where: { !before.contains($0) }) else { continue }
            let back = before.first.map { "try\nset frontmost of window id \($0) to true\nend try" } ?? ""
            _ = try run("""
            tell application "Terminal"
                \(back)
                repeat 40 times
                    if not (busy of selected tab of window id \(made)) then exit repeat
                    delay 0.1
                end repeat
                close window id \(made)
            end tell
            """)
            guard try profiles().contains(name) else { break }
            return
        }
        throw BridgeError.failed("Terminal did not take the style \(name).")
    }

    /// Asks Terminal to close a window. Terminal shows its own confirmation if something is running.
    public static func close(windowID: Int) throws {
        _ = try run("tell application \"Terminal\" to close window id \(windowID)")
    }

    public static func shellQuoted(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public static func processTable() -> [ProcInfo] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-Awwo", "pid=,tty=,lstart=,command="]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return ProcInfo.parse(String(data: data, encoding: .utf8) ?? "")
    }
}

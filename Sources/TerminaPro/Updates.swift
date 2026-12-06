import Foundation

/// What the app knows about its own version and the updater that keeps it current.
/// The updating itself is done by scripts/update.sh, run by a LaunchAgent.
enum Updates {
    static let agentLabel = "com.nublear.terminapro.update"

    private static var stateFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/TerminaPro")
    }

    /// "Version 0.2.0 (a1b2c3d)"
    static var versionLine: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let commit = info["TerminaProCommit"] as? String ?? "unknown"
        let short = commit.hasSuffix("-dirty") ? String(commit.prefix(7)) + ", built by hand" : String(commit.prefix(7))
        return "Version \(version) (\(short))"
    }

    static var isSetUp: Bool {
        FileManager.default.fileExists(atPath: stateFolder.appendingPathComponent("role").path)
    }

    /// The last thing the updater did, in plain words.
    static var statusLine: String {
        guard isSetUp else { return "Automatic updates are not set up on this Mac." }
        let role = (try? String(contentsOf: stateFolder.appendingPathComponent("role"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "consumer"
        let checked = (try? String(contentsOf: stateFolder.appendingPathComponent("last-check"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let who = role == "builder" ? "This Mac builds and publishes updates." : "This Mac installs published updates."
        return who + (checked.map { " Last checked \($0)." } ?? " Not checked yet.")
    }

    static func checkNow() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        task.arguments = ["kickstart", "gui/\(getuid())/\(agentLabel)"]
        try? task.run()
    }
}

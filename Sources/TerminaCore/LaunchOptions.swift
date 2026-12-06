import Foundation

/// The choices offered when starting a custom Claude session. Turned into a `claude` command line.
public struct LaunchOptions: Codable, Equatable, Sendable {
    public enum Permission: String, Codable, CaseIterable, Sendable {
        /// `--dangerously-skip-permissions`
        case skip
        /// `--permission-mode auto`
        case auto
        /// `--permission-mode acceptEdits`
        case acceptEdits
        /// No flag: whatever Claude Code is set to by default.
        case standard

        public var label: String {
            switch self {
            case .skip: return "Skip permission checks"
            case .auto: return "Auto mode"
            case .acceptEdits: return "Accept edits"
            case .standard: return "Claude Code's default"
            }
        }
    }

    public var permission: Permission
    /// A model alias or full id. Empty means Claude Code's default.
    public var model: String
    /// low, medium, high, xhigh or max. Empty means the default.
    public var effort: String
    public var continueLast: Bool
    public var name: String
    /// Anything else to add to the command, typed as it would be in a shell.
    public var extraFlags: String
    /// Sent as the first message when not empty.
    public var prompt: String

    public init(permission: Permission = .skip, model: String = "", effort: String = "",
                continueLast: Bool = false, name: String = "", extraFlags: String = "",
                prompt: String = "") {
        self.permission = permission
        self.model = model
        self.effort = effort
        self.continueLast = continueLast
        self.name = name
        self.extraFlags = extraFlags
        self.prompt = prompt
    }

    public static let models = ["fable", "opus", "sonnet", "haiku"]
    public static let efforts = ["low", "medium", "high", "xhigh", "max"]

    public var command: String {
        var parts = ["claude"]
        switch permission {
        case .skip: parts.append("--dangerously-skip-permissions")
        case .auto: parts.append("--permission-mode auto")
        case .acceptEdits: parts.append("--permission-mode acceptEdits")
        case .standard: break
        }
        let model = model.trimmingCharacters(in: .whitespaces)
        if !model.isEmpty { parts.append("--model " + TerminalBridge.shellQuoted(model)) }
        if !effort.isEmpty { parts.append("--effort " + effort) }
        if continueLast { parts.append("--continue") }
        let name = name.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { parts.append("--name " + TerminalBridge.shellQuoted(name)) }
        let extra = extraFlags.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty { parts.append(extra) }
        let prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !prompt.isEmpty { parts.append(TerminalBridge.shellQuoted(prompt)) }
        return parts.joined(separator: " ")
    }
}

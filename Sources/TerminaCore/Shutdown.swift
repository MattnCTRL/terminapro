import Foundation

/// A shutdown in progress: the close-out phrase has been sent, and the window closes once
/// Claude has finished putting things away.
public struct ShutdownState: Codable, Equatable, Sendable {
    public var sessionID: String?
    public var requestedAt: Date
    /// The phrase that was sent, so it can be found in the transcript.
    public var phrase: String
    /// How long the transcript was when the phrase was sent. Only what follows is read.
    public var transcriptOffset: UInt64
    /// Since when the session has been at rest.
    public var restSince: Date?
    /// The window is being closed right now.
    public var ending: Bool
    /// Set when the shutdown stopped short and the session was left open for the person.
    public var problem: String?

    public init(sessionID: String?, requestedAt: Date, phrase: String, transcriptOffset: UInt64 = 0,
                restSince: Date? = nil, ending: Bool = false, problem: String? = nil) {
        self.sessionID = sessionID
        self.requestedAt = requestedAt
        self.phrase = phrase
        self.transcriptOffset = transcriptOffset
        self.restSince = restSince
        self.ending = ending
        self.problem = problem
    }
}

/// How far a session has got with the close-out, read from its transcript.
public enum TranscriptProgress: Equatable, Sendable {
    /// The phrase has not reached the conversation yet.
    case notStarted
    /// Claude is in the middle of it, or has stopped to ask something.
    case inProgress
    /// The turn ended. This is Claude's closing message.
    case finished(String)
}

public enum Transcript {
    private static let stamps: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static func texts(_ message: [String: Any]) -> (text: String, usesTool: Bool) {
        if let s = message["content"] as? String { return (s, false) }
        let blocks = message["content"] as? [[String: Any]] ?? []
        let text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }
            .joined(separator: "\n")
        return (text, blocks.contains { $0["type"] as? String == "tool_use" })
    }

    /// Reads transcript lines written since the phrase was sent.
    public static func progress(jsonLines data: Data, phrase: String, since: Date) -> TranscriptProgress {
        let wanted = phrase.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let userTag = Data(#""type":"user""#.utf8), assistantTag = Data(#""type":"assistant""#.utf8)
        var started = false
        var closing: String?
        for line in data.split(separator: 0x0A) {
            guard line.range(of: userTag) != nil || line.range(of: assistantTag) != nil,
                  let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let type = obj["type"] as? String, type == "user" || type == "assistant",
                  obj["isSidechain"] as? Bool != true, obj["isMeta"] as? Bool != true,
                  let message = obj["message"] as? [String: Any] else { continue }
            let (text, usesTool) = texts(message)
            if type == "user" {
                closing = nil
                if !started, text.lowercased().contains(wanted) {
                    let at = (obj["timestamp"] as? String).flatMap { stamps.date(from: $0) }
                    if at.map({ $0 >= since.addingTimeInterval(-15) }) ?? true { started = true }
                }
            } else if started {
                if usesTool {
                    closing = nil
                } else if !text.isEmpty, message["stop_reason"] as? String == "end_turn" {
                    closing = text
                }
            }
        }
        if !started { return .notStarted }
        return closing.map { .finished($0) } ?? .inProgress
    }

    /// Claude's name for the conversation, or failing that the first thing asked in it.
    public static func title(head: Data, tail: Data) -> String? {
        let titleTag = Data(#""type":"ai-title""#.utf8)
        for line in tail.split(separator: 0x0A).reversed() where line.range(of: titleTag) != nil {
            if let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
               let title = obj["aiTitle"] as? String, !title.isEmpty { return title }
        }
        let userTag = Data(#""type":"user""#.utf8)
        for line in head.split(separator: 0x0A) where line.range(of: userTag) != nil {
            guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  obj["type"] as? String == "user", obj["isMeta"] as? Bool != true,
                  let message = obj["message"] as? [String: Any] else { continue }
            let text = texts(message).text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty || text.hasPrefix("<") || text.hasPrefix("[") { continue }
            let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
            return String(firstLine.prefix(80))
        }
        return nil
    }
}

public enum ShutdownPolicy {
    public enum Step: Equatable, Sendable {
        case wait
        /// Close-out is done: end the session and close its window.
        case end(report: String?)
        /// Leave the session open and say why.
        case stop(String)
    }

    /// The session must sit at rest this long before its transcript is trusted.
    public static let settle: TimeInterval = 5
    public static let startLimit: TimeInterval = 45
    public static let askLimit: TimeInterval = 120
    public static let overallLimit: TimeInterval = 3600

    /// Decides what a shutdown in progress should do after a scan. `marker` is the text the
    /// closing message must contain; empty means any finished reply will do.
    public static func next(_ state: inout ShutdownState, session: Session, marker: String,
                            now: Date = Date(), progress: () -> TranscriptProgress) -> Step {
        if state.ending || state.problem != nil { return .wait }
        if session.sessionID != state.sessionID {
            return .stop("The conversation changed, so it was left open.")
        }
        if now.timeIntervalSince(state.requestedAt) > overallLimit {
            return .stop("Still not put away after an hour. Left open.")
        }
        guard session.activity == .yourTurn else {
            state.restSince = nil
            return .wait
        }
        let restSince = state.restSince ?? now
        state.restSince = restSince
        let rested = now.timeIntervalSince(restSince)
        guard rested >= settle else { return .wait }

        switch progress() {
        case .notStarted:
            return now.timeIntervalSince(state.requestedAt) > startLimit
                ? .stop("The close-out phrase never reached Claude. Left open.") : .wait
        case .inProgress:
            return rested > askLimit ? .stop("Claude stopped part-way and is waiting on you.") : .wait
        case .finished(let report):
            let marker = marker.trimmingCharacters(in: .whitespacesAndNewlines)
            if marker.isEmpty || report.localizedCaseInsensitiveContains(marker) { return .end(report: report) }
            return .stop("Claude finished without saying “\(marker)”. Left open so you can read it.")
        }
    }
}

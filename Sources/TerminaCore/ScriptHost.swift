import Foundation

/// Runs AppleScript in one long-lived `osascript` process.
///
/// Every new process that sends Terminal an Apple event costs the window server a Mach port
/// it does not get back, and macOS kills the window server, and the login session with it,
/// once it holds too many. The sidebar asks Terminal something every two seconds, so it must
/// not start a process for each question.
///
/// A separate process, rather than NSAppleScript in the app, can be killed when Terminal
/// does not answer, and keeps scripts off the app's main thread.
final class ScriptHost: @unchecked Sendable {
    static let shared = ScriptHost()

    /// The host is replaced after this many scripts, so nothing it accumulates can grow for long.
    private let scriptsPerProcess: Int
    private let lock = NSLock()
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var served = 0

    init(scriptsPerProcess: Int = 1800) {
        self.scriptsPerProcess = scriptsPerProcess
    }

    deinit { stop() }

    private struct Reply: Decodable {
        var ok: Bool
        var text: String
        var code: Int
    }

    /// Reads one JSON string per line, runs it as AppleScript and answers with one line of
    /// JSON. Ends when its input closes, so it never outlives the app.
    private static let program = """
    ObjC.import('Foundation');
    function run() {
        const me = Application.currentApplication();
        me.includeStandardAdditions = true;
        const input = $.NSFileHandle.fileHandleWithStandardInput;
        const output = $.NSFileHandle.fileHandleWithStandardOutput;
        const newline = $('\\n').dataUsingEncoding($.NSUTF8StringEncoding);
        const pending = $.NSMutableData.data;
        while (true) {
            const chunk = input.availableData;
            if (chunk.length == 0) return;
            pending.appendData(chunk);
            const end = pending.rangeOfDataOptionsRange(newline, $.NSDataSearchBackwards, $.NSMakeRange(0, pending.length));
            if (end.length == 0) continue;
            const line = ObjC.unwrap($.NSString.alloc.initWithDataEncoding(pending, $.NSUTF8StringEncoding));
            pending.setLength(0);
            let reply;
            try {
                const result = me.runScript(JSON.parse(line), { in: 'AppleScript' });
                reply = { ok: true, text: typeof result === 'string' ? result : '', code: 0 };
            } catch (error) {
                reply = { ok: false, text: String(error.message || error), code: Number(error.errorNumber || 0) };
            }
            output.writeData($(JSON.stringify(reply) + '\\n').dataUsingEncoding($.NSUTF8StringEncoding));
        }
    }
    """

    /// Runs `script` and returns its result as text; a result that is not text comes back empty.
    /// A script is never sent twice: it may already have typed into a session.
    func run(_ script: String, timeout: TimeInterval) throws -> String {
        lock.lock()
        defer { lock.unlock() }

        let encoder = JSONEncoder()
        var request = try encoder.encode(script)
        request.append(0x0A)

        if process?.isRunning != true || served >= scriptsPerProcess { try start() }
        guard let process, let input, let output else { throw BridgeError.failed("The script host did not start.") }
        served += 1

        let timedOut = Flag()
        let deadline = DispatchWorkItem {
            timedOut.set()
            kill(process.processIdentifier, SIGKILL)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
        var answer = Data()
        do {
            try input.write(contentsOf: request)
            while answer.last != 0x0A {
                let chunk = output.availableData
                if chunk.isEmpty { break }
                answer.append(chunk)
            }
        } catch {
            answer = Data()
        }
        deadline.cancel()

        guard answer.last == 0x0A, let reply = try? JSONDecoder().decode(Reply.self, from: answer) else {
            stop()
            throw timedOut.isSet ? BridgeError.timedOut : BridgeError.failed("The script host stopped.")
        }
        if timedOut.isSet { stop() }
        if reply.ok { return reply.text }
        if reply.code == -1743 {
            // Permission may be granted at any moment; a new process is sure to see it.
            stop()
            throw BridgeError.notAuthorized
        }
        throw BridgeError.failed("\(reply.text) (\(reply.code))")
    }

    /// The host's process, for tests.
    var processIdentifier: Int32? { process?.isRunning == true ? process?.processIdentifier : nil }

    private func start() throws {
        stop()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", "-e", Self.program]
        let requests = Pipe()
        let replies = Pipe()
        process.standardInput = requests
        process.standardOutput = replies
        process.standardError = FileHandle.nullDevice
        // Writing to a host that has died must be an error, not a signal that ends the app.
        _ = fcntl(requests.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
        self.process = process
        input = requests.fileHandleForWriting
        output = replies.fileHandleForReading
        served = 0
    }

    private func stop() {
        try? input?.close()
        if let process, process.isRunning { process.terminate() }
        try? output?.close()
        process = nil
        input = nil
        output = nil
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}

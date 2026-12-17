import XCTest
@testable import TerminaCore

final class ScriptHostTests: XCTestCase {
    func testReusesOneProcess() throws {
        let host = ScriptHost()
        XCTAssertEqual(try host.run("return \"one\"", timeout: 8), "one")
        let first = try XCTUnwrap(host.processIdentifier)
        for n in 0..<20 { XCTAssertEqual(try host.run("return \"\(n)\"", timeout: 8), "\(n)") }
        XCTAssertEqual(host.processIdentifier, first)
    }

    func testReplacesTheProcessAfterItsShare() throws {
        let host = ScriptHost(scriptsPerProcess: 2)
        _ = try host.run("return 1", timeout: 8)
        let first = try XCTUnwrap(host.processIdentifier)
        _ = try host.run("return 1", timeout: 8)
        XCTAssertEqual(host.processIdentifier, first)
        _ = try host.run("return 1", timeout: 8)
        XCTAssertNotEqual(host.processIdentifier, first)
    }

    func testCarriesTextUnchanged() throws {
        let text = "◐ it's \"quoted\" \\ back — 120×30\nsecond line\u{1F}field"
        XCTAssertEqual(try ScriptHost().run("return " + TerminalBridge.quoted(text), timeout: 8), text)
        let long = String(repeating: "é—x", count: 60_000)
        XCTAssertEqual(try ScriptHost().run("return " + TerminalBridge.quoted(long), timeout: 8), long)
    }

    func testErrorsAreReportedAndTheHostSurvives() throws {
        let host = ScriptHost()
        XCTAssertThrowsError(try host.run("error \"broken\" number 42", timeout: 8)) {
            XCTAssertEqual($0 as? BridgeError, .failed("broken (42)"))
        }
        XCTAssertThrowsError(try host.run("this is not a script (", timeout: 8))
        XCTAssertThrowsError(try host.run("error \"no\" number -1743", timeout: 8)) {
            XCTAssertEqual($0 as? BridgeError, .notAuthorized)
        }
        XCTAssertEqual(try host.run("return \"fine\"", timeout: 8), "fine")
    }

    func testAStuckScriptTimesOutAndTheNextOneRuns() throws {
        let host = ScriptHost()
        _ = try host.run("return 1", timeout: 8)
        let start = Date()
        XCTAssertThrowsError(try host.run("delay 30", timeout: 1)) { XCTAssertEqual($0 as? BridgeError, .timedOut) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 4)
        XCTAssertEqual(try host.run("return \"back\"", timeout: 8), "back")
    }

    func testAHostThatDiedIsReplaced() throws {
        let host = ScriptHost()
        _ = try host.run("return 1", timeout: 8)
        kill(try XCTUnwrap(host.processIdentifier), SIGKILL)
        usleep(300_000)
        XCTAssertEqual(try host.run("return \"back\"", timeout: 8), "back")
    }
}

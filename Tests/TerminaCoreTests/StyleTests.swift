import AppKit
import XCTest
@testable import TerminaCore

final class StyleTests: XCTestCase {
    private func session(_ tty: String, window: Int, _ activity: Activity, minimized: Bool = false) -> Session {
        Session(slot: 1, windowID: window, tty: tty, kind: activity == .shellBusy || activity == .shellIdle ? .shell : .claude,
                activity: activity, project: "p", title: "", miniaturized: minimized)
    }

    // MARK: Which windows stay up

    func testBusySessionsStayUpWhenAnotherIsChosen() {
        let all = [session("a", window: 1, .yourTurn), session("b", window: 2, .working), session("c", window: 3, .yourTurn),
                   session("d", window: 4, .shellBusy), session("e", window: 5, .shellIdle), session("f", window: 6, .yourTurn, minimized: true)]
        func plan(_ target: Int?, locked: Set<String> = [], keepBusy: Bool = true) -> [Int] {
            WindowPlan.toMinimize(all, choosing: target, locked: locked, keepBusy: keepBusy)
        }
        XCTAssertEqual(plan(1), [3, 5])
        XCTAssertEqual(plan(2), [1, 3, 5])
        XCTAssertEqual(plan(nil), [1, 3, 5], "a window about to open")
        XCTAssertEqual(plan(1, locked: ["c"]), [5])
        XCTAssertEqual(plan(1, keepBusy: false), [2, 3, 4, 5])
    }

    func testAWindowStaysUpIfAnyOfItsTabsIsBusy() {
        let all = [session("a", window: 1, .yourTurn), session("b", window: 2, .yourTurn), session("c", window: 2, .working)]
        XCTAssertEqual(WindowPlan.toMinimize(all, choosing: 1, locked: [], keepBusy: true), [])
        XCTAssertEqual(WindowPlan.toMinimize(all, choosing: 1, locked: [], keepBusy: false), [2])
    }

    // MARK: Choosing and undoing a look

    func testRestyle() {
        let midnight = StyleChoice.builtIn("midnight"), ocean = StyleChoice.profile("Ocean")
        XCTAssertNil(Restyle.from(nil, to: nil))
        XCTAssertEqual(Restyle.from(nil, to: midnight), .profile("TerminaPro Midnight"))
        XCTAssertEqual(Restyle.from(nil, to: ocean), .profile("Ocean"))
        let worn = AppliedStyle(windowID: 1, choice: midnight, original: "Clear Dark")
        XCTAssertNil(Restyle.from(worn, to: midnight), "done once, then left alone")
        XCTAssertEqual(Restyle.from(worn, to: ocean), .profile("Ocean"))
        XCTAssertEqual(Restyle.from(worn, to: nil), .profile("Clear Dark"), "back to what the tab had")
        XCTAssertEqual(Restyle.from(AppliedStyle(windowID: 1, choice: ocean), to: nil), .standard)
        XCTAssertNil(Restyle.from(nil, to: .builtIn("no-longer-made")))
    }

    func testChoicesAreSavedAsTextAndFoundByName() throws {
        for choice in [StyleChoice.builtIn("nubleargaming"), .profile("My: Profile")] {
            XCTAssertEqual(StyleChoice(rawValue: choice.rawValue), choice)
            XCTAssertEqual(try JSONDecoder().decode([StyleChoice].self, from: JSONEncoder().encode([choice])), [choice])
        }
        XCTAssertEqual(StyleChoice.find("Nublear Gaming", profiles: []), .builtIn("nubleargaming"))
        XCTAssertEqual(StyleChoice.find("ocean", profiles: ["Pro", "Ocean"]), .profile("Ocean"))
        XCTAssertNil(StyleChoice.find("nothing", profiles: ["Pro"]))
        XCTAssertEqual(Set(TerminalStyle.builtIn.map(\.id)).count, TerminalStyle.builtIn.count)
        XCTAssertEqual(Set(TerminalStyle.builtIn.map(\.profileName)).count, TerminalStyle.builtIn.count)
    }

    func testHistoryReadsFilesSavedBeforeStyles() throws {
        let old = #"{"folders":[{"path":"/a"}],"sessions":[]}"#
        var history = try JSONDecoder().decode(History.self, from: Data(old.utf8))
        XCTAssertEqual(history.folders.map(\.path), ["/a"])
        XCTAssertEqual(history.styles, [])
        history.setStyle(.builtIn("ink"), for: "/a", bookmark: { _ in nil })
        history.setStyle(.builtIn("julia"), for: "/a", bookmark: { _ in nil })
        let back = try JSONDecoder().decode(History.self, from: JSONEncoder().encode(history))
        XCTAssertEqual(back.style(for: "/a"), .builtIn("julia"))
        XCTAssertNil(back.style(for: "/a/inside"), "a style belongs to one folder")
        history.setStyle(nil, for: "/a")
        XCTAssertEqual(history.styles, [])
    }

    func testAStyleFollowsItsFolderButNotFromUnderAnOpenSession() {
        func moved(_ ref: FolderRef) -> FolderResolver.Resolution { ref.path == "/old" ? .moved("/new") : .same }
        var history = History(styles: [ProjectStyle(folder: FolderRef(path: "/old"), choice: .builtIn("ink"))])
        XCTAssertTrue(history.refreshPaths(resolve: moved, bookmark: { _ in nil }).changed)
        XCTAssertEqual(history.style(for: "/new"), .builtIn("ink"))

        history = History(sessions: [PastSession(id: "a", folder: FolderRef(path: "/old"), lastSeen: Date())],
                          styles: [ProjectStyle(folder: FolderRef(path: "/old"), choice: .builtIn("ink"))])
        _ = history.refreshPaths(resolve: moved, bookmark: { _ in nil })
        XCTAssertEqual(history.style(for: "/old"), .builtIn("ink"))
    }

    // MARK: Pins

    func testAPinAlwaysHasItsLastConversation() throws {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        func closed(_ id: String, _ folder: String, _ at: TimeInterval) -> PastSession {
            PastSession(id: id, folder: FolderRef(path: folder), lastSeen: t0 + at, closedAt: t0 + at)
        }
        var history = History(sessions: [closed("old", "/pin", 1), closed("last", "/pin", 2)]
                                + (0..<70).map { closed("n\($0)", "/other", 10 + Double($0)) })
        history.setPinned(true, "/pin", bookmark: { _ in nil })
        history.setPinned(true, "/pin", bookmark: { _ in nil })
        XCTAssertEqual(history.pins.map(\.path), ["/pin"])
        _ = history.observe([], now: t0 + 1000, bookmark: { _ in nil })
        XCTAssertEqual(history.latest(in: "/pin")?.id, "last", "kept past the limit")
        XCTAssertFalse(history.sessions.contains { $0.id == "old" })
        history.clearClosed()
        XCTAssertEqual(history.sessions.map(\.id), ["last"], "clearing the list leaves the pin its conversation")
        let back = try JSONDecoder().decode(History.self, from: JSONEncoder().encode(history))
        XCTAssertTrue(back.isPinned("/pin"))
        _ = history.refreshPaths(resolve: { $0.path == "/pin" ? .moved("/moved") : .same }, bookmark: { _ in nil })
        XCTAssertEqual(history.pins.map(\.path), ["/moved"])
        XCTAssertEqual(history.latest(in: "/moved")?.id, "last")
        history.setPinned(false, "/moved")
        XCTAssertEqual(history.pins, [])
    }

    // MARK: The styles themselves

    func testTextIsReadableOnEveryPixelOfTheArtwork() throws {
        for style in TerminalStyle.builtIn {
            let image = try XCTUnwrap(StyleArt.image(for: style, scale: 0.5), style.name)
            let data = try XCTUnwrap(image.dataProvider?.data as Data?)
            var brightest = 0.0
            for i in stride(from: 0, to: data.count - 3, by: 4) {
                brightest = max(brightest, StyleColor.luminance(Double(data[i]) / 255, Double(data[i + 1]) / 255, Double(data[i + 2]) / 255))
            }
            for (what, color, least) in [("text", style.text, 7.0), ("bold", style.bold, 7), ("cursor", style.accent, 3)] {
                XCTAssertGreaterThanOrEqual(StyleColor.contrast(color.luminance, brightest), least, "\(style.name) \(what)")
            }
            for (key, color) in TerminalStyle.palette where key != "ANSIBlackColor" {
                XCTAssertGreaterThanOrEqual(StyleColor.contrast(color.luminance, brightest), 4.5, "\(style.name) \(key)")
            }
        }
    }

    func testArtworkIsTheSameEveryTime() throws {
        for style in TerminalStyle.builtIn where style.art != .plain {
            let first = StyleArt.image(for: style, scale: 0.25)?.dataProvider?.data as Data?
            let second = StyleArt.image(for: style, scale: 0.25)?.dataProvider?.data as Data?
            XCTAssertNotNil(first)
            XCTAssertEqual(first, second, style.name)
        }
    }

    func testProfileKeepsThePersonsFontAndWrapsTheImage() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("terminapro-\(UUID().uuidString).png")
        try Data([1]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let style = try XCTUnwrap(TerminalStyle.named("nubsec"))
        let base: [String: Any] = ["Font": Data("font".utf8), "name": "Mine", "CommandString": "top", "BackgroundBlur": 0.5]
        let made = try StyleProfile.settings(for: style, image: file, base: base)
        XCTAssertEqual(made["Font"] as? Data, Data("font".utf8))
        XCTAssertEqual(made["name"] as? String, "TerminaPro NubSec")
        XCTAssertNil(made["CommandString"])
        XCTAssertNil(made["BackgroundBlur"])
        XCTAssertNotNil(made["ANSIBrightWhiteColor"])
        let wrapped = try XCTUnwrap(made["BackgroundImageBookmark"] as? Data)
        XCTAssertNotNil(try NSKeyedUnarchiver.unarchivedObject(ofClass: NSData.self, from: wrapped))
        XCTAssertNotEqual(StyleProfile.stamp(base: base), StyleProfile.stamp(base: [:]), "a new font means installing again")
    }
}

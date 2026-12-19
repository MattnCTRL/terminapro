import XCTest
@testable import TerminaCore

final class DockSpaceTests: XCTestCase {
    private let main = CGRect(x: 0, y: 0, width: 2560, height: 1440)
    private let second = CGRect(x: 2560, y: 0, width: 2560, height: 1440)
    private let above = CGRect(x: -1920, y: 360, width: 1920, height: 1080)
    private let dockLayer = Int(CGWindowLevelForKey(.dockWindow))

    private func window(_ frame: CGRect, pid: Int = 7, layer: Int? = nil) -> ListedWindow {
        ListedWindow(ownerPID: pid, layer: layer ?? dockLayer, frame: frame)
    }

    func testFindsTheDisplayTheDockIsOn() {
        func home(_ windows: [ListedWindow]) -> CGRect? {
            DockSpace.home(windows: windows, dockPID: 7, displays: [main, second, above])
        }
        XCTAssertEqual(home([window(second)]), second)
        XCTAssertEqual(home([window(main), window(second, pid: 8), window(second, layer: 0)]), main)
        XCTAssertEqual(home([window(CGRect(x: -1920, y: 0, width: 1920, height: 1080))]), above, "measured from the top")
        XCTAssertNil(home([]), "hidden by a full-screen app")
        XCTAssertNil(home([window(main), window(second)]), "on both, as in Mission Control")
    }

    func testTheDockTakesItsRoomWithIt() {
        let free = CGRect(x: 0, y: 0, width: 2560, height: 1410)
        let displays = [DockSpace.Display(frame: main, visible: free),
                        DockSpace.Display(frame: second, visible: CGRect(x: 2560, y: 71, width: 2560, height: 1369))]
        XCTAssertEqual(DockSpace.visible(0, of: displays, home: second), free, "AppKit is right")
        XCTAssertEqual(DockSpace.visible(0, of: displays, home: nil), free)
        XCTAssertEqual(DockSpace.visible(0, of: displays, home: above), free, "a display that has gone")
        XCTAssertEqual(DockSpace.visible(0, of: displays, home: main), CGRect(x: 0, y: 71, width: 2560, height: 1339))
        XCTAssertEqual(DockSpace.visible(1, of: displays, home: main), CGRect(x: 2560, y: 0, width: 2560, height: 1440))
        let hidden = displays.map { DockSpace.Display(frame: $0.frame, visible: $0.frame) }
        XCTAssertEqual(DockSpace.visible(0, of: hidden, home: main), main, "a Dock that hides itself takes no room")
    }
}

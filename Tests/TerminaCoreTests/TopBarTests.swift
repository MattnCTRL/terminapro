import CoreGraphics
import XCTest
@testable import TerminaCore

final class TopBarTests: XCTestCase {
    let screen = CGRect(x: 0, y: 0, width: 2560, height: 1440)

    func depth(_ windows: [ListedWindow], menuBarBottom: CGFloat = 30) -> CGFloat {
        TopBar.depth(screen: screen, menuBarBottom: menuBarBottom, windows: windows, excluding: 1)
    }

    func window(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, layer: Int, pid: Int = 2) -> ListedWindow {
        ListedWindow(ownerPID: pid, layer: layer, frame: CGRect(x: x, y: y, width: w, height: h))
    }

    func testBarUnderTheMenuBarIsMeasured() {
        XCTAssertEqual(depth([window(0, 30, 2560, 22, layer: 23)]), 22)
    }

    func testStackedBarsAddUpInAnyOrder() {
        XCTAssertEqual(depth([window(0, 52, 2560, 20, layer: 3), window(0, 30, 2560, 22, layer: 23)]), 42)
    }

    func testNothingElseOnScreenCountsAsABar() {
        XCTAssertEqual(depth([]), 0)
        XCTAssertEqual(depth([
            window(0, 0, 2560, 30, layer: 24),             // the menu bar
            window(0, 0, 2560, 1440, layer: 20),           // the Dock's full-screen window
            window(0, 30, 2560, 1343, layer: 0),           // a zoomed window
            window(0, 30, 2560, 22, layer: 0),             // an ordinary window, however thin
            window(0, 30, 284, 40, layer: 3),              // a panel that is not full width
            window(2560, 30, 2560, 22, layer: 23),         // a bar on another display
            window(0, 400, 2560, 22, layer: 23),           // a bar somewhere else
            window(0, 30, 2560, 22, layer: 3, pid: 1),     // this app's own window
        ]), 0)
    }

    func testMenuBarSlidingIntoViewIsNotABar() {
        XCTAssertEqual(depth([window(0, 0, 2560, 30, layer: 24)], menuBarBottom: 0), 0)
    }
}

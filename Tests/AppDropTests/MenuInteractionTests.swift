import AppKit
import XCTest
@testable import AppDrop

final class MenuInteractionTests: XCTestCase {
    private func window(_ id: CGWindowID, x: CGFloat, width: CGFloat = 32, owner: pid_t = 100) -> StatusWindow {
        StatusWindow(id: id, owner: owner, frame: CGRect(x: x, y: 0, width: width, height: 32))
    }

    private var divider: StatusWindow { window(10, x: -3800, width: 5000) }
    private var dot: StatusWindow { window(11, x: 1200) }
    private var group: [StatusWindow] {
        [window(1, x: -3896), window(2, x: -3864), window(3, x: -3832)]
    }

    func testWindowLookupRequiresAnUnambiguousMatchForTheLiveButton() throws {
        let button = CGRect(x: -3858, y: 4, width: 20, height: 24)
        XCTAssertEqual(try StatusWindow.matching(button, in: group).id, 2)
        XCTAssertThrowsError(try StatusWindow.matching(button, in: [dot, divider]))
        XCTAssertThrowsError(try StatusWindow.matching(button, in: group + [window(4, x: -3864)]))
    }

    func testMovingFirstMiddleOrLastKeepsTheDividerExtendedAndRemembersTheReturnSlot() throws {
        for (index, item) in group.enumerated() {
            let move = try StatusItemMove(source: item, divider: divider, dot: dot, windows: group + [divider, dot])
            XCTAssertEqual(move.visibleAnchor.id, dot.id)
            XCTAssertEqual(move.neighborID, [2, 3, divider.id][index])
            let shifted = window(divider.id, x: -3832, width: 5000)
            let shown = window(item.id, x: 1168)
            XCTAssertTrue(move.isIsolated(shown, in: [shifted, shown, dot]))
            XCTAssertFalse(move.isIsolated(shown, in: [window(divider.id, x: 1160, width: 8), shown, dot]))
            XCTAssertFalse(move.isIsolated(window(99, x: 1168), in: [shifted, dot]))
            XCTAssertFalse(move.isIsolated(window(item.id, x: 1168, owner: 999), in: [shifted, dot]))
            XCTAssertFalse(move.isIsolated(shown, in: [window(divider.id, x: -3864, width: 5000), dot]))
        }
    }

    func testAnUngroupedNeighborStaysBetweenTheTemporaryIconAndDot() throws {
        let other = window(12, x: 1200)
        let offsetDot = window(11, x: 1232)
        let initial = group + [divider, other, offsetDot]
        let move = try StatusItemMove(source: group[1], divider: divider, dot: offsetDot, windows: initial)
        XCTAssertEqual(move.visibleAnchor.id, other.id)
        let shown = window(2, x: 1168)
        XCTAssertTrue(move.isIsolated(shown, in: [window(10, x: -3832, width: 5000), shown, other, offsetDot]))
        XCTAssertThrowsError(try StatusItemMove(source: group[1], divider: divider, dot: offsetDot,
                                                windows: group + [divider, offsetDot]))
        XCTAssertThrowsError(try StatusItemMove(source: other, divider: divider, dot: offsetDot, windows: initial))
    }

    func testMissingOrNowVisibleReturnNeighborFallsBackToHiddenSideOfDivider() throws {
        let move = try StatusItemMove(source: group[0], divider: divider, dot: dot, windows: group + [divider, dot])
        XCTAssertEqual(move.returnAnchor(in: group, divider: divider).id, group[1].id)
        XCTAssertEqual(move.returnAnchor(in: [], divider: divider).id, divider.id)
        XCTAssertEqual(move.returnAnchor(in: [window(2, x: 1240)], divider: divider).id, divider.id)
    }

    func testActionWithoutMenuHidesAutomatically() {
        var state = MenuInteraction()
        XCTAssertFalse(state.isFinished(after: .milliseconds(200), selected: false, popupVisible: false))
        XCTAssertTrue(state.isFinished(after: .seconds(1), selected: false, popupVisible: false))
    }

    func testDismissalDoesNotRequireMouseEvent() {
        var state = MenuInteraction()
        XCTAssertFalse(state.isFinished(after: .seconds(1), selected: true, popupVisible: false))
        XCTAssertFalse(state.isFinished(after: .seconds(2), selected: false, popupVisible: false))
        XCTAssertTrue(state.isFinished(after: .milliseconds(2200), selected: false, popupVisible: false))
    }

    func testPopoverAndSubmenusStayOpenAndStaleSelectionCannotPreventCleanup() {
        var state = MenuInteraction()
        XCTAssertFalse(state.isFinished(after: .seconds(3), selected: false, popupVisible: true))
        XCTAssertFalse(state.isFinished(after: .seconds(4), selected: false, popupVisible: false))
        XCTAssertFalse(state.isFinished(after: .milliseconds(4100), selected: false, popupVisible: true))
        XCTAssertFalse(state.isFinished(after: .seconds(5), selected: true, popupVisible: false))
        XCTAssertTrue(state.isFinished(after: .milliseconds(5200), selected: true, popupVisible: false))
    }

    func testOnlyPopupWindowsKeepAnInteractionAlive() {
        let target = CGRect(x: 1030, y: 7, width: 24, height: 24)
        let menu = CGRect(x: 820, y: 40, width: 240, height: 300)
        XCTAssertTrue(MenuBarGeometry.isPopup(menu, layer: NSWindow.Level.popUpMenu.rawValue, anchor: target))
        XCTAssertTrue(MenuBarGeometry.isPopup(menu, layer: NSWindow.Level.floating.rawValue, anchor: target))
        XCTAssertFalse(MenuBarGeometry.isPopup(target, layer: NSWindow.Level.statusBar.rawValue, anchor: target))
        XCTAssertFalse(MenuBarGeometry.isPopup(CGRect(x: 500, y: 180, width: 800, height: 600),
                                               layer: 0, anchor: target))
    }
}

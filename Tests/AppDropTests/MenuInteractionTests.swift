import AppKit
import XCTest
@testable import AppDrop

final class MenuInteractionTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let menuBar = CGRect(x: 1200, y: 861, width: 24, height: 39)
    private let divider = CGRect(x: 1150, y: 8, width: 8, height: 22)
    private let icons = [1030, 1070, 1110].map { CGRect(x: $0, y: 7, width: 24, height: 24) }

    func testCoverIsInTheSamePlaceBeforeAndAfterSpacerShrinks() throws {
        let offset: CGFloat = 4992
        let expanded = CGRect(x: divider.minX - offset, y: 8, width: 5000, height: 22)
        let hidden = try MenuBarGeometry.groupStrip(icons.map { $0.offsetBy(dx: -offset, dy: 0) },
                                                   divider: expanded, hidden: true, menuBar: menuBar, screen: screen)
        let visible = try MenuBarGeometry.groupStrip(icons, divider: divider, hidden: false,
                                                    menuBar: menuBar, screen: screen)
        XCTAssertEqual(hidden, visible)
        XCTAssertEqual(hidden.minY, menuBar.minY)
        XCTAssertEqual(hidden.maxX, divider.minX)
        XCTAssertEqual(MenuBarGeometry.coveredRegions(in: hidden, except: nil), [hidden])
    }

    func testOnlyClickedControlIsUncoveredAtEitherEdgeOrInTheMiddle() throws {
        let strip = try MenuBarGeometry.groupStrip(icons, divider: divider, hidden: false,
                                                  menuBar: menuBar, screen: screen)
        for target in icons {
            let regions = MenuBarGeometry.coveredRegions(in: strip, except: target)
            for icon in icons {
                let local = CGRect(x: icon.minX, y: menuBar.minY, width: icon.width, height: menuBar.height)
                if target == icon {
                    XCTAssertFalse(regions.contains { $0.intersects(local) })
                } else {
                    XCTAssertTrue(regions.contains { $0.contains(local) })
                }
            }
            XCTAssertTrue(regions.allSatisfy { strip.contains($0) })
        }
    }

    func testInvalidLayoutsNeverCoverUngroupedControls() {
        for invalid in [CGRect.zero, icons[0].offsetBy(dx: 200, dy: 0), icons[0].offsetBy(dx: 0, dy: 80)] {
            XCTAssertThrowsError(try MenuBarGeometry.groupStrip(icons + [invalid], divider: divider, hidden: false,
                                                               menuBar: menuBar, screen: screen))
        }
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
        let target = icons[0]
        let menu = CGRect(x: 820, y: 40, width: 240, height: 300)
        XCTAssertTrue(MenuBarGeometry.isPopup(menu, layer: NSWindow.Level.popUpMenu.rawValue, anchor: target))
        XCTAssertTrue(MenuBarGeometry.isPopup(menu, layer: NSWindow.Level.floating.rawValue, anchor: target))
        XCTAssertFalse(MenuBarGeometry.isPopup(target, layer: NSWindow.Level.statusBar.rawValue, anchor: target))
        XCTAssertFalse(MenuBarGeometry.isPopup(CGRect(x: 500, y: 180, width: 800, height: 600),
                                               layer: 0, anchor: target))
    }
}

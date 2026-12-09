import XCTest
import SwiftUI
import ApplicationServices
@testable import AppDrop

final class GroupingTests: XCTestCase {
    func testDividerMustBeLeftOfDotOnSameMenuBar() {
        let divider = CGRect(x: 500, y: 0, width: 20, height: 24)
        XCTAssertTrue(MenuBarGeometry.isOrdered(divider: divider, dot: CGRect(x: 520, y: 0, width: 24, height: 24)))
        XCTAssertFalse(MenuBarGeometry.isOrdered(divider: divider, dot: CGRect(x: 450, y: 0, width: 24, height: 24)))
        XCTAssertFalse(MenuBarGeometry.isOrdered(divider: divider, dot: CGRect(x: 520, y: 40, width: 24, height: 24)))
    }

    func testPhysicalGroupingAcrossDivider() {
        let divider = CGRect(x: 500, y: 0, width: 20, height: 24)
        XCTAssertEqual(MenuBarGeometry.placement(of: CGRect(x: 450, y: 0, width: 24, height: 24), divider: divider), .grouped)
        XCTAssertEqual(MenuBarGeometry.placement(of: CGRect(x: 540, y: 0, width: 24, height: 24), divider: divider), .outside)
    }

    func testOffscreenItemsCannotReceiveClicks() {
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
        XCTAssertTrue(MenuBarGeometry.isVisible(CGRect(x: 1200, y: 0, width: 24, height: 24), on: display))
        XCTAssertFalse(MenuBarGeometry.isVisible(CGRect(x: -12, y: 0, width: 24, height: 24), on: display))
        XCTAssertFalse(MenuBarGeometry.isVisible(.zero, on: display))
    }

    func testMultipleControlsAndDelimiterLabelsKeepDistinctIdentities() {
        XCTAssertNotEqual(MenuBarGeometry.identity(owner: "app", label: "status", occurrence: 0),
                          MenuBarGeometry.identity(owner: "app", label: "status", occurrence: 1))
        XCTAssertNotEqual(MenuBarGeometry.identity(owner: "a:b", label: "c", occurrence: 0),
                          MenuBarGeometry.identity(owner: "a", label: "b:c", occurrence: 0))
    }

    func testNotchOcclusionRejectsClicksButAllowsAdjacentIcons() {
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let notch = CGRect(x: 650, y: 0, width: 140, height: 32)
        XCTAssertFalse(MenuBarGeometry.isVisible(CGRect(x: 700, y: 0, width: 24, height: 24),
                                                on: display, excluding: notch))
        XCTAssertFalse(MenuBarGeometry.isVisible(CGRect(x: 640, y: 0, width: 24, height: 24),
                                                on: display, excluding: notch))
        XCTAssertTrue(MenuBarGeometry.isVisible(CGRect(x: 800, y: 0, width: 24, height: 24),
                                               on: display, excluding: notch))
    }

    func testSavedPlacementSurvivesReloadAndRejectsUnknownValues() throws {
        let suite = "AppDropTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PlacementStore(defaults: defaults)
        store.save(["one": .grouped, "two": .outside])
        XCTAssertEqual(PlacementStore(defaults: defaults).load(), ["one": .grouped, "two": .outside])
        defaults.set(["one": "grouped", "bad": "unsupported"], forKey: "MenuExtraPlacements.v1")
        XCTAssertEqual(store.load(), ["one": .grouped])
    }

    func testReopeningPopupResetsTabWithoutClearingSelections() {
        var selection = TraySelection(placements: ["one": .grouped])
        selection.open(tab: .menuBarApps)
        selection.setSelected(true, id: "two")
        selection.open()
        XCTAssertEqual(selection.tab, .grouped)
        XCTAssertEqual(selection.placements, ["one": .grouped, "two": .grouped])
    }

    func testSelectingAndUnselectingPreservesOtherAppsAcrossReload() throws {
        let suite = "AppDropTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PlacementStore(defaults: defaults)
        var selection = TraySelection(placements: ["one": .grouped, "two": .outside])
        selection.setSelected(true, id: "two")
        selection.setSelected(false, id: "one")
        store.save(selection.placements)
        let reloaded = TraySelection(placements: store.load())
        XCTAssertEqual(reloaded.placement(for: "one"), .outside)
        XCTAssertEqual(reloaded.placement(for: "two"), .grouped)
        XCTAssertEqual(reloaded.placement(for: "new-app"), .outside)
    }

    @MainActor
    func testGroupedTileRendersLargeIconAndClickTarget() throws {
        _ = NSApplication.shared
        let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        icon.size = NSSize(width: 32, height: 32)
        let item = MenuExtra(id: "test", owner: "test", name: "Test app", pid: getpid(),
                             element: AXUIElementCreateApplication(getpid()), frame: .zero,
                             applicationIcon: icon)
        let host = NSHostingView(rootView: MenuExtraTile(item: item, isEnabled: true) { _, _ in })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 120),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        let button = try XCTUnwrap(findButton(in: host))
        XCTAssertGreaterThanOrEqual(button.bounds.width, 64)
        XCTAssertGreaterThanOrEqual(button.bounds.height, 64)
        let imageRect = try XCTUnwrap(button.cell?.imageRect(forBounds: button.bounds))
        XCTAssertGreaterThanOrEqual(imageRect.width, 40)
        XCTAssertGreaterThanOrEqual(imageRect.height, 40)
    }

    @MainActor
    func testPermissionGrantUpdatesLiveModelAndClearsStalePrompt() throws {
        _ = NSApplication.shared
        let suite = "AppDropTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var authorized = false
        let service = MenuExtraService(accessibilityCheck: { authorized })
        let bar = MenuBarController()
        defer { bar.remove() }
        let model = OrganizerModel(bar: bar, service: service, defaults: defaults)
        model.message = OrganizerError.permission.localizedDescription
        XCTAssertFalse(model.hasAccessibility)
        authorized = true
        XCTAssertTrue(model.updatePermissions())
        XCTAssertTrue(model.hasAccessibility)
        XCTAssertNil(model.message)
        XCTAssertFalse(model.updatePermissions())
    }

    @MainActor
    func testPermissionRevocationPreservesSavedSelectionsAndRevealsBar() throws {
        _ = NSApplication.shared
        let suite = "AppDropTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        PlacementStore(defaults: defaults).save(["one": .grouped])
        var authorized = true
        let service = MenuExtraService(accessibilityCheck: { authorized })
        let bar = MenuBarController()
        defer { bar.remove() }
        let model = OrganizerModel(bar: bar, service: service, defaults: defaults)
        authorized = false
        XCTAssertTrue(model.updatePermissions())
        XCTAssertFalse(model.hasAccessibility)
        XCTAssertFalse(bar.isHidden)
        XCTAssertEqual(model.selection.placement(for: "one"), .grouped)
        XCTAssertEqual(PlacementStore(defaults: defaults).load(), ["one": .grouped])
    }

    @MainActor
    private func findButton(in view: NSView) -> NSButton? {
        if let button = view as? NSButton { return button }
        return view.subviews.compactMap { findButton(in: $0) }.first
    }
}

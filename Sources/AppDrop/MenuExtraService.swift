import AppKit
@preconcurrency import ApplicationServices
import ScreenCaptureKit

struct MenuExtra: Identifiable {
    let id: String
    let owner: String
    let name: String
    let pid: pid_t
    let element: AXUIElement
    let frame: CGRect
    let applicationIcon: NSImage
    var image: NSImage?
    var placement: ItemPlacement = .outside
}

enum OrganizerError: LocalizedError {
    case permission
    case arrangement
    case disappeared
    case offscreen
    case eventCreation
    case moveRejected
    case cannotIsolate
    case cannotRestore
    case accessibility(AXError)

    var errorDescription: String? {
        switch self {
        case .permission: "macOS has not authorized Accessibility for this AppDrop build. If its switch is already on, remove the old entry, add this copy, and relaunch."
        case .arrangement: "AppDrop could not arrange its hidden spacer. Keep the dot on a visible, uncrowded menu bar and Refresh."
        case .disappeared: "This menu-bar item is no longer available. Refresh and try again."
        case .offscreen: "This item is offscreen or behind the notch. Show all items, then move it closer to the dot."
        case .eventCreation: "macOS could not create the mouse event. Check Accessibility permission."
        case .moveRejected: "macOS did not move this item. Your selection has not changed; some system items cannot be grouped."
        case .cannotIsolate: "AppDrop could not bring this icon beside the dot. Use Refresh or Show all menu-bar items to access it."
        case .cannotRestore: "AppDrop could not move this icon back. Use Refresh to restore your saved grouping."
        case .accessibility(let code): "The app did not expose a usable menu-bar control (Accessibility error \(code.rawValue))."
        }
    }
}

@MainActor
final class MenuExtraService {
    private let accessibilityCheck: () -> Bool

    init(accessibilityCheck: @escaping () -> Bool = { AXIsProcessTrusted() }) {
        self.accessibilityCheck = accessibilityCheck
    }

    var isTrusted: Bool { accessibilityCheck() }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    func discover() throws -> [MenuExtra] {
        guard isTrusted else { throw OrganizerError.permission }
        var result: [MenuExtra] = []
        var seen = Set<String>()
        for app in NSWorkspace.shared.runningApplications where app.processIdentifier != getpid() {
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.15)
            // Regular menus are AXMenuBar; menu extras are normally in AXExtrasMenuBar.
            let bars = elements(root, attribute: kAXExtrasMenuBarAttribute)
            var occurrences: [String: Int] = [:]
            for bar in bars {
                for element in elements(bar, attribute: kAXChildrenAttribute) {
                    guard let frame = rect(element), frame.width > 0, frame.height > 0 else { continue }
                    AXUIElementSetMessagingTimeout(element, 0.15)
                    let owner = app.bundleIdentifier ?? app.executableURL?.path ?? "pid:\(app.processIdentifier)"
                    let label = string(element, attribute: kAXDescriptionAttribute)
                        ?? string(element, attribute: kAXTitleAttribute) ?? ""
                    let occurrence = occurrences[label, default: 0]
                    occurrences[label] = occurrence + 1
                    let id = MenuBarGeometry.identity(owner: owner, label: label, occurrence: occurrence)
                    guard seen.insert(id).inserted else { continue }
                    let appName = app.localizedName ?? "Menu-bar item"
                    let name = label.isEmpty ? appName : "\(appName) — \(label)"
                    let icon = app.icon ?? NSImage(systemSymbolName: "app.dashed", accessibilityDescription: name)!
                    result.append(MenuExtra(id: id, owner: owner, name: name,
                                            pid: app.processIdentifier, element: element,
                                            frame: frame, applicationIcon: icon))
                }
            }
        }
        return result.sorted { $0.frame.minX < $1.frame.minX }
    }

    func move(_ item: MenuExtra, to placement: ItemPlacement, divider: CGRect) async throws {
        let destination = CGPoint(
            x: placement == .grouped ? divider.minX - 2 : divider.maxX + 2,
            y: divider.midY
        )
        try await drag(from: item.frame, to: destination)
    }

    func currentFrame(of item: MenuExtra) throws -> CGRect {
        guard isTrusted else { throw OrganizerError.permission }
        guard let frame = rect(item.element), !frame.isEmpty else { throw OrganizerError.disappeared }
        return frame
    }

    func moveSpacer(from frame: CGRect, beside dot: CGRect) async throws {
        try await drag(from: frame, to: CGPoint(x: dot.minX - 2, y: dot.midY))
    }

    private func drag(from frame: CGRect, to destination: CGPoint) async throws {
        guard isTrusted else { throw OrganizerError.permission }
        guard let display = displayContaining(frame), isVisible(frame) else { throw OrganizerError.offscreen }
        let destinationFrame = CGRect(x: destination.x - frame.width / 2,
                                      y: destination.y - frame.height / 2,
                                      width: frame.width, height: frame.height)
        guard display.contains(destination), isVisible(destinationFrame) else { throw OrganizerError.offscreen }
        let origin = CGPoint(x: frame.midX, y: frame.midY)
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown,
                                 mouseCursorPosition: origin, mouseButton: .left),
              let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp,
                               mouseCursorPosition: destination, mouseButton: .left) else {
            throw OrganizerError.eventCreation
        }
        var drags: [CGEvent] = []
        for step in 1...12 {
            let t = CGFloat(step) / 12
            let point = CGPoint(x: origin.x + (destination.x - origin.x) * t, y: destination.y)
            guard let event = CGEvent(mouseEventSource: source, mouseType: .leftMouseDragged,
                                      mouseCursorPosition: point, mouseButton: .left) else {
                throw OrganizerError.eventCreation
            }
            event.flags = .maskCommand
            drags.append(event)
        }
        let previous = CGEvent(source: nil)?.location
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        // Always release the mouse even if cancellation occurs during the drag.
        defer {
            up.post(tap: .cghidEventTap)
            if let previous { CGWarpMouseCursorPosition(previous) }
        }
        for event in drags {
            try await Task.sleep(for: .milliseconds(20))
            event.post(tap: .cghidEventTap)
        }
    }

    func activate(_ item: MenuExtra, at frame: CGRect, rightClick: Bool, modifiers: CGEventFlags) throws {
        guard try currentFrame(of: item) == frame else { throw OrganizerError.arrangement }
        guard isVisible(frame) else { throw OrganizerError.offscreen }
        // AXPress can report success without opening a menu-bar extra. Send
        // the same single mouse click that works on its revealed status item.
        let point = CGPoint(x: frame.midX, y: frame.midY)
        let source = CGEventSource(stateID: .hidSystemState)
        let button: CGMouseButton = rightClick ? .right : .left
        guard let down = CGEvent(mouseEventSource: source,
                                 mouseType: rightClick ? .rightMouseDown : .leftMouseDown,
                                 mouseCursorPosition: point, mouseButton: button),
              let up = CGEvent(mouseEventSource: source,
                               mouseType: rightClick ? .rightMouseUp : .leftMouseUp,
                               mouseCursorPosition: point, mouseButton: button) else {
            throw OrganizerError.eventCreation
        }
        let previous = CGEvent(source: nil)?.location
        down.flags = modifiers
        up.flags = modifiers
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        if let previous { CGWarpMouseCursorPosition(previous) }
    }

    // NSStatusItem.menu can expose a populated AXMenu even when it is closed.
    // Check the clicked control itself, never the app's regular menu tree.
    func isSelected(_ item: MenuExtra) -> Bool {
        (value(item.element, attribute: kAXSelectedAttribute) as? Bool) == true ||
        (value(item.element, attribute: kAXExpandedAttribute) as? Bool) == true
    }

    // Custom popovers need not set AXSelected. Window IDs and geometry let us
    // follow newly opened panels without reading titles or taking screenshots.
    func popupWindows(pid: pid_t, anchor: CGRect) -> Set<CGWindowID> {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                 kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(windows.compactMap { window -> CGWindowID? in
            guard window[kCGWindowOwnerPID as String] as? pid_t == pid,
                  let layer = window[kCGWindowLayer as String] as? Int,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  MenuBarGeometry.isPopup(frame, layer: layer, anchor: anchor) else { return nil }
            return window[kCGWindowNumber as String] as? CGWindowID
        })
    }

    func captureIcons(_ items: [MenuExtra]) async throws -> [String: NSImage] {
        guard CGPreflightScreenCaptureAccess() else { return [:] }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        var images: [String: NSImage] = [:]
        for display in content.displays {
            let visible = items.filter { display.frame.contains($0.frame) && isVisible($0.frame) }
            guard !visible.isEmpty else { continue }
            let top = visible.map(\.frame.minY).min()!
            let bottom = visible.map(\.frame.maxY).max()!
            let strip = CGRect(x: display.frame.minX, y: top, width: display.frame.width, height: bottom - top)
            let configuration = SCStreamConfiguration()
            configuration.sourceRect = CGRect(x: 0, y: top - display.frame.minY,
                                              width: strip.width, height: strip.height)
            configuration.width = Int(strip.width * 2)
            configuration.height = Int(strip.height * 2)
            configuration.showsCursor = false
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            let scaleX = CGFloat(image.width) / strip.width
            let scaleY = CGFloat(image.height) / strip.height
            for item in visible {
                let crop = CGRect(x: (item.frame.minX - strip.minX) * scaleX,
                                  y: (item.frame.minY - strip.minY) * scaleY,
                                  width: item.frame.width * scaleX, height: item.frame.height * scaleY)
                if let icon = image.cropping(to: crop) {
                    images[item.id] = NSImage(cgImage: icon, size: item.frame.size)
                }
            }
        }
        return images
    }

    private func displayContaining(_ rect: CGRect) -> CGRect? {
        NSScreen.screens.compactMap { screen -> CGRect? in
            guard let primary = NSScreen.screens.first else { return nil }
            let f = screen.frame
            let display = CGRect(x: f.minX, y: primary.frame.maxY - f.maxY, width: f.width, height: f.height)
            return display.contains(CGPoint(x: rect.midX, y: rect.midY)) ? display : nil
        }.first
    }

    func isVisible(_ rect: CGRect) -> Bool {
        guard let primary = NSScreen.screens.first else { return false }
        return NSScreen.screens.contains { screen in
            let frame = screen.frame
            let display = CGRect(x: frame.minX, y: primary.frame.maxY - frame.maxY,
                                 width: frame.width, height: frame.height)
            var notch: CGRect?
            if screen.safeAreaInsets.top > 0,
               let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
                notch = CGRect(x: left.maxX, y: display.minY,
                               width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
            }
            return MenuBarGeometry.isVisible(rect, on: display, excluding: notch)
        }
    }

    private func value(_ element: AXUIElement, attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result
    }

    private func elements(_ element: AXUIElement, attribute: String) -> [AXUIElement] {
        guard let result = value(element, attribute: attribute) else { return [] }
        if CFGetTypeID(result) == AXUIElementGetTypeID() { return [result as! AXUIElement] }
        return result as? [AXUIElement] ?? []
    }

    private func string(_ element: AXUIElement, attribute: String) -> String? {
        guard let result = value(element, attribute: attribute) as? String, !result.isEmpty else { return nil }
        return result
    }

    private func rect(_ element: AXUIElement) -> CGRect? {
        guard let position = value(element, attribute: kAXPositionAttribute),
              let size = value(element, attribute: kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(),
              CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: point, size: dimensions)
    }
}

import AppKit

// Accessibility describes the button inside a status window. On macOS 26 the
// window itself can belong to Control Center, even for a third-party button.
struct StatusWindow {
    let id: CGWindowID
    let owner: pid_t
    let frame: CGRect

    static func current() throws -> [Self] {
        guard let rows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] else {
            throw OrganizerError.cannotIsolate
        }
        return rows.compactMap { row in
            guard row[kCGWindowLayer as String] as? Int == NSWindow.Level.statusBar.rawValue,
                  let id = row[kCGWindowNumber as String] as? CGWindowID,
                  let owner = row[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), !frame.isEmpty else { return nil }
            return StatusWindow(id: id, owner: owner, frame: frame)
        }
    }

    static func matching(_ button: CGRect, in windows: [Self]) throws -> Self {
        // Some AX buttons include a one-point border on *each* side of
        // the window. Others exclude the window's horizontal padding.
        // Keep the center and uniqueness checks independent of that inset.
        guard !button.isEmpty else { throw OrganizerError.cannotIsolate }
        let matches = windows.filter {
            abs($0.frame.midX - button.midX) <= 1 && abs($0.frame.midY - button.midY) <= 1 &&
            $0.frame.width >= button.width - 2 && $0.frame.width <= button.width + 32
        }
        guard matches.count == 1, let match = matches.first else { throw OrganizerError.cannotIsolate }
        return match
    }

    func isLeft(of other: Self) -> Bool {
        abs(frame.midY - other.frame.midY) <= 1 && frame.maxX <= other.frame.minX + 1
    }
}

struct StatusItemMove {
    let source: StatusWindow
    let divider: StatusWindow
    let visibleAnchor: StatusWindow
    let neighborID: CGWindowID

    init(source: StatusWindow, divider: StatusWindow, dot: StatusWindow, windows: [StatusWindow]) throws {
        // Drop just inside the spacer, even if an ungrouped item sits between
        // the spacer and the dot. Never start a move over another app.
        let adjacent = windows.filter {
            divider.isLeft(of: $0) && abs($0.frame.minX - divider.frame.maxX) <= 1
        }
        guard source.isLeft(of: divider), divider.isLeft(of: dot),
              divider.frame.width > dot.frame.width,
              adjacent.count == 1, let anchor = adjacent.first,
              anchor.id == dot.id || anchor.isLeft(of: dot) else { throw OrganizerError.cannotIsolate }
        self.source = source
        self.divider = divider
        visibleAnchor = anchor
        neighborID = windows.filter { source.isLeft(of: $0) && $0.isLeft(of: divider) }
            .min(by: { $0.frame.minX < $1.frame.minX })?.id ?? divider.id
    }

    func isIsolated(_ current: StatusWindow, in windows: [StatusWindow]) -> Bool {
        guard current.id == source.id, current.owner == source.owner,
              let boundary = windows.first(where: { $0.id == divider.id }),
              let anchor = windows.first(where: { $0.id == visibleAnchor.id }) else { return false }
        return abs(boundary.frame.width - divider.frame.width) <= 1 &&
            abs(boundary.frame.maxX - current.frame.minX) <= 1 &&
            abs(current.frame.maxX - anchor.frame.minX) <= 1 &&
            boundary.isLeft(of: current) && current.isLeft(of: anchor)
    }

    func returnAnchor(in windows: [StatusWindow], divider: StatusWindow) -> StatusWindow {
        // A neighbor can quit, change its window ID, or move to the visible side.
        windows.first { $0.id == neighborID && $0.isLeft(of: divider) } ?? divider
    }
}

extension MenuExtraService {
    func planMove(_ item: MenuExtra, divider: CGRect, dot: CGRect) throws -> StatusItemMove {
        let frame = try currentFrame(of: item)
        let windows = try StatusWindow.current()
        let source = try StatusWindow.matching(frame, in: windows)
        let boundary = try StatusWindow.matching(divider, in: windows)
        let button = try StatusWindow.matching(dot, in: windows)
        let move = try StatusItemMove(source: source, divider: boundary, dot: button, windows: windows)
        let anchor = move.visibleAnchor.frame
        let slot = CGRect(x: anchor.minX - source.frame.width, y: anchor.minY,
                          width: source.frame.width, height: anchor.height)
        guard isVisible(slot), isVisible(anchor),
              source.owner == item.pid ||
                NSRunningApplication(processIdentifier: source.owner)?.bundleIdentifier == "com.apple.controlcenter"
        else { throw OrganizerError.cannotIsolate }
        return move
    }

    func bringForward(_ item: MenuExtra, move: StatusItemMove) async throws -> CGRect {
        try await reposition(move.source, before: move.visibleAnchor, hidden: false)
        let frame = try currentFrame(of: item)
        let windows = try StatusWindow.current()
        let current = try StatusWindow.matching(frame, in: windows)
        guard isVisible(frame), move.isIsolated(current, in: windows) else { throw OrganizerError.cannotIsolate }
        return frame
    }

    func putBack(_ move: StatusItemMove) async throws {
        // If the original slot rejects the move, retry at the group boundary.
        // Resolve both windows again before each gesture and after the final one.
        for attempt in 0...2 {
            let windows = try StatusWindow.current()
            guard let source = windows.first(where: { $0.id == move.source.id }) else { return }
            guard source.owner == move.source.owner,
                  let divider = windows.first(where: { $0.id == move.divider.id }),
                  abs(divider.frame.width - move.divider.frame.width) <= 1 else { throw OrganizerError.cannotRestore }
            if source.isLeft(of: divider) { return }
            guard attempt < 2, divider.isLeft(of: source) else { throw OrganizerError.cannotRestore }
            let target = attempt == 0 ? move.returnAnchor(in: windows, divider: divider) : divider
            try await reposition(source, before: target, hidden: true)
        }
    }

    // A window-addressed Command move lets macOS place one offscreen item at
    // the destination without shrinking the spacer or moving the rest across it.
    private func reposition(_ source: StatusWindow, before target: StatusWindow, hidden: Bool) async throws {
        guard isTrusted else { throw OrganizerError.permission }
        let point = CGPoint(x: target.frame.minX - 1, y: hidden ? target.frame.midY : target.frame.minY)
        func event(_ type: NSEvent.EventType, window: CGWindowID) throws -> CGEvent {
            guard let event = NSEvent.mouseEvent(
                with: type, location: .zero, modifierFlags: type == .leftMouseDown ? .command : [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: Int(window), context: nil,
                eventNumber: 0, clickCount: 0, pressure: 1
            )?.cgEvent else { throw OrganizerError.eventCreation }
            event.location = point
            event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window))
            event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window))
            event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(source.owner))
            return event
        }
        let down = try event(.leftMouseDown, window: source.id)
        let up = try event(.leftMouseUp, window: target.id)
        let previous = CGEvent(source: nil)?.location
        down.post(tap: .cgSessionEventTap)
        // Always balance the press, including cancellation during the move.
        try? await Task.sleep(for: .milliseconds(100))
        up.post(tap: .cgSessionEventTap)
        if let previous { CGWarpMouseCursorPosition(previous) }
        try await Task.sleep(for: .milliseconds(300))
    }
}

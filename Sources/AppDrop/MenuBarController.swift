import AppKit

@MainActor
final class MenuBarController: NSObject {
    let divider: NSStatusItem
    let dot: NSStatusItem
    private var cover: MenuBarCover?
    private(set) var isHidden = false
    var onClick: (() -> Void)?
    var onSettings: (() -> Void)?
    var onShowAll: (() -> Void)?
    var onQuit: (() -> Void)?

    override init() {
        dot = NSStatusBar.system.statusItem(withLength: 24)
        divider = NSStatusBar.system.statusItem(withLength: MenuBarGeometry.dividerLength)
        super.init()
        divider.autosaveName = "AppDrop.Divider"
        dot.autosaveName = "AppDrop.Dot"
        divider.button?.title = ""
        divider.button?.setAccessibilityElement(false)
        dot.button?.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: "AppDrop")
        dot.button?.image?.size = NSSize(width: 7, height: 7)
        dot.button?.image?.isTemplate = true
        dot.button?.toolTip = "AppDrop — grouped menu-bar items"
        dot.button?.target = self
        dot.button?.action = #selector(clicked)
        dot.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    var dividerFrame: CGRect? { frame(of: divider) }
    var dotFrame: CGRect? { frame(of: dot) }

    var isOrdered: Bool {
        guard let dividerFrame, let dotFrame else { return false }
        return MenuBarGeometry.isOrdered(divider: dividerFrame, dot: dotFrame)
    }

    func reveal() {
        clearCover()
        divider.length = MenuBarGeometry.dividerLength
        isHidden = false
    }

    // The spacer moves every icon together. Shield the group before shrinking
    // it, then leave a gap at the selected control's live Accessibility frame.
    func prepareClick(group: [MenuExtra], service: MenuExtraService) async throws {
        if isHidden, cover != nil {
            // A fast repeat click can arrive before the previous collapse has settled.
            try await Task.sleep(for: .milliseconds(300))
        }
        guard isOrdered, let dividerFrame, let window = dot.button?.window,
              let screen = window.screen, let primary = NSScreen.screens.first else {
            throw OrganizerError.arrangement
        }
        clearCover()
        if group.count > 1 {
            let frames = try group.map { try service.currentFrame(of: $0) }
            let strip = try MenuBarGeometry.groupStrip(frames, divider: dividerFrame, hidden: isHidden,
                                                       menuBar: window.frame, screen: screen.frame)
            let cover = await MenuBarCover(strip: strip, primaryHeight: primary.frame.maxY, hidden: isHidden)
            guard service.isTrusted else { throw OrganizerError.permission }
            self.cover = cover
            cover.show(except: nil)
        }
        divider.length = MenuBarGeometry.dividerLength
        isHidden = false
    }

    func uncover(_ frame: CGRect) {
        cover?.show(except: frame)
    }

    private func clearCover() {
        cover?.remove()
        cover = nil
    }

    @discardableResult
    func hide() -> Bool {
        guard isOrdered else { clearCover(); return false }
        divider.button?.title = ""
        divider.length = 10_000
        isHidden = true
        if let cover {
            cover.show(except: nil)
            // The status bar relayout is asynchronous. A previous interaction
            // must never tear down a newer one's cover.
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                if self?.cover === cover { self?.clearCover() }
            }
        }
        return true
    }

    func remove() {
        reveal()
        NSStatusBar.system.removeStatusItem(divider)
        NSStatusBar.system.removeStatusItem(dot)
    }

    private func frame(of item: NSStatusItem) -> CGRect? {
        guard let button = item.button, let window = button.window,
              let primary = NSScreen.screens.first else { return nil }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        return CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY,
                      width: rect.width, height: rect.height)
    }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle: "Menu Bar Apps…", action: #selector(settings), keyEquivalent: "")
            menu.addItem(withTitle: "Show all menu-bar items", action: #selector(showAll), keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit AppDrop", action: #selector(quit), keyEquivalent: "q")
            for item in menu.items { item.target = self }
            if let button = dot.button {
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY), in: button)
            }
        } else {
            onClick?()
        }
    }

    @objc private func settings() { onSettings?() }
    @objc private func showAll() { onShowAll?() }
    @objc private func quit() { onQuit?() }
}

import AppKit
import ScreenCaptureKit

extension MenuBarGeometry {
    // AX coordinates move with the divider, even when it pushes the group
    // offscreen. Use the relative distance, never an offscreen click location.
    static func groupStrip(_ frames: [CGRect], divider: CGRect, hidden: Bool,
                           menuBar: CGRect, screen: CGRect) throws -> CGRect {
        guard let left = frames.map(\.minX).min(), frames.allSatisfy({
            !$0.isEmpty && abs($0.midY - divider.midY) < 8 && $0.maxX <= divider.minX + 1
        }) else { throw OrganizerError.arrangement }
        let offset = hidden ? divider.width - dividerLength : 0
        let start = max(screen.minX, left + offset - 4)
        let end = min(screen.maxX, divider.minX + offset)
        guard start < end, menuBar.height > 0 else { throw OrganizerError.arrangement }
        return CGRect(x: start, y: menuBar.minY, width: end - start, height: menuBar.height)
    }

    static func coveredRegions(in strip: CGRect, except target: CGRect?) -> [CGRect] {
        guard let target else { return [strip] }
        let left = min(strip.maxX, max(strip.minX, target.minX - 2))
        let right = max(strip.minX, min(strip.maxX, target.maxX + 2))
        return [
            CGRect(x: strip.minX, y: strip.minY, width: left - strip.minX, height: strip.height),
            CGRect(x: right, y: strip.minY, width: strip.maxX - right, height: strip.height)
        ].filter { !$0.isEmpty }
    }
}

/// Two nonactivating panels leave a real, clickable gap for the chosen icon.
/// The panels also prevent clicks from reaching any visually covered icons.
@MainActor
final class MenuBarCover {
    private let strip: CGRect
    private let background: NSImage?
    private var panels: [NSPanel] = []

    init(strip: CGRect, primaryHeight: CGFloat, hidden: Bool) async {
        self.strip = strip
        // Reuse the empty strip only when capture was already authorized.
        // Never capture while the icons are visible or save the image.
        if #available(macOS 15.2, *), hidden, CGPreflightScreenCaptureAccess(),
           let image = try? await SCScreenshotManager.captureImage(in: CGRect(
               x: strip.minX, y: primaryHeight - strip.maxY, width: strip.width, height: strip.height
           )) {
            background = NSImage(cgImage: image, size: strip.size)
        } else {
            background = nil
        }
    }

    func show(except target: CGRect?) {
        let previous = panels
        panels = MenuBarGeometry.coveredRegions(in: strip, except: target).map { rect in
            let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
            panel.hidesOnDeactivate = false
            panel.hasShadow = false
            panel.animationBehavior = .none
            panel.backgroundColor = .windowBackgroundColor
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            if let background {
                let image = NSImageView(image: background)
                image.frame = CGRect(x: strip.minX - rect.minX, y: 0, width: strip.width, height: strip.height)
                panel.contentView?.clipsToBounds = true
                panel.contentView?.addSubview(image)
            }
            panel.orderFrontRegardless()
            return panel
        }
        previous.forEach { $0.orderOut(nil) }
    }

    func remove() {
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
    }
}

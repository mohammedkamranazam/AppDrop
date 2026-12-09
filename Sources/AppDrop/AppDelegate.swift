import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var bar: MenuBarController?
    private var model: OrganizerModel?
    private let popover = NSPopover()
    private var clickMonitor: Any?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var startupTask: Task<Void, Never>?
    private var applicationRefreshTask: Task<Void, Never>?
    private var permissionTimer: Timer?
    private var permissionRefreshTask: Task<Void, Never>?
    private var permissionRefreshPending = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let bar = MenuBarController()
        let model = OrganizerModel(bar: bar)
        self.bar = bar
        self.model = model
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: TrayView(model: model))
        bar.onClick = { [weak self] in self?.toggleTray() }
        bar.onSettings = { [weak self] in self?.toggleTray(tab: .menuBarApps) }
        bar.onShowAll = { [weak model] in model?.showAll() }
        bar.onQuit = { NSApp.terminate(nil) }
        model.closeTray = { [weak self] in self?.popover.performClose(nil) }

        if CommandLine.arguments.contains("--smoke-test") {
            startupTask = Task {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                model.prepareTray()
                guard let button = bar.dot.button else {
                    print("AppDrop smoke test failed: no status button")
                    bar.remove()
                    exit(EXIT_FAILURE)
                }
                popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                let view = popover.contentViewController!.view
                var valid = bar.dotFrame != nil && bar.dividerFrame != nil &&
                    bar.isOrdered && popover.isShown && view.bounds.width >= 364 && view.bounds.height > 0 &&
                    model.selection.tab == .grouped && bar.divider.button?.title == "" &&
                    bar.divider.button?.image == nil
                print("AppDrop smoke test: dot=\(bar.dotFrame != nil), divider=\(bar.dividerFrame != nil), ordered=\(bar.isOrdered), accessibility=\(model.hasAccessibility)")
                print("Popover: shown=\(popover.isShown), content=\(view.bounds.size), valid=\(valid)")
                print("Tabs: default=\(model.selection.tab.rawValue), spacer has no visible glyph")
                if let index = CommandLine.arguments.firstIndex(of: "--preview-path"),
                   CommandLine.arguments.indices.contains(index + 1) {
                    let path = CommandLine.arguments[index + 1]
                    do {
                        try writePreview(view: view, path: path)
                    } catch {
                        print("AppDrop smoke preview failed: \(error.localizedDescription)")
                        popover.performClose(nil)
                        bar.remove()
                        exit(EXIT_FAILURE)
                    }
                }
                model.selectTab(.menuBarApps)
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                valid = valid && model.selection.tab == .menuBarApps && popover.isShown
                print("Second tab: \(model.selection.tab.rawValue), content=\(view.bounds.size)")
                if let index = CommandLine.arguments.firstIndex(of: "--preview-path"),
                   CommandLine.arguments.indices.contains(index + 1) {
                    let url = URL(fileURLWithPath: CommandLine.arguments[index + 1])
                    let path = url.deletingPathExtension().path + "-menu-bar-apps.png"
                    do { try writePreview(view: view, path: path) }
                    catch {
                        print("Second-tab preview failed: \(error.localizedDescription)")
                        popover.performClose(nil)
                        bar.remove()
                        exit(EXIT_FAILURE)
                    }
                }
                model.prepareTray()
                valid = valid && model.selection.tab == .grouped
                popover.performClose(nil)
                if !valid {
                    bar.remove()
                    exit(EXIT_FAILURE)
                }
                NSApp.terminate(nil)
            }
            return
        }

        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak model] _ in
            let point = CGEvent(source: nil)?.location ?? .zero
            Task { @MainActor in await model?.handleOutsideClick(at: point) }
        }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkPermissions() }
        }
        timer.tolerance = 0.25
        permissionTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.checkPermissions() }
        })
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.applicationRefreshTask?.cancel()
                    self.applicationRefreshTask = Task { [weak self] in
                        do { try await Task.sleep(for: .seconds(1)) } catch { return }
                        guard let self else { return }
                        self.applicationRefreshTask = nil
                        await self.model?.refreshAfterApplicationChange()
                    }
                }
            })
        }
        startupTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard let self else { return }
            if !UserDefaults.standard.bool(forKey: "HasOpenedAppDrop") {
                UserDefaults.standard.set(true, forKey: "HasOpenedAppDrop")
                self.toggleTray()
            } else if model.hasAccessibility {
                await model.refresh()
            }
        }
    }

    private func toggleTray(tab: TrayTab = .grouped) {
        guard let model, let button = bar?.dot.button else { return }
        let wasForwardingMenu = model.isForwardingMenu
        if wasForwardingMenu && model.isBusy { return }
        if popover.isShown {
            if tab == .menuBarApps { model.selectTab(tab) }
            else { popover.performClose(nil) }
            return
        }
        model.prepareTray(tab: tab)
        // Reuse the current item list so opening the tray does not reveal and
        // re-hide the menu bar. The first discovery runs after the popup opens.
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        if (wasForwardingMenu || !model.hasDiscoveredItems) && model.hasAccessibility && !model.isBusy {
            Task { await model.refresh() }
        }
    }

    private func checkPermissions() {
        guard let model else { return }
        if model.updatePermissions(), model.hasAccessibility {
            permissionRefreshPending = true
        }
        guard model.hasAccessibility else {
            permissionRefreshPending = false
            return
        }
        guard permissionRefreshPending, !model.isBusy else { return }
        permissionRefreshPending = false
        permissionRefreshTask = Task { [weak model] in await model?.refresh() }
    }

    private func writePreview(view: NSView, path: String) throws {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw CocoaError(.fileWriteUnknown)
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: URL(fileURLWithPath: path))
        print("Popover preview: \(path)")
    }

    func popoverDidClose(_ notification: Notification) {
        guard !CommandLine.arguments.contains("--smoke-test") else { return }
        model?.trayDidClose()
    }

    func applicationWillTerminate(_ notification: Notification) {
        startupTask?.cancel()
        applicationRefreshTask?.cancel()
        permissionTimer?.invalidate()
        permissionRefreshTask?.cancel()
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        bar?.remove()
    }
}

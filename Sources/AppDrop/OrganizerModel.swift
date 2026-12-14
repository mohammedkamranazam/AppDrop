import AppKit
import Combine
import ServiceManagement
import OSLog

@MainActor
final class OrganizerModel: ObservableObject {
    @Published private(set) var items: [MenuExtra] = []
    @Published private(set) var isBusy = false
    @Published private(set) var hasAccessibility = false
    @Published private(set) var hasScreenRecording = CGPreflightScreenCaptureAccess()
    @Published private(set) var isOrdered = false
    private(set) var hasDiscoveredItems = false
    @Published var message: String?
    @Published private(set) var selection: TraySelection
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled

    let bar: MenuBarController
    private let service: MenuExtraService
    private let store: PlacementStore
    private let logger = Logger(subsystem: "local.AppDrop", category: "Organizer")
    private var menuTask: Task<Void, Never>?
    private var temporaryMove: StatusItemMove?
    private(set) var isForwardingMenu = false
    private var canHide = false
    var closeTray: (() -> Void)?

    var groupedItems: [MenuExtra] { items.filter { selection.placement(for: $0.id) == .grouped } }

    init(bar: MenuBarController, service: MenuExtraService = MenuExtraService(), defaults: UserDefaults = .standard) {
        let store = PlacementStore(defaults: defaults)
        self.store = store
        self.service = service
        self.bar = bar
        selection = TraySelection(placements: store.load())
        hasAccessibility = service.isTrusted
    }

    @discardableResult
    func updatePermissions() -> Bool {
        let trusted = service.isTrusted
        let screenRecording = CGPreflightScreenCaptureAccess()
        let changed = hasAccessibility != trusted || hasScreenRecording != screenRecording
        hasAccessibility = trusted
        hasScreenRecording = screenRecording
        if !trusted && (changed || !items.isEmpty || bar.isHidden) {
            cancelForwarding()
            items = []
            hasDiscoveredItems = false
            canHide = false
            bar.reveal()
        }
        if trusted && message == OrganizerError.permission.localizedDescription {
            message = nil
        }
        return changed
    }

    func refresh() async {
        guard !isBusy, !isForwardingMenu else { return }
        updatePermissions()
        isBusy = true
        defer {
            isBusy = false
            finishLayout()
        }
        message = nil
        canHide = false
        bar.reveal()
        do {
            try await settle()
            try await prepareItems()
            try await synchronize(with: selection)
            do {
                let images = try await service.captureIcons(items)
                for index in items.indices { items[index].image = images[items[index].id] }
            } catch {
                report(error, prefix: "Icon snapshots unavailable; using app icons.")
            }
        } catch {
            report(error)
        }
    }

    func setSelected(id: String, selected: Bool) async {
        guard !isBusy, !isForwardingMenu else { return }
        isBusy = true
        message = nil
        canHide = false
        defer { isBusy = false; finishLayout() }
        bar.reveal()
        do {
            try await settle()
            try await prepareItems()
            guard items.contains(where: { $0.id == id }) else { throw OrganizerError.disappeared }
            var proposed = selection
            proposed.setSelected(selected, id: id)
            try await synchronize(with: proposed)
            selection = proposed
            store.save(selection.placements)
        } catch {
            report(error)
        }
    }

    func selectTab(_ tab: TrayTab) {
        selection.open(tab: tab)
    }

    func refreshAfterApplicationChange() async {
        guard service.isTrusted, !isBusy, !isForwardingMenu else { return }
        // Opening an app from a forwarded menu can itself trigger a launch
        // notification. Leave the spacer alone when no extra has changed.
        if bar.isHidden, let current = try? service.discover(),
           current.count == items.count, current.allSatisfy({ extra in
               items.contains { $0.id == extra.id && $0.pid == extra.pid }
           }) { return }
        await refresh()
    }

    func showAll() async {
        guard !isBusy else { return }
        await finishForwarding()
        canHide = false
        bar.reveal()
    }

    func activate(id: String, rightClick: Bool = false, modifiers: CGEventFlags = []) async {
        guard !isBusy, !isForwardingMenu else { return }
        guard let item = groupedItems.first(where: { $0.id == id }) else {
            message = OrganizerError.disappeared.localizedDescription
            return
        }
        guard canHide || items.allSatisfy({ $0.placement == selection.placement(for: $0.id) }) else {
            message = OrganizerError.arrangement.localizedDescription
            return
        }
        isBusy = true
        isForwardingMenu = true
        canHide = true
        message = nil
        closeTray?()
        defer { isBusy = false }
        do {
            // Show All may have left the group expanded. Collapse it before
            // moving a single window, and keep the spacer extended throughout.
            if !bar.isHidden {
                guard bar.hide() else { throw OrganizerError.arrangement }
                try await settle()
            }
            // Right clicks start on mouse-down. Let the user release the
            // button before sending a separate Command gesture.
            while NSEvent.pressedMouseButtons != 0 && isForwardingMenu {
                try await Task.sleep(for: .milliseconds(40))
            }
            guard isForwardingMenu, let divider = bar.dividerFrame, let dot = bar.dotFrame else {
                throw OrganizerError.arrangement
            }
            let move = try service.planMove(item, divider: divider, dot: dot)
            temporaryMove = move
            let anchor = try await service.bringForward(item, move: move)
            guard isForwardingMenu, bar.isHidden else { return }
            let existing = service.popupWindows(pid: item.pid, anchor: anchor)
            try service.activate(item, at: anchor, rightClick: rightClick, modifiers: modifiers)
            monitorMenu(item, anchor: anchor, existingWindows: existing)
        } catch {
            updatePermissions()
            guard hasAccessibility else { return }
            await finishForwarding()
            report(error)
            let alert = NSAlert()
            alert.messageText = "Could not open this menu-bar item"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    private func monitorMenu(_ item: MenuExtra, anchor: CGRect, existingWindows: Set<CGWindowID>) {
        menuTask = Task { [weak self] in
            let start = ContinuousClock.now
            var interaction = MenuInteraction()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                guard let self, self.isForwardingMenu else { return }
                let windows = self.service.popupWindows(pid: item.pid, anchor: anchor)
                let hasPopup = !windows.isSubset(of: existingWindows)
                let finished = interaction.isFinished(after: start.duration(to: .now),
                                                      selected: !hasPopup && self.service.isSelected(item),
                                                      popupVisible: hasPopup)
                if finished && NSEvent.pressedMouseButtons == 0 {
                    self.menuTask = nil
                    await self.finishForwarding()
                    return
                }
            }
        }
    }

    func cancelForwarding() {
        menuTask?.cancel()
        menuTask = nil
        temporaryMove = nil
        isForwardingMenu = false
    }

    func finishForwarding() async {
        let move = temporaryMove
        cancelForwarding()
        guard let move, bar.isHidden, service.isTrusted else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await service.putBack(move)
        } catch {
            report(error)
        }
    }

    func prepareTray(tab: TrayTab = .grouped) {
        selection.open(tab: tab)
        updatePermissions()
    }

    func trayDidClose() {
        selection.open()
        if !isBusy { finishLayout() }
    }

    func requestAccessibility() {
        updatePermissions()
        guard !hasAccessibility else {
            Task { await refresh() }
            return
        }
        service.requestAccessibility()
        openPrivacy("Accessibility")
    }

    func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    func requestScreenRecording() {
        _ = CGRequestScreenCaptureAccess()
        openPrivacy("ScreenCapture")
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            launchAtLogin = SMAppService.mainApp.status == .enabled
            if SMAppService.mainApp.status == .requiresApproval {
                message = "Approve AppDrop in System Settings → General → Login Items."
                SMAppService.openSystemSettingsLoginItems()
            }
        } catch { report(error, prefix: "Could not change launch at login.") }
    }

    private func moveAndVerify(id: String, placement: ItemPlacement) async throws {
        guard bar.isOrdered, let divider = bar.dividerFrame else { throw OrganizerError.arrangement }
        guard let item = items.first(where: { $0.id == id }) else { throw OrganizerError.disappeared }
        guard item.placement != placement else { return }
        try await service.move(item, to: placement, divider: divider)
        try await settle()
        try scan()
        guard items.first(where: { $0.id == id })?.placement == placement else {
            throw OrganizerError.moveRejected
        }
    }

    private func prepareItems() async throws {
        updatePermissions()
        guard hasAccessibility else { throw OrganizerError.permission }
        try scan()
        if !bar.isOrdered {
            guard let divider = bar.dividerFrame, let dot = bar.dotFrame else {
                throw OrganizerError.arrangement
            }
            try await service.moveSpacer(from: divider, beside: dot)
            try await settle()
            try scan()
        }
        guard isOrdered else { throw OrganizerError.arrangement }
    }

    private func synchronize(with desired: TraySelection) async throws {
        for id in items.map(\.id) {
            try await moveAndVerify(id: id, placement: desired.placement(for: id))
        }
        guard items.allSatisfy({ $0.placement == desired.placement(for: $0.id) }) else {
            throw OrganizerError.moveRejected
        }
        canHide = true
    }

    private func scan() throws {
        updatePermissions()
        isOrdered = bar.isOrdered
        let previousImages = Dictionary(uniqueKeysWithValues: items.compactMap { item in
            item.image.map { (item.id, $0) }
        })
        let discovered = try service.discover()
        updatePermissions()
        guard hasAccessibility else { throw OrganizerError.permission }
        hasDiscoveredItems = true
        guard let divider = bar.dividerFrame else {
            items = discovered
            throw OrganizerError.arrangement
        }
        items = discovered.filter { abs($0.frame.midY - divider.midY) < 8 }.map { item in
            var item = item
            item.placement = MenuBarGeometry.placement(of: item.frame, divider: divider)
            item.image = previousImages[item.id]
            return item
        }
    }

    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(300))
    }

    private func finishLayout() {
        guard canHide, !isForwardingMenu, !bar.isHidden else { return }
        guard !groupedItems.isEmpty else {
            bar.reveal()
            return
        }
        if !bar.hide() {
            canHide = false
            isOrdered = false
            message = OrganizerError.arrangement.localizedDescription
        }
    }

    private func report(_ error: Error, prefix: String = "") {
        let text = [prefix, error.localizedDescription].filter { !$0.isEmpty }.joined(separator: " ")
        logger.error("\(text, privacy: .public)")
        message = text
    }

    private func openPrivacy(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)"),
              NSWorkspace.shared.open(url) else {
            message = "Open System Settings → Privacy & Security → \(pane) manually."
            return
        }
    }
}

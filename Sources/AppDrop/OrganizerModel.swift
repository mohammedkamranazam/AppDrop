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
    private var forwardedPID: pid_t?
    private var canHide = false
    var closeTray: (() -> Void)?

    var groupedItems: [MenuExtra] { items.filter { selection.placement(for: $0.id) == .grouped } }
    var isForwardingMenu: Bool { forwardedPID != nil }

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
        guard !isBusy else { return }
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
        guard !isBusy else { return }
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
        guard service.isTrusted, forwardedPID == nil else { return }
        await refresh()
    }

    func showAll() {
        canHide = false
        bar.reveal()
    }

    func activate(id: String, rightClick: Bool = false, modifiers: CGEventFlags = []) async {
        guard !isBusy else { return }
        guard selection.placement(for: id) == .grouped else {
            message = "Select this item in Menu Bar Apps before opening it from Grouped."
            return
        }
        isBusy = true
        canHide = false
        forwardedPID = items.first { $0.id == id }?.pid
        closeTray?()
        bar.reveal()
        defer { isBusy = false }
        do {
            try await settle()
            try scan()
            guard let item = items.first(where: { $0.id == id }) else { throw OrganizerError.disappeared }
            try service.activate(item, rightClick: rightClick, modifiers: modifiers)
        } catch {
            forwardedPID = nil
            report(error)
            let alert = NSAlert()
            alert.messageText = "Could not open this menu-bar item"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    func handleOutsideClick(at point: CGPoint) async {
        guard !isBusy, let pid = forwardedPID else { return }
        // Leave the real menu and custom panels alone until an outside click.
        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        guard let dot = bar.dotFrame, point.y > dot.maxY,
              !service.hasOpenMenu(pid: pid) else { return }
        forwardedPID = nil
        await refresh()
    }

    func prepareTray(tab: TrayTab = .grouped) {
        forwardedPID = nil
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
        guard canHide, forwardedPID == nil else { return }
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

import SwiftUI
import AppKit

struct TrayView: View {
    @ObservedObject var model: OrganizerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
                Text("AppDrop").font(.headline)
                Spacer()
                if model.isBusy { ProgressView().controlSize(.small) }
                Menu {
                    Toggle("Launch at login", isOn: Binding(
                        get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }
                    ))
                    if !model.hasScreenRecording {
                        Button("Enable menu-bar icon snapshots…") { model.requestScreenRecording() }
                    }
                    Button("Show all menu-bar items") { Task { await model.showAll() } }
                    Divider()
                    Button("Quit AppDrop") { NSApp.terminate(nil) }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("AppDrop options")
                .disabled(model.isBusy)
            }
            Picker("Apps", selection: Binding(
                get: { model.selection.tab }, set: { model.selectTab($0) }
            )) {
                ForEach(TrayTab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .disabled(model.isBusy)
            if !model.hasAccessibility {
                permissionSetup
            } else {
                Label("Accessibility enabled", systemImage: "checkmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if model.selection.tab == .grouped {
                groupedTray
            } else {
                menuBarApps
            }
            if let message = model.message,
               model.hasAccessibility || message != OrganizerError.permission.localizedDescription {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Divider()
            HStack {
                Button("Refresh") { Task { await model.refresh() } }
                    .disabled(model.isBusy)
                Spacer()
                Text("\(model.groupedItems.count) grouped").font(.caption).foregroundStyle(.tertiary)
                Button("Quit") { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding(16)
        .frame(width: 364)
    }

    private var permissionSetup: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("macOS has not authorized this running AppDrop build.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Open Accessibility Settings…") { model.requestAccessibility() }
                Button("Show app") { model.revealAppInFinder() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            Text("Already switched on? Remove the old AppDrop entry and add this exact copy, then quit and reopen AppDrop:")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(Bundle.main.bundleURL.path)
                .font(.caption2).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Text("Permission is rechecked automatically. Refresh also checks again. Nothing is uploaded.")
                .font(.caption).foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var groupedTray: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.groupedItems.isEmpty {
                Text("No grouped apps yet").font(.subheadline.weight(.medium))
                Text("Select apps in Menu Bar Apps to bring them here and hide their menu-bar icons.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Choose apps") { model.selectTab(.menuBarApps) }
                    .controlSize(.small)
                    .disabled(model.isBusy)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 12)], spacing: 16) {
                        ForEach(model.groupedItems) { item in
                            MenuExtraTile(item: item, isEnabled: !model.isBusy && model.hasAccessibility) { right, flags in
                                Task { await model.activate(id: item.id, rightClick: right, modifiers: flags) }
                            }
                        }
                    }
                    .padding(4)
                }
                .frame(height: 264)
                Text("Click or right-click an app. Only its icon appears in the menu bar and hides again when you’re done.")
                    .font(.caption).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var menuBarApps: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Select to show in Grouped and hide from the menu bar. Unselect to keep it in the menu bar. Every discovered item stays listed here.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.items.isEmpty {
                Text(model.hasAccessibility
                     ? "No accessible menu-bar apps found. Click Refresh after their menu icons appear."
                     : "Waiting for macOS Accessibility authorization.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(model.items) { item in
                            Toggle(isOn: Binding(
                                get: { model.selection.placement(for: item.id) == .grouped },
                                set: { selected in
                                    Task { await model.setSelected(id: item.id, selected: selected) }
                                }
                            )) {
                                HStack(spacing: 8) {
                                    Image(nsImage: item.image ?? item.applicationIcon)
                                        .resizable().scaledToFit().frame(width: 28, height: 28)
                                    Text(item.name).font(.caption).lineLimit(2)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .toggleStyle(.checkbox)
                            .disabled(model.isBusy || !model.isOrdered || !model.hasAccessibility)
                            .padding(.vertical, 4)
                        }
                    }
                }
                .frame(height: 264)
            }
        }
    }
}

struct MenuExtraTile: View {
    let item: MenuExtra
    let isEnabled: Bool
    let action: (Bool, CGEventFlags) -> Void

    var body: some View {
        VStack(spacing: 4) {
            ExtraButton(image: item.applicationIcon, name: item.name,
                        isEnabled: isEnabled, action: action)
                .frame(width: 68, height: 64)
            Text(item.name).font(.system(size: 11)).lineLimit(2)
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
        }
        .help(item.name)
    }
}

private struct ExtraButton: NSViewRepresentable {
    let image: NSImage
    let name: String
    let isEnabled: Bool
    let action: (Bool, CGEventFlags) -> Void

    func makeNSView(context: Context) -> ForwardingButton {
        let button = ForwardingButton()
        button.bezelStyle = .regularSquare
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyUpOrDown
        button.target = button
        button.action = #selector(ForwardingButton.pressed)
        return button
    }

    func updateNSView(_ button: ForwardingButton, context: Context) {
        button.image = image
        button.toolTip = name
        button.setAccessibilityLabel(name)
        button.isEnabled = isEnabled
        button.forward = action
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ForwardingButton, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height else { return nil }
        return CGSize(width: width, height: height)
    }
}

private final class ForwardingButton: NSButton {
    var forward: ((Bool, CGEventFlags) -> Void)?

    @objc func pressed() { send(right: false, event: NSApp.currentEvent) }

    override func rightMouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        send(right: true, event: event)
    }

    private func send(right: Bool, event: NSEvent?) {
        var flags: CGEventFlags = []
        if event?.modifierFlags.contains(.option) == true { flags.insert(.maskAlternate) }
        if event?.modifierFlags.contains(.shift) == true { flags.insert(.maskShift) }
        if event?.modifierFlags.contains(.control) == true { flags.insert(.maskControl) }
        if event?.modifierFlags.contains(.command) == true { flags.insert(.maskCommand) }
        forward?(right, flags)
    }
}

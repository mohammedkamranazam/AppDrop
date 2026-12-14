import AppKit

enum ItemPlacement: String, Codable {
    case grouped
    case outside
}

enum TrayTab: String, CaseIterable {
    case grouped = "Grouped"
    case menuBarApps = "Menu Bar Apps"
}

struct TraySelection {
    private(set) var tab: TrayTab = .grouped
    private(set) var placements: [String: ItemPlacement]

    init(placements: [String: ItemPlacement]) {
        self.placements = placements
    }

    func placement(for id: String) -> ItemPlacement {
        placements[id] ?? .outside
    }

    mutating func setSelected(_ selected: Bool, id: String) {
        placements[id] = selected ? .grouped : .outside
    }

    mutating func open(tab: TrayTab = .grouped) {
        self.tab = tab
    }
}

enum MenuBarGeometry {
    static let dividerLength: CGFloat = 8

    static func isOrdered(divider: CGRect, dot: CGRect) -> Bool {
        divider.width > 0 && dot.width > 0 &&
        abs(divider.midY - dot.midY) < 4 && divider.maxX <= dot.minX + 1
    }

    static func isPopup(_ frame: CGRect, layer: Int, anchor: CGRect) -> Bool {
        guard !frame.isEmpty, frame.maxY > anchor.maxY + 8 else { return false }
        if layer >= NSWindow.Level.popUpMenu.rawValue { return true }
        // Ordinary app windows can also open flush with the top of the desktop.
        return layer > NSWindow.Level.normal.rawValue && abs(frame.minY - anchor.maxY) <= 32 &&
            frame.minX - 24 <= anchor.midX && frame.maxX + 24 >= anchor.midX
    }

    static func placement(of item: CGRect, divider: CGRect) -> ItemPlacement {
        item.midX < divider.midX ? .grouped : .outside
    }

    static func isVisible(_ item: CGRect, on display: CGRect, excluding blockedArea: CGRect? = nil) -> Bool {
        item.width > 0 && item.height > 0 && display.contains(item) &&
        !(blockedArea?.intersects(item) ?? false)
    }

    static func identity(owner: String, label: String, occurrence: Int) -> String {
        // Length prefixes avoid collisions with punctuation in app-provided labels.
        "\(owner.utf8.count):\(owner)\(label.utf8.count):\(label):\(occurrence)"
    }
}

struct PlacementStore {
    let defaults: UserDefaults
    private let key = "MenuExtraPlacements.v1"

    func load() -> [String: ItemPlacement] {
        let raw = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        return raw.compactMapValues(ItemPlacement.init(rawValue:))
    }

    func save(_ values: [String: ItemPlacement]) {
        defaults.set(values.mapValues(\.rawValue), forKey: key)
    }
}

import Foundation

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
    static func isOrdered(divider: CGRect, dot: CGRect) -> Bool {
        divider.width > 0 && dot.width > 0 &&
        abs(divider.midY - dot.midY) < 4 && divider.maxX <= dot.minX + 1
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

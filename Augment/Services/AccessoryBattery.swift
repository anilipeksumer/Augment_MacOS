import Foundation

/// A connected mouse, keyboard or headset that reports its charge.
struct AccessoryBattery: Identifiable, Equatable {
    struct Part: Equatable {
        /// "Left", "Right" or "Case" for earbuds, empty otherwise.
        let name: String
        let level: Int
        let isCharging: Bool
    }

    let id: String
    let name: String
    let category: String
    var parts: [Part]

    /// The level that matters: the emptiest part in use.
    var level: Int {
        let worn = parts.filter { $0.name != "Case" }
        return (worn.isEmpty ? parts : worn).map(\.level).min() ?? 0
    }

    var symbol: String {
        switch category {
        case "Mouse": return "computermouse.fill"
        case "Keyboard": return "keyboard.fill"
        case "Trackpad": return "rectangle.and.hand.point.up.left.fill"
        case "Game Controller", "Gamepad": return "gamecontroller.fill"
        case "Headphone", "Headphones", "Headset", "Earbuds", "Audio Battery Case": return "headphones"
        default: return "dot.radiowaves.left.and.right"
        }
    }

    /// From macOS's power source descriptions. Earbuds come as one entry per
    /// part with the same group.
    static func parse(_ sources: [[String: Any]]) -> [AccessoryBattery] {
        var result: [AccessoryBattery] = []
        for source in sources where source["Type"] as? String == "Accessory Source" {
            guard let name = source["Name"] as? String, let current = source["Current Capacity"] as? Int,
                  let full = source["Max Capacity"] as? Int, full > 0 else { continue }
            let part = Part(name: source["Part Identifier"] as? String ?? "",
                            level: min(max(Int((Double(current) / Double(full) * 100).rounded()), 0), 100),
                            isCharging: source["Is Charging"] as? Bool ?? false)
            let id = source["Group Identifier"] as? String ?? source["Accessory Identifier"] as? String ?? name
            if let i = result.firstIndex(where: { $0.id == id }) {
                result[i].parts.append(part)
            } else {
                result.append(AccessoryBattery(id: id, name: name, category: source["Accessory Category"] as? String ?? "", parts: [part]))
            }
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

/// Decides when a low battery deserves a notice: once at 20, 10 and 5%.
struct AccessoryBatteryAlerts {
    private var last: [String: Int] = [:]
    private var hasBaseline = false

    /// Devices already low at launch stay quiet; one that connects low doesn't.
    mutating func update(_ devices: [AccessoryBattery]) -> [AccessoryBattery] {
        defer { hasBaseline = true }
        return devices.filter { device in
            let old = last[device.id] ?? (hasBaseline ? 100 : device.level)
            last[device.id] = device.level
            guard !device.parts.contains(where: { $0.isCharging && $0.name != "Case" }) else { return false }
            return [20, 10, 5].contains { old > $0 && device.level <= $0 }
        }
    }
}

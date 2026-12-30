import CoreGraphics
import Foundation

/// One window's place, as a fraction of its display's usable area, so it
/// still fits after a resolution change. Top-left origin.
struct SavedWindow: Codable, Equatable {
    var bundleID: String
    var title: String
    var display: String
    var unit: CGRect
}

/// A named set of window places. Windows are stored front to back.
struct WindowArrangement: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var windows: [SavedWindow]
    /// The displays that were connected when it was saved.
    var displays: [String]
    /// Applied by itself when exactly these displays are connected.
    var isAutomatic = false

    /// Apps in it, front to back, without repeats.
    var bundleIDs: [String] {
        windows.reduce(into: []) { if !$0.contains($1.bundleID) { $0.append($1.bundleID) } }
    }
}

enum ArrangementMath {
    static func unit(_ frame: CGRect, in area: CGRect) -> CGRect {
        guard area.width > 0, area.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        return CGRect(x: (frame.minX - area.minX) / area.width, y: (frame.minY - area.minY) / area.height,
                      width: frame.width / area.width, height: frame.height / area.height)
    }

    /// Back to points, never larger than the display and with the title bar reachable.
    static func frame(_ unit: CGRect, in area: CGRect) -> CGRect {
        let width = min(unit.width, 1) * area.width, height = min(unit.height, 1) * area.height
        let x = area.minX + unit.minX * area.width, y = area.minY + unit.minY * area.height
        return CGRect(x: min(max(x, area.minX - width + 80), area.maxX - 80),
                      y: min(max(y, area.minY), area.maxY - 40), width: width, height: height)
    }

    /// For each saved window of an app, which open window takes its place:
    /// the same title first, then whatever is left, in order.
    static func match(saved: [String], open: [String]) -> [Int?] {
        var free = Array(open.indices)
        var result = [Int?](repeating: nil, count: saved.count)
        for (i, title) in saved.enumerated() where !title.isEmpty {
            if let slot = free.firstIndex(where: { open[$0] == title }) { result[i] = free.remove(at: slot) }
        }
        for i in saved.indices where result[i] == nil && !free.isEmpty { result[i] = free.removeFirst() }
        return result
    }

    /// The arrangement to apply after the displays changed, if any.
    static func automatic(_ all: [WindowArrangement], from old: Set<String>, to new: Set<String>) -> WindowArrangement? {
        guard old != new, !new.isEmpty else { return nil }
        return all.first { $0.isAutomatic && Set($0.displays) == new }
    }
}

import AppKit
import Foundation

struct BatteryInfo {
    let level: Int
    let isCharging: Bool
    let isPluggedIn: Bool
}

/// Shown for a moment beside the closed notch.
struct PowerBadge: Equatable {
    enum Kind { case connected, disconnected, low }
    let kind: Kind
    let level: Int
    /// Which accessory it is about; the Mac itself when nil.
    var device: String?

    /// What a change deserves, if anything.
    static func forChange(from old: BatteryInfo?, to new: BatteryInfo?) -> PowerBadge? {
        guard let old, let new else { return nil }
        if new.isPluggedIn != old.isPluggedIn {
            return PowerBadge(kind: new.isPluggedIn ? .connected : .disconnected, level: new.level)
        }
        if !new.isPluggedIn, [20, 10, 5].contains(where: { old.level > $0 && new.level <= $0 }) {
            return PowerBadge(kind: .low, level: new.level)
        }
        return nil
    }
}

struct ShelfItem: Identifiable, Hashable {
    let id = UUID()
    let url: URL
    var name: String { url.lastPathComponent }
    var icon: NSImage? { NSWorkspace.shared.icon(forFile: url.path) }
}

struct MediaInfo {
    let title: String
    let artist: String
    let appName: String
    let appIcon: NSImage?
    let albumArt: NSImage?
    let isPlaying: Bool
    let duration: Double?
    let elapsedTime: Double?
    /// Used for AppleScript / MR routing; avoids localized app names like "Müzik".
    let appBundleID: String?
    let isJSDisabled: Bool
}

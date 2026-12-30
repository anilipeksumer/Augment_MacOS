import CoreFoundation
import Foundation

/// Settings as one file, to keep or take to another Mac.
enum SettingsBackup {
    /// Personal content, files on this Mac, its displays and what has been
    /// asked on it stay here. Clipboard history isn't a setting at all.
    static let excluded: Set<String> = [
        AppGroupKey.didCompleteOnboarding, AppGroupKey.hasRequestedAccessibilityPrompt, AppGroupKey.pendingFinderBridgeHostLaunch,
        AppGroupKey.notchQuickNoteText, AppGroupKey.notchShelfURLs, AppGroupKey.lockedScreenIDs
    ]

    static func make(version: String, read: (String) -> Any?) throws -> Data {
        var settings: [String: Any] = [:]
        for (key, standard) in PreferenceDefaults.registrationValues where !excluded.contains(key) {
            settings[key] = read(key) ?? standard
        }
        return try PropertyListSerialization.data(fromPropertyList: ["app": "Augment", "version": version, "settings": settings], format: .xml, options: 0)
    }

    /// Only settings this version knows, and only values of the right kind.
    /// Nil when it isn't one of these files.
    static func read(_ data: Data) -> [String: Any]? {
        guard let file = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              file["app"] as? String == "Augment", let settings = file["settings"] as? [String: Any] else { return nil }
        return settings.filter { key, value in
            guard !excluded.contains(key), let standard = PreferenceDefaults.registrationValues[key] else { return false }
            switch standard {
            case is [String]: return value is [String]
            case is String: return value is String
            case is Bool: return CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID()
            default: return value is NSNumber && CFGetTypeID(value as CFTypeRef) != CFBooleanGetTypeID()
            }
        }
    }
}

import CoreAudio
import Foundation

/// Which apps are sending sound to an output right now, straight from Core
/// Audio. Needs no permission.
enum AudioActivity {
    /// `nil` when this macOS can't tell.
    static func isAudible(bundleID: String) -> Bool? {
        guard #available(macOS 14.2, *) else { return nil }
        // Browsers play through helper processes; Safari's belong to WebKit.
        let prefixes = bundleID == "com.apple.Safari" ? [bundleID, "com.apple.WebKit"] : [bundleID]
        return objects().contains { object in
            guard uint32(object, kAudioProcessPropertyIsRunningOutput) != 0, let id = bundleIdentifier(object) else { return false }
            return prefixes.contains { id == $0 || id.hasPrefix($0 + ".") }
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    @available(macOS 14.2, *)
    private static func objects() -> [AudioObjectID] {
        var property = address(kAudioHardwarePropertyProcessObjectList)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &property, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func uint32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32 {
        var property = address(selector)
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &property, 0, nil, &size, &value) == noErr ? value : 0
    }

    @available(macOS 14.2, *)
    private static func bundleIdentifier(_ object: AudioObjectID) -> String? {
        var property = address(kAudioProcessPropertyBundleID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &property, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}

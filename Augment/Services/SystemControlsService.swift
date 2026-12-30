import AppKit
import Combine
import AudioToolbox
import CoreAudio
import Foundation

/// Brightness and volume for the notch's control row, the way Control
/// Center shows them: the built-in screen's brightness (or an external
/// monitor's over DDC when one is connected) and the current output
/// device's volume.
@MainActor
final class SystemControlsService: ObservableObject {
    static let shared = SystemControlsService()

    /// 0...1
    @Published private(set) var brightness: Double = 0.5
    /// 0...1
    @Published private(set) var volume: Double = 0.5
    @Published private(set) var isMuted = false
    @Published private(set) var canSetBrightness = false
    @Published private(set) var canSetVolume = false
    @Published private(set) var outputDeviceName = ""
    /// Screenshot hook: shows this name instead of the (system-localised) device name.
    var outputDeviceNameOverride: String? { didSet { if let o = outputDeviceNameOverride { outputDeviceName = o } } }
    @Published private(set) var isMicMuted = false
    @Published private(set) var hasMicrophone = false
    @Published private(set) var outputs: [AudioOutputDevice] = []
    @Published private(set) var inputs: [AudioOutputDevice] = []
    @Published private(set) var outputUID = ""
    @Published private(set) var inputUID = ""

    private init() {}

    // MARK: - Choosing devices

    func selectOutput(_ uid: String) {
        // Picking the speakers by hand is not the same as losing headphones.
        AudioRouteWatcher.shared.ignoreNextChange()
        Self.setDefaultDevice(uid, kAudioHardwarePropertyDefaultOutputDevice)
        refreshAudio()
    }

    func selectInput(_ uid: String) {
        Self.setDefaultDevice(uid, kAudioHardwarePropertyDefaultInputDevice)
        refreshAudio()
    }

    private static func setDefaultDevice(_ uid: String, _ selector: AudioObjectPropertySelector) {
        guard var device = allDevices().first(where: { Self.uid(of: $0) == uid }) else { return }
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                   UInt32(MemoryLayout<AudioDeviceID>.size), &device)
    }

    private static func allDevices() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        return AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr ? ids : []
    }

    /// The devices macOS itself would offer as a default in that direction.
    private static func devices(_ scope: AudioObjectPropertyScope) -> [AudioOutputDevice] {
        allDevices().compactMap { device in
            var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceCanBeDefaultDevice, mScope: scope,
                                                     mElement: kAudioObjectPropertyElementMain)
            var allowed = UInt32(0)
            var size = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &allowed) == noErr, allowed != 0,
                  let uid = uid(of: device), let name = name(of: device), !name.hasPrefix("Augment Mixer") else { return nil }
            return AudioOutputDevice(uid: uid, name: name)
        }
    }

    private static func uid(of device: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    /// The screen the notch lives on (built-in when there is one).
    private var targetDisplayID: CGDirectDisplayID? {
        (NSScreen.screens.first(where: { $0.hasNotch }) ?? NSScreen.main)?.displayID
    }

    /// Re-reads the current values; call when the notch opens.
    func refresh() {
        let displays = DisplayBrightnessService.shared
        if let id = targetDisplayID, let display = displays.displays.first(where: { $0.id == id }) {
            let live = display.method == .native ? DisplayBrightnessService.nativeBrightness(id).map(Double.init) : nil
            brightness = live ?? display.brightness
            canSetBrightness = true
        } else {
            canSetBrightness = false
        }
        refreshAudio()
    }

    func refreshAudio() {
        outputs = Self.devices(kAudioDevicePropertyScopeOutput)
        inputs = Self.devices(kAudioDevicePropertyScopeInput)
        outputUID = Self.defaultOutputDevice().flatMap(Self.uid) ?? ""
        inputUID = Self.defaultInputDevice().flatMap(Self.uid) ?? ""
        if let mic = Self.defaultInputDevice() {
            hasMicrophone = true
            isMicMuted = Self.isInputMuted(mic)
        } else {
            hasMicrophone = false
        }
        if let device = Self.defaultOutputDevice(), let value = Self.volume(of: device) {
            volume = Double(value)
            isMuted = Self.isMuted(device)
            outputDeviceName = outputDeviceNameOverride ?? Self.name(of: device) ?? ""
            canSetVolume = true
        } else {
            canSetVolume = false
        }
    }

    func setBrightness(_ value: Double) {
        let clamped = min(max(value, 0), 1)
        brightness = clamped
        guard let id = targetDisplayID else { return }
        DisplayBrightnessService.shared.setBrightness(clamped, for: id)
    }

    func setVolume(_ value: Double) {
        let clamped = min(max(value, 0), 1)
        volume = clamped
        guard let device = Self.defaultOutputDevice() else { return }
        Self.setVolume(Float(clamped), of: device)
        if isMuted && clamped > 0 {
            Self.setMuted(false, device)
            isMuted = false
        }
    }

    func toggleMute() {
        guard let device = Self.defaultOutputDevice() else { return }
        isMuted.toggle()
        Self.setMuted(isMuted, device)
    }

    // MARK: - Microphone

    /// Mutes the default input. Uses the device's mute switch when it has
    /// one, otherwise drops its input volume to zero (restored on unmute).
    func toggleMicrophone() {
        guard let mic = Self.defaultInputDevice() else { return }
        let mute = !Self.isInputMuted(mic)
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                                 mScope: kAudioDevicePropertyScopeInput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var settable: DarwinBoolean = false
        if AudioObjectHasProperty(mic, &address),
           AudioObjectIsPropertySettable(mic, &address, &settable) == noErr, settable.boolValue {
            var value = UInt32(mute ? 1 : 0)
            AudioObjectSetPropertyData(mic, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
        } else {
            address.mSelector = kAudioDevicePropertyVolumeScalar
            if mute {
                var current = Float32(1)
                var size = UInt32(MemoryLayout<Float32>.size)
                AudioObjectGetPropertyData(mic, &address, 0, nil, &size, &current)
                UserDefaults.standard.set(Double(current), forKey: "augment.micVolumeBeforeMute")
            }
            var value = Float32(mute ? 0 : (UserDefaults.standard.object(forKey: "augment.micVolumeBeforeMute") as? Double ?? 0.75))
            AudioObjectSetPropertyData(mic, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
        }
        isMicMuted = Self.isInputMuted(mic)
    }

    private static func defaultInputDevice() -> AudioDeviceID? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != 0 ? device : nil
    }

    private static func isInputMuted(_ device: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                                 mScope: kAudioDevicePropertyScopeInput,
                                                 mElement: kAudioObjectPropertyElementMain)
        // Judge by whatever `toggleMicrophone` would use. Some headsets report
        // a fixed input volume of 0 that says nothing about being muted.
        var settable: DarwinBoolean = false
        if AudioObjectHasProperty(device, &address),
           AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue {
            var value = UInt32(0)
            var size = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr && value != 0
        }
        address.mSelector = kAudioDevicePropertyVolumeScalar
        guard AudioObjectHasProperty(device, &address),
              AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else { return false }
        var volume = Float32(1)
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume) == noErr && volume == 0
    }

    // MARK: - Output volume (Core Audio)

    private static func defaultOutputDevice() -> AudioDeviceID? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != 0 ? device : nil
    }

    private static func name(of device: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }

    private static var volumeAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func volume(of device: AudioDeviceID) -> Float? {
        var address = volumeAddress
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func setVolume(_ value: Float, of device: AudioDeviceID) {
        var address = volumeAddress
        var v = Float32(value)
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
    }

    private static var muteAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func isMuted(_ device: AudioDeviceID) -> Bool {
        var address = muteAddress
        guard AudioObjectHasProperty(device, &address) else { return false }
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    private static func setMuted(_ muted: Bool, _ device: AudioDeviceID) {
        var address = muteAddress
        guard AudioObjectHasProperty(device, &address) else { return }
        var value = UInt32(muted ? 1 : 0)
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }
}

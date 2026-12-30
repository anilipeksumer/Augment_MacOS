import AppKit
import IOKit

/// A three-finger tap on the trackpad acts as a middle click. Finger data
/// comes from the framework macOS itself uses; it is looked up at run time,
/// so without it the feature just does nothing. Only finger counts and their
/// middle are looked at, and nothing is kept.
@MainActor
final class TrackpadTapService {
    static let shared = TrackpadTapService()

    private typealias Frame = @convention(c) (UnsafeRawPointer?, UnsafeRawPointer?, Int32, Double, Int32) -> Int32
    private typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    private typealias Register = @convention(c) (UnsafeRawPointer, Frame) -> Void
    private typealias Start = @convention(c) (UnsafeRawPointer, Int32) -> Int32
    private typealias Stop = @convention(c) (UnsafeRawPointer) -> Int32
    private typealias Surface = @convention(c) (UnsafeRawPointer, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32

    private static let library = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY)
    private static func function<T>(_ name: String, _ type: T.Type) -> T? {
        library.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: type) }
    }

    /// Only used by the trackpad's own callback thread.
    nonisolated(unsafe) private static var tap = ThreeFingerTap()

    private var devices: CFArray?
    private var isOn = false
    private var wake: NSObjectProtocol?
    private var port: IONotificationPortRef?
    private var restart: Task<Void, Never>?
    private(set) var padCount = 0

    func start() {
        guard !isOn else { return }
        isOn = true
        connect()
        // The connection doesn't survive sleep, and trackpads come and go.
        wake = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { TrackpadTapService.shared.reconnect() }
        }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        var found: io_iterator_t = 0
        IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, IOServiceMatching("AppleMultitouchDevice"), { _, iterator in
            TrackpadTapService.drain(iterator)
            MainActor.assumeIsolated { TrackpadTapService.shared.reconnect() }
        }, nil, &found)
        // Already-connected ones are listed first and have been handled.
        Self.drain(found)
    }

    func stop() {
        guard isOn else { return }
        isOn = false
        restart?.cancel()
        if let wake { NSWorkspace.shared.notificationCenter.removeObserver(wake) }
        wake = nil
        if let port { IONotificationPortDestroy(port) }
        port = nil
        disconnect()
    }

    nonisolated private static func drain(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
    }

    private func reconnect() {
        restart?.cancel()
        restart = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, let self, self.isOn else { return }
            self.disconnect()
            self.connect()
        }
    }

    private static let onFrame: Frame = { _, touches, count, time, _ in
        var center = CGPoint.zero
        if let touches, count > 0 {
            // Each finger is 96 bytes; its place on the pad is at 32 and 36.
            for index in 0..<Int(count) {
                center.x += CGFloat(touches.loadUnaligned(fromByteOffset: index * 96 + 32, as: Float.self)) / CGFloat(count)
                center.y += CGFloat(touches.loadUnaligned(fromByteOffset: index * 96 + 36, as: Float.self)) / CGFloat(count)
            }
        }
        let isPressed = count >= 3 && CGEventSource.buttonState(.combinedSessionState, button: .left)
        if TrackpadTapService.tap.add(fingers: Int(count), center: center, isPressed: isPressed, time: time) { TrackpadTapService.middleClick() }
        return 0
    }

    private func connect() {
        guard let list = Self.function("MTDeviceCreateList", CreateList.self)?()?.takeRetainedValue(),
              let register = Self.function("MTRegisterContactFrameCallback", Register.self),
              let start = Self.function("MTDeviceStart", Start.self) else { return }
        devices = list
        padCount = 0
        for pad in pads() {
            register(pad, Self.onFrame)
            _ = start(pad, 0)
            padCount += 1
        }
    }

    private func disconnect() {
        if let unregister = Self.function("MTUnregisterContactFrameCallback", Register.self), let stop = Self.function("MTDeviceStop", Stop.self) {
            for pad in pads() {
                unregister(pad, Self.onFrame)
                _ = stop(pad)
            }
        }
        devices = nil
    }

    /// Trackpads are wider than tall; a Magic Mouse is the other way round.
    private func pads() -> [UnsafeRawPointer] {
        guard let devices, let surface = Self.function("MTDeviceGetSensorSurfaceDimensions", Surface.self) else { return [] }
        return (0..<CFArrayGetCount(devices)).compactMap { CFArrayGetValueAtIndex(devices, $0) }.filter {
            var width: Int32 = 0, height: Int32 = 0
            _ = surface($0, &width, &height)
            return width > height
        }
    }

    nonisolated private static func middleClick() {
        guard let place = CGEvent(source: nil)?.location else { return }
        for type in [CGEventType.otherMouseDown, .otherMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: place, mouseButton: .center)?.post(tap: .cghidEventTap)
        }
    }

    /// macOS can use the same tap for Look Up; then both would happen.
    static var isTapTaken: Bool {
        ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"].contains {
            CFPreferencesCopyAppValue("TrackpadThreeFingerTapGesture" as CFString, $0 as CFString) as? Int == 2
        }
    }
}

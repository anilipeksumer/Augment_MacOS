import Foundation
import IOKit.ps
import notify

/// Charge of connected accessories, from the same list macOS's own battery
/// menu uses. Needs no Bluetooth permission. Devices that don't report a
/// level to macOS aren't in it.
@MainActor
final class AccessoryBatteryService: ObservableObject {
    static let shared = AccessoryBatteryService()

    @Published private(set) var devices: [AccessoryBattery] = []
    var onLow: ((AccessoryBattery) -> Void)?

    private var alerts = AccessoryBatteryAlerts()
    private var tokens: [Int32] = []
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        alerts = AccessoryBatteryAlerts()
        for name in ["attach", "source", "timeremaining"] {
            var token: Int32 = 0
            let status = notify_register_dispatch("com.apple.system.accpowersources.\(name)", &token, .main) { _ in
                MainActor.assumeIsolated { AccessoryBatteryService.shared.refresh() }
            }
            if status == UInt32(NOTIFY_STATUS_OK) { tokens.append(token) }
        }
        // Those notices aren't documented, so also look now and then.
        let timer = Timer(timeInterval: 300, repeats: true) { _ in
            Task { @MainActor in AccessoryBatteryService.shared.refresh() }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    func stop() {
        tokens.forEach { notify_cancel($0) }
        tokens = []
        timer?.invalidate()
        timer = nil
        devices = []
    }

    func refresh() {
        guard timer != nil else { return }
        let now = AccessoryBattery.parse(Self.sources())
        if now != devices { devices = now }
        alerts.update(now).forEach { onLow?($0) }
    }

    private typealias CopySources = @convention(c) (Int32) -> Unmanaged<CFTypeRef>?
    /// The public call lists only the Mac's own battery; this one also takes a
    /// kind. Looked up at run time, so a macOS without it just shows nothing.
    private static let copySources: CopySources? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "IOPSCopyPowerSourcesByType")
        .map { unsafeBitCast($0, to: CopySources.self) }
    private static let accessories: Int32 = 4

    static func sources() -> [[String: Any]] {
        guard let info = copySources?(accessories)?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return [] }
        return list.compactMap { IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any] }
    }
}

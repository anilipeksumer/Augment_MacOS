import AppKit
import ServiceManagement

/// Whether macOS opens Augment at login. Every feature lives in the menu bar
/// app, so without this they all silently stop after a restart while the
/// Finder extension (which macOS runs on its own) keeps showing its menu.
enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func setEnabled(_ enable: Bool) {
        do {
            if enable { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Augment: launch at login change failed: %@", error.localizedDescription)
        }
        // Switched off earlier in System Settings: only the user can allow it.
        if enable && SMAppService.mainApp.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    private static let promptedKey = "augment.launchAtLoginPrompted"

    /// Asks once per install. Never registers without the user's answer, and
    /// skips development builds, whose path would be registered instead.
    @MainActor
    static func promptIfNeeded() {
        guard !isEnabled, Bundle.main.bundlePath.hasPrefix("/Applications/"),
              !UserDefaults.standard.bool(forKey: promptedKey) else { return }
        UserDefaults.standard.set(true, forKey: promptedKey)
        let alert = NSAlert()
        alert.messageText = Localizer.string("login.alert_title")
        alert.informativeText = Localizer.string("login.alert_body")
        alert.addButton(withTitle: Localizer.string("login.enable"))
        alert.addButton(withTitle: Localizer.string("finderext.later"))
        alert.present { if $0 { setEnabled(true) } }
    }
}

extension NSAlert {
    /// Posted right before an alert opens, so the notch gets out of its way.
    static let willPresentNotification = Notification.Name("augment.alertWillPresent")

    /// Shows the alert and reports whether the first button was chosen.
    ///
    /// Calling `runModal` from a task or a dispatched block holds up the main
    /// queue for as long as the alert is open: the notch couldn't close and
    /// covered the buttons. A run loop block doesn't have that problem.
    @MainActor
    func present(_ completion: @escaping @MainActor (Bool) -> Void = { _ in }) {
        NotificationCenter.default.post(name: Self.willPresentNotification, object: nil)
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
            MainActor.assumeIsolated {
                NSApp.activate(ignoringOtherApps: true)
                completion(self.runModal() == .alertFirstButtonReturn)
            }
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
}

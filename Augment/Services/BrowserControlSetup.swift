import AppKit
import ApplicationServices

/// Lets the notch control media in a browser. macOS hands play/pause to
/// whichever app played last, so the only way to reach a particular tab is
/// the browser's own "Allow JavaScript from Apple Events" switch, which is
/// off by default. Chrome ignores that switch unless the user clicks it, on
/// purpose, so Augment only explains it and opens the menu it is in.
@MainActor
enum BrowserControlSetup {
    private static var waiting: Task<Void, Never>?

    static func run(bundleID: String) {
        let name = MediaInfoFactory.displayName(forBundleID: bundleID)?.replacingOccurrences(of: ".app", with: "") ?? "Web"
        Task { @MainActor in
            let allowed = await Task.detached { MediaAccess.isAllowed(bundleID) }.value
            guard allowed else {
                FeaturePermission.automation(bundleID: bundleID).request()
                return
            }
            if bundleID == "com.apple.Safari" {
                showManualSteps(name, safari: true)
            } else {
                guard await ask(name) else { return }
                NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.activate(options: [])
                try? await Task.sleep(nanoseconds: 500_000_000)
                let shown = await Task.detached { showSwitch(bundleID: bundleID) }.value
                if !shown { showManualSteps(name, safari: false) }
            }
            waitUntilAllowed(bundleID)
        }
    }

    /// Notices the user's click, so the controls appear by themselves.
    private static func waitUntilAllowed(_ bundleID: String) {
        waiting?.cancel()
        waiting = Task { @MainActor in
            for _ in 0..<60 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { return }
                if await Task.detached(operation: { BrowserMediaProvider.acceptsScripts(bundleID) }).value {
                    MediaManager.shared.fire()
                    return
                }
            }
        }
    }

    private static func ask(_ name: String) async -> Bool {
        let alert = NSAlert()
        alert.messageText = String(format: Localizer.string("browser.title"), name)
        alert.informativeText = String(format: Localizer.string("browser.body"), name)
        alert.addButton(withTitle: Localizer.string("browser.on"))
        alert.addButton(withTitle: Localizer.string("browser.cancel"))
        return await withCheckedContinuation { answer in alert.present { answer.resume(returning: $0) } }
    }

    private static func showManualSteps(_ name: String, safari: Bool) {
        let alert = NSAlert()
        alert.messageText = String(format: Localizer.string("browser.title"), name)
        alert.informativeText = Localizer.string(safari ? "browser.manual_safari" : "browser.manual")
        alert.present()
    }

    /// Opens the menus down to the switch and leaves the click to the user.
    /// The item is found in any language: its name always contains both
    /// "JavaScript" and "Apple".
    nonisolated private static func showSwitch(bundleID: String) -> Bool {
        guard AXIsProcessTrusted(),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return false }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 1)
        var bar: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXMenuBarAttribute as CFString, &bar) == .success,
              let menuBar = AXElementCoercion.element(bar), let path = pathToSwitch(from: menuBar, depth: 0) else { return false }
        // Everything above the switch itself: the menu's title, then the submenu.
        let parents = path.dropLast().filter {
            var role: AnyObject?
            AXUIElementCopyAttributeValue($0, kAXRoleAttribute as CFString, &role)
            return (role as? String) == kAXMenuBarItemRole || (role as? String) == kAXMenuItemRole
        }
        guard !parents.isEmpty else { return false }
        for parent in parents {
            AXUIElementSetMessagingTimeout(parent, 1)
            // An open menu may keep the call from returning; that isn't a failure.
            AXUIElementPerformAction(parent, kAXPressAction as CFString)
            usleep(300_000)
        }
        return true
    }

    nonisolated private static func pathToSwitch(from element: AXUIElement, depth: Int) -> [AXUIElement]? {
        guard depth < 7 else { return nil }
        var title: AnyObject?
        AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &title)
        if let title = title as? String, title.contains("JavaScript"), title.contains("Apple") { return [element] }
        var children: AnyObject?
        AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children)
        for child in (children as? [AXUIElement]) ?? [] {
            if let path = pathToSwitch(from: child, depth: depth + 1) { return [element] + path }
        }
        return nil
    }
}

import AppKit
import ApplicationServices
import Carbon

/// Remembers where windows are and puts them back: from a shortcut, a menu,
/// or by itself when the same displays are connected again.
@MainActor
final class WindowArrangementService: ObservableObject {
    static let shared = WindowArrangementService()
    static let shortcutLimit = 9

    @Published private(set) var arrangements: [WindowArrangement]
    @Published private(set) var isBusy = false

    private let preferences = SharedPreferences.shared
    private let queue = DispatchQueue(label: "com.anilipeksumer.augment.arrangements", qos: .userInitiated)
    private var hotKeys: [GlobalHotKey] = []
    private var observer: NSObjectProtocol?
    private var displayChange: Task<Void, Never>?
    private var knownDisplays: Set<String> = []
    /// Changes with every apply, so a newer one stops the older one's waiting.
    private var run = UUID()

    private init() {
        arrangements = (try? JSONDecoder().decode([WindowArrangement].self, from: Data(preferences.windowArrangements.utf8))) ?? []
    }

    // MARK: Lifecycle

    func start() {
        guard observer == nil else { return }
        knownDisplays = Set(Self.displays().map(\.id))
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.displaysChanged() }
            }
        registerHotKeys()
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        displayChange?.cancel()
        hotKeys = []
        run = UUID()
    }

    private func registerHotKeys() {
        // Freed first: an old key's deinit clears the handler of its number.
        hotKeys = []
        guard observer != nil else { return }
        let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        hotKeys = zip(arrangements, digits).enumerated().map { index, pair in
            let id = pair.0.id
            return GlobalHotKey(id: 20 + UInt32(index), keyCode: UInt32(pair.1), modifiers: UInt32(controlKey | optionKey)) {
                Task { @MainActor in WindowArrangementService.shared.apply(id) }
            }
        }
    }

    /// macOS sends several of these while displays settle; act on the last.
    private func displaysChanged() {
        displayChange?.cancel()
        displayChange = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, !Task.isCancelled else { return }
            let now = Set(Self.displays().map(\.id))
            let match = ArrangementMath.automatic(self.arrangements, from: self.knownDisplays, to: now)
            self.knownDisplays = now
            // Nobody pressed anything, so only move what is already open.
            if let match { self.apply(match.id, opensApps: false) }
        }
    }

    /// Stands in for the saved list without storing it.
    func setForTesting(_ list: [WindowArrangement]) { arrangements = list }

    // MARK: Editing

    func saveCurrent() {
        capture { [weak self] windows, displays in
            guard let self else { return }
            let format = Localizer.string("arr.default_name")
            let names = Set(self.arrangements.map(\.name))
            let name = (1...).lazy.map { String(format: format, $0) }.first { !names.contains($0) }!
            self.update { $0.append(WindowArrangement(name: name, windows: windows, displays: displays)) }
        }
    }

    /// Keeps the name and shortcut, replaces the windows.
    func replace(_ id: UUID) {
        capture { [weak self] windows, displays in
            self?.edit(id) { $0.windows = windows; $0.displays = displays }
        }
    }

    func rename(_ id: UUID, to name: String) { edit(id) { $0.name = name } }

    func delete(_ id: UUID) { update { $0.removeAll { $0.id == id } } }

    func setAutomatic(_ id: UUID, _ on: Bool) {
        guard let target = arrangements.first(where: { $0.id == id }) else { return }
        update { all in
            for i in all.indices {
                if all[i].id == id { all[i].isAutomatic = on }
                // Only one can answer to the same displays.
                else if on && Set(all[i].displays) == Set(target.displays) { all[i].isAutomatic = false }
            }
        }
    }

    private func edit(_ id: UUID, _ change: (inout WindowArrangement) -> Void) {
        update { all in
            if let i = all.firstIndex(where: { $0.id == id }) { change(&all[i]) }
        }
    }

    private func update(_ change: (inout [WindowArrangement]) -> Void) {
        let before = arrangements.map(\.id)
        change(&arrangements)
        if let data = try? JSONEncoder().encode(arrangements) { preferences.windowArrangements = String(decoding: data, as: UTF8.self) }
        if before != arrangements.map(\.id) { registerHotKeys() }
    }

    // MARK: Saving

    private func capture(_ done: @escaping @MainActor ([SavedWindow], [String]) -> Void) {
        guard !isBusy else { return }
        guard AXIsProcessTrusted() else { FeaturePermission.accessibility.request(); return }
        isBusy = true
        let displays = Self.displays()
        let apps = Self.visibleApps()
        queue.async {
            let windows = apps.flatMap { app in ArrangementWindows.saved(pid: app.pid, bundleID: app.bundleID, displays: displays) }
            DispatchQueue.main.async {
                self.isBusy = false
                if windows.isEmpty { NSSound.beep() } else { done(windows, displays.map(\.id)) }
            }
        }
    }

    /// Regular apps with a window on screen, front to back.
    private static func visibleApps() -> [(pid: pid_t, bundleID: String)] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var seen: Set<pid_t> = [getpid()]
        return info.compactMap { window in
            guard window[kCGWindowLayer as String] as? Int == 0, let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  seen.insert(pid).inserted, let app = NSRunningApplication(processIdentifier: pid),
                  app.activationPolicy == .regular, let id = app.bundleIdentifier else { return nil }
            return (pid, id)
        }
    }

    // MARK: Applying

    func apply(_ id: UUID, opensApps: Bool = true) {
        guard let arrangement = arrangements.first(where: { $0.id == id }) else { return }
        guard AXIsProcessTrusted() else { FeaturePermission.accessibility.request(); return }
        QuickPanelController.shared.close()
        let token = UUID()
        run = token
        let displays = Self.displays()
        // Back to front, so the frontmost ends up on top.
        for bundleID in arrangement.bundleIDs.reversed() {
            let windows = arrangement.windows.filter { $0.bundleID == bundleID }
            place(windows, of: bundleID, displays: displays, token: token, opensApps: opensApps,
                  comesForward: bundleID == arrangement.bundleIDs.first)
        }
    }

    private func place(_ windows: [SavedWindow], of bundleID: String, displays: [ArrangementDisplay], token: UUID,
                       opensApps: Bool, comesForward: Bool) {
        let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first { $0.activationPolicy == .regular }
        if app?.isHidden == true { app?.unhide() }
        Task { [weak self] in
            guard let self else { return }
            var placed = false
            if let app { placed = await self.move(windows, pid: app.processIdentifier, displays: displays) }
            if !placed && opensApps {
                placed = await self.openAndMove(windows, bundleID: bundleID, displays: displays, token: token)
            }
            if placed && comesForward && self.run == token {
                NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.activate(options: [.activateIgnoringOtherApps])
            }
        }
    }

    /// Opens the app, or asks a running one for a window, and waits for it.
    private func openAndMove(_ windows: [SavedWindow], bundleID: String, displays: [ArrangementDisplay], token: UUID) async -> Bool {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        guard let app = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration) else { return false }
        for _ in 0..<24 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard run == token, !app.isTerminated else { return false }
            if await move(windows, pid: app.processIdentifier, displays: displays) {
                // Many apps put their windows back themselves just after opening.
                try? await Task.sleep(nanoseconds: 700_000_000)
                guard run == token else { return false }
                return await move(windows, pid: app.processIdentifier, displays: displays)
            }
        }
        return false
    }

    private func move(_ windows: [SavedWindow], pid: pid_t, displays: [ArrangementDisplay]) async -> Bool {
        await withCheckedContinuation { done in
            queue.async { done.resume(returning: ArrangementWindows.place(windows, pid: pid, displays: displays) > 0) }
        }
    }

    // MARK: Displays

    /// The main display first. Usable areas in Accessibility coordinates.
    static func displays() -> [ArrangementDisplay] {
        NSScreen.screens.compactMap { screen in
            guard let id = screen.displayID else { return nil }
            let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue()
            let visible = screen.visibleFrame
            let corner = ScreenGeometry.convertToCG(CGPoint(x: visible.minX, y: visible.maxY))
            return ArrangementDisplay(id: uuid.map { CFUUIDCreateString(nil, $0) as String } ?? screen.localizedName,
                                      area: CGRect(origin: corner, size: visible.size))
        }
    }
}

struct ArrangementDisplay {
    let id: String
    let area: CGRect
}

/// The Accessibility side. Runs off the main thread, with short timeouts, so
/// an app that hangs can't hold up Augment.
enum ArrangementWindows {
    static func saved(pid: pid_t, bundleID: String, displays: [ArrangementDisplay]) -> [SavedWindow] {
        windows(pid: pid).compactMap { window in
            guard bool(window, kAXMinimizedAttribute) != true, let frame = frame(window) else { return nil }
            let overlap = { (d: ArrangementDisplay) -> CGFloat in
                let part = d.area.intersection(frame)
                return part.isNull ? 0 : part.width * part.height
            }
            guard let display = displays.max(by: { overlap($0) < overlap($1) }), overlap(display) > 0 else { return nil }
            return SavedWindow(bundleID: bundleID, title: title(window), display: display.id,
                               unit: ArrangementMath.unit(frame, in: display.area))
        }
    }

    /// Returns how many windows were placed.
    static func place(_ saved: [SavedWindow], pid: pid_t, displays: [ArrangementDisplay]) -> Int {
        let open = windows(pid: pid)
        let slots = ArrangementMath.match(saved: saved.map(\.title), open: open.map(title))
        var placed = 0
        for (window, slot) in zip(saved, slots).reversed() {
            guard let slot, let display = displays.first(where: { $0.id == window.display }) ?? displays.first else { continue }
            let target = open[slot]
            if bool(target, kAXMinimizedAttribute) == true {
                AXUIElementSetAttributeValue(target, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
            let frame = ArrangementMath.frame(window.unit, in: display.area)
            // A window can't outgrow the display it is on, so size it again
            // once it has moved.
            setSize(target, frame.size)
            setPosition(target, frame.origin)
            setSize(target, frame.size)
            AXUIElementPerformAction(target, kAXRaiseAction as CFString)
            placed += 1
        }
        return placed
    }

    /// Ordinary windows on this desktop; full screen ones can't be moved.
    static func windows(pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let all = value(app, kAXWindowsAttribute) as? [AXUIElement] else { return [] }
        return all.filter { window in
            AXUIElementSetMessagingTimeout(window, 0.5)
            return value(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole && bool(window, "AXFullScreen") != true
        }
    }

    static func title(_ window: AXUIElement) -> String { value(window, kAXTitleAttribute) as? String ?? "" }

    static func frame(_ window: AXUIElement) -> CGRect? {
        guard let origin = AXElementCoercion.point(from: value(window, kAXPositionAttribute)),
              let size = AXElementCoercion.size(from: value(window, kAXSizeAttribute)) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private static func value(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func bool(_ element: AXUIElement, _ name: String) -> Bool? { value(element, name) as? Bool }

    private static func setPosition(_ window: AXUIElement, _ point: CGPoint) {
        var point = point
        if let value = AXValueCreate(.cgPoint, &point) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) }
    }

    private static func setSize(_ window: AXUIElement, _ size: CGSize) {
        var size = size
        if let value = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value) }
    }
}

import AppKit
import ApplicationServices

/// Quits the chosen apps once their last window is closed. Closing a window
/// often only hides it, so the window server is asked what is really there.
@MainActor
final class LastWindowService {
    static let shared = LastWindowService()

    private var timer: Timer?
    private var bundleIDs: Set<String> = []
    /// Apps seen with a window; only those can lose their last one.
    private var hadWindows: Set<pid_t> = []
    private var empty: [pid_t: Int] = [:]
    private var isChecking = false

    func start(_ ids: [String]) {
        bundleIDs = Set(ids).subtracting(["com.apple.finder", Bundle.main.bundleIdentifier ?? ""])
        guard !bundleIDs.isEmpty else { return stop() }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.5, repeats: true) { _ in MainActor.assumeIsolated { LastWindowService.shared.check() } }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        hadWindows = []
        empty = [:]
    }

    private func check() {
        guard !isChecking else { return }
        let apps = NSWorkspace.shared.runningApplications.filter { bundleIDs.contains($0.bundleIdentifier ?? "") && !$0.isTerminated }
        let pids = Set(apps.map(\.processIdentifier))
        hadWindows.formIntersection(pids)
        empty = empty.filter { pids.contains($0.key) }
        let visible = apps.filter { !$0.isHidden && $0.isFinishedLaunching }
        guard !visible.isEmpty else { return }
        isChecking = true
        Task {
            let found = await Task.detached { AppWindows.hasWindow(visible.map(\.processIdentifier)) }.value
            isChecking = false
            guard timer != nil else { return }
            for app in visible {
                let pid = app.processIdentifier
                // Nil: the app didn't answer, so nothing is known.
                guard let has = found[pid] else { empty[pid] = nil; continue }
                if has {
                    hadWindows.insert(pid)
                    empty[pid] = nil
                } else if hadWindows.contains(pid) {
                    empty[pid, default: 0] += 1
                    // Twice in a row: some apps swap one window for another.
                    if empty[pid] == 2 {
                        hadWindows.remove(pid)
                        app.terminate()
                    }
                }
            }
        }
    }
}

enum AppWindows {
    private typealias Connection = @convention(c) () -> UInt32
    private typealias OrderedIn = @convention(c) (UInt32, CGWindowID, UnsafeMutablePointer<Bool>) -> Int32
    private static let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    private static func symbol<T>(_ name: String, _ type: T.Type) -> T? { dlsym(sky, name).map { unsafeBitCast($0, to: type) } }
    private static let connection = symbol("CGSMainConnectionID", Connection.self)?()
    private static let orderedIn = symbol("SLSWindowIsOrderedIn", OrderedIn.self)

    /// Whether each app has a window on any desktop, minimized ones included.
    static func hasWindow(_ pids: [pid_t]) -> [pid_t: Bool] {
        guard let connection, let orderedIn,
              let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [:] }
        var result: [pid_t: Bool] = [:]
        for pid in pids {
            // A closed window may live on, but is ordered out. One on another
            // desktop is still in.
            let isOpen = list.contains { window in
                guard window[kCGWindowOwnerPID as String] as? pid_t == pid, window[kCGWindowLayer as String] as? Int == 0,
                      let id = window[kCGWindowNumber as String] as? CGWindowID,
                      let bounds = (window[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }),
                      bounds.width >= 60, bounds.height >= 60 else { return false }
                var isIn = false
                // If that can't be told, it counts as open.
                return orderedIn(connection, id, &isIn) != 0 || isIn
            }
            if isOpen { result[pid] = true; continue }
            // Minimized ones are ordered out as well, but the app lists them.
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.5)
            var windows: AnyObject?
            switch AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows) {
            case .success: result[pid] = (windows as? [AXUIElement])?.isEmpty == false
            case .noValue: result[pid] = false
            default: break
            }
        }
        return result
    }
}

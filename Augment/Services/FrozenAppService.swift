import AppKit
import ApplicationServices

/// Notices when an app in use stops answering and offers to force it to quit.
/// Only the last two apps used are asked, so background apps can rest.
@MainActor
final class FrozenAppService {
    static let shared = FrozenAppService()

    private var timer: Timer?
    private var recent: [NSRunningApplication] = []
    private var count = FreezeCount()
    private var observer: NSObjectProtocol?
    private var isAsking = false
    private var shown: pid_t?
    private let notice = NoticePanel(row: 1)
    /// For tests.
    private(set) var frozen: Set<pid_t> = []

    func start(every interval: Double = 5) {
        guard timer == nil else { return }
        if let app = NSWorkspace.shared.frontmostApplication { use(app) }
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { if let app { FrozenAppService.shared.use(app) } }
        }
        let timer = Timer(timeInterval: interval, repeats: true) { _ in MainActor.assumeIsolated { FrozenAppService.shared.ask() } }
        timer.tolerance = interval / 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        recent = []
        count = FreezeCount()
        frozen = []
        notice.close()
        shown = nil
    }

    func use(_ app: NSRunningApplication) {
        guard app.processIdentifier != getpid(), app.activationPolicy == .regular else { return }
        recent.removeAll { $0.processIdentifier == app.processIdentifier }
        recent.insert(app, at: 0)
        // A frozen app stays watched until it recovers.
        recent = recent.enumerated().filter { $0.offset < 2 || frozen.contains($0.element.processIdentifier) }.map(\.element)
    }

    private func ask() {
        for app in recent where app.isTerminated {
            count.forget(app.processIdentifier)
            frozen.remove(app.processIdentifier)
            if shown == app.processIdentifier { notice.close(); shown = nil }
        }
        recent.removeAll(where: \.isTerminated)
        guard !isAsking, !recent.isEmpty else { return }
        isAsking = true
        let apps = recent.filter(\.isFinishedLaunching)
        Task {
            let answers = await Task.detached { apps.map { Self.answers($0.processIdentifier) } }.value
            isAsking = false
            guard timer != nil else { return }
            for (app, answered) in zip(apps, answers) {
                let pid = app.processIdentifier
                if count.add(pid, answered: answered) {
                    frozen.insert(pid)
                    show(app)
                } else if answered, frozen.remove(pid) != nil, shown == pid {
                    notice.close()
                    shown = nil
                }
            }
        }
    }

    /// Any answer will do, "not allowed" included. A busy app answers late.
    nonisolated private static func answers(_ pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.5)
        var role: AnyObject?
        return AXUIElementCopyAttributeValue(app, kAXRoleAttribute as CFString, &role) != .cannotComplete
    }

    private func show(_ app: NSRunningApplication) {
        shown = app.processIdentifier
        notice.show(icon: app.icon ?? NSImage(), title: String(format: Localizer.string("frozen.title"), app.localizedName ?? ""),
                    text: Localizer.string("frozen.text"), actions: [
                        .init(title: Localizer.string("frozen.wait")) {},
                        .init(title: Localizer.string("frozen.quit"), isDestructive: true) { app.forceTerminate() }
                    ])
    }
}

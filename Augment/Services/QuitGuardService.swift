import AppKit

/// ⌘Q only quits when it is held down for a moment.
final class QuitGuardService {
    static let shared = QuitGuardService()
    static let holdTime = 0.7

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    /// Only used on the tap thread.
    private var state = QuitGuard()
    /// Only used on the main thread.
    private var pending: DispatchWorkItem?
    @MainActor private lazy var notice = NoticePanel(row: 0)
    /// Replaced in tests.
    @MainActor var quit: (NSRunningApplication) -> Void = { $0.terminate() }

    func start() {
        guard tap == nil else { return }
        let events: [CGEventType] = [.keyDown, .keyUp, .flagsChanged]
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: events.reduce(0) { $0 | 1 << $1.rawValue },
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let service = Unmanaged<QuitGuardService>.fromOpaque(refcon).takeUnretainedValue()
                return service.handle(type, event) ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        if let source { EventTapThread.shared.add(source) }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let source { EventTapThread.shared.remove(source) }
        CFMachPortInvalidate(tap)
        self.tap = nil
        source = nil
        DispatchQueue.main.async { self.cancel() }
    }

    /// True to hold the event back.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        switch type {
        case .flagsChanged:
            if state.modifiersChanged(event.flags) { DispatchQueue.main.async { self.cancel() } }
            return false
        case .keyDown, .keyUp:
            // Ordinary typing stops here.
            guard event.flags.contains(.maskCommand) || state.isHolding else { return false }
            var length = 0
            var letters = [UniChar](repeating: 0, count: 4)
            event.keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &length, unicodeString: &letters)
            let isQ = length == 1 && (letters[0] == 113 || letters[0] == 81)
            switch state.key(down: type == .keyDown, isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                             isQ: isQ, isTab: event.getIntegerValueField(.keyboardEventKeycode) == 48, flags: event.flags) {
            case .pass: return false
            case .swallow: return true
            case .began: DispatchQueue.main.async { self.begin() }; return true
            case .ended: DispatchQueue.main.async { self.cancel() }; return true
            }
        default:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
    }

    private func begin() {
        MainActor.assumeIsolated {
            // Finder and the Dock don't quit.
            guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier != "com.apple.finder" else { return }
            notice.show(icon: app.icon ?? NSImage(), title: String(format: Localizer.string("quit.hold"), app.localizedName ?? ""), text: nil, seconds: 1.6)
            pending?.cancel()
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.pending = nil
                    self.notice.close()
                    self.quit(app)
                }
            }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.holdTime, execute: work)
        }
    }

    /// Let go too early: the hint stays up for its moment.
    private func cancel() {
        pending?.cancel()
        pending = nil
    }
}

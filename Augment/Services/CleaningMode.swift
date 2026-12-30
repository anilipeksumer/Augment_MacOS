import AppKit
import SwiftUI

/// Black screens and a keyboard that does nothing, to wipe both. Always ends
/// by itself, and the pointer keeps working for the button that ends it.
@MainActor
final class CleaningMode: ObservableObject {
    static let shared = CleaningMode()
    nonisolated static let seconds = 60

    @Published private(set) var left = 0
    private var windows: [NSWindow] = []
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var timer: Timer?
    private var screens: NSObjectProtocol?

    var isOn: Bool { tap != nil }

    /// False without Accessibility: the keyboard can't be locked then.
    @discardableResult
    func start(seconds: Int = CleaningMode.seconds) -> Bool {
        guard !isOn else { return true }
        // Keys, modifiers and the brightness, volume and media keys (14).
        let mask: CGEventMask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(1 << 14) { $0 | 1 << $1.rawValue }
        guard AXIsProcessTrusted(), let tap = CGEvent.tapCreate(
            tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, _ in
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    DispatchQueue.main.async { MainActor.assumeIsolated { CleaningMode.shared.rearm() } }
                    return Unmanaged.passUnretained(event)
                }
                return nil
            }, userInfo: nil) else { return false }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        if let source { EventTapThread.shared.add(source) }
        CGEvent.tapEnable(tap: tap, enable: true)
        left = seconds
        cover()
        screens = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { CleaningMode.shared.cover() }
        }
        let timer = Timer(timeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated {
                CleaningMode.shared.left -= 1
                if CleaningMode.shared.left <= 0 { CleaningMode.shared.stop() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        return true
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source { EventTapThread.shared.remove(source) }
            CFMachPortInvalidate(tap)
        }
        tap = nil
        source = nil
        if let screens { NotificationCenter.default.removeObserver(screens) }
        screens = nil
        windows.forEach { $0.orderOut(nil) }
        windows = []
    }

    private func rearm() { if let tap { CGEvent.tapEnable(tap: tap, enable: true) } }

    private func cover() {
        windows.forEach { $0.orderOut(nil) }
        windows = NSScreen.screens.map { screen in
            let window = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.hidesOnDeactivate = false
            window.backgroundColor = .black
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            window.contentView = CleaningHost(rootView: CleaningView())
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            return window
        }
    }
}

private final class CleaningHost: NSHostingView<CleaningView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct CleaningView: View {
    @ObservedObject private var mode = CleaningMode.shared

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "keyboard").font(.system(size: 34))
            Text(Localizer.string("clean.title")).font(.title2.weight(.semibold))
            Text(String(format: Localizer.string("clean.left"), mode.left)).monospacedDigit().opacity(0.7)
            Button(Localizer.string("clean.end")) { mode.stop() }.buttonStyle(.plain).padding(.horizontal, 18).padding(.vertical, 9)
                .background(.white.opacity(0.18), in: Capsule())
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
    }
}

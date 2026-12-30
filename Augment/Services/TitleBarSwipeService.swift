import AppKit
import ApplicationServices

/// Two-finger swipes on a window's title bar place the window. Only watches
/// scrolling, never holds it up; the window is looked up once per swipe.
final class TitleBarSwipeService {
    static let shared = TitleBarSwipeService()

    /// Called on the main actor with the window that was swiped on.
    var onSwipe: (@MainActor (AXUIElement, SnapDirection) -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    // Only used on the tap thread.
    private var swipe: TitleBarSwipe?
    private var origin = CGPoint.zero
    private var isNatural = true

    /// How far down from a window's top edge counts as its title bar.
    static let barHeight: CGFloat = 36

    func start() {
        guard tap == nil else { return }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
            eventsOfInterest: 1 << CGEventType.scrollWheel.rawValue,
            callback: { _, type, event, refcon in
                if let refcon { Unmanaged<TitleBarSwipeService>.fromOpaque(refcon).takeUnretainedValue().handle(type, event) }
                return Unmanaged.passUnretained(event)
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
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        guard type == .scrollWheel else {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        switch event.getIntegerValueField(.scrollWheelEventScrollPhase) {
        case 1: // began
            swipe = TitleBarSwipe()
            origin = event.location
            isNatural = UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true
        case 2: break // changed
        default:
            swipe = nil
            return
        }
        guard let direction = swipe?.add(dx: Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)),
                                         dy: Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)), natural: isNatural) else { return }
        let place = origin
        // Asking another app about its window may take a while.
        DispatchQueue.global(qos: .userInteractive).async { [self] in
            guard let window = Self.window(titleBarAt: place) else { return }
            let snap: SnapDirection
            switch direction {
            case .left: snap = .left
            case .right: snap = .right
            case .up: snap = .up
            case .down: snap = .down
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.onSwipe?(window, snap) } }
        }
    }

    /// The ordinary window whose title bar is at this point.
    static func window(titleBarAt point: CGPoint) -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.5)
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &element) == .success, let element else { return nil }
        func value(_ of: AXUIElement, _ name: String) -> AnyObject? {
            var result: AnyObject?
            return AXUIElementCopyAttributeValue(of, name as CFString, &result) == .success ? result : nil
        }
        let window = value(element, kAXRoleAttribute) as? String == kAXWindowRole ? element : AXElementCoercion.element(value(element, kAXWindowAttribute))
        guard let window, value(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
              value(window, "AXFullScreen") as? Bool != true,
              let top = AXElementCoercion.point(from: value(window, kAXPositionAttribute)) else { return nil }
        return (0...barHeight).contains(point.y - top.y) ? window : nil
    }
}

import CoreGraphics
import Foundation

/// Turns a mouse wheel's direction around and leaves the trackpad alone.
/// macOS has one setting for both.
final class ScrollDirectionService {
    static let shared = ScrollDirectionService()

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    func start() {
        guard tap == nil else { return }
        // Runs entirely on the tap thread: no main thread, no allocation.
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
            eventsOfInterest: 1 << CGEventType.scrollWheel.rawValue,
            callback: { _, type, event, refcon in
                if type == .scrollWheel {
                    if ScrollDirection.isWheel(event) { ScrollDirection.reverse(event) }
                } else if let refcon {
                    let service = Unmanaged<ScrollDirectionService>.fromOpaque(refcon).takeUnretainedValue()
                    if let tap = service.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                }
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
}

enum ScrollDirection {
    /// Fingers on a trackpad or Magic Mouse report phases; wheels don't.
    static func isWheel(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.scrollWheelEventScrollPhase) == 0
            && event.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0
    }

    static func reverse(_ event: CGEvent) {
        let axes: [(CGEventField, CGEventField, CGEventField)] = [
            (.scrollWheelEventDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventPointDeltaAxis1),
            (.scrollWheelEventDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2, .scrollWheelEventPointDeltaAxis2)
        ]
        for (line, fixed, point) in axes {
            // Setting the line count recalculates the other two, so read all first.
            let lines = event.getIntegerValueField(line)
            let exact = event.getDoubleValueField(fixed)
            let points = event.getIntegerValueField(point)
            event.setIntegerValueField(line, value: -lines)
            event.setDoubleValueField(fixed, value: -exact)
            event.setIntegerValueField(point, value: -points)
        }
    }
}

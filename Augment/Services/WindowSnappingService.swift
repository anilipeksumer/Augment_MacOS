import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Foundation
import os

/// A snap target the picker can place the frontmost window into.
enum SnapZone: String, CaseIterable, Identifiable {
    case leftHalf, rightHalf
    case topLeftQuarter, topRightQuarter, bottomLeftQuarter, bottomRightQuarter
    case leftThird, centerThird, rightThird

    var id: String { rawValue }

    /// Fraction of the screen's visible frame this zone occupies, expressed
    /// with AppKit's bottom-left origin (matches `NSScreen.visibleFrame`).
    var unitRect: CGRect {
        switch self {
        case .leftHalf:           return CGRect(x: 0,   y: 0, width: 0.5, height: 1)
        case .rightHalf:          return CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        case .topLeftQuarter:     return CGRect(x: 0,   y: 0.5, width: 0.5, height: 0.5)
        case .topRightQuarter:    return CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        case .bottomLeftQuarter:  return CGRect(x: 0,   y: 0,   width: 0.5, height: 0.5)
        case .bottomRightQuarter: return CGRect(x: 0.5, y: 0,   width: 0.5, height: 0.5)
        case .leftThird:          return CGRect(x: 0,       y: 0, width: 1.0 / 3, height: 1)
        case .centerThird:        return CGRect(x: 1.0 / 3, y: 0, width: 1.0 / 3, height: 1)
        case .rightThird:         return CGRect(x: 2.0 / 3, y: 0, width: 1.0 / 3, height: 1)
        }
    }

    func frame(in visibleFrame: CGRect) -> CGRect {
        let u = unitRect
        return CGRect(
            x: visibleFrame.minX + u.minX * visibleFrame.width,
            y: visibleFrame.minY + u.minY * visibleFrame.height,
            width: u.width * visibleFrame.width,
            height: u.height * visibleFrame.height
        )
    }
}

/// Fixed extra shortcuts, on the same keys Rectangle uses.
enum SnapExtra: Equatable {
    case zone(SnapZone)
    case nextDisplay, previousDisplay

    static func match(keyCode: UInt16, flags: CGEventFlags) -> SnapExtra? {
        if flags == [.maskControl, .maskAlternate] {
            switch Int(keyCode) {
            case kVK_ANSI_U: return .zone(.topLeftQuarter)
            case kVK_ANSI_I: return .zone(.topRightQuarter)
            case kVK_ANSI_J: return .zone(.bottomLeftQuarter)
            case kVK_ANSI_K: return .zone(.bottomRightQuarter)
            case kVK_ANSI_D: return .zone(.leftThird)
            case kVK_ANSI_F: return .zone(.centerThird)
            case kVK_ANSI_G: return .zone(.rightThird)
            default: return nil
            }
        }
        if flags == [.maskControl, .maskAlternate, .maskCommand] {
            switch Int(keyCode) {
            case kVK_RightArrow: return .nextDisplay
            case kVK_LeftArrow: return .previousDisplay
            default: return nil
            }
        }
        return nil
    }
}

/// Where a snapped window goes. Pure maths, in AppKit coordinates.
enum SnapGeometry {
    /// Half first; pressing again steps through two thirds and one third.
    static func side(_ direction: SnapDirection, current: CGRect, in visible: CGRect) -> CGRect {
        let fractions: [CGFloat] = [1.0 / 2, 2.0 / 3, 1.0 / 3]
        // Terminals and the like snap to their own grid, so allow some slack.
        let slack: CGFloat = 24
        let onEdge = direction == .left ? abs(current.minX - visible.minX) <= slack
                                        : abs(current.maxX - visible.maxX) <= slack
        let fullHeight = abs(current.height - visible.height) <= slack
        var next = 0
        if onEdge && fullHeight,
           let index = fractions.firstIndex(where: { abs(current.width - visible.width * $0) <= slack }) {
            next = (index + 1) % fractions.count
        }
        let width = visible.width * fractions[next]
        return CGRect(x: direction == .left ? visible.minX : visible.maxX - width,
                      y: visible.minY, width: width, height: visible.height)
    }

    /// Same relative place and size on another screen.
    static func move(_ frame: CGRect, from: CGRect, to: CGRect) -> CGRect {
        guard from.width > 0, from.height > 0 else { return to }
        let width = min(frame.width / from.width, 1) * to.width
        let height = min(frame.height / from.height, 1) * to.height
        let x = to.minX + (frame.minX - from.minX) / from.width * to.width
        let y = to.minY + (frame.minY - from.minY) / from.height * to.height
        return CGRect(x: min(max(x, to.minX), to.maxX - width), y: min(max(y, to.minY), to.maxY - height),
                      width: width, height: height)
    }
}

/// Moves another app's window through Accessibility.
enum AXWindowFrame {
    static func set(_ window: AXUIElement, to frame: CGRect, within visible: CGRect) {
        // macOS limits a window's size to the screen it is on, so size it,
        // move it, then size it again for the screen it landed on.
        setSize(window, frame.size)
        setTopLeft(window, CGPoint(x: frame.minX, y: frame.maxY))
        setSize(window, frame.size)

        // Some apps refuse to get this narrow; keep them on screen.
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &value) == .success,
              let actual = AXElementCoercion.size(from: value), actual.width > frame.width + 1 else { return }
        let x = max(visible.minX, min(frame.minX, visible.maxX - actual.width))
        if x != frame.minX { setTopLeft(window, CGPoint(x: x, y: frame.maxY)) }
    }

    private static func setTopLeft(_ window: AXUIElement, _ point: CGPoint) {
        var position = ScreenGeometry.convertToCG(point)
        guard let value = AXValueCreate(.cgPoint, &position) else { return }
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
    }

    private static func setSize(_ window: AXUIElement, _ size: CGSize) {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return }
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
    }
}

// MARK: - Snap direction & shortcut model

/// Cardinal directions a window can be snapped to.
enum SnapDirection: String, CaseIterable, Codable, Identifiable {
    case left, right, up, down

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .left:  return Localizer.string("snapping.left_half")
        case .right: return Localizer.string("snapping.right_half")
        case .up:    return Localizer.string("snapping.maximize")
        case .down:  return Localizer.string("snapping.restore_center")
        }
    }

    /// Default key code (Carbon virtual key code) for this direction.
    var defaultKeyCode: UInt16 {
        switch self {
        case .left:  return UInt16(kVK_LeftArrow)
        case .right: return UInt16(kVK_RightArrow)
        case .up:    return UInt16(kVK_UpArrow)
        case .down:  return UInt16(kVK_DownArrow)
        }
    }

    /// Default modifier flags (Cmd).
    var defaultModifiers: CGEventFlags {
        .maskCommand
    }
}

/// Persisted shortcut binding for a single snap direction.
struct SnapShortcut: Codable, Hashable {
    let modifiers: UInt64
    let keyCode: UInt16

    /// The modifier flags as `CGEventFlags` (for event-tap matching).
    var eventFlags: CGEventFlags {
        CGEventFlags(rawValue: modifiers)
    }

    /// The modifier flags as `NSEvent.ModifierFlags` (for UI display).
    var nsModifiers: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: UInt(modifiers & 0x00FF_FFFF))
    }
}

/// Full set of snap shortcut overrides, keyed by direction.
typealias SnapShortcutMap = [String: SnapShortcut]

// MARK: - Service

/// Installs a global CGEvent tap that intercepts configurable keyboard
/// shortcuts (default: Cmd + Arrow Keys) and snaps the frontmost window
/// to screen halves / maximized / restored.
///
/// The service requires Accessibility to be granted (it manipulates
/// windows through `AXUIElement`). It consumes matched key-down events
/// so the underlying app never sees them while snapping is active.
@MainActor
final class WindowSnappingService {

    /// Whether the event tap is currently installed and active.
    private(set) var isRunning = false

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    /// Cached shortcut configuration. Rebuilt every time the user changes
    /// preferences so the hot path (event callback) does zero JSON parsing.
    private var shortcuts: [SnapDirection: SnapShortcut] = [:] { didSet { publishWatchedKeys() } }

    /// Quarters, thirds and moving between displays.
    var extrasEnabled = false { didSet { publishWatchedKeys() } }

    private struct WatchedKeys {
        var combos: Set<SnapShortcut> = []
        var extras = false
    }
    /// Read on the tap thread, so ordinary ⌘ shortcuts never wait for the UI.
    private let watchedKeys = OSAllocatedUnfairLock(initialState: WatchedKeys())

    private func publishWatchedKeys() {
        let keys = WatchedKeys(combos: Set(shortcuts.values.map {
            SnapShortcut(modifiers: $0.eventFlags.intersection(MainActorTap.modifiers).rawValue, keyCode: $0.keyCode)
        }), extras: extrasEnabled)
        watchedKeys.withLock { $0 = keys }
    }

    /// The frame each window had before it was first snapped, so "down" can
    /// put it back.
    private var restoreFrames: [AXUIElement: CGRect] = [:]

    // MARK: - Public API

    func start(shortcutsJSON: String) {
        rebuildShortcuts(from: shortcutsJSON)
        guard !isRunning else { return }
        installEventTap()
    }

    func stop() {
        guard isRunning else { return }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let src = runLoopSource {
                EventTapThread.shared.remove(src)
            }
            eventTap = nil
            runLoopSource = nil
        }
        isRunning = false
    }

    func updateShortcuts(_ json: String) {
        rebuildShortcuts(from: json)
    }

    // MARK: - Event tap

    private func installEventTap() {
        // We need a reference to `self` inside the C callback. Store it
        // as an unretained pointer; the service's lifetime always exceeds
        // the tap's.
        let refcon = Unmanaged.passUnretained(self).toOpaque()

        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { proxy, type, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let service = Unmanaged<WindowSnappingService>.fromOpaque(refcon)
                    .takeUnretainedValue()
                return MainActorTap.deliver(type, event, relevant: service.isRelevant(type, event)) {
                    service.handleEvent(proxy: proxy, type: type, event: event)
                }
            },
            userInfo: refcon
        ) else {
            NSLog("Augment: WindowSnappingService – failed to create event tap (Accessibility?)")
            return
        }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        runLoopSource = source
        if let source { EventTapThread.shared.add(source) }
        CGEvent.tapEnable(tap: tap, enable: true)
        isRunning = true
    }

    // MARK: - Event handling

    nonisolated private func isRelevant(_ type: CGEventType, _ event: CGEvent) -> Bool {
        guard type == .keyDown else { return false }
        let flags = event.flags.intersection(MainActorTap.modifiers)
        guard !flags.isEmpty else { return false }
        let key = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let watched = watchedKeys.withLock { $0 }
        return watched.combos.contains(SnapShortcut(modifiers: flags.rawValue, keyCode: key))
            || (watched.extras && SnapExtra.match(keyCode: key, flags: flags) != nil)
    }

    private func handleEvent(
        proxy: CGEventTapProxy,
        type: CGEventType,
        event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        // Re-enable the tap if macOS disabled it (e.g. unresponsive timer).
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .keyDown, event.getIntegerValueField(.eventSourceUserData) != FinderOpenShortcutService.syntheticEventTag else {
            return Unmanaged.passUnretained(event)
        }

        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags

        // Strip away device-dependent bits so comparison is clean.
        let significantFlags = flags.intersection([
            .maskCommand, .maskShift, .maskAlternate, .maskControl
        ])

        for (direction, shortcut) in shortcuts {
            let wantedFlags = CGEventFlags(rawValue: shortcut.modifiers).intersection([
                .maskCommand, .maskShift, .maskAlternate, .maskControl
            ])
            if keyCode == shortcut.keyCode && significantFlags == wantedFlags {
                // Perform the snap on the main actor.
                DispatchQueue.main.async { [weak self] in
                    self?.snap(direction: direction)
                }
                return nil  // consume the event
            }
        }

        if extrasEnabled, let extra = SnapExtra.match(keyCode: keyCode, flags: significantFlags) {
            DispatchQueue.main.async { [weak self] in self?.apply(extra) }
            return nil
        }

        return Unmanaged.passUnretained(event)
    }

    // MARK: - Snap logic

    private struct Target {
        let window: AXUIElement
        let frame: CGRect
        let screen: NSScreen
    }

    private func frontWindow() -> Target? {
        guard let frontApp = NSWorkspace.shared.frontmostApplication else { return nil }
        let appElement = AXUIElementCreateApplication(frontApp.processIdentifier)

        var focusedValue: AnyObject?
        guard AXUIElementCopyAttributeValue(
            appElement, kAXFocusedWindowAttribute as CFString, &focusedValue
        ) == .success else { return nil }
        guard let window = AXElementCoercion.element(focusedValue) else { return nil }

        // Get the screen the window is mostly on.
        guard let windowFrame = axFrame(of: window),
              let screen = bestScreen(for: windowFrame) else { return nil }

        return Target(window: window, frame: windowFrame, screen: screen)
    }

    private func rememberFrame(of target: Target) {
        if restoreFrames.count > 100 { restoreFrames.removeAll() }
        if restoreFrames[target.window] == nil { restoreFrames[target.window] = target.frame }
    }

    private func apply(_ extra: SnapExtra) {
        guard let target = frontWindow() else { return }
        switch extra {
        case .zone(let zone):
            rememberFrame(of: target)
            let visible = target.screen.visibleFrame
            AXWindowFrame.set(target.window, to: zone.frame(in: visible), within: visible)
        case .nextDisplay, .previousDisplay:
            let screens = NSScreen.screens.sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
            guard screens.count > 1, let index = screens.firstIndex(of: target.screen) else { return }
            let step = extra == .nextDisplay ? 1 : screens.count - 1
            let visible = screens[(index + step) % screens.count].visibleFrame
            AXWindowFrame.set(target.window, to: SnapGeometry.move(target.frame, from: target.screen.visibleFrame, to: visible),
                              within: visible)
        }
    }

    private func snap(direction: SnapDirection) {
        if let target = frontWindow() { snap(target, direction) }
    }

    /// For a window that isn't necessarily the one in front.
    func snap(_ window: AXUIElement, direction: SnapDirection) {
        guard let frame = axFrame(of: window), let screen = bestScreen(for: frame) else { return }
        snap(Target(window: window, frame: frame, screen: screen), direction)
    }

    private func snap(_ target: Target, _ direction: SnapDirection) {
        let visibleFrame = target.screen.visibleFrame  // respects menu bar + Dock
        if direction != .down { rememberFrame(of: target) }

        let targetFrame: CGRect
        switch direction {
        case .left, .right:
            targetFrame = SnapGeometry.side(direction, current: target.frame, in: visibleFrame)
        case .up:
            targetFrame = visibleFrame
        case .down:
            if let saved = restoreFrames.removeValue(forKey: target.window) {
                targetFrame = saved
            } else {
                // Center the window at 60% of screen size.
                let w = visibleFrame.width * 0.6
                let h = visibleFrame.height * 0.6
                targetFrame = CGRect(
                    x: visibleFrame.midX - w / 2,
                    y: visibleFrame.midY - h / 2,
                    width: w,
                    height: h
                )
            }
        }

        AXWindowFrame.set(target.window, to: targetFrame, within: visibleFrame)
    }

    // MARK: - AX helpers

    private func axFrame(of window: AXUIElement) -> CGRect? {
        var posValue: AnyObject?
        var sizeValue: AnyObject?
        guard AXUIElementCopyAttributeValue(
            window, kAXPositionAttribute as CFString, &posValue
        ) == .success,
              AXUIElementCopyAttributeValue(
                window, kAXSizeAttribute as CFString, &sizeValue
              ) == .success else { return nil }

        guard let point = AXElementCoercion.point(from: posValue),
              let size = AXElementCoercion.size(from: sizeValue) else { return nil }

        // AX uses top-left origin (CG coords). Convert to AppKit for
        // screen matching.
        let appKitPoint = ScreenGeometry.convertFromCG(point)
        return CGRect(
            x: appKitPoint.x,
            y: appKitPoint.y - size.height,  // bottom-left origin
            width: size.width,
            height: size.height
        )
    }

    private func bestScreen(for frame: CGRect) -> NSScreen? {
        var bestOverlap: CGFloat = 0
        var bestScreen: NSScreen?
        for screen in NSScreen.screens {
            let overlap = screen.frame.intersection(frame)
            let area = overlap.width * overlap.height
            if area > bestOverlap {
                bestOverlap = area
                bestScreen = screen
            }
        }
        return bestScreen ?? NSScreen.main
    }

    // MARK: - Shortcut parsing

    func rebuildShortcuts(from json: String) {
        shortcuts = Self.shortcuts(from: json)
    }

    nonisolated static func shortcuts(from json: String) -> [SnapDirection: SnapShortcut] {
        if json.isEmpty {
            // Use defaults: Cmd + Arrow keys.
            return Dictionary(uniqueKeysWithValues: SnapDirection.allCases.map {
                ($0, SnapShortcut(
                    modifiers: $0.defaultModifiers.rawValue,
                    keyCode: $0.defaultKeyCode
                ))
            })
        }

        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(SnapShortcutMap.self, from: data)
        else {
            NSLog("Augment: WindowSnappingService – failed to decode shortcuts JSON, using defaults.")
            return Dictionary(uniqueKeysWithValues: SnapDirection.allCases.map {
                ($0, SnapShortcut(
                    modifiers: $0.defaultModifiers.rawValue,
                    keyCode: $0.defaultKeyCode
                ))
            })
        }

        var result: [SnapDirection: SnapShortcut] = [:]
        for direction in SnapDirection.allCases {
            if let override = decoded[direction.rawValue] {
                result[direction] = override
            } else {
                result[direction] = SnapShortcut(
                    modifiers: direction.defaultModifiers.rawValue,
                    keyCode: direction.defaultKeyCode
                )
            }
        }
        return result
    }
}

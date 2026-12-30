import CoreGraphics

/// Decides what happens to ⌘Q: a tap is held back, holding it quits.
struct QuitGuard {
    enum Step: Equatable { case pass, swallow, began, ended }

    private(set) var isHolding = false
    private var isSwitchingApps = false

    /// `isQ` is the letter, wherever the layout puts it.
    mutating func key(down: Bool, isRepeat: Bool, isQ: Bool, isTab: Bool, flags: CGEventFlags) -> Step {
        let modifiers = flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
        if down, isTab, modifiers.contains(.maskCommand) { isSwitchingApps = true }
        guard isQ else { return .pass }
        if !down {
            guard isHolding else { return .pass }
            isHolding = false
            return .ended
        }
        if isHolding { return .swallow }
        // In the ⌘Tab switcher, Q quits the app picked there.
        guard modifiers == .maskCommand, !isSwitchingApps, !isRepeat else { return .pass }
        isHolding = true
        return .began
    }

    /// True when letting go of ⌘ gives up on quitting.
    mutating func modifiersChanged(_ flags: CGEventFlags) -> Bool {
        guard !flags.contains(.maskCommand) else { return false }
        isSwitchingApps = false
        defer { isHolding = false }
        return isHolding
    }
}

/// Counts time at the Mac and says when a break is due.
struct BreakClock {
    /// Being away this long is a break.
    static let away = 300.0
    private(set) var worked = 0.0

    mutating func add(_ seconds: Double, idle: Double, isBusy: Bool, every interval: Double) -> Bool {
        if idle >= Self.away { worked = 0; return false }
        // The Mac slept in between.
        if seconds >= Self.away { worked = 0; return false }
        worked += seconds
        // A call puts it off until it is over.
        return worked >= interval && !isBusy
    }

    mutating func restart() { worked = 0 }
    mutating func snooze(_ seconds: Double, every interval: Double) { worked = interval - seconds }
}

/// An app counts as frozen after several unanswered questions in a row.
struct FreezeCount {
    static let needed = 3
    private var missed: [Int32: Int] = [:]

    /// True once, when the app has just been found frozen.
    mutating func add(_ pid: Int32, answered: Bool) -> Bool {
        if answered { missed[pid] = nil; return false }
        missed[pid, default: 0] += 1
        return missed[pid] == Self.needed
    }

    func isFrozen(_ pid: Int32) -> Bool { missed[pid, default: 0] >= Self.needed }
    mutating func forget(_ pid: Int32) { missed[pid] = nil }
}

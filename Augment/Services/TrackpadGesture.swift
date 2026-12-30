import CoreGraphics

/// Recognises a quick tap with exactly three fingers.
struct ThreeFingerTap {
    private var start: Double?
    private var most = 0
    private var origin: CGPoint?
    private var isSpoiled = false

    /// One frame from the trackpad: how many fingers, their middle (0…1) and
    /// whether the pad is being pressed. True when a tap has just ended.
    mutating func add(fingers: Int, center: CGPoint, isPressed: Bool, time: Double) -> Bool {
        if fingers == 0 {
            defer { self = ThreeFingerTap() }
            guard let start else { return false }
            return most == 3 && !isSpoiled && time - start < 0.3
        }
        if start == nil { start = time }
        most = max(most, fingers)
        if fingers > 3 || isPressed { isSpoiled = true }
        if fingers == 3 {
            if let origin {
                // Three fingers that travel are switching desktops.
                if hypot(center.x - origin.x, center.y - origin.y) > 0.03 { isSpoiled = true }
            } else {
                origin = center
            }
        }
        return false
    }
}

/// Turns a two-finger swipe into one direction, once per swipe.
struct TitleBarSwipe {
    enum Direction { case left, right, up, down }

    private var x = 0.0, y = 0.0
    private var isDone = false

    /// `natural` is the macOS setting: content then follows the fingers.
    mutating func add(dx: Double, dy: Double, natural: Bool) -> Direction? {
        guard !isDone else { return nil }
        x += natural ? dx : -dx
        y += natural ? dy : -dy
        if abs(x) > 60, abs(x) > abs(y) * 1.5 {
            isDone = true
            return x < 0 ? .left : .right
        }
        if abs(y) > 60, abs(y) > abs(x) * 1.5 {
            isDone = true
            return y < 0 ? .up : .down
        }
        return nil
    }
}

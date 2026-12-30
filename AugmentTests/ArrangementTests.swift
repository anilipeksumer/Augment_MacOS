import XCTest

final class ArrangementTests: XCTestCase {
    private let laptop = CGRect(x: 0, y: 38, width: 1512, height: 860)

    func testPlaceSurvivesARoundTripAndAResolutionChange() {
        let half = CGRect(x: 756, y: 38, width: 756, height: 860)
        let unit = ArrangementMath.unit(half, in: laptop)
        XCTAssertEqual(ArrangementMath.frame(unit, in: laptop), half)
        XCTAssertEqual(ArrangementMath.frame(unit, in: CGRect(x: -1920, y: 0, width: 1920, height: 1080)),
                       CGRect(x: -960, y: 0, width: 960, height: 1080))
    }

    func testWindowsStayReachable() {
        let lost = ArrangementMath.frame(CGRect(x: 3, y: -2, width: 2, height: 2), in: laptop)
        XCTAssertLessThanOrEqual(lost.minX, laptop.maxX - 80)
        XCTAssertGreaterThanOrEqual(lost.minY, laptop.minY)
        XCTAssertEqual(lost.size, laptop.size)
    }

    func testMatchingPrefersTitlesThenOrder() {
        XCTAssertEqual(ArrangementMath.match(saved: ["B", "Gone", "A"], open: ["A", "X", "B"]), [2, 1, 0])
        XCTAssertEqual(ArrangementMath.match(saved: ["A", "B"], open: ["Z"]), [0, nil])
        XCTAssertEqual(ArrangementMath.match(saved: ["", ""], open: ["", "", ""]), [0, 1])
    }

    func testAutomaticNeedsExactlyTheSameDisplays() {
        let desk = WindowArrangement(name: "Desk", windows: [], displays: ["a", "b"], isAutomatic: true)
        let manual = WindowArrangement(name: "Manual", windows: [], displays: ["a"])
        XCTAssertEqual(ArrangementMath.automatic([manual, desk], from: ["a"], to: ["b", "a"]), desk)
        XCTAssertNil(ArrangementMath.automatic([manual, desk], from: ["a", "b"], to: ["a"]))
        XCTAssertNil(ArrangementMath.automatic([desk], from: ["a", "b"], to: ["a", "b"]))
    }

    func testOnlyTheWheelIsReversed() throws {
        let wheel = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: 3, wheel2: -2, wheel3: 0))
        let fields: [CGEventField] = [.scrollWheelEventDeltaAxis1, .scrollWheelEventPointDeltaAxis1, .scrollWheelEventDeltaAxis2, .scrollWheelEventPointDeltaAxis2]
        let before = fields.map { wheel.getIntegerValueField($0) }
        let exact = wheel.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        XCTAssertTrue(ScrollDirection.isWheel(wheel))
        XCTAssertNotEqual(before[0], 0)
        ScrollDirection.reverse(wheel)
        XCTAssertEqual(fields.map { wheel.getIntegerValueField($0) }, before.map { -$0 })
        XCTAssertEqual(wheel.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), -exact, accuracy: 0.001)

        wheel.setIntegerValueField(.scrollWheelEventScrollPhase, value: 2)
        XCTAssertFalse(ScrollDirection.isWheel(wheel))
        wheel.setIntegerValueField(.scrollWheelEventScrollPhase, value: 0)
        wheel.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 1)
        XCTAssertFalse(ScrollDirection.isWheel(wheel))
    }

    func testColorCodes() {
        XCTAssertEqual(ColorCode.hex.text(red: 1, green: 0.5, blue: 0), "#FF8000")
        XCTAssertEqual(ColorCode.rgb.text(red: 1, green: 0.5, blue: -0.1), "rgb(255, 128, 0)")
        XCTAssertEqual(ColorCode.hsl.text(red: 0.2, green: 0.4, blue: 0.8), "hsl(220, 60%, 50%)")
        XCTAssertEqual(ColorCode.hsl.text(red: 1, green: 0, blue: 0.5), "hsl(330, 100%, 50%)")
        XCTAssertEqual(ColorCode.hsl.text(red: 1, green: 1, blue: 1), "hsl(0, 0%, 100%)")
        XCTAssertEqual(ColorCode.swiftUI.text(red: 0.2, green: 0.4, blue: 0.8), "Color(red: 0.200, green: 0.400, blue: 0.800)")
    }

    func testAccessoryBatteries() {
        func entry(_ name: String, _ level: Int, _ extra: [String: Any] = [:]) -> [String: Any] {
            ["Type": "Accessory Source", "Name": name, "Current Capacity": level, "Max Capacity": 100].merging(extra) { $1 }
        }
        let all = AccessoryBattery.parse([
            entry("Mouse", 40, ["Accessory Category": "Mouse"]),
            entry("Buds", 80, ["Group Identifier": "b", "Part Identifier": "Left"]),
            entry("Buds", 60, ["Group Identifier": "b", "Part Identifier": "Right"]),
            entry("Buds", 10, ["Group Identifier": "b", "Part Identifier": "Case"]),
            ["Type": "InternalBattery", "Name": "Mac", "Current Capacity": 50, "Max Capacity": 100]
        ])
        XCTAssertEqual(all.map(\.name), ["Buds", "Mouse"])
        XCTAssertEqual(all[0].level, 60)
        XCTAssertEqual(all[0].parts.count, 3)
        XCTAssertEqual(all[1].symbol, "computermouse.fill")

        var alerts = AccessoryBatteryAlerts()
        func low(_ level: Int, _ name: String = "Mouse", charging: Bool = false) -> Int {
            alerts.update(AccessoryBattery.parse([entry(name, level, ["Is Charging": charging])])).count
        }
        XCTAssertEqual([low(15), low(14), low(10), low(9)], [0, 0, 1, 0])
        XCTAssertEqual([low(60), low(20), low(19)], [0, 1, 0])
        XCTAssertEqual([low(18, "Keyboard"), low(12, "Keyboard")], [1, 0])
        XCTAssertEqual([low(50), low(9, charging: true)], [0, 0])
    }

    func testThreeFingerTap() {
        func tap(_ frames: [(Int, Double)], lasts: Double = 0.12, pressed: Bool = false) -> Bool {
            var gesture = ThreeFingerTap()
            for (index, frame) in frames.enumerated() {
                let time = lasts * Double(index) / Double(frames.count)
                XCTAssertFalse(gesture.add(fingers: frame.0, center: CGPoint(x: frame.1, y: 0.5), isPressed: pressed, time: time))
            }
            return gesture.add(fingers: 0, center: .zero, isPressed: false, time: lasts)
        }
        XCTAssertTrue(tap([(1, 0.4), (2, 0.45), (3, 0.5), (3, 0.505), (1, 0.6)]))
        XCTAssertFalse(tap([(2, 0.5), (2, 0.5)]), "two fingers")
        XCTAssertFalse(tap([(3, 0.5), (4, 0.5), (3, 0.5)]), "four fingers")
        XCTAssertFalse(tap([(3, 0.5), (3, 0.6)]), "a swipe")
        XCTAssertFalse(tap([(3, 0.5), (3, 0.5)], lasts: 0.6), "resting")
        XCTAssertFalse(tap([(3, 0.5), (3, 0.5)], pressed: true), "a real click")
    }

    func testTitleBarSwipe() {
        func swipe(_ dx: Double, _ dy: Double, natural: Bool = true) -> [TitleBarSwipe.Direction] {
            var gesture = TitleBarSwipe()
            return (0..<20).compactMap { _ in gesture.add(dx: dx, dy: dy, natural: natural) }
        }
        XCTAssertEqual(swipe(-8, 1), [.left])
        XCTAssertEqual(swipe(8, 1), [.right])
        XCTAssertEqual(swipe(0, -8), [.up])
        XCTAssertEqual(swipe(0, 8), [.down])
        XCTAssertEqual(swipe(-8, 0, natural: false), [.right])
        XCTAssertEqual(swipe(1, 1), [], "too short")
        XCTAssertEqual(swipe(8, 8), [], "diagonal")
    }

    func testQuitGuard() {
        var state = QuitGuard()
        func q(_ down: Bool, _ flags: CGEventFlags = .maskCommand, isRepeat: Bool = false) -> QuitGuard.Step {
            state.key(down: down, isRepeat: isRepeat, isQ: true, isTab: false, flags: flags)
        }
        XCTAssertEqual(q(true), .began)
        XCTAssertEqual(q(true, isRepeat: true), .swallow)
        XCTAssertEqual(q(false), .ended)
        XCTAssertEqual(q(false), .pass)
        XCTAssertEqual(q(true, [.maskCommand, .maskShift]), .pass, "log out")
        XCTAssertEqual(q(true, []), .pass, "typing")
        XCTAssertEqual(q(true), .began)
        XCTAssertTrue(state.modifiersChanged([]))
        XCTAssertFalse(state.isHolding)
        // Q in the ⌘Tab switcher belongs to the app picked there.
        XCTAssertEqual(state.key(down: true, isRepeat: false, isQ: false, isTab: true, flags: .maskCommand), .pass)
        XCTAssertEqual(q(true), .pass)
        XCTAssertFalse(state.modifiersChanged([]))
        XCTAssertEqual(q(true), .began)
    }

    func testBreakClock() {
        var clock = BreakClock()
        func work(_ minutes: Int, busy: Bool = false) -> Bool {
            var isDue = false
            for _ in 0..<minutes * 2 where clock.add(30, idle: 1, isBusy: busy, every: 3600) { isDue = true }
            return isDue
        }
        XCTAssertFalse(work(59))
        XCTAssertFalse(work(20, busy: true), "on a call")
        XCTAssertTrue(work(1), "after the call")
        clock.restart()
        XCTAssertFalse(work(50))
        XCTAssertFalse(clock.add(30, idle: 400, isBusy: false, every: 3600), "was away")
        XCTAssertFalse(work(50))
        XCTAssertFalse(clock.add(4000, idle: 1, isBusy: false, every: 3600), "the Mac slept")
        XCTAssertEqual(clock.worked, 0)
        clock.snooze(600, every: 3600)
        XCTAssertFalse(work(9))
        XCTAssertTrue(work(1))
    }

    func testFreezeCount() {
        var count = FreezeCount()
        XCTAssertFalse(count.add(1, answered: false))
        XCTAssertFalse(count.add(1, answered: false))
        XCTAssertFalse(count.add(1, answered: true))
        XCTAssertFalse(count.add(1, answered: false))
        XCTAssertFalse(count.add(1, answered: false))
        XCTAssertTrue(count.add(1, answered: false))
        XCTAssertFalse(count.add(1, answered: false), "only once")
        XCTAssertTrue(count.isFrozen(1))
        XCTAssertFalse(count.isFrozen(2))
    }

    func testBackgroundItems() {
        let file = URL(fileURLWithPath: "/x/a.plist")
        let off = LoginItems.parseOff("disabled services = {\n \"a.b\" => disabled\n \"c.d\" => enabled\n \"e.f\" => true\n}\n")
        XCTAssertEqual(off, ["a.b", "e.f"])
        let app = LoginItems.item(file, info: ["Label": "c.d", "ProgramArguments": ["/Applications/My App.app/Contents/MacOS/agent", "-x"]], isOwn: true, off: off) { _ in true }
        XCTAssertEqual(app?.name, "My App")
        XCTAssertEqual(app?.app, "/Applications/My App.app")
        XCTAssertEqual(app?.isOn, true)
        XCTAssertEqual(app?.isLeftover, false)
        let gone = LoginItems.item(file, info: ["Label": "a.b", "Program": "/usr/local/bin/tool"], isOwn: false, off: off) { _ in false }
        XCTAssertEqual(gone?.name, "tool")
        XCTAssertEqual(gone?.isOn, false)
        XCTAssertEqual(gone?.isLeftover, true)
        XCTAssertEqual(LoginItems.item(file, info: ["Label": "z", "ProgramArguments": ["/bin/sh", "-c", "x"]], isOwn: true, off: []) { _ in true }?.name, "z")
        XCTAssertNil(LoginItems.item(file, info: [:], isOwn: true, off: []) { _ in true })
    }
}

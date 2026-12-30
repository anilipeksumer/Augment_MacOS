import XCTest

final class WindowSnappingServiceTests: XCTestCase {
    func testEmptyShortcutJSONUsesDefaults() {
        let shortcuts = WindowSnappingService.shortcuts(from: "")

        XCTAssertEqual(shortcuts[.left]?.keyCode, SnapDirection.left.defaultKeyCode)
        XCTAssertEqual(shortcuts[.right]?.modifiers, SnapDirection.right.defaultModifiers.rawValue)
    }

    func testPartialShortcutJSONFillsMissingDirections() throws {
        let override = SnapShortcut(modifiers: 123, keyCode: 45)
        let data = try JSONEncoder().encode(["left": override])
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))

        let shortcuts = WindowSnappingService.shortcuts(from: json)

        XCTAssertEqual(shortcuts[.left], override)
        XCTAssertEqual(shortcuts[.right]?.keyCode, SnapDirection.right.defaultKeyCode)
        XCTAssertEqual(shortcuts[.up]?.keyCode, SnapDirection.up.defaultKeyCode)
        XCTAssertEqual(shortcuts[.down]?.keyCode, SnapDirection.down.defaultKeyCode)
    }

    func testInvalidShortcutJSONFallsBackToDefaults() {
        let shortcuts = WindowSnappingService.shortcuts(from: "{not-json")

        XCTAssertEqual(shortcuts[.left]?.keyCode, SnapDirection.left.defaultKeyCode)
        XCTAssertEqual(shortcuts[.down]?.modifiers, SnapDirection.down.defaultModifiers.rawValue)
    }

    // MARK: - Repeated presses

    private let screen = CGRect(x: 100, y: 50, width: 1200, height: 800)

    func testRepeatedPressCyclesHalfTwoThirdsOneThird() {
        for direction in [SnapDirection.left, .right] {
            var frame = CGRect(x: 300, y: 200, width: 500, height: 400)
            var widths: [CGFloat] = []
            for _ in 0..<4 {
                frame = SnapGeometry.side(direction, current: frame, in: screen)
                widths.append(frame.width.rounded())
                XCTAssertEqual(direction == .left ? frame.minX : frame.maxX,
                               direction == .left ? screen.minX : screen.maxX, accuracy: 0.01)
                XCTAssertEqual(frame.height, screen.height)
            }
            XCTAssertEqual(widths, [600, 800, 400, 600])
        }
    }

    func testOppositeSideStartsAtHalf() {
        let left = SnapGeometry.side(.left, current: .zero, in: screen)
        XCTAssertEqual(SnapGeometry.side(.right, current: left, in: screen),
                       CGRect(x: 700, y: 50, width: 600, height: 800))
    }

    func testWindowThatSnapsToItsOwnGridStillCycles() {
        let terminal = CGRect(x: 100, y: 57, width: 593, height: 793)
        XCTAssertEqual(SnapGeometry.side(.left, current: terminal, in: screen).width, 800, accuracy: 0.01)
    }

    func testMovingToAnotherDisplayKeepsProportionsAndStaysOnScreen() {
        let other = CGRect(x: 1300, y: 0, width: 2400, height: 1600)
        XCTAssertEqual(SnapGeometry.move(CGRect(x: 700, y: 50, width: 600, height: 800), from: screen, to: other),
                       CGRect(x: 2500, y: 0, width: 1200, height: 1600))
        let hanging = SnapGeometry.move(CGRect(x: 1000, y: -200, width: 900, height: 900), from: screen, to: other)
        XCTAssertTrue(other.contains(hanging))
    }

    func testExtraShortcutsNeedExactModifiers() {
        let u: UInt16 = 32
        XCTAssertEqual(SnapExtra.match(keyCode: u, flags: [.maskControl, .maskAlternate]), .zone(.topLeftQuarter))
        XCTAssertNil(SnapExtra.match(keyCode: u, flags: [.maskAlternate]))
        XCTAssertNil(SnapExtra.match(keyCode: u, flags: [.maskControl, .maskAlternate, .maskCommand]))
        XCTAssertEqual(SnapExtra.match(keyCode: 124, flags: [.maskControl, .maskAlternate, .maskCommand]), .nextDisplay)
    }
}

final class MediaSourcePickerTests: XCTestCase {
    private func source(_ id: String, _ playing: Bool) -> MediaSourcePicker.Source { .init(id: id, isPlaying: playing) }

    func testNewestPlayerWins() {
        var picker = MediaSourcePicker()
        XCTAssertEqual(picker.update([source("music", true)], frontmost: nil), "music")
        XCTAssertEqual(picker.update([source("music", true), source("chrome", true)], frontmost: nil), "chrome")
        XCTAssertEqual(picker.update([source("music", true), source("chrome", true)], frontmost: nil), "chrome")
    }

    func testBothUnseenPrefersTheAppInFront() {
        var picker = MediaSourcePicker()
        XCTAssertEqual(picker.update([source("music", true), source("chrome", true)], frontmost: "music"), "music")
    }

    func testPausingFromTheNotchKeepsThatPlayer() {
        var picker = MediaSourcePicker()
        _ = picker.update([source("music", true), source("chrome", true)], frontmost: nil)
        picker.pin("chrome")
        XCTAssertEqual(picker.update([source("music", true), source("chrome", false)], frontmost: nil), "chrome")
        XCTAssertEqual(picker.update([source("music", true), source("chrome", true)], frontmost: nil), "chrome")
    }

    func testPickedPlayerStaysWhileItPlaysButYieldsOncePaused() {
        var picker = MediaSourcePicker()
        _ = picker.update([source("music", true)], frontmost: nil)
        picker.pin("music")
        XCTAssertEqual(picker.update([source("music", true), source("chrome", true)], frontmost: nil), "music")
        _ = picker.update([source("music", false), source("chrome", false)], frontmost: nil)
        XCTAssertEqual(picker.update([source("music", false), source("chrome", true)], frontmost: nil), "chrome")
    }

    func testOneMissedAnswerKeepsTheChoice() {
        var picker = MediaSourcePicker()
        _ = picker.update([source("music", true), source("chrome", true)], frontmost: nil)
        picker.pin("chrome")
        XCTAssertEqual(picker.update([source("music", true)], frontmost: nil), "music")
        XCTAssertEqual(picker.update([source("music", true), source("chrome", true)], frontmost: nil), "chrome")
        for _ in 0..<3 { _ = picker.update([source("music", true)], frontmost: nil) }
        XCTAssertEqual(picker.chosen, "music")
    }
}

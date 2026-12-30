import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import SwiftUI

/// End-to-end feature tests, run with `Augment --functest --full`. Unlike
/// `SelfTest`, these actually drive each feature the way a user would —
/// synthetic key presses, cursor moves over the Dock, real media commands —
/// and measure the effect. Everything they change is put back afterwards.
@MainActor
enum FuncTest {
    static let argument = "--functest"

    private static var lines: [String] = []

    static func runAndExit() {
        Task { @MainActor in
            if CommandLine.arguments.contains("--hotkey-routing") {
                await testHotKeyRouting()
                finish()
                return
            }
            if CommandLine.arguments.contains("--screenshot-tool") {
                await testScreenshotTool()
                finish()
                return
            }
            if CommandLine.arguments.contains("--alert-over-notch") {
                await testAlertOverNotch()
                finish()
                return
            }
            if CommandLine.arguments.contains("--settings-cost") {
                await testSettingsCost()
                finish()
                return
            }
            if CommandLine.arguments.contains("--demo-sheet") {
                renderDemoSheet()
                finish()
                return
            }
            if CommandLine.arguments.contains("--notch-glass") {
                await renderNotchGlass()
                finish()
                return
            }
            if CommandLine.arguments.contains("--idle-cost") {
                await testIdleCost()
                finish()
                return
            }
            if CommandLine.arguments.contains("--screenshot-feedback") {
                await testScreenshotFeedback()
                await testClipboardImages()
                finish()
                return
            }
            if CommandLine.arguments.contains("--finder-extras") {
                await testFinderExtras()
                await testClipboardImages()
                finish()
                return
            }
            if CommandLine.arguments.contains("--finder-open") {
                await testFinderOpenShortcut()
                finish()
                return
            }
            if CommandLine.arguments.contains("--desktop") {
                await testDesktopMinimization()
                finish()
                return
            }
            if CommandLine.arguments.contains("--displays") {
                let service = DisplayBrightnessService.shared
                service.refresh()
                for d in service.displays {
                    lines.append("INFO  display \(d.id) \(d.name) builtin=\(d.isBuiltIn) method=\(d.method) level=\(d.brightness) vendor=\(CGDisplayVendorNumber(d.id)) model=\(CGDisplayModelNumber(d.id)) serial=\(CGDisplaySerialNumber(d.id))")
                }
                lines.append("INFO  \(service.debugDDCSummary())")
                // Brightness key while the pointer is on the external screen.
                if CommandLine.arguments.contains("--keys"), let ext = service.displays.first(where: { $0.method == .ddc }) {
                    let original = ext.brightness
                    let bounds = CGDisplayBounds(ext.id)
                    let point = CGPoint(x: bounds.midX, y: bounds.midY)
                    let data = (3 << 16) | (0x0A << 8) // brightness down, key down
                    let keyEvent = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: [],
                                                      timestamp: 0, windowNumber: 0, context: nil,
                                                      subtype: 8, data1: data, data2: -1)?.cgEvent
                    let swallowed = keyEvent.map { DisplayKeysService.shared.handle($0, pointer: point) } ?? false
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    let after = service.displays.first { $0.id == ext.id }?.brightness ?? -1
                    lines.append("INFO  key on external: swallowed=\(swallowed) \(original) -> \(after) \(service.debugDDCSummary())")
                    let builtIn = service.displays.first(where: \.isBuiltIn).map { CGDisplayBounds($0.id) }
                    let passes = builtIn.map { b in keyEvent.map { !DisplayKeysService.shared.handle($0, pointer: CGPoint(x: b.midX, y: b.midY)) } ?? false } ?? true
                    lines.append("INFO  key on built-in passes to macOS: \(passes)")
                    service.setBrightness(original, for: ext.id)
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    lines.append("INFO  restored: \(service.debugDDCSummary())")
                }
                if CommandLine.arguments.contains("--write"), let ext = service.displays.first(where: { $0.method == .ddc }) {
                    let original = ext.brightness
                    service.setBrightness(0.95, for: ext.id)
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    lines.append("INFO  after write 95: \(service.debugDDCSummary())")
                    service.setBrightness(original, for: ext.id)
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    lines.append("INFO  restored: \(service.debugDDCSummary())")
                }
                finish()
                return
            }
            if CommandLine.arguments.contains("--dock-toggle") {
                // Minimize and restore each running app's windows the way a
                // click on its Dock icon does.
                for bundleID in ["net.whatsapp.WhatsApp", "com.apple.TextEdit"] {
                    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
                        lines.append("SKIP  \(bundleID) not running")
                        continue
                    }
                    func minimizedStates() -> [Bool] {
                        let element = AXUIElementCreateApplication(app.processIdentifier)
                        var value: AnyObject?
                        AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value)
                        return ((value as? [AXUIElement]) ?? []).map { w in
                            var m: AnyObject?
                            AXUIElementCopyAttributeValue(w, kAXMinimizedAttribute as CFString, &m)
                            return (m as? Bool) ?? false
                        }
                    }
                    let before = minimizedStates()
                    // `--gap N` leaves the window minimized for N seconds first.
                    let args = CommandLine.arguments
                    let gap = args.firstIndex(of: "--gap").flatMap { args.indices.contains($0 + 1) ? UInt64(args[$0 + 1]) : nil } ?? 1
                    DockWindowToggle.toggle(app)
                    try? await Task.sleep(nanoseconds: gap * 1_000_000_000)
                    let afterFirst = minimizedStates()
                    DockWindowToggle.toggle(app)
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    let afterSecond = minimizedStates()
                    let ok = afterFirst.contains(true) != before.contains(true) && afterSecond.contains(true) == before.contains(true)
                    lines.append("\(ok ? "PASS" : "FAIL")  \(bundleID) minimized before=\(before) after 1st click=\(afterFirst) after 2nd click=\(afterSecond)")
                }
                finish()
                return
            }
            if CommandLine.arguments.contains("--mixer-test") {
                if #available(macOS 14.2, *) {
                    let say = Process()
                    say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
                    say.arguments = ["-r", "170", "Augment ses mikseri testi. Bu cümle birkaç saniye sürüyor, sesin kısıldığını duyman gerekiyor."]
                    try? say.run()
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    let mixer = AudioProcessMixerService.shared
                    let ok = mixer.debugTap(pid: say.processIdentifier, gain: 0.15)
                    lines.append("INFO  tap created=\(ok)")
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    lines.append("INFO  stats: \(mixer.debugStats(pid: say.processIdentifier))")
                    mixer.debugTeardown(pid: say.processIdentifier)
                    say.terminate()
                }
                finish()
                return
            }
            if CommandLine.arguments.contains("--mixer-app") {
                if #available(macOS 14.2, *) {
                    let file = FileManager.default.temporaryDirectory.appendingPathComponent("augment-mixer.aiff")
                    let say = Process()
                    say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
                    say.arguments = ["-o", file.path, "Augment ses mikseri, gerçek uygulama testi. Bu ses QuickTime üzerinden çalıyor ve birazdan kısılacak, sonra başka bir hoparlöre geçecek."]
                    try? say.run(); say.waitUntilExit()
                    _ = runScript("tell application \"QuickTime Player\"\nopen POSIX file \"\(file.path)\"\ndelay 1\nplay document 1\nend tell")
                    let mixer = AudioProcessMixerService.shared
                    mixer.start()
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    lines.append("INFO  apps: \(mixer.apps.map { "\($0.name) pid=\($0.id) playing=\($0.isPlaying) objs=\($0.processObjectIDs.count)" })")
                    if let qt = mixer.apps.first(where: { $0.bundleID == "com.apple.QuickTimePlayerX" }) {
                        mixer.setVolume(0.15, forPID: qt.id)
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        lines.append("INFO  after volume 15%: \(mixer.debugStats(pid: qt.id))")
                        if let speakers = mixer.outputDevices.first(where: { $0.name.localizedCaseInsensitiveContains("MacBook") }) {
                            mixer.setOutputDevice(speakers.uid, forPID: qt.id)
                            try? await Task.sleep(nanoseconds: 2_000_000_000)
                            lines.append("INFO  after routing to \(speakers.name): \(mixer.debugStats(pid: qt.id))")
                            mixer.setOutputDevice(nil, forPID: qt.id)
                        }
                        mixer.setVolume(1, forPID: qt.id)
                    } else {
                        lines.append("INFO  QuickTime not in mixer list")
                    }
                    mixer.stop()
                    _ = runScript("tell application \"QuickTime Player\" to close every document saving no")
                    _ = runScript("tell application \"QuickTime Player\" to quit")
                }
                finish()
                return
            }
            if CommandLine.arguments.contains("--mixer-listen") {
                if #available(macOS 14.2, *) {
                    let file = FileManager.default.temporaryDirectory.appendingPathComponent("augment-tone.wav").path
                    _ = runScript("tell application \"QuickTime Player\"\nopen POSIX file \"\(file)\"\ndelay 1\nplay document 1\nend tell")
                    let mixer = AudioProcessMixerService.shared
                    mixer.start()
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if let qt = mixer.apps.first(where: { $0.bundleID == "com.apple.QuickTimePlayerX" }) {
                        lines.append("INFO  stage 1 normal"); flushLog()
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        mixer.setVolume(0.1, forPID: qt.id)
                        lines.append("INFO  stage 2 10%: \(mixer.debugStats(pid: qt.id))"); flushLog()
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        mixer.setMuted(true, forPID: qt.id)
                        lines.append("INFO  stage 3 muted"); flushLog()
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        mixer.setMuted(false, forPID: qt.id)
                        mixer.setVolume(1, forPID: qt.id)
                        if let speakers = mixer.outputDevices.first(where: { $0.name.localizedCaseInsensitiveContains("MacBook") }) {
                            mixer.setOutputDevice(speakers.uid, forPID: qt.id)
                            lines.append("INFO  stage 4 routed to \(speakers.name): \(mixer.debugStats(pid: qt.id))"); flushLog()
                        }
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        mixer.setOutputDevice(nil, forPID: qt.id)
                    }
                    mixer.stop()
                    _ = runScript("tell application \"QuickTime Player\" to close every document saving no")
                    _ = runScript("tell application \"QuickTime Player\" to quit")
                }
                finish()
                return
            }
            if CommandLine.arguments.contains("--switcher-list") {
                let service = WindowSwitcherService(windowDiscovery: WindowDiscoveryService())
                let list = service.switchableWindowsForTesting
                for w in list {
                    lines.append("INFO  \(w.isAppPlaceholder ? "APP " : (w.isMinimized ? "MIN " : "WIN ")) \(w.ownerName) — \(w.title ?? "")")
                }
                let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.count
                record("Switcher covers every open app", Set(list.map(\.ownerPID)).count >= apps - 1, "apps=\(apps) covered=\(Set(list.map(\.ownerPID)).count)")
                let steady = await service.exerciseForTesting()
                record("Switcher re-lists windows in place", steady, "")
                finish()
                return
            }
            if CommandLine.arguments.contains("--audio-route") {
                let device = AudioRouteWatcher.defaultOutput()
                SystemControlsService.shared.refresh()
                lines.append("INFO  default output=\(SystemControlsService.shared.outputDeviceName) headphones=\(AudioRouteWatcher.isHeadphones(device))")
                finish()
                return
            }
            if CommandLine.arguments.contains("--native-fade") {
                let service = DisplayBrightnessService.shared
                service.refresh()
                if let builtIn = service.displays.first(where: { $0.method == .native }) {
                    let original = builtIn.brightness
                    service.setBrightness(max(0.05, original - 0.25), for: builtIn.id)
                    var samples: [String] = []
                    for _ in 0..<8 {
                        try? await Task.sleep(nanoseconds: 60_000_000)
                        samples.append(String(format: "%.3f", DisplayBrightnessService.nativeBrightness(builtIn.id) ?? -1))
                    }
                    lines.append("INFO  fade samples (60ms apart) from \(String(format: "%.3f", original)): \(samples.joined(separator: " "))")
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    service.setBrightness(original, for: builtIn.id)
                    try? await Task.sleep(nanoseconds: 900_000_000)
                    lines.append("INFO  restored to \(String(format: "%.3f", DisplayBrightnessService.nativeBrightness(builtIn.id) ?? -1))")
                }
                finish()
                return
            }
            if CommandLine.arguments.contains("--services") {
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("augment-service-test.txt")
                try? "x".write(to: file, atomically: true, encoding: .utf8)
                let saved = NSPasteboard.general.string(forType: .string)
                let pb = NSPasteboard(name: NSPasteboard.Name("AugmentServiceTest-\(UUID().uuidString)"))
                pb.clearContents()
                pb.writeObjects([file as NSURL])
                let ok = NSPerformService("Copy Path", pb)
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                let copied = NSPasteboard.general.string(forType: .string) ?? ""
                record("Copy Path service works (any folder, incl. iCloud)", ok && copied == file.path, "performed=\(ok) clipboard=\(copied)")
                if let saved { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(saved, forType: .string) }
                try? FileManager.default.removeItem(at: file)
                finish()
                return
            }
            if CommandLine.arguments.contains("--stats") {
                let stats = SystemStatsService.shared
                stats.retain()
                try? await Task.sleep(nanoseconds: 6_500_000_000)
                let s = stats.snapshot
                lines.append(String(format: "INFO  cpu=%.1f%% mem=%.2f/%.2f GB down=%.0f B/s up=%.0f B/s temp=%@ thermal=%d history=%d",
                                    s.cpu * 100, Double(s.memoryUsed) / 1_073_741_824, Double(s.memoryTotal) / 1_073_741_824,
                                    s.downBytesPerSecond, s.upBytesPerSecond, s.temperature.map { String(format: "%.1f", $0) } ?? "nil",
                                    s.thermalState.rawValue, s.cpuHistory.count))
                stats.release()
                finish()
                return
            }
            if CommandLine.arguments.contains("--readme-shots") {
                await captureReadmeQuickPanel()
                finish()
                return
            }
            if CommandLine.arguments.contains("--demo-gifs") {
                await recordReadmeClips()
                finish()
                return
            }
            if CommandLine.arguments.contains("--finder-menu") {
                await readFinderContextMenu()
                finish()
                return
            }
            if CommandLine.arguments.contains("--finderext") {
                lines.append("INFO  finder extension enabled=\(FinderExtensionStatus.isEnabled)")
                finish()
                return
            }
            if CommandLine.arguments.contains("--extras") {
                await testExtras()
                finish()
                return
            }
            if CommandLine.arguments.contains("--notch-render") {
                await renderNotchOffscreen()
                finish()
                return
            }
            if CommandLine.arguments.contains("--filecut") {
                await testFileCutPaste()
                finish()
                return
            }
            if CommandLine.arguments.contains("--cleanup") {
                await testCleanup()
                finish()
                return
            }
            if CommandLine.arguments.contains("--quitting") {
                await testQuitting()
                finish()
                return
            }
            if CommandLine.arguments.contains("--gestures") {
                await testGestures()
                await testLargeFiles()
                finish()
                return
            }
            if CommandLine.arguments.contains("--apps") {
                await testAppRemoval()
                finish()
                return
            }
            if CommandLine.arguments.contains("--arrange") {
                await testArrangements()
                await testScrollDirection()
                testAccessories()
                finish()
                return
            }
            if CommandLine.arguments.contains("--menubar") {
                await inspectMenuBar()
                finish()
                return
            }
            if CommandLine.arguments.contains("--switcher-shot") {
                await captureSwitcher()
                finish()
                return
            }
            if CommandLine.arguments.contains("--dock-min") {
                await testDockPreviewMinimized()
                finish()
                return
            }
            if CommandLine.arguments.contains("--readme-settings") {
                await captureReadmeSettings()
                finish()
                return
            }
            if CommandLine.arguments.contains("--settings-shots") {
                await captureSettingsPages()
                finish()
                return
            }
            if CommandLine.arguments.contains("--notch-hold") {
                // Opens the real notch and keeps it open for 10s for a screenshot.
                let service = NotchService()
                service.start(preferences: SharedPreferences.shared)
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if let screen = NSScreen.screens.first(where: { $0.hasNotch }) ?? NSScreen.main {
                    moveCursor(to: ScreenGeometry.convertToCG(CGPoint(x: screen.notchRect.midX, y: screen.notchRect.midY)))
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    if CommandLine.arguments.contains("--type") {
                        let vm = service.viewModelForTesting
                        let note = ScreenGeometry.convertToCG(CGPoint(x: screen.notchRect.midX - 60, y: screen.frame.maxY - 300))
                        // Glide down into the open notch instead of teleporting.
                        let start = ScreenGeometry.convertToCG(CGPoint(x: screen.notchRect.midX, y: screen.notchRect.midY))
                        for step in 1...20 {
                            let t = CGFloat(step) / 20
                            let p = CGPoint(x: start.x + (note.x - start.x) * t, y: start.y + (note.y - start.y) * t)
                            CGWarpMouseCursorPosition(p); postMouseMove(to: p)
                            try? await Task.sleep(nanoseconds: 30_000_000)
                        }
                        try? await Task.sleep(nanoseconds: 400_000_000)
                        lines.append("INFO  before click: expanded=\(vm.isExpanded)")
                        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: note, mouseButton: .left)?.post(tap: .cghidEventTap)
                            try? await Task.sleep(nanoseconds: 60_000_000)
                        }
                        try? await Task.sleep(nanoseconds: 600_000_000)
                        lines.append("INFO  after click: expanded=\(vm.isExpanded)")
                        for key in [kVK_ANSI_T, kVK_ANSI_E, kVK_ANSI_S, kVK_ANSI_T] {
                            await postKey(keyCode: UInt16(key), down: true, flags: [])
                            await postKey(keyCode: UInt16(key), down: false, flags: [])
                        }
                        let keyWindow = NSApp.keyWindow.map { String(describing: type(of: $0)) } ?? "none"
                        let responder = NSApp.keyWindow?.firstResponder.map { String(describing: type(of: $0)) } ?? "none"
                        lines.append("INFO  after typing: note=\(service.viewModelForTesting.quickNoteText.debugDescription) keyWindow=\(keyWindow) firstResponder=\(responder) appActive=\(NSApp.isActive)")
                    }
                }
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                service.stop()
                finish()
                return
            }
            if CommandLine.arguments.contains("--notch-only") {
                await testNotchHover()
                finish()
                return
            }
            // The full suite takes over the pointer and keyboard, so a mistyped
            // or unknown mode must never start it.
            guard CommandLine.arguments.contains("--full") else {
                lines.append("FAIL  Unknown test mode; pass --full to run everything (uses the real pointer and keyboard)")
                finish()
                return
            }
            await testNotchHover()
            await testWindowSnapping()
            await testSnapLayoutsPicker()
            await testWindowSwitcher()
            await testFileCutPaste()
            await testClipboardHistory()
            await testDockHover()
            await testDockPreviewMinimized()
            await testMediaPlayPause()
            testCaffeinate()
            finish()
        }
    }

    // MARK: - Quick panel

    /// Opens the quick panel under a real status item and captures it.
    private static func inspectMenuBar() async {
        let anchor = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        anchor.button?.image = NSImage(systemSymbolName: "square", accessibilityDescription: "anchor")
        try? await Task.sleep(nanoseconds: 800_000_000)
        QuickPanelController.shared.toggle(below: anchor.button)
        lines.append("INFO  right after open: isOpen=\(QuickPanelController.shared.isOpen) panels=\(NSApp.windows.filter { $0 is NSPanel }.map { "\($0.frame) visible=\($0.isVisible)" })")
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        record("Quick panel opens", QuickPanelController.shared.isOpen, "displays=\(DisplayBrightnessService.shared.displays.map(\.name))")
        await snapPanel(named: "quick-panel")
        QuickPanelController.shared.close()
        NSStatusBar.system.removeStatusItem(anchor)
    }

    // MARK: - Window switcher screenshot

    /// Opens the ⌥Tab switcher with the user's real windows, advances the
    /// selection to the last window, captures the panel, then closes it
    /// without switching.
    private static func captureSwitcher() async {
        let service = WindowSwitcherService(windowDiscovery: WindowDiscoveryService())
        service.start()
        let total = WindowDiscoveryService().windows().filter { $0.ownerPID != ProcessInfo.processInfo.processIdentifier }.count
        lines.append("INFO  switchable windows: \(total)")
        for i in 0..<max(1, total - 1) {
            await postKey(keyCode: UInt16(kVK_Tab), down: true, flags: .maskAlternate)
            await postKey(keyCode: UInt16(kVK_Tab), down: false, flags: .maskAlternate)
            if i == 0 { await snapPanel(named: "switcher-first") }
        }
        try? await Task.sleep(nanoseconds: 500_000_000)
        await snapPanel(named: "switcher-last")
        service.stop()
    }

    private static func snapPanel(named name: String) async {
        try? await Task.sleep(nanoseconds: 400_000_000)
        let dir = AppGroup.sharedDirectory.deletingLastPathComponent().appendingPathComponent("shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let window = NSApp.windows.first(where: { $0 is NSPanel && $0.isVisible }),
              let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution])
        else { lines.append("INFO  \(name): no visible panel"); return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
            .write(to: dir.appendingPathComponent("\(name).png"))
        lines.append("INFO  captured \(name) \(image.width)x\(image.height) panelFrame=\(window.frame)")
        // Composite with whatever is behind it, so glass/material shows as the user sees it.
        let f = window.frame.insetBy(dx: -60, dy: -60)
        let topLeft = ScreenGeometry.convertToCG(CGPoint(x: f.minX, y: f.maxY))
        if let composite = CGWindowListCreateImage(CGRect(origin: topLeft, size: f.size), .optionOnScreenOnly, kCGNullWindowID, [.bestResolution]) {
            try? NSBitmapImageRep(cgImage: composite).representation(using: .png, properties: [:])?
                .write(to: dir.appendingPathComponent("\(name)-onscreen.png"))
        }
    }

    // MARK: - Screenshot tool

    private static var shotsFolder: URL {
        let dir = AppGroup.sharedDirectory.deletingLastPathComponent().appendingPathComponent("shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func writePNG(_ image: CGImage, _ name: String) {
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
            .write(to: shotsFolder.appendingPathComponent("\(name).png"))
        lines.append("INFO  wrote \(name) \(image.width)x\(image.height)")
    }

    /// Works on a made-up picture off screen; never shows the overlay, and
    /// leaves the clipboard alone.
    private static func testScreenshotTool() async {
        let started = Date()
        let live = await ScreenPicture.all()
        let expected = NSScreen.screens.allSatisfy { screen in
            screen.displayID.flatMap { live[$0] }.map { $0.width == Int(screen.frame.width * screen.backingScaleFactor) } ?? false
        }
        record("Every screen is captured at full resolution", expected,
               String(format: "%d screens in %.2f s", live.count, Date().timeIntervalSince(started)))

        let size = CGSize(width: 900, height: 560)
        let sample = NSImage(size: size, flipped: false) { rect in
            NSGradient(colors: [.systemTeal, .systemIndigo])?.draw(in: rect, angle: 40)
            NSColor.white.setFill()
            NSBezierPath(roundedRect: CGRect(x: 180, y: 150, width: 540, height: 290), xRadius: 16, yRadius: 16).fill()
            let font: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 30, weight: .semibold), .foregroundColor: NSColor.black]
            NSAttributedString(string: "Toplantı saat 14:30", attributes: font).draw(at: CGPoint(x: 220, y: 360))
            NSAttributedString(string: "Secret 8841", attributes: font).draw(at: CGPoint(x: 220, y: 200))
            return true
        }
        guard let picture = sample.cgImage(forProposedRect: nil, context: nil, hints: nil), let screen = NSScreen.main else { return }
        let area = CGRect(x: 160, y: 130, width: 580, height: 330)
        let secret = CGRect(x: 210, y: 190, width: 200, height: 56)

        let clean = ScreenshotRenderer.image(from: picture, canvas: size, selection: area, marks: [])
        let read = clean.map(ScreenshotRenderer.text) ?? ""
        record("Text in a picture is read", read.contains("14:30") && read.contains("8841"), read.replacingOccurrences(of: "\n", with: " / "))

        let marks = [
            ScreenshotMark(ink: .blur, color: .red, points: [secret.origin, CGPoint(x: secret.maxX, y: secret.maxY)]),
            ScreenshotMark(ink: .box, color: .systemRed, points: [CGPoint(x: 212, y: 350), CGPoint(x: 520, y: 405)]),
            ScreenshotMark(ink: .arrow, color: .systemBlue, points: [CGPoint(x: 680, y: 220), CGPoint(x: 540, y: 350)]),
            ScreenshotMark(ink: .marker, color: .systemYellow, points: [CGPoint(x: 230, y: 300), CGPoint(x: 330, y: 304), CGPoint(x: 460, y: 300)]),
            ScreenshotMark(ink: .pen, color: .systemGreen, points: (0..<40).map { CGPoint(x: 560 + Double($0) * 3, y: 260 + sin(Double($0) / 4) * 18) }),
        ]
        guard let drawn = ScreenshotRenderer.image(from: picture, canvas: size, selection: area, marks: marks) else {
            fail("Drawing on a screenshot", "no picture"); return
        }
        writePNG(drawn, "shot-drawn")
        let scale = CGFloat(picture.width) / size.width
        record("The picture has the size of the selection", drawn.width == Int(area.width * scale) && drawn.height == Int(area.height * scale))
        record("Blurred text can't be read", !ScreenshotRenderer.text(in: drawn).contains("8841"))

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("augment-shot-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        if let png = ScreenshotRenderer.png(drawn, pointsWide: area.width),
           let first = try? ScreenshotRenderer.save(png, to: folder), let second = try? ScreenshotRenderer.save(png, to: folder) {
            record("Saved files are separate and marked as screenshots", first != second && ScreenshotShelfWatcher.isScreenshot(first))
        } else { fail("Saving a screenshot", "write failed") }

        let panel = ScreenshotPanel(screen: screen, picture: picture, windows: [])
        panel.setFrame(CGRect(origin: CGPoint(x: -6000, y: -6000), size: size), display: true)
        panel.canvas.startEditing(with: area)
        marks.forEach(panel.canvas.add)
        try? await Task.sleep(nanoseconds: 400_000_000)
        if let rep = panel.canvas.bitmapImageRepForCachingDisplay(in: panel.canvas.bounds) {
            panel.canvas.cacheDisplay(in: panel.canvas.bounds, to: rep)
            if let image = rep.cgImage { writePNG(image, "shot-overlay") }
        }
        panel.canvas.undo()
        record("Undo removes the last mark", panel.canvas.marks.count == marks.count - 1)
        panel.orderOut(nil)
    }

    /// Every animated scene at four moments, on one sheet.
    private static func renderDemoSheet() {
        let times = [0.15, 0.4, 0.6, 0.8]
        for (part, scenes) in [DemoScene.allCases.prefix(12), DemoScene.allCases.suffix(from: 12)].enumerated() {
            let sheet = VStack(spacing: 6) {
                ForEach(Array(scenes), id: \.self) { scene in
                    HStack(spacing: 6) {
                        Text(scene.rawValue).frame(width: 90)
                        ForEach(times, id: \.self) { t in
                            DemoCanvas(scene: scene, t: t).background(Color.indigo.opacity(0.8)).clipped()
                        }
                    }
                }
            }
            .padding(8).background(Color.white)
            let renderer = ImageRenderer(content: sheet)
            renderer.scale = 0.75
            if let image = renderer.cgImage { writePNG(image, "demo-sheet-\(part)") }
        }
    }

    /// Glass only looks like glass in front of something, so this briefly
    /// shows a coloured backdrop in a corner of the screen.
    private static func renderNotchGlass() async {
        guard let screen = NSScreen.main else { return }
        SystemControlsService.shared.refresh()
        let size = CGSize(width: NotchContentView.windowWidth, height: 520)
        let frame = CGRect(x: screen.frame.minX + 20, y: screen.frame.minY + 120, width: size.width, height: size.height)
        for (name, colors) in [("notch-glass-bright", [Color.orange, .white, .pink]), ("notch-glass-dark", [Color.indigo, .black, .teal])] {
            let vm = NotchViewModel()
            vm.showCaffeinate = true
            vm.showProductivity = true
            vm.clipboardHistoryEnabled = true
            vm.lowerTab = .files
            vm.battery = BatteryInfo.current()
            vm.mediaInfo = MediaInfo(title: "Midnight City", artist: "M83", appName: "Music",
                                     appIcon: NSWorkspace.shared.icon(forFile: "/System/Applications/Music.app"), albumArt: nil,
                                     isPlaying: true, duration: 278, elapsedTime: 100, appBundleID: "com.apple.Music", isJSDisabled: false)
            vm.isExpanded = true
            let stripes = HStack(spacing: 0) {
                ForEach(0..<12, id: \.self) { i in Rectangle().fill(colors[i % 3]) }
            }
            var windows: [NSWindow] = []
            for view in [NSHostingView(rootView: AnyView(stripes)),
                         NSHostingView(rootView: AnyView(NotchContentView(viewModel: vm, notchRect: screen.notchRect, hasNotch: true)))] {
                view.sizingOptions = []
                let window = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.level = .floating
                window.isOpaque = false
                window.backgroundColor = .clear
                window.ignoresMouseEvents = true
                window.contentView = view
                window.orderFrontRegardless()
                windows.append(window)
            }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            let corner = ScreenGeometry.convertToCG(CGPoint(x: frame.minX, y: frame.maxY))
            if let image = CGWindowListCreateImage(CGRect(origin: corner, size: size), .optionOnScreenOnly, kCGNullWindowID, [.bestResolution]) {
                writePNG(image, name)
            }
            windows.reversed().forEach { $0.orderOut(nil) }
        }
    }

    // MARK: - Settings screenshots

    /// Opens Settings and saves a PNG of every page to
    /// ~/Library/Application Support/Augment/shots/ for visual review.
    private static func captureReadmeSettings() async {
        let preferences = SharedPreferences.shared
        let originalLanguage = preferences.appLanguage
        preferences.appLanguage = "en"
        defer { preferences.appLanguage = originalLanguage }
        let controller = SettingsWindowController(preferences: preferences,
                                                   permissionCoordinator: PermissionCoordinator(preferences: preferences))
        guard let window = controller.window else { return }
        window.appearance = NSAppearance(named: .darkAqua)
        window.setFrameOrigin(CGPoint(x: -6000, y: -6000))
        window.orderFrontRegardless()
        defer { controller.close() }
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        let dir = AppGroup.sharedDirectory.deletingLastPathComponent().appendingPathComponent("shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let image = CGWindowListCreateImage(.null, .optionIncludingWindow,
                                                  CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution]) else {
            fail("README Settings capture", "could not capture window")
            return
        }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
            .write(to: dir.appendingPathComponent("readme-settings.png"))
        record("README Settings title", window.title == "Augment", window.title)
        lines.append("INFO  captured readme-settings.png \(image.width)x\(image.height)")
    }

    private static func captureSettingsPages() async {
        let controller = SettingsWindowController(
            preferences: SharedPreferences.shared,
            permissionCoordinator: PermissionCoordinator(preferences: .shared)
        )
        // Off-screen and without activating, so it never interrupts the user.
        guard let window = controller.window else { return }
        window.setFrameOrigin(CGPoint(x: -6000, y: -6000))
        window.orderFrontRegardless()
        try? await Task.sleep(nanoseconds: 800_000_000)
        let dir = AppGroup.sharedDirectory.deletingLastPathComponent().appendingPathComponent("shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for expanded in [false, true] {
            SettingsPreview.expandsOptions = expanded
            for tab in SettingsTab.allCases {
                NotificationCenter.default.post(name: SettingsRootView.selectTabNotification, object: SettingsTab.allCases.first { $0 != tab }?.rawValue)
                try? await Task.sleep(nanoseconds: 100_000_000)
                NotificationCenter.default.post(name: SettingsRootView.selectTabNotification, object: tab.rawValue)
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution]) else { continue }
                let name = tab.rawValue + (expanded ? "-open" : "")
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name).png"))
                lines.append("INFO  captured \(name) \(image.width)x\(image.height)")
            }
        }
        SettingsPreview.expandsOptions = false
        await captureNewRows(window, to: dir)
        controller.close()

        for page in [0, 2] {
            let tour = NSWindow(contentRect: CGRect(x: -6000, y: -6000, width: 560, height: 440),
                                styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
            tour.titlebarAppearsTransparent = true
            tour.contentView = NSHostingView(rootView: WelcomeTourView(onFinish: {}, index: page))
            tour.orderFrontRegardless()
            try? await Task.sleep(nanoseconds: 700_000_000)
            if let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(tour.windowNumber), [.boundsIgnoreFraming, .bestResolution]) {
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("tour-\(page).png"))
            }
            tour.orderOut(nil)
        }

        let about = NSWindow(contentRect: CGRect(x: -6000, y: -6000, width: 460, height: 420),
                             styleMask: [.titled], backing: .buffered, defer: false)
        about.contentView = NSHostingView(rootView: AboutView {})
        about.orderFrontRegardless()
        try? await Task.sleep(nanoseconds: 700_000_000)
        if let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(about.windowNumber), [.boundsIgnoreFraming, .bestResolution]) {
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("about.png"))
            lines.append("INFO  captured about")
        }
        about.orderOut(nil)
    }

    /// Tall pages with the optional features on, and their demo scenes.
    private static func captureNewRows(_ window: NSWindow, to dir: URL) async {
        let preferences = SharedPreferences.shared, service = WindowArrangementService.shared
        let saved = (preferences.windowArrangementsEnabled, preferences.colorPickerEnabled, service.arrangements)
        preferences.windowArrangementsEnabled = true
        preferences.colorPickerEnabled = true
        func sample(_ name: String, _ apps: [String], _ automatic: Bool) -> WindowArrangement {
            var item = WindowArrangement(name: name, windows: apps.map {
                SavedWindow(bundleID: $0, title: "", display: "x", unit: CGRect(x: 0, y: 0, width: 0.5, height: 1))
            }, displays: ["x"])
            item.isAutomatic = automatic
            return item
        }
        service.setForTesting([sample("İş", ["com.apple.Safari", "com.apple.mail", "com.apple.Notes"], true),
                               sample("Toplantı", ["com.apple.iCal", "com.apple.Notes"], false)])
        window.setContentSize(CGSize(width: 860, height: 1300))
        func shoot(_ window: NSWindow, _ name: String) {
            guard let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution]) else { return }
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name).png"))
            lines.append("INFO  captured \(name)")
        }
        for tab in ["general", "windows", "shot", "system"] {
            NotificationCenter.default.post(name: SettingsRootView.selectTabNotification, object: tab)
            try? await Task.sleep(nanoseconds: 700_000_000)
            shoot(window, "new-\(tab)")
        }
        NotificationCenter.default.post(name: SettingsRootView.selectTabNotification, object: "apps")
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        shoot(window, "new-apps")
        NotificationCenter.default.post(name: AppRemovalService.showLoginItems, object: nil)
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        shoot(window, "new-login")
        NotificationCenter.default.post(name: AppRemovalService.showNotification, object: URL(fileURLWithPath: "/Applications/Discord.app"))
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        shoot(window, "new-app")
        NotificationCenter.default.post(name: SettingsRootView.selectTabNotification, object: "disk")
        try? await Task.sleep(nanoseconds: 700_000_000)
        shoot(window, "new-disk")
        let samples = [("Movies/Tatil 2025.mov", 8_400_000_000, true), ("Downloads/Kurulum.dmg", 5_100_000_000, false), ("Documents/Yedek.zip", 730_000_000, false)].map {
            LargeFile(url: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent($0.0), size: Int64($0.1), modified: Date(), isInCloud: $0.2)
        }
        let list = NSWindow(contentRect: CGRect(x: -6000, y: -6000, width: 640, height: 480), styleMask: [.borderless], backing: .buffered, defer: false)
        list.isReleasedWhenClosed = false
        list.contentView = NSHostingView(rootView: DiskPage(files: samples, ticked: [samples[0].id]))
        list.orderFrontRegardless()
        try? await Task.sleep(nanoseconds: 700_000_000)
        shoot(list, "new-disk-list")
        list.contentView = NSHostingView(rootView: DiskPage(files: samples, ticked: [samples[1].id], groups: [samples.prefix(2).map(\.id)]))
        try? await Task.sleep(nanoseconds: 500_000_000)
        shoot(list, "new-same")
        list.contentView = NSHostingView(rootView: VStack(spacing: 20) {
            NoticeView(icon: NSWorkspace.shared.icon(forFile: "/System/Applications/Notes.app"), title: String(format: Localizer.string("frozen.title"), "Notlar"), text: Localizer.string("frozen.text"),
                       actions: [.init(title: Localizer.string("frozen.wait")) {}, .init(title: Localizer.string("frozen.quit"), isDestructive: true) {}]) {}
            NoticeView(icon: NoticeView.symbol("figure.walk", .systemGreen), title: Localizer.string("break.title"), text: String(format: Localizer.string("break.text"), 60),
                       actions: [.init(title: Localizer.string("break.later")) {}, .init(title: Localizer.string("break.ok")) {}]) {}
            NoticeView(icon: NSWorkspace.shared.icon(forFile: "/System/Applications/Notes.app"), title: String(format: Localizer.string("quit.hold"), "Notlar"), text: nil, actions: []) {}
            CleaningView().frame(height: 220)
        }.padding().background(.gray))
        try? await Task.sleep(nanoseconds: 500_000_000)
        shoot(list, "new-notices")
        list.close()
        (preferences.windowArrangementsEnabled, preferences.colorPickerEnabled) = (saved.0, saved.1)
        service.setForTesting(saved.2)

        let steps: [Double] = [0.1, 0.4, 0.6, 0.9]
        let scenes = NSWindow(contentRect: CGRect(x: -6000, y: -6000, width: 1140, height: 850), styleMask: [.borderless], backing: .buffered, defer: false)
        scenes.isReleasedWhenClosed = false
        scenes.contentView = NSHostingView(rootView: VStack(spacing: 8) {
            ForEach(steps, id: \.self) { t in
                HStack(spacing: 8) {
                    ForEach([DemoScene.arrange, .color], id: \.self) { scene in
                        DemoCanvas(scene: scene, t: t).frame(width: DemoStage.canvas.width, height: DemoStage.canvas.height).background(.indigo).clipped()
                    }
                }
            }
            HStack {
                ColorCopiedView(color: Color(red: 0.2, green: 0.4, blue: 0.8), code: "#3366CC")
            }.frame(height: 60)
        })
        scenes.orderFrontRegardless()
        try? await Task.sleep(nanoseconds: 600_000_000)
        shoot(scenes, "new-scenes")
        scenes.close()
    }

    // MARK: - Notch hover (real panel, real cursor, user's saved widgets)

    private static func testNotchHover() async {
        let service = NotchService()
        service.start(preferences: SharedPreferences.shared)
        try? await Task.sleep(nanoseconds: 4_000_000_000) // let media info arrive

        guard let screen = NSScreen.screens.first(where: { $0.hasNotch }) ?? NSScreen.main else { return }
        let notch = screen.notchRect
        // The very top pixel row, where a real cursor ends up when pushed up.
        let center = CGPoint(x: ScreenGeometry.convertToCG(CGPoint(x: notch.midX, y: notch.midY)).x,
                             y: ScreenGeometry.convertToCG(CGPoint(x: 0, y: screen.frame.maxY)).y)
        let inside = ScreenGeometry.convertToCG(CGPoint(x: notch.midX + 60, y: notch.minY - 140))
        let away = ScreenGeometry.convertToCG(CGPoint(x: notch.midX, y: notch.minY - 500))
        let original = ScreenGeometry.convertToCG(NSEvent.mouseLocation)

        var expandedSeen = false
        for _ in 0..<5 {
            moveCursor(to: center)
            try? await Task.sleep(nanoseconds: 900_000_000)
            expandedSeen = expandedSeen || service.viewModelForTesting.isExpanded
            moveCursor(to: inside)       // wander over the widgets inside the open notch
            try? await Task.sleep(nanoseconds: 600_000_000)
            moveCursor(to: away)
            try? await Task.sleep(nanoseconds: 700_000_000)
        }
        try? await Task.sleep(nanoseconds: 600_000_000)
        record("Closed notch lets clicks through below it",
               !service.viewModelForTesting.isExpanded && service.passesClicksThroughForTesting,
               "expanded=\(service.viewModelForTesting.isExpanded) clickThrough=\(service.passesClicksThroughForTesting)")
        // Interact like a user: open, click the quick-note box, type, press
        // the Pomodoro play button, let it tick.
        // The note and the Pomodoro live on the "Note" tab.
        service.viewModelForTesting.lowerTab = .note
        moveCursor(to: center)
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        let window = NSApp.windows.first { $0 is NSPanel && $0.frame.maxY == screen.frame.maxY && $0.frame.width == NotchContentView.windowWidth }
        func onScreen(_ key: String) -> CGPoint? {
            guard let window, let f = service.viewModelForTesting.layoutFrames[key] else { return nil }
            return ScreenGeometry.convertToCG(CGPoint(x: window.frame.minX + f.midX, y: window.frame.maxY - f.midY))
        }
        let noteBox = onScreen("note") ?? .zero
        let playButton = onScreen("pomodoro") ?? .zero
        lines.append("INFO  layout frames: \(service.viewModelForTesting.layoutFrames) window=\(window?.frame ?? .zero)")
        lines.append("INFO  interact: clicking note box expanded=\(service.viewModelForTesting.isExpanded)"); flushLog()
        if noteBox != .zero { click(at: noteBox) }
        try? await Task.sleep(nanoseconds: 500_000_000)
        // Never type unless the keystrokes will land in the notch — they'd
        // otherwise go to whatever app is in front.
        if service.viewModelForTesting.isExpanded, NSApp.keyWindow is NSPanel {
            lines.append("INFO  interact: typing"); flushLog()
            for key in [kVK_ANSI_H, kVK_ANSI_E, kVK_ANSI_Y, kVK_Return, kVK_ANSI_A] {
                await postKey(keyCode: UInt16(key), down: true, flags: [])
                await postKey(keyCode: UInt16(key), down: false, flags: [])
            }
        } else {
            lines.append("INFO  interact: notch not open/key — skipped typing")
        }
        lines.append("INFO  interact: pomodoro play"); flushLog()
        if playButton != .zero { click(at: playButton) }
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        let vmAfter = service.viewModelForTesting
        record("Quick note accepts typing after one click", vmAfter.quickNoteText.contains("hey"),
               "note=\(vmAfter.quickNoteText.debugDescription)")
        record("Pomodoro play button starts the timer", vmAfter.pomodoroRunning, "")
        vmAfter.resetPomodoro()
        vmAfter.quickNoteText = ""
        flushLog()

        moveCursor(to: original)
        service.stop()
        record("Notch opens on hover and survives 5 open/close cycles", expandedSeen,
               "widgets: music=\(service.viewModelForTesting.showMusic) shelf=\(service.viewModelForTesting.showShelf) productivity=\(service.viewModelForTesting.showProductivity)")
    }

    private static func click(at point: CGPoint) {
        moveCursor(to: point)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
                .post(tap: .cghidEventTap)
        }
    }

    private static func flushLog() {
        let url = AppGroup.sharedDirectory.deletingLastPathComponent().appendingPathComponent("functest.partial.log")
        try? (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private static func moveCursor(to point: CGPoint) {
        CGWarpMouseCursorPosition(point)
        postMouseMove(to: point)
    }

    // MARK: - Window snapping (⌘←)

    /// A closed panel must cost nothing: hidden views once kept a core busy.
    /// An alert asked for from the open notch must be clickable. Shows a real
    /// alert for a moment; doesn't touch the pointer.
    private static func testAlertOverNotch() async {
        let notch = NotchService()
        notch.start(preferences: .shared)
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        notch.viewModelForTesting.isExpanded = true
        try? await Task.sleep(nanoseconds: 600_000_000)
        var answer: Bool?
        var queueRan = false, clicked = false, covered = true, closed = false
        let alert = NSAlert()
        alert.messageText = "Augment test"
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.present { answer = $0 }
        DispatchQueue.main.async { queueRan = true }
        for _ in 0..<40 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard alert.window.isVisible, NSApp.modalWindow === alert.window, !clicked else { if clicked { break }; continue }
            try? await Task.sleep(nanoseconds: 700_000_000)
            closed = !notch.viewModelForTesting.isExpanded
            covered = NSApp.windows.contains { $0 is NotchPanel && $0.isVisible && !$0.ignoresMouseEvents && $0.frame.intersects(alert.window.frame) }
            clicked = true
            alert.buttons[0].performClick(nil)
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
        notch.stop()
        record("Alert opened from the notch can be clicked", queueRan && closed && !covered && answer == true,
               "queue=\(queueRan) notchClosed=\(closed) covered=\(covered) answer=\(String(describing: answer))")
    }

    /// The animated pictures must stay cheap, and stop with the window.
    private static func testSettingsCost() async {
        func cpuSeconds() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
                + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
        }
        func load(over seconds: Double) async -> Double {
            let start = cpuSeconds()
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            return (cpuSeconds() - start) / seconds * 100
        }
        SettingsPreview.playsAlways = true
        let controller = SettingsWindowController(preferences: .shared, permissionCoordinator: PermissionCoordinator(preferences: .shared))
        controller.window?.orderFrontRegardless()
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        var worst = 0.0
        for tab in SettingsTab.allCases where tab.demo != nil {
            NotificationCenter.default.post(name: SettingsRootView.selectTabNotification, object: tab.rawValue)
            try? await Task.sleep(nanoseconds: 700_000_000)
            let cost = await load(over: 3)
            worst = max(worst, cost)
            lines.append(String(format: "INFO  %@ %.1f%%", tab.rawValue, cost))
        }
        // Each picture plays a few rounds, then rests while the window stays open.
        try? await Task.sleep(nanoseconds: 11_000_000_000)
        let resting = await load(over: 4)
        controller.close()
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let closed = await load(over: 5)
        record("Settings animations are cheap and stop on close", worst < 40 && resting < 4 && closed < 2,
               String(format: "playing=%.1f%% resting=%.2f%% closed=%.2f%% (of one core)", worst, resting, closed))
    }

    private static func testIdleCost() async {
        func cpuSeconds() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
                + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
        }
        func load(over seconds: Double) async -> Double {
            let start = cpuSeconds()
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            return (cpuSeconds() - start) / seconds * 100
        }
        var meter = OwnUsage.Meter()
        _ = meter.read()
        let busyUntil = Date().addingTimeInterval(0.5)
        while Date() < busyUntil {}
        let own = meter.read()
        let share = 1 / Double(ProcessInfo.processInfo.activeProcessorCount)
        record("Augment's own use is measured", own.cpu > share * 0.7 && own.cpu < share * 1.5 && own.memory > 10_000_000,
               "cpu=\(own.cpu) memory=\(own.memory / 1_048_576) MB watts=\(own.watts.map { "\($0)" } ?? "none")")
        let notch = NotchService()
        notch.start(preferences: .shared)
        AccessoryBatteryService.shared.start()
        ScrollDirectionService.shared.start()
        TrackpadTapService.shared.start()
        TitleBarSwipeService.shared.start()
        QuitGuardService.shared.start()
        LastWindowService.shared.start(["com.ipeksumer.augment-dummy"])
        FrozenAppService.shared.start()
        BreakReminderService.shared.start(minutes: 60)
        WindowArrangementService.shared.start()
        QuickPanelController.shared.open(below: nil)
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let open = await load(over: 6)
        QuickPanelController.shared.close()
        withAnimation(NotchMotion.open) { notch.viewModelForTesting.isExpanded = true }
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        withAnimation(NotchMotion.close) { notch.viewModelForTesting.isExpanded = false }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        let idle = await load(over: 10)
        notch.stop()
        record("Closed panels cost almost no CPU", idle < 2, String(format: "idle=%.2f%% quickPanelOpen=%.2f%%", idle, open))
    }

    private static func testHotKeyRouting() async {
        let clipboard = ClipboardPanelController.shared
        clipboard.enable()
        ShowDesktopService.shared.setEnabled(true)
        defer {
            clipboard.disable()
            ShowDesktopService.shared.stop()
        }
        func send(signature: OSType, id: UInt32) async {
            var event: EventRef?
            guard CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event) == noErr,
                  let event else { fail("Hotkey event creation", "failed"); return }
            defer { ReleaseEvent(event) }
            var identifier = EventHotKeyID(signature: signature, id: id)
            SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              MemoryLayout<EventHotKeyID>.size, &identifier)
            SendEventToEventTarget(event, GetApplicationEventTarget())
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        await send(signature: 0x41554454, id: 1) // Show Desktop key down
        record("Command-D does not open clipboard", !clipboard.isOpen, "")
        await send(signature: 0x41554754, id: 999) // Unregistered clipboard ID
        record("Unknown hotkey ID does not open clipboard", !clipboard.isOpen, "")
        await send(signature: 0x41554754, id: 1) // Clipboard's Command-Shift-V
        record("Command-Shift-V opens clipboard", clipboard.isOpen, "")
        await send(signature: 0x41554454, id: 1)
        record("Command-D does not toggle an open clipboard", clipboard.isOpen, "")
        await send(signature: 0x41554754, id: 1)
        record("Command-Shift-V closes clipboard", !clipboard.isOpen, "")
    }

    /// Uses only this test process's windows; never touches the user's windows.
    private static func testDesktopMinimization() async {
        guard AXIsProcessTrusted() else {
            fail("Desktop minimization", "Accessibility permission required")
            return
        }
        NSApp.setActivationPolicy(.regular)
        var windows = (0..<3).map { index -> NSWindow in
            let window = NSWindow(contentRect: NSRect(x: 160 + index * 40, y: 200, width: 260, height: 180),
                                  styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.title = "Augment Desktop Test \(index)"
            window.orderFrontRegardless()
            return window
        }
        defer { windows.forEach { $0.close() } }
        windows[2].miniaturize(nil)
        try? await Task.sleep(nanoseconds: 800_000_000)
        let worker = DesktopWindowWorker()
        let pid = getpid()
        func toggle() async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    _ = worker.toggle(pids: [pid])
                    continuation.resume()
                }
            }
            try? await Task.sleep(nanoseconds: 800_000_000)
        }
        await toggle()
        record("Desktop minimizes actual windows", windows.allSatisfy { $0.isMiniaturized }, "")
        let newWindow = NSWindow(contentRect: NSRect(x: 240, y: 240, width: 260, height: 180),
                                 styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        newWindow.isReleasedWhenClosed = false
        newWindow.title = "New window after Show Desktop"
        windows.append(newWindow)
        newWindow.orderFrontRegardless()
        try? await Task.sleep(nanoseconds: 800_000_000)
        await toggle()
        record("New window minimizes without restoring saved windows",
               windows.allSatisfy { $0.isMiniaturized }, "")
        await toggle()
        record("Desktop restores original and newly minimized windows only",
               !windows[0].isMiniaturized && !windows[1].isMiniaturized && windows[2].isMiniaturized
                   && !newWindow.isMiniaturized, "")
        await toggle()
        windows[0].deminiaturize(nil)
        try? await Task.sleep(nanoseconds: 800_000_000)
        await toggle()
        record("Manually restored window minimizes without revealing other windows",
               windows.allSatisfy { $0.isMiniaturized }, "")
    }

    private static func testWindowSnapping() async {
        guard let window = await openFinderWindow() else {
            fail("Window snapping", "could not open a Finder window to test with")
            return
        }
        let original = frame(of: window)
        let service = WindowSnappingService()
        service.start(shortcutsJSON: "")
        await press(keyCode: UInt16(kVK_LeftArrow), flags: .maskCommand)
        let snapped = frame(of: window)
        service.stop()

        if let snapped, let screen = NSScreen.main {
            let half = screen.visibleFrame.width / 2
            let ok = abs(snapped.width - half) < 40 && abs(snapped.minX - screen.visibleFrame.minX) < 40
            record("Window snapping ⌘← moves window to left half", ok,
                   "before=\(describe(original)) after=\(describe(snapped)) expectedWidth≈\(Int(half))")
        } else {
            fail("Window snapping", "could not read window frame")
        }
        if let original { setFrame(of: window, to: original) }
    }

    // MARK: - Snap Layouts (⌃⌥Space)

    private static func testSnapLayoutsPicker() async {
        _ = await openFinderWindow()
        let service = SnapLayoutsService()
        service.start()
        let before = visiblePanelCount()
        await press(keyCode: UInt16(kVK_Space), flags: [.maskControl, .maskAlternate])
        let after = visiblePanelCount()
        await press(keyCode: UInt16(kVK_Escape), flags: [])
        let closed = visiblePanelCount()
        service.stop()
        record("Snap Layouts ⌃⌥Space opens picker", after > before, "panels \(before)→\(after)")
        record("Snap Layouts Escape closes picker", closed <= before, "panels after Esc=\(closed)")
    }

    // MARK: - Window switcher (⌥Tab)

    private static func testWindowSwitcher() async {
        _ = await openFinderWindow()
        let service = WindowSwitcherService(windowDiscovery: WindowDiscoveryService())
        service.start()
        let before = visiblePanelCount()
        let frontBefore = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        await postKey(keyCode: UInt16(kVK_Tab), down: true, flags: .maskAlternate)
        await postKey(keyCode: UInt16(kVK_Tab), down: false, flags: .maskAlternate)
        let shown = visiblePanelCount()
        await postFlagsChanged(flags: [])
        let frontAfter = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let closed = visiblePanelCount()
        service.stop()
        record("Window switcher ⌥Tab shows panel", shown > before, "panels \(before)→\(shown)")
        record("Window switcher releasing ⌥ closes panel", closed <= before,
               "front app \(frontBefore ?? "?")→\(frontAfter ?? "?")")
    }

    // MARK: - Finder cut & paste (⌘X / ⌘V)

    /// The new display / keep-awake / sound / clipboard / screenshot features,
    /// exercised without touching the user's mouse or keyboard.
    /// Copies marked private must never reach the history; ordinary ones must.
    private static func testClipboardPrivacy() {
        let board = NSPasteboard(name: NSPasteboard.Name("augment.privacy.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AugmentPrivacy-\(UUID().uuidString)")
        let key = "augment.functest.privacy"
        defer { try? FileManager.default.removeItem(at: root); AppGroup.setSuiteValue(nil, forKey: key) }
        let history = ClipboardHistoryService(pasteboard: board, imageDirectory: root, storageKey: key)
        for marker in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"] {
            board.clearContents()
            board.setString("secret", forType: .string)
            board.setString("", forType: NSPasteboard.PasteboardType(marker))
            history.pollPasteboard()
        }
        record("Private copies are not saved", history.items.isEmpty, "count=\(history.items.count)")
        board.clearContents()
        board.setString("plain", forType: .string)
        history.pollPasteboard()
        record("Ordinary copies are saved", history.items.map(\.value) == ["plain"], "")

        let prefs = SharedPreferences.shared
        let saved = prefs.clipboardIgnoredApps
        prefs.clipboardIgnoredApps = ["com.example.secret"]
        board.clearContents()
        board.setString("ignored", forType: .string)
        board.setString("com.example.secret", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
        history.pollPasteboard()
        prefs.clipboardIgnoredApps = saved
        record("Copies from ignored apps are not saved", history.items.map(\.value) == ["plain"], "")
    }

    private static func testPowerBadge() {
        func info(_ level: Int, _ plugged: Bool) -> BatteryInfo { BatteryInfo(level: level, isCharging: plugged, isPluggedIn: plugged) }
        record("Power badge appears only when it should",
               PowerBadge.forChange(from: info(50, false), to: info(50, true))?.kind == .connected
               && PowerBadge.forChange(from: info(50, true), to: info(50, false))?.kind == .disconnected
               && PowerBadge.forChange(from: info(21, false), to: info(20, false))?.kind == .low
               && PowerBadge.forChange(from: info(20, false), to: info(19, false)) == nil
               && PowerBadge.forChange(from: nil, to: info(50, true)) == nil
               && PowerBadge.forChange(from: info(21, true), to: info(20, true)) == nil, "")
    }

    private static func testExtras() async {
        testClipboardPrivacy()
        testPowerBadge()

        // Day/night schedule maths (including a night that crosses midnight).
        func at(_ h: Int, _ m: Int) -> Date { Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Date())! }
        let ok = BrightnessScheduler.isDay(now: at(12, 0), dayStart: 420, nightStart: 1260)
            && !BrightnessScheduler.isDay(now: at(23, 0), dayStart: 420, nightStart: 1260)
            && !BrightnessScheduler.isDay(now: at(6, 59), dayStart: 420, nightStart: 1260)
            && BrightnessScheduler.isDay(now: at(1, 0), dayStart: 1320, nightStart: 120)
        record("Brightness schedule picks day/night correctly", ok, "")

        // Keep awake: a rule should create real power assertions.
        let prefs = SharedPreferences.shared
        let caffeinate = CaffeinateService.shared
        let savedPower = prefs.awakeOnPower
        prefs.awakeOnPower = true
        try? await Task.sleep(nanoseconds: 500_000_000)
        caffeinate.evaluate()
        let onPower = CaffeinateService.isOnACPower()
        let assertionsOn = pmsetMentionsAugment()
        record("Keep awake on power (rule)", onPower ? (caffeinate.automaticReason != nil && assertionsOn) : caffeinate.automaticReason == nil,
               "onPower=\(onPower) reason=\(caffeinate.automaticReason ?? "nil") pmset=\(assertionsOn)")
        prefs.awakeOnPower = savedPower
        try? await Task.sleep(nanoseconds: 300_000_000)
        caffeinate.evaluate()
        record("Keep awake releases when the rule is off", caffeinate.isKeepingAwake || !pmsetMentionsAugment(),
               "keeping=\(caffeinate.isKeepingAwake) pmset=\(pmsetMentionsAugment())")

        // Timed manual session.
        caffeinate.activate(for: 60)
        let timed = caffeinate.isActive && caffeinate.endDate != nil && pmsetMentionsAugment()
        caffeinate.deactivate()
        record("Timed keep awake starts and stops", timed && !caffeinate.isActive, "")

        // Microphone mute round trip (restored right away).
        let controls = SystemControlsService.shared
        controls.refresh()
        if controls.hasMicrophone {
            let before = controls.isMicMuted
            controls.toggleMicrophone()
            let flipped = controls.isMicMuted != before
            controls.toggleMicrophone()
            record("Microphone mute toggles and restores", flipped && controls.isMicMuted == before, "before=\(before)")
        }

        if #available(macOS 14.2, *) {
            let devices = AudioProcessMixerService.listOutputDevices()
            record("Output devices listed for per-app routing", !devices.isEmpty, devices.map(\.name).joined(separator: ", "))
        }

        // Clipboard pinning keeps the item at the top and survives trimming.
        let history = ClipboardHistoryService.shared
        if let first = history.items.last {
            history.togglePin(first)
            let pinnedTop = history.items.first?.id == first.id && history.items.first?.isPinned == true
            if let again = history.items.first(where: { $0.id == first.id }) { history.togglePin(again) }
            record("Clipboard pin moves item to top", pinnedTop, "")
        }

        // Shelf zip: two files into one archive in Downloads.
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("AugmentZipTest-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let f1 = tmp.appendingPathComponent("bir.txt"), f2 = tmp.appendingPathComponent("iki.txt")
        try? "1".write(to: f1, atomically: true, encoding: .utf8)
        try? "2".write(to: f2, atomically: true, encoding: .utf8)
        var archive: URL?
        var done = false
        ShelfActions.zip([f1, f2]) { archive = $0; done = true }
        for _ in 0..<40 where !done { try? await Task.sleep(nanoseconds: 250_000_000) }
        var listing = ""
        if let archive {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            task.arguments = ["-l", archive.path]
            let pipe = Pipe(); task.standardOutput = pipe
            try? task.run(); task.waitUntilExit()
            listing = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            try? FileManager.default.removeItem(at: archive)
        }
        try? FileManager.default.removeItem(at: tmp)
        record("Shelf zips files into one archive", listing.contains("bir.txt") && listing.contains("iki.txt"),
               archive?.lastPathComponent ?? "no archive")

        // Screenshot detection: watch a folder, take a real screenshot into it.
        let watcher = ScreenshotShelfWatcher.shared
        let shotDir = FileManager.default.temporaryDirectory.appendingPathComponent("AugmentShotTest-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: shotDir, withIntermediateDirectories: true)
        var caught: URL?
        watcher.onScreenshot = { caught = $0 }
        watcher.start(folder: shotDir)
        let shot = shotDir.appendingPathComponent("Ekran Resmi test.png")
        let shotTask = Process()
        shotTask.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        shotTask.arguments = ["-x", "-R", "0,0,40,40", shot.path]
        try? shotTask.run(); shotTask.waitUntilExit()
        for _ in 0..<20 where caught == nil { try? await Task.sleep(nanoseconds: 250_000_000) }
        watcher.stop()
        record("New screenshot is detected for the shelf", caught?.lastPathComponent == shot.lastPathComponent,
               "caught=\(caught?.lastPathComponent ?? "nil") xattr=\(ScreenshotShelfWatcher.isScreenshot(shot))")
        let plain = shotDir.appendingPathComponent("not-a-shot.png")
        try? FileManager.default.copyItem(at: shot, to: plain)
        removexattr(plain.path, "com.apple.metadata:kMDItemIsScreenCapture", 0)
        record("Ordinary files are ignored", !ScreenshotShelfWatcher.isScreenshot(plain), "")
        try? FileManager.default.removeItem(at: shotDir)

    }

    private static func pmsetMentionsAugment() -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        task.arguments = ["-g", "assertions"]
        let pipe = Pipe()
        task.standardOutput = pipe
        guard (try? task.run()) != nil else { return false }
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        // pmset cuts long names, which can leave half a character behind.
        let out = String(decoding: output, as: UTF8.self)
        // Only this process; the installed app may be keeping the Mac awake too.
        let own = "pid \(ProcessInfo.processInfo.processIdentifier)("
        return out.split(separator: "\n").contains { $0.contains(own) && $0.contains("Augment: keep awake") }
    }

    /// A neutral gradient window used behind recordings.
    /// `level` must sit below whatever is being filmed (the notch panel
    /// is just above the menu bar; the quick panel is a pop-up menu).
    private static func makeBackdrop(_ frame: CGRect, level: NSWindow.Level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)) -> NSWindow {
        let backdrop = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        backdrop.level = level
        let gradient = NSImage(size: frame.size, flipped: false) { rect in
            NSGradient(colors: [NSColor(calibratedRed: 0.20, green: 0.33, blue: 0.62, alpha: 1),
                                NSColor(calibratedRed: 0.55, green: 0.36, blue: 0.70, alpha: 1),
                                NSColor(calibratedRed: 0.93, green: 0.55, blue: 0.47, alpha: 1)])!
                .draw(in: rect, angle: -60)
            return true
        }
        let imageView = NSImageView(image: gradient)
        imageView.imageScaling = .scaleAxesIndependently
        backdrop.contentView = imageView
        backdrop.orderFrontRegardless()
        return backdrop
    }

    /// Asks the shell (which has Screen Recording) to record `rect` by
    /// writing it to a file, then gives it a moment to start.
    private static func requestRecording(_ name: String, rect: CGRect, seconds: Int) async {
        let dir = AppGroup.sharedDirectory.deletingLastPathComponent().appendingPathComponent("shots")
        let spec = "\(Int(rect.minX)),\(Int(rect.minY)),\(Int(rect.width)),\(Int(rect.height)) \(seconds)"
        try? spec.write(to: dir.appendingPathComponent("\(name).rec"), atomically: true, encoding: .utf8)
        try? await Task.sleep(nanoseconds: 1_500_000_000)
    }

    /// Short clips for the README: the notch opening with sample content,
    /// and the quick panel with live stats — over a neutral backdrop.
    /// Needs no permissions: the notch is opened directly and the pointer
    /// is only moved for the picture.
    private static func recordReadmeClips() async {
        if let screen = NSScreen.screens.first(where: { $0.hasNotch }) {
            let notch = screen.notchRect
            // Between the menu bar (hidden behind it) and the notch panel.
            let backdrop = makeBackdrop(CGRect(x: notch.midX - 330, y: screen.frame.maxY - 700, width: 660, height: 700),
                                        level: NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2))
            let service = NotchService()
            service.start(preferences: SharedPreferences.shared)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            let samples = FileManager.default.temporaryDirectory.appendingPathComponent("AugmentSamples")
            let shelf = ["Moodboard.png", "Welcome.png", "Typeface.ttf"].map { samples.appendingPathComponent($0) }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
            service.startDemo(
                media: MediaInfo(title: "Midnight City", artist: "M83", appName: "Music",
                                 appIcon: NSWorkspace.shared.icon(forFile: "/System/Applications/Music.app"),
                                 albumArt: nil, isPlaying: true, duration: 243, elapsedTime: 61,
                                 appBundleID: "com.apple.Music", isJSDisabled: false),
                meeting: UpcomingEvent(id: "d", title: "Weekly product sync", start: Date().addingTimeInterval(9 * 60),
                                       end: Date().addingTimeInterval(39 * 60), color: .systemPurple,
                                       joinURL: URL(string: "https://meet.google.com/abc")),
                shelf: shelf)
            let recordRect = CGRect(origin: ScreenGeometry.convertToCG(CGPoint(x: notch.midX - 300, y: screen.frame.maxY)),
                                    size: CGSize(width: 600, height: 640))
            let away = ScreenGeometry.convertToCG(CGPoint(x: notch.midX + 230, y: screen.frame.maxY - 600))
            let top = CGPoint(x: ScreenGeometry.convertToCG(CGPoint(x: notch.midX, y: 0)).x,
                              y: ScreenGeometry.convertToCG(CGPoint(x: 0, y: screen.frame.maxY)).y + 4)
            CGWarpMouseCursorPosition(away)
            await requestRecording("clip-notch", rect: recordRect, seconds: 8)
            func glide(_ from: CGPoint, _ to: CGPoint, steps: Int) async {
                for step in 1...steps {
                    let t = CGFloat(step) / CGFloat(steps)
                    let e = t * t * (3 - 2 * t)
                    CGWarpMouseCursorPosition(CGPoint(x: from.x + (to.x - from.x) * e, y: from.y + (to.y - from.y) * e))
                    try? await Task.sleep(nanoseconds: 16_000_000)
                }
            }
            try? await Task.sleep(nanoseconds: 600_000_000)
            await glide(away, top, steps: 36)
            let vm = service.viewModelForTesting
            withAnimation(.interpolatingSpring(stiffness: 340, damping: 30)) { vm.isExpanded = true }
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            let inside = ScreenGeometry.convertToCG(CGPoint(x: notch.midX + 60, y: screen.frame.maxY - 330))
            await glide(top, inside, steps: 45)
            try? await Task.sleep(nanoseconds: 700_000_000)
            withAnimation(.easeInOut(duration: 0.15)) { vm.lowerTab = .note }
            try? await Task.sleep(nanoseconds: 900_000_000)
            withAnimation(.easeInOut(duration: 0.15)) { vm.lowerTab = .files }
            try? await Task.sleep(nanoseconds: 700_000_000)
            await glide(inside, away, steps: 30)
            withAnimation(.interpolatingSpring(stiffness: 340, damping: 32)) { vm.isExpanded = false }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            service.stop()
            backdrop.orderOut(nil)
            lines.append("INFO  notch clip done")
        }

        if let screen = NSScreen.main {
            let backdrop = makeBackdrop(CGRect(x: screen.frame.maxX - 900, y: screen.frame.maxY - 1100, width: 900, height: 1100))
            let anchor = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            anchor.button?.image = NSImage(systemSymbolName: "square", accessibilityDescription: nil)
            try? await Task.sleep(nanoseconds: 800_000_000)
            SystemControlsService.shared.outputDeviceNameOverride = "MacBook Pro Speakers"
            QuickPanelController.shared.toggle(below: anchor.button)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            lines.append("INFO  panel open=\(QuickPanelController.shared.isOpen)"); flushLog()
            try? await Task.sleep(nanoseconds: 7_000_000_000) // let the graph fill in
            if let panel = NSApp.windows.first(where: { $0.isVisible && $0.level == .popUpMenu && $0.frame.width >= 300 }) {
                let f = panel.frame.insetBy(dx: -30, dy: -30)
                let rect = CGRect(origin: ScreenGeometry.convertToCG(CGPoint(x: f.minX, y: f.maxY)), size: f.size)
                await requestRecording("clip-panel", rect: rect, seconds: 6)
                try? await Task.sleep(nanoseconds: 6_500_000_000)
                lines.append("INFO  panel clip done")
            }
            QuickPanelController.shared.close()
            NSStatusBar.system.removeStatusItem(anchor)
            backdrop.orderOut(nil)
        }
    }

    /// The quick panel on real glass, over a neutral gradient backdrop (so
    /// nothing personal from the desktop shows through), for the README.
    private static func captureReadmeQuickPanel() async {
        guard let screen = NSScreen.main else { return }
        let backdropFrame = CGRect(x: screen.frame.maxX - 900, y: screen.frame.maxY - 1100, width: 900, height: 1100)
        let backdrop = NSWindow(contentRect: backdropFrame, styleMask: [.borderless], backing: .buffered, defer: false)
        backdrop.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
        let gradient = NSImage(size: backdropFrame.size, flipped: false) { rect in
            NSGradient(colors: [NSColor(calibratedRed: 0.20, green: 0.33, blue: 0.62, alpha: 1),
                                NSColor(calibratedRed: 0.55, green: 0.36, blue: 0.70, alpha: 1),
                                NSColor(calibratedRed: 0.93, green: 0.55, blue: 0.47, alpha: 1)])!
                .draw(in: rect, angle: -60)
            return true
        }
        let imageView = NSImageView(image: gradient)
        imageView.imageScaling = .scaleAxesIndependently
        backdrop.contentView = imageView
        backdrop.orderFrontRegardless()

        let anchor = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        anchor.button?.image = NSImage(systemSymbolName: "square", accessibilityDescription: nil)
        try? await Task.sleep(nanoseconds: 800_000_000)
        SystemControlsService.shared.outputDeviceNameOverride = "MacBook Pro Speakers"
        QuickPanelController.shared.toggle(below: anchor.button)
        try? await Task.sleep(nanoseconds: 4_000_000_000) // let stats fill in
        let dir = AppGroup.sharedDirectory.deletingLastPathComponent().appendingPathComponent("shots")
        if let panel = NSApp.windows.first(where: { $0.isVisible && $0.level == .popUpMenu }) {
            let f = panel.frame.insetBy(dx: -36, dy: -36)
            let topLeft = ScreenGeometry.convertToCG(CGPoint(x: f.minX, y: f.maxY))
            if let image = CGWindowListCreateImage(CGRect(origin: topLeft, size: f.size), .optionOnScreenBelowWindow,
                                                   CGWindowID(0), [.bestResolution]) ?? nil,
               let composite = CGWindowListCreateImage(CGRect(origin: topLeft, size: f.size), .optionOnScreenOnly, kCGNullWindowID, [.bestResolution]) {
                _ = image
                try? NSBitmapImageRep(cgImage: composite).representation(using: .png, properties: [:])?
                    .write(to: dir.appendingPathComponent("readme-quick-panel.png"))
                lines.append("INFO  captured readme quick panel \(composite.width)x\(composite.height)")
            }
        }
        QuickPanelController.shared.close()
        NSStatusBar.system.removeStatusItem(anchor)
        backdrop.orderOut(nil)
    }

    /// Renders the open notch into PNGs without touching the cursor or
    /// showing anything on screen — safe to run while the user works.
    private static func renderPowerBadges(on screen: NSScreen, to dir: URL) async {
        for (name, badge) in [("connected", PowerBadge(kind: .connected, level: 64)), ("low", PowerBadge(kind: .low, level: 10)),
                              ("mouse", PowerBadge(kind: .low, level: 20, device: "computermouse.fill"))] {
            let vm = NotchViewModel()
            vm.powerBadge = badge
            let host = NSHostingView(rootView: NotchContentView(viewModel: vm, notchRect: screen.notchRect, hasNotch: screen.hasNotch))
            host.sizingOptions = []
            let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: NotchContentView.windowWidth, height: 60),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.backgroundColor = NSColor(white: 0.35, alpha: 1)
            window.contentView = host
            window.orderFrontRegardless()
            try? await Task.sleep(nanoseconds: 500_000_000)
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("notch-power-\(name).png"))
                lines.append("INFO  captured notch-power-\(name)")
            }
            window.close()
        }
    }

    private static func renderNotchOffscreen() async {
        let screen = NSScreen.screens.first(where: { $0.hasNotch }) ?? NSScreen.main!
        let dir = AppGroup.sharedDirectory.deletingLastPathComponent().appendingPathComponent("shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        SystemControlsService.shared.refresh()
        await renderPowerBadges(on: screen, to: dir)
        AccessoryBatteryService.shared.start()
        for (name, tab, playing) in [("notch-render-files", NotchLowerTab.files, true),
                                     ("notch-render-note", NotchLowerTab.note, false),
                                     ("notch-render-clipboard", NotchLowerTab.clipboard, true)] {
            let vm = NotchViewModel()
            vm.showCaffeinate = true
            vm.showProductivity = true
            vm.clipboardHistoryEnabled = true
            vm.lowerTab = tab
            vm.battery = BatteryInfo.current()
            vm.mediaInfo = playing ? MediaInfo(title: "Midnight City", artist: "M83", appName: "Music",
                                               appIcon: NSWorkspace.shared.icon(forFile: "/System/Applications/Music.app"),
                                               albumArt: nil, isPlaying: true, duration: 278, elapsedTime: 100,
                                               appBundleID: "com.apple.Music", isJSDisabled: false) : nil
            if name == "notch-render-files" {
                // Neutral English sample files for screenshots.
                let shots = AppGroup.sharedDirectory.deletingLastPathComponent().appendingPathComponent("shots")
                let samples = FileManager.default.temporaryDirectory.appendingPathComponent("AugmentSamples")
                try? FileManager.default.createDirectory(at: samples, withIntermediateDirectories: true)
                let pairs: [(String, URL)] = [
                    ("Moodboard.png", shots.appendingPathComponent("tour-2.png")),
                    ("Welcome.png", shots.appendingPathComponent("tour-0.png")),
                    ("Typeface.ttf", URL(fileURLWithPath: "/System/Library/Fonts/Supplemental/Arial.ttf")),
                ]
                vm.shelfItems = pairs.compactMap { name, source in
                    let dest = samples.appendingPathComponent(name)
                    if !FileManager.default.fileExists(atPath: dest.path) { try? FileManager.default.copyItem(at: source, to: dest) }
                    return FileManager.default.fileExists(atPath: dest.path) ? ShelfItem(url: dest) : nil
                }
                vm.nextMeeting = UpcomingEvent(id: "t", title: "Weekly product sync", start: Date().addingTimeInterval(4 * 60),
                                               end: Date().addingTimeInterval(34 * 60), color: .systemPurple,
                                               joinURL: URL(string: "https://meet.google.com/abc"))
                vm.meetingIsAlert = true
            }
            vm.isExpanded = true
            let size = CGSize(width: NotchContentView.windowWidth, height: 580)
            let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: size.width, height: size.height),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.backgroundColor = NSColor(white: 0.35, alpha: 1)
            let host = NSHostingView(rootView: NotchContentView(viewModel: vm, notchRect: screen.notchRect, hasNotch: screen.hasNotch))
            host.sizingOptions = []
            host.frame = CGRect(origin: .zero, size: size)
            window.contentView = host
            window.orderFrontRegardless()
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name).png"))
                lines.append("INFO  rendered \(name)")
            }
            window.orderOut(nil)
        }

        // Quick panel and clipboard panel, same off-screen approach.
        DisplayBrightnessService.shared.refresh()
        let folds = (SharedPreferences.shared.quickPanelDisplaysOpen, SharedPreferences.shared.quickPanelMixerOpen)
        defer { (SharedPreferences.shared.quickPanelDisplaysOpen, SharedPreferences.shared.quickPanelMixerOpen) = folds }
        for (name, view, size, dark) in [("quick-light", QuickPanelController.previewView(), CGSize(width: 340, height: 900), false),
                                         ("quick-dark", QuickPanelController.previewView(), CGSize(width: 340, height: 900), true),
                                         ("clipboard-light", ClipboardPanelController.shared.previewView(), CGSize(width: 440, height: 460), false),
                                         ("clipboard-dark", ClipboardPanelController.shared.previewView(), CGSize(width: 440, height: 460), true)] {
            SharedPreferences.shared.quickPanelDisplaysOpen = name == "quick-dark"
            SharedPreferences.shared.quickPanelMixerOpen = name == "quick-dark"
            let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: size.width, height: size.height),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            // Roughly what the glass looks like over a typical desktop.
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.backgroundColor = dark ? NSColor(white: 0.17, alpha: 1) : NSColor(white: 0.93, alpha: 1)
            let host = NSHostingView(rootView: view)
            host.appearance = window.appearance
            host.frame = CGRect(origin: .zero, size: size)
            window.contentView = host
            window.orderFrontRegardless()
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name).png"))
                lines.append("INFO  rendered \(name)")
            }
            window.orderOut(nil)
        }
    }

    /// Right-clicks an empty spot in a Finder window and reads the context
    /// menu's items through Accessibility (does the extension add its items?).
    private static func readFinderContextMenu() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("AugmentMenuTest")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? "x".write(to: dir.appendingPathComponent("dosya.txt"), atomically: true, encoding: .utf8)
        _ = runScript("""
        tell application "Finder"
            activate
            open (POSIX file "\(dir.path)" as alias)
            delay 0.8
            set current view of front window to icon view
            set bounds of front window to {300, 200, 1000, 700}
        end tell
        """)
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        lines.append("INFO  extension enabled=\(FinderExtensionStatus.isEnabled)")
        let point = CGPoint(x: 900, y: 640) // empty area near the bottom-right of the window
        moveCursor(to: point)
        for type in [CGEventType.rightMouseDown, .rightMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .right)?.post(tap: .cghidEventTap)
            try? await Task.sleep(nanoseconds: 60_000_000)
        }
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        if let image = CGWindowListCreateImage(CGRect(x: 250, y: 150, width: 1000, height: 800), .optionOnScreenOnly, kCGNullWindowID, [.bestResolution]) {
            let shots = AppGroup.sharedDirectory.deletingLastPathComponent().appendingPathComponent("shots")
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: shots.appendingPathComponent("finder-menu.png"))
        }
        var titles: [String] = []
        if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
            let app = AXUIElementCreateApplication(finder.processIdentifier)
            func collect(_ element: AXUIElement, depth: Int) {
                guard depth < 6 else { return }
                var role: AnyObject?
                AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
                if (role as? String) == kAXMenuItemRole {
                    var t: AnyObject?
                    AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &t)
                    if let t = t as? String, !t.isEmpty { titles.append(t) }
                }
                var children: AnyObject?
                AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children)
                for c in (children as? [AXUIElement]) ?? [] where (role as? String) != kAXMenuItemRole || depth == 0 {
                    collect(c, depth: depth + 1)
                }
            }
            var children: AnyObject?
            AXUIElementCopyAttributeValue(app, kAXChildrenAttribute as CFString, &children)
            for c in (children as? [AXUIElement]) ?? [] {
                var role: AnyObject?
                AXUIElementCopyAttributeValue(c, kAXRoleAttribute as CFString, &role)
                if (role as? String) == kAXMenuRole { collect(c, depth: 0) }
            }
        }
        lines.append("INFO  context menu items: \(titles)")
        await postKey(keyCode: UInt16(kVK_Escape), down: true, flags: [])
        await postKey(keyCode: UInt16(kVK_Escape), down: false, flags: [])
        _ = runScript("tell application \"Finder\" to close front window")
        try? FileManager.default.removeItem(at: dir)
    }

    private static func snapFrontFinderWindow(_ name: String) {
        guard let info = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]])?
            .first(where: { ($0[kCGWindowOwnerName as String] as? String) == "Finder" && ($0[kCGWindowLayer as String] as? Int) == 0 }),
              let id = info[kCGWindowNumber as String] as? CGWindowID,
              let image = CGWindowListCreateImage(.null, .optionIncludingWindow, id, [.boundsIgnoreFraming, .bestResolution])
        else { return }
        let dir = AppGroup.sharedDirectory.deletingLastPathComponent().appendingPathComponent("shots")
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name).png"))
    }

    private static func testFinderExtras() async {
        guard AXIsProcessTrusted() else { fail("Finder extras", "Accessibility required"); return }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AugmentExtras-\(UUID().uuidString)")
        let child = root.appendingPathComponent("Selected Folder")
        try? FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        let previousApp = NSWorkspace.shared.frontmostApplication
        let savedClipboard = NSPasteboard.general.pasteboardItems?.map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        } ?? []
        let service = FinderOpenShortcutService()
        service.start(mode: .system, backspace: true, blankDoubleClick: true, middleClick: true, pasteImage: true, f2: true)
        let windowID = runScript("""
        tell application "Finder"
            activate
            set w to make new Finder window to (POSIX file "\(root.path)" as alias)
            set current view of w to icon view
            select (POSIX file "\(child.path)" as alias)
            return id of w as text
        end tell
        """)
        defer {
            service.stop()
            if let windowID, Int(windowID) != nil { _ = runScript("tell application \"Finder\" to close Finder window id \(windowID)") }
            try? FileManager.default.removeItem(at: root)
            NSPasteboard.general.clearContents()
            let restored = savedClipboard.map { values -> NSPasteboardItem in
                let item = NSPasteboardItem(); for (type, data) in values { item.setData(data, forType: type) }; return item
            }
            NSPasteboard.general.writeObjects(restored)
            previousApp?.activate(options: [.activateIgnoringOtherApps])
        }
        guard let windowID, Int(windowID) != nil,
              let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else { fail("Finder fixture", "could not open window"); return }
        let pid = finder.processIdentifier
        func prepare(_ url: URL = root) async {
            _ = runScript("tell application \"Finder\"\nset target of Finder window id \(windowID) to (POSIX file \"\(url.path)\" as alias)\nset index of Finder window id \(windowID) to 1\nactivate\nend tell")
            finder.activate(options: [.activateIgnoringOtherApps])
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        func isAt(_ url: URL) -> Bool {
            let path = runScript("tell application \"Finder\" to get POSIX path of (target of front Finder window as alias)")
            return path.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path } == url.resolvingSymlinksInPath().path
        }
        await prepare(child)
        await press(keyCode: UInt16(kVK_Delete), flags: [])
        record("Backspace goes to parent", isAt(root), "")
        await prepare()
        _ = runScript("tell application \"Finder\" to select (POSIX file \"\(child.path)\" as alias)")
        try? await Task.sleep(nanoseconds: 500_000_000)
        await press(keyCode: UInt16(kVK_F2), flags: [])
        record("F2 enters rename in system mode", !FinderOpenShortcutService.canOpenSelection(pid: pid), "")
        await press(keyCode: UInt16(kVK_Escape), flags: [])
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 12, pixelsHigh: 10, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        for x in 0..<12 { for y in 0..<10 { bitmap.setColor(.systemPurple, atX: x, y: y) } }
        let png = bitmap.representation(using: .png, properties: [:])!
        NSPasteboard.general.clearContents(); NSPasteboard.general.setData(png, forType: .png)
        await press(keyCode: UInt16(kVK_ANSI_V), flags: .maskCommand)
        await press(keyCode: UInt16(kVK_ANSI_V), flags: .maskCommand)
        let pasted = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil))?.filter { $0.pathExtension == "png" } ?? []
        record("Command-V creates two PNG files without overwrite", pasted.count == 2 && pasted.allSatisfy { NSImage(contentsOf: $0) != nil && $0.lastPathComponent.hasPrefix(Localizer.string("finder.image_name")) }, "count=\(pasted.count) names=\(pasted.map(\.lastPathComponent))")

        let app = AXUIElementCreateApplication(pid)
        guard let window = AXElementCoercion.element(FinderOpenShortcutService.attribute(app, kAXFocusedWindowAttribute)) else { return }
        func findIcon(_ element: AXUIElement, depth: Int = 0) -> AXUIElement? {
            guard depth < 10 else { return nil }
            if FinderOpenShortcutService.attribute(element, kAXTitleAttribute) as? String == "Selected Folder",
               FinderOpenShortcutService.attribute(element, kAXRoleAttribute) as? String == kAXImageRole { return element }
            for child in ((FinderOpenShortcutService.attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []) {
                if let found = findIcon(child, depth: depth + 1) { return found }
            }
            return nil
        }
        if let icon = findIcon(window), let rect = frame(of: icon) {
            let point = CGPoint(x: rect.midX, y: rect.midY)
            for type in [CGEventType.otherMouseDown, .otherMouseUp] {
                let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .center)
                event?.flags = []
                event?.post(tap: .cghidEventTap)
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            let newWindow = AXElementCoercion.element(FinderOpenShortcutService.attribute(app, kAXFocusedWindowAttribute))
            record("Middle-click opens folder in a new tab", FinderOpenShortcutService.tabCount(in: newWindow) >= 2 && isAt(child), "tabs=\(FinderOpenShortcutService.tabCount(in: newWindow))")
            if FinderOpenShortcutService.tabCount(in: newWindow) >= 2 {
                await press(keyCode: UInt16(kVK_ANSI_W), flags: .maskCommand)
            }
        }
        await prepare(child)
        if let window = AXElementCoercion.element(FinderOpenShortcutService.attribute(app, kAXFocusedWindowAttribute)), let rect = frame(of: window) {
            let point = CGPoint(x: rect.maxX - 70, y: rect.maxY - 90)
            for click in 1...2 {
                for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                    let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
                    event?.flags = []
                    event?.setIntegerValueField(.mouseEventClickState, value: Int64(click))
                    event?.post(tap: .cghidEventTap)
                    try? await Task.sleep(nanoseconds: 60_000_000)
                }
            }
            try? await Task.sleep(nanoseconds: 700_000_000)
            record("Double-click blank space goes up", isAt(root), runScript("tell application \"Finder\" to get POSIX path of (target of front Finder window as alias)") ?? "nil")
        }

    }

    private static func testFinderOpenShortcut() async {
        guard AXIsProcessTrusted() else { fail("Finder Shift-Enter", "Accessibility required"); return }
        let previousApp = NSWorkspace.shared.frontmostApplication
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("AugmentOpenTest-\(UUID().uuidString)")
        let child = root.appendingPathComponent("Selected Folder")
        try? FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        let service = FinderOpenShortcutService()
        service.start(mode: .shiftEnterOpens)
        record("Finder Shift-Enter starts", service.isRunning, "")
        let windowID = runScript("""
        tell application "Finder"
            activate
            set testWindow to make new Finder window to (POSIX file "\(root.path)" as alias)
            return id of testWindow as text
        end tell
        """)
        guard let windowID, Int(windowID) != nil else {
            service.stop()
            try? FileManager.default.removeItem(at: root)
            fail("Finder Shift-Enter", "could not create test window")
            return
        }
        defer {
            service.stop()
            _ = runScript("tell application \"Finder\" to close Finder window id \(windowID)")
            try? FileManager.default.removeItem(at: root)
            previousApp?.activate(options: [.activateIgnoringOtherApps])
        }
        func prepare(view: String = "icon view") async {
            _ = runScript("""
            tell application "Finder"
                activate
                set target of Finder window id \(windowID) to (POSIX file "\(root.path)" as alias)
                set current view of Finder window id \(windowID) to \(view)
                select (POSIX file "\(child.path)" as alias)
            end tell
            """)
            try? await Task.sleep(nanoseconds: 600_000_000)

        }
        func currentFolder() -> String? {
            runScript("tell application \"Finder\" to get POSIX path of (target of Finder window id \(windowID) as alias)")
        }
        func isAt(_ folder: URL) -> Bool {
            currentFolder().map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
                == folder.resolvingSymlinksInPath().path
        }
        await prepare()
        await press(keyCode: UInt16(kVK_ANSI_O), flags: .maskCommand)
        record("Native Command-O baseline", isAt(child), "")
        for view in ["icon view", "list view", "column view", "flow view"] {
            await prepare(view: view)
            await press(keyCode: UInt16(kVK_Return), flags: .maskShift)
            record("Shift-Return opens folder in \(view)", isAt(child), currentFolder() ?? "nil")
        }
        await prepare()
        await press(keyCode: UInt16(kVK_ANSI_KeypadEnter), flags: .maskShift)
        record("Shift-keypad Enter opens folder", isAt(child), "")

        // Open a real document with its default application, then close only
        // the test document through Accessibility (no extra Automation grant).
        let document = root.appendingPathComponent("Augment Shortcut Test.txt")
        try? "Augment Finder shortcut test".write(to: document, atomically: true, encoding: .utf8)
        let handlerID = NSWorkspace.shared.urlForApplication(toOpen: document).flatMap { Bundle(url: $0)?.bundleIdentifier }
        await prepare()
        _ = runScript("tell application \"Finder\" to select (POSIX file \"\(document.path)\" as alias)")
        try? await Task.sleep(nanoseconds: 300_000_000)
        await press(keyCode: UInt16(kVK_Return), flags: .maskShift)
        var documentWindow: AXUIElement?
        for _ in 0..<20 {
            if let handlerID, let app = NSRunningApplication.runningApplications(withBundleIdentifier: handlerID).first {
                var windows: CFTypeRef?
                AXUIElementCopyAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXWindowsAttribute as CFString, &windows)
                for window in (windows as? [AXUIElement]) ?? [] {
                    var value: CFTypeRef?
                    AXUIElementCopyAttributeValue(window, kAXDocumentAttribute as CFString, &value)
                    if let value = value as? String, let url = URL(string: value),
                       url.resolvingSymlinksInPath().path == document.resolvingSymlinksInPath().path {
                        documentWindow = window
                    }
                }
            }
            if documentWindow != nil { break }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        record("Shift-Enter opens file in default application", documentWindow != nil, handlerID ?? "no handler")
        if let documentWindow {
            var button: CFTypeRef?
            AXUIElementCopyAttributeValue(documentWindow, kAXCloseButtonAttribute as CFString, &button)
            if let button = AXElementCoercion.element(button) { AXUIElementPerformAction(button, kAXPressAction as CFString) }
        }
        await prepare()
        await press(keyCode: UInt16(kVK_Return), flags: [])
        if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
            record("Return still enters rename", !FinderOpenShortcutService.canOpenSelection(pid: finder.processIdentifier)
                   && isAt(root), "")
            await press(keyCode: UInt16(kVK_Return), flags: .maskShift)
            record("Shift-Return in rename does not open selection", isAt(root), "")
        }
        await press(keyCode: UInt16(kVK_Escape), flags: [])
        await prepare()
        service.start(mode: .enterOpens)
        await press(keyCode: UInt16(kVK_Return), flags: [])
        record("Mode 3 Enter opens folder", isAt(child), "")
        await prepare()
        await press(keyCode: UInt16(kVK_Return), flags: .maskShift)
        if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
            record("Mode 3 Shift-Enter enters rename", !FinderOpenShortcutService.canOpenSelection(pid: finder.processIdentifier)
                   && isAt(root), "")
        }
        await press(keyCode: UInt16(kVK_Return), flags: [])
        record("Mode 3 Enter commits rename without opening", isAt(root), "")
        await press(keyCode: UInt16(kVK_Escape), flags: [])
        await prepare()
        await press(keyCode: UInt16(kVK_ANSI_G), flags: [.maskCommand, .maskShift])
        if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
            record("Go to Folder dialog is excluded", !FinderOpenShortcutService.canOpenSelection(pid: finder.processIdentifier), "")
        }
        await press(keyCode: UInt16(kVK_Escape), flags: [])
        service.start(mode: .system)
        record("System mode removes event tap", !service.isRunning, "")
        await press(keyCode: UInt16(kVK_Return), flags: .maskShift)
        record("Disabled shortcut does not open selection", isAt(root), "")
        await press(keyCode: UInt16(kVK_Escape), flags: [])
    }

    private static func testFileCutPaste() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AugmentFuncTest-\(UUID().uuidString)")
        let src = root.appendingPathComponent("src"), dst = root.appendingPathComponent("dst")
        try? FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: dst, withIntermediateDirectories: true)
        let file = src.appendingPathComponent("cut-me.txt")
        try? "augment".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: root) }

        let service = FileCutPasteService()
        service.start()
        _ = runScript("""
        tell application "Finder"
            activate
            open (POSIX file "\(src.path)" as alias)
            delay 0.5
            select (POSIX file "\(file.path)" as alias)
        end tell
        """)
        try? await Task.sleep(nanoseconds: 800_000_000)
        await press(keyCode: UInt16(kVK_ANSI_X), flags: .maskCommand)
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        let published = (AppGroup.copySuiteValue(forKey: AppGroupKey.fileCutPaths) as? [String]) ?? []
        record("Finder ⌘X shares the cut item for badging",
               published.contains { $0.hasSuffix("/src/cut-me.txt") }, "published=\(published)")
        snapFrontFinderWindow("filecut-badge")
        _ = runScript("""
        tell application "Finder"
            activate
            set target of front window to (POSIX file "\(dst.path)" as alias)
        end tell
        """)
        try? await Task.sleep(nanoseconds: 800_000_000)
        lines.append("INFO  before ⌘V front=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-")")
        await press(keyCode: UInt16(kVK_ANSI_V), flags: .maskCommand)
        try? await Task.sleep(nanoseconds: 2_000_000_000)

        let moved = FileManager.default.fileExists(atPath: dst.appendingPathComponent("cut-me.txt").path)
        let stillInSource = FileManager.default.fileExists(atPath: file.path)
        record("Finder ⌘X then ⌘V moves the file", moved && !stillInSource,
               "inDestination=\(moved) stillInSource=\(stillInSource)")

        await press(keyCode: UInt16(kVK_ANSI_Z), flags: .maskCommand)
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        let back = FileManager.default.fileExists(atPath: file.path)
        let goneFromDest = !FileManager.default.fileExists(atPath: dst.appendingPathComponent("cut-me.txt").path)
        record("⌘Z after paste moves the file back", back && goneFromDest, "inSource=\(back) goneFromDest=\(goneFromDest)")
        service.stop()
        _ = runScript("tell application \"Finder\" to close front window")
    }

    // MARK: - Quitting, cleaning, backup

    /// Uses a small app made for this, given as app=<path>.
    private static func testQuitting() async {
        guard AXIsProcessTrusted(), let path = CommandLine.arguments.first(where: { $0.hasPrefix("app=") })?.dropFirst(4) else {
            return fail("Quitting tests", "no Accessibility or no app")
        }
        func wait(_ seconds: Double, until done: () -> Bool) async -> Bool {
            for _ in 0..<Int(seconds * 10) {
                if done() { return true }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            return done()
        }
        func open(_ arguments: [String] = []) async -> NSRunningApplication? {
            let settings = NSWorkspace.OpenConfiguration()
            settings.arguments = arguments
            // The one before has to be gone, or it is just brought back.
            _ = await wait(5) { NSRunningApplication.runningApplications(withBundleIdentifier: "com.ipeksumer.augment-dummy").isEmpty }
            let app = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: String(path)), configuration: settings)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if app == nil { fail("Opening the test app", "") }
            return app
        }
        func window(_ app: NSRunningApplication) -> AXUIElement? { ArrangementWindows.windows(pid: app.processIdentifier).first }

        // The last window
        if let app = await open(), let id = app.bundleIdentifier {
            LastWindowService.shared.start([id])
            _ = await wait(3.5) { false }
            if let window = window(app) {
                AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
                _ = await wait(6) { app.isTerminated }
                record("A minimized window keeps the app open", !app.isTerminated)
                AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                _ = await wait(2.5) { false }
                var button: AnyObject?
                AXUIElementCopyAttributeValue(window, kAXCloseButtonAttribute as CFString, &button)
                if let button = AXElementCoercion.element(button) { AXUIElementPerformAction(button, kAXPressAction as CFString) }
                let quit = await wait(7) { app.isTerminated }
                record("Closing the last window quits the app", quit)
            } else { fail("Closing the last window quits the app", "no window") }
            LastWindowService.shared.stop()
            app.terminate()
        }

        // ⌘Q, only ever while the test app is in front
        if let app = await open() {
            func press(_ down: Bool) {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: 12, keyDown: down)
                event?.flags = .maskCommand
                event?.post(tap: .cgSessionEventTap)
            }
            QuitGuardService.shared.start()
            app.activate(options: [.activateIgnoringOtherApps])
            func isFront() -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier }
            if await wait(3, until: isFront) {
                press(true)
                try? await Task.sleep(nanoseconds: 120_000_000)
                press(false)
                let quit = await wait(1.5) { app.isTerminated }
                record("A short ⌘Q doesn't quit", !quit)
                if isFront() {
                    press(true)
                    let held = await wait(2) { app.isTerminated }
                    press(false)
                    record("Holding ⌘Q quits", held)
                } else { fail("Holding ⌘Q quits", "test app lost the front") }
            } else { fail("Holding ⌘Q quits", "test app not in front") }
            QuitGuardService.shared.stop()
            app.terminate()
        }

        // Frozen
        if let app = await open(["--freeze"]) {
            let service = FrozenAppService.shared
            service.start(every: 1)
            service.use(app)
            let found = await wait(12) { service.frozen.contains(app.processIdentifier) }
            record("A frozen app is noticed", found && service.frozen.count == 1)
            let recovered = await wait(14) { !service.frozen.contains(app.processIdentifier) }
            record("The notice goes away when it recovers", recovered && !app.isTerminated)
            service.stop()
            app.terminate()
        }

        // Cleaning mode with a key that does nothing (F13)
        final class Counter { var value = 0 }
        let counter = Counter()
        let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: 1 << CGEventType.keyDown.rawValue,
                                    callback: { _, _, event, info in
                                        if let info { Unmanaged<Counter>.fromOpaque(info).takeUnretainedValue().value += 1 }
                                        return Unmanaged.passUnretained(event)
                                    }, userInfo: Unmanaged.passUnretained(counter).toOpaque())
        if let tap, let source = CFMachPortCreateRunLoopSource(nil, tap, 0) {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            func key() async {
                for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 105, keyDown: down)?.post(tap: .cghidEventTap) }
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            await key()
            let before = counter.value
            let started = CleaningMode.shared.start(seconds: 3)
            await key()
            let during = counter.value
            let ended = await wait(5) { !CleaningMode.shared.isOn }
            await key()
            record("Cleaning mode locks the keyboard and ends by itself", before == 1 && started && during == 1 && ended && counter.value == 2, "\(before) \(during) \(counter.value)")
            CFMachPortInvalidate(tap)
        }
    }

    private static func testCleanup() async {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("AugmentSame-\(UUID().uuidString)")
        let one = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 7) })
        var other = one
        other[299_999] ^= 1 // same size and beginning
        for (name, data) in [("a.bin", one), ("b/copy.bin", one), ("other.bin", other), ("project/.git/x", one), ("project/c.bin", one), ("big1.bin", one + one), ("big2.bin", one + one), ("big3.bin", one + one)] {
            let url = folder.appendingPathComponent(name)
            try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url)
        }
        try? manager.linkItem(at: folder.appendingPathComponent("a.bin"), to: folder.appendingPathComponent("hardlink.bin"))
        let groups = DuplicateFiles.scan(folder, minimum: 100_000).map { Set($0.map { $0.url.lastPathComponent }) }
        record("Only true copies are grouped", groups.count == 2 && groups[0] == ["big1.bin", "big2.bin", "big3.bin"] && groups[1].contains("copy.bin") && groups[1].count == 2, "\(groups)")
        try? manager.removeItem(at: folder)

        let downloads = manager.temporaryDirectory.appendingPathComponent("AugmentOld-\(UUID().uuidString)")
        try? manager.createDirectory(at: downloads, withIntermediateDirectories: true)
        for name in ["setup.dmg", "new.pdf", "half.crdownload"] { try? one.write(to: downloads.appendingPathComponent(name)) }
        let now = OldDownloads.scan(downloads).map(\.url.lastPathComponent)
        let later = OldDownloads.scan(downloads, now: Date().addingTimeInterval(100 * 86_400)).map(\.url.lastPathComponent).sorted()
        record("Old downloads and installers are listed", now == ["setup.dmg"] && later == ["new.pdf", "setup.dmg"], "\(now) \(later)")
        try? manager.removeItem(at: downloads)

        var stored: [String: Any] = [AppGroupKey.dockScrollEnabled: true, AppGroupKey.hoverOpenDelay: 0.9, AppGroupKey.notchQuickNoteText: "private", AppGroupKey.clipboardIgnoredApps: ["a.b"]]
        let file = try? SettingsBackup.make(version: "1", read: { stored[$0] })
        let back = file.flatMap(SettingsBackup.read) ?? [:]
        record("Settings survive a backup, private ones stay out", back[AppGroupKey.dockScrollEnabled] as? Bool == true && back[AppGroupKey.hoverOpenDelay] as? Double == 0.9
            && back[AppGroupKey.clipboardIgnoredApps] as? [String] == ["a.b"] && !String(decoding: file ?? Data(), as: UTF8.self).contains("private")
            && back.count == PreferenceDefaults.registrationValues.count - SettingsBackup.excluded.count, "\(back.count)")
        stored = [:]
        let odd = try? PropertyListSerialization.data(fromPropertyList: ["app": "Augment", "settings": [AppGroupKey.dockScrollEnabled: "yes", AppGroupKey.hoverOpenDelay: true, "other": 1]] as [String: Any], format: .xml, options: 0)
        record("Wrong values in a backup are ignored", odd.flatMap(SettingsBackup.read)?.isEmpty == true && SettingsBackup.read(Data("no".utf8)) == nil)

        let start = Date()
        async let same = Task.detached { DuplicateFiles.scan(manager.homeDirectoryForCurrentUser).count }.value
        async let old = Task.detached { OldDownloads.scan(manager.urls(for: .downloadsDirectory, in: .userDomainMask)[0]).count }.value
        let items = await Task.detached { LoginItems.background() }.value
        record("What starts at login is listed", !items.isEmpty, "\(items.filter(\.isOwn).count) own, \(items.count) in all, \(items.filter { !$0.isOn }.count) off")
        let counts = await (same, old)
        lines.append("INFO  \(counts.0) groups of copies, \(counts.1) old downloads in \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
    }

    // MARK: - Trackpad and large files

    private static func testGestures() async {
        TrackpadTapService.shared.start()
        record("The trackpad can be read", TrackpadTapService.shared.padCount > 0, "\(TrackpadTapService.shared.padCount)")
        TrackpadTapService.shared.stop()

        // Swipes made up at Dictionary's title bar; the pointer stays put.
        let id = "com.apple.Dictionary"
        func running() -> NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: id).first }
        guard AXIsProcessTrusted(), running() == nil, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
            return fail("Swiping a title bar places the window", "Dictionary is open or no Accessibility")
        }
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        var window: AXUIElement?
        for _ in 0..<30 where window == nil {
            try? await Task.sleep(nanoseconds: 300_000_000)
            window = (running()?.processIdentifier).flatMap { ArrangementWindows.windows(pid: $0).first }
        }
        try? await Task.sleep(nanoseconds: 700_000_000)
        if let window, let before = ArrangementWindows.frame(window) {
            let snapping = WindowSnappingService(), service = TitleBarSwipeService.shared
            service.onSwipe = { snapping.snap($0, direction: $1) }
            service.start()
            let natural = UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true
            func swipe(_ dx: Int32, _ dy: Int32, below: CGFloat) async -> CGRect {
                let frame = ArrangementWindows.frame(window) ?? .zero, sign: Int32 = natural ? 1 : -1
                for phase in [Int64(1)] + Array(repeating: 2, count: 10) + [4] {
                    let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: phase == 4 ? 0 : dy * sign, wheel2: phase == 4 ? 0 : dx * sign, wheel3: 0)
                    event?.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
                    event?.location = CGPoint(x: frame.midX, y: frame.minY + below)
                    event?.post(tap: .cgSessionEventTap)
                    try? await Task.sleep(nanoseconds: 12_000_000)
                }
                try? await Task.sleep(nanoseconds: 900_000_000)
                return ArrangementWindows.frame(window) ?? .zero
            }
            let content = await swipe(-10, 0, below: 200)
            let left = await swipe(-10, 0, below: 8)
            let full = await swipe(0, -10, below: 8)
            let back = await swipe(0, 10, below: 8)
            service.stop()
            record("Scrolling inside a window doesn't move it", content == before, "\(content)")
            record("Swiping a title bar places the window", left.minX < full.midX && left.width < full.width && left.height > 400 && full.width > left.width * 1.4,
                   "before=\(before) left=\(left) full=\(full)")
            record("Swiping down puts it back", abs(back.width - before.width) < 4 && abs(back.minX - before.minX) < 4, "\(back)")
        } else {
            fail("Swiping a title bar places the window", "no window")
        }
        running()?.terminate()
    }

    private static func testLargeFiles() async {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("AugmentLarge-\(UUID().uuidString)")
        for (name, size) in [("a/big.bin", 900_000), ("mid.bin", 500_000), ("small.bin", 1_000), (".hidden/x.bin", 900_000),
                             ("Pics.photoslibrary/x.bin", 900_000), ("Pack.rtfd/x.bin", 700_000)] {
            let url = folder.appendingPathComponent(name)
            try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data((0..<size).map { UInt8(truncatingIfNeeded: $0) }).write(to: url)
        }
        let names = LargeFiles.scan(folder, minimum: 100_000).map(\.url.lastPathComponent)
        try? manager.removeItem(at: folder)
        record("Large files are listed by size, libraries left out", names == ["big.bin", "Pack.rtfd", "mid.bin"], "\(names)")

        let start = Date()
        let real = await Task.detached { LargeFiles.scan(manager.homeDirectoryForCurrentUser).count }.value
        lines.append("INFO  home folder: \(real) files in \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
    }

    // MARK: - Removing apps

    /// Removes a made-up app for real. Other apps are only looked at.
    private static func testAppRemoval() async {
        let manager = FileManager.default, home = manager.homeDirectoryForCurrentUser
        let installed = await Task.detached { AppRemovalService.installed() }.value
        record("Apps are listed", installed.count > 5 && !installed.contains { $0.bundleID == Bundle.main.bundleIdentifier || $0.url.path.hasPrefix("/System/") },
               "\(installed.count)")
        for name in CommandLine.arguments.compactMap({ $0.hasPrefix("look=") ? String($0.dropFirst(5)) : nil }) {
            guard let app = installed.first(where: { $0.name == name }) else { continue }
            for file in await Task.detached(operation: { AppRemovalService.leftovers(of: app) }).value {
                lines.append("INFO  \(name) \(file.confidence): \(file.url.path)")
            }
        }
        let id = "com.ipeksumer.augment-removal-test", name = "Augment Removal Test"
        let applications = home.appendingPathComponent("Applications"), hadFolder = manager.fileExists(atPath: applications.path)
        let bundle = applications.appendingPathComponent(name + ".app")
        let library = home.appendingPathComponent("Library")
        let files = ["Application Support/\(id)/data.txt", "Caches/\(id)/c", "Preferences/\(id).plist"].map { library.appendingPathComponent($0) }
        let canary = library.appendingPathComponent("Caches/\(id).canary/c")
        for file in files + [canary, bundle.appendingPathComponent("Contents/MacOS/run")] {
            try? manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? "x".write(to: file, atomically: true, encoding: .utf8)
        }
        NSDictionary(dictionary: ["CFBundleIdentifier": id, "CFBundleExecutable": "run", "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.0"])
            .write(to: bundle.appendingPathComponent("Contents/Info.plist"), atomically: true)
        guard let app = AppRemovalService.app(at: bundle) else { return fail("A removed app and its files go to the Trash", "not recognised") }
        let found = await Task.detached { AppRemovalService.leftovers(of: app) }.value
        record("Its files are found, a similar app's aren't", found.count == 3 && found.allSatisfy { $0.confidence == .certain }, "\(found.map(\.url.lastPathComponent))")
        let outcome = await AppRemovalService.remove(app, with: found.map(\.url))
        record("A removed app and its files go to the Trash", outcome == .removed(leftBehind: []) && !manager.fileExists(atPath: bundle.path)
               && !files.contains { manager.fileExists(atPath: $0.path) } && manager.fileExists(atPath: canary.path), "\(outcome)")
        try? manager.removeItem(at: canary.deletingLastPathComponent())
        if !hadFolder { try? manager.removeItem(at: applications) }
    }

    // MARK: - Arrangements, scrolling, accessories

    /// Uses Dictionary, which few people keep open; leaves an open one alone.
    private static func testArrangements() async {
        let bundleID = "com.apple.Dictionary"
        func running() -> NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first }
        guard AXIsProcessTrusted() else { return fail("Window arrangements", "no Accessibility permission") }
        guard running() == nil, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return fail("Window arrangements", "Dictionary is already open")
        }
        func window() async -> AXUIElement? {
            for _ in 0..<30 {
                if let pid = running()?.processIdentifier, let first = ArrangementWindows.windows(pid: pid).first { return first }
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            return nil
        }
        func quit() async {
            running()?.terminate()
            for _ in 0..<30 where running() != nil { try? await Task.sleep(nanoseconds: 200_000_000) }
        }
        func near(_ a: CGRect?, _ b: CGRect) -> Bool {
            guard let a else { return false }
            return abs(a.minX - b.minX) < 4 && abs(a.minY - b.minY) < 4 && abs(a.width - b.width) < 4 && abs(a.height - b.height) < 4
        }
        let preferences = SharedPreferences.shared, saved = preferences.windowArrangements
        let service = WindowArrangementService.shared
        let front = NSWorkspace.shared.frontmostApplication
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        guard let first = await window(), let pid = running()?.processIdentifier else {
            await quit()
            return fail("Window arrangements", "Dictionary showed no window")
        }
        try? await Task.sleep(nanoseconds: 800_000_000)
        let display = WindowArrangementService.displays()[0]
        func put(_ unit: CGRect) {
            _ = ArrangementWindows.place([SavedWindow(bundleID: bundleID, title: "", display: display.id, unit: unit)], pid: pid,
                                         displays: WindowArrangementService.displays())
        }
        put(CGRect(x: 0.5, y: 0.1, width: 0.45, height: 0.7))
        try? await Task.sleep(nanoseconds: 500_000_000)
        let wanted = ArrangementWindows.frame(first) ?? .zero
        let known = Set(service.arrangements.map(\.id))
        service.saveCurrent()
        for _ in 0..<40 where service.arrangements.count == known.count { try? await Task.sleep(nanoseconds: 100_000_000) }
        guard let made = service.arrangements.first(where: { !known.contains($0.id) }) else {
            await quit()
            return fail("Saving the current windows", "nothing was saved")
        }
        record("Saving the current windows", made.windows.contains { $0.bundleID == bundleID } && !made.bundleIDs.contains(Bundle.main.bundleIdentifier!),
               "windows=\(made.windows.count) apps=\(made.bundleIDs.count)")
        // Apply only Dictionary's part, so nobody else's windows move.
        let own = WindowArrangement(name: "Test", windows: made.windows.filter { $0.bundleID == bundleID }, displays: made.displays)
        service.setForTesting([own])
        put(CGRect(x: 0.02, y: 0.02, width: 0.3, height: 0.4))
        try? await Task.sleep(nanoseconds: 500_000_000)
        let movedAway = !near(ArrangementWindows.frame(first), wanted)
        service.apply(own.id)
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        record("An arrangement puts a moved window back", movedAway && near(ArrangementWindows.frame(first), wanted),
               "wanted=\(wanted) got=\(ArrangementWindows.frame(first) ?? .zero)")
        AXUIElementSetAttributeValue(first, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        service.apply(own.id)
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        var minimized: AnyObject?
        AXUIElementCopyAttributeValue(first, kAXMinimizedAttribute as CFString, &minimized)
        record("It brings back a minimized window", minimized as? Bool == false && near(ArrangementWindows.frame(first), wanted), "")
        put(CGRect(x: 0.02, y: 0.02, width: 0.3, height: 0.4))
        await quit()
        service.apply(own.id)
        let reopened = await window()
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        record("It opens a closed app in its place", near(reopened.flatMap(ArrangementWindows.frame), wanted),
               "got=\(reopened.flatMap(ArrangementWindows.frame) ?? .zero)")
        await quit()
        service.setForTesting([])
        preferences.windowArrangements = saved
        front?.activate(options: [.activateIgnoringOtherApps])
    }

    /// Sends marked wheel events through the real tap; a second tap behind it
    /// reads and swallows them, so no app ever scrolls.
    private static func testScrollDirection() async {
        final class Seen { var lines: [Int64] = [] }
        let seen = Seen(), marker: Int64 = 0x4155474D
        ScrollDirectionService.shared.start()
        guard let tap = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: 1 << CGEventType.scrollWheel.rawValue, callback: { _, _, event, info in
            guard event.getIntegerValueField(.eventSourceUserData) == 0x4155474D, let info else { return Unmanaged.passUnretained(event) }
            Unmanaged<Seen>.fromOpaque(info).takeUnretainedValue().lines.append(event.getIntegerValueField(.scrollWheelEventDeltaAxis1))
            return nil
        }, userInfo: Unmanaged.passUnretained(seen).toOpaque()) else { return fail("Mouse wheel is reversed", "no tap") }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        for phase in [Int64(0), 2] {
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 3, wheel2: 0, wheel3: 0) else { continue }
            event.setIntegerValueField(.eventSourceUserData, value: marker)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            event.post(tap: .cghidEventTap)
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        ScrollDirectionService.shared.stop()
        CGEvent.tapEnable(tap: tap, enable: false)
        CFMachPortInvalidate(tap)
        record("The wheel is reversed, the trackpad isn't", seen.lines == [-3, 3], "seen=\(seen.lines)")
    }

    private static func testAccessories() {
        let devices = AccessoryBattery.parse(AccessoryBatteryService.sources())
        lines.append("INFO  accessories: " + devices.map { "\($0.category) \($0.level)%" }.joined(separator: ", "))
        let host = NSHostingView(rootView: ColorCopiedView(color: Color(red: 0.2, green: 0.4, blue: 0.8), code: ColorCode.hex.example))
        record("The colour notice has a size", host.fittingSize.width > 100, "\(host.fittingSize)")
    }

    // MARK: - Clipboard history

    private static func testScreenshotFeedback() async {
        let service = NotchService()
        let originalShelf = SharedPreferences.shared.notchShelfURLs
        let originalPointer = ScreenGeometry.convertToCG(NSEvent.mouseLocation)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Augment-arrival-\(UUID().uuidString).txt")
        try? "Screenshot arrival test".write(to: file, atomically: true, encoding: .utf8)
        if let screen = NSScreen.main {
            moveCursor(to: ScreenGeometry.convertToCG(CGPoint(x: screen.frame.maxX - 40, y: screen.frame.midY)))
        }
        service.start(preferences: SharedPreferences.shared)
        let model = service.viewModelForTesting
        defer {
            service.stop()
            SharedPreferences.shared.notchShelfURLs = originalShelf
            try? FileManager.default.removeItem(at: file)
            moveCursor(to: originalPointer)
        }
        try? await Task.sleep(nanoseconds: 500_000_000)
        service.addToShelf(file)
        service.showScreenshotArrival()
        try? await Task.sleep(nanoseconds: 350_000_000)
        record("Screenshot arrival stays collapsed", !model.isExpanded && model.screenshotArrival != nil, "")
        record("Screenshot feedback remains click-through", service.passesClicksThroughForTesting, "")
        record("Screenshot joins shelf", model.shelfItems.contains { $0.url == file }, "")
        if let panel = NSApp.windows.first(where: { $0 is NSPanel && $0.frame.width == NotchContentView.windowWidth }),
           let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(panel.windowNumber), [.boundsIgnoreFraming, .bestResolution]) {
            let dir = AppGroup.sharedDirectory.deletingLastPathComponent().appendingPathComponent("shots")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("screenshot-arrival.png"))
        }
        let first = model.screenshotArrival
        service.showScreenshotArrival()
        record("Consecutive screenshot restarts feedback", model.screenshotArrival != first && !model.isExpanded, "")
        try? await Task.sleep(nanoseconds: 1_800_000_000)
        record("Screenshot feedback disappears automatically", model.screenshotArrival == nil && !model.isExpanded, "")
        model.isExpanded = true
        model.lowerTab = .note
        service.addToShelf(file)
        service.showScreenshotArrival()
        record("Screenshot preserves an open notch tab", model.isExpanded && model.lowerTab == .note, "")
    }

    private static func testClipboardImages() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AugmentImages-\(UUID().uuidString)")
        let key = "augment.test.clipboard.\(UUID().uuidString)"
        let board = NSPasteboard.withUniqueName()
        let history = ClipboardHistoryService(pasteboard: board, imageDirectory: root, storageKey: key)
        defer {
            history.stop()
            AppGroup.setSuiteValue(nil, forKey: key)
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: root)
        }
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        for x in 0..<8 { for y in 0..<8 { bitmap.setColor(.systemBlue, atX: x, y: y) } }
        let png = bitmap.representation(using: .png, properties: [:])!
        board.clearContents()
        board.setData(png, forType: .png)
        history.pollPasteboard()
        for _ in 0..<20 where history.items.isEmpty { try? await Task.sleep(nanoseconds: 100_000_000) }
        record("Clipboard captures image with thumbnail", history.items.first.map { $0.kind == .image && history.thumbnail(for: $0) != nil } == true, "")
        guard let item = history.items.first else { return }
        let imageURL = history.imageURL(for: item)!
        record("Clipboard restores image data", history.copyToPasteboard(item) && board.data(forType: .png) != nil && board.data(forType: .tiff) != nil, "")
        let reloaded = ClipboardHistoryService(pasteboard: board, imageDirectory: root, storageKey: key)
        record("Clipboard images survive reload", reloaded.items.first?.value == item.value, "")
        history.togglePin(item); history.clear()
        record("Pinned image survives clear", history.items.count == 1 && FileManager.default.fileExists(atPath: imageURL.path), "")
        history.togglePin(history.items[0]); history.clear()
        record("Clearing removes image file", history.items.isEmpty && !FileManager.default.fileExists(atPath: imageURL.path), "")

        let shotDir = root.appendingPathComponent("Screenshots")
        try? FileManager.default.createDirectory(at: shotDir, withIntermediateDirectories: true)
        let watcher = ScreenshotShelfWatcher.shared
        watcher.onScreenshot = { history.captureScreenshot($0) }
        watcher.start(folder: shotDir)
        defer { watcher.stop(); watcher.onScreenshot = nil }
        let shot = shotDir.appendingPathComponent("Test Screenshot.png")
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        task.arguments = ["-x", "-R", "0,0,40,40", shot.path]
        try? task.run(); task.waitUntilExit()
        for _ in 0..<30 where history.items.isEmpty { try? await Task.sleep(nanoseconds: 200_000_000) }
        record("Screenshot file appears in clipboard as an image", history.items.first?.kind == .image && history.items.first?.sourceName == shot.lastPathComponent, "")
        try? FileManager.default.removeItem(at: shot)
        record("Screenshot history survives deleting original", history.items.first.map { history.copyToPasteboard($0) } == true, "")
    }

    private static func testClipboardHistory() async {
        let pasteboard = NSPasteboard.general
        let saved = pasteboard.string(forType: .string)
        let marker = "augment-functest-\(UUID().uuidString.prefix(8))"
        let service = ClipboardHistoryService.shared
        service.start()
        pasteboard.clearContents()
        pasteboard.setString(marker, forType: .string)
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let captured = service.items.first?.value == marker
        if let item = service.items.first(where: { $0.value == marker }) { service.remove(item) }
        service.stop()
        pasteboard.clearContents()
        if let saved { pasteboard.setString(saved, forType: .string) }
        record("Clipboard history captures a copy", captured, "")
    }

    // MARK: - Dock hover

    private static func testDockHover() async {
        guard let (bundleID, point) = dockIconCenter(preferring: "com.apple.finder") else {
            fail("Dock hover", "could not locate a Dock icon via Accessibility")
            return
        }
        let original = NSEvent.mouseLocation
        let dock = DockInteractionService()
        var hovered: String?
        dock.onEvent = { event in
            if case .hoverChanged(let id) = event, let id { hovered = id }
        }
        let result = dock.start()
        CGWarpMouseCursorPosition(CGPoint(x: point.x - 3, y: point.y - 3))
        try? await Task.sleep(nanoseconds: 200_000_000)
        postMouseMove(to: point)
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        dock.stop()
        let cgOriginal = ScreenGeometry.convertToCG(original)
        CGWarpMouseCursorPosition(cgOriginal)

        record("Dock hover over \(bundleID) is detected", hovered == bundleID,
               "start=\(result) detected=\(hovered ?? "nothing")")
        let snapshots = WindowDiscoveryService().windowsWithThumbnails(
            forBundleIdentifier: bundleID, includeMinimizedWindows: true)
        record("Dock preview finds \(bundleID) windows with images",
               !snapshots.isEmpty && snapshots.allSatisfy { $0.thumbnail != nil },
               "windows=\(snapshots.count) withImage=\(snapshots.filter { $0.thumbnail != nil }.count)")
    }

    // MARK: - Dock preview for a minimized app

    /// Launches Calculator, minimizes its window, and checks the Dock preview
    /// still lists that window with an image. Quits Calculator afterwards.
    private static func testDockPreviewMinimized() async {
        let bundleID = "com.apple.calculator"
        let wasRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        _ = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Calculator.app"), configuration: config)
        try? await Task.sleep(nanoseconds: 1_800_000_000)
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
            fail("Dock preview (minimized)", "Calculator did not launch"); return
        }
        let discovery = WindowDiscoveryService()
        let before = discovery.windowsWithThumbnails(forBundleIdentifier: bundleID, includeMinimizedWindows: true)
        lines.append("INFO  calculator before minimize: windows=\(before.count) withImage=\(before.filter { $0.thumbnail != nil }.count)")

        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var windowsValue: AnyObject?
        AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsValue)
        let axWindows = (windowsValue as? [AXUIElement]) ?? []
        for w in axWindows { AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanTrue) }
        try? await Task.sleep(nanoseconds: 1_500_000_000)

        for w in axWindows {
            var sub: AnyObject?, minV: AnyObject?, num: AnyObject?, title: AnyObject?
            AXUIElementCopyAttributeValue(w, kAXSubroleAttribute as CFString, &sub)
            AXUIElementCopyAttributeValue(w, kAXMinimizedAttribute as CFString, &minV)
            let numStatus = AXUIElementCopyAttributeValue(w, "AXWindowNumber" as CFString, &num)
            AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &title)
            lines.append("INFO  ax window: subrole=\(sub as? String ?? "nil") minimized=\(minV as? Bool ?? false) number=\(num.map { "\($0)" } ?? "nil")(status \(numStatus.rawValue)) title=\(title as? String ?? "nil") frame=\(describe(frame(of: w)))")
        }
        if let info = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] {
            for e in info where (e[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier {
                lines.append("INFO  cg window: id=\(e[kCGWindowNumber as String] ?? "-") layer=\(e[kCGWindowLayer as String] ?? "-") onscreen=\(e[kCGWindowIsOnscreen as String] ?? "-") bounds=\(e[kCGWindowBounds as String] ?? "-") name=\(e[kCGWindowName as String] ?? "-")")
            }
        }
        let after = discovery.windowsWithThumbnails(forBundleIdentifier: bundleID, includeMinimizedWindows: true)
        let fresh = WindowDiscoveryService().windowsWithThumbnails(forBundleIdentifier: bundleID, includeMinimizedWindows: true)
        record("Dock preview lists a minimized window", !after.isEmpty,
               "axWindows=\(axWindows.count) windows=\(after.count) titles=\(after.map { $0.window.title ?? "-" })")
        record("Minimized window has an image (same session)", after.contains { $0.thumbnail != nil },
               "withImage=\(after.filter { $0.thumbnail != nil }.count)")
        // Windows minimized before Augment started have no earlier capture to
        // fall back on; the image must come from the window server.
        record("Never-seen minimized window has an image", !fresh.isEmpty && fresh.allSatisfy { $0.window.isMinimized && $0.thumbnail != nil },
               "windows=\(fresh.count) withImage=\(fresh.filter { $0.thumbnail != nil }.count) minimizedFlag=\(fresh.map(\.window.isMinimized))")

        await capturePreviewPanel(snapshots: after, app: app, name: "dock-min")
        await capturePreviewPanel(snapshots: fresh, app: app, name: "dock-min-fresh")

        if !wasRunning { app.terminate() } else {
            for w in axWindows { AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
        }
        try? await Task.sleep(nanoseconds: 500_000_000)
    }

    private static func capturePreviewPanel(snapshots: [WindowSnapshot], app: NSRunningApplication, name: String) async {
        let panel = DockPreviewPanelController()
        panel.show(snapshots: snapshots, bundleID: app.bundleIdentifier ?? "", displayName: app.localizedName ?? "", appIcon: app.icon)
        try? await Task.sleep(nanoseconds: 350_000_000)
        lines.append("INFO  \(name): visible panels=\(NSApp.windows.filter { $0 is NSPanel && $0.isVisible }.count)")
        let dir = AppGroup.sharedDirectory.deletingLastPathComponent().appendingPathComponent("shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let window = NSApp.windows.first(where: { $0 is NSPanel && $0.isVisible }),
           let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution]) {
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: dir.appendingPathComponent("\(name).png"))
            lines.append("INFO  captured \(name) \(image.width)x\(image.height)")
        }
        panel.hideImmediately()
        try? await Task.sleep(nanoseconds: 300_000_000)
    }

    // MARK: - Media play/pause

    private static func testMediaPlayPause() async {
        let manager = MediaManager.shared
        manager.start()
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        guard let source = manager.availableSources.first(where: \.isPlaying) else {
            record("Media play/pause", false, "nothing is playing — start YouTube or Music to test")
            manager.stop()
            return
        }
        MediaManager.sendCommand("playpause", bundleID: source.appBundleID, fallbackAppName: source.appName)
        try? await Task.sleep(nanoseconds: 3_500_000_000)
        let paused = manager.availableSources.first { $0.appBundleID == source.appBundleID }?.isPlaying == false
        MediaManager.sendCommand("playpause", bundleID: source.appBundleID, fallbackAppName: source.appName)
        try? await Task.sleep(nanoseconds: 3_500_000_000)
        let resumed = manager.availableSources.first { $0.appBundleID == source.appBundleID }?.isPlaying == true
        manager.stop()
        record("Media pause on \(source.appName)", paused, "")
        record("Media resume on \(source.appName)", resumed, "")
    }

    // MARK: - Caffeinate / menu bar

    private static func testCaffeinate() {
        let service = CaffeinateService.shared
        service.activate()
        let active = service.isActive
        service.deactivate()
        record("Keep-awake assertion toggles", active && !service.isActive, "")
    }


    // MARK: - Helpers

    private static func openFinderWindow() async -> AXUIElement? {
        _ = runScript("""
        tell application "Finder"
            activate
            if (count of windows) is 0 then make new Finder window
        end tell
        """)
        try? await Task.sleep(nanoseconds: 800_000_000)
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
        else { return nil }
        let app = AXUIElementCreateApplication(finder.processIdentifier)
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success
        else { return nil }
        return AXElementCoercion.element(value)
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        var pos: AnyObject?, size: AnyObject?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &pos) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &size) == .success,
              let p = AXElementCoercion.point(from: pos), let s = AXElementCoercion.size(from: size)
        else { return nil }
        return CGRect(origin: p, size: s)
    }

    private static func setFrame(of window: AXUIElement, to rect: CGRect) {
        var origin = rect.origin, size = rect.size
        if let v = AXValueCreate(.cgPoint, &origin) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, v) }
        if let v = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, v) }
    }

    private static func describe(_ r: CGRect?) -> String {
        guard let r else { return "nil" }
        return "(\(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))×\(Int(r.height)))"
    }

    private static func press(keyCode: UInt16, flags: CGEventFlags) async {
        await postKey(keyCode: keyCode, down: true, flags: flags)
        await postKey(keyCode: keyCode, down: false, flags: flags)
        try? await Task.sleep(nanoseconds: 700_000_000)
    }

    private static func postKey(keyCode: UInt16, down: Bool, flags: CGEventFlags) async {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: down)
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
        try? await Task.sleep(nanoseconds: 80_000_000)
    }

    private static func postFlagsChanged(flags: CGEventFlags) async {
        let event = CGEvent(source: nil)
        event?.type = .flagsChanged
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
        try? await Task.sleep(nanoseconds: 700_000_000)
    }

    private static func postMouseMove(to point: CGPoint) {
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }

    private static func visiblePanelCount() -> Int {
        NSApp.windows.filter { $0.isVisible && $0 is NSPanel }.count
    }

    private static func dockIconCenter(preferring bundleID: String) -> (String, CGPoint)? {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else { return nil }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        var children: AnyObject?
        guard AXUIElementCopyAttributeValue(app, kAXChildrenAttribute as CFString, &children) == .success,
              let lists = children as? [AXUIElement], let list = lists.first else { return nil }
        var items: AnyObject?
        guard AXUIElementCopyAttributeValue(list, kAXChildrenAttribute as CFString, &items) == .success,
              let icons = items as? [AXUIElement] else { return nil }
        for icon in icons {
            var urlValue: AnyObject?
            AXUIElementCopyAttributeValue(icon, kAXURLAttribute as CFString, &urlValue)
            guard let url = urlValue as? URL, Bundle(url: url)?.bundleIdentifier == bundleID,
                  let f = frame(of: icon) else { continue }
            return (bundleID, CGPoint(x: f.midX, y: f.midY))
        }
        return nil
    }

    @discardableResult
    private static func runScript(_ source: String) -> String? {
        var error: NSDictionary?
        return NSAppleScript(source: source)?.executeAndReturnError(&error).stringValue
    }

    private static func record(_ name: String, _ ok: Bool, _ detail: String = "") {
        lines.append("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
    }

    private static func fail(_ name: String, _ detail: String) { record(name, false, detail) }

    private static func finish() {
        let text = lines.joined(separator: "\n") + "\n"
        print(text)
        let url = AppGroup.sharedDirectory.deletingLastPathComponent().appendingPathComponent("functest.log")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
        fflush(stdout)
        exit(0)
    }
}

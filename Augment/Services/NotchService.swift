import AppKit
import Combine
import Foundation
import IOKit.ps
import Quartz
import SwiftUI
@preconcurrency import UserNotifications

// MARK: - Notch detection helpers

extension NSScreen {
    var hasNotch: Bool {
        if #available(macOS 12.0, *) {
            return safeAreaInsets.top > 0
        }
        return false
    }

    var notchRect: CGRect {
        let screenFrame = frame
        let topInset: CGFloat
        if #available(macOS 12.0, *) {
            topInset = safeAreaInsets.top > 0 ? safeAreaInsets.top : 24
        } else {
            topInset = 24
        }

        if #available(macOS 12.0, *),
           let leftArea = auxiliaryTopLeftArea,
           let rightArea = auxiliaryTopRightArea {
            let notchMinX = screenFrame.minX + leftArea.width
            let notchMaxX = screenFrame.maxX - rightArea.width
            return CGRect(
                x: notchMinX,
                y: screenFrame.maxY - topInset,
                width: notchMaxX - notchMinX,
                height: topInset
            )
        }

        let estimatedWidth: CGFloat = 188
        return CGRect(
            x: screenFrame.midX - estimatedWidth / 2,
            y: screenFrame.maxY - topInset,
            width: estimatedWidth,
            height: topInset
        )
    }
}

// MARK: - Battery Helper

extension BatteryInfo {
    static func current() -> BatteryInfo? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [Any],
              let first = sources.first,
              let desc = IOPSGetPowerSourceDescription(snapshot, first as CFTypeRef)?
                .takeUnretainedValue() as? [String: Any]
        else { return nil }

        let level = desc[kIOPSCurrentCapacityKey] as? Int ?? 0
        let isCharging = (desc[kIOPSIsChargingKey] as? Bool) ?? false
        let source = desc[kIOPSPowerSourceStateKey] as? String ?? ""
        let isPluggedIn = source == kIOPSACPowerValue
        return BatteryInfo(level: level, isCharging: isCharging, isPluggedIn: isPluggedIn)
    }
}

// MARK: - View Model

@MainActor
final class NotchViewModel: ObservableObject {
    @Published var isExpanded = false
    @Published var screenshotArrival: UUID?
    @Published var powerBadge: PowerBadge?
    @Published var mediaInfo: MediaInfo?
    @Published var availableSources: [MediaInfo] = []
    @Published var activeSourceIndex: Int = 0
    @Published var mediaCommandInFlight = false
    @Published var battery: BatteryInfo?
    @Published var shelfItems: [ShelfItem] = []
    @Published var currentDate = Date()
    
    @Published var showMusic = true
    @Published var showBattery = true
    @Published var showShelf = true
    @Published var clipboardHistoryEnabled = false
    @Published var showCaffeinate = false
    @Published var showProductivity = false
    @Published var showMirror = false
    /// Where some controls sit inside the notch window (top-left origin),
    /// so the functional tests can click them.
    var layoutFrames: [String: CGRect] = [:]
    /// Size of the open notch, so the empty part of its window stays inert.
    var openSize: CGSize = .zero
    var isDropTargeted = false
    var pointerChanged: (() -> Void)?
    /// Which card the lower half of the open notch shows.
    @Published var lowerTab: NotchLowerTab = .files
    /// The next meeting (within the hour) shown under the header.
    @Published var nextMeeting: UpcomingEvent?
    @Published var meetingIsAlert = false
    @Published var quickNoteText: String = "" {
        didSet {
            guard quickNoteText != oldValue else { return }
            SharedPreferences.shared.notchQuickNoteText = quickNoteText
        }
    }
    @Published var pomodoroRemaining: Int = 25 * 60
    @Published var pomodoroRunning = false
    /// Session length in minutes (Settings › Notch, or right-click the timer).
    @Published var pomodoroMinutes: Int = 25 {
        didSet {
            guard pomodoroMinutes != oldValue else { return }
            // A fresh (not started / not paused midway) timer follows the new length.
            if !pomodoroRunning && pomodoroRemaining == oldValue * 60 {
                pomodoroRemaining = pomodoroDuration
            }
        }
    }
    var pomodoroDuration: Int { max(1, pomodoroMinutes) * 60 }
    private var pomodoroTimer: Timer?
    @Published var mediaControlsEnabled = true
    @Published var showAppIcon = true
    @Published var showAlbumArt = true
    @Published var calendarEnabled = true
    @Published var calendarStyle = "compact"
    @Published var batteryStyle = "gauge"
    @Published var hoverDelay: Double = 0.2

    init() {
        let storedPaths = SharedPreferences.shared.notchShelfURLs
        self.shelfItems = storedPaths.compactMap { path in
            let url = URL(fileURLWithPath: path)
            return ShelfItem(url: url)
        }
        self.quickNoteText = SharedPreferences.shared.notchQuickNoteText
        self.pomodoroMinutes = Int(SharedPreferences.shared.notchPomodoroMinutes)
        self.pomodoroRemaining = pomodoroDuration
    }

    deinit {
        pomodoroTimer?.invalidate()
    }

    // MARK: - Pomodoro

    func togglePomodoro() {
        pomodoroRunning ? pausePomodoro() : startPomodoro()
    }

    func startPomodoro() {
        guard !pomodoroRunning else { return }
        pomodoroRunning = true
        pomodoroTimer?.invalidate()
        pomodoroTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickPomodoro() }
        }
    }

    func pausePomodoro() {
        pomodoroRunning = false
        pomodoroTimer?.invalidate()
        pomodoroTimer = nil
    }

    func resetPomodoro() {
        pausePomodoro()
        pomodoroRemaining = pomodoroDuration
    }

    private func tickPomodoro() {
        guard pomodoroRemaining > 0 else {
            pausePomodoro()
            notifyPomodoroDone()
            pomodoroRemaining = pomodoroDuration
            return
        }
        pomodoroRemaining -= 1
    }

    private func notifyPomodoroDone() {
        NSSound(named: "Glass")?.play()
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Augment"
            content.body = Localizer.string("notch.pomodoro_done")
            center.add(UNNotificationRequest(identifier: "augment.pomodoro", content: content, trigger: nil))
        }
    }

    func addShelfItem(url: URL) {
        if !shelfItems.contains(where: { $0.url == url }) {
            shelfItems.append(ShelfItem(url: url))
            saveShelfItems()
        }
    }
    
    func clearShelf() {
        shelfItems.removeAll()
        saveShelfItems()
    }

    func removeShelfItem(_ item: ShelfItem) {
        shelfItems.removeAll { $0.id == item.id }
        saveShelfItems()
    }

    private func saveShelfItems() {
        let paths = shelfItems.map { $0.url.path }
        SharedPreferences.shared.notchShelfURLs = paths
    }

    func copyToClipboard(_ item: ShelfItem) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item.url as NSURL])
    }

    func mediaCommand(_ cmd: String) {
        guard !mediaCommandInFlight else { return }
        MediaManager.sendCommand(cmd, bundleID: mediaInfo?.appBundleID, fallbackAppName: mediaInfo?.appName)
    }

    func seekToTime(_ time: Double) {
        guard !mediaCommandInFlight else { return }
        MediaManager.seekToTime(time, bundleID: mediaInfo?.appBundleID, fallbackAppName: mediaInfo?.appName)
    }

    func cycleMediaSource(forward: Bool) {
        MediaManager.shared.cycleSource(forward: forward)
    }

    func selectMediaSource(index: Int) {
        MediaManager.shared.selectSource(at: index)
    }
}

enum NotchLowerTab: Hashable {
    case files, clipboard, note, mirror
}

// MARK: - Motion

/// One spring for everything that moves together; a plain fade when the user
/// asked macOS to reduce motion.
enum NotchMotion {
    private static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var open: Animation { reduced ? .easeOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 0.84) }
    static var close: Animation { reduced ? .easeOut(duration: 0.12) : .spring(response: 0.3, dampingFraction: 1) }
}

// MARK: - Notch Service

@MainActor
final class NotchService {
    private var overlayWindow: NSPanel?
    private let viewModel = NotchViewModel()
    private var timers: [Timer] = []
    private var displayObserver: Any?
    private var refreshMediaObserver: Any?
    private var cancellables = Set<AnyCancellable>()
    private var mouseMonitors: [Any] = []
    /// Where the closed notch reacts to the cursor (AppKit coordinates).
    private var hotRect: CGRect = .zero
    private var hoverOpenTask: Task<Void, Never>?

    private(set) var isRunning = false

    func start(preferences: SharedPreferences) {
        guard !isRunning else { return }
        isRunning = true

        preferences.$notchMusicWidget.receive(on: DispatchQueue.main)
            .assign(to: \.showMusic, on: viewModel).store(in: &cancellables)
        preferences.$notchBatteryWidget.receive(on: DispatchQueue.main)
            .assign(to: \.showBattery, on: viewModel).store(in: &cancellables)
        preferences.$notchShelfWidget.receive(on: DispatchQueue.main)
            .assign(to: \.showShelf, on: viewModel).store(in: &cancellables)
        preferences.$notchCaffeinateWidget.receive(on: DispatchQueue.main)
            .assign(to: \.showCaffeinate, on: viewModel).store(in: &cancellables)
        preferences.$notchProductivityWidget.receive(on: DispatchQueue.main)
            .assign(to: \.showProductivity, on: viewModel).store(in: &cancellables)
        preferences.$clipboardHistoryEnabled.receive(on: DispatchQueue.main)
            .assign(to: \.clipboardHistoryEnabled, on: viewModel).store(in: &cancellables)
        preferences.$notchMediaControlsEnabled.receive(on: DispatchQueue.main)
            .assign(to: \.mediaControlsEnabled, on: viewModel).store(in: &cancellables)
        preferences.$notchShowAppIcon.receive(on: DispatchQueue.main)
            .assign(to: \.showAppIcon, on: viewModel).store(in: &cancellables)
        preferences.$notchShowAlbumArt.receive(on: DispatchQueue.main)
            .assign(to: \.showAlbumArt, on: viewModel).store(in: &cancellables)
        preferences.$notchCalendarEnabled.receive(on: DispatchQueue.main)
            .assign(to: \.calendarEnabled, on: viewModel).store(in: &cancellables)
        preferences.$notchCalendarStyle.receive(on: DispatchQueue.main)
            .assign(to: \.calendarStyle, on: viewModel).store(in: &cancellables)
        preferences.$notchBatteryStyle.receive(on: DispatchQueue.main)
            .assign(to: \.batteryStyle, on: viewModel).store(in: &cancellables)
        preferences.$notchMirrorEnabled.receive(on: DispatchQueue.main)
            .assign(to: \.showMirror, on: viewModel).store(in: &cancellables)
        preferences.$notchPomodoroMinutes.receive(on: DispatchQueue.main)
            .map { Int($0) }
            .assign(to: \.pomodoroMinutes, on: viewModel).store(in: &cancellables)
        preferences.$notchHoverDelay.receive(on: DispatchQueue.main)
            .assign(to: \.hoverDelay, on: viewModel).store(in: &cancellables)

        // Observe MediaManager updates
        MediaManager.shared.$currentMedia
            .receive(on: DispatchQueue.main)
            .sink { [weak self] info in
                guard self?.demoMode != true else { return }
                self?.viewModel.mediaInfo = info
            }
            .store(in: &cancellables)

        MediaManager.shared.$availableSources
            .receive(on: DispatchQueue.main)
            .sink { [weak self] sources in
                guard self?.demoMode != true else { return }
                self?.viewModel.availableSources = sources
            }
            .store(in: &cancellables)

        MediaManager.shared.$activeSourceIndex
            .receive(on: DispatchQueue.main)
            .sink { [weak self] index in
                self?.viewModel.activeSourceIndex = index
            }
            .store(in: &cancellables)

        // Meetings: show the next one within the hour; open the notch as a
        // heads-up shortly before it starts.
        MeetingsService.shared.$events
            .combineLatest(MeetingsService.shared.$alert, preferences.$meetingsEnabled)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] events, alert, enabled in
                guard let self else { return }
                let upcoming = events.first { $0.isInProgress || $0.minutesUntilStart <= 60 }
                guard !self.demoMode else { return }
                self.viewModel.nextMeeting = enabled ? (alert ?? upcoming) : nil
                self.viewModel.meetingIsAlert = enabled && alert != nil
                if enabled, alert != nil { self.peek(seconds: 8) }
            }
            .store(in: &cancellables)

        MediaManager.shared.$isCommandInFlight
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.viewModel.mediaCommandInFlight = $0 }
            .store(in: &cancellables)

        setupOverlay()
        startMonitors()
        // Create Quick Look's panel ahead of time so the first preview
        // from the shelf opens instantly.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { _ = QLPreviewPanel.shared() }
        startClickThroughTracking()

        displayObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.repositionOverlay()
            }
        }
        
        refreshMediaObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("RefreshMedia"),
            object: nil,
            queue: .main
        ) { _ in
            MediaManager.shared.fire()
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        screenshotArrivalTask?.cancel()
        screenshotArrivalTask = nil
        viewModel.screenshotArrival = nil
        powerBadgeTask?.cancel()
        viewModel.powerBadge = nil
        if let powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .commonModes) }
        powerSource = nil
        overlayWindow?.orderOut(nil)
        overlayWindow = nil
        mouseMonitors.forEach { NSEvent.removeMonitor($0) }
        mouseMonitors.removeAll()
        MediaManager.shared.stop()
        timers.forEach { $0.invalidate() }
        timers.removeAll()
        if let obs = displayObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = refreshMediaObserver { NotificationCenter.default.removeObserver(obs) }
        displayObserver = nil
        refreshMediaObserver = nil
        cancellables.removeAll()
    }

    private func setupOverlay() {
        let screen = NSScreen.screens.first(where: { $0.hasNotch }) ?? NSScreen.main ?? NSScreen.screens.first!
        let notchRect = screen.notchRect

        // Wider than the open notch so its shadow fades out instead of being
        // cut off in a straight line at the window's edge.
        let windowWidth: CGFloat = NotchContentView.windowWidth
        // Tall enough for every widget open at once; transparent areas pass
        // clicks through to whatever is underneath.
        let windowHeight: CGFloat = 580
        let windowFrame = CGRect(
            x: screen.frame.minX + (screen.frame.width - windowWidth) / 2,
            y: screen.frame.maxY - windowHeight,
            width: windowWidth,
            height: windowHeight
        )

        let panel = NotchPanel(
            contentRect: windowFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = NSWindow.Level(Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        // The panel is much larger than the closed notch. It only takes the
        // mouse while the cursor is on the notch or the notch is open —
        // otherwise this invisible 420×580 window swallowed every click at
        // the top-center of the screen (Finder items there couldn't be
        // selected). See `updateClickThrough`.
        panel.ignoresMouseEvents = true
        panel.acceptsMouseMovedEvents = true
        hotRect = CGRect(
            x: notchRect.midX - (notchRect.width + 60) / 2,
            y: screen.frame.maxY - max(notchRect.height, 24) - 4,
            width: notchRect.width + 60,
            height: max(notchRect.height, 24) + 4
        )
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        
        let hostingView = NSHostingView(rootView: NotchContentView(viewModel: viewModel, notchRect: notchRect, hasNotch: screen.hasNotch))
        // By default NSHostingView keeps pushing its SwiftUI content's min/max
        // size onto the window's constraints. While the notch animates open
        // (and whenever content like the scrolling title re-measures) that
        // re-invalidates layout mid-pass, and AppKit aborts with the
        // "needs another Update Constraints pass" exception that crashed the
        // app on open. The panel is sized explicitly, so opt out entirely.
        hostingView.sizingOptions = []
        hostingView.frame = NSRect(origin: .zero, size: windowFrame.size)
        panel.contentView = hostingView
        
        panel.orderFrontRegardless()
        overlayWindow = panel
    }

    private func startClickThroughTracking() {
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.updateClickThrough() }
        }) {
            mouseMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.updateClickThrough() }
            return event
        }) {
            mouseMonitors.append(local)
        }
        NotificationCenter.default.publisher(for: NSAlert.willPresentNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.closeForAlert() } }
            .store(in: &cancellables)
        viewModel.pointerChanged = { [weak self] in self?.updateClickThrough() }
        viewModel.$isExpanded
            .receive(on: DispatchQueue.main)
            .sink { [weak self] expanded in
                if expanded { SystemControlsService.shared.refresh() }
                if self?.demoMode != true { MediaManager.shared.setPolling(expanded) }
                // Re-check after SwiftUI has applied the new state.
                DispatchQueue.main.async { self?.updateClickThrough() }
            }
            .store(in: &cancellables)
    }

    /// Accept the mouse only over the closed notch, or anywhere in the
    /// panel while the notch is open (leaving the open notch closes it,
    /// which hands clicks back to the apps underneath).
    private func closeForAlert() {
        overlayWindow?.ignoresMouseEvents = true
        hoverOpenTask?.cancel()
        hoverOpenTask = nil
        closeTask?.cancel()
        closeTask = nil
        if viewModel.isExpanded { withAnimation(NotchMotion.close) { viewModel.isExpanded = false } }
    }

    private func updateClickThrough() {
        guard let panel = overlayWindow else { return }
        // The notch floats above everything, so it stays shut while an alert
        // or file dialog is waiting for an answer.
        if NSApp.modalWindow != nil {
            closeForAlert()
            return
        }
        let mouse = NSEvent.mouseLocation
        // Pushed against the top edge the cursor sits at exactly maxY,
        // which `contains` excludes — so pad the rects upward.
        let onNotch = hotRect.insetBy(dx: 0, dy: -3).contains(mouse)
        let overPanel = openRect(in: panel).contains(mouse)
        let isOpen = viewModel.isExpanded || viewModel.isDropTargeted
        let interactive = isOpen ? overPanel || onNotch : onNotch
        if panel.ignoresMouseEvents == interactive {
            panel.ignoresMouseEvents = !interactive
        }

        // Open/close from the cursor position too: a window that just
        // started accepting the mouse gets no "entered" event until the
        // cursor moves again, so SwiftUI's hover alone could miss it.
        if !viewModel.isExpanded && onNotch {
            guard hoverOpenTask == nil else { return }
            let delay = viewModel.hoverDelay
            hoverOpenTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                self.hoverOpenTask = nil
                if self.hotRect.insetBy(dx: 0, dy: -3).contains(NSEvent.mouseLocation), !self.viewModel.isExpanded {
                    withAnimation(NotchMotion.open) {
                        self.viewModel.isExpanded = true
                    }
                }
            }
        } else if !onNotch {
            hoverOpenTask?.cancel()
            hoverOpenTask = nil
            if overPanel && viewModel.isExpanded { isPeeking = false }
            // Keep the notch open while its Quick Look preview is up.
            if viewModel.isExpanded && !overPanel && !isPeeking && !ShelfPreview.shared.isVisible {
                scheduleClose()
            } else {
                closeTask?.cancel()
                closeTask = nil
            }
        }
        if onNotch {
            closeTask?.cancel()
            closeTask = nil
        }
    }

    private var closeTask: Task<Void, Never>?

    /// A short grace period, so brushing past the edge doesn't snap it shut.
    private func scheduleClose() {
        guard closeTask == nil else { return }
        closeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 140_000_000)
            guard let self, !Task.isCancelled else { return }
            self.closeTask = nil
            guard let panel = self.overlayWindow, !self.openRect(in: panel).contains(NSEvent.mouseLocation),
                  !ShelfPreview.shared.isVisible else { return }
            withAnimation(NotchMotion.close) { self.viewModel.isExpanded = false }
        }
    }

    /// The visible part of the open notch, padded a little on every side.
    private func openRect(in panel: NSPanel) -> CGRect {
        let size = viewModel.openSize
        return CGRect(x: panel.frame.midX - size.width / 2 - 8, y: panel.frame.maxY - size.height - 8,
                      width: size.width + 16, height: size.height + 11)
    }

    /// Screenshots join the shelf without opening it or switching an open tab.
    func addToShelf(_ url: URL) {
        viewModel.addShelfItem(url: url)
        if !viewModel.isExpanded { viewModel.lowerTab = .files }
    }

    private var screenshotArrivalTask: Task<Void, Never>?

    /// A compact, click-through acknowledgement beside the closed notch.
    /// Repeated captures restart the animation instead of opening the panel.
    func showScreenshotArrival() {
        guard isRunning else { return }
        screenshotArrivalTask?.cancel()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
            viewModel.screenshotArrival = UUID()
        }
        screenshotArrivalTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { self?.viewModel.screenshotArrival = nil }
        }
    }

    private var peekWork: DispatchWorkItem?
    /// While a heads-up is showing, moving the mouse elsewhere doesn't close it.
    private var isPeeking = false

    /// Opens the notch for a few seconds without the cursor, then closes it
    /// again unless the user moved onto it meanwhile.
    private func peek(seconds: Double) {
        guard isRunning, !viewModel.isExpanded else { return }
        isPeeking = true
        withAnimation(NotchMotion.open) { viewModel.isExpanded = true }
        peekWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let panel = self.overlayWindow, self.isPeeking else { return }
            self.isPeeking = false
            if !self.openRect(in: panel).contains(NSEvent.mouseLocation) {
                withAnimation(NotchMotion.close) { self.viewModel.isExpanded = false }
            }
        }
        peekWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// Screenshots / README recordings: show fixed sample content and
    /// ignore live media, meetings and files.
    private(set) var demoMode = false

    func startDemo(media: MediaInfo, meeting: UpcomingEvent?, shelf: [URL]) {
        demoMode = true
        viewModel.showMusic = true
        viewModel.showShelf = true
        viewModel.showProductivity = true
        viewModel.clipboardHistoryEnabled = true
        viewModel.showCaffeinate = true
        viewModel.showBattery = true
        viewModel.calendarEnabled = true
        viewModel.calendarStyle = "text"
        viewModel.batteryStyle = "symbol"
        viewModel.mediaInfo = media
        viewModel.availableSources = [media]
        viewModel.nextMeeting = meeting
        viewModel.meetingIsAlert = false
        viewModel.shelfItems = shelf.map { ShelfItem(url: $0) }
    }

    var passesClicksThroughForTesting: Bool { overlayWindow?.ignoresMouseEvents ?? false }

    /// Lets `SelfTest` drive the real overlay panel through expand/collapse.
    var viewModelForTesting: NotchViewModel { viewModel }

    private func repositionOverlay() {
        overlayWindow?.orderOut(nil)
        overlayWindow = nil
        setupOverlay()
    }

    private var powerSource: CFRunLoopSource?
    private var powerBadgeTask: Task<Void, Never>?

    func batteryChanged(to info: BatteryInfo?) {
        let badge = PowerBadge.forChange(from: viewModel.battery, to: info)
        viewModel.battery = info
        guard let badge, viewModel.showBattery, !demoMode else { return }
        show(badge, seconds: 2.5)
    }

    /// A mouse, keyboard or headset is running low.
    func accessoryLow(_ device: AccessoryBattery) {
        guard isRunning, !demoMode else { return }
        show(PowerBadge(kind: .low, level: device.level, device: device.symbol), seconds: 5)
    }

    private func show(_ badge: PowerBadge, seconds: Double) {
        powerBadgeTask?.cancel()
        withAnimation(NotchMotion.open) { viewModel.powerBadge = badge }
        powerBadgeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(NotchMotion.close) { self?.viewModel.powerBadge = nil }
        }
    }

    private func startMonitors() {
        // macOS reports battery changes itself, so nothing needs polling.
        viewModel.battery = BatteryInfo.current()
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let service = Unmanaged<NotchService>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { service.batteryChanged(to: BatteryInfo.current()) }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            powerSource = source
        }
        
        MediaManager.shared.start(polling: false)
        
        timers.append(Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.viewModel.currentDate = Date() }
        })
    }
}


/// Borderless panels refuse key status by default, so the quick-note box
/// inside the notch silently dropped every keystroke. `.nonactivatingPanel`
/// still keeps the frontmost app active while you type into it.
final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    /// A click on a non-key window is normally spent just making it key, so
    /// the first click into the quick-note box never reached the text view.
    /// Becoming key *before* AppKit routes the click makes it a normal click.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !isKeyWindow {
            makeKey()
        }
        super.sendEvent(event)
    }
}

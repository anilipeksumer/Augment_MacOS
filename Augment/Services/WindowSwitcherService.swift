import AppKit
import Carbon
import ApplicationServices
import CoreGraphics
import SwiftUI

/// A thumbnail-based window switcher, bound to ⌥Tab (Option+Tab) rather than
/// the system's own ⌘Tab: actually intercepting/replacing ⌘Tab system-wide
/// means suppressing the real app switcher and risks leaving the system in a
/// broken state if anything about that goes wrong. ⌥Tab is unused by macOS,
/// gives the same "hold a modifier, tap to cycle, release to confirm" feel,
/// and switches between individual **windows** (not just apps) using the
/// live thumbnails `WindowDiscoveryService` already captures for Dock
/// previews.
@MainActor
final class WindowSwitcherService {
    private(set) var isRunning = false
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private let windowDiscovery: WindowDiscoveryService

    private var panel: NSPanel?
    private var candidates: [DiscoveredWindow] = []
    private var selectedIndex = 0
    private let viewModel = WindowSwitcherViewModel()

    private static let tabKeyCode: UInt16 = 48

    init(windowDiscovery: WindowDiscoveryService) {
        self.windowDiscovery = windowDiscovery
    }

    func start() {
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
        }
        eventTap = nil
        runLoopSource = nil
        isRunning = false
        dismissPanel(activate: false)
    }

    // MARK: - Event tap

    private func installEventTap() {
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { proxy, type, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let service = Unmanaged<WindowSwitcherService>.fromOpaque(refcon).takeUnretainedValue()
                return MainActorTap.deliver(type, event, relevant: service.isRelevant(type, event)) {
                    service.handleEvent(type: type, event: event)
                }
            },
            userInfo: refcon
        ) else {
            NSLog("Augment: WindowSwitcherService – failed to create event tap (Accessibility?)")
            return
        }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        runLoopSource = source
        if let source { EventTapThread.shared.add(source) }
        CGEvent.tapEnable(tap: tap, enable: true)
        isRunning = true
    }

    /// True from the first ⌥Tab until the panel is gone. Set on the tap thread
    /// so releasing Option right after a quick ⌥Tab is never missed.
    nonisolated(unsafe) private var engaged = false

    nonisolated private func isRelevant(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .keyDown, event.getIntegerValueField(.keyboardEventKeycode) == 48,
           event.flags.contains(.maskAlternate) { engaged = true }
        return engaged
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }

        if type == .flagsChanged {
            // Option released while the switcher is open confirms the pick.
            if engaged && !event.flags.contains(.maskAlternate) {
                DispatchQueue.main.async { [weak self] in self?.dismissPanel(activate: true) }
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .keyDown else { return Unmanaged.passUnretained(event) }
        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))

        // While the switcher is open: Esc cancels, arrows move the selection.
        if panel != nil {
            switch Int(keyCode) {
            case kVK_Escape:
                DispatchQueue.main.async { [weak self] in self?.dismissPanel(activate: false) }
                return nil
            case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow:
                let columns = viewModel.layout.columns
                let delta: Int
                switch Int(keyCode) {
                case kVK_LeftArrow: delta = -1
                case kVK_RightArrow: delta = 1
                case kVK_UpArrow: delta = -columns
                default: delta = columns
                }
                DispatchQueue.main.async { [weak self] in self?.move(by: delta) }
                return nil
            case kVK_ANSI_W, kVK_ANSI_M, kVK_ANSI_H:
                // Holding the key must not close one window after another.
                if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                    DispatchQueue.main.async { [weak self] in self?.actOnSelection(Int(keyCode)) }
                }
                return nil
            default:
                break
            }
        }

        guard keyCode == Self.tabKeyCode, event.flags.contains(.maskAlternate) else {
            return Unmanaged.passUnretained(event)
        }

        let backward = event.flags.contains(.maskShift)
        DispatchQueue.main.async { [weak self] in self?.advance(backward: backward) }
        return nil
    }

    // MARK: - Switching

    private func advance(backward: Bool) {
        if panel == nil {
            open()
            return
        }
        guard !candidates.isEmpty else { return }
        move(by: backward ? -1 : 1)
    }

    /// W closes, M minimizes and H hides the selected window's app, without
    /// leaving the switcher.
    private func actOnSelection(_ key: Int) {
        guard candidates.indices.contains(selectedIndex) else { return }
        let target = candidates[selectedIndex]
        switch key {
        case kVK_ANSI_H: NSRunningApplication(processIdentifier: target.ownerPID)?.hide()
        case _ where target.isAppPlaceholder: return
        case kVK_ANSI_W: windowDiscovery.closeWindow(target)
        default: windowDiscovery.minimizeWindow(target)
        }
        // Let the window finish leaving before listing again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, self.panel != nil else { return }
            self.reload()
        }
    }

    private func reload() {
        let selectedID = candidates.indices.contains(selectedIndex) ? candidates[selectedIndex].id : nil
        candidates = switchableWindows()
        guard !candidates.isEmpty else { dismissPanel(activate: false); return }
        selectedIndex = candidates.firstIndex { $0.id == selectedID } ?? min(selectedIndex, candidates.count - 1)
        show()
    }

    private func move(by delta: Int) {
        guard !candidates.isEmpty else { return }
        selectedIndex = (selectedIndex + delta + candidates.count) % candidates.count
        viewModel.selectedIndex = selectedIndex
    }

    /// Only real app windows, front to back — never the Dock, Control Center
    /// or other system surfaces that also own on-screen windows.
    /// Everything ⌘Tab would offer, as windows: on-screen windows front to
    /// back, then minimized ones, then one tile per open app that has
    /// nothing showing here (hidden, on another Space, or windowless).
    var switchableWindowsForTesting: [DiscoveredWindow] { switchableWindows() }

    /// Opens the panel, lists again as W/M/H would, then closes it without
    /// switching. Returns whether panel, tiles and selection stayed in step.
    func exerciseForTesting() async -> Bool {
        open()
        guard let first = panel else { return false }
        try? await Task.sleep(nanoseconds: 700_000_000)
        move(by: 1)
        let selected = candidates[selectedIndex].id
        reload()
        try? await Task.sleep(nanoseconds: 300_000_000)
        let ok = panel === first && viewModel.items.map(\.id) == candidates.map(\.id)
            && candidates[selectedIndex].id == selected && viewModel.selectedIndex == selectedIndex
            && first.frame.size == viewModel.layout.panelSize
        dismissPanel(activate: false)
        return ok && panel == nil
    }

    private func switchableWindows() -> [DiscoveredWindow] {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != ownPID
                && $0.bundleIdentifier != Bundle.main.bundleIdentifier
        }
        let appPIDs = Set(apps.map(\.processIdentifier))
        var result = windowDiscovery.windows().filter { $0.layer == 0 && appPIDs.contains($0.ownerPID) }
        var seen = Set(result.map(\.id))

        for app in apps {
            guard let bundleID = app.bundleIdentifier else { continue }
            for window in windowDiscovery.minimizedWindowsFromAX(bundleID: bundleID) where seen.insert(window.id).inserted {
                result.append(window)
            }
        }

        let listed = Set(result.map(\.ownerPID))
        // Most recently used first, the way ⌘Tab orders apps.
        for app in apps where !listed.contains(app.processIdentifier) {
            result.append(DiscoveredWindow(
                id: CGWindowID(UInt32.max - UInt32(truncatingIfNeeded: app.processIdentifier)),
                ownerPID: app.processIdentifier,
                ownerName: app.localizedName ?? "",
                title: nil,
                frame: .zero,
                layer: 0,
                isAppPlaceholder: true
            ))
        }
        return result
    }

    private func open() {
        candidates = switchableWindows()
        guard !candidates.isEmpty else { engaged = false; return }
        selectedIndex = candidates.count > 1 ? 1 : 0
        show()
    }

    private func show() {
        let screen = ScreenGeometry.screen(containing: NSEvent.mouseLocation) ?? NSScreen.main
        guard let screen else { engaged = false; return }
        let layout = SwitcherLayout(count: candidates.count, available: screen.visibleFrame.size)

        let known = Dictionary(viewModel.items.map { ($0.id, $0.thumbnail) }, uniquingKeysWith: { first, _ in first })
        viewModel.onPick = { [weak self] index in
            guard let self, self.panel != nil else { return }
            self.selectedIndex = index
            self.dismissPanel(activate: true)
        }
        viewModel.layout = layout
        viewModel.selectedIndex = selectedIndex
        viewModel.items = candidates.map { window in
            let app = NSRunningApplication(processIdentifier: window.ownerPID)
            let title = (window.title?.isEmpty == false ? window.title : nil) ?? app?.localizedName ?? window.ownerName
            return WindowSwitcherItem(id: window.id, title: title, appName: app?.localizedName ?? window.ownerName,
                                      appIcon: app?.icon, thumbnail: known[window.id] ?? nil)
        }

        let size = layout.panelSize
        let origin = CGPoint(x: screen.visibleFrame.midX - size.width / 2,
                             y: screen.visibleFrame.midY - size.height / 2)
        if let panel {
            panel.setFrame(CGRect(origin: origin, size: size), display: true)
            loadThumbnails(layout: layout, scale: screen.backingScaleFactor)
            return
        }
        let hostingView = FirstClickHostingView(rootView: WindowSwitcherView(viewModel: viewModel))
        hostingView.sizingOptions = []
        hostingView.frame = NSRect(origin: .zero, size: size)
        let p = NSPanel(contentRect: CGRect(origin: origin, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .popUpMenu
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.contentView = hostingView
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        p.orderFrontRegardless()
        panel = p
        loadThumbnails(layout: layout, scale: screen.backingScaleFactor)
    }

    private func loadThumbnails(layout: SwitcherLayout, scale: CGFloat) {
        // Show instantly with icons; fill in live thumbnails off the main thread.
        let windows = candidates
        let discovery = windowDiscovery
        let maxDimension = layout.thumbnailSize.width * scale
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            let images = windows.map { $0.isAppPlaceholder ? nil : discovery.captureThumbnail(for: $0.id, maxDimension: maxDimension) }
            DispatchQueue.main.async {
                guard let self, self.panel != nil, self.viewModel.items.map(\.id) == windows.map(\.id) else { return }
                for i in images.indices where images[i] != nil { self.viewModel.items[i].thumbnail = images[i] }
            }
        }
    }

    private func dismissPanel(activate: Bool) {
        defer {
            engaged = false
            panel?.orderOut(nil)
            panel = nil
            candidates = []
            viewModel.items = []
        }
        guard activate, candidates.indices.contains(selectedIndex) else { return }
        let target = candidates[selectedIndex]
        if target.isAppPlaceholder {
            WindowDiscoveryService.bringAppForward(pid: target.ownerPID)
        } else if !windowDiscovery.focusWindow(target) {
            // No AX match (e.g. the window moved Spaces): at least bring the app.
            WindowDiscoveryService.bringAppForward(pid: target.ownerPID)
        }
    }
}

// MARK: - Layout

/// Fits every window on screen: as many columns as the screen allows, extra
/// rows as needed, and smaller tiles only when even that doesn't fit.
struct SwitcherLayout: Equatable {
    let columns: Int
    let rows: Int
    let thumbnailSize: CGSize

    static let padding: CGFloat = 22
    static let spacing: CGFloat = 14
    static let labelHeight: CGFloat = 26
    static let tileInset: CGFloat = 8

    init(count: Int, available: CGSize) {
        let maxWidth = available.width * 0.86
        let maxHeight = available.height * 0.78
        var thumb = CGSize(width: 220, height: 138)
        var cols = 1, rows = 1
        while true {
            let tileW = thumb.width + Self.tileInset * 2
            let tileH = thumb.height + Self.labelHeight + Self.tileInset * 2
            cols = max(1, min(count, Int((maxWidth - Self.padding * 2 + Self.spacing) / (tileW + Self.spacing))))
            rows = Int(ceil(Double(count) / Double(cols)))
            let height = CGFloat(rows) * tileH + CGFloat(rows - 1) * Self.spacing + Self.padding * 2
            if height <= maxHeight || thumb.width <= 110 { break }
            thumb = CGSize(width: thumb.width * 0.88, height: thumb.height * 0.88)
        }
        columns = cols
        self.rows = rows
        thumbnailSize = CGSize(width: thumb.width.rounded(), height: thumb.height.rounded())
    }

    var tileSize: CGSize {
        CGSize(width: thumbnailSize.width + Self.tileInset * 2,
               height: thumbnailSize.height + Self.labelHeight + Self.tileInset * 2)
    }

    var panelSize: CGSize {
        CGSize(width: CGFloat(columns) * tileSize.width + CGFloat(columns - 1) * Self.spacing + Self.padding * 2,
               height: CGFloat(rows) * tileSize.height + CGFloat(rows - 1) * Self.spacing + Self.padding * 2)
    }
}

// MARK: - UI

/// The switcher is never the key window, so its first click must count.
private final class FirstClickHostingView: NSHostingView<WindowSwitcherView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct WindowSwitcherItem: Identifiable {
    let id: CGWindowID
    let title: String
    let appName: String
    let appIcon: NSImage?
    var thumbnail: CGImage?
}

@MainActor
private final class WindowSwitcherViewModel: ObservableObject {
    @Published var items: [WindowSwitcherItem] = []
    @Published var selectedIndex = 0
    var onPick: (Int) -> Void = { _ in }
    @Published var layout = SwitcherLayout(count: 1, available: CGSize(width: 800, height: 600))
}

private struct WindowSwitcherView: View {
    @ObservedObject var viewModel: WindowSwitcherViewModel

    var body: some View {
        let layout = viewModel.layout
        let columns = Array(repeating: GridItem(.fixed(layout.tileSize.width), spacing: SwitcherLayout.spacing),
                            count: layout.columns)
        LazyVGrid(columns: columns, spacing: SwitcherLayout.spacing) {
            ForEach(Array(viewModel.items.enumerated()), id: \.element.id) { index, item in
                tile(item, selected: index == viewModel.selectedIndex, layout: layout)
                    .contentShape(Rectangle())
                    .onTapGesture { viewModel.onPick(index) }
            }
        }
        .padding(SwitcherLayout.padding)
        .frame(width: layout.panelSize.width, height: layout.panelSize.height, alignment: .top)
        .modifier(SwitcherBackground())
    }

    private func tile(_ item: WindowSwitcherItem, selected: Bool, layout: SwitcherLayout) -> some View {
        VStack(spacing: 6) {
            ZStack {
                if let cg = item.thumbnail {
                    Image(decorative: cg, scale: 2)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
                } else if let icon = item.appIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 64, height: 64)
                        .opacity(0.9)
                }
            }
            .frame(width: layout.thumbnailSize.width, height: layout.thumbnailSize.height)

            HStack(spacing: 6) {
                if let icon = item.appIcon {
                    Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                }
                Text(item.title)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(width: layout.thumbnailSize.width, height: SwitcherLayout.labelHeight - 6)
        }
        .padding(SwitcherLayout.tileInset)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(selected ? Color.primary.opacity(0.14) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected ? Color.primary.opacity(0.35) : Color.clear, lineWidth: 1)
        )
        .scaleEffect(selected ? 1.0 : 0.97)
        .animation(.easeOut(duration: 0.12), value: selected)
    }
}

/// macOS 26+ Liquid Glass, with a vibrant material fallback.
private struct SwitcherBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        } else {
            content.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
    }
}

import AppKit
import SwiftUI

// MARK: - Window controller

/// Standalone AppKit window that hosts the Augment settings UI.
///
/// `LSUIElement` apps make the SwiftUI `Settings` scene unreliable – the
/// auto-generated `showSettingsWindow:` action quietly does nothing if no
/// app window is currently key. Owning the window directly guarantees it
/// comes up every time the user picks "Settings…" from the menu bar.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let makeContent: () -> NSView

    init(preferences: SharedPreferences, permissionCoordinator: PermissionCoordinator) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 860, height: 680),
            styleMask: [.titled, .closable, .fullSizeContentView, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = Localizer.string("settings.title")
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("AugmentSettingsWindow")
        window.identifier = NSUserInterfaceItemIdentifier("AugmentSettingsWindow")

        makeContent = {
            NSHostingView(rootView: SettingsRootView()
                .environmentObject(preferences)
                .environmentObject(permissionCoordinator))
        }
        window.contentView = makeContent()

        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        guard let window else { return }
        NSApp.activate(ignoringOtherApps: true)
        if window.contentView is EmptyContentView { window.contentView = makeContent() }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    /// A hidden window would keep running its live status checks, so the
    /// pages only exist while the window is open.
    func windowWillClose(_ notification: Notification) {
        window?.contentView = EmptyContentView()
    }

    private final class EmptyContentView: NSView {}
}

// MARK: - SwiftUI root

struct SettingsRootView: View {
    @EnvironmentObject private var preferences: SharedPreferences

    /// Posted with a `SettingsTab.rawValue` object to jump to a page.
    static let selectTabNotification = Notification.Name("augment.settings.selectTab")

    @State private var selectedTab: SettingsTab = .general

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(selection: $selectedTab)
                .frame(width: 216)
            Divider()
            VStack(spacing: 0) {
                switch selectedTab {
                case .general: GeneralPage()
                case .dock: DockPage()
                case .windows: WindowsPage()
                case .finder: FinderPage()
                case .notch: NotchPage()
                case .clipboard: ClipboardPage()
                case .shot: ScreenshotPage()
                case .system: SystemPage()
                case .apps: AppsPage()
                case .disk: DiskPage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .id(selectedTab)
            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 12)), removal: .identity))
        }
        .frame(width: 860, height: 680)
        .background {
            ZStack {
                Color(nsColor: .windowBackgroundColor)
                LinearGradient(colors: [selectedTab.tintColor.opacity(0.16), .clear], startPoint: .topTrailing, endPoint: .center)
                    .animation(.easeInOut(duration: 0.4), value: selectedTab)
            }
            .ignoresSafeArea()
        }
        .task { await PermissionStatus.shared.watch() }
        .onReceive(NotificationCenter.default.publisher(for: Self.selectTabNotification)) { note in
            if let raw = note.object as? String, let tab = SettingsTab(rawValue: raw) { selectedTab = tab }
        }
        .onAppear { updateWindowTitle() }
        .onChange(of: preferences.appLanguage) { _ in updateWindowTitle() }
    }

    private func updateWindowTitle() {
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "AugmentSettingsWindow" }) {
            window.title = Localizer.string("settings.title")
        }
    }
}

private struct SettingsSidebar: View {
    @Binding var selection: SettingsTab
    @State private var hoveredTab: SettingsTab?
    @Namespace private var highlight

    var body: some View {
        VStack(spacing: 2) {
            ForEach(SettingsTab.allCases) { tab in
                sidebarRow(tab)
            }
            Spacer()
            Divider().padding(.horizontal, 12)
            aboutRow
                .padding(.bottom, 8)
        }
        .padding(.top, 8)
        .padding(.horizontal, 8)
        .background(VisualEffectView(material: .sidebar).ignoresSafeArea())
    }

    private func sidebarRow(_ tab: SettingsTab) -> some View {
        let isSelected = selection == tab
        let isHovered = hoveredTab == tab
        return Button {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) {
                selection = tab
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(tab.tintColor.gradient)
                    )
                    .scaleEffect(isHovered && !isSelected ? 1.1 : 1)
                    .animation(.spring(response: 0.25, dampingFraction: 0.6), value: isHovered)
                Text(tab.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background {
                if isSelected {
                    // One highlight that slides from page to page.
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(tab.tintColor.opacity(0.2))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(tab.tintColor.opacity(0.3), lineWidth: 0.75))
                        .matchedGeometryEffect(id: "selection", in: highlight)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.05))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveredTab = $0 ? tab : nil }
    }

    private var aboutRow: some View {
        Button {
            NotificationCenter.default.post(name: Notification.Name("augment.showAbout"), object: nil)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.gray)
                    )
                Text(Localizer.string("menu.about"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The Settings pages, in sidebar order: the app itself, then one page for
/// each part of macOS that Augment changes.
enum SettingsTab: String, CaseIterable, Identifiable, Hashable {
    case general, dock, windows, finder, notch, clipboard, shot, system, apps, disk

    var id: String { rawValue }

    var title: String { Localizer.string("set.\(rawValue)") }

    var systemImage: String {
        switch self {
        case .general: return "gearshape.fill"
        case .dock: return "dock.rectangle"
        case .windows: return "macwindow.on.rectangle"
        case .finder: return "folder.fill"
        case .notch: return "platter.filled.top.iphone"
        case .clipboard: return "list.clipboard.fill"
        case .shot: return "camera.viewfinder"
        case .system: return "speaker.wave.2.fill"
        case .apps: return "square.grid.2x2.fill"
        case .disk: return "internaldrive.fill"
        }
    }

    /// The feature on the page's stage until another one is pointed at.
    var demo: String? {
        switch self {
        case .general, .apps, .disk: return nil
        case .dock: return "set.previews"
        case .windows: return "set.snap"
        case .finder: return "set.cut"
        case .notch: return "set.notch_on"
        case .clipboard: return "set.clip_panel"
        case .shot: return "set.shot_tool"
        case .system: return "set.output"
        }
    }

    var tintColor: Color {
        switch self {
        case .general: return .gray
        case .dock: return .blue
        case .windows: return .cyan
        case .finder: return .green
        case .notch: return .purple
        case .clipboard: return .orange
        case .shot: return .pink
        case .system: return .red
        case .apps: return .indigo
        case .disk: return .teal
        }
    }
}

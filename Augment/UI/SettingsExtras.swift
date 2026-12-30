import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Building blocks shared by the Settings pages.

/// A page: its name, a live picture of the feature being pointed at, then
/// the options.
struct SettingsPage<Content: View>: View {
    let tab: SettingsTab
    @ViewBuilder let content: Content
    @StateObject private var stage = DemoStageModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsPageHeader(tab: tab) {
                if let demo = tab.demo {
                    // Names what the picture below is showing.
                    Text(Localizer.string(stage.feature ?? demo))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tab.tintColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(tab.tintColor.opacity(0.14)))
                        .fixedSize()
                        .id(stage.feature)
                        .transition(.opacity)
                        .animation(.easeOut(duration: 0.2), value: stage.feature)
                }
            }
            .padding(.bottom, 14)
            if let demo = tab.demo {
                DemoStage(feature: stage.feature ?? demo, tint: tab.tintColor)
            } else {
                OverviewStage()
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .zIndex(1)
        Form { content }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .environmentObject(stage)
    }
}

struct SettingsPageHeader<Accessory: View>: View {
    let tab: SettingsTab
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: tab.systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tab.tintColor.gradient))
                .shadow(color: tab.tintColor.opacity(0.35), radius: 6, y: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(tab.title).font(.title2.weight(.semibold))
                Text(Localizer.string("set.\(tab.rawValue).sub")).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            accessory
        }
    }
}

/// The small coloured icon in front of a feature.
enum FeatureIcon {
    private static let all: [String: (String, Color)] = [
        "set.previews": ("macwindow.on.rectangle", .blue), "set.dockclick": ("cursorarrow.click", .indigo),
        "set.dockscroll": ("computermouse.fill", .teal), "set.dock_lock": ("lock.display", .gray),
        "set.switcher": ("rectangle.stack.fill", .cyan), "set.snap": ("rectangle.split.2x1.fill", .blue),
        "set.snap_more": ("rectangle.split.3x1.fill", .indigo), "set.layouts": ("square.grid.2x2.fill", .purple),
        "set.desktop": ("menubar.dock.rectangle", .teal), "set.arrangements": ("rectangle.3.group.fill", .orange),
        "set.quit_hold": ("command", .gray), "set.last_window": ("xmark.rectangle.fill", .red), "set.frozen": ("exclamationmark.triangle.fill", .orange),
        "set.break": ("figure.walk", .green), "set.clean": ("bubbles.and.sparkles.fill", .cyan),
        "set.scroll": ("computermouse.fill", .teal), "set.swipe": ("hand.draw.fill", .blue), "set.tap3": ("hand.tap.fill", .purple), "set.color": ("eyedropper", .orange), "set.devices": ("battery.75percent", .green),
        "set.cut": ("scissors", .orange), "set.paste_image": ("photo.fill", .pink), "set.enter": ("return", .blue),
        "set.f2": ("character.cursor.ibeam", .indigo), "set.backspace": ("delete.left.fill", .gray),
        "set.blank_click": ("arrow.turn.left.up", .teal), "set.middle_tab": ("plus.rectangle.on.rectangle", .cyan),
        "set.new_file": ("doc.badge.plus", .green), "set.path": ("link", .mint), "set.folder_ql": ("eye.fill", .blue),
        "set.notch_on": ("platter.filled.top.iphone", .purple), "set.notch_glass": ("drop.fill", .cyan),
        "set.music": ("music.note", .pink), "set.shelf": ("tray.full.fill", .blue), "set.shots": ("camera.fill", .teal),
        "set.note": ("note.text", .yellow), "set.mirror": ("person.crop.square.fill", .indigo),
        "set.battery": ("battery.75percent", .green), "set.date": ("calendar", .red),
        "set.awake_button": ("cup.and.saucer.fill", .orange), "set.meetings": ("video.fill", .green),
        "set.clip_panel": ("list.clipboard.fill", .orange), "set.clip_notch": ("platter.filled.top.iphone", .purple),
        "set.clip_shots": ("camera.fill", .teal),
        "set.shots_clip": ("list.clipboard.fill", .orange),
        "set.shot_tool": ("camera.viewfinder", .pink), "set.shot_freeze": ("snowflake", .cyan),
        "set.output": ("hifispeaker.fill", .red), "quick.microphone": ("mic.fill", .orange), "set.mixer": ("slider.vertical.3", .pink),
        "set.headphones": ("headphones", .indigo), "set.keys": ("keyboard.fill", .gray), "set.schedule": ("moon.fill", .indigo),
        "set.awake": ("cup.and.saucer.fill", .orange),
    ]

    @ViewBuilder
    static func view(_ key: String, isOn: Bool = true) -> some View {
        if let (symbol, color) = all[key] {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isOn ? AnyShapeStyle(color.gradient) : AnyShapeStyle(Color.gray.opacity(0.45))))
                .animation(.easeOut(duration: 0.2), value: isOn)
        }
    }
}

/// Shows the row's feature on the page's stage while it is pointed at.
private struct ShowsOnStage: ViewModifier {
    let key: String
    @EnvironmentObject private var stage: DemoStageModel

    func body(content: Content) -> some View {
        content.contentShape(Rectangle()).onHover { inside in
            if inside, DemoScene.scene(for: key) != nil { stage.feature = key }
        }
    }
}

extension View {
    func showsOnStage(_ key: String) -> some View { modifier(ShowsOnStage(key: key)) }
}

/// A picker with the same icon and stage behaviour as `FeatureToggle`.
struct FeatureLabel: View {
    let key: String
    init(_ key: String) { self.key = key }

    var body: some View {
        HStack(spacing: 10) {
            FeatureIcon.view(key)
            Text(Localizer.string(key == "set.awake" ? "page.awake" : key))
        }
    }
}

/// One feature, one switch. `key` names the texts: "key" and, optionally,
/// "key.d" for the description.
struct FeatureToggle: View {
    let key: String
    @Binding var isOn: Bool
    /// The keys that trigger it, shown beside the name.
    var shortcut: String?
    /// The preference whose permissions this feature needs.
    var needs: String?

    init(_ key: String, isOn: Binding<Bool>, shortcut: String? = nil, needs: String? = nil) {
        self.key = key
        _isOn = isOn
        self.shortcut = shortcut
        self.needs = needs
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $isOn) {
                HStack(spacing: 10) {
                    FeatureIcon.view(key, isOn: isOn)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(Localizer.string(key))
                            if let shortcut { KeyChip(shortcut) }
                        }
                        if let detail = Self.detail(key) {
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .toggleStyle(.switch)
            if isOn, let needs {
                PermissionNotice(permissions: FeatureRequirements.permissions(forPreferenceKey: needs))
            }
        }
        .showsOnStage(key)
    }

    private static func detail(_ key: String) -> String? {
        let text = Localizer.string(key + ".d")
        return text == key + ".d" ? nil : text
    }
}

struct KeyChip: View {
    let keys: String
    init(_ keys: String) { self.keys = keys }

    var body: some View {
        Text(keys)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// Fine-tuning nobody needs on day one, folded away under one row.
struct MoreOptions<Content: View>: View {
    var title = "set.options"
    @ViewBuilder let content: Content
    @State private var isExpanded = SettingsPreview.expandsOptions

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            Group { content }
                .padding(.vertical, 3)
                .padding(.leading, 14)
        } label: {
            Text(Localizer.string(title))
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation { isExpanded.toggle() } }
        }
    }
}

/// Lets the screenshot test open every folded section.
enum SettingsPreview {
    static var expandsOptions = false
    /// Holds every demo at one moment, for still pictures.
    static var demoTime: Double?
    /// Animates in a window that isn't in front, to measure the cost.
    static var playsAlways = false
}

struct Caption: View {
    let key: String
    init(_ key: String) { self.key = key }

    var body: some View {
        Text(Localizer.string(key))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Permissions

/// Live permission status. Checked when Settings opens or Augment becomes
/// active; only polled while something is still missing.
@MainActor
final class PermissionStatus: ObservableObject {
    static let shared = PermissionStatus()
    nonisolated static let all: [FeaturePermission] = [.accessibility, .screenRecording, .finderAutomation]

    @Published private(set) var missing: Set<FeaturePermission> = []

    /// Asks macOS about each permission; slow enough to stay off the main thread.
    nonisolated private static func read() -> Set<FeaturePermission> { Set(all.filter { !$0.isGranted }) }

    func refresh() async {
        let now = await Task.detached { Self.read() }.value
        if now != missing { missing = now }
    }

    /// Runs for as long as the Settings window is open.
    func watch() async {
        await refresh()
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if !missing.isEmpty { await refresh() }
        }
    }
}

/// Appears under a switched-on feature until its permissions are granted.
struct PermissionNotice: View {
    let permissions: [FeaturePermission]
    @ObservedObject private var status = PermissionStatus.shared

    var body: some View {
        ForEach(permissions.filter(status.missing.contains), id: \.self) { permission in
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(String(format: Localizer.string("perm.needed"), permission.title))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(Localizer.string("perm.grant")) { permission.request() }
                    .controlSize(.small)
            }
        }
    }
}

// MARK: - App list

/// A short list of apps with an Add button.
struct AppListEditor: View {
    let title: String
    @Binding var bundleIDs: [String]

    var body: some View {
        HStack {
            Text(Localizer.string(title))
            Spacer()
            Button(Localizer.string("awake.add_app")) { add() }.controlSize(.small)
        }
        ForEach(bundleIDs, id: \.self) { id in
            HStack(spacing: 8) {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 18, height: 18)
                    Text(FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""))
                } else {
                    Text(id)
                }
                Spacer()
                Button {
                    bundleIDs.removeAll { $0 == id }
                } label: {
                    Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Localizer.string("notch.remove"))
            }
        }
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.prompt = Localizer.string("awake.add_app")
        guard panel.runModal() == .OK else { return }
        let ids = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
        bundleIDs = Array(Set(bundleIDs + ids)).sorted()
    }
}

// MARK: - Brightness schedule

struct BrightnessScheduleRows: View {
    @EnvironmentObject private var preferences: SharedPreferences

    var body: some View {
        scheduleRow(title: Localizer.string("displays.schedule_day"), icon: "sun.max",
                    minutes: $preferences.brightnessDayStart, level: $preferences.brightnessDayLevel)
        scheduleRow(title: Localizer.string("displays.schedule_night"), icon: "moon",
                    minutes: $preferences.brightnessNightStart, level: $preferences.brightnessNightLevel)
    }

    private func scheduleRow(title: String, icon: String, minutes: Binding<Double>, level: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(title, systemImage: icon)
                Spacer()
                DatePicker("", selection: Binding(
                    get: { Self.date(fromMinutes: minutes.wrappedValue) },
                    set: { minutes.wrappedValue = Self.minutes(from: $0); BrightnessScheduler.shared.reapply() }
                ), displayedComponents: .hourAndMinute)
                .labelsHidden()
                .datePickerStyle(.field)
            }
            HStack(spacing: 8) {
                Image(systemName: "sun.min").foregroundStyle(.secondary).font(.caption)
                Slider(value: Binding(get: { level.wrappedValue },
                                      set: { level.wrappedValue = $0 }),
                       in: 0.05...1) { editing in
                    if !editing { BrightnessScheduler.shared.reapply() }
                }
                Image(systemName: "sun.max").foregroundStyle(.secondary).font(.caption)
                Text("\(Int(level.wrappedValue * 100))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .trailing)
            }
        }
    }

    static func date(fromMinutes m: Double) -> Date {
        Calendar.current.date(bySettingHour: Int(m) / 60, minute: Int(m) % 60, second: 0, of: Date()) ?? Date()
    }

    static func minutes(from date: Date) -> Double {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return Double((c.hour ?? 0) * 60 + (c.minute ?? 0))
    }
}

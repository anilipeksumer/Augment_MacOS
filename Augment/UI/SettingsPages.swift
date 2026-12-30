import AppKit
import SwiftUI

// One page per part of macOS. Switches come first; details are folded into
// `MoreOptions` and only exist while their feature is on.

// MARK: - Dock

struct DockPage: View {
    @EnvironmentObject private var preferences: SharedPreferences

    var body: some View {
        SettingsPage(tab: .dock) {
            Section {
                FeatureToggle("set.previews", isOn: $preferences.windowPreviewsEnabled, needs: AppGroupKey.windowPreviewsEnabled)
                if preferences.windowPreviewsEnabled {
                    MoreOptions { previewOptions }
                }
            }
            Section {
                FeatureToggle("set.dockclick", isOn: $preferences.dockClickBehaviorEnabled, needs: AppGroupKey.dockClickBehaviorEnabled)
                FeatureToggle("set.dockscroll", isOn: $preferences.dockScrollEnabled, needs: AppGroupKey.dockScrollEnabled)
            }
            DockLockSection()
        }
    }

    @ViewBuilder
    private var previewOptions: some View {
        Picker(Localizer.string("hover.size"), selection: $preferences.previewSize) {
            ForEach(PreviewPanelSize.allCases) { Text($0.displayName).tag($0) }
        }
        DelaySlider(title: "set.opens_after", value: $preferences.hoverOpenDelay, range: SharedPreferences.hoverDelayRange, step: 0.05)
        FeatureToggle("set.buttons", isOn: $preferences.trafficLightEnabled)
        if preferences.trafficLightEnabled {
            Picker(Localizer.string("controls.side"), selection: $preferences.trafficLightSide) {
                ForEach(TrafficLightSide.allCases) { Text($0.displayName).tag($0) }
            }
        } else {
            FeatureToggle("set.close_x", isOn: $preferences.previewCloseButtonVisible)
        }
        FeatureToggle("set.force_quit", isOn: $preferences.killButtonVisible)
        FeatureToggle("set.all_actions", isOn: $preferences.headerActionsEnabled)
        FeatureToggle("set.space", isOn: $preferences.spaceMagnifyEnabled)
        FeatureToggle("set.middle", isOn: $preferences.middleClickCloseEnabled)
        FeatureToggle("set.drag", isOn: $preferences.dragOutEnabled)
        FeatureToggle("set.hide_empty", isOn: $preferences.suppressEmptyPreviews)
    }
}

struct DelaySlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    var body: some View {
        HStack(spacing: 12) {
            Text(Localizer.string(title))
            Slider(value: $value, in: range, step: step).labelsHidden()
            Text(value <= 0.001 ? Localizer.string("hover.instant")
                                : String(format: Localizer.string("set.seconds"), locale: Localizer.currentLocale, value))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 60, alignment: .trailing)
        }
    }
}

// MARK: - Windows

struct WindowsPage: View {
    @EnvironmentObject private var preferences: SharedPreferences
    @ObservedObject private var desktop = ShowDesktopService.shared

    var body: some View {
        SettingsPage(tab: .windows) {
            Section {
                FeatureToggle("set.switcher", isOn: $preferences.windowSwitcherEnabled, shortcut: "⌥Tab",
                              needs: AppGroupKey.windowSwitcherEnabled)
            }
            Section {
                FeatureToggle("set.snap", isOn: $preferences.windowSnappingEnabled, needs: AppGroupKey.windowSnappingEnabled)
                if preferences.windowSnappingEnabled {
                    MoreOptions(title: "set.snap.keys") { SnapShortcutRows() }
                    FeatureToggle("set.snap_more", isOn: $preferences.snapExtrasEnabled)
                    if preferences.snapExtrasEnabled { SnapExtraKeys() }
                }
                FeatureToggle("set.layouts", isOn: $preferences.snapLayoutsEnabled, shortcut: "⌃⌥Space",
                              needs: AppGroupKey.snapLayoutsEnabled)
            }
            Section {
                FeatureToggle("set.arrangements", isOn: $preferences.windowArrangementsEnabled, needs: AppGroupKey.windowArrangementsEnabled)
                if preferences.windowArrangementsEnabled { ArrangementRows() }
            }
            Section {
                FeatureToggle("set.desktop", isOn: $preferences.showDesktopEnabled, shortcut: "⌘D", needs: AppGroupKey.showDesktopEnabled)
                if preferences.showDesktopEnabled && !desktop.shortcutAvailable {
                    Label(Localizer.string("desktop.conflict"), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Section {
                FeatureToggle("set.quit_hold", isOn: $preferences.quitGuardEnabled, needs: AppGroupKey.quitGuardEnabled)
                FeatureToggle("set.last_window", isOn: $preferences.lastWindowQuitEnabled, needs: AppGroupKey.lastWindowQuitEnabled)
                if preferences.lastWindowQuitEnabled {
                    AppListEditor(title: "set.last_window.apps", bundleIDs: $preferences.lastWindowQuitApps)
                }
                FeatureToggle("set.frozen", isOn: $preferences.frozenAppsEnabled, needs: AppGroupKey.frozenAppsEnabled)
            } header: {
                Text(Localizer.string("set.quitting"))
            }
        }
    }
}

// MARK: - Finder

struct FinderPage: View {
    @EnvironmentObject private var preferences: SharedPreferences

    var body: some View {
        SettingsPage(tab: .finder) {
            FinderExtensionNotice()
            Section {
                FeatureToggle("set.cut", isOn: $preferences.fileCutPasteEnabled, shortcut: "⌘X", needs: AppGroupKey.fileCutPasteEnabled)
                FeatureToggle("set.paste_image", isOn: $preferences.finderPasteImageEnabled, shortcut: "⌘V",
                              needs: AppGroupKey.finderPasteImageEnabled)
                Picker(selection: $preferences.finderEnterBehavior) {
                    ForEach(FinderEnterBehavior.allCases) { Text($0.title).tag($0) }
                } label: { FeatureLabel("set.enter") }
                .showsOnStage("set.enter")
                if preferences.finderEnterBehavior != .system {
                    PermissionNotice(permissions: [.accessibility])
                }
                FeatureToggle("set.f2", isOn: $preferences.finderF2Enabled, needs: AppGroupKey.finderF2Enabled)
                FeatureToggle("set.backspace", isOn: $preferences.finderBackspaceEnabled, needs: AppGroupKey.finderBackspaceEnabled)
            } header: {
                Text(Localizer.string("set.keyboard"))
            }
            Section {
                FeatureToggle("set.blank_click", isOn: $preferences.finderBlankDoubleClickEnabled,
                              needs: AppGroupKey.finderBlankDoubleClickEnabled)
                FeatureToggle("set.middle_tab", isOn: $preferences.finderMiddleClickEnabled, needs: AppGroupKey.finderMiddleClickEnabled)
            } header: {
                Text(Localizer.string("set.mouse"))
            }
            Section {
                FeatureToggle("set.new_file", isOn: $preferences.finderNewFileMenuEnabled)
                FeatureToggle("set.path", isOn: $preferences.finderExtraMenuEnabled)
                FeatureToggle("set.folder_ql", isOn: $preferences.folderQuickLookEnabled)
                if !preferences.folderQuickLookEnabled {
                    FeatureToggle("set.folder_warning", isOn: $preferences.folderQuickLookShowWarning)
                }
            } header: {
                Text(Localizer.string("set.menus"))
            }
        }
    }
}

/// Only there while the Finder extension is off: without it the right-click
/// items never appear.
private struct FinderExtensionNotice: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            if !FinderExtensionStatus.isEnabled {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Localizer.string("finderext.off"))
                        Caption("finderext.off_desc")
                    }
                    Spacer()
                    Button(Localizer.string("finderext.enable")) { FinderExtensionStatus.openSettings() }
                }
            }
        }
    }
}

// MARK: - Notch

struct NotchPage: View {
    @EnvironmentObject private var preferences: SharedPreferences
    @ObservedObject private var meetings = MeetingsService.shared
    @State private var mediaWithoutAccess: [String] = []

    var body: some View {
        SettingsPage(tab: .notch) {
            Section {
                FeatureToggle("set.notch_on", isOn: $preferences.notchEnabled)
                if !NSScreen.screens.contains(where: \.hasNotch) {
                    Label(Localizer.string("notch.no_notch"), systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if preferences.notchEnabled {
                    FeatureToggle("set.notch_glass", isOn: $preferences.notchGlassEnabled)
                    MoreOptions { options }
                }
            }
            if preferences.notchEnabled {
                Section {
                    FeatureToggle("set.music", isOn: $preferences.notchMusicWidget)
                    if preferences.notchMusicWidget { mediaAccess }
                    FeatureToggle("set.shelf", isOn: $preferences.notchShelfWidget)
                    FeatureToggle("set.shots", isOn: $preferences.screenshotShelfEnabled)
                    FeatureToggle("set.note", isOn: $preferences.notchProductivityWidget)
                    FeatureToggle("set.mirror", isOn: $preferences.notchMirrorEnabled)
                    FeatureToggle("set.battery", isOn: $preferences.notchBatteryWidget)
                    FeatureToggle("set.date", isOn: $preferences.notchCalendarEnabled)
                    FeatureToggle("set.awake_button", isOn: $preferences.notchCaffeinateWidget)
                } header: {
                    Text(Localizer.string("set.notch_shows"))
                }
            }
            Section {
                FeatureToggle("set.meetings", isOn: $preferences.meetingsEnabled)
                if preferences.meetingsEnabled && !meetings.accessGranted {
                    HStack {
                        Label(Localizer.string("meetings.no_access"), systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Spacer()
                        Button(Localizer.string("perm.open_settings")) {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
        .task { await refreshMediaAccess() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshMediaAccess() }
        }
    }

    /// Each check is a round trip to macOS, so never on the main thread.
    private func refreshMediaAccess() async {
        mediaWithoutAccess = await Task.detached { MediaAccess.runningWithoutAccess() }.value
    }

    /// Running players Augment may not read yet.
    @ViewBuilder
    private var mediaAccess: some View {
        ForEach(mediaWithoutAccess, id: \.self) { id in
            HStack(spacing: 8) {
                if let icon = MediaInfoFactory.icon(forBundleID: id) {
                    Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                }
                Text(String(format: Localizer.string("set.media_allow"), MediaInfoFactory.displayName(forBundleID: id) ?? id))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(Localizer.string("notch.media_allow")) { FeaturePermission.automation(bundleID: id).request() }
                    .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private var options: some View {
        DelaySlider(title: "set.opens_after", value: $preferences.notchHoverDelay, range: 0...1, step: 0.1)
        if preferences.notchMusicWidget {
            Toggle(Localizer.string("notch.playback"), isOn: $preferences.notchMediaControlsEnabled)
            Toggle(Localizer.string("notch.album_art"), isOn: $preferences.notchShowAlbumArt)
            Toggle(Localizer.string("notch.app_icon"), isOn: $preferences.notchShowAppIcon)
        }
        if preferences.notchBatteryWidget {
            Picker(Localizer.string("notch.battery_style"), selection: $preferences.notchBatteryStyle) {
                Text(Localizer.string("notch.symbol")).tag("symbol")
                Text(Localizer.string("notch.gauge")).tag("gauge")
                Text(Localizer.string("notch.percent")).tag("percent")
            }
        }
        if preferences.notchCalendarEnabled {
            Picker(Localizer.string("notch.calendar_style"), selection: $preferences.notchCalendarStyle) {
                Text(Localizer.string("notch.text")).tag("text")
                Text(Localizer.string("notch.compact")).tag("compact")
                Text(Localizer.string("notch.badge")).tag("badge")
            }
        }
        if preferences.notchProductivityWidget {
            Stepper(value: $preferences.notchPomodoroMinutes, in: 5...120, step: 5) {
                HStack {
                    Text(Localizer.string("notch.pomodoro_length"))
                    Spacer()
                    Text(String(format: Localizer.string("notch.minutes_value"), Int(preferences.notchPomodoroMinutes)))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
    }
}

// MARK: - Clipboard

struct ClipboardPage: View {
    @EnvironmentObject private var preferences: SharedPreferences
    @ObservedObject private var history = ClipboardHistoryService.shared
    @State private var confirmsClear = false

    private var isOn: Bool { preferences.clipboardPanelEnabled || preferences.clipboardHistoryEnabled }

    var body: some View {
        SettingsPage(tab: .clipboard) {
            Section {
                FeatureToggle("set.clip_panel", isOn: $preferences.clipboardPanelEnabled, shortcut: "⇧⌘V",
                              needs: AppGroupKey.clipboardPanelEnabled)
                FeatureToggle("set.clip_notch", isOn: $preferences.clipboardHistoryEnabled)
                if isOn {
                    FeatureToggle("set.clip_shots", isOn: $preferences.clipboardScreenshotsEnabled)
                }
            }
            if isOn || !history.items.isEmpty {
                Section {
                    AppListEditor(title: "set.clip_ignore", bundleIDs: $preferences.clipboardIgnoredApps)
                    HStack {
                        Text(String(format: Localizer.string("set.clip_count"), history.items.count))
                        Spacer()
                        Button(Localizer.string("set.clip_clear")) { confirmsClear = true }
                            .controlSize(.small)
                            .disabled(!history.items.contains { !$0.isPinned })
                    }
                } header: {
                    Text(Localizer.string("set.privacy"))
                } footer: {
                    Caption("set.clip_private")
                }
            }
        }
        .confirmationDialog(Localizer.string("set.clip_confirm"), isPresented: $confirmsClear) {
            Button(Localizer.string("set.clip_clear_now"), role: .destructive) { history.clear() }
        }
    }
}

// MARK: - Screenshot

struct ScreenshotPage: View {
    @EnvironmentObject private var preferences: SharedPreferences

    var body: some View {
        SettingsPage(tab: .shot) {
            Section {
                FeatureToggle("set.shot_tool", isOn: $preferences.screenshotToolEnabled, shortcut: "⌃⌥S",
                              needs: AppGroupKey.screenshotToolEnabled)
                if preferences.screenshotToolEnabled {
                    FeatureToggle("set.shot_freeze", isOn: $preferences.screenshotFreezeEnabled)
                }
            }
            if preferences.screenshotToolEnabled {
                Section {
                    key("shot.key_copy", "⏎")
                    key("shot.key_save", "⌘S")
                    key("shot.key_undo", "⌘Z")
                    key("shot.key_cancel", "Esc")
                } header: {
                    Text(Localizer.string("shot.keys"))
                }
            }
            Section {
                FeatureToggle("set.color", isOn: $preferences.colorPickerEnabled, shortcut: "⌃⌥C")
                if preferences.colorPickerEnabled {
                    Picker(Localizer.string("color.format"), selection: $preferences.colorCodeFormat) {
                        ForEach(ColorCode.allCases) { Text($0.example).tag($0.rawValue) }
                    }
                }
            }
            Section {
                FeatureToggle("set.shots", isOn: $preferences.screenshotShelfEnabled)
                FeatureToggle("set.shots_clip", isOn: $preferences.clipboardScreenshotsEnabled)
            } header: {
                Text(Localizer.string("set.shots_after"))
            }
        }
    }

    private func key(_ title: String, _ keys: String) -> some View {
        HStack {
            Text(Localizer.string(title))
            Spacer()
            KeyChip(keys)
        }
    }
}

// MARK: - Sound, display and sleep

struct SystemPage: View {
    @EnvironmentObject private var preferences: SharedPreferences
    @ObservedObject private var caffeinate = CaffeinateService.shared
    @ObservedObject private var displays = DisplayBrightnessService.shared
    @ObservedObject private var controls = SystemControlsService.shared

    var body: some View {
        SettingsPage(tab: .system) {
            Section {
                Picker(selection: Binding(get: { controls.outputUID }, set: controls.selectOutput)) {
                    ForEach(controls.outputs) { Text($0.name).tag($0.uid) }
                } label: { FeatureLabel("set.output") }
                .showsOnStage("set.output")
                if !controls.inputs.isEmpty {
                    Picker(selection: Binding(get: { controls.inputUID }, set: controls.selectInput)) {
                        ForEach(controls.inputs) { Text($0.name).tag($0.uid) }
                    } label: { FeatureLabel("quick.microphone") }
                }
                if #available(macOS 14.2, *) {
                    FeatureToggle("set.mixer", isOn: $preferences.volumeMixerEnabled)
                    if preferences.volumeMixerEnabled {
                        MoreOptions(title: "mixer.apps") { MixerAppList() }
                    }
                    FeatureToggle("set.headphones", isOn: $preferences.pauseOnHeadphonesRemoved)
                } else {
                    Caption("mixer.unsupported")
                }
            } header: {
                Text(Localizer.string("quick.sound"))
            }

            Section {
                FeatureToggle("set.keys", isOn: $preferences.displayKeysEnabled, needs: AppGroupKey.displayKeysEnabled)
                FeatureToggle("set.schedule", isOn: $preferences.brightnessScheduleEnabled)
                if preferences.brightnessScheduleEnabled { BrightnessScheduleRows() }
                MoreOptions(title: "set.brightness") {
                    ForEach(displays.displays) { DisplayBrightnessRow(display: $0) }
                    HStack {
                        Caption("displays.footer")
                        Spacer()
                        Button(Localizer.string("displays.rescan")) { displays.refresh() }.controlSize(.small)
                    }
                }
            } header: {
                Text(Localizer.string("quick.displays"))
            }

            Section {
                Picker(selection: awakeDuration) {
                    Text(Localizer.string("quick.off")).tag(-2)
                    ForEach(Array(CaffeinateService.presets.enumerated()), id: \.offset) { _, preset in
                        Text(NotchContentView.durationTitle(preset)).tag(preset.map { Int($0) } ?? -1)
                    }
                } label: { FeatureLabel("set.awake") }
                .showsOnStage("set.awake")
                if let reason = caffeinate.automaticReason {
                    Label(reason, systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
                }
                MoreOptions(title: "awake.auto_section") {
                    Toggle(Localizer.string("awake.on_power"), isOn: $preferences.awakeOnPower)
                    Toggle(Localizer.string("awake.downloading"), isOn: $preferences.awakeWhileDownloading)
                    AppListEditor(title: "awake.apps", bundleIDs: $preferences.awakeWhileApps)
                }
                MoreOptions {
                    FeatureToggle("set.screen_off", isOn: $preferences.awakeDisplayMaySleep)
                    FeatureToggle("set.lid", isOn: $preferences.awakeLidClosed)
                }
            } header: {
                Text(Localizer.string("set.sleep"))
            }

            Section {
                FeatureToggle("set.break", isOn: $preferences.breakReminderEnabled)
                if preferences.breakReminderEnabled {
                    Picker(Localizer.string("break.every"), selection: $preferences.breakReminderMinutes) {
                        ForEach(BreakReminderService.choices, id: \.self) { Text(String(format: Localizer.string("break.minutes"), Int($0))).tag($0) }
                    }
                }
                HStack(spacing: 10) {
                    FeatureIcon.view("set.clean")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Localizer.string("set.clean"))
                        Caption("set.clean.d")
                    }
                    Spacer(minLength: 12)
                    Button(Localizer.string("clean.start")) {
                        if !CleaningMode.shared.start() { FeaturePermission.accessibility.request() }
                    }
                }
            }
        }
        .onAppear { displays.refresh(); controls.refreshAudio() }
    }

    private var awakeDuration: Binding<Int> {
        Binding(
            get: { caffeinate.isActive ? (caffeinate.selectedPreset ?? -1) : -2 },
            set: { tag in
                if tag == -2 { caffeinate.deactivate() }
                else { caffeinate.activate(for: tag < 0 ? nil : TimeInterval(tag)) }
            }
        )
    }
}

struct DisplayBrightnessRow: View {
    let display: ManagedDisplay
    @ObservedObject private var displays = DisplayBrightnessService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: display.isBuiltIn ? "laptopcomputer" : "display")
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                Text(display.name)
                Spacer()
                Text(Self.methodLabel(display.method))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
            HStack(spacing: 8) {
                Image(systemName: "sun.min").foregroundStyle(.secondary).font(.caption)
                Slider(value: Binding(
                    get: { display.brightness },
                    set: { displays.setBrightness($0, for: display.id) }
                ), in: 0...1)
                Image(systemName: "sun.max").foregroundStyle(.secondary).font(.caption)
                Text("\(Int(display.brightness * 100))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .trailing)
            }
        }
        .padding(.vertical, 2)
    }

    static func methodLabel(_ method: ManagedDisplay.Method) -> String {
        switch method {
        case .native: return Localizer.string("displays.method_native")
        case .ddc: return Localizer.string("displays.method_ddc")
        case .software: return Localizer.string("displays.method_software")
        }
    }
}

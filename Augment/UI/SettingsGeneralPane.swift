import AppKit
import SwiftUI

/// The app itself: startup, language, permissions and the quick panel.
struct GeneralPage: View {
    @EnvironmentObject private var preferences: SharedPreferences
    @ObservedObject private var status = PermissionStatus.shared
    @ObservedObject private var updates = UpdateService.shared
    @State private var launchAtLogin = LaunchAtLogin.isEnabled

    var body: some View {
        SettingsPage(tab: .general) {
            Section {
                Toggle(Localizer.string("general.launch_at_login"), isOn: Binding(
                    get: { launchAtLogin },
                    set: { enable in
                        LaunchAtLogin.setEnabled(enable)
                        launchAtLogin = LaunchAtLogin.isEnabled
                    }
                ))
                Picker(Localizer.string("general.language"), selection: $preferences.appLanguage) {
                    Text(Localizer.string("general.lang_system")).tag("system")
                    Text(Localizer.string("general.lang_en")).tag("en")
                    Text(Localizer.string("general.lang_tr")).tag("tr")
                }
            }

            Section {
                FeatureToggle("set.scroll", isOn: $preferences.mouseScrollReversed, needs: AppGroupKey.mouseScrollReversed)
                FeatureToggle("set.swipe", isOn: $preferences.trackpadTitleSwipe, needs: AppGroupKey.trackpadTitleSwipe)
                FeatureToggle("set.tap3", isOn: $preferences.trackpadMiddleClick, needs: AppGroupKey.trackpadMiddleClick)
                if preferences.trackpadMiddleClick && TrackpadTapService.isTapTaken { Caption("set.tap3.taken") }
            } header: {
                Text(Localizer.string("set.mouse"))
            }

            Section {
                Toggle(Localizer.string("update.check"), isOn: $updates.checksAutomatically)
                if updates.checksAutomatically {
                    Toggle(Localizer.string("update.install"), isOn: $updates.installsAutomatically)
                }
                Button(Localizer.string("menu.update")) { updates.checkNow() }
                    .disabled(!updates.canCheck)
            } header: {
                Text(Localizer.string("update.title"))
            } footer: {
                Caption("update.d")
            }

            Section {
                SettingsBackupRows()
            } header: {
                Text(Localizer.string("backup.title"))
            } footer: {
                Caption("backup.d")
            }

            Section {
                permissionRow(.accessibility, why: "set.perm.accessibility")
                permissionRow(.screenRecording, why: "set.perm.screen")
                permissionRow(.finderAutomation, why: "set.perm.finder")
            } header: {
                Text(Localizer.string("permissions.title"))
            } footer: {
                Caption(status.missing.isEmpty ? "permissions.subtitle_v2" : "permissions.footer_v2")
            }

            Section {
                Toggle(Localizer.string("stats.title"), isOn: $preferences.quickPanelStats)
                FeatureToggle("set.devices", isOn: $preferences.deviceBatteriesEnabled)
                Toggle(Localizer.string("quick.displays"), isOn: $preferences.quickPanelDisplays)
                Toggle(Localizer.string("quick.sound"), isOn: $preferences.quickPanelSound)
                Toggle(Localizer.string("quick.microphone"), isOn: $preferences.quickPanelMic)
                Toggle(Localizer.string("page.awake"), isOn: $preferences.quickPanelAwake)
                if preferences.meetingsEnabled {
                    Toggle(Localizer.string("meetings.title"), isOn: $preferences.quickPanelMeetings)
                }
            } header: {
                Text(Localizer.string("set.panel"))
            } footer: {
                Caption("set.panel.d")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            launchAtLogin = LaunchAtLogin.isEnabled
        }
    }

    private func permissionRow(_ permission: FeaturePermission, why: String) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(permission.title)
                Caption(why)
            }
            Spacer(minLength: 12)
            if status.missing.contains(permission) {
                Button(Localizer.string("perm.grant")) { permission.request() }.controlSize(.small)
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    .accessibilityLabel(Localizer.string("perm.granted"))
            }
        }
    }
}

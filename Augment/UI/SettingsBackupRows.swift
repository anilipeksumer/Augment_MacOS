import SwiftUI
import UniformTypeIdentifiers

/// Saves the settings to a file and brings them back.
struct SettingsBackupRows: View {
    var body: some View {
        HStack {
            Text(Localizer.string("backup.row"))
            Spacer()
            Button(Localizer.string("backup.save")) { save() }
            Button(Localizer.string("backup.load")) { load() }
        }
        .controlSize(.small)
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.propertyList]
        panel.nameFieldStringValue = Localizer.string("backup.name") + ".plist"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
            try SettingsBackup.make(version: version, read: AppGroup.copySuiteValue(forKey:)).write(to: url, options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private func load() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.propertyList]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let alert = NSAlert()
        guard let settings = (try? Data(contentsOf: url)).flatMap(SettingsBackup.read) else {
            alert.messageText = Localizer.string("backup.bad")
            alert.runModal()
            return
        }
        alert.messageText = Localizer.string("backup.ask")
        alert.informativeText = Localizer.string("backup.ask.d")
        alert.addButton(withTitle: Localizer.string("backup.replace"))
        alert.addButton(withTitle: Localizer.string("clean.cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        for (key, value) in settings { AppGroup.setSuiteValue(value as CFPropertyList, forKey: key) }
        // Everything reads its settings when it starts.
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"", "sh", "\(getpid())", Bundle.main.bundlePath]
        if (try? task.run()) != nil { NSApp.terminate(nil) }
    }
}

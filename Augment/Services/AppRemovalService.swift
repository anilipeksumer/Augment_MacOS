import AppKit
import Security

/// Lists installed apps and moves one, with its files, to the Trash.
enum AppRemovalService {
    /// Posted with an app's URL to show it on the Apps page.
    static let showNotification = Notification.Name("augment.apps.show")
    static let showLoginItems = Notification.Name("augment.apps.login")
    /// For a page that opens after the notification was posted.
    @MainActor static var pending: URL?

    enum Outcome: Equatable { case removed(leftBehind: [URL]), stillRunning, appStayed }

    // MARK: Reading. Slow; call off the main thread.

    static func installed() -> [RemovableApp] {
        let manager = FileManager.default
        var found: [URL] = []
        for root in [URL(fileURLWithPath: "/Applications"), manager.homeDirectoryForCurrentUser.appendingPathComponent("Applications")] {
            for url in contents(root) {
                if url.pathExtension == "app" {
                    found.append(url)
                } else if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    found += contents(url).filter { $0.pathExtension == "app" }
                }
            }
        }
        return found.compactMap(app(at:)).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func contents(_ url: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
    }

    /// Nil for anything that isn't an app the user can remove.
    static func app(at url: URL) -> RemovableApp? {
        let url = url.resolvingSymlinksInPath()
        guard let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")) as? [String: Any] else { return nil }
        let id = info["CFBundleIdentifier"] as? String
        guard AppLeftovers.isRemovable(path: url.path, bundleID: id, own: Bundle.main.bundleIdentifier) else { return nil }
        return RemovableApp(url: url, name: url.deletingPathExtension().lastPathComponent,
                            version: info["CFBundleShortVersionString"] as? String ?? "", bundleID: id)
    }

    /// Fills in what is needed to recognise its files, then looks for them.
    static func leftovers(of app: RemovableApp) -> [Leftover] {
        var app = app
        let info = NSDictionary(contentsOf: app.url.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
        app.privilegedTools = (info?["SMPrivilegedExecutables"] as? [String: Any]).map { Array($0.keys) } ?? []
        app.innerIDs = innerIDs(app)
        app.groups = groups(app.url)
        return AppLeftovers.find(for: app, library: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library"),
                                 systemLibrary: URL(fileURLWithPath: "/Library"))
    }

    /// Another copy would lose its settings along with this one.
    static func hasOtherCopy(_ app: RemovableApp) -> Bool {
        guard let id = app.bundleID else { return false }
        return NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id).contains {
            let path = $0.resolvingSymlinksInPath().path
            return path != app.url.path && !path.contains("/.Trash/") && FileManager.default.fileExists(atPath: path)
        }
    }

    static func size(_ url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        func one(_ url: URL) -> Int64 {
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { return 0 }
            return Int64(values.totalFileAllocatedSize ?? 0)
        }
        var total = one(url)
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys))
        while let file = files?.nextObject() as? URL {
            if Task.isCancelled { break }
            total += one(file)
        }
        return total
    }

    private static func innerIDs(_ app: RemovableApp) -> [String] {
        guard let own = app.bundleID?.lowercased() else { return [] }
        var ids: Set<String> = []
        for folder in ["PlugIns", "Extensions", "XPCServices", "Library/LoginItems", "Helpers", "Frameworks", "MacOS"] {
            for url in contents(app.url.appendingPathComponent("Contents/" + folder)) where ["app", "appex", "xpc"].contains(url.pathExtension) {
                let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
                if let id = info?["CFBundleIdentifier"] as? String, id.lowercased().hasPrefix(own + ".") { ids.insert(id) }
            }
        }
        return Array(ids)
    }

    private static func groups(_ url: URL) -> [String] {
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let entitlements = (info as? [String: Any])?[kSecCodeInfoEntitlementsDict as String] as? [String: Any] else { return [] }
        return entitlements["com.apple.security.application-groups"] as? [String] ?? []
    }

    // MARK: Removing

    @MainActor static func running(_ app: RemovableApp) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.resolvingSymlinksInPath().path == app.url.path }
    }

    /// Everything goes to the Trash, so all of it can be put back.
    @MainActor static func remove(_ app: RemovableApp, with files: [URL]) async -> Outcome {
        // Asks nicely, so unsaved work still gets its question.
        running(app).forEach { $0.terminate() }
        for _ in 0..<60 where !running(app).isEmpty { try? await Task.sleep(nanoseconds: 250_000_000) }
        guard running(app).isEmpty else { return .stillRunning }
        return await Task.detached(priority: .userInitiated) {
            // The app first: if that is cancelled, its settings must stay.
            trash([app.url])
            guard !exists(app.url) else { return .appStayed }
            for file in files where file.path.contains("/LaunchAgents/") {
                run("/bin/launchctl", ["bootout", "gui/\(getuid())", file.path])
            }
            trash(files)
            return .removed(leftBehind: files.filter(exists))
        }.value
    }

    /// Finder can ask for an administrator's password and offers "Put Back".
    private static func trash(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        run("/usr/bin/osascript", ["-e", """
        on run argv
            repeat with p in argv
                try
                    set f to POSIX file p as alias
                    with timeout of 600 seconds
                        tell application "Finder" to delete f
                    end timeout
                end try
            end repeat
        end run
        """] + urls.map(\.path))
        // Without permission to use Finder.
        for url in urls where exists(url) { try? FileManager.default.trashItem(at: url, resultingItemURL: nil) }
    }

    private static func exists(_ url: URL) -> Bool { (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil }

    private static func run(_ tool: String, _ arguments: [String]) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: tool)
        task.arguments = arguments
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return }
        task.waitUntilExit()
    }
}

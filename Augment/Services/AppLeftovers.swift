import Foundation

/// An app that can be removed, and how to recognise its files.
struct RemovableApp: Identifiable, Equatable {
    let url: URL
    let name: String
    let version: String
    let bundleID: String?
    /// Helpers and extensions inside the app whose ids start with its own.
    var innerIDs: [String] = []
    var groups: [String] = []
    var privilegedTools: [String] = []

    var id: String { url.path }
}

/// One file or folder an app left outside its bundle.
struct Leftover: Identifiable, Equatable {
    enum Confidence: Equatable {
        /// Carries the app's own id.
        case certain
        /// Same name, or shared with the maker's other apps; the user decides.
        case possible
        /// Belongs to the whole Mac, which needs an administrator.
        case system
    }

    let url: URL
    let confidence: Confidence
    var id: String { url.path }
    /// macOS asks the user before an app may look inside these.
    var isProtected: Bool { url.path.contains("/Library/Containers/") || url.path.contains("/Library/Group Containers/") }
}

/// Finds what an app keeps outside its bundle. Only ever matches whole names,
/// so "com.google.Chrome" never picks up "com.google.Chrome.canary".
enum AppLeftovers {
    static func find(for app: RemovableApp, library: URL, systemLibrary: URL) -> [Leftover] {
        var result: [Leftover] = []
        func add(_ url: URL, _ confidence: Leftover.Confidence) {
            if !result.contains(where: { $0.url.path == url.path }) { result.append(Leftover(url: url, confidence: confidence)) }
        }
        func each(_ folder: URL, _ body: (URL, String) -> Void) {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in names.sorted() { body(folder.appendingPathComponent(name), name.lowercased()) }
        }

        let ids = Set(([app.bundleID].compactMap { $0 } + app.innerIDs).map { $0.lowercased() })
        if !ids.isEmpty {
            let endings = ["", ".plist", ".savedstate", ".binarycookies", ".shipit"]
            let exact = Set(ids.flatMap { id in endings.map { id + $0 } })
            for folder in ["Application Support", "Caches", "Preferences", "Containers", "Saved Application State", "HTTPStorages",
                           "WebKit", "Logs", "Application Scripts", "Cookies", "LaunchAgents"] {
                each(library.appendingPathComponent(folder)) { url, name in if exact.contains(name) { add(url, .certain) } }
            }
            each(library.appendingPathComponent("Preferences/ByHost")) { url, name in
                if ids.contains(where: { isByHost(name, of: $0) }) { add(url, .certain) }
            }
        }
        each(library.appendingPathComponent("LaunchAgents")) { url, _ in if starts(url, app.url) { add(url, .certain) } }

        let groups = Set(app.groups.map { $0.lowercased() })
        each(library.appendingPathComponent("Group Containers")) { url, name in if groups.contains(name) { add(url, .possible) } }
        let appName = app.name.lowercased()
        if appName.count > 1 {
            for folder in ["Application Support", "Caches", "Logs"] {
                each(library.appendingPathComponent(folder)) { url, name in if name == appName { add(url, .possible) } }
            }
        }

        for folder in ["LaunchDaemons", "LaunchAgents"] {
            each(systemLibrary.appendingPathComponent(folder)) { url, name in
                if ids.contains(where: { name == $0 + ".plist" }) || starts(url, app.url) { add(url, .system) }
            }
        }
        let tools = Set(app.privilegedTools.map { $0.lowercased() })
        each(systemLibrary.appendingPathComponent("PrivilegedHelperTools")) { url, name in if tools.contains(name) { add(url, .system) } }
        return result
    }

    /// "id.<hardware UUID>.plist", nothing looser.
    static func isByHost(_ name: String, of id: String) -> Bool {
        guard name.hasPrefix(id + "."), name.hasSuffix(".plist") else { return false }
        return UUID(uuidString: String(name.dropFirst(id.count + 1).dropLast(6))) != nil
    }

    /// Whether a launch agent runs something inside the app.
    private static func starts(_ agent: URL, _ app: URL) -> Bool {
        guard agent.pathExtension == "plist", let info = NSDictionary(contentsOf: agent) else { return false }
        let program = info["Program"] as? String ?? (info["ProgramArguments"] as? [String])?.first
        return program?.hasPrefix(app.path + "/") == true
    }

    /// Apps that macOS needs, or that can't be removed from here.
    static func isRemovable(path: String, bundleID: String?, own: String?) -> Bool {
        guard path.hasSuffix(".app"), !path.hasPrefix("/System/"), !path.contains("/.Trash/") else { return false }
        // An app inside another app isn't one of its own.
        guard !(path as NSString).deletingLastPathComponent.contains(".app/") else { return false }
        return bundleID == nil || bundleID != own
    }
}

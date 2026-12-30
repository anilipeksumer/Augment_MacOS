import Foundation

/// Something macOS starts on its own in the background.
struct BackgroundItem: Identifiable, Equatable {
    let file: URL
    let label: String
    let name: String
    /// The app it belongs to, for its icon.
    let app: String?
    /// Its program is gone; nothing starts any more.
    let isLeftover: Bool
    /// In the user's own Library. Others need an administrator.
    let isOwn: Bool
    var isOn: Bool
    var id: String { file.path }
}

enum LoginItems {
    static func item(_ file: URL, info: [String: Any], isOwn: Bool, off: Set<String>, exists: (String) -> Bool) -> BackgroundItem? {
        guard let label = info["Label"] as? String else { return nil }
        let program = info["Program"] as? String ?? (info["ProgramArguments"] as? [String])?.first ?? ""
        let parts = program.components(separatedBy: "/")
        let app = parts.firstIndex { $0.hasSuffix(".app") }.map { parts[...$0].joined(separator: "/") }
        let name = app.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
            ?? (["", "sh", "bash", "zsh", "open"].contains((program as NSString).lastPathComponent) ? label : (program as NSString).lastPathComponent)
        return BackgroundItem(file: file, label: label, name: name, app: app, isLeftover: program.hasPrefix("/") && !exists(program), isOwn: isOwn,
                              isOn: !off.contains(label) && info["Disabled"] as? Bool != true)
    }

    /// Slow; call off the main thread.
    static func background() -> [BackgroundItem] {
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents")
        let user = off(in: "gui/\(getuid())"), system = off(in: "system")
        return [(home, true, user), (URL(fileURLWithPath: "/Library/LaunchAgents"), false, user), (URL(fileURLWithPath: "/Library/LaunchDaemons"), false, system)]
            .flatMap { folder, isOwn, off in
                ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "plist" }.compactMap { file in
                    (NSDictionary(contentsOf: file) as? [String: Any]).flatMap {
                        item(file, info: $0, isOwn: isOwn, off: off, exists: FileManager.default.fileExists(atPath:))
                    }
                }
            }
            .sorted { ($0.isOwn ? 0 : 1, $0.name.lowercased()) < ($1.isOwn ? 0 : 1, $1.name.lowercased()) }
    }

    /// macOS remembers this itself, and the file isn't changed.
    static func set(_ item: BackgroundItem, on: Bool) {
        guard item.isOwn else { return }
        let domain = "gui/\(getuid())"
        if on {
            run("/bin/launchctl", ["enable", "\(domain)/\(item.label)"])
            run("/bin/launchctl", ["bootstrap", domain, item.file.path])
        } else {
            run("/bin/launchctl", ["disable", "\(domain)/\(item.label)"])
            run("/bin/launchctl", ["bootout", "\(domain)/\(item.label)"])
        }
    }

    private static func off(in domain: String) -> Set<String> { parseOff(run("/bin/launchctl", ["print-disabled", domain])) }

    /// Lines such as `"com.example.agent" => disabled`; older macOS: `=> true`.
    static func parseOff(_ text: String) -> Set<String> {
        Set(text.split(separator: "\n").compactMap { line in
            let parts = line.components(separatedBy: "\"")
            guard parts.count == 3, parts[2].contains("=> disabled") || parts[2].contains("=> true") else { return nil }
            return parts[1]
        })
    }

    @discardableResult
    private static func run(_ tool: String, _ arguments: [String]) -> String {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: tool)
        task.arguments = arguments
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

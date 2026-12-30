import AppKit
import Foundation

enum BrowserMediaProvider {
    private static let artworkLock = NSLock()
    private static var artworkByURL: [String: NSImage] = [:]
    private static var artworkRequests = Set<String>()
    static let browserIDs: [(String, String)] = [
        ("com.apple.Safari", "safari"),
        ("com.google.Chrome", "chrome"),
        ("company.thebrowser.Browser", "arc"),
        ("com.microsoft.edgemac", "edge"),
        ("com.brave.Browser", "brave"),
    ]

    static var bundleIDs: [String] {
        browserIDs.map(\.0)
    }

    static let mediaTitleNeedles = [
        "YouTube", "Netflix", "Twitch", "Disney", "Prime Video", "Spotify", "Apple Music", "YouTube Music",
    ]

    static func isBrowser(bundleID: String) -> Bool {
        bundleIDs.contains(bundleID)
    }

    static func sources(onArtworkUpdate: @escaping ArtworkCache.ArtworkUpdate) -> [MediaInfo] {
        browserIDs.compactMap { bid, kind in
            script(bundleID: bid, kind: kind, onArtworkUpdate: onArtworkUpdate)
        }
    }

    // MARK: - Tabs

    private struct Tab {
        let window: String
        /// Chrome's tab id. Safari has none, so its tabs are found by address.
        let id: String?
        let title: String
        let url: String
        let isActive: Bool

        var isKnownMedia: Bool {
            let host = URL(string: url)?.host?.lowercased() ?? ""
            return mediaHosts.contains { host == $0 || host.hasSuffix("." + $0) }
        }
    }

    private static let mediaHosts = [
        "youtube.com", "netflix.com", "twitch.tv", "disneyplus.com", "primevideo.com", "spotify.com",
        "music.apple.com", "soundcloud.com", "vimeo.com", "max.com", "deezer.com", "tidal.com",
    ]

    /// The tab each browser's media was last found in; buttons act on it even
    /// when another tab is in front.
    private static let targetLock = NSLock()
    private static var targets: [String: Tab] = [:]
    /// Browsers heard playing since launch, so a paused one can be resumed.
    private static var heard = Set<String>()

    private static func wasHeard(_ bundleID: String, now: Bool) -> Bool {
        targetLock.lock(); defer { targetLock.unlock() }
        if now { heard.insert(bundleID) }
        return heard.contains(bundleID)
    }

    private static func target(_ bundleID: String) -> Tab? {
        targetLock.lock(); defer { targetLock.unlock() }
        return targets[bundleID]
    }

    private static func setTarget(_ tab: Tab?, _ bundleID: String) {
        targetLock.lock(); defer { targetLock.unlock() }
        targets[bundleID] = tab
    }

    private static func tabs(of bundleID: String) -> [Tab]? {
        let safari = bundleID == "com.apple.Safari"
        let active = safari ? "(index of current tab of w)" : "(active tab index of w)"
        // Safari has no tab ids; the addresses keep the lists the same length.
        let ids = safari ? "URL" : "id"
        let title = safari ? "name" : "title"
        let source = """
        set us to character id 31
        set gs to character id 29
        set fs to character id 28
        set AppleScript's text item delimiters to us
        set out to ""
        tell application id "\(bundleID)"
            repeat with w in windows
                try
                    set out to out & (id of w) & gs & \(active) & gs & ((\(ids) of tabs of w) as text) & gs & ((\(title) of tabs of w) as text) & gs & ((URL of tabs of w) as text) & fs
                end try
            end repeat
        end tell
        return out
        """
        guard let raw = MediaScriptRunner.string(source) else { return nil }
        return raw.components(separatedBy: "\u{1C}").flatMap { window -> [Tab] in
            let fields = window.components(separatedBy: "\u{1D}")
            guard fields.count == 5 else { return [] }
            let lists = fields[2...].map { $0.components(separatedBy: "\u{1F}") }
            guard lists[0].count == lists[1].count, lists[1].count == lists[2].count else { return [] }
            return lists[0].indices.map { i in
                Tab(window: fields[0], id: safari ? nil : lists[0][i], title: lists[1][i], url: lists[2][i],
                    isActive: Int(fields[1]) == i + 1)
            }
        }
    }

    // MARK: - JavaScript

    private enum Reply {
        case value(String)
        case failed
    }

    /// The element to show and control: whatever plays, else what was paused.
    private static let findMedia = """
    var a=Array.from(document.querySelectorAll('video,audio')).filter(function(x){return x.readyState>0});\
    var v=a.find(function(x){return !x.paused&&!x.muted})||a.find(function(x){return !x.paused&&!x.loop})\
    ||a.find(function(x){return x.currentTime>0});
    """

    static let probeScript = "(function(){\(findMedia)return v?(v.paused?'0':'1')+'|'+(isFinite(v.duration)?v.duration:0)+'|'+v.currentTime:'none';})()"

    static func controlScript(_ command: String) -> String? {
        let action: String
        switch command {
        case "play": action = "if(v){v.play();}"
        case "pause": action = "if(v){v.pause();}"
        case "playpause": action = "if(v){if(v.paused){v.play();}else{v.pause();}}"
        case "seek_backward": action = "if(v){v.currentTime=Math.max(0,v.currentTime-10);}"
        case "seek_forward": action = "if(v){v.currentTime=Math.min(v.duration||1e9,v.currentTime+10);}"
        case "next track":
            action = "var b=document.querySelector('.ytp-next-button,ytmusic-player-bar .next-button,[data-testid=control-button-skip-forward]');if(b){b.click();}"
        case "previous track":
            action = "var b=document.querySelector('.ytp-prev-button,ytmusic-player-bar .previous-button,[data-testid=control-button-skip-back]');"
                + "if(b&&b.offsetParent&&b.getAttribute('aria-disabled')!='true'){b.click();}else if(v){v.currentTime=0;}"
        default: return nil
        }
        return "(function(){\(findMedia)\(action)return 'ok';})()"
    }

    private static func run(_ javaScript: String, in tab: Tab, bundleID: String) -> Reply {
        let call: String
        if let id = tab.id {
            call = """
            tell application id "\(bundleID)" to set r to execute (tab id "\(id)" of window id "\(tab.window)") javascript "\(javaScript)"
            return r as text
            """
        } else {
            let url = tab.url.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            call = """
            tell application id "\(bundleID)"
                set t to first tab of window id \(tab.window) whose URL is "\(url)"
                set r to do JavaScript "\(javaScript)" in t
            end tell
            return r as text
            """
        }
        guard let text = MediaScriptRunner.string(call) else { return .failed }
        return .value(text)
    }

    /// Whether the browser runs scripts for Augment at all.
    static func acceptsScripts(_ bundleID: String) -> Bool {
        guard let tab = (tabs(of: bundleID) ?? []).filter({ $0.url.hasPrefix("http") }).max(by: { !$0.isActive && $1.isActive }) else { return false }
        if case .value = run("'ok'", in: tab, bundleID: bundleID) { return true }
        return false
    }

    static func control(command: String, bundleID: String) {
        guard let script = controlScript(command), let tab = target(bundleID) else { return }
        _ = run(script, in: tab, bundleID: bundleID)
    }

    static func seek(to time: Double, bundleID: String) {
        guard let tab = target(bundleID) else { return }
        _ = run("(function(){\(findMedia)if(v){v.currentTime=\(time);}return 'ok';})()", in: tab, bundleID: bundleID)
    }

    // MARK: - Reading

    private static func script(
        bundleID: String,
        kind: String,
        onArtworkUpdate: @escaping ArtworkCache.ArtworkUpdate
    ) -> MediaInfo? {
        guard MediaAccess.isAllowed(bundleID), let tabs = tabs(of: bundleID), !tabs.isEmpty else { return nil }
        let audible = AudioActivity.isAudible(bundleID: bundleID)
        let last = target(bundleID)

        // Where media was last, then known media sites, then what's in front.
        // Other tabs are only searched when sound comes from one of them.
        func rank(_ tab: Tab) -> Int {
            if let last, tab.window == last.window, tab.id == last.id, tab.id != nil || tab.url == last.url { return 0 }
            if tab.isKnownMedia { return tab.isActive ? 1 : 2 }
            return tab.isActive ? 3 : 4
        }
        let ranked = tabs.map { (rank($0), $0) }.sorted { $0.0 < $1.0 }
        let candidates = ranked.filter { $0.0 < 4 }.prefix(8) + (audible == true ? ranked.filter { $0.0 == 4 }.prefix(16) : [])

        var paused: (Tab, [String])?
        var answered = false
        let deadline = Date().addingTimeInterval(2)
        for (_, tab) in candidates where Date() < deadline {
            guard case .value(let text) = run(probeScript, in: tab, bundleID: bundleID) else {
                // The browser refuses scripts altogether: no point asking more.
                if !answered && tab.url.hasPrefix("http") { break }
                continue
            }
            answered = true
            let state = text.components(separatedBy: "|")
            guard state.count == 3 else { continue }
            if state[0] == "1" { return info(tab, state, bundleID: bundleID, onArtworkUpdate) }
            if paused == nil { paused = (tab, state) }
        }
        if let paused { return info(paused.0, paused.1, bundleID: bundleID, onArtworkUpdate) }
        if answered { setTarget(nil, bundleID); return nil }

        // Scripts are switched off in this browser. Say what we can see.
        let known = ranked.first { $0.1.isKnownMedia }?.1
        let heard = wasHeard(bundleID, now: audible == true)
        guard audible == true || (known != nil && (audible == nil || heard)) else { return nil }
        setTarget(nil, bundleID)
        return MediaInfoFactory.make(
            bundleID: bundleID,
            title: known?.title ?? MediaInfoFactory.displayName(forBundleID: bundleID) ?? "Web",
            subtitle: known.map { mediaServiceName(for: $0.title) } ?? "Web",
            playing: audible ?? true,
            art: known.flatMap { browserArtwork(pageURL: $0.url, bundleID: bundleID, title: $0.title, onUpdate: onArtworkUpdate) },
            isJSDisabled: true
        )
    }

    private static func info(_ tab: Tab, _ state: [String], bundleID: String,
                             _ onArtworkUpdate: @escaping ArtworkCache.ArtworkUpdate) -> MediaInfo {
        setTarget(tab, bundleID)
        let duration = MediaInfoFactory.parseDouble(state[1]) ?? 0
        let elapsed = MediaInfoFactory.parseDouble(state[2]) ?? 0
        return MediaInfoFactory.make(
            bundleID: bundleID,
            title: tab.title,
            subtitle: mediaServiceName(for: tab.title),
            playing: state[0] == "1",
            duration: duration > 0 ? duration : nil,
            elapsedTime: elapsed > 0 ? elapsed : nil,
            art: browserArtwork(pageURL: tab.url, bundleID: bundleID, title: tab.title, onUpdate: onArtworkUpdate)
        )
    }

    private static func browserArtwork(
        pageURL: String,
        bundleID: String,
        title: String,
        onUpdate: @escaping ArtworkCache.ArtworkUpdate
    ) -> NSImage? {
        guard let thumbnailURL = youtubeThumbnailURL(from: pageURL) else { return nil }
        let key = thumbnailURL.absoluteString
        artworkLock.lock()
        if let cached = artworkByURL[key] {
            artworkLock.unlock()
            return cached
        }
        let shouldFetch = artworkRequests.insert(key).inserted
        artworkLock.unlock()
        guard shouldFetch else { return nil }

        var request = URLRequest(url: thumbnailURL)
        request.timeoutInterval = 8
        OwnTraffic.session.dataTask(with: request) { data, response, _ in
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let data,
                  let image = NSImage(data: data) else {
                artworkLock.lock()
                artworkRequests.remove(key)
                artworkLock.unlock()
                return
            }
            artworkLock.lock()
            artworkByURL[key] = image
            artworkRequests.remove(key)
            if artworkByURL.count > 24, let oldest = artworkByURL.keys.first {
                artworkByURL.removeValue(forKey: oldest)
            }
            artworkLock.unlock()
            DispatchQueue.main.async {
                onUpdate(bundleID, title, image)
            }
        }.resume()
        return nil
    }

    private static func youtubeThumbnailURL(from pageURL: String) -> URL? {
        guard let url = URL(string: pageURL),
              let host = url.host?.lowercased() else { return nil }
        let videoID: String?
        if host == "youtu.be" {
            videoID = url.pathComponents.dropFirst().first
        } else if host.hasSuffix("youtube.com") {
            if url.path == "/watch" {
                videoID = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "v" })?.value
            } else if url.pathComponents.count > 2,
                      ["shorts", "embed"].contains(url.pathComponents[1]) {
                videoID = url.pathComponents[2]
            } else {
                videoID = nil
            }
        } else {
            videoID = nil
        }
        guard let videoID, !videoID.isEmpty else { return nil }
        return URL(string: "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg")
    }

    private static func mediaServiceName(for title: String) -> String {
        mediaTitleNeedles.first(where: {
            title.localizedCaseInsensitiveContains($0)
        }) ?? "Web Media"
    }
}

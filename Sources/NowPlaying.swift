import AppKit

struct Track {
    var title, artist, album, artworkURL, source: String
    var duration, position: Double
    var playing: Bool
    var lyrics = ""  // as shown by the player itself, when it shows any
    var albumKey: String { (album.isEmpty ? title : album) + "\u{1}" + artist }  // singles and videos have no album
    var progress: Double { duration > 0 ? min(max(position / duration, 0), 1) : 0 }
}

struct Cover: Codable { let key: String; let data: Data }

/// Records that have left the turntable, newest first. Never contains the one now on it.
func shelve(_ history: [Cover], old: Cover?, new: Cover) -> [Cover] {
    var h = history.filter { $0.key != new.key && $0.key != old?.key }
    if let old, old.key != new.key { h.insert(old, at: 0) }
    return Array(h.prefix(3))
}

// AppleScript rather than MediaRemote: the system Now Playing API is closed to third-party apps since macOS 15.4.
// A query blocks while macOS shows its permission prompt or a player hangs, so none may run on the main thread.
// NSAppleScript is not thread-safe: every script runs on the one serial `queue`.
final class Players {
    private static let apps = [("Spotify", "com.spotify.client"), ("Music", "com.apple.Music")]
    private let queue = DispatchQueue(label: "vinyl.players")
    private var scripts: [String: NSAppleScript] = [:]
    private(set) var denied = false
    private(set) var browserBlocked = false

    private func run(_ source: String) -> NSAppleEventDescriptor? {
        let script = scripts[source] ?? NSAppleScript(source: source)!
        scripts[source] = script
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if error?[NSAppleScript.errorNumber] as? Int == -1743 { denied = true }
        if (error?[NSAppleScript.errorMessage] as? String)?.contains("JavaScript") == true { browserBlocked = true }
        return error == nil ? result : nil
    }

    private func read(_ name: String, _ id: String) -> Track? {
        // Asking a closed app via AppleScript would launch it.
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else { return nil }
        let duration = name == "Spotify" ? "(duration of current track) / 1000" : "duration of current track"
        let url = name == "Spotify" ? "artwork url of current track" : "\"\""
        guard
            let r = run(
                """
                tell application id "\(id)" to return {player state as text, name of current track, ¬
                artist of current track, album of current track, \(duration), player position, \(url)}
                """), r.numberOfItems == 7
        else { return nil }
        func s(_ i: Int) -> String { r.atIndex(i)?.stringValue ?? "" }
        func d(_ i: Int) -> Double { r.atIndex(i)?.doubleValue ?? 0 }
        return Track(
            title: s(2), artist: s(3), album: s(4), artworkURL: s(7), source: name,
            duration: d(5), position: d(6), playing: s(1) == "playing")
    }

    private static let chromium = [
        ("Chrome", "com.google.Chrome"), ("Brave", "com.brave.Browser"),
        ("Edge", "com.microsoft.edgemac"),
    ]
    private static let safari = ("Safari", "com.apple.Safari")

    /// The page script runs only on these sites; no other tab is touched.
    private static let hosts = [
        "music.youtube.com", "soundcloud.com", "open.spotify.com", "music.apple.com", "listen.tidal.com",
        "www.deezer.com",
    ]

    /// AppleScript for "this tab is one of the music sites", given its URL `u` and host `h`. The host is compared
    /// whole: a site name elsewhere in an address must not count.
    static let siteTest =
        (hosts.map { "h is \"\($0)\"" }
        + ["h ends with \".bandcamp.com\"", "u starts with \"https://www.youtube.com/watch\""])
        .joined(separator: " or ")

    /// The page's own Media Session metadata, which is what the browser hands to Now Playing.
    /// No double quotes or backslashes: it is embedded in an AppleScript string.
    private static let pageScript = [
        "(()=>{const s=navigator.mediaSession,m=s&&s.metadata;if(!m||!m.title)return '';",
        "const all=[...document.querySelectorAll('video,audio')],v=all.find(e=>!e.paused)||all[0];",
        "const art=m.artwork&&m.artwork.length?m.artwork[m.artwork.length-1].src:'';",
        // The words, where the site has them open: Spotify's lyrics view, YouTube Music's lyrics tab.
        "const sp=[...document.querySelectorAll('[data-testid=lyrics-line]')].map(e=>e.textContent)",
        ".join(String.fromCharCode(10));",
        "const yt=document.querySelector('ytmusic-tab-renderer ytmusic-description-shelf-renderer .description');",
        "const words=sp||(yt?yt.textContent:'');",
        "return JSON.stringify({title:m.title,artist:m.artist||'',album:m.album||'',art:art,",
        "duration:v&&isFinite(v.duration)?v.duration:0,position:v?v.currentTime:0,",
        "playing:v?!v.paused:s.playbackState==='playing',lyrics:words})})()",
    ].joined()

    static func browserScript(_ id: String) -> String {
        let call =
            id == Self.safari.1
            ? "do JavaScript \"\(Self.pageScript)\" in t"
            : "execute t javascript \"\(Self.pageScript)\""
        return """
            tell application id "\(id)"
                set held to ""
                set AppleScript's text item delimiters to "/"
                repeat with w in windows
                    repeat with t in tabs of w
                        set u to URL of t
                        if u is not missing value and u starts with "https://" then
                            set h to text item 3 of u
                            if \(Self.siteTest) then
                                set r to \(call)
                                if r is not missing value and r is not "" then
                                    if r contains "playing\\":true" then return r as text
                                    if held is "" then set held to r as text
                                end if
                            end if
                        end if
                    end repeat
                end repeat
                return held
            end tell
            """
    }

    private func readBrowser(_ name: String, _ id: String) -> Track? {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else { return nil }
        let json = run(Self.browserScript(id))?.stringValue
        return json.flatMap { Self.parse($0, source: name) }
    }

    static func parse(_ json: String, source: String) -> Track? {
        guard let o = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
            let title = o["title"] as? String, !title.isEmpty
        else { return nil }
        // Whatever the page says is cut to size: it is drawn, stored and counted with.
        func s(_ k: String, _ limit: Int = 300) -> String { String((o[k] as? String ?? "").prefix(limit)) }
        func d(_ k: String) -> Double {
            let v = o[k] as? Double ?? 0
            return v.isFinite ? min(max(v, 0), 86_400) : 0
        }
        return Track(
            title: String(title.prefix(300)), artist: s("artist"), album: s("album"), artworkURL: s("art", 4000),
            source: source,
            duration: d("duration"), position: d("position"), playing: o["playing"] as? Bool ?? false,
            lyrics: s("lyrics", 20_000))
    }

    struct State { let track: Track?; let denied, browserBlocked: Bool }

    /// Asks the players in the background and reports on the main thread.
    func current(browsers: Bool, done: @escaping (State) -> Void) {
        queue.async {
            let track = self.query(browsers: browsers)
            let state = State(track: track, denied: self.denied, browserBlocked: self.browserBlocked)
            DispatchQueue.main.async { done(state) }
        }
    }

    /// Whichever player is playing wins; otherwise whichever has a paused track.
    private func query(browsers: Bool) -> Track? {
        denied = false
        browserBlocked = false
        var tracks = Self.apps.compactMap { read($0.0, $0.1) }
        // Browsers are only asked when neither app is playing.
        if browsers && !tracks.contains(where: \.playing) {
            tracks += (Self.chromium + [Self.safari]).compactMap { readBrowser($0.0, $0.1) }
        }
        return tracks.first { $0.playing } ?? tracks.first
    }

    /// Whether `data` is a picture of ordinary size. A small file can claim to be an enormous one.
    static func isCover(_ data: Data) -> Bool {
        guard data.count <= 10_000_000, let source = CGImageSourceCreateWithData(data as CFData, nil),
            let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = p[kCGImagePropertyPixelWidth] as? Int, let height = p[kCGImagePropertyPixelHeight] as? Int
        else { return false }
        return width > 0 && height > 0 && width <= 20_000_000 / height
    }

    func artwork(for track: Track, done: @escaping (Data) -> Void) {
        let accept = { (data: Data) in if Self.isCover(data) { done(data) } }
        if let url = URL(string: track.artworkURL), url.scheme == "https" {
            fetch(url, accept)
        } else if track.source == "Music" {
            queue.async {
                let d = self.run(
                    "tell application id \"com.apple.Music\" to return data of artwork 1 of current track")?.data
                DispatchQueue.main.async {
                    if let d, Self.isCover(d) { done(d) } else { self.lookUp(track, done: accept) }
                }
            }
        } else {
            lookUp(track, done: accept)
        }
    }

    private func lookUp(_ track: Track, done: @escaping (Data) -> Void) {
        // Music often exposes no artwork for streamed tracks; look it up in Apple's public catalogue.
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [
            .init(name: "term", value: "\(track.artist) \(track.album)"),
            .init(name: "entity", value: "album"), .init(name: "limit", value: "1"),
        ]
        fetch(c.url!) { [weak self] json in
            let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any]
            let hit = (root?["results"] as? [[String: Any]])?.first?["artworkUrl100"] as? String
            if let hit, let url = URL(string: hit.replacingOccurrences(of: "100x100", with: "600x600")) {
                self?.fetch(url, done)
            }
        }
    }

    /// The words from whatever is playing the song, if it has them; otherwise from lrclib.net, which is told
    /// the song's title, artist, album and length.
    func lyrics(for track: Track, done: @escaping (Lyrics?) -> Void) {
        if let own = Lyrics(plain: track.lyrics) { return done(own) }
        guard track.source == "Music" else { return search(track, done: done) }  // Spotify's app shares none
        queue.async {
            let text = self.run("tell application id \"com.apple.Music\" to return lyrics of current track")?
                .stringValue
            DispatchQueue.main.async {
                if let own = Lyrics(plain: text ?? "") { done(own) } else { self.search(track, done: done) }
            }
        }
    }

    private func search(_ track: Track, done: @escaping (Lyrics?) -> Void) {
        func url(_ path: String, _ items: [String: String]) -> URL {
            var c = URLComponents(string: "https://lrclib.net/api/\(path)")!
            c.queryItems = items.filter { !$0.value.isEmpty }.map { URLQueryItem(name: $0.key, value: $0.value) }
            return c.url!
        }
        func words(_ entry: [String: Any]?) -> Lyrics? {
            (entry?["syncedLyrics"] as? String).flatMap { Lyrics(lrc: $0) }
                ?? (entry?["plainLyrics"] as? String).flatMap { Lyrics(plain: $0) }
                ?? (entry?["instrumental"] as? Bool == true ? Lyrics(plain: "Instrumental") : nil)
        }
        let song = ["track_name": track.title, "artist_name": track.artist]
        var exact = song
        exact["album_name"] = track.album
        if track.duration > 0 { exact["duration"] = String(Int(track.duration.rounded())) }
        fetch(
            url("get", exact), { done(words(try? JSONSerialization.jsonObject(with: $0) as? [String: Any])) },
            failed: { [weak self] in
                // No exact match: take the closest in length, preferring timed words.
                self?.fetch(
                    url("search", song),
                    { data in
                        let all = (try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
                        let near = all.filter {
                            track.duration <= 0 || abs(($0["duration"] as? Double ?? 0) - track.duration) < 4
                        }
                        done(words(near.first { $0["syncedLyrics"] is String } ?? near.first))
                    }, failed: { done(nil) })
            })
    }

    /// HTTPS only, and nothing outsize.
    private func fetch(_ url: URL, _ done: @escaping (Data) -> Void, failed: (() -> Void)? = nil) {
        guard url.scheme == "https" else {
            failed?()
            return
        }
        URLSession.shared.dataTask(with: url) { data, response, _ in
            guard let data, data.count <= 10_000_000, (response as? HTTPURLResponse)?.statusCode == 200 else {
                DispatchQueue.main.async { failed?() }
                return
            }
            DispatchQueue.main.async { done(data) }
        }.resume()
    }
}

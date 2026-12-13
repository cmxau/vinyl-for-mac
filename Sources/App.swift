// The menu bar app: what it listens to, when it wakes, and what it puts on screen.
import AppKit

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let players = Players()
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
    let card = Card()
    var stage: Stage!
    let lock = LockScreen()
    let updater = Updater()
    lazy var settings = Settings(updater: updater) { [weak self] in self?.apply(picture: true) }
    var track: Track?
    var current: Cover?
    var history: [Cover] = []
    var loading: String?
    var state = Players.State(track: nil, denied: false, browserBlocked: false)
    var polling = false
    var polled = Date.distantPast
    var timer: Timer?
    var asleep = false
    var stillPending: DispatchWorkItem?
    var words: (song: String, lyrics: Lyrics?, searching: Bool)?
    var sheetShown = ""
    var lineTimer: Timer?

    let store = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Vinyl/covers.plist")

    func applicationDidFinishLaunching(_ note: Notification) {
        // First entry is the record on the turntable.
        if let data = try? Data(contentsOf: store),
            let saved = try? PropertyListDecoder().decode([Cover].self, from: data)
        {
            current = saved.first
            history = Array(saved.dropFirst())
        }

        status.button?.image = menuBarIcon()
        status.menu = NSMenu()
        status.menu?.delegate = self

        // Sits above the wallpaper, below desktop icons; clicks pass through.
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        do { stage = try Stage(resources: Bundle.main.resourceURL!) } catch { fatalError("Vinyl: \(error)") }
        let container = NSView()
        window.contentView = container
        container.addSubview(stage.view)
        container.addSubview(card)
        stage.shade = { [weak self] lightness in
            guard let self else { return }
            // Above this, black reads better than white.
            self.card.onLight = (lightness ?? self.wallpaperLightness()) > 0.43
        }

        apply(picture: true)
        refresh()
        layout()
        window.orderFront(nil)

        NotificationCenter.default.addObserver(
            self, selector: #selector(layout),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(occlusion),
            name: NSWindow.didChangeOcclusionStateNotification, object: window)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(focusChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(lockChanged), name: .init(name), object: nil,
                suspensionBehavior: .deliverImmediately)
        }
        for name in ["com.spotify.client.PlaybackStateChanged", "com.apple.Music.playerInfo"] {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(poll),
                name: .init(name), object: nil, suspensionBehavior: .deliverImmediately)
        }
        for (name, selector) in [
            (NSWorkspace.screensDidSleepNotification, #selector(displaySlept)),
            (NSWorkspace.screensDidWakeNotification, #selector(displayWoke)),
            (NSWorkspace.didTerminateApplicationNotification, #selector(poll)),
        ] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: selector, name: name, object: nil)
        }
        updater.start()
        poll()
    }

    // ponytail: main display only; one window per NSScreen if you want it everywhere.
    @objc func layout() {
        guard let screen = NSScreen.screens.first else { return }
        window.setFrame(screen.frame, display: true)
        stage.view.setFrameOrigin(.zero)
        stage.resize(
            to: screen.frame.size, scale: screen.backingScaleFactor, colors: screen.colorSpace?.cgColorSpace)
        card.setFrameOrigin(
            NSPoint(
                x: (screen.frame.width - card.frame.width) / 2,
                y: max(screen.frame.height * 0.13, screen.visibleFrame.minY - screen.frame.minY + 12)))
        stage.watched = card.frame
    }

    /// The lightness of the wallpaper where the card lies, for when the scene lets it show through.
    private func wallpaperLightness() -> Double {
        guard let screen = NSScreen.screens.first, let url = NSWorkspace.shared.desktopImageURL(for: screen),
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 200]
                    as CFDictionary),
            let part = image.cropping(
                to: CGRect(
                    x: CGFloat(image.width) * 0.4, y: CGFloat(image.height) * 0.75,
                    width: CGFloat(image.width) * 0.2, height: CGFloat(image.height) * 0.15))
        else { return 0 }
        var grey: UInt8 = 0
        CGContext(
            data: &grey, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue)?
            .draw(part, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Double(grey) / 255
    }

    // Nothing runs while every bit of desktop is covered or the display is asleep.
    @objc func occlusion() {
        // Locked, the scene is on the lock screen, which the desktop window knows nothing about.
        let covered = !lock.showing && !window.occlusionState.contains(.visible)
        let hide = asleep || covered
        guard stage.hidden != hide else { return }
        stage.hidden = hide
        schedule()
        if !hide { poll() }
    }

    @objc func displaySlept() { asleep = true; occlusion() }
    @objc func displayWoke() { asleep = false; occlusion() }

    /// How often to look again. Spotify and Music announce their own changes, so this is only for the rest:
    /// seeking, browsers, the card's progress bar and the time of day. Never while nothing can be seen.
    func schedule() {
        let playing = track?.playing ?? false
        let every: TimeInterval =
            stage.hidden ? 0 : playing && !card.isHidden ? 1 : playing || Settings.browsers ? 3 : 60
        if stage.hidden { lineTimer?.invalidate() }
        guard every != timer?.timeInterval ?? 0 else { return }
        timer?.invalidate()
        timer = nil
        guard every > 0 else { return }
        timer = Timer.scheduledTimer(
            timeInterval: every, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        timer?.tolerance = every / 5
    }

    @objc func tick() {
        // Between queries the position is worked out from the last one.
        guard let t = track, t.playing, t.duration > 0, Date().timeIntervalSince(polled) < 4.5 else { return poll() }
        let progress = min((t.position + Date().timeIntervalSince(polled)) / t.duration, 1)
        card.progress = progress
        stage.play(true, progress: progress)
        showLyrics()
    }

    // MARK: lyrics

    /// Finds the words of the song that is on, once, while the Lyrics scene is up.
    func updateLyrics() {
        guard Settings.lyrics else {
            lineTimer?.invalidate()
            (words, sheetShown) = (nil, "")
            stage.setSheet(nil)
            return
        }
        if let t = track {
            let song = t.title + "\u{1}" + t.artist
            // A browser may show its words only some while after the song has begun.
            let own = words?.song == song && words?.lyrics == nil ? Lyrics(plain: t.lyrics) : nil
            if words?.song != song {
                words = (song, nil, true)
                sheetShown = ""
                players.lyrics(for: t) { [weak self] found in
                    guard let self, self.words?.song == song else { return }
                    self.words = (song, found ?? self.words?.lyrics, false)
                    self.sheetShown = ""
                    self.showLyrics()
                }
            } else if let own {
                words = (song, own, false)
                sheetShown = ""
            }
        } else {
            words = nil
        }
        showLyrics()
    }

    /// Puts the sheet for this moment in the holder, if it differs from what is there, and wakes again when the
    /// next line is due.
    func showLyrics() {
        lineTimer?.invalidate()
        guard Settings.lyrics, !stage.hidden else { return }
        var current: Int?
        var first = 0
        if let t = track, let lyrics = words?.lyrics {
            let position = t.position + (t.playing ? Date().timeIntervalSince(polled) : 0)
            if lyrics.synced {
                let line = lyrics.line(at: position)
                current = line
                if t.playing, line + 1 < lyrics.lines.count {
                    let wait = lyrics.lines[line + 1].time! - position
                    lineTimer = Timer.scheduledTimer(withTimeInterval: max(wait, 0.1) + 0.02, repeats: false) {
                        [weak self] _ in self?.showLyrics()
                    }
                }
            } else if t.duration > 0 {
                // Untimed words move along with the song, a few lines at a time.
                first = max(Int(position / t.duration * Double(lyrics.lines.count)) - 3, 0) / 4 * 4
            }
        }
        let message =
            track == nil ? "Nothing playing" : words?.searching == true ? "Looking for lyrics…" : "No lyrics found"
        let state = "\(words?.song ?? message) \(current ?? -2) \(first) \(message)"
        guard state != sheetShown else { return }
        sheetShown = state
        stage.setSheet(
            Lyrics.sheet(
                title: track?.title ?? "Lyrics", artist: track?.artist ?? "", words?.lyrics, current: current,
                first: first, message: message))
    }

    /// Moves the scene to the lock screen while it is locked (if wanted), and back afterwards.
    @objc func lockChanged() {
        let want = Settings.lockMode == .live && lock.available && LockScreen.screenIsLocked
        guard want != lock.showing, let screen = NSScreen.screens.first else { return }
        if want {
            lock.show(stage.view, on: screen)
            // Always with the room: the still picture underneath has it.
            stage.background = true
            stage.hidden = asleep
        } else {
            lock.hide()
            window.contentView!.addSubview(stage.view, positioned: .below, relativeTo: card)
            stage.background = Settings.background
            layout()
            occlusion()
        }
        focusChanged()
        schedule()
    }

    /// The desktop is in focus when the Finder (or our own Settings) is the app being used.
    @objc func focusChanged() {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let onDesktop = front == nil || front == "com.apple.finder" || front == Bundle.main.bundleIdentifier
        let still = Settings.animateInFocusOnly && !onDesktop && !lock.showing
        if stage.still != still {
            stage.still = still
            schedule()
        }
    }

    func apply(picture: Bool = false) {
        stage.theme = Settings.theme
        stage.player = Settings.player
        stage.background = lock.showing || Settings.background
        card.isHidden = track == nil || !Settings.nowPlaying
        stage.lampBrightness = Settings.lamp
        stage.plants = Settings.plants
        stage.desk = Settings.desk.colour
        stage.wallColour = Settings.wallColour
        focusChanged()
        stage.hour = Settings.hour
        if picture { stage.setPainting(NSImage(contentsOf: Settings.paintingURL)) }
        updateLyrics()
        updateLockScreen()
    }

    @objc func poll() {
        lockChanged()  // also catches a missed notification
        guard !polling else { return }
        polling = true
        players.current(browsers: Settings.browsers) { [weak self] state in
            self?.polling = false
            self?.state = state
            self?.polled = Date()
            self?.update(state.track)
        }
    }

    func update(_ latest: Track?) {
        track = latest
        // Daylight drifts slowly; a redraw every few minutes is plenty.
        if abs(stage.hour - Settings.hour) > 0.08 { stage.hour = Settings.hour }
        if stage.theme != Settings.theme { apply() }  // Dynamic: the day has turned
        if let t = track, current?.key != t.albumKey, loading != t.albumKey {
            loading = t.albumKey
            players.artwork(for: t) { [weak self] data in
                guard let self, self.track?.albumKey == t.albumKey else { self?.loading = nil; return }
                let new = Cover(key: t.albumKey, data: data)
                self.history = shelve(self.history, old: self.current, new: new)
                self.current = new
                self.loading = nil
                self.save()
                self.refresh()
            }
        }
        stage.play(track?.playing ?? false, progress: track?.progress ?? 0)
        updateLyrics()
        card.isHidden = track == nil || !Settings.nowPlaying
        card.title.stringValue = track?.title ?? ""
        card.artist.stringValue = track?.artist ?? ""
        card.progress = track?.progress ?? 0
        schedule()
    }

    func refresh() {
        stage.show(
            current: current.flatMap { NSImage(data: $0.data) },
            previous: history.compactMap { NSImage(data: $0.data) })
        stage.play(track?.playing ?? false, progress: track?.progress ?? 0)
        updateLockScreen()
    }

    // MARK: lock screen
    // macOS offers apps no way to draw on the lock screen, but it shows the wallpaper. So, if asked,
    // the current scene is kept there as a still picture.

    func updateLockScreen() {
        stillPending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.writeStill() }
        stillPending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    func writeStill() {
        let defaults = UserDefaults.standard, workspace = NSWorkspace.shared
        guard let screen = NSScreen.screens.first else { return }
        let folder = store.deletingLastPathComponent()
        guard Settings.lockMode != .off else {
            // Put back what was there before, once.
            if let old = defaults.string(forKey: "previousWallpaper") {
                try? workspace.setDesktopImageURL(URL(fileURLWithPath: old), for: screen, options: [:])
                defaults.removeObject(forKey: "previousWallpaper")
            }
            return
        }
        if defaults.string(forKey: "previousWallpaper") == nil, let old = workspace.desktopImageURL(for: screen),
            !old.path.hasPrefix(folder.path)  // never remember one of our own stills as the thing to go back to
        {
            defaults.set(old.path, forKey: "previousWallpaper")
        }
        let scale = screen.backingScaleFactor
        let image = stage.snapshot(
            width: Int(screen.frame.width * scale), height: Int(screen.frame.height * scale),
            withRoom: true)
        DispatchQueue.global(qos: .utility).async {
            // A new name each time: macOS caches wallpapers by path.
            let url = folder.appendingPathComponent("still-\(Int(Date().timeIntervalSince1970)).jpg")
            guard
                let data = NSBitmapImageRep(cgImage: image).representation(
                    using: .jpeg, properties: [.compressionFactor: 0.92]),
                (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
                (try? data.write(to: url)) != nil
            else { return }
            DispatchQueue.main.async {
                do { try workspace.setDesktopImageURL(url, for: screen, options: [:]) } catch { return }
                let stale =
                    (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
                for file in stale
                where file.lastPathComponent.hasPrefix("still-") && file.lastPathComponent != url.lastPathComponent {
                    try? FileManager.default.removeItem(at: file)
                }
            }
        }
    }

    func save() {
        try? FileManager.default.createDirectory(
            at: store.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? PropertyListEncoder().encode([current].compactMap { $0 } + history).write(to: store, options: .atomic)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func item(_ title: String, _ action: Selector?, on: Bool = false, key: String = "") -> NSMenuItem {
            let i = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            i.target = self
            i.state = on ? .on : .off
            return i
        }
        // Only shown while something is stopping the music from being read.
        if state.browserBlocked { _ = item("Browser: turn on “Allow JavaScript from Apple Events”", nil) }
        if state.denied { _ = item("Allow access to your player…", #selector(openPrivacy)) }
        let desk = item(Settings.Scene.desk.rawValue, nil, on: Settings.scene == .desk)
        desk.submenu = NSMenu()
        for mood in Settings.Mood.allCases {
            let i = desk.submenu!.addItem(withTitle: mood.rawValue, action: #selector(pickMood), keyEquivalent: "")
            i.target = self
            i.state = Settings.scene == .desk && mood == Settings.mood ? .on : .off
            i.representedObject = mood.rawValue
            if mood == .dynamic {
                i.toolTip = Settings.moodNote
                if #available(macOS 14.4, *) { i.subtitle = "Daylight by day, After Hours in the evening" }
            }
        }
        _ = item(Settings.Scene.lyrics.rawValue, #selector(pickLyrics), on: Settings.scene == .lyrics)
        _ = item(Settings.Scene.turntable.rawValue, #selector(pickTurntable), on: Settings.scene == .turntable)
        menu.addItem(.separator())
        _ = item("Settings…", #selector(openSettings), key: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Vinyl", action: #selector(NSApplication.terminate), keyEquivalent: "q")
    }

    /// The app icon reduced to one colour: macOS tints it for the light or dark menu bar.
    func menuBarIcon() -> NSImage {
        let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()
            func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> NSBezierPath {
                NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
            }
            let record = circle(8, 8.5, 7)
            record.lineWidth = 1.4
            record.stroke()
            circle(8, 8.5, 2.2).fill()
            let arm = NSBezierPath()
            arm.move(to: NSPoint(x: 15.8, y: 15.8))
            arm.line(to: NSPoint(x: 15, y: 10))
            arm.line(to: NSPoint(x: 11.8, y: 7))
            arm.lineWidth = 1.5
            arm.lineCapStyle = .round
            arm.lineJoinStyle = .round
            // Clear a gap in the record so the arm reads as lying over it.
            NSGraphicsContext.current?.compositingOperation = .clear
            let gap = arm.copy() as! NSBezierPath
            gap.lineWidth = 3.4
            gap.stroke()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            arm.stroke()
            circle(15.6, 15.6, 1.6).fill()
            return true
        }
        icon.isTemplate = true
        icon.accessibilityDescription = "Vinyl"
        return icon
    }

    @objc func pickMood(_ sender: NSMenuItem) {
        Settings.scene = .desk
        Settings.mood = Settings.Mood(rawValue: sender.representedObject as! String)!
        settings.refresh()
        apply()
    }

    @objc func pickLyrics() {
        Settings.scene = .lyrics
        apply()
        settings.refresh()
    }

    @objc func pickTurntable() {
        Settings.scene = .turntable
        settings.refresh()
        apply()
    }
    @objc func openSettings() { settings.show() }
    @objc func openPrivacy() {
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
    }
}

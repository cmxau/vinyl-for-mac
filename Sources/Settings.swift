import AppKit
import ServiceManagement
import SwiftUI

/// What the user has chosen, and the window they choose it in.
final class Settings: NSObject, NSWindowDelegate {
    static let paintingURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Vinyl/painting")
    private static var defaults: UserDefaults { .standard }

    /// The lamp can be dimmed, never put out.
    static let lampRange: ClosedRange<Float> = 0.25...2
    static var lamp: Float {
        get { max(defaults.object(forKey: "lamp") as? Float ?? 1, lampRange.lowerBound) }
        set { defaults.set(newValue, forKey: "lamp") }
    }
    static var player: Player {
        get { Player(rawValue: defaults.integer(forKey: "player")) ?? .walnut }
        set { defaults.set(newValue.rawValue, forKey: "player") }
    }
    static var browsers: Bool {
        get { defaults.bool(forKey: "browsers") }
        set { defaults.set(newValue, forKey: "browsers") }
    }
    enum LockMode: String, CaseIterable {
        case off, still, live
        var label: String { self == .off ? "Off" : self == .still ? "Still picture" : "Live" }
    }
    static var lockMode: LockMode {
        get {
            if let mode = defaults.string(forKey: "lockMode").flatMap(LockMode.init) { return mode }
            return defaults.bool(forKey: "lockScreen") ? .still : .off  // the earlier on/off setting
        }
        set { defaults.set(newValue.rawValue, forKey: "lockMode") }
    }
    static var nowPlaying: Bool {
        get { defaults.object(forKey: "nowPlaying") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "nowPlaying") }
    }
    static var background: Bool {
        get { defaults.object(forKey: "background") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "background") }
    }
    enum Desk: String, CaseIterable {
        case wood = "Wood", white = "White", black = "Black"
        /// Linear colour, and how much of the wood grain shows through.
        var colour: SIMD4<Float> {
            switch self {
            case .wood: return SIMD4(Settings.linear(0x86665c), 1)
            case .white: return SIMD4(Settings.linear(0xd9d5ce), 0.06)
            case .black: return SIMD4(Settings.linear(0x232325), 0.15)
            }
        }
    }
    enum Wall: String, CaseIterable { case white = "White", gray = "Gray", custom = "Custom" }

    static func linear(_ hex: Int) -> SIMD3<Float> {
        SIMD3<Float>(Float(hex >> 16 & 255), Float(hex >> 8 & 255), Float(hex & 255)).map255ToLinear()
    }
    static var desk: Desk {
        get { defaults.string(forKey: "desk").flatMap(Desk.init) ?? .wood }
        set { defaults.set(newValue.rawValue, forKey: "desk") }
    }
    static var wall: Wall {
        get { defaults.string(forKey: "wall").flatMap(Wall.init) ?? .white }
        set { defaults.set(newValue.rawValue, forKey: "wall") }
    }
    static var customWall: Int {
        get { defaults.object(forKey: "wallHex") as? Int ?? 0x9db4a0 }
        set { defaults.set(newValue, forKey: "wallHex") }
    }
    static var wallColour: SIMD4<Float> {
        SIMD4(linear(wall == .white ? 0xdcb69a : wall == .gray ? 0x9a9a9d : customWall), 0)
    }
    static var plants: Set<Plant> {
        get { defaults.stringArray(forKey: "plants").map { Set($0.compactMap(Plant.init)) } ?? Set(Plant.allCases) }
        set { defaults.set(newValue.map(\.rawValue).sorted(), forKey: "plants") }
    }
    static var autoUpdate: Bool {
        get { defaults.bool(forKey: "autoUpdate") }
        set { defaults.set(newValue, forKey: "autoUpdate") }
    }
    static var animateInFocusOnly: Bool {
        get { defaults.object(forKey: "focusOnly") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "focusOnly") }
    }
    enum Scene: String, CaseIterable { case desk = "Cozy Desk", lyrics = "Lyrics", turntable = "Turntable" }
    enum Mood: String, CaseIterable { case dynamic = "Dynamic", day = "Daylight", evening = "After Hours" }
    static var scene: Scene {
        get {
            if let scene = defaults.string(forKey: "scene").flatMap(Scene.init) { return scene }
            return defaults.string(forKey: "theme") == "Turntable" ? .turntable : .desk  // the earlier setting
        }
        set { defaults.set(newValue.rawValue, forKey: "scene") }
    }
    static var mood: Mood {
        get { defaults.string(forKey: "mood").flatMap(Mood.init) ?? .dynamic }
        set { defaults.set(newValue.rawValue, forKey: "mood") }
    }
    static var dayFrom: Int {
        get { defaults.object(forKey: "dayFrom") as? Int ?? 7 }
        set { defaults.set(newValue, forKey: "dayFrom") }
    }
    static var eveningFrom: Int {
        get { defaults.object(forKey: "eveningFrom") as? Int ?? 18 }
        set { defaults.set(newValue, forKey: "eveningFrom") }
    }
    static var moodNote: String {
        String(
            format: "Dynamic shows Daylight from %02d:00 and switches to After Hours at %02d:00 by itself. "
                + "Pick Daylight or After Hours to keep one all day.", dayFrom, eveningFrom)
    }
    static var lyrics: Bool { scene == .lyrics }
    static var theme: Theme {
        if scene == .turntable { return .turntable }
        let day = mood == .day || (mood == .dynamic && isDaylight(hour, from: dayFrom, to: eveningFrom))
        return day ? .dayTime : .afterHours
    }
    static var followClock: Bool {
        get { defaults.object(forKey: "followClock") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "followClock") }
    }
    static var fixedHour: Double {
        get { defaults.object(forKey: "hour") as? Double ?? 17.5 }
        set { defaults.set(newValue, forKey: "hour") }
    }
    static var hour: Double {
        guard followClock else { return fixedHour }
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        return Double(c.hour ?? 12) + Double(c.minute ?? 0) / 60
    }

    private let changed: () -> Void
    private let model = SettingsModel()
    private var window: NSWindow?
    let updater: Updater

    init(updater: Updater, changed: @escaping () -> Void) {
        self.updater = updater
        self.changed = changed
    }

    /// Shows changes made from the menu in an open window.
    func refresh() { model.objectWillChange.send() }

    func show() {
        if window == nil { build() }
        refresh()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func build() {
        let changed = self.changed, model = self.model
        let apply: () -> Void = {
            model.objectWillChange.send()
            changed()
        }
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        func add(_ title: String, _ symbol: String, height: CGFloat, _ view: some View) {
            let page = NSHostingController(rootView: view.formStyle(.grouped).frame(width: 520, height: height))
            page.title = title
            page.preferredContentSize = NSSize(width: 520, height: height)
            let item = NSTabViewItem(viewController: page)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            tabs.addTabViewItem(item)
        }
        add("General", "gearshape", height: 430, GeneralTab(model: model, changed: apply))
        add("Scene", "record.circle", height: 640, SceneTab(model: model, changed: apply))
        add("About", "info.circle", height: 470, AboutTab(model: model, updater: updater))
        let w = NSWindow(contentViewController: tabs)
        w.styleMask = [.titled, .closable]
        w.toolbarStyle = .preference
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.center()
        window = w
    }

    /// A closed window gives its memory back.
    func windowWillClose(_ notification: Notification) { window = nil }
}

/// The values live in UserDefaults; this only tells the window when to read them again.
final class SettingsModel: ObservableObject {}

private func binding<T>(_ get: @escaping () -> T, _ set: @escaping (T) -> Void, then: @escaping () -> Void)
    -> Binding<T>
{
    Binding(get: get) {
        set($0)
        then()
    }
}

private func note(_ text: String) -> some View {
    Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
}

private struct GeneralTab: View {
    @ObservedObject var model: SettingsModel
    let changed: () -> Void

    private var login: Binding<Bool> {
        binding(
            { SMAppService.mainApp.status == .enabled },
            { on in
                do {
                    if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                } catch {
                    NSAlert(error: error).runModal()
                }
            }, then: changed)
    }

    var body: some View {
        Form {
            Section {
                Toggle("Launch at Login", isOn: login)
                Toggle(
                    "Show Now Playing card",
                    isOn: binding({ Settings.nowPlaying }, { Settings.nowPlaying = $0 }, then: changed))
                Toggle(
                    isOn: binding({ Settings.animateInFocusOnly }, { Settings.animateInFocusOnly = $0 }, then: changed)
                ) {
                    Text("Animate only while the desktop is in focus")
                    Text("Holds the scene still while you use another app, to save battery.")
                }
            }
            Section {
                Picker(
                    "Lock Screen",
                    selection: binding({ Settings.lockMode }, { Settings.lockMode = $0 }, then: changed)
                ) {
                    ForEach(Settings.LockMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                note(
                    "Still picture and Live both set the scene as your wallpaper. Live also animates it, using a "
                        + "macOS feature Apple does not document, so an update may stop it working.")
            }
            Section {
                Toggle(isOn: binding({ Settings.browsers }, { Settings.browsers = $0 }, then: changed)) {
                    Text("Show music playing in a web browser")
                    Text("Chrome, Safari, Brave or Edge")
                }
                note(
                    "Also turn on “Allow JavaScript from Apple Events” in the browser (Chrome: View, then Developer. "
                        + "Safari: Develop menu). While it is on, any app you allow to control the browser can run "
                        + "scripts in your pages. Vinyl only reads music sites.")
            }
        }
    }
}

private struct SceneTab: View {
    @ObservedObject var model: SettingsModel
    let changed: () -> Void

    private func hourPicker(_ title: String, _ get: @escaping () -> Int, _ set: @escaping (Int) -> Void) -> some View {
        Picker(title, selection: binding(get, set, then: changed)) {
            ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
        }
    }

    private var wallColour: Binding<Color> {
        binding(
            {
                let c = Settings.customWall
                return Color(
                    .sRGB, red: Double(c >> 16 & 255) / 255, green: Double(c >> 8 & 255) / 255,
                    blue: Double(c & 255) / 255)
            },
            { colour in
                guard let c = NSColor(colour).usingColorSpace(.sRGB) else { return }
                func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
                Settings.customWall = byte(c.redComponent) << 16 | byte(c.greenComponent) << 8 | byte(c.blueComponent)
            }, then: changed)
    }

    private func plant(_ plant: Plant) -> Binding<Bool> {
        binding(
            { Settings.plants.contains(plant) },
            { on in if on { Settings.plants.insert(plant) } else { Settings.plants.remove(plant) } }, then: changed)
    }

    var body: some View {
        Form {
            Section("Scene") {
                Picker("Scene", selection: binding({ Settings.scene }, { Settings.scene = $0 }, then: changed)) {
                    ForEach(Settings.Scene.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if Settings.scene != .turntable {
                    Picker("Time of day", selection: binding({ Settings.mood }, { Settings.mood = $0 }, then: changed))
                    {
                        ForEach(Settings.Mood.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    if Settings.mood == .dynamic {
                        hourPicker("Daylight from", { Settings.dayFrom }, { Settings.dayFrom = $0 })
                        hourPicker("After Hours from", { Settings.eveningFrom }, { Settings.eveningFrom = $0 })
                    }
                    note(Settings.moodNote)
                }
                if Settings.scene == .lyrics {
                    note(
                        "The words stand where the current cover does, and the cover moves to the top of the pile. "
                            + "They come from the player when it has them, otherwise from lrclib.net, which is sent "
                            + "the song’s title, artist, album and length.")
                }
                Picker("Turntable", selection: binding({ Settings.player }, { Settings.player = $0 }, then: changed)) {
                    ForEach(Player.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            }
            Section("Shelf") {
                ForEach(Plant.allCases, id: \.self) { Toggle($0.label, isOn: plant($0)).toggleStyle(.checkbox) }
            }
            Section("Room") {
                Picker("Desk", selection: binding({ Settings.desk }, { Settings.desk = $0 }, then: changed)) {
                    ForEach(Settings.Desk.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Wall colour", selection: binding({ Settings.wall }, { Settings.wall = $0 }, then: changed)) {
                    ForEach(Settings.Wall.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if Settings.wall == .custom {
                    ColorPicker("Custom colour", selection: wallColour, supportsOpacity: false)
                }
                LabeledContent("Wall picture") {
                    Button("Choose…", action: choosePicture)
                    Button("Use Default", action: resetPicture)
                }
                Toggle(
                    "Show Background",
                    isOn: binding({ Settings.background }, { Settings.background = $0 }, then: changed))
            }
            Section("Light") {
                Slider(
                    value: binding({ Settings.lamp }, { Settings.lamp = $0 }, then: changed), in: Settings.lampRange
                ) { Text("Lamp brightness") }
                Toggle(
                    "Window light follows the time of day",
                    isOn: binding({ Settings.followClock }, { Settings.followClock = $0 }, then: changed))
                if !Settings.followClock {
                    Slider(
                        value: binding({ Settings.fixedHour }, { Settings.fixedHour = $0 }, then: changed), in: 0...24
                    ) {
                        Text(
                            String(format: "%02d:%02d", Int(Settings.fixedHour) % 24, Int(Settings.fixedHour * 60) % 60)
                        )
                    }
                }
            }
        }
    }

    private func choosePicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            guard NSImage(data: data) != nil else { throw CocoaError(.fileReadCorruptFile) }
            try FileManager.default.createDirectory(
                at: Settings.paintingURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: Settings.paintingURL, options: .atomic)
            changed()
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private func resetPicture() {
        try? FileManager.default.removeItem(at: Settings.paintingURL)
        changed()
    }
}

/// GitHub's mark, from its MIT licensed Octicons.
private let githubMark: NSImage = {
    let path =
        "M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49"
        + "-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66"
        + ".07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21"
        + " 2.2.82.64-.18 1.32-.27 2-.27s1.36.09 2 .27c1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27"
        + ".82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.01 8.01"
        + " 0 0 0 16 8c0-4.42-3.58-8-8-8z"
    let svg = "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16'><path d='\(path)'/></svg>"
    let image = NSImage(data: Data(svg.utf8)) ?? NSImage()
    image.isTemplate = true
    return image
}()

private struct AboutTab: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var updater: Updater

    private func link(_ path: String) -> URL { URL(string: "https://github.com/\(Updater.repository)\(path)")! }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84)
                Text("Vinyl").font(.title2.bold())
                Text("Version \(Updater.currentVersion)").font(.callout).foregroundStyle(.secondary)
            }
            .padding(.top, 20)
            Form {
                Section {
                    LabeledContent(updater.status) {
                        if let release = updater.available {
                            Button("Install \(release.version) and Relaunch") { updater.install(release) }
                        } else {
                            Button("Check for Updates") { updater.check() }
                        }
                    }
                    .disabled(updater.busy)
                    Toggle(
                        "Install updates automatically",
                        isOn: binding({ Settings.autoUpdate }, { Settings.autoUpdate = $0 }) {
                            model.objectWillChange.send()
                            if Settings.autoUpdate { updater.check() }
                        })
                }
                Section {
                    LabeledContent("Feedback") {
                        Link("Request a Feature", destination: link("/issues/new?labels=enhancement"))
                        Link("Report a Bug", destination: link("/issues/new?labels=bug"))
                    }
                }
            }
            .scrollDisabled(true)
            Link(destination: URL(string: "https://github.com/cmxau")!) {
                HStack(spacing: 5) {
                    Text("Designed and developed by")
                    Image(nsImage: githubMark).resizable().frame(width: 13, height: 13)
                    Text("cmxau").bold()
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .padding(.bottom, 14)
        }
    }
}

extension SIMD3<Float> {
    /// 0...255 sRGB to linear, the same curve the renderer uses.
    fileprivate func map255ToLinear() -> SIMD3<Float> {
        SIMD3(powf(x / 255, 2.2), powf(y / 255, 2.2), powf(z / 255, 2.2))
    }
}

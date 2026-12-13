import AppKit
import simd

// `Vinyl` runs the menu bar app. The other modes are for building and releasing it:
// `--selftest` checks the pure logic.
// `--render dir room|top player width spp` path-traces the scene plates (build.sh does this).
// `--pack Contents/Resources` puts them into their shipped form (build.sh does this).
// `--sign file` signs a release download, with the key in UPDATE_KEY.
// `--snapshot dir [art.jpg ...]` draws every scene to PNG, first image = now playing.
let args = CommandLine.arguments
if args.contains("--selftest") {
    func c(_ k: String) -> Cover { Cover(key: k, data: Data()) }
    func keys(_ h: [Cover]) -> [String] { h.map(\.key) }
    precondition(keys(shelve([], old: nil, new: c("a"))) == [])
    precondition(keys(shelve([], old: c("a"), new: c("b"))) == ["a"])
    precondition(keys(shelve([c("a")], old: c("b"), new: c("a"))) == ["b"], "replayed record leaves the pile")
    precondition(keys(shelve([c("c"), c("b"), c("a")], old: c("d"), new: c("e"))) == ["d", "c", "b"], "capped at 3")
    precondition(armPosition(playing: false, progress: 0.5) == -1 && armPosition(playing: true, progress: 2) == 1)
    precondition(armDegrees(-1, rest: 5, first: 33, last: 51) == 5 && armDegrees(1, rest: 5, first: 33, last: 51) == 51)
    precondition(armLift(-1) == 0 && armLift(0) == 0 && armLift(-0.5) == 1, "lifted only between rest and record")
    for p in Player.allCases {
        precondition(zip(p.armAngles, p.armAngles.dropFirst()).allSatisfy { $1 - $0 <= 3.01 })
        // Turning the warp by a few degrees must move the needle's pixel to where the renderer would draw it.
        let c = Camera(.room), from: Float = 30, to: Float = 32
        func needle(_ degrees: Float) -> SIMD3<Float> {
            let a = degrees * .pi / 180, at = p.pivot + V(-sin(a), 0, cos(a)) * 2.4 + V(0, p.armHeight, 0)
            return SIMD3(c.project(at).x, c.project(at).y, 1)
        }
        let h = armWarp(.room, p, angle: to, key: from, lift: 0) * needle(to)
        precondition(simd_distance(SIMD2(h.x / h.z, h.y / h.z), SIMD2(needle(from).x, needle(from).y)) < 0.5)
    }
    precondition(daylight(12).y > daylight(2).y && daylight(24) == daylight(0))
    let web = Players.parse(
        #"{"title":"T","artist":"A","album":"","art":"","duration":10,"position":5,"playing":true}"#,
        source: "Chrome")
    precondition(web?.progress == 0.5 && web?.playing == true && web?.albumKey.hasPrefix("T") == true)
    precondition(Players.parse("", source: "Chrome") == nil)
    let hostile = Players.parse(
        #"{"title":"\#(String(repeating: "x", count: 999))","duration":1e300,"position":-4}"#, source: "Chrome")
    precondition(hostile?.title.count == 300 && hostile?.duration == 86_400 && hostile?.position == 0)
    precondition(!Players.isCover(Data("not a picture".utf8)))
    precondition(Lyrics(lrc: "[nan:1] a\n[1e99:00] b") == nil)
    let lrc = Lyrics(lrc: "[ar:Someone]\n[00:12.50] one\n[01:02.00][00:20.00] two\n[00:30]")!
    precondition(lrc.synced && lrc.lines.map(\.text) == ["one", "two", "♪", "two"])
    precondition(lrc.line(at: 0) == -1 && lrc.line(at: 12.5) == 0 && lrc.line(at: 25) == 1 && lrc.line(at: 99) == 3)
    precondition(Lyrics(lrc: "no tags") == nil && Lyrics(plain: "") == nil && !Lyrics(plain: "a\nb")!.synced)
    precondition(isDaylight(7, from: 7, to: 18) && !isDaylight(18, from: 7, to: 18))
    precondition(!isDaylight(6.9, from: 7, to: 18))
    precondition(isDaylight(23, from: 22, to: 6) && isDaylight(3, from: 22, to: 6) && !isDaylight(12, from: 22, to: 6))
    Updater.selftest()
    print("ok")
    exit(0)
}
// Packs the rendered scenes into their shipped form (build.sh does this).
if let i = args.firstIndex(of: "--pack"), args.count > i + 1 {
    do {
        try Plates.pack(URL(fileURLWithPath: args[i + 1]))
        exit(0)
    } catch { fatalError("packing failed: \(error)") }
}
// Release tooling: signs a download so that installed copies accept it as an update.
if let i = args.firstIndex(of: "--sign"), args.count > i + 1 {
    do {
        try Updater.sign(URL(fileURLWithPath: args[i + 1]))
        exit(0)
    } catch { fatalError("signing failed: \(error)") }
}
let resources = Bundle.main.resourceURL!
if let i = args.firstIndex(of: "--render"), args.count > i + 5,
    let vantage = Vantage(rawValue: args[i + 2]), let player = Int(args[i + 3]).flatMap(Player.init)
{
    do {
        try Renderer(resources: resources).renderPlates(
            to: URL(fileURLWithPath: args[i + 1]), vantage, player,
            width: Int(args[i + 4])!, spp: Int(args[i + 5])!)
        exit(0)
    } catch { fatalError("render failed: \(error)") }
}
if let i = args.firstIndex(of: "--snapshot"), args.count > i + 1 {
    let dir = URL(fileURLWithPath: args[i + 1])
    let art = args.dropFirst(i + 2).compactMap { NSImage(contentsOfFile: $0) }
    let stage = try! Stage(resources: resources)
    stage.show(current: art.first, previous: Array(art.dropFirst()))
    stage.play(!args.contains("-parked"), progress: 0.55)
    stage.hour =
        UserDefaults.standard.object(forKey: "snapshotHour") == nil
        ? 17.5 : UserDefaults.standard.double(forKey: "snapshotHour")
    (stage.plants, stage.desk, stage.wallColour) = (Settings.plants, Settings.desk.colour, Settings.wallColour)
    if args.contains("-lyrics") {
        let words = Lyrics(plain: "First line of the song\nand a second, a little longer than the first\nthen a third")
        stage.setSheet(Lyrics.sheet(title: "Title", artist: "Artist", words, current: 1, first: 0, message: ""))
    }
    for player in Player.allCases {
        for theme in Theme.allCases {
            for background in [true, false] {
                stage.player = player
                stage.theme = theme
                stage.background = background
                let name =
                    "\(player.rawValue)-" + theme.rawValue.replacingOccurrences(of: " ", with: "-")
                    + (background ? "" : "-clear")
                try! NSBitmapImageRep(cgImage: stage.snapshot(width: 1440, height: 935))
                    .representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(name + ".png"))
            }
        }
    }
    exit(0)
}

URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 0)
let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

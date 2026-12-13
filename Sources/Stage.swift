// Draws the pre-rendered scene plates, live: lighting mix, artwork, spinning label, tonearm.
//
// Kept light on purpose. At rest the scene is one picture, drawn once, with every texture released. While the
// record turns, only the small part around it and the arm is redrawn. While nothing can be seen, nothing runs.
import AppKit
import IOSurface
import MetalKit

/// How the scene is lit and seen: the two moods of the Cozy Desk, and the view from above.
enum Theme: String, CaseIterable {
    case dayTime = "Daylight", afterHours = "After Hours", turntable = "Turntable"
    var vantage: Vantage { self == .turntable ? .top : .room }
}

/// Whether `hour` falls in the daylight hours `from`..<`to`, which may wrap past midnight.
func isDaylight(_ hour: Double, from: Int, to: Int) -> Bool {
    let (a, b) = (Double(from), Double(to))
    return a <= b ? hour >= a && hour < b : hour >= a || hour < b
}

/// Colour and strength of daylight through the window at a given hour, linear RGB.
func daylight(_ hour: Double) -> SIMD3<Float> {
    let keys: [(Double, SIMD3<Float>)] = [
        (0, [0.05, 0.09, 0.20]), (5, [0.05, 0.09, 0.20]), (7, [0.85, 0.48, 0.30]), (9, [1.05, 0.88, 0.70]),
        (12, [1.10, 1.08, 1.05]), (15, [1.10, 0.98, 0.82]), (17.5, [1.25, 0.72, 0.36]), (19, [0.65, 0.27, 0.14]),
        (21, [0.06, 0.10, 0.21]), (24, [0.05, 0.09, 0.20]),
    ]
    let h = min(max(hour, 0), 24)
    let i = max(1, keys.firstIndex { $0.0 >= h } ?? keys.count - 1)
    let (a, b) = (keys[i - 1], keys[i])
    return a.1 + (b.1 - a.1) * Float((h - a.0) / (b.0 - a.0))
}

/// Where the tonearm belongs: -1 parked, then 0...1 from the first groove to the last.
func armPosition(playing: Bool, progress: Double) -> Float {
    playing ? Float(min(max(progress, 0), 1)) : -1
}

/// How high the arm is off the record: raised while it swings to or from its rest.
func armLift(_ position: Float) -> Float {
    min(max(-position * 5, 0), 1) * min(max((position + 1) * 5, 0), 1)
}

/// The angle of a position, in degrees.
func armDegrees(_ position: Float, rest: Float, first: Float, last: Float) -> Float {
    position < 0 ? rest + (position + 1) * (first - rest) : first + position * (last - first)
}

/// Turning the arm from `key` degrees to `angle`, as a picture warp: takes a reference pixel of the wanted
/// picture to the pixel of the rendered one. Flat plane at headshell height, so keep `angle` near `key`.
func armWarp(_ vantage: Vantage, _ player: Player, angle: Float, key: Float, lift: Float) -> simd_float3x3 {
    let c = Camera(vantage)
    func plane(_ height: Float) -> simd_float3x3 {  // (x, z, 1) on that plane -> reference pixel
        func row(_ d: V) -> SIMD3<Float> {
            let w = simd_dot(d, c.fwd)
            return [
                c.principal.x * w + c.focal * simd_dot(d, c.right), c.principal.y * w - c.focal * simd_dot(d, c.up), w,
            ]
        }
        return simd_float3x3(columns: (row([1, 0, 0]), row([0, 0, 1]), row(V(0, height, 0) - c.pos)))
    }
    let b = (angle - key) * .pi / 180
    let (s, k, p) = (sin(b), cos(b), player.pivot)
    let turn = simd_float3x3(rows: [
        SIMD3(k, s, p.x - k * p.x - s * p.z), SIMD3(-s, k, p.z + s * p.x - k * p.z),
        SIMD3(0, 0, 1),
    ])
    return plane(player.armHeight) * turn * plane(player.armHeight + lift).inverse
}

/// Matches `Frame` in composite.metal. All rectangles are in plate uv: origin, size.
private struct Frame {
    var lamp, window, room, patch, crop, base, hole, origin: SIMD4<Float>
    var armA, armB: simd_float3x3
    var angle, range, bare, between: Float
    var shelf, held, plants, desk, wallColour, eye, right, up, fwd, lens: SIMD4<Float>
}

/// Everything a picture of the scene depends on, so it can be drawn away from the main thread.
private struct Look {
    var theme = Theme.afterHours, player = Player.walnut
    var background = true
    var lampBrightness: Float = 1
    var hour = 21.0
    var plants = Set(Plant.allCases)
    /// Linear colour of the desk (w: how much wood grain shows) and of the wall.
    var desk = SIMD4<Float>(0.238, 0.133, 0.106, 1)
    var wallColour = SIMD4<Float>(0.723, 0.476, 0.331, 0)
    var arm: Float = -1  // -1 parked, 0 first groove, 1 last
    var angle: Float = 0
    var art: [CGImage?] = Array(repeating: nil, count: 5)  // painting, now playing, three played
    /// The lyric sheet. While there is one it stands in the holder, and the record now playing tops the pile.
    var sheet: CGImage?

    var folder: String { "p\(player.rawValue)-\(theme.vantage.rawValue)/" }
    /// The two rendered positions either side of the arm, and how far between them it is.
    var armKeys: (a: Int, b: Int, between: Float, degrees: Float) {
        let angles = player.armAngles, sweep = player.sweep
        let degrees = armDegrees(arm, rest: sweep.rest, first: sweep.first, last: sweep.last)
        let at = min(max((degrees - sweep.rest) / (sweep.last - sweep.rest), 0), 1) * Float(angles.count - 1)
        let a = min(Int(at), angles.count - 2)
        return (a, a + 1, at - Float(a), degrees)
    }
}

/// The textures that stay loaded while the record turns.
private struct Moving {
    var key = ""
    var region = CGRect.zero  // screen pixels that are redrawn, origin top left
    var window = SIMD4<Float>.zero  // the part of the plate loaded for them
    var plate = CGSize.zero
    var full: [MTLTexture] = [], bare: [MTLTexture] = [], art: [MTLTexture] = [], surfaces: [MTLTexture] = []
    var held = SIMD4<Float>.zero  // the strip of the shelf's pictures over this region, and where it lies
    var shelf: [MTLTexture] = []
    var arms: [Int: [MTLTexture]] = [:]
}

/// The holder's cover in the room view, in reference pixels: where the lyric sheet is.
private let sleeve = CGRect(x: 150, y: 550, width: 590, height: 580)

/// What it takes to redraw just the sheet when the song moves on to its next line.
private struct SheetSet {
    var key: String
    var region: CGRect  // screen pixels, origin top left
    var window, held: SIMD4<Float>
    var full, shelf: [MTLTexture]
}

final class Stage: NSObject, MTKViewDelegate {
    let view = NSView()
    private let base = CALayer()
    private let page = CALayer()  // a newer lyric line than `base` shows
    private var sheetSet: SheetSet?  // only touched on `work`
    private var overlay: MTKView?
    private var moving: Moving?
    private let device = MTLCreateSystemDefaultDevice()!
    private let queue: MTLCommandQueue
    private let work = DispatchQueue(label: "vinyl.stage", qos: .userInitiated)
    private let pipeline: MTLRenderPipelineState
    private let loader: MTKTextureLoader
    private let resources: URL
    private let mark: CGImage
    private let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    /// The screen's own colour space: tagged with it, the pictures reach the screen unconverted.
    private var screenSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    private var look = Look()
    private var pixels = CGSize.zero
    private var scale: CGFloat = 2
    private var playing = false
    private var speed: Float = 0  // radians per second; eases like a real platter
    private var armTarget: Float = -1
    private var lastFrame = CACurrentMediaTime()
    private var stale = true  // the resting picture no longer shows the current scene
    private var pending = false, drawing = false, preparing = false
    private var loading: Set<Int> = []  // arm positions on their way

    var theme: Theme {
        get { look.theme }
        set { if look.theme != newValue { look.theme = newValue; changed() } }
    }
    var player: Player {
        get { look.player }
        set { if look.player != newValue { look.player = newValue; changed() } }
    }
    var background: Bool {
        get { look.background }
        set { if look.background != newValue { look.background = newValue; changed() } }
    }
    var lampBrightness: Float {
        get { look.lampBrightness }
        set { if look.lampBrightness != newValue { look.lampBrightness = newValue; changed() } }
    }
    var hour: Double {
        get { look.hour }
        set { if look.hour != newValue { look.hour = newValue; changed() } }
    }
    var plants: Set<Plant> {
        get { look.plants }
        set { if look.plants != newValue { look.plants = newValue; changed() } }
    }
    var desk: SIMD4<Float> {
        get { look.desk }
        set { if look.desk != newValue { look.desk = newValue; changed() } }
    }
    var wallColour: SIMD4<Float> {
        get { look.wallColour }
        set { if look.wallColour != newValue { look.wallColour = newValue; changed() } }
    }
    /// The part of the view, in points, whose brightness `shade` is told after every new resting picture: its
    /// perceived lightness 0...1, or nil where the scene leaves the wallpaper showing.
    var watched = CGRect.zero { didSet { if watched != oldValue { changed() } } }
    var shade: ((Double?) -> Void)?
    /// Set while the user is busy elsewhere: the scene holds still and is only redrawn when it changes.
    var still = false { didSet { if still != oldValue { refresh() } } }
    /// Set while nobody can see it: covered, or the display asleep. Nothing runs and no textures are held.
    var hidden = false { didSet { if hidden != oldValue { refresh() } } }

    init(resources: URL) throws {
        self.resources = resources
        queue = device.makeCommandQueue()!
        loader = MTKTextureLoader(device: device)
        let source = try String(contentsOf: resources.appendingPathComponent("composite.metal"), encoding: .utf8)
        let library = try device.makeLibrary(source: source, options: nil)
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "fullscreen")
        d.fragmentFunction = library.makeFunction(name: "composite")
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try device.makeRenderPipelineState(descriptor: d)
        mark = Stage.engraving()
        super.init()
        view.wantsLayer = true
        base.contentsGravity = .resize
        base.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        view.layer!.addSublayer(base)
        page.contentsGravity = .resize
        page.actions = base.actions
        view.layer!.addSublayer(page)
        setPainting(nil)
    }

    // MARK: inputs

    func resize(to size: NSSize, scale: CGFloat, colors: CGColorSpace?) {
        view.frame.size = size
        base.frame = CGRect(origin: .zero, size: size)
        let wanted = CGSize(width: size.width * scale, height: size.height * scale)
        let space = colors ?? srgb
        guard wanted != pixels || scale != self.scale || space != screenSpace else { return }
        (pixels, self.scale, screenSpace) = (wanted, scale, space)
        stopMoving()
        changed()
    }

    func setPainting(_ image: NSImage?) {
        let fallback = resources.appendingPathComponent("painting.webp")
        look.art[0] = (image ?? NSImage(contentsOf: fallback))?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        changed()
    }

    func show(current: NSImage?, previous: [NSImage]) {
        let images = [current] + (0..<3).map { $0 < previous.count ? previous[$0] : nil }
        for (i, image) in images.enumerated() {
            look.art[i + 1] = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        moving?.key = ""  // the label is a different record now
        changed()
    }

    /// Puts lyrics in the holder, or takes them away.
    func setSheet(_ image: CGImage?) {
        let had = look.sheet != nil
        guard had || image != nil else { return }
        look.sheet = image
        // A new line on a picture that is otherwise up to date: redraw only the sheet.
        guard had, image != nil, !stale, !hidden, look.theme.vantage == .room, base.contents != nil else {
            return changed()
        }
        drawSheet()
    }

    func play(_ playing: Bool, progress: Double) {
        let target = armPosition(playing: playing, progress: progress)
        guard playing != self.playing || target != armTarget else { return }
        (self.playing, armTarget) = (playing, target)
        // Holding still, only a real change is worth redrawing for, not the arm creeping along.
        if still && abs(look.arm - target) > 0.05 { stale = true }
        refresh()
    }

    private func changed() {
        stale = true
        refresh()
    }

    private var inMotion: Bool { playing || speed > 0 || look.arm != armTarget }

    /// Acts on the latest inputs once they have all arrived.
    private func refresh() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.async { [self] in
            pending = false
            update()
        }
    }

    private func update() {
        if hidden || !playing || look.sheet == nil { work.async { [self] in sheetSet = nil } }
        guard pixels.width > 0, !hidden else { return stopMoving() }
        if still || !inMotion {
            if still && look.arm != armTarget { (look.arm, speed, stale) = (armTarget, 0, true) }
            if stale || overlay != nil { drawPicture(thenStop: true) }
            return
        }
        if stale { drawPicture(thenStop: false) }
        let key = movingKey(look, pixels)
        if moving?.key != key { prepare(key) }
        overlay?.isPaused = false
    }

    // MARK: the resting picture

    private func drawPicture(thenStop: Bool) {
        guard !drawing else { return }
        drawing = true
        stale = false
        let (look, size) = (self.look, pixels)
        // With no room behind, the moving part must not lie on top of a copy of itself.
        let hole = !thenStop && !look.background ? moving?.region : nil
        work.async { [self] in
            let surface = autoreleasepool { render(look, size: size, hole: hole).surface }
            DispatchQueue.main.async { [self] in
                if size == pixels { shade?(lightness(surface)) }
                drawing = false
                if size == pixels {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    base.contents = surface
                    page.contents = nil  // the picture has the latest line
                    if thenStop && (still || !inMotion) { stopMoving() }
                    CATransaction.commit()
                }
                if stale { refresh() }
                releaseMemory()
            }
        }
    }

    private func lightness(_ surface: IOSurface) -> Double? {
        let area = CGRect(
            x: watched.minX * scale, y: CGFloat(surface.height) - watched.maxY * scale,
            width: watched.width * scale, height: watched.height * scale
        ).integral.intersection(CGRect(x: 0, y: 0, width: surface.width, height: surface.height))
        guard !area.isEmpty else { return nil }
        surface.lock(options: .readOnly, seed: nil)
        defer { surface.unlock(options: .readOnly, seed: nil) }
        let bytes = surface.baseAddress.assumingMemoryBound(to: UInt8.self)
        var sum = 0.0, opaque = 0, count = 0
        for y in stride(from: Int(area.minY), to: Int(area.maxY), by: 6) {
            for x in stride(from: Int(area.minX), to: Int(area.maxX), by: 6) {
                let p = bytes + y * surface.bytesPerRow + x * 4  // blue, green, red, alpha
                sum += 0.0722 * Double(p[0]) + 0.7152 * Double(p[1]) + 0.2126 * Double(p[2])
                if p[3] > 127 { opaque += 1 }
                count += 1
            }
        }
        return opaque * 2 < count ? nil : sum / Double(count) / 255
    }

    func snapshot(width: Int, height: Int, withRoom: Bool = false) -> CGImage {
        var look = self.look
        if withRoom { look.background = true }
        look.arm = armTarget
        return work.sync {
            let surface = autoreleasepool {
                render(look, size: CGSize(width: width, height: height), hole: nil).surface
            }
            surface.lock(options: .readOnly, seed: nil)
            defer { surface.unlock(options: .readOnly, seed: nil) }
            let ctx = CGContext(
                data: surface.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: surface.bytesPerRow, space: srgb,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            return ctx.makeImage()!
        }
    }

    /// Draws the whole scene, loading what it needs and keeping none of it.
    private func render(_ look: Look, size: CGSize, hole: CGRect?) -> (surface: IOSurface, plate: CGSize) {
        let (surface, target) = makeSurface(size)

        let plates = resources.appendingPathComponent("plates")
        let folder = plates.appendingPathComponent(look.folder)
        func part(_ prefix: String) -> [MTLTexture] { Plates.load(device, folder, prefix) }
        let full = part("")
        let plate = CGSize(width: full[0].width, height: full[0].height)
        let keys = look.armKeys
        let bare = part("bare-"), a = part("arm\(keys.a)-"), b = part("arm\(keys.b)-")
        var shelf = Array(repeating: full, count: 4).flatMap { $0 }  // never read when there is no shelf
        if look.theme.vantage == .room && !look.plants.isEmpty {
            let room = plates.appendingPathComponent("p1-room/")
            let empty = Plates.load(device, room, "shelf-")
            shelf = empty
            for plant in Plant.allCases {
                shelf += look.plants.contains(plant) ? Plates.load(device, room, "\(plant.rawValue)-") : empty
            }
        }
        var f = frame(look, plate: plate, crop: crop(size, plate))
        if let hole {
            f.hole = SIMD4(
                f.crop.x + Float(hole.minX / size.width) * f.crop.z,
                f.crop.y + Float(hole.minY / size.height) * f.crop.w,
                Float(hole.width / size.width) * f.crop.z, Float(hole.height / size.height) * f.crop.w)
        }
        let textures = full + bare + art(look, [0, 1, 2, 3, 4, 5]) + a + b + shelf + surfaces()
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        let cb = queue.makeCommandBuffer()!
        encode(&f, textures, pass, cb)
        cb.commit()
        cb.waitUntilCompleted()
        return (surface, plate)
    }

    // MARK: the lyric sheet

    /// Lays the new line over the resting picture, redrawing only the pixels of the sheet.
    private func drawSheet() {
        let (look, pixels) = (self.look, self.pixels)
        work.async { [self] in
            let drawn = autoreleasepool { renderSheet(look, pixels: pixels) }
            DispatchQueue.main.async { [self] in
                guard pixels == self.pixels, self.look.sheet != nil, let drawn else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                page.frame = CGRect(
                    x: drawn.region.minX / scale, y: (pixels.height - drawn.region.maxY) / scale,
                    width: drawn.region.width / scale, height: drawn.region.height / scale)
                page.contents = drawn.surface
                CATransaction.commit()
                releaseMemory()
            }
        }
    }

    private func renderSheet(_ look: Look, pixels: CGSize) -> (surface: IOSurface, region: CGRect)? {
        let plates = resources.appendingPathComponent("plates")
        let folder = plates.appendingPathComponent(look.folder)
        let key = "\(look.folder) \(look.plants.map(\.rawValue).sorted()) \(pixels)"
        if sheetSet?.key != key {
            let plate = plateSize(folder)
            let k = plate.width / CGFloat(Camera.ref.x)
            let c = crop(pixels, plate)
            let region = CGRect(
                x: (sleeve.minX / CGFloat(Camera.ref.x) - CGFloat(c.x)) / CGFloat(c.z) * pixels.width,
                y: (sleeve.minY / CGFloat(Camera.ref.y) - CGFloat(c.y)) / CGFloat(c.w) * pixels.height,
                width: sleeve.width / CGFloat(Camera.ref.x) / CGFloat(c.z) * pixels.width,
                height: sleeve.height / CGFloat(Camera.ref.y) / CGFloat(c.w) * pixels.height
            ).integral.intersection(CGRect(origin: .zero, size: pixels))
            guard !region.isEmpty else { return nil }
            func uv(_ r: CGRect) -> SIMD4<Float> {
                SIMD4(
                    Float(r.minX / plate.width), Float(r.minY / plate.height), Float(r.width / plate.width),
                    Float(r.height / plate.height))
            }
            // The plate pixels under the sleeve, with a margin for sampling just outside them.
            let rect = sleeve.applying(CGAffineTransform(scaleX: k, y: k)).insetBy(dx: -6, dy: -6).integral
                .intersection(CGRect(origin: .zero, size: plate))
            let full = Plates.load(device, folder, "", rect: rect)
            // The shelf reaches down over the top of the sleeve.
            let (held, shelf) = heldShelf(look, plate: plate, in: rect, else: full)
            sheetSet = SheetSet(key: key, region: region, window: uv(rect), held: held, full: full, shelf: shelf)
        }
        guard let set = sheetSet else { return nil }
        let plate = plateSize(folder)
        var f = frame(look, plate: plate, crop: part(of: crop(pixels, plate), set.region, in: pixels))
        f.base = set.window
        f.held = set.held
        f.origin = SIMD4(Float(set.region.minX), Float(set.region.minY), 2, 0)  // draw art slot 2, the sheet, only
        let (surface, target) = makeSurface(set.region.size)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        let cb = queue.makeCommandBuffer()!
        // Only the inside of the sheet is drawn, so the arm, desk and wall textures are never read.
        let spare = Array(set.full.prefix(2))
        let textures = set.full + set.full + art(look, [1]) + set.full + set.full + set.shelf + spare
        encode(&f, textures, pass, cb)
        cb.commit()
        cb.waitUntilCompleted()
        return (surface, set.region)
    }

    // MARK: the moving part

    /// The part of the plate, in uv, behind `region` of a screen showing `crop` of it.
    private func part(of crop: SIMD4<Float>, _ region: CGRect, in screen: CGSize) -> SIMD4<Float> {
        SIMD4(
            crop.x + Float(region.minX / screen.width) * crop.z, crop.y + Float(region.minY / screen.height) * crop.w,
            Float(region.width / screen.width) * crop.z, Float(region.height / screen.height) * crop.w)
    }

    /// The screen pixels the record's label and the arm can touch.
    private func region(_ look: Look, plate: CGSize) -> CGRect {
        let camera = Camera(look.theme.vantage)
        let centre = V(look.player.record.x, 1.08, look.player.record.y)
        var lo = SIMD2<Float>(repeating: .infinity), hi = -lo
        for x: Float in [-0.55, 0.55] {
            for z: Float in [-0.55, 0.55] {
                let q = camera.project(centre + V(x, 0, z))
                lo = simd_min(lo, q)
                hi = simd_max(hi, q)
            }
        }
        let arm = armRect(look.theme.vantage, look.player)
        lo = simd_min(lo, SIMD2(arm.x, arm.y))
        hi = simd_max(hi, SIMD2(arm.x + arm.z, arm.y + arm.w))
        let c = crop(pixels, plate)
        let a = (lo / Camera.ref - SIMD2(c.x, c.y)) / SIMD2(c.z, c.w)
        let b = (hi / Camera.ref - SIMD2(c.x, c.y)) / SIMD2(c.z, c.w)
        return CGRect(
            x: CGFloat(a.x) * pixels.width, y: CGFloat(a.y) * pixels.height,
            width: CGFloat(b.x - a.x) * pixels.width, height: CGFloat(b.y - a.y) * pixels.height
        ).integral.intersection(CGRect(origin: .zero, size: pixels))
    }

    private func prepare(_ key: String) {
        guard !preparing else { return }
        preparing = true
        let (look, pixels) = (self.look, self.pixels)
        let folder = resources.appendingPathComponent("plates/\(look.folder)")
        work.async { [self] in
            var m = Moving(key: key)
            autoreleasepool {
                let plate = plateSize(folder)
                (m.plate, m.region) = (plate, region(look, plate: plate))
                let c = crop(pixels, plate)
                // The plate pixels under that region, with a margin for sampling just outside it.
                let rect = CGRect(
                    x: (CGFloat(c.x) + m.region.minX / pixels.width * CGFloat(c.z)) * plate.width,
                    y: (CGFloat(c.y) + m.region.minY / pixels.height * CGFloat(c.w)) * plate.height,
                    width: m.region.width / pixels.width * CGFloat(c.z) * plate.width,
                    height: m.region.height / pixels.height * CGFloat(c.w) * plate.height
                ).insetBy(dx: -6, dy: -6).integral.intersection(CGRect(origin: .zero, size: plate))
                m.window = SIMD4(
                    Float(rect.minX / plate.width), Float(rect.minY / plate.height),
                    Float(rect.width / plate.width), Float(rect.height / plate.height))
                m.full = Plates.load(device, folder, "", rect: rect)
                m.bare = Plates.load(device, folder, "bare-")
                m.art = art(look, [5])
                m.surfaces = surfaces()
                // The shelf's light falls on the wall behind the arm, too.
                (m.held, m.shelf) = heldShelf(look, plate: plate, in: rect, else: m.full)
                // The pair the arm is at now, so the first frame is ready at once.
                for i in [look.armKeys.a, look.armKeys.b] { m.arms[i] = Plates.load(device, folder, "arm\(i)-") }
            }
            DispatchQueue.main.async { [self] in
                preparing = false
                if key == movingKey(self.look, self.pixels) && !hidden && !still && inMotion {
                    start(m)
                } else {
                    refresh()
                }
            }
        }
    }

    private func start(_ m: Moving) {
        moving = m
        let v = overlay ?? MTKView(frame: .zero, device: device)
        v.colorPixelFormat = .bgra8Unorm
        v.colorspace = screenSpace
        v.clearColor = MTLClearColorMake(0, 0, 0, 0)
        v.layer?.isOpaque = false
        v.preferredFramesPerSecond = 60
        v.autoResizeDrawable = false
        v.delegate = self
        // Whole screen pixels, counted from the top; the view's origin is at the bottom.
        v.frame = CGRect(
            x: m.region.minX / scale, y: (pixels.height - m.region.maxY) / scale,
            width: m.region.width / scale, height: m.region.height / scale)
        v.drawableSize = m.region.size
        (v.layer as? CAMetalLayer)?.maximumDrawableCount = 2
        lastFrame = CACurrentMediaTime()
        if overlay == nil {
            overlay = v
            view.addSubview(v)
        }
        v.isPaused = false
        if !look.background { stale = true; refresh() }  // cut the hole out from under it
    }

    private func stopMoving() {
        guard overlay != nil || moving != nil else { return }
        overlay?.isPaused = true
        overlay?.removeFromSuperview()
        overlay = nil
        moving = nil
        releaseMemory()
    }

    private func advance(_ dt: Float) {
        let full: Float = 2 * .pi / 1.8  // 33⅓ rpm
        speed = playing ? min(full, speed + full * dt / 0.9) : max(0, speed - full * dt / 1.4)
        look.angle = (look.angle + speed * dt).truncatingRemainder(dividingBy: 2 * .pi)
        // Eases into place; a full swing from the rest takes about a second.
        let away = armTarget - look.arm
        look.arm =
            abs(away) < 0.002 ? armTarget : look.arm + min(max(away * min(1, 4 * dt), -1.3 * dt), 1.3 * dt)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        advance(Float(min(max(now - lastFrame, 0), 0.1)))
        lastFrame = now
        if !inMotion {
            view.isPaused = true
            changed()  // leave a resting picture of where it stopped
        }
        let keys = look.armKeys
        guard let m = moving else { return }
        preload(m, around: keys.a)
        // Not there yet: the last frame stays up for this tick.
        guard let armA = m.arms[keys.a], let armB = m.arms[keys.b], let pass = view.currentRenderPassDescriptor,
            let drawable = view.currentDrawable, let cb = queue.makeCommandBuffer()
        else { return }
        let c = crop(pixels, m.plate)
        var f = frame(look, plate: m.plate, crop: part(of: c, m.region, in: pixels))
        f.base = m.window
        f.origin = SIMD4(Float(m.region.minX), Float(m.region.minY), 0, 0)
        if m.held.z > 0 { f.held = m.held } else { f.shelf = .zero }
        encode(&f, m.full + m.bare + m.art + armA + armB + m.shelf + m.surfaces, pass, cb)
        cb.present(drawable)
        cb.commit()
    }

    /// Keeps the rendered arm positions `first` - 1 ... `first` + 2, loading them ahead of the arm and away from
    /// the main thread: the two in use and one more on either side.
    private func preload(_ m: Moving, around first: Int) {
        let wanted = (first - 1...first + 2).clamped(to: 0...look.player.armAngles.count - 1)
        moving?.arms = m.arms.filter { wanted.contains($0.key) }
        let folder = resources.appendingPathComponent("plates/\(look.folder)")
        for i in wanted where m.arms[i] == nil && !loading.contains(i) {
            loading.insert(i)
            DispatchQueue.global(qos: .userInteractive).async { [self] in
                let textures = autoreleasepool { Plates.load(device, folder, "arm\(i)-") }
                DispatchQueue.main.async { [self] in
                    loading.remove(i)
                    if moving?.key == m.key { moving?.arms[i] = textures }
                }
            }
        }
    }

    // MARK: pieces

    private func movingKey(_ look: Look, _ pixels: CGSize) -> String {
        "\(look.folder) \(look.background) \(look.plants.map(\.rawValue).sorted()) \(pixels)"
    }

    /// The shelf's pictures where they cross `rect` (plate pixels), and where that is as a part of the plate.
    /// Without a shelf there, `full` stands in unread and the place is empty.
    private func heldShelf(_ look: Look, plate: CGSize, in rect: CGRect, else full: [MTLTexture])
        -> (held: SIMD4<Float>, textures: [MTLTexture])
    {
        let none = (SIMD4<Float>.zero, Array(repeating: full, count: 4).flatMap { $0 })
        guard look.theme.vantage == .room, !look.plants.isEmpty else { return none }
        let k = plate.width / CGFloat(Camera.ref.x)
        let s = shelfRect()
        let at = CGRect(
            x: (CGFloat(s.x) * k).rounded(.down), y: (CGFloat(s.y) * k).rounded(.down),
            width: (CGFloat(s.z) * k).rounded(.down), height: (CGFloat(s.w) * k).rounded(.down))
        let shared = at.intersection(rect)
        guard !shared.isEmpty else { return none }
        let part = shared.offsetBy(dx: -at.minX, dy: -at.minY)
        let room = resources.appendingPathComponent("plates/p1-room/")
        let empty = Plates.load(device, room, "shelf-", rect: part)
        var textures = empty
        for plant in Plant.allCases {
            textures +=
                look.plants.contains(plant) ? Plates.load(device, room, "\(plant.rawValue)-", rect: part) : empty
        }
        let held = SIMD4(
            Float(shared.minX / plate.width), Float(shared.minY / plate.height), Float(shared.width / plate.width),
            Float(shared.height / plate.height))
        return (held, textures)
    }

    private func plateSize(_ folder: URL) -> CGSize {
        let size = Plates.size(folder.appendingPathComponent("lamp.heic"))
        return CGSize(width: size.width, height: size.height)
    }

    private func makeSurface(_ size: CGSize) -> (IOSurface, MTLTexture) {
        let (width, height) = (Int(size.width), Int(size.height))
        let surface = IOSurface(properties: [
            .width: width, .height: height, .bytesPerElement: 4, .pixelFormat: 0x4247_5241 as UInt32,  // 'BGRA'
        ])!
        IOSurfaceSetValue(surface, kIOSurfaceColorSpace, screenSpace.copyPropertyList()!)
        let d = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.usage = [.renderTarget]
        return (surface, device.makeTexture(descriptor: d, iosurface: surface, plane: 0)!)
    }

    private func encode(
        _ f: inout Frame, _ textures: [MTLTexture], _ pass: MTLRenderPassDescriptor, _ cb: MTLCommandBuffer
    ) {
        let e = cb.makeRenderCommandEncoder(descriptor: pass)!
        e.setRenderPipelineState(pipeline)
        e.setFragmentBytes(&f, length: MemoryLayout<Frame>.stride, index: 0)
        for (i, t) in textures.enumerated() { e.setFragmentTexture(t, index: i) }
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }

    /// Aspect fill, keeping the deck in view.
    private func crop(_ size: CGSize, _ picture: CGSize) -> SIMD4<Float> {
        let viewAspect = Float(size.width / size.height), aspect = Float(picture.width / picture.height)
        let scale = viewAspect > aspect ? SIMD2<Float>(1, aspect / viewAspect) : SIMD2<Float>(viewAspect / aspect, 1)
        return [(1 - scale.x) / 2, (1 - scale.y) * 0.6, scale.x, scale.y]
    }

    private func frame(_ look: Look, plate: CGSize, crop: SIMD4<Float>) -> Frame {
        let day = daylight(look.hour)
        let white = SIMD3<Float>(repeating: 1)
        let lamp: SIMD3<Float>, window: SIMD3<Float>, room: SIMD3<Float>
        switch look.theme {
        case .afterHours: (lamp, window, room) = (white * 1.25, day * 1.3, white * 0.30 + day * 0.14)
        case .dayTime: (lamp, window, room) = (white * 0.4, day * 2.6, white * 0.7 + day * 1.7)
        case .turntable: (lamp, window, room) = (white * 1.7, day * 1.6, white * 0.70 + day * 0.35)
        }
        let shelved = look.theme.vantage == .room && !look.plants.isEmpty
        let present = Plant.allCases.enumerated().reduce(0) {
            look.plants.contains($1.element) ? $0 | 1 << $1.offset : $0
        }
        // Parts exactly as rendered: whole pixels of the plate, or a seam shows along their edges.
        func whole(_ r: SIMD4<Float>) -> SIMD4<Float> {
            let k = Float(plate.width) / Camera.ref.x
            let size = SIMD2(Float(plate.width), Float(plate.height))
            return SIMD4(
                (r.x * k).rounded(.down) / size.x, (r.y * k).rounded(.down) / size.y,
                (r.z * k).rounded(.down) / size.x, (r.w * k).rounded(.down) / size.y)
        }
        let keys = look.armKeys
        let toRef = simd_float3x3(diagonal: [Camera.ref.x, Camera.ref.y, 1])
        func warp(_ i: Int) -> simd_float3x3 {
            toRef.inverse
                * armWarp(
                    look.theme.vantage, look.player, angle: keys.degrees, key: look.player.armAngles[i],
                    lift: 0.16 * armLift(look.arm)) * toRef
        }
        let camera = Camera(look.theme.vantage)
        let shelf = shelved ? whole(shelfRect()) : .zero
        return Frame(
            lamp: SIMD4(lamp * look.lampBrightness, 0), window: SIMD4(window, 0), room: SIMD4(room, 0),
            patch: whole(armRect(look.theme.vantage, look.player)), crop: crop, base: SIMD4(0, 0, 1, 1), hole: .zero,
            origin: .zero, armA: warp(keys.a), armB: warp(keys.b), angle: look.angle, range: Plates.range,
            bare: look.background ? 0 : 1, between: keys.between, shelf: shelf, held: shelf,
            plants: SIMD4(Float(present), 0, 0, 0), desk: look.desk, wallColour: look.wallColour,
            eye: SIMD4(camera.pos, 0), right: SIMD4(camera.right, 0), up: SIMD4(camera.up, 0),
            fwd: SIMD4(camera.fwd, 0), lens: [camera.focal, camera.principal.x, camera.principal.y, 0])
    }

    /// Artwork textures in the shader's order (painting, four records, label, maker's mark). Those not in
    /// `wanted` are left as specks: they are not on the part being drawn.
    private func art(_ look: Look, _ wanted: Set<Int>) -> [MTLTexture] {
        let sizes = [(750, 1022), (1024, 1024), (1024, 1024), (1024, 1024), (1024, 1024), (512, 512)]
        var images = look.art
        // Lyrics: the sheet takes the holder, and every record moves one place down the pile.
        if let sheet = look.sheet, look.theme.vantage == .room { images = [images[0], sheet] + images[1...3] }
        images.append(look.art[1])  // the record's label
        let textures = sizes.enumerated().map { i, size in
            wanted.contains(i) ? upload(images[i], width: size.0, height: size.1) : upload(nil, width: 4, height: 4)
        }
        return textures + [try! loader.newTexture(cgImage: mark, options: [.origin: MTKTextureLoader.Origin.topLeft])]
    }

    /// Draws `image`, cropped to fill, into a texture. Nil gives a blank paper sleeve.
    private func upload(_ image: CGImage?, width: Int, height: Int) -> MTLTexture {
        let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: srgb,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .high
        ctx.setFillColor(CGColor(srgbRed: 0.80, green: 0.76, blue: 0.69, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let image {
            let s = max(Double(width) / Double(image.width), Double(height) / Double(image.height))
            let (w, h) = (Double(image.width) * s, Double(image.height) * s)
            ctx.draw(image, in: CGRect(x: (Double(width) - w) / 2, y: (Double(height) - h) / 2, width: w, height: h))
        }
        return try! loader.newTexture(
            cgImage: ctx.makeImage()!,
            options: [.SRGB: true, .generateMipmaps: true, .origin: MTKTextureLoader.Origin.topLeft])
    }

    /// Wood and plaster grain.
    private func surfaces() -> [MTLTexture] {
        ["table", "wall"].map {
            try! loader.newTexture(
                URL: resources.appendingPathComponent("textures/\($0).heic"),
                options: [.SRGB: true, .generateMipmaps: true])
        }
    }

    private static func engraving() -> CGImage {
        let ctx = CGContext(
            data: nil, width: 512, height: 72, bitsPerComponent: 8, bytesPerRow: 2048,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        ("V I N Y L" as NSString).draw(
            at: NSPoint(x: 6, y: 12),
            withAttributes: [.font: NSFont.systemFont(ofSize: 40, weight: .semibold), .foregroundColor: NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()!
    }

    /// Hands freed pages back to the system rather than keeping them for reuse.
    private func releaseMemory() {
        DispatchQueue.global(qos: .utility).async { _ = malloc_zone_pressure_relief(nil, 0) }
    }
}

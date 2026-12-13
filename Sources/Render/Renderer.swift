// `Vinyl --render <dir>` path-traces the scene plates the app composites at runtime.
// Run by build.sh; nothing here executes while the app is in use.
import Metal
import MetalKit
import UniformTypeIdentifiers
import simd

private struct Uniforms {
    var camPos, right, up, fwd, lens, record: SIMD4<Float>
    var sample, topView, originX, originY: UInt32
}

final class Renderer {
    private let device = MTLCreateSystemDefaultDevice()!
    private lazy var queue = device.makeCommandQueue()!
    private var kernels: [String: MTLComputePipelineState] = [:]
    private var wood: [MTLTexture] = []

    init(resources: URL) throws {
        let source = try String(contentsOf: resources.appendingPathComponent("tracer.metal"), encoding: .utf8)
        let library = try device.makeLibrary(source: source, options: nil)
        for name in ["pathTrace", "denoise", "idPass"] {
            kernels[name] = try device.makeComputePipelineState(function: library.makeFunction(name: name)!)
        }
        let loader = MTKTextureLoader(device: device)
        for name in ["table", "plinth", "wall"] {
            wood.append(
                try loader.newTexture(
                    URL: resources.appendingPathComponent("textures/\(name).jpg"),
                    options: [.SRGB: true, .generateMipmaps: true]))
        }
    }

    private func texture(_ w: Int, _ h: Int, _ format: MTLPixelFormat = .rgba32Float) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite]
        let t = device.makeTexture(descriptor: d)!
        let row = w * (format == .rgba32Float ? 16 : 8)
        t.replace(
            region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0,
            withBytes: [UInt8](repeating: 0, count: row * h), bytesPerRow: row)
        return t
    }

    private func buffer<T>(_ a: [T]) -> MTLBuffer {
        a.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count)! }
    }

    private func run(_ encode: (MTLComputeCommandEncoder) -> Void) {
        let cb = queue.makeCommandBuffer()!
        let e = cb.makeComputeCommandEncoder()!
        encode(e)
        e.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        if let error = cb.error { fatalError("GPU: \(error)") }
    }

    private struct Built { let accel: MTLAccelerationStructure; let buffers: [MTLBuffer] }

    private func build(_ m: Mesh) -> Built {
        let vertices = buffer(m.pos), indices = buffer(m.idx)
        let g = MTLAccelerationStructureTriangleGeometryDescriptor()
        g.vertexBuffer = vertices; g.vertexStride = 12; g.vertexFormat = .float3
        g.indexBuffer = indices; g.indexType = .uint32; g.triangleCount = m.idx.count / 3
        let d = MTLPrimitiveAccelerationStructureDescriptor()
        d.geometryDescriptors = [g]
        let sizes = device.accelerationStructureSizes(descriptor: d)
        let accel = device.makeAccelerationStructure(size: sizes.accelerationStructureSize)!
        let scratch = device.makeBuffer(length: sizes.buildScratchBufferSize, options: .storageModePrivate)!
        let cb = queue.makeCommandBuffer()!
        let e = cb.makeAccelerationStructureCommandEncoder()!
        e.build(accelerationStructure: accel, descriptor: d, scratchBuffer: scratch, scratchBufferOffset: 0)
        e.endEncoding(); cb.commit(); cb.waitUntilCompleted()
        return Built(
            accel: accel,
            buffers: [buffer(m.nrm), buffer(m.uv), indices, buffer(m.triMat), buffer(m.materials), vertices])
    }

    private func bind(_ e: MTLComputeCommandEncoder, _ b: Built, _ u: inout Uniforms) {
        e.setAccelerationStructure(b.accel, bufferIndex: 0)
        for i in 0..<5 { e.setBuffer(b.buffers[i], offset: 0, index: i + 1) }
        e.setBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 6)
    }

    private func uniforms(width: Int, _ vantage: Vantage, _ player: Player, origin: (Int, Int)) -> Uniforms {
        let c = Camera(vantage)
        return Uniforms(
            camPos: SIMD4(c.pos, 0), right: SIMD4(c.right, 0), up: SIMD4(c.up, 0), fwd: SIMD4(c.fwd, 0),
            lens: [c.focal, c.principal.x, c.principal.y, Camera.ref.x / Float(width)],
            record: [player.record.x, player.record.y, 0, 0],
            sample: 0, topView: vantage == .top ? 1 : 0, originX: UInt32(origin.0), originY: UInt32(origin.1))
    }

    /// Returns lamp, window and room light (linear RGB).
    private func trace(
        _ built: Built, width: Int, region: (x: Int, y: Int, w: Int, h: Int),
        _ vantage: Vantage, _ player: Player, spp: Int, shelved: Bool
    ) -> [[SIMD4<Float>]] {
        let (w, h) = (region.w, region.h)
        var out = (0..<3).map { _ in texture(w, h) }
        let albedo = texture(w, h, .rgba16Float), normal = texture(w, h, .rgba16Float)
        var u = uniforms(width: width, vantage, player, origin: (region.x, region.y))
        u.record.z = shelved ? 1 : 0
        let batch = 4
        for first in stride(from: 0, to: spp, by: batch) {
            // In tiles, so the desktop stays responsive and the GPU watchdog stays quiet.
            for ty in stride(from: 0, to: h, by: 512) {
                run { e in
                    e.setComputePipelineState(kernels["pathTrace"]!)
                    e.useResource(built.accel, usage: .read)
                    for (i, t) in (out + [albedo, normal] + wood).enumerated() { e.setTexture(t, index: i) }
                    var tile = SIMD2<UInt32>(0, UInt32(ty))
                    e.setBytes(&tile, length: 8, index: 7)
                    for sample in first..<min(first + batch, spp) {
                        u.sample = UInt32(sample)
                        bind(e, built, &u)
                        e.dispatchThreads(
                            MTLSizeMake(w, min(512, h - ty), 1),
                            threadsPerThreadgroup: MTLSizeMake(8, 8, 1))
                        e.memoryBarrier(scope: .textures)
                    }
                }
            }
        }
        var samples = Float(spp)
        for i in 0..<3 {
            var src = out[i], dst = texture(w, h)
            for var step in [Int32(1), 2, 4] {
                run { e in
                    e.setComputePipelineState(kernels["denoise"]!)
                    e.setTexture(src, index: 0); e.setTexture(dst, index: 1)
                    e.setTexture(albedo, index: 2); e.setTexture(normal, index: 3)
                    e.setBytes(&step, length: 4, index: 0); e.setBytes(&samples, length: 4, index: 1)
                    e.dispatchThreads(MTLSizeMake(w, h, 1), threadsPerThreadgroup: MTLSizeMake(8, 8, 1))
                }
                swap(&src, &dst)
            }
            out[i] = src
        }
        return out.map { t in
            var a = [SIMD4<Float>](repeating: .zero, count: w * h)
            t.getBytes(&a, bytesPerRow: w * 16, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            return a.map { $0 / Float(spp) }
        }
    }

    private func idBuffer(
        _ built: Built, width: Int, region: (x: Int, y: Int, w: Int, h: Int),
        _ vantage: Vantage, _ player: Player
    ) throws -> Data {
        let t = texture(region.w, region.h, .rgba16Unorm)
        var u = uniforms(width: width, vantage, player, origin: (region.x, region.y))
        run { e in
            e.setComputePipelineState(kernels["idPass"]!)
            e.useResource(built.accel, usage: .read)
            bind(e, built, &u)
            e.setTexture(t, index: 0)
            e.dispatchThreads(MTLSizeMake(region.w, region.h, 1), threadsPerThreadgroup: MTLSizeMake(8, 8, 1))
        }
        var data = Data(count: region.w * region.h * 8)
        data.withUnsafeMutableBytes {
            t.getBytes(
                $0.baseAddress!, bytesPerRow: region.w * 8, from: MTLRegionMake2D(0, 0, region.w, region.h),
                mipmapLevel: 0)
        }
        return try (data as NSData).compressed(using: .lzfse) as Data
    }

    /// Light is stored sRGB-encoded at 1/`Plates.range` so highlights survive 8 bits.
    private func save(_ pixels: [SIMD4<Float>], _ w: Int, _ h: Int, _ url: URL) {
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        var seed: UInt32 = 1
        for i in 0..<(w * h) {
            for c in 0..<3 {
                var v = min(max(pixels[i][c] / Plates.range, 0), 1)
                v = v <= 0.0031308 ? v * 12.92 : 1.055 * powf(v, 1 / 2.4) - 0.055
                seed = seed &* 1664525 &+ 1013904223
                bytes[i * 4 + c] = UInt8(min(max(v * 255 + Float(seed >> 24) / 256, 0), 255))
            }
        }
        let ctx = CGContext(
            data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(
            dest, ctx.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.94] as CFDictionary)
        precondition(CGImageDestinationFinalize(dest), "could not write \(url.path)")
    }

    /// Plates for one camera and one deck: the still frame, a patch without the arm, then one per arm position.
    func renderPlates(to dir: URL, _ vantage: Vantage, _ player: Player, width: Int, spp: Int) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let height = Int((Float(width) * Camera.ref.y / Camera.ref.x).rounded())
        let scale = Float(width) / Camera.ref.x
        let r = armRect(vantage, player)
        let patch = (x: Int(r.x * scale), y: Int(r.y * scale), w: Int(r.z * scale), h: Int(r.w * scale))
        let start = Date()

        func render(
            _ armAngle: Float?, _ region: (x: Int, y: Int, w: Int, h: Int), spp: Int, prefix: String,
            shelf: Shelf = .none
        ) throws {
            let built = build(buildScene(vantage, player, armAngle: armAngle, shelf: shelf))
            let out = trace(
                built, width: width, region: region, vantage, player, spp: spp, shelved: shelf != .none)
            for (i, name) in ["lamp", "window", "room"].enumerated() {
                save(out[i], region.w, region.h, dir.appendingPathComponent("\(prefix)\(name).jpg"))
            }
            try idBuffer(built, width: width, region: region, vantage, player)
                .write(to: dir.appendingPathComponent("\(prefix)id.bin"))
            print(
                String(
                    format: "  %@ %d %@ done at %.0fs", vantage.rawValue, player.rawValue,
                    prefix.isEmpty ? "frame" : prefix, -start.timeIntervalSinceNow))
            fflush(stdout)
        }

        try render(player.armAngles[0], (0, 0, width, height), spp: spp, prefix: "")
        // The shelf looks the same whichever turntable stands below it, so it is rendered just once.
        if vantage == .room && player == .walnut {
            let d = shelfRect()
            let part = (x: Int(d.x * scale), y: Int(d.y * scale), w: Int(d.z * scale), h: Int(d.w * scale))
            let shelves = [(Shelf.empty, "shelf-")] + Plant.allCases.map { (Shelf.with($0), "\($0.rawValue)-") }
            for (shelf, prefix) in shelves {
                try render(player.armAngles[0], part, spp: spp, prefix: prefix, shelf: shelf)
            }
        }
        try render(nil, patch, spp: max(spp / 2, 1), prefix: "bare-")
        for (a, angle) in player.armAngles.enumerated() {
            try render(angle, patch, spp: max(spp / 2, 1), prefix: "arm\(a)-")
        }
    }
}

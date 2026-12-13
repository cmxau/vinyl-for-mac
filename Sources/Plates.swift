// How the rendered scenes are stored in the app, and read back into textures.
import AppKit
import Metal

enum Plates {
    static let range: Float = 2

    // MARK: id maps
    // The renderer writes four 16-bit channels per pixel (id.bin). Shipped instead (ids) is one 32-bit word,
    // id 4 bits | desk or wall share 4 | artwork v 12 | u 12, and one byte of soft shadow. Where the desk
    // and wall are is not stored: the shader works that out from the camera.

    /// Puts the rendered plates and textures in the app's `resources` into the form they ship in: pictures as
    /// HEIC, id.bin as above. build.sh runs this on the copy that goes into the app.
    static func pack(_ resources: URL) throws {
        let files = FileManager.default
        // It deletes what it converts, so it works only inside an app's own plates and textures.
        let root = resources.resolvingSymlinksInPath()
        let folders = ["plates", "textures"].map { root.appendingPathComponent($0).resolvingSymlinksInPath() }
        guard root.path.hasSuffix(".app/Contents/Resources"),
            folders.allSatisfy({ $0.path.hasPrefix(root.path + "/") && files.fileExists(atPath: $0.path) })
        else { throw CocoaError(.fileNoSuchFile) }
        let all = folders.flatMap {
            files.enumerator(at: $0, includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }
        }
        for url in all where url.lastPathComponent.hasSuffix("id.bin") {
            let prefix = String(url.lastPathComponent.dropLast("id.bin".count))
            let width = size(url.deletingLastPathComponent().appendingPathComponent(prefix + "lamp.jpg")).width
            let raw = try NSData(contentsOf: url).decompressed(using: .lzfse) as Data
            let v = raw.withUnsafeBytes { Array($0.bindMemory(to: UInt16.self)) }
            let count = v.count / 4
            var words = [UInt32](repeating: 0, count: count)
            var kept = [UInt8](repeating: 0, count: count)
            for i in 0..<count {
                let code = Int(v[4 * i + 2]), id = code >> 12
                var u = 0, w = 0, cover = 0
                if id == 8 || id == 9 {
                    cover = ((code & 4095) * 15 + 2047) / 4095
                } else if id >= 1 && id <= 7 {
                    (u, w) = ((Int(v[4 * i]) * 4095 + 32767) / 65535, (Int(v[4 * i + 1]) * 4095 + 32767) / 65535)
                }
                words[i] = UInt32(id << 28 | cover << 24 | w << 12 | u)
                kept[i] = UInt8((Int(v[4 * i + 3]) + 128) / 257)
            }
            var planes = [UInt8]()
            planes.reserveCapacity(count * 5)
            for shift in [0, 8, 16, 24] { planes += words.map { UInt8(truncatingIfNeeded: $0 >> shift) } }
            planes += smoothed(kept, width: width)
            for i in stride(from: planes.count - 1, to: 0, by: -1) { planes[i] &-= planes[i - 1] }
            // The tonearm's patches are read while it moves, so they trade some size for speed.
            let quick = prefix.hasPrefix("arm") || prefix == "bare-"
            var out = Data([quick ? 0 : 1])
            out.append(try (Data(planes) as NSData).compressed(using: quick ? .lzfse : .lzma) as Data)
            try out.write(to: url.deletingLastPathComponent().appendingPathComponent(prefix + "ids"))
            try files.removeItem(at: url)
        }
        for url in all where url.pathExtension == "jpg" {
            try autoreleasepool {
                let out = url.deletingPathExtension().appendingPathExtension("heic")
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                    let file = CGImageDestinationCreateWithURL(out as CFURL, "public.heic" as CFString, 1, nil)
                else { throw CocoaError(.fileReadCorruptFile) }
                let options = [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary
                CGImageDestinationAddImageFromSource(file, source, 0, options)
                guard CGImageDestinationFinalize(file) else { throw CocoaError(.fileWriteUnknown) }
                try files.removeItem(at: url)
            }
        }
    }

    /// The soft contact shadows come out of the renderer grainy. Averaging them looks better and packs far smaller.
    private static func smoothed(_ kept: [UInt8], width: Int) -> [UInt8] {
        var out = kept
        let height = kept.count / width
        for y in 0..<height {
            for x in 0..<width where kept[y * width + x] > 0 && kept[y * width + x] < 196 {
                var sum = 0, n = 0
                for yy in max(y - 3, 0)...min(y + 3, height - 1) {
                    for xx in max(x - 3, 0)...min(x + 3, width - 1) where kept[yy * width + xx] < 196 {
                        sum += Int(kept[yy * width + xx])
                        n += 1
                    }
                }
                out[y * width + x] = UInt8(min(255, (sum / n + 2) / 4 * 4))
            }
        }
        return out
    }

    // MARK: reading

    static func size(_ image: URL) -> (width: Int, height: Int) {
        let source = CGImageSourceCreateWithURL(image as CFURL, nil)!
        let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [CFString: Any]
        return (p[kCGImagePropertyPixelWidth] as! Int, p[kCGImagePropertyPixelHeight] as! Int)
    }

    /// The four textures of one rendered part (lamp, window, room, ids), or of just `rect` of it, in its pixels.
    /// The lamp texture's alpha carries the soft shadow byte.
    static func load(_ device: MTLDevice, _ path: URL, _ prefix: String, rect: CGRect? = nil) -> [MTLTexture] {
        func file(_ name: String) -> URL { path.appendingPathComponent(prefix + name) }
        let full = size(file("lamp.heic"))
        let part = rect ?? CGRect(x: 0, y: 0, width: full.width, height: full.height)
        let (x0, y0, w, h) = (Int(part.minX), Int(part.minY), Int(part.width), Int(part.height))

        var words = [UInt32](repeating: 0, count: w * h)
        var kept = [UInt8](repeating: 0, count: w * h)
        let packed = try! Data(contentsOf: file("ids"))
        var planes = [UInt8](
            try! (packed.dropFirst() as NSData).decompressed(using: packed.first == 0 ? .lzfse : .lzma) as Data)
        let n = full.width * full.height
        planes.withUnsafeMutableBufferPointer { p in
            for i in 1..<p.count { p[i] &+= p[i - 1] }
            for y in 0..<h {
                for x in 0..<w {
                    let i = (y + y0) * full.width + x + x0
                    let low = UInt32(p[i]) | UInt32(p[n + i]) << 8
                    words[y * w + x] = low | UInt32(p[2 * n + i]) << 16 | UInt32(p[3 * n + i]) << 24
                    kept[y * w + x] = p[4 * n + i]
                }
            }
        }

        func texture(_ format: MTLPixelFormat, _ bytes: UnsafeRawPointer) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format, width: w, height: h, mipmapped: false)
            let t = device.makeTexture(descriptor: d)!
            t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w * 4)
            return t
        }
        let lights = ["lamp", "window", "room"].map { name -> MTLTexture in
            var pixels = [UInt8](repeating: 0, count: w * h * 4)
            autoreleasepool {
                let source = CGImageSourceCreateWithURL(file(name + ".heic") as CFURL, nil)!
                let options = [kCGImageSourceShouldCache: false] as CFDictionary
                var image = CGImageSourceCreateImageAtIndex(source, 0, options)!
                if rect != nil { image = image.cropping(to: part)! }
                pixels.withUnsafeMutableBytes {
                    let ctx = CGContext(
                        data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                }
            }
            if name == "lamp" { for i in 0..<(w * h) { pixels[i * 4 + 3] = kept[i] } }
            return texture(.rgba8Unorm_srgb, pixels)
        }
        return lights + [texture(.r32Uint, words)]
    }
}

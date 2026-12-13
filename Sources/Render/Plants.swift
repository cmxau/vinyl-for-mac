// The three plants that can stand on the shelf.
import simd

/// The same small numbers every time, so a plant comes out identical in every render.
struct Seeded {
    var seed: UInt32
    mutating func callAsFunction(_ lo: Float, _ hi: Float) -> Float {
        seed = seed &* 1_664_525 &+ 1_013_904_223
        return lo + (hi - lo) * Float(seed >> 8) / Float(UInt32.max >> 8)
    }
}

extension Mesh {
    /// Adds what `add` builds at `base`, scaled up about that point.
    mutating func enlarged(_ k: Float, about base: V, add: (inout Mesh, V) -> Void) {
        let first = pos.count
        add(&self, base)
        for i in first..<pos.count { pos[i] = base[(i - first) % 3] + (pos[i] - base[(i - first) % 3]) * k }
    }

    /// A leaf or petal from `base` along `along`, its upper face towards `face`. `width` gives the half width at
    /// 0...1 along it. `fold` raises the edges, `droop` bends the tip down, `lobe` draws the base corners back,
    /// `dome` makes it plump, and `edge` paints the rim.
    mutating func blade(
        _ base: V, _ along: V, _ face: V, length: Float, fold: Float = 0.2, droop: Float = 0, lobe: Float = 0,
        dome: Float = 0, _ m: UInt32, edge: UInt32? = nil, width: (Float) -> Float
    ) {
        let f = simd_normalize(along)
        let side = simd_normalize(simd_cross(f, face))
        let up = simd_cross(side, f)
        let rows = 12, cols = 8
        func point(_ i: Int, _ j: Int, _ lift: Float) -> V {
            let t = Float(i) / Float(rows), u = Float(j) / Float(cols) * 2 - 1, w = width(t)
            // Typed and in small steps: older Swift compilers give up on these as single expressions.
            let back: Float = lobe * u * u * max(0, 1 - 4 * t)
            var p: V = base + f * (length * t - back * length)
            p += side * (u * w)
            let round: Float = sqrt(max(0, 1 - u * u)), taper: Float = sin(Float.pi * min(max(t, 0.03), 0.97))
            let rise: Float = fold * w * u * u + lift * round * taper
            p += up * rise
            p.y -= droop * t * t * length
            return p
        }
        for (lift, sign) in dome > 0 ? [(dome, Float(1)), (-dome * 0.7, Float(-1))] : [(Float(0), Float(1))] {
            var p: [V] = [], n: [V] = []
            for i in 0...rows {
                for j in 0...cols {
                    p.append(point(i, j, lift))
                    let du = point(min(i + 1, rows), j, lift) - point(max(i - 1, 0), j, lift)
                    let dv = point(i, min(j + 1, cols), lift) - point(i, max(j - 1, 0), lift)
                    let normal = simd_cross(dv, du)
                    n.append(simd_length(normal) > 1e-7 ? simd_normalize(normal) * sign : up * sign)
                }
            }
            var inner: [Int] = [], rim: [Int] = []
            for i in 0..<rows {
                for j in 0..<cols {
                    let a = i * (cols + 1) + j, b = a + cols + 1
                    let tris = [a, a + 1, b, a + 1, b + 1, b]
                    if edge != nil && (j == 0 || j == cols - 1 || i == rows - 1) { rim += tris } else { inner += tris }
                }
            }
            let uv = [SIMD2<Float>](repeating: .zero, count: p.count)
            add(p, n, uv, inner, m)
            if let edge { add(p, n, uv, rim, edge) }
        }
    }

    /// A stem along the curve from `a` to `c`, pulled towards `b`. Returns a way to find points on it.
    @discardableResult
    mutating func stem(_ a: V, _ b: V, _ c: V, _ r: Float, _ m: UInt32) -> (Float) -> V {
        func at(_ t: Float) -> V { a * ((1 - t) * (1 - t)) + b * (2 * t * (1 - t)) + c * (t * t) }
        for i in 0..<8 { rod(at(Float(i) / 8), at(Float(i + 1) / 8), r, m) }
        return at
    }
}

/// Golden pothos in a glossy cream pot: a mound of heart shaped leaves, with vines trailing over the shelf.
func addMoneyPlant(_ s: inout Mesh, at base: V) {
    var random = Seeded(seed: 11)
    let pot = s.mat(0xddd0b6, rough: 0.2)
    let soil = s.mat(0x2a1f18, rough: 0.95)
    let stalk = s.mat(0x6c8a2c, rough: 0.5)
    let greens = [0x4f9526, 0x66ab2e, 0x3f8022, 0x86bd36, 0x559c2a].map { s.mat($0, rough: 0.34) }
    let body: [(Float, Float)] = [
        (0, 0), (0.33, 0), (0.33, 0), (0.4, 0.05), (0.46, 0.2), (0.48, 0.42), (0.46, 0.66), (0.47, 0.82),
        (0.46, 0.84), (0.43, 0.82), (0.43, 0.74), (0, 0.74),
    ]
    s.lathe(body, pot, at: base)
    s.cylinder(0.42, 0.03, soil, at: base + V(0, 0.75, 0))

    func heart(_ w: Float) -> (Float) -> Float {
        { t in w * (t < 0.3 ? 0.78 + 0.22 * sin(t / 0.3 * .pi / 2) : pow(max(0, cos((t - 0.3) / 0.7 * .pi / 2)), 0.9)) }
    }
    func leaf(_ s: inout Mesh, _ random: inout Seeded, _ at: V, _ towards: V, _ length: Float) {
        let face = V(random(-0.45, 0.45), random(0.25, 0.9), random(0.5, 1.1))
        s.blade(
            at, towards, face, length: length, fold: 0.22, droop: random(0.1, 0.35), lobe: 0.16,
            greens[Int(random(0, 4.99))], width: heart(length * random(0.38, 0.45)))
    }
    // The mound
    for i in 0..<64 {
        let turn = Float(i) * 2.4, far = sqrt(random(0.02, 1))
        let out = V(cos(turn), 0, sin(turn) * 0.6)
        let tip = base + V(0, 0.92 + random(0, 0.62) * (1.15 - far * 0.7), 0) + out * (far * 0.62)
        s.stem(base + V(0, 0.75, 0) + out * 0.1, base + V(0, tip.y - base.y + 0.1, 0) + out * 0.2, tip, 0.011, stalk)
        leaf(&s, &random, tip, out * 0.8 + V(random(-0.3, 0.3), random(-0.5, 0.25), 0.35), random(0.27, 0.4))
    }
    // Trailing vines: over the rim, past the front of the shelf, and down
    let vines: [(V, V, V)] = [
        (V(-0.45, 0.85, 0.2), V(-0.92, 1.0, 0.55), V(-0.74, -0.5, 0.62)),
        (V(-0.3, 0.8, 0.4), V(-0.75, 0.55, 0.8), V(-0.45, -0.28, 0.68)),
        (V(0.4, 0.85, 0.25), V(0.76, 0.95, 0.62), V(0.52, -0.52, 0.64)),
        (V(0.42, 0.8, 0.1), V(0.74, 0.7, 0.45), V(0.66, -0.3, 0.6)),
    ]
    for (from, bend, to) in vines {
        let point = s.stem(base + from, base + bend, base + to, 0.014, stalk)
        for i in 1...8 {
            let at = point(Float(i) / 8.2), side: Float = i % 2 == 0 ? 1 : -1
            let tip = at + V(side * 0.11, random(0.0, 0.08), 0.05)
            s.rod(at, tip, 0.008, stalk)
            leaf(&s, &random, tip, V(side, random(-0.9, -0.1), 0.3), random(0.23, 0.34) * (1 - Float(i) * 0.025))
        }
    }
}

/// Jade: short woody branches carrying pairs of plump oval leaves with reddish rims, in a ringed sage pot.
func addJadePlant(_ s: inout Mesh, at base: V) {
    var random = Seeded(seed: 23)
    let pot = s.mat(0xa9bca6, rough: 0.16)
    let rimM = s.mat(0xb59a72, rough: 0.35)
    let soil = s.mat(0x2a1f18, rough: 0.95)
    let wood = s.mat(0x7c8a3e, rough: 0.55)
    let greens = [0x3f6d2c, 0x4a7c30, 0x366027].map { s.mat($0, rough: 0.2) }
    let red = s.mat(0x66682c, rough: 0.25)
    var body: [(Float, Float)] = [(0, 0), (0.34, 0), (0.34, 0)]
    let outline: [(Float, Float)] = [(0.4, 0.04), (0.52, 0.18), (0.58, 0.34), (0.58, 0.48), (0.53, 0.62), (0.5, 0.68)]
    for (a, b) in zip(outline, outline.dropFirst()) {
        for k in 0..<6 {
            let t = Float(k) / 6, y = a.1 + (b.1 - a.1) * t
            body.append((a.0 + (b.0 - a.0) * t + 0.009 * sin(y * 70), y))
        }
    }
    body.append((0.5, 0.68))
    s.lathe(body, pot, at: base)
    s.lathe([(0.5, 0.68), (0.505, 0.72), (0.46, 0.72), (0.45, 0.66)], rimM, at: base)
    s.cylinder(0.46, 0.03, soil, at: base + V(0, 0.65, 0))

    func oval(_ w: Float) -> (Float) -> Float { { t in w * pow(max(0, sin(.pi * pow(t, 1.35))), 0.55) } }
    let tips: [V] = [
        V(-0.52, 1.14, 0.12), V(-0.27, 1.45, -0.05), V(0.04, 1.62, 0.0), V(0.32, 1.42, 0.1), V(0.55, 1.12, 0.05),
        V(-0.08, 1.16, 0.3), V(0.22, 1.02, 0.3),
    ]
    for tip in tips {
        let root = base + V(tip.x * 0.2, 0.64, 0)
        let end = base + tip
        let point = s.stem(root, root + V(tip.x * 0.2, (tip.y - 0.64) * 0.65, 0), end, 0.034, wood)
        let branch = simd_normalize(end - point(0.7))
        for (k, t) in [Float(0.52), 0.79, 1.0].enumerated() {
            let at = point(t)
            let across = simd_normalize(simd_cross(branch, k % 2 == 0 ? V(0, 0, 1) : V(1, 0, 0.3)))
            for side: Float in [-1, 1] {
                let out = across * side + branch * (t == 1 ? 1.1 : 0.45) + V(random(-0.15, 0.15), 0, random(-0.1, 0.25))
                let length = random(0.33, 0.42) * (t == 1 ? 0.8 : 1)
                s.blade(
                    at, out, V(random(-0.2, 0.2), 0.7, 0.8), length: length, fold: 0.18, dome: 0.035,
                    greens[Int(random(0, 2.99))], edge: red, width: oval(length * random(0.3, 0.36)))
            }
        }
    }
}

/// Peace lily: arching pointed leaves and white hoods on tall stems, in a fluted white pot.
func addPeaceLily(_ s: inout Mesh, at base: V) {
    var random = Seeded(seed: 37)
    let pot = s.mat(0xe9e6e0, rough: 0.22)
    let soil = s.mat(0x2a1f18, rough: 0.95)
    let stalk = s.mat(0x3f7428, rough: 0.45)
    let greens = [0x1f5524, 0x2a662a, 0x18461f, 0x316f2c].map { s.mat($0, rough: 0.26) }
    let white = s.mat(0xf4f2ea, rough: 0.45)
    let yellow = s.mat(0xe0b531, rough: 0.6)
    let body: [(Float, Float)] = [
        (0, 0), (0.4, 0), (0.4, 0), (0.48, 0.05), (0.52, 0.14), (0.52, 0.56), (0.5, 0.62), (0, 0.6),
    ]
    s.lathe(body, pot, at: base, ribs: 40, depth: 0.035)
    s.cylinder(0.47, 0.03, soil, at: base + V(0, 0.61, 0))

    func lance(_ w: Float) -> (Float) -> Float { { t in w * pow(max(0, sin(.pi * pow(t, 0.75))), 1.25) } }
    for i in 0..<30 {
        let turn = Float(i) * 2.4, high = random(0, 1)
        let out = V(cos(turn), 0, sin(turn) * 0.55)
        let from = base + V(0, 0.68 + high * 0.32, 0) + out * 0.12
        s.stem(base + V(0, 0.6, 0) + out * 0.06, base + V(0, 0.68 + high * 0.2, 0) + out * 0.08, from, 0.015, stalk)
        let along = out * (1.1 - high * 0.55) + V(0, 0.15 + high * 0.8, 0.12)
        let length = random(0.64, 0.9)
        s.blade(
            from, along, V(-out.x * 0.3, 1, 0.55), length: length, fold: 0.28, droop: random(0.25, 0.6),
            greens[Int(random(0, 3.99))], width: lance(length * random(0.18, 0.22)))
    }
    let flowers: [V] = [V(-0.5, 1.45, 0.2), V(0.0, 1.62, 0.05), V(0.4, 1.42, 0.15), V(0.66, 1.24, 0.25)]
    for (i, f) in flowers.enumerated() {
        let top = base + f
        s.stem(base + V(f.x * 0.15, 0.62, 0), base + V(f.x * 0.35, f.y * 0.75, f.z), top, 0.015, stalk)
        let lean = V(f.x * 0.35, 1, 0.1)
        s.blade(top, lean, V(i % 2 == 0 ? 0.35 : -0.35, -0.1, 1), length: 0.5, fold: 0.65, white, width: lance(0.175))
        s.rod(top + V(0, 0.02, 0.03), top + simd_normalize(lean) * 0.28 + V(0, 0, 0.06), 0.026, yellow)
    }
}

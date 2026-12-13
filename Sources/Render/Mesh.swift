// Triangles and materials, and the shapes everything in the scene is built from.
import simd

// MARK: - Geometry

enum Kind: Float { case pbr, shade, table, plinth, wall, vinyl, art }

/// `p.w` is the artwork slot; `q.x` says what survives when the background is hidden:
/// 0 nothing, 1 the object, 2 only the shadows falling on it.
struct Material { var albedo: SIMD4<Float>; var p: SIMD4<Float>; var q: SIMD4<Float> }

struct Mesh {
    var pos: [Float] = [], nrm: [Float] = [], uv: [Float] = []
    var idx: [UInt32] = [], triMat: [UInt32] = [], materials: [Material] = []
    var coverage: Float = 1
    var moving: Float = 0  // 1 while adding parts of the tonearm

    /// Colours are given as sRGB hex, as picked from the reference.
    mutating func mat(
        _ hex: Int, _ kind: Kind = .pbr, rough: Float = 0.5, metal: Float = 0,
        aniso: Float = 0, art: Float = 0
    ) -> UInt32 {
        func lin(_ s: Int) -> Float { powf(Float(hex >> s & 255) / 255, 2.2) }
        materials.append(
            Material(
                albedo: SIMD4(lin(16), lin(8), lin(0), kind.rawValue),
                p: SIMD4(rough, metal, aniso, art), q: SIMD4(coverage, moving, 0, 0)))
        return UInt32(materials.count - 1)
    }

    mutating func add(_ p: [V], _ n: [V], _ t: [SIMD2<Float>], _ tris: [Int], _ m: UInt32) {
        let base = UInt32(pos.count / 3)
        for v in p { pos += [v.x, v.y, v.z] }
        for v in n { nrm += [v.x, v.y, v.z] }
        for v in t { uv += [v.x, v.y] }
        idx += tris.map { base + UInt32($0) }
        triMat += Array(repeating: m, count: tris.count / 3)
    }

    /// Box with rounded edges; bevels are what catch the light and sell the object.
    mutating func box(
        _ size: V, _ radius: Float, _ m: UInt32, at c: V, q: simd_quatf = simd_quatf(angle: 0, axis: V(0, 1, 0))
    ) {
        let half = size / 2, r = min(radius, half.min() * 0.98), inner = half - r
        let k = 5
        for axis in 0..<3 {
            for sign: Float in [-1, 1] {
                let u = (axis + 1) % 3, w = (axis + 2) % 3
                // Grid lines hug the edges so the bevel is smooth and the face stays flat.
                func line(_ a: Int) -> [Float] {
                    let edge = (0...k).map { inner[a] + r * tan(Float($0) / Float(k) * .pi / 4) }
                    return edge.reversed().map { -$0 } + edge
                }
                let us = line(u), ws = line(w)
                var p: [V] = [], n: [V] = [], t: [SIMD2<Float>] = [], tris: [Int] = []
                for (j, b) in ws.enumerated() {
                    for (i, a) in us.enumerated() {
                        var cube = V()
                        cube[axis] = sign * half[axis]; cube[u] = a; cube[w] = b
                        let core = simd_clamp(cube, -inner, inner)
                        let dir = simd_normalize(cube - core)
                        p.append(c + q.act(core + dir * r))
                        n.append(q.act(dir))
                        t.append(SIMD2(Float(i) / Float(us.count - 1), Float(j) / Float(ws.count - 1)))
                    }
                }
                for j in 0..<(ws.count - 1) {
                    for i in 0..<(us.count - 1) {
                        let a = j * us.count + i, b = a + us.count
                        tris += [a, a + 1, b, a + 1, b + 1, b]
                    }
                }
                add(p, n, t, tris, m)
            }
        }
    }

    /// Surface of revolution from a (radius, height) profile. Repeated points make hard edges.
    mutating func lathe(
        _ profile: [(Float, Float)], _ m: UInt32, at c: V, ribs: Int = 0, depth: Float = 0,
        q: simd_quatf = simd_quatf(angle: 0, axis: V(0, 1, 0))
    ) {
        let seg = ribs > 0 ? ribs * 12 : 160
        var p: [V] = [], n: [V] = [], tris: [Int] = []
        func radius(_ base: Float, _ t: Float) -> Float {
            ribs > 0 ? base * (1 + depth * (abs(sin(t * Float(ribs) / 2)) - 0.5)) : base
        }
        for i in 0..<(profile.count - 1) {
            let a = profile[i], b = profile[i + 1]
            let dr = b.0 - a.0, dy = b.1 - a.1
            if hypot(dr, dy) < 1e-5 { continue }
            let start = p.count
            for (k, end) in [a, b].enumerated() {
                // Smooth with the neighbouring segment unless the profile turns sharply there.
                var nr = dy, ny = -dr
                let j = k == 0 ? i - 1 : i + 1
                if j >= 0 && j < profile.count - 1 {
                    let c0 = profile[j], c1 = profile[j + 1]
                    let er = c1.0 - c0.0, ey = c1.1 - c0.1
                    let cosine = (er * dr + ey * dy) / max(hypot(er, ey) * hypot(dr, dy), 1e-9)
                    if cosine > 0.8 {
                        nr += ey * hypot(dr, dy) / max(hypot(er, ey), 1e-9);
                        ny -= er * hypot(dr, dy) / max(hypot(er, ey), 1e-9)
                    }
                }
                for s in 0...seg {
                    let t = Float(s) / Float(seg) * 2 * .pi
                    let r = radius(end.0, t)
                    p.append(c + q.act(V(r * cos(t), end.1, r * sin(t))))
                    let slope = ribs > 0 ? (radius(1, t + 0.002) - radius(1, t - 0.002)) / 0.004 : 0
                    let normal = V(nr * (cos(t) + slope * sin(t)), ny, nr * (sin(t) - slope * cos(t)))
                    n.append(q.act(simd_normalize(normal)))
                }
            }
            for s in 0..<seg {
                let x = start + s, y = x + seg + 1
                tris += [x, y, x + 1, x + 1, y, y + 1]
            }
        }
        add(p, n, Array(repeating: .zero, count: p.count), tris, m)
    }

    mutating func cylinder(_ r: Float, _ h: Float, _ m: UInt32, at c: V, bevel: Float = 0.012) {
        let b = min(bevel, r * 0.4, h * 0.4)
        lathe(
            [
                (0, -h / 2), (r - b, -h / 2), (r - b, -h / 2), (r, -h / 2 + b), (r, h / 2 - b),
                (r - b, h / 2), (r - b, h / 2), (0, h / 2),
            ], m, at: c)
    }

    mutating func rod(_ a: V, _ b: V, _ r: Float, _ m: UInt32) {
        let d = b - a, len = simd_length(d)
        lathe(
            [(0, 0), (r, 0), (r, 0), (r, len), (r, len), (0, len)], m, at: a,
            q: simd_quatf(from: V(0, 1, 0), to: d / len))
    }

    /// Flat rectangle carrying artwork; `u` and `v` are half-extents to the right and downward.
    mutating func quad(_ c: V, _ u: V, _ v: V, _ m: UInt32) {
        let n = simd_normalize(simd_cross(v, u))
        add(
            [c - u - v, c + u - v, c - u + v, c + u + v], [n, n, n, n],
            [[0, 0], [1, 0], [0, 1], [1, 1]], [0, 1, 2, 1, 3, 2], m)
    }

    mutating func disc(_ c: V, _ r: Float, _ m: UInt32) {
        var p = [c], t: [SIMD2<Float>] = [[0.5, 0.5]], tris: [Int] = []
        for s in 0...96 {
            let a = Float(s) / 96 * 2 * .pi
            p.append(c + V(r * cos(a), 0, r * sin(a)))
            t.append([0.5 + 0.5 * cos(a), 0.5 + 0.5 * sin(a)])
            if s > 0 { tris += [0, s + 1, s] }
        }
        add(p, Array(repeating: V(0, 1, 0), count: p.count), t, tris, m)
    }
}

func yaw(_ degrees: Float) -> simd_quatf { simd_quatf(angle: degrees * .pi / 180, axis: V(0, 1, 0)) }

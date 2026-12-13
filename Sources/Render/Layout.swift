// Cameras, turntables and the parts of the frame that change. The app uses these as well as the renderer.
import simd

typealias V = SIMD3<Float>

// MARK: - Layout shared with the app

/// The two camera set-ups: the room seen from a chair, and the table seen from straight above.
enum Vantage: String, CaseIterable { case room, top }

enum Player: Int, CaseIterable {
    case walnut = 1, black = 2, technics = 3

    var label: String {
        switch self {
        case .walnut: return "T1: Walnut Cream"
        case .black: return "T2: Audio-Technica AT-LP60X"
        case .technics: return "T3: Technics SL-1200"
        }
    }
    var pivot: V {
        switch self {
        case .walnut: return V(1.85, 0, -1.03)
        case .black: return V(1.78, 0, -1.30)
        case .technics: return V(1.675, 0, -0.99)
        }
    }
    var record: SIMD2<Float> {
        switch self {
        case .walnut: return [-0.53, 0.09]
        case .black: return [-0.03, 0]
        case .technics: return [-0.535, -0.01]
        }
    }
    /// Arm angles from straight ahead, degrees: parked, at the first groove, at the last.
    var sweep: (rest: Float, first: Float, last: Float) {
        switch self {
        case .walnut: return (5, 33, 51)
        case .black: return (-3, 14.5, 36.5)
        case .technics: return (0, 24, 42)
        }
    }
    /// Height of the flat plane the app turns the arm in: that of the headshell.
    var armHeight: Float { self == .black ? 1.05 : 1.2 }
    /// Positions that are rendered, at most 3 degrees apart. The app turns the arm between them.
    var armAngles: [Float] {
        let count = Int(((sweep.last - sweep.rest) / 3).rounded(.up))
        return (0...count).map { sweep.rest + (sweep.last - sweep.rest) * Float($0) / Float(count) }
    }
}

/// Pinhole cameras in a 2380×1546 reference frame; the room one is fitted to the layout screenshot.
struct Camera {
    static let ref = SIMD2<Float>(2380, 1546)
    var pos, right, up, fwd: V
    var focal: Float = 5467.7
    var principal: SIMD2<Float>

    init(_ vantage: Vantage) {
        if vantage == .room {
            let p: Float = 0.3085
            (pos, right, up, fwd) = (V(0, 15.446, 30.236), V(1, 0, 0), V(0, cos(p), -sin(p)), V(0, -sin(p), -cos(p)))
            principal = [1190, 773 - 635.9]
        } else {
            (pos, right, up, fwd) = (V(0, 32, 0), V(1, 0, 0), V(0, 0, -1), V(0, -1, 0))
            principal = [1190, 773]
        }
    }

    func project(_ p: V) -> SIMD2<Float> {
        let d = p - pos, z = simd_dot(d, fwd)
        return principal + SIMD2(simd_dot(d, right), -simd_dot(d, up)) * (focal / z)
    }
}

/// Part of the frame the tonearm and its shadow can reach, in reference pixels: x, y, width, height.
func armRect(_ vantage: Vantage, _ player: Player) -> SIMD4<Float> {
    let camera = Camera(vantage)
    var lo = SIMD2<Float>(repeating: .infinity), hi = -lo
    for angle in player.armAngles {
        let a = angle * .pi / 180
        let along = V(-sin(a), 0, cos(a)), across = V(cos(a), 0, sin(a))
        for z: Float in [-0.75, 0, 1.3, 2.75] {
            for x: Float in [-0.6, 0.55] {
                for y: Float in [0.8, 1.85] {
                    let q = camera.project(player.pivot + along * z + across * x + V(0, y, 0))
                    lo = simd_min(lo, q); hi = simd_max(hi, q)
                }
            }
        }
    }
    lo = simd_max((lo - 12).rounded(.down), .zero)
    hi = simd_min((hi + 12).rounded(.up), Camera.ref)
    return SIMD4(lo.x, lo.y, hi.x - lo.x, hi.y - lo.y)
}

/// What can stand on the shelf, left to right.
enum Plant: String, CaseIterable {
    case money, jade, lily
    var label: String { self == .money ? "Money Plant" : self == .jade ? "Jade Plant" : "Peace Lily" }
}

/// Part of the room frame the shelf, its plants and their shadows can reach, in reference pixels.
func shelfRect() -> SIMD4<Float> {
    let camera = Camera(.room)
    var lo = SIMD2<Float>(repeating: .infinity), hi = -lo
    for x: Float in [-7.05, -0.3] {
        for y: Float in [0.7, 5.55] {
            for z: Float in [-3.46, -2.0] {
                let q = camera.project(V(x, y, z))
                lo = simd_min(lo, q)
                hi = simd_max(hi, q)
            }
        }
    }
    lo = simd_max((lo - 12).rounded(.down), .zero)
    hi = simd_min((hi + 12).rounded(.up), Camera.ref)
    return SIMD4(lo.x, lo.y, hi.x - lo.x, hi.y - lo.y)
}

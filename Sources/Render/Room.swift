// The wall, the framed picture, the shelf and the lamp.
import simd

/// What is on the wall beside the picture.
enum Shelf: Equatable { case none, empty, with(Plant) }

/// Wall, framed picture, lamp and shelf: only there in the room view.
func addRoom(_ s: inout Mesh, _ shelf: Shelf) {
    s.coverage = 0
    let black = s.mat(0x141312, rough: 0.33)
    let wall = s.mat(0xdcb69a, .wall, rough: 0.92)
    s.box(V(48, 22, 0.4), 0.01, wall, at: V(0, 10, -3.66))

    // Framed picture: walnut moulding, card mount, artwork.
    let moulding = s.mat(0x8c6a50, .plinth, rough: 0.35)
    let mount = s.mat(0xd6c9b2, rough: 0.85)
    for x: Float in [0.475, 3.045] { s.box(V(0.13, 3.44, 0.15), 0.025, moulding, at: V(x, 4.48, -3.285)) }
    for y: Float in [2.825, 6.135] { s.box(V(2.70, 0.13, 0.15), 0.025, moulding, at: V(1.76, y, -3.285)) }
    s.box(V(2.46, 3.20, 0.03), 0.004, mount, at: V(1.76, 4.48, -3.295))
    s.quad(V(1.76, 4.48, -3.274), V(1.02, 0, 0), V(0, -1.39, 0), s.mat(0xe6e6e6, .art, rough: 0.6, art: 1))

    // Just out of frame: the window reveal that cuts the low light into a diagonal.
    let light = V(-8.9, 1.6, -2.3), a = V(-7.9, 0.9, -3.46), c = V(-6.5, 0, -1.3)
    let p1 = simd_mix(light, a, V(repeating: 0.5)), p2 = simd_mix(light, c, V(repeating: 0.5))
    let away = simd_normalize(simd_cross(a - light, c - light)) * 1.2
    s.add(
        [p1, p2, p1 + away, p2 + away], Array(repeating: simd_normalize(away), count: 4),
        Array(repeating: .zero, count: 4), [0, 1, 2, 1, 3, 2], black)

    if shelf != .none {
        let plank = s.mat(0x9a7454, .plinth, rough: 0.4)
        s.box(V(5.85, 0.15, 1.16), 0.025, plank, at: V(-3.68, 2.955, -2.9))
        for x: Float in [-5.9, -1.5] {
            s.box(V(0.09, 0.5, 0.06), 0.012, black, at: V(x, 2.64, -3.43))
            s.box(V(0.09, 0.06, 0.8), 0.012, black, at: V(x, 2.85, -3.06))
            s.rod(V(x, 2.43, -3.42), V(x, 2.84, -2.72), 0.028, black)
        }
    }
    // One plant at a time: the app adds up the ones that are wanted.
    switch shelf {
    case .with(.money):
        s.enlarged(1.14, about: V(-5.45, 3.03, -2.82)) { addMoneyPlant(&$0, at: $1) }
    case .with(.jade):
        s.enlarged(1.25, about: V(-3.55, 3.03, -2.85)) { addJadePlant(&$0, at: $1) }
    case .with(.lily):
        s.enlarged(1.08, about: V(-1.72, 3.03, -2.85)) { addPeaceLily(&$0, at: $1) }
    case .none, .empty: break
    }
    addLamp(&s)
    s.coverage = 1
}

func addLamp(_ s: inout Mesh) {
    let base = V(5.95, 0, -2.28)  // the shader's LAMP sits inside the shade above this
    let clay = s.mat(0xa85a3a, rough: 0.6)
    let body: [(Float, Float)] = [
        (0, 0), (0.54, 0), (0.54, 0), (0.64, 0.09), (0.66, 0.16), (0.66, 0.55), (0.63, 0.63), (0.52, 0.71), (0, 0.71),
    ]
    s.lathe(body, clay, at: base, ribs: 44, depth: 0.07)
    let shade = s.mat(0xd9a066, .shade, rough: 0.8)
    s.lathe(
        [(1.02, 0.72), (1.13, 0.77), (1.19, 0.85), (1.2, 0.93), (1.17, 1.01), (0.37, 2.45)],
        shade, at: base, ribs: 72, depth: 0.028)
    s.lathe([(0.37, 2.45), (0.37, 2.45), (0, 2.45)], shade, at: base)
    let cord = s.mat(0x0d0b0a, rough: 0.45)
    s.rod(V(6.5, 0.03, -2.3), V(7.6, 0.025, -1.95), 0.025, cord)
    s.rod(V(7.6, 0.025, -1.95), V(12, 0.025, -2.5), 0.025, cord)
}

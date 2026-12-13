// The three turntables.
import simd

func addWalnutPlayer(_ s: inout Mesh, armAngle: Float?) {
    let walnut = s.mat(0xb89878, .plinth, rough: 0.38)
    let cream = s.mat(0xd3ccbd, rough: 0.34)
    let silver = s.mat(0xd9d5cd, rough: 0.27, metal: 1)
    let gold = s.mat(0xc9a266, rough: 0.30, metal: 1)
    let dullGold = s.mat(0x8d7142, rough: 0.38, metal: 1)
    let copper = s.mat(0xb06f45, rough: 0.34, metal: 1)
    let black = s.mat(0x141312, rough: 0.33)

    // Turntable: walnut plinth, brass reveal, cream top plate.
    let dx: Float = 0.098
    for x: Float in [-2.0, 2.0] {
        for z: Float in [-1.35, 1.35] { s.cylinder(0.17, 0.11, black, at: V(x + dx, 0.055, z)) }
    }
    s.box(V(4.6, 0.62, 3.29), 0.045, walnut, at: V(dx, 0.42, 0))
    s.box(V(4.52, 0.035, 3.21), 0.012, dullGold, at: V(dx, 0.738, 0))
    s.box(V(4.45, 0.055, 3.14), 0.018, cream, at: V(dx, 0.773, 0))
    s.quad(V(-1.33, 0.36, 1.6465), V(0.8, 0, 0), V(0, -0.11, 0), s.mat(0xb89878, .plinth, rough: 0.38, art: 7))
    s.cylinder(0.042, 0.035, black, at: V(1.55, 0.815, 1.33))
    s.cylinder(0.115, 0.2, gold, at: V(1.92, 0.9, 1.31), bevel: 0.025)

    // Ribbed aluminium platter
    let centre = V(Player.walnut.record.x, 0, Player.walnut.record.y)
    var rim: [(Float, Float)] = [(0, 0.8), (1.47, 0.8)]
    for i in 0..<4 {
        let y = 0.80 + Float(i) * 0.062
        rim += [(1.47, y), (1.47, y), (1.53, y + 0.008), (1.535, y + 0.026), (1.53, y + 0.046), (1.47, y + 0.054)]
    }
    rim += [(1.47, 1.048), (1.47, 1.048), (0, 1.048)]
    s.lathe(rim, silver, at: centre)

    let vinyl = s.mat(0x17161a, .vinyl, rough: 0.3, aniso: 0.75)
    s.lathe(
        [(0, 1.048), (1.49, 1.048), (1.49, 1.048), (1.50, 1.062), (1.49, 1.078), (1.49, 1.078), (0, 1.078)],
        vinyl, at: centre)
    s.disc(centre + V(0, 1.0795, 0), 0.47, s.mat(0xe6e6e6, .art, rough: 0.55, art: 6))
    s.cylinder(0.042, 0.19, copper, at: centre + V(0, 1.16, 0))

    // Tonearm, built along +z from the pivot and swung toward the record.
    let pivot = Player.walnut.pivot
    s.cylinder(0.24, 0.3, black, at: pivot + V(0, 0.95, 0), bevel: 0.03)
    s.cylinder(0.15, 0.42, silver, at: pivot + V(0, 1.3, 0))
    guard let armAngle else { return }
    let q = yaw(-armAngle)
    func arm(_ x: Float, _ y: Float, _ z: Float) -> V { pivot + q.act(V(x, y, z)) }
    s.moving = 1
    defer { s.moving = 0 }
    let armSilver = s.mat(0xd9d5cd, rough: 0.27, metal: 1)
    let armGold = s.mat(0xc9a266, rough: 0.30, metal: 1)
    let armCopper = s.mat(0xb06f45, rough: 0.34, metal: 1)
    let armBlack = s.mat(0x141312, rough: 0.33)
    s.cylinder(0.075, 0.12, armSilver, at: arm(0, 1.55, 0), bevel: 0.04)
    s.rod(arm(0, 1.56, -0.3), arm(0.25, 1.22, 1.9), 0.032, armGold)
    s.rod(arm(0.25, 1.22, 1.9), arm(0.02, 1.19, 2.42), 0.032, armSilver)
    s.rod(arm(-0.03, 1.60, -0.52), arm(-0.005, 1.57, -0.2), 0.16, armSilver)
    s.box(V(0.2, 0.11, 0.3), 0.025, armBlack, at: arm(0, 1.18, 2.5), q: q * yaw(-26))
    s.box(V(0.12, 0.09, 0.13), 0.012, armCopper, at: arm(0, 1.11, 2.54), q: q * yaw(-26))

}

/// Square black automatic deck with a straight arm, silver-rimmed platter and front buttons.
func addBlackPlayer(_ s: inout Mesh, armAngle: Float?) {
    let shell = s.mat(0x222224, rough: 0.42)
    let face = s.mat(0x34353a, rough: 0.34, metal: 0.5)
    let black = s.mat(0x101011, rough: 0.30)
    let felt = s.mat(0x161617, rough: 0.95)
    let silver = s.mat(0xdcdcde, rough: 0.24, metal: 1)
    let print = s.mat(0x9a9a9c, rough: 0.5)

    // Feet, shell, front fascia
    for x: Float in [-1.75, 1.75] {
        for z: Float in [-1.55, 1.55] { s.cylinder(0.3, 0.2, black, at: V(x, 0.1, z), bevel: 0.05) }
    }
    s.box(V(4.3, 0.46, 3.9), 0.07, shell, at: V(0, 0.42, 0))
    s.box(V(4.2, 0.3, 0.06), 0.02, face, at: V(0, 0.42, 1.95))
    for x: Float in [-1.72, 1.05, 1.42, 1.79] {
        s.rod(V(x, 0.41, 1.96), V(x, 0.41, 2.02), 0.095, black)
        s.rod(V(x, 0.41, 2.0), V(x, 0.41, 2.035), 0.06, shell)
    }
    for x: Float in [-1.78, -1.66, 1.02, 1.42, 1.79] {
        s.box(V(0.09, 0.006, 0.022), 0.002, print, at: V(x, 0.653, 1.83))
    }
    // Lid hinges
    for x: Float in [-1.6, 1.6] { s.box(V(0.42, 0.16, 0.14), 0.025, black, at: V(x, 0.62, -1.98)) }

    // 45 adapter in its well
    s.cylinder(0.27, 0.05, black, at: V(-1.66, 0.665, -1.5), bevel: 0.015)
    s.cylinder(0.19, 0.08, shell, at: V(-1.66, 0.68, -1.5), bevel: 0.02)
    s.cylinder(0.07, 0.1, black, at: V(-1.66, 0.7, -1.5))

    let centre = V(Player.black.record.x, 0, Player.black.record.y)
    s.lathe(
        [(0, 0.65), (1.66, 0.65), (1.66, 0.65), (1.69, 0.78), (1.675, 0.8), (1.62, 0.8), (1.62, 0.8), (0, 0.8)],
        silver, at: centre)
    s.cylinder(1.6, 0.03, felt, at: centre + V(0, 0.805, 0))
    let vinyl = s.mat(0x141317, .vinyl, rough: 0.26, aniso: 0.75)
    s.lathe(
        [(0, 0.82), (1.54, 0.82), (1.54, 0.82), (1.55, 0.835), (1.54, 0.85), (1.54, 0.85), (0, 0.85)], vinyl, at: centre
    )
    s.disc(centre + V(0, 0.8515, 0), 0.5, s.mat(0xe6e6e6, .art, rough: 0.55, art: 6))
    s.cylinder(0.035, 0.18, silver, at: centre + V(0, 0.93, 0))

    // Size selector
    s.cylinder(0.09, 0.07, black, at: V(1.55, 0.68, 1.42))
    s.box(V(0.44, 0.06, 0.1), 0.02, black, at: V(1.76, 0.72, 1.42))

    // Arm mount, then the straight arm with its counterweight, headshell and cartridge.
    let pivot = Player.black.pivot
    s.cylinder(0.42, 0.07, black, at: pivot + V(0, 0.68, 0.05), bevel: 0.02)
    s.cylinder(0.17, 0.42, shell, at: pivot + V(0, 0.9, 0), bevel: 0.04)
    // Arm rest
    s.box(V(0.13, 0.36, 0.11), 0.02, black, at: V(pivot.x + 0.2, 0.82, pivot.z + 1.15))
    guard let armAngle else { return }
    let q = yaw(-armAngle)
    func arm(_ x: Float, _ y: Float, _ z: Float) -> V { pivot + q.act(V(x, y, z)) }
    s.moving = 1
    defer { s.moving = 0 }
    let armShell = s.mat(0x222224, rough: 0.42)
    let armBlack = s.mat(0x101011, rough: 0.30)
    let armSilver = s.mat(0xdcdcde, rough: 0.24, metal: 1)
    let armWhite = s.mat(0xe4e2dc, rough: 0.35)
    s.box(V(0.34, 0.26, 0.42), 0.05, armBlack, at: arm(0, 1.16, -0.02), q: q)
    s.rod(arm(0, 1.17, -0.62), arm(0, 1.17, -0.22), 0.2, armBlack)
    for i in 0..<4 {
        s.rod(arm(0, 1.17, -0.58 + Float(i) * 0.09), arm(0, 1.17, -0.54 + Float(i) * 0.09), 0.215, armShell)
    }
    s.rod(arm(0, 1.16, 0.15), arm(0, 1.03, 1.78), 0.045, armSilver)
    s.box(V(0.21, 0.13, 0.46), 0.03, armBlack, at: arm(0.02, 1.02, 1.98), q: q * yaw(-12))
    s.box(V(0.17, 0.11, 0.17), 0.015, armWhite, at: arm(0.045, 0.93, 2.09), q: q * yaw(-12))
    s.box(V(0.2, 0.025, 0.05), 0.008, armBlack, at: arm(0.19, 1.03, 2.03), q: q * yaw(-12))
}

/// Silver direct-drive deck after the Technics SL-1200. Positions are read off a photo taken from above,
/// in its pixels: 252 to a unit, the middle of the deck at (656, 649.5).
func addTechnicsPlayer(_ s: inout Mesh, armAngle: Float?) {
    func at(_ x: Float, _ z: Float, _ y: Float) -> V { V((x - 656) / 252, y, (z - 649.5) / 252) }
    let alu = s.mat(0xc9cacc, rough: 0.38, metal: 1)
    let bright = s.mat(0xe4e5e7, rough: 0.2, metal: 1)
    let gold = s.mat(0xc9a14c, rough: 0.28, metal: 1)
    let black = s.mat(0x121213, rough: 0.3)
    let rubber = s.mat(0x1c1c1e, rough: 0.9)
    let blue = s.mat(0x4d9bff, rough: 0.3)
    let top: Float = 0.86

    // Feet, black body, brushed top plate
    for x: Float in [-2.03, 2.03] {
        for z: Float in [-1.48, 1.48] { s.cylinder(0.34, 0.3, black, at: V(x, 0.15, z), bevel: 0.06) }
    }
    s.box(V(4.82, 0.46, 3.72), 0.1, black, at: V(0, 0.52, 0))
    s.box(V(4.93, 0.12, 3.83), 0.03, alu, at: V(0, 0.8, 0))

    // Platter: a sloping black rim set with strobe dots, a gold ring, then the mat
    let centre = V(Player.technics.record.x, 0, Player.technics.record.y)
    s.lathe([(0, top), (1.68, top), (1.68, top), (1.69, 0.885), (1.56, 1.0), (1.56, 1.0), (0, 1.0)], black, at: centre)
    let out = simd_normalize(V(0.663, 0.749, 0))
    for (t, count) in [(Float(0.2), 150), (0.52, 144), (0.82, 138)] {
        let r = 1.69 - 0.13 * t, y = 0.885 + 0.115 * t
        for i in 0..<count {
            let a = Float(i) / Float(count) * 2 * .pi
            let n = V(out.x * cos(a), out.y, out.x * sin(a))
            let c = centre + V(r * cos(a), y, r * sin(a)) + n * 0.003
            let u = V(-sin(a), 0, cos(a)), v = simd_cross(n, u)
            let ring = (0..<6).map { k -> V in
                let b = Float(k) / 6 * 2 * .pi
                return c + (u * cos(b) + v * sin(b)) * 0.019
            }
            s.add(
                ring, Array(repeating: n, count: 6), Array(repeating: .zero, count: 6),
                [0, 1, 2, 0, 2, 3, 0, 3, 4, 0, 4, 5], bright)
        }
    }
    s.lathe(
        [(1.48, 1.0), (1.48, 1.014), (1.48, 1.014), (1.56, 1.014), (1.56, 1.014), (1.56, 1.0)], gold, at: centre)
    s.cylinder(1.48, 0.016, rubber, at: centre + V(0, 1.008, 0), bevel: 0.004)
    let vinyl = s.mat(0x141317, .vinyl, rough: 0.26, aniso: 0.75)
    s.lathe(
        [(0, 1.018), (1.47, 1.018), (1.47, 1.018), (1.48, 1.032), (1.47, 1.046), (1.47, 1.046), (0, 1.046)],
        vinyl, at: centre)
    s.disc(centre + V(0, 1.0475, 0), 0.47, s.mat(0xe6e6e6, .art, rough: 0.55, art: 6))
    s.cylinder(0.035, 0.17, bright, at: centre + V(0, 1.12, 0))

    // 45 adapter, power knob with its blue light, start and speed buttons, strobe lamp
    s.cylinder(0.22, 0.07, bright, at: at(134, 260, top + 0.03), bevel: 0.02)
    s.cylinder(0.05, 0.11, black, at: at(134, 260, top + 0.06))
    s.cylinder(0.15, 0.27, alu, at: at(90, 935, top + 0.13), bevel: 0.035)
    s.cylinder(0.11, 0.02, bright, at: at(90, 935, top + 0.275), bevel: 0.006)
    s.box(V(0.05, 0.03, 0.16), 0.01, blue, at: at(131, 935, top + 0.015))
    s.box(V(0.45, 0.07, 0.36), 0.02, bright, at: at(123, 1055, top + 0.035))
    for x: Float in [228, 297] {
        s.box(V(0.25, 0.05, 0.08), 0.012, bright, at: at(x, 1091, top + 0.025))
        s.box(V(0.07, 0.008, 0.016), 0.002, blue, at: at(x + 14, 1091, top + 0.053))
    }
    s.cylinder(0.06, 0.34, bright, at: at(745, 1080, top + 0.17), bevel: 0.02)
    s.cylinder(0.035, 0.05, alu, at: at(779, 1080, top + 0.025))

    // Pitch slider, x2 and reset buttons, badge
    s.box(V(0.22, 0.014, 1.32), 0.004, alu, at: at(1183, 842, top + 0.007))
    s.box(V(0.045, 0.006, 1.22), 0.002, black, at: at(1183, 842, top + 0.016))
    s.box(V(0.2, 0.13, 0.21), 0.035, bright, at: at(1185, 843, top + 0.08))
    for k in 0..<9 { s.box(V(0.05, 0.005, 0.009), 0.001, black, at: at(1146, 708 + Float(k) * 34, top + 0.003)) }
    s.box(V(0.23, 0.04, 0.08), 0.01, bright, at: at(1185, 628, top + 0.02))
    s.cylinder(0.09, 0.09, bright, at: at(1096, 943, top + 0.045), bevel: 0.02)
    s.box(V(0.52, 0.014, 0.15), 0.004, black, at: at(1146, 1077, top + 0.007))
    s.box(V(0.4, 0.005, 0.02), 0.001, gold, at: at(1146, 1070, top + 0.017))
    s.box(V(0.34, 0.005, 0.02), 0.001, gold, at: at(940, 1071, top + 0.003))  // where the maker's name goes

    // Arm base, anti-skate dial, cue lever and arm rest
    let pivot = Player.technics.pivot
    s.cylinder(0.62, 0.05, bright, at: pivot + V(0, top + 0.025, 0), bevel: 0.015)
    s.cylinder(0.46, 0.08, alu, at: pivot + V(0, 0.93, 0), bevel: 0.02)
    s.cylinder(0.32, 0.04, black, at: pivot + V(0, 0.985, 0), bevel: 0.01)
    s.cylinder(0.17, 0.3, alu, at: pivot + V(0, 1.14, 0), bevel: 0.03)
    s.cylinder(0.14, 0.2, bright, at: at(1190, 425, 0.99), bevel: 0.025)
    s.rod(at(1134, 470, 1.04), at(1170, 570, 1.1), 0.018, bright)
    s.cylinder(0.035, 0.12, alu, at: at(1170, 574, 1.1))
    s.box(V(0.075, 0.42, 0.075), 0.015, black, at: pivot + V(0.012, 1.07, 0.555))

    guard let armAngle else { return }
    let q = yaw(-armAngle)
    func arm(_ x: Float, _ y: Float, _ z: Float) -> V { pivot + q.act(V(x, y, z)) }
    s.moving = 1
    defer { s.moving = 0 }
    let armBright = s.mat(0xe4e5e7, rough: 0.2, metal: 1)
    let armAlu = s.mat(0xc9cacc, rough: 0.38, metal: 1)
    let armGold = s.mat(0xc9a14c, rough: 0.28, metal: 1)
    let armBlack = s.mat(0x151415, rough: 0.28)
    // Gimbal yoke, counterweight
    s.box(V(0.3, 0.2, 0.22), 0.04, armBright, at: arm(0, 1.37, 0), q: q)
    s.rod(arm(0, 1.37, -0.05), arm(0.06, 1.37, -0.4), 0.055, armAlu)
    s.rod(arm(0.055, 1.37, -0.36), arm(0.1, 1.37, -0.72), 0.17, armBright)
    s.rod(arm(0.062, 1.37, -0.42), arm(0.068, 1.37, -0.5), 0.184, armAlu)
    // The S-shaped tube
    let tube = [
        arm(0, 1.37, 0.08), arm(0.005, 1.355, 0.36), arm(0.02, 1.34, 0.62), arm(0.067, 1.32, 0.95),
        arm(0.145, 1.29, 1.27), arm(0.16, 1.27, 1.51), arm(0.122, 1.25, 1.77), arm(0.03, 1.235, 1.96),
        arm(-0.11, 1.22, 2.08),
    ]
    for (a, b) in zip(tube, tube.dropFirst()) {
        s.rod(a, b, 0.043, armGold)
        s.cylinder(0.043, 0.07, armGold, at: b, bevel: 0.03)
    }
    s.rod(arm(-0.07, 1.225, 2.05), arm(-0.16, 1.215, 2.12), 0.062, armGold)
    // Headshell, cartridge, finger lift, stylus
    let head = q * yaw(-33)
    s.box(V(0.2, 0.05, 0.34), 0.012, armBlack, at: arm(-0.245, 1.2, 2.25), q: head)
    s.box(V(0.15, 0.1, 0.2), 0.015, armBlack, at: arm(-0.29, 1.13, 2.31), q: head)
    s.box(V(0.152, 0.02, 0.1), 0.004, armAlu, at: arm(-0.3, 1.14, 2.32), q: head)
    s.rod(arm(-0.18, 1.21, 2.3), arm(0.02, 1.25, 2.43), 0.014, armBlack)
    s.rod(arm(-0.34, 1.09, 2.38), arm(-0.36, 1.055, 2.43), 0.008, armAlu)
}

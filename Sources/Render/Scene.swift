// The records, and putting one whole scene together.
import simd

/// Room view: now playing leans on a stand at the left, played records lie at the right.
func addLeaningRecords(_ s: inout Mesh) {
    let paper = s.mat(0xddd5c6, rough: 0.75)
    let gold = s.mat(0xc9a266, rough: 0.30, metal: 1)

    // Now-playing sleeve on its stand
    let turn = yaw(8.9)
    let stand = V(-4.33, 0, 1.1)
    let rosewood = s.mat(0xa5826a, .plinth, rough: 0.33)
    s.box(V(3.5, 0.27, 0.66), 0.03, rosewood, at: stand + V(0, 0.135, 0), q: turn)
    s.box(V(3.5, 0.055, 0.03), 0.008, gold, at: stand + turn.act(V(0, 0.15, 0.34)), q: turn)
    let lean = turn * simd_quatf(angle: -8 * .pi / 180, axis: V(1, 0, 0))
    let foot = stand + turn.act(V(0, 0.22, 0.12))
    s.box(V(3.22, 3.22, 0.07), 0.008, paper, at: foot + lean.act(V(0, 1.61, 0)), q: lean)
    s.quad(
        foot + lean.act(V(0, 1.61, 0.0362)), lean.act(V(1.6, 0, 0)), lean.act(V(0, -1.6, 0)),
        s.mat(0xe6e6e6, .art, rough: 0.42, art: 2))

    // Played records, newest (art 3) on top
    for (i, c) in [(Float(4.93), Float(0.70), Float(-3.8)), (4.86, 0.62, 3.0), (4.74, 0.56, 9.0)].enumerated() {
        let y = 0.145 - Float(i) * 0.056
        let q = yaw(c.2)
        s.box(V(3.12, 0.054, 3.0), 0.006, paper, at: V(c.0, y, c.1), q: q)
        s.quad(
            V(c.0, y + 0.0278, c.1), q.act(V(1.55, 0, 0)), q.act(V(0, 0, 1.49)),
            s.mat(0xe6e6e6, .art, rough: 0.45, art: Float(3 + i)))
    }
}

/// Top view: now playing lies flat at the left, played records stack at the right.
func addFlatRecords(_ s: inout Mesh) {
    let paper = s.mat(0xddd5c6, rough: 0.75)
    func record(_ x: Float, _ z: Float, _ y: Float, _ turn: Float, _ slot: Float) {
        let q = yaw(turn)
        s.box(V(3.2, 0.054, 3.2), 0.006, paper, at: V(x, y, z), q: q)
        s.quad(
            V(x, y + 0.0278, z), q.act(V(1.59, 0, 0)), q.act(V(0, 0, 1.59)),
            s.mat(0xe6e6e6, .art, rough: 0.45, art: slot))
    }
    record(-4.6, 0.05, 0.03, 4, 2)
    record(4.62, 0.05, 0.145, -3, 3)
    record(4.78, -0.12, 0.089, 7, 4)
    record(4.50, 0.20, 0.033, -11, 5)
}

/// `armAngle` nil leaves the moving part of the tonearm out.
func buildScene(_ vantage: Vantage, _ player: Player, armAngle: Float?, shelf: Shelf = .none) -> Mesh {
    var s = Mesh()
    s.coverage = 2
    let tableM = s.mat(0x86665c, .table, rough: 0.40)
    s.coverage = 1
    s.box(V(48, 0.5, 20), 0.02, tableM, at: V(0, -0.25, vantage == .room ? 6.54 : 0))
    if vantage == .room { addRoom(&s, shelf); addLeaningRecords(&s) } else { addFlatRecords(&s) }
    switch player {
    case .walnut: addWalnutPlayer(&s, armAngle: armAngle)
    case .black: addBlackPlayer(&s, armAngle: armAngle)
    case .technics: addTechnicsPlayer(&s, armAngle: armAngle)
    }
    return s
}

// Clawper — Clockwork's movement: where every wheel, bridge and jewel sits, and how each is made.
//
// Everything is laid out looking straight down on the dial: x to 3 o'clock, y to 12, z up towards the viewer, the hands'
// axis at 0,0 and the middle of the chapter ring 9.7 away. The train is a real one: each pair of wheels has whole
// numbers of teeth of the same size, their axes are exactly as far apart as those need, and together they turn the
// centre wheel once an hour, the fourth wheel once a minute and the escape wheel half a tooth on every beat.
import Foundation
import simd

/// What turns on its own; the number is stored in each corner of the mesh (ClockVert.pos.w).
enum ClockPart: Int, CaseIterable {
    case fixed, centre, third, fourth, escape, balance, spring, lever, barrel, minuteWheel, hourWheel
    case hourHand, minuteHand, secondHand, moon, hammerA, hammerB
}

enum ClockWorks {
    // ---- the train: teeth and size of tooth (module) of each pair
    static let centreTeeth = 80, thirdPinion = 10, thirdTeeth = 75, fourthPinion = 10, fourthTeeth = 48, escapePinion = 12, escapeTeeth = 15
    static let barrelTeeth = 96, centrePinion = 12
    static let cannonTeeth = 12, minuteTeeth = 36, minutePinion = 10, hourTeeth = 40
    static let mBarrel: Float = 0.08, mCentre: Float = 0.08, mThird: Float = 0.064, mFourth: Float = 0.08
    static let mCannon: Float = 0.05, mHour: Float = 0.048

    /// the axis of a wheel meshing with one at `a`, in direction `deg`
    private static func next(_ a: V2, _ deg: Float, _ z1: Int, _ z2: Int, _ m: Float) -> V2 {
        a + V2(cosf(deg * .pi / 180), sinf(deg * .pi / 180)) * (Float(z1 + z2) * m * 0.5)
    }
    /// how far a wheel's teeth are turned so that they stand in the gaps of the one before: `a` is that wheel (teeth, turned
    /// by), the new one has z2 teeth and lies in direction `deg` from it
    private static func mesh(_ z1: Int, _ a: Float, _ z2: Int, _ deg: Float) -> Float {
        let d = deg * .pi / 180
        return d + .pi - (0.5 - Float(z1) * (d - a) / (2 * .pi)) * 2 * .pi / Float(z2)
    }
    static let thirdPinionTurn = mesh(centreTeeth, 0, thirdPinion, 118)
    static let fourthPinionTurn = mesh(thirdTeeth, 0, fourthPinion, 88)
    static let escapePinionTurn = mesh(fourthTeeth, 0, escapePinion, 187)
    static let barrelTurn = mesh(centrePinion, 0, barrelTeeth, 40)
    static let minuteWheelTurn = mesh(cannonTeeth, 0, minuteTeeth, -70)
    static let minutePinionTurn = mesh(hourTeeth, 0, minutePinion, -70)
    /// the escape wheel stands so that at every rest one tooth leans on a pallet: they sit 30 degrees either side of the lever
    static let escapeTurn: Float = { let d = balance - escape; return atan2f(d.y, d.x) + (27 - 0.36 * 24) * .pi / 180 }()
    static let O = V2()
    static let third = next(O, 118, centreTeeth, thirdPinion, mCentre)
    static let fourth = next(third, 88, thirdTeeth, fourthPinion, mThird)
    static let escape = next(fourth, 187, fourthTeeth, escapePinion, mFourth)
    static let barrel = next(O, 40, barrelTeeth, centrePinion, mBarrel)
    static let minuteWheel = next(O, -70, cannonTeeth, minuteTeeth, mCannon)
    static let balance = V2(-5.0, 2.0)
    static let moon = V2(4.5, -1.9)
    static let crown = barrel + V2(cosf(0.72), sinf(0.72)) * 4.0
    static let lever = escape + simd_normalize(balance - escape) * 1.42

    static let balanceR: Float = 2.5
    static let ringIn: Float = 9.0, ringOut: Float = 10.4

    // ---- heights
    static let bridgeZ: Float = 1.9, cockZ: Float = 1.95, ringZ: Float = 3.6, hourZ: Float = 3.75, minuteZ: Float = 4.15

    static func pivot(_ p: ClockPart) -> V2 {
        switch p {
        case .fixed, .centre, .hourWheel, .hourHand, .minuteHand: O
        case .third: third
        case .fourth, .secondHand: fourth
        case .escape: escape
        case .balance, .spring: balance
        case .lever: lever
        case .barrel: barrel
        case .minuteWheel: minuteWheel
        case .moon: moon
        case .hammerA: V2(cosf(2.28), sinf(2.28)) * 9.0
        case .hammerB: V2(cosf(2.53), sinf(2.53)) * 9.0
        }
    }

    // ------------------------------------------------------------------ outlines
    /// A gear's outline: straight flanks up to the pitch circle, then a pointed arch, as clock teeth are cut.
    static func gear(_ n: Int, _ m: Float, long: Float = 1) -> ClockLoop {
        let rp = Float(n) * m * 0.5, h = Float.pi / Float(n)
        let side: [(Float, Float)] = [(-1.25, 0.60), (-0.55, 0.55), (0, 0.47), (0.42 * long, 0.37), (0.78 * long, 0.22), (0.96 * long, 0.07)]
        var pts: [V2] = []
        for k in 0..<n {
            let a = Float(k) * 2 * h
            for (dr, w) in side { let t = a - w * h; pts.append(V2(cosf(t), sinf(t)) * (rp + dr * m)) }
            for (dr, w) in side.reversed() { let t = a + w * h; pts.append(V2(cosf(t), sinf(t)) * (rp + dr * m)) }
        }
        return ClockLoop(pts, sharp: 0.6)
    }
    /// The escape wheel: slim hooked teeth leaning into the turn, each with a small flat face. It turns counter-clockwise.
    static func escapeOutline(_ r: Float) -> ClockLoop {
        let n = escapeTeeth, h = 2 * Float.pi / Float(n)
        // (radius, angle back from the tooth as a share of the space between teeth)
        let shape: [(Float, Float)] = [(0.76, 0.10), (0.80, -0.02), (0.90, -0.14), (0.985, -0.22), (1.0, -0.36), (0.93, -0.335), (0.84, -0.27), (0.775, -0.22), (0.755, -0.40), (0.755, -0.65)]
        var pts: [V2] = []
        for k in 0..<n { for (rr, a) in shape.reversed() { let t = Float(k) * h - a * h; pts.append(V2(cosf(t), sinf(t)) * (rr * r)) } }
        let l = ClockLoop(pts, sharp: 0.7)
        return l.area > 0 ? l : ClockLoop(pts.reversed(), sharp: 0.7)
    }
    /// The openings between a wheel's spokes, from hub to rim.
    static func spokes(_ n: Int, _ hub: Float, _ rim: Float, _ w: Float, corner: Float = 0.16, sweep: Float = 0) -> [ClockLoop] {
        let half = Float.pi / Float(n)
        let f: ClockField = { p in
            let r = simd_length(p)
            // the spokes narrow a little towards the rim, and may lean
            let a = atan2f(p.y, p.x) - sweep * (r - hub) / (rim - hub), q = V2(cosf(a), sinf(a)) * r
            let k = w * (1.15 - 0.3 * (r - hub) / (rim - hub))
            let s = V2(cosf(half), sinf(half))
            let up = q.y * s.x - q.x * s.y + k, dn = -q.y * s.x - q.x * s.y + k
            var d = -ClockShape.join(-up, -dn, corner)
            d = -ClockShape.join(-d, rim - r, corner)
            return -ClockShape.join(-d, r - hub, corner)
        }
        guard let one = clockContours(f, from: V2(-0.2, -rim) - 0.2, to: V2(rim, rim) + 0.2, cell: max(0.05, rim / 26)).first else { return [] }
        return (0..<n).map { one.placed(Float($0) * 2 * half).opening }
    }
    // ------------------------------------------------------------------ small parts, used many times
    /// A screw: a polished head with a slot, in a countersunk hole.
    static func screw(_ m: ClockMesh, _ c: V2, _ z: Float, _ r: Float, _ ang: Float, mat: ClockMat = .blued) {
        let keep = m.grain
        m.grain = c
        let w = r * 0.13, a0 = asinf(w / r), n = 26
        for s in 0..<2 {
            var pts: [V2] = []
            for i in 0...n { let t = a0 + (Float.pi - 2 * a0) * Float(i) / Float(n); pts.append(V2(cosf(t), sinf(t)) * r) }
            m.extrude([ClockLoop(pts, sharp: 0.6).placed(ang + Float(s) * .pi, c)], z - 0.16, z, bevel: r * 0.13, drop: r * 0.10, top: mat, edge: mat, side: mat)
        }
        m.turn([V2(r * 0.98, z - 0.10), V2(0, z - 0.10)], at: c, seg: 24, [.dark])
        m.grain = keep
    }
    /// A ruby bearing in a gold setting, the end of the axle in its middle.
    static func jewel(_ m: ClockMesh, _ c: V2, _ z: Float, _ r: Float, gold: Float = 0.42, axle: Bool = true, seg: Int = 56) {
        let keep = m.grain
        m.grain = c
        let R = r * (1 + gold)
        if gold > 0 {
            m.turn([V2(R, z - 0.3), V2(R, z - 0.02), V2(R - 0.05 * r - 0.02, z + 0.02), V2(r * 1.1, z + 0.02), V2(r * 1.02, z - 0.03), V2(r * 1.0, z - 0.12)], at: c, seg: seg, [.gold, .gold, .goldSatin, .gold, .gold])
        }
        m.turn([V2(r, z - 0.14), V2(r * 0.99, z - 0.035), V2(r * 0.93, z + 0.03), V2(r * 0.80, z + 0.055), V2(r * 0.62, z + 0.045), V2(r * 0.44, z + 0.0), V2(r * 0.30, z - 0.06), V2(r * 0.21, z - 0.11), V2(r * 0.18, z - 0.2)],
               at: c, seg: seg, [.ruby], sharp: 1)
        if axle { m.turn([V2(r * 0.165, z - 0.3), V2(r * 0.165, z - 0.05), V2(r * 0.12, z - 0.015), V2(0, z - 0.005)], at: c, seg: 20, [.steelPolish], sharp: 1) }
        m.grain = keep
    }

    // ------------------------------------------------------------------ bridges
    private static let S = ClockShape.self
    /// the large bridge that carries the train, the barrel and the hands
    static let mainBridge: ClockField = { p in
        let r = simd_length(p)
        var d = r - 8.5
        // open towards the balance (further down, because we look at it from there) and the escapement
        var gap = S.disc(p, balance - V2(0, 1.15), 3.1)
        gap = S.join(gap, S.disc(p, escape, 1.75), 0.8)
        gap = S.join(gap, S.box(p, V2(-9.5, 2.4), V2(3.2, 3.2), 0, round: 0.6), 1.2)
        d = S.cut(S.cut(d, gap, 0.35), S.disc(p, V2(-4.75, 8.35), 1.55), 0.4)
        // a finger over the escape wheel, to its jewel; it comes from behind, so the wheel stays in sight
        d = S.join(d, S.bar(p, V2(-2.75, 7.1), escape, 0.62, 0.50), 0.5)
        // the third wheel's window, with a finger to its jewel
        var w = S.disc(p, third, 1.75)
        w = S.cut(w, S.bar(p, third + V2(0.4, 0.2), third + V2(2.6, 1.0), 0.62, 0.5), 0.3)
        d = S.cut(d, w, 0.2)
        // the centre wheel's window: the front of it, below the hands
        let c = S.arc(p, O, 2.45, -2.95, -0.25, 1.12)
        d = S.cut(d, c, 0.3)
        // the moon's window
        d = S.cut(d, S.disc(p, moon, 2.35), 0.1)
        return d
    }
    /// the bridge over the balance: the mascot's seat
    static let cock: ClockField = { p in
        var d = S.box(p, V2(-7.5, 1.65), V2(3.0, 0.98), 0.22, round: 0.9)
        d = S.join(d, S.box(p, V2(-9.45, 1.7), V2(0.75, 1.7), 0.15, round: 0.5), 1.0)
        d = S.join(d, S.disc(p, balance, 0.95), 0.6)
        return d
    }

    // ------------------------------------------------------------------ the lot
    static func build() -> ClockMesh {
        let m = ClockMesh()
        // from the top down: what is drawn first spares the graphics chip what it hides
        hands(m); dial(m); winding(m); moonPhase(m); bridges(m); train(m); balanceWheel(m); chime(m); plate(m)
        m.watch = m.idx.count
        desk(m)
        return m
    }

    private static func bridges(_ m: ClockMesh) {
        m.part = ClockPart.fixed.rawValue
        // (the openings may leave a scrap of metal that nothing holds: only the bridge itself is kept, and the holes in it)
        let cut = clockContours(mainBridge, from: V2(repeating: -9), to: V2(repeating: 9))
        let whole = cut.map(\.area).max() ?? 0
        var top = cut.filter { $0.area < 0 || $0.area == whole }
        for (c, r) in screws + jewels { top.append(.circle(c, r, hole: true)) }
        m.extrude(top, 1.3, bridgeZ, bevel: 0.13, top: .stripes, edge: .steelPolish, side: .satin)
        var ck = clockContours(cock, from: V2(-12.2, -1), to: V2(-2, 5.5))
        ck.append(.circle(balance, 0.52, hole: true))
        for (c, r) in cockScrews { ck.append(.circle(c, r, hole: true)) }
        m.extrude(ck, 1.25, cockZ, bevel: 0.14, top: .stripes, edge: .steelPolish, side: .satin)
        for (i, (c, r)) in (screws + cockScrews).enumerated() { screw(m, c, bridgeZ - 0.03, r - 0.05, Float(i) * 1.7) }
        jewel(m, balance, cockZ + 0.01, 0.34)
        for (c, r) in jewels { jewel(m, c, bridgeZ + 0.01, r * 0.66) }
    }

    private static func plate(_ m: ClockMesh) {
        m.part = ClockPart.fixed.rawValue
        // the case: a polished lip, a broad brushed slope, a groove, and a rounded polished shoulder
        var lip: [V2] = [V2(12.2, -1.2), V2(12.2, 2.0)]
        for k in 0...6 { let a = Float.pi * (1 - Float(k) / 6 * 0.62); lip.append(V2(12.50 + cosf(a) * 0.30, 2.02 + sinf(a) * 0.46)) }
        let edge = lip[lip.count - 1]
        m.turn(lip.reversed(), seg: 240, [ClockMat](repeating: .steelPolish, count: 6) + [.steelPolish, .satin], sharp: 0.9)
        m.turn([V2(14.02, 2.20), edge], seg: 240, [.caseTop])
        m.turn([V2(14.12, 2.02), V2(14.10, 2.07), V2(14.02, 2.20)], seg: 240, [.steelPolish])
        var shoulder: [V2] = [V2(15.5, -2.6), V2(15.5, 0.9)]
        for k in 0...10 { let a = Float(k) / 10 * .pi / 2; shoulder.append(V2(14.40 + cosf(a) * 1.10, 0.98 + sinf(a) * 1.04)) }
        shoulder.append(V2(14.12, 2.02))
        m.turn(shoulder, seg: 240, [.caseTop, .steelPolish], sharp: 0.9)
        // the main plate, with a well for the balance
        let plate: ClockField = { p in
            var d = simd_length(p) - 12.2
            var well = S.disc(p, balance, 3.0)
            well = S.join(well, S.disc(p, escape, 1.45), 0.8)
            d = S.cut(d, well, 0.2)
            return S.cut(d, S.disc(p, O, 3.5), 0.2)
        }
        m.extrude(clockContours(plate, from: V2(repeating: -12.6), to: V2(repeating: 12.6)), -1.2, 0, bevel: 0.12, top: .perlage, edge: .steelPolish, side: .satin)
        m.turn([V2(12.2, -1.2), V2(0, -1.2)], seg: 64, [.floor])
        m.turn([V2(90, deskZ), V2(14, deskZ)], seg: 48, [.bench])
    }

    // ------------------------------------------------------------------ the desk
    static let deskZ: Float = -2.6
    /// What the watchmaker left beside the watch: seen on the screens next to the main one, and on very wide ones.
    private static func desk(_ m: ClockMesh) {
        m.part = ClockPart.fixed.rawValue
        let z = deskZ
        func spare(_ c: V2, _ n: Int, _ mod: Float, _ thick: Float, _ arms: Int, _ a: Float, steel: Bool = false) {
            m.grain = c
            let r = Float(n) * mod * 0.5
            m.extrude(([gear(n, mod)] + spokes(arms, r * 0.18, r * 0.80, r * 0.05, corner: r * 0.06)).map { $0.placed(a, c) }, z + 0.12, z + 0.12 + thick, bevel: 0.05,
                      top: steel ? .snail : .brass, edge: steel ? .steelPolish : .brassEdge, side: steel ? .steelPolish : .brassPolish)
            m.turn([V2(r * 0.11, z), V2(r * 0.11, z + thick + 0.35), V2(r * 0.09, z + thick + 0.42), V2(r * 0.045, z + thick + 0.42), V2(r * 0.045, z + thick + 0.9), V2(0, z + thick + 0.95)],
                   at: c, seg: 40, [.steelPolish, .steelPolish, .blackPolish, .steelPolish, .steelPolish])
        }
        func loose(_ c: V2, _ r: Float, _ a: Float) {
            m.turn([V2(r, z), V2(r, z + r * 0.6)], at: c, seg: 32, [.blued])
            screw(m, c, z + r * 0.6 + 0.12, r, a)
        }
        func gem(_ c: V2, _ r: Float) { jewel(m, c, z + 0.32, r) }
        // on the right: two wheels, a brass dish with screws and jewels, the loupe
        spare(V2(25.5, 4.6), 72, 0.135, 0.34, 5, 0.3)
        spare(V2(32.6, -2.4), 45, 0.125, 0.40, 4, 0.8, steel: true)
        let dish = V2(21.5, -8.8)
        m.grain = dish
        m.turn([V2(4.9, z), V2(5.3, z + 1.0), V2(5.25, z + 1.12), V2(5.10, z + 1.12), V2(4.65, z + 0.20), V2(4.5, z + 0.14), V2(0, z + 0.14)], at: dish, seg: 120,
               [.brassPolish, .brassPolish, .brassPolish, .brassPolish, .brassPolish, .goldSatin], sharp: 0.9)
        for (x, y, r, a) in [(-1.9, 0.9, 0.62, 0.4), (0.3, 2.0, 0.50, 1.9), (1.9, -0.6, 0.62, 2.6)] as [(Float, Float, Float, Float)] { loose(dish + V2(x, y), r, a) }
        gem(dish + V2(-0.5, -1.5), 0.62); gem(dish + V2(2.2, 1.6), 0.45)
        let lens = V2(43, 3.5)
        m.grain = lens
        m.turn([V2(6.6, z), V2(6.6, z + 0.9), V2(6.2, z + 1.2), V2(5.7, z + 4.6), V2(5.9, z + 4.9), V2(5.9, z + 5.6), V2(5.7, z + 5.8), V2(5.1, z + 5.8), V2(4.9, z + 5.3)], at: lens, seg: 128,
               [.brassPolish, .brassPolish, .blackLacquer, .blackLacquer, .brassPolish, .brassPolish, .goldSatin, .blackLacquer], sharp: 0.7)
        m.turn((0...8).map { k in let a = Float(k) / 8; return V2(4.95 * (1 - a), z + 5.25 + 0.75 * (1 - (1 - a) * (1 - a))) }, at: lens, seg: 96, [.glass], sharp: 1)
        m.grain = V2()
        // on the left: a small steel screwdriver, a wheel, loose screws and a jewel (all of it beyond the edge of one wide screen)
        let at = m.v.count
        m.turn([V2(0, 0), V2(0.42, 0.02), V2(0.42, 9.0), V2(1.1, 9.6), V2(1.45, 10.2), V2(1.45, 11.2), V2(1.2, 11.5), V2(1.2, 12.0), V2(1.55, 12.4), V2(1.55, 24.0), V2(1.2, 24.6),
                V2(1.7, 25.2), V2(1.7, 26.4), V2(1.3, 26.9), V2(0, 26.9)], seg: 64,
               [.steelPolish, .steelPolish, .brassPolish, .brassPolish, .brassPolish, .brassPolish, .brassPolish, .brassPolish, .steelPolish, .brassPolish, .brassPolish], sharp: 0.7)
        m.move(since: at, translation(V3(-37.5, 3.6, z + 0.94)) * rotZ(0.24) * rotY(.pi / 2) * scaling(V3(repeating: 0.55)))
        spare(V2(-25.8, -0.9), 60, 0.125, 0.34, 4, 0.2)
        spare(V2(-34.9, -6.4), 80, 0.12, 0.34, 5, 0.5, steel: true)
        loose(V2(-19.2, -6.2), 0.62, 0.7); loose(V2(-21.3, -8.4), 0.50, 2.2); loose(V2(-36.5, 1.0), 0.62, 1.2)
        gem(V2(-24.4, -8.0), 0.62)
        m.grain = V2()
    }
    static let screws: [(V2, Float)] = [(V2(0.6, 7.3), 0.42), (V2(7.5, 0.9), 0.42), (V2(-3.4, -4.0), 0.42), (V2(1.4, -5.6), 0.42), (V2(-0.2, 2.0), 0.34)]
    static let cockScrews: [(V2, Float)] = [(V2(-9.55, 0.75), 0.36), (V2(-9.65, 2.65), 0.36)]
    static let jewels: [(V2, Float)] = [(third, 0.40), (escape, 0.32)]

    private static func wheel(_ m: ClockMesh, _ p: ClockPart, _ n: Int, _ mod: Float, _ z0: Float, _ z1: Float, spokes s: Int, hub: Float, w: Float, rim: Float? = nil,
                              pinion: (Int, Float, Float, Float)? = nil, turned: Float = 0, pinionTurned: Float = 0, top: Float) {
        m.part = p.rawValue
        let rp = Float(n) * mod * 0.5, inner = rim ?? (rp - mod * 1.25 - 0.26)
        m.extrude([gear(n, mod).placed(turned)] + spokes(s, hub, inner, w), z0, z1, bevel: 0.022, top: .brass, edge: .brassEdge, side: .brassPolish)
        if let (pn, pm, pz0, pz1) = pinion { m.extrude([gear(pn, pm).placed(pinionTurned)], pz0, pz1, bevel: 0.02, top: .steelPolish, edge: .steelPolish, side: .steelPolish) }
        m.turn([V2(hub * 0.62, z1), V2(hub * 0.62, z1 + 0.05), V2(hub * 0.55, z1 + 0.09), V2(0.12, z1 + 0.09), V2(0.12, top)], seg: 32, [.brassPolish, .brassPolish, .brass, .steelPolish])
    }

    private static func train(_ m: ClockMesh) {
        wheel(m, .centre, centreTeeth, mCentre, 0.35, 0.52, spokes: 5, hub: 0.62, w: 0.17, pinion: (centrePinion, mBarrel, -0.4, 0.3), top: 3.4)
        wheel(m, .third, thirdTeeth, mThird, 0.86, 1.0, spokes: 5, hub: 0.46, w: 0.13, pinion: (thirdPinion, mCentre, 0.1, 0.8), pinionTurned: thirdPinionTurn, top: 1.8)
        wheel(m, .fourth, fourthTeeth, mFourth, 0.36, 0.5, spokes: 4, hub: 0.42, w: 0.12, pinion: (fourthPinion, mThird, 0.6, 1.25), pinionTurned: fourthPinionTurn, top: 2.3)
        wheel(m, .barrel, barrelTeeth, mBarrel, -0.35, -0.12, spokes: 5, hub: 3.3, w: 0.1, rim: 3.4, turned: barrelTurn, top: 1.7)
        m.turn([V2(3.3, -0.12), V2(3.3, 0.9), V2(3.2, 1.0), V2(0, 1.0)], seg: 96, [.brassPolish, .brassPolish, .brass])
        m.part = ClockPart.escape.rawValue
        m.extrude([escapeOutline(1.18).placed(escapeTurn)] + spokes(4, 0.3, 0.78, 0.07, corner: 0.08), -0.55, -0.42, bevel: 0.02, top: .satin, edge: .steelPolish, side: .steelPolish)
        m.extrude([gear(escapePinion, mFourth).placed(escapePinionTurn)], -0.4, 0.6, bevel: 0.02, top: .steelPolish, edge: .steelPolish, side: .steelPolish)
        m.turn([V2(0.12, 0.5), V2(0.12, 1.45), V2(0, 1.47)], seg: 20, [.steelPolish])
        // the lever, its two ruby pallets on the escape wheel, its fork at the balance
        m.part = ClockPart.lever.rawValue
        let arm = simd_distance(balance, lever)
        let f: ClockField = { p in
            var d = S.bar(p, V2(0, 0), V2(0, arm - 0.55), 0.2, 0.12)
            d = S.join(d, S.bar(p, V2(-0.75, -0.35), V2(0, 0.02), 0.13, 0.2), 0.2)
            d = S.join(d, S.bar(p, V2(0.75, -0.35), V2(0, 0.02), 0.13, 0.2), 0.2)
            d = S.join(d, S.bar(p, V2(-0.17, arm - 0.22), V2(0, arm - 0.5), 0.07, 0.12), 0.1)
            return S.join(d, S.bar(p, V2(0.17, arm - 0.22), V2(0, arm - 0.5), 0.07, 0.12), 0.1)
        }
        m.extrude(clockContours(f, from: V2(-1.2, -1), to: V2(1.2, arm + 0.3), cell: 0.06), -0.52, -0.38, bevel: 0.035, top: .satin, edge: .steelPolish, side: .steelPolish)
        for s in [Float(-1), 1] {
            let stone = ClockLoop([V2(-0.055, -0.17), V2(0.055, -0.17), V2(0.055, 0.2), V2(-0.055, 0.2)]).placed(s * -0.52, V2(s * 0.63, -0.32))
            m.extrude([stone], -0.58, -0.35, bevel: 0.015, top: .ruby, edge: .ruby, side: .ruby)
        }
    }

    private static func balanceWheel(_ m: ClockMesh) {
        m.part = ClockPart.balance.rawValue
        let R = balanceR
        let f: ClockField = { p in
            let r = simd_length(p)
            var d = max(r - R, R - 0.34 - r)
            for k in 0..<3 { let a = Float(k) * 2 * .pi / 3; d = S.join(d, S.bar(p, V2(), V2(cosf(a), sinf(a)) * (R - 0.1), 0.17, 0.11), 0.12) }
            return S.join(d, r - 0.36, 0.2)
        }
        m.extrude(clockContours(f, from: V2(repeating: -R - 0.3), to: V2(repeating: R + 0.3), cell: 0.1), -0.22, 0.02, bevel: 0.05, top: .goldSatin, edge: .gold, side: .gold)
        for a in [0.35, 0.62, 0.89, 1.5, 2.45, 2.72, 2.99, 3.6, 4.55, 4.82, 5.09, 5.7] as [Float] {
            let at = m.v.count
            m.turn([V2(0.085, 0), V2(0.085, 0.05), V2(0.14, 0.05), V2(0.14, 0.17), V2(0.11, 0.2), V2(0, 0.2)], seg: 18, [.gold])
            m.move(since: at, translation(V3(cosf(a) * R, sinf(a) * R, -0.10)) * rotZ(a) * rotY(.pi / 2))
        }
        m.turn([V2(0.30, 0.02), V2(0.30, 0.12), V2(0.10, 0.14), V2(0.10, 1.5)], seg: 28, [.steelPolish])
        // the hairspring: laid out as (how far along, which side, height) and wound up in clock_vs
        m.part = ClockPart.spring.rawValue
        let n = 720, h: Float = 0.11
        let base = UInt32(m.v.count)
        for i in 0...n {
            let s = Float(i) / Float(n)
            for (side, z, nx, nz) in [(1, -h, 1, 0), (1, h, 1, 0), (1, h, 0, 1), (-1, h, 0, 1), (-1, h, -1, 0), (-1, -h, -1, 0)] as [(Float, Float, Float, Float)] {
                m.v.append(ClockVert(pos: V4(s, side, 0.62 + z, Float(ClockPart.spring.rawValue)), nrm: V4(nx, 0, nz, Float(ClockMat.spring.rawValue)), uv: V4(s, 0, -1, 0)))
            }
        }
        for i in 0..<UInt32(n) { for q in [0, 2, 4] as [UInt32] {
            let a = base + i * 6 + q, b = a + 6
            m.idx += [a, b, b + 1, a, b + 1, a + 1]
        } }
    }

    private static func dial(_ m: ClockMesh) {
        m.part = ClockPart.fixed.rawValue
        m.extrude([.circle(O, ringOut, seg: 256), .circle(O, ringIn, seg: 256, hole: true)], ringZ - 0.3, ringZ, bevel: 0.09, top: .ring, edge: .steelPolish, side: .satin)
        // the minute track, a drop of luminous paint every five minutes
        for k in 0..<60 {
            let a = -Float(k) * .pi / 30, at = V2(-sinf(a), cosf(a)) * 9.25
            if k % 5 == 0 { m.turn([V2(0.085, ringZ), V2(0.078, ringZ + 0.03), V2(0.05, ringZ + 0.05), V2(0, ringZ + 0.056)], at: at, seg: 20, [.lume], sharp: 1); continue }
            let l = ClockLoop([V2(-0.026, -0.09), V2(0.026, -0.09), V2(0.026, 0.09), V2(-0.026, 0.09)]).placed(a, at)
            m.extrude([l], ringZ, ringZ + 0.015, bevel: 0.004, top: .print, edge: .print, side: .print)
        }
        // the hours: applied batons with polished sides, two at the top, broader ones at 3, 6 and 9
        for k in 1...12 {
            let a = -Float(k) * .pi / 6, w: Float = k == 12 ? 0.135 : k % 3 == 0 ? 0.19 : 0.145
            for x in k == 12 ? [Float(-0.19), 0.19] : [0] {
                let l = ClockLoop([V2(x - w * 0.82, -0.40), V2(x + w * 0.82, -0.40), V2(x + w, 0.40), V2(x - w, 0.40)])
                m.extrude([l.placed(a, V2(-sinf(a), cosf(a)) * 9.88)], ringZ, ringZ + 0.13, bevel: 0.058, drop: 0.075, top: .lume, edge: .steelPolish, side: .steelPolish)
            }
        }
        // its feet stand between the two gongs
        for a in [0.35, 2.80, 3.95, 5.5] as [Float] { m.turn([V2(0.14, 0), V2(0.14, ringZ - 0.2)], at: V2(cosf(a), sinf(a)) * 9.7, seg: 24, [.steelPolish]) }
    }

    private static func hands(_ m: ClockMesh) {
        func leaf(_ y1: Float, _ w0: Float, _ w1: Float, _ at: Float) -> (Float) -> Float {
            { y in let t = y / y1; return t < at ? w0 + (w1 - w0) * smooth(0, 1, t / at) : w1 * powf(max(0, (1 - t) / (1 - at)), 0.9) }
        }
        m.part = ClockPart.hourHand.rawValue
        m.hand(0.3, 5.45, hourZ - 0.13, hourZ, frame: 0.17, metal: .blued, fill: .lume, wide: leaf(5.45, 0.13, 0.50, 0.55))
        m.turn([V2(0.62, hourZ - 0.13), V2(0.62, hourZ - 0.03), V2(0.55, hourZ + 0.03), V2(0.2, hourZ + 0.03)], seg: 48, [.blued, .blued, .bluedSatin])
        m.part = ClockPart.minuteHand.rawValue
        m.hand(0.3, 8.95, minuteZ - 0.13, minuteZ, frame: 0.14, metal: .blued, fill: .lume, wide: leaf(8.95, 0.10, 0.37, 0.62))
        let tail = m.v.count
        m.hand(0.2, 2.1, minuteZ - 0.13, minuteZ, frame: 0.2, metal: .blued, fill: nil, wide: { y in y < 1.62 ? 0.10 + 0.09 * smooth(0.4, 1.5, y) : 0.19 * sqrtf(max(0, 1 - powf((y - 1.62) / 0.48, 2))) })
        for i in tail..<m.v.count { m.v[i].pos.x *= -1; m.v[i].pos.y *= -1; m.v[i].nrm.x *= -1; m.v[i].nrm.y *= -1 }
        m.turn([V2(0.46, minuteZ - 0.13), V2(0.46, minuteZ), V2(0.40, minuteZ + 0.05), V2(0.26, minuteZ + 0.05), V2(0.26, minuteZ + 0.16), V2(0.2, minuteZ + 0.22), V2(0, minuteZ + 0.24)], seg: 48, [.blued, .blued, .bluedSatin, .steelPolish, .steelPolish, .blackPolish])
        m.part = ClockPart.secondHand.rawValue
        m.hand(-0.5, 1.2, 2.31, 2.39, frame: 0.1, metal: .blued, fill: nil, wide: { y in y < 0.9 ? 0.06 - 0.018 * max(0, y) : 0.044 * (1.2 - y) / 0.3 })
        m.turn([V2(0.13, 2.3), V2(0.13, 2.42), V2(0.09, 2.45), V2(0, 2.45)], seg: 24, [.blued])
        // its small dial
        m.part = ClockPart.fixed.rawValue
        m.grain = fourth
        m.extrude([.circle(fourth, 1.42), .circle(fourth, 1.12, hole: true)], 1.8, 1.98, bevel: 0.03, top: .ring, edge: .steelPolish, side: .steelPolish)
        m.grain = V2()
        for k in 0..<60 {
            let five = k % 5 == 0, a = -Float(k) * .pi / 30, h = five ? V2(0.02, 0.075) : V2(0.011, 0.05)
            let l = ClockLoop([V2(-h.x, -h.y), V2(h.x, -h.y), V2(h.x, h.y), V2(-h.x, h.y)]).placed(a, fourth + V2(-sinf(a), cosf(a)) * 1.27)
            m.extrude([l], 1.98, 1.988, bevel: 0.002, top: .print, edge: .print, side: .print)
        }
        // the small wheels under the hands that slow the minute hand's turn to the hour hand's
        m.part = ClockPart.minuteWheel.rawValue
        m.extrude([gear(minuteTeeth, mCannon).placed(minuteWheelTurn)] + spokes(4, 0.25, 0.66, 0.07, corner: 0.08), 2.15, 2.27, bevel: 0.015, top: .brass, edge: .brassEdge, side: .brassPolish)
        m.extrude([gear(minutePinion, mHour).placed(minutePinionTurn)], 2.27, 2.6, bevel: 0.015, top: .steelPolish, edge: .steelPolish, side: .steelPolish)
        m.turn([V2(0.1, 2.0), V2(0.1, 2.7), V2(0, 2.72)], seg: 16, [.steelPolish])
        m.part = ClockPart.hourWheel.rawValue
        m.extrude([gear(hourTeeth, mHour)] + spokes(5, 0.42, 0.72, 0.07, corner: 0.08), 2.42, 2.55, bevel: 0.015, top: .brass, edge: .brassEdge, side: .brassPolish)
        m.turn([V2(0.36, 2.5), V2(0.36, 3.65)], seg: 32, [.brassPolish])
        m.part = ClockPart.minuteHand.rawValue
        m.extrude([gear(cannonTeeth, mCannon)], 2.05, 2.4, bevel: 0.015, top: .steelPolish, edge: .steelPolish, side: .steelPolish)
    }

    private static func moonPhase(_ m: ClockMesh) {
        m.part = ClockPart.moon.rawValue
        m.turn([V2(2.28, 1.35), V2(2.28, 1.5), V2(2.24, 1.53), V2(0, 1.53)], seg: 120, [.gold, .gold, .enamel])
        for s in [Float(1), -1] { m.grain = V2(0, 1.28 * s); m.ball(V3(0, 1.28 * s, 1.5), 0.62, .moon, n: 48, squash: V3(1, 1, 0.42), tag: s) }
        // gold stars on the enamel, none too near another or a moon
        var rng = Rng(11), stars: [V3] = []
        for k in 0..<900 where stars.count < 74 {
            let a = rng.range(0, 2 * .pi), r = sqrtf(rng.range(0.02, 1)) * 2.12, q = V2(cosf(a), sinf(a)) * r
            let size: Float = k < 60 ? rng.range(0.085, 0.12) : k < 300 ? rng.range(0.045, 0.07) : rng.range(0.022, 0.034)
            if min(simd_distance(q, V2(0, 1.28)), simd_distance(q, V2(0, -1.28))) < 0.66 + size || r + size > 2.16 { continue }
            if stars.contains(where: { simd_distance(V2($0.x, $0.y), q) < 1.7 * ($0.z + size) + 0.07 }) { continue }
            stars.append(V3(q, size)); m.grain = q; m.star(q, 1.532, size, rng.range(0, 6), .star)
        }
        m.grain = V2()
        // the plate that hides half of it, with its two round cheeks
        m.part = ClockPart.fixed.rawValue
        m.grain = moon + V2(0, 1.5)         // (brushed from a point in the opening, so that no ray of it ends on the plate)
        let f: ClockField = { q in
            let p = q - moon, r = simd_length(p)
            // the opening first, its rim running out into the cheeks, then the round outside
            let cheeks = S.join(S.join(p.y + 0.12, S.disc(p, V2(-1.28, 0.0), 0.70), 0.12), S.disc(p, V2(1.28, 0.0), 0.70), 0.12)
            return max(S.join(cheeks, 2.18 - r, 0.35), r - 2.46)
        }
        m.extrude(clockContours(f, from: moon - 2.8, to: moon + 2.8, cell: 0.05), 1.62, 1.96, bevel: 0.09, top: .silver, edge: .gold, side: .gold)
        m.grain = V2()
    }

    private static func winding(_ m: ClockMesh) {
        m.part = ClockPart.fixed.rawValue
        for (c, r, n) in [(barrel, Float(2.35), 58), (crown, Float(1.58), 39)] {
            m.grain = c
            m.extrude([gear(n, r * 2 / Float(n)).placed(0.02, c), .circle(c, r * 0.24, hole: true)], bridgeZ + 0.03, bridgeZ + 0.3, bevel: 0.05, top: .snail, edge: .steelPolish, side: .steelPolish)
            m.turn([V2(r * 0.25, 1.8), V2(r * 0.25, bridgeZ + 0.32), V2(r * 0.22, bridgeZ + 0.36), V2(r * 0.17, bridgeZ + 0.36), V2(r * 0.16, bridgeZ + 0.20), V2(0, bridgeZ + 0.20)], at: c, seg: 56,
                   [.steelPolish, .steelPolish, .blackPolish, .steelPolish, .snail])
            screw(m, c, bridgeZ + 0.40, r * 0.145, 0.6)
            // a polished groove round the middle parts the finish into two fields
            m.turn([V2(r * 0.66, bridgeZ + 0.303), V2(r * 0.64, bridgeZ + 0.325), V2(r * 0.60, bridgeZ + 0.325), V2(r * 0.58, bridgeZ + 0.303)], at: c, seg: 96, [.steelPolish])
        }
        m.grain = V2()
    }

    /// The chime: two curved gongs held by one block, and the hammers that strike them.
    static let gongs: [Float] = [9.45, 9.95]
    private static func chime(_ m: ClockMesh) {
        m.part = ClockPart.fixed.rawValue
        for (k, r) in gongs.enumerated() {
            let a0: Float = 0.80, a1: Float = 5.2 - Float(k) * 0.3, n = 220
            let path = (0...n).map { i -> V3 in let a = a0 + (a1 - a0) * Float(i) / Float(n); return V3(cosf(a) * r, sinf(a) * r, gongZ) }
            m.wire(path, 0.095, seg: 14, .gong, tag: Float(k + 1))
            m.ball(path[n], 0.095, .gong, tag: Float(k + 1))
        }
        let a: Float = 0.80, c = V2(cosf(a), sinf(a)) * 9.7
        m.extrude([ClockLoop([V2(-0.62, -0.32), V2(0.62, -0.32), V2(0.62, 0.32), V2(-0.62, 0.32)]).placed(a, c)], 0, gongZ + 0.24, bevel: 0.07, top: .satin, edge: .steelPolish, side: .steelPolish)
        for s in [Float(-0.36), 0.36] { screw(m, c + V2(cosf(a), sinf(a)) * s, gongZ + 0.27, 0.17, a + s) }
        // each hammer turns about its foot; at rest its head stands a little off its gong
        for (k, p) in [ClockPart.hammerA, .hammerB].enumerated() {
            m.part = p.rawValue
            let out = pivot(p), dir = atan2f(out.y, out.x), reach = gongs[k] - simd_length(out) - 0.095
            let f: ClockField = { q in
                var d = S.bar(q, V2(0, 0), V2(0, -1.1), 0.27, 0.15)
                d = S.join(d, S.box(q, V2(reach * 0.5 - 0.22, -1.38), V2(reach * 0.5 + 0.12, 0.27), 0, round: 0.07), 0.16)
                return d
            }
            var l = clockContours(f, from: V2(-1.2, -2.2), to: V2(1.8, 0.7), cell: 0.05)
            l = l.map { $0.placed(dir) }
            m.extrude(l, gongZ - 0.16, gongZ + 0.18, bevel: 0.045, top: .satin, edge: .steelPolish, side: .steelPolish)
            screw(m, V2(), gongZ + 0.24, 0.16, 1.1 + Float(k))
        }
        m.part = ClockPart.fixed.rawValue
    }
    static let gongZ: Float = 0.55

    // ------------------------------------------------------------------ a visitor
    /// A ladybird, looking along +y, two units long, standing on z = 0. Its parts: 0 the body, 1 and 2 the wing cases (left and
    /// right), 3 and 4 the wings folded under them, 5 and 6 the two sets of three legs that step in turn.
    static func ladybird() -> ClockMesh {
        let m = ClockMesh()
        m.ball(V3(0, -0.05, 0.36), 0.78, .bugBlack, n: 14, squash: V3(0.92, 1.12, 0.40))
        m.ball(V3(0, 0.74, 0.40), 0.44, .bugBlack, n: 14, squash: V3(1.15, 0.62, 0.62))
        m.ball(V3(0, 0.98, 0.34), 0.24, .bugBlack, n: 12, squash: V3(1.1, 0.8, 0.75))
        for s in [Float(-1), 1] {
            m.ball(V3(s * 0.36, 0.80, 0.50), 0.13, .print, n: 8, squash: V3(0.9, 1, 0.8))
            m.wire([V3(s * 0.12, 1.12, 0.40), V3(s * 0.24, 1.28, 0.48), V3(s * 0.36, 1.36, 0.42)], 0.028, seg: 6, .bugBlack)
        }
        for s in [Float(-1), 1] {
            m.part = s < 0 ? 1 : 2
            // half a dome each, from the seam down to the rim
            let base = UInt32(m.v.count), n = 14, k = 20
            let half = V3(0.84, 1.06, 0.74), mid = V3(0, -0.20, 0.22)
            for j in 0...n { for i in 0...k {
                let th = Float(j) / Float(n) * .pi * 0.5, ph = -.pi / 2 + .pi * Float(i) / Float(k)
                let d = V3(s * sinf(th) * cosf(ph), sinf(th) * sinf(ph), cosf(th)), q = mid + d * half, u = simd_normalize(d / half)
                m.v.append(ClockVert(pos: V4(q, Float(m.part)), nrm: V4(u, Float(ClockMat.bugRed.rawValue)), uv: V4(q.x, q.y, 0.5, 0)))
            } }
            for j in 0..<UInt32(n) { for i in 0..<UInt32(k) {
                let a = base + j * UInt32(k + 1) + i, b = a + UInt32(k + 1)
                m.idx += s > 0 ? [a, b, b + 1, a, b + 1, a + 1] : [a, b + 1, b, a, a + 1, b + 1]
            } }
            m.part = s < 0 ? 3 : 4
            let w = UInt32(m.v.count)
            for i in 0...12 {
                let t = Float(i) / 12, y = 0.42 - 1.75 * t, x = 0.05 + 0.52 * sinf(.pi * powf(t, 0.7))
                for e in [Float(0.03), x] { m.v.append(ClockVert(pos: V4(s * e, y, 0.5, Float(m.part)), nrm: V4(0, 0, 1, Float(ClockMat.bugWing.rawValue)), uv: V4(e, y, 0.5, 0))) }
            }
            for i in 0..<UInt32(12) { let a = w + i * 2; m.idx += [a, a + 1, a + 3, a, a + 3, a + 2, a, a + 3, a + 1, a, a + 2, a + 3] }
        }
        for (k, y) in [Float(0.45), -0.05, -0.55].enumerated() { for s in [Float(-1), 1] {
            m.part = (k % 2 == 0) == (s > 0) ? 5 : 6
            let lean: Float = [0.35, 0.05, -0.35][k]
            m.wire([V3(s * 0.45, y, 0.26), V3(s * 0.86, y + lean * 0.5, 0.34), V3(s * 1.06, y + lean, 0.03)], 0.045, seg: 6, .bugBlack)
        } }
        return m
    }
}

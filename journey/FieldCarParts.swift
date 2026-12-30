// Clawper — the old car, put together: the body's panels with their gaps and openings, nose, lip, arches, tail, wheels, glass and wing.
// The left half is built and mirrored; what stands on one side only comes last.
import Foundation
import simd

struct FieldCarParts {
    private typealias S = FieldCarShape
    private typealias L = FieldCarLine
    private(set) var mesh = FieldCarMesh()
    /// how coarse: 1 the car itself, 4 only its hull, to reckon how much sky each spot of it sees
    private let coarse: Float
    private var plain: Bool { coarse > 1.5 }

    init(coarse: Float) {
        self.coarse = coarse; mesh.rough = coarse > 1.5
        let from = mesh.mark
        shell(); glass(); nose(); doors(); stern()
        mesh.part = 1; flares()
        mesh.part = 3; wheels()
        mesh.part = 4; wing()
        mesh.part = 5; trim()
        half = mesh.v.count; mesh.mirror(from: from)
        mesh.part = 0; if !plain { cabin(); mesh.part = 5; wiper(); exhaust(); popUp(); torn() }
        aged()
    }
    // ------------------------------------------------------------------ what the years did to its shape
    /// The car's right pop-up lamp (no mirror image of it): the lid the skin's gap already cuts out becomes part 6, what rises under it part 7. Both turn about
    /// `hinge`, a line across the car; the shader does it (fcar_lid).
    static let lid: [V2] = [V2(-2.108, 0.704), V2(-1.918, 0.724), V2(-1.928, 0.458), V2(-2.118, 0.438)]
    static let hinge = V2(-1.930, FieldCarShape.top(-1.930, 0.585) - 0.006)
    private mutating func popUp() {
        let line = L.round(Self.lid, [0.044], step: 0.04, arc: 7)
        for k in half..<half + skinEnd where mesh.v[k].at.z < -0.40 && mesh.v[k].at.x < -1.88 {
            let p = mesh.v[k].at
            var inside = false, j = line.count - 1
            for i in line.indices { let a = line[i], b = line[j]; if (a.y > -p.z) != (b.y > -p.z), p.x < (b.x - a.x) * (-p.z - a.y) / (b.y - a.y) + a.x { inside.toggle() }; j = i }
            if inside { mesh.v[k].n.w = 6; mesh.v[k].at.y = max(p.y, S.top(p.x, -p.z) - 0.013) }      // (its rim is thin: the lamp shows under it)
        }
        // the bottom of the gap round it stays below
        var kept: [UInt32] = []; kept.reserveCapacity(mesh.i.count)
        for t in stride(from: 0, to: mesh.i.count, by: 3) { let n = (0..<3).reduce(0) { $0 + (mesh.v[Int(mesh.i[t + $1])].n.w == 6 ? 1 : 0) }; if n == 0 || n == 3 { kept += mesh.i[t..<t + 3] } }
        mesh.i = kept
        mesh.part = 7
        func top(_ x: Float, _ z: Float) -> Float { S.top(x, abs(z)) - 0.014 }
        let x0: Float = -2.068, x1: Float = -1.945, z0: Float = -0.672, z1: Float = -0.478, deep: Float = 0.108
        mesh.mat = .dark
        func box(_ z: Float) -> [V3] { [V3(x1, top(x1, z) - 0.05, z), V3(x1, top(x1, z), z), V3(x0, top(x0, z), z), V3(x0, top(x0, z) - deep, z), V3(x1, top(x1, z) - 0.05, z)] }
        for (z, s) in [(z0, Float(-1)), (z1, 1)] { let b = box(z), i = b.dropLast().map { mesh.vert($0, V3(0, 0, s)) }; mesh.tri(i[0], i[1], i[2]); mesh.tri(i[0], i[2], i[3]) }
        // its face: a chromed ring, the glass a little domed
        let c = V3(x0 - 0.001, top(x0, -0.575) - 0.053, -0.575), slope = simd_normalize(V3(-1, 0, 0))
        let face = [V3(x0, top(x0, z0), z0), V3(x0, top(x0, z1), z1), V3(x0, top(x0, z1) - deep, z1), V3(x0, top(x0, z0) - deep, z0)].map { mesh.vert($0, slope) }
        mesh.quad(face[0], face[1], face[2], face[3])
        func ring(_ r: Float, _ o: Float) -> [V3] { (0...28).map { let a = Float($0) / 28 * 2 * .pi; return c + V3(-o, sinf(a) * r, cosf(a) * r) } }
        mesh.mat = .steel; mesh.sheet([ring(0.0545, 0), ring(0.0545, 0.007), ring(0.0500, 0.009), ring(0.0480, 0.004)], out: { _ in V3(-1, 0, 0) })
        mesh.mat = .lamp; mesh.sheet([(0.0485, 0.004), (0.040, 0.009), (0.024, 0.0125), (0.0005, 0.0135)].map { ring($0.0, $0.1) }, out: { _ in V3(-1, 0, 0) })
        // the dark well below the lid
        mesh.part = 0; mesh.mat = .dark
        let w: [V2] = Self.lid.map { V2($0.x, -$0.y) }, all = w + [w[0]]
        mesh.sheet([Float(0.010), 0.16].map { d in all.map { q in V3(q.x, d > 0.1 ? min(S.top(q.x, -q.y) - 0.02, 0.555) : S.top(q.x, -q.y) - d, q.y) } }, out: { p in V3(-2.02 - p.x, 0.01, -0.58 - p.z) })
        let f = w.map { mesh.vert(V3($0.x, min(S.top($0.x, -$0.y) - 0.02, 0.555), $0.y), V3(0, 1, 0)) }; mesh.quad(f[0], f[1], f[2], f[3])
    }
    /// The wing's near end: its rear corner has let go, a strip of the skin hangs from it, ragged and curled (one side only).
    private mutating func torn() {
        let a = V3(2.075, 1.150, 0.776), b = V3(2.262, 1.168, 0.771), long: [Float] = [0.034, 0.062, 0.052, 0.088, 0.071, 0.108, 0.083, 0.096, 0.058], n = long.count - 1, m = 6
        func at(_ i: Int, _ j: Int, _ off: Float) -> V3 {
            let u = Float(i) / Float(n), v = Float(j) / Float(m), l = long[i]
            return a + (b - a) * u + V3(0.022 * v * (u - 0.3), -l * v + 0.012 * v * v, 0.006 * sinf(.pi * v) + 0.034 * v * v * (0.4 + u) - off)
        }
        mesh.part = 4
        mesh.mat = .paint; mesh.sheet((0...n).map { i in (0...m).map { at(i, $0, 0) } }, out: { _ in V3(0.1, 0.1, 1) })
        mesh.mat = .steel; mesh.sheet((0...n).map { i in (0...m).map { at(i, $0, 0.004) } }, out: { _ in V3(-0.1, -0.1, -1) })
        for k in mesh.v.indices where mesh.v[k].n.w == 4 && mesh.v[k].at.z > 0.50 {
            var p = mesh.v[k].at; func up(_ a: Float, _ b: Float, _ x: Float) -> Float { let t = max(0, min(1, (x - a) / (b - a))); return t * t * (3 - 2 * t) }
            let s = up(0.50, 0.775, p.z) * up(1.99, 2.26, p.x) * up(1.02, 1.12, p.y); p.y -= 0.032 * s + 0.006 * s * sinf(p.x * 60); p.z += 0.010 * s; mesh.v[k].at = p
        }
    }
    /// The nose's end a little further forward, and tyres without air: each stands on a flat of its own and bulges out above it.
    private mutating func aged() {
        for k in mesh.v.indices {
            var p = mesh.v[k].at
            if p.x < -1.92 { let t = min(1, (-1.92 - p.x) / 0.30), s = t * t * (3 - 2 * t); p.x -= 0.026 * s; mesh.v[k].at = p }
            guard Int(p.w) == FieldCarMat.tyre.rawValue else { continue }
            let left = p.z > 0, front = p.x < 0, soft: Float = front ? (left ? 1.0 : 0.6) : (left ? 0.7 : 1.0), hub = V2(front ? -1.30 : 1.30, front ? 0.315 : 0.317)
            let d = V2(p.x, p.y) - hub, r = simd_length(d); guard d.y < 0, r > 0.2 else { continue }
            let flat = 0.020 + 0.022 * soft, low = max(0, -d.y / 0.315), out = (r - 0.225) / 0.09          // out: 0 at the rim … 1 at the tread
            let h = p.y - flat * max(0, 1 - p.y / 0.088); p.x += d.x * 0.05 * max(0, 1 - p.y / 0.06); p.y = 0.5 * (h + sqrtf(h * h + 0.00012)) - 0.003
            let side = left ? Float(1) : -1, face = max(0, 1 - ((front ? 0.888 : 0.896) - abs(p.z)) / 0.07)
            p.z += side * 0.030 * soft * powf(low, 5) * max(0, out * (1.7 - out)) * 1.4 * face
            mesh.v[k].at = p
        }
    }
    /// Every second one of them for the light version, the ends always.
    private func few<T>(_ p: [T]) -> [T] { plain ? p.indices.filter { $0 % 2 == 0 || $0 == p.count - 1 }.map { p[$0] } : p }
    private func lines(_ parts: [(Float, Float)], from: Float) -> [Float] {        // up to each end in steps of so much
        var o = [from]
        for (end, step) in parts { o += FieldCarPatch.lines(o[o.count - 1], end, step * coarse).dropFirst() }
        return o
    }

    // ------------------------------------------------------------------ outlines, from the side (x, y) or from above (x, z)
    /// the side windows with their black frame
    static let windows = FieldCarLine.round([V2(-0.770, 0.785), V2(-0.41, 0.797), V2(0.285, 0.806), V2(0.497, 0.814), V2(0.768, 0.905), V2(0.768, 0.958), V2(0.482, 1.076), V2(0.331, 1.080), V2(-0.272, 1.064)],
                                            [0.012, 0.3, 0.3, 0.15, 0.035, 0.035, 0.05, 0.3, 0.03], step: 0.04)
    static let panes = [FieldCarLine.round([V2(-0.730, 0.798), V2(-0.448, 0.807), V2(-0.212, 1.048), V2(-0.274, 1.046)], [0.012], step: 0.04),
                        FieldCarLine.round([V2(-0.408, 0.808), V2(0.232, 0.816), V2(0.328, 1.064), V2(-0.168, 1.055)], [0.014], step: 0.04),
                        FieldCarLine.round([V2(0.300, 0.819), V2(0.492, 0.827), V2(0.750, 0.912), V2(0.750, 0.950), V2(0.478, 1.060), V2(0.394, 1.063)], [0.014, 0.15, 0.03, 0.03, 0.04, 0.014], step: 0.04)]
    /// the windscreen, `d` inside its rubber's outer edge
    static func screen(_ d: Float) -> [V2] {
        let foot: [V2] = stride(from: Float(-0.72), through: 0.72, by: 0.12).map { V2(-0.947 + 0.118 * $0 * $0 + d, $0) }
        let a = V2(-0.880 + d * 1.25, 0.752 - d * 1.05), b = V2(-0.322 - d, 0.519 - d * 1.05)
        var o = [V2(a.x, -a.y)] + foot.dropFirst().dropLast() + [a, b, V2(b.x, -b.y)]
        o[1].x = min(o[1].x, a.x - 0.004)
        var r = [Float](repeating: 0.2, count: o.count); r[0] = 0.055; r[o.count - 3] = 0.055; r[o.count - 2] = 0.035; r[o.count - 1] = 0.035
        return FieldCarLine.round(o, r, step: 0.05)
    }
    /// between where the flares begin on the body and the openings for the wheels: the body ends there
    private static func arch(_ f: [(o: V3, m: V2)], _ k: Float) -> [V2] { f.map { V2($0.o.x, $0.o.y) * (1 - k) + $0.m * k } }

    /// The same, open downwards.
    private static func down(_ f: [(o: V3, m: V2)]) -> [V2] { let a = arch(f, 0.90); return a + [V2(a[a.count - 1].x, 0.10), V2(a[0].x, 0.10)] }

    // ------------------------------------------------------------------ the body above the belt
    private mutating func shell() {
        mesh.mat = .paint
        let us = lines([(-0.99, 0.045), (-0.35, 0.045), (-0.24, 0.0085), (0.71, 0.055), (0.80, 0.0125), (1.60, 0.055), (1.90, 0.04), (S.tailX, 0.02)], from: S.noseX)
        let vs: [Float] = plain ? [0, 0.45, 0.9, 1, 1.1, 1.5, 1.9, 2, 2.1, 2.5, 2.53, 3]
            : [0, 0.11, 0.22, 0.33, 0.44, 0.55, 0.66, 0.78, 0.9, 0.93, 0.965, 1, 1.035, 1.07, 1.1, 1.22, 1.35, 1.5, 1.65, 1.78, 1.9, 1.93, 1.965, 2, 2.035, 2.07, 2.1, 2.18, 2.26, 2.34, 2.42, 2.444, 2.468, 2.486, 2.494, 2.5, 2.506, 2.514, 2.522, 2.525, 2.55, 2.60, 2.68, 2.76, 2.84, 2.92, 3]
        let out: (V3) -> V3 = { V3(0, 0.6, 0.8 * ($0.z > 0.3 ? 1 : 0)) + V3(0, 0.4, 0) }
        var p = FieldCarPatch(us, vs, out: out, S.skin)
        typealias Cut = FieldCarPatch.Cut
        // the bonnet's thin front edge, round the corner to the belt
        var edge: [V2] = [V2(-2.206, -0.2), V2(-2.206, 0), V2(-2.206, 0.150), V2(-2.217, 0.205)], q: Float = 0.26
        while true {
            let a = S.nose.point(q) - S.nose.out(q) * 0.021, z = S.shoulderZ(a.x) - 0.004
            if a.y > z { break }
            edge.append(a); q += 0.03
        }
        let last = edge[edge.count - 1].x, end = S.fromAbove(edge) + [V2(last + 0.010, 0.97), V2(last + 0.020, 0.75), V2(last + 0.032, 0.40), V2(last + 0.040, 0.02)]
        p.cuts.append(Cut(loops: [[V2(-2.6, 3.4)] + end + [V2(last + 0.042, -0.3), V2(-2.6, -0.3)]], roll: 0))
        frontEdge = end
        p.cuts.append(Cut(loops: [S.fromSide(L.steps(FieldCarParts.arch(FieldCarParts.front, 0.90), 0.05, closed: true))], roll: 0))
        p.cuts.append(Cut(loops: [S.fromSide(L.steps(FieldCarParts.arch(FieldCarParts.rear, 0.90), 0.05, closed: true))], roll: 0))
        p.cuts.append(Cut(loops: [S.fromAbove(FieldCarParts.screen(0))], deep: 0.02))
        p.cuts.append(Cut(loops: [S.fromSide(FieldCarParts.windows)], deep: 0.015))
        p.cuts.append(Cut(loops: [S.fromAbove(FieldCarParts.slats)], roll: 0.007, deep: 0.055))
        p.cuts.append(Cut(loops: [S.fromSide(FieldCarParts.louvre)], roll: 0.004, deep: 0.03))
        p.cuts.append(Cut(loops: [S.fromAbove(FieldCarParts.bonnetVent)], roll: 0.005, deep: 0.055))
        p.cuts.append(Cut(loops: [S.fromAbove(FieldCarParts.cowlVent)], roll: 0.005, deep: 0.05))
        if !plain {
            let gap: Float = 0.0125
            p.cuts.append(Cut(loops: L.ring(L.round([V2(-1.955, -0.388), V2(-1.955, 0.388), V2(-1.60, 0.425), V2(-1.35, 0.440), V2(-1.085, 0.448), V2(-1.085, -0.448), V2(-1.35, -0.440), V2(-1.60, -0.425)], [0.045, 0.045, 0.3, 0.3, 0.02, 0.02, 0.3, 0.3], step: 0.04), gap).map(S.fromAbove), roll: 0.002, dark: true))
            p.cuts.append(Cut(loops: L.ring(L.round([V2(-2.108, 0.704), V2(-1.918, 0.724), V2(-1.928, 0.458), V2(-2.118, 0.438)], [0.044], step: 0.04, arc: 7), gap).map(S.fromAbove), roll: 0.0028, dark: true))
            p.cuts.append(Cut(loops: [S.fromSide(L.groove([V2(-0.763, 0.800), V2(-0.782, 0.765), V2(-0.815, 0.700), V2(-0.846, 0.625), V2(-0.862, 0.560), V2(-0.866, 0.500)], gap, step: 0.03))], roll: 0.002, dark: true))
            p.cuts.append(Cut(loops: [S.fromSide(L.groove([V2(0.264, 0.818), V2(0.252, 0.750), V2(0.236, 0.640), V2(0.228, 0.500)], gap, step: 0.03))], roll: 0.002, dark: true))
            p.cuts.append(Cut(loops: [S.fromSide(L.round([V2(0.020, 0.708), V2(0.034, 0.672), V2(0.196, 0.674), V2(0.212, 0.710)], [0.010], step: 0.04))], roll: 0.005, deep: 0.02))
        }
        p.lay(&mesh); skinEnd = mesh.v.count
        bonnetEdge()
        sternJoin(vs)
        if !plain { inserts() } else {        // only the hull: closed inside, so that no sky shines through the openings
            mesh.mat = .dark
            var h = FieldCarPatch(few(us), few(vs), out: out) { u, v in let p = S.skin(u, v); return V3(p.x, p.y - 0.035, p.z * 0.955) }
            h.cuts = [Cut(loops: [[V2(-2.6, 3.4)] + end + [V2(last + 0.042, -0.3), V2(-2.6, -0.3)]], roll: 0)] + [FieldCarParts.front, FieldCarParts.rear].map { Cut(loops: [S.fromSide(L.steps(FieldCarParts.arch($0, 0.90), 0.05, closed: true))], roll: 0) }
            h.lay(&mesh)
        }
    }
    private var frontEdge: [V2] = [], tailCorner: [V3] = [], skinEnd = 0, half = 0
    /// The bonnet's front edge rolls over and comes down to a finger's width above the bumper's lip.
    private mutating func bonnetEdge() {
        let g = FieldCarLine.steps(Array(frontEdge.dropFirst()), 0.03, closed: false), e = g.map { S.skin($0.x, $0.y) }
        var rows: [[V3]] = Array(repeating: [], count: 7)
        for (i, p) in e.enumerated() {
            // the nearest place on the bumper's outline
            var s: Float = 0, best: Float = 9
            for k in 0...60 { let q = Float(k) * 0.02; if q > S.nose.length { break }; let d = simd_distance(S.nose.point(q), V2(p.x, p.z)); if d < best { best = d; s = q } }
            let s0 = s; for k in -20...20 { let q = max(0, s0 + Float(k) * 0.001), d = simd_distance(S.nose.point(q), V2(p.x, p.z)); if d < best { best = d; s = q } }
            let o2 = S.nose.out(s), o = V3(o2.x, 0, o2.y), lip = S.bumper(s, 3).y + 0.003, h = max(0.001, p.y - lip)
            // it leaves along the skin itself and comes down upright on the bumper's lip
            let q = g[i]; var nn = simd_normalize(simd_cross(S.skin(q.x + 0.004, q.y) - S.skin(q.x - 0.004, q.y), S.skin(q.x, q.y + 0.01) - S.skin(q.x, max(0, q.y - 0.01)))); if simd_dot(nn, V3(0, 1, 0) + o * 0.3) < 0 { nn = -nn }
            let bend = max(0, simd_dot(nn, o)), t = simd_normalize(o - nn * simd_dot(o, nn)), to = V3(p.x, lip, p.z) + o * (0.0112 * min(1, h / 0.016) * (1 - 0.7 * min(1, bend))), l = simd_distance(p, to) * 1.15
            rows[0].append(p - t * 0.003 - nn * 0.0006); rows[1].append(p)
            for k in 0..<4 {
                let q = Float(k + 1) / 4, q2 = q * q, q3 = q2 * q
                rows[2 + k].append(p * (2 * q3 - 3 * q2 + 1) + t * (l * (q3 - 2 * q2 + q)) + to * (3 * q2 - 2 * q3) - V3(0, l * (q3 - q2), 0))
            }
            rows[6].append(V3(p.x, lip, p.z) - o * 0.030)
        }
        mesh.mat = .paint
        mesh.sheet(rows, out: { V3(-1, 0, $0.z > 0.6 ? 0.8 : 0) })
    }
    static let slats = FieldCarLine.round([V2(0.800, -0.436), V2(0.800, 0.436), V2(1.08, 0.456), V2(1.24, 0.470), V2(1.590, 0.516), V2(1.688, 0.440), V2(1.688, -0.440), V2(1.590, -0.516), V2(1.24, -0.470), V2(1.08, -0.456)], [0.012, 0.012, 0.3, 0.3, 0.03, 0.03, 0.03, 0.03, 0.3, 0.3], step: 0.05)
    static let louvre = FieldCarLine.round([V2(0.952, 0.905), V2(1.36, 0.892), V2(1.715, 0.876), V2(1.705, 0.913), V2(1.36, 0.944), V2(0.952, 0.968)], [0.006, 0.4, 0.006, 0.006, 0.4, 0.006], step: 0.04)
    static let bonnetVent = FieldCarLine.round([V2(-1.862, -0.222), V2(-1.862, 0.222), V2(-1.585, 0.244), V2(-1.585, -0.244)], [0.008], step: 0.05)
    static let cowlVent = FieldCarLine.round([V2(-1.138, 0.506), V2(-1.100, 0.766), V2(-1.018, 0.758), V2(-1.052, 0.502)], [0.013], step: 0.05)

    /// What lies in the skin's openings: the dark behind the gaps, the bonnet's steps, the louvres in the crests, the slats over the engine.
    private mutating func inserts() {
        func skin(_ x: Float, _ z: Float, _ up: Float) -> V3 { V3(x, S.top(x, abs(z)) + up, z) }
        // the bonnet's three broad slats: thin plates that stand up at the front, dark and open underneath
        mesh.mat = .paint
        for k in 0..<3 {
            let a = -1.832 + Float(k) * 0.0850, b = a + 0.066, n = 6
            func row(_ x: Float, _ up: Float) -> [V3] { let w = 0.2170 + (x + 1.862) * 0.08; return (0...n).map { let z = w * Float($0) / Float(n); return skin(x, z, up) } }
            let plate = [row(b, -0.0175), row(a + 0.012, -0.0010), row(a + 0.002, 0.0002), row(a, 0.0025), row(a + 0.001, 0.0055), row(a + 0.005, 0.0072), row(a + 0.014, 0.0068), row(b - 0.012, -0.0060), row(b - 0.003, -0.0090), row(b, -0.0125), row(b, -0.0175)]
            let rim = plate.dropLast().map { mesh.vert($0[n], V3(0, 0, 1)) }; for i in 1..<rim.count - 1 { mesh.tri(rim[0], rim[i], rim[i + 1]) }
            mesh.sheet(plate, out: { p in
                if p.x < a + 0.0015 { return V3(-1, 0, 0) }
                return V3(0, p.y - S.top(p.x, abs(p.z)) > 0.0025 - (p.x - a) * 0.26 ? 1 : -1, 0) })
        }
        mesh.mat = .dark
        func under(_ x0: Float, _ x1: Float, _ z0: Float, _ z1: Float, _ d: Float, _ nx: Int = 4, _ nz: Int = 4) {
            mesh.sheet((0...nx).map { i in (0...nz).map { j in skin(x0 + (x1 - x0) * Float(i) / Float(nx), z0 + (z1 - z0) * Float(j) / Float(nz), d) } }, out: { _ in V3(0, 1, 0) })
        }
        under(-2.14, -1.04, 0, 0.455, -0.064, 12, 4); under(-2.13, -1.89, 0.42, 0.735, -0.034); under(-1.15, -1.0, 0.49, 0.775, -0.056)
        // the fins in the openings before the windscreen, leaning back, well below the skin
        mesh.mat = .rubber
        for k in 0..<4 {
            let q = 0.012 + 0.0205 * Float(k), a = V2(-1.137 + q, 0.506), b = V2(-1.099 + q, 0.764)
            func row(_ dx: Float, _ up: Float) -> [V3] { (0...4).map { let c = a + (b - a) * (Float($0) / 4); return skin(c.x + dx, c.y, up) } }
            mesh.sheet([row(0.0175, -0.034), row(0.0015, -0.0135), row(0, -0.0115), row(0.0020, -0.0105), row(0.0035, -0.0120), row(0.0195, -0.0325)], out: { _ in V3(0.5, 0.8, 0) })
        }
        // seven slanting fins in each crest
        func crest(_ x: Float, _ y: Float, _ inwards: Float) -> V3 { let s = S.Section(x), v = s.v(y: y), a = s(v), d = simd_normalize(s(v + 0.05) - s(v - 0.05)); return V3(x, a.y - abs(d.x) * inwards, a.x - d.y * inwards) }
        mesh.mat = .dark
        mesh.sheet((0...8).map { i in let x = 0.945 + 0.78 * Float(i) / 8; return (0...2).map { crest(x, 0.870 + 0.055 * Float($0), 0.030) } }, out: { _ in V3(0, 0.6, 0.8) })
        mesh.mat = .rubber
        for k in 0..<8 {
            let x = 0.968 + 0.1035 * Float(k), lo = 0.900 - 0.034 * Float(k) / 7.4, hi = 0.968 - 0.056 * Float(k) / 7.4
            let a = crest(x, lo, 0.006), b = crest(x - 0.010, hi, 0.006), d = V3(0.030, 0, 0), i0 = crest(x + 0.045, lo, 0.030), i1 = crest(x + 0.035, hi, 0.030)
            mesh.sheet([[a, b], [a + d * 0.25, b + d * 0.25], [i0, i1]], out: { _ in V3(-0.2, 0.5, 0.8) })
            mesh.sheet([[a, b], [a + V3(0, -0.006, -0.018), b + V3(0, -0.006, -0.018)]], out: { _ in V3(-1, 0.1, 0.1) })
        }
        // the four broad slats over the engine, one step lower each
        for k in 0..<4 {
            let a = 0.815 + Float(k) * 0.219, b = a + 0.203
            func w(_ x: Float) -> Float { min(S.innerZ(x) - 0.044, x > 1.59 ? 0.502 - (x - 1.59) * 0.76 : 1) }
            func row(_ x: Float, _ y: Float) -> [V3] { (0...6).map { let q = Float($0) / 6; return V3(x, y - 0.006 * q * q, w(x) * q) } }
            // (just under the deck at their front edge, the rear edge one step up)
            let y0 = S.top(a, 0) - 0.008, y1 = S.top(b, 0) + 0.006
            mesh.sheet([row(a, y0 - 0.012), row(a, y0 - 0.004), row(a + 0.006, y0), row(a + 0.10, y0 - 0.004), row(b - 0.010, y1), row(b, y1 - 0.006), row(b, y1 - 0.020), row(b - 0.012, y1 - 0.026)], out: { _ in V3(0, 1, 0) })
        }
        mesh.mat = .dark
        mesh.sheet([Float(0.76), 0.95, 1.2, 1.45, 1.72].map { x in [V3(x, S.top(x, 0) - 0.062, 0), V3(x, S.top(x, 0) - 0.062, S.innerZ(x))] }, out: { _ in V3(0, 1, 0) })
        // door handle and tank lid
        mesh.mat = .rubber
        func flank(_ x: Float, _ y: Float, _ o: Float) -> V3 { V3(x, y, S.side(x, y) + o) }
        mesh.sheet((0...6).map { i in let x = 0.012 + 0.208 * Float(i) / 6; return [flank(x, 0.716, -0.016), flank(x, 0.690, -0.018), flank(x, 0.664, -0.016)] }, out: { _ in V3(0, 0.2, 1) })
        mesh.sheet((0...6).map { i in let x = 0.026 + 0.180 * Float(i) / 6; return [flank(x, 0.709, -0.010), flank(x, 0.7075, 0.001), flank(x, 0.704, 0.004), flank(x, 0.694, 0.002), flank(x, 0.692, -0.004), flank(x, 0.692, -0.012)] }, out: { _ in V3(0, 0.3, 1) })
        let lid: [V2] = [V2(0.0355, -0.004), V2(0.0350, 0.0012), V2(0.0330, 0.0028), V2(0.0190, 0.0030), V2(0.0170, 0.0012), V2(0.0010, 0.0012)]
        mesh.sheet(lid.map { q in (0..<22).map { let a = Float($0) / 22 * 2 * .pi; return flank(0.835 + cosf(a) * q.x, 0.820 + sinf(a) * q.x, q.y) } }, out: { _ in V3(0, 0.3, 1) }, closed: true)
    }

    // ------------------------------------------------------------------ windows
    private mutating func glass() {
        let us = lines([(S.tailX * 0.42, 0.05)], from: -0.80), vs: [Float] = plain ? [1, 1.5, 2.1] : [0.95, 1, 1.05, 1.1, 1.22, 1.35, 1.5, 1.65, 1.78, 1.9, 1.95, 2, 2.05, 2.1]
        let out: (V3) -> V3 = { _ in V3(0, 0.5, 0.8) }
        typealias Cut = FieldCarPatch.Cut
        let frame = S.fromSide(FieldCarParts.windows), panes = FieldCarParts.panes.map(S.fromSide)
        var p = FieldCarPatch(us, vs, out: out, S.skin)
        mesh.mat = .rubber
        p.cuts = [Cut(loops: [frame], roll: 0, keep: true)] + panes.map { Cut(loops: [$0], roll: plain ? 0 : 0.003, deep: 0.010) }
        p.lay(&mesh, lift: -0.003)
        mesh.mat = .glass
        for q in panes { p.cuts = [Cut(loops: [q], roll: 0, keep: true)]; p.lay(&mesh, lift: -0.010) }
        let sus = lines([(-0.28, 0.045)], from: -0.98), svs: [Float] = plain ? [1.6, 2, 2.1, 2.5, 3] : [1.6, 1.75, 1.9, 1.95, 2, 2.05, 2.1, 2.2, 2.3, 2.4, 2.5, 2.6, 2.7, 2.8, 2.9, 3]
        var s = FieldCarPatch(sus, svs, out: { _ in V3(-0.4, 0.8, 0) }, { u, v in let x = S.along(u, v), q = S.Section(x)(v); return V3(x, S.screen(x, q.x), q.x) })
        let rim = S.fromAbove(FieldCarParts.screen(0.026))
        mesh.mat = .rubber
        s.cuts = [Cut(loops: [S.fromAbove(FieldCarParts.screen(0.002))], roll: plain ? 0 : 0.004, deep: 0.012, keep: true), Cut(loops: [rim], roll: plain ? 0 : 0.003, deep: 0.006)]
        s.lay(&mesh, lift: 0.004)
        mesh.mat = .glass
        s.cuts = [Cut(loops: [rim], roll: 0, keep: true)]
        s.lay(&mesh, lift: -0.002)
    }

    // ------------------------------------------------------------------ nose and dam
    private mutating func nose() {
        let b = S.bumper, d = S.lip, end = b.plan.length
        typealias Cut = FieldCarPatch.Cut
        // up to where the front flares cover it
        var stop: Float = 0; while stop < end - 0.01 && b.plan.point(stop).x < -1.610 { stop += 0.005 }
        let us = lines([(0.40, 0.05), (1.05, 0.025), (stop, 0.05)], from: 0), out: (V3) -> V3 = { V3(-1, 0.2, $0.x > -2.15 ? 1.5 : 0.2) }
        func rows(_ n: Int) -> [Float] { var r = (0..<n).map(Float.init); if !plain { r += [9.35, 9.7].filter { $0 < Float(n) } }; return r.sorted() }
        mesh.mat = .paint
        var p = FieldCarPatch(us, rows(b.end.count), out: out) { b($0, $1) }
        p.cuts = [Cut(loops: [b.fromFront(L.round([V2(0.120, 0.350), V2(0.120, 0.438), V2(0.716, 0.438), V2(0.722, 0.350)], [0.004, 0.004, 0.012, 0.012], step: 0.04), 9, 10)], roll: 0.004, deep: 0.035),
                  Cut(loops: [L.steps([V2(-0.2, 8.8), V2(0.113, 8.8), V2(0.113, 13.3), V2(-0.2, 13.3)], 0.1, closed: true)], roll: 0),        // (behind the kidney)
                  Cut(loops: [S.fromSide(L.steps(FieldCarParts.down(FieldCarParts.front), 0.05, closed: true), on: b.plan, 2, 16) { b($0, $1) }], roll: 0)]
        p.lay(&mesh)
        mesh.mat = .dark        // (under the bonnet's edge: no light comes up through the slit)
        mesh.sheet([Float(0.004), 0.06, 0.16].map { d in us.filter { $0 < 0.80 }.map { s in let o = b.plan.out(s), p = b(s, 2); return V3(p.x - o.x * d, p.y - 0.006 - d * 0.10, p.z - o.y * d) } }, out: { _ in V3(0, 1, 0) })
        mesh.part = 2; mesh.mat = .rubber
        let ls = lines([(0.55, 0.08), (0.85, 0.03), (d.plan.length, 0.06)], from: 0)
        var q = FieldCarPatch(ls, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9], out: { V3(-1, $0.y > 0.297 ? 0.6 : $0.y < 0.159 ? -2 : 0, $0.x > -1.98 ? 1.5 : 0.1) }) { d($0, $1) }
        q.cuts = [Cut(loops: [d.fromFront(L.round([V2(-0.50, 0.188), V2(-0.50, 0.276), V2(0.50, 0.276), V2(0.50, 0.188)], [0.012], step: 0.05), 3, 4)], roll: 0.005, deep: 0.03)]
        q.lay(&mesh)
        mesh.bar([V3(-2.112, 0.298, 0.522), V3(-2.045, 0.298, 0.522), V3(-2.030, 0.166, 0.522), V3(-2.070, 0.166, 0.522)], along: V3(0, 0, 0.014))        // (a fin on either side of the intake)
        mesh.part = 0; mesh.mat = .paint
        kidney()
        guard !plain else {
            mesh.mat = .dark
            for (band, a, c) in [(b, 8, 13), (d, 2, 4)] { mesh.sheet([a, c].map { v in us.map { band($0, Float(v), lift: -0.035) } }, out: out) }
            return
        }
        // what stands in the openings: amber and clear lamps at the outer ends, slats between, more slats in the dam
        func rail(_ band: S.Band, _ y: Float, _ o: Float, _ z0: Float, _ z1: Float, _ h: Float, _ tilt: Float, _ a: Int, _ c: Int) {
            let s0 = band.plan.s(z: z0), s1 = band.plan.s(z: z1), n = 6
            func row(_ dy: Float, _ o: Float) -> [V3] { (0...n).map { let s = s0 + (s1 - s0) * Float($0) / Float(n); return band(s, band.v(s, y: y, a, c), lift: o) + V3(0, dy, 0) } }
            mesh.sheet([row(-h, o - 0.022 + tilt), row(-h * 0.8, o), row(h * 0.8, o + 0.001)], out: { _ in V3(-1, -0.3, 0) })
            mesh.sheet([row(h * 0.8, o + 0.001), row(h, o - 0.002), row(h + tilt, o - 0.026)], out: { _ in V3(-0.3, 1, 0) })
        }
        mesh.mat = .rubber
        for k in 0..<5 { rail(b, 0.362 + 0.0158 * Float(k), -0.012, 0.118, 0.488, 0.0036, 0.002, 9, 10) }
        mesh.part = 2; for k in 0..<5 { rail(d, 0.200 + 0.0160 * Float(k), -0.012, 0, 0.500, 0.0038, 0.004, 3, 4) }; mesh.part = 0
        func plate(_ band: S.Band, _ z: [Float], _ y: [Float], _ o: Float, _ a: Int, _ c: Int, _ rough: Float = 0) {
            mesh.sheet(z.map { z in y.map { y in let s = band.plan.s(z: z); return band(s, band.v(s, y: y, a, c), lift: o) } }, out: { V3(-1, 0.1, $0.z > 0.6 ? 0.8 : 0) })
        }
        mesh.mat = .dark
        plate(b, FieldCarPatch.lines(0, 0.74, 0.06), [0.346, 0.40, 0.441], -0.036, 9, 10)
        mesh.part = 2; plate(d, FieldCarPatch.lines(0, 0.54, 0.09), [0.180, 0.23, 0.284], -0.040, 3, 4); mesh.part = 0
        for (m, z0, z1) in [(FieldCarMat.clear, Float(0.500), Float(0.644)), (.amber, 0.650, 0.716)] {
            let line = b.fromFront(L.round([V2(z0, 0.3535), V2(z0, 0.4345), V2(z1, 0.4345), V2(z1, 0.3535)], [0.006], step: 0.04), 9, 10)
            var lamp = FieldCarPatch(FieldCarPatch.lines(b.plan.s(z: z0) - 0.01, b.plan.s(z: z1) + 0.01, 0.03), [9, 9.25, 9.5, 9.75, 10], out: out) { b($0, $1, lift: -0.006) }
            lamp.cuts = [Cut(loops: [line], roll: 0.004, deep: 0.02, keep: true)]
            mesh.mat = m; lamp.lay(&mesh)
        }
        // the small lamp on the bumper's side
        mesh.mat = .amber
        var s0: Float = 0; while b.plan.point(s0).x < -2.090 { s0 += 0.005 }
        var mark = FieldCarPatch(FieldCarPatch.lines(s0, s0 + 0.13, 0.03), [6, 6.5, 7, 8, 9, 9.3], out: out) { b($0, 9 + ($1 - 9) * 0.25, lift: 0.004) }
        mark.cuts = [Cut(loops: [L.round([V2(s0 + 0.01, 6.6), V2(s0 + 0.01, 9.2), V2(s0 + 0.12, 9.2), V2(s0 + 0.12, 6.6)], [0.005], step: 0.05)], roll: 0.004, deep: 0.004, keep: true)]
        mark.lay(&mesh)
    }
    /// The double kidney, upright, standing a finger's width before the nose.
    private mutating func kidney() {
        func at(_ z: Float, _ y: Float) -> V3 { V3(-2.2530 + 0.35 * z * z + (0.450 - y) * 0.20, y, z) }
        typealias Cut = FieldCarPatch.Cut
        mesh.mat = .paint
        var p = FieldCarPatch(FieldCarPatch.lines(0, 0.16, 0.02 * coarse), FieldCarPatch.lines(0.28, 0.50, 0.03 * coarse), out: { _ in V3(-1, 0, 0) }, at)
        p.cuts = [Cut(loops: [L.round([V2(-0.123, 0.300), V2(-0.123, 0.464), V2(0.123, 0.464), V2(0.123, 0.300)], [0.022, 0.012, 0.012, 0.022], step: 0.05)], roll: 0.007, deep: 0.05, keep: true),
                  Cut(loops: [L.round([V2(0.0125, 0.322), V2(0.0125, 0.446), V2(0.107, 0.446), V2(0.107, 0.322)], [0.010, 0.010, 0.020, 0.024], step: 0.05)], roll: 0.004, deep: 0.035)]
        p.lay(&mesh)
        guard !plain else { return }
        mesh.mat = .rubber
        for k in 0..<7 { let z = 0.0205 + 0.0131 * Float(k); mesh.bar([at(z - 0.002, 0.306) + V3(0.010, 0, 0), at(z + 0.002, 0.306) + V3(0.010, 0, 0), at(z + 0.002, 0.306) + V3(0.035, 0, 0), at(z - 0.002, 0.306) + V3(0.035, 0, 0)], along: at(z, 0.458) - at(z, 0.306)) }
        for (y, h) in [(Float(0.310), Float(0.027)), (0.444, 0.016)] { let b = V3(0.006, 0, 0), c = V3(0.030, 0, 0); mesh.bar([at(0.008, y) + b, at(0.008, y + h) + b, at(0.008, y + h) + c, at(0.008, y) + c], along: at(0.112, y) - at(0.008, y)) }        // (they end in a rail)
        mesh.mat = .dark
        mesh.sheet([[at(0, 0.312) + V3(0.036, 0, 0), at(0, 0.452) + V3(0.036, 0, 0)], [at(0.115, 0.312) + V3(0.036, 0, 0), at(0.115, 0.452) + V3(0.036, 0, 0)]], out: { _ in V3(-1, 0, 0) })
    }

    // ------------------------------------------------------------------ between the wheels
    private mutating func doors() {
        let out: (V3) -> V3 = { _ in V3(0, 0.1, 1) }, gap: Float = 0.0125
        mesh.mat = .paint
        var p = FieldCarPatch(lines([(1.02, 0.06)], from: -1.02), plain ? [1, 4, 8, 11] : (0..<S.door.count).map(Float.init), out: out, S.doorSkin)
        func place(_ q: [V2]) -> [V2] { q.map { q in
            let y = S.beltY(q.x) - 0.036; if q.y > y { return V2(q.x, 1 - (q.y - y) * 40) }
            var lo: Float = 1, hi: Float = 11; for _ in 0..<14 { let m = (lo + hi) / 2; if S.doorSkin(q.x, m).y > q.y { lo = m } else { hi = m } }; return V2(q.x, q.y < 0.251 ? 11.2 : lo)
        } }
        for f in [FieldCarParts.front, FieldCarParts.rear] { p.cuts.append(FieldCarPatch.Cut(loops: [place(L.steps(FieldCarParts.down(f), 0.05, closed: true))], roll: 0)) }
        if !plain {
            p.cuts.append(FieldCarPatch.Cut(loops: [place(L.groove([V2(-0.866, 0.53), V2(-0.862, 0.43), V2(-0.850, 0.32), V2(-0.836, 0.20)], gap, step: 0.03))], roll: 0.002, dark: true))
            p.cuts.append(FieldCarPatch.Cut(loops: [place(L.groove([V2(0.227, 0.565), V2(0.213, 0.42), V2(0.191, 0.27), V2(0.182, 0.20)], gap, step: 0.03))], roll: 0.002, dark: true))
        }
        p.lay(&mesh)
        // the black sill
        mesh.mat = .rubber
        let xs = lines([(0.905, 0.24)], from: -0.915)
        func row(_ o: Float, _ y: Float) -> [V3] { xs.map { V3($0, y, S.beltZ($0) + o) } }
        mesh.sheet([row(-0.090, 0.257), row(-0.062, 0.256), row(-0.054, 0.251), row(-0.052, 0.241), row(-0.056, 0.160), row(-0.064, 0.149), row(-0.080, 0.145), row(-0.30, 0.145)], out: { V3(0, $0.y > 0.253 ? 1 : $0.y < 0.15 ? -1 : 0, 1) })
        for x in [xs[0], xs[xs.count - 1]] { let edge = [V2(-0.062, 0.256), V2(-0.054, 0.251), V2(-0.052, 0.241), V2(-0.056, 0.160), V2(-0.064, 0.149), V2(-0.080, 0.145)]; mesh.sheet([edge.map { V3(x, $0.y, S.beltZ(x) + $0.x) }, edge.map { V3(x, $0.y, S.beltZ(x) - 0.30) }], out: { _ in V3(x, 0, 0) }) }
        strip()
    }
    /// The rubber strip round the car's middle.
    private mutating func strip() {
        mesh.mat = .rubber
        let prof: [V2] = plain ? [V2(-0.014, 0.0165), V2(0.002, 0.012), V2(0.002, -0.012), V2(-0.014, -0.0165)] : [V2(-0.016, 0.0168), V2(-0.004, 0.0160), V2(0.0005, 0.0120), V2(0.0025, 0.0050), V2(0.0025, -0.0050), V2(0.0005, -0.0120), V2(-0.004, -0.0160), V2(-0.016, -0.0168)]
        func along(_ p: [(V2, V2, Float)]) { mesh.sheet(prof.map { q in p.map { V3($0.0.x + $0.1.x * q.x, $0.2 + q.y * S.thin($0.0.x), $0.0.y + $0.1.y * q.x) } }, out: { p0 in let c = p.min { simd_distance($0.0, V2(p0.x, p0.z)) < simd_distance($1.0, V2(p0.x, p0.z)) }!; return V3(c.1.x, 0, c.1.y) }) }
        func flank(_ a: Float, _ b: Float) -> [(V2, V2, Float)] { lines([(b, 0.08)], from: a).map { (V2($0, S.beltZ($0) - 0.002), V2(0, 1), S.beltY($0) - 0.0180 * S.thin($0)) } }
        // (each ends bluntly before the arch)
        func shut(_ p: [(V2, V2, Float)], _ first: Bool, _ last: Bool) -> [(V2, V2, Float)] {
            func sunk(_ q: (V2, V2, Float), _ d: Float) -> (V2, V2, Float) { (q.0 + V2(d, -0.020), q.1, q.2) }
            return (first ? [sunk(p[0], -0.0015)] : []) + p + (last ? [sunk(p[p.count - 1], 0.0015)] : [])
        }
        along(shut(flank(-2.085, -1.686), false, true)); along(shut(flank(-0.972, 0.962), true, true))
        mesh.sheet([Float(-2.10), -1.95, -1.80, -1.69].map { x in [Float(0.435), 0.520].map { V3(x, $0 + S.beltY(x) - 0.515, S.beltZ(x) - 0.026) } }, out: { _ in V3(0, 0, 1) })        // (behind it)
        var t = shut(flank(1.642, 1.985), true, false)
        let c = tailCorner.map { V2($0.x, $0.z) }
        for k in 1..<c.count { let d = simd_normalize(c[min(k + 1, c.count - 1)] - c[max(k - 1, 0)]); t.append((c[k], V2(-d.y, d.x), 0.5925)) }
        for z in stride(from: Float(0.60), through: 0, by: -0.2) { t.append((V2(2.037, max(0, z)), V2(1, 0), 0.5925)) }
        along(t)
    }

    // ------------------------------------------------------------------ tail
    /// From the skin's end over a small fold to the flat of the tail.
    private mutating func sternJoin(_ vs: [Float]) {
        mesh.mat = .paint
        var rows: [[V3]] = Array(repeating: [], count: plain ? 3 : 7), face: [V2] = []
        for v in vs {
            let f = S.tailFold(v)
            face.append(V2(f.e.z, f.e.y))
            for k in rows.indices { rows[k].append(S.bend(f, Float(k) / Float(rows.count - 1))) }
        }
        tailCorner = rows.map { $0[0] }
        mesh.sheet(rows, out: { V3(1, 0.3, $0.z > 0.6 ? 0.6 : 0) })
        var p = FieldCarPatch(FieldCarPatch.lines(0, 0.90, 0.06 * coarse), FieldCarPatch.lines(0.57, 0.95, 0.03 * coarse), out: { _ in V3(1, 0, 0) }) { z, y in V3(S.sternX(y), y, z) }
        let foot = face[0].x
        p.cuts = [FieldCarPatch.Cut(loops: [[V2(-0.2, 0.575), V2(foot, 0.575)] + face + [V2(-0.2, face[face.count - 1].y)]], roll: 0, keep: true)]
        if !plain { p.cuts.append(FieldCarPatch.Cut(loops: [L.round([V2(-0.33, 0.640), V2(-0.33, 0.770), V2(0.33, 0.770), V2(0.33, 0.640)], [0.012], step: 0.06)], roll: 0.006, deep: 0.008)) }
        p.lay(&mesh)
        if !plain {
            mesh.mat = .paint
            mesh.sheet([[0.632, 0.70, 0.778].map { V3(S.sternX($0) - 0.012, $0, 0) }, [0.632, 0.70, 0.778].map { V3(S.sternX($0) - 0.012, $0, 0.34) }], out: { _ in V3(1, 0, 0) })
        }
        lamps()
    }
    private mutating func lamps() {
        // round the corner: s from the inner end over the tail's flat (0…1), the corner (1…2) and along the side (2…3)
        func wrap(_ s: Float, _ y: Float, _ o: Float) -> V3 {
            let sec = S.Section(S.tailX), f = S.tailFold(sec.v(y: y)), x = S.sternX(y)
            func at(_ s: Float) -> V2 {
                if s < 1 { return V2(x, 0.36 + (f.e.z - 0.36) * s) }
                if s < 2 { let p = S.bend(f, 2 - s); return V2(p.x, p.z) }
                let u = f.a.x + (1.930 - f.a.x) * (s - 2); return V2(u, S.side(u, y))
            }
            let p = at(s), d = simd_normalize(at(min(3, s + 0.03)) - at(max(0, s - 0.03))), q = p + V2(d.y, -d.x) * o
            return V3(q.x, y, q.y)
        }
        typealias Cut = FieldCarPatch.Cut
        let us: [Float] = plain ? [0, 1, 1.5, 2, 3] : [0, 0.5, 1, 1.2, 1.4, 1.6, 1.8, 2, 2.5, 3], vs = FieldCarPatch.lines(0.615, 0.79, 0.035 * coarse), out: (V3) -> V3 = { V3(1, 0, $0.x < 2 ? 1 : 0) }
        var f = FieldCarPatch(us, vs, out: out) { wrap($0, $1, 0.005) }
        f.cuts = [Cut(loops: [L.steps([V2(0.01, 0.624), V2(2.9, 0.624), V2(2.9, 0.775), V2(0.01, 0.775)], 0.2, closed: true)], roll: 0.004, deep: 0.012, keep: true)]
        mesh.mat = .rubber; f.lay(&mesh)
        for (m, a, b, c, d) in [(FieldCarMat.red, Float(0.035), Float(0.40), Float(0.703), Float(0.767)), (.clear, 0.035, 0.40, 0.632, 0.697), (.red, 0.42, 0.84, 0.703, 0.767), (.red, 0.42, 0.84, 0.632, 0.697), (.amber, 0.87, 2.82, 0.632, 0.767)] {
            var g = FieldCarPatch(us, vs, out: out) { wrap($0, $1, 0.0095) }
            g.cuts = [Cut(loops: [L.steps([V2(a, c), V2(b, c), V2(b, d), V2(a, d)], 0.2, closed: true)], roll: 0.003, deep: 0.004, keep: true)]
            mesh.mat = m; g.lay(&mesh)
        }
    }
    private mutating func stern() {
        let b = S.stern
        typealias Cut = FieldCarPatch.Cut
        var stop: Float = 0; while stop < b.plan.length - 0.01 && b.plan.point(stop).x > 1.600 { stop += 0.005 }
        var p = FieldCarPatch(lines([(0.60, 0.08), (1.05, 0.03), (stop, 0.05)], from: 0), [0, 1, 2, 3, 4, 5, 5.35, 5.7, 6, 6.5, 7, 8], out: { V3(1, 0, $0.x < 2.05 ? 1.5 : 0.1) }, S.sternSkin)
        p.cuts = [Cut(loops: [S.fromSide(L.steps(FieldCarParts.down(FieldCarParts.rear), 0.05, closed: true), on: b.plan, 2, 7, S.sternSkin)], roll: 0)]
        // the dark band across the bumper
        let band = L.round([V2(-0.20, 0.447), V2(-0.20, 0.521), V2(0.812, 0.521), V2(0.792, 0.447)], [0.014], step: 0.06).map { V2(b.plan.s(z: $0.x), 5 + (0.535 - $0.y) / 0.101) }
        if !plain { p.cuts.append(Cut(loops: [band], roll: 0.005, deep: 0.02)) }
        mesh.mat = .paint; p.lay(&mesh)
        mesh.mat = .dark
        mesh.sheet(FieldCarPatch.lines(0, 0.82, 0.08).map { z in [Float(0.435), 0.485, 0.535].map { y in let s = b.plan.s(z: z); return b(s, b.v(s, y: y, 5, 8), lift: plain ? 0.001 : -0.018) } }, out: { V3(1, 0, $0.z > 0.7 ? 0.8 : 0) })
        // the slope under the tail: painted at the sides, open in the middle
        mesh.mat = .paint
        let xs = FieldCarPatch.lines(1.722, 2.048, 0.1)
        func wide(_ x: Float) -> Float {        // as far as the bumper reaches there
            var lo: Float = 0, hi = b.plan.length
            for _ in 0..<14 { let m = (lo + hi) / 2; if b.plan.point(m).x > x { lo = m } else { hi = m } }
            return max(0.46, S.sternSkin(lo, 7).z - 0.004)
        }
        mesh.sheet(xs.map { x in let w = wide(x + 0.024); return [0, 0.5, 1].map { V3(x, S.sternFoot(x) + 0.001, 0.45 + (w - 0.45) * $0) } }, out: { _ in V3(0.3, -1, 0) })
        mesh.sheet([xs.map { V3($0, S.sternFoot($0) + 0.001, 0.45) }, xs.map { V3($0, S.sternFoot($0) + 0.075, 0.45) }], out: { _ in V3(0, 0, -1) })
        mesh.mat = .dark
        mesh.sheet([[V3(2.06, 0.424, 0), V3(2.06, 0.424, 0.46)], [V3(1.95, 0.455, 0), V3(1.95, 0.455, 0.46)], [V3(1.60, 0.34, 0), V3(1.60, 0.34, 0.46)]], out: { _ in V3(0.3, -1, 0) })
    }

    // ------------------------------------------------------------------ arches: the edge of the opening (o), and the fold where they run out into the body (m)
    static let front: [(o: V3, m: V2)] = [
        (V3(-1.684, 0.267, 0.846), V2(-1.724, 0.267)), (V3(-1.682, 0.320, 0.866), V2(-1.717, 0.325)), (V3(-1.668, 0.405, 0.890), V2(-1.708, 0.415)), (V3(-1.633, 0.495, 0.904), V2(-1.692, 0.500)),
        (V3(-1.588, 0.553, 0.909), V2(-1.648, 0.572)), (V3(-1.535, 0.598, 0.911), V2(-1.580, 0.640)), (V3(-1.470, 0.632, 0.912), V2(-1.495, 0.670)), (V3(-1.395, 0.651, 0.912), V2(-1.405, 0.6895)),
        (V3(-1.315, 0.657, 0.912), V2(-1.310, 0.7055)), (V3(-1.235, 0.650, 0.912), V2(-1.215, 0.7090)), (V3(-1.155, 0.627, 0.912), V2(-1.125, 0.6850)), (V3(-1.085, 0.590, 0.912), V2(-1.045, 0.632)),
        (V3(-1.025, 0.538, 0.911), V2(-0.985, 0.556)), (V3(-0.978, 0.465, 0.909), V2(-0.942, 0.472)), (V3(-0.945, 0.385, 0.904), V2(-0.910, 0.390)), (V3(-0.925, 0.300, 0.896), V2(-0.892, 0.305)), (V3(-0.918, 0.252, 0.889), V2(-0.887, 0.256))]
    static let rear: [(o: V3, m: V2)] = [
        (V3(0.907, 0.254, 0.888), V2(0.876, 0.256)), (V3(0.914, 0.310, 0.898), V2(0.879, 0.320)), (V3(0.932, 0.390, 0.907), V2(0.890, 0.405)), (V3(0.962, 0.475, 0.912), V2(0.914, 0.495)),
        (V3(1.005, 0.553, 0.913), V2(0.953, 0.572)), (V3(1.060, 0.615, 0.914), V2(1.012, 0.648)), (V3(1.130, 0.661, 0.914), V2(1.095, 0.717)), (V3(1.210, 0.688, 0.914), V2(1.190, 0.760)),
        (V3(1.300, 0.696, 0.914), V2(1.292, 0.774)), (V3(1.390, 0.688, 0.914), V2(1.395, 0.759)), (V3(1.475, 0.661, 0.913), V2(1.495, 0.716)), (V3(1.550, 0.613, 0.912), V2(1.582, 0.654)),
        (V3(1.608, 0.550, 0.909), V2(1.650, 0.572)), (V3(1.650, 0.475, 0.904), V2(1.691, 0.487)), (V3(1.678, 0.390, 0.895), V2(1.717, 0.400)), (V3(1.690, 0.318, 0.884), V2(1.733, 0.326)), (V3(1.692, 0.284, 0.876), V2(1.738, 0.306))]

    private mutating func flares() {
        flare(FieldCarParts.front, V3(-1.30, 0.315, 0)); flare(FieldCarParts.rear, V3(1.30, 0.32, 0))
    }
    private mutating func flare(_ f: [(o: V3, m: V2)], _ hub: V3) {
        mesh.mat = .paint
        let fine = plain ? 1 : 3, k = f
        func skin(_ p: V2) -> V3 { V3(p.x, p.y, S.side(p.x, p.y)) }
        func row(_ i: Int, _ t: Float) -> [V3] {
            func cr(_ g: (Int) -> V3) -> V3 {
                let n = k.count - 1, a = g(max(0, i - 1)), b = g(i), c = g(min(n, i + 1)), d = g(min(n, i + 2)), t2 = t * t, t3 = t2 * t
                let w0 = 2 * t2 - t3 - t, w1 = 2 - 5 * t2 + 3 * t3, w2 = t + 4 * t2 - 3 * t3, w3 = t3 - t2
                return (a * w0 + b * w1 + c * w2 + d * w3) * 0.5
            }
            let o = cr { k[$0].o }, q = cr { V3(k[$0].m.x, k[$0].m.y, 0) }, m2 = V2(q.x, q.y), z = V3(0, 0, 1)
            var m = skin(m2)
            var r = V3(m2.x - o.x, m2.y - o.y, 0); r = simd_normalize(r)
            // it leaves the lip upright and comes to the body along the body's own skin: no step, no seam
            let along = simd_normalize(skin(m2 + V2(r.x, r.y) * 0.012) - m), a = o + r * 0.0065 + z * 0.0015, d = simd_distance(a, m)
            m -= simd_normalize(z + r * 0.4) * 0.0004
            let ta = simd_normalize(r * 0.93 + z * 0.24) * d * 1.15, tm = along * d * 1.05
            var p = [o - z * 0.055 + r * 0.012, o - z * 0.010 + r * 0.0012, o - z * 0.003, o + z * 0.0005 + r * 0.0018, a]
            for q in plain ? [Float(0.35), 1] : [Float(0.07), 0.15, 0.24, 0.33, 0.43, 0.54, 0.65, 0.77, 0.89, 1] {
                let q2 = q * q, q3 = q2 * q
                p.append(a * (2 * q3 - 3 * q2 + 1) + ta * (q3 - 2 * q2 + q) + m * (3 * q2 - 2 * q3) + tm * (q3 - q2))
            }
            return p
        }
        let out: (V3) -> V3 = { p in var r = p - hub; r.z = 0; return simd_normalize(r) * 0.6 + V3(0, 0, 0.8) }
        var rows: [[V3]] = []
        for i in 0..<k.count - 1 { for s in 0..<fine { rows.append(row(i, Float(s) / Float(fine))) } }
        rows.append(row(k.count - 2, 1)); mesh.sheet(rows, out: out)
        // the wheel's house behind it, and what closes the body between it and the door
        mesh.mat = .dark
        let wall: Float = hub.x < 0 ? -0.900 : 0.892
        mesh.sheet([Float(0.55), 0.870].map { z in [Float(0.20), 0.60].map { V3(wall, $0, z) } }, out: { _ in V3(-wall, 0, 0) })
        let n = 14, back = hub.x > 0, g: Float = back ? 0.010 : 0
        func house(_ z: Float, _ r: Float) -> [V3] {
            var p = (0...n).map { let a = Float.pi * Float($0) / Float(n); return hub + V3(cosf(a) * r, sinf(a) * r, z) }
            p.insert(V3(hub.x + r, back ? 0.292 : 0.215, min(z, 0.84)), at: 0); p.append(V3(hub.x - r, back ? 0.165 : 0.215, min(z, 0.78))); return p
        }
        mesh.sheet([house(0.872, 0.366 + g), house(0.84, 0.378 + g), house(0.79, 0.382 + g), house(0.60, 0.380 + g), house(0.56, 0.30), house(0.56, 0.02)], out: { p in var r = hub - p; r.z = p.z < 0.58 ? 1 : 0; return r })
    }

    // ------------------------------------------------------------------ wheels: a flat disc with five angular openings at its edge, a sunk middle and a dark hub
    private mutating func wheels() {
        for (hub, r, wide) in [(V3(-1.30, 0.315, 0.888), Float(0.315), Float(0.225)), (V3(1.30, 0.317, 0.896), Float(0.317), Float(0.245))] {
            let seg = plain ? 12 : 54, d = r - 0.315
            mesh.mat = .tyre
            mesh.lathe(few([V2(0.224, -0.016), V2(0.229, -0.006), V2(0.238, -0.001), V2(0.262 + d, 0.000), V2(0.285 + d, -0.004), V2(0.300 + d, -0.012), V2(0.3100 + d, -0.026), V2(0.3145 + d, -0.046), V2(0.3150 + d, -0.075), V2(0.3150 + d, -wide + 0.06), V2(0.311 + d, -wide + 0.02), V2(0.295 + d, -wide), V2(0.23, -wide)]), hub, seg: seg, side: -1)
            mesh.mat = .rim
            mesh.lathe(few([V2(0.2255, -0.014), V2(0.2255, -0.003), V2(0.2230, 0.0005), V2(0.2180, 0.0005), V2(0.2150, -0.003), V2(0.2110, -0.013), V2(0.2065, -0.0165), V2(0.2030, -0.019), V2(0.2005, -0.028), V2(0.1960, -0.0335), V2(0.188, -0.0350)]), hub, seg: seg)
            var disc = FieldCarPatch(FieldCarPatch.lines(-0.192, 0.192, 0.048 * coarse), FieldCarPatch.lines(-0.192, 0.192, 0.048 * coarse), out: { _ in V3(0, 0, 1) }) { x, y in
                let q = sqrtf(x * x + y * y) / 0.19; return hub + V3(x, y, -0.0350 + 0.012 * (1 - q * q * q)) }
            disc.cuts = [FieldCarPatch.Cut(loops: [L.circle(V2(), 0.1895, 48)], roll: 0, keep: true), FieldCarPatch.Cut(loops: [L.circle(V2(), 0.076, 32)], roll: 0.004, deep: 0.02)]
            if !plain {
                for g in 0..<5 {
                    let a = Float(g) / 5 * 2 * .pi - .pi / 2 + (hub.x > 0 ? 0.42 : 0), u = V2(cosf(a), sinf(a)), t = V2(-u.y, u.x)
                    func p(_ s: Float, _ r: Float) -> V2 { u * r + t * s }
                    disc.cuts.append(FieldCarPatch.Cut(loops: [L.round([p(-0.0190, 0.121), p(0, 0.119), p(0.0190, 0.121), p(0.0500, 0.1650), p(0.0260, 0.1765), p(0, 0.1800), p(-0.0260, 0.1765), p(-0.0500, 0.1650)],
                                                                            [0.007, 0.05, 0.007, 0.007, 0.03, 0.03, 0.03, 0.007], step: 0.03, arc: 3)], roll: 0.0030, deep: 0.007, dark: true))
                }
            }
            disc.lay(&mesh)
            mesh.lathe([V2(0.0765, -0.0365), V2(0.0745, -0.0475), V2(0.070, -0.0510), V2(0.040, -0.0510)], hub, seg: plain ? 10 : 32)
            mesh.mat = .rubber
            mesh.lathe(few([V2(0.0500, -0.052), V2(0.0490, -0.018), V2(0.0465, -0.012), V2(0.041, -0.0095), V2(0.032, -0.0085), V2(0.030, -0.011), V2(0.001, -0.011)]), hub, seg: plain ? 8 : 26)
            if !plain {
                mesh.mat = .steel
                for g in 0..<5 { let a = Float(g) / 5 * 2 * .pi + 0.3, c = hub + V3(cosf(a) * 0.0615, sinf(a) * 0.0615, -0.0510); mesh.bar((0..<6).map { let b = Float($0) / 6 * 2 * .pi; return c + V3(cosf(b), sinf(b), 0) * 0.0085 }, along: V3(0, 0, 0.012)) }
            }
            mesh.mat = .dark
            mesh.lathe([V2(0.200, -0.075), V2(0.200, -wide)], hub, seg: plain ? 12 : 28, side: -1)
            mesh.lathe([V2(0.200, -0.110), V2(0.001, -0.110)], hub, seg: plain ? 12 : 28)
        }
    }

    // ------------------------------------------------------------------ the wing: one piece, up from the tail's corner, round, and across
    private mutating func wing() {
        // where its front and its rear edge run, how the skin between them faces (0 sideways, 90° up), how thick, how hollow
        var at: [(f: V3, b: V3, a: Float, t: Float, k: Float)] = [
            (V3(1.660, 0.868, 0.668), V3(1.925, 0.800, 0.690), -0.45, 0.018, 0), (V3(1.728, 0.910, 0.695), V3(1.968, 0.860, 0.712), -0.45, 0.028, 0), (V3(1.782, 0.936, 0.712), V3(2.004, 0.882, 0.724), -0.42, 0.039, 0),
            (V3(1.842, 0.968, 0.729), V3(2.046, 0.914, 0.739), -0.36, 0.038, 0), (V3(1.892, 1.012, 0.747), V3(2.092, 0.962, 0.754), -0.28, 0.037, 0), (V3(1.926, 1.062, 0.761), V3(2.141, 1.024, 0.766), -0.18, 0.036, 0),
            (V3(1.945, 1.108, 0.770), V3(2.200, 1.090, 0.773), -0.08, 0.035, 0)]
        let r: Float = 0.058
        for q in plain ? [Float(0), 0.5, 1] : [Float(0), 0.17, 0.34, 0.5, 0.67, 0.83, 1] {
            let a = q * .pi / 2, z = 0.717 + r * cosf(a), y = r * sinf(a); at.append((V3(1.957 + 0.006 * q, 1.128 + y, z), V3(2.232 + 0.054 * q, 1.142 + 0.050 * q + y, z), a, 0.035 - 0.002 * q, 0.013 * q))
        }
        for z in plain ? [Float(0)] : [Float(0.60), 0.40, 0.20, 0] { at.append((V3(1.963, 1.186, z), V3(2.286, 1.250, z), .pi / 2, 0.033, 0.013)) }
        mesh.mat = .paint
        var mid: [V3] = []
        let rows: [[V3]] = at.map { s in
            let c = s.b - s.f, l = simd_length(c), d = c / l, n0 = V3(0, sinf(s.a), cosf(s.a)), n = simd_normalize(n0 - d * simd_dot(n0, d)), r1 = s.t * 0.5, r2 = s.t * 0.26
            var p: [V2] = []
            for w in plain ? [Float(-1), 0, 1] : [Float(-1), -0.55, 0, 0.55, 1] { let a = w * .pi / 2; p.append(V2(r1 - r1 * cosf(a), -r1 + r1 * sinf(a))) }
            p += plain ? [V2(l * 0.55, -s.k)] : [V2(l * 0.22, -s.k * 0.55), V2(l * 0.42, -s.k * 0.95), V2(l * 0.62, -s.k), V2(l * 0.80, -s.k * 0.65), V2(l * 0.92, -s.k * 0.2)]
            for w in plain ? [Float(1), -1] : [Float(1), 0.5, 0, -0.5, -1] { let a = w * .pi / 2; p.append(V2(l - r2 + r2 * cosf(a), -r2 + r2 * sinf(a))) }
            p += plain ? [V2(l * 0.5, -s.t - s.k)] : [V2(l * 0.80, -s.t * 0.74 - s.k * 0.6), V2(l * 0.55, -s.t * 0.95 - s.k), V2(l * 0.30, -s.t - s.k * 0.6)]
            mid.append((s.f + s.b) * 0.5 - n * s.t * 0.5)
            return p.map { s.f + d * $0.x + n * $0.y }
        }
        mesh.sheet(rows, out: { p in p - mid.min { simd_distance($0, p) < simd_distance($1, p) }! }, closed: true)
    }

    // ------------------------------------------------------------------ mirrors on the doors: square black heads
    static let mirrorAt = V3(-0.655, 0.846, 0.968)
    private mutating func trim() {
        mesh.mat = .rubber
        guard !plain else { return }
        let c = FieldCarParts.mirrorAt, n = 28
        // (the outer end stands a little further back)
        func ring(_ x: Float, _ w: Float, _ h: Float, _ e: Float = 5) -> [V3] { (0..<n).map { k in
            let a = Float(k) / Float(n) * 2 * .pi, u = cosf(a), v = sinf(a), q = powf(powf(abs(u), e) + powf(abs(v), e), -1 / e)
            return c + V3(x + u * q * w * 0.20, v * q * h, u * q * w) } }
        let rows = [ring(-0.050, 0.0002, 0.0002), ring(-0.050, 0.050, 0.028, 4), ring(-0.0475, 0.066, 0.041, 4), ring(-0.041, 0.0745, 0.0475), ring(-0.030, 0.079, 0.0510), ring(0.000, 0.082, 0.0535), ring(0.030, 0.083, 0.0540), ring(0.0345, 0.0815, 0.0525), ring(0.0325, 0.0775, 0.0485), ring(0.024, 0.0760, 0.0470)]
        mesh.sheet(rows, out: { p in p.x > c.x + 0.046 ? V3(1, 0, 0) : p - c + V3(-0.01, 0, 0) }, closed: true)
        mesh.mat = .glass
        let m = mesh.vert(c + V3(0.026, 0, 0), V3(1, 0, 0)), r = ring(0.026, 0.0765, 0.0475).map { mesh.vert($0, V3(1, 0, 0)) }
        for k in 0..<n { mesh.tri(m, r[k], r[(k + 1) % n]) }
        // the arm, from a plate in the corner of the window
        mesh.mat = .rubber
        let f = V3(-0.668, 0.782, S.side(-0.668, 0.782))
        func arm(_ p: V3, _ x: Float, _ y: Float) -> [V3] { [V3(-x, -y, 0), V3(-x * 0.7, y * 0.8, 0), V3(-x * 0.4, y, 0), V3(x * 0.4, y, 0), V3(x * 0.7, y * 0.8, 0), V3(x, -y, 0)].map { p + $0 } }
        mesh.sheet([arm(f - V3(0, 0, 0.02), 0.060, 0.026), arm(f + V3(0, 0, 0.004), 0.058, 0.024), arm(f + V3(0.003, 0.008, 0.016), 0.040, 0.018), arm(V3(c.x - 0.004, c.y - 0.034, c.z - 0.070), 0.028, 0.013), arm(V3(c.x, c.y - 0.030, c.z - 0.045), 0.026, 0.012)],
                   out: { p in let q = max(0, min(1, (p.z - f.z) / (c.z - f.z))), m = f + (V3(c.x, c.y - 0.03, c.z) - f) * q; return V3(p.x - m.x, p.y - m.y, 0) }, closed: true)
    }

    // ------------------------------------------------------------------ what stands in the middle or on one side only
    /// Dark and simple, but really there: it is seen through the glass.
    private mutating func cabin() {
        mesh.mat = .dark
        func wide(_ x: Float, _ y: Float) -> Float { S.side(x, y) - 0.05 }
        // floor, bulkhead, the dashboard with its rounded edge, the side trims
        mesh.sheet([-1.0, -0.4, 0.3, 0.6].map { x in [-0.80, 0, 0.80].map { V3(x, 0.215, $0) } }, out: { _ in V3(0, 1, 0) })
        mesh.sheet([V2(0.42, 0.21), V2(0.46, 0.60), V2(0.56, 0.90), V2(0.72, 1.085)].map { q in [Float(-1), -0.5, 0, 0.5, 1].map { V3(q.x, q.y, $0 * min(0.80, wide(q.x, max(0.6, q.y)))) } }, out: { _ in V3(-1, 0.2, 0) })
        mesh.sheet([V2(-0.93, 0.742), V2(-0.62, 0.762), V2(-0.50, 0.758), V2(-0.475, 0.745), V2(-0.465, 0.715), V2(-0.50, 0.60), V2(-0.62, 0.45)].map { q in [Float(-0.73), -0.4, 0, 0.4, 0.73].map { V3(q.x, q.y, $0) } }, out: { $0.y > 0.74 ? V3(0, 1, 0) : V3(1, 0, 0) })
        for s in [Float(-1), 1] { mesh.sheet([-0.80, -0.4, 0.1, 0.55].map { x in [Float(0.21), 0.5, 0.755].map { y in V3(x, y, s * wide(x, max(y, 0.3))) } }, out: { _ in V3(0, 0, -s) }) }
        // roof lining, a finger below the skin
        mesh.sheet([-0.27, 0, 0.35, 0.72].map { x in [Float(-0.47), -0.24, 0, 0.24, 0.47].map { V3(x, S.top(x, abs($0)) - 0.016, $0) } }, out: { _ in V3(0, -1, 0) })
        // two bucket seats and the wheel: the driver sat on the left
        mesh.mat = .cloth
        let z0: Float = 0.36
        let back: [(V2, Float, Float)] = [(V2(-0.30, 0.40), 0.19, 0.03), (V2(-0.24, 0.385), 0.21, 0.07), (V2(-0.08, 0.345), 0.22, 0.10), (V2(0.05, 0.350), 0.22, 0.12), (V2(0.12, 0.42), 0.225, 0.13), (V2(0.17, 0.58), 0.225, 0.13), (V2(0.215, 0.74), 0.225, 0.11), (V2(0.25, 0.84), 0.19, 0.07), (V2(0.275, 0.92), 0.13, 0.04), (V2(0.285, 0.965), 0.10, 0.02)]
        for (o, sgn, z0) in [(Float(0), Float(1), z0), (0.03, -1, z0), (0, 1, -z0), (0.03, -1, -z0)] {
            mesh.sheet(back.enumerated().map { i, b in
                let t = back[min(i + 1, back.count - 1)].0 - back[max(i - 1, 0)].0, n = simd_normalize(V2(-t.y, t.x))
                return (0...10).map { k in let q = Float(k) / 5 - 1, e = powf(abs(q), 4); let c = b.0 + n * (b.2 * e - o); return V3(c.x, c.y, z0 + q * (b.1 + o)) }
            }, out: { p in V3(-0.7, 0.7, 0) * sgn })
        }
        mesh.mat = .rubber
        let w = V3(-0.335, 0.735, z0), ax = simd_normalize(V3(0.90, 0.42, 0)), ay = V3(-ax.y, ax.x, 0)
        let turn: [V3] = (0...28).map { let a = Float($0) / 28 * 2 * .pi; return w + ay * (sinf(a) * 0.165) + V3(0, 0, cosf(a) * 0.165) }
        mesh.tube(turn, 0.0135, seg: 7, caps: false)
        for a in [Float(0), 2.09, 4.19] { mesh.tube([w - ax * 0.03, w - ax * 0.012 + ay * (sinf(a + 0.52) * 0.155) + V3(0, 0, cosf(a + 0.52) * 0.155)], 0.008, seg: 5, caps: false) }
        mesh.tube([w - ax * 0.02, w - ax * 0.30], 0.022, seg: 8)
        // what can be seen under the car
        mesh.mat = .dark
        mesh.sheet([-2.12, -1.72, -1.0, 0.5, 1.30, 1.75].map { x in [Float(-1), 0, 1].map { V3(x, x < -1.8 ? 0.20 : x > 1.4 ? 0.300 : x > 1 ? 0.175 : 0.150, $0 * (x < -1.8 ? 0.42 : 0.60)) } }, out: { _ in V3(0, -1, 0) })
    }
    private mutating func wiper() {
        mesh.mat = .rubber
        func on(_ x: Float, _ z: Float, _ up: Float) -> V3 { V3(x, S.screen(x, abs(z)) + up * 0.9, z) - V3(up * 0.44, 0, 0) }
        // one long arm, lying along the screen's foot
        let foot = V3(-1.004, 0.793, -0.045)
        mesh.tube([foot + V3(0, -0.035, 0), foot + V3(0, 0.010, 0)], 0.016, seg: 10)
        let b = on(-0.878, 0.455, 0.024)
        mesh.tube([foot + V3(0, 0.005, 0), on(-0.955, 0.04, 0.026), on(-0.918, 0.22, 0.030), b], 0.0070, seg: 6)
        for (r, up) in [(Float(0.0050), Float(0.013)), (0.0032, 0.0055)] { mesh.tube([on(-0.915, 0.165, up), on(-0.900, 0.310, up), on(-0.878, 0.455, up), on(-0.853, 0.590, up), on(-0.826, 0.712, up)], r, seg: 5) }
    }
    private mutating func exhaust() {
        // the silencer lies across, under the tail
        mesh.mat = .steel
        mesh.tube([V3(1.885, 0.345, -0.47), V3(1.885, 0.345, -0.44), V3(1.885, 0.350, 0), V3(1.885, 0.345, 0.44), V3(1.885, 0.345, 0.47)], 0.062, seg: 14)
        let c = V3(1.90, 0.345, -0.52), d = V3(0.995, -0.04, 0), n = 16
        func ring(_ t: Float, _ r: Float) -> [V3] { (0..<n).map { let a = Float($0) / Float(n) * 2 * .pi; return c + d * t + V3(0, cosf(a) * r, sinf(a) * r) } }
        mesh.sheet([ring(-0.10, 0.022), ring(0, 0.0225), ring(0.137, 0.023), ring(0.140, 0.022)], out: { $0 - (c + d * simd_dot($0 - c, d)) }, closed: true)
        mesh.mat = .dark
        mesh.sheet([ring(0.140, 0.022), ring(0.140, 0.0195), ring(0.03, 0.0190), ring(0.02, 0.002)], out: { (c + d * simd_dot($0 - c, d)) - $0 + V3(0.01, 0, 0) }, closed: true)
    }
}

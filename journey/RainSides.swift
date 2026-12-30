// Clawper — the room beside the rainy window, for whoever has more screens. To the left the wall with a teak shelf (books, a clay pot, a brass
// kindi, a trailing pothos), a row of pegs with a small yellow raincoat and an umbrella, and a low bench with a folded blanket; to the right, close
// by, a pressed fern in a frame and a living one on the seat. All of it real geometry; what light reaches it is traced once (64_rain_sides.metal).
// Every part is only drawn on the screen that sees it, so the main screen pays nothing.
import Metal
import simd

/// The shapes, each in metres in a frame of its own (x to the right as one looks at the wall, y up, z out of the wall).
struct SidesMesh {
    /// What is drawn together, and where it is.
    struct Part { var idx = 0..<0, lo = V3(repeating: 1e9), hi = V3(repeating: -1e9) }
    private(set) var v: [RainV] = [], idx: [UInt32] = [], parts: [Part] = [], prims: [RainPrim] = [], leaves: [RainPrim] = []
    var m = matrix_identity_float4x4, id: Float = -1

    private mutating func add(_ p: V3, _ n: V3, _ mat: Float, _ uv: V2, _ z: Float = 0, _ w: Float = 0) {
        let q = m * V4(p, 1), k = m * V4(n, 0)
        v.append(RainV(pos: V4(q.x, q.y, q.z, mat), nrm: V4(k.x, k.y, k.z, id), uv: V4(uv.x, uv.y, z, w)))
    }
    mutating func part(_ make: (inout SidesMesh) -> Void) {
        var p = Part(); let i = idx.count, k = v.count
        make(&self)
        p.idx = i..<idx.count
        for q in v[k...] { let a = V3(q.pos.x, q.pos.y, q.pos.z); p.lo = simd_min(p.lo, a); p.hi = simd_max(p.hi, a) }
        parts.append(p)
    }

    /// A sheet: nu x nv patches of a surface; its normals from the neighbours (`round`: it closes on itself along u). hollow: how dark it lies there
    /// (for plants: how freely it moves), own: a number for the shader.
    mutating func sheet(_ nu: Int, _ nv: Int, mat: Float, round: Bool = false, flip: Bool = false, own: Float = 0, _ f: (Float, Float) -> (V3, V2, Float)) {
        let row = nu + 1, k = UInt32(v.count), side: Float = flip ? -1 : 1
        var p: [(V3, V2, Float)] = []; p.reserveCapacity(row * (nv + 1))
        for j in 0...nv { for i in 0...nu { p.append(f(Float(i) / Float(nu), Float(j) / Float(nv))) } }
        for j in 0...nv { for i in 0...nu {
            let l = round && i == 0 ? nu - 1 : max(i - 1, 0), r = round && i == nu ? 1 : min(i + 1, nu)
            let du = p[j * row + r].0 - p[j * row + l].0, dv = p[min(j + 1, nv) * row + i].0 - p[max(j - 1, 0) * row + i].0
            var n = simd_cross(du, dv); let len = simd_length(n)
            // (at a pole, where one side has no length: the way there)
            if len < 1e-12 { let a = p[(j == 0 ? min(2, nv) : max(nv - 2, 0)) * row + i].0; n = p[j * row + i].0 - a; n = simd_length(n) > 1e-9 ? simd_normalize(n) * side : V3(0, 1, 0) } else { n /= len }
            let q = p[j * row + i]
            add(q.0, n * side, mat, q.1, q.2, own)
        } }
        for j in 0..<UInt32(nv) { for i in 0..<UInt32(nu) { let a = k + j * UInt32(row) + i, b = a + UInt32(row); idx += [a, a + 1, b, a + 1, b + 1, b] } }
    }
    /// A box with rounded edges, its faces cut up so that the light on them can change along the way.
    mutating func block(_ lo: V3, _ hi: V3, _ r: Float, step: Float, mat: Float, uv: ((V3, V3) -> V2)? = nil) {
        let half = (hi - lo) / 2, mid = (hi + lo) / 2, inner = half - V3(repeating: r)
        func cuts(_ h: Float) -> [Float] {
            let n = max(1, Int((2 * (h - r) / step).rounded(.up)))
            return [-h, -h + r * 0.35, -h + r * 0.7] + (0...n).map { -(h - r) + 2 * (h - r) * Float($0) / Float(n) } + [h - r * 0.7, h - r * 0.35, h]
        }
        for axis in 0..<3 { for s in [Float(-1), 1] {
            let b = (axis + 1) % 3, c = (axis + 2) % 3, cb = cuts(half[b]), cc = cuts(half[c]), k = UInt32(v.count)
            for w in cc { for u in cb {
                var p = V3(); p[axis] = s * half[axis]; p[b] = u; p[c] = w
                let i = simd_clamp(p, -inner, inner), n = simd_normalize(p - i), q = i + n * r + mid
                add(q, n, mat, uv?(q, n) ?? (abs(n.y) > 0.7 ? V2(q.x, q.z) : abs(n.x) > 0.7 ? V2(q.z, q.y) : V2(q.x, q.y)))
            } }
            let row = UInt32(cb.count)
            for j in 0..<UInt32(cc.count - 1) { for i in 0..<(row - 1) { let a = k + j * row + i; idx += [a, a + 1, a + row, a + 1, a + row + 1, a + row] } }
        } }
    }
    /// Turned on a lathe, from (radius, height) points, which are joined by a smooth curve.
    mutating func lathe(_ at: V3, _ prof: [V2], seg: Int, fine: Int = 3, mat: Float, hollow: (Float) -> Float = { _ in 0 }) {
        let n = (prof.count - 1) * fine
        func p(_ t: Float) -> V2 {
            let x = t * Float(prof.count - 1), i = min(Int(x), prof.count - 2), f = x - Float(i)
            let a = prof[max(i - 1, 0)], b = prof[i], c = prof[i + 1], d = prof[min(i + 2, prof.count - 1)]
            let u = b * 2 + (c - a) * f, w = (a * 2 - b * 5 + c * 4 - d) * f * f, z = (b * 3 - a - c * 3 + d) * f * f * f
            return simd_max((u + w + z) * 0.5, V2(0, -9))
        }
        sheet(seg, n, mat: mat, round: true, flip: true) { u, t in let q = p(t), a = u * 2 * .pi; return (at + V3(q.x * cosf(a), q.y, q.x * sinf(a)), mat == SidesRoom.teak ? V2(q.y, 0.20 + a * 0.02) : V2(a * 0.05, q.y), hollow(t)) }
    }
    /// A round bar along a line of points. out: how thick it is there (0…1 along it), wide: how much wider than deep.
    mutating func tube(_ pts: [V3], sides: Int, mat: Float, wide: V2 = V2(1, 1), up: V3 = V3(0, 0, 1), loose: ((Float) -> Float)? = nil, own: Float = 0, bend: ((Float, Float) -> Float)? = nil, _ out: (Float) -> Float) {
        let n = pts.count - 1; var run: [Float] = [0], frame: [(V3, V3)] = [], side = V3()
        for i in 0...n {
            let d = simd_normalize(pts[min(i + 1, n)] - pts[max(i - 1, 0)])
            // (carried along without twisting)
            side = i == 0 ? simd_normalize(simd_cross(d, abs(simd_dot(d, up)) < 0.95 ? up : V3(1, 0, 0))) : simd_normalize(side - d * simd_dot(side, d))
            frame.append((side, simd_cross(side, d)))
            if i > 0 { run.append(run[i - 1] + simd_distance(pts[i], pts[i - 1])) }
        }
        sheet(sides, n, mat: mat, round: true, flip: true, own: own) { u, t in
            let i = min(n, Int((t * Float(n)).rounded())), a = u * 2 * .pi, r = out(t) * (1 + (bend?(a, t) ?? 0)), (x, y) = frame[i]
            return (pts[i] + x * (cosf(a) * r * wide.x) + y * (sinf(a) * r * wide.y), mat == SidesRoom.teak ? V2(run[i], 0.20 + u * 0.10) : V2(run[i], u), loose?(t) ?? 0)
        }
    }
    static func curve(_ n: Int, _ f: (Float) -> V3) -> [V3] { (0...n).map { f(Float($0) / Float(n)) } }

    // ---- simple stand-ins, for tracing shadows
    mutating func solid(_ lo: V3, _ hi: V3, _ colour: V3) {
        let a = m * V4(lo, 1), b = m * V4(hi, 1), c = (a + b) / 2, h = simd_abs(b - a) / 2
        prims.append(RainPrim(a: V4(c.x, c.y, c.z, 0), b: V4(h.x, h.y, h.z, id), c: V4(colour, 0)))
    }
    mutating func bulge(_ at: V3, _ r: V3, _ colour: V3) {
        let c = m * V4(at, 1), h = simd_abs(m * V4(r, 0)); prims.append(RainPrim(a: V4(c.x, c.y, c.z, 0), b: V4(h.x, h.y, h.z, id), c: V4(colour, 3)))
    }
    mutating func cone(_ at: V3, low: Float, high: Float, _ tall: Float, _ colour: V3) {
        let c = m * V4(at, 1); prims.append(RainPrim(a: V4(c.x, c.y, c.z, 0), b: V4(low, high, tall, id), c: V4(colour, 1)))
    }
    /// A leaf, for the same purpose: thin the way it faces.
    mutating func thin(_ at: V3, _ r: V3) {
        let c = m * V4(at, 1), h = simd_abs(m * V4(r, 0)); leaves.append(RainPrim(a: V4(c.x, c.y, c.z, 0), b: V4(h.x, h.y, h.z, id), c: V4(0.06, 0.12, 0.04, 3)))
    }
    /// Things that stand together: a ray that misses the box round them tries none of them.
    mutating func together(_ make: (inout SidesMesh) -> Void) {
        let k = prims.count
        prims.append(RainPrim()); make(&self)
        prims[k] = SidesMesh.box(prims[(k + 1)...])
    }
    private static func box(_ of: ArraySlice<RainPrim>) -> RainPrim {
        var lo = V3(repeating: 1e9), hi = V3(repeating: -1e9)
        for q in of where q.c.w < 8 {
            let c = V3(q.a.x, q.a.y, q.a.z), upright = q.c.w == 1, r = max(q.b.x, q.b.y), h = upright ? V3(r, 0, r) : V3(q.b.x, q.b.y, q.b.z)
            lo = simd_min(lo, c - h); hi = simd_max(hi, c + h + (upright ? V3(0, q.b.z, 0) : V3()))
        }
        return RainPrim(a: V4((lo + hi) / 2, 0), b: V4((hi - lo) / 2, -9), c: V4(Float(of.count), 0, 0, 9))
    }
    mutating func takeSolids() -> [RainPrim] {
        defer { prims = []; leaves = [] }
        return prims + [SidesMesh.box(leaves[...])] + leaves
    }
}

struct SidesRoom {
    // the materials (= in 64_rain_sides.metal)
    static let teak: Float = 0, plaster: Float = 1, cloth: Float = 2, pages: Float = 3, clay: Float = 4, brass: Float = 5, leaf: Float = 6, stem: Float = 7, coat: Float = 8, umbrella: Float = 9, cane: Float = 10,
               wool: Float = 11, soil: Float = 12, paper: Float = 13, pressed: Float = 14, cord: Float = 15, lining: Float = 16, floor: Float = 17, drop: Float = 18
    /// the left wall, the top of its bench and how far that comes out (the same numbers are at the top of 64_rain_sides.metal)
    static let wall: Float = -2.3, bench: Float = -0.50, benchDeep: Float = 0.46
    /// the part of a mesh that is the wall itself
    enum Part: Int, CaseIterable { case leftWall, left, rightWall, right, far }

    private(set) var mesh = SidesMesh()
    private(set) var leftPrims: [RainPrim] = [], rightPrims: [RainPrim] = [], houseLeft = 0, houseRight = 0
    private(set) var seam = 0                  // the corners from here on are lit by what stands to the right
    private var rng = Rng(0x51DE)

    init() {
        let wood = V3(0.2, 0.11, 0.06), lime = V3(0.5, 0.43, 0.35), D = RainRoom.deep, W = RainRoom.wide
        // the house, as far as it stands in the light's way
        func house(_ s: inout SidesMesh) {
            s.id = -1
            s.solid(V3(-2.6, -1.4, 0), V3(-W, 3.2, D), lime); s.solid(V3(W, -1.4, 0), V3(2.4, 3.2, D), lime)
            s.solid(V3(-W, RainRoom.high, 0), V3(W, 3.2, D), lime); s.solid(V3(-1.6, -1.3, 0), V3(1.6, 0, RainRoom.seatZ), wood)
        }
        var all = SidesMesh()
        house(&all); all.solid(V3(-2.6, -1.4, 0), V3(-1.6, 3.2, D + 0.05), lime); houseLeft = all.prims.count
        all.part { s in
            s.sheet(8, 8, mat: SidesRoom.plaster, flip: true) { u, v in let p = V3(SidesRoom.wall, -1.4 + 4.6 * v, D + 0.02 + 5.2 * u); return (p, V2(p.z, p.y), 0) }
            s.block(V3(-2.6, -1.4, 0), V3(-1.60, 3.2, D + 0.05), 0.03, step: 0.07, mat: SidesRoom.plaster)
        }
        let L = M4(columns: (V4(0, 0, -1, 0), V4(0, 1, 0, 0), V4(1, 0, 0, 0), V4(SidesRoom.wall, 0, 1.44, 1)))
        all.part { s in
            s.m = L
            lowBench(&s); blanket(&s, L)
            s.together { shelf(&$0, L) }
            s.together { pegs(&$0, L) }
            s.m = matrix_identity_float4x4; s.id = -1
        }
        leftPrims = all.takeSolids(); seam = all.v.count
        house(&all); houseRight = all.prims.count
        all.part { s in
            s.block(V3(W, -0.04, 0), V3(2.4, RainRoom.high + 0.6, D), 0.028, step: 0.05, mat: SidesRoom.plaster)
            s.block(V3(1.60, -1.4, 0), V3(3.4, 3.2, D + 0.05), 0.03, step: 0.16, mat: SidesRoom.plaster)
            s.block(V3(3.1, -1.4, 0.2), V3(3.72, 3.2, 6), 0.03, step: 0.16, mat: SidesRoom.plaster)
        }
        all.part { s in frame(&s); s.together { fern(&$0) }; s.m = matrix_identity_float4x4; s.id = -1 }
        all.part { s in
            s.block(V3(-3, -1.5, 5.6), V3(4, 3.2, 5.9), 0.03, step: 0.40, mat: SidesRoom.plaster)
            s.block(V3(-3, -1.5, 0.3), V3(4, -1.3, 5.9), 0.03, step: 0.40, mat: SidesRoom.floor) { q, _ in V2(q.z * 0.5, q.x * 0.5) }
        }
        rightPrims = all.takeSolids(); mesh = all
    }

    // ------------------------------------------------------------------ left: the bench, the shelf and what stands on it
    private func lowBench(_ s: inout SidesMesh) {
        let y = SidesRoom.bench, d = SidesRoom.benchDeep, lo: Float = -2.3, hi: Float = 0.925, T = SidesRoom.teak
        s.id = 30
        s.block(V3(lo, y - 0.036, 0), V3(hi, y, d), 0.010, step: 0.04, mat: T) { q, n in V2(q.x * 0.7 + 1.65, abs(n.y) > 0.5 ? q.z * 0.72 + 0.02 : 0.50 + q.y) }
        s.block(V3(lo, -1.3, 0), V3(hi - 0.02, y - 0.036, d - 0.045), 0.004, step: 0.06, mat: T) { q, _ in V2(q.y * 0.9 + 2, q.x * 0.8) }
        s.block(V3(lo, y - 0.115, d - 0.05), V3(hi - 0.02, y - 0.036, d - 0.022), 0.005, step: 0.05, mat: T) { q, _ in V2(q.x * 0.7 + 1.62, 0.21 + q.y * 0.9 + q.z) }
        var x = hi - 0.02
        while x > lo { s.block(V3(x - 0.075, -1.3, d - 0.05), V3(x, y - 0.115, d - 0.022), 0.005, step: 0.05, mat: T) { q, _ in V2(q.y + x * 3, 0.09 + (q.x - x) * 0.9 + q.z) }; x -= 0.62 }
        s.solid(V3(lo, -1.3, 0), V3(hi, y, d), V3(0.2, 0.11, 0.06))
    }
    static let shelfTop: Float = 0.300
    private mutating func shelf(_ s: inout SidesMesh, _ L: M4) {
        let y = SidesRoom.shelfTop, T = SidesRoom.teak
        s.id = 31
        s.block(V3(-0.60, y - 0.034, 0.0), V3(0.60, y, 0.235), 0.006, step: 0.014, mat: T) { q, n in V2(q.x * 0.9 + 1.7, abs(n.y) > 0.5 ? 0.19 + q.z * 0.7 : 0.30 + q.y * 0.5) }
        s.solid(V3(-0.60, y - 0.034, 0), V3(0.60, y, 0.235), V3(0.2, 0.11, 0.06))
        // carved brackets: an upright, an arm, and a curved brace between them
        for x in [Float(-0.40), 0.40] {
            let w: Float = 0.015, top = y - 0.034
            s.block(V3(x - w, top - 0.200, 0), V3(x + w, top, 0.022), 0.004, step: 0.02, mat: T) { q, _ in V2(q.y + x, 0.27 + q.x + q.z) }
            s.block(V3(x - w, top - 0.022, 0.020), V3(x + w, top, 0.200), 0.004, step: 0.02, mat: T) { q, _ in V2(q.z + x, 0.36 + q.x + q.y) }
            let brace = SidesMesh.curve(22) { t in let a = t * .pi / 2; return V3(x, top - 0.180 + 0.166 * (1 - cosf(a)) + 0.010 * sinf(a * 2), 0.014 + 0.170 * sinf(a)) }
            // (a flat bar with soft edges)
            s.tube(brace, sides: 20, mat: T, up: V3(1, 0, 0), bend: { a, _ in 1 / powf(powf(abs(cosf(a)), 6) + powf(abs(sinf(a)), 6), 1 / 6) - 1 }) { t in 0.0105 + 0.003 * sinf(t * .pi) }
            s.solid(V3(x - w, top - 0.2, 0), V3(x + w, top, 0.05), V3(0.2, 0.11, 0.06))
        }
        s.together { books(&$0, L) }
        clayPot(&s, L)
        kindi(&s, L)
        pothos(&s, L)
        s.m = L
    }
    private func book(_ s: inout SidesMesh, _ m: M4, _ h: V3, id: Float, lying: Bool = false) {
        // standing: x how thick, y how tall, z how deep, its spine toward us
        let t: Float = 0.0022, keep = s.m
        s.m = m; s.id = id
        func cloth(_ q: V3, _ n: V3) -> V2 { V2(q.z + q.x * 0.7, q.y) }
        for k in [Float(-1), 1] { s.block(V3(k > 0 ? h.x - 2 * t : -h.x, -h.y, -h.z), V3(k > 0 ? h.x : -h.x + 2 * t, h.y, h.z - 0.002), 0.0012, step: 0.03, mat: SidesRoom.cloth, uv: cloth) }
        s.sheet(20, 12, mat: SidesRoom.cloth, flip: false) { u, v in        // a rounded back
            let a = (u - 0.5) * .pi, x = sinf(a) * h.x, z = h.z - 0.006 + 0.0095 * powf(max(cosf(a), 0), 0.6), y = (v * 2 - 1) * h.y
            return (V3(x, y, z), V2(6 + x, v), 0)
        }
        s.block(V3(-h.x + 2 * t, -h.y + 0.003, -h.z + 0.005), V3(h.x - 2 * t, h.y - 0.003, h.z - 0.004), 0.001, step: 0.03, mat: SidesRoom.pages) { q, _ in V2(q.z + q.y, q.x) }
        s.sheet(8, 2, mat: SidesRoom.pages) { u, v in V3.top(h, u, v) }
        s.m = keep
        let c = (keep.inverse * m) * V4(0, 0, 0, 1), e = lying ? V3(h.y, h.x, h.z) : h
        s.solid(V3(c.x, c.y, c.z) - e, V3(c.x, c.y, c.z) + e, V3(0.18, 0.12, 0.09))
    }
    private func books(_ s: inout SidesMesh, _ L: M4) {
        let y = SidesRoom.shelfTop
        var x: Float = -0.545
        let row: [(Float, Float, Float, Float)] = [(0.0150, 0.112, 0.074, 16), (0.0205, 0.098, 0.068, 13), (0.0115, 0.120, 0.078, 11), (0.0170, 0.105, 0.070, 15), (0.0130, 0.093, 0.064, 12), (0.0190, 0.110, 0.072, 17)]
        for (i, (t, h, d, id)) in row.enumerated() {
            x += t
            book(&s, L * translation(V3(x, y + h, 0.030 + d + 0.007 * Float(i % 3))) * rotY(0.02 * Float(i % 2)), V3(t, h, d), id: id)
            x += t + 0.0008
        }
        let lean: Float = 0.21, h: Float = 0.100
        book(&s, L * translation(V3(x + 0.010 + h * sinf(lean) + 0.012 * cosf(lean), y + h * cosf(lean) + 0.012 * sinf(lean), 0.102)) * rotZ(lean), V3(0.012, h, 0.066), id: 18)
    }
    private func clayPot(_ s: inout SidesMesh, _ L: M4) {
        // a water pot, thrown on a wheel and burnt in an open fire
        let o = V3(-0.110, SidesRoom.shelfTop, 0.122)
        s.id = 32
        s.lathe(o, [V2(0, 0.0004), V2(0.040, 0.0004), V2(0.058, 0.005), V2(0.082, 0.028), V2(0.096, 0.062), V2(0.093, 0.098), V2(0.074, 0.128), V2(0.052, 0.143), V2(0.044, 0.153), V2(0.046, 0.163), V2(0.058, 0.172), V2(0.0635, 0.177),
                    V2(0.0620, 0.182), V2(0.054, 0.179), V2(0.042, 0.168), V2(0.037, 0.154), V2(0.045, 0.138)], seg: 96, mat: SidesRoom.clay) { t in smooth(0.84, 0.97, t) }
        s.bulge(o + V3(0, 0.072, 0), V3(0.093, 0.072, 0.093), V3(0.30, 0.13, 0.07)); s.cone(o + V3(0, 0.13, 0), low: 0.050, high: 0.060, 0.050, V3(0.30, 0.13, 0.07))
    }
    private func kindi(_ s: inout SidesMesh, _ L: M4) {
        // the spouted brass pot of a Kerala house
        let o = V3(0.115, SidesRoom.shelfTop, 0.118)
        s.id = 33
        s.lathe(o, [V2(0, 0.0005), V2(0.030, 0.0005), V2(0.0385, 0.002), V2(0.0395, 0.007), V2(0.033, 0.013), V2(0.026, 0.019), V2(0.034, 0.028), V2(0.054, 0.040), V2(0.0640, 0.058), V2(0.0600, 0.077), V2(0.043, 0.092), V2(0.0265, 0.102),
                    V2(0.0210, 0.114), V2(0.0205, 0.128), V2(0.026, 0.142), V2(0.040, 0.153), V2(0.0475, 0.158), V2(0.0475, 0.1615), V2(0.041, 0.1605), V2(0.028, 0.150), V2(0.018, 0.136)], seg: 96, mat: SidesRoom.brass) { t in smooth(0.90, 1.0, t) }
        for (r, y) in [(Float(0.0232), Float(0.107)), (0.0628, 0.0585)] { s.tube(SidesMesh.curve(64) { t in o + V3(cosf(t * 2 * .pi) * r, y, sinf(t * 2 * .pi) * r) }, sides: 10, mat: SidesRoom.brass) { _ in 0.0021 } }
        let spout = SidesMesh.curve(26) { t in o + V3(-0.050 - 0.068 * t + 0.010 * sinf(t * .pi), 0.052 + 0.086 * powf(t, 1.35), 0.020 + 0.018 * t) }
        s.tube(spout, sides: 20, mat: SidesRoom.brass) { t in t > 0.985 ? 0.0052 : 0.0145 - 0.0085 * powf(t, 0.55) + 0.0022 * smooth(0.90, 0.97, t) }
        s.bulge(o + V3(0, 0.058, 0), V3(0.062, 0.036, 0.062), V3(0.35, 0.2, 0.07)); s.cone(o, low: 0.037, high: 0.030, 0.028, V3(0.35, 0.2, 0.07)); s.cone(o + V3(0, 0.085, 0), low: 0.024, high: 0.044, 0.076, V3(0.35, 0.2, 0.07))
    }

    // ------------------------------------------------------------------ plants
    /// One heart-shaped leaf: where its stalk ends, the way it points, the way its face looks.
    private mutating func heart(_ s: inout SidesMesh, _ at: V3, _ way: V3, _ face: V3, _ size: Float, loose: Float, own: Float) {
        let d = simd_normalize(way), r = simd_normalize(simd_cross(d, face)), n = simd_cross(r, d), droop = rng.range(0.10, 0.30), fold = rng.range(0.10, 0.22), twist = rng.range(-0.12, 0.12), keep = s.id
        s.id = 100 + Float(s.leaves.count); defer { s.id = keep }
        let half = simd_abs(d) * 0.44 + simd_abs(r) * 0.36 + simd_abs(n) * 0.05; s.thin(at + d * (size * 0.42) - n * (size * 0.05), half * size)
        s.sheet(8, 15, mat: SidesRoom.leaf, own: own) { u, t in
            let x = u * 2 - 1, k = t * Float(SidesRoom.outline.count - 1), i = min(Int(k), SidesRoom.outline.count - 2), f = k - Float(i), o = SidesRoom.outline
            let q0 = o[max(i - 1, 0)], q1 = o[i], q2 = o[i + 1], q3 = o[min(i + 2, o.count - 1)]
            let e = (q1 * 2 + (q2 - q0) * f + (q0 * 2 - q1 * 5 + q2 * 4 - q3) * f * f + (q1 * 3 - q0 - q2 * 3 + q3) * f * f * f) * 0.5
            // from the rib in the middle out to the edge
            let w = e.x * abs(x), y = mixf(powf(t, 1.25), e.y, abs(x)), z = fold * w * (1.2 - w) - droop * y * abs(y) + twist * x * e.x + 0.014 * sinf(y * 8 + x * 2) * abs(x)
            return (at + (d * y + r * (w * (x < 0 ? -1 : 1)) + n * z) * size, V2(x * e.x * 2, y), loose)
        }
    }
    /// half a heart, from its notch round to its tip: across, along
    static let outline: [V2] = [V2(0, 0), V2(0.09, -0.085), V2(0.22, -0.115), V2(0.35, -0.070), V2(0.435, 0.040), V2(0.455, 0.180), V2(0.415, 0.340), V2(0.325, 0.510), V2(0.215, 0.670), V2(0.115, 0.810), V2(0.045, 0.920), V2(0, 1.0)]
    private mutating func pothos(_ s: inout SidesMesh, _ L: M4) {
        let o = V3(0.425, SidesRoom.shelfTop, 0.130)
        s.id = 34
        s.lathe(o, [V2(0, 0.0004), V2(0.044, 0.0004), V2(0.047, 0.003), V2(0.0535, 0.050), V2(0.0585, 0.082), V2(0.0600, 0.0835), V2(0.0650, 0.0850), V2(0.0665, 0.0880), V2(0.0668, 0.1060), V2(0.0655, 0.1085), V2(0.0615, 0.1085), V2(0.0595, 0.1050), V2(0.0580, 0.092)],
                seg: 72, mat: SidesRoom.clay) { t in smooth(0.93, 1.0, t) }
        s.lathe(o + V3(0, 0.094, 0), [V2(0.0590, 0), V2(0.040, 0.003), V2(0, 0.006)], seg: 24, mat: SidesRoom.soil) { _ in 0.4 }
        s.cone(o, low: 0.046, high: 0.066, 0.108, V3(0.30, 0.13, 0.07))
        let rim = o + V3(0, 0.100, 0)
        // the bush on top
        for i in 0..<15 {
            let a = Float(i) * 2.39996, out = 0.030 + 0.055 * sqrtf(Float(i) / 15), dir = V3(cosf(a), 0, sinf(a) * 0.75), high = 0.115 - 0.75 * out + rng.range(-0.012, 0.012)
            let tip = rim + dir * out + V3(0, high, 0), own = rng.next()
            s.tube(SidesMesh.curve(8) { t in rim + dir * (0.014 + (out - 0.014) * t * t) + V3(0, high * (1 - (1 - t) * (1 - t)), 0) }, sides: 6, mat: SidesRoom.stem, loose: { 0.12 * $0 * $0 }, own: own) { _ in 0.0016 }
            heart(&s, tip, dir * 0.8 + V3(0, -0.20 - 5 * out, 0.10), V3(dir.x * 0.4, 0.9, 0.55), rng.range(0.058, 0.080), loose: 0.12, own: own)
        }
        // and the long shoots, over the edge of the shelf and down
        for (k, (x0, long, at)) in [(Float(0.050), Float(0.60), Float(0.075)), (0.005, 0.44, 0.112), (-0.050, 0.30, 0.096), (0.085, 0.27, 0.055)].enumerated() {
            let from = rim + V3(x0 * 0.5, 0, 0.045), lip = V3(o.x + x0, SidesRoom.shelfTop + 0.050, 0.235 + 0.022), own = Float(k) * 0.23
            func way(_ u: Float) -> V3 {        // u: metres along it
                if u < 0.09 { let t = u / 0.09; return from + (lip - from) * t + V3(0, 0.030 * sinf(t * .pi), 0) }
                let t = u - 0.09; return lip + V3(0.020 * sinf(t * 9 + Float(k) * 2) + 0.03 * x0 * t, -t, -at * smooth(0.02, 0.40, t) + 0.010 * sinf(t * 13 + Float(k)))
            }
            let all = 0.09 + long, n = Int(all / 0.012)
            func free(_ u: Float) -> Float { let t = max(0, u - 0.09); return t * t / 0.36 * 1.0 + t * 0.25 }
            s.tube(SidesMesh.curve(n) { way($0 * all) }, sides: 7, mat: SidesRoom.stem, loose: { free($0 * all) }, own: own) { 0.0021 - 0.0008 * $0 }
            var u: Float = 0.05, side: Float = k % 2 == 0 ? 1 : -1
            while u < all {
                let p = way(u), f = u / all, e = p + V3(side * 0.020, 0.006, 0.016), tone = rng.next(), size = (0.076 - 0.034 * f) * rng.range(0.88, 1.12), l = free(u)
                s.tube(SidesMesh.curve(5) { t in p + (e - p) * t + V3(0, 0.006 * sinf(t * .pi), 0) }, sides: 5, mat: SidesRoom.stem, loose: { _ in l }, own: tone) { _ in 0.0012 }
                heart(&s, e, V3(side * rng.range(0.45, 0.85), -0.85, 0.22), V3(side * 0.30, 0.45, 1), size, loose: l * 1.08, own: tone)
                side = -side; u += 0.044 + 0.012 * f
            }
            heart(&s, way(all), V3(0.1, -1, 0.15), V3(0, 0.3, 1), 0.030, loose: free(all), own: 0.95)
        }
    }

    // ------------------------------------------------------------------ the pegs, the raincoat and the umbrella
    /// where water drips from the coat and from the umbrella (= SIDES_DRIP in the shaders, there in the room)
    static let drips = [V3(-0.962, -0.058, 0.098), V3(-0.770, -0.323, 0.052)]
    static let peg = V2(-1.055, 0.400), hook = V2(-0.800, 0.400)
    private mutating func pegs(_ s: inout SidesMesh, _ L: M4) {
        let y = SidesRoom.peg.y, T = SidesRoom.teak
        s.id = 36
        s.block(V3(-1.21, y - 0.036, 0), V3(-0.70, y + 0.036, 0.020), 0.006, step: 0.02, mat: T) { q, _ in V2(q.x + 3.1, 0.62 + q.y * 0.9 + q.z) }
        s.solid(V3(-1.21, y - 0.036, 0), V3(-0.70, y + 0.036, 0.020), V3(0.2, 0.11, 0.06))
        for p in [SidesRoom.peg, SidesRoom.hook] {
            // turned: a waist, and a round head that keeps things on it
            let keep = s.m; s.m = L * translation(V3(p.x, p.y, 0.018)) * rotX(.pi / 2 - 0.16)
            s.lathe(V3(), [V2(0.0160, 0), V2(0.0165, 0.005), V2(0.0110, 0.012), V2(0.0085, 0.030), V2(0.0090, 0.052), V2(0.0130, 0.060), V2(0.0150, 0.068), V2(0.0125, 0.077), V2(0, 0.080)], seg: 28, mat: T)
            s.m = keep
        }
        s.together { raincoat(&$0, L) }
        umbrella(&s, L); s.m = L
        for k in 0..<2 {            // the water that still runs off them (it falls in sides_vs)
            s.sheet(12, 10, mat: SidesRoom.drop, round: true, flip: true, own: Float(k)) { u, t in let a = u * 2 * .pi, b = t * .pi; return (SidesRoom.drips[k] + V3(sinf(b) * cosf(a), cosf(b), sinf(b) * sinf(a)) * 0.0030, V2(cosf(b), 0), 0) }
        }
    }
    private func raincoat(_ s: inout SidesMesh, _ L: M4) {
        s.m = L * translation(V3(SidesRoom.peg.x, SidesRoom.peg.y + 0.004, 0.012)); s.id = 37
        let M = SidesRoom.coat, dark = SidesRoom.lining
        func sp(_ x: Float, _ k: Float) -> Float { x < 0 ? -powf(-x, k) : powf(x, k) }
        func folds(_ a: Float, _ v: Float) -> Float { 0.42 * sinf(a * 6 + 0.9) + 0.36 * sinf(a * 11 + 3.1 + v * 0.8) + 0.22 * sinf(a * 17 + 1.0 - v) }
        /// the coat's cloth: a (0 the back, .pi the front) round it, v from the collar (0) to the hem (1), lift: above it
        func cloth(_ a: Float, _ v: Float, _ lift: Float = 0) -> V3 {
            let w = 0.056 + 0.070 * smooth(-0.02, 0.17, v) + 0.052 * v, d = 0.026 + 0.020 * smooth(0, 0.3, v) + 0.012 * v
            let deep = 0.006 + 0.085 * v * v + 0.030 * v, fold = folds(a, v)
            let r = 1 + deep * fold, x = sp(sinf(a), 0.86) * (w * r + lift), z = d - sp(cosf(a), 0.80) * (d * (r + deep * fold * 1.4) + lift)
            return V3(x + 0.004 * v * sinf(v * 4), -0.158 - 0.300 * v + 0.0055 * v * sinf(a * 4 + 1), max(z, 0.002 + lift))
        }
        // outside, round the hem, and a little way up inside
        s.sheet(120, 52, mat: M, round: true) { u, t in
            let a = u * 2 * .pi
            if t <= 0.8 { let v = t / 0.8; return (cloth(a, v), V2(a * 0.055, v * 0.30), 0.25 * smooth(0.12, 0, v) + 0.42 * v * smooth(0.25, -0.8, folds(a, v))) }
            let k = (t - 0.8) / 0.2, e = min(k / 0.3, 1), b = e * .pi, up = max(k - 0.3, 0) / 0.7
            return (cloth(a, 1 - 0.3 * up, -0.0016 + 0.0016 * cosf(b)) - V3(0, 0.0018 * sinf(b), 0), V2(a * 0.055, 0.31), 0.55 * smooth(0.5, 1, e) + 0.4 * up)
        }
        // what lies on it: the strip over the fastening, two pockets with flaps
        func patch(_ x: ClosedRange<Float>, _ v: ClosedRange<Float>, _ thick: Float, round corner: Float, bow: Float = 0) {
            s.sheet(26, 26, mat: M, flip: true, own: 1) { p, q in
                // (the last steps go down to the coat)
                func edge(_ t: Float) -> (Float, Float) { let k = min(t, 1 - t) * 26; return k < 2.5 ? (t < 0.5 ? 0 : 1, min(k / 2.5, 1)) : ((t * 26 - 2.5) / 21, 1) }
                let (eu, hu) = edge(p), (ev, hv) = edge(q), h = min(sqrtf(hu * (2 - hu)), sqrtf(hv * (2 - hv)))
                var a = mixf(x.lowerBound, x.upperBound, eu); let y = mixf(v.lowerBound, v.upperBound, ev), mid = (x.lowerBound + x.upperBound) / 2
                a = mid + (a - mid) * (1 - corner * powf(abs(ev * 2 - 1), 8))
                return (cloth(.pi - a, y + bow * (1 - powf(eu * 2 - 1, 2)) * ev, thick * h - 0.0006), V2(eu * (x.upperBound - x.lowerBound) * 0.12, ev * (v.upperBound - v.lowerBound) * 0.3), 0.38 * (1 - h))
            }
        }
        patch(-0.13...0.11, 0.015...0.975, 0.0034, round: 0)
        for side in [Float(-1), 1] {
            let a = side < 0 ? -1.02...(-0.42) : Float(0.40)...1.00
            patch(a, 0.555...0.830, 0.0028, round: 0.10); patch((a.lowerBound - 0.03)...(a.upperBound + 0.03), 0.520...0.625, 0.0058, round: 0.12, bow: 0.03)
        }
        let keep = s.m
        for v in [Float(0.10), 0.34, 0.58] {
            let p = cloth(.pi + 0.01, v, 0.0036); s.m = keep * translation(p) * rotX(.pi / 2)
            s.lathe(V3(), [V2(0.0078, 0), V2(0.0086, 0.0016), V2(0.0078, 0.0034), V2(0.0056, 0.0030), V2(0, 0.0024)], seg: 24, mat: SidesRoom.cane)
        }
        s.m = keep
        // the sleeves hang down a little apart from it
        for side in [Float(-1), 1] {
            let arm = SidesMesh.curve(30) { t in V3(side * (0.066 + 0.112 * powf(t, 0.72) + 0.005 * sinf(t * 5)), -0.189 - 0.166 * t, 0.036 + 0.020 * t) }
            func wide(_ t: Float) -> Float { 0.0365 - 0.018 * powf(1 - t, 5) + 0.002 * t }
            s.tube(arm, sides: 32, mat: M, wide: V2(1, 0.86), loose: { 0.30 * smooth(0.40, 0.16, $0) * smooth(0.02, 0.16, $0) }, bend: { a, t in 0.055 * sinf(t * 15 + sinf(a) * 1.6 + side) * (1 - 0.5 * t) + 0.03 * sinf(a * 3 + t * 4) }) { wide($0) }
            // the cuff, turned up, and the dark inside it
            let end = arm[30], d = simd_normalize(end - arm[28])
            s.tube((0...10).map { end + d * (0.0015 - 0.026 * (1 - Float($0) / 10)) }, sides: 32, mat: M, wide: V2(1, 0.86), own: 1) { t in wide(1) * 1.02 + 0.0030 * sqrtf(max(0, sinf(t * .pi))) }
            s.tube((0...6).map { end + d * (0.0010 - 0.030 * Float($0) / 6) }, sides: 28, mat: dark, wide: V2(1, 0.86), loose: { 0.3 + 0.7 * $0 }) { t in wide(1) * (0.985 - 0.9 * smooth(0.8, 1, t)) }
        }
        // the hood, up and empty
        let c = V3(0, -0.090, 0.046), R = V3(0.071, 0.080, 0.050), th0: Float = 0.92
        func hood(_ ph: Float, _ t: Float, _ k: Float) -> V3 {
            let th = th0 + (.pi - th0) * t, st = sinf(th), up = max(sinf(ph), 0)
            var p = V3(R.x * st * cosf(ph), R.y * st * sinf(ph), R.z * cosf(th)) * k
            p.y += 0.010 * powf(up, 6) * st - 0.006 * (1 - t) * up                       // a small peak, and it nods forward
            p.x *= 1 - 0.10 * powf(max(-sinf(ph), 0), 2); p *= 1 + 0.018 * sinf(ph * 5 + t * 3) * sinf(t * .pi)
            return V3(c.x + p.x, c.y + p.y, max(c.z + p.z, 0.003))
        }
        s.sheet(64, 24, mat: M, round: true, flip: true) { u, t in (hood(u * 2 * .pi, t, 1), V2(u * 0.4, t * 0.12), 0) }
        s.sheet(48, 16, mat: dark, round: true) { u, t in (hood(u * 2 * .pi, t, 0.955) + V3(0, 0, 0.004 * t), V2(u * 0.4, t * 0.12), 0.25 + 0.65 * smooth(0, 0.35, t)) }
        s.tube(SidesMesh.curve(72) { hood($0 * 2 * .pi, 0.0, 0.980) }, sides: 10, mat: M, own: 1) { _ in 0.0043 }
        // its collar, and the loop it hangs by
        s.tube(SidesMesh.curve(60) { t in let q = cloth(t * 2 * .pi, 0.012); return V3(q.x, q.y + 0.004, q.z) }, sides: 10, mat: M, own: 1) { _ in 0.0052 }
        s.tube(SidesMesh.curve(24) { t in let a = t * 2 * .pi; return V3(0.010 * sinf(a), -0.004 + 0.018 * cosf(a), 0.030) }, sides: 8, mat: SidesRoom.cord) { _ in 0.0017 }
        let yellow = V3(0.5, 0.33, 0.07)
        s.bulge(c, V3(0.066, 0.078, 0.044), yellow); s.bulge(V3(0, -0.262, 0.042), V3(0.135, 0.112, 0.044), yellow); s.bulge(V3(0, -0.385, 0.046), V3(0.176, 0.098, 0.050), yellow)
        s.solid(V3(-0.150, -0.452, 0.004), V3(0.150, -0.385, 0.076), yellow)
        for k in [Float(-1), 1] { s.bulge(V3(k * 0.140, -0.285, 0.046), V3(0.048, 0.086, 0.031), yellow) }
    }
    private func umbrella(_ s: inout SidesMesh, _ L: M4) {
        s.m = L * translation(V3(SidesRoom.hook.x + 0.030, SidesRoom.hook.y - 0.012, 0.052)); s.id = 38
        // a bent cane, hung over the peg
        let bow: Float = 0.030, cane = SidesMesh.curve(48) { t in
            let u = t * 0.262
            if u < 0.040 { return V3(-2 * bow, -0.040 + u, 0) }
            if u < 0.040 + .pi * bow { let a = (u - 0.040) / bow; return V3(-bow - bow * cosf(a), bow * sinf(a), 0) }
            return V3(0, -(u - 0.040 - .pi * bow), 0)
        }
        s.tube(cane, sides: 20, mat: SidesRoom.cane, bend: { _, t in 0.10 * expf(-powf((t * 9).truncatingRemainder(dividingBy: 1) - 0.5, 2) * 160) }) { t in 0.0092 * (t < 0.02 ? sqrtf(max(t / 0.02, 0.02)) : 1) }
        let y0: Float = -0.134, y1: Float = -0.655
        s.lathe(V3(0, y0 - 0.004, 0), [V2(0.0092, 0.012), V2(0.0112, 0.010), V2(0.0112, -0.004), V2(0.0060, -0.008)], seg: 24, mat: SidesRoom.brass)
        // the cloth, rolled up: eight folds laid round the stick
        s.sheet(112, 72, mat: SidesRoom.umbrella, round: true, flip: false) { u, t in
            let a = u * 2 * .pi, y = mixf(y0 - 0.012, y1, t), body = mixf(0.021, 0.0305, smooth(0, 0.14, t)) * (1 - 0.70 * powf(t, 1.25)), waist = 1 - 0.20 * expf(-powf((t - 0.20) / 0.035, 2))
            let turn = a * 8 / (2 * .pi) + t * 1.5, f = turn - turn.rounded(.down), ridge = powf(f, 1.7) * (1 - smooth(0.90, 1.0, f)), r = body * waist * (0.76 + 0.34 * ridge)
            let hem = 0.012 * (1 - smooth(0, 0.06, t)) * cosf(turn * 2 * .pi)
            return (V3(cosf(a) * r, y + hem, sinf(a) * r), V2(f, t * 0.52), 0.75 * smooth(0.45, 0, f) * smooth(1.0, 0.7, t))
        }
        s.tube([V3(0, y0 + 0.002, 0), V3(0, y0 - 0.014, 0), V3(0, y0 - 0.050, 0)], sides: 16, mat: SidesRoom.umbrella, loose: { _ in 0.8 }) { 0.0085 + 0.007 * $0 }
        s.tube(SidesMesh.curve(40) { t in let a = t * 2 * .pi; return V3(cosf(a) * 0.0238, y0 - 0.115 - 0.004 * cosf(a), sinf(a) * 0.0238) }, sides: 12, mat: SidesRoom.umbrella, wide: V2(3.4, 1), own: 1) { _ in 0.0022 }
        s.lathe(V3(0, y1 - 0.052, 0), [V2(0, 0), V2(0.0036, 0.002), V2(0.0048, 0.010), V2(0.0050, 0.046), V2(0.0088, 0.050), V2(0.0092, 0.060), V2(0.0080, 0.064)], seg: 20, mat: SidesRoom.brass)
        s.cone(V3(0, y1, 0), low: 0.009, high: 0.030, y0 - y1 - 0.05, V3(0.05, 0.07, 0.06))
    }

    // ------------------------------------------------------------------ the blanket on the bench
    private func blanket(_ s: inout SidesMesh, _ L: M4) {
        s.m = L * translation(V3(-0.30, SidesRoom.bench, 0.235)) * rotY(-0.07); s.id = 40
        let layers = 6, t: Float = 0.0185, pitch: Float = 0.0205, half: Float = 0.205, deep: Float = 0.150
        // the way of the cloth, to and fro; with its left and right side
        var mid: [V2] = []
        for i in 0..<layers {
            let y = t / 2 + Float(i) * pitch, dir: Float = i % 2 == 0 ? 1 : -1, near = deep - 0.004 * Float((i / 2 * 3) % 4), far = -deep + 0.005 * Float((i * 5) % 3)
            for k in 0...7 { let u = Float(k) / 7; mid.append(V2(dir > 0 ? mixf(far, near, u) : mixf(near, far, u), y)) }
            if i < layers - 1 { let z = dir > 0 ? near : far; for k in 1...7 { let a = Float(k) / 8 * .pi; mid.append(V2(z + dir * sinf(a) * pitch / 2 * 1.15, y + pitch / 2 - cosf(a) * pitch / 2)) } }
        }
        let n = mid.count; var run: [Float] = [0]
        for i in 1..<n { run.append(run[i - 1] + simd_distance(mid[i], mid[i - 1])) }
        func normal(_ i: Int) -> V2 { let d = simd_normalize(mid[min(i + 1, n - 1)] - mid[max(i - 1, 0)]); return V2(-d.y, d.x) }
        var ring: [(V2, V2, Float)] = []            // the outline: where, which way out, how far along the cloth
        for i in 0..<n { ring.append((mid[i], normal(i), run[i])) }
        for k in 1...5 { let a = Float(k) / 6 * .pi, m = normal(n - 1), d = V2(m.y, -m.x); ring.append((mid[n - 1], m * cosf(a) + d * sinf(a), run[n - 1])) }
        for i in (0..<n).reversed() { ring.append((mid[i], -normal(i), run[i])) }
        for k in 1...5 { let a = Float(k) / 6 * .pi, m = normal(0), d = V2(m.y, -m.x); ring.append((mid[0], -m * cosf(a) - d * sinf(a), 0)) }
        ring.append(ring[0])
        s.sheet(ring.count - 1, 40, mat: SidesRoom.wool, round: true) { u, v in
            let (p, o, along) = ring[Int((u * Float(ring.count - 1)).rounded())], e: Float = 0.010
            // (denser toward its two sides, where the hems are round)
            let w = v * 2 - 1, x = half * (abs(w) < 0.7 ? w / 0.7 * 0.93 : (w < 0 ? -1 : 1) * (0.93 + 0.07 * sinf((abs(w) - 0.7) / 0.3 * .pi / 2)))
            let hem = max(abs(x) - half + e, 0) / e, thick = t / 2 * sqrtf(max(1 - hem * hem, 0.0004)), layer = p.y / pitch
            let q = p + o * thick * (1 + 0.10 * sinf(x * 31 + along * 9))
            // it has been folded by hand: nothing quite in line, the top a little sunken
            let sag = 1 - 0.05 * (1 - powf(abs(x) / half, 2)) * smooth(0, 5, layer) + 0.035 * sinf(x * 14 + layer * 0.7) * smooth(0.5, 5, layer), slip = 0.004 * sinf(layer * 2.2)
            let inside = smooth(0.004, -0.010, max(abs(q.x) - deep, abs(x) - half + 0.004))
            return (V3(x + slip, max(q.y * sag, 0.0004), q.x + 0.003 * sinf(x * 11 + layer)), V2(x, along), abs(o.y) > 0.6 && layer < Float(layers) - 0.9 ? 0.8 * inside : 0.35 * smooth(0.4, 0, abs(fmodf(layer + 0.02, 1) - 0.5) * 0.5))
        }
        s.solid(V3(-half + 0.014, 0, -deep + 0.012), V3(half - 0.014, pitch * Float(layers) - 0.004, deep - 0.008), V3(0.09, 0.12, 0.15))
        s.m = L
    }

    // ------------------------------------------------------------------ right: a pressed leaf in a frame, and a fern on the seat
    static let picture = V3(1.128, 0.388, RainRoom.deep), pictureHalf = V2(0.066, 0.086)
    private mutating func frame(_ s: inout SidesMesh) {
        let h = SidesRoom.pictureHalf, T = SidesRoom.teak
        // (it hangs from a cord, so it leans out a little at the top, and is never quite straight)
        s.m = translation(SidesRoom.picture) * rotZ(0.012) * translation(V3(0, -h.y, 0.0025)) * rotX(0.055) * translation(V3(0, h.y, 0)); s.id = 50
        // four mitred mouldings: round outside, a step, a bead at the paper
        let prof: [V2] = [V2(0.000, 0), V2(0.0000, 0.0100), V2(0.0008, 0.0122), V2(0.0028, 0.0136), V2(0.0055, 0.0138), V2(0.0078, 0.0124), V2(0.0092, 0.0102), V2(0.0100, 0.0088), V2(0.0112, 0.0086), V2(0.0124, 0.0092), V2(0.0132, 0.0086), V2(0.0138, 0.0070), V2(0.0140, 0.0045)]
        for k in 0..<4 {
            let across = k % 2 == 0, a = across ? h.x : h.y, b = across ? h.y : h.x, turn = rotZ(Float(k) * .pi / 2), keep = s.m
            s.m = keep * turn
            s.sheet(24, 36, mat: T, flip: false) { u, t in
                let x = t * Float(prof.count - 1), i = min(Int(x), prof.count - 2), q = prof[i] + (prof[i + 1] - prof[i]) * (x - Float(i)), l = (u * 2 - 1) * (a - q.x)
                return (V3(l, -b + q.x, q.y), V2(l * 1.6 + Float(k) * 0.7 + 0.3, 0.20 + Float(k) * 0.18 + q.x * 1.8), 0)
            }
            s.m = keep
        }
        s.sheet(40, 50, mat: SidesRoom.paper) { u, v in let p = V2((u * 2 - 1) * (h.x - 0.0135), (v * 2 - 1) * (h.y - 0.0135)); return (V3(p.x, p.y, 0.0045), p, 0) }
        s.solid(V3(-h.x, -h.y, 0), V3(h.x, h.y, 0.012), V3(0.2, 0.12, 0.07))
        // the fern, pressed long ago
        func rib(_ t: Float) -> V3 { V3(0.010 * sinf(t * 1.9) - 0.006, -0.062 + 0.122 * t, 0.0052) }
        s.tube(SidesMesh.curve(40) { rib($0) }, sides: 6, mat: SidesRoom.pressed, own: 1) { 0.0008 - 0.00045 * $0 }
        for i in 0..<36 {
            let side: Float = i % 2 == 0 ? 1 : -1, t = 0.20 + 0.79 * powf(Float(i / 2) / 18, 0.92) + (side > 0 ? 0 : 0.014), f = (t - 0.20) / 0.80, long = (0.0365 * powf(max(1 - f, 0), 0.85) * (0.72 + 0.28 * smooth(0, 0.22, f)) + 0.0022) * rng.range(0.94, 1.05), p = rib(t), up = 0.30 + 0.65 * t
            let d = simd_normalize(V2(side * 0.92, up * 0.75)), r = V2(-d.y, d.x) * side, own = rng.next() * 0.8
            s.sheet(2, 22, mat: SidesRoom.pressed, flip: side > 0, own: own) { u, q in
                // small round teeth along both its edges
                let x = u * 2 - 1, w = (0.0009 + 0.075 * long) * powf(1 - q, 0.60) * (0.58 + 0.42 * abs(sinf(q * 24))) * smooth(-0.02, 0.05, q), c = V2(p.x, p.y) + d * (long * q) + V2(0, 0.0035 * q * q) + r * (x * w)
                return (V3(c.x, c.y, 0.0050 + 0.0005 * abs(x)), V2(x, q), 0)
            }
        }
        s.m = translation(SidesRoom.picture) * rotZ(0.012)
        // the cord and its nail
        for k in [Float(-1), 1] { s.tube([V3(k * 0.045, h.y - 0.004, 0.012), V3(k * 0.022, h.y + 0.012, 0.009), V3(0.0006 * k, h.y + 0.0285, 0.0055)], sides: 8, mat: SidesRoom.cord) { _ in 0.0009 } }
        let keep = s.m
        s.m = keep * translation(V3(0, h.y + 0.028, 0)) * rotX(.pi / 2 - 0.2)
        s.lathe(V3(), [V2(0.0011, 0), V2(0.0011, 0.0085), V2(0.0030, 0.0088), V2(0.0032, 0.0096), V2(0, 0.0104)], seg: 16, mat: SidesRoom.brass)
    }
    static let fernAt = V3(1.128, 0, 0.548)
    private mutating func fern(_ s: inout SidesMesh) {
        let o = SidesRoom.fernAt
        for (y, yaw, h, id) in [(Float(0.0150), Float(0.22), V3(0.0150, 0.104, 0.078), Float(13)), (0.0430, -0.06, V3(0.0128, 0.094, 0.070), 15)] { book(&s, translation(o + V3(0, y, 0.004)) * rotY(yaw) * rotZ(.pi / 2), h, id: id, lying: true) }
        s.m = translation(o + V3(0, 0.0560, 0)); s.id = 53
        s.lathe(V3(), [V2(0, 0.0004), V2(0.032, 0.0004), V2(0.0345, 0.002), V2(0.0395, 0.030), V2(0.0430, 0.052), V2(0.0440, 0.0530), V2(0.0475, 0.0540), V2(0.0485, 0.0560), V2(0.0488, 0.0690), V2(0.0480, 0.0708), V2(0.0448, 0.0708), V2(0.0432, 0.0680), V2(0.0420, 0.0590)],
                seg: 96, fine: 4, mat: SidesRoom.clay) { t in smooth(0.93, 1.0, t) }
        s.lathe(V3(0, 0.060, 0), [V2(0.0430, 0), V2(0.026, 0.004), V2(0, 0.007)], seg: 32, mat: SidesRoom.soil) { _ in 0.4 }
        s.cone(V3(), low: 0.034, high: 0.0485, 0.070, V3(0.30, 0.13, 0.07))
        let from = V3(0, 0.064, 0), n = 13
        for k in 0..<n {
            let a = Float(k) * 2.39996 + 0.5, young = Float(k) / Float(n), long = mixf(0.185, 0.110, young) * rng.range(0.92, 1.08), rise = mixf(0.62, 1.30, young), dir = V3(cosf(a), 0, sinf(a) * (sinf(a) < 0 ? 0.30 : 0.80)), own = rng.next()
            func rib(_ t: Float) -> V3 { let b = rise - 1.95 * t * t * (1 - 0.35 * young); return from + dir * (0.010 + long * t * (0.55 + 0.35 * t) * (1.25 - 0.5 * young)) + V3(0, long * (sinf(min(b, 1.5)) * t * 0.55 + rise * 0.42 * t * (1.25 - t)), 0) }
            func free(_ t: Float) -> Float { 0.40 * t * t }
            s.tube(SidesMesh.curve(28) { rib($0) }, sides: 6, mat: SidesRoom.stem, loose: { free($0) }, own: own) { 0.0012 - 0.0008 * $0 }
            let pairs = 30
            s.id = 100 + Float(k)
            for i in 1...8 { let t = Float(i) / 8 - 0.06, w = 0.017 * (long / 0.17) * (1.15 - 0.80 * t), h = simd_abs(rib(t + 0.05) - rib(t - 0.05)) * 0.80; s.thin(rib(t) - V3(0, 0.003, 0), V3(h.x + w * abs(dir.z), h.y * 0.7 + 0.004, h.z + w * abs(dir.x))) }
            for i in 0..<pairs * 2 {
                let side: Float = i % 2 == 0 ? 1 : -1, t = 0.14 + 0.85 * Float(i / 2) / Float(pairs), p = rib(t), along = simd_normalize(rib(min(t + 0.03, 1)) - rib(t - 0.03)), out = simd_normalize(simd_cross(along, V3(0, 1, 0) + along * 0.01)) * side
                let size = 0.027 * (long / 0.17) * powf(sinf(.pi * powf(1 - (t - 0.09) / 0.93, 0.72)), 0.70), up = simd_cross(simd_cross(along, V3(0, 1, 0)), along), l = free(t)
                let d = simd_normalize(out + along * (0.28 + 0.4 * t) + V3(0, -0.10, 0)), r = simd_normalize(simd_cross(up, d)), droop = rng.range(0.10, 0.32), tone = own * 0.7 + 0.3 * rng.next()
                s.sheet(2, 4, mat: SidesRoom.leaf, flip: true, own: tone + 2) { u, q in
                    let x = u * 2 - 1, w = 0.0031 * (long / 0.17) * powf(max(1 - powf(q, 2.2), 0), 0.6) * (0.75 + 0.25 * smooth(0, 0.15, q))
                    return (p + d * (size * q) + r * (x * w) + up * (0.0011 * (1 - abs(x))) - V3(0, droop * size * q * q, 0), V2(x, q), l)
                }
            }
        }
        s.m = matrix_identity_float4x4
    }
}

private extension V3 {
    /// the upper edges of a book's pages, a touch hollow between the covers
    static func top(_ h: V3, _ u: Float, _ v: Float) -> (V3, V2, Float) {
        let x = (u * 2 - 1) * (h.x - 0.0046)
        return (V3(x, h.y - 0.0028, mixf(h.z - 0.006, -h.z + 0.006, v)), V2(v * 0.1, x), 0.2 * powf(abs(u * 2 - 1), 4))
    }
}

/// = SidesU in 64_rain_sides.metal
private struct SidesU { var sway = V4(), time = V4() }

final class RainSides {
    private let gpu: GPU
    private let thingPSO, wallPSO, shadePSO: MTLRenderPipelineState
    private let vb, ib, light: MTLBuffer, map: MTLTexture, parts: [SidesMesh.Part]
    // the pothos and the fern: how far they are blown aside, how fast, and where they are on the desktop
    private var bend = [V2](repeating: V2(), count: 2), speed = [V2](repeating: V2(), count: 2), place = [V2](repeating: V2(-9, -9), count: 2), left: Float = 0

    init(gpu: GPU, room: SidesRoom, bake b0: RainBake, small: Bool) throws {
        self.gpu = gpu
        thingPSO = try gpu.pso("sides_vs", "sides_fs"); wallPSO = try gpu.pso("sides_vs", "sides_wall_fs")
        let d = MTLRenderPipelineDescriptor()
        guard let vs = gpu.lib.makeFunction(name: "sides_shade_vs"), let fs = gpu.lib.makeFunction(name: "sides_shade_fs"), let f = gpu.lib.makeFunction(name: "sides_light_corners"), let g = gpu.lib.makeFunction(name: "sides_light_map") else { throw JourneyError(description: "the sides of the rainy room") }
        d.vertexFunction = vs; d.fragmentFunction = fs; d.rasterSampleCount = GPU.samples; d.depthAttachmentPixelFormat = GPU.depthFmt
        let c = d.colorAttachments[0]!          // (it only takes light away)
        c.pixelFormat = GPU.hdr; c.isBlendingEnabled = true; c.sourceRGBBlendFactor = .zero; c.destinationRGBBlendFactor = .sourceColor; c.sourceAlphaBlendFactor = .zero; c.destinationAlphaBlendFactor = .one
        shadePSO = try gpu.device.makeRenderPipelineState(descriptor: d)
        parts = room.mesh.parts
        let n = room.mesh.v.count, vb = gpu.buf(room.mesh.v), prims = [gpu.buf(room.leftPrims), gpu.buf(room.rightPrims)]
        self.vb = vb; ib = gpu.buf(room.mesh.idx)
        let t = MTLTextureDescriptor(); t.textureType = .type2DArray; t.arrayLength = 2; t.width = 448; t.height = 400; t.pixelFormat = .rgba16Float; t.usage = [.shaderRead, .shaderWrite]; t.storageMode = .private
        guard let light = gpu.device.makeBuffer(length: n * 8, options: .storageModePrivate), let map = gpu.device.makeTexture(descriptor: t) else { throw JourneyError(description: "the sides of the rainy room") }
        self.light = light; self.map = map
        let corners = try gpu.device.makeComputePipelineState(function: f), maps = try gpu.device.makeComputePipelineState(function: g), seam = room.seam
        func work(_ cmd: MTLCommandBuffer, _ right: Bool, _ pso: MTLComputePipelineState, _ go: (MTLComputeCommandEncoder) -> Void) {
            guard let e = cmd.makeComputeCommandEncoder() else { return }
            var b = b0; b.n = SIMD4(Int32(right ? room.rightPrims.count : room.leftPrims.count), small ? 20 : 26, Int32(right ? room.houseRight : room.houseLeft), 0)
            e.setComputePipelineState(pso); e.setBuffer(vb, offset: 0, index: 0); e.setBuffer(light, offset: 0, index: 1); e.setBuffer(prims[right ? 1 : 0], offset: 0, index: 2); e.setBytes(&b, length: MemoryLayout<RainBake>.stride, index: 3); e.setTexture(map, index: 0)
            go(e); e.endEncoding()
        }
        let piece = 6000, first = (seam + piece - 1) / piece, rest = (n - seam + piece - 1) / piece
        gpu.once("rain sides", pieces: first + rest) { cmd, k in
            let right = k >= first, a = right ? seam + (k - first) * piece : k * piece, b = min(a + piece, right ? n : seam)
            work(cmd, right, corners) { GPU.slice($0, from: SIMD3<UInt32>(UInt32(a), 0, 0), MTLSize(width: b - a, height: 1, depth: 1), group: MTLSize(width: 32, height: 1, depth: 1)) }
        }
        gpu.once("rain sides maps", pieces: 20) { cmd, k in
            work(cmd, k >= 10, maps) { GPU.slice($0, from: SIMD3<UInt32>(0, UInt32(k % 10) * 40, UInt32(k / 10)), MTLSize(width: 448, height: 40, depth: 1)) }
        }
    }

    /// The plants swing back after whoever stirs the air beside them: the pointer or a dragged window.
    func step(dt: Float, desk: Desk) {
        left = min(left + dt, 0.1)
        let h: Float = 1 / 120
        while left >= h {
            left -= h
            for k in 0..<2 {
                var push = V2()
                func gust(_ at: V2, _ v: V2, _ wide: Float) {
                    let d = V2((at.x - place[k].x) * desk.aspect, at.y - place[k].y), s = simd_length(v)
                    push += v * (expf(-simd_length_squared(d) / (wide * wide)) * min(1, 3 / max(s, 0.01)))
                }
                if desk.on {
                    gust(desk.pointer, desk.pointerVel, 0.20)
                    for w in desk.windows where w.moving > 0.01 { gust(simd_clamp(place[k], V2(w.rect.x, w.rect.y), V2(w.rect.z, w.rect.w)), w.vel * w.moving, 0.26) }
                }
                speed[k] += (V2(push.x, -push.y * 0.4) * 2.1 - bend[k] * 17 - speed[k] * 1.9) * h
                bend[k] = simd_clamp(bend[k] + speed[k] * h, V2(-0.16, -0.08), V2(0.16, 0.08))
            }
        }
    }

    /// Everything of this that the screen being drawn can see. (The room's own light is bound: buffers 1 and 2, the vertex and the fragment ones.)
    func draw(_ e: MTLRenderCommandEncoder, cam: Cam, teak: MTLTexture, plaster: MTLTexture, soft: MTLTexture) {
        func seen(_ p: SidesMesh.Part) -> Bool {
            var out = SIMD8<Int32>(repeating: 0)
            for i in 0..<8 {
                let q = cam.viewProj * V4(i & 1 == 0 ? p.lo.x - 0.03 : p.hi.x + 0.03, i & 2 == 0 ? p.lo.y - 0.03 : p.hi.y + 0.03, i & 4 == 0 ? p.lo.z - 0.03 : p.hi.z + 0.03, 1)
                out &+= SIMD8<Int32>(q.x < -q.w ? 1 : 0, q.x > q.w ? 1 : 0, q.y < -q.w ? 1 : 0, q.y > q.w ? 1 : 0, q.z < 0 ? 1 : 0, 0, 0, 0)
            }
            return out.max() < 8
        }
        let on = parts.map(seen)
        guard on.contains(true) else { return }
        for (k, at) in [V3(SidesRoom.wall + 0.2, 0.15, 1.0), SidesRoom.fernAt + V3(0, 0.2, 0)].enumerated() {
            let q = cam.viewProj * V4(at, 1)
            if q.w > 0.05, abs(q.x) < q.w * 1.2 { place[k] = V2(q.x / q.w * 0.5 + 0.5 + CamView.screensX, 0.5 - q.y / q.w * 0.5 - CamView.screensY) }
        }
        var u = SidesU(sway: V4(bend[0].x, bend[0].y, bend[1].x, bend[1].y), time: V4(cam.camPos.w, 0, 0, 0))
        e.setVertexBuffer(vb, offset: 0, index: 0); e.setVertexBuffer(light, offset: 0, index: 3); e.setVertexBytes(&u, length: MemoryLayout<SidesU>.stride, index: 4)
        for (i, tex) in [map, teak, plaster, soft].enumerated() { e.setFragmentTexture(tex, index: i) }
        func draw(_ p: SidesRoom.Part) {
            let q = parts[p.rawValue]
            if on[p.rawValue] { e.drawIndexedPrimitives(type: .triangle, indexCount: q.idx.count, indexType: .uint32, indexBuffer: ib, indexBufferOffset: q.idx.lowerBound * 4) }
        }
        e.setDepthStencilState(gpu.depthWrite)
        e.setRenderPipelineState(thingPSO); draw(.right); draw(.left)
        e.setRenderPipelineState(wallPSO); draw(.rightWall); draw(.leftWall); draw(.far)
        if on[SidesRoom.Part.right.rawValue] {          // the shadow on the seat
            e.setDepthStencilState(gpu.depthRead); e.setRenderPipelineState(shadePSO)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            e.setDepthStencilState(gpu.depthWrite)
        }
    }
}

// Clawper — the room of the rainy window: an old thick-walled house, a deep teak seat under the window, a knitted cushion, books, a paper
// lamp, a mug. All of it real geometry; what light reaches each corner of it is traced once on the graphics chip (61_rain_light.metal).
import Metal
import simd

/// = RainPrim in 61_rain_light.metal: a simple stand-in for one thing, for tracing shadows.
struct RainPrim { var a = V4(); var b = V4(); var c = V4() }
/// = RainBake in 61_rain_light.metal.
struct RainBake { var lamp = V4(); var shade = V4(); var sun = V4(); var room = V4(); var n = SIMD4<Int32>() }

struct RainRoom {
    // the layout, in metres (the same numbers are at the top of 60_rain.metal)
    static let wide: Float = 0.98, high: Float = 1.45, deep: Float = 0.44, seatZ: Float = 0.64
    static let seat = V3(-0.385, 0.047, 0.262), mug = V3(0.012, 0, 0.350), lamp = V3(-0.715, 0.352, 0.215)
    static let mullion: Float = 0.335

    var mesh = RainMesh()
    var prims: [RainPrim] = []
    /// the top of the cushion among the triangles
    private(set) var wool = 0..<0

    init() {
        walls(); frame(); seatBoards(); cushion(); books(); paperLamp(); cup()
    }

    // ------------------------------------------------------------------ shapes
    /// A box with rounded edges, its faces cut up so that the light on them can change along the way.
    private mutating func block(_ lo: V3, _ hi: V3, _ r: Float, step: Float, mat: Float, id: Float = -1, frame m: M4 = matrix_identity_float4x4, uv: ((V3, V3) -> V2)? = nil) {
        let half = (hi - lo) / 2, mid = (hi + lo) / 2, inner = half - V3(repeating: r)
        func cuts(_ h: Float) -> [Float] {
            let n = max(1, Int((2 * (h - r) / step).rounded(.up)))
            return [-h, -h + r * 0.35, -h + r * 0.7] + (0...n).map { -(h - r) + 2 * (h - r) * Float($0) / Float(n) } + [h - r * 0.7, h - r * 0.35, h]
        }
        for axis in 0..<3 { for s in [Float(-1), 1] {
            let b = (axis + 1) % 3, c = (axis + 2) % 3, cb = cuts(half[b]), cc = cuts(half[c]), k = UInt32(mesh.v.count)
            for v in cc { for u in cb {
                var p = V3(); p[axis] = s * half[axis]; p[b] = u; p[c] = v
                let i = simd_clamp(p, -inner, inner), n = simd_normalize(p - i), q = i + n * r + mid
                let t = uv?(q, n) ?? (abs(n.y) > 0.7 ? V2(q.x, q.z) : abs(n.x) > 0.7 ? V2(q.z, q.y) : V2(q.x, q.y))
                let w = m * V4(q, 1), wn = m * V4(n, 0)
                mesh.v.append(RainV(pos: V4(w.x, w.y, w.z, mat), nrm: V4(wn.x, wn.y, wn.z, id), uv: V4(t.x, t.y, 0, 0)))
            } }
            let row = UInt32(cb.count)
            for j in 0..<UInt32(cc.count - 1) { for i in 0..<(row - 1) { let a = k + j * row + i; mesh.idx += [a, a + 1, a + row, a + 1, a + row + 1, a + row] } }
        } }
    }
    /// Turned on a lathe, from (radius, height) points; uv: metres round it (or the angle), and up
    private mutating func lathe(_ at: V3, _ prof: [V2], seg: Int, mat: Float, id: Float, up: (Float) -> Float = { $0 }, angle: Bool = false) {
        let k = UInt32(mesh.v.count), n = prof.count
        for i in 0..<n {
            let a = prof[max(i - 1, 0)], b = prof[min(i + 1, n - 1)], t = simd_normalize(b - a), nn = V2(t.y, -t.x)
            for s in 0...seg {
                let th = Float(s) / Float(seg) * 2 * .pi, c = cosf(th), sn = sinf(th)
                mesh.v.append(RainV(pos: V4(at.x + prof[i].x * c, at.y + prof[i].y, at.z + prof[i].x * sn, mat), nrm: V4(nn.x * c, nn.y, nn.x * sn, id), uv: V4(angle ? th : th * 0.04, up(prof[i].y), 0, 0)))
            }
        }
        let row = UInt32(seg + 1)
        for i in 0..<UInt32(n - 1) { for s in 0..<UInt32(seg) { let a = k + i * row + s; mesh.idx += [a, a + row, a + 1, a + 1, a + row, a + row + 1] } }
    }
    private mutating func solid(_ c: V3, _ half: V3, yaw: Float = 0, id: Float, _ colour: V3) { prims.append(RainPrim(a: V4(c, yaw), b: V4(half, id), c: V4(colour, 0))) }

    // ------------------------------------------------------------------ the house
    private mutating func walls() {
        let W = RainRoom.wide, H = RainRoom.high, D = RainRoom.deep
        // thick walls, their corners rounded by a hundred coats of lime
        block(V3(-2.4, -0.04, 0), V3(-W, H + 0.6, D), 0.028, step: 0.035, mat: 1)
        block(V3(W, -0.04, 0), V3(2.4, H + 0.6, D), 0.028, step: 0.05, mat: 1)
        // and the room goes on to both sides, for whoever has more screens
        for (x0, x1, side) in [(Float(-2.6), Float(-1.60), Float(-2.3)), (1.60, 3.4, 3.1)] {
            block(V3(x0, -1.4, 0), V3(x1, 3.2, D + 0.05), 0.03, step: 0.10, mat: 1)
            block(V3(min(side, side * 1.2), -1.4, 0.2), V3(max(side, side * 1.2), 3.2, 6), 0.03, step: 0.16, mat: 1)
        }
        block(V3(-3, -1.5, 5.6), V3(4, 3.2, 5.9), 0.03, step: 0.40, mat: 1)
        block(V3(-3, -1.5, 0.3), V3(4, -1.3, 5.9), 0.03, step: 0.40, mat: 0, uv: { q, n in V2(q.z * 0.5, q.x * 0.5) })
        block(V3(-W - 0.05, H, 0), V3(W + 0.05, H + 0.6, D), 0.028, step: 0.06, mat: 1)
        block(V3(-2.4, -1.3, 0.1), V3(2.4, -0.05, D), 0.01, step: 0.08, mat: 1)
    }
    private mutating func frame() {
        let W = RainRoom.wide, H = RainRoom.high, x = RainRoom.mullion
        func along(_ q: V3, _ n: V3) -> V2 { V2(q.y * 1.0 + 0.3, 0.05 + abs(n.x) * 0.09 + q.x * 0.6 + q.z) }        // the grain runs up the posts
        for c in [-W + 0.026, W - 0.026] { block(V3(c - 0.026, 0, -0.03), V3(c + 0.026, H, 0.046), 0.006, step: 0.03, mat: 0, uv: along) }
        block(V3(-W, 0.0, -0.03), V3(W, 0.044, 0.050), 0.007, step: 0.022, mat: 0, uv: { q, n in V2(q.x + 1.1, 0.24 + q.y + q.z) })
        block(V3(-W, H - 0.05, -0.03), V3(W, H, 0.046), 0.006, step: 0.05, mat: 0, uv: { q, n in V2(q.x + 0.4, 0.40 + q.y + q.z) })
        block(V3(x - 0.021, 0.03, -0.03), V3(x + 0.021, H - 0.03, 0.036), 0.006, step: 0.022, mat: 0, uv: along)
        solid(V3(x, H / 2, 0), V3(0.021, H / 2, 0.034), id: 20, V3(0.2, 0.11, 0.06)); solid(V3(0, 0.022, 0.01), V3(W, 0.022, 0.038), id: 21, V3(0.2, 0.11, 0.06))
        solid(V3(-W + 0.026, H / 2, 0), V3(0.026, H / 2, 0.044), id: 22, V3(0.2, 0.11, 0.06))
        for i in mesh.v.indices where mesh.v[i].pos.w == 0 { mesh.v[i].nrm.w = mesh.v[i].pos.y > 0.05 ? (mesh.v[i].pos.x > 0 ? 20 : 22) : 21 }
        // a brass handle on the post
        let k = mesh.v.count
        block(V3(x - 0.0095, 0.318, 0.034), V3(x + 0.0095, 0.362, 0.0395), 0.0025, step: 0.02, mat: 9, id: 20)
        block(V3(x - 0.0055, 0.334, 0.038), V3(x + 0.0055, 0.346, 0.058), 0.0050, step: 0.02, mat: 9, id: 20)
        block(V3(x - 0.0052, 0.262, 0.051), V3(x + 0.0052, 0.347, 0.060), 0.0043, step: 0.012, mat: 9, id: 20)
        for i in k..<mesh.v.count { mesh.v[i].uv = V4(0, 1, 0, 0) }
    }
    private mutating func seatBoards() {
        block(V3(-1.6, -0.042, 0.03), V3(1.6, 0, RainRoom.seatZ), 0.012, step: 0.03, mat: 0, uv: { q, n in V2(q.x + 1.2, abs(n.y) > 0.5 ? q.z : RainRoom.seatZ + q.y) })
        block(V3(-1.6, -1.3, 0.3), V3(1.6, -0.043, RainRoom.seatZ - 0.03), 0.01, step: 0.08, mat: 0, uv: { q, n in V2(q.y * 1.3, q.x * 0.9) })
    }

    // ------------------------------------------------------------------ the cushion
    // Its shape at rest (= rain_cushionTop in the shaders, which also press it in under the mascot): an outline between a rectangle and an oval,
    // sagging onto the wood, lower where somebody always sits.
    static let pillow = V3(-0.370, 0, 0.278), pillowHalf = V2(0.255, 0.222)
    /// how high the cord lies, which runs all round it: on the wood, hardly ever quite straight
    static func rim(_ q: V2) -> Float { 0.0072 + 0.0016 * sinf(q.x * 5.1 + 1.0) * sinf(q.y * 4.3 + 0.4) }
    static func cushionTop(_ p: V2) -> Float {
        let q = (p - V2(pillow.x, pillow.z)) / pillowHalf, s = q * q, out = powf(abs(q.x), 5) + powf(abs(q.y), 5)
        guard out < 1 else { return rim(q) }
        let r = simd_length((p - V2(-0.385, 0.265)) / V2(0.175, 0.155))
        return rim(q) + 0.110 * powf((1 - out) * (0.40 + 0.60 * (1 - s.x) * (1 - s.y)), 0.40) - 0.044 * (1 - smooth(0.30, 1.15, r)) * min(1, (1 - out) * 3)
    }
    private mutating func cushion() {
        let a = RainRoom.pillowHalf, P = RainRoom.pillow
        func at(_ i: Int, _ n: Int) -> Float { sinf((Float(i) / Float(n) * 2 - 1) * .pi / 2 * 0.9995) }
        /// a place in a square, in the cushion's outline
        func place(_ x: Float, _ z: Float) -> V2 {
            let m = max(abs(x), abs(z)), k = m < 1e-4 ? 1 : m / powf(powf(abs(x), 5) + powf(abs(z), 5), 0.2)
            return V2(x, z) * k * a + V2(P.x, P.z)
        }
        // The knitting lies over it like a cloth: a place on it is as far from the middle as the way there over the bulge (a quarter of it, in a table).
        let rays = 48, rings = 40
        let way: [[Float]] = (0...rays).map { k in
            let b = Float(k) / Float(rays) * .pi / 2, d = V2(cosf(b), sinf(b)), m = powf(powf(d.x, 5) + powf(d.y, 5), -0.2)
            func up(_ i: Int) -> V2 {
                let u = sinf(Float(i) / Float(rings) * .pi / 2), q = d * (m * u), s = q * q
                return V2(simd_length(q * a), 0.110 * powf(max(0, 1 - powf(u, 5)) * (0.40 + 0.60 * (1 - s.x) * (1 - s.y)), 0.40))
            }
            return (0...rings).reduce(into: [Float]()) { s, i in s.append(i == 0 ? 0 : s[i - 1] + simd_distance(up(i), up(i - 1))) }
        }
        func cloth(_ p: V3) -> V2 {
            let w = V2(p.x - P.x, p.z - P.z), q = w / a, u = min(1, powf(powf(abs(q.x), 5) + powf(abs(q.y), 5), 0.2))
            guard u > 1e-4 else { return w }
            let k = atan2f(abs(q.y), abs(q.x)) / (.pi / 2) * Float(rays), i = asinf(u) / (.pi / 2) * Float(rings), k0 = min(rays - 1, Int(k)), i0 = min(rings - 1, Int(i)), fk = k - Float(k0), fi = i - Float(i0)
            return simd_normalize(w) * mixf(mixf(way[k0][i0], way[k0][i0 + 1], fi), mixf(way[k0 + 1][i0], way[k0 + 1][i0 + 1], fi), fk)
        }
        let first = mesh.idx.count
        for side in [Float(1), -1] {
            let nx = side > 0 ? 210 : 60, nz = side > 0 ? 190 : 56, k = UInt32(mesh.v.count), row = nx + 1
            var pts: [V3] = []
            for j in 0...nz { for i in 0...nx {
                let w = place(at(i, nx), at(j, nz)), top = max(RainRoom.cushionTop(w), 0.004)
                pts.append(V3(w.x, side > 0 ? top : min(top * 0.12, 0.004), w.y))
                if side < 0, i == 0 || i == nx || j == 0 || j == nz { pts[pts.count - 1].y = top }
            } }
            for j in 0...nz { for i in 0...nx {
                let l = pts[j * row + max(i - 1, 0)], r = pts[j * row + min(i + 1, nx)], u = pts[max(j - 1, 0) * row + i], d = pts[min(j + 1, nz) * row + i], p = pts[j * row + i]
                var n = simd_normalize(simd_cross(d - u, r - l) + V3(0, 1e-9, 0)) * side
                if i == 0 || i == nx || j == 0 || j == nz { let q = V2((p.x - P.x) / a.x, (p.z - P.z) / a.y); n = simd_normalize(V3(q.x * powf(abs(q.x), 3) / a.x, 0.4, q.y * powf(abs(q.y), 3) / a.y)) }
                let c = cloth(p)
                mesh.v.append(RainV(pos: V4(p, side > 0 ? 3 : 10), nrm: V4(n, 1), uv: V4(c.x, c.y, 0, 0)))
            } }
            for j in 0..<UInt32(nz) { for i in 0..<UInt32(nx) { let q = k + j * UInt32(row) + i; mesh.idx += [q, q + 1, q + UInt32(row), q + 1, q + UInt32(row) + 1, q + UInt32(row)] } }
            if side > 0 { wool = first..<mesh.idx.count }
        }
        // a cord sewn along its edge
        let k = UInt32(mesh.v.count), n = 520, r: Float = 0.0060
        func edge(_ i: Int) -> V3 {
            let b = Float(i % n) / Float(n) * 2 * .pi, c = cosf(b), s = sinf(b), m = powf(powf(abs(c), 5) + powf(abs(s), 5), -0.2), q = V2(c, s) * m
            return V3(P.x + q.x * a.x, RainRoom.rim(q), P.z + q.y * a.y)
        }
        var run: Float = 0
        for i in 0...n {
            let p = edge(i), d = simd_normalize(edge(i + 1) - edge(i + n - 1)), out = simd_normalize(V3(d.z, 0, -d.x))
            if i > 0 { run += simd_distance(p, edge(i - 1)) }
            for j in 0...12 { let b = Float(j) / 12 * 2 * .pi, m = out * cosf(b) + V3(0, 1, 0) * sinf(b); mesh.v.append(RainV(pos: V4(p + m * r, 2), nrm: V4(m, 1), uv: V4(run, Float(j) / 12, 0, 0))) }
        }
        for i in 0..<UInt32(n) { for j in 0..<UInt32(12) { let q = k + i * 13 + j; mesh.idx += [q, q + 1, q + 13, q + 1, q + 14, q + 13] } }
        // for the shadows: a few blocks for its edge, and its bulge
        let wool = V3(0.16, 0.16, 0.12)
        for h in [V2(0.965, 0.70), V2(0.70, 0.965), V2(0.86, 0.86)] { solid(V3(P.x, 0.026, P.z), V3(a.x * h.x, 0.025, a.y * h.y), id: 1, wool) }
        prims.append(RainPrim(a: V4(P.x, 0.036, P.z, 0), b: V4(a.x * 0.96, 0.050, a.y * 0.96, 1), c: V4(wool, 3)))
    }

    // ------------------------------------------------------------------ books
    private mutating func book(_ m: M4, _ yaw: Float, _ h: V3, id: Float, colour: V3, lying: Bool) {
        // standing: x how deep, y how tall, z how thick, its spine toward +x
        let t: Float = 0.0022
        func cloth(_ q: V3, _ n: V3) -> V2 { V2(q.x + q.z * 0.7, q.y) }
        func spine(_ q: V3, _ n: V3) -> V2 { V2(6 + q.z, q.y / (2 * h.y) + 0.5) }
        block(V3(-h.x, -h.y, -h.z), V3(h.x - 0.002, h.y, -h.z + 2 * t), 0.0012, step: 0.03, mat: 4, id: id, frame: m, uv: cloth)
        block(V3(-h.x, -h.y, h.z - 2 * t), V3(h.x - 0.002, h.y, h.z), 0.0012, step: 0.03, mat: 4, id: id, frame: m, uv: cloth)
        block(V3(h.x - 0.009, -h.y, -h.z), V3(h.x + 0.003, h.y, h.z), min(0.0055, h.z * 0.6), step: 0.02, mat: 4, id: id, frame: m, uv: spine)
        block(V3(-h.x + 0.005, -h.y + 0.003, -h.z + t), V3(h.x - 0.006, h.y - 0.003, h.z - t), 0.001, step: 0.03, mat: 5, id: id, frame: m, uv: { q, n in V2(q.x + q.y, q.z) })
        let c = m * V4(0, 0, 0, 1)
        prims.append(RainPrim(a: V4(c.x, c.y, c.z, yaw), b: V4(lying ? V3(h.x, h.z, h.y) : h, id), c: V4(colour, 0)))
    }
    private mutating func books() {
        // a row standing against the side of the window
        let row: [(Float, Float, Float, Float, V3)] = [(0.0125, 0.110, 0.070, 13, V3(0.06, 0.085, 0.135)), (0.019, 0.098, 0.066, 11, V3(0.21, 0.05, 0.04)), (0.010, 0.104, 0.062, 15, V3(0.42, 0.36, 0.27)),
                                                       (0.0155, 0.118, 0.072, 12, V3(0.075, 0.105, 0.075)), (0.013, 0.092, 0.064, 14, V3(0.4, 0.235, 0.075)), (0.017, 0.106, 0.070, 16, V3(0.12, 0.06, 0.075))]
        var z: Float = 0.072
        for (i, (t, h, d, id, c)) in row.enumerated() {
            z += t; let x = -RainRoom.wide + 0.052 + d + 0.006 * Float(i % 3)
            book(translation(V3(x, h, z)) * rotY(0.02 * Float(i % 2)), 0.02 * Float(i % 2), V3(d, h, t), id: id, colour: c, lying: false); z += t + 0.0008
        }
        // one leans on them
        let lean: Float = 0.20
        book(translation(V3(-RainRoom.wide + 0.118, 0.096, z + 0.034)) * rotX(-lean), 0, V3(0.064, 0.096, 0.011), id: 18, colour: V3(0.27, 0.115, 0.055), lying: false)
        // two lie under the lamp
        for (y, yaw, h, id, c) in [(Float(0.0165), Float(0.24), V3(0.082, 0.108, 0.0165), Float(17), V3(0.1, 0.145, 0.15)), (0.0455, -0.10, V3(0.072, 0.096, 0.0125), 14.8, V3(0.42, 0.36, 0.27))] {
            book(translation(V3(RainRoom.lamp.x, y, RainRoom.lamp.z + 0.01)) * rotY(yaw - 0.5) * rotX(.pi / 2), yaw - 0.5, h, id: id, colour: c, lying: true)
        }
    }

    // ------------------------------------------------------------------ the lamp and the mug
    static let shadeLow: Float = 0.290, shadeHigh: Float = 0.142, shadeR = V2(0.082, 0.056)
    private mutating func paperLamp() {
        let o = V3(RainRoom.lamp.x, 0.058, RainRoom.lamp.z)
        lathe(o, [V2(0, 0), V2(0.046, 0), V2(0.048, 0.003), V2(0.048, 0.010), V2(0.044, 0.015), V2(0.030, 0.020), V2(0.017, 0.028), V2(0.0125, 0.040), V2(0.014, 0.055), V2(0.022, 0.075), V2(0.0255, 0.095),
                  V2(0.0225, 0.115), V2(0.014, 0.135), V2(0.010, 0.150), V2(0.0115, 0.158)], seg: 40, mat: 9, id: 9, up: { _ in 0 })
        lathe(o, [V2(0.0125, 0.157), V2(0.0135, 0.160), V2(0.0135, 0.168), V2(0.010, 0.171), V2(0.0065, 0.180), V2(0.0065, 0.232)], seg: 28, mat: 9, id: 9, up: { _ in 1 })
        // folded paper
        let foot = RainRoom.shadeLow, h = RainRoom.shadeHigh, r = RainRoom.shadeR
        lathe(V3(o.x, foot, o.z), (0...20).map { let u = Float($0) / 20; return V2(mixf(r.x, r.y, u) + 0.0010, u * h) }, seg: 96, mat: 8, id: 8, up: { $0 / h }, angle: true)
        prims.append(RainPrim(a: V4(o.x, foot, o.z, 0), b: V4(r.x, r.y, h, 8), c: V4(0.8, 0.7, 0.55, 2)))
        prims.append(RainPrim(a: V4(o.x, 0.058, o.z, 0), b: V4(0.046, 0.020, 0.030, 9), c: V4(0.1, 0.05, 0.03, 1)))
        prims.append(RainPrim(a: V4(o.x, 0.088, o.z, 0), b: V4(0.018, 0.013, 0.13, 9), c: V4(0.1, 0.05, 0.03, 1)))
    }
    private mutating func cup() {
        let o = RainRoom.mug
        lathe(o, [V2(0, 0.0005), V2(0.030, 0.0005), V2(0.0345, 0.002), V2(0.0375, 0.006), V2(0.0405, 0.016), V2(0.0425, 0.032), V2(0.0432, 0.050), V2(0.0428, 0.068), V2(0.0420, 0.082), V2(0.0418, 0.089), V2(0.0408, 0.0912),
                  V2(0.0394, 0.0905), V2(0.0388, 0.086), V2(0.0384, 0.076), V2(0.0380, 0.070)], seg: 72, mat: 6, id: 7)
        lathe(o, [V2(0.0384, 0.0745), V2(0.030, 0.0742), V2(0, 0.0742)], seg: 48, mat: 7, id: 7)
        // the handle, turned toward us
        let k = UInt32(mesh.v.count), A = 28, R = 14, turn = rotY(0.95)
        for i in 0...A {
            let t = Float(i) / Float(A), th = -1.38 + 2.80 * t, c = V3(0.0385 + 0.0245 * cosf(th) * (1 + 0.12 * sinf(th)), 0.050 + 0.0255 * sinf(th), 0), u = simd_normalize(V3(cosf(th), sinf(th), 0)), fat = 0.0046 + 0.0016 * powf(abs(2 * t - 1), 2.0)
            for j in 0...R {
                let ph = Float(j) / Float(R) * 2 * .pi, n = simd_normalize(u * cosf(ph) / 0.9 + V3(0, 0, 1) * sinf(ph) / 1.5), p = c + u * cosf(ph) * fat * 0.9 + V3(0, 0, 1) * sinf(ph) * fat * 1.5
                let w = turn * V4(p, 1), wn = turn * V4(n, 0)
                mesh.v.append(RainV(pos: V4(o.x + w.x, w.y, o.z + w.z, 6), nrm: V4(wn.x, wn.y, wn.z, 7), uv: V4(p.x, p.y, 0, 0)))
            }
        }
        let row = UInt32(R + 1)
        for i in 0..<UInt32(A) { for j in 0..<UInt32(R) { let a = k + i * row + j; mesh.idx += [a, a + 1, a + row, a + 1, a + row + 1, a + row] } }
        prims.append(RainPrim(a: V4(o, 0), b: V4(0.037, 0.0425, 0.090, 7), c: V4(0.55, 0.48, 0.38, 1)))
    }

    // ------------------------------------------------------------------ painting and light, once
    struct Painted { let vb, ib, light: MTLBuffer; let count: Int; let wool: Range<Int>; let map, teak, plaster, knit: MTLTexture }
    static func paint(_ gpu: GPU, _ room: RainRoom, sun: V3, small: Bool) throws -> Painted {
        let n = room.mesh.v.count, vb = gpu.buf(room.mesh.v), ib = gpu.buf(room.mesh.idx), prims = gpu.buf(room.prims)
        guard let light = gpu.device.makeBuffer(length: n * 8, options: .storageModePrivate), let f = gpu.lib.makeFunction(name: "rain_light_corners"), let g = gpu.lib.makeFunction(name: "rain_light_map") else { throw JourneyError(description: "the rainy room") }
        let corners = try gpu.device.makeComputePipelineState(function: f), maps = try gpu.device.makeComputePipelineState(function: g)
        var bake = RainBake(lamp: V4(lamp, 0.062), shade: V4(shadeR.x, shadeR.y, shadeHigh, lamp.y - shadeLow), sun: V4(sun, 0), room: V4(-0.2, 0.9, 2.4, 0), n: SIMD4(Int32(room.prims.count), small ? 96 : 192, 0, 0))
        let parts = max(8, n / 9000)
        gpu.once("rain light", pieces: parts) { cmd, k in
            guard let c = cmd.makeComputeCommandEncoder() else { return }
            c.setComputePipelineState(corners)
            c.setBuffer(vb, offset: 0, index: 0); c.setBuffer(light, offset: 0, index: 1); c.setBuffer(prims, offset: 0, index: 2); c.setBytes(&bake, length: MemoryLayout<RainBake>.stride, index: 3)
            let a = n * k / parts, b = n * (k + 1) / parts
            GPU.slice(c, from: SIMD3<UInt32>(UInt32(a), 0, 0), MTLSize(width: b - a, height: 1, depth: 1), group: MTLSize(width: 32, height: 1, depth: 1))
            c.endEncoding()
        }
        let d = MTLTextureDescriptor(); d.textureType = .type2DArray; d.arrayLength = 2; d.width = 768; d.height = 384; d.pixelFormat = .rgba16Float; d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .private
        guard let map = gpu.device.makeTexture(descriptor: d) else { throw JourneyError(description: "the rainy room's light") }
        bake.n.y = small ? 80 : 128
        gpu.once("rain light maps", pieces: 16) { cmd, k in
            guard let c = cmd.makeComputeCommandEncoder() else { return }
            c.setComputePipelineState(maps)
            c.setTexture(map, index: 0); c.setBuffer(prims, offset: 0, index: 2); c.setBytes(&bake, length: MemoryLayout<RainBake>.stride, index: 3)
            GPU.slice(c, from: SIMD3<UInt32>(0, UInt32(k % 8) * 48, UInt32(k / 8)), MTLSize(width: 768, height: 48, depth: 1))
            c.endEncoding()
        }
        return Painted(vb: vb, ib: ib, light: light, count: room.mesh.idx.count, wool: room.wool, map: map, teak: try RainRoom.picture(gpu, "rain_teak_fs", 2048, 1024), plaster: try RainRoom.picture(gpu, "rain_plaster_fs", 768, 768),
                       knit: try RainRoom.picture(gpu, "rain_knit_fs", 1024, 1024))
    }
    /// A tile painted by a fragment shader, with its smaller versions.
    static func picture(_ gpu: GPU, _ fs: String, _ w: Int, _ h: Int) throws -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: true)
        d.usage = [.renderTarget, .shaderRead]; d.storageMode = .private
        guard let tex = gpu.device.makeTexture(descriptor: d) else { throw JourneyError(description: fs) }
        let pso = try gpu.pso("fsq_vs", fs, format: .rgba8Unorm, samples: 1, depth: false), strips = 2
        gpu.once(fs, pieces: strips) { cmd, k in
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = tex; rp.colorAttachments[0].loadAction = k == 0 ? .dontCare : .load; rp.colorAttachments[0].storeAction = .store
            if let e = cmd.makeRenderCommandEncoder(descriptor: rp) {
                e.setScissorRect(MTLScissorRect(x: 0, y: h / strips * k, width: w, height: h / strips))
                e.setRenderPipelineState(pso); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding()
            }
            if k == strips - 1, let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: tex); b.endEncoding() }
        }
        return tex
    }
}

// Clawper — the small hill town outside the rainy window. Real houses, palms and lamps, painted once into two pictures as seen from the
// window: how the sky lights it, and how its own lamps do. Which lamps are on, and the colour of the hour, are only decided when it is shown.
import Metal
import simd

/// = RainV in 60_rain.metal: a corner of the town or of the room.
struct RainV {
    var pos = V4()      // w: what it is made of
    var nrm = V4()      // w: a number of its own, 0…1
    var uv = V4()       // town: xy metres along the surface, z how brightly it is lit from inside, w its place in the order of the lights
}
/// = RainLamp in the shaders. at: xyz, w how big its disc is; col: rgb, w its place in the order of the lights (street lamps first, along the road).
struct RainLamp { var at = V4(); var col = V4() }

struct RainMesh {
    var v: [RainV] = [], idx: [UInt32] = []
    mutating func quad(_ a: V3, _ b: V3, _ c: V3, _ d: V3, mat: Float, id: Float = 0, uv: (V2, V2, V2, V2) = (V2(0, 0), V2(1, 0), V2(1, 1), V2(0, 1)), lit: Float = 0, order: Float = 0) {
        let n = simd_normalize(simd_cross(b - a, d - a)), k = UInt32(v.count)
        for (p, t) in [(a, uv.0), (b, uv.1), (c, uv.2), (d, uv.3)] { v.append(RainV(pos: V4(p, mat), nrm: V4(n, id), uv: V4(t.x, t.y, lit, order))) }
        idx += [k, k + 1, k + 2, k, k + 2, k + 3]
    }
    mutating func tri(_ a: V3, _ b: V3, _ c: V3, n: V3, mat: Float, id: Float = 0, uv: (V2, V2, V2) = (V2(0, 0), V2(1, 0), V2(0, 1))) {
        let k = UInt32(v.count)
        for (p, t) in [(a, uv.0), (b, uv.1), (c, uv.2)] { v.append(RainV(pos: V4(p, mat), nrm: V4(n, id), uv: V4(t.x, t.y, 0, 0))) }
        idx += [k, k + 1, k + 2]
    }
    /// a box in the frame `m`, its surfaces measured in metres
    mutating func box(_ m: M4, _ lo: V3, _ hi: V3, mat: Float, id: Float = 0, lit: Float = 0, order: Float = 0) {
        func p(_ x: Float, _ y: Float, _ z: Float) -> V3 { let w = m * V4(x, y, z, 1); return V3(w.x, w.y, w.z) }
        let s = hi - lo
        func face(_ a: V3, _ b: V3, _ c: V3, _ d: V3, _ w: Float, _ h: Float, _ o: Float) {
            quad(a, b, c, d, mat: mat, id: id, uv: (V2(o, lo.y), V2(o + w, lo.y), V2(o + w, lo.y + h), V2(o, lo.y + h)), lit: lit, order: order)
        }
        face(p(lo.x, lo.y, hi.z), p(hi.x, lo.y, hi.z), p(hi.x, hi.y, hi.z), p(lo.x, hi.y, hi.z), s.x, s.y, lo.x)
        face(p(hi.x, lo.y, lo.z), p(lo.x, lo.y, lo.z), p(lo.x, hi.y, lo.z), p(hi.x, hi.y, lo.z), s.x, s.y, 7)
        face(p(hi.x, lo.y, hi.z), p(hi.x, lo.y, lo.z), p(hi.x, hi.y, lo.z), p(hi.x, hi.y, hi.z), s.z, s.y, 13)
        face(p(lo.x, lo.y, lo.z), p(lo.x, lo.y, hi.z), p(lo.x, hi.y, hi.z), p(lo.x, hi.y, lo.z), s.z, s.y, 23)
        face(p(lo.x, hi.y, hi.z), p(hi.x, hi.y, hi.z), p(hi.x, hi.y, lo.z), p(lo.x, hi.y, lo.z), s.x, s.z, 31)
        face(p(lo.x, lo.y, lo.z), p(hi.x, lo.y, lo.z), p(hi.x, lo.y, hi.z), p(lo.x, lo.y, hi.z), s.x, s.z, 41)
    }
    /// a round bar from a to b
    mutating func bar(_ a: V3, _ b: V3, _ r0: Float, _ r1: Float, sides: Int = 6, mat: Float, id: Float = 0) {
        let d = simd_normalize(b - a), u = simd_normalize(simd_cross(d, abs(d.y) < 0.9 ? V3(0, 1, 0) : V3(1, 0, 0))), w = simd_cross(d, u), k = UInt32(v.count), n = UInt32(sides + 1)
        for i in 0...sides {
            let t = Float(i) / Float(sides) * 2 * .pi, q = u * cosf(t) + w * sinf(t)
            v.append(RainV(pos: V4(a + q * r0, mat), nrm: V4(q, id), uv: V4(Float(i), 0, 0, 0)))
            v.append(RainV(pos: V4(b + q * r1, mat), nrm: V4(q, id), uv: V4(Float(i), simd_distance(a, b), 0, 0)))
        }
        for i in 0..<(n - 1) { let q = k + i * 2; idx += [q, q + 1, q + 2, q + 1, q + 3, q + 2] }
    }
}

/// The town, measured from the window (metres; the eye at 0, x to the right, away from us is -z, along the middle of the painted view).
struct RainTown {
    static let half = V2(0.95, 0.475), middle = V2(0, -0.025)       // what the pictures show: tangents across and up (= RAIN_VIEW in the shaders)
    var mesh = RainMesh()
    var lamps: [RainLamp] = []
    private var rng = Rng(0x7A11)
    private static let way: [V2] = [V2(19, 8), V2(15.5, -8), V2(12.2, -20), V2(8.6, -33), V2(4.8, -47), V2(2.6, -61), V2(5.5, -78), V2(14, -96), V2(25, -114), V2(32, -135), V2(30, -160), V2(21, -186), V2(15, -212), V2(22, -245)]
    /// the road, evenly spaced points
    let road: [V2]
    private let along: [Float]
    var length: Float { along[along.count - 1] }

    static func hill(_ x: Float, _ z: Float) -> Float {
        let up = smooth(62, 260, -z), side = smooth(20, 130, abs(x + 6))
        return -7.2 + 31 * up * (0.8 + 0.2 * vnoise(x * 0.02, z * 0.02)) + 7 * side * smooth(15, 90, -z) + (fbm(x * 0.05 + 9, z * 0.05, 3) - 0.5) * 3.2 * smooth(30, 80, -z)
    }
    private func nearest(_ p: V2) -> (d: Float, i: Int) {
        var b = (Float(1e9), 0)
        for (i, q) in road.enumerated() { let d = simd_distance_squared(p, q); if d < b.0 { b = (d, i) } }
        return (b.0.squareRoot(), b.1)
    }
    private func ground(_ x: Float, _ z: Float) -> (h: Float, road: Float) {
        let (d, i) = nearest(V2(x, z)), h = RainTown.hill(x, z), r = RainTown.hill(road[i].x, road[i].y)
        return (mixf(r, h, smooth(3.4, 11, d)), d)
    }

    init() {
        var r: [V2] = []
        let w = RainTown.way
        for i in 1..<(w.count - 2) {
            for k in 0..<12 {
                let t = Float(k) / 12, a = w[i - 1], b = w[i], c = w[i + 1], d = w[i + 2]
                let q1 = 2 * b + (c - a) * t, q2 = (2 * a - 5 * b + 4 * c - d) * t * t, q3 = (3 * b - a - 3 * c + d) * t * t * t
                r.append((q1 + q2 + q3) * 0.5)
            }
        }
        road = r
        var far: [Float] = [0]
        for i in 1..<r.count { far.append(far[i - 1] + simd_distance(r[i], r[i - 1])) }
        along = far
        land(); streetLamps(); stall(); gopuram(); houses(); green(); grass(); ridges()
    }

    private mutating func land() {
        // finer close by; uv.x: metres from the middle of the road
        let nx = 210, nz = 190, k = UInt32(mesh.v.count)
        for j in 0...nz {
            let f = Float(j) / Float(nz), z = 6 - 300 * powf(f, 1.75)
            for i in 0...nx {
                let g = Float(i) / Float(nx) * 2 - 1, x = 8 + (g * 0.45 + g * abs(g) * 0.55) * (34 + 0.95 * -z)
                let (h, d) = ground(x, z), e: Float = 0.8
                let n = simd_normalize(V3(ground(x - e, z).h - ground(x + e, z).h, 2 * e, ground(x, z - e).h - ground(x, z + e).h))
                mesh.v.append(RainV(pos: V4(x, h, z, 0), nrm: V4(n, 0), uv: V4(d, 0, 0, 0)))
            }
        }
        let row = UInt32(nx + 1)
        for j in 0..<UInt32(nz) { for i in 0..<UInt32(nx) { let a = k + j * row + i; mesh.idx += [a, a + 1, a + row, a + 1, a + row + 1, a + row] } }
    }

    private mutating func streetLamps() {
        var along: Float = 0, next: Float = 9, side: Float = 1, last = V3(), n = 0
        for i in 1..<road.count {
            along += simd_distance(road[i], road[i - 1])
            guard along > next else { continue }
            next += 19; side = -1
            let d = simd_normalize(road[i] - road[i - 1]), out = V2(-d.y, d.x) * side, p = road[i] + out * 3.9, h = ground(p.x, p.y).h
            let foot = V3(p.x, h - 0.3, p.y), top = foot + V3(0, 6.3, 0), head = top + V3(-out.x, 0.12, -out.y) * 1.3
            mesh.bar(foot, top, 0.09, 0.06, mat: 4); mesh.bar(top, head, 0.045, 0.04, mat: 4)
            let m = M4(columns: (V4(1, 0, 0, 0), V4(0, 1, 0, 0), V4(0, 0, 1, 0), V4(head, 1))), order = 0.02 + 0.013 * Float(n)
            mesh.box(m, V3(-0.24, -0.02, -0.16), V3(0.24, 0.08, 0.16), mat: 4)
            lamp(head - V3(0, 0.10, 0), V3(1.0, 0.60, 0.26), 85, order, disc: 1.15, bulb: 0.12)
            // two wires from pole to pole
            if n > 0 {
                for o in [Float(0), 0.35] {
                    var a = last - V3(0, o, 0)
                    for s in 1...8 {
                        let t = Float(s) / 8, b = last + (top - last) * t - V3(0, o + 0.9 * 4 * t * (1 - t), 0)
                        mesh.bar(a, b, 0.014, 0.014, sides: 3, mat: 4); a = b
                    }
                }
            }
            last = top; n += 1
        }
    }
    /// a light: it shines on the town, and it is a little ball in the sharp picture and a disc in the blurred one
    private mutating func lamp(_ p: V3, _ c: V3, _ power: Float, _ order: Float, disc: Float, bulb: Float) {
        lamps.append(RainLamp(at: V4(p, disc), col: V4(c * power, order)))
        guard bulb > 0 else { return }
        let k = UInt32(mesh.v.count)
        for j in 0...4 { for i in 0...8 {
            let a = Float(j) / 4 * .pi, b = Float(i) / 8 * 2 * .pi, n = V3(sinf(a) * cosf(b), cosf(a), sinf(a) * sinf(b))
            mesh.v.append(RainV(pos: V4(p + n * bulb, 5), nrm: V4(c, 0), uv: V4(0, 0, 9, order)))
        } }
        for j in 0..<UInt32(4) { for i in 0..<UInt32(8) { let q = k + j * 9 + i; mesh.idx += [q, q + 1, q + 9, q + 1, q + 10, q + 9] } }
    }

    /// The tea stall by the road: a tin roof on posts, a tube light, a counter with jars, a bench.
    private mutating func stall() {
        let p = V2(0.5, -36.7), h = ground(p.x, p.y).h, m = translation(V3(p.x, h, p.y)) * rotY(0.62)       // (clear of the road: a bus has to get past its roof)
        func at(_ q: V3) -> V3 { let w = m * V4(q, 1); return V3(w.x, w.y, w.z) }
        mesh.box(m, V3(-2.7, -0.6, -1.9), V3(2.7, 0.18, 1.7), mat: 1, id: 0.42)
        mesh.box(m, V3(-2.6, 0.1, -1.9), V3(2.6, 2.9, -1.75), mat: 1, id: 0.13)
        mesh.box(m, V3(-2.6, 0.1, -1.9), V3(-2.45, 2.9, 0.4), mat: 1, id: 0.13)
        mesh.box(m, V3(2.45, 0.1, -1.9), V3(2.6, 2.9, 0.4), mat: 1, id: 0.13)
        mesh.box(m, V3(-2.3, 0.1, 0.5), V3(1.2, 1.12, 1.0), mat: 1, id: 0.71)              // the counter
        mesh.box(m, V3(-2.4, 1.12, 0.42), V3(1.3, 1.18, 1.1), mat: 4)
        for i in 0..<7 { let x = -2.0 + Float(i) * 0.42; mesh.bar(at(V3(x, 1.18, 0.75)), at(V3(x, 1.18 + 0.2 + 0.1 * rng.next(), 0.75)), 0.11, 0.11, sides: 8, mat: 1, id: 0.3 + 0.09 * Float(i)) }
        for s in 0..<3 { mesh.box(m, V3(-2.3, 1.45 + 0.42 * Float(s), -1.75), V3(2.3, 1.48 + 0.42 * Float(s), -1.45), mat: 4)
            for i in 0..<14 { let x = -2.2 + Float(i) * 0.33; mesh.box(m, V3(x, 1.48 + 0.42 * Float(s), -1.7), V3(x + 0.2, 1.48 + 0.42 * Float(s) + 0.16 + 0.12 * rng.next(), -1.5), mat: 1, id: rng.next()) } }
        for x in [Float(-2.6), 2.6] { mesh.bar(at(V3(x, 0, 2.4)), at(V3(x, 2.45, 2.4)), 0.06, 0.06, mat: 4) }
        mesh.quad(at(V3(-3.1, 2.42, 2.9)), at(V3(3.1, 2.42, 2.9)), at(V3(3.1, 3.35, -2.2)), at(V3(-3.1, 3.35, -2.2)), mat: 7, id: 0.4, uv: (V2(0, 0), V2(6.2, 0), V2(6.2, 5.2), V2(0, 5.2)))
        let ridge = [at(V3(-2.9, 3.36, -2.15)), at(V3(2.9, 3.36, -2.15))].map { V2($0.x / -$0.z, $0.y / -$0.z) }
        catWalk = (ridge[0], ridge[1])
        mesh.quad(at(V3(-3.1, 3.30, -2.2)), at(V3(3.1, 3.30, -2.2)), at(V3(3.1, 2.37, 2.9)), at(V3(-3.1, 2.37, 2.9)), mat: 1, id: 0.4)
        mesh.box(m, V3(-0.9, 0.42, 2.0), V3(1.9, 0.49, 2.36), mat: 4); mesh.box(m, V3(-0.7, 0, 2.05), V3(-0.6, 0.42, 2.3), mat: 4); mesh.box(m, V3(1.6, 0, 2.05), V3(1.7, 0.42, 2.3), mat: 4)
        // the tube, cool; and a warm bulb over the stove
        let a = at(V3(-0.9, 2.62, -0.2)), b = at(V3(0.5, 2.62, -0.2)), k = mesh.v.count
        mesh.bar(a, b, 0.045, 0.045, mat: 5)
        for i in k..<mesh.v.count { mesh.v[i].nrm = V4(0.72, 0.92, 1.0, 0); mesh.v[i].uv = V4(0, 0, 9, 0.17) }
        for t in [Float(0.12), 0.5, 0.88] { lamps.append(RainLamp(at: V4(a + (b - a) * t, t == 0.5 ? 1.35 : 0.8), col: V4(V3(0.66, 0.92, 1.0) * (t == 0.5 ? 14 : 9), 0.17))) }
        lamp(at(V3(1.9, 2.1, 0.7)), V3(1.0, 0.62, 0.30), 4, 0.18, disc: 0.75, bulb: 0.06)
    }

    /// A temple tower on the slope: storeys that get smaller, each with its row of little niches, a barrel roof, strings of tiny lights.
    private mutating func gopuram() {
        let p = V2(43, -160), h = ground(p.x, p.y).h, m = translation(V3(p.x, h - 1, p.y)) * rotY(-0.32)
        func at(_ q: V3) -> V3 { let w = m * V4(q, 1); return V3(w.x, w.y, w.z) }
        var y: Float = 0, wide: Float = 6.2
        mesh.box(m, V3(-wide, 0, -3.4), V3(wide, 5.2, 3.4), mat: 8, id: 0.1); y = 5.2
        for s in 0..<6 {
            let nw = wide * 0.875, hh: Float = 2.9 - 0.22 * Float(s), dz = 3.2 * powf(0.875, Float(s))
            mesh.box(m, V3(-wide * 1.03, y, -dz * 1.05), V3(wide * 1.03, y + 0.35, dz * 1.05), mat: 8, id: 0.3)
            mesh.box(m, V3(-nw, y + 0.35, -dz * 0.9), V3(nw, y + hh, dz * 0.9), mat: 8, id: 0.2 + 0.1 * Float(s))
            // small shrines along each storey
            let n = 9 - s
            for i in 0..<n {
                let x = (Float(i) + 0.5) / Float(n) * 2 * nw - nw, r = nw / Float(n) * 0.62
                mesh.box(m, V3(x - r, y + 0.35, dz * 0.85), V3(x + r, y + hh * 0.72, dz * 1.0), mat: 8, id: 0.5 + 0.05 * Float(i % 3))
                mesh.bar(at(V3(x, y + hh * 0.68, dz * 0.93)), at(V3(x, y + hh * 0.98, dz * 0.93)), r * 0.9, r * 0.2, mat: 8, id: 0.45)
            }
            y += hh; wide = nw
        }
        mesh.bar(at(V3(-wide * 1.02, y + 0.6, 0)), at(V3(wide * 1.02, y + 0.6, 0)), 1.35, 1.35, sides: 14, mat: 8, id: 0.6)
        for i in 0..<5 { let x = (Float(i) - 2) * wide * 0.42; mesh.bar(at(V3(x, y + 1.8, 0)), at(V3(x, y + 2.9, 0)), 0.20, 0.03, mat: 8, id: 0.9) }
        // strings of lights down both sides and along the storeys
        for side in [Float(-1), 1] { for i in 0...20 {
            let t = Float(i) / 20, x = side * (6.6 + (wide * 1.1 - 6.6) * t), q = at(V3(x, 5.2 + (y - 4.6) * t, 3.5 - 1.9 * t))
            lamp(q, V3(1.0, 0.66, 0.30), 0.8, 0.10 + 0.002 * Float(i), disc: 0.42, bulb: 0.075)
        } }
        for s in 0..<3 { for i in 1..<12 {
            let x = (Float(i) / 12 * 2 - 1) * 6.0 * powf(0.875, Float(s) * 2), q = at(V3(x, 5.5 + 5.3 * Float(s), 3.6 - 0.75 * Float(s)))
            lamp(q, s == 1 ? V3(0.55, 0.95, 0.62) : V3(1.0, 0.70, 0.36), 0.6, 0.12 + 0.003 * Float(i), disc: 0.36, bulb: 0.07)
        } }
        lamp(at(V3(0, 3.2, 4.6)), V3(1.0, 0.72, 0.42), 14, 0.09, disc: 0.9, bulb: 0.12)
    }

    /// The ridge of the roof opposite, where the cat walks: its two ends as we see them (tangents)
    private(set) var catWalk = (V2(), V2())
    private var built: [V3] = []        // xz and a radius: where something stands already
    private func free(_ p: V2, _ r: Float) -> Bool { !built.contains { simd_distance(V2($0.x, $0.y), p) < $0.z + r } }

    /// nothing big close in front of us: the view over the roofs stays open
    private func clear(_ p: V2) -> Bool { -p.y > 44 || (-p.y > 24 && p.x / -p.y > 0.52) || (-p.y > 34 && p.x / -p.y < -0.34) }

    private mutating func houses() {
        built = [V3(2.0, -36.5, 4.5), V3(43, -160, 11)]
        // both sides of the road, looking at it
        var along: Float = 0, next: [Float] = [16, 30]
        for i in 1..<road.count {
            along += simd_distance(road[i], road[i - 1])
            for s in 0..<2 where along > next[s] {
                let d = simd_normalize(road[i] - road[i - 1]), out = V2(-d.y, d.x) * (s == 0 ? -1 : 1), w = rng.range(6.5, 10.5), deep = rng.range(5.5, 8)
                let p = road[i] + out * (6.2 + deep / 2), yaw = atan2f(-out.x, -out.y)
                if clear(p), free(p, w * 0.55) { house(p, yaw, w, deep, floors: rng.next() < 0.4 ? 2 : 1, near: true); built.append(V3(p.x, p.y, w * 0.6)) }
                next[s] = along + w + rng.range(3, 8)
            }
        }
        // scattered over the slope
        for _ in 0..<420 where built.count < 92 {
            let z = -30 - 200 * powf(rng.next(), 0.8), x = 4 + (rng.next() * 2 - 1) * (24 + 0.75 * -z), p = V2(x, z)
            guard nearest(p).d > 15, clear(p), free(p, 7) else { continue }
            house(p, rng.range(-0.8, 0.8), rng.range(6.5, 11), rng.range(6, 8.5), floors: rng.next() < 0.25 ? 2 : 1, near: false)
            built.append(V3(p.x, p.y, 7))
        }
    }
    private mutating func house(_ p: V2, _ yaw: Float, _ w: Float, _ d: Float, floors: Int, near: Bool) {
        let c = cosf(yaw), s = sinf(yaw)
        var base = Float(1e9), high = Float(-1e9)
        for (a, b) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] as [(Float, Float)] { let x = p.x + (a * w * c + b * d * s) / 2, z = p.y + (-a * w * s + b * d * c) / 2, h = ground(x, z).h; base = min(base, h); high = max(high, h) }
        let y0 = min(high, base + 1.6), m = translation(V3(p.x, y0, p.y)) * rotY(yaw), id = rng.next(), h = Float(floors) * 3.0 + 0.4
        let hw = w / 2, hd = d / 2
        func at(_ x: Float, _ y: Float, _ z: Float) -> V3 { let q = m * V4(x, y, z, 1); return V3(q.x, q.y, q.z) }
        mesh.box(m, V3(-hw - 0.2, -3, -hd - 0.2), V3(hw + 0.2, 0.35, hd + 0.2), mat: 1, id: 0.05)
        mesh.box(m, V3(-hw, 0.3, -hd), V3(hw, h, hd), mat: 1, id: id)
        // the roof: tiled, hipped or with gables, wide eaves against the rain
        let o: Float = 0.75, rise = (hd + o) * rng.range(0.62, 0.78), inset = rng.next() < 0.45 ? (hd + o) * 0.95 : 0, tone = rng.next(), ex = hw + o, ez = hd + o, ry = h + rise - 0.25, e = h - 0.25
        let slope = simd_length(V2(ez, rise)), L = 2 * ex, t = V2(ex - inset, 0)
        for f in [Float(1), -1] {
            mesh.quad(at(-ex * f, e, ez * f), at(ex * f, e, ez * f), at(t.x * f, ry, 0), at(-t.x * f, ry, 0), mat: 2, id: tone, uv: (V2(0, 0), V2(L, 0), V2(L - inset, slope), V2(inset, slope)))
            mesh.quad(at(-ex * f, e - 0.14, ez * f), at(ex * f, e - 0.14, ez * f), at(ex * f, e, ez * f), at(-ex * f, e, ez * f), mat: 4)
            if inset > 0 {
                let a = at(ex * f, e, ez * f), b = at(ex * f, e, -ez * f), q = at(t.x * f, ry, 0)
                mesh.tri(a, b, q, n: simd_normalize(simd_cross(b - a, q - a)), mat: 2, id: tone, uv: (V2(0, 0), V2(2 * ez, 0), V2(ez, slope)))
            } else {
                let a = at(hw * f, h - 0.1, hd * f), b = at(hw * f, h - 0.1, -hd * f), q = at(hw * f, ry - 0.2, 0)
                mesh.tri(a, b, q, n: simd_normalize(simd_cross(b - a, q - a)), mat: 1, id: id, uv: (V2(0, h), V2(d, h), V2(hd, h + rise)))
            }
        }
        mesh.bar(at(-t.x, ry + 0.02, 0), at(t.x, ry + 0.02, 0), 0.13, 0.13, sides: 6, mat: 2, id: tone)
        // a veranda with its own low roof along the front
        if near || rng.next() < 0.5 {
            let z0 = hd, z1 = hd + 2.1, yb: Float = 2.75
            mesh.quad(at(-hw, yb - 0.5, z1), at(hw, yb - 0.5, z1), at(hw, yb + 0.35, z0), at(-hw, yb + 0.35, z0), mat: 2, id: tone, uv: (V2(0, 0), V2(w, 0), V2(w, 2.3), V2(0, 2.3)))
            for i in 0..<4 { let x = -hw + 0.2 + (w - 0.4) * Float(i) / 3; mesh.bar(at(x, 0, z1 - 0.3), at(x, yb - 0.42, z1 - 0.3), 0.075, 0.06, mat: 4) }
            mesh.box(m, V3(-hw, -2, hd), V3(hw, 0.12, z1 - 0.1), mat: 1, id: 0.05)
            if rng.next() < 0.55 { lamp(at(rng.range(-hw * 0.5, hw * 0.5), 2.2, hd + 0.9), rng.next() < 0.82 ? V3(1, 0.56, 0.24) : V3(0.72, 0.92, 1), near ? 4 : 5, 0.28 + 0.6 * rng.next(), disc: 0.8, bulb: 0.07) }
        }
        // windows and a door: some rooms are lit
        for fl in 0..<floors {
            let y = 0.35 + 3.0 * Float(fl)
            for (side, len) in [(0, w), (1, d), (2, d)] as [(Int, Float)] {
                let n = max(1, Int(len / 2.6))
                for i in 0..<n {
                    let x = (Float(i) + 0.5) / Float(n) * len - len / 2, door = side == 0 && fl == 0 && i == n / 2, ww: Float = door ? 0.55 : 0.6, y0 = y + (door ? 0 : 0.95), y1 = y + 2.2
                    func f(_ u: Float, _ v: Float, _ out: Float) -> V3 { side == 0 ? at(x + u, v, hd + out) : side == 1 ? at(hw + out, v, -x - u) : at(-hw - out, v, x + u) }
                    let lit = rng.next() < 0.30, order = 0.26 + 0.72 * rng.next(), warm = rng.next()
                    mesh.quad(f(-ww - 0.12, y0 - 0.12, 0.03), f(ww + 0.12, y0 - 0.12, 0.03), f(ww + 0.12, y1 + 0.12, 0.03), f(-ww - 0.12, y1 + 0.12, 0.03), mat: 4)
                    mesh.quad(f(-ww, y0, 0.05), f(ww, y0, 0.05), f(ww, y1, 0.05), f(-ww, y1, 0.05), mat: 6, id: warm, lit: lit ? 1 : 0, order: order)
                    if lit, rng.next() < 0.42 {
                        let q = f(0, (y0 + y1) / 2, 0.25), col = warm < 0.80 ? V3(1, 0.58, 0.26) : V3(0.70, 0.92, 1)
                        lamps.append(RainLamp(at: V4(q, 0.72 + 0.3 * rng.next()), col: V4(col * 2.4, order)))
                    }
                }
            }
        }
    }

    private mutating func green() {
        // coconut palms: the tall ones that stand against the sky first
        var palms: [(V2, Float)] = [(V2(-7.5, -31), 12.5), (V2(-10.5, -34), 10), (V2(19.5, -40), 14), (V2(23, -45), 11.5), (V2(-3, -52), 14), (V2(-15, -60), 13), (V2(12.5, -60), 13), (V2(36, -78), 14), (V2(41, -84), 12)]
        for _ in 0..<260 where palms.count < 58 {
            let z = -34 - 190 * rng.next(), p = V2(4 + (rng.next() * 2 - 1) * (22 + 0.75 * -z), z)
            if nearest(p).d > 6, free(p, 1.5) { palms.append((p, rng.range(8, 14))) }
        }
        for (p, h) in palms { palm(p, h) }
        // round trees, bushes and bananas fill the gardens; a few right below the window
        for (x, z, k) in [(-2.5, -29, 0), (-0.8, -31.5, 0), (0.2, -27.5, 1), (7.6, -23.5, 0), (6.3, -21.5, 1), (4.6, -24, 1), (-5, -26.5, 1), (1.9, -30.5, 1), (-3.8, -36, 1), (-4.4, -40.5, 0), (16.5, -29.5, 0), (17.8, -27, 1), (18.6, -32, 0)] as [(Float, Float, Int)] {
            if k == 0 { banana(V2(x, z)) } else { tree(V2(x, z), rng.range(0.7, 1.2), 0.45) }
        }
        for _ in 0..<900 where built.count < 400 {
            let z = -17 - 230 * powf(rng.next(), 0.9), x = 4 + (rng.next() * 2 - 1) * (20 + 0.8 * -z), p = V2(x, z)
            guard nearest(p).d > 5.4, free(p, 1.0) else { continue }
            let k = rng.next()
            let tall = k > 0.70 && (z < -70 || clear(p))         // (no tall tree in front of the street)
            if k < 0.26, z > -120 { banana(p) } else { tree(p, tall ? rng.range(2.4, 4.2) : rng.range(0.9, 1.8), tall ? rng.range(3, 5.5) : 0.6) }
            built.append(V3(x, z, 1.2))
        }
    }
    /// Rough wet grass in the gardens close by: tufts, thickest along the road and round the bushes.
    private mutating func grass() {
        for _ in 0..<9000 {
            let z = -15 - 27 * powf(rng.next(), 0.8), p = V2(4 + (rng.next() * 2 - 1) * (4 + 0.8 * -z), z), d = nearest(p).d
            guard d > 4.0, free(p, -0.6) else { continue }
            let y = ground(p.x, p.y).h, tall = rng.range(0.10, 0.24) * (d < 5.5 ? 1.5 : 1) * (rng.next() < 0.12 ? 1.7 : 1), id = 0.10 + 0.38 * rng.next()
            for _ in 0..<5 {
                let a = rng.next() * 2 * .pi, out = V3(cosf(a), 0, sinf(a)), root = V3(p.x, y - 0.02, p.y) + out * 0.10 * rng.next(), wide = V3(-out.z, 0, out.x) * 0.022
                mesh.tri(root - wide, root + wide, root + V3(0, tall * rng.range(0.7, 1.2), 0) + out * tall * rng.range(0.2, 0.9), n: simd_normalize(V3(0, 1, 0) + out * 0.5), mat: 3, id: id, uv: (V2(0.15, 0), V2(0.15, 0), V2(1.0, 1)))
            }
        }
    }
    private mutating func palm(_ p: V2, _ h: Float) {
        let y = ground(p.x, p.y).h, lean = V2(rng.range(-1, 1), rng.range(-0.5, 0.5)) * 0.18 * h, id = rng.next()
        var a = V3(p.x, y - 0.3, p.y), top = a
        for i in 1...7 { let t = Float(i) / 7; top = V3(p.x + lean.x * t * t, y + h * t, p.y + lean.y * t * t); mesh.bar(a, top, 0.19 - 0.07 * (t - 1.0 / 7), 0.19 - 0.07 * t, mat: 4, id: 0.5); a = top }
        for f in 0..<17 {
            let az = Float(f) / 17 * 2 * .pi + rng.next() * 0.3, up = rng.range(-0.25, 1.05), len = rng.range(3.1, 4.3), dir = V3(cosf(az), 0, sinf(az)), side = V3(-dir.z, 0, dir.x)
            func spine(_ t: Float) -> V3 { top + dir * (len * (t - 0.12 * t * t * t)) + V3(0, up * len * 0.55 * t - (1.35 + 0.5 * up) * t * t * len * 0.42, 0) }
            for i in 1...26 {
                let t = Float(i) / 26, c0 = spine(t - 0.036), c1 = spine(t - 0.004), l = 0.95 * sinf(.pi * min(1, 0.12 + 0.86 * t)) + 0.12
                for s in [Float(-1), 1] {
                    let tip = (c0 + c1) / 2 + side * s * l * 0.8 + simd_normalize(c1 - c0) * l * 0.55 - V3(0, l * 0.42, 0)
                    mesh.tri(c0, c1, tip, n: simd_normalize(V3(0, 1, 0) + side * s * 0.35 + dir * (t - 0.3) * 0.7), mat: 3, id: id * 0.5, uv: (V2(t, 0), V2(t, 0), V2(t, 1)))
                }
            }
        }
    }
    private mutating func banana(_ p: V2) {
        let y = ground(p.x, p.y).h, id = 0.55 + 0.25 * rng.next()
        for _ in 0..<9 {
            let az = rng.next() * 2 * .pi, dir = V3(cosf(az), 0, sinf(az)), side = V3(-dir.z, 0, dir.x), len = rng.range(1.6, 2.6), up = rng.range(0.7, 1.4), root = V3(p.x, y, p.y) + dir * 0.15 + V3(0, 1.0, 0)
            func spine(_ t: Float) -> V3 { root + dir * len * 0.8 * t + V3(0, up * len * t - 1.1 * len * t * t, 0) }
            for i in 0..<14 {
                let t0 = Float(i) / 14, t1 = Float(i + 1) / 14, a = spine(t0), b = spine(t1), w0 = 0.36 * sinf(.pi * (0.08 + 0.9 * t0)), w1 = 0.36 * sinf(.pi * (0.08 + 0.9 * t1))
                for s in [Float(-1), 1] {
                    let n = simd_normalize(V3(0, 1, 0) - side * s * 0.4 + dir * t0), k = UInt32(mesh.v.count)
                    for (q, u) in [(a, Float(0)), (b, 0), (b + side * s * w1 - V3(0, w1 * 0.35, 0), 1), (a + side * s * w0 - V3(0, w0 * 0.35, 0), 1)] { mesh.v.append(RainV(pos: V4(q, 3), nrm: V4(n, id), uv: V4(t0, u, 0, 0))) }
                    mesh.idx += [k, k + 1, k + 2, k, k + 2, k + 3]
                }
            }
        }
    }
    private mutating func tree(_ p: V2, _ r: Float, _ up: Float) {
        // (the nearer it stands the smaller its leaves are drawn)
        let fine = max(1, min(2.6, 80 / -p.y)), y = ground(p.x, p.y).h, c = V3(p.x, y + up + r * 0.4, p.y), id = 0.2 + 0.6 * rng.next(), n = Int(min(420, 200 * r) * fine * fine * (fine > 1 ? 2 : 1.3))
        if up > 1 { mesh.bar(V3(p.x, y - 0.3, p.y), c, 0.2, 0.1, mat: 4, id: 0.5) }
        let lumps = (0..<6).map { _ in V3(rng.range(-1, 1), rng.range(-0.35, 0.7), rng.range(-1, 1)) * 0.66 }
        for _ in 0..<n {
            var d = V3(rng.range(-1, 1), rng.range(-0.8, 1), rng.range(-1, 1)); d = simd_normalize(d + V3(0.001, 0, 0))
            let l = lumps[min(5, Int(rng.next() * 6))], out = rng.next(), q = c + (l + d * (0.26 + 0.34 * out * out)) * r, s = (0.13 + 0.05 * r) / fine
            let u = simd_normalize(simd_cross(d, V3(rng.range(-1, 1), rng.range(-1, 1), rng.range(-1, 1)))) * s, w = simd_cross(d, u)
            let n = simd_normalize(l * 0.6 + d), v = V2(0.4 + 0.5 * d.y, 0.3)
            let k = UInt32(mesh.v.count)
            for (p, t) in [(q - w, v), (q + u * 0.5, v), (q + w, V2(0.5, 1)), (q - u * 0.5, v)] { mesh.v.append(RainV(pos: V4(p, 3), nrm: V4(n, id), uv: V4(t.x, t.y, 0, 0))) }
            mesh.idx += [k, k + 1, k + 2, k, k + 2, k + 3]
        }
    }
    /// Far hills, one behind the other, their tree tops as the edge.
    private mutating func ridges() {
        for (k, far) in [Float(330), 470, 700].enumerated() {
            let n = 420
            for i in 0..<n {
                func p(_ j: Int) -> V3 {
                    let u = (Float(j) / Float(n) * 2 - 1) * 1.05, s = Float(k) * 31
                    let h = 0.035 + 0.020 * Float(k) + 0.065 * fbm(u * 2.2 + s, 1.5, 3) + (0.007 - 0.0018 * Float(k)) * fbm(u * 60 + s, 7, 3)
                    return V3(u * far, h * far, -far)
                }
                let a = p(i), b = p(i + 1)
                mesh.quad(V3(a.x, -30, a.z), V3(b.x, -30, b.z), b, a, mat: 9, id: Float(k) / 3, uv: (V2(a.x, -30), V2(b.x, -30), V2(b.x, b.y), V2(a.x, a.y)))
            }
        }
    }

    // ------------------------------------------------------------------ painting
    /// Two pictures of the town from the window, sharp and blurred: what the sky lights, and what its lamps light.
    /// (dist: how far away it is, 1 / metres, for the part with the road: RAIN_FROM and RAIN_PART in 60_rain.metal)
    struct Pictures { let day, lamp, daySoft, lampSoft, dist: MTLTexture }
    static func paint(_ gpu: GPU, _ town: RainTown, small: Bool) throws -> Pictures {
        let w = small ? 2048 : 4096, h = w / 2, tile = w / 4
        func make(_ w: Int, _ h: Int, mips: Bool) throws -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: mips)
            d.usage = [.renderTarget, .shaderRead, .shaderWrite]; d.storageMode = .private
            guard let t = gpu.device.makeTexture(descriptor: d) else { throw JourneyError(description: "the town") }
            return t
        }
        let day = try make(w, h, mips: true), lamp = try make(w, h, mips: true), daySoft = try make(1024, 512, mips: false), lampSoft = try make(1024, 512, mips: false)
        let fromX = w * 7 / 16, fromY = h * 5 / 16, far = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float, width: w - fromX, height: h - fromY, mipmapped: true)
        far.usage = [.renderTarget, .shaderRead]; far.storageMode = .private
        guard let dist = gpu.device.makeTexture(descriptor: far) else { throw JourneyError(description: "the town") }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = gpu.lib.makeFunction(name: "rain_town_vs"); d.fragmentFunction = gpu.lib.makeFunction(name: "rain_town_fs")
        d.colorAttachments[0].pixelFormat = .rgba8Unorm; d.colorAttachments[1].pixelFormat = .rgba8Unorm; d.colorAttachments[2].pixelFormat = .r16Float
        d.depthAttachmentPixelFormat = GPU.depthFmt; d.rasterSampleCount = 4
        let pso = try gpu.device.makeRenderPipelineState(descriptor: d)
        d.vertexFunction = gpu.lib.makeFunction(name: "fsq_vs"); d.fragmentFunction = gpu.lib.makeFunction(name: "rain_townsky_fs")
        let sky = try gpu.device.makeRenderPipelineState(descriptor: d)
        guard let f = gpu.lib.makeFunction(name: "rain_soften") else { throw JourneyError(description: "missing rain_soften") }
        let soften = try gpu.device.makeComputePipelineState(function: f)
        let vb = gpu.buf(town.mesh.v), ib = gpu.buf(town.mesh.idx), lb = gpu.buf(town.lamps), count = town.mesh.idx.count, lights = town.lamps.count
        // tile by tile, so that no piece takes long and little memory is needed on the way
        let ms = (0..<3).map { gpu.tex(tile, tile, $0 == 2 ? .r16Float : .rgba8Unorm, .renderTarget, .memoryless, samples: 4) }, depth = gpu.tex(tile, tile, GPU.depthFmt, .renderTarget, .memoryless, samples: 4)
        let one = (0..<3).map { gpu.tex(tile, tile, $0 == 2 ? .r16Float : .rgba8Unorm, [.renderTarget, .shaderRead], .private) }
        gpu.once("rain town", pieces: 8) { cmd, k in
            let rp = MTLRenderPassDescriptor()
            for i in 0..<3 {
                rp.colorAttachments[i].texture = ms[i]; rp.colorAttachments[i].resolveTexture = one[i]
                rp.colorAttachments[i].loadAction = .dontCare; rp.colorAttachments[i].storeAction = .multisampleResolve
            }
            rp.depthAttachment.texture = depth; rp.depthAttachment.loadAction = .clear; rp.depthAttachment.storeAction = .dontCare; rp.depthAttachment.clearDepth = 1
            guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
            var part = V4(Float(k % 4) * 0.5 - 0.75, 0.5 - Float(k / 4), 4, 2), n = V4(Float(lights), Float(tile) * 2 / (2 * RainTown.half.y), 0, 0)
            e.setDepthStencilState(gpu.depthWrite); e.setCullMode(.none)
            e.setRenderPipelineState(pso)
            e.setVertexBuffer(vb, offset: 0, index: 0); e.setVertexBytes(&part, length: 16, index: 1)
            e.setFragmentBuffer(lb, offset: 0, index: 0); e.setFragmentBytes(&n, length: 16, index: 1)
            e.drawIndexedPrimitives(type: .triangle, indexCount: count, indexType: .uint32, indexBuffer: ib, indexBufferOffset: 0)
            e.setRenderPipelineState(sky); e.setDepthStencilState(gpu.depthRead); e.setFragmentBytes(&part, length: 16, index: 2)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
            if let b = cmd.makeBlitCommandEncoder() {
                for (i, t) in [day, lamp].enumerated() {
                    b.copy(from: one[i], sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: tile, height: tile, depth: 1),
                           to: t, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: k % 4 * tile, y: k / 4 * tile, z: 0))
                    if k == 7 { b.generateMipmaps(for: t) }
                }
                let x0 = max(k % 4 * tile, fromX), y0 = max(k / 4 * tile, fromY), x1 = (k % 4 + 1) * tile, y1 = (k / 4 + 1) * tile
                if x1 > x0, y1 > y0 {
                    b.copy(from: one[2], sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: x0 - k % 4 * tile, y: y0 - k / 4 * tile, z: 0), sourceSize: MTLSize(width: x1 - x0, height: y1 - y0, depth: 1),
                           to: dist, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: x0 - fromX, y: y0 - fromY, z: 0))
                }
                if k == 7 { b.generateMipmaps(for: dist) }
                b.endEncoding()
            }
        }
        gpu.once("rain town, soft", pieces: 4) { cmd, k in
            guard let c = cmd.makeComputeCommandEncoder() else { return }
            c.setComputePipelineState(soften)
            c.setTexture(day, index: 0); c.setTexture(lamp, index: 1); c.setTexture(daySoft, index: 2); c.setTexture(lampSoft, index: 3)
            GPU.slice(c, from: SIMD3<UInt32>(0, UInt32(k) * 128, 0), MTLSize(width: 1024, height: 128, depth: 1))
            c.endEncoding()
        }
        return Pictures(day: day, lamp: lamp, daySoft: daySoft, lampSoft: lampSoft, dist: dist)
    }

    /// Where a point of the town is in the pictures (tangents), and how far away.
    static func seen(_ p: V3) -> V3 { V3(p.x / -p.z, p.y / -p.z, -p.z) }
    /// The road at a distance along it (metres from our end), and its height there
    func onRoad(_ s: Float) -> V3 {
        var k = 0
        while k < along.count - 2, along[k + 1] < s { k += 1 }
        // (a curve through the points, not straight pieces: what drives there must not turn in little jerks)
        func way(_ i: Int) -> V2 { let a = max(i - 1, 0), b = min(i + 1, road.count - 1); return (road[b] - road[a]) / (along[b] - along[a]) }
        let h = along[k + 1] - along[k], t = clamp01((s - along[k]) / h), u = 1 - t
        let p = road[k] * ((1 + 2 * t) * u * u) + road[k + 1] * ((3 - 2 * t) * t * t) + (way(k) * (t * u * u) - way(k + 1) * (t * t * u)) * h
        return V3(p.x, RainTown.hill(p.x, p.y), p.y)
    }
}

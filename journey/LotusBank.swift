// Clawper — Koi Pond: the far side of the tank, built once: steps of worn granite, the frangipani that leans over them, palms, the bathing house, the lamps.
import Metal
import simd

final class LotusBank {
    private(set) var vb, ib: MTLBuffer!
    /// how much of it the view ahead needs, and all of it (the rest stands on both sides: seen from the screens beside the main one)
    private(set) var count = 0, countAll = 0
    /// per point: a bit for every lamp that shines on it
    private(set) var near: MTLBuffer!
    /// where the lamps stand on the steps
    private(set) var lamps: [V3] = [], sideLamps: [V3] = []
    /// lamps that drift on the water come between these two in the list the shaders read
    static let adrift = 6
    /// the tips of the frangipani, where its flowers let go
    private(set) var tips: [V3] = []
    /// where the water meets the steps on the left, far away, on the right
    static let left: Float = -6.2, far: Float = -9.3, right: Float = 9.6
    static let rise: Float = 0.17, run: Float = 0.46, first: Float = 0.050, high = 6
    static func top(_ k: Int) -> Float { first + Float(k) * rise }

    private var v: [LotusVert] = [], idx: [UInt32] = [], sideIdx: [UInt32] = []
    private var rng = Rng(20261223)
    /// Builds something that only the screens beside the main one see, with dice of its own.
    private func aside(_ salt: UInt64, _ make: () -> Void) {
        let n = idx.count, dice = rng
        rng = Rng(salt); make(); rng = dice
        sideIdx += idx[n...]; idx.removeSubrange(n...)
    }

    init(gpu: GPU) {
        v.reserveCapacity(160_000); idx.reserveCapacity(600_000)
        let corner = V3(LotusBank.left, 0, LotusBank.far), wide = LotusBank.right - LotusBank.left
        steps(from: corner, along: V3(1, 0, 0), back: V3(0, 0, -1), from: -3.4, to: 25, shown: wide + 3.3)
        steps(from: corner, along: V3(0, 0, 1), back: V3(-1, 0, 0), from: -3.4, to: 8, shown: 19)
        ground(); ferns(); frangipani(root: V3(-4.9, LotusBank.top(4) - 0.06, -11.5), lean: V3(0.62, 0.80, 0.42), long: 0.92); palms(); bananas(); house(); lights()
        aside(41) { sides() }
        count = idx.count; countAll = count + sideIdx.count
        vb = gpu.buf(v); ib = gpu.buf(idx + sideIdx)
        // fifty lamps are too many to ask at every point: which of them can reach it
        let all = Array(lamps.enumerated()) + sideLamps.enumerated().map { ($0.offset + lamps.count + LotusBank.adrift, $0.element) }
        near = gpu.buf(v.map { p in
            var m = SIMD4<UInt32>()
            for (i, l) in all where i < 96 && abs(l.x - p.pos.x) < 2.2 && abs(l.y - p.pos.y) < 2.2 && simd_distance_squared(l, V3(p.pos.x, p.pos.y, p.pos.z)) < 5 { m[i >> 5] |= 1 << UInt32(i & 31) }
            return m
        })
        v = []; idx = []; sideIdx = []
    }

    // ------------------------------------------------------------------ small tools
    /// A sheet of points; its normals from its own shape.
    private func sheet(_ nu: Int, _ nv: Int, mat: Float, sway: (Int, Int) -> Float = { _, _ in 0 }, flip: Bool = false, uv: (Int, Int) -> V4, _ at: (Int, Int) -> V3) {
        let base = UInt32(v.count), row = UInt32(nu + 1)
        var p: [V3] = []; p.reserveCapacity((nu + 1) * (nv + 1))
        for j in 0...nv { for i in 0...nu { p.append(at(i, j)) } }
        for j in 0...nv { for i in 0...nu {
            func q(_ a: Int, _ b: Int) -> V3 { p[min(max(b, 0), nv) * (nu + 1) + min(max(a, 0), nu)] }
            var n = simd_cross(q(i + 1, j) - q(i - 1, j), q(i, j + 1) - q(i, j - 1))
            let l = simd_length(n); n = l < 1e-9 ? V3(0, 1, 0) : n / l
            v.append(LotusVert(pos: V4(p[j * (nu + 1) + i], mat), nrm: V4(flip ? -n : n, sway(i, j)), uv: uv(i, j)))
        } }
        for j in 0..<UInt32(nv) { for i in 0..<UInt32(nu) { let a = base + j * row + i; idx += [a, a + 1, a + row, a + 1, a + row + 1, a + row] } }
    }
    private func tube(_ path: [V3], _ radii: [Float], sides: Int, mat: Float, sway: (Int) -> Float = { _ in 0 }, ao: (Int) -> Float = { _ in 1 }) {
        var x = V3(1, 0, 0), along: Float = 0
        var rings: [(V3, V3, V3, Float)] = []
        for (i, p) in path.enumerated() {
            let t = simd_normalize(path[min(i + 1, path.count - 1)] - path[max(i - 1, 0)])
            if i == 0 { x = simd_normalize(simd_cross(t, abs(t.z) < 0.8 ? V3(0, 0, 1) : V3(1, 0, 0))) }
            x = simd_normalize(x - t * simd_dot(x, t))
            if i > 0 { along += simd_distance(p, path[i - 1]) }
            rings.append((p, x, simd_cross(t, x), along))
        }
        let base = UInt32(v.count), row = UInt32(sides + 1)
        for (j, r) in rings.enumerated() { for i in 0...sides {
            let a = Float(i) / Float(sides) * 2 * .pi, n = r.1 * cosf(a) + r.2 * sinf(a)
            v.append(LotusVert(pos: V4(r.0 + n * radii[j], mat), nrm: V4(n, sway(j)), uv: V4(Float(i) / Float(sides), r.3, ao(j), 0)))
        } }
        for j in 0..<UInt32(path.count - 1) { for i in 0..<UInt32(sides) { let a = base + j * row + i; idx += [a, a + 1, a + row, a + 1, a + row + 1, a + row] } }
    }
    /// Something turned on a wheel: (radius, height) from its foot up.
    private func turned(_ at: V3, _ cut: [V2], mat: Float, sides: Int = 20) {
        sheet(sides, cut.count - 1, mat: mat, flip: true, uv: { i, j in V4(Float(i) / Float(sides), cut[j].y, 0.6 + 0.4 * min(1, cut[j].y / 0.06), 0) }) { i, j in
            let a = Float(i) / Float(sides) * 2 * .pi
            return at + V3(cosf(a) * cut[j].x, cut[j].y, sinf(a) * cut[j].x)
        }
    }

    // ------------------------------------------------------------------ the steps
    private func steps(from o: V3, along a: V3, back b: V3, from s0: Float, to s1: Float, shown: Float) {
        let under = simd_cross(a, b).y < 0, r: Float = 0.026, rise = LotusBank.rise, run = LotusBank.run
        for k in -2...LotusBank.high {
            let top = LotusBank.top(k), last = k == LotusBank.high
            // the bed of mortar the blocks lie in: seen only where they do not quite meet
            let bed = [V2(0.030, -rise - 0.02), V2(0.030, -0.030), V2(run + 0.05, -0.030)]
            sheet(24, 2, mat: 0, flip: under, uv: { i, j in V4(s0 + (s1 - s0) * Float(i) / 24, 0.4, 0, 0.5) }) { i, j in
                o + a * (s0 + (shown - s0) * Float(i) / 24) + b * (Float(k) * run + bed[j].x) + V3(0, top + bed[j].y, 0)
            }
            var s = s0 + rng.range(-0.6, 0)
            // (the blocks past s1 are for the screens beside the main one)
            func block() {
                let len = rng.range(1.7, 3.3), seed = rng.next(), dy = rng.range(-0.010, 0.010), out = rng.range(-0.012, 0.014), tip = rng.range(-0.008, 0.008)
                // the outline: up the riser, round the worn edge, back over the tread
                let depth = last ? Float(0.9) : run + 0.05
                let cut: [(V2, Float)] = [(V2(0, -rise - 0.02), depth + rise), (V2(0, -rise * 0.5), depth + rise * 0.5), (V2(0, -r * 1.3), depth + r), (V2(r * 0.30, -r * 0.35), depth), (V2(r * 1.25, 0), depth - r),
                                          (V2(0.12, 0), depth - 0.12), (V2(0.26, 0), depth - 0.26), (V2(depth - 0.05, 0), 0.04), (V2(depth, 0), 0)]
                let nu = max(6, Int(len / 0.11))
                let far = s > 11 && a.x > 0.5
                if s >= shown { s += len + 0.006; return }
                sheet(far ? 4 : nu, cut.count - 1, mat: 0, flip: under, uv: { i, j in
                    let f = Float(i) / Float(far ? 4 : nu) * len
                    return V4(s + f, cut[j].1, min(f, len - f), seed)
                }) { i, j in
                    let f = Float(i) / Float(far ? 4 : nu) * len, x = s + f, e = min(f, len - f)
                    let c = cut[j].0, end: Float = 0.013 * (1 - smooth(0, 0.035, e))
                    let rough = fbm(x * 5 + seed * 40, c.x * 5 + c.y * 9 + Float(k) * 7, 3) - 0.5, chip = max(0, fbm(x * 9, seed * 30 + Float(k), 3) - 0.60) * (j >= 2 && j <= 4 ? 0.16 : 0)
                    let worn = -0.014 * smooth(0.10, 0.02, abs(c.x - 0.10)) * (0.5 + 0.5 * sinf(x * 0.9 + 1))
                    let y = top + dy + c.y - end + (c.x > 0.01 ? rough * 0.016 + worn : 0) - chip * 0.6 + tip * (f / len - 0.5)
                    let d = Float(k) * run + c.x + out - (c.x < 0.01 ? rough * 0.018 : 0) + end + chip
                    return o + a * x + b * d + V3(0, y, 0)
                }
                s += len + 0.006
            }
            while s < s1 { block() }
            aside(UInt64(900 + k + Int(a.z) * 20)) { while s < shown { block() } }
        }
    }
    /// The banks on both sides, all the way round behind us: the steps go on, then ground, a thicket, trees.
    private func sides() {
        let back = Float(LotusBank.high) * LotusBank.run, y = LotusBank.top(LotusBank.high), L = LotusBank.left - back, R = LotusBank.right + back
        steps(from: V3(LotusBank.right, 0, LotusBank.far), along: V3(0, 0, 1), back: V3(1, 0, 0), from: -3.4, to: 21, shown: 21)
        for (x0, way) in [(L - 0.7, Float(-1)), (R + 0.7, Float(1))] {
            sheet(16, 20, mat: 0, uv: { i, j in V4(Float(i) * 1.3, Float(j) * 1.4 + 1, 0.5, 0.3) }) { i, j in
                let x = x0 + way * Float(i) * 1.6, z = -13.2 + Float(j) * 1.6
                return V3(x, y - 0.004 + 0.05 * fbm(x, z, 3), z)
            }
            for _ in 0..<150 {
                let at = V3(x0 + way * rng.range(-0.1, 2.4), 1.0, rng.range(-11.5, 9)), hue = rng.next(), tall = rng.range(0.28, 0.70) * (0.7 + 0.5 * fbm(at.z * 0.6, 3, 2))
                for _ in 0..<7 { let a = rng.range(0, 6.283); frond(at, V3(cosf(a), 0, sinf(a)), tall * rng.range(0.7, 1.2), rng.range(0.9, 2.2), hue) }
            }
            // ferns and moss in the joints
            for _ in 0..<110 {
                let k = min(6, Int(rng.next() * rng.next() * 7.5)), d = Float(k + 1) * LotusBank.run - 0.02
                let at = V3(way < 0 ? LotusBank.left - d : LotusBank.right + d, LotusBank.top(k), rng.range(-8.6, 8)), out = V3(-way, 0, 0), big = rng.next() < 0.5
                for _ in 0..<(big ? 9 : 14) {
                    let a = rng.range(-1.35, 1.35), side = V3(0, 0, 1), dir = simd_normalize(out * cosf(a) + side * sinf(a)), up = rng.range(0.6, 1.5), hue = rng.next()
                    if big { frond(at, dir, rng.range(0.16, 0.36), up, hue) } else { blade(at + dir * rng.range(0, 0.05) + side * rng.range(-0.07, 0.07), dir, rng.range(0.04, 0.09), 0.007, up, mat: 1, hue: hue, sway: 0.1) }
                }
            }
        }
        bananas([(-12.2, -9.2, 1.1), (-13.0, -6.0, 1.3), (-11.8, -2.6, 1.0), (-13.6, 0.6, 1.35), (-12.2, 4.4, 1.15), (15.4, -10.2, 1.25), (16.6, -7.0, 1.05), (15.6, -3.6, 1.3), (17.2, 3.0, 1.35), (15.8, 6.2, 1.1)])
        palms([(V3(-15.5, 1, -10.5), 7.4, 0.8), (V3(-18, 1, -4), 7.0, 1.0), (V3(-14.6, 1, 2.2), 7.8, 0.7), (V3(-22, 1, -14), 7.6, 0.4), (V3(-21, 1, 4), 7.2, 0.9),
               (V3(19, 1, -12), 7.2, -0.9), (V3(17.4, 1, -5.4), 7.9, -0.8), (V3(22, 1, -2), 7.4, -0.6), (V3(18.6, 1, 4.6), 7.2, -1.0), (V3(26, 1, -9), 7.6, 0.5)])
        let main = tips
        frangipani(root: V3(LotusBank.right + 2.2, LotusBank.top(4) - 0.06, -0.6), lean: V3(-0.66, 0.78, 0.10), long: 0.98)
        frangipani(root: V3(LotusBank.left - 2.3, LotusBank.top(5) - 0.06, -4.4), lean: V3(0.40, 0.90, 0.25), long: 0.72)
        tips = main
        // two pillars of stone with a lamp on each, and a few bowls along the steps
        for at in [V3(L + 0.55, LotusBank.top(5), 0.4), V3(R - 0.55, LotusBank.top(5), -5.2)] {
            turned(at, [V2(0.26, 0), V2(0.26, 0.10), V2(0.20, 0.14), V2(0.15, 0.20), V2(0.13, 0.55), V2(0.17, 0.60), V2(0.17, 0.66), V2(0.12, 0.72), V2(0.105, 1.10), V2(0.13, 1.15), V2(0.175, 1.20), V2(0.175, 1.25), V2(0.0, 1.255)], mat: 0, sides: 24)
            turned(at + V3(0, 1.252, 0), LotusBank.bowl, mat: 9, sides: 14); sideLamps.append(at + V3(0, 1.29, 0.03))
        }
        for i in 0..<16 {
            let k = [0, 2, 1, 3, 1, 0, 3, 2][i % 8], d = Float(k) * LotusBank.run + 0.10, left = i < 8
            let at = V3(left ? LotusBank.left - d : LotusBank.right + d, LotusBank.top(k) + 0.002, (left ? -5.2 : -6.4) + Float(i % 8) * 1.15 + rng.range(-0.4, 0.4))
            turned(at, LotusBank.bowl, mat: i % 3 == 0 ? 9 : 10, sides: 14); sideLamps.append(at + V3(left ? 0.03 : -0.03, 0.038, 0))
        }
    }
    private func ground() {
        let y = LotusBank.top(LotusBank.high) - 0.004, z0: Float = -9.3 - LotusBank.run * 6 - 0.7
        sheet(40, 12, mat: 0, flip: false, uv: { i, j in V4(Float(i) * 1.3, Float(j) * 1.4 + 1, 0.5, 0.3) }) { i, j in
            let x = -26 + Float(i) * 1.4, z = z0 - Float(j) * 1.6
            return V3(x, y + 0.05 * fbm(x, z, 3), z)
        }
    }
    /// Ferns and tufts of moss out of the joints.
    private func ferns() {
        // a thicket along the top, which hides where the steps end
        for i in 0..<210 {
            let left = i % 6 == 0, s = left ? rng.range(-3, 7) : rng.range(-7, 19), d = Float(6) * LotusBank.run + rng.range(0.5, 2.6)
            let at = left ? V3(-6.2 - d, 1.0, -9.3 + s) : V3(-6.2 + s, 1.0, -9.3 - d)
            if simd_distance(V2(at.x, at.z), V2(-4.9, -11.5)) < 0.5 { continue }
            let hue = rng.next(), tall = rng.range(0.26, 0.62) * (0.7 + 0.5 * fbm(s * 0.6, 3, 2))
            for _ in 0..<7 { let a = rng.range(0, 6.283); frond(at, V3(cosf(a), 0, sinf(a)), tall * rng.range(0.7, 1.2), rng.range(0.9, 2.2), hue) }
        }
        for _ in 0..<190 {
            let left = rng.next() < 0.22, k = min(6, Int(rng.next() * rng.next() * 7.5)), s = left ? rng.range(0, 7) : rng.range(-0.3, 16)
            // in the corner at the foot of a riser
            let d = Float(k + 1) * LotusBank.run - 0.02, y = LotusBank.top(k)
            let at = left ? V3(-6.2 - d, y, -9.3 + s) : V3(-6.2 + s, y, -9.3 - d), out = left ? V3(1, 0, 0) : V3(0, 0, 1)
            let big = rng.next() < 0.45, n = big ? 9 : 14
            for _ in 0..<n {
                let a = rng.range(-1.35, 1.35), side = simd_cross(V3(0, 1, 0), out), dir = simd_normalize(out * cosf(a) + side * sinf(a))
                let len = big ? rng.range(0.16, 0.36) : rng.range(0.04, 0.09), up = rng.range(0.6, 1.5), hue = rng.next()
                if big { frond(at, dir, len, up, hue) } else { blade(at + dir * rng.range(0, 0.05) + side * rng.range(-0.07, 0.07), dir, len, 0.007, up, mat: 1, hue: hue, sway: 0.1) }
            }
        }
    }
    private func arc(_ at: V3, _ dir: V3, _ len: Float, _ up: Float, _ t: Float) -> V3 { at + dir * (len * t * (1 - 0.15 * t)) + V3(0, len * (up * t - (up * 0.75 + 0.25) * t * t), 0) }
    private func blade(_ at: V3, _ dir: V3, _ len: Float, _ w: Float, _ up: Float, mat: Float, hue: Float, sway: Float) {
        let side = simd_normalize(simd_cross(dir, V3(0, 1, 0)))
        sheet(1, 3, mat: mat, sway: { _, j in sway * Float(j) / 3 }, uv: { _, j in V4(Float(j) / 3, Float(j) / 3, 0.4 + 0.2 * Float(j), hue) }) { i, j in
            let t = Float(j) / 3; return self.arc(at, dir, len, up, t) + side * ((Float(i) * 2 - 1) * w * (1 - t * t))
        }
    }
    private func frond(_ at: V3, _ dir: V3, _ len: Float, _ up: Float, _ hue: Float) {
        let side = simd_normalize(simd_cross(dir, V3(0, 1, 0)))
        for j in 0..<13 {
            let t = 0.12 + 0.86 * Float(j) / 13, p = arc(at, dir, len, up, t), q = arc(at, dir, len, up, t + 0.035), f = simd_normalize(q - p)
            let w = len * 0.24 * sinf(.pi * min(1, t * 0.86 + 0.10))
            for sd: Float in [-1, 1] {
                let tip = p + (side * sd + f * 0.45 - V3(0, 0.25, 0)) * w, b = UInt32(v.count), n = V4(simd_normalize(V3(0, 1, 0) + side * sd * 0.3), 0.25 * t)
                v.append(LotusVert(pos: V4(p - f * len * 0.020, 1), nrm: n, uv: V4(t * 0.7, 0, 1, hue))); v.append(LotusVert(pos: V4(p + f * len * 0.034, 1), nrm: n, uv: V4(t * 0.7, 0, 1, hue))); v.append(LotusVert(pos: V4(tip, 1), nrm: n, uv: V4(0.5 + 0.5 * t, 1, 1, hue)))
                idx += [b, b + 1, b + 2]
            }
        }
    }

    // ------------------------------------------------------------------ the frangipani: thick limbs that fork and fork, a rosette of long leaves at every tip
    private func frangipani(root: V3, lean: V3, long: Float) {
        func grow(_ p: V3, _ dir: V3, _ len: Float, _ r: Float, _ level: Int) {
            let n = 6
            var path = [p], radii = [r * (level == 0 ? 1.35 : 1.04)], d = dir
            let bow = V3(rng.range(-0.25, 0.25), rng.range(0.05, 0.30), rng.range(-0.25, 0.25))
            for i in 1...n {
                d = simd_normalize(d + bow / Float(n))
                path.append(path[i - 1] + d * len / Float(n))
                radii.append(r * mixf(1, 0.80, Float(i) / Float(n)))
            }
            let high = Float(level) / 6
            tube(path, radii, sides: level < 2 ? 14 : 8, mat: 2, sway: { _ in high * high }, ao: { _ in 0.55 + 0.45 * high })
            let end = path[n]
            if level >= 5 || (level == 4 && rng.next() < 0.25) { rosette(end, d); return }
            let kids = level == 0 ? 3 : (rng.next() < (level < 3 ? 0.42 : 0.25) ? 3 : 2)
            let spin = rng.range(0, 2 * .pi)
            let x = simd_normalize(simd_cross(d, abs(d.y) < 0.9 ? V3(0, 1, 0) : V3(1, 0, 0))), y = simd_cross(d, x)
            for c in 0..<kids {
                let a = spin + Float(c) * 2 * .pi / Float(kids) + rng.range(-0.3, 0.3), open = rng.range(0.50, 0.82)
                var q = d * cosf(open) + (x * cosf(a) + y * sinf(a)) * sinf(open)
                q = simd_normalize(q + V3(0.12, 0.16, 0.13))                      // it reaches for the light over the water
                if q.y < -0.15 { q.y = -0.15 }
                grow(end - d * r * 0.3, q, len * rng.range(0.66, 0.86), r * 0.70, level + 1)
            }
        }
        grow(root, simd_normalize(lean), long, 0.150 * long / 0.92, 0)
    }
    private func rosette(_ p: V3, _ d: V3) {
        tips.append(p)
        let x = simd_normalize(simd_cross(d, V3(0.3, 0.2, 1))), y = simd_cross(d, x), n = 10 + Int(rng.next() * 5)
        for i in 0..<n {
            let a = Float(i) * 2.399 + rng.range(-0.2, 0.2), rise = mixf(0.95, -0.10, Float(i) / Float(n)), out = simd_normalize(x * cosf(a) + y * sinf(a) + d * rise)
            let len = rng.range(0.19, 0.31), side = simd_normalize(simd_cross(out, d + V3(0.01, 0, 0))), hue = rng.next(), droop = rng.range(0.10, 0.42)
            let from = p - d * (0.05 * Float(i) / Float(n))
            let up = simd_cross(side, out)
            sheet(2, 5, mat: 3, sway: { _, j in 0.8 + 0.06 * Float(j) }, uv: { i, j in V4(Float(i - 1), Float(j) / 5, 0.45 + 0.11 * Float(j), hue) }) { i, j in
                let t = Float(j) / 5, w = len * 0.155 * powf(sinf(.pi * min(1, 0.10 + 0.86 * t)), 0.75)
                return from + out * (len * (0.10 + 0.95 * t)) + side * (Float(i - 1) * w) + up * (abs(Float(i - 1)) * w * 0.28) - V3(0, droop * len * t * t, 0)
            }
        }
        guard rng.next() < 0.62 else { return }
        let c = p + d * 0.10
        for _ in 0..<(3 + Int(rng.next() * 5)) {
            let f = simd_normalize(d + V3(rng.range(-0.8, 0.8), rng.range(-0.2, 0.8), rng.range(-0.8, 0.8))), at = c + f * rng.range(0.05, 0.11)
            let u = simd_normalize(simd_cross(f, V3(0.2, 0.9, 0.4))), w = simd_cross(f, u), spin = rng.range(0, 6)
            for k in 0..<5 {
                let a = spin + Float(k) * 1.2566, o = u * cosf(a) + w * sinf(a), s = simd_cross(f, o)
                sheet(2, 3, mat: 4, sway: { _, _ in 1 }, uv: { i, j in V4(Float(i - 1), Float(j) / 3, 0.75 + 0.08 * Float(j), 0) }) { i, j in
                    let t = Float(j) / 3, wd = 0.021 * powf(sinf(.pi * min(1, 0.12 + 0.76 * t)), 0.8)
                    return at + o * (0.050 * t) + s * (Float(i - 1) * wd + 0.010 * t * t) + f * (0.016 * t - 0.016 * t * t + Float(i - 1) * 0.006)
                }
            }
        }
    }

    // ------------------------------------------------------------------ palms
    private static let palmsAhead: [(V3, Float, Float)] = [(V3(-11.5, 1.0, -17.5), 7.4, 0.9), (V3(-3.4, 1.0, -20.5), 6.6, -0.6), (V3(0.9, 1.0, -25), 6.2, 0.8), (V3(2.6, 1.0, -31), 6.9, -0.5), (V3(10.8, 1.0, -21), 7.8, -1.0),
                                           (V3(-8.5, 1.0, -33), 6.6, 0.5), (V3(-15, 1.0, -30), 7.6, 0.8), (V3(14.5, 1.0, -30), 7.4, -0.8), (V3(18.5, 1.0, -22), 7.6, -0.6), (V3(7.6, 1.0, -36), 7.6, 0.6), (V3(-1.6, 1.0, -39), 7.6, 0.3)]
    private func palms(_ list: [(V3, Float, Float)] = palmsAhead) {
        for (at, high, lean) in list {
            var path: [V3] = [], r: [Float] = []
            for i in 0...12 {
                let t = Float(i) / 12
                path.append(at + V3(lean * t * t * 1.5, high * t, 0.4 * lean * t * t)); r.append(0.17 - 0.075 * t + 0.09 * expf(-t * 14))
            }
            tube(path, r, sides: 9, mat: 5, sway: { powf(Float($0) / 12, 2) * 1.6 })
            let top = path[12], turn = rng.range(0, 6)
            for k in 0..<21 {
                let a = turn + Float(k) * 2.399, young = Float(k) / 21, up = mixf(-0.55, 1.35, young), len = rng.range(2.3, 3.0) * mixf(0.9, 1, young)
                palmLeaf(top, simd_normalize(V3(cosf(a), 0, sinf(a))), len, up, rng.next())
            }
        }
    }
    private func palmLeaf(_ at: V3, _ dir: V3, _ len: Float, _ up: Float, _ hue: Float) {
        func spine(_ t: Float) -> V3 { at + dir * (len * (t - 0.22 * t * t)) + V3(0, len * (0.42 * up * t - 0.62 * t * t), 0) }
        tube((0...6).map { spine(Float($0) / 6) }, (0...6).map { 0.022 * (1 - 0.8 * Float($0) / 6) }, sides: 4, mat: 6, sway: { 1.6 + Float($0) * 0.25 }, ao: { _ in 0.7 })
        let side = simd_normalize(simd_cross(dir, V3(0, 1, 0)))
        // (fewer and broader than in life, and blunt: from here finer ones would only glitter)
        let n = 25
        for j in 1..<n {
            let t = 0.10 + 0.90 * Float(j) / Float(n), p = spine(t), f = simd_normalize(spine(t + 0.02) - p)
            let l = len * 0.30 * powf(sinf(.pi * min(1, 0.14 + 0.80 * t)), 0.6)
            for sd: Float in [-1, 1] {
                let o = simd_normalize(side * sd * 0.82 + f * 0.55 + V3(0, -0.15, 0)), n = V4(simd_normalize(V3(0, 1, 0) + side * sd * 0.55), 2.1), w = f * 0.044
                let b = UInt32(v.count), mid = p + o * l * 0.55 - V3(0, l * 0.10, 0), tip = p + o * l - V3(0, l * 0.48, 0)
                for (q, y) in [(p - w * 0.6, Float(0)), (p + w * 0.6, 0), (mid - w * 0.75, 0.55), (mid + w * 0.75, 0.55), (tip - w * 0.35, 1), (tip + w * 0.35, 1)] { v.append(LotusVert(pos: V4(q, 6), nrm: n, uv: V4(1, y, 0.55 + 0.45 * t, hue))) }
                idx += [b, b + 1, b + 2, b + 1, b + 3, b + 2, b + 2, b + 3, b + 4, b + 3, b + 5, b + 4]
            }
        }
    }

    /// Banana plants in clumps behind the steps: broad torn leaves on short soft trunks.
    private static let bananasAhead: [(Float, Float, Float)] = [(-8.6, -14.2, 1.0), (-6.9, -15.6, 1.15), (-2.2, -15.8, 0.95), (-0.9, -17.0, 1.2), (1.0, -16.4, 0.85), (10.4, -16.0, 1.15), (11.8, -14.8, 0.9), (14.6, -17, 1.2), (-12.5, -16, 1.3), (18, -16, 1.1)]
    private func bananas(_ list: [(Float, Float, Float)] = bananasAhead) {
        for (x, z, big) in list {
            for _ in 0..<3 {
                let at = V3(x + rng.range(-0.7, 0.7), 0.95, z + rng.range(-0.5, 0.5)), high = big * rng.range(0.7, 1.5)
                tube([at, at + V3(0.03, high * 0.5, 0.02), at + V3(0.05, high, 0.03)], [0.13, 0.10, 0.06], sides: 8, mat: 11, ao: { 0.32 + 0.2 * Float($0) })
                let turn = rng.range(0, 6)
                for k in 0..<8 {
                    let a = turn + Float(k) * 2.399, dir = V3(cosf(a), 0, sinf(a)), len = big * rng.range(1.0, 1.65), up = mixf(0.35, 1.7, Float(k) / 8), hue = rng.next(), side = V3(-dir.z, 0, dir.x), top = at + V3(0.05, high, 0.03), torn = rng.range(0, 9)
                    sheet(6, 12, mat: 6, sway: { _, j in 0.4 + Float(j) * 0.12 }, uv: { i, j in V4(Float(i - 3) / 3, Float(j) / 12, 0.45 + 0.045 * Float(j), hue) }) { i, j in
                        let t = Float(j) / 12, s = Float(i - 3) / 3, w = len * 0.17 * powf(sinf(.pi * min(1, 0.04 + 0.93 * t)), 0.55) * smooth(0.02, 0.18, t)
                        let tear = abs(s) * 0.05 * sinf(Float(j) * 2.7 + torn)
                        return top + dir * (len * (t - 0.18 * t * t)) + V3(0, len * (up * 0.62 * t - (0.35 + 0.40 * up) * t * t) + abs(s) * w * (0.30 - 0.75 * t) + tear * 0.6, 0) + side * (s * w)
                    }
                }
            }
        }
    }

    // ------------------------------------------------------------------ the bathing house: plastered posts under a steep roof of clay tiles
    private func box(_ c: V3, _ h: V3, mat: Float, plaster: Float) {
        let f: [(V3, V3, V3)] = [(V3(1, 0, 0), V3(0, 0, -1), V3(0, 1, 0)), (V3(-1, 0, 0), V3(0, 0, 1), V3(0, 1, 0)), (V3(0, 0, 1), V3(1, 0, 0), V3(0, 1, 0)), (V3(0, 1, 0), V3(1, 0, 0), V3(0, 0, -1)), (V3(0, -1, 0), V3(1, 0, 0), V3(0, 0, 1))]
        for (n, a, b) in f {
            let k = UInt32(v.count)
            for (x, y) in [(Float(-1), Float(-1)), (1, -1), (1, 1), (-1, 1)] {
                let p = c + (n + a * x + b * y) * h
                v.append(LotusVert(pos: V4(p, mat), nrm: V4(n, 0), uv: V4(simd_dot(p, a), p.y, y < 0 ? 0.6 : 0.9, plaster)))
            }
            idx += [k, k + 1, k + 2, k, k + 2, k + 3]
        }
    }
    private func house() {
        let c = V3(5.6, 1.02, -18.4), w: Float = 3.5, d: Float = 2.0, eave: Float = 1.75, ridge: Float = 3.55
        box(c + V3(0, 0.16, 0), V3(w - 0.35, 0.16, d - 0.35), mat: 8, plaster: 1)
        for i in 0..<5 { let x = -w + 0.75 + Float(i) * (2 * w - 1.5) / 4
            box(c + V3(x, 1.0, d - 0.65), V3(0.13, 0.75, 0.13), mat: 8, plaster: 1)
            box(c + V3(x, 1.68, d - 0.65), V3(0.19, 0.06, 0.19), mat: 8, plaster: 1) }
        box(c + V3(0, 1.0, -0.4), V3(w - 0.6, 0.8, 0.10), mat: 8, plaster: 1)
        box(c + V3(0, 1.80, d - 0.65), V3(w - 0.45, 0.06, 0.09), mat: 8, plaster: 0)
        // the roof: four slopes, a little hollow, the short ridge carrying a gable at each end
        func slope(_ a: V3, _ b: V3, _ p: V3, _ q: V3) {
            let across = simd_distance(a, b), up = simd_distance((a + b) * 0.5, (p + q) * 0.5)
            sheet(16, 8, mat: 7, uv: { i, j in V4((Float(i) / 16 - 0.5) * mixf(across, simd_distance(p, q), Float(j) / 8), Float(j) / 8 * up, 1, 0) }) { i, j in
                let s = Float(i) / 16, t = Float(j) / 8
                return (a + (b - a) * s) * (1 - t) + (p + (q - p) * s) * t - V3(0, 0.16 * 4 * t * (1 - t) - 0.05 * powf(abs(2 * s - 1), 4) * (1 - t), 0)
            }
        }
        let a = c + V3(-w, eave, d), b = c + V3(w, eave, d), e = c + V3(w, eave, -d), f = c + V3(-w, eave, -d), p = c + V3(-w * 0.52, ridge, 0), q = c + V3(w * 0.52, ridge, 0)
        slope(a, b, p, q); slope(b, e, q, q); slope(f, a, p, p); slope(e, f, q, p)
        tube([p - V3(0.25, 0, 0), q + V3(0.25, 0, 0)], [0.07, 0.07], sides: 8, mat: 7)
        turned(p + V3(-0.1, 0.02, 0), [V2(0.05, 0), V2(0.07, 0.08), V2(0.03, 0.14), V2(0.05, 0.20), V2(0.0, 0.34)], mat: 9, sides: 10)
        turned(q + V3(0.1, 0.02, 0), [V2(0.05, 0), V2(0.07, 0.08), V2(0.03, 0.14), V2(0.05, 0.20), V2(0.0, 0.34)], mat: 9, sides: 10)
    }

    // ------------------------------------------------------------------ lamps: bowls of clay and brass along the steps, one tall brass stand
    static let bowl: [V2] = [V2(0.0, 0.0), V2(0.022, 0.0), V2(0.030, 0.006), V2(0.046, 0.022), V2(0.052, 0.034), V2(0.047, 0.034), V2(0.036, 0.022), V2(0.0, 0.016)]
    private func lights() {
        for k in 0...5 {
            var x: Float = -5.9 + rng.range(0, 0.5) + Float(k) * 0.15
            while x < 7.6 {
                let y = LotusBank.top(k), at = V3(x, y + 0.002, -9.3 - Float(k) * LotusBank.run - rng.range(0.07, 0.13))
                if !(abs(x + 4.4) < 0.45 && k >= 4), lamps.count < 44, rng.next() < 0.86 {
                    turned(at, LotusBank.bowl, mat: rng.next() < 0.35 ? 9 : 10, sides: 14)
                    lamps.append(at + V3(0, 0.038, 0.03))
                }
                x += rng.range(1.25, 2.05)
            }
        }
        // the stand: a foot, a turned stem, a dish of flames
        let s = V3(2.35, LotusBank.top(1), -9.3 - LotusBank.run - 0.26)
        turned(s, [V2(0.15, 0), V2(0.15, 0.02), V2(0.10, 0.045), V2(0.045, 0.07), V2(0.028, 0.12), V2(0.045, 0.16), V2(0.026, 0.20), V2(0.022, 0.42), V2(0.042, 0.46), V2(0.024, 0.50), V2(0.022, 0.74),
                   V2(0.05, 0.79), V2(0.13, 0.82), V2(0.15, 0.845), V2(0.13, 0.842), V2(0.03, 0.835), V2(0.022, 0.90), V2(0.040, 0.94), V2(0.018, 0.98), V2(0.0, 1.08)], mat: 9, sides: 24)
        stand = s + V3(0, 1.08, 0)
        for i in 0..<5 { let a = Float(i) * 1.2566 + 0.3; lamps.insert(s + V3(cosf(a) * 0.125, 0.85, sinf(a) * 0.125), at: 0) }
    }
    /// the top of the brass stand, where a kingfisher likes to sit
    private(set) var stand = V3()
}
